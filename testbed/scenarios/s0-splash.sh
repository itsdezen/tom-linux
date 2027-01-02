#!/bin/bash
# S0 (boot splash) — the QML boot splash for Tom: generated theme colors, package ownership, the systemd
# ask-password bridge, the QML password/layout editing, hook build selection
# and the hold/stop/late handoff helpers. Hermetic: temporary roots and
# fixture processes only.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# The initramfs scripts run under busybox ash. Use the host's initcpio
# busybox when present (Linux test host/CI), otherwise the portable POSIX
# shell so the checks also run on macOS.
if [[ -x /usr/lib/initcpio/busybox ]]; then
  ash_cmd=(/usr/lib/initcpio/busybox ash)
else
  ash_cmd=(/bin/sh)
fi

# --- generated theme colors and QML artwork -----------------------------------
python3 -B "$PROJECT_ROOT/packages/tom-splash/render-assets.py" --check >/dev/null
pass "splash pictures and generated colors match the mark and boot palette"

python3 - "$PROJECT_ROOT" <<'PY'
import re, struct, sys, zlib
from pathlib import Path
root = Path(sys.argv[1])
base = root / "packages/tom-splash"
palette = {
    "background": "#000000",
    "foreground": "#ffffff",
    "muted": "#9b9b9b",
    "accent": "#ffffff",
    "error": "#e5776f",
}
def read_png(path):
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", path
    pos, chunks = 8, []
    while pos < len(data):
        length = int.from_bytes(data[pos:pos + 4], "big")
        kind = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        chunks.append((kind, body))
        pos += 12 + length
    header = next(body for kind, body in chunks if kind == b"IHDR")
    width, height, depth, color_type, _, _, _ = struct.unpack(">IIBBBBB", header)
    assert (depth, color_type) == (8, 6), path
    raw = zlib.decompress(b"".join(body for kind, body in chunks if kind == b"IDAT"))
    stride = width * 4
    assert len(raw) == height * (1 + stride), path
    rows = []
    for y in range(height):
        assert raw[y * (1 + stride)] == 0, path
        line = raw[y * (1 + stride) + 1:(y + 1) * (1 + stride)]
        rows.append([tuple(line[x * 4:x * 4 + 4]) for x in range(width)])
    return width, height, rows

found = {}
for line in (base / "tom/colors").read_text(encoding="utf-8").splitlines():
    key, value = line.split("=", 1)
    found[key] = value
assert found == palette, (found, palette)
assert found["background"] == "#000000" and found["foreground"] == "#ffffff"
assert found["accent"] == "#ffffff" and found["muted"] == "#9b9b9b"
r, g, b = (int(found["muted"][i:i + 2], 16) for i in (1, 3, 5))
assert r == g == b and 0 < r < 255, "muted is a neutral grey"
assert found["error"] == "#e5776f", "error keeps the existing red"
qml = (root / "default/splash/ui/SplashColors.qml").read_text(encoding="utf-8")
for key, value in palette.items():
    assert f'{key}: "{value}"' in qml, (key, value)
assert "const result = {" in qml and "// END generated theme colors" in qml
script = (base / "tom/tom.script").read_text(encoding="utf-8")
assert "window.SetBackground" not in script
for line in (
    "Window.SetBackgroundTopColor(0.000000, 0.000000, 0.000000);",
    "Window.SetBackgroundBottomColor(0.000000, 0.000000, 0.000000);",
    "global.text_red = 1.000000; global.text_green = 1.000000; global.text_blue = 1.000000;",
    "global.accent_red = 1.000000; global.accent_green = 1.000000; global.accent_blue = 1.000000;",
):
    assert line in script, line
assert "global.muted_red = 0.607843; global.muted_green = 0.607843; global.muted_blue = 0.607843;" in script
for name in ("tom/tom.plymouth", "tom-vi/tom-vi.plymouth"):
    assert "ConsoleLogBackgroundColor=0x000000" in (base / name).read_text(encoding="utf-8"), name
assert (base / "tom/logo-accent.png").is_file()

# The logo is the mark alone, white, with no wordmark strokes or lockup ratio.
logo = read_png(base / "tom/logo-accent.png")
plain = read_png(base / "tom/logo.png")
assert logo == plain, "logo.png and logo-accent.png are the same white mark"
width, height, pixels = logo
assert (width, height) == (246, 202), (width, height)
assert 1.15 < width / height < 1.3, "mark aspect ratio, not the old 566x156 wordmark lockup"
visible = [(r, g, b, a) for row in pixels for r, g, b, a in row if a > 0]
assert visible and all((r, g, b) == (255, 255, 255) for r, g, b, a in visible), "mark is white"
assert any(a == 255 for _, _, _, a in visible)
renderer = (base / "render-assets.py").read_text(encoding="utf-8")
assert "BOOT_PALETTE" in renderer and "concept-paw-beans.svg" in renderer
for old in ("LOCKUP", "WORDMARK", "def strokes(", "themes/tom-dark/theme.json"):
    assert old not in renderer, f"boot assets no longer depend on {old}"
assert "logo-accent.png" in (root / "default/splash/ui/Logo.qml").read_text(encoding="utf-8")

# The rounded progress artwork is white on a neutral track, with rounded ends.
bar_w, bar_h, bar = read_png(base / "tom/progress-bar.png")
box_w, box_h, box = read_png(base / "tom/progress-box.png")
assert (bar_w, bar_h) == (box_w, box_h) == (400, 8), ((bar_w, bar_h), (box_w, box_h))
assert bar[0][0][3] == 0 and bar[0][-1][3] == 0, "progress bar corners are rounded"
assert bar[bar_h // 2][0][:3] == (255, 255, 255) and bar[bar_h // 2][-1][:3] == (255, 255, 255)
assert bar[bar_h // 2][bar_w // 2] == (255, 255, 255, 255)
assert box[0][0][3] == 0 and box[0][-1][3] == 0, "progress track corners are rounded"
tr, tg, tb, ta = box[box_h // 2][box_w // 2]
assert ta == 255 and tr == tg == tb and 0 < tr < 80, "progress track is neutral dark grey"
entry_w, entry_h, entry = read_png(base / "tom/entry.png")
assert (entry_w, entry_h) == (572, 96)
assert entry[0][0][3] == 0 and entry[entry_h // 2][entry_w // 2][:3] == (0, 0, 0)
assert entry[0][entry_w // 2][:3] == (255, 255, 255) and entry[0][entry_w // 2][3] == 255
for name in ("lock.png", "bullet.png"):
    pixels = read_png(base / "tom" / name)[2]
    assert any(r == g == b == 255 and a for row in pixels for r, g, b, a in row), name
for name in ("logo.png", "logo-accent.png", "entry.png", "lock.png", "bullet.png",
             "progress-bar.png", "progress-box.png"):
    for row in read_png(base / "tom" / name)[2]:
        for r, g, b, a in row:
            assert not (a and b > r + 40), f"{name} still has blue theme pixels"

# Plymouth fallback crops a rounded full-size bar so its ends stay round.
assert "Crop(" in script and "progress_bar.full.Crop" in script
assert ".Scale(bar_width" not in script, "progress bar no longer squashes rounded ends"
assert "progress_cap.sprite.SetOpacity(shown)" in script
callback = re.search(r"fun progress_callback\(duration, progress\) \{(.*?)\n\}", script, re.S)
assert callback and "advance(progress);" in callback[1]
assert "WAIT_LIMIT" not in callback[1], "real boot progress is not held back by the synthetic cap"

# QML keeps the mark compact and the loader thin and rounded.
splash = (root / "default/splash/ui/Splash.qml").read_text(encoding="utf-8")
logo_qml = (root / "default/splash/ui/Logo.qml").read_text(encoding="utf-8")
assert 'objectName: "splash-logo"' in logo_qml
for marker in ('objectName: "splash-field"', 'objectName: "splash-layout"',
               'objectName: "splash-message"', 'objectName: "splash-progress"',
               'objectName: "splash-progress-fill"'):
    assert marker in splash, marker
assert "Math.min(120, parent.width - 80, parent.height * 0.2)" in splash
assert "height: width * 202 / 246" in splash
assert "width: 200" in splash and "height: 4" in splash and "radius: height / 2" in splash
assert "y: logo.y + logo.height + 40" in splash
assert "wordmark" not in splash.lower() and "wordmark" not in logo_qml.lower()
print("ok - boot palette, mark-only logo, rounded artwork, QML layout and Plymouth fallback are neutral white on black")
PY
pass "boot palette and mark-only artwork cover the QML splash and Plymouth fallback"

# --- package layout and adapted-code attribution -------------------------------
STAGE="$TMP/stage"
bash "$PROJECT_ROOT/packages/install-files.sh" tom-splash "$STAGE" >/dev/null
for file in \
  usr/lib/initcpio/install/tom-splash usr/lib/initcpio/hooks/tom-splash \
  usr/lib/tom-splash/session usr/lib/tom-splash/prepare usr/lib/tom-splash/stop \
  usr/lib/tom-splash/hold usr/lib/tom-splash/plymouth usr/lib/tom-splash/answer \
  usr/lib/tom-splash/ask-password usr/lib/tom-splash/caps-lock usr/lib/tom-splash/late \
  usr/lib/tom-splash/layouts usr/lib/tom-splash/sway.conf usr/lib/tom-splash/colors \
  usr/lib/tom-splash/logo-accent.png usr/lib/tom-splash/LICENSE.MIT \
  usr/lib/tom-splash/rebuild-boot-images \
  usr/share/libalpm/hooks/90-tom-boot-splash.hook \
  usr/lib/tom-splash/ui/shell.qml \
  usr/lib/tom-splash/ui/Splash.qml usr/lib/tom-splash/ui/Logo.qml \
  usr/lib/tom-splash/ui/Lock.qml usr/lib/tom-splash/ui/Eye.qml \
  usr/lib/tom-splash/ui/Keyboard.qml usr/lib/tom-splash/ui/Layouts.qml \
  usr/lib/tom-splash/ui/Password.qml usr/lib/tom-splash/ui/SplashColors.qml \
  usr/lib/tom-splash/systemd/tom-splash.service \
  usr/lib/tom-splash/systemd/tom-splash-late.service \
  usr/lib/tom-splash/systemd/tom-splash-plymouth.socket \
  usr/lib/tom-splash/systemd/tom-splash-plymouth@.service \
  usr/lib/systemd/system/tom-splash-hold.service; do
  assert_file "$STAGE/$file"
done
for file in session answer ask-password caps-lock late plymouth prepare stop ui-launch rebuild-boot-images; do
  [[ -x $STAGE/usr/lib/tom-splash/$file ]] || fail "splash script is not executable: $file"
done
assert_contains "$(cat "$PROJECT_ROOT/packages/tom-splash/recipe.json")" '"sway"' "splash runtime depends on sway"
assert_contains "$(cat "$PROJECT_ROOT/packages/tom-splash/recipe.json")" '"seatd"' "splash runtime depends on seatd"
assert_contains "$(cat "$PROJECT_ROOT/packages/tom-splash/recipe.json")" '"adwaita-cursors"' "splash runtime depends on cursors"
assert_contains "$(cat "$PROJECT_ROOT/packages/tom-splash/recipe.json")" '"inotify-tools"' "hold depends on inotify-tools"
assert_contains "$(cat "$PROJECT_ROOT/packages/tom-splash/recipe.json")" '"python"' "hold depends on python"
python3 - "$PROJECT_ROOT/packages/tom-splash/recipe.json" <<'RECIPE'
import json, sys
recipe = json.load(open(sys.argv[1]))
assert recipe["pkgrel"] >= 3, "tom-splash needs a higher pkgrel so updates replace the broken build"
print("ok - tom-splash pkgrel is raised for the update path")
RECIPE
assert_contains "$(cat "$STAGE/usr/lib/tom-splash/systemd/tom-splash-plymouth.socket")" \
  "ListenStream=@/org/freedesktop/plymouthd" "systemd Plymouth protocol socket"
assert_contains "$(cat "$STAGE/usr/lib/tom-splash/systemd/tom-splash-plymouth.socket")" \
  "Accept=yes" "systemd socket accepts one connection per bridge"
assert_contains "$(cat "$STAGE/usr/lib/tom-splash/systemd/tom-splash-plymouth@.service")" \
  "ExecStart=/usr/lib/tom-splash/ask-password" "systemd ask-password bridge command"
assert_contains "$(cat "$STAGE/usr/lib/tom-splash/systemd/tom-splash.service")" \
  "Before=sysinit.target cryptsetup-pre.target" "splash starts before cryptsetup"
assert_contains "$(cat "$STAGE/usr/lib/systemd/system/tom-splash-hold.service")" \
  "ExecStart=/usr/lib/tom-splash/hold" "hold service command"
assert_contains "$(cat "$STAGE/usr/share/libalpm/hooks/90-tom-boot-splash.hook")" \
  "Exec = /usr/lib/tom-splash/rebuild-boot-images" "splash runtime update hook command"
for target in "Target = usr/bin/sway" "Target = usr/bin/quickshell" "Target = usr/bin/seatd"; do
  assert_contains "$(cat "$STAGE/usr/share/libalpm/hooks/90-tom-boot-splash.hook")" "$target" "splash runtime update trigger"
done
assert_contains "$(cat "$STAGE/usr/lib/tom-splash/rebuild-boot-images")" "tom-boot-rebuild" \
  "splash rebuild helper uses the boot image rebuild command"
assert_contains "$(cat "$STAGE/usr/lib/tom-splash/systemd/tom-splash.service")" \
  "KillMode=process" "splash service lets seatd restore the console"
assert_contains "$(cat "$STAGE/usr/lib/tom-splash/session")" \
  "while pidof seatd" "session waits for seatd to hand the console back"
cleanup_body=$(sed -n '/^cleanup_session() {/,/^}/p' "$STAGE/usr/lib/tom-splash/session")
assert_contains "$cleanup_body" "systemctl --no-block start systemd-ask-password-console.path" \
  "the console password agent starts after any splash exit"
assert_not_contains "$cleanup_body" '[ -e "$run/dismissed" ]' \
  "a crashed splash also hands the prompt to the console"
assert_contains "$(cat "$STAGE/usr/lib/tom-splash/stop")" \
  "while pidof seatd" "stop waits for seatd before forcing processes down"
assert_contains "$(cat "$STAGE/usr/lib/tom-splash/ui/shell.qml")" \
  'answerFile.setText("id=" + requestId + "\npassword=" + secret + "\n")' \
  "the QML answer file ends its last line with a newline"
pass "tom-splash owns the QML runtime, systemd units and adapted-code license notice"

# --- script syntax -------------------------------------------------------------
for file in "$STAGE"/usr/lib/tom-splash/{session,prepare,stop,plymouth,answer,ask-password,caps-lock,late,ui-launch,power-button}; do
  "${ash_cmd[@]}" -n "$file" 2>/dev/null || fail "ash syntax error: $file"
done
bash -n "$STAGE/usr/lib/tom-splash/hold"
bash -n "$STAGE/usr/lib/initcpio/install/tom-splash"
"${ash_cmd[@]}" -n "$STAGE/usr/lib/initcpio/hooks/tom-splash"
pass "splash shell scripts parse under their initramfs shells"

# --- QML tests: password editing, layouts and colors --------------------------
QMLTEST=/usr/lib/qt6/bin/qmltestrunner
if [[ ! -x $QMLTEST ]]; then
  skip "splash QML password, layout and color tests" "qt6 qmltestrunner not found"
else
  cat >"$TMP/tst_splash.qml" <<QML
import QtQuick
import QtTest
import "file://$PROJECT_ROOT/default/splash/ui"

TestCase {
  name: "SplashUI"
  when: windowShown

  Password { id: password; editable: true }
  Layouts { id: layouts; layout: "dk,us,us"; variant: "nodeadkeys,,colemak" }

  TextInput {
    id: input
    width: 1
    height: 1
    opacity: 0
    focus: true
    echoMode: TextInput.Password
    onTextChanged: {
      if (text === "") return
      password.append(text)
      text = ""
    }
    Keys.onPressed: event => {
      event.accepted = true
      const action = password.actionForKey(event.key, event.modifiers, event.text,
        event.isAutoRepeat, true, layouts.count)
      if (action === "toggleReveal") password.revealed = !password.revealed
      else if (action === "nextLayout") layouts.next()
      else if (action === "append") password.append(event.text)
    }
  }

  function init() {
    password.clear()
    password.revealed = false
    password.revealHeld = false
    password.failed = false
    password.revealTimeoutMs = 15000
    layouts.index = 0
    input.forceActiveFocus()
  }

  function test_control_characters_stay_out() {
    password.append("a\u0009b\u007fc\u0085d")
    compare(password.text, "abcd")
    password.failed = true
    password.append("\u0003")
    verify(password.failed, "a control character alone types nothing")
  }

  function test_backspace_and_take() {
    password.append("é😀")
    password.removeLast()
    compare(password.text, "é")
    password.append("cret")
    password.revealed = true
    compare(password.take(), "écret")
    compare(password.text, "")
    verify(!password.revealed)
  }

  function test_tab_and_shift_tab_stay_in_the_field() {
    keyClick(Qt.Key_Tab)
    verify(password.revealed)
    verify(input.activeFocus)
    keyClick(Qt.Key_Tab)
    verify(!password.revealed)
    keyClick(Qt.Key_Backtab, Qt.ShiftModifier)
    compare(layouts.label, "US")
    verify(input.activeFocus)
    layouts.next()
    compare(layouts.label, "US COLEMAK")
    compare(password.actionForKey(Qt.Key_Tab, Qt.ControlModifier, "\t", false, true, 3), "append")
  }

  function test_layout_labels_and_cycle() {
    compare(layouts.count, 3)
    compare(layouts.labels, ["DK", "US", "US COLEMAK"])
    layouts.next()
    compare(layouts.label, "US")
    layouts.next()
    layouts.next()
    compare(layouts.label, "DK")
  }
}
QML
  out=$(QT_QPA_PLATFORM=offscreen "$QMLTEST" -input "$TMP/tst_splash.qml" -o -,txt 2>&1) ||
    fail "splash QML password/layout tests failed: $out"
  pass "splash QML edits passwords and cycles layouts"
fi

# --- QML render: centred white mark, thin rounded loader, readable states -----
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "splash QML renders the neutral mark and loader" "needs a Python with PySide6, see TOM_QML_PYTHON"
else
  [[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
  if ! env PYTHONDONTWRITEBYTECODE=1 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
      "$PYTHON" -B "$PROJECT_ROOT/packages/tom-splash/tests/render.py" "$PROJECT_ROOT" "$TMP" \
      ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} >"$TMP/splash-render.log" 2>&1; then
    cat "$TMP/splash-render.log" >&2
    fail "splash QML render test failed"
  fi
  pass "splash QML renders the black/white mark and thin rounded loader"
  if ! env PYTHONDONTWRITEBYTECODE=1 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
      "$PYTHON" -B "$PROJECT_ROOT/packages/tom-splash/tests/shell.py" "$PROJECT_ROOT" "$TMP" \
      >"$TMP/splash-shell.log" 2>&1; then
    cat "$TMP/splash-shell.log" >&2
    fail "splash QML shell state test failed"
  fi
  pass "splash QML clears the systemd prompt on progress and restores it on retry"
fi

# --- systemd ask-password Plymouth protocol bridge ----------------------------
python3 - "$PROJECT_ROOT" "$TMP" <<'PY'
import os, struct, subprocess, sys, time
from pathlib import Path
root, tmp = Path(sys.argv[1]), Path(sys.argv[2])
busybox = Path("/usr/lib/initcpio/busybox")
run = tmp / "ask-run"
run.mkdir()
bin_dir = tmp / "ask-bin"
bin_dir.mkdir()
if busybox.is_file():
    shell = [str(busybox), "ash"]
    for applet in "ash sh cat cp dd sed grep sleep mkdir mv rm rmdir touch kill pidof xxd wc awk printf test [".split():
        (bin_dir / applet).symlink_to(busybox)
    env = {"PATH": f"{bin_dir}:/usr/bin:/bin"}
else:
    # macOS test host: the script is POSIX sh and uses host tools.
    shell = ["/bin/sh"]
    env = dict(os.environ)
script = (root / "default/splash/ask-password").read_text().replace("/run/tom-splash", str(run))
path = tmp / "ask-password"
path.write_text(script)
path.chmod(0o755)
(run / "session.pid").write_text(str(os.getpid()))
proc = subprocess.Popen(shell + [str(path)], stdin=subprocess.PIPE,
                        stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
message = b"Please enter passphrase for disk cryptroot"
proc.stdin.write(b"*" + b"\x02" + bytes([len(message) + 1]) + message + b"\x00")
proc.stdin.flush()
for _ in range(100):
    if (run / "request").exists():
        break
    time.sleep(0.03)
request = (run / "request").read_text()
assert "id=1" in request and "kind=systemd" in request and "message=" + message.decode() in request, request
# The QML answer file's last line: read must still return the final field
# even when the file has no trailing newline (the original regression).
(run / "answer").write_text("id=1\npassword=s3cr et=pass")
out = proc.stdout.read()
err = proc.stderr.read()
proc.wait(timeout=5)
assert out[0] == 2, (out.hex(), err)
size = struct.unpack("<I", out[1:5])[0]
assert size == len(b"s3cr et=pass") + 1 and out[5:] == b"s3cr et=pass\x00", (out.hex(), err)

# accept-cached gets NO_ANSWER, then the normal question on the same socket.
proc = subprocess.Popen(shell + [str(path)], stdin=subprocess.PIPE,
                        stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
proc.stdin.write(b"c\x00")
proc.stdin.flush()
assert proc.stdout.read(1) == b"\x05"
proc.stdin.write(b"*" + b"\x02" + bytes([len(b"PIN") + 1]) + b"PIN\x00")
proc.stdin.flush()
for _ in range(100):
    if (run / "request").exists() and "message=PIN" in (run / "request").read_text():
        break
    time.sleep(0.03)
assert "id=2" in (run / "request").read_text()
(run / "answer").write_text("id=2\npassword=1234\n")
out = proc.stdout.read()
proc.wait(timeout=5)
assert out[0] == 2 and struct.unpack("<I", out[1:5])[0] == 5 and out[5:] == b"1234\x00", out.hex()
print("ok - the ask-password bridge answers systemd's Plymouth protocol, including a final answer line without newline")
PY
pass "systemd ask-password requests flow through the Tom splash socket bridge"

# --- hook build: systemd path and busybox fallback ----------------------------
mkdir -p "$TMP/bin"
for cmd in sway seatd quickshell; do
  printf '#!/bin/sh\nexit 0\n' >"$TMP/bin/$cmd"
  chmod +x "$TMP/bin/$cmd"
done
# Busybox applet list fixture: the real mkinitcpio busybox has no mount,
# umount, tr, find or id; util-linux mount/umount come from the systemd hook.
cat >"$TMP/fake-busybox" <<'SH'
#!/bin/sh
[ "${1:-}" = --list ] || exit 1
printf '%s\n' ash sh cat cp dd sed grep sleep mkdir mv rm rmdir touch kill killall \
  pidof readlink realpath mountpoint stat chmod ln wc xxd head tail basename \
  dirname awk cut sort uniq expr seq tee kbd_mode poweroff printf test
SH
chmod +x "$TMP/fake-busybox"
sed -e "s|local source=/usr/lib/tom-splash|local source=$STAGE/usr/lib/tom-splash|g" \
  -e "s|/usr/lib/initcpio/busybox|$TMP/fake-busybox|g" \
  "$STAGE/usr/lib/initcpio/install/tom-splash" >"$TMP/splash-install"
grep -qF "source=$STAGE/usr/lib/tom-splash" "$TMP/splash-install" || fail "hook fixture source path not replaced"
mkdir -p "$TMP/image/usr/bin"
: >"$TMP/image/usr/bin/mount"
: >"$TMP/image/usr/bin/cat"

run_hook() {
  local mode=$1 payload_path=${2:-"$TMP/bin:$PATH"}
  rm -f "$TMP/hook.log"
  (
    export PATH="$payload_path" BUILDROOT="$TMP/image" HOOKS=(systemd tom-splash)
    mkdir -p "$BUILDROOT/etc" "$TMP/texts"
    printf 'XKBLAYOUT=de\n' >"$BUILDROOT/etc/vconsole.conf"
    add_file() {
      local src=$1 dest=${2:-$1} mode=${3:-644}
      if [[ $src == - ]]; then cat >/dev/null; printf 'stdin %s %s\n' "$dest" "$mode"; else printf 'file %s %s %s\n' "$src" "$dest" "$mode"; fi
    }
    add_binary() { printf 'binary %s %s\n' "$1" "${2:-$1}"; }
    add_symlink() { printf 'symlink %s %s\n' "$1" "$2"; }
    add_dir() { :; }
    add_runscript() { printf 'runscript\n'; }
    add_module() { :; }
    add_checked_modules() { :; }
    add_udev_rule() { :; }
    add_full_dir() { :; }
    warning() { printf 'warning %s\n' "$*"; }
    error() { printf 'error %s\n' "$*" >&2; return 1; }
    map() { local fn=$1 arg; shift; for arg in "$@"; do "$fn" "$arg"; done; }
    if [[ $mode == systemd ]]; then add_systemd_unit() { printf 'unit %s\n' "$1"; }; fi
    source "$TMP/splash-install"
    tom_splash_add_dir() { :; }
    build
  ) >"$TMP/hook.log"
}
run_hook systemd
for needle in \
  'file' 'tom-splash.service' 'tom-splash-late.service' \
  'tom-splash-plymouth.socket' 'tom-splash-plymouth@.service' \
  'unit systemd-ask-password-plymouth.path' \
  'unit systemd-ask-password-plymouth.service' \
  'symlink /etc/systemd/system/plymouth-start.service /dev/null' \
  'symlink /usr/lib/systemd/system/initrd-switch-root.target.wants/tom-splash.service' \
  'symlink /usr/lib/systemd/system/initrd-root-fs.target.wants/tom-splash-late.service' \
  'binary sway' 'binary seatd' \
  'binary quickshell' \
  'tom-splash/ask-password' 'tom-splash/logo-accent.png' 'tom-splash/colors' \
  'tom-splash/texts 644'; do
  assert_contains "$(cat "$TMP/hook.log")" "$needle" "systemd splash hook build"
done
assert_not_contains "$(cat "$TMP/hook.log")" "runscript" "systemd hook does not add a busybox script"
for applet in mount umount tr find id cat; do
  assert_not_contains "$(cat "$TMP/hook.log")" "symlink /usr/bin/$applet /bin/busybox" \
    "splash hook never overwrites real tools or links missing busybox applets ($applet)"
done
assert_contains "$(cat "$TMP/hook.log")" "symlink /usr/bin/xxd /bin/busybox" "present busybox applet is linked"
assert_contains "$(cat "$TMP/hook.log")" "symlink /usr/bin/ash /bin/busybox" "busybox ash is linked"
pass "systemd initramfs hook builds the QML splash, socket bridge and Plymouth mask"

run_hook busybox
assert_contains "$(cat "$TMP/hook.log")" "runscript" "busybox hook adds its runtime hook"
assert_not_contains "$(cat "$TMP/hook.log")" "symlink /etc/systemd/system/plymouth-start.service" "busybox hook leaves Plymouth"
pass "busybox initramfs hook adds the splash runtime script"

# With no QML runtime the old Plymouth fallback stays untouched.
rm -f "$TMP/bin/sway"
fallback_bin="$TMP/fallback-bin"
mkdir -p "$fallback_bin"
for tool in sed mkdir rm cp mv grep awk; do
  ln -sf "$(command -v "$tool")" "$fallback_bin/$tool"
done
run_hook systemd "$fallback_bin"
assert_contains "$(cat "$TMP/hook.log")" "keeping the Plymouth fallback" "fallback warning"
assert_not_contains "$(cat "$TMP/hook.log")" "tom-splash.service" "fallback does not mask Plymouth or add QML units"
pass "missing QML runtime keeps the Plymouth fallback"

# --- hold/stop/late helpers ----------------------------------------------------
# stop signals only the splash's processes and accepts the systemd service cgroup.
proc="$TMP/proc"
sed -n '/^signal_splash() {/,/^}/p' "$STAGE/usr/lib/tom-splash/stop" | sed "s|/proc/|$proc/|g" >"$TMP/signal-splash.sh"
for n in 1 2 3 4 5 6; do mkdir -p "$proc/$n"; done
echo '0::/' >"$proc/1/cgroup"
echo '0::/init.scope' >"$proc/2/cgroup"
echo '0::/system.slice/tom-splash.service' >"$proc/3/cgroup"
echo '0::/system.slice/tom-splash-plymouth@1.service' >"$proc/4/cgroup"
echo '0::/system.slice/seatd.service' >"$proc/5/cgroup"
printf '1:net_cls:/\n0::/init.scope\n' >"$proc/6/cgroup"
signalled=$(sh -c '. "$1"; pidof() { echo 1 2 3 4 5 6; }; kill() { echo "$2"; }; signal_splash TERM seatd' sh "$TMP/signal-splash.sh" | tr '\n' ' ')
[[ $signalled == "1 2 3 4 6 " ]] || fail "stop signals only splash processes including its systemd service" "signalled: $signalled"
pass "stop signals the splash's own processes across busybox and systemd cgroups"

# hold sees the splash sway in its systemd service cgroup, skips NVIDIA DRM.
hold="$STAGE/usr/lib/tom-splash/hold"
sed -n '/^has_open() {/,/^}/p; /^splash_devices() {/,/^}/p' "$hold" | sed \
  -e "s|/proc|$TMP/hold-proc|g" -e "s|/dev/dri|$TMP/hold-dri|g" \
  -e "s|/sys/class/drm|$TMP/hold-drm|g" >"$TMP/splash-devices.sh"
mkdir -p "$TMP/hold-dri" "$TMP/hold-drm/card0/device" "$TMP/hold-drm/card1/device"
touch "$TMP/hold-dri/card0" "$TMP/hold-dri/card1"
mkdir -p "$TMP/drivers/i915" "$TMP/drivers/nvidia"
ln -s "$TMP/drivers/i915" "$TMP/hold-drm/card0/device/driver"
ln -s "$TMP/drivers/nvidia" "$TMP/hold-drm/card1/device/driver"
mkdir -p "$TMP/hold-proc/100/fd"
echo '0::/system.slice/tom-splash.service' >"$TMP/hold-proc/100/cgroup"
ln -s "$TMP/hold-dri/card0" "$TMP/hold-proc/100/fd/3"
ln -s "$TMP/hold-dri/card1" "$TMP/hold-proc/100/fd/4"
found=$(sh -c '. "$1"; proc=$2; dri=$3; drm=$4; pidof() { echo 100; }; splash_devices' \
  sh "$TMP/splash-devices.sh" "$TMP/hold-proc" "$TMP/hold-dri" "$TMP/hold-drm" | tr '\n' ' ')
[[ $found == "$TMP/hold-dri/card0 " ]] || fail "hold finds the systemd-service splash sway and skips nvidia" "found: $found"
pass "hold finds the splash sway in the initramfs systemd service and skips NVIDIA cards"

# late hook only asks for a passphrase on crypttab entries that need one, and
# writes stop/hold/mask units into the real root's /run/systemd/system.
mkdir -p "$TMP/mapper"
sed "s|^mapper=/dev/mapper$|mapper=$TMP/mapper|" "$STAGE/usr/lib/tom-splash/late" >"$TMP/late"
asks() {
  printf '%s\n' "$1" >"$TMP/crypttab"
  sh -c '. "$1" && asks_passphrase "$2"' sh "$TMP/late" "$TMP/crypttab"
}
if asks '# home UUID=1 none' || asks 'swap /dev/sda2 /dev/urandom swap' || asks 'data UUID=2 /etc/data.key' || asks 'later UUID=3 - luks,noauto'; then
  fail "comments, key files and noauto crypttab entries ask for no passphrase"
fi
for volume in 'home UUID=1' $'home\tUUID=1\tnone\tluks,discard' 'home UUID=1 - nofail'; do
  asks "$volume" || fail "a crypttab entry without a key file asks for a passphrase: $volume"
done
# Compatibility guard: an old not-yet-migrated root still has cryptroot in
# /etc/crypttab, already open from the initramfs, and must not make the late
# hook drop the splash at switch_root.
touch "$TMP/mapper/cryptroot"
if asks 'cryptroot UUID=1 none luks,discard'; then
  fail "an already-open cryptroot entry must not ask for a passphrase again"
fi
asks 'data UUID=2 none luks,discard' || fail "an unopened crypttab volume still asks for a passphrase"
touch "$TMP/mapper/data"
if asks 'cryptroot UUID=1 none luks,discard
data UUID=2 none luks,discard'; then
  fail "already-open crypttab volumes need no passphrase"
fi
rm -f "$TMP/mapper/data"
asks $'data UUID=2 none luks,discard\ncryptroot UUID=1 none luks,discard' ||
  fail "an unopened volume still asks when another is open"
rm -f "$TMP/mapper/cryptroot" "$TMP/mapper/data"
for needle in 'tom-splash-stop.service' 'tom-splash-hold.service' \
  'ln -sf /dev/null /run/systemd/system/plymouth-start.service' \
  'ExecStart=-/bin/sh /usr/lib/tom-splash/stop' 'TTYReset=yes'; do
  assert_contains "$(cat "$STAGE/usr/lib/tom-splash/late")" "$needle" "late hook handoff"
done
pass "late hook schedules stop/hold, masks Plymouth and handles console crypttab prompts"

# --- crypttab.initramfs migration for existing installs -----------------------
migrate="$PROJECT_ROOT/packages/tom-boot/migrations/2027010101-crypttab-initramfs.sh"
assert_file "$migrate"
migbin="$TMP/migbin"
mkdir -p "$migbin"
printf '#!/bin/sh\nexit 0\n' >"$migbin/tom-boot-rebuild"
chmod +x "$migbin/tom-boot-rebuild"
migrate_env() { env PATH="$migbin:$PATH" TOM_MIGRATION_ROOT="$1" bash "$migrate"; }
mroot="$TMP/migrate"
mkdir -p "$mroot/etc"
printf '# Generated by tom-boot-chain.\ncryptroot UUID=11111111-1111-4111-8111-111111111111 none luks,discard,tpm2-device=auto\ndata UUID=22222222-2222-4222-8222-222222222222 /etc/data.key luks\n' >"$mroot/etc/crypttab"
chmod 0644 "$mroot/etc/crypttab"
cp "$mroot/etc/crypttab" "$TMP/crypttab.orig"
migrate_env "$mroot"
assert_file "$mroot/etc/crypttab.initramfs"
assert_contains "$(cat "$mroot/etc/crypttab.initramfs")" \
  "cryptroot UUID=11111111-1111-4111-8111-111111111111 none luks,discard,tpm2-device=auto" \
  "migration moves the root mapping with its options"
assert_not_contains "$(cat "$mroot/etc/crypttab")" "cryptroot" "migration removes the active root mapping"
assert_contains "$(cat "$mroot/etc/crypttab")" "data UUID=22222222-2222-4222-8222-222222222222 /etc/data.key luks" \
  "migration preserves other crypttab entries"
[[ $(stat -c %a "$mroot/etc/crypttab.initramfs" 2>/dev/null || stat -f %Lp "$mroot/etc/crypttab.initramfs") == 600 ]] ||
  fail "migration writes crypttab.initramfs with private permissions"
[[ $(stat -c %a "$mroot/etc/crypttab" 2>/dev/null || stat -f %Lp "$mroot/etc/crypttab") == 644 ]] ||
  fail "migration preserves crypttab permissions"
assert_eq "$(cat "$mroot/etc/crypttab.tom-backup")" "$(cat "$TMP/crypttab.orig")" "migration keeps a crypttab backup"
before=$(cat "$mroot/etc/crypttab" "$mroot/etc/crypttab.initramfs")
migrate_env "$mroot"
assert_eq "$(cat "$mroot/etc/crypttab" "$mroot/etc/crypttab.initramfs")" "$before" "migration is idempotent"
# Existing initramfs entries stay when a root mapping is appended.
mroot2="$TMP/migrate2"
mkdir -p "$mroot2/etc"
printf 'swap UUID=33333333-3333-4333-8333-333333333333 /key luks\n' >"$mroot2/etc/crypttab.initramfs"
printf '# Generated by tom-boot-chain.\ncryptroot UUID=44444444-4444-4444-8444-444444444444 none luks,discard\n' >"$mroot2/etc/crypttab"
migrate_env "$mroot2"
assert_contains "$(cat "$mroot2/etc/crypttab.initramfs")" "swap UUID=33333333-3333-4333-8333-333333333333 /key luks" \
  "migration preserves existing crypttab.initramfs entries"
assert_contains "$(cat "$mroot2/etc/crypttab.initramfs")" "cryptroot UUID=44444444-4444-4444-8444-444444444444 none luks,discard" \
  "migration appends the moved root mapping"
assert_file "$mroot2/etc/crypttab.initramfs.tom-backup"
# An existing crypttab.initramfs without a final newline must not join lines.
mroot3="$TMP/migrate3"
mkdir -p "$mroot3/etc"
printf 'swap UUID=55555555-5555-4555-8555-555555555555 /key luks' >"$mroot3/etc/crypttab.initramfs"
printf '# Generated by tom-boot-chain.\ncryptroot UUID=66666666-6666-4666-8666-666666666666 none luks,discard\n' >"$mroot3/etc/crypttab"
migrate_env "$mroot3"
assert_contains "$(cat "$mroot3/etc/crypttab.initramfs")" "swap UUID=55555555-5555-4555-8555-555555555555 /key luks" "unterminated entry stays intact"
assert_contains "$(cat "$mroot3/etc/crypttab.initramfs")" "cryptroot UUID=66666666-6666-4666-8666-666666666666 none luks,discard" "moved root line starts on its own line"
[[ $(grep -c 'cryptroot UUID=66666666' "$mroot3/etc/crypttab.initramfs") == 1 ]] || fail "root mapping appears once"
# A failed rebuild keeps the pending marker and retries on the next run.
mroot4="$TMP/migrate4"; mkdir -p "$mroot4/etc"
printf '# Generated by tom-boot-chain.\ncryptroot UUID=77777777-7777-4777-8777-777777777777 none luks,discard\n' >"$mroot4/etc/crypttab"
cat >"$TMP/migbin/tom-boot-rebuild" <<'SH'
#!/bin/sh
[ -e "$TOM_MIG_FAIL" ] && exit 1
echo rebuilt >"$TOM_MIG_REBUILT"
SH
chmod +x "$TMP/migbin/tom-boot-rebuild"
touch "$TMP/mig-fail"
if TOM_MIG_FAIL="$TMP/mig-fail" TOM_MIG_REBUILT="$TMP/mig-rebuilt" PATH="$TMP/migbin:$PATH" TOM_MIGRATION_ROOT="$mroot4" bash "$migrate"; then
  fail "failed boot image rebuild must fail the migration"
fi
assert_file "$mroot4/var/lib/tom/crypttab-initramfs-rebuild-pending"
rm -f "$TMP/mig-rebuilt"
TOM_MIG_REBUILT="$TMP/mig-rebuilt" PATH="$TMP/migbin:$PATH" TOM_MIGRATION_ROOT="$mroot4" bash "$migrate"
[[ ! -e $mroot4/var/lib/tom/crypttab-initramfs-rebuild-pending ]] || fail "pending marker clears after rebuild"
assert_contains "$(cat "$TMP/mig-rebuilt")" "rebuilt" "rebuild retried on next migration run"
pass "existing installs converge to crypttab.initramfs safely and idempotently"

printf '\nS0 splash checks passed.\n'
