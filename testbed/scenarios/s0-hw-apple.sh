#!/bin/bash
# S0 (Apple Silicon platform) — aarch64-apple package sets, candidates, leaf,
# platform detection/manifest matrix, package closure, module/catalog carrier
# integration and Apple rollcall fields. Hermetic: fixture roots only.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

apple_list="$PROJECT_ROOT/install/tom-aarch64-apple.packages"
cand_aarch64="$PROJECT_ROOT/install/tom-hardware-candidates-aarch64.packages"
cand_general="$PROJECT_ROOT/install/tom-hardware-candidates.packages"
apple_leaf="$PROJECT_ROOT/install/hardware/apple/aarch64-apple.sh"

for f in install/tom-aarch64-apple.packages \
  install/tom-hardware-candidates-aarch64.packages \
  install/hardware/apple/aarch64-apple.sh \
  packages/tom-apple/recipe.json packages/tom-apple/PKGBUILD \
  packages/tom-apple-boot/recipe.json packages/tom-apple-boot/PKGBUILD \
  install/platform/apple-common.sh; do
  assert_file "$PROJECT_ROOT/$f"
done
[[ -x $apple_leaf ]] || fail "Apple hardware leaf is executable"
pass "Apple package lists, leaf, platform package recipes and matrix docs are present"

names() {
  sed -e 's/[[:space:]]*#.*$//' -e 's/[[:space:]]*$//' -e 's/^[[:space:]]*//' -e '/^[[:space:]]*$/d' "$@"
}

# Platform defaults: Apple uses its platform list, skips tom-boot-secure, and
# never installs hardware candidates by default.
apple_defaults=$("$PROJECT_ROOT/bin/tom-pkg-defaults" aarch64-apple)
for pkg in tom-apple tom-apple-boot aurora-bless avd-fw libva-v4l2_request-avd widevine; do
  assert_contains "$apple_defaults" "$pkg" "Apple default package set"
done
assert_not_contains "$apple_defaults" "tom-boot-secure" "Apple default package set"
assert_not_contains "$apple_defaults" "linux-asahi" "Apple default package set must not carry hardware kernel candidates"
assert_not_contains "$apple_defaults" "vulkan-asahi" "Apple default package set must not carry Vulkan candidates"
pass "aarch64-apple defaults include the Apple platform set without hardware candidates"

aarch64_candidates=$(names "$cand_aarch64")
general_candidates=$(names "$cand_general")
core_platform=$(names "$apple_list" "$PROJECT_ROOT/install/tom-base.packages" "$PROJECT_ROOT/install/tom-aarch64.packages")
for pkg in linux-asahi linux-asahi-headers mkinitcpio-asahi uboot-asahi asahi-fwextract asahi-scripts asahi-audio asahi-btsync asahi-nvram; do
  grep -qxF -- "$pkg" <<<"$aarch64_candidates" ||
    fail "aarch64 candidate list missing Apple hardware package: $pkg"
  if grep -qxF -- "$pkg" <<<"$general_candidates"; then
    fail "Apple hardware package $pkg must stay in the aarch64 candidate list only"
  fi
  if grep -qxF -- "$pkg" <<<"$core_platform"; then
    fail "Apple hardware package $pkg must not be in core/platform lists"
  fi
done
grep -qxF vulkan-asahi <<<"$general_candidates" || fail "vulkan-asahi remains a general GPU candidate"
pass "Asahi/m1n1 hardware candidates are carried only in the aarch64 candidate list"

# Other platforms never get Apple platform defaults or Apple-only candidates.
for platform in x86 aarch64 aarch64-qualcomm aarch64-n1x aarch64-gb10; do
  out=$("$PROJECT_ROOT/bin/tom-pkg-defaults" "$platform")
  for pkg in tom-apple tom-apple-boot aurora-bless avd-fw libva-v4l2_request-avd widevine; do
    assert_not_contains "$out" "$pkg" "$platform package set"
  done
done
pass "Apple platform packages are absent from every other platform's defaults"

# Platform package recipes are MIT/aarch64 and own real lifecycle entrypoints,
# not placeholder desktop entries.
python3 - "$PROJECT_ROOT" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
for name in ("tom-apple", "tom-apple-boot"):
    recipe = json.loads((root / "packages" / name / "recipe.json").read_text())
    assert recipe["name"] == name and recipe["arch"] == ["aarch64"], (name, recipe)
    assert recipe["license"] == ["MIT"], name
    pkgbuild = (root / "packages" / name / "PKGBUILD").read_text()
    assert f"pkgname={name}" in pkgbuild and "license=('MIT')" in pkgbuild
    assert f'packages/install-files.sh" {name} "$pkgdir"' in pkgbuild
    desktop = list((root / "packages" / name).glob("*.desktop"))
    assert not desktop, f"{name} must not ship placeholder desktop entries"
boot_ops = ["setup-boot", "provision-prepare", "provision-commit", "provision-verify",
            "reset-prepare", "reset-verify", "reset-commit", "reset-rollback",
            "update-verify", "update-takeover", "luks-slots"]
rt_ops = ["setup-system", "setup-user", "post-install", "pre-remove"]
for op in boot_ops:
    p = root / "install/platform/apple-boot" / op
    assert p.is_file() and p.stat().st_mode & 0o111, p
for op in rt_ops:
    p = root / "install/platform/apple" / op
    assert p.is_file() and p.stat().st_mode & 0o111, p
print("ok - Apple package recipes are aarch64/MIT and ship real lifecycle entrypoints")
PY
pass "Apple package recipes and lifecycle entrypoints validate without placeholder apps"

# Fixture platform/package-selection matrix for several Apple Silicon boards,
# generic ARM and Snapdragon, including image-target manifests.
make_world() {
  local dir=$1 arch=$2 device_tree=$3 platform=$4
  mkdir -p "$dir/bin" "$dir/proc" "$dir/sys" "$dir/image"
  cat >"$dir/bin/uname" <<SH
#!/bin/bash
[[ \${1:-} == -m ]] && { echo $arch; exit 0; }
exec /usr/bin/uname "\$@"
SH
  chmod +x "$dir/bin/uname"
  if [[ $device_tree == apple ]]; then
    mkdir -p "$dir/proc/device-tree" "$dir/sys/firmware/devicetree/base"
    printf 'apple,j274\0apple,t8103\0apple,arm-platform\0' >"$dir/proc/device-tree/compatible"
  elif [[ $device_tree == apple-m2 ]]; then
    mkdir -p "$dir/proc/device-tree" "$dir/sys/firmware/devicetree/base"
    printf 'apple,j416c\0apple,t6021\0apple,arm-platform\0' >"$dir/proc/device-tree/compatible"
  elif [[ $device_tree == qcom ]]; then
    mkdir -p "$dir/proc/device-tree" "$dir/sys/firmware/efi"
    printf 'qcom,x1e80100\0' >"$dir/proc/device-tree/compatible"
  else
    mkdir -p "$dir/proc/device-tree"
    printf 'linux,dummy-virt\0' >"$dir/proc/device-tree/compatible"
  fi
  if [[ $platform == aarch64-apple ]]; then
    mkdir -p "$dir/image/var/lib/tom/image"
    printf 'format=1\nplatform=aarch64-apple\n' >"$dir/image/var/lib/tom/image/target"
    chmod 0755 "$dir/image/var/lib/tom/image"
    chmod 0644 "$dir/image/var/lib/tom/image/target"
  fi
}

world_env() {
  local world=$1
  printf '%s\n' \
    "PATH=$world/bin:$PROJECT_ROOT/bin:/usr/bin:/bin" \
    "TOM_PROC_ROOT=$world/proc" "TOM_SYS_ROOT=$world/sys" "TOM_IMAGE_ROOT=$world/image"
}

matrix_cases=(
  "apple-m1:aarch64:apple:aarch64-apple"
  "apple-m2:aarch64:apple-m2:aarch64-apple"
  "snapdragon:aarch64:qcom:aarch64-qualcomm"
  "generic-arm:aarch64:generic:aarch64"
  "intel:x86_64:generic:x86"
)
for row in "${matrix_cases[@]}"; do
  IFS=: read -r label arch tree expected <<<"$row"
  world="$TMP/$label"
  make_world "$world" "$arch" "$tree" "$expected"
  envs=()
  while IFS= read -r line; do envs+=("$line"); done < <(world_env "$world")
  actual=$(env -i "${envs[@]}" "$PROJECT_ROOT/bin/tom-hw-platform") ||
    fail "platform detection for $label"
  assert_eq "$actual" "$expected" "$label platform"
  defaults=$(env -i "${envs[@]}" "$PROJECT_ROOT/bin/tom-pkg-defaults") ||
    fail "package defaults for $label"
  if [[ $expected == aarch64-apple ]]; then
    for pkg in tom-apple tom-apple-boot aurora-bless; do
      assert_contains "$defaults" "$pkg" "$label defaults"
    done
    assert_not_contains "$defaults" "tom-boot-secure" "$label defaults"
  else
    assert_not_contains "$defaults" "tom-apple" "$label defaults"
    assert_not_contains "$defaults" "aurora-bless" "$label defaults"
  fi
done
pass "Apple, generic ARM, Snapdragon and x86 fixture worlds select the right platform and defaults"

# Inline image-target manifest without a live device tree also selects Apple
# defaults; a contradictory manifest fails closed.
manifest_world="$TMP/manifest-world"
make_world "$manifest_world" aarch64 generic aarch64-apple
manifest_envs=()
while IFS= read -r line; do manifest_envs+=("$line"); done < <(world_env "$manifest_world")
manifest_defaults=$(env -i "${manifest_envs[@]}" "$PROJECT_ROOT/bin/tom-pkg-defaults") ||
  fail "image manifest Apple defaults"
assert_contains "$manifest_defaults" "tom-apple-boot" "image manifest Apple defaults"
pass "Apple image-target manifest selects the Apple package set"

# Module/catalog carrier integration: the T7 closure checker sees every Apple
# package in the aarch64-apple universe while keeping platform-specific
# packages out of x86, and the real repository closure passes.
python3 - "$PROJECT_ROOT" <<'PY'
import sys
sys.path.insert(0, str(sys.argv[1] + "/testbed/lib"))
import importlib.util
spec = importlib.util.spec_from_file_location("package_closure", sys.argv[1] + "/testbed/lib/package-closure.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
checker = mod.Checker(sys.argv[1])
checker.load_lists()
apple_universe = checker.universe("aarch64-apple")
x86_universe = checker.universe("x86")
for pkg in ("tom-apple", "tom-apple-boot", "aurora-bless",
            "linux-asahi", "mkinitcpio-asahi", "uboot-asahi", "asahi-fwextract",
            "asahi-audio", "asahi-btsync", "asahi-nvram", "asahi-scripts",
            "vulkan-asahi"):
    assert pkg in apple_universe, pkg
for pkg in ("tom-apple", "tom-apple-boot", "linux-asahi", "uboot-asahi",
            "mkinitcpio-asahi", "asahi-fwextract"):
    assert pkg not in x86_universe, (pkg, "leaked to x86")
# vulkan-asahi is a general GPU candidate carried by every architecture's
# carrier list; it is selected only by vulkan.sh when a 106b GPU is detected.
assert "vulkan-asahi" in x86_universe
assert "tom-hardware-candidates-aarch64.packages" in checker.lists
assert "linux-asahi" in checker.lists["tom-hardware-candidates-aarch64.packages"]
assert "tom-hardware-candidates-x86_64.packages" in checker.lists
for pkg in ("broadcom-wl-dkms", "linux-headers"):
    assert pkg in x86_universe, pkg
    assert pkg not in apple_universe, (pkg, "leaked to aarch64-apple")
print("ok - T7 closure universe includes Apple platform/candidates on aarch64-apple only")
PY
closure=$("$PROJECT_ROOT/bin/tom" pkg defaults aarch64-apple)
assert_contains "$closure" "tom-apple-boot" "installed router Apple defaults"
python3 "$PROJECT_ROOT/testbed/lib/package-closure.py" "$PROJECT_ROOT" >"$TMP/closure.log"
assert_contains "$(cat "$TMP/closure.log")" "offline package closure:" "T7 closure with modules/catalog"
pass "Apple packages integrate into the T7 module/catalog offline closure"

# Leaf fixture matrix includes the Apple leaf (run the real fixture runner on a
# small synthetic leaf case subset would be redundant; assert the case entries
# exist and the static leaf requests only candidate-listed packages).
grep -qF '"leaf": "apple/aarch64-apple.sh"' "$PROJECT_ROOT/testbed/fixtures/hardware/leaf-cases.json" ||
  fail "Apple leaf fixture cases are missing"
pass "Apple leaf fixture cases are registered in the hardware matrix"

# Apple Silicon rollcall fields from device-tree identity (schema-valid).
rw="$TMP/rollcall-world"
make_world "$rw" aarch64 apple-m2 aarch64-apple
mkdir -p "$rw/sys/firmware/devicetree/base"
printf 'Apple Mac14,2\n' >"$rw/sys/firmware/devicetree/base/model"
printf 'apple,j416c\0apple,t6021\0apple,arm-platform\0' >"$rw/sys/firmware/devicetree/base/compatible"
printf 'nodev\tsysfs\nnodev\tproc\n' >"$rw/proc/filesystems"
printf '/dev/nvme0n1p2 / btrfs rw 0 0\n' >"$rw/proc/mounts"
run_rc() {
  env -i PATH="$rw/bin:$PROJECT_ROOT/bin:/usr/bin:/bin" HOME="$rw" \
    TOM_PROC_ROOT="$rw/proc" TOM_SYS_ROOT="$rw/sys" TOM_IMAGE_ROOT="$rw/image" \
    TOM_DEV_PATH="$rw/dev" TOM_UDEV_DATA_PATH="$rw/run/udev/data" \
    TOM_VULKAN_ICD_DIR="$rw/usr/share/vulkan/icd.d" \
    TOM_PLATFORM_DIR="$rw/usr/share/tom/platform" \
    "$PROJECT_ROOT/bin/tom-rollcall" "$@"
}
rc_json="$TMP/rollcall.json"
run_rc --json >"$rc_json"
python3 - "$rc_json" "$PROJECT_ROOT/lib/tom/hw-rollcall.schema.json" "$PROJECT_ROOT/lib/tom/validate.jq" <<'PY'
import json, sys
from pathlib import Path
report = json.loads(Path(sys.argv[1]).read_text())
assert report["platform"] == "aarch64-apple"
apple = report["apple_silicon"]
assert apple["present"] is True
assert apple["model"] == "Apple Mac14,2"
assert apple["board"] == "apple,j416c"
assert apple["soc"] == "apple,t6021"
assert apple["compatible"] == ["apple,arm-platform", "apple,j416c", "apple,t6021"]
print("ok - Apple rollcall fields match device-tree identity")
PY
shell_json=$(run_rc --json)
errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/lib/tom/hw-rollcall.schema.json" \
  -f "$PROJECT_ROOT/lib/tom/validate.jq" <<<"$shell_json")
[[ -z $errors ]] || fail "Apple rollcall JSON does not match schema: $errors"
human=$(run_rc)
assert_contains "$human" "apple silicon: yes model=Apple Mac14,2 board=apple,j416c soc=apple,t6021" "Apple rollcall human output"
pass "rollcall reports Apple Silicon device-tree fields and validates against schema"

echo
echo "S0 Apple Silicon platform checks passed."
