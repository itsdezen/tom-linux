#!/usr/bin/env python3
"""Generate deterministic catalog metadata from local M2e repository input.

The generator reads a local pacman repository or offline mirror built by
`tom-repo-build` / `tom-mirror-build` plus the module manifests under
`modules/`, verifies repository metadata/package checksums and writes:

- `index.json` — catalog app index (validated by `catalog/schema/catalog.schema.json`)
  containing only packages that ship a real `.desktop` entry in the package
  payload; `offline` is true only when the package is present in every
  platform's offline package carrier list.
- `modules.json` — module metadata from `modules/*/module.json` with package
  availability from the repository metadata.
- `repo-metadata.json` — provenance of the repository databases/files,
  signature-file presence (signature verification itself is not performed
  here) and deterministic counts.

No network access is used, no launcher or `.desktop` file is ever written, and
independently generated output is byte-for-byte deterministic for the same
inputs. Run `--check` to verify committed catalog data is current.
"""

import argparse
import gzip
import hashlib
import io
import json
import lzma
import os
import re
import sys
import tarfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import repo_builder  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
PACKAGE_RE = re.compile(r"^[a-z0-9][a-z0-9@._+-]*$")
APP_ID_RE = re.compile(r"^[a-z0-9][a-z0-9.-]*$")
DESKTOP_RE = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9._-]*\.desktop$")
MODULE_ID_RE = re.compile(r"^[a-z0-9][a-z0-9.-]*$")
SIZE_RE = re.compile(r"^~?[0-9]+(\.[0-9]+)? ?(KB|MB|GB)$")
ARCHES = ("x86_64", "aarch64")
PLATFORMS = (
    "x86", "aarch64", "aarch64-apple", "aarch64-qualcomm", "aarch64-n1x", "aarch64-gb10",
)
PLATFORM_LISTS = {
    "aarch64-apple": "tom-aarch64-apple.packages",
    "aarch64-qualcomm": "tom-aarch64-qualcomm.packages",
    "aarch64-n1x": "tom-aarch64-n1x.packages",
    "aarch64-gb10": "tom-aarch64-gb10.packages",
}
PLATFORM_ARCH = {
    "x86": "x86_64",
    "aarch64": "aarch64",
    "aarch64-apple": "aarch64",
    "aarch64-qualcomm": "aarch64",
    "aarch64-n1x": "aarch64",
    "aarch64-gb10": "aarch64",
}
MODULE_ARCHES = ("x86_64", "aarch64")
MODULE_PLATFORMS = tuple(PLATFORMS)
MODULE_LISTS = (
    "tom-modules.packages",
    "tom-modules-x86_64.packages",
    "tom-modules-aarch64.packages",
)
METADATA_NAMES = {".PKGINFO", ".BUILDINFO", ".MTREE", ".INSTALL", ".CHANGELOG"}
CATEGORY_MAP = (
    ("graphics", "graphics"),
    ("network", "network"),
    ("office", "office"),
    ("development", "development"),
    ("audio", "multimedia"),
    ("video", "multimedia"),
    ("multimedia", "multimedia"),
    ("game", "gaming"),
    ("utility", "utilities"),
    ("system", "system"),
    ("accessibility", "accessibility"),
)
MODULE_CATEGORIES = {
    "system", "hardware", "desktop", "work", "development", "multimedia",
    "gaming", "network", "security", "accessibility", "language", "other",
}
MODULE_LIST_FIELDS = ("requires", "conflicts", "provides", "packages")


class CatalogError(Exception):
    pass


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        while True:
            chunk = handle.read(65536)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def read_package_list(path):
    if not path.is_file():
        raise CatalogError(f"missing package list: {path}")
    names = []
    seen = set()
    for lineno, raw in enumerate(path.read_text().splitlines(), 1):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        for token in line.split():
            if not PACKAGE_RE.match(token):
                raise CatalogError(f"{path.name}:{lineno}: invalid package name {token!r}")
            if token in seen:
                raise CatalogError(f"{path.name}:{lineno}: duplicate package {token!r}")
            seen.add(token)
            names.append(token)
    return names


def carrier_universes(lists_dir):
    lists_dir = Path(lists_dir)
    base = set(read_package_list(lists_dir / "tom-base.packages"))
    aarch64 = set(read_package_list(lists_dir / "tom-aarch64.packages"))
    skip = set(read_package_list(lists_dir / "tom-x86_64-only.packages"))
    candidates = set(read_package_list(lists_dir / "tom-hardware-candidates.packages"))
    candidates_x86 = set(read_package_list(lists_dir / "tom-hardware-candidates-x86_64.packages"))
    candidates_arm = set(read_package_list(lists_dir / "tom-hardware-candidates-aarch64.packages"))
    module_all = set(read_package_list(lists_dir / MODULE_LISTS[0]))
    module_x86 = set(read_package_list(lists_dir / MODULE_LISTS[1]))
    module_arm = set(read_package_list(lists_dir / MODULE_LISTS[2]))
    platform_lists = {
        platform: set(read_package_list(lists_dir / filename))
        for platform, filename in PLATFORM_LISTS.items()
    }
    universes = {}
    for platform in PLATFORMS:
        names = set(base)
        if platform != "x86":
            names |= aarch64
            names -= skip
            names |= module_all | module_arm
            names |= candidates_arm
        else:
            names |= module_all | module_x86
            names |= candidates_x86
        if platform in platform_lists:
            names |= platform_lists[platform]
        names |= candidates
        universes[platform] = names
    return universes


def arch_universes(lists_dir):
    universes = carrier_universes(lists_dir)
    arm = set(universes["aarch64"])
    for platform in PLATFORMS:
        if platform != "x86":
            arm &= universes[platform]
    return {"x86_64": set(universes["x86"]), "aarch64": arm}


def offline_universe(lists_dir):
    universes = carrier_universes(lists_dir)
    intersection = None
    for platform in PLATFORMS:
        names = universes[platform]
        intersection = names if intersection is None else intersection & names
    return intersection or set()


def parse_desc(text):
    fields = {}
    current = None
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        if line.startswith("%") and line.endswith("%") and len(line) > 2:
            current = line[1:-1]
            fields[current] = []
        elif current and line != "":
            fields[current].append(line)
    return fields


def one(fields, key, default=""):
    values = fields.get(key) or []
    return values[0] if values else default


def repo_signature_files(repo_dir, name):
    candidates = [
        f"{name}.db.tar.gz.sig", f"{name}.db.sig",
        f"{name}.files.tar.gz.sig", f"{name}.files.sig",
    ]
    return sorted(item for item in candidates if (Path(repo_dir) / item).exists())


def load_repository(repo_dir, name):
    repo_dir = Path(repo_dir)
    db_path = repo_dir / f"{name}.db"
    files_path = repo_dir / f"{name}.files"
    if not db_path.is_file():
        raise CatalogError(f"repository database not found: {db_path.name}")
    if not files_path.is_file():
        raise CatalogError(f"repository files database not found: {files_path.name}")
    packages = {}
    try:
        with tarfile.open(db_path, "r:*") as archive:
            for member in sorted(archive.getmembers(), key=lambda m: m.name):
                if not member.isfile() or not member.name.endswith("/desc"):
                    continue
                handle = archive.extractfile(member)
                if handle is None:
                    continue
                fields = parse_desc(handle.read().decode("utf-8", "replace"))
                pkg_name = one(fields, "NAME")
                if not pkg_name:
                    raise CatalogError(f"{db_path.name}: {member.name} has no %NAME%")
                if not PACKAGE_RE.match(pkg_name):
                    raise CatalogError(f"{db_path.name}: invalid package name {pkg_name!r}")
                if pkg_name in packages:
                    raise CatalogError(f"{db_path.name}: duplicate package {pkg_name!r}")
                filename = one(fields, "FILENAME")
                if not filename or "/" in filename or filename in (".", ".."):
                    raise CatalogError(f"{db_path.name}: invalid package filename for {pkg_name}")
                arch = one(fields, "ARCH", "any")
                if arch not in ("any", "x86_64", "aarch64"):
                    raise CatalogError(f"{db_path.name}: unsupported arch {arch!r} for {pkg_name}")
                packages[pkg_name] = {
                    "name": pkg_name,
                    "version": one(fields, "VERSION"),
                    "desc": one(fields, "DESC"),
                    "csize": int(one(fields, "CSIZE", "0") or 0),
                    "sha256": one(fields, "SHA256SUM"),
                    "arch": arch,
                    "filename": filename,
                }
    except tarfile.TarError as exc:
        raise CatalogError(f"cannot read repository database {db_path.name}: {exc}")
    if not packages:
        raise CatalogError(f"repository database is empty: {db_path.name}")
    file_entries = {}
    try:
        with tarfile.open(files_path, "r:*") as archive:
            for member in sorted(archive.getmembers(), key=lambda m: m.name):
                if not member.isfile() or not member.name.endswith("/files"):
                    continue
                handle = archive.extractfile(member)
                if handle is None:
                    continue
                lines = handle.read().decode("utf-8", "replace").splitlines()
                entries = []
                active = False
                for line in lines:
                    if line == "%FILES%":
                        active = True
                        continue
                    if active and line:
                        entries.append(line.lstrip("/"))
                file_entries[member.name[:-len("/files")]] = sorted(set(entries))
    except tarfile.TarError as exc:
        raise CatalogError(f"cannot read repository files database {files_path.name}: {exc}")
    for pkg in packages.values():
        dirname = f"{pkg['name']}-{pkg['version']}"
        if dirname not in file_entries:
            raise CatalogError(f"{files_path.name}: missing file list for {pkg['name']}")
        pkg["files"] = file_entries[dirname]
    signed_files = repo_signature_files(repo_dir, name)
    return {
        "name": name,
        "dir": repo_dir,
        "db_path": db_path,
        "files_path": files_path,
        "db_sha256": sha256_file(db_path),
        "files_sha256": sha256_file(files_path),
        "packages": packages,
        "signed_files": signed_files,
    }


def safe_relative(path_value, what):
    if not isinstance(path_value, str) or not path_value:
        raise CatalogError(f"missing {what} path in mirror metadata")
    if path_value.startswith("/") or ".." in Path(path_value).parts:
        raise CatalogError(f"unsafe {what} path in mirror metadata: {path_value!r}")
    return Path(path_value)


def load_mirror(mirror_dir):
    mirror_dir = Path(mirror_dir)
    manifest_path = mirror_dir / "mirror.json"
    if not manifest_path.is_file():
        raise CatalogError(f"mirror manifest not found: {manifest_path}")
    try:
        manifest = json.loads(manifest_path.read_text())
    except (OSError, json.JSONDecodeError) as exc:
        raise CatalogError(f"cannot parse {manifest_path.name}: {exc}")
    if not isinstance(manifest, dict) or manifest.get("format") != 1:
        raise CatalogError("mirror.json must be format 1")
    repositories = manifest.get("repositories")
    if not isinstance(repositories, dict) or not repositories:
        raise CatalogError("mirror.json has no repositories")
    name = manifest.get("name") or "tom"
    if not PACKAGE_RE.match(str(name)):
        raise CatalogError(f"invalid repository name in mirror.json: {name!r}")
    loaded = {}
    for arch in sorted(repositories):
        if arch not in ARCHES:
            raise CatalogError(f"mirror.json: unknown architecture repository {arch!r}")
        info = repositories[arch]
        if not isinstance(info, dict):
            raise CatalogError(f"mirror.json: repository {arch!r} is not an object")
        db_rel = safe_relative(info.get("db"), f"{arch} db")
        files_rel = safe_relative(info.get("files"), f"{arch} files")
        repo_dir = (mirror_dir / db_rel).parent
        if not (mirror_dir / db_rel).is_file():
            raise CatalogError(f"mirror repository {arch}: missing database {db_rel}")
        actual_db_sha = sha256_file(mirror_dir / db_rel)
        if info.get("db_sha256") and actual_db_sha != info["db_sha256"]:
            raise CatalogError(f"mirror repository {arch}: database checksum mismatch")
        files_path = mirror_dir / files_rel
        if not files_path.is_file():
            raise CatalogError(f"mirror repository {arch}: missing files database {files_rel}")
        actual_files_sha = sha256_file(files_path)
        if info.get("files_sha256") and actual_files_sha != info["files_sha256"]:
            raise CatalogError(f"mirror repository {arch}: files checksum mismatch")
        repo = load_repository(repo_dir, name)
        actual_signed = bool(repo["signed_files"])
        if info.get("signed") is True and not actual_signed:
            raise CatalogError(f"mirror repository {arch}: metadata is signed but signature files are missing")
        if info.get("signed") is False and actual_signed:
            raise CatalogError(f"mirror repository {arch}: metadata is unsigned but signature files exist")
        if info.get("packages") is not None and info["packages"] != len(repo["packages"]):
            raise CatalogError(f"mirror repository {arch}: package count does not match metadata")
        repo.update({
            "arch": arch,
            "relative_db": str(db_rel),
            "relative_files": str(files_rel),
            "manifest_signed": bool(info.get("signed")),
        })
        loaded[arch] = repo
    if not loaded:
        raise CatalogError("mirror input contains no repositories")
    epoch = manifest.get("source_date_epoch", 0)
    if not isinstance(epoch, int) or epoch < 0:
        raise CatalogError("mirror.json source_date_epoch must be a non-negative integer")
    return {
        "name": str(name),
        "repositories": loaded,
        "source_date_epoch": epoch,
    }


def load_single_repo(repo_dir, arch, name):
    repo = load_repository(Path(repo_dir), name)
    repo.update({
        "arch": arch,
        "relative_db": f"{name}.db",
        "relative_files": f"{name}.files",
        "manifest_signed": bool(repo["signed_files"]),
    })
    return {
        "name": name,
        "repositories": {arch: repo},
        "source_date_epoch": 0,
    }


def package_desktop_files(path, expected_sha, files_db):
    path = Path(path)
    if not path.is_file():
        raise CatalogError(f"package tarball missing: {path.name}")
    actual_sha = sha256_file(path)
    if expected_sha and actual_sha != expected_sha:
        raise CatalogError(f"package checksum mismatch for {path.name}")
    data = path.read_bytes()
    suffix = path.name
    try:
        if suffix.endswith(".pkg.tar.zst"):
            tar_data = repo_builder.decompress_zstd(data)
        elif suffix.endswith(".pkg.tar.gz"):
            tar_data = gzip.decompress(data)
        elif suffix.endswith(".pkg.tar.xz"):
            tar_data = lzma.decompress(data)
        elif suffix.endswith(".pkg.tar"):
            tar_data = data
        else:
            raise CatalogError(f"not a pacman package tarball: {path.name}")
        desktops = {}
        with tarfile.open(fileobj=io.BytesIO(tar_data), mode="r:") as tar:
            for member in tar.getmembers():
                clean = member.name
                while clean.startswith("./"):
                    clean = clean[2:]
                clean = clean.lstrip("/")
                if not member.isfile():
                    continue
                if not (clean.startswith("usr/share/applications/")
                        and clean.endswith(".desktop")
                        and "/" not in clean[len("usr/share/applications/"):]):
                    continue
                if clean not in files_db:
                    raise CatalogError(f"{path.name}: desktop file {clean} is not listed in tom.files")
                handle = tar.extractfile(member)
                if handle is None:
                    continue
                basename = clean[len("usr/share/applications/"):]
                desktops[basename] = handle.read().decode("utf-8", "replace")
    except (OSError, tarfile.TarError) as exc:
        raise CatalogError(f"cannot read package {path.name}: {exc}")
    except repo_builder.BuildError as exc:
        raise CatalogError(f"cannot decompress package {path.name}: {exc}")
    return desktops


def parse_desktop(text):
    section = None
    entries = {}
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1]
            continue
        if section != "Desktop Entry" or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if "[" in key:
            continue
        entries[key] = value.strip()
    return entries


def map_category(categories):
    tokens = [token.strip().lower() for token in categories.split(";") if token.strip()]
    for token in tokens:
        for needle, category in CATEGORY_MAP:
            if needle in token:
                return category
    return "other"


def human_size(size):
    if size >= 1024 ** 3:
        return f"~{size / (1024 ** 3):.1f} GB"
    if size >= 1024 ** 2:
        return f"~{size / (1024 ** 2):.1f} MB"
    if size <= 0:
        return "~0.1 KB"
    return f"~{max(size / 1024, 0.1):.1f} KB"


def app_id_from_desktop(basename, package):
    raw = basename[:-len(".desktop")] if basename.endswith(".desktop") else basename
    cleaned = raw.lower()
    cleaned = re.sub(r"[^a-z0-9.-]+", "-", cleaned)
    cleaned = re.sub(r"-+", "-", cleaned).strip("-.")
    if not APP_ID_RE.match(cleaned):
        cleaned = re.sub(r"[^a-z0-9.-]+", "-", package.lower()).strip("-.")
    if not APP_ID_RE.match(cleaned) or len(cleaned) > 64:
        raise CatalogError(f"cannot derive a valid catalog id from desktop entry {basename!r}")
    return cleaned


def clamp_text(value, limit, fallback):
    text = re.sub(r"\s+", " ", value or "").strip()
    if not text:
        text = fallback
    return text[:limit]


def build_apps(repos, offline_names, source):
    names = set(repos[list(repos)[0]]["packages"])
    for repo in repos.values():
        names &= set(repo["packages"])
    apps = {}
    for pkg_name in sorted(names):
        repo_list = [repos[arch] for arch in sorted(repos)]
        pkgs = [repo["packages"][pkg_name] for repo in repo_list]
        first = pkgs[0]
        desktop_sets = []
        for repo in repo_list:
            pkg = repo["packages"][pkg_name]
            package_path = repo["dir"] / pkg["filename"]
            desktops = package_desktop_files(package_path, pkg["sha256"], set(pkg["files"]))
            desktop_sets.append(desktops)
        first_desktops = desktop_sets[0]
        for other in desktop_sets[1:]:
            if set(other) != set(first_desktops):
                raise CatalogError(f"package {pkg_name!r} ships different desktop entries across architectures")
        for basename in sorted(first_desktops):
            if not DESKTOP_RE.match(basename):
                raise CatalogError(f"package {pkg_name!r}: invalid desktop entry basename {basename!r}")
            entry = parse_desktop(first_desktops[basename])
            if entry.get("Hidden", "").lower() == "true":
                continue
            if entry.get("NoDisplay", "").lower() == "true":
                continue
            if entry.get("Type") and entry["Type"] != "Application":
                continue
            app_id = app_id_from_desktop(basename, pkg_name)
            if app_id in apps:
                raise CatalogError(
                    f"duplicate catalog app id {app_id!r} from {pkg_name!r} and {apps[app_id]['package']!r}"
                )
            fallback_name = pkg_name.replace("-", " ").title()
            fallback_desc = first["desc"] or f"Application package {pkg_name}"
            entry_data = {
                "id": app_id,
                "name": clamp_text(entry.get("Name", ""), 80, fallback_name),
                "description": clamp_text(entry.get("Comment", ""), 400, fallback_desc),
                "package": pkg_name,
                "desktop": basename,
                "category": map_category(entry.get("Categories", "")),
                "size": human_size(first["csize"]),
                "source": clamp_text(source, 80, "tom"),
                "offline": pkg_name in offline_names,
                "recommended": False,
            }
            if not SIZE_RE.match(entry_data["size"]):
                raise CatalogError(f"invalid generated size for {pkg_name}: {entry_data['size']!r}")
            apps[app_id] = entry_data
    return [apps[app_id] for app_id in sorted(apps)]


def module_availability(packages, repos, allowed_arches=None):
    availability = []
    arches = sorted(
        arch for arch in repos
        if allowed_arches is None or arch in allowed_arches
    )
    for package in sorted(set(packages)):
        versions = {}
        present_arches = []
        for arch in arches:
            pkg = repos[arch]["packages"].get(package)
            if pkg is not None:
                present_arches.append(arch)
                versions[arch] = pkg["version"]
        availability.append({
            "package": package,
            "architectures": present_arches,
            "versions": versions,
        })
    return availability


def manifests_only_availability(packages, allowed_arches, lists_dir):
    carriers = arch_universes(lists_dir)
    arches = [arch for arch in sorted(allowed_arches) if arch in carriers]
    availability = []
    for package in sorted(set(packages)):
        present = [arch for arch in arches if package in carriers[arch]]
        availability.append({
            "package": package,
            "architectures": present,
            "versions": {},
        })
    return availability


def module_string_list(data, field, rel, allowed=None):
    value = data.get(field)
    if value is None:
        return None
    if (not isinstance(value, list) or not value
            or any(not isinstance(item, str) or not item for item in value)):
        raise CatalogError(f"{rel}: {field} must be a non-empty array of strings")
    if len(set(value)) != len(value):
        raise CatalogError(f"{rel}: {field} must not contain duplicate entries")
    if allowed is not None:
        bad = sorted(item for item in value if item not in allowed)
        if bad:
            raise CatalogError(f"{rel}: invalid {field}: {', '.join(bad)}")
    return list(value)


def module_restrictions(rel, data):
    architectures = module_string_list(data, "architectures", rel, MODULE_ARCHES)
    platforms = module_string_list(data, "platforms", rel, MODULE_PLATFORMS)
    if architectures is not None and platforms is not None:
        bad = sorted(p for p in platforms if PLATFORM_ARCH[p] not in architectures)
        if bad:
            raise CatalogError(
                f"{rel}: platforms {', '.join(bad)} are not covered by architectures"
            )
    if architectures is not None:
        allowed = set(architectures)
    elif platforms is not None:
        allowed = {PLATFORM_ARCH[p] for p in platforms}
    else:
        allowed = set(MODULE_ARCHES)
    return architectures, platforms, allowed


def string_list(value, field, module_id):
    if value is None:
        return []
    if not isinstance(value, list) or any(not isinstance(item, str) or not item for item in value):
        raise CatalogError(f"module {module_id!r}: {field} must be an array of non-empty strings")
    return list(value)


def load_modules(modules_dir, repos=None, apps_map=None, lists_dir=None, manifests_only=False):
    modules_dir = Path(modules_dir)
    if not modules_dir.is_dir():
        raise CatalogError(f"modules directory not found: {modules_dir}")
    if manifests_only and lists_dir is None:
        raise CatalogError("manifests-only module catalog needs an offline lists directory")
    modules = []
    seen = set()
    for path in sorted(modules_dir.glob("*/module.json")):
        rel = path.relative_to(modules_dir)
        try:
            data = json.loads(path.read_text())
        except (OSError, json.JSONDecodeError) as exc:
            raise CatalogError(f"{rel}: cannot parse module manifest: {exc}")
        if not isinstance(data, dict):
            raise CatalogError(f"{rel}: module manifest is not an object")
        module_id = data.get("id")
        if not isinstance(module_id, str) or not MODULE_ID_RE.match(module_id):
            raise CatalogError(f"{rel}: invalid module id {module_id!r}")
        if path.parent.name != module_id:
            raise CatalogError(f"{rel}: module id {module_id!r} does not match directory")
        if module_id in seen:
            raise CatalogError(f"{rel}: duplicate module id {module_id!r}")
        seen.add(module_id)
        name = data.get("name")
        description = data.get("description")
        if not isinstance(name, str) or not name.strip() or len(name) > 80:
            raise CatalogError(f"{rel}: invalid module name")
        if not isinstance(description, str) or not description.strip() or len(description) > 400:
            raise CatalogError(f"{rel}: invalid module description")
        category = data.get("category")
        if category is not None and category not in MODULE_CATEGORIES:
            raise CatalogError(f"{rel}: invalid module category {category!r}")
        architectures, platforms, allowed_arches = module_restrictions(rel, data)
        packages = string_list(data.get("packages"), "packages", module_id)
        for package in packages:
            if not PACKAGE_RE.match(package):
                raise CatalogError(f"{rel}: invalid package name {package!r}")
        if manifests_only:
            availability = manifests_only_availability(packages, allowed_arches, lists_dir)
        else:
            availability = module_availability(packages, repos, allowed_arches)
        apps = sorted({
            app_id
            for package in packages
            for app_id in (apps_map or {}).get(package, [])
        })
        entry = {
            "id": module_id,
            "name": name,
            "description": description,
            "requires": string_list(data.get("requires"), "requires", module_id),
            "conflicts": string_list(data.get("conflicts"), "conflicts", module_id),
            "provides": string_list(data.get("provides"), "provides", module_id),
            "packages": packages,
            "offline": bool(data.get("offline", True)),
            "recommended": bool(data.get("recommended", False)),
            "hidden": bool(data.get("hidden", False)),
            "apps": apps,
            "package_availability": availability,
        }
        if architectures is not None:
            entry["architectures"] = architectures
        if platforms is not None:
            entry["platforms"] = platforms
        if category is not None:
            entry["category"] = category
        if data.get("size") is not None:
            size = data.get("size")
            if not isinstance(size, str) or not SIZE_RE.match(size):
                raise CatalogError(f"{rel}: invalid module size {size!r}")
            entry["size"] = size
        if data.get("choices") is not None:
            if not isinstance(data.get("choices"), dict):
                raise CatalogError(f"{rel}: choices must be an object")
            entry["choices"] = data["choices"]
        modules.append(entry)
    return modules


def render_catalog(input_info, modules_dir, lists_dir):
    repos = input_info["repositories"]
    offline_names = offline_universe(lists_dir)
    apps = build_apps(repos, offline_names, input_info["name"])
    package_apps = {}
    for app in apps:
        package_apps.setdefault(app["package"], []).append(app["id"])
    modules = load_modules(modules_dir, repos=repos, apps_map=package_apps)
    index_doc = {"version": 1, "apps": apps}
    modules_doc = {"version": 1, "modules": modules}
    repo_info = {}
    for arch, repo in sorted(repos.items()):
        repo_info[arch] = {
            "db": repo["relative_db"],
            "db_sha256": repo["db_sha256"],
            "files": repo["relative_files"],
            "files_sha256": repo["files_sha256"],
            "packages": len(repo["packages"]),
            "signed": bool(repo["signed_files"]),
            "signature_files_present": bool(repo["signed_files"]),
            "signature_verification": "not-performed",
        }
    metadata_doc = {
        "format": 1,
        "source_date_epoch": input_info["source_date_epoch"],
        "repositories": repo_info,
        "counts": {
            "apps": len(apps),
            "modules": len(modules),
            "offline_apps": sum(1 for app in apps if app["offline"]),
            "packages": sum(len(repo["packages"]) for repo in repos.values()),
        },
    }
    documents = {
        "index.json": json.dumps(index_doc, indent=2) + "\n",
        "modules.json": json.dumps(modules_doc, indent=2, sort_keys=True) + "\n",
        "repo-metadata.json": json.dumps(metadata_doc, indent=2, sort_keys=True) + "\n",
    }
    return documents, len(apps), len(modules)


def render_modules_only(modules_dir, lists_dir):
    modules = load_modules(
        modules_dir, lists_dir=lists_dir, manifests_only=True
    )
    modules_doc = {"version": 1, "modules": modules}
    documents = {
        "modules.json": json.dumps(modules_doc, indent=2, sort_keys=True) + "\n",
    }
    return documents, len(modules)


def write_outputs(out_dir, documents, check):
    out_dir = Path(out_dir)
    status = 0
    if check:
        for name, content in sorted(documents.items()):
            path = out_dir / name
            if not path.is_file():
                print(f"not ok - catalog/{name} is missing", file=sys.stderr)
                status = 1
            elif path.read_text() != content:
                print(
                    f"not ok - catalog/{name} is out of date; run: bin/tom-repo-catalog-index ...",
                    file=sys.stderr,
                )
                status = 1
            else:
                print(f"ok - catalog/{name} matches repository metadata")
        return status
    out_dir.mkdir(parents=True, exist_ok=True)
    for name, content in sorted(documents.items()):
        path = out_dir / name
        tmp = path.parent / f".{path.name}.tom-tmp.{os.getpid()}"
        try:
            tmp.write_text(content)
            os.replace(tmp, path)
        finally:
            if tmp.exists():
                tmp.unlink()
    return 0


def parse_args(argv):
    parser = argparse.ArgumentParser(prog="tom-repo-catalog-index")
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--mirror", help="M2e offline mirror directory with mirror.json")
    source.add_argument("--repo", help="local pacman repository directory")
    source.add_argument(
        "--manifests-only", action="store_true",
        help="generate modules.json from module manifests and offline package lists only",
    )
    parser.add_argument("--arch", choices=ARCHES, help="repository architecture (with --repo)")
    parser.add_argument("--name", default="tom", help="repository name (with --repo, default tom)")
    parser.add_argument("--modules-dir", default=str(ROOT / "modules"))
    parser.add_argument("--lists-dir", default=str(ROOT / "install"))
    parser.add_argument("--out", default=str(ROOT / "catalog"))
    parser.add_argument("--check", action="store_true", help="verify output files instead of writing")
    return parser.parse_args(argv)


def main(argv):
    try:
        args = parse_args(argv)
    except SystemExit as exc:
        return exc.code if isinstance(exc.code, int) else 2
    try:
        if args.manifests_only:
            if args.arch or args.name != "tom":
                raise CatalogError("--arch and --name are only valid with --repo")
            documents, module_count = render_modules_only(
                Path(args.modules_dir), Path(args.lists_dir)
            )
            status = write_outputs(Path(args.out), documents, args.check)
            if status == 0 and not args.check:
                print(
                    f"generated module catalog metadata in {args.out}: "
                    f"{module_count} modules from offline package lists"
                )
            return status
        if args.repo and not args.arch:
            raise CatalogError("--repo requires --arch x86_64|aarch64")
        if args.mirror and args.arch:
            raise CatalogError("--arch is only valid with --repo")
        if args.repo:
            input_info = load_single_repo(Path(args.repo), args.arch, args.name)
        else:
            input_info = load_mirror(Path(args.mirror))
        documents, app_count, module_count = render_catalog(
            input_info, Path(args.modules_dir), Path(args.lists_dir)
        )
        status = write_outputs(Path(args.out), documents, args.check)
        if status == 0 and not args.check:
            repo_count = len(input_info["repositories"])
            package_count = sum(len(repo["packages"]) for repo in input_info["repositories"].values())
            print(
                f"generated catalog metadata in {args.out}: {app_count} apps, "
                f"{module_count} modules from {repo_count} repositories/{package_count} packages"
            )
        return status
    except CatalogError as exc:
        print(f"tom-repo-catalog-index: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
