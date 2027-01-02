#!/bin/bash
# S0 (i18n) — deterministic offline string catalogs, fallback, validation,
# formatting, Vietnamese CLI coverage and installer-profile localization.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for file in i18n/en.json i18n/vi.json i18n/schema/catalog.schema.json bin/tom-i18n lib/tom/i18n.py; do
  assert_file "$PROJECT_ROOT/$file"
done
[[ -x $PROJECT_ROOT/bin/tom-i18n ]] || fail "bin/tom-i18n must be executable"
bash -n lib/tom/i18n.sh
python3 -m py_compile lib/tom/i18n.py
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning lib/tom/i18n.sh
fi
pass "i18n catalogs, schema, tool and shell helper are present"

# --- schema + JSON -----------------------------------------------------------
for locale in en vi; do
  python3 -m json.tool "$PROJECT_ROOT/i18n/$locale.json" >/dev/null || fail "$locale.json is not JSON"
  errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/i18n/schema/catalog.schema.json" \
    -f "$PROJECT_ROOT/lib/tom/validate.jq" "$PROJECT_ROOT/i18n/$locale.json")
  [[ -z $errors ]] || fail "$locale.json does not match schema: $errors"
  pass "$locale.json parses and matches the catalog schema"
done
assert_eq "$(jq -r .format i18n/en.json)" 1 "format marker"
assert_eq "$(jq -r .locale i18n/vi.json)" vi "locale marker"
for forbidden in urllib requests socket http:// https://; do
  if grep -RIl "$forbidden" bin/tom-i18n lib/tom/i18n.py >/dev/null 2>&1; then
    fail "i18n tooling must stay offline (found $forbidden)"
  fi
done
pass "i18n tooling is offline and has no network imports or URLs"

out=$(bin/tom-i18n validate)
assert_contains "$out" "ok - 2 locale catalogs validate (en, vi)" "validate command"
assert_eq "$(bin/tom-i18n validate --json | jq -c '[.ok, .locales, .errors]')" \
  '[true,["en","vi"],[]]' "validate JSON"
pass "catalog validation passes for English and Vietnamese"

# --- locales, list, missing --------------------------------------------------
assert_eq "$(bin/tom-i18n locales --json | jq -c .locales)" '["en","vi"]' "locales JSON"
assert_eq "$(bin/tom-i18n locales)" $'en\nvi' "locales text"
list1=$(bin/tom-i18n list --locale vi --json)
list2=$(bin/tom-i18n list --locale vi --json)
assert_eq "$list1" "$list2" "list output is deterministic"
assert_eq "$(jq -r '.locale' <<<"$list1")" vi "list locale"
assert_eq "$(jq -r '.strings["update.check.offline"]' <<<"$list1")" "Máy tính này đang ngoại tuyến." "Vietnamese list value"
assert_eq "$(bin/tom-i18n list --locale vi | sed -n '1p' | cut -f1)" \
  "$(bin/tom-i18n list --locale en | sed -n '1p' | cut -f1)" "same sorted keys for both locales"
bin/tom-i18n missing --locale vi >"$TMP/missing" || fail "Vietnamese catalog has missing keys"
[[ ! -s $TMP/missing ]] || fail "Vietnamese catalog is missing: $(cat "$TMP/missing")"
assert_eq "$(bin/tom-i18n missing --locale vi --json | jq -c .missing)" '[]' "missing JSON empty"
pass "list and missing report deterministic complete catalogs"

# --- translate + format ------------------------------------------------------
assert_eq "$(bin/tom-i18n t update.check.available_many count=4)" "4 updates available" "English format"
assert_eq "$(bin/tom-i18n t update.check.available_many count=4 --locale vi)" "Có 4 bản cập nhật" "Vietnamese format"
export TOM_LANG="vi"
assert_eq "$(bin/tom-i18n format update.apply.snapshot_taken snapshot=7)" \
  "Đã tạo ảnh chụp hệ thống 7." "TOM_LANG selects Vietnamese and format command"
unset TOM_LANG
assert_eq "$(bin/tom-i18n translate update.rollback.no_snapshot number=9 --locale vi)" \
  "không có ảnh chụp 9 (chạy: tom update status)" "translate command"
assert_eq "$(bin/tom-i18n t update.check.offline --locale vi --json | jq -c '[.locale, .fallback, .text]')" \
  '["vi",false,"Máy tính này đang ngoại tuyến."]' "translate JSON"
assert_eq "$(bin/tom-i18n t docs.update-and-recovery.title --locale vi)" "Cập nhật và khôi phục" "Vietnamese docs entry"
assert_eq "$(bin/tom-i18n t docs.i18n.title --locale vi)" "Ngôn ngữ và bản dịch" "Vietnamese i18n docs entry"
if out=$(bin/tom-i18n t update.check.available_many 2>&1); then fail "missing placeholder value must fail"; fi
assert_contains "$out" "missing value for placeholder: count" "missing placeholder error"
export TOM_LANG="vi"
if out=$(bin/tom-i18n t update.check.available_many 2>&1); then fail "missing placeholder must fail in Vietnamese"; fi
unset TOM_LANG
assert_contains "$out" "Thiếu giá trị cho phần giữ chỗ: count" "localized placeholder error"
if out=$(bin/tom-i18n t test.no_such_key 2>&1); then fail "unknown key must fail"; fi
assert_contains "$out" "unknown translation key: test.no_such_key" "unknown key error"
if out=$(bin/tom-i18n list --locale zz 2>&1); then fail "unknown explicit locale must fail"; fi
assert_contains "$out" "unknown locale: zz" "unknown locale error"
out=$(env TOM_LANG=fr bin/tom-i18n t update.check.offline)
assert_eq "$out" "This computer is offline." "unknown environment locale falls back to English"
pass "translate and format fill named placeholders and reject bad input"

# --- fallback to English and validation failures -----------------------------
mkdir -p "$TMP/fb"
python3 - "$PROJECT_ROOT" "$TMP/fb" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1]); out = Path(sys.argv[2])
en = json.loads((root / "i18n/en.json").read_text())
vi = json.loads((root / "i18n/vi.json").read_text())
del vi["strings"]["update.check.offline"]
vi["strings"]["docs.i18n.title"] = "Ngôn ngữ"
(out / "en.json").write_text(json.dumps(en, ensure_ascii=False, indent=2) + "\n")
(out / "vi.json").write_text(json.dumps(vi, ensure_ascii=False, indent=2) + "\n")
PY
code=0
TOM_I18N_DIR="$TMP/fb" bin/tom-i18n missing --locale vi --json >"$TMP/fb-missing" || code=$?
assert_eq "$code" 1 "missing returns 1 when keys are missing"
assert_eq "$(jq -c .missing "$TMP/fb-missing")" '["update.check.offline"]' "missing key reported"
assert_eq "$(TOM_I18N_DIR="$TMP/fb" bin/tom-i18n t update.check.offline --locale vi)" \
  "This computer is offline." "missing translation falls back to English"
assert_eq "$(TOM_I18N_DIR="$TMP/fb" bin/tom-i18n t update.check.offline --locale vi --json | jq -c '[.locale, .fallback]')" \
  '["vi",true]' "fallback is reported in JSON"
assert_eq "$(TOM_I18N_DIR="$TMP/fb" bin/tom-i18n t docs.i18n.title --locale vi)" "Ngôn ngữ" "present translation still used"
out=$(TOM_I18N_DIR="$TMP/fb" bin/tom-i18n validate --json)
assert_eq "$(jq -c '.ok' <<<"$out")" true "missing strings are allowed by validate (fallback)"
pass "missing translations fall back to English and are reported"

mkdir -p "$TMP/bad"
python3 - "$PROJECT_ROOT" "$TMP/bad" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1]); out = Path(sys.argv[2])
en = {"format": 1, "locale": "en", "name": "English", "strings": {
    "test.good": "Hello {name}",
    "test.mismatch": "Value {a}",
    "test.malformed": "Bad {not-valid}",
}}
vi = {"format": 1, "locale": "vi", "name": "Vietnamese", "strings": {
    "test.good": "Xin chào {name}",
    "test.mismatch": "Giá trị {b}",
    "test.malformed": "Sai {not-valid}",
}}
(out / "en.json").write_text(json.dumps(en, ensure_ascii=False, indent=2) + "\n")
(out / "vi.json").write_text(json.dumps(vi, ensure_ascii=False, indent=2) + "\n")
PY
code=0
out=$(TOM_I18N_DIR="$TMP/bad" bin/tom-i18n validate --json 2>&1) || code=$?
assert_eq "$code" 1 "placeholder validation fails"
assert_contains "$out" "placeholders" "placeholder mismatch reported"
assert_contains "$out" "malformed placeholder" "malformed placeholder reported"
assert_eq "$(TOM_I18N_DIR="$TMP/bad" bin/tom-i18n t test.good name="A {b}" | sed 's/{b}/X/')" \
  "Hello A X" "inserted values are not re-parsed"
printf '{"format":2,"locale":"en","strings":{}}' >"$TMP/bad/en.json"
printf '{"format":1,"locale":"vi","strings":{}}' >"$TMP/bad/vi.json"
if out=$(TOM_I18N_DIR="$TMP/bad" bin/tom-i18n validate 2>&1); then fail "bad format must fail validation"; fi
assert_contains "$out" "format must be 1" "schema error reported"
printf '{"format":1,"locale":"en","strings":{"dup":"one","dup":"two"}}' >"$TMP/bad/en.json"
if out=$(TOM_I18N_DIR="$TMP/bad" bin/tom-i18n validate 2>&1); then fail "duplicate keys must fail"; fi
assert_contains "$out" "duplicate JSON key" "duplicate key reported"
pass "placeholder parity, malformed templates, format and duplicate keys fail validation"

# --- router + installer profile localization --------------------------------
assert_eq "$(bin/tom i18n t update.plan.restart_computer packages=linux --locale vi)" \
  "Khởi động lại máy tính, cho linux" "tom i18n router"
assert_contains "$(bin/tom help i18n)" "List, validate, translate and format string catalogs" "router help for i18n"
out=$(bin/tom-installer-profile --list)
assert_contains "$out" $'recommended\tRecommended\tnone' "English installer profile list"
export TOM_LANG="vi"
out=$(bin/tom-installer-profile --list)
unset TOM_LANG
assert_contains "$out" $'recommended\tKhuyến nghị\tnone' "Vietnamese installer profile name"
assert_contains "$out" $'custom\tTùy chỉnh\texplicit' "Vietnamese custom profile"
export TOM_LANG="vi"
out=$(bin/tom-installer-profile --check)
unset TOM_LANG
assert_contains "$out" "ok - 3 hồ sơ cài đặt" "Vietnamese installer profile check"
out=$(bin/tom-installer-profile --resolve recommended)
assert_contains "$out" '"name": "Recommended"' "resolve JSON remains stable"
pass "router and installer profile commands use the catalogs"

# --- Language, region and keyboard data ---------------------------------------
python3 - "$PROJECT_ROOT" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])


def load(rel):
    return json.loads((root / rel).read_text(encoding="utf-8"))


def format_locale(locale):
    return locale.replace("_", "-").split(".", 1)[0]


registry = load("shell/settings/registry.json")
settings = {item["key"]: item for item in registry["settings"] if item.get("key")}
reg_languages = settings["language.locale"]["choices"]
reg_regions = settings["language.format"]["choices"]
reg_layouts = settings["keyboard.layout"]["choices"]
reg_by_id = {item["value"]: item for item in reg_languages}
layout_label = {item["value"]: item["label"] for item in reg_layouts}

locales = load("config/i18n/locales.json")
assert len(locales) == 50 and {"en", "vi", "es-MX", "no", "pt-BR", "zh-CN", "zh-TW"} <= set(locales)
assert locales["ar"].get("direction") == "rtl" and locales["fa"].get("direction") == "rtl"
assert locales["bn"].get("zeroDigit") == "০" and locales["fa"].get("zeroDigit") == "۰"
regions = load("config/i18n/regions.json")
assert len(regions) == 129, len(regions)
assert regions["en-US"] | {} == {
    "name": "English (United States)", "locale": "en_US.UTF-8", "region": "US", "timezone": "America/New_York"}
assert regions["en-DK"] | {} == {
    "name": "English (Denmark)", "locale": "en_DK.UTF-8", "region": "DK", "timezone": "Europe/Copenhagen"}
for choice in reg_regions:
    entry = regions[format_locale(choice["value"])]
    assert entry["name"] == choice["label"] and entry["locale"] == choice["value"], (choice, entry)
    assert len(entry["region"]) == 2 and entry["timezone"], entry
assert regions["en-US"]["region"] == "US" and regions["en-US"]["timezone"] == "America/New_York"
assert regions["vi-VN"]["region"] == "VN" and regions["vi-VN"]["timezone"] == "Asia/Ho_Chi_Minh"
samples = load("config/i18n/format-samples.json")
assert len(samples) == 55 and "en_US.UTF-8" in samples and "vi_VN.UTF-8" in samples
defaults = load("config/i18n/language-defaults.json")
assert len(defaults) == 50 and all("keyboard" in value and "timezone" not in value for value in defaults.values())
keyboards = load("config/i18n/keyboards.json")
assert len(keyboards["layouts"]) == 52
assert len(keyboards["keymap_xkb"]) == 8
assert len(keyboards["non_latin_layouts"]) == 29
assert keyboards["tom_layouts"] == [{"label": item["label"], "layout": item["value"]} for item in reg_layouts]
assert len(keyboards["tom_layouts"]) == 85
assert "plural_category" in (root / "config/i18n/plural.jq").read_text(encoding="utf-8")
methods = load("config/i18n/input-methods.json")
assert len(methods) == 7 and set(methods) == {"none", "mozc", "hangul", "pinyin", "chewing", "cangjie5", "unikey"}
presets = load("default/input-methods/presets.json")
assert methods == presets, "the published presets and the input catalog agree"
assert methods["unikey"] == {"label": "Vietnamese (Telex)", "packages": ["fcitx5-unikey"], "font": "", "layout": "us", "short": "VI"}
assert all("module" not in value and "installer_flag" not in value for value in methods.values())

ported_locales = load("default/i18n/locales.json")
assert set(ported_locales) == set(locales)
language_dirs = sorted(path.name for path in (root / "default/i18n").iterdir() if path.is_dir())
assert language_dirs == sorted(ported_locales), language_dirs
for locale in language_dirs:
    files = sorted(path.name for path in (root / "default/i18n" / locale).iterdir())
    assert files == ["cli.json", "keybindings.json", "menu.json", "shell.json"], (locale, files)
    for name in files:
        data = json.loads((root / "default/i18n" / locale / name).read_text(encoding="utf-8"))
        assert isinstance(data, dict) and data, (locale, name)
for name in ("cli.json", "keybindings.json", "menu.json", "shell.json"):
    en = load(f"default/i18n/en/{name}")
    for locale in language_dirs:
        target = load(f"default/i18n/{locale}/{name}")
        if name != "menu.json":
            assert set(target) <= set(en), (locale, name, sorted(set(target) - set(en))[:5])
        else:
            assert set(target) == set(en), (locale, name)
    if name in ("cli.json", "shell.json", "keybindings.json"):
        missing = set(en) - set(load(f"default/i18n/fr/{name}"))
        assert len(missing) == (13 if name == "cli.json" else 0), (name, len(missing))

languages = load("install/installer/languages.json")
assert languages["default"] == "en"
options = languages["options"]
assert len(options) == 69 and [item["id"] for item in options] == [item["value"] for item in reg_languages]
assert len({item["id"] for item in options}) == 69
assert [(item["id"], item["name"], item["detail"]) for item in options] == [
    (item["value"], item["label"], item["detail"]) for item in reg_languages
]
assert "vi" not in [item["id"] for item in options[:2]]
for item in options:
    reg = reg_by_id[item["id"]]
    assert item["locale"] == reg["locale"], item["id"]
    assert item["formatLocale"] == format_locale(reg["locale"]), item["id"]
    assert item["layout"] == reg["layout"], item["id"]
    assert item["keyboard"] == layout_label[reg["layout"]], item["id"]

assert "telex" not in {layout_label[item["layout"]] for item in options}
assert not (root / "modules/vietnamese-telex").exists()
sys.path.insert(0, str(root / "lib/tom"))
import choices
assert "telex" not in choices.MODULES and choices.MODULES == {"cjk_fonts": "cjk-fonts"}
assert "telex" not in choices.defaults(choices.load(root))
assert choices.defaults(choices.load(root))["cjk_fonts"] is False

shell_en = load("shell/i18n/en.json")["strings"]
shell_vi = load("shell/i18n/vi.json")["strings"]
assert shell_en.keys() == shell_vi.keys()
assert len([key for key in shell_en if key.startswith("shell.settings.choice.keyboard.layout.")]) == 85
for item in reg_layouts:
    key = "shell.settings.choice.keyboard.layout." + item["value"]
    assert shell_en.get(key) and shell_vi.get(key), key
print(
    "ok - language data: 50 locales, 50 catalogs x 4 files, 69 languages, "
    "129 regions, 52 layouts + 85 tom_layouts, Telex as a normal input preset"
)
PY
pass "language, region and keymap data is complete and consistent"

printf '\nS0 i18n checks passed.\n'
