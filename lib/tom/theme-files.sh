#!/bin/bash
# User-file layer shared by the theme, style and keyboard engines: XDG paths
# under an optional target root, symlink-aware atomic writes, staged commits,
# and minimal edits of files the user also edits by hand.

# shellcheck shell=bash

# --- paths -------------------------------------------------------------------

# XDG paths are target-relative: with TOM_TARGET_ROOT=/mnt and HOME=/home/ada,
# files are written under /mnt/home/ada while generated content refers to
# /home/ada (or ~), which is what the booted system sees.
tom_user_paths_init() {
  local home=${HOME:-} path
  [[ $home == /* ]] || tom_die "HOME must be an absolute path"
  home=${home%/}
  # The XDG base directory specification says relative values are ignored.
  TOM_CONFIG_HOME=${XDG_CONFIG_HOME:-}
  [[ $TOM_CONFIG_HOME == /* ]] || TOM_CONFIG_HOME=$home/.config
  TOM_CONFIG_HOME=${TOM_CONFIG_HOME%/}
  TOM_STATE_HOME=${XDG_STATE_HOME:-}
  [[ $TOM_STATE_HOME == /* ]] || TOM_STATE_HOME=$home/.local/state
  TOM_STATE_HOME=${TOM_STATE_HOME%/}
  for path in "$TOM_CONFIG_HOME" "$TOM_STATE_HOME"; do
    # These paths are embedded in quoted strings of generated CSS/TOML/INI.
    if [[ $path == *[[:cntrl:]\"\\]* ]]; then
      tom_die "unsupported character in user path: $path"
    fi
  done
  if [[ -n ${TOM_TARGET_ROOT%/} && ! -d $TOM_TARGET_ROOT ]]; then
    tom_die "target root does not exist: $TOM_TARGET_ROOT"
  fi
  # shellcheck disable=SC2034 # used by the theme, style and keyboard engines
  TOM_CONFIG_DIR=$(tom_target_path "$TOM_CONFIG_HOME")
  # shellcheck disable=SC2034
  TOM_CURRENT_DIR=$(tom_target_path "$TOM_STATE_HOME/tom/current")
}

# Shorten a path below HOME to ~/..., so generated references stay portable.
tom_tilde_path() {
  local path=$1 home=${HOME%/}
  if [[ -n $home && $path == "$home"/* ]]; then
    printf '%s' "~${path#"$home"}"
  else
    printf '%s' "$path"
  fi
}

# Lexical relative path from directory $1 to path $2 (both absolute).
tom_relative_path() {
  local from=${1%/} to=$2 up=""
  while [[ $to != "$from"/* ]]; do
    from=${from%/*}
    up+=../
  done
  printf '%s%s' "$up" "${to#"$from"/}"
}

# Set REPLY to the closest ancestor of an absolute path that exists in any
# form, including a dangling link. No subprocess: this runs for every file.
tom_existing_parent() {
  REPLY=${1%/*}
  while [[ -n $REPLY && ! -e $REPLY && ! -L $REPLY ]]; do
    REPLY=${REPLY%/*}
  done
  REPLY=${REPLY:-/}
}

# Follow symlinks to the file that must be read or written, and print it.
# With a target root, absolute links are resolved inside that root, and any
# path that would leave it is refused so an image build never edits the host.
tom_resolve_file() {
  local path=$1 root=${TOM_TARGET_ROOT%/} link depth=0 probe real_probe real_root
  while [[ -L $path ]]; do
    if ((++depth > 40)); then
      echo "tom: too many levels of symbolic links: $1" >&2
      return 1
    fi
    link=$(readlink "$path") || return 1
    if [[ $link != /* ]]; then
      path=${path%/*}/$link
    elif [[ -n $root && $link != "$root"/* ]]; then
      path=$root$link
    else
      path=$link
    fi
  done
  if [[ -e $path && ! -f $path ]]; then
    echo "tom: not a regular file: $path" >&2
    return 1
  fi
  tom_existing_parent "$path" && probe=$REPLY
  if [[ ! -d $probe ]]; then
    echo "tom: not a directory: $probe" >&2
    return 1
  fi
  if [[ -n $root ]]; then
    real_probe=$(cd -P -- "$probe" && pwd -P) || return 1
    real_root=$(cd -P -- "$root" && pwd -P) || return 1
    if [[ $real_probe/ != "$real_root"/* ]]; then
      echo "tom: refusing path outside the target root: $1 -> $path" >&2
      return 1
    fi
  fi
  printf '%s' "$path"
}

# --- staged writes -----------------------------------------------------------

# Commands stage complete file contents first and commit them together, so a
# bad theme or an unwritable path is reported before anything is changed.
TOM_STAGED_PATHS=()
TOM_STAGED_CONTENT=()

tom_work_dir_init() {
  TOM_WORK_DIR=$(mktemp -d) || tom_die "cannot create a temporary directory"
  trap 'rm -rf "$TOM_WORK_DIR"' EXIT
}

# Reserve a scratch file for new content; the name is returned in REPLY.
# Call it in the main shell, not in a subshell, so numbers stay unique.
tom_work_file() {
  TOM_WORK_COUNT=$((${TOM_WORK_COUNT:-0} + 1))
  REPLY=$TOM_WORK_DIR/$TOM_WORK_COUNT
}

tom_stage() {
  TOM_STAGED_PATHS+=("$1")
  TOM_STAGED_CONTENT+=("$2")
}

# Copy the current content of a user file (following symlinks) to $2; a
# missing file yields an empty copy.
tom_user_file_copy() {
  local resolved
  resolved=$(tom_resolve_file "$1") || return 1
  if [[ -e $resolved ]]; then
    cat -- "$resolved" >"$2"
  else
    : >"$2"
  fi
}

tom_write_atomic() {
  local path=$1 content=$2 dir tmp
  dir=${path%/*}
  dir=${dir:-/}
  mkdir -p -- "$dir" || return 1
  tmp=$(mktemp "$dir/.tom.XXXXXX") || return 1
  # cp -p first keeps the mode of an existing file.
  if { if [[ -e $path ]]; then cp -p -- "$path" "$tmp"; else chmod 0644 "$tmp"; fi; } &&
    cat -- "$content" >"$tmp" && mv -f -- "$tmp" "$path"; then
    return 0
  fi
  rm -f -- "$tmp"
  echo "tom: cannot write file: $path" >&2
  return 1
}

# Ask a running Hyprland to load generated files again. It watches files, but
# only those that existed when it last loaded its configuration.
tom_hyprland_reload() {
  if [[ -z ${TOM_TARGET_ROOT%/} && -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && command -v hyprctl >/dev/null; then
    hyprctl reload >/dev/null 2>&1 || tom_warn "Hyprland did not reload; the change applies at the next login"
  fi
}

# Give the running session the pointer, GTK theme and light or dark preference
# of the generated theme. Hyprland reads the variables in its configuration only
# when it starts. On Wayland, GTK apps, and browsers through the desktop portal,
# follow gsettings, not settings.ini. The values stay for the next login.
tom_theme_session() {
  local file=$TOM_CURRENT_DIR/theme/theme.json cursor size scheme gtk icons key value
  [[ -z ${TOM_TARGET_ROOT%/} && -n ${HYPRLAND_INSTANCE_SIGNATURE:-} && -f $file ]] || return 0
  IFS=$'\t' read -r cursor size scheme gtk icons < <(jq -r \
    '[.cursor.theme, .cursor.size, "prefer-\(.mode)", .toolkit.gtk3_theme, .icons.theme] | @tsv' "$file") || return 0
  if command -v hyprctl >/dev/null; then
    hyprctl setcursor "$cursor" "$size" >/dev/null 2>&1 || tom_warn "the pointer changes at the next login"
  fi
  command -v gsettings >/dev/null || return 0
  while read -r key value; do
    # Fails without the schema, and then nothing reads it either.
    gsettings set org.gnome.desktop.interface "$key" "$value" 2>/dev/null </dev/null || return 0
  done <<<"color-scheme $scheme
gtk-theme $gtk
icon-theme $icons
cursor-theme $cursor
cursor-size $size"
}

# Whether two text files are equal. In bash, because Arch's base system has no
# cmp. The added character keeps trailing newlines in the comparison.
tom_same_text() {
  [[ $(cat -- "$1" && printf x) == "$(cat -- "$2" && printf x)" ]]
}

# Commit staged files in order. With dry_run=1 only the plan is printed.
tom_staged_commit() {
  local dry_run=$1 i path probe changed=0 hyprland=0 theme=0
  local -a resolved=() action=()
  for i in "${!TOM_STAGED_PATHS[@]}"; do
    path=$(tom_resolve_file "${TOM_STAGED_PATHS[i]}") || return 1
    resolved[i]=$path
    if [[ ! -e $path ]]; then
      action[i]=create
    elif tom_same_text "$path" "${TOM_STAGED_CONTENT[i]}"; then
      action[i]=unchanged
      continue
    else
      action[i]=update
      if [[ ! -w $path ]]; then
        echo "tom: file is not writable: $path" >&2
        return 1
      fi
    fi
    tom_existing_parent "$path" && probe=$REPLY
    if [[ ! -w $probe ]]; then
      echo "tom: directory is not writable: $probe" >&2
      return 1
    fi
  done
  for i in "${!TOM_STAGED_PATHS[@]}"; do
    [[ ${action[i]} != unchanged ]] || continue
    changed=$((changed + 1))
    if ((dry_run)); then
      printf '%s %s\n' "${action[i]}" "${resolved[i]}"
    else
      tom_write_atomic "${resolved[i]}" "${TOM_STAGED_CONTENT[i]}" || return 1
      [[ ${TOM_STAGED_PATHS[i]} != "$TOM_CURRENT_DIR"/*/hyprland.lua ]] || hyprland=1
      case ${TOM_STAGED_PATHS[i]} in
        "$TOM_CURRENT_DIR"/theme/theme.json) theme=1 ;;
      esac
    fi
  done
  ((!hyprland)) || tom_hyprland_reload
  ((!theme)) || tom_theme_session
  if ((dry_run && !changed)); then
    echo "no changes"
  fi
}

# --- minimal edits -----------------------------------------------------------

# Selection files (~/.config/tom/theme, ~/.config/tom/style) hold one id.
# Blank lines and # comments are allowed and preserved.
tom_selection_read() {
  local resolved
  resolved=$(tom_resolve_file "$1") || return 1
  [[ -e $resolved ]] || return 0
  awk '
    { gsub(/^[ \t]+|[ \t\r]+$/, "") }
    $0 != "" && $0 !~ /^#/ { print; exit }
  ' "$resolved"
}

tom_selection_stage() {
  local path=$1 id=$2 old
  tom_work_file && old=$REPLY
  tom_user_file_copy "$path" "$old" || return 1
  tom_work_file
  awk -v id="$id" '
    !done && $0 !~ /^[ \t\r]*(#.*)?$/ { print id; done = 1; next }
    { print }
    END { if (!done) print id }
  ' "$old" >"$REPLY" || return 1
  tom_stage "$path" "$REPLY"
}

# tom_ini_set <file> <section> <pairs-file> — edit a scratch copy in place with
# the key=value lines of <pairs-file>: replace known keys, add missing ones,
# keep every other line.
tom_ini_set() {
  local file=$1 section=$2 pairs=$3
  tom_work_file
  awk -v section="$section" '
    function add_missing(  i) {
      for (i = 1; i <= count; i++)
        if (!(order[i] in done)) { print order[i] "=" value[order[i]]; done[order[i]] = 1 }
    }
    function print_blanks() { while (blanks > 0) { print ""; blanks-- } }
    NR == FNR {
      eq = index($0, "=")
      key = substr($0, 1, eq - 1)
      order[++count] = key
      value[key] = substr($0, eq + 1)
      next
    }
    /^[ \t\r]*$/ { blanks++; next }
    /^[ \t]*\[/ {
      if (inside) add_missing()
      print_blanks()
      name = $0
      sub(/^[ \t]*\[/, "", name)
      sub(/\].*$/, "", name)
      inside = (name == section)
      if (inside) seen = 1
      print
      printed = 1
      next
    }
    {
      print_blanks()
      if (inside && (eq = index($0, "=")) > 0) {
        key = substr($0, 1, eq - 1)
        gsub(/^[ \t]+|[ \t]+$/, "", key)
        if (key in value) {
          if (!(key in done)) print key "=" value[key]
          done[key] = 1
          next
        }
      }
      print
      printed = 1
    }
    END {
      if (inside) add_missing()
      print_blanks()
      if (!seen) {
        if (printed) print ""
        print "[" section "]"
        add_missing()
      }
    }
  ' "$pairs" "$file" >"$REPLY" || return 1
  cat -- "$REPLY" >"$file"
}

# tom_prepend_include <file> <needle> <line>... — put an include at the top of
# a scratch copy unless the file already mentions it. A commented-out include
# counts as a mention, which is how a user opts one application out.
tom_prepend_include() {
  local file=$1 needle=$2
  shift 2
  if grep -qF -- "$needle" "$file"; then
    return 0
  fi
  tom_work_file
  {
    printf '%s\n' "$@"
    cat -- "$file"
  } >"$REPLY"
  cat -- "$REPLY" >"$file"
}

# --- manifests ---------------------------------------------------------------

tom_valid_id() {
  [[ ${#1} -le 64 && $1 =~ ^[a-z0-9][a-z0-9-]*$ ]]
}

# tom_manifest_check <label> <file> <schema> <expected-id> [<extra-jq-errors>]
# Validate a theme or style manifest; print problems and fail if there are any.
tom_manifest_check() {
  local label=$1 file=$2 schema=$3 id=$4 extra=${5:-empty} errors
  if ! errors=$(jq -r --slurpfile schema "$schema" -f "$TOM_VALIDATOR" "$file" 2>/dev/null); then
    if jq empty "$file" >/dev/null 2>&1; then
      errors="manifest: a value has the wrong type"
    else
      errors="not a valid JSON document: $file"
    fi
  fi
  if [[ -z $errors ]]; then
    errors=$(jq -rs --arg id "$id" '
      def bounded($path; $min; $max):
        getpath($path) as $v
        | if $v < $min or $v > $max
          then "manifest.\($path | join(".")): must be between \($min) and \($max)"
          else empty end;
      if length != 1 then "expected exactly one JSON document" else .[0]
      | (if .id != $id then "manifest.id: must match directory name \($id)" else empty end),
        (paths(type == "string") as $p
          | select(getpath($p) | explode | any(. < 32 or . == 127))
          | "manifest.\($p | map(tostring) | join(".")): control characters are not allowed"),
        ('"$extra"')
      end
    ' "$file") || errors="manifest: validation failed"
  fi
  if [[ -n $errors ]]; then
    printf '%s\n' "$errors" | sed "s|^|tom: $label: |" >&2
    return 1
  fi
}

# The id of a manifest found at <dir>/<id>/<kind>.json.
tom_manifest_id() {
  local dir=${1%/*}
  printf '%s' "${dir##*/}"
}
