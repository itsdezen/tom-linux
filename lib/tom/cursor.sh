#!/bin/bash
# The tom-cursors theme: building it from cursors/, installing it for one user
# and finding installed cursor themes. Needs theme-files.sh and config-edit.sh.

# shellcheck shell=bash

TOM_CURSOR_SOURCE=${TOM_CURSOR_SOURCE:-$TOM_ROOT/cursors}
# shellcheck disable=SC2034 # used by bin/tom-cursor-*
TOM_CURSOR_BUNDLE=$TOM_ROOT/build/tom-cursors
# Written by the build into every theme. Only a directory that has it may be
# replaced or removed.
TOM_CURSOR_RECORD=tom-cursors.json

# A name for the exact state of the sources, or nothing without sources.
tom_cursor_source_id() {
  [[ -f $TOM_CURSOR_SOURCE/theme.json ]] || return 0
  local LC_ALL=C
  tom_hash_files "$TOM_CURSOR_SOURCE"/{build.py,theme.json} "$TOM_CURSOR_SOURCE"/src/*.svg | tom_hash_files -
}

# Where themes are looked for, the first match winning. hyprcursor knows only
# ~/.local/share, whatever XDG_DATA_HOME says, so that is where Tom installs.
tom_cursor_user_dir() {
  tom_target_path "${HOME%/}/.local/share/icons"
}

tom_cursor_dirs() {
  local dir dirs
  tom_cursor_user_dir && echo
  tom_target_path "${HOME%/}/.icons" && echo
  IFS=: read -r -a dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for dir in ${dirs[@]+"${dirs[@]}"}; do
    [[ $dir != /* ]] || { tom_target_path "${dir%/}/icons" && echo; }
  done
}

# Set REPLY to the directory of an installed theme, or to nothing.
tom_cursor_find() {
  local dir
  while IFS= read -r dir; do
    REPLY=$dir/$1
    [[ ! -d $REPLY/cursors && ! -d $REPLY/hyprcursors ]] || return 0
  done < <(tom_cursor_dirs)
  REPLY=""
}

# Fail unless $1 is a complete theme from the build.
tom_cursor_bundle_check() {
  local bundle=$1 count
  [[ -d $bundle ]] || {
    echo "tom: no cursor theme at $bundle (run: tom cursor build)" >&2
    return 1
  }
  if ! count=$(jq -er '.cursors | numbers' "$bundle/$TOM_CURSOR_RECORD" 2>/dev/null) ||
    [[ ! -s $bundle/manifest.hl || ! -s $bundle/index.theme || ! -e $bundle/cursors/left_ptr ]] ||
    (($(find "$bundle/hyprcursors" -name '*.hlc' -size +0 | wc -l) != count)); then
    echo "tom: not a complete tom-cursors theme: $bundle" >&2
    return 1
  fi
}

# Whether $1 may be replaced: it is absent, or Tom wrote it. A link is the
# user's own arrangement, such as a configuration checkout.
tom_cursor_owned() {
  if [[ -L $1 ]]; then
    echo "tom: $1 is a link; remove it first" >&2
    return 1
  elif [[ -e $1 && ! -f $1/$TOM_CURSOR_RECORD ]]; then
    echo "tom: $1 was not made by Tom; move it away first" >&2
    return 1
  fi
}

# Put a finished directory in the place of $2. The old one stays until the new
# one is complete, and returns if the last step fails.
tom_cursor_swap() {
  local new=$1 target=$2 old=""
  if [[ -e $target ]]; then
    old=$new.old
    mv -- "$target" "$old" || return 1
  fi
  if ! mv -- "$new" "$target"; then
    [[ -z $old ]] || mv -- "$old" "$target"
    return 1
  fi
  [[ -z $old ]] || rm -rf -- "$old"
}

# Whether two themes come from the same build, compared by file names, contents
# and links.
tom_cursor_same() {
  [[ $(tom_cursor_digest "$1") == "$(tom_cursor_digest "$2")" ]]
}

tom_cursor_digest() (
  cd -- "$1" || exit 1
  export LC_ALL=C
  files=()
  while IFS= read -r file; do
    if [[ -L $file ]]; then
      printf '%s -> %s\n' "$file" "$(readlink "$file")"
    else
      files+=("$file")
    fi
  done < <(find . ! -type d | sort)
  printf '%s\n' ${files[@]+"${files[@]}"}
  ((${#files[@]} == 0)) || tom_hash_files "${files[@]}"
)
