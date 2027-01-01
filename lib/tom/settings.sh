#!/bin/bash
# The settings engine: one registry (shell/settings/registry.json) that maps
# keys to the plain files behind them. There is no other store.

# shellcheck shell=bash

TOM_SETTINGS_LIB=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=common.sh
source "$TOM_SETTINGS_LIB/common.sh"
# shellcheck source=theme-files.sh
source "$TOM_SETTINGS_LIB/theme-files.sh"
# shellcheck source=theme.sh
source "$TOM_SETTINGS_LIB/theme.sh"
# shellcheck source=style.sh
source "$TOM_SETTINGS_LIB/style.sh"
# shellcheck source=theme-render.sh
source "$TOM_SETTINGS_LIB/theme-render.sh"
# shellcheck source=keyboard.sh
source "$TOM_SETTINGS_LIB/keyboard.sh"
# shellcheck source=keybindings.sh
source "$TOM_SETTINGS_LIB/keybindings.sh"
# shellcheck source=config-edit.sh
source "$TOM_SETTINGS_LIB/config-edit.sh"
# shellcheck source=settings-query.sh
source "$TOM_SETTINGS_LIB/settings-query.sh"

TOM_SETTINGS_REGISTRY=${TOM_SETTINGS_REGISTRY:-$TOM_ROOT/shell/settings/registry.json}
# Exit status when a file changed after it was read.
TOM_SETTINGS_CONFLICT=3

tom_settings_init() {
  tom_user_paths_init
  tom_work_dir_init
}

tom_settings_fragment_file() {
  printf '%s' "$TOM_CURRENT_DIR/settings/hyprland.lua"
}

# --- reading -----------------------------------------------------------------

# Copy every file behind the registry once, so values, revisions and edits all
# come from the same bytes. Sets:
#   TOM_SETTINGS_NAMES, _PATHS, _COPIES, _REVISIONS   parallel arrays
#   TOM_SETTINGS_STYLE_FILE, TOM_SETTINGS_THEME_FILE  manifests in effect
#   TOM_SETTINGS_STATE                                see tom_settings_query
tom_settings_load() {
  local name scope path resolved i theme_id base="" hashes linked=()
  TOM_SETTINGS_NAMES=()
  TOM_SETTINGS_PATHS=()
  TOM_SETTINGS_COPIES=()
  TOM_SETTINGS_REVISIONS=()
  TOM_SETTINGS_STYLE_FILE=$(tom_style_effective 2>/dev/null) || tom_die "no usable style in $TOM_STYLES_DIR"
  TOM_SETTINGS_THEME_FILE=$(tom_theme_effective "$TOM_SETTINGS_STYLE_FILE" 2>/dev/null) ||
    tom_die "no usable theme in $TOM_THEMES_DIR"
  theme_id=$(tom_manifest_id "$TOM_SETTINGS_THEME_FILE")
  if [[ $(tom_theme_source "$TOM_SETTINGS_THEME_FILE") == shipped ]]; then
    base=$TOM_SETTINGS_THEME_FILE
  elif [[ $theme_id == *-custom ]]; then
    base=$(tom_theme_load "${theme_id%-custom}" 2>/dev/null) || base=""
  fi
  TOM_SETTINGS_THEME_BASE=$base

  while IFS=$'\t' read -r name scope; do
    if [[ $name == active-theme ]]; then
      path=$TOM_SETTINGS_THEME_FILE
    elif [[ $scope == xdg ]]; then
      path=$TOM_CONFIG_DIR/$name
    else
      path=$TOM_CONFIG_DIR/tom/$name
    fi
    if [[ $path == "$TOM_SETTINGS_THEME_BASE" ]]; then
      # Shipped, so never written, and outside a target root.
      resolved=$path
    else
      resolved=$(tom_resolve_file "$path") || return 1
    fi
    tom_work_file
    if [[ -e $resolved ]]; then
      cat -- "$resolved" >"$REPLY" || return 1
      TOM_SETTINGS_REVISIONS+=("")
    else
      : >"$REPLY"
      TOM_SETTINGS_REVISIONS+=(absent)
    fi
    TOM_SETTINGS_NAMES+=("$name")
    TOM_SETTINGS_PATHS+=("$path")
    TOM_SETTINGS_COPIES+=("$REPLY")
    if [[ $path == "$resolved" ]]; then linked+=(""); else linked+=("$resolved"); fi
  done < <(jq -r '[.settings[] | [(.store.file // "active-theme"), (.store.scope // "tom")]] | unique[] | @tsv' "$TOM_SETTINGS_REGISTRY")

  i=0
  hashes=$(tom_hash_files "${TOM_SETTINGS_COPIES[@]}") || return 1
  while IFS= read -r name; do
    [[ ${TOM_SETTINGS_REVISIONS[i]} == absent ]] || TOM_SETTINGS_REVISIONS[i]=$name
    i=$((i + 1))
  done <<<"$hashes"

  tom_work_file && TOM_SETTINGS_FILES=$REPLY
  for i in "${!TOM_SETTINGS_NAMES[@]}"; do
    printf '%s\037%s\037%s\037%s\037' "${TOM_SETTINGS_NAMES[i]}" "${TOM_SETTINGS_PATHS[i]}" \
      "${TOM_SETTINGS_REVISIONS[i]}" "${linked[i]}"
  done | jq -Rs --arg shipped "$TOM_SETTINGS_THEME_BASE" 'split("\u001f") as $all
    | [range(0; ($all | length) - 1; 4) | {key: $all[.], value: {
        path: $all[. + 1], exists: ($all[. + 2] != "absent"), revision: $all[. + 2],
        read_only: ($all[. + 1] == $shipped),
        linked_to: (if $all[. + 3] == "" then null else $all[. + 3] end)}}]
    | from_entries' >"$TOM_SETTINGS_FILES" || return 1
  tom_settings_query
}

# Evaluate the registry against the copies, which edits may have changed.
tom_settings_query() {
  local i style_chosen theme_chosen mime_system
  local -a texts=()
  for i in "${!TOM_SETTINGS_NAMES[@]}"; do
    texts+=(--rawfile "text:${TOM_SETTINGS_NAMES[i]}" "${TOM_SETTINGS_COPIES[i]}")
  done
  style_chosen=$(tom_style_selected) || return 1
  theme_chosen=$(tom_theme_selected) || return 1
  mime_system=$(tom_mimeapps_system_json) || return 1
  tom_work_file && TOM_SETTINGS_STATE=$REPLY
  jq --slurpfile files "$TOM_SETTINGS_FILES" --slurpfile style "$TOM_SETTINGS_STYLE_FILE" \
    --slurpfile theme "$TOM_SETTINGS_THEME_FILE" \
    --slurpfile base "${TOM_SETTINGS_THEME_BASE:-/dev/null}" \
    --slurpfile style_base "$(tom_style_load "$TOM_DEFAULT_STYLE" 2>/dev/null || printf '%s' "$TOM_SETTINGS_STYLE_FILE")" \
    --argjson mime_system "$mime_system" \
    --arg style_chosen "$style_chosen" --arg theme_chosen "$theme_chosen" "${texts[@]}" \
    '$files[0] as $files | $style[0] as $style | $theme[0] as $theme | $base[0] as $theme_base | '"$TOM_SETTINGS_QUERY" \
    "$TOM_SETTINGS_REGISTRY" >"$TOM_SETTINGS_STATE" || {
    echo "tom: cannot read the settings registry: $TOM_SETTINGS_REGISTRY" >&2
    return 1
  }
}

# Fail if the registry has no such key.
tom_settings_known() {
  jq -e --arg key "$1" 'any(.settings[]; .key == $key)' "$TOM_SETTINGS_REGISTRY" >/dev/null && return 0
  echo "tom: unknown setting: $1 (run: tom settings list)" >&2
  return 1
}

# Print a page id for a page id, page alias or setting key.
tom_settings_page() {
  jq -er --arg name "$1" '
    ([.pages[] | select(.id == $name)] + [.pages[] | select(.aliases | index([$name]))] | .[0].id)
    // ([.settings[] | select(.key == $name)] | .[0].page) // empty
  ' "$TOM_SETTINGS_REGISTRY" && return 0
  echo "tom: unknown settings page: $1 (run: tom settings list)" >&2
  return 1
}

# Set REPLY to the index of a registry file name.
tom_settings_index() {
  local i
  for i in "${!TOM_SETTINGS_NAMES[@]}"; do
    if [[ ${TOM_SETTINGS_NAMES[i]} == "$1" ]]; then
      REPLY=$i
      return 0
    fi
  done
  return 1
}

# --- writing -----------------------------------------------------------------

tom_settings_conflict() {
  echo "tom: $1 changed on disk; read it again before changing it" >&2
  return "$TOM_SETTINGS_CONFLICT"
}

# Fail if file <index> no longer has the revision that was loaded, or, with a
# second argument, if the loaded one is not the one the caller saw.
tom_settings_unchanged() {
  local i=$1 expected=${2:-} now
  if [[ -n $expected && $expected != "${TOM_SETTINGS_REVISIONS[i]}" ]]; then
    tom_settings_conflict "${TOM_SETTINGS_PATHS[i]}"
    return
  fi
  [[ ${TOM_SETTINGS_PATHS[i]} != "$TOM_SETTINGS_THEME_BASE" ]] || return 0
  now=$(tom_file_revision "${TOM_SETTINGS_PATHS[i]}") || return 1
  [[ $now == "${TOM_SETTINGS_REVISIONS[i]}" ]] || tom_settings_conflict "${TOM_SETTINGS_PATHS[i]}"
}

# Render the Hyprland fragment from the current state; "strict" fails on an
# invalid value instead of leaving it out.
tom_settings_stage_fragment() {
  local errors
  errors=$(jq -r '.settings[] | select(.hyprland and .error) | .error' "$TOM_SETTINGS_STATE") || return 1
  if [[ -n $errors ]]; then
    printf '%s\n' "$errors" | sed 's/^/tom: /' >&2
    [[ ${1:-} != strict ]] || return 1
  fi
  tom_work_file
  {
    echo "-- Generated by Tom from ~/.config/tom/{keyboard,input,displays}.conf. Do not"
    echo "-- edit; run: tom settings apply. Load this after the base input settings and"
    echo "-- before the keyboard fragment, which extends the options."
    jq -r "$TOM_SETTINGS_FRAGMENT" "$TOM_SETTINGS_STATE"
  } >"$REPLY" || return 1
  tom_stage "$(tom_settings_fragment_file)" "$REPLY"
}

# Print the theme to use for mode $1 (light or dark): the counterpart by name,
# then the style's default, then any theme with that mode.
tom_settings_theme_for_mode() {
  local mode=$1 id other file candidate
  id=$(tom_manifest_id "$TOM_SETTINGS_THEME_FILE")
  other=light
  [[ $mode == light ]] && other=dark
  candidate=${id/-$other/-$mode}
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    file=$(tom_theme_load "$id" 2>/dev/null) || continue
    if [[ $(jq -r .mode "$file") == "$mode" ]]; then
      printf '%s' "$id"
      return 0
    fi
  done <<<"$candidate
${candidate%-custom}
$(jq -r .defaults.theme "$TOM_SETTINGS_STYLE_FILE")
$(tom_theme_ids)"
  echo "tom: there is no $mode theme (run: tom theme list)" >&2
  return 1
}

# Stage a theme token change. A shipped theme is never edited: the change goes
# to the user's own copy, <id>-custom, which becomes the selected theme.
# tom_settings_stage_theme_token <path-json> <value-json>
tom_settings_stage_theme_token() {
  local path=$1 value=$2 source=$TOM_SETTINGS_THEME_FILE id target copy
  id=$(tom_manifest_id "$source")
  if [[ $(tom_theme_source "$source") == shipped ]]; then
    id=$id-custom
    if [[ -e $TOM_CONFIG_DIR/tom/themes/$id/theme.json ]]; then
      source=$(tom_theme_load "$id") || return 1
    fi
  fi
  target=$TOM_CONFIG_DIR/tom/themes/$id/theme.json
  # The scratch copy sits in a directory named after the id, like the real one.
  mkdir -p "$TOM_WORK_DIR/themes/$id" || return 1
  copy=$TOM_WORK_DIR/themes/$id/theme.json
  jq --arg id "$id" --argjson path "$path" --argjson value "$value" '
    (if .id != $id then .id = $id | .name += " (Custom)" else . end)
    | setpath($path; $value)
  ' "$source" >"$copy" || return 1
  tom_manifest_check "theme '$id'" "$copy" "$TOM_THEME_SCHEMA" "$id" "$TOM_THEME_LIMITS" || return 1
  tom_stage "$target" "$copy"
  tom_appearance_stage "$copy" "$TOM_SETTINGS_STYLE_FILE" || return 1
  tom_selection_stage "$(tom_theme_selection_file)" "$id"
}

# tom_settings_set <dry_run> <key> <text> [<revision>]
tom_settings_set() {
  local dry_run=$1 key=$2 text=$3 expected=${4:-} row checked value problem format name path index id
  local -a run=()
  tom_settings_known "$key" || return 1
  tom_settings_load || return 1
  row=$(jq -c --arg key "$key" '.settings[] | select(.key == $key)' "$TOM_SETTINGS_REGISTRY") || return 1
  checked=$(jq -nc --argjson setting "$row" --arg text "$text" "$TOM_SETTINGS_CHECKS"'
    $text | typed($setting) | {value: ., problem: problem($setting)}') || return 1
  problem=$(jq -r '.problem // empty' <<<"$checked")
  if [[ -n $problem ]]; then
    echo "tom: $key $problem" >&2
    return 1
  fi
  value=$(jq -c .value <<<"$checked")
  format=$(jq -r .store.format <<<"$row")
  name=$(jq -r '.store.file // "active-theme"' <<<"$row")
  path=$(jq -c '.store.path // []' <<<"$row")
  tom_settings_index "$name" && index=$REPLY
  tom_settings_unchanged "$index" "$expected" || return

  while IFS= read -r id; do
    run+=("$id")
  done < <(jq -r '.set[]?' <<<"$row")
  if [[ $format == mode ]]; then
    [[ $text != "$(jq -r .mode "$TOM_SETTINGS_THEME_FILE")" ]] || return 0
    text=$(tom_settings_theme_for_mode "$text") || return 1
    run=(theme set)
  fi
  if ((${#run[@]})); then
    if ((dry_run)); then
      "$TOM_ROOT/bin/tom-${run[0]}-${run[1]}" --dry-run "$text"
    else
      "$TOM_ROOT/bin/tom-${run[0]}-${run[1]}" "$text" >/dev/null
    fi
    return
  fi

  case $format in
    theme)
      tom_settings_stage_theme_token "$path" "$value" || return 1
      ;;
    json)
      tom_json_edit "${TOM_SETTINGS_COPIES[index]}" "$path" "$value" || {
        echo "tom: ${TOM_SETTINGS_PATHS[index]} is not valid JSON; fix it first" >&2
        return 1
      }
      if [[ $(jq -r .renders <<<"$row") == true ]]; then
        TOM_SHELL_JSON_COPY=${TOM_SETTINGS_COPIES[index]} \
          tom_appearance_stage "$TOM_SETTINGS_THEME_FILE" "$TOM_SETTINGS_STYLE_FILE" || return 1
      fi
      tom_stage "${TOM_SETTINGS_PATHS[index]}" "${TOM_SETTINGS_COPIES[index]}"
      ;;
    conf)
      tom_conf_set "${TOM_SETTINGS_COPIES[index]}" "$(jq -r .store.name <<<"$row")" "$(jq -r . <<<"$value")" || return 1
      if [[ $(jq -r 'has("hyprland")' <<<"$row") == true ]]; then
        tom_settings_query && tom_settings_stage_fragment || return 1
      elif [[ $name == fonts.conf ]]; then
        TOM_FONTS_COPY=${TOM_SETTINGS_COPIES[index]} \
          tom_appearance_stage "$TOM_SETTINGS_THEME_FILE" "$TOM_SETTINGS_STYLE_FILE" || return 1
      fi
      tom_stage "${TOM_SETTINGS_PATHS[index]}" "${TOM_SETTINGS_COPIES[index]}"
      ;;
    mimeapps)
      tom_mimeapps_set "${TOM_SETTINGS_COPIES[index]}" "$(jq -c '.store.types // []' <<<"$row")" \
        "$(jq -r . <<<"$value")" || return 1
      tom_stage "${TOM_SETTINGS_PATHS[index]}" "${TOM_SETTINGS_COPIES[index]}"
      ;;
  esac
  tom_settings_unchanged "$index" || return
  tom_staged_commit "$dry_run"
}

# Print "key<TAB>current<TAB>default" for the settings of page $1 that have a
# value of their own and can be reset.
tom_settings_resettable() {
  jq -r --arg page "$1" '[.settings[] | select(.page == $page and .resettable)]
    # A theme reset leaves the changes in the copy of the old theme behind.
    | any(.[]; .key == "appearance.theme") as $theme
    | .[] | select(($theme and .store.format == "theme") | not)
    | [.key, (if .error then "invalid" else .value | if type == "string" then . else tojson end end),
       (.default_label // (if has("page_default") then .page_default else .default end | if . == null then "default" else . end) | if type == "string" then . else tojson end)] | @tsv' "$TOM_SETTINGS_STATE"
}

# Take values out of their files, so the defaults apply again. The caller has
# run tom_settings_load.
# tom_settings_reset <dry_run> <backup> <revision or ""> <key>...
tom_settings_reset() {
  local dry_run=$1 backup=$2 expected=$3 key row format name path index changed=" " store
  local fonts="" shell="" appearance=0 theme_reset=0 keyboard=0 bindings=0 hyprland=0 tokens=() stamp file default
  shift 3
  for key in "$@"; do
    tom_settings_known "$key" || return 1
    row=$(jq -c --arg key "$key" '.settings[] | select(.key == $key)' "$TOM_SETTINGS_STATE") || return 1
    store=$(jq -r '[.store.format, .store.file // "active-theme", .store.name // "", (.resettable | tostring), .source] | join("|")' <<<"$row")
    IFS='|' read -r format name file path default <<<"$store"
    tom_settings_index "$name" && index=$REPLY
    tom_settings_unchanged "$index" "$expected" || return
    if [[ $path != true ]]; then
      if [[ $default == theme ]]; then
        echo "tom: $key comes from the theme and has no default of its own" >&2
        return 1
      fi
      continue
    fi
    path=$(jq -c '.store.path // []' <<<"$row")
    case $format in
      selection)
        tom_selection_unset "${TOM_SETTINGS_COPIES[index]}" || return 1
        appearance=1
        if [[ $name == theme ]]; then theme_reset=1; else TOM_SETTINGS_STYLE_FILE=$(tom_style_load "$TOM_DEFAULT_STYLE") || return 1; fi
        ;;
      theme)
        tokens+=("$path" "$(jq -c .default <<<"$row")")
        continue
        ;;
      json)
        tom_json_edit "${TOM_SETTINGS_COPIES[index]}" "$path" "" || return 1
        shell=${TOM_SETTINGS_COPIES[index]}
        [[ $(jq -r .renders <<<"$row") != true ]] || appearance=1
        ;;
      conf)
        tom_conf_unset "${TOM_SETTINGS_COPIES[index]}" "$file" || return 1
        [[ $file != super-position ]] || keyboard=1
        [[ $file != shortcut-preset ]] || bindings=1
        [[ $name != fonts.conf ]] || appearance=1 fonts=${TOM_SETTINGS_COPIES[index]}
        [[ $(jq -r 'has("hyprland")' <<<"$row") != true ]] || hyprland=1
        ;;
      mimeapps)
        tom_mimeapps_unset "${TOM_SETTINGS_COPIES[index]}" "$(jq -c '.store.types // []' <<<"$row")" || return 1
        ;;
    esac
    [[ $changed == *" $index "* ]] || changed+="$index "
  done

  # Without a chosen theme the tokens of the old one do not matter; its file
  # stays, so choosing it again brings them back.
  if ((${#tokens[@]} && !theme_reset)); then
    while ((${#tokens[@]})); do
      # Later tokens build on the copy the earlier ones edited.
      tom_settings_restore_token "${tokens[0]}" "${tokens[1]}" || return 1
      tokens=("${tokens[@]:2}")
    done
    tom_settings_index active-theme && changed+="$REPLY "
    appearance=1
  fi
  if ((appearance)); then
    if ((theme_reset)); then
      default=$(jq -r .defaults.theme "$TOM_SETTINGS_STYLE_FILE")
      TOM_SETTINGS_THEME_FILE=$(tom_theme_load "$default") || return 1
    elif [[ $TOM_SETTINGS_THEME_FILE != "$TOM_WORK_DIR"/* ]]; then
      TOM_SETTINGS_THEME_FILE=$(tom_theme_effective "$TOM_SETTINGS_STYLE_FILE") || return 1
    fi
    TOM_FONTS_COPY=$fonts TOM_SHELL_JSON_COPY=$shell \
      tom_appearance_stage "$TOM_SETTINGS_THEME_FILE" "$TOM_SETTINGS_STYLE_FILE" || return 1
  fi
  ((!keyboard)) || tom_keyboard_stage_fragment "$TOM_DEFAULT_SUPER_POSITION" || return 1
  ((!bindings)) || tom_keybindings_stage "$TOM_DEFAULT_PRESET" || return 1
  if ((hyprland)); then
    tom_settings_query && tom_settings_stage_fragment || return 1
  fi

  stamp=$(date +%Y%m%d-%H%M%S)
  for index in $changed; do
    file=${TOM_SETTINGS_PATHS[index]}
    tom_settings_unchanged "$index" || return
    if ((backup)); then
      tom_work_file
      tom_user_file_copy "$file" "$REPLY" || return 1
      tom_stage "$file.bak.$stamp" "$REPLY"
    fi
    tom_stage "$file" "${TOM_SETTINGS_COPIES[index]}"
  done
  tom_staged_commit "$dry_run"
}

# Put one token of the user's theme copy back, in the scratch copy.
tom_settings_restore_token() {
  local id copy
  id=$(tom_manifest_id "$TOM_SETTINGS_THEME_FILE")
  tom_settings_index active-theme
  copy=$TOM_WORK_DIR/themes/$id/theme.json
  mkdir -p "$TOM_WORK_DIR/themes/$id" || return 1
  jq --argjson path "$1" --argjson value "$2" '
    setpath($path; $value)
  ' "${TOM_SETTINGS_COPIES[REPLY]}" >"$copy.new" && mv -f "$copy.new" "$copy" || return 1
  TOM_SETTINGS_COPIES[REPLY]=$copy
  TOM_SETTINGS_THEME_FILE=$copy
}
