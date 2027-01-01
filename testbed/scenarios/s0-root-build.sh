#!/bin/bash
# S0 (root build & installer profiles) — Arch Linux ARM root staging from a
# deterministic fixture or supplied base tarball, Tom packages from an M2e
# mirror/repo, M2b first-boot hardware queue, user/skel/config, enabled
# services, boot chain wiring, installer profiles, dry-run/idempotency/
# rollback and pacman seam. No network, no real pacman/gpg, no host mutation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
# shellcheck source=../lib/m3-fixture.sh
source "$PROJECT_ROOT/testbed/lib/m3-fixture.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SOURCE_DATE_EPOCH=1700000000

ROOT_UUID="11111111-1111-4111-8111-111111111111"
ESP_UUID="22222222-2222-4222-8222-222222222222"
LUKS_UUID="33333333-3333-4333-8333-333333333333"
HASH_FILE="$TMP/password.hash"
printf '%s\n' '$6$fixture$dummyhashvalue' >"$HASH_FILE"

BUILD="$PROJECT_ROOT/bin/tom-root-build"
PROFILE="$PROJECT_ROOT/bin/tom-installer-profile"
assert_file "$BUILD"
assert_file "$PROFILE"
assert_file "$PROJECT_ROOT/lib/tom/root_build.py"
assert_file "$PROJECT_ROOT/lib/tom/installer_profile.py"
[[ -x $BUILD && -x $PROFILE ]] || fail "root build/profile tools are not executable"
assert_file "$PROJECT_ROOT/install/profiles/recommended.json"
assert_file "$PROJECT_ROOT/install/profiles/custom.json"
assert_file "$PROJECT_ROOT/install/profiles/full.json"
pass "root build, installer profile tools and profile skeleton are present"

# --- installer profile skeleton ---------------------------------------------
shipped_modules=$(find "$PROJECT_ROOT/modules" -name module.json | wc -l | tr -d ' ')
out=$("$PROFILE" --check)
assert_contains "$out" "ok - 3 installer profiles, $shipped_modules modules" "profile check"
out=$("$PROFILE" --list)
assert_contains "$out" $'recommended\tRecommended\tnone' "profile list recommended"
assert_contains "$out" $'custom\tCustom\texplicit' "profile list custom"
assert_contains "$out" $'full\tFull\tall-offline' "profile list full"
out=$("$PROFILE" --show recommended)
assert_contains "$out" '"module_selection": "none"' "recommended selection"
assert_contains "$out" '"default": true' "recommended default"
out=$("$PROFILE" --resolve recommended)
assert_contains "$out" '"profile": "recommended"' "resolve recommended"
assert_contains "$out" '"modules": []' "recommended modules empty"
if out=$("$PROFILE" --resolve recommended --module demo 2>&1); then
  fail "recommended profile must not accept modules"
fi
assert_contains "$out" "selects no modules" "recommended rejects modules"
if out=$("$PROFILE" --resolve no-such-profile 2>&1); then
  fail "unknown profile must fail"
fi
assert_contains "$out" "unknown installer profile" "unknown profile error"
pass "Recommended/Custom/Full profile metadata validates and lists"

# Synthetic modules dir for resolution tests (no network).
mkdir -p "$TMP/modules/demo" "$TMP/modules/dep-helper" "$TMP/modules/hidden" "$TMP/modules/online"
cat >"$TMP/modules/demo/module.json" <<'JSON'
{"id":"demo","name":"Demo","description":"Demo module.","packages":["mesa","git"],"requires":["dep-helper"],"offline":true}
JSON
cat >"$TMP/modules/dep-helper/module.json" <<'JSON'
{"id":"dep-helper","name":"Dep Helper","description":"Dependency helper.","packages":["dep-pkg"],"provides":["helper.capability"],"offline":true}
JSON
cat >"$TMP/modules/hidden/module.json" <<'JSON'
{"id":"hidden","name":"Hidden","description":"Hidden core module.","packages":["core-pkg"],"hidden":true,"offline":true}
JSON
cat >"$TMP/modules/online/module.json" <<'JSON'
{"id":"online","name":"Online","description":"Online-only module.","packages":["online-pkg"],"offline":false}
JSON
out=$(TOM_MODULES_DIR="$TMP/modules" "$PROFILE" --check)
assert_contains "$out" "ok - 3 installer profiles, 4 modules" "profile check with modules"
out=$(TOM_MODULES_DIR="$TMP/modules" "$PROFILE" --resolve custom --module demo)
assert_contains "$out" '"modules": [' "custom modules list"
assert_contains "$out" '"dep-helper"' "custom requirement resolved"
assert_contains "$out" '"demo"' "custom selected module"
assert_contains "$out" '"module_packages": [' "custom packages list"
assert_contains "$out" '"dep-pkg"' "custom dependency package"
assert_contains "$out" '"mesa"' "custom module package"
if out=$(TOM_MODULES_DIR="$TMP/modules" "$PROFILE" --resolve custom --module hidden 2>&1); then
  fail "hidden module must not be selectable"
fi
assert_contains "$out" "hidden" "hidden module error"
if out=$(TOM_MODULES_DIR="$TMP/modules" "$PROFILE" --resolve custom --module online 2>&1); then
  fail "online-only module must be rejected for offline install"
fi
assert_contains "$out" "not available offline" "online module error"
if out=$(TOM_MODULES_DIR="$TMP/modules" "$PROFILE" --resolve custom --module missing 2>&1); then
  fail "unknown custom module must fail"
fi
assert_contains "$out" "unknown module" "unknown module error"
out=$(TOM_MODULES_DIR="$TMP/modules" "$PROFILE" --resolve full)
assert_contains "$out" '"demo"' "full includes demo"
assert_contains "$out" '"dep-helper"' "full includes dependency"
assert_not_contains "$out" '"hidden"' "full excludes hidden"
assert_not_contains "$out" '"online"' "full excludes online-only"
if out=$(TOM_MODULES_DIR="$TMP/modules" "$PROFILE" --resolve full --module demo 2>&1); then
  fail "full profile must not accept explicit modules"
fi
assert_contains "$out" "do not pass --module" "full rejects explicit module"
# Conflict and missing requirement detection.
mkdir -p "$TMP/conflict-modules/a" "$TMP/conflict-modules/b" "$TMP/conflict-modules/broken"
cat >"$TMP/conflict-modules/a/module.json" <<'JSON'
{"id":"a","name":"A","description":"A.","packages":[],"conflicts":["b"],"offline":true}
JSON
cat >"$TMP/conflict-modules/b/module.json" <<'JSON'
{"id":"b","name":"B","description":"B.","packages":[],"offline":true}
JSON
cat >"$TMP/conflict-modules/broken/module.json" <<'JSON'
{"id":"broken","name":"Broken","description":"Broken.","packages":[],"requires":["nope"],"offline":true}
JSON
if out=$(TOM_MODULES_DIR="$TMP/conflict-modules" "$PROFILE" --resolve custom --module a --module b 2>&1); then
  fail "conflicting modules must fail"
fi
assert_contains "$out" "conflicts" "module conflict error"
if out=$(TOM_MODULES_DIR="$TMP/conflict-modules" "$PROFILE" --resolve custom --module broken 2>&1); then
  fail "missing module requirement must fail"
fi
assert_contains "$out" "requires 'nope'" "missing requirement error"
pass "Custom/Full profiles resolve requirements, packages, offline and conflicts"

# --- fixture mirror from M2e builder ----------------------------------------
cat >"$TMP/spec.json" <<'JSON'
{
  "packages": [
    {
      "name": "tom",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom runtime",
      "depends": ["bash"],
      "provides": ["tom-runtime"],
      "files": {
        "usr/share/tom/VERSION": "0.1.0-dev\n",
        "usr/bin/tom": {"content": "#!/bin/sh\nexec /usr/share/tom/bin/tom \"$@\"\n", "mode": "0755"},
        "usr/share/tom/bin/tom": {"content": "#!/bin/sh\necho tom\n", "mode": "0755"}
      }
    },
    {
      "name": "tom-settings",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom Settings",
      "depends": ["tom", "quickshell", "jq"],
      "files": {
        "usr/share/applications/tom-settings.desktop": "[Desktop Entry]\nExec=/usr/bin/tom settings show\n"
      }
    },
    {
      "name": "tom-desktop",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom desktop",
      "depends": ["tom"],
      "files": {
        "etc/skel/.config/hypr/hyprland.lua": "-- hyprland defaults\n",
        "usr/share/tom/shell/shell.qml": "// shell\n"
      }
    },
    {
      "name": "tom-hw",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom hardware",
      "depends": ["tom"],
      "files": {
        "usr/share/tom/install/hardware/leaves.list": "vulkan.sh\n",
        "usr/lib/systemd/system/tom-provision-hardware.service": "[Unit]\nDescription=Tom provisioning\n"
      }
    },
    {
      "name": "tom-cursors",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom cursors",
      "depends": ["tom"],
      "files": {"usr/share/tom/cursors/src/default.svg": "<svg/>\n"}
    },
    {
      "name": "tom-keyring",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom keyring",
      "depends": ["tom"],
      "files": {"usr/share/pacman/keyrings/tom-trusted": "FINGERPRINT\n"}
    },
    {
      "name": "tom-boot",
      "version": "0.1.0dev",
      "rel": 1,
      "arch": "any",
      "description": "Tom boot",
      "depends": ["tom", "python"],
      "files": {"usr/share/tom/docs/architecture.md": "# doc\n"}
    },
    {
      "name": "bash",
      "version": "5.2",
      "rel": 1,
      "arch": "aarch64",
      "description": "Bash shell",
      "files": {"usr/bin/bash": {"content": "#!/bin/sh\n", "mode": "0755"}}
    }
  ]
}
JSON
"$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/spec.json" --output "$TMP/mirror" \
  --platform aarch64 >/dev/null
assert_file "$TMP/mirror/mirror.json"
assert_file "$TMP/mirror/aarch64/tom.db"
pass "fixture offline mirror built for root assembly"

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

build_fixture_root() {
  local root=$1
  shift
  "$BUILD" --root "$root" --fixture --mirror "$TMP/mirror" --platform aarch64 "$@"
}

# --- dry-run does not write --------------------------------------------------
dryroot="$TMP/dry-root"
out=$(build_fixture_root "$dryroot" --user alice --profile recommended --encrypt --dry-run)
assert_contains "$out" "dry-run: root $dryroot" "root dry-run header"
assert_contains "$out" "source: fixture base" "root dry-run source"
assert_contains "$out" "platform: aarch64 (aarch64)" "root dry-run platform"
assert_contains "$out" "packages: bash, tom, tom-boot, tom-cursors, tom-desktop, tom-hw, tom-keyring, tom-settings" "root dry-run packages"
assert_contains "$out" "profile: recommended (modules: none)" "root dry-run profile"
assert_contains "$out" "boot: systemd-boot, encrypted: yes" "root dry-run boot"
assert_contains "$out" "deferred hardware: 116 steps (desktop)" "root dry-run deferred"
[[ ! -e $dryroot ]] || fail "root build --dry-run must not create the target root"
pass "root build dry-run prints the plan and does not create the target"

# --- full fixture root build -------------------------------------------------
root="$TMP/root"
out=$(build_fixture_root "$root" --user alice --full-name "Alice Example" \
  --password-hash-file "$HASH_FILE" --timezone UTC --locale en_US.UTF-8 --keymap us \
  --profile recommended --encrypt --luks-uuid "$LUKS_UUID" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID")
assert_contains "$out" "built root $root" "root build summary"
assert_contains "$out" "platform aarch64 (aarch64)" "root build platform summary"
assert_contains "$out" "8 packages" "root build package count"
assert_contains "$out" "9 services" "root build service count"
assert_contains "$out" "116 deferred hardware steps" "root build deferred summary"
assert_contains "$out" "boot chain: systemd-boot" "root build boot summary"

# Installed package content + dependency closure.
assert_file "$root/usr/share/tom/VERSION"
assert_eq "$(cat "$root/usr/share/tom/VERSION")" "0.1.0-dev" "fixture installed version"
[[ -x $root/usr/bin/tom ]] || fail "installed /usr/bin/tom must be executable"
assert_contains "$(cat "$root/usr/bin/tom")" 'exec /usr/share/tom/bin/tom "$@"' "installed launcher"
assert_file "$root/usr/bin/bash"
assert_file "$root/usr/share/applications/tom-settings.desktop"
assert_file "$root/usr/share/tom/shell/shell.qml"
assert_file "$root/etc/skel/.config/hypr/hyprland.lua"
assert_file "$root/usr/share/pacman/keyrings/tom-trusted"
pass "root build extracts Tom packages and repository-resolved dependencies into the root"

# User, skel and config.
passwd_line=$(grep '^alice:' "$root/etc/passwd")
assert_contains "$passwd_line" "alice:x:1000:1000:Alice Example:/home/alice:/bin/bash" "created passwd entry"
group_line=$(grep '^wheel:' "$root/etc/group")
assert_contains "$group_line" "alice" "wheel group membership"
assert_contains "$(cat "$root/etc/group")" "alice:x:1000:" "primary user group"
shadow_line=$(grep '^alice:' "$root/etc/shadow")
assert_contains "$shadow_line" '$6$fixture$dummyhashvalue' "shadow crypt hash"
assert_eq "$(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$root/etc/shadow")" "0o600" "shadow mode"
assert_file "$root/home/alice/.config/hypr/hyprland.lua"
assert_file "$root/home/alice/.bashrc"
assert_contains "$(cat "$root/home/alice/.bashrc")" "default/bash/envs" "bash skel sources Tom envs"
assert_contains "$(cat "$root/etc/security/pam_env.conf")" \
  "PATH DEFAULT=@{HOME}/.local/state/tom/agent-accounts/bin:@{HOME}/.local/share/mise/shims:@{HOME}/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/bin" \
  "SSH PAM PATH default"
# A fresh install has no Welcome record: it opens at hello on first login.
[[ ! -e $root/home/alice/.local/state/tom/welcome.json ]] || fail "fresh install must not prewrite a Welcome record"
assert_contains "$(cat "$root/etc/hostname")" "tom" "hostname config"
assert_contains "$(cat "$root/etc/locale.conf")" "LANG=en_US.UTF-8" "locale config"
assert_eq "$(cat "$root/etc/vconsole.conf")" $'KEYMAP=us\nXKBLAYOUT=us' "console and desktop keyboard"
assert_eq "$(grep -v '^#' "$root/etc/security/faillock.conf")" $'deny = 10\nunlock_time = 120' "lockout after wrong passwords"
assert_eq "$(readlink "$root/etc/localtime")" "/usr/share/zoneinfo/UTC" "timezone symlink"
assert_file "$root/etc/tom/install-profile.json"
assert_contains "$(cat "$root/etc/tom/install-profile.json")" '"profile": "recommended"' "install profile recorded"
pass "user, skel copy, shadow hash, locale/timezone and installer profile are configured"

# Region Vietnam keeps the display language English and adds Telex next to the
# English (US) keyboard without activating it.
vnroot="$TMP/root-vn"
build_fixture_root "$vnroot" --user bob --language en --locale vi_VN.UTF-8 --timezone UTC \
  --profile recommended >/dev/null
assert_contains "$(cat "$vnroot/etc/locale.conf")" "LANG=en_US.UTF-8" "region Vietnam keeps the English locale"
assert_contains "$(cat "$vnroot/etc/locale.conf")" "LC_TIME=en_US.UTF-8" "and English date formats"
assert_not_contains "$(cat "$vnroot/etc/locale.conf")" "vi_VN" "region Vietnam is not a system locale"
assert_contains "$(cat "$vnroot/etc/skel/.config/tom/language.conf")" "region = vi_VN.UTF-8" "region is recorded for the user"
assert_contains "$(cat "$vnroot/etc/skel/.config/fcitx5/profile")" "Name=unikey" "Telex is seeded for region Vietnam"
assert_contains "$(cat "$vnroot/etc/skel/.config/fcitx5/profile")" "DefaultIM=keyboard-us" "the English (US) keyboard stays active"
assert_eq "$(readlink "$vnroot/etc/localtime")" "/usr/share/zoneinfo/UTC" "timezone stays unchanged when explicitly chosen"
pass "region Vietnam seeds Telex without changing the language or active keyboard"

# The desktop's layout follows the console keymap, unless one is given.
PYTHONDONTWRITEBYTECODE=1 python3 - "$PROJECT_ROOT/lib/tom" "$TMP/keyboard" <<'PY'
import argparse, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import root_build
root = Path(sys.argv[2])
table = root / root_build.KBD_MODEL_MAP_REL
table.parent.mkdir(parents=True)
# Lines from systemd's table.
table.write_text("""# console\txlayout\txmodel\txvariant\txoptions
de\t\t\tde\tpc105\t\t-\t\tterminate:ctrl_alt_bksp
de-latin1-nodeadkeys\tde\tpc105\t\tnodeadkeys\tterminate:ctrl_alt_bksp
ru\t\t\tru,us\tpc105\t\t-\t\tterminate:ctrl_alt_bksp,grp:shifts_toggle,grp_led:scroll
bg_pho-utf8\t\tbg,us\tpc105\t\t,phonetic\tterminate:ctrl_alt_bksp
broken\t\t\t$(id)\tpc105\t\t-\t\t-
""")
def written(keymap, layout="", variant=""):
    root_build.check_xkb(layout, variant)
    root_build.configure_keyboard(root, argparse.Namespace(keymap=keymap, xkb_layout=layout, xkb_variant=variant), 0)
    return (root / "etc/vconsole.conf").read_text().split()
assert written("de") == ["KEYMAP=de", "XKBLAYOUT=de"]
assert written("de-latin1-nodeadkeys") == ["KEYMAP=de-latin1-nodeadkeys", "XKBLAYOUT=de", "XKBVARIANT=nodeadkeys"]
assert written("ru") == ["KEYMAP=ru", "XKBLAYOUT=ru,us"]
assert written("bg_pho-utf8") == ["KEYMAP=bg_pho-utf8", "XKBLAYOUT=bg,us", "XKBVARIANT=,phonetic"]
assert written("us", "vn") == ["KEYMAP=us", "XKBLAYOUT=vn"]
assert written("de", "us,de", ",neo") == ["KEYMAP=de", "XKBLAYOUT=us,de", "XKBVARIANT=,neo"]
assert written("unknown") == ["KEYMAP=unknown"] and written("broken") == ["KEYMAP=broken"]
for layout, variant in (("", "neo"), ("de", "a,b"), ("de;x", ""), ("a,b,c,d,e", ""), ("de", "x\ny"), ("de\n", "")):
    try:
        root_build.check_xkb(layout, variant)
    except root_build.RootBuildError:
        continue
    raise SystemExit(f"accepted: {layout!r} {variant!r}")
PY
pass "the desktop's keyboard layout follows the keymap or is given"

# The firewall, on ufw's own files.
PYTHONDONTWRITEBYTECODE=1 python3 - "$PROJECT_ROOT/lib/tom" "$TMP/firewall" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import root_build
root = Path(sys.argv[2])
root.mkdir()
root_build.configure_firewall(root, 0)
assert not list(root.iterdir()), "nothing without ufw"
(root / "etc/ufw").mkdir(parents=True)
(root / "etc/default").mkdir()
(root / "etc/ufw/ufw.conf").write_text("# comment\nENABLED=no\nLOGLEVEL=low\n")
(root / "etc/default/ufw").write_text('IPV6=yes\nDEFAULT_INPUT_POLICY="ACCEPT"\nMANAGE_BUILTINS=no\n')
(root / "etc/ufw/before.rules").write_text("*filter\n:ufw-before-input - [0:0]\n\n# don't delete the 'COMMIT' line\nCOMMIT\n")
for _ in range(2):
    root_build.configure_firewall(root, 0)
    assert (root / "etc/ufw/ufw.conf").read_text() == "# comment\nENABLED=yes\nLOGLEVEL=low\n"
    defaults = (root / "etc/default/ufw").read_text().split()
    assert defaults == ["IPV6=yes", 'DEFAULT_INPUT_POLICY="DROP"', "MANAGE_BUILTINS=no",
                        'DEFAULT_OUTPUT_POLICY="ACCEPT"', 'DEFAULT_FORWARD_POLICY="DROP"'], defaults
    rules = (root / "etc/ufw/before.rules").read_text().splitlines()
    assert rules[-2:] == ["# don't delete the 'COMMIT' line", "COMMIT"]
    assert sum("virbr0" in line for line in rules) == 3 and rules[0] == "*filter"
PY
pass "the firewall lets nothing in"

# Apps' passwords open with the login.
PYTHONDONTWRITEBYTECODE=1 python3 - "$PROJECT_ROOT/lib/tom" "$TMP/keyring" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import root_build
root = Path(sys.argv[2])
(root / "etc/pam.d").mkdir(parents=True)
greetd = root / "etc/pam.d/greetd"
greetd.write_text("auth include system-local-login\nsession include system-local-login\n")
root_build.configure_keyring(root, 0)
assert "keyring" not in greetd.read_text(), "nothing without the module"
module = root / root_build.KEYRING_MODULE_REL
module.parent.mkdir(parents=True)
module.write_text("")
for _ in range(2):
    root_build.configure_keyring(root, 0)
    assert [line.split()[0] for line in greetd.read_text().splitlines()] == ["auth", "session", "-auth", "-session"]
assert not (root / "etc/pam.d/passwd").exists(), "files of missing packages are not made"
PY
pass "the login opens the password store"

# UWSM, wayland-session and greetd/PAM session files are copied from the source.
PYTHONDONTWRITEBYTECODE=1 python3 - "$PROJECT_ROOT" "$root" <<'SESSION_PY'
import json, sys
from pathlib import Path
project, root = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(project / "lib/tom"))
import root_build

data = json.loads((project / "testbed/fixtures/session/defaults.json").read_text())
expected = [(item["source"], item["destination"], int(item["mode"], 8)) for item in data["session_files"]]
assert list(root_build.SESSION_DEFAULT_FILES) == expected, root_build.SESSION_DEFAULT_FILES
for source, dest, mode in root_build.SESSION_DEFAULT_FILES:
    target = root / dest
    assert target.is_file(), f"missing installed session file {dest}"
    assert target.read_bytes() == (project / source).read_bytes(), f"{dest} differs from {source}"
    assert target.stat().st_mode & 0o777 == mode, f"{dest} mode"
assert set(root_build.SESSION_DEFAULT_SOURCES) <= set(root_build.POWER_DEFAULT_SOURCES)

config = (root / "etc/greetd/config.toml").read_text()
for section in ("terminal", "general", "default_session"):
    for line in data["greetd"][section]:
        assert line in config, f"greetd config missing {line!r}"
auto = root_build.GREETD_AUTOLOGIN.format(user="tom")
for line in data["greetd"]["autologin"]:
    line = line.format(user="tom")
    assert line in auto, f"greetd autologin missing {line!r}"
for rel, needles in data["pam"].items():
    body = (root / rel).read_text()
    for needle in needles:
        assert needle in body, f"{rel} missing {needle!r}"
desktop = (root / "usr/share/wayland-sessions/tom.desktop").read_text()
assert f'Exec={data["wayland_session"]["exec"]}' in desktop
assert f'TryExec={data["wayland_session"]["try_exec"]}' in desktop
print("ok - uwsm env, wayland session, greetd service and PAM files match the session fixture")
SESSION_PY
pass "root build installs UWSM, wayland-session, greetd and PAM session defaults"

# New users get zsh where it is installed; the fixture above has none.
PYTHONDONTWRITEBYTECODE=1 python3 - "$PROJECT_ROOT/lib/tom" "$TMP/shells" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import root_build
root = Path(sys.argv[2])
(root / "etc").mkdir(parents=True)
(root / "usr/bin").mkdir(parents=True)
(root / "etc/shells").write_text("/bin/bash\n")
assert root_build.login_shell(root, 0, "/usr/bin/zsh") == "/bin/bash"
(root / "usr/bin/zsh").write_text("")
for _ in range(2):
    assert root_build.login_shell(root, 0, "/usr/bin/zsh") == "/usr/bin/zsh"
assert (root / "etc/shells").read_text().split() == ["/bin/bash", "/usr/bin/zsh"]
(root / "usr/bin/fish").write_text("")
assert root_build.login_shell(root, 0, "/usr/bin/fish") == "/usr/bin/fish"
assert (root / "etc/shells").read_text().split()[-1] == "/usr/bin/fish"
PY
pass "new users get zsh, or the shell that was chosen"

# M2b hardware manifest + first-boot queue + service arming.
assert_file "$root/var/lib/tom/image/target"
assert_eq "$(cat "$root/var/lib/tom/image/target")" $'format=1\nplatform=aarch64\nprofile=desktop' "image target manifest"
queue="$root/var/lib/tom/image/deferred-steps"
assert_file "$queue"
expected_leaves=$(sed -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' "$PROJECT_ROOT/install/hardware/leaves.list" | sed 's|^|install/hardware/|')
assert_eq "$(cat "$queue")" "$expected_leaves" "deferred hardware queue order"
assert_file "$root/etc/systemd/system/tom-provision-hardware.service"
assert_contains "$(cat "$root/etc/systemd/system/tom-provision-hardware.service")" \
  "ExecStart=/usr/bin/tom provision hardware" "provisioning service unit"
assert_eq "$(readlink "$root/etc/systemd/system/multi-user.target.wants/tom-provision-hardware.service")" \
  "/etc/systemd/system/tom-provision-hardware.service" "provisioning unit enabled"
for unit_target in \
  "multi-user.target.wants/NetworkManager.service:/usr/lib/systemd/system/NetworkManager.service" \
  "multi-user.target.wants/greetd.service:/usr/lib/systemd/system/greetd.service" \
  "multi-user.target.wants/systemd-timesyncd.service:/usr/lib/systemd/system/systemd-timesyncd.service" \
  "multi-user.target.wants/power-profiles-daemon.service:/usr/lib/systemd/system/power-profiles-daemon.service" \
  "timers.target.wants/fstrim.timer:/usr/lib/systemd/system/fstrim.timer" \
  "timers.target.wants/snapper-timeline.timer:/usr/lib/systemd/system/snapper-timeline.timer" \
  "timers.target.wants/snapper-cleanup.timer:/usr/lib/systemd/system/snapper-cleanup.timer"; do
  link=${unit_target%%:*}
  target=${unit_target#*:}
  assert_eq "$(readlink "$root/etc/systemd/system/$link")" "$target" "enabled unit $link"
done
pass "M2b image manifest, deferred hardware queue, provisioning unit and enabled services are wired"

# Boot chain from the root build.
assert_file "$root/etc/fstab"
assert_file "$root/etc/crypttab"
assert_file "$root/etc/kernel/cmdline"
assert_file "$root/etc/kernel/uki.conf"
assert_file "$root/etc/mkinitcpio.conf.d/tom.conf"
assert_file "$root/etc/mkinitcpio.d/linux-tom.preset"
assert_file "$root/boot/loader/loader.conf"
assert_file "$root/boot/loader/entries/tom-linux-tom-6.12-tom.conf"
cmdline=$(cat "$root/etc/kernel/cmdline")
assert_contains "$cmdline" "rd.luks.name=$LUKS_UUID=cryptroot" "root build luks cmdline"
assert_contains "$cmdline" "root=UUID=$ROOT_UUID rootflags=subvol=@,x-systemd.device-timeout=0 rw" "root build root cmdline"
assert_contains "$(cat "$root/etc/crypttab.initramfs")" "cryptroot UUID=$LUKS_UUID none luks,discard" "root build initramfs crypttab"
assert_not_contains "$(cat "$root/etc/crypttab")" "cryptroot UUID=" "root build crypttab has no active root mapping"
assert_contains "$(cat "$root/etc/fstab")" "UUID=$ROOT_UUID / btrfs subvol=@,compress=zstd:3,noatime 0 0" "root build fstab"
assert_contains "$(cat "$root/etc/mkinitcpio.conf.d/tom.conf")" "sd-encrypt" "root build initramfs hooks"
assert_contains "$(cat "$root/etc/mkinitcpio.conf.d/tom.conf")" 'COMPRESSION="gzip"' "root build compressed initramfs"
pass "root build wires UKI/systemd-boot, LUKS2+Btrfs fstab/crypttab and hardware-capable cmdline"

# Manifest is deterministic and contains no password hash or secrets.
manifest=$(cat "$root/etc/tom/image-build.json")
assert_contains "$manifest" '"platform": "aarch64"' "manifest platform"
assert_contains "$manifest" '"arch": "aarch64"' "manifest arch"
assert_contains "$manifest" '"deferred_steps": 116' "manifest deferred count"
assert_contains "$manifest" '"encrypted": true' "manifest encrypted"
assert_contains "$manifest" '"ownership": "skipped-unprivileged"' "manifest ownership seam"
assert_not_contains "$manifest" 'dummyhashvalue' "manifest must not contain password hash"
assert_not_contains "$manifest" "$HASH_FILE" "manifest must not reference secret file"
python3 - "$root/etc/tom/image-build.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["format"] == 1
assert data["platform"] == "aarch64" and data["arch"] == "aarch64"
assert [p["name"] for p in data["packages"]] == [
    "bash", "tom", "tom-boot", "tom-cursors", "tom-desktop", "tom-hw", "tom-keyring", "tom-settings"
]
assert len(data["services"]) == 9
assert data["installer_profile"]["profile"] == "recommended"
assert data["boot_backend"] == "systemd-boot"
print("ok - root image manifest JSON validates")
PY
pass "root image manifest records metadata without secrets"

# --- idempotency and determinism --------------------------------------------
before=$(tree_hash "$root")
out=$(build_fixture_root "$root" --user alice --full-name "Alice Example" \
  --password-hash-file "$HASH_FILE" --timezone UTC --locale en_US.UTF-8 --keymap us \
  --profile recommended --encrypt --luks-uuid "$LUKS_UUID" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID")
assert_eq "$(tree_hash "$root")" "$before" "rebuild of existing managed root is idempotent"
[[ -z $(find "$TMP" -maxdepth 1 -name '.root.staging-*' -print -quit) ]] || fail "staging directory left behind"
# Deterministic fresh build to another path with the same epoch.
root2="$TMP/root-deterministic"
build_fixture_root "$root2" --user alice --full-name "Alice Example" \
  --password-hash-file "$HASH_FILE" --timezone UTC --locale en_US.UTF-8 --keymap us \
  --profile recommended --encrypt --luks-uuid "$LUKS_UUID" \
  --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" >/dev/null
assert_eq "$(tree_hash "$root2")" "$before" "fixture root build is deterministic for a fixed epoch"
pass "rebuilding is idempotent and fixture builds are deterministic"

# --- custom/full profile integration ----------------------------------------
custom="$TMP/root-custom"
out=$(env TOM_MODULES_DIR="$TMP/modules" "$BUILD" --root "$custom" --fixture \
  --mirror "$TMP/mirror" --platform aarch64 --user bob --profile custom --module demo)
assert_contains "$out" "profile custom (modules: demo, dep-helper)" "custom root build output"
profile_json=$(cat "$custom/etc/tom/install-profile.json")
assert_contains "$profile_json" '"profile": "custom"' "custom profile recorded"
assert_contains "$profile_json" '"modules": [' "custom modules recorded"
assert_contains "$profile_json" '"dep-helper"' "custom dependency recorded"
assert_contains "$profile_json" '"demo"' "custom module recorded"
assert_contains "$profile_json" '"dep-pkg"' "custom module package recorded"
full="$TMP/root-full"
out=$(env TOM_MODULES_DIR="$TMP/modules" "$BUILD" --root "$full" --fixture \
  --mirror "$TMP/mirror" --platform aarch64 --user carol --profile full)
assert_contains "$out" "profile full (modules: demo, dep-helper)" "full root build output"
assert_contains "$(cat "$full/etc/tom/install-profile.json")" '"profile": "full"' "full profile recorded"
pass "root build embeds resolved Custom and Full installer profile selections"

# --- cloud profile image manifest consumed by M2b provisioning --------------
cloud="$TMP/root-cloud"
build_fixture_root "$cloud" --user dave --image-profile cloud --boot limine >/dev/null
assert_eq "$(cat "$cloud/var/lib/tom/image/target")" $'format=1\nplatform=aarch64\nprofile=cloud' "cloud target manifest"
assert_eq "$(sed '/^$/d' "$cloud/var/lib/tom/image/deferred-steps")" "" "cloud queue is empty"
[[ -L $cloud/etc/systemd/system/multi-user.target.wants/tom-provision-hardware.service ]] ||
  fail "cloud root build must arm the provisioning service"
assert_file "$cloud/etc/default/limine"
assert_file "$cloud/boot/limine.conf"
[[ ! -e $cloud/boot/loader/loader.conf ]] || fail "limine root build must not emit systemd-boot loader"
out=$(env -i PATH="$PROJECT_ROOT/bin:/usr/bin:/bin" HOME="$TMP/home" LC_ALL=C \
  TOM_ROOT="$cloud" TOM_TARGET_ROOT="$cloud" TOM_IMAGE_ROOT="$cloud" \
  TOM_PROC_ROOT="$cloud/proc" TOM_SYS_ROOT="$cloud/sys" TOM_PKG_BACKEND=mock TOM_BOOT_BACKEND=none \
  "$PROJECT_ROOT/bin/tom-provision-hardware")
assert_contains "$out" "First boot of an image built for aarch64, on" "cloud first boot recognized"
assert_contains "$out" "Deferred hardware setup is complete" "cloud first boot completes"
assert_file "$cloud/var/lib/tom/image/target.booted"
[[ ! -e $cloud/var/lib/tom/image/target ]] || fail "cloud first boot must retire the manifest"
[[ ! -L $cloud/etc/systemd/system/multi-user.target.wants/tom-provision-hardware.service ]] ||
  fail "cloud first boot must disarm the provisioning service"
pass "cloud root image first-boot manifest is consumable by M2b tom-provision-hardware offline"

# --- base tarball extraction, rollback and safety ---------------------------
python3 - "$TMP" <<'PY'
import io, sys, tarfile
from pathlib import Path
base = Path(sys.argv[1])

def write_tar(name, entries):
    with tarfile.open(base / name, "w:gz") as tar:
        for path, kind, value, mode in entries:
            info = tarfile.TarInfo(path + "/" if kind == "dir" else path)
            info.mode = mode
            if kind == "dir":
                info.type = tarfile.DIRTYPE
                tar.addfile(info)
            elif kind == "file":
                data = value.encode() if isinstance(value, str) else value
                info.size = len(data)
                info.type = tarfile.REGTYPE
                tar.addfile(info, io.BytesIO(data))
            elif kind == "sym":
                info.type = tarfile.SYMTYPE
                info.linkname = value
                tar.addfile(info)
            elif kind == "lnk":
                info.type = tarfile.LNKTYPE
                info.linkname = value
                tar.addfile(info)

common = [
    ("etc/os-release", "file", 'NAME="Custom ARM Base"\nID=arch\n', 0o644),
    ("etc/passwd", "file", "root:x:0:0:root:/root:/bin/bash\n", 0o644),
    ("etc/group", "file", "root:x:0:\nwheel:x:998:\n", 0o644),
    ("etc/shadow", "file", "root:!:19000:0:99999:7:::\n", 0o600),
    ("etc/skel/.custom", "file", "custom skel\n", 0o644),
    ("usr/share/zoneinfo/UTC", "file", "UTC\n", 0o644),
    ("usr/lib/modules/6.12-tom/pkgbase", "file", "linux-tom\n", 0o644),
    ("usr/lib/modules/6.12-tom/vmlinuz", "file", "kernel\n", 0o644),
    ("boot/vmlinuz-linux-tom", "file", "kernel\n", 0o644),
    ("boot/initramfs-linux-tom.img", "file", "initramfs\n", 0o644),
    ("boot/initramfs-linux-aarch64.img", "file", b"070701" + b"raw-cpio-" * 32, 0o644),
    ("boot/Image.gz", "file", "gzipped-kernel\n", 0o644),
    ("usr/share/hypr/wall0.png", "file", "sample-wall\n", 0o644),
    ("usr/bin", "dir", None, 0o755),
    ("usr/bin/base-marker", "file", "base marker\n", 0o644),
    ("etc/resolv.conf", "sym", "/run/systemd/resolve/resolv.conf", 0o777),
    ("usr/bin/base-link", "lnk", "usr/bin/base-marker", 0o644),
]
write_tar("good-base.tar.gz", common)
# Missing kernel: build fails after staging/extraction, exercising rollback.
write_tar("no-kernel-base.tar.gz", [e for e in common if "modules/" not in e[0] and "boot/" not in e[0]])
# Traversal and absolute symlink archives must be rejected before any write.
write_tar("unsafe-path.tar.gz", [("../escape.txt", "file", "bad\n", 0o644)])
write_tar("unsafe-link.tar.gz", [("etc/evil", "sym", "/../escape", 0o777)])
PY
baseroot="$TMP/root-base"
out=$("$BUILD" --root "$baseroot" --base-tar "$TMP/good-base.tar.gz" \
  --packages-mode fixture --mirror "$TMP/mirror" --platform aarch64 \
  --user erin --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID")
assert_contains "$out" "built root $baseroot" "base tar build summary"
assert_contains "$(cat "$baseroot/etc/os-release")" 'NAME="Custom ARM Base"' "base tar os-release preserved"
assert_file "$baseroot/usr/bin/base-marker"
assert_file "$baseroot/usr/bin/base-link"
assert_eq "$(cat "$baseroot/usr/bin/base-link")" "base marker" "base tar hardlink content"
assert_file "$baseroot/usr/share/tom/VERSION"
assert_file "$baseroot/usr/bin/tom"
assert_file "$baseroot/home/erin/.custom"
assert_file "$baseroot/home/erin/.config/hypr/hyprland.lua"
[[ ! -e $baseroot/home/erin/.local/state/tom/welcome.json ]] || fail "base tarball root must not prewrite a Welcome record"
assert_file "$baseroot/etc/kernel/cmdline"
assert_eq "$(readlink "$baseroot/etc/resolv.conf")" "/run/systemd/resolve/resolv.conf" "safe absolute base symlink"
[[ ! -e $baseroot/boot/Image.gz && ! -e $baseroot/usr/share/hypr/wall0.png ]] ||
  fail "unused Image.gz and Hyprland sample wallpapers must be pruned"
assert_eq "$(cat "$baseroot/boot/initramfs-linux-tom.img")" "initramfs" "non-cpio fixture initramfs kept"
python3 - "$baseroot/boot/initramfs-linux-aarch64.img" <<'PY'
import gzip, sys
data = open(sys.argv[1], "rb").read()
assert data[:2] == b"\x1f\x8b"
assert gzip.decompress(data) == b"070701" + b"raw-cpio-" * 32
PY
pass "base tarball root assembles with packages, skel, boot chain and compressed initramfs"

# Failed rebuild of a managed root leaves it untouched (rollback).
before=$(tree_hash "$baseroot")
if out=$("$BUILD" --root "$baseroot" --base-tar "$TMP/no-kernel-base.tar.gz" \
  --packages-mode fixture --mirror "$TMP/mirror" --platform aarch64 \
  --user erin --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" 2>&1); then
  fail "base tar without a kernel must fail the boot-chain step"
fi
assert_contains "$out" "no installed kernel found" "missing kernel failure reported"
assert_eq "$(tree_hash "$baseroot")" "$before" "failed rebuild preserves existing root"
[[ -z $(find "$TMP" -maxdepth 1 -name '.root-base.staging-*' -print -quit) ]] || fail "failed rebuild left staging dir"
pass "failed root build rolls back and leaves the existing root untouched"

if out=$("$BUILD" --root "$TMP/escape-root" --base-tar "$TMP/unsafe-path.tar.gz" \
  --packages-mode fixture --mirror "$TMP/mirror" --platform aarch64 \
  --user erin --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" 2>&1); then
  fail "unsafe base tar path must be rejected"
fi
assert_contains "$out" "unsafe" "unsafe path error"
[[ ! -e $TMP/escape.txt && ! -e $TMP/escape-root ]] || fail "unsafe tar must not extract anything"
if out=$("$BUILD" --root "$TMP/link-root" --base-tar "$TMP/unsafe-link.tar.gz" \
  --packages-mode fixture --mirror "$TMP/mirror" --platform aarch64 \
  --user erin --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" 2>&1); then
  fail "escaping absolute symlink in base tar must be rejected"
fi
assert_contains "$out" "unsafe symlink target" "escaping absolute symlink error"
[[ ! -e $TMP/link-root ]] || fail "unsafe symlink tar must not create a root"
pass "base tarball path traversal and escaping symlinks are rejected (safe root-absolute symlinks allowed)"

# --- pacman seam (stubbed tool, no real pacman) -----------------------------
# A small mirror is refused as a whole before the tool is even looked for.
if out=$("$BUILD" --root "$TMP/small-root" --base-tar "$TMP/good-base.tar.gz" --packages-mode pacman \
  --mirror "$TMP/mirror" --platform aarch64 --user frank --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" \
  --dry-run 2>&1); then
  fail "a mirror without the default packages must be refused"
fi
assert_contains "$out" "required package(s) missing from repository: base, " "missing default packages"
assert_contains "$out" " bluez, bluez-utils, " "every missing default package is named"
assert_not_contains "$out" "linux-tom" "the base image's kernel replaces linux-tom"
cp "$TMP/spec.json" "$TMP/spec-full.json"
tom_fixture_add_defaults "$TMP/spec-full.json" aarch64
tom_fixture_mirror "$TMP/spec-full.json" "$TMP/mirror-full" --platform aarch64 >/dev/null
STUB="$TMP/pacman"
LOG="$TMP/pacman.log"
cat >"$STUB" <<SH
#!/bin/bash
printf '%s\n' "\$*" >>"$LOG"
if [[ -e "$TMP/pacman-fail" ]]; then
  echo "stub pacman failed" >&2
  exit 1
fi
root=""
prev=""
for arg in "\$@"; do
  if [[ \$prev == "--root" ]]; then root=\$arg; fi
  prev=\$arg
done
if [[ -n \$root ]]; then
  mkdir -p "\$root/var/lib/pacman/local/tom"
  printf copy >"\$root/var/cache/pacman/pkg/tom.pkg.tar.xz"
  printf 'installed by stub\n' >"\$root/var/lib/pacman/local/tom/desc"
fi
exit 0
SH
chmod +x "$STUB"
KEY_STUB="$TMP/pacman-key"
cat >"$KEY_STUB" <<SH
#!/bin/bash
printf 'pacman-key %s\n' "\$*" >>"$LOG"
gpgdir=""
prev=""
for arg in "\$@"; do
  if [[ \$prev == "--gpgdir" ]]; then gpgdir=\$arg; fi
  prev=\$arg
done
if [[ -e "$TMP/key-fail" && " \$* " == *" \$(cat "$TMP/key-fail") "* ]]; then
  echo "stub pacman-key failed" >&2
  exit 1
fi
[[ " \$* " != *" --init "* ]] || printf 'key\n' >"\$gpgdir/pubring.gpg"
SH
chmod +x "$KEY_STUB"
export TOM_ROOT_PACMAN_KEY="$KEY_STUB"
: >"$LOG"
pacroot="$TMP/root-pacman"
out=$(TOM_ROOT_PACMAN="$STUB" "$BUILD" --root "$pacroot" --base-tar "$TMP/good-base.tar.gz" \
  --packages-mode pacman --mirror "$TMP/mirror-full" --platform aarch64 \
  --user frank --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID")
full_count=$(python3 -c 'import json, sys; print(len(json.load(open(sys.argv[1]))["packages"]))' "$TMP/spec-full.json")
assert_contains "$out" "$full_count packages" "pacman root build installs the whole default set"
log=$(cat "$LOG")
assert_contains "$log" "--root " "pacman seam root arg"
# The target keyring is initialized, populated from the builder's own copy and
# checked before pacman runs, and pacman is pointed at it.
fingerprint=$(cut -d: -f1 "$PROJECT_ROOT/packages/tom-keyring/tom-trusted")
assert_eq "$(sed -E 's|^pacman-key --config [^ ]*/etc/pacman.d/tom-offline.conf --gpgdir [^ ]*/etc/pacman.d/gnupg |key: |; s|^--root .*--gpgdir [^ ]*\.staging-[^ ]*/etc/pacman.d/gnupg --hookdir [^ ]*\.staging-[^ ]*/etc/pacman.d/hooks .*|pacman|' "$LOG")" \
  "key: --init
key: --populate-from $PROJECT_ROOT/packages/tom-keyring --populate tom
key: --list-keys $fingerprint
pacman
pacman" "target keyring bootstrap order"
assert_file "$pacroot/etc/pacman.d/gnupg/pubring.gpg"
assert_eq "$(python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o7777))' "$pacroot")" "0o755" "/ is open to services with their own user"
assert_contains "$(cat "$pacroot/etc/pacman.d/tom-offline.conf")" "SigLevel = Required DatabaseOptional" "unsigned mirror SigLevel"
assert_contains "$(cat "$pacroot/etc/tom/image-build.json")" '"placeholder_keyring": false' "release keyring not flagged as placeholder"
assert_contains "$log" "--config " "pacman seam config arg"
# Without the upgrade, openssl 3 in the base image conflicts with the mirror's
# openssl-3, which the new openssl depends on.
assert_contains "$log" "--noconfirm --needed -Syu " "base packages are upgraded with the install"
# Named packages count as chosen: what only came for others is marked afterwards.
marked=$(grep -E -- ' -D --asdeps ' "$LOG" | sed 's/.* --asdeps //; s/$/ /')
assert_contains " $marked" " bash " "a dependency is marked as one"
assert_not_contains " $marked" " tom-desktop " "a default package is not"
[[ -z $(find "$pacroot/var/cache/pacman/pkg" -mindepth 1) ]] || fail "package copies must not stay in the root"
assert_contains "$log" "tom-desktop" "pacman seam package list"
assert_contains "$log" "tom-settings" "pacman seam package list"
assert_contains "$log" "bash" "pacman seam dependency"
assert_file "$pacroot/etc/pacman.d/tom-offline.conf"
assert_contains "$(cat "$pacroot/etc/pacman.d/tom-offline.conf")" "Server = file://" "pacman offline repo config"
assert_file "$pacroot/var/lib/pacman/local/tom/desc"
# Dry-run with pacman mode must not invoke the seam.
: >"$LOG"
out=$(TOM_ROOT_PACMAN="$STUB" "$BUILD" --root "$TMP/pacman-dry" --fixture \
  --packages-mode pacman --mirror "$TMP/mirror-full" --platform aarch64 --user frank --dry-run)
assert_contains "$out" "package mode: pacman" "pacman dry-run mode"
[[ ! -s $LOG ]] || fail "pacman dry-run must not invoke pacman"
[[ ! -e $TMP/pacman-dry ]] || fail "pacman dry-run must not write root"
# Failing pacman rolls back existing managed root.
before=$(tree_hash "$pacroot")
touch "$TMP/pacman-fail"
if out=$(TOM_ROOT_PACMAN="$STUB" "$BUILD" --root "$pacroot" --base-tar "$TMP/good-base.tar.gz" \
  --packages-mode pacman --mirror "$TMP/mirror-full" --platform aarch64 \
  --user frank --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" 2>&1); then
  rm -f "$TMP/pacman-fail"
  fail "failing pacman seam must fail root build"
fi
rm -f "$TMP/pacman-fail"
assert_contains "$out" "pacman failed to install packages" "pacman failure message"
assert_eq "$(tree_hash "$pacroot")" "$before" "failed pacman build preserves existing root"
for step in --init tom "$fingerprint"; do
  printf '%s\n' "$step" >"$TMP/key-fail"
  : >"$LOG"
  if out=$(TOM_ROOT_PACMAN="$STUB" "$BUILD" --root "$pacroot" --base-tar "$TMP/good-base.tar.gz" \
    --packages-mode pacman --mirror "$TMP/mirror-full" --platform aarch64 \
    --user frank --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" 2>&1); then
    fail "keyring failure at '$step' must fail the root build"
  fi
  assert_contains "$out" "stub pacman-key failed" "keyring failure at $step"
  assert_not_contains "$(cat "$LOG")" "--noconfirm" "pacman must not run after a keyring failure"
done
rm -f "$TMP/key-fail"
assert_eq "$(tree_hash "$pacroot")" "$before" "keyring failure preserves existing root"
mkdir -p "$TMP/placeholder-keyring"
python3 - "$TMP/placeholder-keyring/tom.gpg" <<'PYKEY'
import sys
uid = b"Tom Development <replace-before-release@example.invalid>"
open(sys.argv[1], "wb").write(bytes([0xC0 | 13, len(uid)]) + uid)
PYKEY
cp "$PROJECT_ROOT/packages/tom-keyring/tom-trusted" "$TMP/placeholder-keyring/"
if out=$(build_fixture_root "$TMP/release-root" --user alice --keyring-dir "$TMP/placeholder-keyring" --require-release-keyring 2>&1); then
  fail "placeholder keyring must be refused for a release root"
fi
assert_contains "$out" "replace-before-release@example.invalid" "placeholder keyring refusal"
# A keyring carrying an ephemeral test key (M6C prep UID on a reserved test
# domain) must also be flagged as a placeholder and refused for a release root.
mkdir -p "$TMP/test-keyring" "$TMP/test-key-root"
python3 - "$TMP/test-keyring/tom.gpg" <<'PYKEY'
import sys
uid = b"Tom M6C Prep <m6c-prep@example.invalid>"
open(sys.argv[1], "wb").write(bytes([0xC0 | 13, len(uid)]) + uid)
PYKEY
cp "$PROJECT_ROOT/packages/tom-keyring/tom-trusted" "$TMP/test-keyring/"
if out=$(build_fixture_root "$TMP/test-key-root" --user alice \
  --keyring-dir "$TMP/test-keyring" --require-release-keyring 2>&1); then
  fail "test-key keyring must be refused for a release root"
fi
assert_contains "$out" "m6c-prep@example.invalid" "test-key keyring refusal names the test UID"
assert_contains "$out" "holds the placeholder key" "test-key keyring refusal"
assert_eq "$(find "$TMP/test-key-root" -mindepth 1 | wc -l | tr -d ' ')" "0" "test-key refusal creates no root"
rm -rf "$TMP/test-key-root"
mkdir -p "$TMP/release-keyring"
cp "$PROJECT_ROOT/packages/tom-keyring/tom-trusted" "$TMP/release-keyring/"
printf '\315\013Tom Release' >"$TMP/release-keyring/tom.gpg"
if out=$(TOM_ROOT_PACMAN="$STUB" "$BUILD" --root "$TMP/release-root" --base-tar "$TMP/good-base.tar.gz" \
  --packages-mode pacman --mirror "$TMP/mirror-full" --platform aarch64 --user frank --root-uuid "$ROOT_UUID" \
  --esp-uuid "$ESP_UUID" --keyring-dir "$TMP/release-keyring" --require-release-keyring --dry-run 2>&1); then
  fail "release root must refuse an unsigned mirror"
fi
assert_contains "$out" "needs a mirror with a signed database" "unsigned mirror refusal"
if out=$(build_fixture_root "$TMP/release-root" --user alice --keyring-dir "$TMP/modules" 2>&1); then
  fail "keyring directory without keys must be refused"
fi
assert_contains "$out" "keyring directory needs tom.gpg" "bad keyring directory"
pass "pacman install seam uses a verified target keyring and failures roll back"

# --- invalid inputs and negative fixtures -----------------------------------
if out=$("$BUILD" --root / --fixture --mirror "$TMP/mirror" --platform aarch64 --user alice 2>&1); then
  fail "live root / must be refused"
fi
assert_contains "$out" "refusing to build into the live root" "live root refusal"
unmanaged="$TMP/unmanaged"
mkdir -p "$unmanaged"
printf 'keep\n' >"$unmanaged/keep.txt"
if out=$(build_fixture_root "$unmanaged" --user alice 2>&1); then
  fail "unmanaged non-empty root must not be overwritten"
fi
assert_contains "$out" "refusing to overwrite non-empty root" "unmanaged root error"
assert_eq "$(cat "$unmanaged/keep.txt")" "keep" "unmanaged root preserved"
if out=$(build_fixture_root "$TMP/bad-platform" --platform x86 --user alice 2>&1); then
  fail "platform absent from mirror must fail"
fi
assert_contains "$out" "mirror does not include platform x86" "mirror platform error"
if out=$(build_fixture_root "$TMP/bad-user" --user root 2>&1); then
  fail "system username must be refused"
fi
assert_contains "$out" "refusing system account" "system user refusal"
if out=$(build_fixture_root "$TMP/bad-user2" --user 'BadName' 2>&1); then
  fail "invalid username must fail"
fi
assert_contains "$out" "invalid user name" "invalid username error"
printf 'plaintextsecret\n' >"$TMP/plain.hash"
if out=$(build_fixture_root "$TMP/bad-hash" --user alice --password-hash-file "$TMP/plain.hash" 2>&1); then
  fail "plaintext password must be refused"
fi
assert_contains "$out" "plaintext passwords are never accepted" "plaintext password error"
if out=$(build_fixture_root "$TMP/bad-hash2" --user alice \
  --password-hash-file "$TMP/missing.hash" 2>&1); then
  fail "missing password hash file must fail"
fi
assert_contains "$out" "password hash file not found" "missing hash file error"
if out=$("$BUILD" --root "$TMP/bad-enc" --base-tar "$TMP/good-base.tar.gz" \
  --packages-mode fixture --mirror "$TMP/mirror" --platform aarch64 \
  --user alice --encrypt --root-uuid "$ROOT_UUID" --esp-uuid "$ESP_UUID" 2>&1); then
  fail "encrypt without base-tar luks uuid must fail"
fi
assert_contains "$out" "--luks-uuid" "missing luks uuid error"
if out=$(build_fixture_root "$TMP/bad-uuid" --user alice --root-uuid not-a-uuid --esp-uuid "$ESP_UUID" 2>&1); then
  fail "invalid UUID must fail"
fi
assert_contains "$out" "invalid root UUID" "root UUID error"
if out=$("$BUILD" --root "$TMP/bad-source" --fixture --base-tar "$TMP/good-base.tar.gz" \
  --mirror "$TMP/mirror" --platform aarch64 --user alice 2>&1); then
  fail "conflicting sources must fail"
fi
assert_contains "$out" "not allowed with argument" "mutually exclusive source error"
# Tampered package checksum in a copied mirror.
cp -R "$TMP/mirror" "$TMP/tampered-mirror"
tampered_pkg=$(find "$TMP/tampered-mirror/aarch64" -name 'tom-0.1.0dev-1-any.pkg.tar.zst' | sed -n '1p')
printf 'corrupt\n' >>"$tampered_pkg"
if out=$( "$BUILD" --root "$TMP/tampered-root" --fixture --mirror "$TMP/tampered-mirror" \
  --platform aarch64 --user alice 2>&1 ); then
  fail "tampered package must fail root build"
fi
assert_contains "$out" "checksum mismatch" "tampered package checksum error"
[[ ! -e $TMP/tampered-root ]] || fail "tampered package must not create a root"
# Repository missing a required Tom package.
cat >"$TMP/incomplete.json" <<'JSON'
{"packages":[{"name":"tom","version":"0.1.0","rel":1,"arch":"any","description":"Tom","files":{"usr/share/tom/VERSION":"x\n"}}]}
JSON
"$PROJECT_ROOT/bin/tom-mirror-build" --fixture "$TMP/incomplete.json" --output "$TMP/incomplete-mirror" \
  --platform aarch64 >/dev/null
if out=$("$BUILD" --root "$TMP/incomplete-root" --fixture --mirror "$TMP/incomplete-mirror" \
  --platform aarch64 --user alice 2>&1); then
  fail "missing required package must fail root build"
fi
assert_contains "$out" "required package(s) missing from repository" "missing required package error"
assert_contains "$out" "tom-settings" "missing package named"
# Unsupported timezone and missing kernel report clearly.
if out=$(build_fixture_root "$TMP/bad-tz" --user alice --timezone Mars/Olympus 2>&1); then
  fail "missing timezone must fail"
fi
assert_contains "$out" "timezone not found in root" "missing timezone error"
[[ ! -e $TMP/bad-tz ]] || fail "failed timezone build must not leave target root"
pass "invalid roots, profiles, secrets, UUIDs, checksums and missing packages fail cleanly"

printf '\nS0 root build checks passed.\n'
