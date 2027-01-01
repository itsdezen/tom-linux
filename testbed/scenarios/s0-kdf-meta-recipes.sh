#!/bin/bash
# S0 (kernel/driver/firmware meta recipes) — metadata-driven dependency-only
# kernel/driver/firmware meta packages for x86_64, aarch64 and aarch64-apple
# parity: rendered PKGBUILDs, recipe metadata, carried offline dependencies,
# no cross-arch leakage, disjoint lists/defaults, license-only installs, T7
# closure and dry-run build plans. Hermetic: temp directories only, no host
# writes, no network, no makepkg.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

META_PACKAGES=(
  tom-kernel-x86 tom-kernel-aarch64 tom-kernel-aarch64-apple
  tom-drivers-x86 tom-drivers-aarch64 tom-drivers-aarch64-apple
  tom-firmware-x86 tom-firmware-aarch64 tom-firmware-aarch64-apple
)

for pkg in "${META_PACKAGES[@]}"; do
  assert_file "$PROJECT_ROOT/packages/$pkg/recipe.json"
  assert_file "$PROJECT_ROOT/packages/$pkg/PKGBUILD"
done

bash -n packages/install-files.sh
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning packages/install-files.sh
fi
out=$(bin/tom-package-render --check)
for pkg in "${META_PACKAGES[@]}"; do
  assert_contains "$out" "ok - packages/$pkg/PKGBUILD matches recipe.json" "rendered Pkgbuild for $pkg"
done
pass "kernel/driver/firmware meta recipes and rendered PKGBUILDs are present and in sync"

# Recipe metadata, dependency parity, carried offline deps, no cross-arch
# leakage, and license-only installs.
python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import json
import subprocess
import sys
from pathlib import Path

root = Path(sys.argv[1])
tmp = Path(sys.argv[2])

def read_list(name):
    names = set()
    for raw in (root / "install" / name).read_text().splitlines():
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
apple_only = {"linux-asahi", "linux-asahi-headers", "mkinitcpio-asahi", "uboot-asahi",
              "asahi-audio", "asahi-btsync", "asahi-fwextract", "avd-fw", "vulkan-asahi"}
arm_only = {"vulkan-freedreno", "vulkan-panfrost", "firmware-raspberrypi"}
x86_only_drivers = {"vulkan-intel", "vulkan-radeon", "intel-media-driver",
                    "libva-intel-driver", "libvpl", "vpl-gpu-rt", "sof-firmware",
                    "linux-firmware-marvell", "nvidia-utils", "libva-nvidia-driver",
                    "broadcom-wl-dkms", "linux-headers"}
for name, (arch, platform, deps) in expected.items():
    pkg_dir = root / "packages" / name
    recipe = json.loads((pkg_dir / "recipe.json").read_text())
    assert set(recipe) == {
        "name", "pkgrel", "description", "url", "arch", "license",
        "depends", "provides", "conflicts",
    }, name
    assert recipe["name"] == name and recipe["pkgrel"] == 1
    assert recipe["arch"] == [arch], (name, recipe["arch"])
    assert recipe["license"] == ["MIT"] and recipe["url"].startswith("https://")
    assert 0 < len(recipe["description"]) <= 400
    assert recipe["depends"] == sorted(deps), (name, recipe["depends"])
    assert set(recipe["depends"]) <= universes[platform], name
    assert recipe["provides"] == [f"{name}-profile"] and recipe["conflicts"] == [f"{name}-git"]
    assert name not in all_lists, name
    assert not (set(recipe["depends"]) & set(expected)), f"{name} depends on meta package"
    if platform == "x86":
        assert not (set(recipe["depends"]) & (arm_only | apple_only)), (name, recipe["depends"])
        deps_not_arm = set(recipe["depends"]) - arm_cand
        assert deps_not_arm == set(recipe["depends"]), (name, "aarch64-only dependency")
    else:
        assert not (set(recipe["depends"]) & x86_only_drivers), (name, recipe["depends"])
        assert not (set(recipe["depends"]) & mods_x86), (name, "x86-only module dependency")
    if platform == "aarch64":
        assert not (set(recipe["depends"]) & apple_only), (name, "Apple dependency in generic aarch64")
    for path in pkg_dir.iterdir():
        if path.name not in ("PKGBUILD", "recipe.json"):
            raise SystemExit(f"{name}: unexpected package payload {path.name}")
    dest = tmp / "install" / name
    subprocess.check_call(
        ["bash", str(root / "packages" / "install-files.sh"), name, str(dest)],
        stdout=subprocess.DEVNULL,
    )
    installed = sorted(str(p.relative_to(dest)) for p in dest.rglob("*") if p.is_file())
    assert installed == [f"usr/share/licenses/{name}/LICENSE"], (name, installed)
    pkgbuild = (pkg_dir / "PKGBUILD").read_text()
    assert f"pkgname={name}" in pkgbuild and f"arch=('{arch}')" in pkgbuild
    assert "license=('MIT')" in pkgbuild and "depends=(" in pkgbuild
    assert "provides=(" in pkgbuild and "conflicts=(" in pkgbuild
    assert f'packages/install-files.sh" {name} "$pkgdir"' in pkgbuild
# Exactly three categories x three platform suffixes (parity, no strays).
discovered = sorted(
    p.parent.name for p in (root / "packages").glob("tom-*/recipe.json")
    if p.parent.name.split("-")[1] in ("kernel", "drivers", "firmware")
)
assert discovered == sorted(expected), discovered
for category in ("kernel", "drivers", "firmware"):
    for suffix in ("x86", "aarch64", "aarch64-apple"):
        assert f"tom-{category}-{suffix}" in discovered, (category, suffix)
print("ok - 9 kernel/driver/firmware meta recipes cover x86_64/aarch64/aarch64-apple parity with carried deps and no cross-arch leakage")
PY
pass "kernel/driver/firmware recipes validate parity, carried deps, disjoint lists and license-only installs"

# Meta packages stay out of defaults and candidate lists, and closure passes.
for platform in x86 aarch64 aarch64-apple aarch64-qualcomm aarch64-n1x aarch64-gb10; do
  defaults=$(bin/tom-pkg-defaults "$platform")
  for pkg in "${META_PACKAGES[@]}"; do
    assert_not_contains "$defaults" "$pkg" "defaults $platform exclude $pkg"
  done
done
pass "kernel/driver/firmware meta packages stay out of defaults for all six platforms"

candidates=$(sed -e 's/[[:space:]]*#.*$//' -e '/^[[:space:]]*$/d' \
  install/tom-hardware-candidates.packages install/tom-hardware-candidates-x86_64.packages \
  install/tom-hardware-candidates-aarch64.packages)
for pkg in "${META_PACKAGES[@]}"; do
  assert_not_contains "$candidates" "$pkg" "hardware candidates exclude $pkg"
done
out=$(python3 testbed/lib/package-closure.py "$PROJECT_ROOT")
assert_contains "$out" "offline package closure:" "T7 static closure"
pass "kernel/driver/firmware meta packages are disjoint from candidate lists and pass static T7 closure"

# Package build dry-run plans every meta recipe without makepkg or a workdir.
for pkg in "${META_PACKAGES[@]}"; do
  out=$(bin/tom-package-build --dry-run "$pkg")
  assert_contains "$out" "dry-run: $pkg" "dry-run meta package $pkg"
  assert_contains "$out" "makepkg: --force --cleanbuild --nodeps" "dry-run makepkg plan $pkg"
done
[[ ! -e $PROJECT_ROOT/build/packages/tom-kernel-x86 ]] ||
  fail "meta dry-run created a package workdir"
pass "tom-package-build dry-run plans every kernel/driver/firmware meta recipe without makepkg"

# T6 matrix names the parity row.
grep -qF '"id": "kernel-driver-firmware-meta"' testbed/fixtures/hardware/matrix-cases.json ||
  fail "T6 matrix is missing kernel-driver-firmware-meta row"
pass "T6 matrix covers kernel/driver/firmware meta recipes"

echo
echo "S0 kernel/driver/firmware meta recipe checks passed."
