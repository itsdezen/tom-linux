#!/bin/bash
# Theme discovery, validation and selection (~/.config/tom/theme).

# shellcheck shell=bash

TOM_THEMES_DIR=${TOM_THEMES_DIR:-$TOM_ROOT/themes}
TOM_THEME_SCHEMA=${TOM_THEME_SCHEMA:-$TOM_ROOT/themes/schema/theme.schema.json}
TOM_DEFAULT_THEME=${TOM_DEFAULT_THEME:-tom-dark}

# Limits the JSON schema subset in validate.jq cannot express.
# shellcheck disable=SC2016 # jq program
TOM_THEME_LIMITS='
  bounded(["typography", "ui_size"]; 6; 32),
  bounded(["typography", "mono_size"]; 6; 32),
  bounded(["geometry", "radius_small"]; 0; 40),
  bounded(["geometry", "radius"]; 0; 40),
  bounded(["geometry", "radius_large"]; 0; 40),
  bounded(["geometry", "border_width"]; 0; 20),
  bounded(["geometry", "spacing"]; 0; 64),
  bounded(["effects", "shadow", "opacity"]; 0; 1),
  bounded(["effects", "shadow", "range"]; 0; 100),
  bounded(["effects", "shadow", "offset_y"]; 0; 100),
  bounded(["effects", "blur", "size"]; 1; 20),
  bounded(["effects", "blur", "passes"]; 1; 10),
  bounded(["cursor", "size"]; 16; 256)
'

tom_theme_selection_file() {
  printf '%s' "$TOM_CONFIG_DIR/tom/theme"
}

# User themes shadow shipped themes with the same id.
tom_theme_file() {
  local id=$1 dir
  for dir in "$TOM_CONFIG_DIR/tom/themes" "$TOM_THEMES_DIR"; do
    if [[ -f $dir/$id/theme.json ]]; then
      printf '%s' "$dir/$id/theme.json"
      return 0
    fi
  done
  return 1
}

tom_theme_source() {
  if [[ $1 == "$TOM_CONFIG_DIR/tom/themes/"* ]]; then
    printf 'user'
  else
    printf 'shipped'
  fi
}

# Validate a theme and print the path of its manifest.
tom_theme_load() {
  local id=$1 file
  if ! tom_valid_id "$id"; then
    echo "tom: invalid theme id: $id" >&2
    return 1
  fi
  if ! file=$(tom_theme_file "$id"); then
    echo "tom: unknown theme: $id (run: tom theme list)" >&2
    return 1
  fi
  tom_manifest_check "theme '$id'" "$file" "$TOM_THEME_SCHEMA" "$id" "$TOM_THEME_LIMITS" || return 1
  printf '%s' "$file"
}

tom_theme_ids() {
  local file id
  for file in "$TOM_CONFIG_DIR/tom/themes"/*/theme.json "$TOM_THEMES_DIR"/*/theme.json; do
    [[ -f $file ]] || continue
    id=${file%/theme.json}
    printf '%s\n' "${id##*/}"
  done | tom_lines_sorted_unique
}

tom_theme_selected() {
  tom_selection_read "$(tom_theme_selection_file)"
}

# Print the manifest of the theme in effect: the user's choice, else the
# default of style manifest $1. A broken choice falls back with a warning, so
# changing the style still works.
tom_theme_effective() {
  local style_file=$1 selected
  selected=$(tom_theme_selected) || return 1
  if [[ -n $selected ]]; then
    if tom_theme_load "$selected"; then
      return 0
    fi
    tom_warn "selected theme '$selected' is not usable, using the default"
  fi
  selected=$(jq -r '.defaults.theme' "$style_file") || return 1
  tom_theme_load "$selected" || tom_theme_load "$TOM_DEFAULT_THEME"
}
