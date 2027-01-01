#!/bin/bash
# Print the id of every desktop entry that can really be started here, one per
# line. Quickshell parses the entries itself but does not check TryExec,
# OnlyShowIn/NotShowIn, or whether the program exists; without that check an
# entry left behind by a removed program would be a ghost app.

set -uo pipefail

desktops=${XDG_CURRENT_DESKTOP:-Hyprland}
IFS=: read -ra dirs <<<"${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"

# <id> TAB <path>; the first directory that has an id wins, as the
# specification requires, even if its copy hides the entry.
list_entries() {
  local dir path id paths
  for dir in "${dirs[@]}"; do
    [[ -n $dir && -d $dir/applications ]] || continue
    # Not `< <(find …)`: find ending while printf writes to the pipe can interrupt
    # the write, and an app would be missing now and then.
    paths=$(find -L "$dir/applications" -type f -name '*.desktop' 2>/dev/null | LC_ALL=C sort)
    while IFS= read -r path; do
      [[ -n $path ]] || continue
      id=${path#"$dir/applications/"}
      id=${id%.desktop}
      printf '%s\t%s\n' "${id//\//-}" "$path"
    done <<<"$paths"
  done | awk -F'\t' '!seen[$1]++'
}

# <id> TAB <TryExec> TAB <program>, "-" for an empty field; hidden and
# foreign-desktop entries are dropped.
parse_entries() {
  awk -F'\t' -v desktops="$desktops" '
    function shown_here(list,  parts, count, i) {
      count = split(list, parts, ";")
      for (i = 1; i <= count; i++) if (parts[i] != "" && index(":" desktops ":", ":" parts[i] ":")) return 1
      return 0
    }
    # The first word of an Exec line, skipping "env NAME=value".
    function program(exec,  word, wrapped) {
      while (exec != "") {
        sub(/^[ \t]+/, "", exec)
        if (substr(exec, 1, 1) == "\"") {
          exec = substr(exec, 2)
          word = substr(exec, 1, index(exec "\"", "\"") - 1)
          exec = substr(exec, length(word) + 2)
        } else {
          word = exec
          sub(/[ \t].*$/, "", word)
          exec = substr(exec, length(word) + 1)
        }
        if (word ~ /^(.*\/)?env$/) { wrapped = 1; continue }
        if (wrapped && (word ~ /^-/ || word ~ /^[A-Za-z_][A-Za-z0-9_]*=/)) continue
        return word
      }
      return ""
    }
    {
      # Foot helper entries (server/client) are not standalone terminals;
      # keeping them in the app list can pin "Foot Server" instead of Foot.
      if ($1 == "foot-server" || $1 == "footclient") next
      inside = 0
      split("", value)
      while ((getline line < $2) > 0) {
        sub(/\r$/, "", line)
        if (line ~ /^\[/) { inside = (line == "[Desktop Entry]"); continue }
        eq = index(line, "=")
        if (!inside || !eq || line ~ /^#/) continue
        key = substr(line, 1, eq - 1)
        sub(/[ \t]+$/, "", key)
        text = substr(line, eq + 1)
        sub(/^[ \t]+/, "", text)
        if (!(key in value)) value[key] = text
      }
      close($2)
      if (value["Type"] != "Application" || value["NoDisplay"] == "true" || value["Hidden"] == "true") next
      if (value["OnlyShowIn"] != "" && !shown_here(value["OnlyShowIn"])) next
      if (shown_here(value["NotShowIn"])) next
      exec = program(value["Exec"])
      print $1 "\t" (value["TryExec"] == "" ? "-" : value["TryExec"]) "\t" (exec == "" ? "-" : exec)
    }
  '
}

list_entries | parse_entries | while IFS=$'\t' read -r id try_exec program; do
  [[ $program != - ]] && type -P -- "$program" >/dev/null || continue
  [[ $try_exec == - ]] || type -P -- "$try_exec" >/dev/null || continue
  printf '%s\n' "$id"
done
