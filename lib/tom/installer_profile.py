#!/usr/bin/env python3
"""Installer profile skeleton: Recommended, Custom and Full.

Profiles live in install/profiles/<id>.json and describe module selection:
  recommended  core only, no modules selectable
  custom       explicit module ids chosen by the user (none by default)
  full         every standard offline (non-hidden) module preselected

`tom-installer-profile --resolve` resolves module requirements/provides and
conflicts offline from modules/*/module.json and emits deterministic JSON for
the installer/root builder. No network or package manager is used.
"""

import argparse
import json
import os
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import i18n  # noqa: E402

PROFILE_SELECTIONS = ("none", "explicit", "all-offline")
PROFILE_IDS = ("recommended", "custom", "full")
MODULE_ID_RE = re.compile(r"^[a-z0-9][a-z0-9.-]*$")
MODULE_ARCHES = ("x86_64", "aarch64")
MODULE_PLATFORMS = (
    "x86", "aarch64", "aarch64-apple", "aarch64-qualcomm", "aarch64-n1x", "aarch64-gb10",
)
PLATFORM_ARCH = {
    "x86": "x86_64",
    "aarch64": "aarch64",
    "aarch64-apple": "aarch64",
    "aarch64-qualcomm": "aarch64",
    "aarch64-n1x": "aarch64",
    "aarch64-gb10": "aarch64",
}


class ProfileError(Exception):
    pass


def translate(key, **values):
    """Translate a user-facing installer profile string, English on failure."""
    try:
        text, _, _ = i18n.translate(key, values)
        return text
    except i18n.I18nError:
        return key


def localized_profile(profile):
    """Profile copy with translated display name and description."""
    copy = dict(profile)
    copy["name"] = translate(f"installer.profile.{profile['id']}.name") if profile["id"] in PROFILE_IDS else profile["name"]
    copy["description"] = (
        translate(f"installer.profile.{profile['id']}.description")
        if profile["id"] in PROFILE_IDS
        else profile["description"]
    )
    return copy


def repo_root():
    return Path(__file__).resolve().parents[2]


def profiles_dir(root):
    override = os.environ.get("TOM_PROFILES_DIR")
    if override:
        return Path(override)
    return Path(root) / "install" / "profiles"


def modules_dir(root):
    override = os.environ.get("TOM_MODULES_DIR")
    if override:
        return Path(override)
    return Path(root) / "modules"


def load_profile(root, profile_id):
    if not MODULE_ID_RE.match(profile_id or ""):
        raise ProfileError(f"invalid profile id: {profile_id!r}")
    path = profiles_dir(root) / f"{profile_id}.json"
    if not path.is_file():
        raise ProfileError(f"unknown installer profile: {profile_id}")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ProfileError(f"cannot parse {path.name}: {exc}")
    if not isinstance(data, dict):
        raise ProfileError(f"{path.name}: profile must be a JSON object")
    if data.get("format") != 1:
        raise ProfileError(f"{path.name}: format must be 1")
    if data.get("id") != profile_id:
        raise ProfileError(f"{path.name}: id does not match filename")
    for key in ("name", "description"):
        if not isinstance(data.get(key), str) or not data[key].strip():
            raise ProfileError(f"{path.name}: missing {key}")
    selection = data.get("module_selection")
    if selection not in PROFILE_SELECTIONS:
        raise ProfileError(f"{path.name}: module_selection must be one of {', '.join(PROFILE_SELECTIONS)}")
    exclude = data.get("exclude", [])
    if not isinstance(exclude, list) or any(not isinstance(item, str) for item in exclude):
        raise ProfileError(f"{path.name}: exclude must be a list of module ids")
    if not isinstance(data.get("default", False), bool):
        raise ProfileError(f"{path.name}: default must be a boolean")
    return data


def list_profiles(root):
    directory = profiles_dir(root)
    profiles = []
    if directory.is_dir():
        for path in sorted(directory.glob("*.json"), key=lambda p: p.name):
            if path.name == "schema.json":
                continue
            profiles.append(load_profile(root, path.stem))
    return profiles


def parse_module_restriction(data, path, field, allowed):
    value = data.get(field)
    if value is None:
        return []
    if (not isinstance(value, list) or not value
            or any(not isinstance(item, str) or item not in allowed for item in value)
            or len(set(value)) != len(value)):
        raise ProfileError(
            f"{path}: {field} must be a non-empty array of unique values from {', '.join(allowed)}"
        )
    return list(value)


def load_modules(root):
    directory = modules_dir(root)
    modules = {}
    if not directory.is_dir():
        return modules
    for path in sorted(directory.glob("*/module.json"), key=lambda p: p.parent.name):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            raise ProfileError(f"cannot parse {path}: {exc}")
        if not isinstance(data, dict):
            raise ProfileError(f"{path}: module manifest must be an object")
        module_id = data.get("id")
        if not isinstance(module_id, str) or not MODULE_ID_RE.match(module_id):
            raise ProfileError(f"{path}: invalid module id")
        if module_id != path.parent.name:
            raise ProfileError(f"{path}: id does not match directory")
        packages = data.get("packages", [])
        if not isinstance(packages, list) or any(not isinstance(p, str) or not p for p in packages):
            raise ProfileError(f"{path}: packages must be a string array")
        for field in ("requires", "provides", "conflicts"):
            value = data.get(field, [])
            if not isinstance(value, list) or any(not isinstance(v, str) for v in value):
                raise ProfileError(f"{path}: {field} must be a string array")
        architectures = parse_module_restriction(data, path, "architectures", MODULE_ARCHES)
        platforms = parse_module_restriction(data, path, "platforms", MODULE_PLATFORMS)
        if architectures and platforms:
            bad = sorted(p for p in platforms if PLATFORM_ARCH[p] not in architectures)
            if bad:
                raise ProfileError(
                    f"{path}: platforms {', '.join(bad)} are not covered by architectures"
                )
        services = data.get("services", {})
        if not isinstance(services, dict) or any(
                not isinstance(services.get(key, []), list) for key in ("enable", "disable")):
            raise ProfileError(f"{path}: services must hold enable and disable arrays")
        modules[module_id] = {
            "id": module_id,
            "name": data.get("name", module_id),
            "packages": list(packages),
            "fragments": list(data.get("fragments", [])),
            "services": {key: list(services.get(key, [])) for key in ("enable", "disable")},
            "install_hooks": [h.get("script") for h in data.get("hooks", []) if h.get("event") == "install"],
            "requires": list(data.get("requires", [])),
            "provides": list(data.get("provides", [])),
            "conflicts": list(data.get("conflicts", [])),
            "architectures": architectures,
            "platforms": platforms,
            "offline": data.get("offline", True) is not False,
            "hidden": data.get("hidden", False) is True,
        }
    return modules


def module_compatible(module, arch=None, platform=None):
    if arch is not None and module["architectures"] and arch not in module["architectures"]:
        return False
    if platform is not None:
        if module["platforms"] and platform not in module["platforms"]:
            return False
        if module["architectures"] and PLATFORM_ARCH[platform] not in module["architectures"]:
            return False
    return True


def _resolve_closure(modules, selected_ids):
    selected = []
    selected_set = set()
    stack = []

    def add(module_id, reason="selected"):
        if module_id in selected_set:
            return
        if module_id in stack:
            raise ProfileError(f"module dependency cycle: {' -> '.join(stack + [module_id])}")
        if module_id not in modules:
            raise ProfileError(f"unknown module{reason}: {module_id}")
        module = modules[module_id]
        if not module["offline"]:
            raise ProfileError(f"module '{module_id}' is not available offline")
        stack.append(module_id)
        for requirement in module["requires"]:
            if requirement in modules:
                add(requirement, f" required by '{module_id}'")
                continue
            providers = sorted(
                m["id"] for m in modules.values()
                if m["id"] != module_id and requirement in m.get("provides", [])
            )
            if not providers:
                raise ProfileError(
                    f"module '{module_id}' requires '{requirement}', which no offline module provides"
                )
            if len(providers) > 1:
                active = [p for p in providers if p in selected_set]
                if len(active) == 1:
                    add(active[0], f" required by '{module_id}'")
                else:
                    raise ProfileError(
                        f"module '{module_id}' requires '{requirement}' with ambiguous providers: "
                        + ", ".join(providers)
                    )
            else:
                add(providers[0], f" required by '{module_id}'")
        stack.pop()
        if module_id not in selected_set:
            selected_set.add(module_id)
            selected.append(module_id)

    for module_id in selected_ids:
        add(module_id)

    # Conflicts by module id and provided capability.
    for module_id in selected:
        module = modules[module_id]
        for other_id in selected:
            if other_id == module_id:
                continue
            other = modules[other_id]
            if other_id in module["conflicts"]:
                raise ProfileError(f"module '{module_id}' conflicts with '{other_id}'")
            for cap in other["provides"]:
                if cap in module["conflicts"]:
                    raise ProfileError(
                        f"module '{module_id}' conflicts with '{other_id}' (provides {cap})"
                    )
    return sorted(selected)


def _drop_unavailable(modules, selected_ids, unavailable):
    """Split off modules that lack packages themselves or through a requirement."""
    kept, skipped = [], {}
    for module_id in selected_ids:
        lacking = sorted({
            name for needed in _resolve_closure(modules, [module_id])
            for name in unavailable.get(needed, ())
        })
        if lacking:
            skipped[module_id] = lacking
        else:
            kept.append(module_id)
    return kept, skipped


def resolve(root, profile_id, explicit_modules=None, arch=None, platform=None, unavailable=None, extra=()):
    """Resolve a profile to its modules and their packages.

    `unavailable` maps modules to the packages the offline mirror lacks. The
    Full profile leaves such modules out and lists them in `skipped_modules`;
    choosing one explicitly is an error. `extra` are modules that another choice
    of the installer brings, whatever the profile.
    """
    unavailable = unavailable or {}
    skipped = {}
    profile = load_profile(root, profile_id)
    if arch is not None and arch not in MODULE_ARCHES:
        raise ProfileError(f"unknown architecture: {arch}")
    if platform is not None and platform not in MODULE_PLATFORMS:
        raise ProfileError(f"unknown platform: {platform}")
    if arch is not None and platform is not None:
        if PLATFORM_ARCH[platform] != arch:
            raise ProfileError(
                f"platform '{platform}' uses {PLATFORM_ARCH[platform]}, not {arch}"
            )
    all_modules = load_modules(root)
    modules = {
        module_id: module
        for module_id, module in all_modules.items()
        if module_compatible(module, arch=arch, platform=platform)
    }
    explicit_modules = list(explicit_modules or [])
    selection = profile["module_selection"]
    if selection == "none":
        if explicit_modules:
            raise ProfileError(f"profile '{profile_id}' selects no modules")
        selected_ids = []
    elif selection == "all-offline":
        if explicit_modules:
            raise ProfileError(f"profile '{profile_id}' selects all offline modules; do not pass --module")
        selected_ids = sorted(
            m["id"] for m in modules.values()
            if m["offline"] and not m["hidden"] and m["id"] not in profile.get("exclude", [])
        )
        selected_ids, skipped = _drop_unavailable(modules, selected_ids, unavailable)
    else:
        for module_id in explicit_modules:
            if module_id not in all_modules:
                raise ProfileError(f"unknown module: {module_id}")
            if all_modules[module_id]["hidden"]:
                raise ProfileError(f"module '{module_id}' is hidden and cannot be selected")
            if module_id not in modules:
                target = f"platform {platform}" if platform else f"architecture {arch}"
                raise ProfileError(
                    f"module '{module_id}' is not available for this {target}"
                )
        selected_ids = explicit_modules
    for module_id in extra:
        if module_id not in modules:
            raise ProfileError(f"module '{module_id}' is not available")
        if module_id not in selected_ids:
            selected_ids = [*selected_ids, module_id]
    resolved = _resolve_closure(modules, selected_ids)
    for module_id in resolved:
        if module_id in unavailable:
            raise ProfileError(
                f"module '{module_id}' needs package(s) missing from the offline mirror: "
                + ", ".join(unavailable[module_id]))
    packages = sorted({pkg for module_id in resolved for pkg in modules[module_id]["packages"]})
    return {
        "format": 1,
        "profile": profile_id,
        "name": profile["name"],
        "description": profile["description"],
        "default": bool(profile.get("default", False)),
        "selected_modules": sorted(set(selected_ids)),
        "modules": resolved,
        "module_packages": packages,
        "skipped_modules": skipped,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="tom-installer-profile",
        description="Inspect and resolve Tom installer profiles (Recommended/Custom/Full).",
    )
    parser.add_argument("--list", action="store_true", help="list profiles")
    parser.add_argument("--show", metavar="ID", help="show one profile definition as JSON")
    parser.add_argument("--resolve", metavar="ID", help="resolve profile modules/packages as JSON")
    parser.add_argument("--module", action="append", default=[], help="explicit module for Custom profile")
    parser.add_argument("--arch", choices=MODULE_ARCHES, help="filter modules for this architecture")
    parser.add_argument("--platform", choices=MODULE_PLATFORMS, help="filter modules for this platform")
    parser.add_argument("--check", action="store_true", help="validate profiles and module manifests")
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    root = repo_root()
    try:
        if args.check:
            profiles = list_profiles(root)
            if not profiles:
                raise ProfileError("no installer profiles found")
            modules = load_modules(root)
            for profile in profiles:
                resolve(root, profile["id"], [])
            print(translate("installer.check.ok", profiles=len(profiles), modules=len(modules)))
            return 0
        if args.list:
            for raw in list_profiles(root):
                profile = localized_profile(raw)
                print(f"{profile['id']}\t{profile['name']}\t{profile['module_selection']}")
            return 0
        if args.show:
            print(json.dumps(load_profile(root, args.show), indent=2, sort_keys=True))
            return 0
        if args.resolve:
            print(json.dumps(
                resolve(root, args.resolve, args.module, arch=args.arch, platform=args.platform),
                indent=2, sort_keys=True,
            ))
            return 0
    except ProfileError as exc:
        print(f"tom-installer-profile: {exc}", file=sys.stderr)
        return 1
    parser.print_help(sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
