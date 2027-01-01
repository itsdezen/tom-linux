#!/bin/bash
# Module manifest discovery, loading and schema validation.

# shellcheck shell=bash

tom_manifest_ids() {
  local f id
  shopt -s nullglob
  for f in "$TOM_MODULES_DIR"/*/module.json; do
    id=${f%/module.json}
    printf '%s\n' "${id##*/}"
  done | LC_ALL=C sort -u
  shopt -u nullglob
}

tom_manifest_path() {
  printf '%s/%s/module.json' "$TOM_MODULES_DIR" "$1"
}

tom_manifest_validate_file() {
  local file=$1 label=${2:-$1} errors line
  if [[ ! -f $file ]]; then
    echo "tom: module '$label': manifest not found: $file" >&2
    return 1
  fi
  if ! jq -e . "$file" >/dev/null 2>&1; then
    echo "tom: module '$label': invalid JSON: $file" >&2
    return 1
  fi
  if ! errors=$(jq -r --slurpfile schema "$TOM_MANIFEST_SCHEMA" -f "$TOM_VALIDATOR" "$file" 2>&1); then
    echo "tom: module '$label': schema validation failed: $errors" >&2
    return 1
  fi
  if [[ -n $errors ]]; then
    while IFS= read -r line; do
      [[ -n $line ]] || continue
      echo "tom: module '$label': $line" >&2
    done <<<"$errors"
    return 1
  fi
}

tom_manifest_validate_id() {
  local id=$1 file declared strangers
  if [[ ! $id =~ ^[a-z0-9][a-z0-9.-]*$ ]] || ((${#id} > 48)); then
    echo "tom: invalid module id: '$id'" >&2
    return 1
  fi
  file=$(tom_manifest_path "$id")
  tom_manifest_validate_file "$file" "$id" || return 1
  # Names have no spaces: the schema sees to the id and to "aur".
  read -r declared strangers <<<"$(jq -r '"\(.id) \((.aur // []) - (.packages // []) | join(", "))"' "$file")"
  if [[ $declared != "$id" ]]; then
    echo "tom: module '$id': manifest id '$declared' does not match directory name" >&2
    return 1
  fi
  if [[ -n $strangers ]]; then
    echo "tom: module '$id': \"aur\" names what is not in its packages: $strangers" >&2
    return 1
  fi
}

TOM_CATALOG_IDS=""

tom_catalog_load() {
  local id
  TOM_CATALOG_IDS=$(tom_manifest_ids)
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    tom_manifest_validate_id "$id" || return 1
  done <<<"$TOM_CATALOG_IDS"
}

tom_catalog_has() {
  tom_lines_contains "$TOM_CATALOG_IDS" "$1"
}

tom_manifest_field() {
  local id=$1 key=$2 default=${3:-} file
  file=$(tom_manifest_path "$id")
  jq -r --arg k "$key" --arg d "$default" '
    if .[$k] == null then $d
    elif (.[$k] | type) == "string" then .[$k]
    elif (.[$k] | type) == "boolean" then (.[$k] | tostring)
    else (.[$k] | tojson) end
  ' "$file"
}

tom_manifest_array() {
  local id=$1 key=$2 file
  file=$(tom_manifest_path "$id")
  jq -r --arg k "$key" '(.[$k] // []) | .[]' "$file"
}

tom_manifest_service() {
  local id=$1 action=$2 file
  file=$(tom_manifest_path "$id")
  jq -r --arg a "$action" '(.services[$a] // []) | .[]' "$file"
}
