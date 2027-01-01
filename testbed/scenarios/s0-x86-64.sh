#!/bin/bash
# S0 (x86_64) — the whole path from the Arch bootstrap image to an ISO and an
# install plan: its root.x86_64/ layout, no kernel, no active mirror.
# Hermetic: pacman, mkinitcpio and mksquashfs are stubs; no root, network,
# x86_64 machine or real disk. The real boot is described in
# docs/architecture.md.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

if [[ $(id -u) -eq 0 ]]; then
  skip "x86_64 checks" "tool stubs are only accepted without root"
  exit 0
fi

TMP=$(cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000 PYTHONDONTWRITEBYTECODE=1
ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"
LUKS_UUID="33333333-3333-4333-8333-333333333333"
KVER=7.3.11-arch1-2

# --- fixtures ----------------------------------------------------------------
tom_fixture_write_spec "$TMP/spec.json"
python3 - "$TMP/spec.json" "$KVER" <<'PY'
import json, sys
path, kver = sys.argv[1:]
data = json.load(open(path))
def add(name, files):
    data["packages"].append({"name": name, "version": "1.0", "rel": 1, "arch": "x86_64",
                             "description": name, "files": files})
add("linux", {f"usr/lib/modules/{kver}/pkgbase": "linux\n", f"usr/lib/modules/{kver}/vmlinuz": "x86 kernel\n"})
add("limine", {"usr/share/limine/BOOTX64.EFI": "MZ limine x64", "usr/share/limine/BOOTAA64.EFI": "MZ limine aa64"})
for name in ("kmscon", "gptfdisk", "gum", "jq", "plymouth", "tom-splash", "ttf-fantasque-nerd", "tpm2-tss"):
    add(name, {f"usr/share/doc/{name}": name})
json.dump(data, open(path, "w"))
PY
tom_fixture_add_defaults "$TMP/spec.json" x86
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform x86 >/dev/null
tom_fixture_pacman "$TMP"
export TOM_ROOT_PACMAN="$TMP/pacman" TOM_ROOT_PACMAN_KEY="$TMP/pacman-key"

# Like archlinux-bootstrap-x86_64.tar.zst: notes next to root.x86_64/.
python3 - "$TMP" <<'PY'
import io, sys, tarfile
tmp = sys.argv[1]
files = {
    "etc/os-release": "ID=arch\n", "etc/passwd": "root:x:0:0:root:/root:/bin/bash\n",
    "etc/group": "root:x:0:\nwheel:x:998:\n", "etc/shadow": "root::19000::::::\n",
    "etc/locale.gen": "#en_US.UTF-8 UTF-8\n", "usr/share/zoneinfo/UTC": "UTC\n",
    "etc/pacman.d/mirrorlist": "## Worldwide\n#Server = https://mirror.example/$repo/os/$arch\n",
    "usr/bin/tool": "tool\n",
    "var/lib/pacman/local/bash-5-1/desc": "%NAME%\nbash\n\n%VERSION%\n5-1\n",
}
def write(name, prefixes, link):
    with tarfile.open(f"{tmp}/{name}", "w:gz") as tar:
        def add(path, text=None, target=None):
            info = tarfile.TarInfo(path)
            if target:
                info.type, info.linkname = tarfile.LNKTYPE, target
            elif text is None:
                info.type, info.mode = tarfile.DIRTYPE, 0o755
            else:
                info.size = len(text)
            tar.addfile(info, io.BytesIO((text or "").encode()))
        add("version", "2026.12.01\n")
        add("pkglist.x86_64.txt", "bash 5-1\n")
        for prefix in prefixes:
            add(prefix)
            for path, text in files.items():
                add(prefix + path, text)
        add(prefixes[0] + "usr/bin/tool-link", target=link)
write("bootstrap.tar.gz", ["root.x86_64/"], "root.x86_64/usr/bin/tool")
write("two-roots.tar.gz", ["root.x86_64/", "root.aarch64/"], "root.x86_64/usr/bin/tool")
write("bad-link.tar.gz", ["root.x86_64/"], "version")
PY

# --- installed root ----------------------------------------------------------
root_build() {
  local root=$1
  shift
  "$PROJECT_ROOT/bin/tom-root-build" --root "$root" --base-tar "${BASE:-$TMP/bootstrap.tar.gz}" \
    --packages-mode pacman --mirror "$TMP/mirror" --platform x86 --user tom \
    --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" "$@" 2>"$TMP/stderr"
}
out=$(root_build "$TMP/dry" --boot limine --dry-run) || fail "$(cat "$TMP/stderr")"
assert_contains "$out" "linux-tom (the Arch kernel package linux is used)" "kernel fallback reported"
root="$TMP/root"
root_build "$root" --boot limine >/dev/null || fail "$(cat "$TMP/stderr")"
assert_eq "$(cat "$root/boot/vmlinuz-linux")" "x86 kernel" "kernel on the ESP"
[[ ! -e $root/root.x86_64 && ! -e $root/version && ! -e $root/pkglist.x86_64.txt ]] ||
  fail "only the content of root.x86_64/ belongs in the root"
assert_eq "$(cat "$root/usr/bin/tool-link")" "tool" "hard links inside the bootstrap root"
conf=$(cat "$root/boot/limine.conf")
assert_contains "$conf" "path: boot():/vmlinuz-linux" "boot entry kernel"
assert_contains "$conf" "module_path: boot():/initramfs-linux.img" "boot entry initramfs"
assert_contains "$(cat "$root/etc/mkinitcpio.d/linux.preset")" 'ALL_kver="/boot/vmlinuz-linux"' "kernel preset"
assert_eq "$(grep -c '^Server = https://.*pkgbuild.com/$repo/os/$arch$' "$root/etc/pacman.d/mirrorlist")" "2" \
  "the installed system can update"
assert_contains "$(cat "$root/etc/pacman.d/mirrorlist")" "#Server = https://mirror.example" "other mirrors stay listed"
names=$(jq -r '.packages[].name' "$root/etc/tom/image-build.json")
for name in linux pipewire-jack zram-generator limine; do
  grep -qxF -- "$name" <<<"$names" || fail "package missing on x86_64: $name"
done
assert_eq "$(jq -r '"\(.platform) \(.arch)"' "$root/etc/tom/image-build.json")" "x86 x86_64" "manifest platform"
root_build "$TMP/uki" --boot systemd-boot --encrypt --luks-uuid "$LUKS_UUID" >/dev/null || fail "$(cat "$TMP/stderr")"
assert_contains "$(cat "$TMP/uki/etc/mkinitcpio.d/linux.preset")" \
  "default_uki=\"/boot/EFI/Linux/tom-linux-$KVER.efi\"" "UKI preset"
pass "an x86_64 root is built from the Arch bootstrap image"

# cloudflare-warp-bin is in the x86_64 defaults but not in official Arch repos
# or Tom's recipes: a mirror without it must still build, recording the gap.
python3 - "$TMP/spec.json" "$TMP/spec-no-warp.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
data["packages"] = [p for p in data["packages"] if p["name"] != "cloudflare-warp-bin"]
json.dump(data, open(sys.argv[2], "w"))
PY
tom_fixture_mirror "$TMP/spec-no-warp.json" "$TMP/mirror-no-warp" --platform x86 >/dev/null
out=$("$PROJECT_ROOT/bin/tom-root-build" --root "$TMP/no-warp" --base-tar "$TMP/bootstrap.tar.gz" \
  --packages-mode pacman --mirror "$TMP/mirror-no-warp" --platform x86 --user tom \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --boot limine --dry-run 2>"$TMP/no-warp.err") ||
  fail "$(cat "$TMP/no-warp.err")"
assert_contains "$out" "not packaged yet: cloudflare-warp-bin" "x86_64 WARP fallback reported"
pass "x86_64 root build tolerates the unavailable Cloudflare WARP default"

for case in "two-roots:more than one root" "bad-link:hardlink leaves the base root"; do
  if BASE="$TMP/${case%%:*}.tar.gz" root_build "$TMP/bad" --boot limine >/dev/null; then
    fail "must be refused: ${case%%:*}"
  fi
  assert_contains "$(cat "$TMP/stderr")" "${case#*:}" "${case%%:*} refused"
done

# The root on the ISO is the base of the installed one: it has a kernel and a mirror.
COPYFILE_DISABLE=1 tar -C "$root" -czf "$TMP/root.tar.gz" .
BASE="$TMP/root.tar.gz" root_build "$TMP/again" --boot limine >/dev/null || fail "$(cat "$TMP/stderr")"
assert_eq "$(jq -r '.package_set.fallbacks["linux-tom"]' "$TMP/again/etc/tom/image-build.json")" \
  "the kernel of the base image is used" "kernel of the ISO root is kept"
assert_eq "$(cat "$TMP/again/etc/pacman.d/mirrorlist")" "$(cat "$root/etc/pacman.d/mirrorlist")" "mirrors enabled once"
pass "the installer rebuilds the x86_64 root of the ISO"

# --- live system and ISO -----------------------------------------------------
cat >"$TMP/mkinitcpio" <<'SH'
#!/bin/bash
echo "$*" >"${0%/*}/mkinitcpio.log"
printf 'live initramfs\n' >"$TOM_LIVE_ROOT/boot/initramfs-tom-live.img"
SH
printf '#!/bin/bash\nprintf "squashfs image\\n" >"$2"\n' >"$TMP/mksquashfs"
chmod +x "$TMP/mkinitcpio" "$TMP/mksquashfs"
TOM_LIVE_MKINITCPIO="$TMP/mkinitcpio" TOM_LIVE_MKSQUASHFS="$TMP/mksquashfs" \
  "$PROJECT_ROOT/bin/tom-live-build" --base-tar "$TMP/bootstrap.tar.gz" --mirror "$TMP/mirror" \
  --platform x86 --output "$TMP/live" >/dev/null
assert_eq "$(cat "$TMP/live/vmlinuz")" "x86 kernel" "live kernel comes from the mirror"
assert_contains "$(cat "$TMP/mkinitcpio.log")" "-k $KVER" "live initramfs kernel"
assert_contains "$(jq -r '.packages[].name' "$TMP/live/live.json")" "mkinitcpio" "the bootstrap image has no mkinitcpio"
"$PROJECT_ROOT/bin/tom-iso-build" --root "$root" --mirror "$TMP/mirror" --live "$TMP/live" --output "$TMP/out" >/dev/null
iso="$TMP/out/iso"
assert_eq "$(cat "$iso/EFI/BOOT/BOOTX64.EFI")" "MZ limine x64" "boot loader of the medium"
[[ ! -e $iso/EFI/BOOT/BOOTAA64.EFI ]] || fail "no ARM boot loader on an x86_64 medium"
assert_contains "$(cat "$iso/boot/limine.conf")" \
  "kernel_cmdline: tom_live=TOM_ARCH quiet console=ttyS0 splash plymouth.ignore-serial-consoles console=tty0 nomodeset" "live cmdline"
"$PROJECT_ROOT/bin/tom-iso-build" --verify "$TMP/out" >/dev/null
pass "the x86_64 ISO boots its own kernel through BOOTX64.EFI"

# --- installer on the medium -------------------------------------------------
for boot in limine systemd-boot; do
  printf '{"format": 1, "boot": "%s", "disk": "/dev/nvme0n1", "user": "alice", "root_uuid": "%s", "esp_uuid": "%s", "luks_uuid": "%s"}\n' \
    "$boot" "$ROOT_UUID" "$ESP_UUID" "$LUKS_UUID" >"$TMP/config.json"
  "$iso/tom/installer/bin/tom-installer" --plan --config "$TMP/config.json" >"$TMP/plan.json" 2>"$TMP/stderr" ||
    fail "$(cat "$TMP/stderr")"
  python3 - "$TMP/plan.json" "$boot" <<'PY'
import json, sys
text, boot = open(sys.argv[1]).read(), sys.argv[2]
plan = json.loads(text)
assert plan["platform"] == "x86", plan["platform"]
loader = {"limine": "/boot/EFI/BOOT/BOOTX64.EFI", "systemd-boot": "/boot/EFI/systemd/systemd-bootx64.efi"}[boot]
assert loader in text and "/dev/nvme0n1p2" in text
assert "aa64" not in text.lower(), "ARM boot files in an x86_64 plan"
PY
done
pass "an unattended config without a platform installs the medium's x86_64 system"

echo
echo "S0 x86_64 checks passed."
