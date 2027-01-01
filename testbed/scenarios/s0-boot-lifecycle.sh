#!/bin/bash
# S0 (boot lifecycle) — kernel and boot loader upgrades on the ESP: the working
# kernel is saved before the transaction and stays the default until the new
# images are verified, failed upgrades never drop the last bootable kernel,
# rollback restores it, and boot loader updates respect foreign and signed
# binaries. Hermetic: roots are fixture trees, hooks are called in pacman order.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PYTHONDONTWRITEBYTECODE=1
CHAIN="$PROJECT_ROOT/bin/tom-boot-chain"
ROOT_UUID=11111111-1111-4111-8111-111111111111
ESP_UUID=22222222-2222-4222-8222-222222222222
K1=7.1.6-1-aarch64-ARCH
K2=7.2.0-1-aarch64-ARCH
K3=7.3.0-1-aarch64-ARCH

tree_hash() {
  (cd "$1" && find . -type f | LC_ALL=C sort | xargs shasum -a 256 | shasum -a 256)
}

# What the Arch Linux ARM kernel package does: replace modules, Image and preset.
install_kernel() {
  local root=$1 kver=$2
  rm -rf "$root"/usr/lib/modules/*
  mkdir -p "$root/usr/lib/modules/$kver" "$root/etc/mkinitcpio.d" "$root/boot"
  printf 'modules\n' >"$root/usr/lib/modules/$kver/modules.dep"
  printf 'MZ\0Linux version %s (builder)\0' "$kver" >"$root/boot/Image"
  printf 'ALL_kver="%s"\nPRESETS=("default")\ndefault_image="/boot/initramfs-linux.img"\n' "$kver" \
    >"$root/etc/mkinitcpio.d/linux-aarch64.preset"
}
build_images() {
  local root=$1 kver=$2
  printf 'initramfs %s\n' "$kver" >"$root/boot/initramfs-linux.img"
  [[ ! -d $root/boot/EFI/Linux ]] || printf 'MZ uki %s\n' "$kver" >"$root/boot/EFI/Linux/tom-linux-aarch64-$kver.efi"
}
chain() {
  local root=$1
  shift
  "$CHAIN" --root "$root" "$@" 2>&1
}
new_root() {
  local root=$1 backend=$2
  mkdir -p "$root/usr/share/limine" "$root/usr/lib/systemd/boot/efi"
  printf 'MZ Limine 1\n' >"$root/usr/share/limine/BOOTAA64.EFI"
  printf 'MZ #### LoaderInfo: systemd-boot 1 ####\n' >"$root/usr/lib/systemd/boot/efi/systemd-bootaa64.efi"
  install_kernel "$root" "$K1"
  chain "$root" --backend "$backend" --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" >/dev/null
  build_images "$root" "$K1"
  chain "$root" --finalize >/dev/null
}
# Entries as "default|title path module_path" lines, in menu order.
menu() {
  awk '/^default_entry:/ { d = $2 } /^\// { n++; t = $0 } / path: / { p = $2 }
    /module_path: / { printf "%s%s %s %s\n", (n == d ? "*" : ""), t, p, $2 }' "$1/boot/limine.conf"
}
CURRENT="/Tom boot():/Image boot():/initramfs-linux.img"
SAVED="boot():/tom-previous/linux-aarch64/kernel boot():/tom-previous/linux-aarch64/initramfs"

# --- successful upgrade --------------------------------------------------------
lim="$TMP/limine"
new_root "$lim" limine
assert_eq "$(menu "$lim")" "*$CURRENT" "fresh menu"
assert_contains "$(chain "$lim" --save-previous)" "saved linux-aarch64 $K1" "save output"
assert_eq "$(menu "$lim")" "$CURRENT"$'\n'"*/Tom (previous $K1) $SAVED" "saved copy boots during the transaction"
before=$(tree_hash "$lim")
chain "$lim" --save-previous >/dev/null
assert_eq "$(tree_hash "$lim")" "$before" "saving is idempotent"
install_kernel "$lim" "$K2"
chain "$lim" --refresh >/dev/null
assert_eq "$(menu "$lim")" "$CURRENT"$'\n'"*/Tom (previous $K1) $SAVED" "previous stays default before mkinitcpio"
build_images "$lim" "$K2"
assert_contains "$(chain "$lim" --finalize)" "verified: linux-aarch64 $K2" "finalize output"
assert_eq "$(menu "$lim")" "*$CURRENT"$'\n'"/Tom (previous $K1) $SAVED" "verified kernel becomes the default"
assert_contains "$(cat "$lim/boot/tom-previous/linux-aarch64/kernel" | tr -d '\0')" "$K1" "saved image"
assert_eq "$(cat "$lim/boot/tom-previous/linux-aarch64/initramfs")" "initramfs $K1" "saved initramfs"
before=$(tree_hash "$lim")
chain "$lim" --refresh >/dev/null
chain "$lim" --finalize >/dev/null
assert_eq "$(tree_hash "$lim")" "$before" "refresh and finalize are idempotent"
[[ -z $(find "$lim" -name '*tom-tmp*') ]] || fail "temporary files left behind"
pass "an upgrade switches the default only after the new images are verified"

# --- failed upgrades -------------------------------------------------------------
chain "$lim" --save-previous >/dev/null
install_kernel "$lim" "$K3"
chain "$lim" --refresh >/dev/null
# mkinitcpio failed: the old initramfs is still there, but for another kernel.
if out=$(chain "$lim" --finalize); then
  fail "a stale initramfs must not be accepted"
fi
assert_contains "$out" "initramfs-linux.img was not rebuilt for $K3" "stale initramfs"
assert_contains "$out" "the previous kernel stays the default" "failed upgrade advice"
assert_eq "$(menu "$lim")" "$CURRENT"$'\n'"*/Tom (previous $K2) $SAVED" "failed upgrade boots the previous kernel"
chain "$lim" --refresh >/dev/null
if chain "$lim" --finalize >/dev/null; then
  fail "repeating refresh must not accept the stale initramfs"
fi
# The next transaction must not overwrite the good copy with the broken pair.
assert_contains "$(chain "$lim" --save-previous)" "keeping the saved kernel" "broken pair is not saved"
assert_eq "$(cat "$lim/boot/tom-previous/linux-aarch64/initramfs")" "initramfs $K2" "good copy kept"
rm "$lim/boot/initramfs-linux.img"
if out=$(chain "$lim" --finalize); then
  fail "a missing initramfs must not be accepted"
fi
assert_contains "$out" "/boot/initramfs-linux.img is missing" "missing initramfs"
# Fixing the cause and finalizing again completes the upgrade.
build_images "$lim" "$K3"
chain "$lim" --finalize >/dev/null
assert_eq "$(menu "$lim")" "*$CURRENT"$'\n'"/Tom (previous $K2) $SAVED" "repaired upgrade"
pass "a failed initramfs build keeps the previous kernel as the default"

# pacman aborted after the save hook: nothing changed and the root still boots.
aborted="$TMP/aborted"
new_root "$aborted" limine
chain "$aborted" --save-previous >/dev/null
assert_eq "$(menu "$aborted")" "$CURRENT"$'\n'"*/Tom (previous $K1) $SAVED" "aborted transaction menu"
chain "$aborted" --finalize >/dev/null
assert_eq "$(menu "$aborted")" "*$CURRENT" "identical previous kernel is not listed"
pass "an aborted transaction leaves a bootable default"

# --- rollback ----------------------------------------------------------------------
if out=$(chain "$lim" --rollback); then
  fail "rollback without the old modules must fail"
fi
assert_contains "$out" "modules for $K2 are not installed" "rollback needs modules"
# A snapshot restores the root filesystem; the ESP keeps the newer kernel.
rolled="$TMP/rolled"
cp -R "$lim" "$rolled"
mv "$rolled/usr/lib/modules/$K3" "$rolled/usr/lib/modules/$K2"
sed "s/$K3/$K2/" "$lim/var/lib/tom/boot-chain.json" >"$rolled/var/lib/tom/boot-chain.json"
damaged="$TMP/damaged"
cp -R "$rolled" "$damaged"
chain "$rolled" --rollback >/dev/null
assert_contains "$(tr -d '\0' <"$rolled/boot/Image")" "$K2" "rollback image"
assert_eq "$(cat "$rolled/boot/initramfs-linux.img")" "initramfs $K2" "rollback initramfs"
assert_eq "$(menu "$rolled")" "*$CURRENT" "rollback menu"
# The same after a package downgrade, where the state already names the new kernel.
downgraded="$TMP/downgraded"
cp -R "$lim" "$downgraded"
mv "$downgraded/usr/lib/modules/$K3" "$downgraded/usr/lib/modules/$K2"
chain "$downgraded" --rollback >/dev/null
assert_eq "$(menu "$downgraded")" "*$CURRENT" "downgrade menu"
printf 'x' >>"$damaged/boot/tom-previous/linux-aarch64/initramfs"
before=$(tree_hash "$damaged")
if out=$(chain "$damaged" --rollback); then
  fail "a damaged copy must not be restored"
fi
assert_contains "$out" "saved file is damaged" "damaged copy"
assert_eq "$(tree_hash "$damaged")" "$before" "failed rollback changes nothing"
printf '{"kernels": [{"pkgbase": "../../etc", "kver": "1", "image": "etc/passwd", "initramfs": null, "sha256": {}}]}' \
  >"$damaged/boot/tom-previous/manifest.json"
assert_contains "$(chain "$damaged" --rollback || true)" "no complete previous kernel" "crafted manifest"
pass "rollback restores the saved pair only when its modules and checksums match"

# --- UKI backend --------------------------------------------------------------------
uki="$TMP/uki"
new_root "$uki" systemd-boot
chain "$uki" --save-previous >/dev/null
[[ ! -e $uki/boot/tom-previous/linux-aarch64/initramfs ]] || fail "UKI backend must not copy the initramfs"
install_kernel "$uki" "$K2"
chain "$uki" --refresh >/dev/null
if chain "$uki" --finalize >/dev/null; then fail "missing UKI must fail"; fi
chain "$uki" --save-previous >/dev/null
install_kernel "$uki" "$K3"
chain "$uki" --refresh >/dev/null
if chain "$uki" --finalize >/dev/null; then fail "missing UKI must fail"; fi
assert_file "$uki/boot/EFI/Linux/tom-linux-aarch64-$K1.efi"
cp -R "$uki" "$TMP/uki-rolled"
build_images "$uki" "$K3"
chain "$uki" --finalize >/dev/null
assert_file "$uki/boot/EFI/Linux/tom-linux-aarch64-$K1.efi"
mv "$TMP/uki-rolled/usr/lib/modules/$K3" "$TMP/uki-rolled/usr/lib/modules/$K1"
chain "$TMP/uki-rolled" --rollback >/dev/null
assert_contains "$(cat "$TMP/uki-rolled/boot/loader/loader.conf")" "default tom-linux-aarch64-$K1.conf" "UKI rollback"
pass "two failed upgrades in a row still leave the last working UKI"

# --- boot loader ---------------------------------------------------------------------
loader="$lim/boot/EFI/BOOT/BOOTAA64.EFI"
assert_eq "$(cat "$loader")" "MZ Limine 1" "loader installed"
printf 'MZ Limine 1 signed\n' >"$loader"
chain "$lim" --finalize >/dev/null
assert_eq "$(cat "$loader")" "MZ Limine 1 signed" "a signed copy is kept while the package is unchanged"
printf 'MZ Limine 2\n' >"$lim/usr/share/limine/BOOTAA64.EFI"
assert_contains "$(chain "$lim" --finalize)" "updated boot loader: /boot/EFI/BOOT/BOOTAA64.EFI" "loader update"
assert_eq "$(cat "$loader")" "MZ Limine 2" "loader upgraded"
printf 'broken' >"$lim/usr/share/limine/BOOTAA64.EFI"
assert_contains "$(chain "$lim" --finalize)" "not an EFI executable" "broken loader"
rm "$lim/usr/share/limine/BOOTAA64.EFI"
assert_contains "$(chain "$lim" --finalize)" "install the limine package" "removed loader"
assert_eq "$(cat "$loader")" "MZ Limine 2" "a broken or removed package keeps the working loader"
printf 'MZ #### LoaderInfo: systemd-boot 2 ####\n' >"$uki/usr/lib/systemd/boot/efi/systemd-bootaa64.efi"
chain "$uki" --finalize >/dev/null
assert_contains "$(cat "$uki/boot/EFI/BOOT/BOOTAA64.EFI" "$uki/boot/EFI/systemd/systemd-bootaa64.efi" | grep -c 'boot 2')" 2 \
  "both systemd-boot copies"
foreign="$TMP/foreign"
new_root "$foreign" limine
sed '/"bootloader"/,/}/d' "$foreign/var/lib/tom/boot-chain.json" >"$foreign/state"
mv "$foreign/state" "$foreign/var/lib/tom/boot-chain.json"
printf 'MZ GRUB\n' >"$foreign/boot/EFI/BOOT/BOOTAA64.EFI"
assert_contains "$(chain "$foreign" --finalize)" "leaving it alone" "foreign loader warning"
assert_eq "$(cat "$foreign/boot/EFI/BOOT/BOOTAA64.EFI")" "MZ GRUB" "foreign loader kept"
pass "boot loader upgrades reach the ESP without replacing signed or foreign binaries"

# --- hardware cmdline, disk space, unmounted ESP -------------------------------------
mkdir -p "$uki/etc/cmdline.d" "$lim/etc/cmdline.d"
printf 'nvme.noacpi=1\n' | tee "$uki/etc/cmdline.d/hw.conf" >"$lim/etc/cmdline.d/hw.conf"
printf 'custom=1\n' >"$lim/etc/kernel/cmdline"
chain "$uki" --refresh >/dev/null
chain "$lim" --refresh >/dev/null
assert_contains "$(cat "$uki/etc/kernel/cmdline")" "nvme.noacpi=1" "UKI cmdline follows hardware drop-ins"
assert_contains "$(cat "$lim/boot/limine.conf" "$lim/etc/default/limine" | grep -c nvme.noacpi=1)" 3 "Limine cmdline"
assert_eq "$(cat "$lim/etc/kernel/cmdline")" "custom=1" "an edited cmdline is left alone"

python3 - "$PROJECT_ROOT" "$aborted" "$K1" <<'PY'
import collections, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import boot_chain as b
root = Path(sys.argv[2])
b.shutil.rmtree(root / b.PREVIOUS_DIR)
before = (root / "boot/limine.conf").read_text()

def refused(text, call):
    try:
        call(root)
    except b.BootChainError as exc:
        assert text in str(exc), exc
    else:
        raise AssertionError(text)

real = b.shutil.disk_usage
b.shutil.disk_usage = lambda _path: collections.namedtuple("Usage", "free")(1)
refused("not enough space on /boot", b.save_previous)
b.shutil.disk_usage = real
assert (root / "boot/limine.conf").read_text() == before and not b.load_previous(root)
b.esp_mounted = lambda _root: False
for call in (b.save_previous, b.refresh, b.finalize, b.rollback):
    refused("not mounted on /boot", call)
PY
for action in --save-previous --refresh --finalize --rollback; do
  mkdir -p "$TMP/unmanaged"
  chain "$TMP/unmanaged" "$action" >/dev/null || fail "$action must ignore unmanaged roots"
done
[[ -z $(ls -A "$TMP/unmanaged") ]] || fail "unmanaged root was modified"
pass "hardware cmdline is refreshed; a full or unmounted ESP stops the upgrade"

# tom-boot-rebuild runs the same refresh and verification around mkinitcpio.
if (( EUID != 0 )); then
  rebuild="$TMP/rebuild"
  new_root "$rebuild" limine
  mkdir -p "$rebuild/etc/cmdline.d"
  printf 'quirk=1\n' >"$rebuild/etc/cmdline.d/hw.conf"
  printf '#!/bin/sh\nprintf rebuilt >"%s/boot/initramfs-linux.img"\n' "$rebuild" >"$TMP/mkinitcpio"
  chmod +x "$TMP/mkinitcpio"
  TOM_TARGET_ROOT="$rebuild" TOM_BOOT_BACKEND=initramfs TOM_MKINITCPIO="$TMP/mkinitcpio" \
    "$PROJECT_ROOT/bin/tom-boot-rebuild" >/dev/null
  assert_contains "$(cat "$rebuild/boot/limine.conf")" "quirk=1" "rebuild updates limine.conf"
  printf '#!/bin/sh\nrm "%s/boot/initramfs-linux.img"\n' "$rebuild" >"$TMP/mkinitcpio"
  if TOM_TARGET_ROOT="$rebuild" TOM_BOOT_BACKEND=initramfs TOM_MKINITCPIO="$TMP/mkinitcpio" \
    "$PROJECT_ROOT/bin/tom-boot-rebuild" >/dev/null 2>&1; then
    fail "rebuild must fail when an image is missing"
  fi
  pass "tom-boot-rebuild refreshes boot entries and verifies the images"
else
  pass "tom-boot-rebuild refreshes boot entries # SKIP root ignores fixture overrides"
fi

printf '\nS0 boot lifecycle checks passed.\n'
