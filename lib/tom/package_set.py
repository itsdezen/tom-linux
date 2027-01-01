#!/usr/bin/env python3
"""Compose and resolve the packages of a Tom root.

The set of a root is the platform's default packages (install/tom-base.packages
plus the architecture and platform lists, exactly as `tom pkg defaults` prints
them), what the boot chain needs, and the packages of the selected modules.
Everything here reads lists and repository metadata; nothing is installed.
"""

import os
import re
import sys
import tarfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import vercmp  # noqa: E402

BASE_LIST = "tom-base.packages"
AARCH64_LIST = "tom-aarch64.packages"
X86_ONLY_LIST = "tom-x86_64-only.packages"
PLATFORM_LISTS = {
    "aarch64-apple": "tom-aarch64-apple.packages",
    "aarch64-qualcomm": "tom-aarch64-qualcomm.packages",
    "aarch64-n1x": "tom-aarch64-n1x.packages",
    "aarch64-gb10": "tom-aarch64-gb10.packages",
}
LIST_FILES = (BASE_LIST, AARCH64_LIST, X86_ONLY_LIST, *PLATFORM_LISTS.values())
PLATFORM_EXCLUDED = {"aarch64-apple": ("tom-boot-secure",)}
# Listed packages a mirror may lack, and what a root without them does. Any
# other missing package is an error; these are used as soon as they exist.
FALLBACKS = {
    "linux-tom": "the kernel of the base image is used",
    "tom-boot-secure": "Secure Boot signing is not set up",
    # Not in the official Arch repositories and not a Tom recipe: the package
    # is installed when the repository carries it and skipped otherwise.
    "cloudflare-warp-bin": "Cloudflare WARP is not installed (add it from the AUR if wanted)",
}
NAME_RE = re.compile(r"^[a-z0-9][a-z0-9@._+-]*$")
LOCAL_DB = "var/lib/pacman/local"
# The Arch bootstrap tarball keeps its root in root.x86_64/, next to a few notes.
BOOTSTRAP_RE = re.compile(r"^(?:\./)?root\.([a-z0-9_]+)/")
LOCAL_DESC_RE = re.compile(rf"^(?:\./)?(?:root\.[a-z0-9_]+/)?{LOCAL_DB}/[^/]+/desc$")
# The Arch Linux ARM base image brings its kernel, the Arch bootstrap image has none.
ARCH_KERNEL = "linux"


class PackageSetError(Exception):
    pass


def parse_desc(text):
    fields, key = {}, None
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("%") and line.endswith("%") and len(line) > 2:
            key = line[1:-1]
            fields[key] = []
        elif line and key:
            fields[key].append(line)
    return fields


# --- lists --------------------------------------------------------------------

def lists_dir(repo):
    override = os.environ.get("TOM_PKG_LISTS_DIR")
    if override and os.geteuid() != 0:
        return Path(override)
    return Path(repo) / "install"


def read_list(path):
    path = Path(path)
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        raise PackageSetError(f"cannot read package list {path}: {exc.strerror}")
    names = []
    for line in lines:
        name = line.split("#", 1)[0].strip()
        if not name:
            continue
        if not NAME_RE.match(name):
            raise PackageSetError(f"{path.name}: invalid package name: {name!r}")
        names.append(name)
    return names


def default_packages(directory, platform):
    """The default packages of a platform, in list order without duplicates."""
    directory = Path(directory)
    names = read_list(directory / BASE_LIST)
    skip = set()
    if platform != "x86":
        extra = [AARCH64_LIST] + ([PLATFORM_LISTS[platform]] if platform in PLATFORM_LISTS else [])
        for name in extra:
            names += read_list(directory / name)
        skip = set(read_list(directory / X86_ONLY_LIST)) | set(PLATFORM_EXCLUDED.get(platform, ()))
    return [name for name in dict.fromkeys(names) if name not in skip]


# --- installed packages -------------------------------------------------------

def _installed_entry(text):
    fields = parse_desc(text)
    return {
        "name": (fields.get("NAME") or [""])[0],
        "version": (fields.get("VERSION") or [""])[0],
        "provides": sorted(fields.get("PROVIDES") or []),
    }


def installed_in_root(root):
    """Packages in a root's pacman database: [{name, version, provides}]."""
    entries = []
    for path in sorted((Path(root) / LOCAL_DB).glob("*/desc")):
        if path.is_file() and not path.is_symlink():
            entries.append(_installed_entry(path.read_text(encoding="utf-8")))
    return sorted((e for e in entries if e["name"]), key=lambda e: e["name"])


def installed_in_tar(path):
    """The same for a base tarball, without unpacking it."""
    entries = []
    try:
        with tarfile.open(path, "r|*") as archive:
            for member in archive:
                if member.isfile() and LOCAL_DESC_RE.match(member.name):
                    entries.append(_installed_entry(archive.extractfile(member).read().decode("utf-8")))
    except (OSError, EOFError, UnicodeDecodeError, tarfile.TarError) as exc:
        raise PackageSetError(f"cannot read the package database of {Path(path).name}: {exc}")
    return sorted((e for e in entries if e["name"]), key=lambda e: e["name"])


def missing_kernel(packages, arch, installed):
    """[package] that brings a kernel when neither linux-tom nor the base root does."""
    if arch != "x86_64" or "linux-tom" in packages:
        return []
    offered = {entry["name"] for entry in installed}
    offered |= {_constraint(item)[0] for entry in installed for item in entry.get("provides", [])}
    return [] if offered & {ARCH_KERNEL, "linux-tom"} else [ARCH_KERNEL]


# --- resolver -----------------------------------------------------------------

def _constraint(text):
    try:
        return vercmp.parse_constraint(text)
    except ValueError as exc:
        raise PackageSetError(str(exc))


def _offers(entries):
    """Map every package name and provision to its (package, version) sources."""
    offers = {}
    for entry in entries:
        offers.setdefault(entry["name"], []).append((entry["name"], entry.get("version", "")))
        for item in entry.get("provides", []):
            token, _operator, version = _constraint(item)
            offers.setdefault(token, []).append((entry["name"], version))
    return offers


def resolve(packages, arch, required, installed=None):
    """Return (selected, unresolved) for the required names.

    `selected` lists the repository packages, dependencies first. With
    `installed` (the base root's packages), virtual dependencies are resolved
    too and `unresolved` maps packages to the dependencies that neither the
    repository nor the base root satisfies. Without it only dependencies on
    package names are followed and the rest is left to pacman.
    """
    missing = [name for name in required if name not in packages]
    if missing:
        raise PackageSetError("required package(s) missing from repository: " + ", ".join(missing))

    def check_arch(name, parent=None):
        if packages[name]["arch"] not in ("any", arch):
            raise PackageSetError(
                f"package '{name}' is {packages[name]['arch']}, not compatible with {arch}"
                + (f" (required by '{parent}')" if parent else ""))

    for name in required:
        check_arch(name)
    wanted = set(required)
    offers = _offers(packages.values()) if installed is not None else {}
    base = _offers(installed or ())
    selected, done, unresolved = [], set(), {}

    def clash(one, other):
        """Whether two repository packages conflict, in either direction."""
        for name, against in ((one, other), (other, one)):
            offered = _offers([packages[against]])
            for conflict in packages[name].get("conflicts", []):
                token, operator, version = _constraint(conflict)
                if any(vercmp.satisfies(have, operator, version) for _name, have in offered.get(token, [])):
                    return True
        return False

    def provider(dependency):
        """Repository package for a dependency, "" for the base root, or None."""
        token, operator, version = _constraint(dependency)

        def matching(sources):
            return sorted({
                source for source, have in sources.get(token, [])
                if vercmp.satisfies(have, operator, version)
            })
        if installed is None:
            return token if token in packages else ""
        candidates = matching(offers)
        if token in candidates:
            return token
        for candidate in candidates:
            if candidate in wanted or candidate in done:
                return candidate
        present = matching(base)
        for candidate in candidates:
            if candidate in present:
                return candidate
        # An installed package the mirror also has is upgraded to a version that
        # no longer satisfies this dependency.
        if any(source not in packages for source in present):
            return ""
        for candidate in candidates:
            if packages[candidate]["arch"] in ("any", arch) and not any(
                    clash(candidate, name) for name in wanted):
                return candidate
        return None

    def add(name, parent=None):
        if name in done:
            return  # Also ends dependency cycles (mesa and libglvnd).
        check_arch(name, parent)
        done.add(name)
        for dependency in packages[name].get("depends", []):
            found = provider(dependency)
            if found is None:
                unresolved.setdefault(name, []).append(dependency)
            elif found:
                add(found, name)
        selected.append(name)

    for name in required:
        add(name)
    return selected, unresolved


def module_gaps(packages, arch, base_names, modules, installed):
    """What the mirror lacks for each module: {module: [missing names]}."""
    base_names = [name for name in base_names if name in packages]
    _selected, known = resolve(packages, arch, base_names, installed)
    gaps = {}
    for module_id, module in sorted(modules.items()):
        missing = [name for name in module["packages"] if name not in packages]
        present = [name for name in module["packages"] if name in packages]
        _selected, unresolved = resolve(packages, arch, list(dict.fromkeys(base_names + present)), installed)
        missing += [item for name, items in unresolved.items() if name not in known for item in items]
        if missing:
            gaps[module_id] = sorted(set(missing))
    return gaps
