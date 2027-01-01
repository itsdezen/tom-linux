#!/bin/bash
# S0 (live ISO) — live system build, live boot entry and cmdline, the installer
# bundle rebuilding the bundled root, and install execution with cleanup.
# Hermetic: pacman, mkinitcpio, mksquashfs and the disk tools are stubs; no
# root, network or real disk. The real boot is described in
# docs/architecture.md.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

if [[ $(id -u) -eq 0 ]]; then
  skip "live ISO checks" "tool stubs are only accepted without root"
  exit 0
fi

TMP=$(cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000 PYTHONDONTWRITEBYTECODE=1
export TOM_INSTALLER_CACHE_DIR="$TMP/verify-cache"

ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"
LUKS_UUID="33333333-3333-4333-8333-333333333333"

# --- fixtures ----------------------------------------------------------------
tom_fixture_write_spec "$TMP/spec.json"
python3 - "$TMP/spec.json" <<'PY'
import json, sys
spec = json.load(open(sys.argv[1]))
for name in ("python", "kmscon", "cryptsetup", "dosfstools", "gptfdisk", "gum", "jq", "plymouth", "tom-splash", "ttf-fantasque-nerd", "tpm2-tss"):
    spec["packages"].append({"name": name, "version": "1", "rel": 1, "arch": "aarch64",
                             "description": name, "files": {f"usr/share/doc/{name}": name}})
json.dump(spec, open(sys.argv[1], "w"))
PY
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 >/dev/null

# Base image: kernel, mkinitcpio layout, a stock account and one live package
# (btrfs-progs) that the mirror does not carry.
python3 - "$TMP" <<'PY'
import io, sys, tarfile
from pathlib import Path
tmp = Path(sys.argv[1])
files = {
    "etc/passwd": "root:x:0:0::/root:/bin/bash\nalarm:x:1000:1000::/home/alarm:/bin/bash\n",
    "etc/shadow": "root:$6$published:1::::::\nalarm:$6$published:1::::::\n",
    "etc/group": "root:x:0:root\nalarm:x:1000:\n",
    "etc/machine-id": "0123456789abcdef0123456789abcdef\n",
    "boot/vmlinuz-linux-tom": "live kernel\n",
    "usr/lib/modules/6.12-tom/pkgbase": "linux-tom\n",
    "usr/lib/modules/6.12-tom/vmlinuz": "live kernel\n",
    "usr/share/zoneinfo/UTC": "TZif",
    "usr/share/limine/BOOTAA64.EFI": "MZ limine",
    "usr/share/doc/pkg/README": "doc\n",
    "usr/share/man/man1/pkg.1": "man\n",
    "usr/share/info/pkg.info": "info\n",
    "usr/share/gir-1.0/Pkg-1.0.gir": "gir\n",
    "usr/include/pkg.h": "header\n",
    "usr/share/locale/de/LC_MESSAGES/pkg.mo": "de\n",
    "usr/share/locale/en/LC_MESSAGES/pkg.mo": "en\n",
    "usr/share/locale/vi/LC_MESSAGES/pkg.mo": "vi\n",
    "usr/share/locale/C/LC_MESSAGES/pkg.mo": "C\n",
}
def write(path, extra):
    with tarfile.open(path, "w:gz") as tar:
        for name, text in {**files, **extra}.items():
            info = tarfile.TarInfo(name)
            info.size = len(text)
            tar.addfile(info, io.BytesIO(text.encode()))
write(tmp / "base.tar.gz", {"var/lib/pacman/local/btrfs-progs-1-1/desc": "%NAME%\nbtrfs-progs\n\n%VERSION%\n1-1\n"})
write(tmp / "base-nobtrfs.tar.gz", {})
PY

STUBS="$TMP/stubs"
mkdir -p "$STUBS"
LOG="$TMP/tools.log"
cat >"$STUBS/pacman" <<SH
#!/bin/bash
printf 'pacman %s\n' "\$*" >>"$LOG"
while [[ \$# -gt 0 ]]; do
  [[ \$1 != --cachedir ]] || printf 'copy\n' >"\$2/left-over.pkg.tar.xz"
  shift
done
SH
printf '#!/bin/bash\nexit 0\n' >"$STUBS/pacman-key"
cat >"$STUBS/mkinitcpio" <<SH
#!/bin/bash
printf 'mkinitcpio %s\n' "\$*" >>"$LOG"
grep -q tom-live "\$TOM_LIVE_ROOT/etc/mkinitcpio-tom-live.conf" || exit 1
[[ ! -e "$TMP/mkinitcpio-error" ]] || echo "==> ERROR: module not found: 'squashfs'"
printf 'live initramfs\n' >"\$TOM_LIVE_ROOT/boot/initramfs-tom-live.img"
SH
cat >"$STUBS/mksquashfs" <<SH
#!/bin/bash
[[ -z \${SOURCE_DATE_EPOCH:-} ]] || { echo "SOURCE_DATE_EPOCH conflicts with -mkfs-time" >&2; exit 1; }
printf 'mksquashfs %s\n' "\${*:3}" >>"$LOG"
rm -rf "$TMP/live-root"
cp -R "\$1" "$TMP/live-root"
printf 'squashfs image\n' >"\$2"
SH
chmod +x "$STUBS"/*
export TOM_ROOT_PACMAN="$STUBS/pacman" TOM_ROOT_PACMAN_KEY="$STUBS/pacman-key"
export TOM_LIVE_MKINITCPIO="$STUBS/mkinitcpio" TOM_LIVE_MKSQUASHFS="$STUBS/mksquashfs"

# --- live system -------------------------------------------------------------
live_build() {
  "$PROJECT_ROOT/bin/tom-live-build" --base-tar "${BASE:-$TMP/base.tar.gz}" --mirror "$TMP/mirror" \
    --platform aarch64 "$@"
}
out=$(live_build --output "$TMP/dry" --dry-run)
assert_contains "$out" "expected in the base image: btrfs-progs" "dry-run names base packages"
[[ ! -e $TMP/dry ]] || fail "dry-run must not write"
: >"$LOG"
out=$(live_build --output "$TMP/live")
assert_contains "$out" "label TOM_ARCH, aarch64 (aarch64), kernel 6.12-tom" "live build summary"
log=$(cat "$LOG")
assert_contains "$log" "cryptsetup dosfstools gptfdisk gum jq kmscon plymouth python tom-splash tpm2-tss ttf-fantasque-nerd" "live packages installed"
assert_contains "$log" "mkinitcpio -k 6.12-tom -c /etc/mkinitcpio-tom-live.conf" "live initramfs command"
assert_contains "$log" "-comp xz -mkfs-time 1700000000 -all-time 1700000000" "squashfs defaults to xz and is reproducible"
live="$TMP/live-root"
assert_eq "$(cat "$TMP/live/vmlinuz")" "live kernel" "live kernel exported"
assert_contains "$(cat "$live/etc/systemd/system/tom-installer.service")" \
  "ExecStart=/usr/lib/tom-live/tom-installer-console" "live installer unit"
assert_eq "$(readlink "$live/etc/systemd/system/multi-user.target.wants/tom-installer.service")" \
  "/etc/systemd/system/tom-installer.service" "live installer enabled"
assert_contains "$(cat "$live/etc/plymouth/plymouthd.conf")" "Theme=tom" "live splash"
assert_contains "$(cat "$live/etc/systemd/system/tom-installer.service")" "plymouth-quit-wait.service" \
  "the installer waits until the splash has left the screen"
assert_contains "$(cat "$live/etc/mkinitcpio-tom-live.conf")" "keyboard plymouth block" "live splash hook"
assert_contains "$(cat "$live/etc/mkinitcpio-tom-live.conf")" 'COMPRESSION="gzip"' "live initramfs is compressed"
for pruned in usr/share/doc usr/share/man usr/share/info usr/share/gir-1.0 usr/include usr/share/locale/de; do
  [[ ! -e $live/$pruned ]] || fail "live root must prune $pruned"
done
for kept in usr/share/locale/en/LC_MESSAGES/pkg.mo usr/share/locale/vi/LC_MESSAGES/pkg.mo usr/share/locale/C/LC_MESSAGES/pkg.mo; do
  assert_file "$live/$kept"
done
for unit in getty@tty1.service sshd.service; do
  assert_eq "$(readlink "$live/etc/systemd/system/$unit")" "/dev/null" "$unit masked"
done
[[ -x $live/usr/lib/tom-live/tom-installer-session && -x $live/usr/lib/tom-live/tom-installer-console &&
  -x $live/usr/local/bin/tom-installer ]] || fail "live installer commands must be executable"
assert_contains "$(cat "$live/usr/lib/tom-live/tom-installer-console")" "--font-name=" "kmscon mono font"
assert_contains "$(cat "$live/usr/lib/tom-live/tom-installer-console")" "--palette-background=" "kmscon Tom palette"
assert_contains "$(cat "$live/usr/lib/tom-live/tom-installer-console")" "theme_color background" "kmscon neutral palette"
assert_not_contains "$(cat "$live/usr/lib/tom-live/tom-installer-console")" "TOM_INSTALLER_THEME" \
  "kmscon palette ignores the desktop theme"
# The launcher sizes the mono font and always uses the neutral black/white palette.
mkdir -p "$TMP/kmscon"
touch "$TMP/kmscon/card0"
printf '1920,1080\n' >"$TMP/fb.size"
cat >"$TMP/kmscon/kmscon" <<SH
#!/bin/bash
printf '%s\n' "\$*" >"$TMP/kmscon/args"
printf '%s\n' "\$COLORTERM" >"$TMP/kmscon/colorterm"
SH
chmod +x "$TMP/kmscon/kmscon"
TOM_INSTALLER_KMSCON="$TMP/kmscon/kmscon" TOM_INSTALLER_DRM_GLOB="$TMP/kmscon/card*" \
  TOM_INSTALLER_THEME="$PROJECT_ROOT/themes/tom-dark/theme.json" TOM_INSTALLER_FB="$TMP/fb.size" \
  TOM_INSTALLER_SESSION=/bin/true "$BASH" "$live/usr/lib/tom-live/tom-installer-console"
kmscon_args=$(cat "$TMP/kmscon/args")
assert_contains "$kmscon_args" "--font-engine=pango" "kmscon pango font engine"
assert_contains "$kmscon_args" "FantasqueSansM Nerd Font Mono" "kmscon Tom mono font"
assert_contains "$kmscon_args" "--font-size=17" "kmscon font size from framebuffer"
assert_contains "$kmscon_args" "--palette-background=0, 0, 0" "kmscon palette background is black"
assert_contains "$kmscon_args" "--palette-foreground=255, 255, 255" "kmscon palette foreground is white"
assert_contains "$kmscon_args" "--palette-blue=255, 255, 255" "kmscon palette blue is neutral white"
assert_contains "$kmscon_args" "--palette-light-blue=255, 255, 255" "kmscon palette light blue is neutral white"
assert_contains "$kmscon_args" "--palette-red=229, 119, 111" "kmscon palette red is only for errors"
assert_contains "$kmscon_args" "--palette-dark-grey=154, 154, 154" "kmscon palette muted grey"
for old in "91, 155, 255" "127, 169, 220" "155, 192, 236"; do
  assert_not_contains "$kmscon_args" "$old" "kmscon has no blue accent: $old"
done
assert_eq "$(cat "$TMP/kmscon/colorterm")" "truecolor" "kmscon truecolor for the TUI"
cat >"$TMP/installer-env" <<'SH'
#!/bin/bash
env >"${0%/*}/session.env"
kill "$PPID"
SH
chmod +x "$TMP/installer-env"
sed "s|^INSTALLER=.*|INSTALLER=$TMP/installer-env|" "$live/usr/lib/tom-live/tom-installer-session" >"$TMP/session"
env -i "$BASH" "$TMP/session" >/dev/null 2>&1 </dev/null || true
assert_contains "$(cat "$TMP/session.env")" "PATH=/usr/local/bin:/usr/bin" "session exports PATH that kmscon drops"
assert_contains "$(cat "$TMP/session.env")" "TERM=linux" "session exports TERM for mkinitcpio color"
rm -f "$TMP/session.env"
env -i TERM=kmscon "$BASH" "$TMP/session" >/dev/null 2>&1 </dev/null || true
assert_contains "$(cat "$TMP/session.env")" "TERM=linux" "session overrides kmscon's TERM"
rm -f "$TMP/session.env"
env -i TERM=dumb "$BASH" "$TMP/session" >/dev/null 2>&1 </dev/null || true
assert_contains "$(cat "$TMP/session.env")" "TERM=linux" "session forces a usable TERM even from dumb"
[[ ! -L $live/usr/local/bin/tom-installer ]] || fail "installer finds its library by path; no symlink"
assert_not_contains "$(cat "$live/etc/passwd" "$live/etc/shadow")" "alarm" "stock account removed"
assert_not_contains "$(cat "$live/etc/shadow")" "published" "stock hashes removed"
[[ ! -s $live/etc/machine-id ]] || fail "live machine-id must be empty"
assert_eq "$(find "$live/boot" "$live/var/cache/pacman/pkg" -mindepth 1)" "" \
  "boot files and package copies stay out of the image"
pass "live system carries the installer session and no stock identity"

if out=$(BASE="$TMP/base-nobtrfs.tar.gz" live_build --output "$TMP/bad" 2>&1); then
  fail "a live package missing everywhere must fail"
fi
assert_contains "$out" "neither in the mirror nor in the base image: btrfs-progs" "missing live package"
touch "$TMP/mkinitcpio-error"
if out=$(live_build --output "$TMP/live" 2>&1); then
  fail "mkinitcpio errors must fail although it exits 0"
fi
rm "$TMP/mkinitcpio-error"
assert_contains "$out" "module not found: 'squashfs'" "mkinitcpio error reported"
assert_eq "$(cat "$TMP/live/root.sfs")" "squashfs image" "failed build keeps the previous image"
mkdir "$TMP/foreign"
touch "$TMP/foreign/keep"
if out=$(live_build --output "$TMP/foreign" 2>&1); then
  fail "a foreign directory must not be replaced"
fi
assert_contains "$out" "not a live image" "foreign output refused"
[[ -z $(find "$TMP" -maxdepth 1 -name '.*staging*') ]] || fail "staging directories must be removed"
pass "live build failures are reported and leave nothing behind"

# --- initramfs hook ----------------------------------------------------------
cat >"$TMP/hook-test.sh" <<'SH'
log=$1 hook=$2 have=$3 root=$4
getarg() { [ -z "$have" ] || echo "$have"; }
msg() { :; }
err() { echo "err $*" >>"$log"; }
launch_interactive_shell() { echo shell >>"$log"; }
modprobe() { :; }
mkdir() { :; }
sleep() { :; }
findfs() { echo "findfs $*" >>"$log"; echo "$DEVICE"; }
mount() { echo "mount $*" >>"$log"; [ -z "$FAIL" ] || case "$*" in *"$FAIL"*) return 1 ;; esac; }
[() { if test "$1" = -b; then test "$2" = /dev/good; else eval 'set -- "$@"'; test "${@:1:$#-1}"; fi; }
. "$hook"
mount_handler=default
run_hook
echo "handler $mount_handler" >>"$log"
[[ $mount_handler == default ]] || "$mount_handler" "$root"
SH
hook() {
  : >"$TMP/hook.log"
  bash "$TMP/hook-test.sh" "$TMP/hook.log" "$PROJECT_ROOT/install/live/initcpio/hooks/tom-live" "$1" /new_root || true
}
DEVICE=/dev/good FAIL='' hook TOM_ARCH
assert_eq "$(cat "$TMP/hook.log")" "handler tom_live_mount
findfs LABEL=TOM_ARCH
mount -t iso9660 -o ro /dev/good /run/tom-live/medium
mount -t squashfs -o ro,loop /run/tom-live/medium/tom/live/root.sfs /run/tom-live/image
mount -t tmpfs -o mode=0755,size=50% tom-live /run/tom-live/overlay
mount -t overlay -o lowerdir=/run/tom-live/image,upperdir=/run/tom-live/overlay/upper,workdir=/run/tom-live/overlay/work tom-live /new_root
mount --bind /run/tom-live/medium/tom /new_root/tom" "live mount sequence"
DEVICE=/dev/good FAIL='' hook ''
assert_eq "$(cat "$TMP/hook.log")" "handler default" "hook is inert without tom_live"
DEVICE='' FAIL='' hook TOM_ARCH
assert_contains "$(cat "$TMP/hook.log")" "no medium with the label 'TOM_ARCH' was found
shell" "missing medium opens a rescue shell"
DEVICE=/dev/good FAIL=squashfs hook TOM_ARCH
assert_contains "$(cat "$TMP/hook.log")" "cannot mount the live system image" "damaged image reported"
assert_not_contains "$(cat "$TMP/hook.log")" "mount -t overlay" "no overlay after a failed mount"
pass "initramfs hook finds the medium, stacks the overlay and reports failures"

# Ventoy: the medium is a file on the stick, or a device-mapper device.
cat >"$TMP/ventoy-test.sh" <<'SH'
top=$1 hook=$2
tom_live=TOM_ARCH
msg() { :; }
err() { echo "err $*" >>"$top/log"; }
launch_interactive_shell() { echo shell >>"$top/log"; }
modprobe() { :; }
sleep() { echo sleep >>"$top/log"; }
findfs() { [[ $1 == LABEL=Ventoy && -n $LABELLED ]] && echo "$top/dev/sdz1"; }
mount() { echo "mount $*" >>"$top/log"; }
umount() { echo "umount $*" >>"$top/log"; }
[() { if test "$1" = -b; then test -f "$2"; else test "${@:1:$#-1}"; fi; }
. "$hook"
tom_live_mount "$top/new_root"
SH
python3 - "$TMP/ventoy" <<'PY'
import struct, sys
from pathlib import Path
top = Path(sys.argv[1])
def iso(path, label):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(bytes(32769) + b"CD001" + bytes(34) + label.ljust(32).encode() + bytes(100))
disk_id = bytes(range(0xf0, 0x100))
for name, boot in (("sda", bytes(512)), ("sdz", bytes(384) + disk_id + bytes(112))):
    for number in (1, 2):
        part = top / f"sys/block/{name}/{name}{number}"
        part.mkdir(parents=True)
        (part / "partition").write_text(f"{number}\n")
    (top / "dev/mapper").mkdir(parents=True, exist_ok=True)
    (top / f"dev/{name}").write_bytes(boot)
    (top / f"dev/{name}1").touch()
iso(top / "run/tom-live/stick/a.iso", "OTHER")
iso(top / "run/tom-live/stick/b.iso", "TOM_ARCH")
iso(top / "run/tom-live/stick/Hệ điều hành/x/y/z/tom.iso", "TOM_ARCH")
# struct ventoy_os_param behind the 4 attribute bytes of an EFI variable
param = bytes(16) + b"\1" + disk_id + struct.pack("<QHH", 1 << 33, 1, 0)
param += "/Hệ điều hành/x/y/z/tom.iso".encode().ljust(384, b"\0") + bytes(83)
assert len(param) == 512
efi = top / "sys/firmware/efi/efivars"
efi.mkdir(parents=True)
(efi / "VentoyOsParam-77772020-2e77-6576-6e74-6f792e6e6574").write_bytes(b"\6\0\0\0" + param)
iso(top / "ventoy-device", "TOM_ARCH")
PY
vtoy="$TMP/ventoy"
sed "s|/sys/|$vtoy/sys/|g; s|\"/dev/\\$|\"$vtoy/dev/\$|g; s|/dev/mapper|$vtoy/dev/mapper|g; s|/run/tom-live|$vtoy/run/tom-live|g" \
  "$PROJECT_ROOT/install/live/initcpio/hooks/tom-live" >"$vtoy/hook"
ventoy() {
  : >"$vtoy/log"
  bash "$TMP/ventoy-test.sh" "$vtoy" "$vtoy/hook" 2>/dev/null || true
  sed "s|$vtoy||g" "$vtoy/log"
}
assert_eq "$(LABELLED='' ventoy | sed -n 1,3p)" "mount -o ro /dev/sdz1 /run/tom-live/stick
mount -t iso9660 -o ro,loop /run/tom-live/stick/Hệ điều hành/x/y/z/tom.iso /run/tom-live/medium
mount -t squashfs -o ro,loop /run/tom-live/medium/tom/live/root.sfs /run/tom-live/image" "file named by Ventoy, without a wait"
mv "$vtoy/sys/firmware/efi/efivars" "$vtoy/efivars"
assert_eq "$(LABELLED=1 ventoy | sed -n 2,3p)" "mount -o ro /dev/sdz1 /run/tom-live/stick
mount -t iso9660 -o ro,loop /run/tom-live/stick/b.iso /run/tom-live/medium" "search by label without the EFI variable"
out=$(LABELLED='' ventoy)
assert_contains "$out" "no medium with the label 'TOM_ARCH' was found" "no stick"
assert_not_contains "$out" "/run/tom-live/stick" "other disks are left alone"
cp "$vtoy/run/tom-live/stick/a.iso" "$vtoy/dev/mapper/ventoy"
assert_not_contains "$(LABELLED='' ventoy)" "iso9660" "another image in Ventoy's device is refused"
cp "$vtoy/ventoy-device" "$vtoy/dev/mapper/ventoy"
assert_eq "$(LABELLED='' ventoy | sed -n 1p)" "mount -t iso9660 -o ro /dev/mapper/ventoy /run/tom-live/medium" \
  "Ventoy's device used without a wait"
assert_contains "$(cat "$PROJECT_ROOT/install/live/initcpio/install/tom-live")" " dm_mod;" "device-mapper in the initramfs"
pass "initramfs hook starts from an ISO file on a Ventoy stick"

# --- ISO with the live system ------------------------------------------------
printf '%s\n' '$6$image$oldhash' >"$TMP/image.hash"
"$PROJECT_ROOT/bin/tom-root-build" --root "$TMP/root" --base-tar "$TMP/base.tar.gz" --mirror "$TMP/mirror" \
  --packages-mode fixture --platform aarch64 --boot limine --user image --root-uuid "$ROOT_UUID" \
  --esp-uuid "$ESP_UUID" --password-hash-file "$TMP/image.hash" >/dev/null
iso_build() {
  "$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/out" "$@"
}
iso_build --live "$TMP/live" >/dev/null
iso="$TMP/out/iso"
conf=$(cat "$iso/boot/limine.conf")
assert_contains "$conf" "kernel_cmdline: tom_live=TOM_ARCH quiet loglevel=3 console=ttyAMA0 splash plymouth.ignore-serial-consoles console=tty0" "live cmdline"
assert_contains "$conf" "editor_enabled: no" "live boot editor off"
assert_eq "$(cat "$iso/boot/initramfs-tom.img")" "live initramfs" "live initramfs on the ESP"
assert_eq "$(cat "$iso/EFI/BOOT/BOOTAA64.EFI")" "MZ limine" "boot loader taken from the root image"
assert_eq "$(cat "$iso/tom/live/root.sfs")" "squashfs image" "live root on the ISO"
assert_contains "$(cat "$iso/tom/manifest.json")" '"image": "tom/live/root.sfs"' "live image in the manifest"
"$PROJECT_ROOT/bin/tom-iso-build" --verify "$TMP/out" >/dev/null
iso_error() {
  local message=$1
  shift
  if out=$("$PROJECT_ROOT/bin/tom-iso-build" --root "$TMP/root" --mirror "$TMP/mirror" \
    --output "$TMP/out-bad" "$@" 2>&1); then
    fail "ISO build must fail: $message"
  fi
  assert_contains "$out" "$message" "$message"
}
iso_error "built for the label 'TOM_ARCH'" --live "$TMP/live" --label OTHER
iso_error "cannot be combined" --live "$TMP/live" --fixture
cp -R "$TMP/live" "$TMP/live-bad"
printf x >>"$TMP/live-bad/root.sfs"
iso_error "live image checksum mismatch" --live "$TMP/live-bad"
pass "ISO boots the live system by label and refuses a mismatched or damaged one"

if command -v xorriso >/dev/null 2>&1 && command -v mformat >/dev/null 2>&1; then
  # Boot files beyond the default 64 MiB must grow the ESP on their own.
  cp -R "$TMP/live" "$TMP/live-big"
  python3 - "$TMP/live-big" <<'PY'
import hashlib, json, sys
from pathlib import Path
live = Path(sys.argv[1])
data = b"\0" * (80 << 20)
(live / "initramfs.img").write_bytes(data)
manifest = json.loads((live / "live.json").read_text())
manifest["files"]["initramfs"].update(sha256=hashlib.sha256(data).hexdigest(), size=len(data))
(live / "live.json").write_text(json.dumps(manifest))
PY
  iso_build --live "$TMP/live-big" --iso "$TMP/tom.iso" >/dev/null
  python3 - "$TMP/tom.iso" "$TMP/out/iso/tom/manifest.json" <<'PY'
import hashlib, json, struct, sys
m = json.load(open(sys.argv[2]))
esp = m["boot"]["esp_size_mb"]
assert 80 < esp < 128, esp
assert m["boot"]["efi_image"] is None
with open(sys.argv[1], "rb") as handle:
    handle.seek(512)
    header = handle.read(92)
    assert header[:8] == b"EFI PART", header[:8]
    entries_lba = struct.unpack_from("<Q", header, 72)[0]
    count, size = struct.unpack_from("<II", header, 80)
    handle.seek(entries_lba * 512)
    entries = [handle.read(size) for _ in range(count)]
    esp_type = bytes.fromhex("28732ac11ff8d211ba4b00a0c93ec93b")
    found = [e for e in entries if e[:16] == esp_type]
    assert len(found) == 1, entries
    first, last = struct.unpack_from("<QQ", found[0], 32)
    assert (last - first + 1) * 512 == esp << 20
    # Its label must differ from the ISO's, or the initramfs may mount it instead.
    handle.seek(first * 512 + 71)
    assert handle.read(16) == b"TOM_BOOT   FAT32"
    handle.seek(first * 512)
    data = handle.read(esp << 20)
assert m["boot"]["efi_image_sha256"] == hashlib.sha256(data).hexdigest()
PY
  [[ ! -e $TMP/out/iso/boot/vmlinuz-tom && ! -e $TMP/out/iso/boot/initramfs-tom.img ]] ||
    fail "--iso must not duplicate kernel/initramfs in the ISO root"
  pass "ISO carries its ESP as a GPT partition for USB sticks, sized to its content"
else
  skip "ISO partition table" "xorriso/mtools not available"
fi

# --- the bundled installer rebuilds the bundled root ----------------------------
iso_build --live "$TMP/live" >/dev/null
medium="$TMP/medium"
cp -R "$iso/tom" "$medium"
printf '%s\n' '$6$alice$newhash' >"$TMP/alice.hash"
"$medium/installer/bin/tom-installer" --plan --profile recommended --mountpoint "$TMP/target" \
  --packages-mode fixture --disk /dev/vda --user alice --password-hash-file "$TMP/alice.hash" --encrypt \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --luks-uuid "$LUKS_UUID" </dev/null >"$TMP/plan.json"
python3 - "$TMP/plan.json" "$medium" "$TMP/target" <<'PY'
import json, subprocess, sys
plan = json.load(open(sys.argv[1]))
medium, target = sys.argv[2:]
args = plan["root_build"]["args"]
assert args[args.index("--base-tar") + 1] == f"{medium}/root/root.tar.xz", args
assert args[args.index("--mirror") + 1] == f"{medium}/mirror"
assert plan["boot_backend"] == "limine" and plan["platform"] == "aarch64"
assert plan["root_staging"] == f"{target}/.tom-install/root"
assert plan["steps"][-1] == {"id": "close-disk", "commands": [
    ["sync"], ["umount", "-R", target], ["cryptsetup", "close", "cryptroot"]]}
subprocess.run([plan["root_build"]["binary"], *args], check=True, stdout=subprocess.DEVNULL)
PY
staging="$TMP/target/.tom-install/root"
accounts=$(cat "$staging/etc/passwd" "$staging/etc/shadow" "$staging/etc/group")
assert_contains "$accounts" 'alice:$6$alice$newhash:' "installed user"
assert_not_contains "$accounts" "image" "user of the prebuilt root is dropped"
[[ ! -e $staging/home/image && -d $staging/home/alice ]] || fail "prebuilt home must be replaced"
assert_contains "$(cat "$staging/etc/crypttab.initramfs")" "$LUKS_UUID" "installed root initramfs crypttab has the new LUKS UUID"
assert_not_contains "$(cat "$staging/etc/crypttab")" "cryptroot" "installed real-root crypttab has no active root mapping"
[[ -s $staging/var/lib/tom/image/deferred-steps ]] || fail "installer bundle needs the hardware leaves"
"$medium/installer/bin/tom-installer-profile" --resolve full >/dev/null
pass "installer on the medium rebuilds its bundled root for the new user and disk"

# --- execution ---------------------------------------------------------------
python3 - "$PROJECT_ROOT" "$TMP" "$medium" <<'PY'
import json, os, shutil, stat, sys
from pathlib import Path
project, tmp, medium = sys.argv[1], Path(sys.argv[2]), sys.argv[3]
sys.path.insert(0, f"{medium}/installer/lib/tom")
import installer

# run_in_target gives chroot commands a safe terminal type, including when
# kmscon exports TERM=kmscon (the target root has no kmscon terminfo).
saved_ns = installer.target_chroot.namespace_command
saved_run = installer.subprocess.run
seen_envs = []
class _Result:
    returncode = 0
def _fake_run(cmd, **kw):
    seen_envs.append(kw.get("env"))
    return _Result()
old_term = os.environ.pop("TERM", None)
try:
    installer.target_chroot.namespace_command = lambda root, cmd, host_devices=False: ["stub", *cmd]
    installer.subprocess.run = _fake_run
    installer.run_in_target("/target", ["chroot", "/target", "mkinitcpio", "-P"])
    assert seen_envs[-1]["TERM"] == "linux", seen_envs[-1]
    os.environ["TERM"] = "kmscon"
    installer.run_in_target("/target", ["chroot", "/target", "mkinitcpio", "-P"])
    assert seen_envs[-1]["TERM"] == "linux", seen_envs[-1]
    os.environ["TERM"] = "xterm-256color"
    installer.run_in_target("/target", ["chroot", "/target", "mkinitcpio", "-P"])
    assert seen_envs[-1]["TERM"] == "linux", seen_envs[-1]
    os.environ["TERM"] = "dumb"
    installer.run_in_target("/target", ["chroot", "/target", "mkinitcpio", "-P"])
    assert seen_envs[-1]["TERM"] == "dumb", seen_envs[-1]
finally:
    installer.target_chroot.namespace_command = saved_ns
    installer.subprocess.run = saved_run
    if old_term is None:
        os.environ.pop("TERM", None)
    else:
        os.environ["TERM"] = old_term

target = tmp / "target"
source_tree = tmp / "assembled"
os.rename(target / ".tom-install/root", source_tree)
shutil.rmtree(target)
tools = tmp / "disk-tools"
tools.mkdir()
log = tmp / "disk.log"
for name in ("wipefs", "sgdisk", "partx", "udevadm", "cryptsetup", "mkfs.vfat", "mkfs.btrfs",
             "mount", "umount", "btrfs", "sync"):
    (tools / name).write_text(
        f'#!/bin/bash\nprintf "%s\\n" "{name} $*" >>"{log}"\n'
        f'[[ {name} != cryptsetup || $1 == close ]] || {{ read -r line; printf "input %s\\n" "$line" >>"{log}"; }}\n'
        f'[[ ! -e "{tmp}/fail-{name}" ]]\n')
    (tools / name).chmod(0o755)
# BSD cp has no --reflink or -t; the arguments are checked, the copy is done here.
(tools / "cp").write_text(f'''#!{sys.executable}
import shutil, subprocess, sys
args = sys.argv[1:]
open({str(log)!r}, "a").write("cp " + " ".join(a for a in args if a.startswith("-")) + "\\n")
if "-t" in args:
    dest, sources = args[args.index("-t") + 1], args[args.index("--") + 1:]
else:
    sources, dest = args[-2:-1], args[-1]
sys.exit(subprocess.run(["/bin/cp", "-R", "-p", *sources, dest]).returncode)
''')
(tools / "cp").chmod(0o755)
os.environ["PATH"] = f"{tools}:{os.environ['PATH']}"
installer.os.geteuid = lambda: 0
chroots = []

def run_in_target(mountpoint, command):
    chroots.append(command)
    (Path(mountpoint) / "boot/initramfs-linux-tom.img").write_text("initramfs")
installer.run_in_target = run_in_target

plan = json.loads((tmp / "plan.json").read_text())
plan["disk"] = "/dev/null"
builder = tmp / "root-builder"
builder.write_text(f'#!/bin/bash\n[[ ! -e "{tmp}/fail-builder" ]] || exit 1\n'
                   f'mkdir -p "$(dirname "$2")"\ncp -R -p "{source_tree}" "$2"\n'.replace("cp -R", "/bin/cp -R"))
builder.chmod(0o755)
next(s for s in plan["steps"] if s["id"] == "install-root")["command"][0] = str(builder)

def failure(text, passphrase="correct horse"):
    log.write_text("")
    try:
        installer.execute_plan(plan, passphrase)
    except installer.InstallerError as exc:
        assert text in str(exc), exc
        assert "correct horse" not in str(exc)
    else:
        raise AssertionError(f"expected: {text}")
    return log.read_text()

assert failure("needs a passphrase", None) == ""
plan["manifest"]["root"]["source"] = "fixture"
assert failure("refusing to install the test fixture root") == ""
plan["manifest"]["root"]["source"] = "base-tar"

# The passphrase reaches cryptsetup on stdin only, and the disk is closed at the end.
log.write_text("")
assert installer.execute_plan(plan, "correct horse") == 0
lines = log.read_text().splitlines()
assert [l for l in lines if l.startswith("input")] == ["input correct horse"] * 2
assert not [l for l in lines if "horse" in l and not l.startswith("input")]
assert any("--cipher aes-xts-plain64 --key-size 512" in l for l in lines)
assert "cp -a --reflink=auto --preserve=xattr -t --" in lines, lines
assert "cp -R --preserve=timestamps" in lines, lines
assert lines[-3:] == ["sync ", f"umount -R {target}", "cryptsetup close cryptroot"], lines[-3:]
assert not (target / ".tom-install").exists()
assert (target / "boot/EFI/BOOT/BOOTAA64.EFI").read_bytes() == b"MZ limine"
assert (target / "boot/limine.conf").is_file() and (target / "etc/tom/install.json").is_file()
assert chroots == [["chroot", str(target), "mkinitcpio", "-P"]]
assert "newhash" in (target / "etc/shadow").read_text()

# Whatever fails, the target is unmounted and the mapping closed for a retry.
for name, text in (("mkfs.btrfs", "command failed (exit 1): mkfs.btrfs"), ("builder", "command failed (exit 1)")):
    shutil.rmtree(target, ignore_errors=True)
    (tmp / f"fail-{name}").touch()
    lines = failure(text).splitlines()
    (tmp / f"fail-{name}").unlink()
    assert lines[-2:] == [f"umount -R {target}", "cryptsetup close cryptroot"], lines[-3:]

# A FAT ESP cannot hold links, and following them could read the live system.
(source_tree / "boot/link").symlink_to("/etc/passwd")
failure("/boot cannot hold a symlink")

# The disk of a mounted partition is never a target, whatever its naming.
mountinfo = tmp / "mountinfo"
mountinfo.write_text("1 0 8:0 / / rw - overlay tom-live rw\n2 1 8:1 / /run/medium ro - iso9660 /dev/sdx1 ro\n"
                     "3 1 8:1 / /data rw - ext4 /dev/nvme9n1p2 rw\n")
for disk, where in (("/dev/sdx", ["/run/medium"]), ("/dev/nvme9n1", ["/data"]), ("/dev/sdxy", []), ("/dev/nvme9n10", [])):
    assert installer.disk_mounts(disk, mountinfo) == where, disk

# Passphrase files: one line, without the trailing newline.
secret = tmp / "passphrase"
for text, value in (("abc\n", "abc"), (" a b ", " a b ")):
    secret.write_text(text)
    assert installer.read_passphrase({"luks_passphrase_file": str(secret)}, False) == value
for text in ("", "\n", "a\nb\n"):
    secret.write_text(text)
    try:
        installer.read_passphrase({"luks_passphrase_file": str(secret)}, False)
    except installer.InstallerError:
        pass
    else:
        raise AssertionError(repr(text))

# Older media with root.tar.gz still resolve and verify; new media use xz.
import hashlib
legacy = tmp / "legacy-medium"
shutil.copytree(medium, legacy)
legacy_xz = legacy / "root/root.tar.xz"
legacy_gz = legacy / "root/root.tar.gz"
legacy_xz.rename(legacy_gz)
legacy_checks = legacy / "checksums.sha256"
legacy_checks.write_text(legacy_checks.read_text().replace(
    "tom/root/root.tar.xz", "tom/root/root.tar.gz"))
original_file = installer.__file__
try:
    installer.__file__ = str(legacy / "installer/lib/tom/installer.py")
    assert installer.bundled_root() == (legacy_gz, legacy / "root/image-build.json")
    assert installer.apply_bundled_defaults({})["base_tar"] == str(legacy_gz)
    installer.verify_bundled_root(str(legacy_gz))
finally:
    installer.__file__ = original_file

# A damaged medium is noticed before a disk is touched.
archive = Path(medium) / "root/root.tar.xz"
installer.verify_bundled_root(str(archive))
with open(archive, "ab") as handle:
    handle.write(b"x")
try:
    installer.verify_bundled_root(str(archive))
except installer.InstallerError as exc:
    assert "damaged" in str(exc)
else:
    raise AssertionError("damaged root accepted")
PY
pass "execution feeds LUKS2 by stdin, copies the root, cleans up and refuses unsafe disks"

echo
echo "S0 live ISO checks passed."
