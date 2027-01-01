#!/bin/bash
# String lookup for Tom shell libraries. The catalogs and validation live in
# bin/tom-i18n (lib/tom/i18n.py); this is the thin shell entry point.

# shellcheck shell=bash

tom_i18n_init() {
  local lib_dir root
  lib_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
  root=${TOM_UPDATE_ROOT:-$(cd -- "$lib_dir/../.." && pwd)}
  TOM_I18N_TOOL=${TOM_I18N_TOOL:-$root/bin/tom-i18n}
}

# tom_i18n_t <key> [name=value ...] — translated and formatted text.
tom_i18n_t() {
  [[ -n ${TOM_I18N_TOOL:-} ]] || tom_i18n_init
  "$TOM_I18N_TOOL" t "$@"
}
