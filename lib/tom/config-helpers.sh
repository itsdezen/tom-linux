#!/bin/bash
# Plain-file config helpers: discover config names and shipped defaults, follow
# dotfiles links, and build the paths/names used by tom settings path|edit|diff|refresh.
# The shipped defaults root is fixture-rootable with TOM_CONFIG_DEFAULTS_DIR.

# shellcheck shell=bash

# Set TOM_CONFIG_DEFAULTS, TOM_CONFIG_REGISTRY and the user paths from
# HOME/XDG_CONFIG_HOME (target-root aware, like the settings engine).
tom_config_init() {
  local defaults=${TOM_CONFIG_DEFAULTS_DIR:-$TOM_ROOT/config}
  tom_user_paths_init
  TOM_CONFIG_DEFAULTS=${defaults%/}
  [[ -n $TOM_CONFIG_DEFAULTS ]] || TOM_CONFIG_DEFAULTS=/
  TOM_CONFIG_REGISTRY=${TOM_SETTINGS_REGISTRY:-$TOM_ROOT/shell/settings/registry.json}
}

# Print the config names as "name<TAB>scope" lines, sorted by name then scope.
# tom files come from the settings registry store files and any templates in
# the defaults root; hypr files come from defaults/hypr/user/*.lua.
tom_config_catalog_lines() {
  local file files
  if [[ -f $TOM_CONFIG_REGISTRY ]]; then
    # Not `< <(jq …)`: jq ending while printf writes to a pipe can interrupt the
    # write, and a name would be missing now and then.
    files=$(jq -r '.settings[] | (.store.file // empty) as $file
      | select($file != "") | [$file, (.store.scope // "tom")] | @tsv' "$TOM_CONFIG_REGISTRY" 2>/dev/null) || true
    while IFS=$'\t' read -r file scope; do
      [[ -n $file && $file != */* ]] || continue
      [[ $scope == xdg ]] || scope=tom
      printf '%s\t%s\n' "$file" "$scope"
    done <<<"$files"
  fi
  for file in "$TOM_CONFIG_DEFAULTS"/tom/*; do
    [[ -f $file ]] || continue
    printf '%s\ttom\n' "${file##*/}"
  done
  for file in "$TOM_CONFIG_DEFAULTS"/xdg/*; do
    [[ -f $file ]] || continue
    printf '%s\txdg\n' "${file##*/}"
  done
  for file in "$TOM_CONFIG_DEFAULTS"/hypr/user/*.lua; do
    [[ -f $file ]] || continue
    printf '%s\thypr\n' "${file##*/}"
  done
}

tom_config_catalog() {
  tom_config_catalog_lines | LC_ALL=C sort -u -t $'\t' -k1,1 -k2,2
}

# Lexically clean a path, removing "." and ".." segments. Used after resolving
# links so printed and opened paths have no relative leftovers.
tom_config_clean_path() {
  local input=$1 part joined=""
  local absolute=0
  local -a stack=()
  [[ $input == /* ]] && absolute=1
  while [[ -n $input ]]; do
    if [[ $input == */* ]]; then
      part=${input%%/*}
      input=${input#*/}
    else
      part=$input
      input=""
    fi
    case $part in
      '' | .) ;;
      ..)
        if ((${#stack[@]})); then
          unset 'stack[${#stack[@]}-1]'
        elif ((!absolute)); then
          stack+=("..")
        fi
        ;;
      *) stack+=("$part") ;;
    esac
  done
  for part in "${stack[@]}"; do
    joined+="${joined:+/}$part"
  done
  if ((absolute)); then
    printf '/%s' "$joined"
  else
    printf '%s' "${joined:-.}"
  fi
}

# Set the user and shipped-default paths for one catalog entry.
tom_config_paths_for() {
  TOM_CONFIG_SCOPE=$1
  TOM_CONFIG_NAME=$2
  if [[ $TOM_CONFIG_SCOPE == tom ]]; then
    TOM_CONFIG_USER=$TOM_CONFIG_DIR/tom/$TOM_CONFIG_NAME
    TOM_CONFIG_DEFAULT=$TOM_CONFIG_DEFAULTS/tom/$TOM_CONFIG_NAME
  elif [[ $TOM_CONFIG_SCOPE == xdg ]]; then
    TOM_CONFIG_USER=$TOM_CONFIG_DIR/$TOM_CONFIG_NAME
    TOM_CONFIG_DEFAULT=$TOM_CONFIG_DEFAULTS/xdg/$TOM_CONFIG_NAME
  else
    TOM_CONFIG_USER=$TOM_CONFIG_DIR/hypr/$TOM_CONFIG_NAME
    TOM_CONFIG_DEFAULT=$TOM_CONFIG_DEFAULTS/hypr/user/$TOM_CONFIG_NAME
  fi
}

# Resolve a name, a scope/name pair or an unambiguous name without extension
# to one catalog entry, setting TOM_CONFIG_SCOPE/NAME/FILE/USER/DEFAULT.
# Unknown and ambiguous names fail with a clear message.
tom_config_resolve() {
  local raw=$1 query=$1 want_scope="" name scope item list=""
  local -a exact=() candidates=() matches=()
  [[ -n $raw ]] || {
    echo "tom: config name is empty (run: tom settings path)" >&2
    return 1
  }
  if [[ $raw == */* ]]; then
    want_scope=${raw%%/*}
    query=${raw#*/}
    if [[ $want_scope == hypr && $query == user/* ]]; then
      query=${query#user/}
    fi
    if [[ $want_scope != tom && $want_scope != hypr && $want_scope != xdg ]]; then
      echo "tom: unknown config: $raw (run: tom settings path)" >&2
      return 1
    fi
  fi
  if [[ -z $query || $query == */* ]]; then
    echo "tom: unknown config: $raw (run: tom settings path)" >&2
    return 1
  fi
  while IFS=$'\t' read -r name scope; do
    [[ -n $name ]] || continue
    if [[ -n $want_scope && $scope != "$want_scope" ]]; then continue; fi
    if [[ $name == "$query" ]]; then
      exact+=("$scope/$name")
    elif [[ $name == "$query".* ]]; then
      candidates+=("$scope/$name")
    fi
  done < <(tom_config_catalog)
  if ((${#exact[@]})); then
    matches=("${exact[@]}")
  elif ((${#candidates[@]})); then
    matches=("${candidates[@]}")
  fi
  if ((${#matches[@]} == 0)); then
    echo "tom: unknown config: $raw (run: tom settings path)" >&2
    return 1
  fi
  if ((${#matches[@]} > 1)); then
    for item in "${matches[@]}"; do list+="${list:+, }$item"; done
    echo "tom: ambiguous config: $raw (matches: $list)" >&2
    return 1
  fi
  scope=${matches[0]%%/*}
  name=${matches[0]#*/}
  tom_config_paths_for "$scope" "$name"
}

# Resolve a shipped default (read-only) without the writable target-root
# containment check. Installed or staged defaults may live outside
# TOM_TARGET_ROOT, while user files always go through tom_resolve_file and stay
# confined to the target root. Runs in a subshell so the caller's target root
# and shell state are untouched.
tom_config_default_real_path() {
  local default=$1
  TOM_TARGET_ROOT='' tom_resolve_file "$default"
}

# The path to show for a config: the real file when the user file exists
# (following dotfiles links), else the shipped default when one exists, else
# the user path where the file would be created.
tom_config_real_path() {
  local real
  if [[ -e $TOM_CONFIG_USER || -L $TOM_CONFIG_USER ]]; then
    real=$(tom_resolve_file "$TOM_CONFIG_USER") || return 1
    tom_config_clean_path "$real"
  elif [[ -f $TOM_CONFIG_DEFAULT ]]; then
    tom_config_clean_path "$TOM_CONFIG_DEFAULT"
  else
    tom_config_clean_path "$TOM_CONFIG_USER"
  fi
}
