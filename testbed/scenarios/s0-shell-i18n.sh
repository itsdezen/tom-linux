#!/bin/bash
# S0 (shell i18n) — the shell catalogs, English fallback, placeholder checks,
# the plain-file language setting, the pure JS translation model and, where
# PySide6 is available, the live language switch against Quickshell stubs.
# TOM_QML_PYTHON and TOM_QML_SHOTS work as in s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for file in \
  shell/i18n/en.json shell/i18n/vi.json shell/i18n/shell-i18n.py shell/i18n/shell-i18n.sh \
  shell/models/I18nModel.js shell/services/I18n.qml shell/tests/i18n.py; do
  assert_file "$PROJECT_ROOT/$file"
done
bash -n shell/i18n/shell-i18n.sh
python3 -m py_compile shell/i18n/shell-i18n.py
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning shell/i18n/shell-i18n.sh
fi
pass "shell i18n files, tool, model, service and docs are present and lint clean"

# --- catalogs match the schema, are complete and stay in the shell namespace ---
for locale in en vi; do
  python3 -m json.tool "$PROJECT_ROOT/shell/i18n/$locale.json" >/dev/null || fail "shell/$locale.json is not JSON"
  errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/i18n/schema/catalog.schema.json" \
    -f "$PROJECT_ROOT/lib/tom/validate.jq" "$PROJECT_ROOT/shell/i18n/$locale.json")
  [[ -z $errors ]] || fail "shell/i18n/$locale.json does not match the catalog schema: $errors"
done
python3 shell/i18n/shell-i18n.py validate >"$TMP/validate"
assert_contains "$(cat "$TMP/validate")" "ok - shell catalogs validate (en, vi;" "catalog validation"
python3 shell/i18n/shell-i18n.py missing --locale vi >"$TMP/missing" || fail "Vietnamese shell catalog has missing keys"
[[ ! -s $TMP/missing ]] || fail "Vietnamese shell catalog is missing: $(cat "$TMP/missing")"
assert_eq "$(jq -r '[.strings | keys[] | select(startswith("shell.") | not)] | length' shell/i18n/en.json)" 0 \
  "every shell key is in the shell namespace"
assert_eq "$(jq -r '[.strings | keys[] | select(startswith("shell."))] | length' i18n/en.json)" 0 \
  "the core catalog contains no shell keys"
assert_eq "$(python3 shell/i18n/shell-i18n.py merged --locale vi --json | jq -r '.strings["shell.menu.lock"]')" "Khóa" \
  "merged Vietnamese lookup"
assert_eq "$(python3 shell/i18n/shell-i18n.py t update.check.offline --locale vi)" "Máy tính này đang ngoại tuyến." \
  "core catalog keys are consumed read-only in the shell merge"
for forbidden in 'urllib' 'requests' 'socket' 'http://' 'https://'; do
  if grep -RIl "$forbidden" shell/models/I18nModel.js shell/services/I18n.qml shell/i18n/shell-i18n.py >/dev/null 2>&1; then
    fail "shell i18n must stay offline (found $forbidden)"
  fi
done
pass "shell catalogs validate, are complete for Vietnamese, offline and namespaced"

# --- placeholders, unknown keys, duplicate keys and fallback through the tool --
mkdir -p "$TMP/root/i18n" "$TMP/root/shell/i18n"
cp i18n/en.json i18n/vi.json "$TMP/root/i18n/"
cp shell/i18n/en.json shell/i18n/vi.json "$TMP/root/shell/i18n/"
python3 - "$TMP/root" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
vi = json.loads((root / "shell/i18n/vi.json").read_text())
del vi["strings"]["shell.menu.lock"]
(root / "shell/i18n/vi.json").write_text(json.dumps(vi, ensure_ascii=False, indent=2) + "\n")
PY
code=0
out=$(TOM_SHELL_I18N_ROOT="$TMP/root" python3 shell/i18n/shell-i18n.py missing --locale vi --json) || code=$?
assert_eq "$code" 1 "missing translation exits 1"
assert_eq "$(jq -c .missing <<<"$out")" '["shell.menu.lock"]' "missing key is reported"
assert_eq "$(TOM_SHELL_I18N_ROOT="$TMP/root" python3 shell/i18n/shell-i18n.py t shell.menu.lock --locale vi)" "Lock" \
  "a missing translation falls back to English"
assert_eq "$(TOM_SHELL_I18N_ROOT="$TMP/root" python3 shell/i18n/shell-i18n.py t shell.menu.lock --locale vi --json | jq -c '[.locale, .fallback, .text]')" \
  '["vi",true,"Lock"]' "fallback is reported in JSON"
TOM_SHELL_I18N_ROOT="$TMP/root" python3 shell/i18n/shell-i18n.py validate >/dev/null || fail "missing translations must still validate (fallback)"
pass "missing translations fall back to English and are reported"

python3 - "$TMP/root" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
en = json.loads((root / "shell/i18n/en.json").read_text())
vi = json.loads((root / "shell/i18n/vi.json").read_text())
vi["strings"]["shell.menu.lock"] = "Khóa"
en["strings"]["shell.test.bad"] = "Bad {not-valid}"
vi["strings"]["shell.test.bad"] = "Sai {not-valid}"
en["strings"]["shell.test.pair"] = "Hello {name}"
vi["strings"]["shell.test.pair"] = "Chào {other}"
(root / "shell/i18n/en.json").write_text(json.dumps(en, ensure_ascii=False, indent=2) + "\n")
(root / "shell/i18n/vi.json").write_text(json.dumps(vi, ensure_ascii=False, indent=2) + "\n")
PY
code=0
out=$(TOM_SHELL_I18N_ROOT="$TMP/root" python3 shell/i18n/shell-i18n.py validate 2>&1) || code=$?
assert_eq "$code" 1 "malformed placeholders fail validation"
assert_contains "$out" "malformed placeholder" "malformed placeholder is named"
assert_contains "$out" "placeholders" "mismatched placeholders are named"
cp shell/i18n/en.json shell/i18n/vi.json "$TMP/root/shell/i18n/"
vi_dup='{"format": 1, "locale": "vi", "name": "Tiếng Việt", "strings": {"shell.menu.lock": "Khóa", "shell.menu.lock": "Lần nữa"}}'
printf '%s' "$vi_dup" >"$TMP/root/shell/i18n/vi.json"
if out=$(TOM_SHELL_I18N_ROOT="$TMP/root" python3 shell/i18n/shell-i18n.py validate 2>&1); then fail "duplicate keys must fail"; fi
assert_contains "$out" "duplicate JSON key" "duplicate key is reported"
cp shell/i18n/vi.json "$TMP/root/shell/i18n/vi.json"
python3 - "$TMP/root" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
vi = json.loads((root / "shell/i18n/vi.json").read_text())
vi["strings"]["shell.unknown.extra"] = "Thừa"
(root / "shell/i18n/vi.json").write_text(json.dumps(vi, ensure_ascii=False, indent=2) + "\n")
PY
if out=$(TOM_SHELL_I18N_ROOT="$TMP/root" python3 shell/i18n/shell-i18n.py validate 2>&1); then fail "unknown localized keys must fail"; fi
assert_contains "$out" "not in en.json" "unknown localized key is reported"
if out=$(python3 shell/i18n/shell-i18n.py t shell.menu.lock --locale zz 2>&1); then fail "unknown explicit locale must fail"; fi
assert_contains "$out" "unknown locale: zz" "unknown explicit locale error"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.help.topic.start.section.open.b0 --locale vi shell_search=Super+Space)" \
  "Nhấn Super+Space, gõ vài chữ cái đầu của tên rồi nhấn Enter. Cùng ô đó còn tính phép tính, tìm cài đặt và chạy các hành động như Khóa." \
  "shell translation with a shortcut placeholder"
pass "placeholder, duplicate-key and unknown-key validation and translation work"

# --- the plain-file language setting through the settings engine --------------
export HOME=/home/ada
TOM_TARGET_ROOT="$TMP/root/home" ; mkdir -p "$TOM_TARGET_ROOT"
export TOM_TARGET_ROOT
unset XDG_CONFIG_HOME XDG_STATE_HOME
LANG_CONF="$TOM_TARGET_ROOT/home/ada/.config/tom/language.conf"
assert_eq "$(bin/tom settings get language.locale)" "en" "English is the default language"
assert_eq "$(bin/tom settings get language.locale --json | jq -c '[.file, .source]')" \
  "[\"$LANG_CONF\",\"default\"]" "the default points at the plain file"
bin/tom settings set --dry-run language.locale vi >/dev/null
[[ ! -e $LANG_CONF ]] || fail "a dry run must not write language.conf"
bin/tom settings set language.locale vi >/dev/null
assert_eq "$(cat "$LANG_CONF")" "language = vi" "the setting is a plain line in language.conf"
assert_eq "$(bin/tom settings get language.locale --json | jq -c '[.value, .source]')" '["vi","config"]' "the value reads back"
assert_contains "$(bin/tom settings list language)" "language.locale" "the language page lists its setting"
if out=$(bin/tom settings set language.locale tlh 2>&1); then fail "an unknown language must be refused"; fi
assert_contains "$out" "must be one of: en, af" "the refused language names the choices"
assert_eq "$(cat "$LANG_CONF")" "language = vi" "a refused value writes nothing"
bin/tom settings reset language.locale >/dev/null
assert_eq "$(cat "$LANG_CONF" 2>/dev/null || true)" "" "reset removes the language line"
assert_eq "$(bin/tom settings get language.locale)" "en" "reset returns to English"
mkdir -p "$TOM_TARGET_ROOT/home/ada/dotfiles" "$TOM_TARGET_ROOT/home/ada/.config/tom"
: >"$TOM_TARGET_ROOT/home/ada/dotfiles/language.conf"
rm -f "$LANG_CONF"
ln -s ../../dotfiles/language.conf "$LANG_CONF"
bin/tom settings set language.locale vi >/dev/null
[[ -L $LANG_CONF ]] || fail "a symlinked language.conf must stay a link"
assert_eq "$(cat "$TOM_TARGET_ROOT/home/ada/dotfiles/language.conf")" "language = vi" "the link target receives the line"
pass "language.locale is a plain-file setting with validation, reset and dotfile-safe writes"

# --- the shell helper reads the same plain file -------------------------------
export TOM_SHELL_I18N_ROOT="$PROJECT_ROOT"
# shellcheck source=../../shell/i18n/shell-i18n.sh
source shell/i18n/shell-i18n.sh
assert_eq "$(tom_shell_language_locale "$LANG_CONF")" "vi" "the helper reads Vietnamese"
printf 'language = fr\n' >"$TMP/unknown.conf"
assert_eq "$(tom_shell_language_locale "$TMP/unknown.conf")" "en" "the helper falls back to English for unknown values"
printf 'language = vi_VN.UTF-8\n' >"$TMP/regional.conf"
assert_eq "$(tom_shell_language_locale "$TMP/regional.conf")" "vi" "a regional locale maps to its language"
assert_eq "$(tom_shell_language_locale "$TMP/absent.conf")" "en" "a missing file means English"
assert_eq "$(tom_shell_language_available | tr '\n' ' ')" "en vi " "the helper lists available locales"
pass "shell language helper matches the runtime resolution and fallback"

unset TOM_TARGET_ROOT HOME

# --- model tests (Node) --------------------------------------------------------
command -v node >/dev/null || { skip "shell i18n models" "node not found"; exit 0; }
TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "shell i18n models"
const assert = require("assert/strict")
const fs = require("fs")
const root = process.env.TOM_ROOT
const model = name => require(`${root}/shell/models/${name}.js`)
const I18n = model("I18nModel"), Settings = model("SettingsModel"), Menu = model("MenuModel")
const Welcome = model("WelcomeModel"), Help = model("HelpModel"), Lock = model("LockModel")
const Status = model("StatusModel"), Catalog = model("CatalogModel"), Shortcut = model("ShortcutModel")
const System = model("SystemModel")

const coreEn = fs.readFileSync(`${root}/i18n/en.json`, "utf8")
const coreVi = fs.readFileSync(`${root}/i18n/vi.json`, "utf8")
const shellEn = fs.readFileSync(`${root}/shell/i18n/en.json`, "utf8")
const shellVi = fs.readFileSync(`${root}/shell/i18n/vi.json`, "utf8")
const vi = I18n.merge(coreEn, coreVi, shellEn, shellVi)
const t = (key, values, fallback) => I18n.translate(vi, key, values, fallback)

// --- the pure model: locale, merge, fallback, formatting, validation ----------
assert.equal(I18n.normalizeLocale("vi_VN.UTF-8"), "vi-vn")
assert.equal(I18n.confValue("# x\nlanguage = en\nlanguage = vi  # mine\n", "language"), "vi")
assert.equal(I18n.localeFrom("", ["en", "vi"]), "en")
assert.equal(I18n.localeFrom("language = vi\n", ["en", "vi"]), "vi")
assert.equal(I18n.localeFrom("language = vi_VN.UTF-8\n", ["en", "vi"]), "vi")
assert.equal(I18n.formatsFrom("language = vi\nlocale = en_GB.UTF-8\n"), "en_GB", "dates follow the region")
assert.equal(I18n.formatsFrom("language = vi\n"), "vi", "or else the language")
assert.equal(I18n.dateFormat("ddd d MMM  HH:mm", "Thứ 2"), "ddd, d MMM  HH:mm", "a numbered day stands apart from the date")
assert.equal(I18n.dateFormat("ddd d MMM  HH:mm", "Mon"), "ddd d MMM  HH:mm")
assert.equal(I18n.dateFormat("HH:mm", "Thứ 2"), "HH:mm")
const manifests = [{ id: "office", name: "Office", description: "Other words." }]
const translated = Catalog.modules({ modules: manifests }, null, "", (key, text) => JSON.parse(shellEn).strings[key] === text ? vi[key] : text)
assert.deepEqual([translated[0].name, translated[0].description], ["Văn phòng", "Other words."], "a manifest that says something else is shown as it is")
const Message = model("MessageModel"), said = (text, names) => Message.translate(text, t, names)
const quoted = text => text.replace(/\$\([^)]*\)+|\$\{?\w+\}?|%s/g, "Tom").replace(/''|\\"/g, "")
for (const file of ["lib/tom/catalog-jobs.sh", "lib/tom/modules.sh"]) {
  const source = fs.readFileSync(`${root}/${file}`, "utf8"), texts = []
  for (const found of source.matchAll(/printf '(?:\w+\\t)?([A-Z%][^'\n]* [^'\n]*\.)'|message(?:=|: )"([^"\n]*(?:"\$[^"\n]*")?[^"\n]*\.)"/g)) texts.push(quoted(found[1] || found[2]))
  assert.ok(texts.length > 9, `${file} still has its messages where this test looks`)
  for (const text of texts) assert.notEqual(said(text), text, `MessageModel.js knows: ${text}`)
}
for (const [, hint] of fs.readFileSync(`${root}/bin/tom-rollcall`, "utf8").matchAll(/hints\+=\("([^"]*)"\)/g))
  assert.notEqual(said(quoted(hint)), quoted(hint), `MessageModel.js knows the hint: ${hint}`)
assert.equal(Message.translate("Office is needed by Media, Printing, and so it stays."), "Office is needed by Media, Printing, and so it stays.", "English stays as the command says it")
assert.equal(said("Office is needed by Media, and so it stays.", { Office: "Văn phòng", Media: "Đa phương tiện" }), "Văn phòng được giữ lại vì Đa phương tiện cần đến.")
assert.equal(said("error: something new"), "error: something new")
for (const id of fs.readdirSync(`${root}/modules`)) {
  if (!fs.existsSync(`${root}/modules/${id}/module.json`)) continue
  const manifest = JSON.parse(fs.readFileSync(`${root}/modules/${id}/module.json`, "utf8")), key = `shell.module.${manifest.id.replace(/-/g, "_")}`
  for (const part of ["name", "description"]) {
    assert.equal(JSON.parse(shellEn).strings[`${key}.${part}`], manifest[part], `${key}.${part} in shell/i18n/en.json is what ${id}/module.json says`)
  }
}
assert.equal(Shortcut.keysText("Alt+VolumeUp"), "Alt+Volume Up", "keys are named as people read them")
assert.equal(Shortcut.keysText("Super+Ctrl+F3"), "Super+Ctrl+F3")
assert.equal(Shortcut.keysText("Super+LeftMouse", (key) => key), "Super+shell.key.left_mouse")
for (const action of JSON.parse(fs.readFileSync(`${root}/config/hypr/keybindings.json`, "utf8")).actions)
  for (const keys of [].concat(action.modern || [], action.classic || []))
    Shortcut.keysText(keys, (key, _values, fallback) => { assert.ok(vi[key], key + " has a name"); return fallback })
assert.equal(I18n.formatsFrom(""), "", "or else the session")
assert.equal(I18n.localeFrom("language = fr\n", ["en", "vi"]), "fr", "a locale without a catalog still resolves; keys fall back to English")
assert.equal(I18n.localeFrom("language = de_DE.UTF-8\n", ["en", "vi"]), "de", "regional language values map to their language")
assert.equal(I18n.localeFrom("language = {oops}\n", ["en", "vi"]), "en", "malformed file falls back to English")
const localeData = fs.readFileSync(`${root}/config/i18n/locales.json`, "utf8")
assert.equal(I18n.formatLocale("en", localeData), "en-US", "formats follow the interface language, not the region")
assert.equal(I18n.formatLocale("vi", localeData), "vi-VN")
assert.equal(I18n.formatLocale("fr", localeData), "fr-FR")
const manifest = fs.readFileSync(`${root}/shell/i18n/manifest.json`, "utf8")
assert.deepEqual(I18n.catalogLocales(manifest), ["en", "vi"], "available catalogs come from the manifest")

const tinyEn = JSON.stringify({ format: 1, locale: "en", name: "English", strings: { "x.hello": "Hello {name}", "x.only": "Only English" } })
const tinyVi = JSON.stringify({ format: 1, locale: "vi", name: "Tiếng Việt", strings: { "x.hello": "Xin chào {name}", "x.extra": "Thừa" } })
const tiny = I18n.merge("{}", "{}", tinyEn, tinyVi)
assert.equal(tiny["x.hello"], "Xin chào {name}")
assert.equal(tiny["x.only"], "Only English", "missing translation falls back to English")
assert.equal(tiny["x.extra"], undefined, "a localized key English does not have is ignored")
assert.equal(I18n.translate(tiny, "x.hello", { name: "A {x}" }), "Xin chào A {x}", "formatting is single pass")
assert.equal(I18n.translate(tiny, "x.missing", {}, "Fallback {name}"), "Fallback {name}", "fallback keeps unknown placeholders")
assert.equal(I18n.translate(tiny, "x.missing", {}, "Plain"), "Plain")
assert.equal(I18n.translate(tiny, "x.none"), "x.none", "missing key without fallback returns the key")
assert.deepEqual(I18n.missingTranslations(tinyEn, tinyVi, { prefix: "x." }), ["x.only"])
assert.deepEqual(I18n.placeholders("Hi {name} and {count}"), ["count", "name"])
assert.equal(I18n.parse(shellEn).locale, "en")
assert.equal(I18n.stringsOf("{broken")["x"], undefined)

// --- real catalogs cover the core surfaces in Vietnamese -----------------------
assert.equal(t("update.check.offline"), "Máy tính này đang ngoại tuyến.", "core catalog is merged read-only")
assert.equal(t("shell.menu.lock"), "Khóa")
assert.equal(t("shell.dock.trash"), "Thùng rác")
assert.equal(t("shell.dock.downloads"), "Tải xuống")
assert.equal(t("shell.dock.open_in_files"), "Mở trong Tệp")
assert.equal(t("shell.menu.restart_confirm"), "Khởi động lại máy tính này? Công việc chưa lưu sẽ bị mất.")
assert.equal(t("shell.settings.title"), "Cài đặt")
assert.equal(t("shell.welcome.hello_title"), "Chào mừng đến với Tom")
assert.equal(t("shell.help.title"), "Trợ giúp")
assert.equal(t("shell.catalog.title"), "Cài phần mềm")
assert.equal(t("shell.lock.password"), "Mật khẩu")
assert.equal(t("shell.shortcuts.title"), "Phím tắt")
assert.equal(t("shell.menu.from.outside", {}, "English fallback"), "English fallback")

// --- menu ----------------------------------------------------------------------
const state = { styles: [{ id: "sleek", name: "Sleek" }], themes: [], style: "sleek", theme: "tom-dark", sessionId: "3", unwelcomed: true }
const treeEn = Menu.tree(state)
assert.equal(Menu.find(treeEn, "session.lock").title, "Lock", "no translator keeps English")
const treeVi = Menu.tree(state, t)
assert.equal(Menu.find(treeVi, "session.lock").title, "Khóa")
assert.equal(Menu.find(treeVi, "session.restart").confirm, "Khởi động lại máy tính này? Công việc chưa lưu sẽ bị mất.")
assert.equal(Menu.find(treeVi, "session.logout").title, "Đăng xuất…")
assert.equal(Menu.find(treeVi, "software").title, "Cài phần mềm…")
assert.equal(treeVi.find(item => item.id === "shortcuts").title, "Phím tắt")
assert.equal(treeEn.find(item => item.id === "shortcuts").title, "Keyboard Shortcuts")
assert.equal(Menu.find(treeVi, "manual").title, "Hướng dẫn sử dụng")
assert.equal(Menu.find(treeEn, "manual").title, "User Manual")
assert.equal(Menu.find(treeVi, "welcome.start").title, "Bắt đầu")
assert.equal(Menu.leaves(treeVi).length, Menu.leaves(treeEn).length)

// --- settings model localisation ----------------------------------------------
const registry = Settings.parse(fs.readFileSync(`${root}/shell/settings/registry.json`, "utf8"))
const language = Settings.byKey(registry.settings, "language.locale")
assert.ok(language && language.store.file === "language.conf" && language.store.name === "language")
const named = id => language.choices.find(c => c.value === id).label
assert.deepEqual([language.choices[0].value, named("en"), named("vi"), named("de")], ["en", "English", "Tiếng Việt", "Deutsch"])
const manifestLocales = JSON.parse(fs.readFileSync(`${root}/shell/i18n/manifest.json`, "utf8")).locales
manifestLocales.forEach(item => assert.equal(named(item.id), item.name))
assert.equal(Settings.localize(registry, null).pages[0].title, "Appearance", "no translator keeps the English registry")
const view = Settings.localize(registry, t)
assert.equal(Settings.byId(view.pages, "language").title, "Ngôn ngữ & khu vực")
assert.equal(Settings.byId(view.pages, "language").summary, "Ngôn ngữ hiển thị, khu vực và định dạng.")
assert.equal(Settings.byId(view.pages, "appearance").group, "Giao diện", "sidebar groups are localized")
assert.equal(Settings.byId(view.pages, "language").links[0].title, "Bố cục bàn phím")
assert.equal(Settings.byKey(view.settings, "language.locale").title, "Ngôn ngữ")
assert.equal(Settings.byKey(view.settings, "language.locale").section, "Ngôn ngữ")
assert.equal(Settings.byKey(view.settings, "keyboard.layout").choices.find(c => c.value === "vn").label, "Tiếng Việt")
assert.equal(Settings.byKey(view.settings, "appearance.mode").choices.map(c => c.label).join(","), "Sáng,Tối")
assert.equal(Settings.byId(view.pages, "appearance").summary, "Sáng, tối, màu nhấn, kính và thanh menu.")
assert.equal(Settings.byKey(view.settings, "updates.channel").pending, "Đã lưu vào updates.conf. Để đổi cả kho gói đã ký sang kênh này, chạy tom update channel <channel> với quyền quản trị.")
assert.equal(I18n.parse(shellVi).strings["shell.catalog.empty_catalog"].includes("máy chủ gói"), false, "the empty catalog no longer talks about closed package servers")
assert.equal(Settings.actions(view, t).find(a => a.id === "settings.language").title, "Cài đặt Ngôn ngữ & khu vực")
assert.equal(Settings.actions(registry).find(a => a.id === "settings.language").title, "Language & Region Settings")
const reading = { ...registry, settings: registry.settings.map(s => ({ ...s, value: s.default, resettable: true })) }
assert.equal(Settings.display(Settings.byKey(view.settings, "launcher.hidden"), [], t), "Không có")
assert.equal(Settings.reloadNotice(["a/shell.json"], true, t), "shell.json đã thay đổi trên đĩa — đã tải lại. Thay đổi của bạn chưa được lưu.")
assert.equal(Settings.reloadNotice(["shell.json"], false), "shell.json changed on disk — reloaded.")
assert.equal(Settings.errorText("", t), "Không thể lưu thay đổi.")
assert.equal(Settings.errorText("tom: nope"), "nope")
const readingView = Settings.localize(reading, t)
const resetVi = Settings.resetQuestion(readingView, "appearance", [], t)
assert.ok(resetVi && resetVi.title === "Giao diện")
assert.equal(Settings.resetQuestion(readingView, "language", [], t).rows[0].title, "Ngôn ngữ")
const resetTo = title => resetVi.rows.find(row => row.title === title).to
assert.equal(resetTo(vi["shell.settings.setting.appearance.accent.title"]), "Tự động", "a choice has the name its button has")
const switched = { pages: [{ id: "dock", title: "Dock" }], settings: [{ key: "a", page: "dock", title: "A", type: "boolean", value: true, default: false, resettable: true, store: { format: "shell" } }] }
assert.deepEqual(Settings.resetQuestion(switched, "dock", [], t).rows, [{ title: "A", from: "Bật", to: "Tắt" }], "and a switch is on or off")
const Editor = model("ShortcutEditorModel")
const plain = { groups: [{ id: "app", title: "In apps" }], actions: [
  { id: "app.copy", title: "Copy", group: "app", shortcuts: ["Super+C"], default: ["Super+C"], place: null, lost: [{ text: "Super+C", to: "Go to workspace 3" }], fixed: null },
  { id: "workspace.show.3", title: "Go to workspace 3", group: "app", shortcuts: [], default: [], place: null, lost: [], fixed: "Belongs to the apps" }] }
const edited = Editor.localize(plain, t)
assert.equal(edited.groups[0].title, vi["shell.shortcuts.group.app"])
assert.equal(edited.actions[0].title, "Sao chép")
assert.equal(edited.actions[1].title, vi["shell.shortcuts.action.workspace.show"].replace("1–9", "3"))
assert.equal(edited.actions[0].lost[0].to, edited.actions[1].title)
assert.equal(edited.actions[1].fixed, vi["shell.settings.shortcut_fixed_apps"])
for (const words of ["copy", "sao chép"]) assert.deepEqual(Editor.sections(edited, words, false)[0].ids, ["app.copy"], `${words} finds it`)
assert.equal(Editor.localize(plain), plain)
for (const found of fs.readFileSync(`${root}/lib/tom/keybindings.sh`, "utf8").match(/fixed: \(.*/)[0].matchAll(/"([^"]+)"/g))
  assert.ok(Object.values(JSON.parse(shellEn).strings).includes(found[1]), `the editor translates: ${found[1]}`)
assert.equal(Settings.resetQuestion(reading, "language", [], null).rows[0].title, "Language")
assert.equal(Settings.items(view, {}, {}, t)["appearance.mode"].text, "")
assert.equal(Settings.display(Settings.byKey(view.settings, "appearance.mode"), null, t), "")
assert.equal(Settings.display(Settings.byKey(view.settings, "launcher.hidden"), [], t), "Không có")
assert.equal(Settings.items(view, {}, {}, t)["language.locale"].options.slice(0, 1).concat(Settings.items(view, {}, {}, t)["language.locale"].options.filter(o => o.value === "vi")).map(o => o.label).join(","), "English,Tiếng Việt")

// --- welcome model -------------------------------------------------------------
assert.equal(Welcome.STEPS[0].title, "Welcome to Tom", "the English constants stay")
const stepsVi = Welcome.steps(t)
assert.equal(stepsVi[0].title, "Chào mừng đến với Tom")
assert.equal(stepsVi[1].title, "Ngôn ngữ và khu vực")
assert.equal(stepsVi[2].title, "Kết nối Internet")
assert.equal(stepsVi[3].title, "Thiết lập bàn phím")
assert.equal(stepsVi[7].summary, "Nơi xem thêm khi bạn muốn hiểu rõ hơn.")
assert.equal(Welcome.steps(null)[0].title, "Welcome to Tom")
const tasksVi = Welcome.tasks(t)
assert.equal(tasksVi[0].title, "Tìm và mở ứng dụng")
assert.equal(tasksVi[2].title, "Mở Trung tâm điều khiển")
assert.equal(Welcome.tasks(null)[1].detail, "Settings, help, lock and shut down.")
assert.equal(Welcome.record("").state, "new", "record handling does not depend on the language")

// --- help topics and diagnostics ----------------------------------------------
const rawTopics = JSON.parse(fs.readFileSync(`${root}/shell/help/topics.json`, "utf8"))
assert.equal(rawTopics.topics[0].title, "Getting started")
const topicsVi = Help.localize(rawTopics, t)
assert.equal(topicsVi.topics[0].title, "Bắt đầu")
assert.equal(topicsVi.topics[0].summary, "Làm quen màn hình trong hai phút.")
assert.equal(topicsVi.topics[0].sections[0].title, "Mở ứng dụng")
assert.ok(topicsVi.topics[0].sections[0].blocks[0].startsWith("Nhấn {shell_search}"))
assert.equal(rawTopics.topics[0].sections[0].blocks[0].indexOf("{shell.search}") >= 0, true, "the source topics are untouched")
assert.equal(Help.localize(rawTopics, null).topics[0].title, "Getting started")
const found = Help.keys([{ rows: [{ id: "shell.search", title: "Search and open apps", shortcuts: ["Super+Space"] }] }])
assert.equal(Help.fill("Nhấn {shell_search}, gõ.", found, t), "Nhấn Super+Space, gõ.")
assert.equal(Help.fill("Press {shell.search} now", found, t), "Press Super+Space now")
assert.equal(Help.fill("No {shell.missing} here", found, t), "No (chưa đặt phím tắt) here")
assert.equal(Help.actions(topicsVi, t)[0].title, "Trợ giúp: Bắt đầu")
assert.equal(Help.actions(rawTopics)[0].title, "Help: Getting started")
const report = {
  system: { tom: "0.3", kernel: "7.4", hardware: { model: "M1" } },
  hardware: { hints: [] },
  updates: { checked_at: "2026-01-01", count: 2 },
  connection: "full",
  log: { available: true, changes: [] }
}
const summaryVi = Help.summary(report, t)
assert.equal(summaryVi[0].title, "Hệ thống")
assert.equal(summaryVi[1].detail, "Không có vấn đề đã biết.")
assert.equal(summaryVi[2].detail, "Đã kết nối.")
assert.equal(summaryVi[3].detail, "Có 2 bản cập nhật.")
assert.equal(summaryVi[4].title, "Thay đổi gói gần đây")
assert.equal(Help.summary(report)[1].detail, "No known problems.")

// --- lock and status -----------------------------------------------------------
assert.equal(Lock.hint({ phase: "locked", message: "" }, 0, false), "")
assert.equal(Lock.hint({ phase: "locked", message: "Incorrect password." }, 0, false, t), "Sai mật khẩu.")
assert.equal(Lock.hint({ phase: "locked", message: "" }, 5, false, t), "Thử lại sau 5 giây.")
assert.equal(Lock.hint({ phase: "locked", message: "" }, 65, false, t), "Thử lại sau 2 phút.")
assert.equal(Lock.hint({ phase: "locked", message: "" }, 0, true, t), "Caps Lock đang bật")
assert.equal(Lock.hint({ phase: "checking", message: "" }, 0, false, t), "Đang kiểm tra…")
assert.equal(Lock.hint({ phase: "locked", message: "Incorrect password." }, 0, false), "Incorrect password.")
assert.equal(Status.networkLabel("wired", "", t), "Có dây")
assert.equal(Status.networkLabel("wifi", "", t), "Wi-Fi")
assert.equal(Status.networkLabel("none", "", t), "Chưa kết nối")
assert.equal(Status.batteryLabel(0.5, true, 5400, t), "50%, đầy trong 1 giờ 30 phút")
assert.equal(Status.batteryLabel(0.5, false, 5400, t), "50%, còn 1 giờ 30 phút")
assert.equal(Status.batteryLabel(0.5, true, 0), "50%, charging")

// --- catalog and modules -------------------------------------------------------
const app = { kind: "app", id: "ink", name: "Inkscape", category: "graphics", state: "available", size: "6 MiB" }
assert.equal(Catalog.places([app], [], "all", t).map(r => r.title).join(","), "Tất cả ứng dụng,Đồ họa")
assert.equal(Catalog.placeTitle("all", t), "Tất cả ứng dụng")
assert.equal(Catalog.placeTitle("graphics", t), "Đồ họa")
assert.equal(Catalog.placeTitle("all"), "All Apps")
assert.equal(Catalog.stateText({ state: "installed" }, t), "Đã cài")
assert.equal(Catalog.stateText({ state: "installed", kind: "module" }, t), "Đã thêm")
assert.equal(Catalog.stateText({ state: "incomplete" }, t), "Cần sửa chữa")
assert.equal(Catalog.badge({ state: "available", kind: "module", size: "" }, true, t), "Mô-đun")
assert.equal(Catalog.verbTitle("install", t), "Cài đặt")
assert.equal(Catalog.verbTitle("remove", t), "Xóa")
assert.equal(Catalog.verbTitle("install"), "Install")
assert.equal(Catalog.alongside({ verb: "install", package: "inkscape", packages: [{ name: "inkscape", change: "add" }, { name: "zlib", change: "update" }] }, t),
  "Còn cập nhật 1 gói.")
assert.equal(Catalog.alongside({ verb: "install", package: "inkscape", packages: [{ name: "inkscape", change: "add" }, { name: "lib", change: "add" }, { name: "zlib", change: "update" }] }, t),
  "Còn cài thêm 1 gói và cập nhật 1 gói.")
assert.equal(Catalog.alongside({ verb: "install", package: "a", packages: [{ name: "a", change: "add" }, { name: "lib", change: "add" }, { name: "zlib", change: "update" }] }),
  "Also installs 1 more package and updates 1 package.")
assert.equal(Catalog.packageLine({ change: "add", name: "neovim", version: "1.0-1" }, t), "Cài neovim 1.0-1")
assert.equal(Catalog.packageLine({ change: "update", name: "zlib", version: "1.4-1" }, t), "Cập nhật zlib 1.4-1")
assert.equal(Catalog.packageLine({ change: "remove", name: "docker", version: "1.0-1" }, t), "Xóa docker 1.0-1")
const size = bytes => bytes >= 1048576 ? Math.round(bytes / 1048576) + " MiB" : bytes + " B"
const plan = {
  kind: "app", id: "ink", verb: "install", name: "Inkscape", package: "inkscape",
  packages: [{ name: "inkscape", change: "add", version: "1.0" }, { name: "zlib", change: "update", version: "1.4-1" }],
  download_bytes: 6 * 1048576, disk_bytes: 106 * 1048576
}
assert.equal(Catalog.question(plan, size, t).title, "Cài Inkscape?")
assert.equal(Catalog.question(plan, size, t).accept, "Cài đặt")
assert.ok(Catalog.question(plan, size, t).points.includes("Tải xuống 6 MiB."))
assert.ok(Catalog.question(plan, size, t).points.includes("Cần 106 MiB trên đĩa."))
assert.equal(Catalog.question(plan, size).title, "Install Inkscape?")
assert.ok(Catalog.question(plan, size).points.includes("Downloads 6 MiB."))
const modulePlan = {
  kind: "module", id: "dev", verb: "add", name: "Development",
  packages: [{ name: "neovim", change: "add", version: "1.0-1" }], modules: { add: ["docker"], remove: [] },
  services: { enable: ["docker.service"], disable: [] }, scripts: [], files: { add: ["/etc/tom/fragments/dev/env.d/10-dev.conf"], remove: [] },
  download_bytes: null, disk_bytes: null
}
const moduleQuestion = Catalog.question(modulePlan, size, t)
assert.equal(moduleQuestion.title, "Thêm Development?")
assert.ok(moduleQuestion.points.some(p => p.includes("Còn thêm docker vì nó cần những mô-đun này.")))
assert.ok(moduleQuestion.points.some(p => p.includes("docker.service")))
assert.ok(moduleQuestion.packages.includes("Cài neovim 1.0-1"))
assert.ok(moduleQuestion.packages.includes("Thêm tệp /etc/tom/fragments/dev/env.d/10-dev.conf"))
const moduleFacts = Catalog.moduleFacts(
  { kind: "module", id: "dev", name: "Development", category: "development", state: "available", size: "10 MiB", offline: true,
    requires: ["docker"], provides: ["dev"], conflicts: [], packages: ["git", "neovim"], services: { enable: ["docker.service"], disable: [] },
    files: ["/etc/x"], scripts: false, choices: [], selected: false },
  [{ id: "docker", name: "Docker", kind: "module", state: "available", provides: ["docker"], requires: [], conflicts: [], selected: false, hidden: false,
    services: { enable: [], disable: [] }, packages: [], files: [], scripts: false, choices: [], offline: true, category: "system", size: "" }],
  null, size, t)
const fact = title => moduleFacts.find(row => row.title === title)
assert.equal(fact("Danh mục").value, "Phát triển")
assert.equal(fact("Không có Internet").value, "Có thể thêm từ phương tiện của Tom")
assert.ok(fact("Cần").value.includes("Docker, được thêm cùng nó"))
assert.equal(fact("Chương trình").value, "git, neovim")
const noteVi = Catalog.moduleNote(
  { kind: "module", id: "docker", name: "Docker", state: "installed", selected: false, requires: [], provides: ["docker"], conflicts: [], services: { enable: [], disable: [] } },
  [{ kind: "module", id: "dev", name: "Development", state: "installed", selected: true, requires: ["docker"], provides: ["dev"], conflicts: [], services: { enable: [], disable: [] } }], t)
assert.ok(noteVi.includes("Nó đi kèm Development"))
assert.equal(Catalog.jobTitle({ verb: "add", name: "Development", phase: "running", ended_at: null }, t), "Đang thêm Development")
assert.equal(Catalog.jobTitle({ verb: "add", name: "Development", phase: "done", ended_at: "x" }, t), "Development đã được thêm")
assert.equal(Catalog.jobTitle({ verb: "remove", name: "Inkscape", phase: "failed", ended_at: "x" }, t), "Không thể xóa Inkscape")
assert.equal(Catalog.jobTitle({ verb: "remove", name: "Inkscape", phase: "done", ended_at: "x" }, t), "Inkscape đã được xóa")
assert.equal(Catalog.jobTitle({ verb: "apply", name: "Your modules", phase: "done", ended_at: "x" }, t), "Your modules đã được sửa chữa")
assert.equal(Catalog.jobTitle({ verb: "add", name: "Development", phase: "done", ended_at: "x" }), "Development is added")
assert.equal(Catalog.jobDetail({ phase: "waiting" }, t), "Đang chờ cấp quyền")
assert.equal(Catalog.jobDetail({ phase: "downloading", step: 1, steps: 3 }, t), "Đang tải tệp 1/3")
assert.equal(Catalog.jobDetail({ phase: "installing", step: 2, steps: 4 }, t), "Đang cài gói 2/4")
assert.equal(Catalog.jobDetail({ phase: "installing", step: 2, steps: 4 }), "Installing package 2 of 4")
assert.equal(Catalog.jobDetail({ phase: "waiting" }), "Waiting for permission")

// --- shortcut sheet and system model ------------------------------------------
const groups = [
  { id: "app", title: "In apps", rows: [{ id: "app.copy", title: "Copy", shortcuts: ["Super+C"], planned: false }, { id: "workspace.show.{n}", title: "Go to workspace 1–9", shortcuts: [], planned: true }] },
  { id: "desktop", title: "Desktop", rows: [{ id: "shell.menu", title: "System menu", shortcuts: ["Super+Escape"], planned: false }] }
]
const groupsVi = Shortcut.localize(groups, t)
assert.equal(groupsVi[0].title, "Trong ứng dụng")
assert.equal(groupsVi[0].rows[0].title, "Sao chép")
assert.equal(groupsVi[0].rows[1].title, "Đến không gian làm việc 1–9")
assert.equal(groupsVi[1].rows[0].title, "Menu hệ thống")
assert.equal(Shortcut.localize(groups, null), groups)
assert.equal(Shortcut.errorText("", t), "Không thể đọc phím tắt. Hãy thử: tom keyboard cheatsheet")
assert.equal(Shortcut.errorText("", null), "The shortcuts could not be read. Try: tom keyboard cheatsheet")
assert.equal(Shortcut.errorText("tom: bad keys"), "bad keys")
assert.deepEqual(Shortcut.columns(groups, 2).map(c => c.length), [1, 1])
assert.equal(System.headline({ checked_at: "x", count: 10 }, false, t), "Có 10 bản cập nhật")
assert.equal(System.headline({ checked_at: "x", count: 1 }, false, t), "Có 1 bản cập nhật")
assert.equal(System.headline({ checked_at: "x", count: 0 }, false, t), "Đã cập nhật")
assert.equal(System.headline(null, false, t), "Đang đọc…")
assert.equal(System.headline({ checked_at: null, count: 0 }, false, t), "Chưa kiểm tra")
assert.equal(System.headline({ checked_at: null, count: 0 }, false), "Not checked yet")
const now = Date.parse("2026-01-01T00:10:00Z")
assert.equal(System.ago("2026-01-01T00:09:30Z", now, t), "vừa xong")
assert.equal(System.ago("2026-01-01T00:05:00Z", now, t), "5 phút trước")
assert.equal(System.ago("2026-01-01T00:00:00Z", now, t), "10 phút trước")
assert.equal(System.ago("2025-12-31T22:10:00Z", now, t), "2 giờ trước")
assert.equal(System.ago("2025-12-30T00:10:00Z", now, t), "2 ngày trước")
assert.equal(System.checkedText({ checked_at: "2026-01-01T00:09:30Z" }, now, t), "Đã kiểm tra vừa xong.")
assert.equal(System.checkedText({ checked_at: "2026-01-01T00:09:30Z" }, now), "Checked just now.")
assert.equal(System.problemText({ checked_at: "2026-01-01T00:09:30Z", problem: { message: "offline" } }, now, t), "offline Hiển thị là kết quả tìm được vừa xong.")
assert.equal(System.rollbackText({ files: { added: 1, removed: 1, changed: 2 } }, t),
  "Quay lại sẽ xóa 1 tệp tạo thêm, khôi phục 1 tệp đã xóa và hoàn nguyên 2 tệp.")
assert.equal(System.duration(3 * 86400 + 2 * 3600, t), "3 ngày, 2 giờ")
assert.equal(System.duration(3 * 86400 + 2 * 3600), "3 days, 2 hours")
assert.equal(System.sourceText({ source: { kind: "package", package: "tom", version: "0.3.2" } }, t), "Gói tom 0.3.2")
assert.equal(System.snapshotTitle({ number: 7 }, t), "Ảnh chụp 7")
assert.equal(System.about({ tom: "0.3", base: "Arch", kernel: "7.4", architecture: "aarch64", uptime_seconds: 3600,
  desktop: { hyprland: "0.40", quickshell: "0.1" }, hardware: { model: "Book", virtual_machine: false, processor: "CPU",
  threads: 8, memory_bytes: 16 * 1073741824, graphics: [{ name: "GPU", driver: "mesa" }], disk: { free_bytes: 10 * 1073741824, size_bytes: 100 * 1073741824, filesystem: "btrfs" } } },
  "Tom Dark", t).map(g => g.title).join(","), "Hệ thống,Màn hình nền,Phần cứng")
assert.ok(!System.about({ tom: "0.3", base: "Arch", kernel: "7.4", architecture: "aarch64", uptime_seconds: 3600,
  desktop: { hyprland: "0.40", quickshell: "0.1" }, hardware: { model: "Book", virtual_machine: false, processor: "CPU",
  threads: 8, memory_bytes: 16 * 1073741824, graphics: [], disk: null } }, "Tom Dark", t)
  .find(group => group.title === "Màn hình nền").rows.some(row => row.title === "Kiểu dáng" || row.detail === "Sleek"),
  "the About page has no style row")
EOL
pass "shell i18n models fall back to English, validate placeholders and translate the core surfaces"

# --- QML runtime against stubs, where PySide6 is available --------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "shell i18n against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi

mkdir -p "$TMP/qml/home" "$TMP/qml/bin" "$TMP/qml/data/applications"
for app in files web foot editor monitor ghost; do
  printf '%s\n' '[Desktop Entry]' 'Type=Application' "Name=$app" "Exec=$app %U" >"$TMP/qml/data/applications/$app.desktop"
  [[ $app == ghost ]] && continue
  printf '#!/bin/sh\n' >"$TMP/qml/bin/$app"
  chmod +x "$TMP/qml/bin/$app"
done
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT -u TOM_LANG \
  HOME="$TMP/qml/home" XDG_DATA_HOME="$TMP/qml/data" XDG_DATA_DIRS="$TMP/qml/none" XDG_SESSION_ID=1 \
  TOM_PATH="$PROJECT_ROOT" PATH="$TMP/qml/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/i18n.py "$PROJECT_ROOT" "$TMP/qml" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "shell i18n run against stubs"

pass "s0-shell-i18n"
