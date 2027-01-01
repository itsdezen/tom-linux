#!/bin/bash
# S0 (boot chain) — UKI/systemd-boot and Limine config generation, LUKS2+Btrfs
# fstab/crypttab/cmdline, hardware cmdline drop-ins, idempotency and errors.
# Pure fixture roots: no real mkinitcpio/ukify/Limine or host mutation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

CHAIN="$PROJECT_ROOT/bin/tom-boot-chain"
assert_file "$CHAIN"
[[ -x $CHAIN ]] || fail "tom-boot-chain is not executable"
assert_file "$PROJECT_ROOT/lib/tom/boot_chain.py"
pass "boot chain tool is present"

ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"
LUKS_UUID="33333333-3333-4333-8333-333333333333"

make_kernel_root() {
  local root=$1
  mkdir -p "$root/usr/lib/modules/6.12-tom" "$root/boot"
  printf 'linux-tom\n' >"$root/usr/lib/modules/6.12-tom/pkgbase"
  printf 'vmlinuz\n' >"$root/usr/lib/modules/6.12-tom/vmlinuz"
  printf 'vmlinuz\n' >"$root/boot/vmlinuz-linux-tom"
  printf 'initramfs\n' >"$root/boot/initramfs-linux-tom.img"
}

tree_hash() {
  python3 - "$1" <<'PY'
import hashlib, sys
from pathlib import Path
root = Path(sys.argv[1])
h = hashlib.sha256()
for path in sorted(root.rglob("*")):
    rel = path.relative_to(root).as_posix()
    if path.is_symlink():
        h.update(f"L {rel} -> {path.readlink()}\n".encode())
    elif path.is_dir():
        h.update(f"D {rel} {path.stat().st_mode & 0o777:o}\n".encode())
    elif path.is_file():
        h.update(f"F {rel} {path.stat().st_mode & 0o777:o} ".encode())
        h.update(hashlib.sha256(path.read_bytes()).hexdigest().encode() + b"\n")
print(h.hexdigest())
PY
}

run_chain() {
  local root=$1
  shift
  "$CHAIN" --root "$root" --platform aarch64 \
    --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" "$@"
}

# --- systemd-boot / UKI, plain Btrfs -----------------------------------------
root="$TMP/systemd"
make_kernel_root "$root"
out=$(run_chain "$root" --backend systemd-boot)
assert_contains "$out" "boot chain: backend systemd-boot, platform aarch64" "systemd-boot summary"
assert_contains "$out" "cmdline: root=UUID=$ROOT_UUID rootflags=subvol=@ rw quiet loglevel=3 splash plymouth.ignore-serial-consoles console=tty0" "the passphrase is asked on the screen"

for f in \
  etc/fstab etc/crypttab etc/kernel/cmdline etc/kernel/uki.conf \
  etc/mkinitcpio.conf.d/tom.conf etc/mkinitcpio.d/linux-tom.preset \
  boot/loader/loader.conf boot/loader/entries/tom-linux-tom-6.12-tom.conf \
  var/lib/tom/boot/base-cmdline var/lib/tom/boot-chain.json; do
  assert_file "$root/$f"
done
pass "systemd-boot/UKI boot chain writes config, fstab, crypttab and state"

fstab=$(cat "$root/etc/fstab")
assert_contains "$fstab" "PARTUUID=$ESP_UUID /boot vfat fmask=0137,dmask=0027 0 2" "fstab ESP"
assert_contains "$fstab" "UUID=$ROOT_UUID / btrfs subvol=@,compress=zstd:3,noatime 0 0" "fstab root btrfs"
assert_contains "$fstab" "/home btrfs subvol=@home" "fstab home subvol"
assert_contains "$fstab" "/.snapshots btrfs subvol=@snapshots" "fstab snapshots subvol"
assert_contains "$fstab" "/var/log btrfs subvol=@log" "fstab log subvol"
crypttab=$(cat "$root/etc/crypttab")
assert_not_contains "$crypttab" "cryptroot UUID=" "plain crypttab has no active mapping"
[[ ! -e $root/etc/crypttab.initramfs ]] || fail "plain root has no crypttab.initramfs"
assert_contains "$(cat "$root/etc/kernel/cmdline")" "root=UUID=$ROOT_UUID rootflags=subvol=@ rw" "kernel cmdline"
assert_not_contains "$(cat "$root/etc/kernel/cmdline")" "rd.luks" "plain cmdline has no luks"
assert_contains "$(cat "$root/etc/kernel/uki.conf")" "Cmdline = /etc/kernel/cmdline" "uki.conf cmdline"
hooks=$(cat "$root/etc/mkinitcpio.conf.d/tom.conf")
assert_contains "$hooks" 'COMPRESSION="gzip"' "mkinitcpio compressed initramfs"
assert_contains "$hooks" "MODULES=(btrfs)" "mkinitcpio btrfs module"
assert_contains "$hooks" "HOOKS=(systemd autodetect microcode modconf kms keyboard sd-vconsole block filesystems)" "mkinitcpio hooks"
assert_not_contains "$hooks" "sd-encrypt" "plain hooks have no sd-encrypt"
preset=$(cat "$root/etc/mkinitcpio.d/linux-tom.preset")
assert_contains "$preset" 'ALL_kver="/boot/vmlinuz-linux-tom"' "preset kernel"
assert_contains "$preset" 'default_image="/boot/initramfs-linux-tom.img"' "preset initramfs"
assert_contains "$preset" 'default_uki="/boot/EFI/Linux/tom-linux-tom-6.12-tom.efi"' "preset UKI"
assert_contains "$(cat "$root/boot/loader/loader.conf")" "default tom-linux-tom-6.12-tom.conf" "loader default"
assert_contains "$(cat "$root/boot/loader/loader.conf")" "editor no" "loader editor disabled"
assert_contains "$(cat "$root/boot/loader/entries/tom-linux-tom-6.12-tom.conf")" "linux /EFI/Linux/tom-linux-tom-6.12-tom.efi" "loader UKI entry"
pass "fstab, crypttab, mkinitcpio/UKI preset and systemd-boot files have expected contents"

# Idempotent rerun leaves the tree byte-for-byte identical.
before=$(tree_hash "$root")
run_chain "$root" --backend systemd-boot >/dev/null
assert_eq "$(tree_hash "$root")" "$before" "systemd-boot rerun idempotent"
pass "re-running the boot chain is idempotent"

# --- hardware cmdline drop-ins are merged and deduplicated -------------------
mkdir -p "$root/etc/cmdline.d" "$root/etc/limine-entry-tool.d"
printf 'acpi_osi=Linux quiet loglevel=3 rw\n' >"$root/etc/cmdline.d/10-quirk.conf"
printf 'KERNEL_CMDLINE[default]+=" intel_iommu=on quiet"\n' >"$root/etc/limine-entry-tool.d/20-intel.conf"
printf '# comment\n\n' >"$root/etc/limine-entry-tool.d/90-empty.conf"
out=$(run_chain "$root" --backend systemd-boot)
cmdline=$(cat "$root/etc/kernel/cmdline")
assert_contains "$cmdline" "acpi_osi=Linux" "hardware cmdline.d token"
assert_contains "$cmdline" "intel_iommu=on" "hardware limine drop-in token"
assert_eq "$(tr ' ' '\n' <<<"$cmdline" | grep -cx 'quiet')" "1" "duplicate quiet token merged once"
assert_eq "$(tr ' ' '\n' <<<"$cmdline" | grep -cx 'loglevel=3')" "1" "duplicate loglevel token merged once"
assert_eq "$(tr ' ' '\n' <<<"$cmdline" | grep -cx 'rw')" "1" "duplicate rw token merged once"
base=$(cat "$root/var/lib/tom/boot/base-cmdline")
assert_not_contains "$base" "intel_iommu=on" "base cmdline stays hardware-free"
assert_contains "$(cat "$root/boot/loader/entries/tom-linux-tom-6.12-tom.conf")" "tom-linux-tom-6.12-tom.efi" "UKI entry remains"
state_json=$(cat "$root/var/lib/tom/boot-chain.json")
assert_contains "$state_json" '"cmdline": "root=UUID=' "boot chain state cmdline"
before=$(tree_hash "$root")
run_chain "$root" --backend systemd-boot >/dev/null
assert_eq "$(tree_hash "$root")" "$before" "hardware drop-in rerun idempotent"
pass "hardware cmdline drop-ins merge into the boot chain without duplicates"

# --- LUKS2 + Btrfs + extra cmdline ------------------------------------------
enc="$TMP/encrypted"
make_kernel_root "$enc"
out=$(run_chain "$enc" --backend systemd-boot --encrypt --luks-uuid "$LUKS_UUID" \
  --cmdline-extra "quiet loglevel=3 intel_iommu=on")
cmdline=$(cat "$enc/etc/kernel/cmdline")
assert_contains "$cmdline" "rd.luks.name=$LUKS_UUID=cryptroot" "luks cmdline"
assert_contains "$cmdline" "rd.luks.options=discard" "luks discard option"
assert_contains "$cmdline" "root=UUID=$ROOT_UUID rootflags=subvol=@,x-systemd.device-timeout=0 rw quiet loglevel=3 splash plymouth.ignore-serial-consoles console=tty0" "the boot waits for the passphrase as long as it takes"
assert_contains "$cmdline" "console=tty0 intel_iommu=on" "extra cmdline comes last"
assert_eq "$(tr ' ' '\n' <<<"$cmdline" | grep -cx 'quiet')" "1" "extra quiet token is deduplicated"
assert_eq "$(tr ' ' '\n' <<<"$cmdline" | grep -cx 'loglevel=3')" "1" "extra loglevel token is deduplicated"
assert_contains "$(cat "$enc/etc/crypttab.initramfs")" "cryptroot UUID=$LUKS_UUID none luks,discard" "initramfs crypttab mapping"
assert_not_contains "$(cat "$enc/etc/crypttab")" "cryptroot" "root crypttab has no active root mapping"
assert_contains "$(cat "$enc/etc/crypttab")" "Generated by tom-boot-chain" "root crypttab stays as generated comments"
[[ $(stat -c %a "$enc/etc/crypttab.initramfs" 2>/dev/null || stat -f %Lp "$enc/etc/crypttab.initramfs") == 600 ]] || fail "crypttab.initramfs is private"
assert_contains "$(cat "$enc/etc/mkinitcpio.conf.d/tom.conf")" "block sd-encrypt filesystems" "sd-encrypt hook"
assert_contains "$out" "cmdline: rd.luks.name=$LUKS_UUID=cryptroot" "encrypted summary"
before=$(tree_hash "$enc")
run_chain "$enc" --backend systemd-boot --encrypt --luks-uuid "$LUKS_UUID" \
  --cmdline-extra "quiet loglevel=3 intel_iommu=on" >/dev/null
assert_eq "$(tree_hash "$enc")" "$before" "encrypted rerun idempotent"
pass "LUKS2 + Btrfs cmdline, crypttab and initramfs hooks generate deterministically"

# --- Limine backend ----------------------------------------------------------
lim="$TMP/limine"
make_kernel_root "$lim"
out=$(run_chain "$lim" --backend limine)
assert_contains "$out" "boot chain: backend limine, platform aarch64" "limine summary"
limine_conf=$(cat "$lim/boot/limine.conf")
assert_contains "$limine_conf" "timeout: 3" "limine timeout"
assert_contains "$limine_conf" "default_entry: 1" "limine default entry"
assert_contains "$limine_conf" "editor_enabled: no" "limine editor disabled"
assert_contains "$limine_conf" "path: boot():/vmlinuz-linux-tom" "limine kernel path"
assert_contains "$limine_conf" "module_path: boot():/initramfs-linux-tom.img" "limine initramfs path"
assert_contains "$limine_conf" "kernel_cmdline: root=UUID=$ROOT_UUID rootflags=subvol=@ rw" "limine cmdline"
default_limine=$(cat "$lim/etc/default/limine")
assert_contains "$default_limine" 'ESP_PATH="/boot"' "limine ESP path"
assert_contains "$default_limine" "KERNEL_CMDLINE[default]=\"root=UUID=$ROOT_UUID rootflags=subvol=@ rw quiet loglevel=3 splash plymouth.ignore-serial-consoles console=tty0\"" "limine default cmdline"
[[ ! -e $lim/etc/kernel/uki.conf ]] || fail "limine backend must not write UKI config"
[[ ! -e $lim/boot/loader/loader.conf ]] || fail "limine backend must not write systemd-boot loader config"
preset=$(cat "$lim/etc/mkinitcpio.d/linux-tom.preset")
assert_contains "$preset" 'default_image="/boot/initramfs-linux-tom.img"' "limine preset initramfs"
assert_not_contains "$preset" "default_uki" "limine preset has no UKI"
before=$(tree_hash "$lim")
run_chain "$lim" --backend limine >/dev/null
assert_eq "$(tree_hash "$lim")" "$before" "limine rerun idempotent"
pass "Limine backend generates limine.conf/default/limine and stays idempotent"

# --- boot splash --------------------------------------------------------------
python3 -B "$PROJECT_ROOT/packages/tom-splash/render-assets.py" --check
splash="$TMP/splash"
make_kernel_root "$splash"
bash "$PROJECT_ROOT/packages/install-files.sh" tom-splash "$splash" >/dev/null
run_chain "$splash" --backend limine --encrypt --luks-uuid "$LUKS_UUID" >/dev/null
assert_contains "$(cat "$splash/etc/mkinitcpio.conf.d/tom.conf")" "sd-vconsole block sd-encrypt" \
  "no splash hook while the plymouth package is missing"
[[ ! -e $splash/etc/plymouth ]] || fail "no splash configuration without plymouth"
mkdir -p "$splash/usr/lib/initcpio/install" "$splash/etc/skel/.config/tom"
printf 'build() { :; }\n' >"$splash/usr/lib/initcpio/install/plymouth"
run_chain "$splash" --backend limine --encrypt --luks-uuid "$LUKS_UUID" >/dev/null
assert_contains "$(cat "$splash/etc/mkinitcpio.conf.d/tom.conf")" \
  "HOOKS=(systemd autodetect microcode modconf kms keyboard sd-vconsole plymouth tom-splash block sd-encrypt filesystems)" \
  "the splash starts before the disk is unlocked"
assert_contains "$(cat "$splash/etc/plymouth/plymouthd.conf")" "Theme=tom
ShowDelay=0" "splash configuration"
printf 'language = vi\n' >"$splash/etc/skel/.config/tom/language.conf"
run_chain "$splash" --backend systemd-boot --encrypt --luks-uuid "$LUKS_UUID" >/dev/null
assert_contains "$(cat "$splash/etc/plymouth/plymouthd.conf")" "Theme=tom-vi" "splash in the language of the desktop"
rm "$splash/usr/share/plymouth/themes/tom/tom.script"
run_chain "$splash" --backend limine >/dev/null
assert_not_contains "$(cat "$splash/etc/mkinitcpio.conf.d/tom.conf")" "plymouth" "a damaged theme falls back to the console"
pass "the boot splash is set up only where it is installed"

python3 - "$PROJECT_ROOT" <<'PY'
import configparser, json, re, sys
from pathlib import Path
root = Path(sys.argv[1])
base = root / "packages/tom-splash"
script = (base / "tom/tom.script").read_text(encoding="utf-8")
# The boot splash has its own neutral white-on-black palette, independent of
# the desktop theme.
colors = {
    "background": "#000000",
    "foreground": "#ffffff",
    "muted": "#9b9b9b",
    "accent": "#ffffff",
    "error": "#e5776f",
}


def channels(token):
    text = colors[token]
    return [int(text[index:index + 2], 16) / 255 for index in (1, 3, 5)]


def assert_color(found, token, label):
    wanted = channels(token)
    parsed = [float(value) for value in re.findall(r"[\d.]+", found)]
    assert len(parsed) == 3, (label, found)
    assert all(abs(a - b) < 1e-5 for a, b in zip(parsed, wanted)), (label, parsed, wanted)


for key in ("Top", "Bottom"):
    match = re.search(rf"Window\.SetBackground{key}Color\(([^)]+)\)", script)
    assert match, key
    assert_color(match[1], "background", "background " + key)
for name, token in (("text", "foreground"), ("muted", "muted"), ("accent", "accent")):
    found = []
    for channel in ("red", "green", "blue"):
        match = re.search(rf"global\.{name}_{channel} = ([\d.]+);", script)
        assert match, (name, channel)
        found.append(match[1])
    assert_color(" ".join(found), token, name)
callback = re.search(r"fun progress_callback\(duration, progress\) \{(.*?)\n\}", script, re.S)
assert callback and "advance(progress);" in callback[1], "real boot progress is used"
assert "WAIT_LIMIT" not in callback[1], "real boot progress is not held back by the synthetic cap"
texts = {}
for name in ("tom", "tom-vi"):
    theme = configparser.ConfigParser(interpolation=None)
    theme.optionxform = str
    theme.read(base / name / f"{name}.plymouth", encoding="utf-8")
    assert theme["Plymouth Theme"]["ModuleName"] == "script"
    assert theme["script"]["ConsoleLogBackgroundColor"] == "0x" + colors["background"].lstrip("#").lower(), \
        (name, theme["script"]["ConsoleLogBackgroundColor"])
    # Both use the pictures and the script of the first.
    for key in ("ImageDir", "ScriptFile"):
        path = Path(theme["script"][key])
        assert path.parts[:6] == ("/", "usr", "share", "plymouth", "themes", "tom"), path
        assert (base / "tom" / Path(*path.parts[6:])).exists(), path
    texts[name] = theme["script-env-vars"]
used = set(re.findall(r"global\.(Text\w+)", script))
for name, table in texts.items():
    assert set(table) == used and all(table.values()), (name, set(table) ^ used)
for picture in re.findall(r'Image\("([^"]+)"\)', script):
    assert (base / "tom" / picture).is_file(), picture
PY
pass "both languages of the splash have every text, picture and theme color"

# What the initramfs hook changes in the image, with the locale taken from a fixture.
fake="$TMP/fake-system"
mkdir -p "$fake/usr/lib/locale/C.utf8" "$fake/usr/share/locale/nl/LC_MESSAGES"
touch "$fake/usr/lib/locale/C.utf8/LC_CTYPE" "$fake/usr/share/locale/nl/LC_MESSAGES/plymouth.mo"
sed -e "s|=/usr/|=$fake/usr/|" -e 's/sed -i -e/sed -i.bak -e/' \
  "$PROJECT_ROOT/packages/tom-splash/tom-splash.install-hook" >"$TMP/splash-hook"
keyboard() {
  local BUILDROOT="$TMP/image"
  rm -rf "$BUILDROOT"
  mkdir -p "$BUILDROOT/etc"
  printf 'KEYMAP=x\n%s\n' "$1" >"$BUILDROOT/etc/vconsole.conf"
  (add_file() { :; }; . "$TMP/splash-hook"; build)
  sed 1d "$BUILDROOT/etc/vconsole.conf" | tr '\n' ' '
}
assert_eq "$(keyboard $'XKBLAYOUT=ru\nXKBVARIANT=phonetic')" "XKBLAYOUT=us " "Latin letters for a Cyrillic layout"
assert_eq "$(keyboard $'XKBLAYOUT=de\nXKBVARIANT=neo')" "XKBLAYOUT=de XKBVARIANT=neo " "Latin layouts are kept"
assert_eq "$(keyboard $'XKBLAYOUT=rs\nXKBVARIANT=latin')" "XKBLAYOUT=rs XKBVARIANT=latin " "a Latin variant is kept"
assert_contains "$(cat "$TMP/image/etc/systemd/system/plymouth-start.service.d/tom-splash.conf")" \
  "LC_CTYPE=C.UTF-8" "the splash can draw every letter"
pass "the splash asks with a keyboard that can type the passphrase"

# --- multiple kernels --------------------------------------------------------
multi="$TMP/multi"
make_kernel_root "$multi"
mkdir -p "$multi/usr/lib/modules/6.13-zen"
printf 'linux-zen\n' >"$multi/usr/lib/modules/6.13-zen/pkgbase"
printf 'vmlinuz\n' >"$multi/usr/lib/modules/6.13-zen/vmlinuz"
run_chain "$multi" --backend systemd-boot >/dev/null
for f in boot/loader/entries/tom-linux-tom-6.12-tom.conf boot/loader/entries/tom-linux-zen-6.13-zen.conf \
  etc/mkinitcpio.d/linux-tom.preset etc/mkinitcpio.d/linux-zen.preset; do
  assert_file "$multi/$f"
done
pass "multiple installed kernels get loader entries and presets"
# Arch Linux ARM base layout: mkinitcpio preset with version ALL_kver and
# /boot/Image instead of usr/lib/modules/<kver>/{pkgbase,vmlinuz}.
arm="$TMP/arm"
dry_unmanaged="$TMP/unmanaged"
mkdir -p "$dry_unmanaged"
mkdir -p "$arm/usr/lib/modules/7.1.6-1-aarch64-ARCH" "$arm/etc/mkinitcpio.d" "$arm/boot"
printf 'modules\n' >"$arm/usr/lib/modules/7.1.6-1-aarch64-ARCH/modules.dep"
printf 'kernel\n' >"$arm/boot/Image"
cat >"$arm/etc/mkinitcpio.d/linux-aarch64.preset" <<'PRESET'
ALL_kver="7.1.6-1-aarch64-ARCH"
PRESETS=('default')
default_image="/boot/initramfs-linux.img"
PRESET
"$CHAIN" --root "$arm" --backend limine --platform aarch64 \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" >/dev/null
assert_contains "$(cat "$arm/etc/mkinitcpio.d/linux-aarch64.preset")" 'ALL_kver="/boot/Image"' "ARM preset kernel image"
assert_contains "$(cat "$arm/boot/limine.conf")" "path: boot():/Image" "ARM limine kernel path"
python3 - "$arm/var/lib/tom/boot-chain.json" <<'PYARM'
import json, sys
state = json.load(open(sys.argv[1]))
assert state["kernels"] == [{
    "pkgbase": "linux-aarch64", "kver": "7.1.6-1-aarch64-ARCH",
    "image": "boot/Image", "initramfs": "boot/initramfs-linux.img",
}], state
PYARM
pass "Arch Linux ARM preset/Image kernel layout is discovered"

# The generated preset has a path-style ALL_kver; a second run must resolve it.
before=$(tree_hash "$arm")
run_chain "$arm" --backend limine >/dev/null
assert_eq "$(tree_hash "$arm")" "$before" "ARM rerun idempotent"
pass "re-running on an Arch Linux ARM root resolves the path-style ALL_kver"

# Kernel upgrade: pacman replaces the modules, the Image and the preset (it is
# not in the package's backup array) and the hook refreshes the live root.
old_kver=7.1.6-1-aarch64-ARCH
new_kver=7.2.0-1-aarch64-ARCH
upgrade_arm() {
  local root=$1
  rm -rf "$root/usr/lib/modules/$old_kver"
  mkdir -p "$root/usr/lib/modules/$new_kver"
  printf 'modules\n' >"$root/usr/lib/modules/$new_kver/modules.dep"
  printf 'MZ\0Linux version %s (builder)\0' "$new_kver" >"$root/boot/Image"
  cat >"$root/etc/mkinitcpio.d/linux-aarch64.preset" <<PRESET
#ALL_config="/etc/mkinitcpio.conf"
ALL_kver="$new_kver"
PRESETS=('default')
default_image="/boot/initramfs-linux.img"
PRESET
}
upgrade_arm "$arm"
# Even before the hook runs, the packaged preset and Limine agree on names.
assert_contains "$(cat "$arm/boot/limine.conf")" "module_path: boot():/initramfs-linux.img" \
  "limine initramfs matches the packaged preset"
printf 'user edit\n' >>"$arm/etc/fstab"
out=$("$CHAIN" --root "$arm" --refresh)
assert_contains "$out" "refreshed: linux-aarch64 $new_kver (/boot/Image, /boot/initramfs-linux.img)" "ARM refresh"
assert_contains "$(cat "$arm/etc/mkinitcpio.d/linux-aarch64.preset")" 'ALL_kver="/boot/Image"' "refreshed preset"
assert_contains "$(cat "$arm/etc/mkinitcpio.d/linux-aarch64.preset")" \
  'default_image="/boot/initramfs-linux.img"' "refreshed preset initramfs"
assert_contains "$(cat "$arm/boot/limine.conf")" "path: boot():/Image" "refreshed limine kernel"
assert_contains "$(cat "$arm/var/lib/tom/boot-chain.json")" "\"kver\": \"$new_kver\"" "refreshed state"
assert_contains "$(cat "$arm/etc/fstab")" "user edit" "refresh leaves fstab alone"
before=$(tree_hash "$arm")
"$CHAIN" --root "$arm" --refresh >/dev/null
assert_eq "$(tree_hash "$arm")" "$before" "refresh idempotent"
pass "a kernel upgrade that restores the packaged preset keeps Limine bootable"

# UKI names carry the version: entries follow the kernel and the previous UKI
# survives one generation, because the new one is built after the refresh.
uki="$TMP/arm-uki"
mkdir -p "$uki/usr/lib/modules/$old_kver" "$uki/etc/mkinitcpio.d" "$uki/boot"
touch "$uki/usr/lib/modules/$old_kver/modules.dep"
printf 'Linux version %s \n' "$old_kver" >"$uki/boot/Image"
printf 'ALL_kver="%s"\n' "$old_kver" >"$uki/etc/mkinitcpio.d/linux-aarch64.preset"
run_chain "$uki" --backend systemd-boot >/dev/null
printf 'uki\n' >"$uki/boot/EFI/Linux/tom-linux-aarch64-$old_kver.efi"
upgrade_arm "$uki"
"$CHAIN" --root "$uki" --refresh >/dev/null
assert_file "$uki/boot/loader/entries/tom-linux-aarch64-$new_kver.conf"
[[ ! -e $uki/boot/loader/entries/tom-linux-aarch64-$old_kver.conf ]] || fail "stale loader entry kept"
assert_contains "$(cat "$uki/boot/loader/loader.conf")" "default tom-linux-aarch64-$new_kver" "loader default follows kernel"
assert_file "$uki/boot/EFI/Linux/tom-linux-aarch64-$old_kver.efi"
"$CHAIN" --root "$uki" --refresh >/dev/null
assert_file "$uki/boot/EFI/Linux/tom-linux-aarch64-$old_kver.efi"
old_uki="$uki/boot/EFI/Linux/tom-linux-aarch64-$old_kver.efi"
mv "$uki/usr/lib/modules/$new_kver" "$uki/usr/lib/modules/7.3.0-1-aarch64-ARCH"
printf 'Linux version 7.3.0-1-aarch64-ARCH \n' >"$uki/boot/Image"
"$CHAIN" --root "$uki" --refresh >/dev/null
assert_file "$old_uki"
if out=$("$CHAIN" --root "$uki" --finalize 2>&1); then
  fail "finalize must fail without the new UKI"
fi
assert_contains "$out" "tom-linux-aarch64-7.3.0-1-aarch64-ARCH.efi is missing" "missing UKI"
# 7.2.0 was never built, so 7.1.6 is still the only UKI that boots.
assert_file "$old_uki"
printf 'MZ uki\n' >"$uki/boot/EFI/Linux/tom-linux-aarch64-7.3.0-1-aarch64-ARCH.efi"
"$CHAIN" --root "$uki" --finalize >/dev/null 2>&1
assert_file "$old_uki"
mv "$uki/usr/lib/modules/7.3.0-1-aarch64-ARCH" "$uki/usr/lib/modules/7.4.0-1-aarch64-ARCH"
printf 'Linux version 7.4.0-1-aarch64-ARCH \n' >"$uki/boot/Image"
"$CHAIN" --root "$uki" --refresh >/dev/null
assert_file "$old_uki"
printf 'MZ uki\n' >"$uki/boot/EFI/Linux/tom-linux-aarch64-7.4.0-1-aarch64-ARCH.efi"
"$CHAIN" --root "$uki" --finalize >/dev/null 2>&1
[[ ! -e $old_uki ]] || fail "UKI older than the previous kernel must be removed from the ESP"
assert_file "$uki/boot/EFI/Linux/tom-linux-aarch64-7.3.0-1-aarch64-ARCH.efi"
pass "refresh retargets UKI entries and keeps the last UKI that boots until a newer one is verified"

# --- kernels are never paired with another kernel's image ---------------------
mixed="$TMP/mixed"
make_kernel_root "$mixed"
printf 'tom kernel\n' >"$mixed/usr/lib/modules/6.12-tom/vmlinuz"
rm -f "$mixed/boot/vmlinuz-linux-tom"
mkdir -p "$mixed/usr/lib/modules/$old_kver" "$mixed/etc/mkinitcpio.d"
touch "$mixed/usr/lib/modules/$old_kver/modules.dep"
printf 'Linux version %s \n' "$old_kver" >"$mixed/boot/Image"
printf 'ALL_kver="%s"\ndefault_image="/boot/initramfs-linux.img"\n' "$old_kver" \
  >"$mixed/etc/mkinitcpio.d/linux-aarch64.preset"
for _ in 1 2; do
  run_chain "$mixed" --backend limine >/dev/null
  assert_eq "$(cat "$mixed/boot/vmlinuz-linux-tom")" "tom kernel" "packaged kernel copied to /boot"
  assert_eq "$(grep -E 'path: ' "$mixed/boot/limine.conf" | sed 's/^ *//')" \
    $'path: boot():/vmlinuz-linux-tom\nmodule_path: boot():/initramfs-linux-tom.img\npath: boot():/Image\nmodule_path: boot():/initramfs-linux.img' \
    "mixed kernels keep their own image and initramfs"
  assert_contains "$(cat "$mixed/etc/mkinitcpio.d/linux-tom.preset")" 'ALL_kver="/boot/vmlinuz-linux-tom"' "tom preset image"
  assert_contains "$(cat "$mixed/etc/mkinitcpio.d/linux-aarch64.preset")" 'ALL_kver="/boot/Image"' "stock preset image"
done
printf 'tom kernel 2\n' >"$mixed/usr/lib/modules/6.12-tom/vmlinuz"
"$CHAIN" --root "$mixed" --refresh >/dev/null
assert_eq "$(cat "$mixed/boot/vmlinuz-linux-tom")" "tom kernel 2" "stale /boot kernel copy is replaced"
pass "linux-tom and the stock ARM kernel never share /boot/Image"

expect_chain_error() {
  local root=$1 message=$2
  if out=$(run_chain "$root" --backend limine 2>&1); then
    fail "boot chain must fail: $message"
  fi
  assert_contains "$out" "$message" "$message"
}
printf 'Linux version 9.9.9-other \n' >"$mixed/boot/Image"
expect_chain_error "$mixed" "has no matching modules directory"
printf 'no banner\n' >"$mixed/boot/Image"
mkdir -p "$mixed/usr/lib/modules/7.0.0-1-aarch64-ARCH/kernel"
expect_chain_error "$mixed" "cannot match /boot/Image"
printf 'Linux version 9.9.9-other \n' >"$mixed/boot/Image"
printf 'ALL_kver="%s"\n' "$old_kver" >"$mixed/etc/mkinitcpio.d/linux-aarch64.preset"
expect_chain_error "$mixed" "/boot/Image is kernel 9.9.9-other, not $old_kver"
printf 'Linux version %s \n' "$old_kver" >"$mixed/boot/Image"
printf 'ALL_kver="/boot/Image"\n' >"$mixed/etc/mkinitcpio.d/linux-other.preset"
expect_chain_error "$mixed" "both claim /boot/Image"
pass "ambiguous or mismatched kernel images are errors, not guesses"

out=$("$CHAIN" --root "$dry_unmanaged" --refresh)
assert_contains "$out" "nothing to refresh" "refresh on an unmanaged root"
linked="$TMP/linked"
make_kernel_root "$linked"
rm -rf "${linked:?}/boot"
mkdir -p "$TMP/outside"
ln -s "$TMP/outside" "$linked/boot"
expect_chain_error "$linked" "symlink escapes root"
[[ -z $(ls -A "$TMP/outside") ]] || fail "boot chain wrote outside the root"
pass "refresh ignores unmanaged roots and symlinked directories cannot escape"

# --- boot loader installation ------------------------------------------------
python3 - "$PROJECT_ROOT" "$TMP/loader" <<'PYLOADER'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/lib/tom")
sys.dont_write_bytecode = True
import boot_chain as b

base = Path(sys.argv[2])
cases = {
    ("limine", "aarch64"): ("usr/share/limine/BOOTAA64.EFI", ["EFI/BOOT/BOOTAA64.EFI"]),
    ("limine", "x86_64"): ("usr/share/limine/BOOTX64.EFI", ["EFI/BOOT/BOOTX64.EFI"]),
    ("systemd-boot", "aarch64"): (
        "usr/lib/systemd/boot/efi/systemd-bootaa64.efi",
        ["EFI/BOOT/BOOTAA64.EFI", "EFI/systemd/systemd-bootaa64.efi"]),
    ("systemd-boot", "x86_64"): (
        "usr/lib/systemd/boot/efi/systemd-bootx64.efi",
        ["EFI/BOOT/BOOTX64.EFI", "EFI/systemd/systemd-bootx64.efi"]),
}

def error(call, text):
    try:
        call()
    except b.BootChainError as exc:
        assert text in str(exc), exc
    else:
        raise AssertionError(f"expected: {text}")

for (backend, arch), (source, targets) in cases.items():
    root = base / f"{backend}-{arch}"
    (root / "boot").mkdir(parents=True)
    error(lambda: b.install_bootloader(root, backend, arch), "boot loader missing in target")
    path = root / source
    path.parent.mkdir(parents=True)
    path.write_bytes(b"not an executable")
    error(lambda: b.install_bootloader(root, backend, arch), "not an EFI executable")
    path.write_bytes(b"MZ" + backend.encode())
    assert b.install_bootloader(root, backend, arch) == [f"boot/{t}" for t in targets]
    for target in targets:
        assert (root / "boot" / target).read_bytes() == path.read_bytes(), target
    assert not [p for p in (root / "boot").rglob("*.tom-tmp.*")]
error(lambda: b.bootloader_files("limine", "riscv64"), "no UEFI boot loader")
PYLOADER
pass "Limine and systemd-boot install to the UEFI fallback path for both architectures"

# --- dry-run and error handling ---------------------------------------------
dry="$TMP/dry"
mkdir -p "$dry/usr/lib/modules/6.12-tom" "$dry/boot"
printf 'linux-tom\n' >"$dry/usr/lib/modules/6.12-tom/pkgbase"
printf 'vmlinuz\n' >"$dry/usr/lib/modules/6.12-tom/vmlinuz"
before=$(tree_hash "$dry")
out=$(run_chain "$dry" --backend systemd-boot --dry-run)
assert_contains "$out" "dry-run: boot chain systemd-boot" "dry-run output"
assert_eq "$(tree_hash "$dry")" "$before" "dry-run leaves root unchanged"
out=$(run_chain "$dry" --backend limine --dry-run)
assert_contains "$out" "dry-run: boot chain limine" "dry-run limine output"
assert_eq "$(tree_hash "$dry")" "$before" "dry-run limine leaves root unchanged"
pass "dry-run validates and reports without writing files"

if out=$("$CHAIN" --root "$TMP/missing" --platform aarch64 --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" 2>&1); then
  fail "nonexistent root must fail"
fi
assert_contains "$out" "root does not exist" "missing root error"
if out=$("$CHAIN" --root / --platform aarch64 --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" 2>&1); then
  fail "live root / must be refused"
fi
assert_contains "$out" "refusing" "live root refusal"
empty="$TMP/empty"
mkdir -p "$empty"
if out=$(run_chain "$empty" 2>&1); then
  fail "missing kernel must fail"
fi
assert_contains "$out" "no installed kernel found" "missing kernel error"
if out=$(run_chain "$enc" --encrypt 2>&1); then
  fail "encrypt without luks uuid must fail"
fi
assert_contains "$out" "requires --luks-uuid" "missing luks uuid error"
if out=$(run_chain "$enc" --luks-uuid "$LUKS_UUID" 2>&1); then
  fail "luks uuid without encrypt must fail"
fi
assert_contains "$out" "--luks-uuid requires --encrypt" "luks without encrypt error"
if out=$("$CHAIN" --root "$enc" --platform aarch64 --root-uuid nope --esp-uuid "$ESP_UUID" 2>&1); then
  fail "invalid UUID must fail"
fi
assert_contains "$out" "invalid root UUID" "invalid UUID error"
if out=$(run_chain "$enc" --cmdline-extra $'bad\nline' 2>&1); then
  fail "multiline cmdline extra must fail"
fi
assert_contains "$out" "single line" "multiline cmdline error"
if out=$(run_chain "$enc" --backend bogus 2>&1); then
  fail "unknown backend must fail"
fi
assert_contains "$out" "invalid choice" "unknown backend error"
pass "invalid roots, UUIDs, kernel absence, encryption flags and cmdlines fail clearly"

printf '\nS0 boot chain checks passed.\n'
