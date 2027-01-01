#!/bin/bash
# T8 (virtual device variants) — host-side multi-architecture boot layout check
# (aarch64/ARM64 and x86_64/X64 UEFI stub names, console options, offline QEMU
# device arguments). Real q35/OVMF/SeaBIOS/TPM2/NVMe/virtio-net device boots are
# slow/hardware-dependent and remain skipped until a bootable Arch ISO exists.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000

tom_fixture_write_spec "$TMP/spec.json"
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 --platform x86 >/dev/null
assert_file "$TMP/mirror/x86_64/tom.db"
assert_file "$TMP/mirror/aarch64/tom.db"

"$PROJECT_ROOT/bin/tom-root-build" --root "$TMP/root-x86" --fixture \
  --mirror "$TMP/mirror" --platform x86 --user alice --profile recommended >/dev/null
python3 - "$TMP/root-x86/etc/tom/image-build.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
assert m["platform"] == "x86" and m["arch"] == "x86_64"
assert m["installer_profile"]["profile"] == "recommended"
print("ok - x86 platform root builds with x86_64 arch")
PY
printf 'x86-kernel\n' >"$TMP/vmlinuz-x86"
printf 'x86-initramfs\n' >"$TMP/initramfs-x86"
printf 'x86-efi-stub\n' >"$TMP/BOOTX64.EFI"
"$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/root-x86" --mirror "$TMP/mirror" \
  --output "$TMP/iso-x86" --efi-stub "$TMP/BOOTX64.EFI" \
  --kernel "$TMP/vmlinuz-x86" --initramfs "$TMP/initramfs-x86" >/dev/null
assert_file "$TMP/iso-x86/iso/EFI/BOOT/BOOTX64.EFI"
assert_eq "$(cat "$TMP/iso-x86/iso/EFI/BOOT/BOOTX64.EFI")" "x86-efi-stub" "x86 EFI stub content"
assert_contains "$(cat "$TMP/iso-x86/iso/loader/entries/tom-live.conf")" "console=ttyS0" "x86 live console"
python3 - "$TMP/iso-x86/iso/tom/manifest.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
assert m["platform"] == "x86" and m["arch"] == "x86_64"
assert m["boot"]["efi"] == "EFI/BOOT/BOOTX64.EFI"
assert m["boot"]["kind"] == "kernel-initramfs"
assert m["boot"]["kernel"] == "boot/vmlinuz-tom"
assert "bash" not in m["mirror"]["package_names"]
print("ok - x86 ISO uses BOOTX64.EFI and x86_64 mirror boot layout")
PY

tom_fixture_root "$TMP/root-arm" "$TMP/mirror" --user alice --profile recommended >/dev/null
"$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/root-arm" --mirror "$TMP/mirror" \
  --output "$TMP/iso-arm" --fixture >/dev/null
assert_file "$TMP/iso-arm/iso/EFI/BOOT/BOOTAA64.EFI"
assert_contains "$(cat "$TMP/iso-arm/iso/loader/entries/tom-live.conf")" "linux /EFI/Linux/tom-live.efi" "arm UKI entry"
python3 - "$TMP/iso-arm/iso/tom/manifest.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
assert m["platform"] == "aarch64" and m["arch"] == "aarch64"
assert m["boot"]["efi"] == "EFI/BOOT/BOOTAA64.EFI"
assert m["boot"]["kind"] == "uki"
print("ok - aarch64 ISO uses BOOTAA64.EFI and UKI entry")
PY
"$PROJECT_ROOT/bin/tom-iso-build" --verify "$TMP/iso-x86" >/dev/null
"$PROJECT_ROOT/bin/tom-iso-build" --verify "$TMP/iso-arm" >/dev/null
pass "aarch64 and x86_64 ISOs carry correct EFI stub names, console options and verifiable payloads"

runner="$PROJECT_ROOT/testbed/bin/tom-testbed"
args=$(cat <<<"$(grep -n 'virtio-scsi-pci\|virtio-blk-pci\|virtio-gpu-pci\|virtio-rng-pci\|-nic none' "$runner")")
assert_contains "$args" "virtio-scsi-pci" "testbed virtio-scsi device"
assert_contains "$args" "virtio-blk-pci" "testbed virtio-blk device"
assert_contains "$args" "virtio-gpu-pci" "testbed virtio-gpu device"
assert_contains "$args" "virtio-rng-pci" "testbed virtio-rng device"
assert_contains "$args" "-nic none" "testbed offline NIC"
pass "testbed QEMU profiles expose the expected offline virtio device variants"

if command -v qemu-system-aarch64 >/dev/null 2>&1; then
  skip "T8 real TPM2/virtio-net/NVMe/SeaBIOS/OVMF variant boots" \
    "skipped until a bootable real-Arch Tom ISO exists (contract: q35+OVMF/SeaBIOS, swtpm TPM2, virtio/e1000e/NVMe)"
else
  skip "T8 real device variant boots" "qemu-system-aarch64 not installed"
fi

echo
echo "T8 virtual device artifact checks passed (VM variant boots pending)."
