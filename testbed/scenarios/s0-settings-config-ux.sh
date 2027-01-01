#!/bin/bash
# S0 (settings config UX) — plain-file config UX in Settings: config and real
# paths for symlinked dotfiles files, copy/open actions through the settings
# seam, link-safe writes, outside-change reload/conflict notices (model events
# and fixtures, no restart), localized labels and, where
# PySide6 is available, the Settings window against Quickshell stubs.
# TOM_QML_PYTHON and TOM_QML_SHOTS work as in s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for file in \
  shell/models/SettingsModel.js shell/services/Settings.qml shell/settings/Page.qml \
  shell/tests/settings_config_ux.py shell/i18n/en.json shell/i18n/vi.json; do
  assert_file "$PROJECT_ROOT/$file"
done
python3 -m py_compile shell/tests/settings_config_ux.py
bash -n testbed/scenarios/s0-settings-config-ux.sh
# The window only draws: opening and copying go through the service, and the
# files are watched by the service at both ends of a link.
for needle in "Model.watchTargets" "Model.reloadEvent" "Model.hasAbsentFile" "openFile(path)"; do
  grep -qF "$needle" shell/services/Settings.qml || fail "Settings.qml does not use $needle"
done
for needle in "Model.fileRows" "shell.settings.copy_real_path" "root.settings.openFile(file.modelData.realPath)"; do
  grep -qF "$needle" shell/settings/Page.qml || fail "Page.qml does not use $needle"
done
if grep -nE 'Process|execDetached|FileView|setText|xdg-open' shell/settings/*.qml; then
  fail "the Settings window reaches past its service"
fi
pass "settings config UX files and wiring are present"

# --- catalogs and new i18n keys ------------------------------------------------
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
for key in shell.settings.real_path shell.settings.copy_real_path shell.settings.open_file \
  shell.settings.changed_disk shell.settings.changed_disk_unsaved; do
  assert_eq "$(jq -r --arg k "$key" '.strings[$k] | type' shell/i18n/en.json)" string "$key English"
  assert_eq "$(jq -r --arg k "$key" '.strings[$k] | type' shell/i18n/vi.json)" string "$key Vietnamese"
done
grep -qF '"shell.settings.real_path"' shell/models/SettingsModel.js || fail "SettingsModel does not use shell.settings.real_path"
grep -qF '"shell.settings.changed_disk"' shell/models/SettingsModel.js || fail "SettingsModel does not use shell.settings.changed_disk"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.settings.real_path --locale vi 'path=~/dotfiles/keyboard.conf')" \
  "Đường dẫn thật: ~/dotfiles/keyboard.conf" "Vietnamese real path label"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.settings.real_path --locale en 'path=~/dotfiles/keyboard.conf')" \
  "Real path: ~/dotfiles/keyboard.conf" "English real path label"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.settings.copy_real_path --locale vi)" \
  "Sao chép đường dẫn thật" "Vietnamese copy real path"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.settings.copy_real_path --locale en)" \
  "Copy real path" "English copy real path"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.settings.changed_disk --locale vi names=keyboard.conf)" \
  "keyboard.conf đã thay đổi trên đĩa — đã tải lại." "Vietnamese reload notice"
pass "settings config UX keys validate and translate for English and Vietnamese"

# --- the settings engine seam: symlinked dotfiles files and revisions ----------
ENGINE_HOME="$TMP/engine/home"
mkdir -p "$ENGINE_HOME/dotfiles" "$ENGINE_HOME/.config/tom" "$ENGINE_HOME/.local/state"
printf '# mine\nlayout = us\n' >"$ENGINE_HOME/dotfiles/keyboard.conf"
printf '{"mine":{"a":1}}\n' >"$ENGINE_HOME/dotfiles/shell.json"
ln -s ../../dotfiles/keyboard.conf "$ENGINE_HOME/.config/tom/keyboard.conf"
ln -s "$ENGINE_HOME/dotfiles/shell.json" "$ENGINE_HOME/.config/tom/shell.json"
engine_tom() {
  env -u TOM_TARGET_ROOT -u TOM_CONFIG_DIR -u TOM_STATE_DIR -u TOM_THEMES_DIR -u TOM_STYLES_DIR \
    -u TOM_MODULES_DIR -u TOM_CATALOG_FILE -u TOM_PACKAGE_BACKEND -u TOM_PKG_BACKEND \
    -u TOM_SERVICE_BACKEND -u TOM_STATE_FILE -u TOM_PROC_ROOT -u TOM_SYS_ROOT -u TOM_IMAGE_ROOT \
    HOME="$ENGINE_HOME" XDG_CONFIG_HOME="$ENGINE_HOME/.config" XDG_STATE_HOME="$ENGINE_HOME/.local/state" \
    "$PROJECT_ROOT/bin/tom" "$@"
}
engine_tom settings list --json >"$TMP/engine/list.json" || fail "tom settings list --json with dotfiles links"
assert_eq "$(jq -r '.files[] | select(.name == "keyboard.conf") | .path' "$TMP/engine/list.json")" \
  "$ENGINE_HOME/.config/tom/keyboard.conf" "engine reports the config path"
assert_eq "$(jq -r '.files[] | select(.name == "keyboard.conf") | .exists' "$TMP/engine/list.json")" \
  true "engine reports the linked file exists"
linked=$(jq -r '.files[] | select(.name == "keyboard.conf") | .linked_to' "$TMP/engine/list.json")
assert_eq "$(python3 -c 'import os,sys; print(os.path.normpath(sys.argv[1]))' "$linked")" \
  "$ENGINE_HOME/dotfiles/keyboard.conf" "engine resolves the relative dotfiles link"
assert_eq "$(jq -r '.files[] | select(.name == "shell.json") | .linked_to' "$TMP/engine/list.json")" \
  "$ENGINE_HOME/dotfiles/shell.json" "engine resolves an absolute dotfiles link"
assert_eq "$(jq -c '.files[] | select(.name == "input.conf") | [.exists, .linked_to]' "$TMP/engine/list.json")" \
  '[false,null]' "an absent config file is reported with a path and no link"

engine_tom settings set keyboard.layout de >/dev/null || fail "set through a relative dotfiles link"
assert_contains "$(cat "$ENGINE_HOME/dotfiles/keyboard.conf")" "layout = de" "relative link target update"
assert_contains "$(cat "$ENGINE_HOME/dotfiles/keyboard.conf")" "# mine" "comments kept through the link"
[[ -L $ENGINE_HOME/.config/tom/keyboard.conf ]] || fail "a relative symlink was replaced"
assert_eq "$(readlink "$ENGINE_HOME/.config/tom/keyboard.conf")" "../../dotfiles/keyboard.conf" \
  "the relative link itself is unchanged"
engine_tom settings set dock.autohide true >/dev/null || fail "set through an absolute dotfiles link"
assert_eq "$(jq -c . "$ENGINE_HOME/dotfiles/shell.json")" '{"mine":{"a":1},"dock":{"autohide":true}}' \
  "absolute link target update keeps unknown JSON keys"
[[ -L $ENGINE_HOME/.config/tom/shell.json ]] || fail "an absolute symlink was replaced"

rev=$(engine_tom settings get --json keyboard.layout | jq -r .revision)
printf '# mine\nlayout = fr\n' >"$ENGINE_HOME/dotfiles/keyboard.conf"
status=0
engine_tom settings set --if-revision "$rev" keyboard.layout us 2>"$TMP/engine/conflict.err" || status=$?
assert_eq "$status" 3 "a stale revision exits 3"
assert_contains "$(cat "$TMP/engine/conflict.err")" "changed on disk" "the conflict names the changed file"
assert_contains "$(cat "$ENGINE_HOME/dotfiles/keyboard.conf")" "layout = fr" "the newer outside edit stays"
[[ -L $ENGINE_HOME/.config/tom/keyboard.conf ]] || fail "the conflict replaced the symlink"
engine_tom settings reset keyboard.layout >/dev/null || fail "reset through a dotfiles link"
assert_not_contains "$(cat "$ENGINE_HOME/dotfiles/keyboard.conf")" "layout =" "reset edits the target"
assert_contains "$(cat "$ENGINE_HOME/dotfiles/keyboard.conf")" "# mine" "reset keeps comments in the target"
[[ -L $ENGINE_HOME/.config/tom/keyboard.conf ]] || fail "reset replaced the symlink"
engine_tom settings set mouse.left-handed true >/dev/null || fail "create a new input.conf"
engine_tom settings list --json >"$TMP/engine/list-after.json"
assert_eq "$(jq -c '.files[] | select(.name == "input.conf") | [.exists, .linked_to]' "$TMP/engine/list-after.json")" \
  '[true,null]' "a created file is reported as a regular file"
pass "settings engine resolves links, writes through them and reports conflicts"

# --- model tests (Node) --------------------------------------------------------
command -v node >/dev/null || { skip "settings config UX model" "node not found"; exit 0; }
PROJECT_ROOT="$PROJECT_ROOT" ENGINE_LIST="$TMP/engine/list.json" ENGINE_HOME="$ENGINE_HOME" node <<'EOL' || fail "settings config UX model"
const assert = require("assert/strict")
const fs = require("fs")
const root = process.env.PROJECT_ROOT
const model = name => require(`${root}/shell/models/${name}.js`)
const Settings = model("SettingsModel"), I18n = model("I18nModel")
const coreEn = fs.readFileSync(`${root}/i18n/en.json`, "utf8")
const coreVi = fs.readFileSync(`${root}/i18n/vi.json`, "utf8")
const shellEn = fs.readFileSync(`${root}/shell/i18n/en.json`, "utf8")
const shellVi = fs.readFileSync(`${root}/shell/i18n/vi.json`, "utf8")
const en = I18n.merge(coreEn, coreEn, shellEn, shellEn)
const vi = I18n.merge(coreEn, coreVi, shellEn, shellVi)
const tEn = (key, values, fallback) => I18n.translate(en, key, values, fallback)
const tVi = (key, values, fallback) => I18n.translate(vi, key, values, fallback)
const registry = Settings.parse(fs.readFileSync(`${root}/shell/settings/registry.json`, "utf8"))

// --- path cleanup, real path and open target -----------------------------------
assert.equal(Settings.cleanPath("/h/.config/tom/../../dotfiles/keyboard.conf"), "/h/dotfiles/keyboard.conf")
assert.equal(Settings.cleanPath("/h/./a//b/../c/"), "/h/a/c")
assert.equal(Settings.cleanPath("/../../h"), "/h")
assert.equal(Settings.cleanPath("a/../b"), "b")
assert.equal(Settings.cleanPath("").toString(), "")
const rawLink = {
  name: "keyboard.conf", path: "/h/.config/tom/keyboard.conf", exists: true, revision: "r1",
  linked_to: "/h/.config/tom/../../dotfiles/keyboard.conf"
}
const rawRegular = { name: "language.conf", path: "/h/.config/tom/language.conf", exists: false, revision: "absent", linked_to: null }
assert.equal(Settings.realPath(rawLink), "/h/dotfiles/keyboard.conf")
assert.equal(Settings.realPath(rawRegular), "/h/.config/tom/language.conf")
assert.equal(Settings.realPath(null), "")
assert.equal(Settings.realPath({}), "")

// --- fileRows: config path, real path and localized labels ---------------------
const themeFile = {
  name: "active-theme", path: "/usr/share/tom/themes/tom-dark/theme.json", exists: true,
  revision: "r2", read_only: true, linked_to: null
}
const data = {
  pages: registry.pages,
  settings: [
    { key: "keyboard.layout", page: "keyboard", file: rawLink.path },
    { key: "language.locale", page: "language", file: rawRegular.path },
    { key: "appearance.accent", page: "appearance", file: themeFile.path }
  ],
  files: [rawLink, rawRegular, themeFile]
}
assert.deepEqual(Settings.files(data, "keyboard"), [{ path: "/h/.config/tom/keyboard.conf", exists: true }],
  "files() keeps its existing shape")
const rows = Settings.fileRows(data, "keyboard", "/h", tEn)
assert.equal(rows.length, 1)
const row = rows[0]
assert.equal(row.name, "keyboard.conf")
assert.equal(row.path, "/h/.config/tom/keyboard.conf")
assert.equal(row.exists, true)
assert.equal(row.linked, true)
assert.equal(row.linkedTo, "/h/dotfiles/keyboard.conf")
assert.equal(row.realPath, "/h/dotfiles/keyboard.conf")
assert.equal(row.display, "~/.config/tom/keyboard.conf")
assert.equal(row.realDisplay, "~/dotfiles/keyboard.conf")
assert.equal(row.createdText, "")
assert.equal(row.realText, "Real path: ~/dotfiles/keyboard.conf")
assert.equal(Settings.realPath(row), "/h/dotfiles/keyboard.conf", "realPath accepts a fileRows row too")
const viRows = Settings.fileRows(data, "keyboard", "/h", tVi)
assert.equal(viRows[0].realText, "Đường dẫn thật: ~/dotfiles/keyboard.conf")
const absentRows = Settings.fileRows(data, "language", "/h", tVi)
assert.equal(absentRows.length, 1)
assert.equal(absentRows[0].linked, false)
assert.equal(absentRows[0].linkedTo, "")
assert.equal(absentRows[0].realPath, "/h/.config/tom/language.conf")
assert.equal(absentRows[0].realDisplay, "~/.config/tom/language.conf")
assert.equal(absentRows[0].realText, "")
assert.equal(absentRows[0].exists, false)
assert.equal(absentRows[0].createdText, "Được tạo khi thay đổi lần đầu")
assert.equal(Settings.fileRows(data, "appearance", "/h", tEn).length, 0,
  "read-only theme files are not editable rows")
assert.equal(Settings.fileRows({ pages: registry.pages, settings: [], files: [rawLink] }, "keyboard", "/h", tEn).length, 0,
  "files without a setting on the page are left out")

// --- watch targets and absent files --------------------------------------------
assert.deepEqual(Settings.watchTargets([rawLink, rawRegular]), [
  "/h/.config/tom/keyboard.conf", "/h/.config/tom/../../dotfiles/keyboard.conf", "/h/.config/tom/language.conf"
], "both ends of a link are watched, without duplicates")
assert.deepEqual(Settings.watchTargets([rawRegular, rawRegular]), ["/h/.config/tom/language.conf"])
assert.deepEqual(Settings.watchTargets(null), [])
assert.deepEqual(Settings.watchTargets([]), [])
assert.equal(Settings.hasAbsentFile([rawLink]), false)
assert.equal(Settings.hasAbsentFile([rawLink, rawRegular]), true)
assert.equal(Settings.hasAbsentFile([]), false)
assert.equal(Settings.hasAbsentFile(null), false)

// --- outside-change events and localized reload notices ------------------------
const reading = (...files) => ({ files: files.map(([path, revision, exists]) => ({ path, revision, exists: exists !== false })) })
assert.deepEqual(Settings.changedFiles(reading(["/a", "absent", false]), reading(["/a", "h1", true])), ["/a"],
  "a file created outside is a change")
assert.deepEqual(Settings.changedFiles(reading(["/a", "h1", true]), reading(["/a", "absent", false])), ["/a"],
  "a file removed outside is a change")
assert.deepEqual(Settings.changedFiles(reading(["/a", "h1"]), reading(["/a", "h2"])), ["/a"], "an outside edit is a change")
assert.deepEqual(Settings.changedFiles(reading(["/a", "h1"]), reading(["/a", "h1"], ["/b", "h1"])), [],
  "a file appearing in the list is not a change on disk")
assert.deepEqual(Settings.changedFiles(null, reading(["/a", "h1"])), [])

const own = Settings.reloadEvent(["/h/keyboard.conf"], false, tEn)
assert.deepEqual(own.changed, ["/h/keyboard.conf"])
assert.equal(own.notice, "keyboard.conf changed on disk — reloaded.")
assert.equal(own.canApply, true)
const viConflict = Settings.reloadEvent(["/h/shell.json"], true, tVi)
assert.equal(viConflict.notice, "shell.json đã thay đổi trên đĩa — đã tải lại. Thay đổi của bạn chưa được lưu.")
assert.equal(viConflict.canApply, false)
assert.deepEqual(Settings.reloadEvent([], false, tEn), { changed: [], notice: "", canApply: false })
const refused = Settings.reloadEvent([], true, tEn)
assert.equal(refused.notice, "The file changed on disk — reloaded. Your change was not saved.")
assert.equal(refused.canApply, false)
assert.equal(Settings.reloadEvent(["/h/shell.json", "/h/keyboard.conf"], false, tEn).canApply, true)

// --- real engine listing + symlink targets -------------------------------------
const engineList = JSON.parse(fs.readFileSync(process.env.ENGINE_LIST, "utf8"))
const engineHome = process.env.ENGINE_HOME
const keyboard = Settings.fileRows(engineList, "keyboard", engineHome, tVi).find(file => file.name === "keyboard.conf")
assert.ok(keyboard, "the engine listing has a keyboard.conf row")
assert.equal(keyboard.exists, true)
assert.equal(keyboard.linked, true)
assert.equal(keyboard.realPath, `${engineHome}/dotfiles/keyboard.conf`)
assert.equal(keyboard.display, "~/.config/tom/keyboard.conf")
assert.equal(keyboard.realDisplay, "~/dotfiles/keyboard.conf")
assert.equal(keyboard.realText, "Đường dẫn thật: ~/dotfiles/keyboard.conf")
assert.equal(Settings.realPath(keyboard), `${engineHome}/dotfiles/keyboard.conf`)
const shellRow = Settings.fileRows(engineList, "appearance", engineHome, tEn).find(file => file.name === "shell.json")
assert.ok(shellRow, "the engine listing has a shell.json row")
assert.equal(shellRow.linked, true)
assert.equal(shellRow.realPath, `${engineHome}/dotfiles/shell.json`)
assert.equal(shellRow.realText, "Real path: ~/dotfiles/shell.json")
assert.equal(Settings.realPath(shellRow), `${engineHome}/dotfiles/shell.json`)
EOL
pass "settings models expose real paths, open targets, watchers and reload events"

# --- QML runtime against stubs, where PySide6 is available --------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "settings config UX against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi

Q="$TMP/qml"
mkdir -p "$Q/home" "$Q/data/applications"
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
  -u TOM_MODULES_DIR -u TOM_CATALOG_FILE -u TOM_PACKAGE_BACKEND -u TOM_PKG_BACKEND \
  -u TOM_SERVICE_BACKEND -u TOM_STATE_FILE -u TOM_PROC_ROOT -u TOM_SYS_ROOT -u TOM_IMAGE_ROOT -u TOM_LANG \
  HOME="$Q/home" XDG_DATA_HOME="$Q/data" XDG_DATA_DIRS="$Q/none" \
  TOM_PATH="$PROJECT_ROOT" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/settings_config_ux.py "$PROJECT_ROOT" "$Q" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "settings config UX against stubs"
pass "settings config UX against stubs"

pass "s0-settings-config-ux"
