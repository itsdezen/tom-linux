#!/bin/bash
# Seed Files (Nautilus) sidebar bookmarks once, from the user's XDG folders.
#
# Nautilus reads ~/.config/gtk-3.0/bookmarks (GTK 4 file dialogs read the
# gtk-4.0 copy). The shipped seed holds only Other Locations; the first session
# that finds the seed still unmodified and at least one existing XDG folder
# replaces it with file:// shortcuts for those folders plus Other Locations.
# Custom bookmark files are never rewritten, and missing folders are skipped.

# shellcheck shell=bash

tom_files_bookmarks_xdg_dir() {
  local key=$1 default=$2 home=${HOME%/} file=$TOM_CONFIG_DIR/user-dirs.dirs
  local var="XDG_${key}_DIR" line value
  if [[ -r $file ]]; then
    while IFS= read -r line || [[ -n $line ]]; do
      line=${line%$'\r'}
      [[ $line =~ ^[[:space:]]*(export[[:space:]]+)?${var}[[:space:]]*=[[:space:]]*(.*)$ ]] || continue
      value=${BASH_REMATCH[2]}
      value=${value#"${value%%[![:space:]]*}"}
      value=${value%"${value##*[![:space:]]}"}
      if [[ $value =~ ^\"(.*)\"$ ]]; then
        value=${BASH_REMATCH[1]}
      elif [[ $value =~ ^\'(.*)\'$ ]]; then
        value=${BASH_REMATCH[1]}
      fi
      value=${value//\$\{HOME\}/$home}
      value=${value//\$HOME/$home}
      if [[ $value == /* ]]; then
        printf '%s' "$value"
        return 0
      fi
    done <"$file"
  fi
  printf '%s/%s' "$home" "$default"
}

tom_files_bookmarks_uri() {
  local path=$1 encoded
  encoded=$(jq -rn --arg p "$path" '$p | split("/") | map(@uri) | join("/")') || return 1
  printf 'file://%s' "$encoded"
}

# Build the generated bookmark file in TOM_FILES_BOOKMARKS_CONTENT and set
# TOM_FILES_BOOKMARK_XDG_COUNT to the number of existing XDG folders included.
tom_files_bookmarks_generate() {
  local key default path target uri count=0 out="" home=${HOME%/}
  local -A seen=()
  local -a specs=(
    "DESKTOP Desktop"
    "DOCUMENTS Documents"
    "DOWNLOAD Downloads"
    "PICTURES Pictures"
    "MUSIC Music"
    "VIDEOS Videos"
  )
  local spec
  for spec in "${specs[@]}"; do
    read -r key default <<<"$spec"
    path=$(tom_files_bookmarks_xdg_dir "$key" "$default") || return 1
    [[ $path != "$home" && $path != "$home/" ]] || continue
    [[ -z ${seen[$path]:-} ]] || continue
    target=$(tom_target_path "$path")
    [[ -d $target ]] || continue
    seen["$path"]=1
    uri=$(tom_files_bookmarks_uri "$path") || return 1
    out+="$uri"$'\n'
    count=$((count + 1))
  done
  out+="computer:/// Other Locations"$'\n'
  TOM_FILES_BOOKMARK_XDG_COUNT=$count
  TOM_FILES_BOOKMARKS_CONTENT=$out
}

# Stage both bookmark files only while they still match the shipped seed.
tom_files_bookmarks_stage() {
  local version path seed resolved
  for version in 3 4; do
    path=$TOM_CONFIG_DIR/gtk-$version.0/bookmarks
    seed=$TOM_ROOT/config/user-defaults/gtk-$version.0/bookmarks
    [[ -f $seed ]] || continue
    tom_files_bookmarks_generate || return 1
    ((TOM_FILES_BOOKMARK_XDG_COUNT > 0)) || continue
    resolved=$(tom_resolve_file "$path") || return 1
    if [[ -e $resolved ]] && ! tom_same_text "$resolved" "$seed"; then
      continue
    fi
    tom_work_file
    printf '%s' "$TOM_FILES_BOOKMARKS_CONTENT" >"$REPLY" || return 1
    tom_stage "$path" "$REPLY"
  done
}
