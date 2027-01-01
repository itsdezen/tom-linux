#!/usr/bin/env python3
"""Render and validate Tom's metadata-driven Arch package recipes.

Each package lives in packages/<name>/recipe.json. The committed PKGBUILD is
generated from that metadata so repository tooling and Arch makepkg always see
the same fields; `tom-package-render --check` verifies they have not drifted.
"""

import json
import re
import sys
from pathlib import Path

PACKAGE_RE = re.compile(r"^[a-z0-9][a-z0-9@._+-]*$")
ARCHES = ("any", "x86_64", "aarch64")
REQUIRED = (
    "name", "pkgrel", "description", "url", "arch", "license",
    "depends", "provides", "conflicts",
)


def fail(message):
    print(f"tom-package-render: {message}", file=sys.stderr)
    return 1


def normalize_version(value):
    """The pkgver of a version. A prerelease loses its hyphen, not for a dot:
    pacman sorts 0.1.0rc1 before 0.1.0, but 0.1.0.rc1 after it."""
    version = re.sub(r"[^A-Za-z0-9._+]", ".", value.strip().replace("-", "", 1))
    version = re.sub(r"\.+", ".", version).strip(".")
    return version or "0"


def shell_quote(value):
    return "'" + str(value).replace("'", "'\\''") + "'"


def array_value(values):
    return "(" + " ".join(shell_quote(v) for v in values) + ")"


def validate_names(values, source, allow_options=False):
    errors = []
    for value in values:
        if not isinstance(value, str) or not value:
            errors.append(f"{source}: entries must be non-empty strings")
            continue
        name = value.split(":", 1)[0] if allow_options else value
        if allow_options and ":" in value:
            # optdepends allow "name: reason"
            pass
        name = re.split(r"[<>=]", name, maxsplit=1)[0]
        if not PACKAGE_RE.match(name):
            errors.append(f"{source}: invalid package name '{value}'")
    return errors


def load_recipe(repo, package):
    path = repo / "packages" / package / "recipe.json"
    if not path.is_file():
        raise ValueError(f"missing recipe: packages/{package}/recipe.json")
    try:
        data = json.loads(path.read_text())
    except (OSError, json.JSONDecodeError) as exc:
        raise ValueError(f"cannot parse packages/{package}/recipe.json: {exc}")
    if not isinstance(data, dict):
        raise ValueError(f"packages/{package}/recipe.json is not an object")
    errors = []
    for key in REQUIRED:
        if key not in data:
            errors.append(f"missing required field '{key}'")
    if errors:
        raise ValueError(f"packages/{package}/recipe.json: " + "; ".join(errors))
    if data["name"] != package:
        errors.append(f"name '{data['name']}' does not match directory '{package}'")
    if not PACKAGE_RE.match(str(data["name"])):
        errors.append(f"invalid package name '{data['name']}'")
    if not isinstance(data["pkgrel"], int) or data["pkgrel"] < 1:
        errors.append("pkgrel must be a positive integer")
    if not isinstance(data["description"], str) or not data["description"].strip():
        errors.append("description must be non-empty")
    elif len(data["description"]) > 400:
        errors.append("description is longer than 400 characters")
    if not isinstance(data["url"], str) or not data["url"].startswith("https://"):
        errors.append("url must be an https URL")
    arch = data["arch"]
    if not isinstance(arch, list) or not arch or any(a not in ARCHES for a in arch):
        errors.append("arch must list any/x86_64/aarch64")
    license_values = data["license"]
    sources = data.get("sources", [])
    if not isinstance(sources, list) or any(
            not isinstance(item, dict) or set(item) != {"url", "sha256"}
            or not re.match(r"^https://[A-Za-z0-9./_-]+$", str(item["url"]))
            or not re.match(r"^[0-9a-f]{64}$", str(item["sha256"])) for item in sources):
        errors.append("sources must list https urls with their sha256")
    # Tom's own packages are MIT. One that repackages the work of others, which
    # is downloaded and never part of this repository, carries its license too.
    if not sources:
        if license_values != ["MIT"]:
            errors.append("license must be ['MIT'], or ['MIT'], ['OFL-1.1'] / ['MIT', 'BSD-3-Clause'] with sources")
    elif license_values not in (["MIT"], ["OFL-1.1"], ["MIT", "BSD-3-Clause"]):
        errors.append("license must be ['MIT'], or ['MIT'], ['OFL-1.1'] / ['MIT', 'BSD-3-Clause'] with sources")
    for key in ("depends", "provides", "conflicts"):
        values = data[key]
        if not isinstance(values, list):
            errors.append(f"{key} must be an array")
            continue
        errors.extend(validate_names(values, key))
        if len(values) != len(set(values)):
            errors.append(f"{key} has duplicate entries")
    if isinstance(data["provides"], list) and isinstance(data["conflicts"], list):
        if set(data["provides"]) & set(data["conflicts"]):
            errors.append("a package cannot both provide and conflict with the same value")
        if package in data["conflicts"]:
            errors.append("a package cannot conflict with itself")
    if "optdepends" in data:
        if not isinstance(data["optdepends"], list):
            errors.append("optdepends must be an array")
        else:
            for item in data["optdepends"]:
                if not isinstance(item, str) or ":" not in item:
                    errors.append("optdepends entries must look like 'package: reason'")
                else:
                    name = item.split(":", 1)[0].strip()
                    if not PACKAGE_RE.match(name):
                        errors.append(f"invalid optdepends package '{name}'")
    if "install" in data:
        install = data["install"]
        if not isinstance(install, str) or not install.endswith(".install") or "/" in install:
            errors.append("install must name a .install file in the package directory")
        elif not (repo / "packages" / package / install).is_file():
            errors.append(f"install file packages/{package}/{install} is missing")
    if "build" in data:
        build = data["build"]
        if not isinstance(build, str) or not build.endswith(".sh") or "/" in build:
            errors.append("build must name a .sh file in the package directory")
        elif not (repo / "packages" / package / build).is_file():
            errors.append(f"build script packages/{package}/{build} is missing")
        elif not sources:
            errors.append("build needs sources to build from")
    if errors:
        raise ValueError(f"packages/{package}/recipe.json: " + "; ".join(errors))
    return data


def package_names(repo):
    packages_dir = repo / "packages"
    if not packages_dir.is_dir():
        return []
    return sorted(
        path.parent.name
        for path in packages_dir.glob("*/recipe.json")
        if path.is_file()
    )


def render_pkgbuild(repo, package):
    recipe = load_recipe(repo, package)
    version_file = repo / "VERSION"
    if not version_file.is_file():
        raise ValueError("missing VERSION")
    pkgver = normalize_version(version_file.read_text())
    lines = [
        f"# Generated by bin/tom-package-render from packages/{package}/recipe.json.",
        "# Edit the recipe metadata and regenerate; do not edit this file by hand.",
        f"pkgname={recipe['name']}",
        f"pkgver={pkgver}",
        f"pkgrel={recipe['pkgrel']}",
        f"pkgdesc={shell_quote(recipe['description'])}",
        f"arch={array_value(recipe['arch'])}",
        f"url={shell_quote(recipe['url'])}",
        f"license={array_value(recipe['license'])}",
        f"depends={array_value(recipe['depends'])}",
        f"provides={array_value(recipe['provides'])}",
        f"conflicts={array_value(recipe['conflicts'])}",
    ]
    if recipe.get("optdepends"):
        lines.append(f"optdepends={array_value(recipe['optdepends'])}")
    if recipe.get("install"):
        lines.append(f"install={shell_quote(recipe['install'])}")
    sources = recipe.get("sources", [])
    lines += [
        "options=('!strip' '!debug')",
        "source=(" + " ".join(['"tom-linux-${pkgver}.tar.gz"', *(
            shell_quote(item["url"]) for item in sources)]) + ")",
        f"sha256sums={array_value(['SKIP', *(item['sha256'] for item in sources)])}",
    ]
    if recipe.get("build"):
        lines += [
            "",
            "build() {",
            '  local src="$srcdir/tom-linux-${pkgver}"',
            f'  bash "$src/packages/{package}/{recipe["build"]}" "$srcdir"',
            "}",
        ]
    lines += [
        "",
        "package() {",
        '  local src="$srcdir/tom-linux-${pkgver}"',
        f'  bash "$src/packages/install-files.sh" {recipe["name"]} "$pkgdir" "$src"' + (' "$srcdir"' if sources else ""),
        "}",
        "",
    ]
    return "\n".join(lines)


def verify_install_script(repo, package):
    script = repo / "packages" / "install-files.sh"
    if not script.is_file():
        return f"missing packages/install-files.sh"
    text = script.read_text()
    if f"  {package})" not in text and f"    {package})" not in text:
        return f"packages/install-files.sh has no case for {package}"
    return None


def selected_packages(repo, args):
    known = package_names(repo)
    if not known:
        raise ValueError("no packages/*/recipe.json found")
    if not args:
        return known
    unknown = [a for a in args if a not in known]
    if unknown:
        raise ValueError("unknown package recipe(s): " + ", ".join(unknown))
    return args


def main(argv):
    if len(argv) < 2:
        print("usage: package_recipe.py <repo-root> [--check|--stdout] [package...]", file=sys.stderr)
        return 2
    repo = Path(argv[1]).resolve()
    check = False
    to_stdout = False
    packages = []
    for arg in argv[2:]:
        if arg == "--check":
            check = True
        elif arg == "--stdout":
            to_stdout = True
        elif arg in ("-h", "--help"):
            print("usage: tom-package-render [--check|--stdout] [package...]")
            return 0
        elif arg.startswith("-"):
            return fail(f"unknown option: {arg}")
        else:
            packages.append(arg)
    if check and to_stdout:
        return fail("--check and --stdout cannot be combined")
    try:
        names = selected_packages(repo, packages)
        rendered = {}
        for name in names:
            missing = verify_install_script(repo, name)
            if missing:
                raise ValueError(f"packages/{name}: {missing}")
            rendered[name] = render_pkgbuild(repo, name)
    except ValueError as exc:
        return fail(str(exc))

    if to_stdout:
        if len(names) != 1:
            return fail("--stdout requires exactly one package")
        sys.stdout.write(rendered[names[0]])
        return 0

    if check:
        status = 0
        for name in names:
            path = repo / "packages" / name / "PKGBUILD"
            if not path.is_file():
                print(f"not ok - packages/{name}/PKGBUILD is missing", file=sys.stderr)
                status = 1
            elif path.read_text() != rendered[name]:
                print(
                    f"not ok - packages/{name}/PKGBUILD is out of sync; run: bin/tom-package-render {name}",
                    file=sys.stderr,
                )
                status = 1
            else:
                print(f"ok - packages/{name}/PKGBUILD matches recipe.json")
        return status

    for name in names:
        path = repo / "packages" / name / "PKGBUILD"
        path.write_text(rendered[name])
        print(f"rendered packages/{name}/PKGBUILD")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
