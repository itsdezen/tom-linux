#!/bin/bash
# S0 (language and region) — the lists of languages, regions and keyboard
# layouts, and the helper that gives the system the chosen ones. Hermetic.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- the lists -------------------------------------------------------------------
python3 - <<'PY'
import json, re, unicodedata
from pathlib import Path
registry = json.loads(Path("shell/settings/registry.json").read_text(encoding="utf-8"))
choices = {item["key"]: item for item in registry["settings"]}
languages, regions, layouts = (choices[key]["choices"] for key in ("language.locale", "language.format", "keyboard.layout"))
for name, items, least in (("languages", languages, 60), ("regions", regions, 100), ("layouts", layouts, 80)):
    values = [item["value"] for item in items]
    assert len(values) == len(set(values)) >= least, (name, len(values))
    assert len({item["label"] for item in items}) == len(items), f"two {name} look the same"
assert languages[0]["value"] == "en" and regions[0]["value"] == "en_US.UTF-8" and layouts[0]["value"] == "us", "English first"
known = {item["value"] for item in regions}
for locale in """en_US en_GB en_AU en_CA vi_VN de_DE de_AT de_CH fr_FR fr_CA fr_BE fr_CH es_ES es_MX es_AR pt_BR pt_PT it_IT
        nl_NL sv_SE nb_NO da_DK fi_FI pl_PL cs_CZ ro_RO hu_HU tr_TR el_GR ru_RU uk_UA ar_SA he_IL hi_IN th_TH id_ID ms_MY
        ja_JP ko_KR zh_CN zh_TW zh_HK""".split():
    assert locale + ".UTF-8" in known, locale
codes = {item["value"] for item in layouts}
assert set("us gb de fr es it pt br nl se no dk fi cz hu ro tr gr ru ua pl il ara jp kr cn vn".split()) <= codes
for language in languages:
    assert re.fullmatch(r"[a-z]{2,3}(-[a-z]{2})?", language["value"]), language
    assert language["locale"] in known and language["layout"] in codes and language["detail"], language
    assert any(region["group"] == language["value"] for region in regions), f"no region for {language['value']}"
assert {region["group"] for region in regions} == {language["value"] for language in languages}
# One language after the other, as the list shows them under headings.
groups = [region["group"] for region in regions]
assert [group for index, group in enumerate(groups) if group not in groups[:index]] == list(dict.fromkeys(groups))
assert all(re.fullmatch(choices["keyboard.layout"]["pattern"], code) for code in codes)
PY
pass "the lists have the languages, regions and layouts of the world, and fit together"

# --- the helper --------------------------------------------------------------------
system=$TMP/system
mkdir -p "$TMP/bin" "$TMP/home" "$system/etc" "$system/usr/share/i18n/locales"
for name in en_US en_AU de_DE de_AT vi_VN pt_BR; do : >"$system/usr/share/i18n/locales/$name"; done
cat >"$TMP/bin/locale-gen" <<EOF
#!/bin/bash
[[ ! -e "$TMP/locale-gen-fails" ]] || { echo "no space left"; exit 1; }
grep -v '^#' "$system/etc/locale.gen" >"$TMP/generated"
EOF
chmod +x "$TMP/bin/locale-gen"
start() {
  printf '# locales\n#de_DE.UTF-8 UTF-8\nen_US.UTF-8 UTF-8' >"$system/etc/locale.gen"
  printf 'LANG=en_US.UTF-8\nLC_COLLATE=C\n' >"$system/etc/locale.conf"
  rm -f "$TMP/generated"
}
# shellcheck disable=SC2120 # without arguments it reads the settings
region() {
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT HOME="$TMP/home" PATH="$TMP/bin:$PATH" \
    TOM_REGION_ROOT="$system" "$PROJECT_ROOT/bin/tom-region-locale" "$@"
}
setting() {
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT HOME="$TMP/home" bin/tom settings set "$@" >/dev/null
}

start
region
[[ ! -e $TMP/generated ]] || fail "without a choice nothing changes"
pass "without a choice the system stays as it is"

setting language.locale de
region >/dev/null
assert_eq "$(cat "$system/etc/locale.conf")" $'LANG=de_DE.UTF-8\nLC_COLLATE=C' "a language brings its own formats, and other lines stay"
assert_eq "$(cat "$TMP/generated")" $'en_US.UTF-8 UTF-8\nde_DE.UTF-8 UTF-8' "its data is made, and the earlier one stays"
rm "$TMP/generated"
region
[[ ! -e $TMP/generated ]] || fail "the same choice again does nothing"

setting language.format en_AU.UTF-8
region >/dev/null
conf=$(cat "$system/etc/locale.conf")
assert_contains "$conf" "LANG=de_DE.UTF-8" "German with Australian formats stays German"
assert_contains "$conf" "LC_TIME=en_AU.UTF-8" "and has the dates of Australia"
setting language.locale en
region >/dev/null
assert_eq "$(cat "$system/etc/locale.conf")" $'LANG=en_AU.UTF-8\nLC_COLLATE=C' "English in Australia is Australian English"

start
touch "$TMP/locale-gen-fails"
before=$(cat "$system/etc/locale.gen" "$system/etc/locale.conf")
assert_cmd_fails "a failure of locale-gen is an error" region vi_VN.UTF-8 vi_VN.UTF-8
assert_eq "$(cat "$system/etc/locale.gen" "$system/etc/locale.conf")" "$before" "and leaves both files as they were"
rm "$TMP/locale-gen-fails"
assert_eq "$(find "$system/etc" -name '.locale*')" "" "no temporary files stay"
for bad in "../x.UTF-8" "en_US" $'en_US.UTF-8\nx' "xx_XX.UTF-8"; do
  assert_cmd_fails "refused: $bad" region "$bad" en_US.UTF-8
done

if [[ $(id -u) -ne 0 ]]; then
  cat >"$TMP/bin/pkexec" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >"$TMP/asked"
EOF
  chmod +x "$TMP/bin/pkexec"
  if [[ -f /usr/share/i18n/locales/de_DE ]]; then
    PATH="$TMP/bin:$PATH" bin/tom-region-locale de_DE.UTF-8 de_DE.UTF-8
    assert_eq "$(cat "$TMP/asked")" "$PROJECT_ROOT/bin/tom-region-locale de_DE.UTF-8 de_DE.UTF-8" "a user is asked through polkit"
  else
    skip "asking through polkit" "this computer has no glibc locales"
  fi
fi

printf '\nS0 language and region checks passed.\n'
