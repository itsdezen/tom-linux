#!/bin/bash
# S0 (shell QML) — file and import checks, the style contract, and, where
# PySide6 is available, a run of the whole shell against Quickshell stubs.
#
# TOM_QML_PYTHON names a Python with PySide6; the default is python3.
# TOM_QML_SHOTS names a directory for screenshots.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- files -------------------------------------------------------------------
bash -n shell/services/desktop-entries.sh
bash -n shell/services/open-trash.sh
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning shell/services/desktop-entries.sh shell/services/open-trash.sh
fi

# --- open-trash helper: the file manager, never a browser --------------------
TRASH_HELPER="$TMP/open-trash"
fake_program() { # <directory> <name>
  mkdir -p "$TRASH_HELPER/$1"
  cat >"$TRASH_HELPER/$1/$2" <<'EOF'
#!/bin/sh
printf '%s' "${0##*/}" >>"$CALL_LOG"
for arg in "$@"; do printf '\t%s' "$arg" >>"$CALL_LOG"; done
printf '\n' >>"$CALL_LOG"
exit "${FAKE_EXIT:-0}"
EOF
  chmod +x "$TRASH_HELPER/$1/$2"
}
fake_program nautilus nautilus
fake_program nautilus xdg-open
: >"$TRASH_HELPER/nautilus.log"
CALL_LOG="$TRASH_HELPER/nautilus.log" PATH="$TRASH_HELPER/nautilus" \
  /bin/bash shell/services/open-trash.sh "$TRASH_HELPER/trash-files" >/dev/null 2>&1
assert_eq "$(cat "$TRASH_HELPER/nautilus.log")" $'nautilus\ttrash:///' \
  "Trash uses nautilus trash:/// when it is installed"

fake_program gio gio
fake_program gio xdg-open
fake_program gio notify-send
: >"$TRASH_HELPER/gio.log"
CALL_LOG="$TRASH_HELPER/gio.log" PATH="$TRASH_HELPER/gio" \
  /bin/bash shell/services/open-trash.sh "$TRASH_HELPER/trash-files" >/dev/null 2>&1
assert_eq "$(cat "$TRASH_HELPER/gio.log")" $'gio\topen\ttrash:///' \
  "Trash falls back to gio open trash:/// without starting a browser"

fake_program none xdg-open
fake_program none notify-send
: >"$TRASH_HELPER/none.log"
set +e
CALL_LOG="$TRASH_HELPER/none.log" PATH="$TRASH_HELPER/none" \
  /bin/bash shell/services/open-trash.sh "$TRASH_HELPER/trash-files" >/dev/null 2>&1
rc=$?
set -e
assert_eq "$rc" "1" "Trash explains itself when no file manager exists"
assert_not_contains "$(cat "$TRASH_HELPER/none.log")" "xdg-open" "no-browser Trash fallback"
assert_contains "$(cat "$TRASH_HELPER/none.log")" "notify-send" "Trash fallback notification"
pass "Trash helper opens in the file manager, never a browser"

while IFS= read -r file; do
  while IFS= read -r target; do
    [[ -e "${file%/*}/$target" ]] || fail "$file imports missing $target"
  done < <(sed -n 's/^import "\([^"]*\)".*/\1/p' "$file")
done < <(find shell styles -name '*.qml')

for file in shell/models/*.js; do
  grep -q 'typeof module !== "undefined"' "$file" || fail "$file has no guarded module.exports"
done

# --- one shell for every style, which knows no window manager -------------------
if grep -rnE 'Quickshell\.(Hyprland|I3)|hyprctl' shell/ui shell/shell.qml shell/Skeleton.qml --include='*.qml'; then
  fail "only shell/services/Workspaces.qml may know the compositor"
fi
stray=$(find styles -type f ! -name style.json ! -name style.schema.json ! -name README.md)
[[ -z $stray ]] || fail "a style is data, not code: $stray"
if grep -rniE 'spotlight|launchpad|mission control|san francisco|sf pro' shell styles --include='*.qml' --include='*.js' --include='*.json'; then
  fail "third-party product names"
fi

# Shape and speed come from the skin, and shared code never asks for a style.
# The one exception is the shake at a wrong password, whose steps are one gesture.
if grep -rnE '(radius|duration): *[0-9]' shell --include='*.qml' --exclude-dir=tests | grep -v 'LockScreen.qml:[0-9]*: *NumberAnimation { target: shift;'; then
  fail "a fixed radius or duration; use shell.skin"
fi
if grep -rnE '["'"'"'](classic|sleek)["'"'"']|window\.rounding|geometry\.radius|style\.id *[=!]=' shell --include='*.qml' --include='*.js' --exclude-dir=tests |
  grep -v 'shell/models/SkinModel.js:[0-9]*:  style: "classic",'; then
  fail "shared code asks which style is active, or for its old radii"
fi
pass "shape and speed come from the skin"
# Borders stay minimal: never thicker than a 1 px keyboard focus indicator, and
# the main surfaces, cards, menus and search fields are borderless by default.
if grep -rnE 'border\.width: *([2-9]|[1-9][0-9])' shell --include='*.qml' --exclude-dir=tests; then
  fail "a border thicker than 1 px"
fi
grep -q 'border.width: 0' shell/ui/Card.qml || fail "cards have no border"
grep -q 'border.width: 0' shell/settings/Group.qml || fail "settings groups have no border"
grep -q 'border.width: 0' shell/ui/Menu.qml || fail "menu rows have no active border"
grep -q 'border.width: framed && focusRing && input.activeFocus ? 1 : 0' shell/ui/SearchField.qml || fail "search fields only show a 1 px focus ring"
grep -q 'focusRing: false' shell/ui/AppPages.qml || fail "the launcher search field has no outline"
grep -q 'color: root.shell.theme.colors.foreground' shell/ui/AppIcon.qml || fail "system app glyphs are neutral, not accent-tinted"
pass "borders are minimal and accent stays focused"


# The user-facing shell offers one default look, not a style picker.
if grep -rnE 'appearance\.style|Choose a style|Classic and Sleek|shell\.styles\.description\.' \
  shell/welcome shell/help shell/settings/AboutSection.qml shell/i18n; then
  fail "a user-facing style picker or style choice copy remains"
fi
[[ ! -e shell/welcome/StyleCard.qml ]] || fail "the unused style card component remains"
pass "no user-facing style picker remains"

for style in styles/*/style.json; do
  while IFS= read -r item; do
    grep -qE "\"$item\": " shell/ui/BarItems.qml || fail "$style: no bar item $item"
  done < <(jq -r '.layout.bar | (.start + .center + .end)[]' "$style")
done
pass "shell files and style contract"

# --- run ---------------------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "shell run against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi

mkdir -p "$TMP/home" "$TMP/bin" "$TMP/data/applications"
for app in files web foot editor monitor tom-settings ghost; do
  printf '%s\n' '[Desktop Entry]' 'Type=Application' "Name=$app" "Exec=$app %U" >"$TMP/data/applications/$app.desktop"
  [[ $app == ghost ]] && continue
  printf '#!/bin/sh\n' >"$TMP/bin/$app"
  chmod +x "$TMP/bin/$app"
done
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"

mkdir -p "$TMP/run/tom-clipboard"
: >"$TMP/run/tom-clipboard/db"
# These runs have homes of their own and mostly wait, so all of them go at once.
run_shell() {
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
    HOME="$TMP/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_SESSION_ID=1 XDG_RUNTIME_DIR="$TMP/run" \
    TOM_PATH="$PROJECT_ROOT" PATH="$TMP/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
    "$PYTHON" shell/tests/render.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} >"$TMP/shell.log" 2>&1
}

mkdir -p "$TMP/wall/run" "$TMP/wall/bin"
for utility in gdbus systemd-inhibit; do
  printf '#!/bin/sh\nexec sleep 300\n' >"$TMP/wall/bin/$utility"
  chmod +x "$TMP/wall/bin/$utility"
done
run_wallpaper() {
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
    HOME="$TMP/wall/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" \
    XDG_RUNTIME_DIR="$TMP/wall/run" HYPRLAND_INSTANCE_SIGNATURE=wallpaper-test \
    TOM_PATH="$PROJECT_ROOT" PATH="$TMP/wall/bin:$TMP/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
    "$PYTHON" shell/tests/wallpaper.py "$PROJECT_ROOT" "$TMP/wall" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} >"$TMP/wall.log" 2>&1
}

# Each style by itself: its bar, dock, panels and pop-ups; and a style for tests
# with the options these do not use.
stand_in() { cat >"$TMP/$1" && chmod +x "$TMP/$1"; }
cp -R styles "$TMP/styles"
cp -R shell/tests/styles/compact "$TMP/styles/compact"
for style in classic sleek compact spacing cost; do
  mkdir -p "$TMP/$style/run" "$TMP/$style/bin"
  stand_in "$style/bin/brightnessctl" <<'EOF'
#!/bin/bash
if [[ $* == *leds* ]]; then echo "kbd,leds,1,50%,2"; else echo "panel,backlight,40,40%,100"; fi
EOF
  stand_in "$style/bin/hyprctl" <<'EOF'
#!/bin/bash
if [[ ${1:-} == cursorpos ]]; then echo "640, 300"; exit; fi
echo '{"keyboards":[{"main":true,"layout":"us,de","active_layout_index":1,"active_keymap":"German"}]}'
EOF
  stand_in "$style/bin/powerprofilesctl" <<<'#!/bin/sh'
done
# Enough apps for several pages.
cp -R "$TMP/data" "$TMP/compact/data"
for style in classic sleek spacing cost; do
  cp -R "$TMP/data" "$TMP/$style/data"
  for number in {1..40}; do
    printf '%s\n' '[Desktop Entry]' 'Type=Application' "Name=App $number" 'Exec=files' >"$TMP/$style/data/applications/app$number.desktop"
  done
done
run_style() { # <style> <test>
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
    HOME="$TMP/$1/home" XDG_DATA_HOME="$TMP/$1/data" XDG_DATA_DIRS="$TMP/none" XDG_SESSION_ID=1 \
    XDG_RUNTIME_DIR="$TMP/$1/run" TOM_STYLES_DIR="$TMP/styles" TOM_TEST_STYLE="$1" \
    TOM_PATH="$PROJECT_ROOT" PATH="$TMP/$1/bin:$TMP/wall/bin:$TMP/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
    "$PYTHON" "shell/tests/$2.py" "$PROJECT_ROOT" "$TMP/$1" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} >"$TMP/$1.log" 2>&1
}
mkdir -p "$TMP/dock/run" "$TMP/dock/bin"
cp -R "$TMP/data" "$TMP/dock/data"
cp "$TMP/classic/bin/"* "$TMP/dock/bin/"
run_dock() {
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
    HOME="$TMP/dock/home" XDG_DATA_HOME="$TMP/dock/data" XDG_DATA_DIRS="$TMP/none" XDG_SESSION_ID=1 \
    XDG_RUNTIME_DIR="$TMP/dock/run" \
    TOM_PATH="$PROJECT_ROOT" PATH="$TMP/dock/bin:$TMP/wall/bin:$TMP/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
    "$PYTHON" shell/tests/dock.py "$PROJECT_ROOT" "$TMP/dock" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} >"$TMP/dock.log" 2>&1
}
declare -A runs
run_shell & runs[shell]=$!
run_wallpaper & runs[wall]=$!
run_style classic style & runs[classic]=$!
run_style sleek style & runs[sleek]=$!
run_style compact compact & runs[compact]=$!
run_style spacing spacing & runs[spacing]=$!
run_style cost cost & runs[cost]=$!
run_dock & runs[dock]=$!
failed=()
for name in shell wall classic sleek compact spacing cost dock; do
  wait "${runs[$name]}" || failed+=("$name")
  cat "$TMP/$name.log"
done
((${#failed[@]} == 0)) || fail "against stubs: ${failed[*]}"
# Styles are looks: everything has the same place and size in both.
python3 - "$TMP/classic/geometry.json" "$TMP/sleek/geometry.json" <<'PY' || fail "the styles have the same structure"
import json, sys
one, two = (json.load(open(path)) for path in sys.argv[1:])
different = [f"{label}: {[w[0] for w in one[label]]} and {[w[0] for w in two.get(label, [])]}" for label in one if [w[:3] for w in one[label]] != [w[:3] for w in two.get(label, [])]]
for label in one:
    for a, b in zip(one[label], two.get(label, [])):
        different += [f"{label}, {a[0]}: {x} and {y}" for x, y in zip(a[3], b[3]) if x != y]
        if len(a[3]) != len(b[3]):
            different.append(f"{label}, {a[0]}: {len(a[3])} and {len(b[3])} items")
print("\n".join(different[:20]))
sys.exit(bool(different) or one.keys() != two.keys())
PY
pass "the styles have the same structure"

pass "s0-shell-qml"
