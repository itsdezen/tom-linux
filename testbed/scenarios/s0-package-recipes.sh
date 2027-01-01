#!/bin/bash
# S0 (package recipes) — recipe metadata/PKGBUILD sync, MIT/license hygiene,
# install-files ownership map, wrappers, units/hooks/desktop entry and the
# package build tool's no-makepkg dry-run. No makepkg/network is invoked.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

REQUIRED_PACKAGES=(tom tom-settings tom-desktop tom-hw tom-cursors tom-keyring tom-boot)
APPLE_PACKAGES=(tom-apple tom-apple-boot)
META_PACKAGES=(tom-platform-x86 tom-platform-aarch64 tom-platform-aarch64-apple)
KDF_META_PACKAGES=(
  tom-kernel-x86 tom-kernel-aarch64 tom-kernel-aarch64-apple
  tom-drivers-x86 tom-drivers-aarch64 tom-drivers-aarch64-apple
  tom-firmware-x86 tom-firmware-aarch64 tom-firmware-aarch64-apple
)
CONTRACT_PACKAGES=(linux-tom tom-boot-secure)
ALL_META_PACKAGES=("${META_PACKAGES[@]}" "${KDF_META_PACKAGES[@]}")
ALL_PACKAGES=("${REQUIRED_PACKAGES[@]}" "${APPLE_PACKAGES[@]}" "${META_PACKAGES[@]}" "${KDF_META_PACKAGES[@]}" "${CONTRACT_PACKAGES[@]}")

assert_file "$PROJECT_ROOT/packages/install-files.sh"
assert_file "$PROJECT_ROOT/docs/architecture.md"
for tool in bin/tom-package-render bin/tom-package-build; do
  assert_file "$PROJECT_ROOT/$tool"
  [[ -x $PROJECT_ROOT/$tool ]] || fail "$tool is not executable"
done
for pkg in "${ALL_PACKAGES[@]}"; do
  assert_file "$PROJECT_ROOT/packages/$pkg/recipe.json"
  assert_file "$PROJECT_ROOT/packages/$pkg/PKGBUILD"
done
pass "package recipes and tools are present"

# Generated PKGBUILDs must match recipe metadata.
out=$("$PROJECT_ROOT/bin/tom-package-render" --check)
assert_contains "$out" "ok - packages/tom-settings/PKGBUILD matches recipe.json" "render check"
assert_contains "$out" "ok - packages/tom-boot/PKGBUILD matches recipe.json" "render check"
pass "all committed PKGBUILDs match recipe.json"

# Recipe metadata contract: MIT core only, complete fields, safe names,
# valid dependency/provide/conflict sets, install scriptlet exists.
python3 - "$PROJECT_ROOT" "${REQUIRED_PACKAGES[@]}" <<'PY'
import json, re, sys
from pathlib import Path
root = Path(sys.argv[1])
required = sys.argv[2:]
pkg_re = re.compile(r"^[a-z0-9][a-z0-9@._+-]*$")
for name in required:
    path = root / "packages" / name / "recipe.json"
    data = json.loads(path.read_text())
    assert data["name"] == name, f"{name}: name mismatch"
    assert isinstance(data["pkgrel"], int) and data["pkgrel"] >= 1, f"{name}: pkgrel"
    assert data["license"] == ["MIT"], f"{name}: core recipe must be MIT only"
    assert data["arch"] == ["any"], f"{name}: expected architecture-neutral package"
    assert data["url"].startswith("https://"), f"{name}: url"
    for field in ("depends", "provides", "conflicts"):
        values = data[field]
        assert isinstance(values, list) and values, f"{name}: {field} must be non-empty"
        for value in values:
            token = value.split(":", 1)[0]
            assert pkg_re.match(token), f"{name}: invalid {field} entry {value}"
        assert len(values) == len(set(values)), f"{name}: duplicate {field}"
    assert not (set(data["provides"]) & set(data["conflicts"])), f"{name}: provides/conflicts overlap"
    assert name not in data["conflicts"], f"{name}: self conflict"
    if "install" in data:
        assert (root / "packages" / name / data["install"]).is_file(), f"{name}: missing install file"
    pkgbuild = (root / "packages" / name / "PKGBUILD").read_text()
    for needle in (
        f"pkgname={name}", "license=('MIT')", "source=(\"tom-linux-${pkgver}.tar.gz\")",
        "sha256sums=('SKIP')", f'packages/install-files.sh" {name} "$pkgdir"',
        "provides=(", "conflicts=(", "depends=(",
    ):
        assert needle in pkgbuild, f"{name}: PKGBUILD missing {needle}"
print("ok - recipe metadata fields, MIT license, dependencies and PKGBUILD markers")
PY
pass "recipe metadata validates and every recipe carries MIT and real Arch fields"

python3 - "$PROJECT_ROOT" "${APPLE_PACKAGES[@]}" <<'PYAPPLE'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
for name in sys.argv[2:]:
    data = json.loads((root / "packages" / name / "recipe.json").read_text())
    assert data["name"] == name and data["license"] == ["MIT"]
    assert data["arch"] == ["aarch64"], f"{name}: Apple platform package must be aarch64"
    assert data["depends"] and data["provides"] and data["conflicts"]
    pkgbuild = (root / "packages" / name / "PKGBUILD").read_text()
    assert "arch=('aarch64')" in pkgbuild
    assert f'packages/install-files.sh" {name} "$pkgdir"' in pkgbuild
print("ok - Apple platform recipes are MIT/aarch64 and rendered")
PYAPPLE
pass "Apple platform package recipes validate as MIT/aarch64"

# Platform profile meta recipes are real dependency-only Arch recipes: exact
# architecture set, exact documented default dependencies, MIT license, no
# payload beyond the license, and never part of the minimal default lists.
python3 - "$PROJECT_ROOT" "$TMP" <<'PYMETA'
import json, subprocess, sys
from pathlib import Path
root = Path(sys.argv[1])
tmp = Path(sys.argv[2])
profiles = {
    "tom-platform-x86": ("x86", "x86_64"),
    "tom-platform-aarch64": ("aarch64", "aarch64"),
    "tom-platform-aarch64-apple": ("aarch64-apple", "aarch64"),
}
for name, (platform, arch) in profiles.items():
    data = json.loads((root / "packages" / name / "recipe.json").read_text())
    assert data["name"] == name and data["arch"] == [arch], (name, data["arch"])
    assert data["license"] == ["MIT"], name
    assert data["provides"] and data["conflicts"], name
    defaults = subprocess.check_output(
        [str(root / "bin" / "tom-pkg-defaults"), platform], text=True
    ).splitlines()
    assert len(data["depends"]) == len(set(data["depends"])), f"{name}: duplicate depends"
    assert set(data["depends"]) == set(defaults), f"{name}: depends differ from {platform} defaults"
    assert name not in defaults
    pkgbuild = (root / "packages" / name / "PKGBUILD").read_text()
    assert f"pkgname={name}" in pkgbuild and f"arch=('{arch}')" in pkgbuild
    assert "license=('MIT')" in pkgbuild
    assert f'packages/install-files.sh" {name} "$pkgdir"' in pkgbuild
    assert not list((root / "packages" / name).glob("*.desktop")), f"{name}: placeholder desktop entry"
    for path in (root / "packages" / name).iterdir():
        if path.name in ("PKGBUILD", "recipe.json"):
            continue
        raise SystemExit(f"{name}: unexpected package payload {path.name}")
    # install-files.sh installs only the MIT license for a meta package.
    dest = tmp / "meta" / name
    subprocess.check_call(
        ["bash", str(root / "packages" / "install-files.sh"), name, str(dest)],
        stdout=subprocess.DEVNULL,
    )
    installed = sorted(str(p.relative_to(dest)) for p in dest.rglob("*") if p.is_file())
    assert installed == [f"usr/share/licenses/{name}/LICENSE"], (name, installed)
    print(f"ok - {name} depends on {len(defaults)} {platform} default packages only")
PYMETA
pass "platform profile meta packages are dependency-only MIT recipes matching documented defaults"

# A font of others: downloaded and checked by makepkg, under its own license.
font=tom-font-maple-mono
out=$(cat "$PROJECT_ROOT/packages/$font/PKGBUILD")
assert_contains "$out" "license=('OFL-1.1')" "font license"
assert_contains "$out" 'install-files.sh" tom-font-maple-mono "$pkgdir" "$src" "$srcdir"' "font sources"
omz="$PROJECT_ROOT/packages/tom-oh-my-zsh/PKGBUILD"
assert_contains "$(cat "$omz")" "license=('MIT')" "oh-my-zsh packaging license"
assert_contains "$(cat "$omz")" "ohmyzsh/archive/fb8eb6ccb610ea99351a3c8bb76d147f2571fd02.tar.gz" "oh-my-zsh pinned snapshot"
assert_contains "$(cat "$omz")" "fff1796bac9b0705a68206469704e9af32053dd18b765c300f2c00749d51354f" "oh-my-zsh source checksum"
assert_contains "$(cat "$omz")" 'install-files.sh" tom-oh-my-zsh "$pkgdir" "$src" "$srcdir"' "oh-my-zsh sources"
assert_contains "$(grep -A12 'tom-oh-my-zsh)' "$PROJECT_ROOT/packages/install-files.sh")" "oh-my-zsh-LICENSE" "upstream license installed"
assert_contains "$out" "sha256sums=('SKIP' '3a35f8f0669bef3d" "font checksum"
mkdir "$TMP/download"
for file in MapleMono-{Regular,Italic,Bold,BoldItalic,Thin}.ttf LICENSE.txt; do echo "$file" >"$TMP/download/$file"; done
bash "$PROJECT_ROOT/packages/install-files.sh" "$font" "$TMP/font" "$PROJECT_ROOT" "$TMP/download"
assert_eq "$(cd "$TMP/font/usr/share" && find . -type f | LC_ALL=C sort | tr '\n' ' ')" \
  "./fonts/TTF/MapleMono-Bold.ttf ./fonts/TTF/MapleMono-BoldItalic.ttf ./fonts/TTF/MapleMono-Italic.ttf ./fonts/TTF/MapleMono-Regular.ttf ./licenses/$font/LICENSE ./licenses/$font/OFL.txt " \
  "font files"

# Kernel/driver/firmware meta recipes: dependency-only MIT packages for
# x86_64, aarch64 and aarch64-apple parity; dependencies must be carried in the
# matching platform universe, with no cross-arch leakage.
python3 - "$PROJECT_ROOT" "$TMP" <<'PYKDF'
import json, subprocess, sys
from pathlib import Path
root = Path(sys.argv[1]); tmp = Path(sys.argv[2])

def read_list(name):
    path = root / "install" / name
    names = set()
    for raw in path.read_text().splitlines():
        line = raw.split("#", 1)[0].strip()
        if line:
            names.update(line.split())
    return names

base = read_list("tom-base.packages")
aarch64 = read_list("tom-aarch64.packages")
x86only = read_list("tom-x86_64-only.packages")
apple_list = read_list("tom-aarch64-apple.packages")
general = read_list("tom-hardware-candidates.packages")
x86_cand = read_list("tom-hardware-candidates-x86_64.packages")
arm_cand = read_list("tom-hardware-candidates-aarch64.packages")
mods = read_list("tom-modules.packages")
mods_x86 = read_list("tom-modules-x86_64.packages")
mods_arm = read_list("tom-modules-aarch64.packages")
universes = {
    "x86": base | general | x86_cand | mods | mods_x86,
    "aarch64": (base | aarch64) - x86only | general | arm_cand | mods | mods_arm,
    "aarch64-apple": (base | aarch64 | apple_list) - x86only | general | arm_cand | mods | mods_arm,
}
expected = {
    "tom-kernel-x86": ("x86_64", "x86", {"linux-tom", "mkinitcpio"}),
    "tom-kernel-aarch64": ("aarch64", "aarch64", {"linux-tom", "mkinitcpio"}),
    "tom-kernel-aarch64-apple": ("aarch64", "aarch64-apple",
        {"linux-asahi", "linux-asahi-headers", "mkinitcpio-asahi", "uboot-asahi"}),
    "tom-drivers-x86": ("x86_64", "x86",
        {"intel-media-driver", "libva-intel-driver", "libva-nvidia-driver",
         "libvpl", "mesa", "nvidia-utils", "vpl-gpu-rt", "vulkan-icd-loader",
         "vulkan-intel", "vulkan-radeon"}),
    "tom-drivers-aarch64": ("aarch64", "aarch64",
        {"mesa", "vulkan-freedreno", "vulkan-icd-loader", "vulkan-panfrost"}),
    "tom-drivers-aarch64-apple": ("aarch64", "aarch64-apple",
        {"asahi-audio", "asahi-btsync", "libva-v4l2_request-avd", "mesa",
         "vulkan-asahi", "vulkan-icd-loader"}),
    "tom-firmware-x86": ("x86_64", "x86",
        {"linux-firmware", "linux-firmware-marvell", "sof-firmware"}),
    "tom-firmware-aarch64": ("aarch64", "aarch64",
        {"linux-firmware", "firmware-raspberrypi"}),
    "tom-firmware-aarch64-apple": ("aarch64", "aarch64-apple",
        {"asahi-fwextract", "avd-fw", "linux-firmware"}),
}
all_lists = set()
for path in sorted((root / "install").glob("tom-*.packages")):
    for raw in path.read_text().splitlines():
        line = raw.split("#", 1)[0].strip()
        if line:
            all_lists.update(line.split())
for name, (arch, platform, deps) in expected.items():
    pkg_dir = root / "packages" / name
    recipe = json.loads((pkg_dir / "recipe.json").read_text())
    assert recipe["name"] == name and recipe["pkgrel"] == 1
    assert recipe["arch"] == [arch], (name, recipe["arch"])
    assert recipe["license"] == ["MIT"] and recipe["url"].startswith("https://")
    assert recipe["description"] and len(recipe["description"]) <= 400
    assert recipe["depends"] == sorted(deps), (name, recipe["depends"])
    assert set(recipe["depends"]) <= universes[platform], name
    assert recipe["provides"] == [f"{name}-profile"], name
    assert recipe["conflicts"] == [f"{name}-git"], name
    assert name not in all_lists, name
    for dep in recipe["depends"]:
        if platform == "x86":
            assert dep not in arm_cand, (name, dep)
        else:
            assert dep not in x86_cand, (name, dep)
            assert dep not in mods_x86, (name, dep)
    for path in pkg_dir.iterdir():
        if path.name not in ("PKGBUILD", "recipe.json"):
            raise SystemExit(f"{name}: unexpected package payload {path.name}")
    dest = tmp / "kdf-meta" / name
    subprocess.check_call(
        ["bash", str(root / "packages" / "install-files.sh"), name, str(dest)],
        stdout=subprocess.DEVNULL,
    )
    installed = sorted(str(p.relative_to(dest)) for p in dest.rglob("*") if p.is_file())
    assert installed == [f"usr/share/licenses/{name}/LICENSE"], (name, installed)
# Parity: exactly three categories x three architecture suffixes, no strays.
discovered = sorted(p.parent.name for p in (root / "packages").glob("tom-*/recipe.json")
                    if p.parent.name.split("-")[1] in ("kernel", "drivers", "firmware"))
assert discovered == sorted(expected), discovered
for suffix, platform in (("x86", "x86"), ("aarch64", "aarch64"), ("aarch64-apple", "aarch64-apple")):
    for category in ("kernel", "drivers", "firmware"):
        name = f"tom-{category}-{suffix}"
        assert name in discovered and expected[name][1] == platform
print("ok - 9 kernel/driver/firmware meta recipes cover x86_64/aarch64/aarch64-apple parity with carried deps and no cross-arch leakage")
PYKDF
pass "kernel/driver/firmware meta recipes are dependency-only MIT recipes with carried deps and target-root safety"

# Tom-carried kernel and Secure Boot contract packages: real dependency-only
# MIT Arch recipes for both x86_64 and aarch64. linux-tom depends on the
# platform kernel provider (package linux or a provider such as linux-aarch64);
# tom-boot-secure pulls the real Secure Boot signing/enrollment tooling.
python3 - "$PROJECT_ROOT" "$TMP" <<'PYCONTRACT'
import json, subprocess, sys
from pathlib import Path
root = Path(sys.argv[1]); tmp = Path(sys.argv[2])
expected = {
    "linux-tom": {
        "arch": ["x86_64", "aarch64"],
        "depends": ["linux"],
        "provides": ["linux-tom-kernel"],
        "conflicts": ["linux-tom-git"],
    },
    "tom-boot-secure": {
        "arch": ["x86_64", "aarch64"],
        "depends": ["efibootmgr", "limine", "mokutil", "sbctl", "sbsigntools", "systemd-ukify"],
        "provides": ["tom-boot-secure-chain"],
        "conflicts": ["tom-boot-secure-git"],
    },
}
def read_list(name):
    names = []
    for raw in (root / "install" / name).read_text().splitlines():
        line = raw.split("#", 1)[0].strip()
        if line:
            names.extend(line.split())
    return names
base = set(read_list("tom-base.packages"))
for name, want in expected.items():
    pkg = root / "packages" / name
    recipe = json.loads((pkg / "recipe.json").read_text())
    assert set(recipe) == {"name", "pkgrel", "description", "url", "arch", "license", "depends", "provides", "conflicts"}, name
    assert recipe["name"] == name and recipe["pkgrel"] == 1
    assert set(recipe["arch"]) == set(want["arch"]), (name, recipe["arch"])
    assert recipe["license"] == ["MIT"] and recipe["url"].startswith("https://")
    assert recipe["depends"] == sorted(want["depends"]), (name, recipe["depends"])
    assert recipe["provides"] == want["provides"] and recipe["conflicts"] == want["conflicts"]
    assert name in base, f"{name} must be in install/tom-base.packages"
    for path in pkg.iterdir():
        if path.name not in ("PKGBUILD", "recipe.json"):
            raise SystemExit(f"{name}: unexpected package payload {path.name}")
    dest = tmp / "contract" / name
    subprocess.check_call(["bash", str(root / "packages" / "install-files.sh"), name, str(dest)], stdout=subprocess.DEVNULL)
    installed = sorted(str(p.relative_to(dest)) for p in dest.rglob("*") if p.is_file())
    assert installed == [f"usr/share/licenses/{name}/LICENSE"], (name, installed)
    text = (pkg / "PKGBUILD").read_text()
    assert f"pkgname={name}" in text and "license=('MIT')" in text
    assert "arch=('x86_64' 'aarch64')" in text
assert "pacman-contrib" in base, "T5 checkupdates package missing from base list"
print("ok - linux-tom and tom-boot-secure are MIT dependency-only contract recipes in the base list")
PYCONTRACT
pass "kernel and Secure Boot contract packages validate with license-only payloads"

# Meta packages must not leak into any default or hardware candidate list.
python3 - "$PROJECT_ROOT" <<'PYMETA2'
import sys
from pathlib import Path
root = Path(sys.argv[1])
meta = {"tom-platform-x86", "tom-platform-aarch64", "tom-platform-aarch64-apple",
        "tom-kernel-x86", "tom-kernel-aarch64", "tom-kernel-aarch64-apple",
        "tom-drivers-x86", "tom-drivers-aarch64", "tom-drivers-aarch64-apple",
        "tom-firmware-x86", "tom-firmware-aarch64", "tom-firmware-aarch64-apple"}
for path in sorted((root / "install").glob("tom-*.packages")):
    names = set()
    for raw in path.read_text().splitlines():
        line = raw.split("#", 1)[0].strip()
        if line:
            names.update(line.split())
    overlap = names & meta
    assert not overlap, f"{path.name}: meta package in list: {sorted(overlap)}"
print("ok - meta profile packages stay out of core, platform and candidate lists")
PYMETA2
pass "meta packages preserve the universal carrier and minimal default target"

# No private keys or forbidden vendor assets in package payloads.
if grep -RIn --exclude=recipe.json --exclude=PKGBUILD 'BEGIN [A-Z ]*PRIVATE KEY' "$PROJECT_ROOT/packages" >"$TMP/private" 2>/dev/null; then
  cat "$TMP/private" >&2
  fail "packages must never contain private key material"
fi
pass "packages contain no private key material"
[[ -s $PROJECT_ROOT/packages/tom-keyring/tom.gpg ]] || fail "tom-keyring keyring blob is missing"
[[ $(wc -c <"$PROJECT_ROOT/packages/tom-keyring/tom-revoked" | tr -d '[:space:]') == "0" ]] || fail "tom-revoked should start empty"
trusted=$(tr -d '[:space:]' <"$PROJECT_ROOT/packages/tom-keyring/tom-trusted")
[[ $trusted =~ ^[0-9A-F]{40}:4:$ ]] || fail "tom-trusted must contain one 40-hex fingerprint with :4: ownertrust"
grep -qF "Exec = /usr/bin/pacman-key --populate tom" "$PROJECT_ROOT/packages/tom-keyring/90-tom-keyring.hook" ||
  fail "keyring hook must populate the tom keyring"
grep -qF "pacman-key --populate tom" "$PROJECT_ROOT/packages/tom-keyring/tom-keyring.install" ||
  fail "keyring install scriptlet must populate the tom keyring"
grep -qFx "install='tom-keyring.install'" "$PROJECT_ROOT/packages/tom-keyring/PKGBUILD" ||
  fail "PKGBUILD install must be a scalar string, not an array"
if grep -q '^install=(' "$PROJECT_ROOT"/packages/*/PKGBUILD; then
  fail "PKGBUILD install must not be an array"
fi
pass "keyring package carries a public ring, trusted fingerprint and populate hook"

# A failing populate must fail the scriptlet instead of being swallowed.
if grep -q '|| true' "$PROJECT_ROOT/packages/tom-keyring/tom-keyring.install"; then
  fail "keyring scriptlet must not hide a failed populate"
fi
mkdir -p "$TMP/keybin"
printf '#!/bin/sh\nexit "${STUB_STATUS:-0}"\n' >"$TMP/keybin/pacman-key"
chmod +x "$TMP/keybin/pacman-key"
# Redirect the absolute keyring path into the fixture; the logic stays as shipped.
mkdir -p "$TMP/gnupg"
sed "s|/etc/pacman.d/gnupg|$TMP/gnupg|g" "$PROJECT_ROOT/packages/tom-keyring/tom-keyring.install" >"$TMP/scriptlet"
run_scriptlet() {
  env PATH="$TMP/keybin:$PATH" STUB_STATUS="$1" bash -c 'source "$1"; post_install' _ "$TMP/scriptlet" 2>&1
}
if out=$(run_scriptlet 0); then
  fail "keyring scriptlet must fail without an initialized keyring"
fi
assert_contains "$out" "pacman-key --init" "keyring scriptlet hint"
printf 'key\n' >"$TMP/gnupg/pubring.gpg"
run_scriptlet 0 || fail "keyring scriptlet must succeed after populate"
if run_scriptlet 1; then
  fail "keyring scriptlet must propagate a populate failure"
fi
pass "keyring scriptlet reports uninitialized keyrings and populate failures"

# Install every package separately and merged.
for pkg in "${ALL_PACKAGES[@]}"; do
  bash "$PROJECT_ROOT/packages/install-files.sh" "$pkg" "$TMP/pkg/$pkg" >/dev/null ||
    fail "install-files.sh failed for $pkg"
done
merged="$TMP/merged"
for pkg in "${ALL_PACKAGES[@]}"; do
  bash "$PROJECT_ROOT/packages/install-files.sh" "$pkg" "$merged" >/dev/null ||
    fail "merged install-files.sh failed for $pkg"
done
if [[ -n $(find "$merged" \( -name '__pycache__' -o -name '*.pyc' -o -name '*.pyo' \) -print -quit) ]]; then
  fail "installed package tree must not contain Python bytecode caches"
fi
pass "install-files.sh installs every package separately and merged without cache leaks"

v=$(tr -d '[:space:]' <"$PROJECT_ROOT/VERSION")
assert_eq "$(cat "$merged/usr/share/tom/VERSION")" "$v" "installed version metadata"
assert_contains "$(cat "$merged/usr/bin/tom")" 'exec /usr/share/tom/bin/tom "$@"' "tom launcher"
assert_contains "$(cat "$merged/usr/bin/tom-repo-build")" 'exec /usr/share/tom/bin/tom-repo-build "$@"' "repo builder launcher"
[[ -x $merged/usr/bin/tom && -x $merged/usr/bin/tom-repo-build ]] || fail "launchers must be executable"
assert_file "$merged/usr/share/tom/lib/tom/common.sh"
assert_file "$merged/usr/share/tom/lib/tom/repo_builder.py"
assert_file "$merged/usr/share/tom/modules/schema/module.schema.json"
assert_file "$merged/usr/share/tom/catalog/index.json"
assert_file "$merged/usr/share/tom/install/tom-base.packages"
assert_file "$merged/usr/share/tom/install/tom-hardware-candidates.packages"
assert_file "$merged/usr/share/tom/install/tom-hardware-candidates-x86_64.packages"
assert_file "$merged/usr/share/tom/docs/architecture.md"
assert_file "$merged/usr/share/tom/docs/architecture.md"
assert_file "$merged/usr/share/tom/docs/architecture.md"
assert_file "$merged/usr/share/tom/docs/architecture.md"
assert_file "$merged/usr/share/tom/docs/manual.md"
assert_file "$merged/usr/bin/tom-release"
assert_file "$merged/usr/share/tom/bin/tom-release"
assert_file "$merged/usr/share/tom/lib/tom/release.py"
assert_file "$merged/usr/share/tom/install/release/release-notes.md.tmpl"
assert_file "$merged/usr/share/tom/install/release/github-release-workflow.yml"
assert_file "$merged/usr/bin/tom-brand-export"
assert_file "$merged/usr/share/tom/bin/tom-brand-export"
assert_file "$merged/usr/share/tom/lib/tom/brand_export.py"
assert_file "$merged/usr/share/tom/branding/logo/concept-head.svg"
assert_file "$merged/usr/share/tom/branding/logo/concept-paw.svg"
assert_file "$merged/usr/share/tom/branding/logo/concept-paw-beans.svg"
assert_file "$merged/usr/share/tom/branding/logo/previews/concept-paw-512.png"
assert_file "$merged/usr/share/tom/branding/logo/previews/concept-paw-beans-512.png"
assert_file "$merged/usr/share/tom/branding/exports/manifest.json"
assert_file "$merged/usr/share/tom/branding/exports/contact-sheet.svg"
assert_file "$merged/usr/share/tom/branding/exports/concept-head/concept-head-wordmark.svg"
assert_file "$merged/usr/share/tom/branding/exports/concept-paw/concept-paw-wordmark.svg"
assert_file "$merged/usr/share/tom/branding/exports/concept-paw/concept-paw-ascii.txt"
assert_file "$merged/usr/share/tom/branding/exports/concept-paw-beans/concept-paw-beans-256.png"
assert_file "$merged/usr/share/tom/branding/exports/concept-paw-beans/concept-paw-beans-wordmark.svg"
assert_file "$merged/usr/share/tom/branding/wallpapers/tom-default-light.svg"
assert_file "$merged/usr/share/tom/branding/wallpapers/tom-default-light.png"
assert_file "$merged/usr/share/tom/branding/wallpapers/tom-default-dark.svg"
assert_file "$merged/usr/share/tom/branding/wallpapers/tom-default-dark.png"
assert_contains "$(cat "$merged/usr/bin/tom-brand-export")" 'exec /usr/share/tom/bin/tom-brand-export "$@"' "brand export launcher"
"$merged/usr/share/tom/bin/tom-brand-export" --check >/dev/null ||
  fail "installed brand export tool must validate its installed exports"
assert_file "$merged/usr/share/tom/install/tom-modules.packages"
assert_file "$merged/usr/share/tom/install/tom-modules-x86_64.packages"
assert_file "$merged/usr/share/tom/install/tom-modules-aarch64.packages"
assert_file "$merged/usr/share/tom/i18n/en.json"
assert_file "$merged/usr/share/tom/i18n/vi.json"
assert_file "$merged/usr/share/tom/i18n/schema/catalog.schema.json"
assert_file "$merged/usr/bin/tom-i18n"
assert_file "$merged/usr/share/tom/bin/tom-i18n"
assert_file "$merged/usr/share/tom/lib/tom/i18n.py"
assert_file "$merged/usr/share/tom/lib/tom/i18n.sh"
assert_file "$merged/usr/bin/tom-update-channel"
assert_file "$merged/usr/share/tom/bin/tom-update-channel"
pass "tom core package installs runtime, lists, schemas, i18n catalogs and launchers under /usr/share/tom and /usr/bin"

assert_file "$merged/usr/share/tom/lib/tom/settings.sh"
assert_file "$merged/usr/share/tom/shell/settings/SettingsWindow.qml"
assert_file "$merged/usr/share/tom/bin/tom-settings-show"
assert_file "$merged/usr/bin/tom-settings-show"
assert_file "$merged/usr/share/tom/docs/architecture.md"
assert_file "$merged/usr/share/tom/docs/architecture.md"
assert_file "$merged/usr/share/applications/tom-settings.desktop"
desktop=$(cat "$merged/usr/share/applications/tom-settings.desktop")
assert_contains "$desktop" "Exec=/usr/bin/tom settings show" "Tom Settings desktop entry"
assert_contains "$desktop" "TryExec=/usr/bin/tom" "Tom Settings TryExec"
if grep -Eq '^Exec=.*install' <<<"$desktop"; then
  fail "Tom Settings desktop entry must not be an installer stub"
fi
[[ ! -e $TMP/pkg/tom-desktop/usr/share/tom/shell/settings ]] ||
  fail "tom-desktop must not duplicate tom-settings' shell/settings files"
pass "tom-settings package installs the settings engine, window and real desktop entry"

assert_file "$merged/usr/share/tom/shell/shell.qml"
assert_file "$merged/usr/share/tom/shell/ui/BarItems.qml"
assert_file "$merged/usr/share/tom/shell/catalog/CatalogWindow.qml"
assert_file "$merged/usr/share/tom/shell/help/HelpWindow.qml"
assert_file "$merged/usr/share/tom/shell/help/topics.json"
assert_file "$merged/usr/share/tom/shell/welcome/WelcomeWindow.qml"
assert_file "$merged/usr/share/tom/shell/i18n/en.json"
assert_file "$merged/usr/share/tom/shell/i18n/vi.json"
assert_file "$merged/usr/share/tom/shell/i18n/shell-i18n.py"
assert_file "$merged/usr/share/tom/docs/architecture.md"
assert_file "$merged/usr/share/tom/shell/Skeleton.qml"
assert_file "$merged/usr/share/tom/styles/classic/style.json"
assert_file "$merged/usr/share/tom/styles/sleek/style.json"
assert_file "$merged/usr/share/tom/themes/tom-dark/theme.json"
assert_file "$merged/usr/share/tom/config/hypr/hyprland.lua"
assert_file "$merged/etc/skel/.config/hypr/hyprland.lua"
assert_file "$merged/usr/bin/tom-theme-show"
assert_file "$merged/usr/share/tom/lib/tom/theme.sh"
assert_file "$merged/usr/share/licenses/tom-desktop/LICENSE"
assert_contains "$(cat "$merged/usr/lib/systemd/logind.conf.d/10-tom-power-button.conf")" $'[Login]\nHandlePowerKey=ignore' \
  "the power button is the desktop's"
assert_contains "$(cat "$merged/usr/lib/systemd/logind.conf.d/20-tom-lid.conf")" $'[Login]\nHandleLidSwitchExternalPower=ignore' \
  "a closed lid does not mean sleep with a charger"
assert_file "$merged/usr/share/wireplumber/wireplumber.conf.d/50-tom-bluetooth.conf"
assert_contains "$(cat "$merged/etc/xdg/xdg-desktop-portal/hyprland-portals.conf")" "portal.Secret=gnome-keyring" "apps can store passwords"
assert_contains "$(cat "$merged/etc/skel/.zshrc")" "/config/zsh/zshrc" "new users get Tom's zsh defaults"
assert_file "$merged/usr/share/tom/config/zsh/zshrc"
[[ ! -e $merged/usr/share/tom/shell/tests ]] ||
  fail "tom-desktop must not install dev/test shell/tests"
[[ ! -e $merged/usr/share/tom/config/hypr/tests ]] ||
  fail "tom-desktop must not install dev/test config/hypr/tests"
pass "tom-desktop package installs shell/windows/catalog/help/welcome/i18n, styles/themes/hyprland defaults and /etc/skel user config"

assert_file "$merged/usr/share/tom/lib/tom/hw.sh"
assert_file "$merged/usr/share/tom/bin/tom-hw-platform"
assert_file "$merged/usr/bin/tom-hw-platform"
assert_file "$merged/usr/bin/tom-hw-preflight"
assert_file "$merged/usr/share/tom/bin/tom-hw-preflight"
assert_file "$merged/usr/share/tom/lib/tom/hw-preflight.sh"
assert_file "$merged/usr/share/tom/lib/tom/hw-preflight.schema.json"
assert_file "$merged/usr/bin/tom-rollcall"
assert_file "$merged/usr/bin/tom-audio-tuning"
assert_file "$merged/usr/bin/tom-lifecycle-dispatch"
assert_file "$merged/usr/share/tom/install/hardware/leaves.list"
assert_file "$merged/usr/share/tom/install/hardware/defaults/systemd/system/tom-powerprofiles-floor.service"
assert_file "$merged/usr/share/tom/install/hardware/defaults/udev/framework16-qmk-hid.rules"
assert_file "$merged/usr/share/tom/install/provisioning/tom-provision-hardware.service"
assert_file "$merged/usr/lib/systemd/system/tom-provision-hardware.service"
assert_file "$merged/usr/share/tom/docs/architecture.md"
assert_file "$merged/usr/share/tom/default/audio/filter-chain-host.conf"
assert_file "$merged/usr/share/tom/default/audio/tunings/asus-proart-p14-n1x/filter-chain.conf"
assert_file "$merged/usr/share/tom/default/systemd/user/tom-speaker-tuning.service"
assert_file "$merged/usr/share/tom/docs/architecture.md"
assert_file "$merged/usr/share/tom/docs/architecture.md"
unit=$(cat "$merged/usr/lib/systemd/system/tom-provision-hardware.service")
assert_contains "$unit" "ExecStart=/usr/bin/tom provision hardware" "provisioning unit ExecStart"
assert_contains "$unit" "Environment=TOM_PKG_BACKEND=pacman" "provisioning unit package backend"
assert_contains "$unit" "Environment=TOM_SERVICE_BACKEND=systemctl" "provisioning unit service backend"
assert_contains "$unit" "Documentation=file:///usr/share/tom/docs/architecture.md" "provisioning unit docs path"
[[ ! -e $TMP/pkg/tom-hw/usr/bin/tom-boot-rebuild ]] || fail "tom-boot-rebuild must belong to tom-boot"
pass "tom-hw package installs leaves, defaults, helper commands, provisioning unit and audio assets"

assert_file "$merged/usr/share/tom/lib/tom/boot.sh"
assert_file "$merged/usr/share/tom/lib/tom/boot_chain.py"
assert_file "$merged/usr/share/tom/lib/tom/vercmp.py"
assert_file "$merged/usr/share/tom/lib/tom/pacman_keyring.py"
hook="$merged/usr/share/libalpm/hooks/85-tom-boot-chain.hook"
assert_file "$hook"
[[ $(basename "$hook") < 90-mkinitcpio-install.hook ]] || fail "boot chain hook must run before mkinitcpio's"
for line in "When = PostTransaction" "Exec = /usr/bin/tom-boot-chain --root / --refresh" \
  "Target = boot/Image" "Target = etc/mkinitcpio.d/*.preset" "Target = usr/lib/modules/*/vmlinuz"; do
  grep -qFx "$line" "$hook" || fail "boot chain hook lacks: $line"
done
save_hook="$merged/usr/share/libalpm/hooks/05-tom-boot-save.hook"
final_hook="$merged/usr/share/libalpm/hooks/95-tom-boot-finalize.hook"
for line in "When = PreTransaction" "AbortOnFail" "Exec = /usr/bin/tom-boot-chain --root / --save-previous" \
  "Target = boot/Image" "Target = usr/lib/modules/*/vmlinuz"; do
  grep -qFx "$line" "$save_hook" || fail "boot save hook lacks: $line"
done
[[ $(basename "$final_hook") > 90-mkinitcpio-install.hook ]] || fail "finalize hook must run after mkinitcpio's"
for line in "When = PostTransaction" "Exec = /usr/bin/tom-boot-chain --root / --finalize" \
  "Target = usr/share/limine/BOOT*.EFI" "Target = usr/lib/systemd/boot/efi/systemd-boot*.efi"; do
  grep -qFx "$line" "$final_hook" || fail "boot finalize hook lacks: $line"
done
assert_file "$merged/usr/share/tom/lib/tom/target_chroot.py"
assert_file "$merged/usr/share/tom/lib/tom/posix_acl.py"
assert_file "$merged/usr/share/tom/lib/tom/root_build.py"
assert_file "$merged/usr/share/tom/lib/tom/installer_profile.py"
assert_file "$merged/usr/share/tom/lib/tom/iso_build.py"
assert_file "$merged/usr/share/tom/lib/tom/installer.py"
assert_file "$merged/usr/share/tom/lib/tom/preflight.py"
assert_file "$merged/usr/bin/tom-boot-rebuild"
assert_file "$merged/usr/bin/tom-boot-chain"
assert_file "$merged/usr/bin/tom-root-build"
assert_file "$merged/usr/bin/tom-iso-build"
assert_file "$merged/usr/bin/tom-installer"
assert_file "$merged/usr/bin/tom-installer-profile"
assert_file "$merged/usr/share/tom/bin/tom-root-build"
assert_file "$merged/usr/share/tom/bin/tom-iso-build"
assert_file "$merged/usr/share/tom/bin/tom-installer"
assert_file "$merged/usr/share/tom/install/profiles/recommended.json"
assert_file "$merged/usr/share/tom/install/profiles/custom.json"
assert_file "$merged/usr/share/tom/install/profiles/full.json"
assert_file "$merged/usr/share/tom/install/installer/tom-installer.service"
assert_file "$merged/usr/share/tom/install/installer/install-config.example.json"
assert_file "$merged/usr/share/tom/install/installer/install-config.schema.json"
assert_file "$merged/usr/share/tom/install/installer/README.md"
assert_file "$merged/usr/share/tom/docs/architecture.md"
assert_file "$merged/usr/bin/tom-macos-installer"
assert_file "$merged/usr/share/tom/bin/tom-macos-installer"
assert_file "$merged/usr/share/tom/lib/tom/macos_installer.py"
assert_file "$merged/usr/share/tom/install/macos/README.md"
assert_file "$merged/usr/share/tom/install/macos/fixture-host.example.json"
assert_contains "$(cat "$merged/usr/bin/tom-release")" 'exec /usr/share/tom/bin/tom-release "$@"' "release tool launcher"
assert_contains "$(cat "$merged/usr/bin/tom-brand-export")" 'exec /usr/share/tom/bin/tom-brand-export "$@"' "brand export launcher"
"$merged/usr/share/tom/bin/tom-hw-preflight" --help >/dev/null ||
  fail "installed preflight tool must run from the merged tree"
assert_contains "$(cat "$merged/usr/bin/tom-root-build")" 'exec /usr/share/tom/bin/tom-root-build "$@"' "root build launcher"
assert_contains "$(cat "$merged/usr/bin/tom-iso-build")" 'exec /usr/share/tom/bin/tom-iso-build "$@"' "iso build launcher"
assert_contains "$(cat "$merged/usr/bin/tom-installer")" 'exec /usr/share/tom/bin/tom-installer "$@"' "installer launcher"
assert_contains "$(cat "$merged/usr/bin/tom-macos-installer")" 'exec /usr/share/tom/bin/tom-macos-installer "$@"' "macos installer launcher"
pass "tom-boot package installs the boot/root/ISO/installer/profile/macOS tools, libraries, profiles, installer assets and docs"

assert_file "$merged/usr/lib/tom/apple-boot/setup-boot"
assert_file "$merged/usr/lib/tom/apple-boot/provision-prepare"
assert_file "$merged/usr/lib/tom/apple-boot/luks-slots"
assert_file "$merged/usr/lib/tom/apple/setup-system"
assert_file "$merged/usr/lib/tom/apple/setup-user"
assert_file "$merged/usr/lib/tom/lib/apple-platform.sh"
assert_file "$merged/usr/share/tom/docs/architecture.md"
[[ -x $merged/usr/lib/tom/apple-boot/setup-boot && -x $merged/usr/lib/tom/apple/setup-system ]] ||
  fail "installed Apple lifecycle entrypoints must be executable"
assert_contains "$(cat "$TMP/pkg/tom-apple-boot/usr/lib/tom/apple-boot/setup-boot")" 'setup-boot "$@"' "tom-apple-boot owns boot entrypoint"
assert_contains "$(cat "$TMP/pkg/tom-apple/usr/lib/tom/apple/setup-system")" 'setup-system "$@"' "tom-apple owns runtime entrypoint"
pass "tom-apple-boot and tom-apple packages install their lifecycle entrypoints and docs"

assert_file "$merged/usr/share/tom/cursors/README.md"
assert_file "$merged/usr/share/tom/cursors/src/default.svg"
assert_file "$merged/usr/share/tom/cursors/src/text.svg"
for meta in "${ALL_META_PACKAGES[@]}"; do
  assert_file "$merged/usr/share/licenses/$meta/LICENSE"
  files=$(cd "$TMP/pkg/$meta" && find . -type f | LC_ALL=C sort)
  [[ $files == "./usr/share/licenses/$meta/LICENSE" ]] ||
    fail "$meta must install only its MIT license" "$files"
done
assert_file "$merged/usr/share/licenses/tom-cursors/LICENSE"
pass "tom-cursors package installs original cursor sources and license"

assert_file "$merged/usr/share/pacman/keyrings/tom.gpg"
assert_file "$merged/usr/share/pacman/keyrings/tom-trusted"
assert_file "$merged/usr/share/pacman/keyrings/tom-revoked"
assert_file "$merged/usr/share/libalpm/hooks/90-tom-keyring.hook"
pass "tom-keyring package installs keyring files and ALPM populate hook"

# Every bin/tom* script is installed exactly once, has a launcher, and every
# wrapper points at a real installed script. Every lib/tom file is packaged.
python3 - "$PROJECT_ROOT" "$TMP/pkg" "$merged" <<'PY'
import json, os, re, sys
from pathlib import Path
root = Path(sys.argv[1])
pkg_root = Path(sys.argv[2])
merged = Path(sys.argv[3])
packages = ["tom", "tom-settings", "tom-desktop", "tom-hw", "tom-cursors", "tom-keyring", "tom-boot",
            "tom-apple-boot", "tom-apple", "tom-platform-x86", "tom-platform-aarch64",
            "tom-platform-aarch64-apple",
            "tom-kernel-x86", "tom-kernel-aarch64", "tom-kernel-aarch64-apple",
            "tom-drivers-x86", "tom-drivers-aarch64", "tom-drivers-aarch64-apple",
            "tom-firmware-x86", "tom-firmware-aarch64", "tom-firmware-aarch64-apple",
            "linux-tom", "tom-boot-secure"]
dest_owner = {}
for pkg in packages:
    base = pkg_root / pkg
    for dirpath, dirnames, filenames in os.walk(base):
        for filename in filenames:
            path = Path(dirpath) / filename
            rel = path.relative_to(base).as_posix()
            if rel.startswith("usr/share/licenses/"):
                continue
            if rel in dest_owner:
                raise SystemExit(f"duplicate package destination {rel}: {dest_owner[rel]} and {pkg}")
            dest_owner[rel] = pkg
for script in sorted((root / "bin").glob("tom*")):
    if not script.is_file():
        continue
    dest = f"usr/share/tom/bin/{script.name}"
    if dest not in dest_owner:
        raise SystemExit(f"bin script not owned by any package: {script.name}")
    wrapper = f"usr/bin/{script.name}"
    if wrapper not in dest_owner:
        raise SystemExit(f"missing /usr/bin launcher for {script.name}")
    text = (merged / wrapper).read_text()
    expected = f'exec /usr/share/tom/bin/{script.name} "$@"'
    if expected not in text:
        raise SystemExit(f"bad launcher for {script.name}: {text!r}")
    if not os.access(merged / wrapper, os.X_OK):
        raise SystemExit(f"launcher not executable: {script.name}")
for lib in sorted((root / "lib" / "tom").iterdir()):
    if not lib.is_file() or lib.name.endswith(".pyc"):
        continue
    dest = f"usr/share/tom/lib/tom/{lib.name}"
    if dest not in dest_owner:
        raise SystemExit(f"lib/tom file not owned: {lib.name}")
print("ok - every bin/tom* script has exactly one package and launcher; every lib/tom file is owned")
PY
pass "package ownership map covers all runtime scripts and libraries exactly once"

# Installed tree works without the repository checkout.
assert_eq "$("$merged/usr/share/tom/bin/tom" version)" "tom $v" "installed tom version"
defaults=$("$merged/usr/share/tom/bin/tom" pkg defaults x86)
assert_contains "$defaults" "tom-hw" "installed package defaults"
out=$("$merged/usr/share/tom/bin/tom" repo build --help)
assert_contains "$out" "Build a pacman repository database" "installed router routes repo build"
out=$("$merged/usr/share/tom/bin/tom-installer-profile" --check)
assert_contains "$out" "ok - 3 installer profiles" "installed profile tool"
out=$("$merged/usr/share/tom/bin/tom-release" --help)
assert_contains "$out" "Assemble deterministic offline Tom releases" "installed release tool"
out=$("$merged/usr/share/tom/bin/tom-i18n" validate)
assert_contains "$out" "2 locale catalogs validate" "installed i18n tool"
assert_eq "$("$merged/usr/share/tom/bin/tom-i18n" t update.check.offline --locale vi)" \
  "Máy tính này đang ngoại tuyến." "installed Vietnamese catalog"
"$merged/usr/share/tom/bin/tom-root-build" --help >/dev/null
"$merged/usr/share/tom/bin/tom-boot-chain" --help >/dev/null
out=$("$merged/usr/share/tom/bin/tom-iso-build" --help)
assert_contains "$out" "Assemble a Tom Arch install ISO" "installed iso build help"
out=$("$merged/usr/share/tom/bin/tom-installer" --help)
assert_contains "$out" "Tom terminal installer" "installed installer help"
pass "merged installed tree runs the CLI router, profile tool and root/boot/ISO/installer help"

# Package build tool validates and plans without makepkg.
out=$("$PROJECT_ROOT/bin/tom-package-build" --dry-run tom-settings)
assert_contains "$out" "dry-run: tom-settings" "package build dry-run package"
assert_contains "$out" "source: git archive HEAD -> tom-linux-0.1.0dev.tar.gz" "package build dry-run source"
assert_contains "$out" "makepkg: --force --cleanbuild --nodeps" "package build dry-run makepkg command"
# Each version replaces the one before it, and both tools agree on its name.
mkdir "$TMP/versions"
cp -R "$PROJECT_ROOT/bin" "$PROJECT_ROOT/lib" "$PROJECT_ROOT/packages" "$TMP/versions/"
previous=""
for version in 0.1.0-alpha 0.1.0-dev 0.1.0-rc1 0.1.0-rc2 0.1.0-rc10 0.1.0 0.1.1-rc.1 0.1.1-rc.2 0.1.1; do
  printf '%s\n' "$version" >"$TMP/versions/VERSION"
  pkgver=$(python3 - "$PROJECT_ROOT/lib/tom" "$version" "$previous" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
from package_recipe import normalize_version
from vercmp import vercmp
new = normalize_version(sys.argv[2])
assert not sys.argv[3] or vercmp(new, sys.argv[3]) > 0, (sys.argv[3], new)
print(new)
PY
  ) || fail "$version does not replace $previous"
  "$TMP/versions/bin/tom-package-render" tom-settings >/dev/null
  assert_contains "$("$TMP/versions/bin/tom-package-build" --dry-run tom-settings)" "-> tom-linux-$pkgver.tar.gz" "package version of $version"
  previous=$pkgver
done
pass "a prerelease is replaced by the next one and by the final version"
[[ ! -e $PROJECT_ROOT/build/packages/tom-settings ]] ||
  fail "package build --dry-run must not create a workdir"
if out=$("$PROJECT_ROOT/bin/tom-package-build" --dry-run no-such-package 2>&1); then
  fail "unknown package recipe must fail the build tool"
fi
assert_contains "$out" "missing recipe: packages/no-such-package/recipe.json" "unknown package error"
if out=$("$PROJECT_ROOT/bin/tom-package-build" --dry-run --source-tar "$TMP/missing.tar.gz" tom-settings 2>&1); then
  fail "missing source tarball must fail the build tool"
fi
assert_contains "$out" "source tarball not found" "missing source tarball error"
pass "tom-package-build validates recipes and dry-run plans without invoking makepkg"

printf '\nS0 package recipe checks passed.\n'
