#!/bin/bash
# S0 (ISO and installer) — Arch ISO staging/ESP/root/mirror assembly, UKI and
# Limine live entries, installer profile selection, LUKS2+Btrfs plan plumbing,
# deterministic metadata, checksum verification and missing-tool errors.
# Hermetic: fixture root/mirror/boot payloads, temp output; no network and no
# real disk/tool execution.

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
printf '%s\n' '$6$fixture$dummyhashvalue' >"$HASH_FILE"

ISO_BUILD="$PROJECT_ROOT/bin/tom-iso-build"
INSTALLER="$PROJECT_ROOT/bin/tom-installer"
for path in bin/tom-iso-build bin/tom-installer lib/tom/iso_build.py lib/tom/installer.py \
  install/installer/tom-installer.service install/installer/install-config.example.json \
  install/installer/install-config.schema.json install/installer/README.md \
  testbed/bin/tom-build-arch-iso; do
  assert_file "$PROJECT_ROOT/$path"
done
[[ -x $ISO_BUILD && -x $INSTALLER && -x $PROJECT_ROOT/testbed/bin/tom-build-arch-iso ]] ||
  fail "ISO/installer tools must be executable"
assert_contains "$("$ISO_BUILD" --help)" "Assemble a Tom Arch install ISO" "iso help"
assert_contains "$("$INSTALLER" --help)" "Tom terminal installer" "installer help"
assert_contains "$("$PROJECT_ROOT/testbed/bin/tom-build-arch-iso" --help)" "Usage: tom-build-arch-iso" "arch iso wrapper help"
python3 - "$PROJECT_ROOT" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
example = json.loads((root / "install/installer/install-config.example.json").read_text())
schema = json.loads((root / "install/installer/install-config.schema.json").read_text())
assert example["format"] == 1
for key in example:
    assert key in schema["properties"], key
for key in schema["required"]:
    assert key in example, key
assert example["luks"]["type"] == "luks2"
assert example["btrfs"]["subvolumes"] == ["@", "@home", "@snapshots", "@log"]
print("ok - installer config example and schema parse and agree")
PY
pass "ISO/installer tools, kmscon service, config example and schema are present"

# --- fixture mirror and roots ------------------------------------------------
tom_fixture_write_spec "$TMP/spec.json"
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 >/dev/null
tom_fixture_root "$TMP/root" "$TMP/mirror" --user alice --full-name "Alice Example" \
  --password-hash-file "$HASH_FILE" --encrypt --luks-uuid "$LUKS_UUID" >/dev/null
tom_fixture_root "$TMP/root-limine" "$TMP/mirror" --user alice --boot limine >/dev/null
pass "fixture mirror, systemd-boot root and Limine root are ready"

# --- dry-run writes nothing --------------------------------------------------
out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/dry-out" \
  --fixture --iso "$TMP/dry.iso" --dry-run)
assert_contains "$out" "dry-run: Tom Arch ISO TOM_ARCH for aarch64 (aarch64)" "iso dry-run header"
assert_contains "$out" "root: $TMP/root (profile recommended, 8 packages, encrypted: yes)" "iso dry-run root"
assert_contains "$out" "mirror: $TMP/mirror (8 packages, signed: no)" "iso dry-run mirror"
assert_contains "$out" "boot: systemd-boot (fixture: yes)" "iso dry-run boot"
assert_contains "$out" "profiles: custom, full, recommended (default recommended)" "iso dry-run profiles"
assert_contains "$out" "iso: $TMP/dry.iso" "iso dry-run image path"
[[ ! -e $TMP/dry-out && ! -e $TMP/dry.iso ]] || fail "ISO dry-run must not write output or ISO"
pass "ISO dry-run validates inputs and writes nothing"

# --- fixture ISO staging tree ------------------------------------------------
out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/out" --fixture)
assert_contains "$out" "built ISO staging tree" "iso build summary"
assert_contains "$out" "boot: systemd-boot (uki)" "iso build boot summary"
assert_contains "$out" "mirror: 8 packages" "iso build mirror summary"
iso="$TMP/out/iso"
for rel in \
  EFI/BOOT/BOOTAA64.EFI EFI/Linux/tom-live.efi \
  loader/loader.conf loader/entries/tom-live.conf \
  etc/systemd/system/tom-installer.service \
  tom/root/root.tar.xz tom/root/image-build.json \
  tom/mirror/mirror.json tom/mirror/aarch64/tom.db \
  tom/profiles/recommended.json tom/profiles/custom.json tom/profiles/full.json \
  tom/profiles/README.md \
  tom/installer/bin/tom-installer tom/installer/bin/tom-root-build \
  tom/installer/lib/tom/installer.py tom/installer/lib/tom/root_build.py \
  tom/installer/themes/tom-dark/theme.json \
  tom/installer/lib/tom/vercmp.py tom/installer/lib/tom/package_set.py \
  tom/installer/install/tom-base.packages tom/installer/lib/tom/pacman_keyring.py \
  tom/installer/lib/tom/posix_acl.py tom/installer/lib/tom/target_chroot.py \
  tom/installer/packages/tom-keyring/tom.gpg tom/installer/packages/tom-keyring/tom-trusted \
  tom/installer/lib/tom/i18n.py tom/installer/lib/tom/preflight.py \
  tom/installer/lib/tom/hw-preflight.sh tom/installer/bin/tom-hw-preflight \
  tom/installer/bin/tom-hw-platform \
  tom/installer/i18n/en.json tom/installer/i18n/vi.json \
  tom/installer/install/installer/install-config.example.json \
  tom/installer/install/profiles/recommended.json \
  tom/manifest.json tom/checksums.sha256; do
  assert_file "$iso/$rel"
done
assert_eq "$(readlink "$iso/etc/systemd/system/multi-user.target.wants/tom-installer.service")" \
  "/etc/systemd/system/tom-installer.service" "installer service enabled link"
assert_contains "$(cat "$iso/loader/loader.conf")" "default tom-live" "systemd-boot loader default"
assert_contains "$(cat "$iso/loader/entries/tom-live.conf")" "linux /EFI/Linux/tom-live.efi" "UKI loader entry"
assert_contains "$(cat "$iso/etc/systemd/system/tom-installer.service")" "kmscon" "installer service uses kmscon"
assert_contains "$(cat "$iso/etc/systemd/system/tom-installer.service")" \
  "ExecStart=/usr/lib/tom-live/tom-installer-console" \
  "installer service ExecStart"
[[ -x $iso/tom/installer/bin/tom-installer ]] || fail "ISO installer bundle must be executable"
assert_contains "$("$iso/tom/installer/bin/tom-installer-profile" --check)" \
  "ok - 3 installer profiles" "self-contained ISO profile tool"
pass "ISO staging layout contains ESP/EFI, UKI entry, root archive, mirror, profiles and installer bundle"

# Root archive extracts and matches the root image metadata/config.
mkdir -p "$TMP/extract"
tar -xJf "$iso/tom/root/root.tar.xz" -C "$TMP/extract"
assert_file "$TMP/extract/etc/tom/image-build.json"
assert_file "$TMP/extract/etc/tom/install-profile.json"
assert_file "$TMP/extract/etc/kernel/cmdline"
assert_file "$TMP/extract/usr/bin/tom"
assert_file "$TMP/extract/usr/share/applications/tom-settings.desktop"
assert_contains "$(cat "$TMP/extract/etc/kernel/cmdline")" "rd.luks.name=$LUKS_UUID=cryptroot" "archived root LUKS cmdline"
assert_contains "$(cat "$TMP/extract/etc/crypttab.initramfs")" "cryptroot UUID=$LUKS_UUID none luks,discard" "archived root crypttab.initramfs"
assert_not_contains "$(cat "$TMP/extract/etc/crypttab")" "cryptroot" "archived root crypttab has no root mapping"
assert_contains "$(cat "$TMP/extract/etc/fstab")" "subvol=@home,compress=zstd:3,noatime" "archived root Btrfs fstab"
pass "ISO root archive extracts the assembled Tom root with LUKS2+Btrfs and package files"

# Mirror payload is complete and matches mirror.json.
python3 - "$iso" "$TMP/mirror" <<'PY'
import hashlib, json, sys
from pathlib import Path
iso = Path(sys.argv[1])
missing = [n for n in ("tom", "tom-settings", "tom-desktop", "tom-hw", "tom-cursors", "tom-keyring", "tom-boot")
           if not (iso / "tom/mirror/aarch64" / f"{n}-0.1.0dev-1-any.pkg.tar.zst").is_file()]
assert not missing, missing
mirror = json.loads((iso / "tom/mirror/mirror.json").read_text())
assert mirror["offline"] is True and list(mirror["platforms"]) == ["aarch64"]
assert mirror["repositories"]["aarch64"]["packages"] == 8
print("ok - ISO mirror payload contains all offline packages and mirror.json")
PY
pass "ISO offline mirror payload is complete"

# Manifest validates and contains no secrets.
manifest="$iso/tom/manifest.json"
python3 - "$iso" "$manifest" "$ROOT_UUID" "$ESP_UUID" "$LUKS_UUID" <<'PY'
import hashlib, json, sys
from pathlib import Path
iso = Path(sys.argv[1])
m = json.loads(Path(sys.argv[2]).read_text())
assert m["format"] == 1 and m["kind"] == "tom-arch-iso"
assert m["label"] == "TOM_ARCH" and m["platform"] == "aarch64" and m["arch"] == "aarch64"
assert m["boot_backend"] == "systemd-boot" and m["encrypted"] is True
assert m["generated_at"] == 1700000000
root_archive = iso / m["root"]["archive"]
assert hashlib.sha256(root_archive.read_bytes()).hexdigest() == m["root"]["sha256"]
assert m["root"]["size"] == root_archive.stat().st_size
assert m["root"]["archive"] == "tom/root/root.tar.xz"
assert m["root"]["platform"] == "aarch64" and m["root"]["arch"] == "aarch64"
assert m["root"]["image_profile"] == "desktop"
assert m["root"]["installer_profile"]["profile"] == "recommended"
assert m["root"]["deferred_steps"] == 116
assert m["mirror"]["path"] == "tom/mirror"
assert m["mirror"]["arch"] == "aarch64" and m["mirror"]["packages"] == 8
assert m["mirror"]["db_sha256"] == json.loads((iso / "tom/mirror/mirror.json").read_text())["repositories"]["aarch64"]["db_sha256"]
profiles = m["profiles"]
assert (profiles["path"], profiles["ids"], profiles["default"]) == (
    "tom/profiles", ["custom", "full", "recommended"], "recommended")
assert "containers" in profiles["modules"] and profiles["missing_modules"] == {}
assert m["installer"]["path"] == "tom/installer/bin/tom-installer"
assert m["installer"]["service"] == "etc/systemd/system/tom-installer.service"
assert m["installer"]["kmscon"] is True
assert m["boot"]["backend"] == "systemd-boot" and m["boot"]["kind"] == "uki"
assert m["boot"]["efi"] == "EFI/BOOT/BOOTAA64.EFI"
assert m["boot"]["uki"] == "EFI/Linux/tom-live.efi"
assert m["boot"]["entry"] == "loader/entries/tom-live.conf"
assert m["boot"]["kernel"] is None and m["boot"]["initramfs"] is None
assert m["checksums"] == "tom/checksums.sha256"
text = Path(sys.argv[2]).read_text()
assert "dummyhashvalue" not in text
assert "$6$fixture$" not in text
print("ok - ISO manifest metadata, root/mirror digests, boot and installer fields validate")
PY
pass "ISO manifest records deterministic metadata without secrets"

"$ISO_BUILD" --verify "$TMP/out" >"$TMP/verify.log"
assert_contains "$(cat "$TMP/verify.log")" "ok - verified" "staging verification"
pass "ISO staging checksums verify"

# --- deterministic rebuild, idempotent replace, unmanaged refusal -----------
"$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/out2" --fixture >/dev/null
assert_eq "$(tom_tree_hash "$TMP/out/iso")" "$(tom_tree_hash "$TMP/out2/iso")" \
  "both fixture ISO staging trees are byte-identical"
before_manifest=$(shasum -a 256 "$manifest" | awk '{print $1}')
before_checksums=$(shasum -a 256 "$iso/tom/checksums.sha256" | awk '{print $1}')
"$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/out" --fixture >/dev/null
assert_eq "$(shasum -a 256 "$manifest" | awk '{print $1}')" "$before_manifest" "idempotent manifest rebuild"
assert_eq "$(shasum -a 256 "$iso/tom/checksums.sha256" | awk '{print $1}')" "$before_checksums" "idempotent checksums rebuild"
mkdir -p "$TMP/unmanaged"
printf 'keep\n' >"$TMP/unmanaged/keep.txt"
if out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/unmanaged" --fixture 2>&1); then
  fail "unmanaged output directory must not be overwritten"
fi
assert_contains "$out" "refusing to overwrite non-empty output" "unmanaged output error"
assert_eq "$(cat "$TMP/unmanaged/keep.txt")" "keep" "unmanaged output preserved"
pass "ISO staging is deterministic/idempotent and refuses unmanaged output directories"

# --- Limine live entries -----------------------------------------------------
out=$("$ISO_BUILD" --root "$TMP/root-limine" --mirror "$TMP/mirror" \
  --output "$TMP/out-limine" --fixture)
assert_contains "$out" "boot: limine (kernel-initramfs)" "limine ISO summary"
lim="$TMP/out-limine/iso"
assert_file "$lim/EFI/BOOT/BOOTAA64.EFI"
assert_file "$lim/boot/vmlinuz-tom"
assert_file "$lim/boot/initramfs-tom.img"
assert_file "$lim/boot/limine.conf"
[[ ! -e $lim/loader ]] || fail "Limine ISO must not emit systemd-boot loader files"
assert_contains "$(cat "$lim/boot/limine.conf")" "default_entry: 1" "limine default entry"
assert_contains "$(cat "$lim/boot/limine.conf")" "path: boot():/boot/vmlinuz-tom" "limine entry kernel"
assert_contains "$(cat "$lim/boot/limine.conf")" "module_path: boot():/boot/initramfs-tom.img" "limine entry initramfs"
assert_contains "$(cat "$lim/boot/limine.conf")" "kernel_cmdline: quiet console=ttyAMA0" "limine entry cmdline"
python3 - "$lim/tom/manifest.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
assert m["boot_backend"] == "limine" and m["boot"]["backend"] == "limine"
assert m["boot"]["kind"] == "kernel-initramfs"
assert m["boot"]["uki"] is None
assert m["boot"]["entry"] == "boot/limine.conf"
assert m["root"]["installer_profile"]["profile"] == "recommended"
print("ok - Limine ISO manifest boot fields validate")
PY
"$ISO_BUILD" --verify "$TMP/out-limine" >/dev/null
pass "Limine backend assembles kernel/initramfs entries without systemd-boot files"

# --- explicit real-input paths (stub files) ---------------------------------
printf 'kernel-image\n' >"$TMP/vmlinuz"
printf 'initramfs-image\n' >"$TMP/initramfs.img"
printf 'efi-stub\n' >"$TMP/BOOTAA64.EFI"
printf 'custom-uki\n' >"$TMP/custom.efi"
out=$("$ISO_BUILD" --root "$TMP/root-limine" --mirror "$TMP/mirror" --output "$TMP/out-kernel" \
  --boot limine --efi-stub "$TMP/BOOTAA64.EFI" --kernel "$TMP/vmlinuz" --initramfs "$TMP/initramfs.img")
assert_contains "$out" "boot: limine (kernel-initramfs)" "explicit kernel ISO"
assert_eq "$(cat "$TMP/out-kernel/iso/boot/vmlinuz-tom")" "kernel-image" "explicit kernel copied"
assert_eq "$(cat "$TMP/out-kernel/iso/boot/initramfs-tom.img")" "initramfs-image" "explicit initramfs copied"
assert_eq "$(cat "$TMP/out-kernel/iso/EFI/BOOT/BOOTAA64.EFI")" "efi-stub" "explicit EFI stub copied"
out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/out-uki" \
  --efi-stub "$TMP/BOOTAA64.EFI" --uki "$TMP/custom.efi")
assert_eq "$(cat "$TMP/out-uki/iso/EFI/Linux/tom-live.efi")" "custom-uki" "explicit UKI copied"
assert_not_contains "$(cat "$TMP/out-uki/iso/loader/entries/tom-live.conf")" "initrd" "UKI entry has no initrd"
pass "explicit EFI stub, kernel+initramfs and UKI inputs assemble without --fixture"

# --- installer plan: LUKS2 + Btrfs + UKI + profiles -------------------------
PLAN="$TMP/plan.json"
"$INSTALLER" --plan --platform aarch64 --profile recommended --encrypt \
  --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --luks-uuid "$LUKS_UUID" \
  --mirror "$TMP/mirror" --fixture --packages-mode fixture \
  --user alice --full-name "Alice Example" --password-hash-file "$HASH_FILE" >"$PLAN"
python3 - "$PLAN" "$TMP/mirror" "$HASH_FILE" "$ROOT_UUID" "$ESP_UUID" "$LUKS_UUID" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
mirror, hash_file, root_uuid, esp_uuid, luks_uuid = sys.argv[2:]
assert p["format"] == 1 and p["kind"] == "tom-install-plan" and p["dry_run"] is True
assert p["platform"] == "aarch64" and p["arch"] == "aarch64"
assert p["boot_backend"] == "systemd-boot"
assert p["encrypted"] is True
assert p["uuids"] == {"root": root_uuid, "esp": esp_uuid, "luks": luks_uuid}
assert p["luks"] == {"type": "luks2", "cipher": "aes-256-xts", "pbkdf": "argon2id", "uuid": luks_uuid,
                     "unlock": "passphrase", "tpm2_pcrs": None}
assert p["btrfs"] == {"subvolumes": ["@", "@home", "@snapshots", "@log"],
                       "compress": "zstd:3", "noatime": True, "root_uuid": root_uuid}
profile = p["installer_profile"]
assert profile["profile"] == "recommended" and profile["modules"] == [] and profile["module_packages"] == []
cmds = p["disk_commands"]
flat = [" ".join(c) for c in cmds]
assert any(c[:2] == ["wipefs", "-af"] and c[-1] == "/dev/vda" for c in cmds)
assert any(c[:2] == ["sgdisk", "-n"] and "1:ef00" in c for c in cmds)
assert any(c[:2] == ["sgdisk", "-n"] and "2:8309" in c for c in cmds)
luksfmt = [c for c in cmds if c[:2] == ["cryptsetup", "luksFormat"]]
assert len(luksfmt) == 1
lf = luksfmt[0]
for needle in ("--type", "luks2", "--cipher", "aes-xts-plain64", "--key-size", "512", "--pbkdf", "argon2id",
               "--uuid", luks_uuid, "--batch-mode", "/dev/vda2"):
    assert needle in lf, (needle, lf)
assert ["cryptsetup", "open", "/dev/vda2", "cryptroot"] in cmds
assert any("mkfs.btrfs" in c and ["-U", root_uuid] == c[c.index("-U"):c.index("-U") + 2] for c in cmds)
for subvol in ("@", "@home", "@snapshots", "@log"):
    assert any(c[:3] == ["btrfs", "subvolume", "create"] and c[-1].endswith("/" + subvol) for c in cmds), subvol
assert any(c[0] == "mount" and "compress=zstd:3,noatime,subvol=@" in " ".join(c) and "/dev/mapper/cryptroot" in c for c in cmds)
assert any(c[0] == "mount" and "subvol=@home" in " ".join(c) for c in cmds)
assert any(c[0] == "mount" and "vfat" in c for c in cmds)
args = p["root_build"]["args"]
assert p["root_build"]["binary"].endswith("/bin/tom-root-build")
for pair in (("--root", p["root_staging"]), ("--platform", "aarch64"),
             ("--mirror", mirror), ("--packages-mode", "fixture"),
             ("--profile", "recommended"), ("--image-profile", "desktop"),
             ("--boot", "systemd-boot"), ("--root-uuid", root_uuid),
             ("--esp-uuid", esp_uuid), ("--luks-uuid", luks_uuid),
             ("--user", "alice"), ("--full-name", "Alice Example"),
             ("--password-hash-file", hash_file), ("--hostname", "tom"),
             ("--timezone", "UTC"), ("--locale", "en_US.UTF-8"), ("--keymap", "us")):
    assert pair[0] in args, pair
    assert args[args.index(pair[0]) + 1] == pair[1], (pair, args)
assert "--encrypt" in args and "--fixture" in args
assert not any(a.startswith("--xkb") for a in args), "the layout follows the keymap"
assert "--module" not in args
assert p["boot_commands"] == [["chroot", p["mountpoint"], "mkinitcpio", "-P"]]
m = p["manifest"]
assert m["kind"] == "tom-arch-install" and m["encrypted"] is True
assert m["password"] == "crypt-hash"
assert m["installer_profile"]["profile"] == "recommended"
assert m["luks"]["uuid"] == luks_uuid and m["luks"]["type"] == "luks2"
assert m["btrfs"]["subvolumes"] == ["@", "@home", "@snapshots", "@log"]
assert m["btrfs"]["root_uuid"] == root_uuid
assert m["esp"]["uuid"] == esp_uuid and m["esp"]["mount"] == "/boot"
assert m["boot"]["backend"] == "systemd-boot" and m["boot"]["type"] == "uki"
assert f"rd.luks.name={luks_uuid}=cryptroot" in m["boot"]["cmdline"]
assert "rd.luks.options=discard" in m["boot"]["cmdline"]
assert f"root=UUID={root_uuid}" in m["boot"]["cmdline"]
assert m["boot"]["cmdline"].endswith("rootflags=subvol=@,x-systemd.device-timeout=0 rw quiet splash plymouth.ignore-serial-consoles console=tty0")
assert m["boot"]["crypttab"] == f"cryptroot UUID={luks_uuid} none luks,discard"
assert m["boot"]["crypttab_path"] == "/etc/crypttab.initramfs"
assert "/etc/crypttab.initramfs" in m["boot"]["expected_images"]
assert any("subvol=@,compress=zstd:3,noatime" in line for line in m["boot"]["fstab"])
assert any("subvol=@snapshots,compress=zstd:3,noatime" in line for line in m["boot"]["fstab"])
assert m["root"]["source"] == "fixture" and m["root"]["packages_mode"] == "fixture"
assert m["root"]["mirror"]["packages"] == 8
assert m["steps"] == [s["id"] for s in p["steps"]] == [
    "prepare-disk", "install-root", "copy-root", "boot-images", "install-bootloader", "write-manifest", "close-disk"]
# fstab mounts the ESP by partition GUID, so sgdisk must create that GUID.
esp = next(c for c in p["disk_commands"] if "1:TOM_ESP" in c)
assert esp[esp.index("-u") + 1] == f"1:{esp_uuid}", esp
assert m["boot"]["fstab"][0].startswith(f"PARTUUID={esp_uuid} /boot vfat"), m["boot"]["fstab"]
loader = next(s for s in p["steps"] if s["id"] == "install-bootloader")
assert loader["backend"] == "systemd-boot" and loader["arch"] == "aarch64"
assert loader["files"][0] == {
    "source": "/usr/lib/systemd/boot/efi/systemd-bootaa64.efi", "target": "/boot/EFI/BOOT/BOOTAA64.EFI"}
assert "/boot/EFI/BOOT/BOOTAA64.EFI" in m["boot"]["expected_images"]
text = json.dumps(p)
assert "dummyhashvalue" not in text and "$6$fixture$" not in text
print("ok - installer LUKS2+Btrfs+UKI plan, root-build args and manifest validate")
PY
pass "installer plan covers LUKS2, Btrfs subvolumes, UKI root build args and sanitized manifest"

# Unencrypted plan has no LUKS plumbing.
"$INSTALLER" --plan --platform aarch64 --profile recommended --no-encrypt \
  --disk /dev/nvme0n1 --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" \
  --mirror "$TMP/mirror" --fixture --packages-mode fixture \
  --user alice >"$TMP/plan-plain.json"
python3 - "$TMP/plan-plain.json" "$ROOT_UUID" "$ESP_UUID" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
root_uuid, esp_uuid = sys.argv[2:]
assert p["encrypted"] is False and p["luks"] is None and p["uuids"]["luks"] is None
flat = " ".join(" ".join(c) for c in p["disk_commands"])
assert "cryptsetup" not in flat and "2:8300" in flat
assert p["disk_commands"][0][0] == "wipefs" and p["disk_commands"][0][-1] == "/dev/nvme0n1"
assert any(c == ["cryptsetup", "open", "/dev/nvme0n1p2", "cryptroot"] for c in p["disk_commands"]) is False
m = p["manifest"]
assert m["encrypted"] is False and m["luks"] is None
assert m["password"] == "locked"
assert "rd.luks" not in m["boot"]["cmdline"] and m["boot"]["crypttab"] is None
assert m["boot"]["crypttab_path"] == "/etc/crypttab"
assert "/etc/crypttab.initramfs" not in m["boot"]["expected_images"]
assert f"root=UUID={root_uuid}" in m["boot"]["cmdline"]
assert any(f"UUID={esp_uuid} /boot vfat" in line for line in m["boot"]["fstab"])
assert any("subvol=@log,compress=zstd:3,noatime" in line for line in m["boot"]["fstab"])
assert "--encrypt" not in p["root_build"]["args"]
assert "--luks-uuid" not in p["root_build"]["args"]
print("ok - unencrypted installer plan uses direct Btrfs and locked password")
PY
pass "installer unencrypted plan omits LUKS2 and uses nvme partition naming"

# Limine plan.
"$INSTALLER" --plan --platform aarch64 --profile recommended --no-encrypt --boot limine \
  --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" \
  --mirror "$TMP/mirror" --fixture --packages-mode fixture --user alice >"$TMP/plan-limine.json"
python3 - "$TMP/plan-limine.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["boot_backend"] == "limine"
assert p["boot_commands"] == [["chroot", p["mountpoint"], "mkinitcpio", "-P"]]
loader = next(s for s in p["steps"] if s["id"] == "install-bootloader")
assert loader["files"] == [
    {"source": "/usr/share/limine/BOOTAA64.EFI", "target": "/boot/EFI/BOOT/BOOTAA64.EFI"}]
assert "/boot/EFI/BOOT/BOOTAA64.EFI" in p["manifest"]["boot"]["expected_images"]
assert p["manifest"]["boot"]["backend"] == "limine"
assert p["manifest"]["boot"]["type"] == "limine"
assert "/boot/limine.conf" in p["manifest"]["boot"]["expected_images"]
assert "--boot" in p["root_build"]["args"] and p["root_build"]["args"][p["root_build"]["args"].index("--boot") + 1] == "limine"
print("ok - Limine installer plan uses the generated presets and installs BOOTAA64.EFI")
PY
pass "installer Limine plan builds the initramfs and installs the boot loader"

# Execute the boot loader step (and only that step) against an assembled root.
python3 - "$PROJECT_ROOT" "$TMP/plan-limine.json" "$TMP/root-limine" "$TMP/target" "$TMP/mirror" <<'PY'
import json, shutil, sys
from pathlib import Path
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import installer, root_build

plan = json.load(open(sys.argv[2]))
target = Path(sys.argv[4])
shutil.copytree(sys.argv[3], target, symlinks=True)
plan["disk"], plan["mountpoint"] = "/dev/null", str(target)
plan["steps"] = [s for s in plan["steps"] if s["id"] == "install-bootloader"]
installer.os.geteuid = lambda: 0

def failure(text):
    try:
        installer.execute_plan(plan)
    except installer.InstallerError as exc:
        assert text in str(exc), exc
    else:
        raise AssertionError(f"expected: {text}")

failure("boot loader missing in target: /usr/share/limine/BOOTAA64.EFI (install the limine package)")
efi = target / "usr/share/limine/BOOTAA64.EFI"
efi.parent.mkdir(parents=True)
efi.write_bytes(b"MZ limine")
initramfs = target / "boot/initramfs-linux-tom.img"
initramfs.rename(target / "initramfs")
failure("boot images are incomplete in target: /boot/initramfs-linux-tom.img is missing")
(target / "initramfs").rename(initramfs)
assert installer.execute_plan(plan) == 0
assert (target / "boot/EFI/BOOT/BOOTAA64.EFI").read_bytes() == b"MZ limine"

# A pacman-mode Limine install needs the package in the mirror before any disk is touched.
_, packages, _ = root_build.resolve_repository({"mirror": sys.argv[5], "platform": "aarch64"})
required = root_build.required_packages("limine", "pacman", packages)
try:
    root_build.resolve_packages(packages, "aarch64", required)
except root_build.RootBuildError as exc:
    assert "missing from repository: limine" in str(exc), exc
else:
    raise AssertionError("limine must be required")
assert "limine" not in root_build.required_packages("systemd-boot", "pacman", packages)
PY
pass "installer boot loader step installs the EFI fallback and refuses incomplete boot files"

# The root archive keeps symlinked directories, hardlinks, mode bits and home owners.
python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import os, sys, tarfile
from pathlib import Path
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import iso_build, root_build
tmp = Path(sys.argv[2])
root = tmp / "archive-root"
for rel in ("etc", "usr/bin", "home/alice", "tmp"):
    (root / rel).mkdir(parents=True)
(root / "etc/passwd").write_text("root:x:0:0::/root:/bin/sh\nalice:x:1000:1001::/home/alice:/bin/sh\n")
(root / "home/alice/note").write_text("hi")
(root / "usr/bin/sudo").write_text("sudo")
(root / "usr/bin/ping").write_text("ping")
os.link(root / "usr/bin/ping", root / "usr/bin/ping6")
os.symlink("usr/bin", root / "bin")
os.chmod(root / "usr/bin/sudo", 0o4755)
os.chmod(root / "tmp", 0o1777)
caps = bytes.fromhex("0100000200200000000000000000000000000000")
root_build.read_xattrs = lambda path: {"security.capability": caps} if path.name == "ping" else {}

# ACLs are written as tar text with numeric ids and survive a round trip.
import posix_acl
rules = [(1, 7, posix_acl.NO_ID), (2, 6, 1000), (4, 5, posix_acl.NO_ID),
         (0x10, 7, posix_acl.NO_ID), (0x20, 0, posix_acl.NO_ID)]
root_build.read_acls = lambda path: (
    {"SCHILY.acl.default": posix_acl.to_text(rules)} if path.name == "alice" else {})

def archive(manifest):
    iso_build.write_root_archive(root, tmp / "root.tar.xz", 1700000000, manifest)
    with tarfile.open(tmp / "root.tar.xz", "r:xz") as tar:
        return {m.name: m for m in tar.getmembers()}

m = archive({"ownership": "skipped-unprivileged"})
assert m["bin"].issym() and m["bin"].linkname == "usr/bin"
assert m["usr/bin/sudo"].mode == 0o4755 and m["tmp"].mode == 0o1777
assert m["usr/bin/ping6"].islnk() and m["usr/bin/ping6"].linkname == "usr/bin/ping"
assert root_build.member_xattrs(m["usr/bin/ping"]) == {"security.capability": caps}
assert root_build.member_acls(m["home/alice"], None) == {"system.posix_acl_default": posix_acl.encode(rules)}
assert not root_build.member_has_acl(m["home/alice/note"])
first = (tmp / "root.tar.xz").read_bytes()
assert first[:6] == b"\xfd7zXZ\x00"  # XZ container, no timestamp
archive({"ownership": "skipped-unprivileged"})
assert (tmp / "root.tar.xz").read_bytes() == first
# The old gzip writer stays readable for old fixtures/callers.
iso_build.write_root_archive(root, tmp / "root.tar.gz", 1700000000)
assert (tmp / "root.tar.gz").read_bytes()[:2] == b"\x1f\x8b"
assert (m["home/alice/note"].uid, m["home/alice/note"].gid) == (1000, 1001)
assert (m["etc/passwd"].uid, m["etc/passwd"].uname) == (0, "root")
real = (root / "etc/passwd").stat()
m = archive({"ownership": "root"})
assert (m["etc/passwd"].uid, m["etc/passwd"].gid) == (real.st_uid, real.st_gid)
PY
pass "ISO root archive preserves owners, special modes, capabilities and links"

# Custom/Full profile resolution through the installer and ISO bundle.
tom_fixture_write_modules "$TMP/modules"
# resolve uses repository modules (none) unless TOM_MODULES_DIR is set
if out=$(TOM_MODULES_DIR="$TMP/modules" "$INSTALLER" --plan --platform aarch64 --profile custom \
  --module demo --no-encrypt --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" --fixture \
  --packages-mode fixture --user alice 2>&1 >"$TMP/plan-custom.json"); then
  :
else
  fail "custom installer plan failed: $out"
fi
python3 - "$TMP/plan-custom.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
prof = p["installer_profile"]
assert prof["profile"] == "custom"
assert prof["modules"] == ["demo", "dep-helper"]
assert prof["module_packages"] == ["dep-pkg", "git", "mesa"]
args = p["root_build"]["args"]
assert args[args.index("--profile") + 1] == "custom"
assert "--module" in args and args[args.index("--module") + 1] == "demo"
assert p["manifest"]["installer_profile"]["modules"] == ["demo", "dep-helper"]
print("ok - custom profile resolves offline requirements and packages in installer plan")
PY
if out=$(TOM_MODULES_DIR="$TMP/modules" "$INSTALLER" --plan --profile full --module demo --no-encrypt \
  --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" --fixture \
  --packages-mode fixture --user alice 2>&1); then
  fail "full profile with explicit module must fail"
fi
assert_contains "$out" "do not pass --module" "full rejects explicit module in installer"
# Self-contained ISO installer runs a plan against its own bundled profiles/tools.
if out=$(TOM_MODULES_DIR="$TMP/modules" "$iso/tom/installer/bin/tom-installer" --plan \
  --platform aarch64 --profile custom --module demo --no-encrypt --disk /dev/vda \
  --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" --root-uuid "$ROOT_UUID" \
  --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" --fixture --packages-mode fixture --user alice 2>&1); then
  :
else
  fail "self-contained ISO installer plan failed: $out"
fi
assert_contains "$out" '"profile": "custom"' "ISO bundle installer plan profile"
pass "installer resolves Custom/Full profiles offline and ISO bundle runs standalone"

# Interactive terminal workspace/encryption selection (piped stdin).
printf 'vi\n2\n' | "$INSTALLER" --plan --platform aarch64 --disk /dev/vda \
  --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --luks-uuid "$LUKS_UUID" \
  --mirror "$TMP/mirror" --fixture --packages-mode fixture --user alice \
  --full-name "Alice Example" --password-hash-file "$HASH_FILE" >"$TMP/plan-interactive.json" 2>"$TMP/plan-interactive.err"
assert_contains "$(cat "$TMP/plan-interactive.err")" "Chế độ không gian làm việc:" "interactive workspace menu"
assert_contains "$(cat "$TMP/plan-interactive.err")" "Mã hóa ổ đĩa: LUKS2 (luôn bật)" "encryption is said, not asked"
for gone in "(default)" "[Y/n]" "Telex" "1) Recommended" "Profiles:" "Trình duyệt:" "Terminal:" "Mô-đun"; do
  assert_not_contains "$(cat "$TMP/plan-interactive.err")" "$gone" "the questions have no $gone"
done
python3 - "$TMP/plan-interactive.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["installer_profile"]["profile"] == "recommended" and p["encrypted"] is True
assert p["manifest"]["choices"]["language"] == "vi" and p["manifest"]["choices"]["workspace"] == "numbers"
print("ok - interactive terminal selection produced vi+numbers+recommended+LUKS2 plan")
PY
printf '\n\n' | "$INSTALLER" --plan --no-encrypt --platform aarch64 --disk /dev/vda \
  --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" \
  --mirror "$TMP/mirror" --fixture --packages-mode fixture --user alice \
  >"$TMP/plan-interactive2.json" 2>"$TMP/plan-interactive2.err"
assert_contains "$(cat "$TMP/plan-interactive2.err")" "Workspace mode:" "English workspace prompt"
python3 - "$TMP/plan-interactive2.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["installer_profile"]["profile"] == "recommended" and p["encrypted"] is False
assert p["manifest"]["choices"]["workspace"] == "letters" and p["manifest"]["choices"]["language"] == "en"
print("ok - interactive --no-encrypt is for automation and tests")
PY
pass "terminal installer asks only language and workspace, fixes recommended and always encrypts"

# At a real terminal a mistake is asked again, and the disks of the computer are listed.
mkdir -p "$TMP/pty-bin"
cat >"$TMP/pty-bin/lsblk" <<'EOL'
#!/bin/bash
[[ ${!#} != /dev/null ]] || { echo '{"blockdevices": [{"path": "/dev/null", "size": 4000000000}]}'; exit; }
cat <<'JSON'
{"blockdevices": [
  {"path": "/dev/sda", "size": 32000000000, "model": "Install stick", "type": "disk", "ro": false, "mountpoints": [null],
   "children": [{"path": "/dev/sda1", "size": 9000000000, "model": null, "type": "part", "ro": false, "mountpoints": ["/run/medium"]}]},
  {"path": "/dev/sr0", "size": 2000000000, "model": "DVD", "type": "rom", "ro": false, "mountpoints": [null]},
  {"path": "/dev/zram0", "size": 4000000000, "model": null, "type": "disk", "ro": false, "mountpoints": [null]},
  {"path": "/dev/sdc", "size": 2000000000000, "model": "Backup", "type": "disk", "ro": false, "rm": false, "tran": "usb", "mountpoints": [null]},
  {"path": "/dev/sdd", "size": 4000000000, "model": "Small", "type": "disk", "ro": false, "rm": false, "tran": "sata", "mountpoints": [null]},
  {"path": "/dev/nvme0n1", "size": 512000000000, "model": "Fast SSD ", "type": "disk", "ro": false, "mountpoints": [null]},
  {"path": "/dev/sdb", "size": 1000000000000, "model": null, "type": "disk", "ro": false, "mountpoints": [null]}
]}
JSON
EOL
chmod +x "$TMP/pty-bin/lsblk"
PATH="$TMP/pty-bin:$PATH" python3 - "$PROJECT_ROOT" <<'PY'
import os, pty, signal, sys
sys.path.insert(0, sys.argv[1] + "/lib/tom")
child, terminal = pty.fork()
if child == 0:
    import installer
    assert [tuple(disk) for disk in installer.disk_options()] == [
        ("/dev/nvme0n1", "/dev/nvme0n1 - 512 GB, Fast SSD", ""), ("/dev/sdb", "/dev/sdb - 1000 GB", ""),
        ("/dev/sdc", "/dev/sdc - 2000 GB, Backup, USB", ""),
        ("/dev/sdd", "/dev/sdd - 4 GB, Small", "too small, at least 8 GB are needed")], installer.disk_options()
    cfg = installer.default_config()
    installer.collect_choices = lambda *_: None
    installer.interactive_collect(cfg, {"encrypt"}, this_computer=True)
    secret = installer.read_passphrase({}, True)
    text = open(cfg["password_hash_file"]).read()
    os.unlink(cfg["password_hash_file"])
    assert text.startswith("$6$")
    print("RESULT", cfg["profile"], cfg["modules"], cfg["disk"], cfg["user"], cfg["full_name"], secret)
    sys.stdout.flush()
    os._exit(0)
# Each answer waits for its question, because asking for a password drops what
# was typed before. "x > y" is an error and the question after it.
signal.alarm(60)
steps = [
    ("Choice [/dev/nvme0n1]", "/dev/missing"), ("no such disk: /dev/missing > Choice", "/dev/null"),
    ("/dev/null is too small for Tom: 4 GB, at least 8 GB > Choice", "4"),
    ("cannot be chosen: too small, at least 8 GB are needed > Choice", "2"),
    ("Username", "Anna B"), ("Not a user name: Anna B > Username", "anna"),
    ("Password for", "one"), ("Repeat password", "two"), ("not the same > Password for", "one"), ("Repeat password", "one"),
    ("Passphrase to unlock", ""), ("non-empty > Passphrase to unlock", "long words"), ("Repeat passphrase", "long words"),
]
seen = everything = ""
def read():
    global seen, everything
    try:
        text = os.read(terminal, 4096).decode()
    except OSError:
        text = ""
    seen += text
    everything += text
    return text
for questions, answer in steps:
    for question in questions.split(" > "):
        while question not in seen:
            if not read():
                sys.exit(f"no question {question!r} in:\n{everything}")
        seen = seen.split(question, 1)[1]
    os.write(terminal, (answer + "\n").encode())
while read():
    pass
os.waitpid(child, 0)
assert "1) cjk-fonts" not in everything and "Modules" not in everything and "Profiles:" not in everything, everything
assert "RESULT recommended [] /dev/sdb anna Anna long words" in everything, everything
print("ok - mistakes at the terminal are asked again, and only usable disks can be chosen, USB ones last")
PY

# A disk that is too small is refused before anything asks for a passphrase or erases it.
cat >"$TMP/small-disk.json" <<JSON
{"format":1,"platform":"aarch64","profile":"recommended","boot":"systemd-boot","encrypt":false,
 "disk":"/dev/tom-installer-nonexistent","mountpoint":"$TMP/mnt","root_staging":"$TMP/stage-root",
 "root_uuid":"$ROOT_UUID","esp_uuid":"$ESP_UUID","mirror":"$TMP/mirror","packages_mode":"fixture",
 "user":"alice"}
JSON
PATH="$TMP/pty-bin:$PATH" python3 - "$PROJECT_ROOT" "$TMP/small-disk.json" <<'PY'
import contextlib, io, json, sys
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import installer
installer.os.geteuid = lambda: 0
def late(*_, **__):
    raise AssertionError("the size must be checked first")
installer.verify_bundled_root = installer.read_passphrase = installer.execute_plan = late
errors = io.StringIO()
with contextlib.redirect_stderr(errors):
    assert installer.main(["--config", sys.argv[2], "--disk", "/dev/null", "--execute"]) == 1
assert "/dev/null is too small for Tom: 4 GB" in errors.getvalue(), errors.getvalue()
installer.check_disk_size("/dev/unknown")
print("ok - a disk without room for Tom is refused before it is erased")
PY

# Bundled root verification reports progress and caches a verified medium safely.
TOM_INSTALLER_CACHE_DIR="$TMP/verify-cache" python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import hashlib, os, sys
from pathlib import Path
root, tmp = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(root / "lib/tom"))
import installer

medium = tmp / "verify-medium"
(medium / "tom/root").mkdir(parents=True)
(medium / "tom/installer/lib/tom").mkdir(parents=True)
archive = medium / "tom/root/root.tar.xz"
payload = bytes(range(256)) * 20000
archive.write_bytes(payload)
(medium / "tom/root/image-build.json").write_text(
    '{"platform": "aarch64", "image_profile": "desktop", "boot_backend": "systemd-boot"}\n')
expected = hashlib.sha256(payload).hexdigest()
checksums = medium / "tom/checksums.sha256"
checksums.write_text(f"{expected}  tom/root/root.tar.xz\n")
cache_dir = tmp / "verify-cache"
os.environ["TOM_INSTALLER_CACHE_DIR"] = str(cache_dir)
original_file = installer.__file__
installer.__file__ = str(medium / "tom/installer/lib/tom/installer.py")
try:
    total = len(payload)
    class Stop(Exception):
        pass
    try:
        def stop(done, reported):
            if 0 < done < reported:
                raise Stop
        installer.verify_bundled_root(str(archive), progress=stop)
    except Stop:
        pass
    else:
        raise AssertionError("cancelled verification did not stop")
    assert not list(cache_dir.glob("verify-*.json")), "cancelled check must not be cached"

    calls = []
    installer.verify_bundled_root(str(archive), progress=lambda done, reported: calls.append((done, reported)))
    assert calls[0] == (0, total) and calls[-1] == (total, total), calls
    assert len(calls) >= 4 and any(0 < done < total for done, _ in calls), calls
    assert all(reported == total for _, reported in calls), calls
    assert all(b[0] >= a[0] for a, b in zip(calls, calls[1:])), calls
    cache_files = list(cache_dir.glob("verify-*.json"))
    assert len(cache_files) == 1, cache_files

    cached = []
    installer.verify_bundled_root(str(archive), progress=lambda done, reported: cached.append((done, reported)))
    assert cached == [(0, total), (total, total)], cached

    cache_files[0].write_text("not json\n")
    again = []
    installer.verify_bundled_root(str(archive), progress=lambda done, reported: again.append((done, reported)))
    assert len(again) >= 4, again

    info = archive.stat()
    changed = bytearray(payload)
    changed[12345] ^= 0xFF
    archive.write_bytes(changed)
    os.utime(archive, ns=(info.st_atime_ns, info.st_mtime_ns))
    try:
        installer.verify_bundled_root(str(archive))
    except installer.InstallerError as exc:
        assert "damaged" in str(exc), exc
    else:
        raise AssertionError("a changed root must not hit the cache")

    archive.write_bytes(payload)
    installer.verify_bundled_root(str(archive))
    checksums.write_text("0" * 64 + "  tom/root/root.tar.xz\n")
    try:
        installer.verify_bundled_root(str(archive))
    except installer.InstallerError as exc:
        assert "damaged" in str(exc), exc
    else:
        raise AssertionError("a wrong checksum must not hit the cache")
finally:
    installer.__file__ = original_file
print("ok - bundled root verification reports byte progress and caches only an unchanged verified file")
PY
pass "bundled root verification reports progress and caches safely"

# --- choices -------------------------------------------------------------------
example="$PROJECT_ROOT/install/installer/install-config.example.json"
python3 - "$PROJECT_ROOT" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
sys.path.insert(0, str(root / "lib/tom"))
import choices, installer
table = choices.load(root)
example = json.loads((root / "install/installer/install-config.example.json").read_text())
schema = json.loads((root / "install/installer/install-config.schema.json").read_text())["properties"]
defaults = installer.default_config()
assert set(example) == set(defaults) == set(schema) == installer.CONFIG_KEYS
advanced = schema["advanced"]["properties"]
for key in (*installer.CHOICE_KEYS, "advanced"):
    assert example[key] == defaults[key], key
for kind in ("browser", "terminal", "font", "shell"):
    entry = advanced[kind] if kind == "shell" else schema[kind]
    assert sorted(entry["enum"]) == sorted(item["id"] for item in table[kind]["options"]), kind
    assert entry["default"] == table[kind]["default"], kind
assert advanced["tools"]["items"]["enum"] == [item["id"] for item in table["tools"]["options"]]
assert "superfile" in advanced["tools"]["items"]["enum"], "superfile is a selectable template tool"
assert set(advanced["preset"]["enum"]) == {item["id"] for item in table["preset"]["options"]} | {"custom"}
assert advanced["preset"]["default"] == table["preset"]["default"] == "none"
for item in table["preset"]["options"]:
    assert set(item["tools"]) <= set(advanced["tools"]["items"]["enum"]), item["id"]
assert [item["id"] for item in choices.presets(table, "zsh")] == ["none", "modern-shell", "oh-my-zsh", "terminal-essentials"]
assert [item["id"] for item in choices.presets(table, "bash")] == ["none", "modern-shell", "terminal-essentials"]
assert [item["id"] for item in choices.presets(table, "fish")] == ["none", "modern-shell", "terminal-essentials"]
for preset in table["preset"]["options"]:
    for tool in preset["tools"]:
        assert tool in advanced["tools"]["items"]["enum"], (preset["id"], tool)
for kind, values in choices.SETTINGS.items():
    assert schema[kind]["enum"] == list(values) and schema[kind]["default"] == values[0], kind
assert sorted(choices.SETTINGS["style"]) == sorted(path.parent.name for path in root.glob("styles/*/style.json"))
registry = {row["key"]: row for row in json.loads((root / "shell/settings/registry.json").read_text())["settings"]}
for kind, key in (("style", None), ("super_position", "keyboard.super-position"), ("language", "language.locale")):
    if key:
        offered = [item if isinstance(item, str) else item["value"] for item in registry[key]["choices"]]
        assert set(choices.SETTINGS[kind]) <= set(offered), (kind, offered)
languages = json.loads((root / "install/installer/languages.json").read_text())["options"]
assert [(item["id"], item["name"], item["detail"]) for item in languages] == [
    (item["value"], item["label"], item["detail"]) for item in registry["language.locale"]["choices"]], "installer languages"
assert "vi" not in [item["id"] for item in languages[:2]], "Vietnamese is not singled out in the installer"
assert "de" in choices.SETTINGS["language"]
assert (defaults["language"], defaults["locale"], defaults["keymap"], defaults["timezone"]) == (
    "en", "en_US.UTF-8", "us", "UTC")

carried = {arch: set() for arch in ("x86_64", "aarch64")}
import package_set, repo_catalog
for arch, names in repo_catalog.arch_universes(root / "install").items():
    carried.setdefault(arch, set()).update(names)
for kind in (*choices.APPS, choices.SEVERAL):
    for item in table[kind]["options"]:
        for arch in item.get("architectures", ["x86_64", "aarch64"]):
            assert set(item["packages"]) <= carried[arch], (item["id"], arch)
print("ok - schema, example, defaults, Settings and the offline lists agree about the choices")
PY

choice_plan() {
  "$INSTALLER" --plan --platform aarch64 --profile recommended --no-encrypt --disk /dev/vda --user alice \
    --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" --fixture --packages-mode fixture "$@"
}
asked='{"language":"vi","style":"classic","super_position":"alt","workspace":"numbers","browser":"firefox","terminal":"foot","font":"fantasque-sans-mono","shell":"zsh","tools":[],"preset":"none","telex":false,"cjk_fonts":false}'
printf '%s\n' vi 2 |
  choice_plan >"$TMP/choices.json" 2>"$TMP/choices.err" || fail "$(cat "$TMP/choices.err")"
assert_eq "$(jq -Sc .manifest.choices "$TMP/choices.json")" "$(jq -Sc . <<<"$asked")" "answers of the menus"
assert_eq "$(jq -r '.manifest | .locale, .timezone, .keymap' "$TMP/choices.json")" \
  $'en_US.UTF-8\nUTC\nus' "interactive defaults stay for first-boot Welcome"
assert_contains "$(cat "$TMP/choices.err")" "Chế độ không gian làm việc:" "the menus switch to the chosen language"
for gone in "Formats of dates" "Time zone" "Keyboard layout" "Super, the key" "Style of the desktop" \
  "Trình duyệt:" "Terminal:" "Phông chữ" "Chọn shell" "Hồ sơ" "Mô-đun" "Tool set" "Browser:" "Profiles:"; do
  assert_not_contains "$(cat "$TMP/choices.err")" "$gone" "interactive prompts left out: $gone"
done
printf '\n\n' | choice_plan >"$TMP/choices-default.json" 2>"$TMP/choices-default.err" || fail "$(cat "$TMP/choices-default.err")"
assert_contains "$(cat "$TMP/choices-default.err")" "Workspace mode:" "English workspace menu"
assert_contains "$(cat "$TMP/choices-default.err")" "1) Letter workspaces: work, entertain, random" "letters default"
assert_contains "$(cat "$TMP/choices-default.err")" "2) Numbered workspaces: 1-9" "numbers option"
if out=$(choice_plan --shell bash --tool oh-my-zsh </dev/null 2>&1); then
  fail "oh-my-zsh with bash must be refused"
fi
assert_contains "$out" "oh-my-zsh" "oh-my-zsh with bash names the tool"
python3 - "$PROJECT_ROOT" <<'PY'
import contextlib, io, sys
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import choices, installer
cfg = {**installer.default_config()}
sys.stdin, shown = io.StringIO("\n\n"), io.StringIO()
with contextlib.redirect_stderr(shown):
    installer.collect_choices(cfg, set())
assert (cfg["language"], cfg["workspace"], cfg["browser"], cfg["terminal"], cfg["font"],
        cfg["style"], cfg["super_position"], cfg["advanced"]) == (
    "en", "letters", "firefox", "foot", "fantasque-sans-mono",
    "classic", "alt", {"shell": "zsh", "tools": [], "preset": "none"}), cfg
assert "Workspace mode" in shown.getvalue() and "Browser" not in shown.getvalue(), shown.getvalue()
table = installer.choice_table()
keyboard = "etc/skel/.config/tom/keyboard.conf"
assert choices.files(table, choices.check(table, {"workspace": "numbers"}, "aarch64"))[keyboard] == \
    "workspace-mode = numbers\n"
both = choices.check(table, {"workspace": "numbers", "super_position": "win"}, "aarch64")
assert choices.files(table, both)[keyboard] == "super-position = win\nworkspace-mode = numbers\n"
print("ok - interactive collect asks only language and workspace and keeps fixed defaults")
PY
assert_eq "$(choice_plan --telex --cjk-fonts </dev/null 2>/dev/null | jq -c '.manifest.installer_profile.modules')" '["cjk-fonts","vietnamese-telex"]' "Telex and the fonts are modules"
flags=(--language vi --style sleek --super-position win --workspace numbers --locale vi_VN.UTF-8 --timezone Asia/Ho_Chi_Minh
  --keymap de --browser firefox --terminal foot --font maple-mono --telex --cjk-fonts --shell bash
  --tool zoxide --tool starship)
choice_plan "${flags[@]}" </dev/null 2>/dev/null >"$TMP/choices-flags.json"
assert_eq "$(jq -c '.manifest.choices | [.style, .super_position, .workspace]' "$TMP/choices-flags.json")" \
  '["sleek","win","numbers"]' "old style/super/workspace flags still work"
choice_plan --tool-preset modern-shell </dev/null 2>/dev/null >"$TMP/choices-tool-preset.json"
assert_eq "$(jq -c '.manifest.choices | [.preset, .tools]' "$TMP/choices-tool-preset.json")" \
  '["modern-shell",["starship","fzf","zoxide","fastfetch","eza"]]' "tool preset flag expands to explicit tools"
assert_eq "$(jq -r '.manifest | .locale, .timezone, .keymap' "$TMP/choices-flags.json")" \
  $'vi_VN.UTF-8\nAsia/Ho_Chi_Minh\nde' "old locale/timezone/keymap flags still work"
jq --arg mirror "$TMP/mirror" '. + {mirror: $mirror, packages_mode: "fixture", encrypt: false, luks_uuid: null,
  browser: "firefox", advanced: {shell: "zsh", preset: "none", tools: ["fzf"]}}' "$example" >"$TMP/choices-config.json"
assert_eq "$("$INSTALLER" --plan --config "$TMP/choices-config.json" | jq -c '.manifest.choices | .browser, .terminal, .shell, .tools, .preset')" \
  $'"firefox"\n"foot"\n"zsh"\n["fzf"]\n"custom"' "a configuration file names only what differs and edits become custom"
jq --arg mirror "$TMP/mirror" '. + {mirror: $mirror, packages_mode: "fixture", encrypt: false, luks_uuid: null,
  advanced: {shell: "zsh", preset: "modern-shell"}}' "$example" >"$TMP/choices-preset.json"
assert_eq "$("$INSTALLER" --plan --config "$TMP/choices-preset.json" | jq -c '.manifest.choices | .preset, .tools')" \
  $'"modern-shell"\n["starship","fzf","zoxide","fastfetch","eza"]' "a preset expands to its explicit tool list"
jq --arg mirror "$TMP/mirror" '. + {mirror: $mirror, packages_mode: "fixture", encrypt: false, luks_uuid: null,
  advanced: {shell: "bash", preset: "oh-my-zsh"}}' "$example" >"$TMP/choices-bad-preset.json"
if out=$("$INSTALLER" --plan --config "$TMP/choices-bad-preset.json" 2>&1); then
  fail "oh-my-zsh preset with bash must be refused"
fi
assert_contains "$out" "oh-my-zsh preset" "oh-my-zsh preset with bash error"
jq '. + {language: "vi", locale: "vi_VN.UTF-8", timezone: "Asia/Ho_Chi_Minh", keymap: "de", style: "sleek", super_position: "win", workspace: "numbers"}' \
  "$TMP/choices-config.json" >"$TMP/choices-config-old.json"
assert_eq "$("$INSTALLER" --plan --config "$TMP/choices-config-old.json" | jq -c '[.manifest.choices.language, .manifest.locale, .manifest.timezone, .manifest.keymap, .manifest.choices.style, .manifest.choices.super_position, .manifest.choices.workspace]')" \
  '["vi","vi_VN.UTF-8","Asia/Ho_Chi_Minh","de","sleek","win","numbers"]' "old configuration keys still work"
out=$(choice_plan </dev/null 2>/dev/null | jq -c '[.manifest | .locale, .timezone, .keymap, .choices.language, .choices.style, .choices.super_position, .choices.workspace, .choices.browser, .choices.terminal, .choices.font, .choices.telex, .choices.cjk_fonts, .choices.shell, .choices.tools, .choices.preset]')
assert_eq "$out" '["en_US.UTF-8","UTC","us","en","classic","alt","letters","firefox","foot","fantasque-sans-mono",false,false,"zsh",[],"none"]' "defaults"
for bad in "--browser invalidbrowser" "--terminal invalidterm" "--style aqua" "--font comic" "--shell csh" \
  "--tool mise" "--tool brew" "--tool-preset bogus" "--language zz" "--super-position ctrl" "--workspace bogus"; do
  read -ra options <<<"$bad"
  if out=$(choice_plan "${options[@]}" </dev/null 2>&1); then fail "must be refused: $bad"; fi
  assert_contains "$out" "${options[1]}" "refused: $bad"
done
pass "the installer offers a few choices by menu, option and configuration file"

# --- negative paths and missing-tool errors ---------------------------------
if out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/bad" \
  --fixture --boot limine 2>&1); then
  fail "boot backend mismatch must fail"
fi
assert_contains "$out" "does not match root image boot backend" "boot mismatch error"
if out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/bad" \
  --fixture --platform x86 2>&1); then
  fail "platform mismatch must fail"
fi
assert_contains "$out" "does not match root image platform" "platform mismatch error"
mkdir -p "$TMP/no-marker"
if out=$("$ISO_BUILD" --root "$TMP/no-marker" --mirror "$TMP/mirror" \
  --output "$TMP/bad" --fixture 2>&1); then
  fail "root without Tom marker must fail"
fi
assert_contains "$out" "missing the Tom marker" "root marker error"
if out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/missing-mirror" \
  --output "$TMP/bad" --fixture 2>&1); then
  fail "missing mirror must fail"
fi
assert_contains "$out" "mirror manifest not found" "missing mirror error"
if out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" \
  --output "$TMP/bad" --efi-stub "$TMP/BOOTAA64.EFI" 2>&1); then
  fail "real ISO build without live boot payload must fail"
fi
assert_contains "$out" "--kernel FILE and --initramfs FILE" "missing live payload error"
if out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" \
  --output "$TMP/bad" --efi-stub "$TMP/BOOTAA64.EFI" --kernel "$TMP/vmlinuz" 2>&1); then
  fail "kernel without initramfs must fail"
fi
assert_contains "$out" "--kernel and --initramfs must be provided together" "missing initramfs error"
if out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" \
  --output "$TMP/bad" --fixture --kernel "$TMP/vmlinuz" 2>&1); then
  fail "initramfs missing in explicit payload must fail"
fi
if out=$("$ISO_BUILD" --root "$TMP/root-limine" --mirror "$TMP/mirror" \
  --output "$TMP/bad" --boot limine --efi-stub "$TMP/BOOTAA64.EFI" --uki "$TMP/custom.efi" 2>&1); then
  fail "Limine UKI must be rejected"
fi
assert_contains "$out" "not --uki" "limine UKI error"
if out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" \
  --output "$TMP/bad" --fixture --label 'bad label!' 2>&1); then
  fail "invalid ISO label must fail"
fi
assert_contains "$out" "invalid ISO label" "ISO label error"
# Missing mtools/xorriso tools are reported clearly and leave no output.
# Build a restricted PATH from the host's tools so the test is hermetic even
# when mtools and xorriso are installed.
restricted="$TMP/no-tools"
mkdir -p "$restricted"
for src in /usr/bin/*; do
  [[ -f $src || -L $src ]] || continue
  name=${src##*/}
  case "$name" in mformat | mmd | mcopy | xorriso) continue ;; esac
  ln -s "$src" "$restricted/$name"
done
if out=$(env PATH="$restricted" "$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" \
  --output "$TMP/bad-iso" --fixture --iso "$TMP/bad.iso" 2>&1); then
  fail "ISO build without mtools must fail"
fi
assert_contains "$out" "mformat not found" "missing mformat error"
[[ ! -e $TMP/bad-iso && ! -e $TMP/bad.iso ]] || fail "failed ISO build must not create output"
if command -v mformat >/dev/null 2>&1 && command -v mmd >/dev/null 2>&1 && command -v mcopy >/dev/null 2>&1; then
  mkdir -p "$TMP/tools"
  for tool in mformat mmd mcopy; do
    ln -s "$(command -v "$tool")" "$TMP/tools/$tool"
  done
  if out=$(env PATH="$TMP/tools:$restricted" "$ISO_BUILD" --root "$TMP/root" \
    --mirror "$TMP/mirror" --output "$TMP/bad-iso2" --fixture --iso "$TMP/bad2.iso" 2>&1); then
    fail "ISO build without xorriso must fail"
  fi
  assert_contains "$out" "xorriso not found" "missing xorriso error"
  [[ ! -e $TMP/bad-iso2 && ! -e $TMP/bad2.iso ]] || fail "failed xorriso build must not create output"
else
  skip "xorriso missing-tool error" "mtools not installed on this host"
fi

# Installer validation errors.
if out=$("$INSTALLER" --plan --platform aarch64 --profile recommended --no-encrypt \
  --disk 'bad disk' --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" \
  --fixture --packages-mode fixture --user alice 2>&1); then
  fail "invalid disk must fail installer"
fi
assert_contains "$out" "invalid target disk" "invalid disk error"
if out=$("$INSTALLER" --plan --platform aarch64 --profile recommended --no-encrypt \
  --disk /dev/vda --mountpoint / --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" \
  --fixture --packages-mode fixture --user alice 2>&1); then
  fail "mountpoint / must fail installer"
fi
assert_contains "$out" "refusing mountpoint" "mountpoint refusal"
if out=$("$INSTALLER" --plan --platform aarch64 --profile recommended --encrypt \
  --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" \
  --fixture --packages-mode fixture --user alice 2>&1); then
  fail "encrypt without luks uuid must fail installer"
fi
assert_contains "$out" "invalid LUKS2 UUID" "missing luks uuid error"
printf 'plaintextsecret\n' >"$TMP/plain.hash"
if out=$("$INSTALLER" --plan --platform aarch64 --profile recommended --no-encrypt \
  --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" \
  --fixture --packages-mode fixture --user alice --password-hash-file "$TMP/plain.hash" 2>&1); then
  fail "plaintext password must be refused by installer"
fi
assert_contains "$out" "plaintext passwords are never accepted" "plaintext refusal"
if out=$("$INSTALLER" --plan --profile recommended --no-encrypt --disk /dev/vda \
  --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" --root-uuid "$ROOT_UUID" \
  --esp-uuid "$ESP_UUID" --mirror "$TMP/mirror" --fixture --packages-mode fixture \
  --user alice --root-uuid not-a-uuid 2>&1); then
  fail "invalid UUID must fail installer"
fi
assert_contains "$out" "invalid root UUID" "invalid installer UUID error"
if out=$("$INSTALLER" --plan --profile recommended --no-encrypt --disk /dev/vda \
  --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" --root-uuid "$ROOT_UUID" \
  --esp-uuid "$ESP_UUID" --mirror "$TMP/missing" --fixture --packages-mode fixture \
  --user alice 2>&1); then
  fail "missing mirror must fail installer"
fi
assert_contains "$out" "offline mirror directory not found" "installer missing mirror error"
cp -R "$TMP/mirror" "$TMP/tampered-mirror"
printf 'x' >>"$TMP/tampered-mirror/aarch64/tom-0.1.0dev-1-any.pkg.tar.zst"
if out=$("$INSTALLER" --plan --platform aarch64 --profile recommended --no-encrypt \
  --disk /dev/vda --mountpoint "$TMP/mnt" --root-staging "$TMP/stage-root" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --mirror "$TMP/tampered-mirror" \
  --fixture --packages-mode fixture --user alice 2>&1); then
  fail "tampered mirror package must fail installer validation"
fi
assert_contains "$out" "checksum mismatch" "installer tampered mirror error"
if [[ $(id -u) -ne 0 ]]; then
  cat >"$TMP/install.json" <<JSON
{"format":1,"platform":"aarch64","profile":"recommended","boot":"systemd-boot","encrypt":false,
 "disk":"/dev/tom-installer-nonexistent","mountpoint":"$TMP/mnt","root_staging":"$TMP/stage-root",
 "root_uuid":"$ROOT_UUID","esp_uuid":"$ESP_UUID","mirror":"$TMP/mirror","packages_mode":"fixture",
 "user":"alice"}
JSON
  if out=$("$INSTALLER" --config "$TMP/install.json" --execute 2>&1); then
    fail "non-root installer execute must fail"
  fi
  assert_contains "$out" "--execute requires root" "installer execute root refusal"
else
  skip "non-root installer execute refusal" "running as root"
fi
pass "ISO/installer inputs and negative validation paths fail cleanly"

# --- checksum tampering (T9 checks live here too) ---------------------------
cp -R "$TMP/out" "$TMP/tampered"
printf 'x' >>"$TMP/tampered/iso/tom/root/root.tar.xz"
if out=$("$ISO_BUILD" --verify "$TMP/tampered" 2>&1); then
  fail "tampered staging root archive must fail verification"
fi
assert_contains "$out" "checksum mismatch for tom/root/root.tar.xz" "staging tamper error"
cp -R "$TMP/out" "$TMP/unlisted"
printf 'sneaky\n' >"$TMP/unlisted/iso/tom/extra.bin"
if out=$("$ISO_BUILD" --verify "$TMP/unlisted" 2>&1); then
  fail "unlisted staging file must fail verification"
fi
assert_contains "$out" "unlisted file" "unlisted file error"
pass "staging checksum verification detects modified and unlisted files"

# --- fixture UEFI El Torito ISO image ---------------------------------------
if command -v xorriso >/dev/null 2>&1 && command -v mformat >/dev/null 2>&1 &&
  command -v mmd >/dev/null 2>&1 && command -v mcopy >/dev/null 2>&1; then
  out=$("$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/out-iso" \
    --fixture --iso "$TMP/tom-arch-aarch64.iso")
  assert_contains "$out" "iso: $TMP/tom-arch-aarch64.iso" "ISO image path in summary"
  assert_file "$TMP/tom-arch-aarch64.iso"
  assert_file "$TMP/tom-arch-aarch64.iso.sha256"
  [[ ! -e $TMP/out-iso/iso/boot/efi.img ]] || fail "ESP image must not be embedded in the ISO tree"
  python3 - "$TMP/out-iso/iso/tom/manifest.json" "$TMP/tom-arch-aarch64.iso" "$TMP/esp.img" <<'PY'
import hashlib, json, struct, sys
m = json.load(open(sys.argv[1]))
assert m["boot"]["efi_image"] is None
assert m["boot"]["esp_size_mb"] == 64
with open(sys.argv[2], "rb") as handle:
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
    handle.seek(first * 512)
    data = handle.read((last - first + 1) * 512)
assert len(data) == 64 << 20
assert m["boot"]["efi_image_sha256"] == hashlib.sha256(data).hexdigest()
open(sys.argv[3], "wb").write(data)
print("ok - ISO manifest records the appended ESP image digest")
PY
  out=$(xorriso -indev "$TMP/tom-arch-aarch64.iso" -report_el_torito plain 2>/dev/null)
  assert_contains "$out" "UEFI" "generated ISO El Torito UEFI"
  esp_list=$(mdir -i "$TMP/esp.img" ::/EFI/BOOT)
  assert_contains "$esp_list" "BOOTAA64 EFI" "ESP FAT image contains BOOTAA64.EFI"
  # Limine payloads live only in the appended ESP; the ISO root keeps the
  # small loader/config descriptors for inspection, not a second kernel copy.
  "$ISO_BUILD" --root "$TMP/root-limine" --mirror "$TMP/mirror" --output "$TMP/out-iso-limine" \
    --fixture --iso "$TMP/limine.iso" >/dev/null
  [[ ! -e $TMP/out-iso-limine/iso/boot/vmlinuz-tom && ! -e $TMP/out-iso-limine/iso/boot/initramfs-tom.img ]] ||
    fail "Limine kernel/initramfs must not be duplicated in the --iso tree"
  assert_file "$TMP/out-iso-limine/iso/EFI/BOOT/BOOTAA64.EFI"
  assert_file "$TMP/out-iso-limine/iso/boot/limine.conf"
  python3 - "$TMP/out-iso-limine/iso/tom/manifest.json" "$TMP/limine.iso" <<'PY'
import json, struct, sys
m = json.load(open(sys.argv[1]))
assert "boot/vmlinuz-tom" in m["boot"]["files"]
assert "boot/initramfs-tom.img" in m["boot"]["files"]
assert "boot/vmlinuz-tom" not in m["boot"]["iso_files"]
assert "boot/initramfs-tom.img" not in m["boot"]["iso_files"]
assert m["boot"]["efi_image"] is None and m["boot"]["esp_size_mb"] == 64
with open(sys.argv[2], "rb") as handle:
    handle.seek(512)
    header = handle.read(92)
    entries_lba = struct.unpack_from("<Q", header, 72)[0]
    count, size = struct.unpack_from("<II", header, 80)
    handle.seek(entries_lba * 512)
    entries = [handle.read(size) for _ in range(count)]
    esp = [e for e in entries if e[:16] == bytes.fromhex("28732ac11ff8d211ba4b00a0c93ec93b")][0]
    first, last = struct.unpack_from("<QQ", esp, 32)
    handle.seek(first * 512)
    data = handle.read((last - first + 1) * 512)
assert b"fixture Tom kernel" in data and b"fixture Tom initramfs" in data
print("ok - Limine kernel and initramfs live only in the appended ESP")
PY
  "$ISO_BUILD" --verify "$TMP/out-iso" >/dev/null
  "$ISO_BUILD" --verify-iso "$TMP/tom-arch-aarch64.iso" >"$TMP/verify-iso.log"
  assert_contains "$(cat "$TMP/verify-iso.log")" "ok - verified ISO" "ISO verification"
  # Deterministic ISO bytes under a fixed epoch.
  "$ISO_BUILD" --root "$TMP/root" --mirror "$TMP/mirror" --output "$TMP/out-iso2" \
    --fixture --iso "$TMP/tom-arch-aarch64-2.iso" >/dev/null
  assert_eq "$(shasum -a 256 "$TMP/tom-arch-aarch64.iso" | awk '{print $1}')" \
    "$(shasum -a 256 "$TMP/tom-arch-aarch64-2.iso" | awk '{print $1}')" \
    "deterministic fixture ISO bytes"
  cp "$TMP/tom-arch-aarch64.iso" "$TMP/tampered.iso"
  cp "$TMP/tom-arch-aarch64.iso.sha256" "$TMP/tampered.iso.sha256"
  python3 - "$TMP/tampered.iso" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
data = bytearray(p.read_bytes())
data[len(data) // 2] ^= 0x01
p.write_bytes(data)
PY
  if out=$("$ISO_BUILD" --verify-iso "$TMP/tampered.iso" 2>&1); then
    fail "single-byte corrupted ISO must fail verification"
  fi
  assert_contains "$out" "checksum mismatch" "tampered ISO error"
  pass "fixture ISO image is UEFI/ESP-valid, deterministic and detects corruption"
else
  skip "fixture ISO image build" "xorriso/mtools not available"
fi

# Wrapper behavior.
if out=$("$PROJECT_ROOT/testbed/bin/tom-build-arch-iso" --fixture --root "$TMP/root" \
  --mirror "$TMP/mirror" 2>&1); then
  fail "fixture wrapper without --output must fail"
fi
assert_contains "$out" "explicit --output" "wrapper output guard"
"$PROJECT_ROOT/testbed/bin/tom-build-arch-iso" --fixture --root "$TMP/root" \
  --mirror "$TMP/mirror" --output "$TMP/wrap" >/dev/null
assert_file "$TMP/wrap/iso/tom/manifest.json"
pass "tom-build-arch-iso wrapper requires explicit fixture output and forwards builds"

printf '\nS0 ISO/installer checks passed.\n'
