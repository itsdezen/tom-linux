#!/usr/bin/env python3
"""T7 offline package-closure checker.

Resolves every package requirement Tom can install against the offline package
lists (the carrier package set for each of the six platforms):

- core/platform defaults (base + aarch64 + family lists, minus x86_64-only skips)
- hardware candidate lists (general, and aarch64-only for ARM platforms)
- module manifests under modules/*/module.json (offline modules)
- catalog apps under catalog/index.json with offline=true
- hardware leaf package calls, statically and from the leaf fixture matrix

It is pure file inspection: no network, no package manager and no subprocesses.
Any missing package, invalid name, duplicate/overlapping list entry, or package
that only exists on another architecture is reported and fails the check.
"""

import hashlib
import json
import re
import sys
import tarfile
from pathlib import Path

PACKAGE_RE = re.compile(r"^[a-z0-9][a-z0-9@._+-]*$")
PLATFORMS = ("x86", "aarch64", "aarch64-apple", "aarch64-qualcomm", "aarch64-n1x", "aarch64-gb10")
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
MODULE_LISTS = (
    "tom-modules.packages",
    "tom-modules-x86_64.packages",
    "tom-modules-aarch64.packages",
)
# Defaults with no official Arch package or Tom recipe: a mirror or root may
# omit them and the rest of the closure still resolves.
EXTERNAL_FALLBACKS = {"cloudflare-warp-bin"}
SHELL_KEYWORDS = {
    "then", "fi", "else", "do", "done", "for", "in", "if", "while", "case", "esac",
    "return", "exit", "local", "true", "false",
}


class Checker:
    def __init__(self, root):
        self.root = Path(root)
        self.errors = []
        self.counts = {
            "modules": 0,
            "catalog_apps": 0,
            "leaves": 0,
            "leaf_cases": 0,
            "packages": set(),
        }
        self.lists = {}
        self.repos = {}
        self.mirror = None
        self.repo_package_count = 0

    def error(self, message):
        self.errors.append(message)

    def read_package_list(self, filename):
        path = self.root / "install" / filename
        if not path.is_file():
            self.error(f"missing package list install/{filename}")
            return []
        entries = []
        seen = set()
        for lineno, raw in enumerate(path.read_text().splitlines(), 1):
            line = raw.split("#", 1)[0].strip()
            if not line:
                continue
            for token in line.split():
                if not PACKAGE_RE.match(token):
                    self.error(f"install/{filename}:{lineno}: invalid package name '{token}'")
                    continue
                if token in seen:
                    self.error(f"install/{filename}:{lineno}: duplicate package '{token}'")
                    continue
                seen.add(token)
                entries.append(token)
        self.lists[filename] = entries
        return entries

    def load_lists(self):
        required = [
            "tom-base.packages",
            "tom-aarch64.packages",
            "tom-x86_64-only.packages",
            *PLATFORM_LISTS.values(),
            "tom-hardware-candidates.packages",
            "tom-hardware-candidates-x86_64.packages",
            "tom-hardware-candidates-aarch64.packages",
            *MODULE_LISTS,
        ]
        for filename in required:
            self.read_package_list(filename)

        base = set(self.lists["tom-base.packages"])
        aarch64 = set(self.lists["tom-aarch64.packages"])
        candidates_general = set(self.lists["tom-hardware-candidates.packages"])
        candidates_x86 = set(self.lists["tom-hardware-candidates-x86_64.packages"])
        candidates_aarch64 = set(self.lists["tom-hardware-candidates-aarch64.packages"])
        skip = set(self.lists["tom-x86_64-only.packages"])

        core_families = {
            "tom-base.packages": base,
            "tom-aarch64.packages": aarch64,
            **{name: set(self.lists[name]) for name in PLATFORM_LISTS.values()},
        }
        family_names = list(core_families)
        for i, left in enumerate(family_names):
            for right in family_names[i + 1:]:
                overlap = core_families[left] & core_families[right]
                if overlap:
                    self.error(
                        f"conflicting package lists install/{left} and install/{right} share: "
                        + " ".join(sorted(overlap))
                    )

        candidate_lists = {
            "tom-hardware-candidates.packages": candidates_general,
            "tom-hardware-candidates-x86_64.packages": candidates_x86,
            "tom-hardware-candidates-aarch64.packages": candidates_aarch64,
        }
        candidate_names = list(candidate_lists)
        for i, left in enumerate(candidate_names):
            left_set = candidate_lists[left]
            for right in candidate_names[i + 1:]:
                overlap = left_set & candidate_lists[right]
                if overlap:
                    self.error("hardware candidate lists overlap: " + " ".join(sorted(overlap)))
            for family, family_set in core_families.items():
                conflict = left_set & family_set
                if conflict:
                    self.error(
                        f"conflict: install/{left} duplicates core/platform package(s) in install/{family}: "
                        + " ".join(sorted(conflict))
                    )

        missing_skip = skip - base
        if missing_skip:
            self.error(
                "tom-x86_64-only.packages names packages missing from tom-base.packages: "
                + " ".join(sorted(missing_skip))
            )

        module_sets = {name: set(self.lists[name]) for name in MODULE_LISTS}
        for left, left_set in module_sets.items():
            for family, family_set in core_families.items():
                conflict = left_set & family_set
                if conflict:
                    self.error(
                        f"conflict: install/{left} duplicates core/platform package(s) in install/{family}: "
                        + " ".join(sorted(conflict))
                    )
            for candidate_name in candidate_names:
                conflict = left_set & set(self.lists[candidate_name])
                if conflict:
                    self.error(
                        f"conflict: install/{left} duplicates hardware candidate package(s) in "
                        f"install/{candidate_name}: " + " ".join(sorted(conflict))
                    )
        for i, left in enumerate(MODULE_LISTS):
            for right in MODULE_LISTS[i + 1:]:
                conflict = module_sets[left] & module_sets[right]
                if conflict:
                    self.error(
                        f"conflict: install/{left} and install/{right} share: "
                        + " ".join(sorted(conflict))
                    )

    def universe(self, platform):
        names = set(self.lists["tom-base.packages"])
        if platform != "x86":
            names |= set(self.lists["tom-aarch64.packages"])
            names -= set(self.lists["tom-x86_64-only.packages"])
            names |= set(self.lists["tom-modules.packages"])
            names |= set(self.lists["tom-modules-aarch64.packages"])
        else:
            names |= set(self.lists["tom-modules.packages"])
            names |= set(self.lists["tom-modules-x86_64.packages"])
        if platform in PLATFORM_LISTS:
            names |= set(self.lists[PLATFORM_LISTS[platform]])
        names |= set(self.lists["tom-hardware-candidates.packages"])
        if platform != "x86":
            names |= set(self.lists["tom-hardware-candidates-aarch64.packages"])
        else:
            names |= set(self.lists["tom-hardware-candidates-x86_64.packages"])
        return names

    def default_names(self, platform):
        names = []
        sources = ["tom-base.packages"]
        if platform != "x86":
            sources.append("tom-aarch64.packages")
        if platform in PLATFORM_LISTS:
            sources.append(PLATFORM_LISTS[platform])
        skip = set()
        if platform != "x86":
            skip |= set(self.lists["tom-x86_64-only.packages"])
        if platform == "aarch64-apple":
            skip.add("tom-boot-secure")
        for source in sources:
            for name in self.lists[source]:
                if name in skip or name in names:
                    continue
                names.append(name)
        return names

    def parse_repo_desc(self, text):
        fields = {}
        key = None
        for raw in text.splitlines():
            line = raw.rstrip("\n")
            if line.startswith("%") and line.endswith("%") and len(line) > 2:
                key = line.strip("%")
                fields.setdefault(key, [])
            elif line == "":
                key = None
            elif key is not None:
                fields[key].append(line)
        return fields

    def load_repository(self, arch, db_path):
        db_path = Path(db_path)
        if not db_path.is_file():
            self.error(f"mirror repository {arch}: missing database {db_path.name}")
            return
        repo_dir = db_path.parent
        packages = {}
        try:
            with tarfile.open(db_path, "r:*") as archive:
                members = [m for m in archive.getmembers() if m.isfile() and m.name.endswith("/desc")]
                for member in sorted(members, key=lambda m: m.name):
                    handle = archive.extractfile(member)
                    if handle is None:
                        continue
                    text = handle.read().decode("utf-8", "replace")
                    fields = self.parse_repo_desc(text)
                    def one(key):
                        values = fields.get(key) or []
                        return values[0] if values else ""
                    name = one("NAME")
                    if not name:
                        self.error(f"mirror repository {arch}: {member.name} has no %NAME%")
                        continue
                    if name in packages:
                        self.error(f"mirror repository {arch}: duplicate package '{name}' in database")
                        continue
                    pkg = {
                        "name": name,
                        "version": one("VERSION"),
                        "arch": one("ARCH"),
                        "filename": one("FILENAME"),
                        "sha256": one("SHA256SUM"),
                        "depends": list(fields.get("DEPENDS") or []),
                        "provides": list(fields.get("PROVIDES") or []),
                        "conflicts": list(fields.get("CONFLICTS") or []),
                        "license": list(fields.get("LICENSE") or []),
                    }
                    packages[name] = pkg
                    if pkg["arch"] not in (arch, "any"):
                        self.error(
                            f"mirror repository {arch}: package '{name}' has incompatible arch '{pkg['arch']}'"
                        )
                    package_path = repo_dir / pkg["filename"]
                    if not pkg["filename"] or not package_path.is_file():
                        self.error(f"mirror repository {arch}: package '{name}' is missing file '{pkg['filename']}'")
                    elif pkg["sha256"]:
                        actual = hashlib.sha256(package_path.read_bytes()).hexdigest()
                        if actual != pkg["sha256"]:
                            self.error(
                                f"mirror repository {arch}: package '{name}' checksum does not match repository metadata"
                            )
        except (OSError, tarfile.TarError) as exc:
            self.error(f"mirror repository {arch}: cannot read database {db_path.name}: {exc}")
            return
        self.repos[arch] = {"dir": repo_dir, "packages": packages, "db": str(db_path)}
        self.repo_package_count += len(packages)

    def load_repositories(self, mirror):
        mirror = Path(mirror)
        self.mirror = mirror
        manifest = mirror / "mirror.json"
        dbs = {}
        if manifest.is_file():
            try:
                data = json.loads(manifest.read_text())
            except (OSError, json.JSONDecodeError) as exc:
                self.error(f"mirror.json: cannot parse: {exc}")
                return
            repositories = data.get("repositories")
            if not isinstance(repositories, dict):
                self.error("mirror.json: missing repositories object")
                return
            for arch, info in sorted(repositories.items()):
                if not isinstance(info, dict) or not isinstance(info.get("db"), str):
                    self.error(f"mirror.json: repository '{arch}' has no db path")
                    continue
                dbs[arch] = mirror / info["db"]
        else:
            for arch in ("x86_64", "aarch64"):
                db_path = mirror / arch / "tom.db"
                if db_path.exists():
                    dbs[arch] = db_path
        if not dbs:
            self.error(f"mirror metadata not found under {mirror}")
            return
        for arch, db_path in sorted(dbs.items()):
            if arch not in ("x86_64", "aarch64"):
                self.error(f"mirror.json: unknown architecture repository '{arch}'")
                continue
            self.load_repository(arch, db_path)

    def repo_arch_for(self, platform):
        return "x86_64" if platform == "x86" else "aarch64"

    def dependency_name(self, value):
        value = value.split(":", 1)[0].strip()
        value = value.split("|", 1)[0].strip()
        return re.split(r"[<>=]", value, maxsplit=1)[0].strip()

    def check_repo_requirements(self):
        if self.mirror is None or not self.repos:
            return
        for platform in PLATFORMS:
            arch = self.repo_arch_for(platform)
            repo = self.repos.get(arch)
            if not repo:
                self.error(f"platform {platform}: mirror has no {arch} repository")
                continue
            missing = sorted(
                p for p in self.universe(platform)
                if p not in repo["packages"] and p not in EXTERNAL_FALLBACKS
            )
            if missing:
                self.error(f"platform {platform}: missing from {arch} repository metadata: " + " ".join(missing))
        self.check_recipe_metadata()
        self.check_dependency_closure()

    def check_recipe_metadata(self):
        packages_dir = self.root / "packages"
        if not packages_dir.is_dir():
            return
        for path in sorted(packages_dir.glob("*/recipe.json")):
            rel = path.relative_to(self.root)
            try:
                recipe = json.loads(path.read_text())
            except (OSError, json.JSONDecodeError) as exc:
                self.error(f"{rel}: cannot parse recipe metadata: {exc}")
                continue
            if not isinstance(recipe, dict):
                self.error(f"{rel}: recipe metadata is not an object")
                continue
            name = recipe.get("name")
            if not isinstance(name, str) or not PACKAGE_RE.match(name):
                self.error(f"{rel}: invalid package name in recipe metadata")
                continue
            arches = recipe.get("arch") or []
            if not isinstance(arches, list) or not arches:
                self.error(f"{rel}: recipe arch must be a non-empty array")
                continue
            licenses = recipe.get("license") or []
            if recipe.get("sources"):
                # A repackaged download carries its authors' license.
                if not any(item in licenses for item in ("MIT", "OFL-1.1", "BSD-3-Clause")):
                    self.error(f"{rel}: recipe must declare the MIT, OFL-1.1 or BSD-3-Clause license")
            elif "MIT" not in licenses:
                self.error(f"{rel}: recipe must declare the MIT license")
            for arch, repo in sorted(self.repos.items()):
                if "any" not in arches and arch not in arches:
                    continue
                pkg = repo["packages"].get(name)
                if pkg is None:
                    self.error(f"recipe '{name}': missing from {arch} repository metadata")
                    continue
                for license_name in licenses:
                    if license_name not in (pkg.get("license") or []):
                        self.error(
                            f"recipe '{name}': {arch} repository metadata is missing the {license_name} license"
                        )
                for field in ("depends", "provides", "conflicts"):
                    expected = sorted(self.dependency_name(v) for v in (recipe.get(field) or []))
                    actual = sorted(self.dependency_name(v) for v in (pkg.get(field) or []))
                    if expected != actual:
                        self.error(
                            f"recipe '{name}': {field} metadata does not match {arch} repository "
                            f"(recipe: {expected}; repo: {actual})"
                        )

    def check_dependency_closure(self):
        for arch, repo in sorted(self.repos.items()):
            packages = repo["packages"]
            provides = {}
            for name, pkg in packages.items():
                provides.setdefault(name, set()).add(name)
                for value in pkg.get("provides") or []:
                    provided = self.dependency_name(value)
                    if provided:
                        provides.setdefault(provided, set()).add(name)
            platforms = [p for p in PLATFORMS if self.repo_arch_for(p) == arch]
            if not platforms:
                continue
            seed = set()
            for platform in platforms:
                seed |= self.universe(platform)
            # Recipes must resolve their own dependencies even if a package is
            # not referenced by a static list yet.
            packages_dir = self.root / "packages"
            if packages_dir.is_dir():
                for path in sorted(packages_dir.glob("*/recipe.json")):
                    try:
                        recipe = json.loads(path.read_text())
                    except (OSError, json.JSONDecodeError):
                        continue
                    arches = recipe.get("arch") or []
                    if isinstance(arches, list) and (arch in arches or "any" in arches):
                        seed.add(recipe.get("name"))
            closure = set()
            queue = []
            for name in sorted(seed):
                if name in packages:
                    closure.add(name)
                    queue.append(name)
            resolved_cache = {}
            while queue:
                name = queue.pop(0)
                pkg = packages[name]
                for raw_dep in pkg.get("depends") or []:
                    alternatives = [part.strip() for part in str(raw_dep).split("|") if part.strip()]
                    if not alternatives:
                        continue
                    resolved = []
                    for alt in alternatives:
                        dep = self.dependency_name(alt)
                        if dep in packages:
                            resolved.append(dep)
                        elif dep in provides:
                            resolved.append(sorted(provides[dep])[0])
                    if not resolved:
                        if all(
                            self.dependency_name(alt) in EXTERNAL_FALLBACKS
                            for alt in alternatives
                        ):
                            continue
                        self.error(
                            f"{arch} repository: package '{name}' depends on missing package '{raw_dep}'"
                        )
                        continue
                    resolved_cache[raw_dep] = resolved[0]
                    for dep_name in resolved:
                        if dep_name not in closure:
                            closure.add(dep_name)
                            queue.append(dep_name)
            # Conflicts against the resolved closure (by name or provides).
            for name in sorted(closure):
                pkg = packages.get(name)
                if not pkg:
                    continue
                for raw_conflict in pkg.get("conflicts") or []:
                    conflict = self.dependency_name(raw_conflict)
                    if not conflict:
                        continue
                    hit = set()
                    if conflict in closure:
                        hit.add(conflict)
                    for provided_by in provides.get(conflict, set()):
                        if provided_by in closure:
                            hit.add(provided_by)
                    hit.discard(name)
                    if hit:
                        self.error(
                            f"{arch} repository: package '{name}' conflicts with '{raw_conflict}' "
                            f"in the offline closure"
                        )

    def check_platforms(self):
        for platform in PLATFORMS:
            universe = self.universe(platform)
            self.counts["packages"] |= universe
            defaults = self.default_names(platform)
            missing = [p for p in defaults if p not in universe]
            if missing:
                self.error(f"platform {platform} defaults missing from offline carrier: " + " ".join(missing))
            if platform == "x86":
                leaked = set(self.lists["tom-hardware-candidates-aarch64.packages"]) & universe
                if leaked:
                    self.error("x86 offline carrier includes aarch64-only candidates: " + " ".join(sorted(leaked)))
                present = set(self.lists["tom-hardware-candidates-x86_64.packages"]) & universe
                missing = set(self.lists["tom-hardware-candidates-x86_64.packages"]) - present
                if missing:
                    self.error(
                        f"{platform} offline carrier is missing x86_64 candidates: " + " ".join(sorted(missing))
                    )
            else:
                leaked = set(self.lists["tom-hardware-candidates-x86_64.packages"]) & universe
                if leaked:
                    self.error(f"{platform} offline carrier includes x86_64-only candidates: " + " ".join(sorted(leaked)))
                present = set(self.lists["tom-hardware-candidates-aarch64.packages"]) & universe
                missing = set(self.lists["tom-hardware-candidates-aarch64.packages"]) - present
                if missing:
                    self.error(
                        f"{platform} offline carrier is missing aarch64 candidates: " + " ".join(sorted(missing))
                    )

    def check_requirement(self, package, source, platforms=PLATFORMS):
        if not PACKAGE_RE.match(package or ""):
            self.error(f"{source}: invalid package name '{package}'")
            return
        for platform in platforms:
            if package not in self.universe(platform):
                self.error(f"{source}: package '{package}' is not in the {platform} offline package index")
            if self.mirror is not None and self.repos:
                arch = self.repo_arch_for(platform)
                repo = self.repos.get(arch)
                if repo and package not in repo["packages"]:
                    self.error(
                        f"{source}: package '{package}' is missing from the {platform} ({arch}) repository metadata"
                    )

    def module_target_platforms(self, rel, data):
        arches = data.get("architectures")
        platforms = data.get("platforms")
        if arches is not None:
            if (not isinstance(arches, list) or not arches
                    or any(not isinstance(a, str) or not a for a in arches)):
                self.error(f"{rel}: architectures must be a non-empty array of strings")
                arches = None
            elif len(set(arches)) != len(arches):
                self.error(f"{rel}: architectures must not contain duplicates")
            else:
                bad = sorted(a for a in arches if a not in MODULE_ARCHES)
                if bad:
                    self.error(f"{rel}: unknown architecture(s): {', '.join(bad)}")
        if platforms is not None:
            if (not isinstance(platforms, list) or not platforms
                    or any(not isinstance(p, str) or not p for p in platforms)):
                self.error(f"{rel}: platforms must be a non-empty array of strings")
                platforms = None
            elif len(set(platforms)) != len(platforms):
                self.error(f"{rel}: platforms must not contain duplicates")
            else:
                bad = sorted(p for p in platforms if p not in PLATFORMS)
                if bad:
                    self.error(f"{rel}: unknown platform(s): {', '.join(bad)}")
        targets = list(PLATFORMS)
        if arches is not None and not any(a not in MODULE_ARCHES for a in arches):
            targets = [p for p in targets if PLATFORM_ARCH[p] in arches]
        if platforms is not None and not any(p not in PLATFORMS for p in platforms):
            targets = [p for p in targets if p in platforms]
        if arches is not None and platforms is not None:
            bad = sorted(
                p for p in platforms
                if p in PLATFORMS and p not in targets
            )
            if bad:
                self.error(
                    f"{rel}: platform(s) {', '.join(bad)} are not covered by architectures"
                )
        if not targets:
            self.error(f"{rel}: module supports no known platform/architecture")
            return []
        return targets

    def check_modules(self):
        modules_dir = self.root / "modules"
        manifests = sorted(modules_dir.glob("*/module.json")) if modules_dir.is_dir() else []
        for path in manifests:
            self.counts["modules"] += 1
            rel = path.relative_to(self.root)
            try:
                data = json.loads(path.read_text())
            except (OSError, json.JSONDecodeError) as exc:
                self.error(f"{rel}: cannot parse module manifest: {exc}")
                continue
            if not isinstance(data, dict):
                self.error(f"{rel}: module manifest is not an object")
                continue
            targets = self.module_target_platforms(rel, data)
            offline = data.get("offline", True)
            if offline is False:
                continue
            packages = list(data.get("packages", []) or [])
            for choice in (data.get("choices") or {}).values():
                for option in choice.get("options", []) or []:
                    packages.extend(option.get("packages", []) or [])
            for package in packages:
                if isinstance(package, str):
                    self.check_requirement(
                        package,
                        f"module '{data.get('id', path.parent.name)}'",
                        platforms=tuple(targets),
                    )
                else:
                    self.error(f"{rel}: invalid package entry {package!r}")

    def check_catalog(self):
        path = self.root / "catalog" / "index.json"
        if not path.is_file():
            self.error("missing catalog/index.json")
            return
        try:
            data = json.loads(path.read_text())
        except (OSError, json.JSONDecodeError) as exc:
            self.error(f"catalog/index.json: cannot parse: {exc}")
            return
        apps = data.get("apps", [])
        if not isinstance(apps, list):
            self.error("catalog/index.json: apps is not an array")
            return
        for app in apps:
            if not isinstance(app, dict):
                continue
            if app.get("offline") is not True:
                continue
            self.counts["catalog_apps"] += 1
            package = app.get("package")
            if not isinstance(package, str):
                self.error(f"catalog app '{app.get('id', '?')}': invalid package")
                continue
            self.check_requirement(package, f"catalog app '{app.get('id', '?')}'")

    def scan_leaf_text(self, text):
        normalized = text.replace("\\\n", " ")
        packages = []
        for lineno, raw in enumerate(normalized.splitlines(), 1):
            stripped = raw.lstrip()
            if stripped.startswith("#"):
                continue
            for match in re.finditer(r"\btom_hw_pkg_add\b([^\n]*)", raw):
                segment = match.group(1)
                for token in re.findall(r'"([^"]+)"|\'([^\']+)\'|([A-Za-z0-9@._+-]+)', segment):
                    value = next(x for x in token if x)
                    if value.startswith("-") or "$" in value or value in SHELL_KEYWORDS:
                        continue
                    if PACKAGE_RE.match(value):
                        packages.append(value)
            for match in re.finditer(r"\bpackages\+=\(([^)]*)\)", raw):
                for value in match.group(1).split():
                    value = value.strip("\"'")
                    if value.startswith("-") or "$" in value or value in SHELL_KEYWORDS:
                        continue
                    if PACKAGE_RE.match(value):
                        packages.append(value)
        return packages

    def check_leaves(self):
        hardware = self.root / "install" / "hardware"
        if not hardware.is_dir():
            self.error("missing install/hardware directory")
            return
        all_packages = set()
        for entries in self.lists.values():
            all_packages |= set(entries)
        for path in sorted(hardware.rglob("*.sh")):
            if path.name in ("all.sh", "lib.sh"):
                continue
            self.counts["leaves"] += 1
            rel = path.relative_to(self.root)
            for package in self.scan_leaf_text(path.read_text()):
                if package not in all_packages:
                    self.error(f"{rel}: leaf package '{package}' is missing from every offline package list")
        fixture = self.root / "testbed" / "fixtures" / "hardware" / "leaf-cases.json"
        if not fixture.is_file():
            return
        try:
            cases = json.loads(fixture.read_text()).get("cases", [])
        except (OSError, json.JSONDecodeError) as exc:
            self.error(f"leaf-cases.json: cannot parse: {exc}")
            return
        for case in cases:
            self.counts["leaf_cases"] += 1
            platform = infer_platform(case)
            calls = case.get("expected_pkg_calls", []) or []
            for call in calls:
                if not isinstance(call, str):
                    continue
                for package in call.split():
                    self.check_requirement(
                        package,
                        f"leaf fixture '{case.get('name', '?')}' ({case.get('leaf', '?')})",
                        platforms=(platform,),
                    )


def infer_platform(case):
    arch = case.get("arch", "aarch64")
    if arch not in ("aarch64", "arm64"):
        return "x86"
    compatible = case.get("proc_compatible") or []
    if isinstance(compatible, str):
        compatible = [compatible]
    for token in compatible:
        if token.startswith("apple,"):
            return "aarch64-apple"
    for token in compatible:
        if token.startswith("qcom,") and case.get("uefi"):
            return "aarch64-qualcomm"
    acpi = case.get("acpi") or []
    for entry in acpi:
        name = entry.get("name") if isinstance(entry, dict) else entry
        if isinstance(name, str) and name.startswith("NVDA0200:"):
            return "aarch64-n1x"
    for device in case.get("pci") or []:
        vendor = device.get("vendor")
        dev = device.get("device")
        if vendor == "0x10de" and dev in ("0x2e03", "0x2e06"):
            return "aarch64-n1x"
        if vendor == "0x10de" and dev == "0x2e12":
            return "aarch64-gb10"
    return "aarch64"


def main():
    args = sys.argv[1:]
    mirror = None
    root = None
    i = 0
    while i < len(args):
        arg = args[i]
        if arg == "--mirror":
            if i + 1 >= len(args):
                print("usage: package-closure.py <project-root> [--mirror DIR]", file=sys.stderr)
                return 2
            mirror = args[i + 1]
            i += 2
        elif arg.startswith("-"):
            print("usage: package-closure.py <project-root> [--mirror DIR]", file=sys.stderr)
            return 2
        elif root is None:
            root = arg
            i += 1
        else:
            print("usage: package-closure.py <project-root> [--mirror DIR]", file=sys.stderr)
            return 2
    if root is None:
        print("usage: package-closure.py <project-root> [--mirror DIR]", file=sys.stderr)
        return 2
    checker = Checker(root)
    checker.load_lists()
    if mirror is not None:
        checker.load_repositories(mirror)
    if not checker.errors:
        checker.check_platforms()
        if mirror is not None:
            checker.check_repo_requirements()
        checker.check_modules()
        checker.check_catalog()
        checker.check_leaves()
    if checker.errors:
        for message in checker.errors:
            print(f"not ok - closure: {message}", file=sys.stderr)
        return 1
    summary = (
        "ok - offline package closure: "
        f"{len(checker.counts['packages'])} carrier packages across {len(PLATFORMS)} platforms, "
        f"{checker.counts['modules']} offline module manifests, "
        f"{checker.counts['catalog_apps']} offline catalog apps, "
        f"{checker.counts['leaves']} leaf scripts, "
        f"{checker.counts['leaf_cases']} leaf fixture cases"
    )
    if mirror is not None:
        summary += (
            f"; mirror metadata: {len(checker.repos)} repositories, "
            f"{checker.repo_package_count} packages, dependency closure resolved"
        )
    print(summary)
    return 0


if __name__ == "__main__":
    sys.exit(main())
