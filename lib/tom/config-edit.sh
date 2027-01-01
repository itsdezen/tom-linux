#!/bin/bash
# Small edits of plain config files, and content revisions that tell whether a
# file changed since it was read. Reading, linking and atomic writing are in
# theme-files.sh.

# shellcheck shell=bash

# --- revisions ---------------------------------------------------------------

# Print one content hash per file, in order. A hash is used instead of a
# modification time: it survives a configuration checkout and never misses two
# changes within one tick of the clock.
tom_hash_files() {
  if command -v sha256sum >/dev/null; then
    sha256sum -- "$@"
  else
    shasum -a 256 -- "$@"
  fi | sed 's/^\\//; s/ .*$//'
}

# The revision of a user file, following links: a hash, or "absent".
tom_file_revision() {
  local resolved
  resolved=$(tom_resolve_file "$1") || return 1
  if [[ -e $resolved ]]; then
    tom_hash_files "$resolved"
  else
    printf 'absent\n'
  fi
}

# --- "key = value" files -----------------------------------------------------

# tom_conf_set <file> <name> <value> — edit a scratch copy in place. Every
# other line stays, and so does a comment behind the value. The first line
# with the key is replaced and later ones, which would win, are removed.
tom_conf_set() {
  tom_work_file
  awk -v name="$2" -v value="$3" '
    function key(line) { sub(/=.*$/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line); return line }
    index($0, "=") && key($0) == name {
      if (!done) print name " = " value (match($0, /[ \t]+#.*$/) ? substr($0, RSTART) : "")
      done = 1
      next
    }
    { print }
    END { if (!done) print name " = " value }
  ' "$1" >"$REPLY" || return 1
  cat -- "$REPLY" >"$1"
}

tom_conf_unset() {
  tom_work_file
  awk -v name="$2" '
    function key(line) { sub(/=.*$/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line); return line }
    index($0, "=") && key($0) == name { next }
    { print }
  ' "$1" >"$REPLY" || return 1
  cat -- "$REPLY" >"$1"
}

# --- JSON files --------------------------------------------------------------

# Edit one value of a scratch copy in place. Other keys and their order stay;
# the file is written with two-space indentation. Text that is not a JSON
# object is an error, so a file with a typo is never overwritten.
# tom_json_edit <file> <path-json> <value-json, or empty to remove the key>
tom_json_edit() {
  local change="[]"
  [[ -z $3 ]] || change="[$3]"
  tom_work_file
  if ! jq -Rs --argjson path "$2" --argjson change "$change" '
    def object: if type == "object" then . else {} end;
    def put($p; $v):
      object | .[$p[0]] = (if ($p | length) == 1 then $v else (.[$p[0]] | put($p[1:]; $v)) end);
    # Remove the key, then parents that are empty without it.
    def drop($p):
      if type != "object" or (has($p[0]) | not) then .
      elif ($p | length) == 1 then del(.[$p[0]])
      else .[$p[0]] |= drop($p[1:]) | if .[$p[0]] == {} then del(.[$p[0]]) else . end end;
    (if test("^\\s*$") then {} else fromjson end)
    | if type != "object" then error("not an object") else . end
    | if ($change | length) > 0 then put($path; $change[0]) else drop($path) end
  ' "$1" >"$REPLY" 2>/dev/null; then
    return 1
  fi
  cat -- "$REPLY" >"$1"
}

# tom_selection_unset <file> — remove the id from a scratch copy of a
# selection file and keep the comments.
tom_selection_unset() {
  tom_work_file
  awk '!done && $0 !~ /^[ \t\r]*(#.*)?$/ { done = 1; next } { print }' "$1" >"$REPLY" || return 1
  cat -- "$REPLY" >"$1"
}

# --- mimeapps.list -----------------------------------------------------------

# Edit a scratch copy of a mimeapps.list file. Only lines for the given MIME
# types under [Default Applications] change; comments, blank lines, other
# types and other sections stay as they are.
# tom_mimeapps_set <file> <types-json> <desktop-id>
tom_mimeapps_set() {
  local types
  types=$(jq -r '.[]' <<<"$2") || return 1
  tom_work_file
  awk -v types="$types" -v value="$3" '
    function trim(s) { gsub(/^[ \t\r]+|[ \t\r]+$/, "", s); return s }
    function add_missing(  i) {
      for (i = 1; i <= count; i++)
        if (!(order[i] in done)) { print order[i] "=" value; done[order[i]] = 1 }
    }
    BEGIN {
      n = split(types, raw, "\n")
      for (i = 1; i <= n; i++) {
        if (raw[i] == "" || (raw[i] in wanted)) continue
        wanted[raw[i]] = 1
        order[++count] = raw[i]
      }
    }
    {
      line = $0
      sub(/\r$/, "", line)
      trimmed = trim(line)
      if (trimmed ~ /^\[/) {
        if (inside) add_missing()
        print $0
        section = trimmed
        sub(/^\[/, "", section)
        sub(/\][ \t]*$/, "", section)
        inside = (section == "Default Applications")
        if (inside) seen = 1
        next
      }
      if (!inside) { print $0; next }
      if (trimmed == "" || substr(trimmed, 1, 1) == "#") { print $0; next }
      eq = index(line, "=")
      if (!eq) { print $0; next }
      key = trim(substr(line, 1, eq - 1))
      if (key in wanted) {
        if (!(key in done)) {
          comment = match(line, /[ \t]+#.*$/) ? substr(line, RSTART) : ""
          print key "=" value comment
          done[key] = 1
        }
        next
      }
      print $0
    }
    END {
      if (inside) add_missing()
      if (!seen) {
        if (NR > 0) print ""
        print "[Default Applications]"
        for (i = 1; i <= count; i++) print order[i] "=" value
      }
    }
  ' "$1" >"$REPLY" || return 1
  cat -- "$REPLY" >"$1"
}

# Remove the given MIME types from [Default Applications], keeping comments and
# every other line.
# tom_mimeapps_unset <file> <types-json>
tom_mimeapps_unset() {
  local types
  types=$(jq -r '.[]' <<<"$2") || return 1
  tom_work_file
  awk -v types="$types" '
    function trim(s) { gsub(/^[ \t\r]+|[ \t\r]+$/, "", s); return s }
    BEGIN {
      n = split(types, raw, "\n")
      for (i = 1; i <= n; i++) if (raw[i] != "") wanted[raw[i]] = 1
    }
    {
      line = $0
      sub(/\r$/, "", line)
      trimmed = trim(line)
      if (trimmed ~ /^\[/) {
        section = trimmed
        sub(/^\[/, "", section)
        sub(/\][ \t]*$/, "", section)
        inside = (section == "Default Applications")
        print $0
        next
      }
      if (inside && trimmed != "" && substr(trimmed, 1, 1) != "#") {
        eq = index(line, "=")
        if (eq) {
          key = trim(substr(line, 1, eq - 1))
          if (key in wanted) next
        }
      }
      print $0
    }
  ' "$1" >"$REPLY" || return 1
  cat -- "$REPLY" >"$1"
}

# Prefix a system path with TOM_TARGET_ROOT when reading defaults for that
# root. An explicit fixture directory that only exists as given stays as it is.
tom_mimeapps_rooted() {
  local path=$1 root=${TOM_TARGET_ROOT%/} rooted
  if [[ -z $root || $path == "$root" || $path == "$root"/* ]]; then
    printf '%s' "$path"
    return 0
  fi
  rooted=$root$path
  if [[ -e $rooted || ! -e $path || $path == /etc/* || $path == /usr/* ]]; then
    printf '%s' "$rooted"
  else
    printf '%s' "$path"
  fi
}

# JSON map of effective system defaults for [Default Applications], reading
# mimeapps.list files in XDG MIME Apps spec order. The user's own
# ~/.config/mimeapps.list is read separately by the settings query.
tom_mimeapps_system_json() {
  local raw_dir dir name file token lowered
  local -a config_dirs=() data_dirs=() raw_dirs=() desktops=() files=()
  local -A seen_file=() seen_key=()
  local -a lines=()
  local key value

  IFS=: read -ra config_dirs <<<"${XDG_CONFIG_DIRS:-/etc/xdg}"
  IFS=: read -ra data_dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  IFS=: read -ra raw_dirs <<<"${XDG_CURRENT_DESKTOP:-Hyprland}"
  for token in "${raw_dirs[@]}"; do
    lowered=${token,,}
    [[ -n $lowered ]] && desktops+=("$lowered")
  done
  ((${#desktops[@]})) || desktops=(hyprland)

  for raw_dir in "${config_dirs[@]}"; do
    [[ -n $raw_dir ]] || continue
    dir=$(tom_mimeapps_rooted "${raw_dir%/}")
    for name in "${desktops[@]}"; do
      file=$dir/$name-mimeapps.list
      [[ -z ${seen_file[$file]+x} ]] || continue
      seen_file[$file]=1
      files+=("$file")
    done
    file=$dir/mimeapps.list
    [[ -n ${seen_file[$file]+x} ]] || { seen_file[$file]=1; files+=("$file"); }
  done
  for raw_dir in "${data_dirs[@]}"; do
    [[ -n $raw_dir ]] || continue
    dir=$(tom_mimeapps_rooted "${raw_dir%/}")/applications
    for name in "${desktops[@]}"; do
      file=$dir/$name-mimeapps.list
      [[ -z ${seen_file[$file]+x} ]] || continue
      seen_file[$file]=1
      files+=("$file")
    done
    file=$dir/mimeapps.list
    [[ -n ${seen_file[$file]+x} ]] || { seen_file[$file]=1; files+=("$file"); }
  done

  for file in "${files[@]}"; do
    [[ -f $file ]] || continue
    while IFS=$'\t' read -r key value; do
      [[ -n $key && -n $value ]] || continue
      [[ -z ${seen_key[$key]+x} ]] || continue
      seen_key[$key]=1
      lines+=("$key"$'\t'"$value")
    done < <(awk '
      function trim(s) { gsub(/^[ \t\r]+|[ \t\r]+$/, "", s); return s }
      {
        line = $0
        sub(/\r$/, "", line)
        trimmed = trim(line)
        if (trimmed ~ /^\[/) {
          section = trimmed
          sub(/^\[/, "", section)
          sub(/\][ \t]*$/, "", section)
          next
        }
        if (section != "Default Applications" || trimmed == "" || substr(trimmed, 1, 1) == "#") next
        eq = index(line, "=")
        if (!eq) next
        key = trim(substr(line, 1, eq - 1))
        value = substr(line, eq + 1)
        sub(/;.*$/, "", value)
        sub(/[ \t]+#.*$/, "", value)
        value = trim(value)
        if (key != "" && value != "" && !(key in got)) {
          got[key] = 1
          print key "\t" value
        }
      }
    ' "$file")
  done

  if ((${#lines[@]} == 0)); then
    printf '{}\n'
    return 0
  fi
  printf '%s\n' "${lines[@]}" | jq -R -s '
    split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: .[1]}) | from_entries
  '
}
