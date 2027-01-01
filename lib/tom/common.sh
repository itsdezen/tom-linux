#!/bin/bash
# Shared helpers for Tom runtime libraries.

# shellcheck shell=bash

tom_die() {
  echo "tom: $*" >&2
  exit 1
}

tom_warn() {
  echo "tom: warning: $*" >&2
}

tom_lines_sorted_unique() {
  sed '/^$/d' | LC_ALL=C sort -u
}

tom_lines_union() {
  local a=$1 b=$2
  {
    printf '%s\n' "$a"
    printf '%s\n' "$b"
  } | tom_lines_sorted_unique
}

tom_lines_subtract() {
  local a=$1 b=$2
  [[ -n $a ]] || return 0
  if [[ -z $b ]]; then
    printf '%s\n' "$a"
    return 0
  fi
  printf '%s\n' "$a" | grep -vxF -f <(printf '%s\n' "$b") || true
}

tom_lines_intersect() {
  local a=$1 b=$2
  [[ -n $a && -n $b ]] || return 0
  printf '%s\n' "$a" | grep -xF -f <(printf '%s\n' "$b") || true
}

tom_lines_contains() {
  local set=$1 item=$2
  [[ -n $set ]] || return 1
  # Not through a pipe: grep stops at the first match, and with pipefail a writer
  # that is not done by then makes this fail as if the item were missing.
  grep -qxF -- "$item" <<<"$set"
}

tom_lines_inline() {
  local value=$1
  if [[ -z $value ]]; then
    printf 'none'
    return 0
  fi
  printf '%s\n' "$value" | tr '\n' ' ' | sed 's/[[:space:]]*$//'
}

tom_lines_json() {
  local value=$1
  if [[ -z $value ]]; then
    printf '[]'
    return 0
  fi
  printf '%s\n' "$value" | jq -R -s -c 'split("\n") | map(select(length > 0))'
}

tom_target_path() {
  local path=$1 root=${TOM_TARGET_ROOT%/}
  [[ $path == /* ]] || path="/$path"
  if [[ -z $root ]]; then
    printf '%s' "$path"
  else
    printf '%s%s' "$root" "$path"
  fi
}

tom_default_runtime_paths() {
  TOM_ROOT=${TOM_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)}
  TOM_TARGET_ROOT=${TOM_TARGET_ROOT:-}
  TOM_MANIFEST_SCHEMA=${TOM_MANIFEST_SCHEMA:-$TOM_ROOT/modules/schema/module.schema.json}
  TOM_MODULES_DIR=${TOM_MODULES_DIR:-$TOM_ROOT/modules}
  TOM_STATE_FILE=${TOM_STATE_FILE:-${TOM_STATE_DIR:-/etc/tom}/modules.json}
  # Remember which ones nobody chose; see tom_backend_real_system.
  # shellcheck disable=SC2034
  [[ -n ${TOM_PACKAGE_BACKEND:-${TOM_PKG_BACKEND:-}} ]] || TOM_PACKAGE_BACKEND_DEFAULTED=1
  # shellcheck disable=SC2034
  [[ -n ${TOM_SERVICE_BACKEND:-} ]] || TOM_SERVICE_BACKEND_DEFAULTED=1
  TOM_PACKAGE_BACKEND=${TOM_PACKAGE_BACKEND:-${TOM_PKG_BACKEND:-mock}}
  TOM_SERVICE_BACKEND=${TOM_SERVICE_BACKEND:-mock}
  TOM_MOCK_PACKAGES_FILE=${TOM_MOCK_PACKAGES_FILE:-$(dirname -- "$TOM_STATE_FILE")/mock-packages.txt}
  TOM_MOCK_SERVICES_FILE=${TOM_MOCK_SERVICES_FILE:-$(dirname -- "$TOM_STATE_FILE")/mock-services.txt}
  TOM_MOCK_PAYLOADS_DIR=${TOM_MOCK_PAYLOADS_DIR:-$(dirname -- "$TOM_STATE_FILE")/mock-payloads}
  TOM_CATALOG_FILE=${TOM_CATALOG_FILE:-$TOM_ROOT/catalog/index.json}
  TOM_CATALOG_SCHEMA=${TOM_CATALOG_SCHEMA:-$TOM_ROOT/catalog/schema/catalog.schema.json}
  TOM_VALIDATOR=${TOM_VALIDATOR:-$TOM_ROOT/lib/tom/validate.jq}
}

tom_default_runtime_paths
