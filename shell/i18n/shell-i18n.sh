#!/bin/bash
# Helpers for the shell's language setting and catalogs. The runtime in the
# shell reads the same plain file and catalogs (shell/services/I18n.qml and
# shell/models/I18nModel.js); this is for scripts and tests.

# shellcheck shell=bash

TOM_SHELL_I18N_LIB=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
TOM_SHELL_I18N_ROOT=${TOM_SHELL_I18N_ROOT:-$(cd -- "$TOM_SHELL_I18N_LIB/../.." && pwd)}

# tom_shell_i18n_tool validate|missing|t ... — the offline catalog validator.
tom_shell_i18n_tool() {
  python3 "$TOM_SHELL_I18N_LIB/shell-i18n.py" "$@"
}

# tom_shell_language_file — the plain file behind the language setting.
tom_shell_language_file() {
  local config_home=${TOM_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/tom}
  printf '%s/language.conf\n' "$config_home"
}

# tom_shell_language_locale — effective shell locale, reading the last
# `language = ...` line; English when missing or malformed, and any other valid
# language tag resolves generically with English fallback.
tom_shell_language_locale() {
  local file=${1:-$(tom_shell_language_file)}
  python3 - "$TOM_SHELL_I18N_LIB/shell-i18n.py" "$file" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("shell_i18n", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
print(module.locale_from_file(sys.argv[2]))
PY
}

# tom_shell_language_available — locale ids with both catalogs, one per line.
tom_shell_language_available() {
  local core=$TOM_SHELL_I18N_ROOT/i18n shell=$TOM_SHELL_I18N_ROOT/shell/i18n name
  for path in "$shell"/*.json; do
    [[ -f $path ]] || continue
    name=${path##*/}
    name=${name%.json}
    [[ -f $core/$name.json ]] && printf '%s\n' "$name"
  done
}
