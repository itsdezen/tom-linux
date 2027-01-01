#!/bin/bash
# S0 (hardware refresh) — idempotent re-detection with mock package/service backend.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

assert_file "$PROJECT_ROOT/bin/tom-hw-refresh"

make_world() {
  local root=$1 arch=$2
  mkdir -p "$root/bin" "$root/proc" "$root/sys/bus/pci/devices" "$root/sys/class/drm" \
    "$root/sys/class/power_supply" "$root/sys/bus/acpi/devices" "$root/run/udev/data" \
    "$root/dev" "$root/usr/share/vulkan/icd.d" "$root/usr/share/tom/platform"
  cat >"$root/bin/uname" <<SH
#!/bin/bash
[[ \${1:-} == -m ]] && { echo $arch; exit 0; }
exec /usr/bin/uname "\$@"
SH
  cat >"$root/bin/limine-mkinitcpio" <<'SH'
#!/bin/bash
exit 0
SH
  chmod +x "$root/bin/uname" "$root/bin/limine-mkinitcpio"
}

add_pci() {
  local root=$1 bdf=$2 vendor=$3 device=$4 class=$5 driver=${6:-}
  local dir="$root/sys/bus/pci/devices/$bdf"
  mkdir -p "$dir"
  printf '%s\n' "$vendor" >"$dir/vendor"
  printf '%s\n' "$device" >"$dir/device"
  printf '%s\n' "$class" >"$dir/class"
  if [[ -n $driver ]]; then
    ln -sfn "../../../pci/drivers/$driver" "$dir/driver"
  fi
}

refresh_env() {
  local root=$1 target=$2 state=$3
  shift 3
  env TOM_PROC_ROOT="$root/proc" TOM_SYS_ROOT="$root/sys" TOM_IMAGE_ROOT="$root" \
    TOM_TARGET_ROOT="$target" TOM_STATE_DIR="$state" TOM_PKG_BACKEND=mock \
    PATH="$root/bin:$PATH" HOME="$root" \
    "$PROJECT_ROOT/bin/tom-hw-refresh" "$@"
}

# --- Intel GPU world: install, idempotent rerun, off, on again ----------------
intel="$TMP/intel"
make_world "$intel" x86_64
add_pci "$intel" 0000:00:02.0 0x8086 0x0166 0x030000 i915
intel_target="$TMP/intel-target"
intel_state="$TMP/intel-state"

out=$(refresh_env "$intel" "$intel_target" "$intel_state" --dry-run)
assert_contains "$out" "platform: x86" "refresh dry-run platform"
assert_contains "$out" "hardware package requests: vulkan-intel libva-intel-driver" "refresh dry-run requests"
assert_contains "$out" "install: vulkan-intel libva-intel-driver" "refresh dry-run install plan"
assert_contains "$out" "result: dry-run (no changes applied)" "refresh dry-run result"
[[ ! -e $intel_state/mock-packages.txt ]] || fail "refresh dry-run must not write packages"
[[ ! -e $intel_state/hardware-packages.txt ]] || fail "refresh dry-run must not write managed state"
[[ ! -e $intel_target/etc ]] || fail "refresh dry-run must not write target config"
pass "tom-hw-refresh --dry-run reports changes without writing state or config"

out=$(refresh_env "$intel" "$intel_target" "$intel_state")
assert_contains "$out" "install: vulkan-intel libva-intel-driver" "refresh installs detected packages"
assert_contains "$out" "enable services: bluetooth.service" "refresh enables always-on bluetooth service"
assert_contains "$out" "changes: installed 2, removed 0, enabled 1, disabled 0" "refresh change summary"
assert_contains "$out" "installed hardware packages: vulkan-intel libva-intel-driver" "refresh reports installed packages"
assert_eq "$(sed '/^$/d' "$intel_state/mock-packages.txt" | LC_ALL=C sort)" \
  "$(printf 'libva-intel-driver\nvulkan-intel')" "refresh mock package state"
assert_eq "$(sed '/^$/d' "$intel_state/hardware-packages.txt" | LC_ALL=C sort)" \
  "$(printf 'libva-intel-driver\nvulkan-intel')" "refresh managed package state"
assert_eq "$(sed '/^$/d' "$intel_state/mock-services.txt")" "bluetooth.service" "refresh mock service state"
assert_eq "$(sed '/^$/d' "$intel_state/hardware-services.txt")" "bluetooth.service" "refresh managed service state"
pass "tom-hw-refresh installs detected hardware packages and records managed state"

out=$(refresh_env "$intel" "$intel_target" "$intel_state")
assert_contains "$out" "install: none" "second refresh installs nothing"
assert_contains "$out" "remove: none" "second refresh removes nothing"
assert_contains "$out" "changes: installed 0, removed 0, enabled 0, disabled 0" "second refresh is a no-op"
assert_eq "$(sed '/^$/d' "$intel_state/mock-packages.txt" | wc -l | tr -d ' ')" "2" "no duplicate packages after rerun"
pass "tom-hw-refresh is idempotent"

# Hardware goes away (off): managed packages are removed.
rm -rf "$intel/sys/bus/pci/devices/0000:00:02.0"
out=$(refresh_env "$intel" "$intel_target" "$intel_state")
assert_contains "$out" "hardware package requests: none" "refresh off requests none"
assert_contains "$out" "install: none" "refresh off installs none"
assert_contains "$out" "remove: libva-intel-driver vulkan-intel" "refresh off removes managed packages"
assert_contains "$out" "changes: installed 0, removed 2, enabled 0, disabled 0" "refresh off summary"
[[ -z $(sed '/^$/d' "$intel_state/mock-packages.txt") ]] || fail "refresh off removed the packages"
[[ -z $(sed '/^$/d' "$intel_state/hardware-packages.txt") ]] || fail "refresh off cleared managed state"
pass "tom-hw-refresh removes previously managed packages when hardware is gone"

# Hardware comes back (on): packages are installed again, exactly once.
add_pci "$intel" 0000:00:02.0 0x8086 0x0166 0x030000 i915
out=$(refresh_env "$intel" "$intel_target" "$intel_state")
assert_contains "$out" "install: vulkan-intel libva-intel-driver" "refresh on reinstalls packages"
assert_contains "$out" "changes: installed 2, removed 0, enabled 0, disabled 0" "refresh on summary"
assert_eq "$(sed '/^$/d' "$intel_state/mock-packages.txt" | wc -l | tr -d ' ')" "2" "refresh on has no duplicates"
out=$(refresh_env "$intel" "$intel_target" "$intel_state" --dry-run)
assert_contains "$out" "install: none" "refresh after on is clean"
pass "tom-hw-refresh is safe when hardware is toggled off and on again"

# --- NVIDIA world: config writes, service queue tracking -----------------------
nvidia="$TMP/nvidia"
make_world "$nvidia" x86_64
add_pci "$nvidia" 0000:01:00.0 0x10de 0x2684 0x030000
mkdir -p "$nvidia/sys/class/power_supply/BAT0" "$nvidia/sys/bus/acpi/devices/NVDA0820:00"
printf '1\n' >"$nvidia/sys/class/power_supply/BAT0/present"
printf 'Battery\n' >"$nvidia/sys/class/power_supply/BAT0/type"
nvidia_target="$TMP/nvidia-target"
nvidia_state="$TMP/nvidia-state"

out=$(refresh_env "$nvidia" "$nvidia_target" "$nvidia_state" --dry-run)
assert_contains "$out" "install: linux-tom-nvidia-open nvidia-utils libva-nvidia-driver nvidia-container-toolkit" \
  "NVIDIA refresh dry-run package plan"
assert_contains "$out" "enable services: bluetooth.service nvidia-powerd.service" "NVIDIA refresh dry-run service plan"
[[ ! -e $nvidia_target/etc/modprobe.d/nvidia-tom.conf ]] || fail "NVIDIA dry-run must not write config files"
[[ ! -e $nvidia_state/mock-services.txt ]] || fail "NVIDIA dry-run must not enable services"
pass "NVIDIA refresh dry-run plans packages, service and configs without writing"

out=$(refresh_env "$nvidia" "$nvidia_target" "$nvidia_state")
assert_contains "$out" "enable services: bluetooth.service nvidia-powerd.service" "NVIDIA refresh enables powerd"
assert_file "$nvidia_target/etc/modprobe.d/nvidia-tom.conf"
assert_file "$nvidia_target/etc/mkinitcpio.conf.d/nvidia-tom.conf"
assert_eq "$(sed '/^$/d' "$nvidia_state/mock-services.txt" | LC_ALL=C sort)" \
  "$(printf 'bluetooth.service\nnvidia-powerd.service')" "mock service enabled"
assert_eq "$(sed '/^$/d' "$nvidia_state/hardware-services.txt" | LC_ALL=C sort)" \
  "$(printf 'bluetooth.service\nnvidia-powerd.service')" "managed service recorded"
pass "NVIDIA refresh installs packages, writes target configs and enables the service"

out=$(refresh_env "$nvidia" "$nvidia_target" "$nvidia_state")
assert_contains "$out" "enable services: none" "NVIDIA second refresh enables nothing"
assert_contains "$out" "changes: installed 0, removed 0, enabled 0, disabled 0" "NVIDIA second refresh no-op"
pass "NVIDIA refresh rerun is idempotent"

# Powerd condition goes away: managed service is disabled; GPU packages remain.
rm -rf "$nvidia/sys/bus/acpi/devices/NVDA0820:00" "$nvidia/sys/class/power_supply/BAT0"
out=$(refresh_env "$nvidia" "$nvidia_target" "$nvidia_state")
assert_contains "$out" "disable services: nvidia-powerd.service" "refresh disables obsolete service"
assert_contains "$out" "remove: none" "GPU packages remain when only service condition changed"
assert_eq "$(sed '/^$/d' "$nvidia_state/mock-services.txt")" "bluetooth.service" "obsolete service removed from mock state"
assert_eq "$(sed '/^$/d' "$nvidia_state/hardware-services.txt")" "bluetooth.service" "obsolete service removed from managed state"
pass "tom-hw-refresh disables previously managed services no longer requested"

# Invalid backend fails before touching state.
if out=$(env TOM_PKG_BACKEND=bogus TOM_TARGET_ROOT="$TMP/nope" TOM_STATE_DIR="$TMP/nope-state" \
  "$PROJECT_ROOT/bin/tom-hw-refresh" --dry-run 2>&1); then
  fail "unknown backend must fail tom-hw-refresh"
fi
assert_contains "$out" "unsupported package backend" "refresh backend error"
[[ ! -e $TMP/nope-state ]] || fail "failed backend refresh must not write state"
pass "tom-hw-refresh rejects unknown package backends"

out=$("$PROJECT_ROOT/bin/tom-hw-refresh" --help)
assert_contains "$out" "tom hw refresh [--dry-run]" "refresh help"
pass "tom-hw-refresh --help documents usage"

echo
echo "S0 hardware refresh checks passed."
