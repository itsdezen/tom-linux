#!/bin/bash
# S0 (shortcut editor) — recording keys, search, conflicts and commands in the
# model; and, where PySide6 is available, the page in Settings against
# Quickshell stubs with the real tom command. TOM_QML_PYTHON and TOM_QML_SHOTS
# work as in s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
unset XDG_CONFIG_HOME XDG_STATE_HOME TOM_KEYBINDINGS_FILE HYPRLAND_INSTANCE_SIGNATURE
mkdir -p "$TMP/home" "$TMP/model" "$TMP/data/applications"

if grep -nE 'setText|\.write\(' shell/services/ShortcutEditor.qml; then
  fail "the shortcut editor must write through the tom command"
fi

if command -v node >/dev/null; then
  HOME="$TMP/model" bin/tom keyboard list --json >"$TMP/list.json"
  TOM_ROOT="$PROJECT_ROOT" node - "$TMP/list.json" <<'EOL' || fail "the shortcut editor model"
const assert = require("assert/strict")
const { readFileSync } = require("fs")
const Editor = require(`${process.env.TOM_ROOT}/shell/models/ShortcutEditorModel.js`)
const data = Editor.parse(readFileSync(process.argv[2], "utf8"))
assert.equal(Editor.parse("{"), null)
assert.equal(Editor.parse('{"actions": []}'), null)

// --- pressed keys: key and modifiers as Qt numbers, and the key's position ---
const [SHIFT, CTRL, ALT, SUPER, PAD] = [0x02000000, 0x04000000, 0x08000000, 0x10000000, 0x20000000]
const key = text => text.charCodeAt(0)
const shortcut = (...press) => Editor.pressed(...press).shortcut
assert.equal(shortcut(key("F"), SUPER, 41), "Super+F")
assert.equal(shortcut(key("F"), SHIFT | ALT | CTRL | SUPER, 41), "Super+Ctrl+Alt+Shift+F", "always in the same order")
assert.equal(shortcut(key("#"), SUPER | SHIFT, 12), "Super+Shift+3", "digits go by position")
assert.equal(shortcut(0xe0, SUPER, 19), "Super+0", "on a French keyboard too")
assert.equal(shortcut(key("~"), SUPER | SHIFT, 49), "Super+Shift+`")
assert.equal(shortcut(key(">"), SUPER | SHIFT, 60), "Super+Shift+.")
assert.equal(shortcut(key("+"), SUPER | SHIFT, 21), "Super+Shift+=")
assert.equal(shortcut(key("+"), SUPER, 35), "Super+Plus")
assert.equal(shortcut(0x01000002, SUPER | SHIFT, 23), "Super+Shift+Tab")
assert.equal(shortcut(0x01000005, SUPER | PAD, 104), "Super+Enter")
assert.equal(shortcut(0x01000000, SUPER, 9), "Super+Escape")
assert.equal(shortcut(0x0100003a, 0, 95), "F11", "F keys work alone")
assert.equal(shortcut(0x01000072, 0, 123), "VolumeUp")
assert.deepEqual(Editor.pressed(0x01000000, 0, 9), { cancel: true })
assert.deepEqual(Editor.pressed(0x01000020, SUPER, 50), { held: ["Super", "Shift"] })
for (const [press, why] of [[[key("F"), SHIFT, 41], /Shift\+F needs/], [[0x01000001, 0, 23], /Tab needs/], [[key("1"), SUPER | PAD, 87], /cannot/],
  [[0x01000008, SUPER, 127], /cannot/], [[0x1111, SUPER, 41], /cannot/]]) assert.match(Editor.pressed(...press).problem, why)
// Every key that Tom ships can be recorded or is a mouse button.
const spelled = new Set(data.actions.flatMap(action => action.default).map(text => text.split("+").pop() || "+"))
const qt = { Space: 0x20, Plus: key("+"), Escape: 0x01000000, Tab: 0x01000001, Backspace: 0x01000003, Delete: 0x01000007, Enter: 0x01000004, Print: 0x01000009, Left: 0x01000012,
  Up: 0x01000013, Right: 0x01000014, Down: 0x01000015, PageUp: 0x01000016, PageDown: 0x01000017, F1: 0x01000030, F3: 0x01000032, VolumeDown: 0x01000070, VolumeMute: 0x01000071,
  VolumeUp: 0x01000072, MediaPlay: 0x01000080, MediaPrevious: 0x01000082, MediaNext: 0x01000083, MediaPause: 0x01000085, BrightnessUp: 0x010000b2,
  BrightnessDown: 0x010000b3, KeyboardLight: 0x010000b4, KeyboardLightUp: 0x010000b5, KeyboardLightDown: 0x010000b6, MicrophoneMute: 0x01000113, TouchpadToggle: 0x01000110, TouchpadOn: 0x01000111, TouchpadOff: 0x01000112,
  PowerButton: 0x010000b7 }
for (const name of spelled) if (!/Mouse$/.test(name)) assert.equal(shortcut(qt[name] || key(name), SUPER, 0), `Super+${name}`)

// --- list ---
const ids = (query, changed) => Editor.sections(data, query, changed).flatMap(section => section.ids)
assert.equal(ids("").length, data.actions.length)
assert.deepEqual(ids("full screen"), ["window.fullscreen"])
assert.deepEqual(ids("super+d"), ["desktop.show"], "keys can be searched")
assert.ok(ids("session").includes("session.lock"), "and groups")
assert.deepEqual(ids("zzz"), [])
assert.deepEqual(ids("", true), [])

// --- changes ---
const find = Editor.byId(data, "app.find")
assert.equal(Editor.owner(data, "app.find", "Super+D").id, "desktop.show")
assert.equal(Editor.owner(data, "app.find", "Super+F"), null, "its own key is no conflict")
assert.deepEqual(Editor.replaced(find, "Super+F", "Super+F9"), ["Super+F9"])
assert.deepEqual(Editor.replaced(find, "", "Super+F9"), ["Super+F", "Super+F9"])
assert.deepEqual(Editor.replaced(find, "", "Super+F"), ["Super+F"])
const guard = ["--if-revision", data.revision]
assert.deepEqual(Editor.command(data, "app.find", ["Super+F9"]), ["keyboard", "bind", "--replace", ...guard, "app.find", "Super+F9"])
assert.deepEqual(Editor.command(data, "app.find", []).slice(-2), ["app.find", "none"])
assert.deepEqual(Editor.command(data, "app.find", ["Super+F"]), ["keyboard", "reset", ...guard, "app.find"], "the default is not written down")
const taken = { ...data, actions: data.actions.map(action => action.id === "app.save" ? { ...action, shortcuts: ["Super+F"], place: "a.conf:1" }
  : action.id === "app.find" ? { ...action, shortcuts: [], lost: [{ text: "Super+F", to: "Save" }] } : action) }
assert.equal(Editor.command(taken, "app.find", ["Super+F"])[1], "bind", "unless another action has it")
assert.equal(Editor.note(Editor.byId(taken, "app.find")), 'Super+F is used by "Save".')
assert.equal(Editor.note(Editor.byId(taken, "app.save")), "Changed. Default: Super+S.")
assert.equal(Editor.note(Editor.byId(data, "tab.next")), "Belongs to the apps.")
assert.deepEqual(Editor.sections(taken, "", true).flatMap(section => section.ids), ["app.find", "app.save"])
assert.deepEqual([Editor.changedCount(taken), Editor.resetRows(taken)], [1, [{ title: "Save", from: "Super+F", to: "Super+S" }]])
assert.equal(Editor.errorText("tom: warning: a\ntom: b\n"), "b")
EOL
  pass "the shortcut editor model"
else
  skip "the shortcut editor model" "node not found"
fi

PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "the shortcut editor against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
env -u TOM_TARGET_ROOT HOME="$TMP/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" \
  TOM_PATH="$PROJECT_ROOT" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/shortcut_editor.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "the shortcut editor against stubs"

pass "s0-shortcut-editor"
