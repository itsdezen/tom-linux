#!/bin/bash
# Style pack discovery, validation and selection (~/.config/tom/style).

# shellcheck shell=bash

TOM_STYLES_DIR=${TOM_STYLES_DIR:-$TOM_ROOT/styles}
TOM_STYLE_SCHEMA=${TOM_STYLE_SCHEMA:-$TOM_ROOT/styles/schema/style.schema.json}
TOM_DEFAULT_STYLE=${TOM_DEFAULT_STYLE:-classic}

# shellcheck disable=SC2016 # jq program
TOM_STYLE_LIMITS='
  bounded(["layout", "bar", "height"]; 16; 96),
  bounded(["layout", "workspaces", "show"]; 0; 5),
  bounded(["layout", "dock", "icon_size"]; 16; 128),
  bounded(["window", "gaps_in"]; 0; 100),
  bounded(["window", "gaps_out"]; 0; 100),
  (def optional($path; $min; $max): if getpath($path) == null then empty else bounded($path; $min; $max) end;
    optional(["layout", "dock", "magnification"]; 100; 200),
    optional(["tokens", "roundness"]; 0; 200),
    (("window", "panel", "card", "menu", "control", "field", "item", "badge", "dock") as $role
      | optional(["tokens", "radius", $role]; 0; 64)),
    (("bar", "panel", "dock") as $part | optional(["tokens", "opacity", $part]; 0.4; 1)),
    optional(["tokens", "motion", "scale"]; 0; 2),
    optional(["tokens", "size", "menu"]; 160; 480),
    optional(["tokens", "size", "panel"]; 280; 640),
    optional(["tokens", "size", "search"]; 320; 960),
    optional(["tokens", "size", "panel_gap"]; 0; 48))
'

tom_style_selection_file() {
  printf '%s' "$TOM_CONFIG_DIR/tom/style"
}

# Validate a style pack and print the path of its manifest.
tom_style_load() {
  local id=$1 file
  if ! tom_valid_id "$id"; then
    echo "tom: invalid style id: $id" >&2
    return 1
  fi
  file=$TOM_STYLES_DIR/$id/style.json
  if [[ ! -f $file ]]; then
    echo "tom: unknown style: $id (run: tom style list)" >&2
    return 1
  fi
  tom_manifest_check "style '$id'" "$file" "$TOM_STYLE_SCHEMA" "$id" "$TOM_STYLE_LIMITS" || return 1
  printf '%s' "$file"
}

tom_style_ids() {
  local file id
  for file in "$TOM_STYLES_DIR"/*/style.json; do
    [[ -f $file ]] || continue
    id=${file%/style.json}
    printf '%s\n' "${id##*/}"
  done | tom_lines_sorted_unique
}

tom_style_selected() {
  tom_selection_read "$(tom_style_selection_file)"
}

# Print the manifest of the style in effect: the user's choice, else the
# default. A broken choice falls back with a warning, so changing the theme
# still works.
tom_style_effective() {
  local selected
  selected=$(tom_style_selected) || return 1
  if [[ -n $selected ]]; then
    if tom_style_load "$selected"; then
      return 0
    fi
    tom_warn "selected style '$selected' is not usable, using $TOM_DEFAULT_STYLE"
  fi
  tom_style_load "$TOM_DEFAULT_STYLE"
}
