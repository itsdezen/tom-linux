#!/bin/bash
# S0 (shell a11y/focus) — keyboard focus and navigation rules, Escape/focus
# rings across windows and overlays , i18n catalog checks and,
# where PySide6 is available, the QML run shell/tests/a11y_focus.py against
# Quickshell stubs. TOM_QML_PYTHON and TOM_QML_SHOTS work as for s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for file in \
  shell/models/FocusModel.js shell/ui/SearchField.qml shell/ui/MenuPanel.qml \
  shell/ui/ConfirmPanel.qml shell/ui/ShortcutSheet.qml shell/ui/AppMenu.qml \
  shell/settings/SettingsWindow.qml shell/settings/ResetQuestion.qml shell/settings/ShortcutRecorder.qml \
  shell/help/HelpWindow.qml shell/catalog/CatalogWindow.qml shell/welcome/WelcomeWindow.qml \
  shell/tests/a11y_focus.py; do
  assert_file "$PROJECT_ROOT/$file"
done
python3 -m py_compile shell/tests/a11y_focus.py
for file in shell/settings/SettingsWindow.qml shell/help/HelpWindow.qml shell/catalog/CatalogWindow.qml shell/welcome/WelcomeWindow.qml; do
  grep -qF "Keys.onEscapePressed:" "$file" || fail "$file has no Escape handler"
done
grep -qF "border.width: framed && focusRing && input.activeFocus ? 1 : 0" shell/ui/SearchField.qml || fail "SearchField has no 1 px focus ring"
grep -qF "Accessible.Dialog" shell/ui/DialogBody.qml || fail "DialogBody has no dialog role"
for file in shell/ui/ConfirmPanel.qml shell/ui/PermissionDialog.qml shell/settings/ResetQuestion.qml \
  shell/settings/ShortcutRecorder.qml shell/catalog/ChangeQuestion.qml; do
  grep -qE "^ *Dialog(Body)? \{" "$file" || fail "$file does not use the shared dialog"
done
for file in shell/ui/MenuPanel.qml shell/ui/AppMenu.qml shell/ui/TrayItem.qml shell/ui/Dock.qml; do
  grep -qE "^ *(Popup)?Menu \{" "$file" || fail "$file does not use the shared menu"
done
grep -qF "Model.step" shell/ui/Menu.qml || fail "Menu does not use MenuListModel.step"
grep -qF "Keys.onSpacePressed" shell/ui/Menu.qml || fail "Menu has no Space activation"
grep -qF "Keys.onEscapePressed" shell/ui/PopupMenu.qml || fail "PopupMenu has no Escape handler"
pass "a11y QML files, Escape handlers, focus rings and helper wiring are present"

# --- i18n catalogs and reused accessible strings -------------------------------
for locale in en vi; do
  python3 -m json.tool "shell/i18n/$locale.json" >/dev/null || fail "shell/i18n/$locale.json is not JSON"
  errors=$(jq -r --slurpfile schema "i18n/schema/catalog.schema.json" \
    -f lib/tom/validate.jq "shell/i18n/$locale.json")
  [[ -z $errors ]] || fail "shell/i18n/$locale.json does not match the catalog schema: $errors"
done
python3 shell/i18n/shell-i18n.py validate >"$TMP/validate"
assert_contains "$(cat "$TMP/validate")" "ok - shell catalogs validate (en, vi;" "catalog validation"
python3 shell/i18n/shell-i18n.py missing --locale vi >"$TMP/missing" || fail "Vietnamese shell catalog has missing keys"
[[ ! -s $TMP/missing ]] || fail "Vietnamese shell catalog is missing: $(cat "$TMP/missing")"
for key in shell.common.cancel shell.settings.reset_page_confirm shell.settings.recording shell.settings.reset; do
  assert_eq "$(jq -r --arg k "$key" '.strings[$k] | type' shell/i18n/en.json)" string "$key English"
  assert_eq "$(jq -r --arg k "$key" '.strings[$k] | type' shell/i18n/vi.json)" string "$key Vietnamese"
done
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.common.cancel --locale vi)" "Hủy" "Vietnamese Cancel"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.settings.reset_page_confirm --locale vi page=Bàn\ phím)" \
  "Đặt lại Bàn phím?" "Vietnamese reset dialog name"
assert_contains "$(python3 shell/i18n/shell-i18n.py t shell.settings.recording --locale vi title=Copy)" "Nhấn phím tắt mới" \
  "Vietnamese recording dialog name"
grep -qF "says: root.question ? root.question.confirm" shell/ui/ConfirmPanel.qml ||
  fail "ConfirmPanel must reuse the localized question"
grep -qF 'shell.i18n.t("shell.settings.reset_page_confirm"' shell/settings/ResetQuestion.qml ||
  fail "ResetQuestion must reuse the localized question"
grep -qF 'shell.i18n.t("shell.settings.recording"' shell/settings/ShortcutRecorder.qml ||
  fail "ShortcutRecorder must reuse the localized recording text"
pass "a11y dialog names reuse localized keys and both catalogs validate completely"

# --- pure focus/navigation model ----------------------------------------------
command -v node >/dev/null || { skip "a11y focus model" "node not found"; exit 0; }
TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "a11y focus model"
const assert = require("assert/strict")
const Focus = require(`${process.env.TOM_ROOT}/shell/models/FocusModel.js`)

// Existing directional navigation stays unchanged.
const at = (x, y, width) => ({ x, y, width, height: 10 })
const rects = [at(0, 0, 50), at(60, 0, 50), at(0, 20, 110), at(0, 40, 30), at(40, 40, 30), at(80, 40, 30)]
assert.deepEqual([Focus.next(rects, 0, "right"), Focus.next(rects, 1, "left"), Focus.next(rects, 0, "down"),
  Focus.next(rects, 2, "up"), Focus.next(rects, 5, "right")], [1, 0, 2, 0, 5])
assert.equal(Focus.next([], -1, "down"), -1)

// clamp: empty lists are -1, values stay inside the list.
assert.equal(Focus.clamp(0, 0), -1)
assert.equal(Focus.clamp(4, -2), -1)
assert.equal(Focus.clamp(-5, 4), 0)
assert.equal(Focus.clamp(9, 4), 3)
assert.equal(Focus.clamp(2, 4), 2)

// step: clamped by default, wraps only when asked, and handles empty lists.
assert.equal(Focus.step(0, 1, 3), 1)
assert.equal(Focus.step(2, 1, 3), 2)
assert.equal(Focus.step(0, -1, 3), 0)
assert.equal(Focus.step(2, 1, 3, true), 0)
assert.equal(Focus.step(0, -1, 3, true), 2)
assert.equal(Focus.step(1, -4, 3, true), 0)
assert.equal(Focus.step(1, 4, 3, true), 2)
assert.equal(Focus.step(0, 1, 0), -1)
assert.equal(Focus.step(0, 1, 0, true), -1)
assert.equal(Focus.step(-1, 1, 4), 0, "a negative index recovers to the first entry")
assert.equal(Focus.step(10, -1, 4), 3, "an out-of-range index comes back in")

// escape: text first, then a nested page/submenu, then closing.
assert.equal(Focus.escape(true, false), "clear")
assert.equal(Focus.escape(true, true), "clear")
assert.equal(Focus.escape(false, true), "back")
assert.equal(Focus.escape(false, false), "close")
EOL
pass "a11y focus model clamps, steps and chooses Escape actions deterministically"

# --- QML runtime against stubs, where PySide6 is available --------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "a11y focus against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi

mkdir -p "$TMP/home" "$TMP/bin" "$TMP/data/applications"
for app in files web foot editor monitor; do
  printf '%s\n' '[Desktop Entry]' 'Type=Application' "Name=$app" "Exec=$app %U" >"$TMP/data/applications/$app.desktop"
  printf '#!/bin/sh\n' >"$TMP/bin/$app"
  chmod +x "$TMP/bin/$app"
done
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
  HOME="$TMP/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_SESSION_ID=1 \
  TOM_PATH="$PROJECT_ROOT" PATH="$TMP/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/a11y_focus.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "a11y focus against stubs"
pass "a11y focus against stubs"

pass "s0-shell-a11y-focus"
