#!/bin/bash
# S0 (shell state polish) — shared UiStateModel/StateNotice empty, loading,
# unavailable and error states: helper transitions under Node, i18n catalog
# checks and, where PySide6 is available, the QML run
# shell/tests/state_polish.py against Quickshell stubs. TOM_QML_PYTHON and
# TOM_QML_SHOTS work as for s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for file in \
  shell/models/UiStateModel.js shell/ui/StateNotice.qml \
  shell/ui/WifiPicker.qml shell/ui/BluetoothPicker.qml shell/ui/SoundPicker.qml \
  shell/ui/PowerPicker.qml shell/ui/NotificationList.qml shell/ui/MenuPanel.qml \
  shell/catalog/AppList.qml shell/help/HelpSidebar.qml shell/help/TopicPage.qml \
  shell/help/DiagnosticsPage.qml shell/help/ManualPage.qml shell/settings/AboutSection.qml shell/settings/UpdateSection.qml \
  shell/settings/ShortcutSection.qml shell/services/Catalog.qml shell/services/Updates.qml \
  shell/services/SystemInfo.qml shell/tests/state_polish.py; do
  assert_file "$PROJECT_ROOT/$file"
done
python3 -m py_compile shell/tests/state_polish.py
node --check shell/models/UiStateModel.js
pass "state model, shared notice, wired surfaces, test and docs are present"

for file in shell/ui/WifiPicker.qml shell/ui/BluetoothPicker.qml shell/ui/SoundPicker.qml \
  shell/ui/PowerPicker.qml shell/ui/NotificationList.qml shell/ui/MenuPanel.qml \
  shell/catalog/AppList.qml shell/help/HelpSidebar.qml shell/help/TopicPage.qml \
  shell/help/DiagnosticsPage.qml shell/help/ManualPage.qml shell/settings/AboutSection.qml \
  shell/settings/UpdateSection.qml shell/settings/ShortcutSection.qml; do
  grep -qF "StateNotice" "$file" || fail "$file does not use StateNotice"
  grep -qF "models/UiStateModel.js" "$file" || fail "$file does not import UiStateModel"
done
grep -qF "theme.colors.red" shell/ui/StateNotice.qml || fail "StateNotice has no error tone"
grep -qF "Qt.alpha(root.tone" shell/ui/StateNotice.qml || fail "StateNotice does not use theme colors"
pass "all audited surfaces use the shared state helper and theme-colored StateNotice"

# --- i18n catalogs and new state keys ------------------------------------------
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
for key in \
  shell.state.networking_off shell.state.no_wifi_adapter shell.state.wifi_off shell.state.wifi_scanning shell.state.wifi_empty \
  shell.state.no_bluetooth_adapter shell.state.bluetooth_off shell.state.bluetooth_scanning shell.state.bluetooth_empty \
  shell.state.no_sound_output shell.state.sound_no_outputs shell.state.no_microphone \
  shell.state.no_battery shell.state.mains_power shell.state.no_power_modes shell.state.menu_empty \
  shell.help.manual_missing shell.help.no_report shell.settings.shortcut_hint shell.settings.no_action_matches \
  shell.settings.shortcuts_errors shell.settings.about_copy_failed shell.ui.no_notifications; do
  assert_eq "$(jq -r --arg k "$key" '.strings[$k] | type' shell/i18n/en.json)" string "$key English"
  assert_eq "$(jq -r --arg k "$key" '.strings[$k] | type' shell/i18n/vi.json)" string "$key Vietnamese"
done
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.ui.no_notifications --locale vi)" "Không có thông báo" \
  "Vietnamese no notifications"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.state.wifi_off --locale vi)" \
  "Wi-Fi đang tắt. Hãy bật để xem các mạng xung quanh." "Vietnamese Wi-Fi off"
assert_contains "$(python3 shell/i18n/shell-i18n.py t shell.state.bluetooth_hint --locale vi)" "ghép nối" \
  "Vietnamese Bluetooth hint"
pass "state strings validate and translate in English and Vietnamese"

# --- pure state transitions ----------------------------------------------------
command -v node >/dev/null || { skip "state model transitions" "node not found"; exit 0; }
TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "state model transitions"
const assert = require("assert/strict")
const State = require(`${process.env.TOM_ROOT}/shell/models/UiStateModel.js`)

const shape = state => [state.kind, state.tone, state.alert, state.show, typeof state.text, typeof state.icon]
// ready and basic states
assert.deepEqual(shape(State.ready()), ["ready", "", false, false, "string", "string"])
assert.equal(State.ready().text, "")
assert.deepEqual(shape(State.error("boom")), ["error", "error", true, true, "string", "string"])
assert.equal(State.error("boom").text, "boom")
assert.equal(State.error("").kind, "ready")

// Wi-Fi: unavailable > loading > empty > ready
assert.deepEqual(shape(State.wifi(null, 0)),
  ["unavailable", "unavailable", false, true, "string", "string"])
assert.equal(State.wifi(null, 0).text, "Networking is not running, so Tom cannot show or join networks.")
assert.equal(State.wifi({ available: true, wifi: null, wifiEnabled: true, scanning: true }, 3).text, "No Wi-Fi adapter was found.")
assert.equal(State.wifi({ available: true, wifi: {}, wifiEnabled: false, scanning: true }, 0).text,
  "Wi-Fi is off. Turn it on to see networks nearby.")
assert.equal(State.wifi({ available: true, wifi: {}, wifiEnabled: true, scanning: true }, 0).kind, "loading")
assert.equal(State.wifi({ available: true, wifi: {}, wifiEnabled: true, scanning: false }, 0).kind, "empty")
assert.equal(State.wifi({ available: true, wifi: {}, wifiEnabled: true, scanning: false }, 0).text, "No Wi-Fi networks found.")
assert.equal(State.wifi({ available: true, wifi: {}, wifiEnabled: true, scanning: true }, 4).kind, "ready")

// Bluetooth: unavailable > loading > empty > ready
assert.equal(State.bluetooth({ available: false }, { mine: 0, nearby: 0 }).text, "No Bluetooth adapter was found.")
assert.equal(State.bluetooth({ available: true, enabled: false }, { mine: 0, nearby: 0 }).text,
  "Bluetooth is off. Turn it on to use wireless devices.")
assert.equal(State.bluetooth({ available: true, enabled: true, scanning: true }, { mine: 0, nearby: 0 }).kind, "loading")
assert.equal(State.bluetooth({ available: true, enabled: true, scanning: false }, { mine: 0, nearby: 0 }).kind, "empty")
assert.equal(State.bluetooth({ available: true, enabled: true, scanning: false }, { mine: 1, nearby: 0 }).kind, "ready")
assert.equal(State.bluetooth({ available: true, enabled: true, scanning: false }, { mine: 0, nearby: 1 }).kind, "ready")

// Sound and microphone
assert.equal(State.sound(null).text, "No sound output was found.")
assert.equal(State.sound({ available: false, outputs: [] }).kind, "unavailable")
assert.equal(State.sound({ available: true, outputs: [] }).kind, "empty")
assert.equal(State.sound({ available: true, outputs: [{ id: 1 }] }).kind, "ready")
assert.equal(State.microphone({ available: true, inputAvailable: false }).text, "No microphone was found.")
assert.equal(State.microphone({ available: true, inputAvailable: true }).kind, "ready")
assert.equal(State.microphone({ available: false, inputAvailable: false }).kind, "ready")

// Power
assert.deepEqual(State.power({ present: true }), { title: "Battery", detail: "" })
assert.deepEqual(State.power({ present: false }), { title: "No battery", detail: "Running on mains power" })
assert.equal(State.powerModes({ hasPowerMode: true, powerModes: [] }).kind, "empty")
assert.equal(State.powerModes({ hasPowerMode: true, powerModes: [{ id: 1 }] }).kind, "ready")
assert.equal(State.powerModes({ hasPowerMode: false, powerModes: [] }).kind, "ready")

// Catalog: error > ready rows > loading > empty/no match/nothing here
assert.equal(State.catalog({ error: "invalid catalog JSON", rows: 5 }, null).kind, "error")
assert.equal(State.catalog({ error: "invalid catalog JSON", rows: 5 }, null).text, "invalid catalog JSON")
assert.equal(State.catalog({ rows: 2, listing: true }, null).kind, "ready")
assert.equal(State.catalog({ listing: false, sets: false }, null).text, "Reading the catalog…")
assert.equal(State.catalog({ listing: false, sets: true }, null).text, "Reading the modules…")
assert.equal(State.catalog({ listing: true, sets: true, empty: true, rows: 0 }, null).kind, "empty")
assert.equal(State.catalog({ listing: true, sets: true, empty: true, rows: 0 }, null).text.startsWith("Tom has no modules yet"), true)
assert.equal(State.catalog({ listing: true, sets: false, empty: true, rows: 0 }, null).text.startsWith("The catalog is still empty"), true)
assert.equal(State.catalog({ listing: true, rows: 0, query: "zzz" }, null).kind, "empty")
assert.equal(State.catalog({ listing: true, rows: 0, query: "zzz" }, null).text, "No app or module matches “zzz”. Try fewer or other words. Help shows how to find more in a terminal.")
assert.equal(State.catalog({ listing: true, rows: 0 }, null).text, "There is nothing here any more.")

// Help
assert.equal(State.helpSidebar({ topics: 5, searching: true, rows: 0 }, null).text,
  "Nothing found. Try fewer or other words.")
assert.equal(State.helpSidebar({ topics: 0, searching: false, rows: 0 }, null).kind, "error")
assert.equal(State.helpSidebar({ topics: 5, searching: false, rows: 0 }, null).kind, "ready")
assert.equal(State.helpSidebar({ topics: 5, searching: false, rows: 2 }, null).kind, "ready")
assert.equal(State.helpTopic(null, null).kind, "unavailable")
assert.equal(State.helpTopic({ id: "start" }, null).kind, "ready")
assert.equal(State.helpManual({ chapters: [] }, "/m", null).kind, "ready")
assert.equal(State.helpManual(null, "/m", null).kind, "error")
assert.equal(State.diagnostics({ error: "nope", report: {}, gathering: true }, null).kind, "error")
assert.equal(State.diagnostics({ report: {}, gathering: false }, null).kind, "ready")
assert.equal(State.diagnostics({ report: null, gathering: true }, null).text, "Reading…")
assert.equal(State.diagnostics({ report: null, gathering: false }, null).text, "No report has been read yet.")

// Settings
assert.equal(State.updates(null, null).text, "Reading…")
assert.equal(State.updates({ error: "bad", data: null, checking: false }, null).kind, "error")
assert.equal(State.updates({ error: "", data: null, checking: true }, null).text, "Checking…")
assert.equal(State.updates({ error: "", data: null, checking: false }, null).text, "Reading…")
assert.equal(State.updates({ error: "", data: { count: 0 }, checking: false }, null).kind, "ready")
assert.equal(State.updates({ error: "stale", data: { count: 0 }, checking: false }, null).kind, "ready")
assert.equal(State.about({ error: "bad", data: null }, null).kind, "error")
assert.equal(State.about({ error: "", data: null }, null).text, "Reading…")
assert.equal(State.about({ error: "", data: {} }, null).kind, "ready")
assert.equal(State.shortcutEditor({ loaded: false }, null).text, "Reading…")
assert.equal(State.shortcutEditor({ loaded: true, errors: ["a", "b"], count: 2 }, null).kind, "error")
assert.equal(State.shortcutEditor({ loaded: true, errors: ["a", "b"], count: 2 }, null).text.includes("a\nb"), true)
assert.equal(State.shortcutEditor({ loaded: true, errors: [], count: 0 }, null).text, "No action matches.")
assert.equal(State.shortcutEditor({ loaded: true, errors: [], count: 3 }, null).kind, "ready")

// Notification history and menu
assert.equal(State.notifications(0, null).text, "No notifications")
assert.equal(State.notifications(2, null).kind, "ready")
assert.equal(State.menu(0, null).text, "No menu actions are available.")
assert.equal(State.menu(4, null).kind, "ready")

// translator is threaded through with placeholders
const t = (key, values, fallback) => `vi:${key}:` + String(fallback).replace(/\{(\w+)\}/g, (_m, name) => values[name])
assert.equal(State.wifi({ available: false }, 0, t).text,
  "vi:shell.state.networking_off:Networking is not running, so Tom cannot show or join networks.")
assert.equal(State.catalog({ listing: true, rows: 0, query: "cat" }, t).text,
  "vi:shell.catalog.no_match:No app or module matches “cat”. Try fewer or other words. Help shows how to find more in a terminal.")
assert.equal(State.notifications(0, t).text, "vi:shell.ui.no_notifications:No notifications")
EOL
pass "state model chooses loading, empty, unavailable, error and ready states deterministically"

# --- QML runtime against stubs, where PySide6 is available --------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "state notices against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  pass "s0-shell-state-polish"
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
  "$PYTHON" shell/tests/state_polish.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "state notices against stubs"
pass "state notices against stubs"

pass "s0-shell-state-polish"
