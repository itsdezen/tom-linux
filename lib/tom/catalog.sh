#!/bin/bash
# App catalog index loader and validation.

# shellcheck shell=bash

APP_CATALOG_JSON=""

tom_app_catalog_load() {
  local file=$TOM_CATALOG_FILE errors line
  if [[ ! -f $file ]]; then
    tom_die "catalog index not found: $file"
  fi
  if ! jq -e . "$file" >/dev/null 2>&1; then
    tom_die "invalid catalog JSON: $file"
  fi
  if [[ ! -f $TOM_CATALOG_SCHEMA ]]; then
    tom_die "catalog schema not found: $TOM_CATALOG_SCHEMA"
  fi
  if ! errors=$(jq -r --slurpfile schema "$TOM_CATALOG_SCHEMA" -f "$TOM_VALIDATOR" "$file" 2>&1); then
    tom_die "catalog schema validation failed: $errors"
  fi
  if [[ -n $errors ]]; then
    while IFS= read -r line; do
      [[ -n $line ]] || continue
      echo "tom: catalog: $line" >&2
    done <<<"$errors"
    tom_die "catalog schema validation failed: $file"
  fi
  APP_CATALOG_JSON=$(jq -c . "$file")
}

tom_app_exists() {
  local id=$1
  jq -e --arg id "$id" '.apps | any(.id == $id)' <<<"$APP_CATALOG_JSON" >/dev/null 2>&1
}

tom_app_field() {
  local id=$1 key=$2
  jq -r --arg id "$id" --arg k "$key" '
    .apps[] | select(.id == $id) | .[$k] // ""
  ' <<<"$APP_CATALOG_JSON"
}

tom_app_search_rows() {
  local term=$1
  jq -r --arg q "$term" '
    ($q | ascii_downcase) as $needle
    | .apps[]
    | select(([.id, .name, .description, .package] | join(" ") | ascii_downcase) | contains($needle))
    | [.id, .package, .name, .description] | @tsv
  ' <<<"$APP_CATALOG_JSON"
}

tom_app_launcher_relative() {
  local id=$1 desktop
  desktop=$(tom_app_field "$id" desktop)
  printf 'usr/share/applications/%s' "$desktop"
}

tom_app_launcher_path() {
  local id=$1 relative
  relative=$(tom_app_launcher_relative "$id")
  tom_target_path "$relative"
}

tom_app_desktop_has_installer_stub() {
  local desktop_path=$1
  grep -Eq '^Exec=.*install' "$desktop_path"
}
