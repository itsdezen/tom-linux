#!/bin/bash
# T1 (offline install, aarch64) — host-side installer/ISO artifact checks for
# the Recommended core offline install with LUKS2 + Btrfs and UKI boot. The
# real QEMU reboot/login part stays skipped until a real Arch root/base tarball
# and Arch tooling are available (see docs/architecture.md).

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000

ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"
LUKS_UUID="33333333-3333-4333-8333-333333333333"
HASH_FILE="$TMP/password.hash"
printf '%s\n' '$6$fixture$t1hash' >"$HASH_FILE"

tom_fixture_write_spec "$TMP/spec.json"
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 >/dev/null
tom_fixture_root "$TMP/root" "$TMP/mirror" --user alice --encrypt \
  --luks-uuid "$LUKS_UUID" --password-hash-file "$HASH_FILE" \
  --profile recommended >/dev/null

python3 - "$TMP/root/etc/tom/image-build.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
assert m["platform"] == "aarch64" and m["arch"] == "aarch64"
assert m["image_profile"] == "desktop"
assert m["installer_profile"]["profile"] == "recommended"
assert m["installer_profile"]["modules"] == []
assert m["installer_profile"]["module_packages"] == []
assert m["encrypted"] is True and m["boot_backend"] == "systemd-boot"
assert m["deferred_steps"] == 116
pkgs = sorted(p["name"] for p in m["packages"])
assert pkgs == ["bash", "tom", "tom-boot", "tom-cursors", "tom-desktop",
                "tom-hw", "tom-keyring", "tom-settings"], pkgs
print("ok - T1 root image has Recommended core packages only, no optional modules")
PY
assert_contains "$(cat "$TMP/root/etc/kernel/cmdline")" "rd.luks.name=$LUKS_UUID=cryptroot" "T1 LUKS cmdline"
assert_contains "$(cat "$TMP/root/etc/fstab")" "subvol=@home,compress=zstd:3,noatime" "T1 Btrfs home subvolume"
assert_file "$TMP/root/boot/loader/entries/tom-linux-tom-6.12-tom.conf"
assert_file "$TMP/root/etc/systemd/system/tom-provision-hardware.service"
assert_eq "$(readlink "$TMP/root/etc/systemd/system/multi-user.target.wants/tom-provision-hardware.service")" \
  "/etc/systemd/system/tom-provision-hardware.service" "T1 provisioning unit enabled"
pass "T1 root image matches Recommended core, LUKS2+Btrfs and UKI boot chain"

"$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/root" --mirror "$TMP/mirror" \
  --output "$TMP/iso-out" --fixture >/dev/null
"$PROJECT_ROOT/bin/tom-iso-build" --verify "$TMP/iso-out" >/dev/null
assert_file "$TMP/iso-out/iso/EFI/Linux/tom-live.efi"
assert_file "$TMP/iso-out/iso/tom/root/root.tar.xz"
assert_file "$TMP/iso-out/iso/tom/mirror/aarch64/tom.db"
assert_file "$TMP/iso-out/iso/tom/profiles/recommended.json"
assert_file "$TMP/iso-out/iso/tom/installer/bin/tom-installer"

"$PROJECT_ROOT/bin/tom-installer" --plan --platform aarch64 --profile recommended \
  --encrypt --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --luks-uuid "$LUKS_UUID" \
  --mirror "$TMP/mirror" --fixture --packages-mode fixture --user alice \
  --full-name "Alice Example" --password-hash-file "$HASH_FILE" >"$TMP/plan.json" 2>/dev/null
python3 - "$TMP/plan.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["kind"] == "tom-install-plan" and p["dry_run"] is True
assert p["installer_profile"]["modules"] == []
assert p["encrypted"] is True and p["luks"]["type"] == "luks2"
assert p["btrfs"]["subvolumes"] == ["@", "@home", "@snapshots", "@log"]
assert p["boot_backend"] == "systemd-boot"
assert p["manifest"]["boot"]["type"] == "uki"
assert "rd.luks.name=" in p["manifest"]["boot"]["cmdline"]
assert any(c[:2] == ["cryptsetup", "luksFormat"] for c in p["disk_commands"])
assert any(c[:3] == ["btrfs", "subvolume", "create"] for c in p["disk_commands"])
assert p["boot_commands"][0][-2:] == ["mkinitcpio", "-P"]
assert "t1hash" not in json.dumps(p)
print("ok - T1 offline install plan performs LUKS2+Btrfs layout and UKI boot-image step")
PY
pass "T1 offline installer/ISO artifacts assemble and plan without touching disks"

skip "T1 real VM offline install boot/login" \
  "needs a real Arch Linux ARM base rootfs, Arch tooling (pacman/mkinitcpio/ukify) and bootable Arch ISO; see docs/architecture.md"
skip "T1 first-boot hardware provisioning and desktop login in VM" \
  "needs a booted Arch Tom root image"

echo
echo "T1 offline install artifact checks passed (VM boot pending)."
