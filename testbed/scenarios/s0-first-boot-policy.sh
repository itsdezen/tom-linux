#!/bin/bash
# S0 (first-boot policy) — what a new Tom system does before anybody configures
# it: no remote login, snapshots that `tom update` and snap-pac can use, an app
# catalog that lists the mirror's apps, a boot image without a failing fsck, and
# a disk that unlocks with the TPM2 only when asked to. pacman, cryptenroll and
# the disk tools are stubs; no network, no root, no host mutation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
# shellcheck source=../lib/m3-fixture.sh
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PYTHONDONTWRITEBYTECODE=1 SOURCE_DATE_EPOCH=1700000000
ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"
LUKS_UUID="33333333-3333-4333-8333-333333333333"

tom_fixture_write_spec "$TMP/spec.json"
tom_fixture_add_defaults "$TMP/spec.json" aarch64 tpm2-tss
python3 - "$TMP/spec.json" "$PROJECT_ROOT" "$TMP" <<'PY'
import json, sys
from pathlib import Path
data, project, tmp = json.load(open(sys.argv[1])), Path(sys.argv[2]), sys.argv[3]
packages = {package["name"]: package for package in data["packages"]}
packages["tom"]["files"]["usr/share/tom/catalog/index.json"] = '{"version": 1, "apps": []}\n'
packages["snapper"]["files"]["etc/conf.d/snapper"] = (
    '## Path: System/Snapper\n# List of snapper configurations.\nSNAPPER_CONFIGS=""\n')
packages["firefox"]["files"]["usr/share/applications/firefox.desktop"] = (
    "[Desktop Entry]\nType=Application\nName=Firefox\nComment=Browse the web\nExec=firefox\nCategories=Network;WebBrowser;\n")
json.dump(data, open(sys.argv[1], "w"))
data["packages"] = [package for package in data["packages"] if package["name"] != "tpm2-tss"]
json.dump(data, open(tmp + "/spec-no-tss.json", "w"))
PY
tom_fixture_mirror "$TMP/spec.json" "$TMP/mirror" --platform aarch64 >/dev/null
tom_fixture_mirror "$TMP/spec-no-tss.json" "$TMP/mirror-no-tss" --platform aarch64 >/dev/null
tom_fixture_arch_base "$TMP/arch.tar.gz"
tom_fixture_pacman "$TMP"
export TOM_ROOT_PACMAN="$TMP/pacman" TOM_ROOT_PACMAN_KEY="$TMP/pacman-key"

build() {
  local root=$1
  shift
  "$PROJECT_ROOT/bin/tom-root-build" --root "$root" --base-tar "$TMP/arch.tar.gz" --packages-mode pacman \
    --mirror "$TMP/mirror" --platform aarch64 --boot limine --user tom --root-uuid "$ROOT_UUID" \
    --esp-uuid "$ESP_UUID" "$@" 2>"$TMP/stderr"
}
root="$TMP/root"
build "$root" --encrypt --luks-uuid "$LUKS_UUID" --autologin >/dev/null || fail "$(cat "$TMP/stderr")"

# --- remote login -----------------------------------------------------------------
units="$root/etc/systemd/system"
[[ -z $(find "$units" -name 'sshd*') ]] || fail "sshd must not be enabled: $(find "$units" -name 'sshd*')"
[[ -L $units/multi-user.target.wants/remote-fs.target ]] || fail "other units of the base image stay enabled"
assert_file "$root/usr/lib/systemd/system/sshd.service"
assert_file "$root/etc/ssh/sshd_config"
[[ -z $(find "$root/etc/ssh" -name 'ssh_host_*') ]] || fail "published host keys must be removed"
for unit in sshd.service sshd.socket sshdgenkeys.service; do
  assert_contains "$(cat "$root/etc/systemd/system-preset/10-tom-remote-login.preset")" "disable $unit" "preset"
done
assert_eq "$(readlink "$root/etc/systemd/system-generators/systemd-ssh-generator")" "/dev/null" "ssh generator masked"
pass "sshd is installed but off, and nothing starts it on its own"

# --- snapshots ----------------------------------------------------------------------
config="$root/etc/snapper/configs/root"
bash -n "$config"
assert_eq "$(python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$config")" "0o640" "config mode"
assert_eq "$(bash -c 'source "$1"; echo "$SUBVOLUME $FSTYPE $ALLOW_GROUPS $NUMBER_CLEANUP $TIMELINE_CLEANUP"' _ "$config")" \
  "/ btrfs wheel yes yes" "snapshot configuration"
assert_eq "$(bash -c 'source "$1"; echo $((TIMELINE_LIMIT_HOURLY + TIMELINE_LIMIT_DAILY + TIMELINE_LIMIT_WEEKLY +
  TIMELINE_LIMIT_MONTHLY + TIMELINE_LIMIT_QUARTERLY + TIMELINE_LIMIT_YEARLY + NUMBER_LIMIT))' _ "$config")" "33" \
  "the number of snapshots is limited"
assert_eq "$(cat "$root/etc/conf.d/snapper")" \
  $'## Path: System/Snapper\n# List of snapper configurations.\nSNAPPER_CONFIGS="root"' "configuration is listed once"
assert_eq "$(python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$root/.snapshots")" \
  "0o750" "snapshot directory mode"
assert_contains "$(cat "$root/etc/fstab")" "/.snapshots btrfs subvol=@snapshots" "snapshots have their own subvolume"
for timer in timeline cleanup; do
  [[ -L $units/timers.target.wants/snapper-$timer.timer ]] || fail "snapper-$timer.timer is not enabled"
done
assert_eq "$(cat "$TMP/pacman.env")" "y" "snap-pac takes no snapshots of a root that is being built"
pass "snapper has a root configuration with limits, and snap-pac will find it"

# --- app catalog ------------------------------------------------------------------------
catalog="$root/usr/share/tom/catalog"
assert_eq "$(jq -c '[.apps[] | [.id, .package, .name]]' "$catalog/index.json")" \
  '[["firefox","firefox","Firefox"],["tom-settings","tom-settings","Tom Settings"]]' "catalog apps"
assert_eq "$(jq -r .catalog_apps "$root/etc/tom/image-build.json")" "2" "catalog size recorded"
errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/catalog/schema/modules.schema.json" \
  -f "$PROJECT_ROOT/lib/tom/validate.jq" "$catalog/modules.json")
assert_eq "$errors" "" "module metadata matches its schema"
out=$(env TOM_CATALOG_FILE="$catalog/index.json" TOM_PACKAGE_BACKEND=mock TOM_TARGET_ROOT="$root" \
  "$PROJECT_ROOT/bin/tom" app search firefox)
assert_contains "$out" "firefox" "tom app search finds an app of the mirror"
python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import argparse, contextlib, io, json, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import root_build as r
repo, tmp = Path(sys.argv[1]), Path(sys.argv[2])
root = tmp / "catalog-root"
index = root / r.CATALOG_REL / "index.json"
index.parent.mkdir(parents=True)


def seed(text, mirror):
    index.write_text(text)
    errors = io.StringIO()
    with contextlib.redirect_stderr(errors):
        count = r.seed_catalog(root, repo, argparse.Namespace(mirror=str(mirror), repo=None), "aarch64", 0)
    return count, errors.getvalue()


shipped = '{"version": 1, "apps": [{"id": "shipped"}]}'
assert seed(shipped, tmp / "missing") == (1, "") and index.read_text() == shipped
count, errors = seed('{"version": 1, "apps": []}', tmp / "missing")
assert count == 0 and "app catalog stays empty" in errors
index.unlink()
assert r.seed_catalog(root, repo, None, "aarch64", 0) == 0
print("ok - a filled catalog is kept, and a problem with the catalog does not stop a build")
PY
pass "the installed system knows the apps of its mirror"

# --- boot image and passphrase unlocking ------------------------------------------------------
hooks=$(cat "$root/etc/mkinitcpio.conf.d/tom.conf")
assert_contains "$hooks" "sd-encrypt filesystems)" "encryption hooks"
assert_not_contains "$hooks" "fsck" "no Btrfs check in the initramfs"
assert_contains "$(cat "$root/etc/fstab")" "/boot vfat fmask=0137,dmask=0027 0 2" "the ESP is still checked at boot"
assert_not_contains "$(cat "$root/etc/crypttab" "$root/etc/crypttab.initramfs" "$root/etc/kernel/cmdline" 2>/dev/null)" "tpm2" "no TPM2 unless asked for"

# --- the login ----------------------------------------------------------------------------
assert_eq "$(tail -n 3 "$root/etc/greetd/config.toml")" '[initial_session]
command = "bash /usr/share/tom/config/hypr/greeter.sh auto"
user = "tom"' "the first session needs no second password"
assert_contains "$(cat "$root/etc/greetd/config.toml")" 'command = "bash /usr/share/tom/config/hypr/greeter.sh"' "later ones ask"
assert_contains "$(cat "$root/etc/greetd/config.toml")" $'\n[general]\nservice = "tom-login"' "sessions use Tom's PAM stack"
assert_contains "$(cat "$root/etc/greetd/config.toml")" "text_mode = false" "greetd keeps Plymouth's console mode"
assert_file "$root/etc/pam.d/tom-login"
assert_contains "$(cat "$root/etc/pam.d/tom-login")" \
  "pam_env.so conffile=/usr/share/tom/default/splash/login-session.env readenv=0" \
  "logind records a Wayland Hyprland session"
assert_contains "$(cat "$root/etc/pam.d/tom-login")" "pam_gnome_keyring.so auto_start" "keyring opens with the login"
assert_file "$root/etc/pam.d/greetd-greeter"
assert_contains "$(cat "$root/etc/pam.d/greetd-greeter")" \
  "rm -f /run/tom-splash-progress /run/tom-splash-scale" "the greeter drops stale splash state"
assert_file "$root/usr/share/uwsm/env.d/10-tom"
assert_contains "$(cat "$root/usr/share/uwsm/env.d/10-tom")" "MESA_SHADER_CACHE_MAX_SIZE" "UWsm session environment"
assert_file "$root/usr/share/tom/default/uwsm/default"
assert_file "$root/usr/share/tom/default/splash/login-session.env"
assert_file "$root/usr/share/wayland-sessions/tom.desktop"
assert_contains "$(cat "$root/usr/share/wayland-sessions/tom.desktop")" \
  "Exec=uwsm start -g -1 -e -D Hyprland hyprland.desktop" "the Wayland session starts through uwsm"
assert_eq "$(cat "$root/home/tom/.local/share/keyrings/default")" "Default_keyring" "the password store opens without one"
[[ -n $(find "$root/home/tom/.local/share/keyrings" -prune -perm 700) &&
  -n $(find "$root/home/tom/.local/share/keyrings/Default_keyring.keyring" -perm 600) ]] || fail "the password store is private"
if build "$TMP/bad" --autologin; then fail "an automatic login without encryption must be refused"; fi
assert_contains "$(cat "$TMP/stderr")" "--autologin requires --encrypt" "no automatic login without encryption"

# --- TPM2 in the root ----------------------------------------------------------------------
build "$TMP/tpm" --encrypt --luks-uuid "$LUKS_UUID" --luks-tpm2 >/dev/null || fail "$(cat "$TMP/stderr")"
[[ ! -e $TMP/tpm/home/tom/.local/share/keyrings ]] || fail "the login with a password makes the password store"
assert_not_contains "$(cat "$TMP/tpm/etc/greetd/config.toml")" "initial_session" "the login asks"
assert_contains "$(cat "$TMP/tpm/etc/greetd/config.toml")" 'service = "tom-login"' "the asking login uses Tom's PAM stack"
assert_file "$TMP/tpm/usr/share/wayland-sessions/tom.desktop"
assert_contains "$(cat "$TMP/tpm/etc/crypttab.initramfs")" "cryptroot UUID=$LUKS_UUID none luks,discard,tpm2-device=auto" "crypttab.initramfs"
assert_not_contains "$(cat "$TMP/tpm/etc/crypttab")" "cryptroot" "real root crypttab has no root mapping"
assert_contains "$(cat "$TMP/tpm/boot/limine.conf")" "rd.luks.options=discard,tpm2-device=auto" "kernel command line"
assert_contains "$(jq -r '.packages[].name' "$TMP/tpm/etc/tom/image-build.json")" "tpm2-tss" "TPM2 library installed"
assert_not_contains "$(jq -r '.packages[].name' "$root/etc/tom/image-build.json")" "tpm2-tss" "TPM2 library is optional"
"$PROJECT_ROOT/bin/tom-boot-chain" --root "$TMP/tpm" --refresh >/dev/null
assert_contains "$(cat "$TMP/tpm/boot/limine.conf")" "tpm2-device=auto" "a kernel upgrade keeps TPM2 unlocking"
assert_not_contains "$(cat "$TMP/tpm/etc/mkinitcpio.conf.d/tom.conf")" "tpm2" "only a UKI measures the start"
build "$TMP/tpm-uki" --boot systemd-boot --encrypt --luks-uuid "$LUKS_UUID" --luks-tpm2 >/dev/null || fail "$(cat "$TMP/stderr")"
assert_eq "$(bash -c 'source "$1"; echo "${MODULES[*]} ${BINARIES[*]} ${FILES[*]}"' _ "$TMP/tpm-uki/etc/mkinitcpio.conf.d/tom.conf")" \
  "btrfs /usr/lib/systemd/system-generators/systemd-tpm2-generator /usr/lib/systemd/system/tpm2.target" \
  "the initramfs of a UKI waits for the TPM"
if build "$TMP/bad" --luks-tpm2; then fail "TPM2 without encryption must be refused"; fi
assert_contains "$(cat "$TMP/stderr")" "--luks-tpm2 requires --encrypt" "TPM2 needs encryption"
if build "$TMP/bad" --mirror "$TMP/mirror-no-tss" --encrypt --luks-uuid "$LUKS_UUID" --luks-tpm2; then
  fail "a mirror without the TPM2 library must be refused"
fi
assert_contains "$(cat "$TMP/stderr")" "missing from repository: tpm2-tss" "missing TPM2 library"
pass "a TPM2 root has the library and options to use a token, other roots do not"

# --- TPM2 in the installer --------------------------------------------------------------------
plan() {
  "$PROJECT_ROOT/bin/tom-installer" --plan --disk /dev/vda --user tom --platform aarch64 --profile recommended \
    --boot limine --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" --base-tar "$TMP/arch.tar.gz" \
    --mirror "$TMP/mirror" "$@" </dev/null 2>"$TMP/stderr"
}
encrypted=(--encrypt --luks-uuid "$LUKS_UUID")
plan "${encrypted[@]}" >"$TMP/plan-pass.json" || fail "$(cat "$TMP/stderr")"
assert_eq "$(jq -c '[.luks.unlock, .luks.tpm2_pcrs, ([.steps[].id] | index("enroll-tpm2")),
  (.root_build.args | index("--luks-tpm2"))]' "$TMP/plan-pass.json")" '["passphrase",null,null,null]' "passphrase is the default"
printf 'otter-1234\n' >"$TMP/pin"
plan "${encrypted[@]}" --luks-unlock tpm2-pin --luks-tpm2-pin-file "$TMP/pin" >"$TMP/plan-pin.json" || fail "$(cat "$TMP/stderr")"
assert_eq "$(jq -c '.steps[1]' "$TMP/plan-pin.json")" \
  '{"commands":[["systemd-cryptenroll","--tpm2-device=auto","--tpm2-pcrs=7","--tpm2-with-pin=yes","/dev/vda2"]],"id":"enroll-tpm2"}' \
  "enrollment comes right after the disk"
assert_eq "$(jq -c '[.manifest.luks.unlock, .manifest.steps[1], (.root_build.args | index("--luks-tpm2") != null)]' \
  "$TMP/plan-pin.json")" '["tpm2-pin","enroll-tpm2",true]' "manifest records the unlock mode"
assert_contains "$(jq -r '.manifest.boot | .crypttab, .cmdline' "$TMP/plan-pin.json")" "discard,tpm2-device=auto" "planned options"
assert_not_contains "$(cat "$TMP/plan-pin.json" "$TMP/stderr")" "otter" "the PIN is not part of the plan"
assert_not_contains "$(cat "$TMP/stderr")" "Warning" "a PIN needs no warning"
plan "${encrypted[@]}" --luks-unlock tpm2 >"$TMP/plan-tpm.json" || fail "$(cat "$TMP/stderr")"
assert_contains "$(jq -r '.steps[1].commands[0][3]' "$TMP/plan-tpm.json")" "--tpm2-with-pin=no" "automatic unlocking"
assert_contains "$(cat "$TMP/stderr")" "Unless Secure Boot is on" "automatic unlocking warns"
plan "${encrypted[@]}" --boot systemd-boot --luks-unlock tpm2-pin --luks-tpm2-pin-file "$TMP/pin" >"$TMP/plan-uki.json" ||
  fail "$(cat "$TMP/stderr")"
assert_eq "$(jq -c '[.steps[1].commands[0][2:4], .luks.tpm2_pcrs]' "$TMP/plan-uki.json")" \
  '[["--tpm2-pcrs=","--tpm2-with-pin=yes"],""]' "a UKI changes PCR 7 before it unlocks the disk"

refused() {
  local text=$1
  shift
  if plan "$@" >/dev/null; then fail "must be refused: $text"; fi
  assert_contains "$(cat "$TMP/stderr")" "$text" "refused"
}
login() { jq -c '[.manifest.autologin, (.root_build.args | index("--autologin") != null)]' "$TMP/plan-$1.json"; }
assert_eq "$(login pass) $(login pin) $(login tpm)" "[true,true] [true,true] [false,false]" \
  "the login asks unless the disk has just asked"
plan "${encrypted[@]}" --no-autologin >"$TMP/plan-login.json" || fail "$(cat "$TMP/stderr")"
assert_eq "$(login login)" "[false,false]" "the automatic login can be left out"
plan --no-encrypt >"$TMP/plan-open.json" || fail "$(cat "$TMP/stderr")"
assert_eq "$(login open)" "[false,false]" "the login asks without encryption"
refused "autologin requires a disk that asks" --no-encrypt --autologin
refused "autologin requires a disk that asks" "${encrypted[@]}" --luks-unlock tpm2 --autologin
refused "requires encrypt=true" --no-encrypt --luks-unlock tpm2
refused "requires boot limine (use tpm2-pin with systemd-boot)" "${encrypted[@]}" --boot systemd-boot --luks-unlock tpm2
refused "requires luks.unlock tpm2-pin" "${encrypted[@]}" --luks-tpm2-pin-file "$TMP/pin"
refused "missing from repository: tpm2-tss" "${encrypted[@]}" --luks-unlock tpm2 --mirror "$TMP/mirror-no-tss"
jq -n '{format: 1, platform: "aarch64", profile: "recommended", boot: "limine", encrypt: true, disk: "/dev/vda",
  luks: {unlock: "always"}}' >"$TMP/bad.json"
refused "invalid luks.unlock: 'always'" "${encrypted[@]}" --config "$TMP/bad.json"

python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import contextlib, io, json, os, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/lib/tom")
import installer
tmp = Path(sys.argv[2])
plan = json.loads((tmp / "plan-pin.json").read_text())
(tmp / "tools").mkdir()
log = tmp / "tools.log"
for name in {command[0] for step in plan["steps"][:2] for command in step["commands"]} | {"umount", "sync"}:
    tool = tmp / "tools" / name
    tool.write_text(f'#!/bin/bash\necho "{name} $*" >>"{log}"\n'
                    + (f'printf "%s/%s\\n" "$PASSWORD" "$NEWPIN" >"{tmp}/secrets"\nexit "$(cat "{tmp}/enroll.status")"\n'
                       if name == "systemd-cryptenroll" else ""))
    tool.chmod(0o755)
os.environ["PATH"] = f"{tmp}/tools:{os.environ['PATH']}"
os.geteuid = lambda: 0
installer.disk_mounts = lambda disk: []
plan["disk"] = str(tmp / "pin")  # any file that exists
plan["steps"] = [step for step in plan["steps"] if step["id"] in ("prepare-disk", "enroll-tpm2", "close-disk")]
(tmp / "enroll.status").write_text("0")


def failure(*secrets):
    log.write_text("")
    try:
        with contextlib.redirect_stderr(io.StringIO()):
            installer.execute_plan(plan, *secrets)
    except installer.InstallerError as exc:
        return str(exc)
    raise AssertionError("must fail")


# Everything that is known beforehand is checked before the disk is touched.
installer.TPM2_CLASS = tmp / "tpmrm"
assert "no TPM 2.0" in failure("pass", "otter-1234") and log.read_text() == ""
(tmp / "tpmrm/tpmrm0").mkdir(parents=True)
assert "needs the PIN" in failure("pass") and log.read_text() == ""

log.write_text("")
with contextlib.redirect_stderr(io.StringIO()):
    assert installer.execute_plan(plan, "pass", "otter-1234") == 0
calls = log.read_text()
assert (tmp / "secrets").read_text() == "pass/otter-1234\n"
assert "otter" not in calls and "PASSWORD" not in os.environ and "NEWPIN" not in os.environ
assert calls.index("cryptsetup open") < calls.index("systemd-cryptenroll --tpm2-device=auto")

# A TPM that refuses stops the install early and frees the disk again.
(tmp / "enroll.status").write_text("1")
message = failure("pass", "otter-1234")
assert "systemd-cryptenroll" in message and "otter" not in message
assert log.read_text().splitlines()[-1] == "cryptsetup close cryptroot", log.read_text()

# PIN input.
assert installer.read_tpm2_pin({"luks_tpm2_pin_file": str(tmp / "pin")}, False) == "otter-1234"
(tmp / "short").write_text("123\n")
for config, text in (({"luks_tpm2_pin_file": str(tmp / "short")}, "at least 4"), ({}, "--luks-tpm2-pin-file")):
    try:
        installer.read_tpm2_pin(config, False)
    except installer.InstallerError as exc:
        assert text in str(exc)
    else:
        raise AssertionError(text)


# The terminal offers the PIN only with a TPM2 and a mirror that has the library.
def ask(answers, mirror="mirror", offer=True):
    config = installer.default_config()
    config.update(mirror=str(tmp / mirror), password_hash_file="-")
    sys.stdin, prompts = io.StringIO(answers), io.StringIO()
    with contextlib.redirect_stderr(prompts):
        installer.interactive_collect(config, {
            "profile", "disk", "user", "language", "workspace", "locale", "timezone", "keymap", "telex", "cjk_fonts",
            "super_position", "style", "browser", "terminal", "font", "shell", "tools"}, True, offer)
    return config["luks"]["unlock"], "TPM" in prompts.getvalue()


assert ask("y\n") == ("tpm2-pin", True)
assert ask("\n") == ("passphrase", True), "the default is the passphrase alone"
assert ask("y\n", mirror="mirror-no-tss") == ("passphrase", False)
assert ask("y\n", offer=False) == ("passphrase", False)
installer.TPM2_CLASS = tmp / "none"
assert ask("y\n") == ("passphrase", False)
print("ok - enrollment runs early with secrets in the environment, and is only offered where it works")
PY
pass "TPM2 unlocking is optional, keeps the passphrase and is checked before the disk is erased"

printf '\nS0 first-boot policy checks passed.\n'
