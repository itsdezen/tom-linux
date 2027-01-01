#!/usr/bin/env python3
"""Deterministic offline release assembly for Tom.

The release tool assembles release metadata, SHA256SUMS, a Conventional
Commits changelog, release notes and GitHub release metadata from local
inputs. It never contacts the network and never invokes real gpg in tests:
signing is a seam through gpg (or $TOM_GPG) with a detached signature per
signed file. Builders receive a fixed SOURCE_DATE_EPOCH/TZ/LC_ALL/PYTHONHASHSEED
environment through `tom-release env` or `tom-release exec`.
"""

import argparse
import datetime
import fnmatch
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pacman_keyring  # noqa: E402

FORMAT = 1
VERSION_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9.]+)?$")
COMMIT_RE = re.compile(r"^[0-9a-fA-F]{7,64}$")
TOOL_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._+-]*$")
SUM_LINE_RE = re.compile(r"^([0-9a-f]{64})  (.+)$")
CONVENTIONAL_RE = re.compile(
    r"^(?P<type>[A-Za-z]+)(?:\((?P<scope>[^()\r\n]+)\))?(?P<bang>!)?: (?P<description>.+)$"
)
BREAKING_RE = re.compile(r"(?im)^BREAKING[ -]CHANGE:\s*(.+)$")
PLACEHOLDER_RE = re.compile(r"\{\{\s*([a-z_][a-z0-9_]*)\s*\}\}")
# What GitHub accepts: a release file below 2 GiB, release notes of 125000 characters.
GITHUB_ASSET_LIMIT = 2 * 1024 ** 3
GITHUB_BODY_LIMIT = 125000
SIZE_RE = re.compile(r"^([0-9]+)([KMG]?)$")
RESERVED_NAMES = {
    "metadata.json",
    "CHANGELOG.md",
    "RELEASE-NOTES.md",
    "SHA256SUMS",
    "SHA256SUMS.sig",
}
PROBE_TOOLS = (
    "bash",
    "bsdtar",
    "git",
    "gpg",
    "jq",
    "limine-mkinitcpio",
    "makepkg",
    "mcopy",
    "mformat",
    "mkinitcpio",
    "mmd",
    "pacman",
    "python3",
    "qemu-system-aarch64",
    "qemu-system-x86_64",
    "shellcheck",
    "ukify",
    "xorriso",
    "zstd",
)
CATEGORY_ORDER = (
    ("breaking", "Breaking Changes"),
    ("feat", "Features"),
    ("fix", "Bug Fixes"),
    ("perf", "Performance"),
    ("refactor", "Refactoring"),
    ("docs", "Documentation"),
    ("test", "Tests"),
    ("build", "Build"),
    ("ci", "CI"),
    ("style", "Styles"),
    ("chore", "Chores"),
    ("revert", "Reverts"),
    ("other", "Other Changes"),
)
TYPE_TO_CATEGORY = {
    "feat": "feat",
    "fix": "fix",
    "perf": "perf",
    "refactor": "refactor",
    "docs": "docs",
    "test": "test",
    "build": "build",
    "ci": "ci",
    "style": "style",
    "chore": "chore",
    "revert": "revert",
}


class ReleaseError(Exception):
    pass


def repo_root():
    return Path(__file__).resolve().parents[2]


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        while True:
            chunk = handle.read(65536)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def parse_epoch(raw):
    if raw is None or raw == "":
        raise ReleaseError(
            "missing SOURCE_DATE_EPOCH (set SOURCE_DATE_EPOCH or pass --source-date-epoch)"
        )
    try:
        epoch = int(raw)
    except (TypeError, ValueError):
        raise ReleaseError(f"invalid SOURCE_DATE_EPOCH: {raw}")
    if epoch < 0:
        raise ReleaseError("SOURCE_DATE_EPOCH must be non-negative")
    return epoch


def git_capture(root, args):
    git = shutil.which("git")
    if not git:
        return None
    try:
        proc = subprocess.run(
            [git, "-C", str(root), *args],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
    except OSError:
        return None
    if proc.returncode != 0:
        return None
    return proc.stdout


def resolve_epoch(value, commit=None, root=None):
    if value is not None and value != "":
        return parse_epoch(value)
    env = os.environ.get("SOURCE_DATE_EPOCH")
    if env is not None and env != "":
        return parse_epoch(env)
    if root is not None:
        target = commit or "HEAD"
        out = git_capture(root, ["show", "-s", "--format=%ct", target])
        if out is not None and out.strip():
            return parse_epoch(out.strip().splitlines()[0])
    raise ReleaseError(
        "missing SOURCE_DATE_EPOCH (set SOURCE_DATE_EPOCH or pass --source-date-epoch)"
    )


def format_rfc3339(epoch):
    return datetime.datetime.fromtimestamp(
        epoch, tz=datetime.timezone.utc
    ).strftime("%Y-%m-%dT%H:%M:%SZ")


def format_date(epoch):
    return datetime.datetime.fromtimestamp(
        epoch, tz=datetime.timezone.utc
    ).strftime("%Y-%m-%d")


def repo_root_path(raw):
    path = Path(raw) if raw else repo_root()
    path = path.resolve()
    if not path.is_dir():
        raise ReleaseError(f"root directory not found: {path}")
    return path


def version_from_root(root):
    path = root / "VERSION"
    if not path.is_file():
        raise ReleaseError(f"VERSION file not found: {path}")
    version = path.read_text(encoding="utf-8").strip()
    if not VERSION_RE.match(version):
        raise ReleaseError(f"invalid VERSION: {version!r}")
    return version


def default_tag(version):
    return f"v{version}"


def validate_tag(tag):
    if not isinstance(tag, str) or not tag or any(ch.isspace() for ch in tag):
        raise ReleaseError(f"invalid release tag: {tag!r}")
    return tag


def resolve_commit(root, explicit=None):
    raw = explicit
    if raw is None or raw == "":
        raw = os.environ.get("TOM_RELEASE_COMMIT")
    if raw is None or raw == "":
        out = git_capture(root, ["rev-parse", "HEAD"])
        if out is None or not out.strip():
            raise ReleaseError(
                "cannot determine commit (pass --commit or run inside a git checkout)"
            )
        raw = out.strip().splitlines()[0]
    raw = str(raw).strip()
    if not COMMIT_RE.match(raw):
        raise ReleaseError(f"invalid commit: {raw!r}")
    return raw.lower()


def load_tools_fixture(path):
    path = Path(path)
    if not path.is_file():
        raise ReleaseError(f"tools fixture not found: {path}")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ReleaseError(f"cannot parse tools fixture {path}: {exc}")
    if not isinstance(data, dict):
        raise ReleaseError("tools fixture must be a JSON object mapping tool names to versions")
    tools = {}
    for name in sorted(data):
        value = data[name]
        if not isinstance(name, str) or not TOOL_NAME_RE.match(name):
            raise ReleaseError(f"invalid tools fixture tool name: {name!r}")
        if not isinstance(value, str) or not value.strip():
            raise ReleaseError(f"invalid tools fixture version for {name}: {value!r}")
        tools[name] = {"available": True, "version": value.strip()}
    return "fixture", tools


def probe_tools():
    tools = {}
    for name in sorted(PROBE_TOOLS):
        path = shutil.which(name)
        if not path:
            tools[name] = {"available": False, "version": None}
            continue
        version = None
        try:
            proc = subprocess.run(
                [path, "--version"],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                timeout=5,
            )
            text = (proc.stdout or proc.stderr or "").strip()
            if text:
                version = text.splitlines()[0][:200]
        except (OSError, subprocess.SubprocessError):
            version = None
        tools[name] = {"available": True, "version": version}
    return "probed", tools


def release_metadata(args, root=None):
    root = root or repo_root_path(getattr(args, "root", None))
    version = version_from_root(root)
    commit = resolve_commit(root, args.commit)
    epoch = resolve_epoch(args.source_date_epoch, commit, root)
    tag = validate_tag(args.tag or default_tag(version))
    if getattr(args, "tools", None):
        tools_source, tools = load_tools_fixture(args.tools)
    else:
        tools_source, tools = probe_tools()
    return {
        "format": FORMAT,
        "kind": "tom-release-metadata",
        "version": version,
        "tag": tag,
        "name": f"Tom {version}",
        "commit": commit,
        "source_date_epoch": epoch,
        "build_date": format_rfc3339(epoch),
        "prerelease": "-" in version,
        "draft": False,
        "tools_source": tools_source,
        "tools": tools,
    }


def dump_json(data):
    return json.dumps(data, indent=2, sort_keys=True) + "\n"


def write_text_atomic(path, text, epoch=None):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
        os.chmod(tmp, 0o644)
        if epoch is not None:
            os.utime(tmp, (epoch, epoch))
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


# --------------------------------------------------------------------------
# Checksums
# --------------------------------------------------------------------------

def validate_entry_name(name):
    if not name or "\n" in name or "\r" in name:
        raise ReleaseError(f"invalid checksum entry name: {name!r}")
    p = Path(name)
    if p.is_absolute() or any(part in ("", ".", "..") for part in p.parts):
        raise ReleaseError(f"unsafe checksum entry name: {name!r}")
    if name.startswith("/") or name.endswith("/"):
        raise ReleaseError(f"unsafe checksum entry name: {name!r}")
    return name


def collect_checksum_entries(paths, exclude_patterns=(), exclude_paths=()):
    excluded = {Path(p).resolve() for p in exclude_paths}
    entries = {}
    sources = {}
    for raw in paths:
        path = Path(raw)
        if not path.exists():
            raise ReleaseError(f"artifact not found: {path}")
        if path.is_symlink():
            raise ReleaseError(f"artifact must not be a symlink: {path}")
        if path.is_file():
            name = validate_entry_name(path.name)
            if name in entries:
                raise ReleaseError(f"duplicate checksum entry: {name}")
            entries[name] = path
            sources[name] = path
        elif path.is_dir():
            prefix = path.name or path.resolve().name
            validate_entry_name(prefix)
            found = False
            for child in sorted(path.rglob("*"), key=lambda p: p.relative_to(path).as_posix()):
                if child.is_symlink() or not child.is_file():
                    continue
                rel = child.relative_to(path).as_posix()
                name = validate_entry_name(f"{prefix}/{rel}")
                if child.resolve() in excluded:
                    continue
                if any(fnmatch.fnmatch(name, pattern) for pattern in exclude_patterns):
                    continue
                if name in entries:
                    raise ReleaseError(f"duplicate checksum entry: {name}")
                entries[name] = child
                sources[name] = child
                found = True
            if not found:
                raise ReleaseError(f"no regular files found to checksum: {path}")
        else:
            raise ReleaseError(f"unsupported artifact type: {path}")
    for name in list(entries):
        if any(fnmatch.fnmatch(name, pattern) for pattern in exclude_patterns):
            del entries[name]
    if not entries:
        raise ReleaseError("no files to checksum")
    return entries


def checksums_for_entries(entries):
    lines = []
    for name in sorted(entries):
        lines.append(f"{sha256_file(entries[name])}  {name}")
    return "\n".join(lines) + "\n"


def collect_relative_entries(directory, exclude_names=()):
    directory = Path(directory)
    if not directory.is_dir():
        raise ReleaseError(f"directory not found: {directory}")
    entries = {}
    for child in sorted(directory.rglob("*"), key=lambda p: p.relative_to(directory).as_posix()):
        if child.is_symlink() or not child.is_file():
            continue
        rel = child.relative_to(directory).as_posix()
        if rel in exclude_names:
            continue
        entries[validate_entry_name(rel)] = child
    return entries


def generate_checksums(paths, output=None, exclude_patterns=(), exclude_paths=()):
    excludes = list(exclude_paths)
    if output is not None:
        excludes.append(output)
    entries = collect_checksum_entries(paths, exclude_patterns=exclude_patterns, exclude_paths=excludes)
    text = checksums_for_entries(entries)
    if output is not None:
        write_text_atomic(output, text)
    return entries, text


def read_checksums(manifest):
    manifest = Path(manifest)
    if not manifest.is_file():
        raise ReleaseError(f"checksum file not found: {manifest}")
    entries = []
    seen = set()
    for lineno, raw in enumerate(manifest.read_text(encoding="utf-8").splitlines(), 1):
        if raw == "":
            continue
        match = SUM_LINE_RE.match(raw)
        if not match:
            raise ReleaseError(f"malformed checksum line {lineno} in {manifest}")
        digest, name = match.group(1), match.group(2)
        validate_entry_name(name)
        if name in seen:
            raise ReleaseError(f"duplicate checksum entry in {manifest}: {name}")
        seen.add(name)
        entries.append((digest, name))
    if not entries:
        raise ReleaseError(f"checksum file is empty: {manifest}")
    return entries


def verify_checksums(manifest, base_dir=None):
    manifest = Path(manifest)
    base = Path(base_dir) if base_dir else manifest.parent
    entries = read_checksums(manifest)
    errors = []
    for digest, name in entries:
        target = base / name
        if target.is_symlink() or not target.is_file():
            errors.append(f"missing or non-regular file: {name}")
            continue
        actual = sha256_file(target)
        if actual != digest:
            errors.append(f"checksum mismatch: {name} (expected {digest}, got {actual})")
    if errors:
        raise ReleaseError("checksum verification failed:\n  " + "\n  ".join(errors))
    return len(entries)


# --------------------------------------------------------------------------
# Changelog
# --------------------------------------------------------------------------

def load_commits_fixture(path):
    path = Path(path)
    if not path.is_file():
        raise ReleaseError(f"commits fixture not found: {path}")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ReleaseError(f"cannot parse commits fixture {path}: {exc}")
    if isinstance(data, dict):
        data = data.get("commits")
    if not isinstance(data, list):
        raise ReleaseError("commits fixture must contain a commits array")
    commits = []
    for index, entry in enumerate(data):
        if not isinstance(entry, dict):
            raise ReleaseError(f"invalid commit fixture entry {index}: expected object")
        commit_hash = entry.get("hash")
        subject = entry.get("subject")
        body = entry.get("body", "")
        if not isinstance(commit_hash, str) or not COMMIT_RE.match(commit_hash):
            raise ReleaseError(f"invalid commit fixture hash at entry {index}: {commit_hash!r}")
        if not isinstance(subject, str) or not subject.strip():
            raise ReleaseError(f"invalid commit fixture subject at entry {index}")
        if not isinstance(body, str):
            raise ReleaseError(f"invalid commit fixture body at entry {index}")
        commits.append({"hash": commit_hash.lower(), "subject": subject.strip(), "body": body})
    return commits


def load_commits_git(root, range_spec):
    git = shutil.which("git")
    if not git:
        raise ReleaseError("git not found (needed to read commit history)")
    try:
        proc = subprocess.run(
            [git, "-C", str(root), "log", "--no-merges", "--format=%H%x1f%s%x1f%b%x1e", range_spec],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
    except OSError as exc:
        raise ReleaseError(f"cannot run git: {exc}")
    if proc.returncode != 0:
        detail = proc.stderr.strip() or f"exit {proc.returncode}"
        raise ReleaseError(f"git log failed for range {range_spec!r}: {detail}")
    commits = []
    for record in proc.stdout.split("\x1e"):
        record = record.strip("\n")
        if not record.strip():
            continue
        parts = record.split("\x1f", 2)
        if len(parts) != 3:
            raise ReleaseError("unexpected git log record format")
        commit_hash, subject, body = parts
        commit_hash = commit_hash.strip()
        if not COMMIT_RE.match(commit_hash):
            raise ReleaseError(f"invalid commit hash from git log: {commit_hash!r}")
        commits.append({"hash": commit_hash.lower(), "subject": subject.strip(), "body": body})
    return commits


def load_commits(root, commits_path=None, range_spec=None):
    if commits_path and range_spec:
        raise ReleaseError("--commits and --range are mutually exclusive")
    if commits_path:
        return load_commits_fixture(commits_path)
    return load_commits_git(root, range_spec or "HEAD")


def parse_commits(commits):
    sections = {key: [] for key, _ in CATEGORY_ORDER}
    for commit in commits:
        subject = commit["subject"].strip()
        body = commit["body"] or ""
        commit_hash = commit["hash"].lower()
        short = commit_hash[:7]
        match = CONVENTIONAL_RE.match(subject)
        if match:
            ctype = match.group("type").lower()
            scope = (match.group("scope") or "").strip()
            description = match.group("description").strip()
            bang = bool(match.group("bang"))
            category = TYPE_TO_CATEGORY.get(ctype, "other")
        else:
            scope = ""
            description = subject
            bang = False
            category = "other"
        entry = {"scope": scope, "text": description, "short": short, "hash": commit_hash}
        sections[category].append(entry)
        breaking_texts = []
        if bang:
            breaking_texts.append(description)
        for found in BREAKING_RE.findall(body.replace("\r\n", "\n").replace("\r", "\n")):
            found = found.strip()
            if found:
                breaking_texts.append(found)
        seen_breaking = set()
        for text in breaking_texts:
            if text in seen_breaking:
                continue
            seen_breaking.add(text)
            sections["breaking"].append(
                {"scope": scope, "text": text, "short": short, "hash": commit_hash}
            )
    for key in sections:
        sections[key].sort(
            key=lambda item: (
                item["scope"].casefold(),
                item["scope"],
                item["text"].casefold(),
                item["text"],
                item["short"],
                item["hash"],
            )
        )
    return sections


def render_sections(sections):
    lines = []
    for key, title in CATEGORY_ORDER:
        entries = sections.get(key) or []
        if not entries:
            continue
        lines += [f"### {title}", ""]
        for entry in entries:
            prefix = f"**{entry['scope']}:** " if entry["scope"] else ""
            lines.append(f"- {prefix}{entry['text']} ({entry['short']})")
        lines.append("")
    if not lines:
        lines = ["_No changes._", ""]
    return "\n".join(lines).rstrip("\n") + "\n"


def render_changelog(commits, version=None, epoch=None, title=True):
    sections = parse_commits(commits)
    lines = []
    if title:
        lines += ["# Changelog", ""]
    if version:
        heading = f"## {version}"
        if epoch is not None:
            heading += f" - {format_date(epoch)}"
        lines += [heading, ""]
    else:
        lines += ["## Unreleased", ""]
    return "\n".join(lines) + "\n" + render_sections(sections)


def changelog_sections(commits):
    return render_sections(parse_commits(commits))


def changelog_tail(markdown):
    """Return changelog sections (starting at the first ### heading)."""
    lines = markdown.replace("\r\n", "\n").replace("\r", "\n").splitlines()
    for index, line in enumerate(lines):
        if line.startswith("### "):
            return "\n".join(lines[index:]).rstrip() + "\n"
    return "_No changes._\n"


# --------------------------------------------------------------------------
# Notes
# --------------------------------------------------------------------------

def load_metadata_file(path):
    path = Path(path)
    if not path.is_file():
        raise ReleaseError(f"metadata file not found: {path}")
    try:
        meta = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ReleaseError(f"cannot parse metadata file {path}: {exc}")
    if not isinstance(meta, dict):
        raise ReleaseError("metadata must be a JSON object")
    if meta.get("format") != FORMAT or meta.get("kind") != "tom-release-metadata":
        raise ReleaseError("metadata is not a format 1 Tom release metadata file")
    for key in ("version", "tag", "commit", "source_date_epoch", "build_date"):
        if key not in meta:
            raise ReleaseError(f"metadata is missing required field: {key}")
    return meta


def metadata_context(meta):
    commit = str(meta["commit"])
    summary_lines = [
        f"- Version: `{meta['version']}` (`{meta['tag']}`)",
        f"- Commit: `{commit}`",
        f"- Build date: `{meta['build_date']}` (`SOURCE_DATE_EPOCH={meta['source_date_epoch']}`)",
        f"- Prerelease: `{'true' if meta.get('prerelease') else 'false'}`",
    ]
    return {
        "version": str(meta["version"]),
        "tag": str(meta["tag"]),
        "name": str(meta.get("name") or f"Tom {meta['version']}"),
        "commit": commit,
        "short_commit": commit[:7],
        "build_date": str(meta["build_date"]),
        "source_date_epoch": str(meta["source_date_epoch"]),
        "prerelease": "true" if meta.get("prerelease") else "false",
        "summary": "\n".join(summary_lines),
    }


def render_notes(template, context):
    missing = []

    def replace(match):
        key = match.group(1)
        if key not in context:
            missing.append(key)
            return ""
        return str(context[key])

    rendered = PLACEHOLDER_RE.sub(replace, template)
    if missing:
        raise ReleaseError(f"unknown release-notes template placeholder: {{{{{missing[0]}}}}}")
    if "{{" in rendered or "}}" in rendered:
        raise ReleaseError("malformed release-notes template placeholder")
    return rendered


def default_template(root):
    return root / "install/release/release-notes.md.tmpl"


def artifacts_from_checksums_file(path):
    entries = read_checksums(path)
    return "".join(
        f"- `{name}` - sha256 `{digest}`\n" for digest, name in sorted(entries, key=lambda item: item[1])
    )


# --------------------------------------------------------------------------
# Signing seam
# --------------------------------------------------------------------------

def resolve_gpg():
    gpg = os.environ.get("TOM_GPG") or "gpg"
    if "/" in gpg:
        if not Path(gpg).is_file():
            raise ReleaseError(f"gpg not found for signing (tried {gpg})")
    elif shutil.which(gpg) is None:
        raise ReleaseError(f"gpg not found for signing (tried {gpg})")
    return gpg


def sign_files(paths, key, armor=False):
    if not key:
        raise ReleaseError("signing requires a key (pass --key or set TOM_RELEASE_SIGN_KEY)")
    gpg = resolve_gpg()
    signatures = []
    for raw in paths:
        path = Path(raw)
        if not path.is_file():
            raise ReleaseError(f"cannot sign missing file: {path}")
        sig = Path(str(path) + ".sig")
        if sig.exists() or sig.is_symlink():
            sig.unlink()
        command = [
            gpg,
            "--batch",
            "--yes",
            "--local-user",
            key,
            "--detach-sign",
        ]
        if armor:
            command.append("--armor")
        command += ["--output", str(sig), str(path)]
        try:
            proc = subprocess.run(
                command,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
        except OSError as exc:
            raise ReleaseError(f"gpg not found for signing (tried {gpg}): {exc}")
        if proc.returncode != 0:
            detail = proc.stderr.decode("utf-8", "replace").strip()
            raise ReleaseError(f"gpg failed to sign {path.name}: {detail or f'exit {proc.returncode}'}")
        if not sig.is_file():
            raise ReleaseError(f"gpg did not create signature for {path.name}")
        signatures.append(sig)
    return signatures


# --------------------------------------------------------------------------
# Build environment
# --------------------------------------------------------------------------

def build_environment(epoch):
    return {
        "SOURCE_DATE_EPOCH": str(epoch),
        "TOM_RELEASE_EPOCH": str(epoch),
        "TZ": "UTC",
        "LC_ALL": "C",
        "LANG": "C",
        "PYTHONHASHSEED": "0",
    }


# --------------------------------------------------------------------------
# Commands
# --------------------------------------------------------------------------

def cmd_metadata(args):
    meta = release_metadata(args)
    text = dump_json(meta)
    if args.out:
        write_text_atomic(args.out, text, meta["source_date_epoch"])
        print(f"wrote release metadata {meta['version']} ({meta['tag']}) to {args.out}")
    else:
        sys.stdout.write(text)
    return 0


def cmd_env(args):
    root = repo_root_path(args.root)
    epoch = resolve_epoch(args.source_date_epoch, root=root)
    env = build_environment(epoch)
    lines = ["umask 022"]
    for key in ("SOURCE_DATE_EPOCH", "TOM_RELEASE_EPOCH", "TZ", "LC_ALL", "LANG", "PYTHONHASHSEED"):
        lines.append(f"export {key}={env[key]}")
    print("\n".join(lines))
    return 0


def cmd_exec(args):
    root = repo_root_path(args.root)
    epoch = resolve_epoch(args.source_date_epoch, root=root)
    command = list(args.command)
    if command and command[0] == "--":
        command = command[1:]
    if not command:
        raise ReleaseError("exec requires a command after --")
    env = os.environ.copy()
    env.update(build_environment(epoch))
    try:
        proc = subprocess.run(command, env=env)
    except FileNotFoundError:
        raise ReleaseError(f"command not found: {command[0]}")
    except OSError as exc:
        raise ReleaseError(f"cannot run command {command[0]}: {exc}")
    return proc.returncode


def cmd_checksums(args):
    excludes = [args.output] if args.output else []
    entries = collect_checksum_entries(
        args.paths,
        exclude_patterns=args.exclude or (),
        exclude_paths=excludes,
    )
    text = checksums_for_entries(entries)
    if args.output:
        write_text_atomic(args.output, text)
        print(f"wrote {len(entries)} checksums to {args.output}")
    else:
        sys.stdout.write(text)
    return 0


def cmd_verify_checksums(args):
    count = verify_checksums(args.manifest, args.base_dir)
    print(f"ok - verified {count} checksums in {args.manifest}")
    return 0


def cmd_changelog(args):
    root = repo_root_path(args.root)
    commits = load_commits(root, args.commits, args.range)
    epoch = None
    if args.source_date_epoch is not None and args.source_date_epoch != "":
        epoch = parse_epoch(args.source_date_epoch)
    elif os.environ.get("SOURCE_DATE_EPOCH"):
        epoch = parse_epoch(os.environ["SOURCE_DATE_EPOCH"])
    text = render_changelog(commits, version=args.version, epoch=epoch)
    if args.out:
        write_text_atomic(args.out, text, epoch)
        print(f"wrote changelog for {args.version or 'unreleased'} to {args.out}")
    else:
        sys.stdout.write(text)
    return 0


def cmd_notes(args):
    root = repo_root_path(args.root)
    meta = load_metadata_file(args.metadata)
    if args.changelog:
        changelog_path = Path(args.changelog)
        if not changelog_path.is_file():
            raise ReleaseError(f"changelog file not found: {changelog_path}")
        changelog = changelog_tail(changelog_path.read_text(encoding="utf-8"))
    else:
        changelog = "_No changes._\n"
    template_path = Path(args.template) if args.template else default_template(root)
    if not template_path.is_file():
        raise ReleaseError(f"release-notes template not found: {template_path}")
    template = template_path.read_text(encoding="utf-8")
    if args.checksums:
        artifacts = artifacts_from_checksums_file(args.checksums)
    else:
        artifacts = "See `SHA256SUMS`.\n"
    context = metadata_context(meta)
    context["changelog"] = changelog.rstrip("\n")
    context["artifacts"] = artifacts.rstrip("\n")
    text = render_notes(template, context)
    if args.out:
        write_text_atomic(args.out, text, meta["source_date_epoch"])
        print(f"wrote release notes for {meta['tag']} to {args.out}")
    else:
        sys.stdout.write(text)
    return 0


def cmd_sign(args):
    key = args.key or os.environ.get("TOM_RELEASE_SIGN_KEY")
    signatures = sign_files(args.files, key, armor=args.armor)
    for sig in signatures:
        print(f"signed {str(sig)[:-4]} -> {sig}")
    return 0


def copy_artifact(src, dst):
    if src.is_symlink():
        raise ReleaseError(f"artifact must not be a symlink: {src}")
    if src.is_file():
        shutil.copyfile(src, dst)
        os.chmod(dst, src.stat().st_mode & 0o777)
    elif src.is_dir():
        shutil.copytree(src, dst, symlinks=True)
    else:
        raise ReleaseError(f"unsupported artifact type: {src}")


def parse_size(raw):
    match = SIZE_RE.match(raw)
    size = int(match.group(1)) * 1024 ** " KMG".index(match.group(2) or " ") if match else 0
    if size < 1:
        raise ReleaseError(f"invalid size: {raw} (use bytes or a number with K, M or G)")
    return size


def split_file(path, size):
    """Replace a file by numbered parts and FILE.sha256, the sum of the whole file."""
    count = -(-path.stat().st_size // size)
    width = max(2, len(str(count)))
    names = [f"{path.name}.part{index:0{width}d}" for index in range(1, count + 1)]
    sidecar = path.with_name(path.name + ".sha256")
    for name in names:
        if path.with_name(name).exists():
            raise ReleaseError(f"artifact name collides with a part of {path.name}: {name}")
    digest = hashlib.sha256()
    with open(path, "rb") as source:
        for name in names:
            left = size
            with open(path.with_name(name), "wb") as part:
                while left and (chunk := source.read(min(left, 1 << 20))):
                    digest.update(chunk)
                    part.write(chunk)
                    left -= len(chunk)
            os.chmod(path.with_name(name), 0o644)
    line = f"{digest.hexdigest()}  {path.name}\n"
    if sidecar.exists() and sidecar.read_text(encoding="utf-8").split()[:1] != [digest.hexdigest()]:
        raise ReleaseError(f"{sidecar.name} does not match {path.name}")
    sidecar.write_text(line, encoding="utf-8")
    os.chmod(sidecar, 0o644)
    path.unlink()
    return digest.hexdigest(), names


def normalize_tree_mtimes(root, epoch):
    paths = [root, *root.rglob("*")]
    for path in sorted(paths, key=lambda p: len(p.parts), reverse=True):
        try:
            os.utime(path, (epoch, epoch), follow_symlinks=False)
        except (OSError, NotImplementedError):
            pass


def cmd_assemble(args):
    root = repo_root_path(args.root)
    version = version_from_root(root)
    commit = resolve_commit(root, args.commit)
    epoch = resolve_epoch(args.source_date_epoch, commit, root)
    tag = validate_tag(args.tag or default_tag(version))
    split = parse_size(args.split_size) if args.split_size else None
    keyring = root / "packages/tom-keyring/tom.gpg"
    # A stable tag on a development version is a stable release too.
    if "-" in version and "-" in tag:
        try:
            if keyring.is_file() and pacman_keyring.placeholder_ids(keyring):
                print("warning: packages/tom-keyring/tom.gpg holds the development key; "
                      "this prerelease is not signed for users", file=sys.stderr)
        except pacman_keyring.KeyringError as exc:
            raise ReleaseError(f"cannot read {keyring}: {exc}")
    else:
        if not keyring.is_file():
            raise ReleaseError(f"refusing stable release {version}: packages/tom-keyring/tom.gpg is missing")
        try:
            placeholders = pacman_keyring.placeholder_ids(keyring)
        except pacman_keyring.KeyringError as exc:
            raise ReleaseError(f"cannot read {keyring}: {exc}")
        if placeholders:
            raise ReleaseError(
                f"refusing stable release {version}: packages/tom-keyring/tom.gpg still holds "
                f"the placeholder key {placeholders[0]!r}"
            )
    if args.tools:
        tools_source, tools = load_tools_fixture(args.tools)
    else:
        tools_source, tools = probe_tools()
    meta = {
        "format": FORMAT,
        "kind": "tom-release-metadata",
        "version": version,
        "tag": tag,
        "name": f"Tom {version}",
        "commit": commit,
        "source_date_epoch": epoch,
        "build_date": format_rfc3339(epoch),
        "prerelease": "-" in version,
        "draft": False,
        "tools_source": tools_source,
        "tools": tools,
    }
    commits = load_commits(root, args.commits, args.range)
    sections = changelog_sections(commits)
    changelog_text = render_changelog(commits, version=version, epoch=epoch)
    template_path = Path(args.template) if args.template else default_template(root)
    if not template_path.is_file():
        raise ReleaseError(f"release-notes template not found: {template_path}")
    template = template_path.read_text(encoding="utf-8")

    artifacts = []
    seen_names = set()
    for raw in args.artifact or []:
        src = Path(raw)
        if not src.exists():
            raise ReleaseError(f"artifact not found: {src}")
        if src.is_symlink():
            raise ReleaseError(f"artifact must not be a symlink: {src}")
        name = src.name
        validate_entry_name(name)
        if name in RESERVED_NAMES:
            raise ReleaseError(f"artifact name collides with generated release file: {name}")
        if name in seen_names:
            raise ReleaseError(f"duplicate artifact name: {name}")
        seen_names.add(name)
        artifacts.append((name, src))
    if not artifacts:
        raise ReleaseError("provide at least one --artifact")

    out = Path(args.out)
    if out.is_symlink():
        raise ReleaseError(f"refusing symlink release output: {out}")
    if out.exists():
        if not out.is_dir():
            raise ReleaseError(f"release output exists and is not a directory: {out}")
        if any(out.iterdir()) and not args.force:
            raise ReleaseError(
                f"refusing to overwrite non-empty release directory: {out} (use --force)"
            )
    parent = out.parent
    if not parent.is_dir():
        parent.mkdir(parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix=f".{out.name}.staging-", dir=parent))
    backup = None
    try:
        for name, src in sorted(artifacts, key=lambda item: item[0]):
            copy_artifact(src, stage / name)
        artifact_lines = []
        for name, src in sorted(artifacts, key=lambda item: item[0]):
            staged = stage / name
            if split and staged.is_file() and staged.stat().st_size > split:
                digest, parts = split_file(staged, split)
                artifact_lines.append(
                    f"- `{name}` - sha256 `{digest}`, in {len(parts)} parts. Download "
                    f"`{parts[0]}` to `{parts[-1]}` and `{name}.sha256` into one folder, then:\n"
                    f"  `cat {name}.part* > {name} && sha256sum -c {name}.sha256`"
                )
            elif staged.is_dir() and not staged.is_symlink():
                artifact_lines.append(
                    f"- `{name}/` - directory tree (see `SHA256SUMS` for each file)"
                )
            else:
                artifact_lines.append(
                    f"- `{name}` - sha256 `{sha256_file(staged)}`"
                )
        context = metadata_context(meta)
        context["changelog"] = sections.rstrip("\n")
        context["artifacts"] = "\n".join(artifact_lines)
        notes_text = render_notes(template, context)

        (stage / "metadata.json").write_text(dump_json(meta), encoding="utf-8")
        (stage / "CHANGELOG.md").write_text(changelog_text, encoding="utf-8")
        (stage / "RELEASE-NOTES.md").write_text(notes_text, encoding="utf-8")
        for generated in ("metadata.json", "CHANGELOG.md", "RELEASE-NOTES.md"):
            os.chmod(stage / generated, 0o644)

        entries = collect_relative_entries(stage, exclude_names={"SHA256SUMS", "SHA256SUMS.sig"})
        if not entries:
            raise ReleaseError("no files to checksum in assembled release")
        checksum_text = checksums_for_entries(entries)
        (stage / "SHA256SUMS").write_text(checksum_text, encoding="utf-8")
        os.chmod(stage / "SHA256SUMS", 0o644)

        if args.sign_key:
            sign_files([stage / "SHA256SUMS"], args.sign_key)

        verify_checksums(stage / "SHA256SUMS", stage)
        normalize_tree_mtimes(stage, epoch)

        if out.exists():
            backup = parent / f".{out.name}.old-{os.getpid()}"
            if backup.exists():
                shutil.rmtree(backup)
            os.replace(out, backup)
        try:
            os.replace(stage, out)
        except OSError:
            if backup is not None and backup.exists():
                os.replace(backup, out)
            raise
        if backup is not None:
            shutil.rmtree(backup, ignore_errors=True)
        signed = " (signed)" if args.sign_key else ""
        print(
            f"assembled release {version} ({tag}) in {out}: "
            f"{len(artifacts)} artifacts, {len(entries)} checksum entries{signed}"
        )
        return 0
    finally:
        if stage.exists():
            shutil.rmtree(stage, ignore_errors=True)


def cmd_gh_metadata(args):
    release_dir = Path(args.release_dir)
    if not release_dir.is_dir():
        raise ReleaseError(f"release directory not found: {release_dir}")
    metadata = load_metadata_file(release_dir / "metadata.json")
    notes_path = release_dir / "RELEASE-NOTES.md"
    if not notes_path.is_file():
        raise ReleaseError(f"release notes not found: {notes_path}")
    checksums_path = release_dir / "SHA256SUMS"
    if not checksums_path.is_file():
        raise ReleaseError(f"checksum file not found: {checksums_path}")
    # Verify the release directory before producing GitHub metadata.
    verify_checksums(checksums_path, release_dir)
    body = notes_path.read_text(encoding="utf-8")
    if len(body) > GITHUB_BODY_LIMIT:
        raise ReleaseError(f"the release notes have {len(body)} characters, GitHub accepts "
                           f"{GITHUB_BODY_LIMIT}: assemble with a shorter --range")
    assets = []
    for path in sorted(release_dir.iterdir(), key=lambda p: p.name):
        if path.name == "RELEASE-NOTES.md" or path.is_symlink() or not path.is_file():
            continue
        if path.stat().st_size >= GITHUB_ASSET_LIMIT:
            raise ReleaseError(f"GitHub does not accept files of 2 GiB or more: {path.name} "
                               "(assemble with --split-size 1900M)")
        assets.append({
            "name": path.name,
            "sha256": sha256_file(path),
            "size": path.stat().st_size,
        })
    data = {
        "format": FORMAT,
        "kind": "tom-github-release",
        "tag_name": metadata["tag"],
        "name": metadata.get("name") or f"Tom {metadata['version']}",
        "target_commitish": metadata["commit"],
        "body": body,
        "draft": False,
        "prerelease": bool(metadata.get("prerelease")),
        "assets": assets,
    }
    text = dump_json(data)
    if args.out:
        write_text_atomic(args.out, text, metadata.get("source_date_epoch"))
        print(f"wrote GitHub release metadata for {metadata['tag']} to {args.out}")
    else:
        sys.stdout.write(text)
    return 0


# --------------------------------------------------------------------------
# CLI
# --------------------------------------------------------------------------

def add_root(parser):
    parser.add_argument("--root", help="project root (default: repository checkout)")


def build_parser():
    parser = argparse.ArgumentParser(
        prog="tom-release",
        description="Assemble deterministic offline Tom releases: metadata, checksums, "
                    "changelog, notes, signing seam and GitHub release metadata.",
    )
    parser.add_argument("--version", action="version", version="tom-release 1")
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("metadata", help="emit deterministic release metadata JSON")
    add_root(p)
    p.add_argument("--commit", help="commit hash (default: git HEAD or TOM_RELEASE_COMMIT)")
    p.add_argument("--tag", help="release tag (default: v<version>)")
    p.add_argument("--source-date-epoch", help="deterministic timestamp (or SOURCE_DATE_EPOCH)")
    p.add_argument("--tools", help="JSON fixture mapping tool names to versions")
    p.add_argument("--out", help="write metadata JSON to this file")
    p.set_defaults(func=cmd_metadata)

    p = sub.add_parser("env", help="print deterministic build environment exports")
    add_root(p)
    p.add_argument("--source-date-epoch", help="deterministic timestamp (or SOURCE_DATE_EPOCH)")
    p.set_defaults(func=cmd_env)

    p = sub.add_parser("exec", help="run a command with deterministic build environment")
    add_root(p)
    p.add_argument("--source-date-epoch", help="deterministic timestamp (or SOURCE_DATE_EPOCH)")
    p.add_argument("command", nargs=argparse.REMAINDER)
    p.set_defaults(func=cmd_exec)

    p = sub.add_parser("checksums", help="write path-agnostic SHA256SUMS for artifacts")
    p.add_argument("--output", help="write checksum file (default: stdout)")
    p.add_argument("--exclude", action="append", default=[], help="glob pattern of entries to skip")
    p.add_argument("paths", nargs="+", help="artifact files or directories")
    p.set_defaults(func=cmd_checksums)

    p = sub.add_parser("verify-checksums", help="verify files against a SHA256SUMS file")
    p.add_argument("--base-dir", help="directory containing checksummed files (default: manifest directory)")
    p.add_argument("manifest", help="SHA256SUMS file")
    p.set_defaults(func=cmd_verify_checksums)

    p = sub.add_parser("changelog", help="generate Markdown changelog from Conventional Commits")
    add_root(p)
    p.add_argument("--commits", help="JSON fixture of commits (offline, deterministic)")
    p.add_argument("--range", help="git log range (default: HEAD)")
    p.add_argument("--version", help="version heading (default: Unreleased)")
    p.add_argument("--source-date-epoch", help="date for the version heading (optional)")
    p.add_argument("--out", help="write changelog Markdown to this file")
    p.set_defaults(func=cmd_changelog)

    p = sub.add_parser("notes", help="render release notes from metadata, changelog and template")
    add_root(p)
    p.add_argument("--metadata", required=True, help="release metadata JSON")
    p.add_argument("--changelog", help="changelog Markdown file")
    p.add_argument("--checksums", help="SHA256SUMS file used to list artifacts")
    p.add_argument("--template", help="release notes template (default: install/release/release-notes.md.tmpl)")
    p.add_argument("--out", help="write release notes Markdown to this file")
    p.set_defaults(func=cmd_notes)

    p = sub.add_parser("sign", help="detached-sign files with gpg (or $TOM_GPG)")
    p.add_argument("--key", help="gpg key id (default: TOM_RELEASE_SIGN_KEY)")
    p.add_argument("--armor", action="store_true", help="ASCII-armored detached signature")
    p.add_argument("files", nargs="+", help="files to sign (writes FILE.sig)")
    p.set_defaults(func=cmd_sign)

    p = sub.add_parser("assemble", help="assemble a complete deterministic release directory")
    add_root(p)
    p.add_argument("--out", required=True, help="release output directory")
    p.add_argument("--artifact", action="append", default=[], help="artifact file or directory (repeatable)")
    p.add_argument("--commit", help="commit hash (default: git HEAD or TOM_RELEASE_COMMIT)")
    p.add_argument("--tag", help="release tag (default: v<version>)")
    p.add_argument("--source-date-epoch", help="deterministic timestamp (or SOURCE_DATE_EPOCH)")
    p.add_argument("--tools", help="JSON fixture mapping tool names to versions")
    p.add_argument("--commits", help="JSON fixture of commits (offline, deterministic)")
    p.add_argument("--range", help="git log range for changelog (default: HEAD)")
    p.add_argument("--template", help="release notes template override")
    p.add_argument("--split-size", metavar="SIZE",
                   help="store larger artifacts in parts of this size, such as 1900M for GitHub")
    p.add_argument("--sign-key", help="detached-sign SHA256SUMS with this gpg key")
    p.add_argument("--force", action="store_true", help="replace an existing non-empty release directory")
    p.set_defaults(func=cmd_assemble)

    p = sub.add_parser("gh-metadata", help="emit offline GitHub release metadata JSON")
    p.add_argument("--release-dir", required=True, help="assembled release directory")
    p.add_argument("--out", help="write GitHub metadata JSON to this file")
    p.set_defaults(func=cmd_gh_metadata)

    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    try:
        return args.func(args)
    except ReleaseError as exc:
        print(f"tom-release: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
