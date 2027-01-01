#!/bin/bash
# Follow the Trash and Downloads for the Dock: one tab-separated line whenever
# their state changes, with the newest files in Downloads (up to 8):
#   T <empty 0|full 1> <trash-files-dir> <downloads-dir> <name>...
# `--once` prints the current state and exits, for tests. The locations follow
# XDG_DATA_HOME and XDG_CONFIG_HOME/user-dirs.dirs.

set -u

home=${HOME:-}
data_home=${XDG_DATA_HOME:-}
[[ $data_home == /* ]] || data_home=$home/.local/share
config_home=${XDG_CONFIG_HOME:-}
[[ $config_home == /* ]] || config_home=$home/.config
trash=$data_home/Trash/files

downloads_dir() {
  local file=$config_home/user-dirs.dirs line value downloads=
  if [[ -r $file ]]; then
    while IFS= read -r line || [[ -n $line ]]; do
      line=${line%$'\r'}
      [[ $line =~ ^[[:space:]]*(export[[:space:]]+)?XDG_DOWNLOAD_DIR[[:space:]]*=[[:space:]]*(.*)$ ]] || continue
      value=${BASH_REMATCH[2]}
      value=${value%"${value##*[![:space:]]}"}
      if [[ $value =~ ^\"(.*)\"$ ]]; then value=${BASH_REMATCH[1]}; fi
      if [[ $value =~ ^\'(.*)\'$ ]]; then value=${BASH_REMATCH[1]}; fi
      value=${value//\$\{HOME\}/$home}
      value=${value//\$HOME/$home}
      [[ $value == /* ]] && downloads=$value
    done <"$file"
  fi
  printf '%s\n' "${downloads:-$home/Downloads}"
}

once=0
[[ ${1:-} == --once ]] && once=1
previous=
while :; do
  downloads=$(downloads_dir)
  full=0
  if [[ -d $trash ]]; then
    shopt -s nullglob dotglob
    entries=("$trash"/*)
    ((${#entries[@]} > 0)) && full=1
    shopt -u nullglob dotglob
  fi
  printf -v line 'T\t%s\t%s\t%s' "$full" "$trash" "$downloads"
  if [[ -d $downloads ]]; then
    count=0
    while IFS= read -r name; do
      [[ -n $name ]] || continue
      line+=$'\t'"$name"
      count=$((count + 1))
      ((count >= 8)) && break
    done < <(ls -1t "$downloads" 2>/dev/null)
  fi
  if [[ $line != "$previous" ]]; then
    previous=$line
    printf '%s\n' "$line"
  fi
  ((once)) && break
  sleep 1
done
