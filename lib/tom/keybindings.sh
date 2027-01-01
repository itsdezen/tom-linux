#!/bin/bash
# Key bindings: actions and presets from config/hypr/keybindings.json, the
# user's changes from ~/.config/tom/keybindings/*.conf, and what is generated
# from the two: the Hyprland bindings and the cheat sheet.
# Needs theme-files.sh, config-edit.sh and keyboard.sh.

# shellcheck shell=bash

TOM_KEYBINDINGS_FILE=${TOM_KEYBINDINGS_FILE:-$TOM_ROOT/config/hypr/keybindings.json}
# shellcheck disable=SC2034 # used by bin/tom-keyboard-* and settings.sh
TOM_DEFAULT_PRESET=modern

tom_keybindings_dir() {
  printf '%s' "$TOM_CONFIG_DIR/tom/keybindings"
}

tom_keybindings_fragment_file() {
  printf '%s' "$TOM_CURRENT_DIR/keybindings/hyprland.lua"
}

tom_preset_valid() {
  jq -e --arg id "$1" 'any(.presets[]; .id == $id)' "$TOM_KEYBINDINGS_FILE" >/dev/null
}

tom_preset_error() {
  echo "tom: ${2:+$2: }shortcut-preset must be $(jq -r '[.presets[].id] | join(" or ")' "$TOM_KEYBINDINGS_FILE"), not '$1'" >&2
  return 1
}

# Print the configured preset, or nothing when none is chosen.
tom_preset_configured() {
  local value
  value=$(tom_keyboard_value shortcut-preset) || return 1
  if [[ -n $value ]] && ! tom_preset_valid "$value"; then
    tom_preset_error "$value" "$(tom_keyboard_config_file)"
    return 1
  fi
  printf '%s' "$value"
}

# Input: keybindings.json. $changes holds the lines of the user's files as
# {file, line, text}. Output: {preset, errors, warnings, actions}, where each
# action has its shortcuts and defaults as {text, hyprland}, the place of the
# user's line for it, and the keys it lost to another action.
# shellcheck disable=SC2016 # jq program
TOM_KEYBINDINGS_QUERY='
  # Names for keys that Hyprland calls something else. Digits and the key above
  # Tab go by position, because on some layouts they need Shift or are dead.
  def named: {
    "`": "code:49", ",": "comma", ".": "period", "/": "slash", ";": "semicolon", "\u0027": "apostrophe",
    "[": "bracketleft", "]": "bracketright", "\\": "backslash", "-": "minus", "=": "equal",
    "Plus": "plus", "Space": "space", "Tab": "Tab", "Enter": "Return", "Escape": "Escape",
    "Backspace": "BackSpace", "Delete": "Delete", "Insert": "Insert", "Home": "Home", "End": "End",
    "PageUp": "Page_Up", "PageDown": "Page_Down", "Left": "Left", "Right": "Right", "Up": "Up", "Down": "Down",
    "LeftMouse": "mouse:272", "RightMouse": "mouse:273", "MiddleMouse": "mouse:274"
  };
  # These work without a modifier.
  def alone: {
    "Print": "Print", "PowerButton": "XF86PowerOff",
    "VolumeUp": "XF86AudioRaiseVolume", "VolumeDown": "XF86AudioLowerVolume", "VolumeMute": "XF86AudioMute",
    "MicrophoneMute": "XF86AudioMicMute", "BrightnessUp": "XF86MonBrightnessUp", "BrightnessDown": "XF86MonBrightnessDown",
    "KeyboardLightUp": "XF86KbdBrightnessUp", "KeyboardLightDown": "XF86KbdBrightnessDown", "KeyboardLight": "XF86KbdLightOnOff",
    "TouchpadToggle": "XF86TouchpadToggle", "TouchpadOn": "XF86TouchpadOn", "TouchpadOff": "XF86TouchpadOff",
    "MediaPlay": "XF86AudioPlay", "MediaPause": "XF86AudioPause", "MediaNext": "XF86AudioNext", "MediaPrevious": "XF86AudioPrev"
  } + ([range(1; 13) | {key: "F\(.)", value: "F\(.)"}] | from_entries);
  def modifiers: {
    "super": "Super", "cmd": "Super", "command": "Super", "win": "Super",
    "ctrl": "Ctrl", "control": "Ctrl", "alt": "Alt", "option": "Alt", "shift": "Shift"
  };
  def keys: named + alone
    + ([range(0; 10) | {key: tostring, value: "code:\(if . == 0 then 19 else . + 9 end)"}] | from_entries)
    + ([range(65; 91) | [.] | implode | {key: ., value: .}] | from_entries);
  (keys | with_entries(.value = .key | .key |= ascii_downcase)) as $canonical
  | keys as $keys | alone as $alone | modifiers as $modifiers

  # A shortcut as {text, hyprland}, or {error}.
  | def shortcut:
      . as $given
      | (split("+") | map(ascii_downcase)) as $parts
      | ($parts[:-1] | map($modifiers[.])) as $mods
      | $canonical[$parts[-1] // ""] as $key
      | if any($mods[]; . == null) or $key == null then {error: "\"\($given)\" is not a shortcut, such as Super+Shift+F"}
        elif ($mods | unique | length) != ($mods | length) then {error: "\"\($given)\" repeats a key"}
        elif $alone[$key] == null and ($mods - ["Shift"]) == [] then {error: "\"\($given)\" needs Super, Ctrl or Alt, or it could not be typed any more"}
        else [["Super", "Ctrl", "Alt", "Shift"][] | select(. as $mod | $mods | index([$mod]))] as $mods
          | {text: ($mods + [$key] | join("+")), hyprland: (($mods | map(ascii_upcase)) + [$keys[$key]] | join(" + "))}
        end;

  [.actions[] | select((.mode // "any") == "any" or .mode == $mode) | . as $action | [.[$preset][]] as $defaults
    | if .range then range(1; .range + 1) as $n
        | ($n | tostring) as $n
        | .family = .id | .number = $n
        | .template = ($defaults | map({text: gsub("\\{n\\}"; "1–\($action.range)")}))
        | .group_title = (.title | gsub("\\{n\\}"; "1–\($action.range)"))
        | .id |= gsub("\\{n\\}"; $n) | .title |= gsub("\\{n\\}"; $n)
        | .shortcuts = ($defaults | map(gsub("\\{n\\}"; $n) | shortcut))
      else .shortcuts = ($defaults | map(shortcut)) end
    | .default = .shortcuts
    | . + {changed: false} | del(.modern, .classic, .range)] as $shipped

  # The user changes, one line at a time: a later line for an action wins.
  | (reduce $changes[] as $line ({actions: $shipped, errors: []};
      ($line.text | sub("(^|[ \t]+)#.*$"; "") | sub("^[ \t]+"; "") | sub("[ \t\r]+$"; "")) as $text
      | "\($line.file):\($line.line)" as $place
      | if $text == "" then .
        elif ($text | test("^[^ \t=]+[ \t]*=") | not) then .errors += ["\($place): expected: action = shortcut"]
        else ($text | capture("^(?<id>[^ \t=]+)[ \t]*=[ \t]*(?<value>.*)$")) as $change
          | (.actions | map(.id) | index([$change.id])) as $index
          | [$change.value | splits("[ \t]+") | select(. != "")] as $words
          | [if $words == ["none"] then empty else $words[] | shortcut end] as $shortcuts
          | [$shortcuts[] | .error // empty] as $problems
          | if $index == null then .errors += ["\($place): unknown action: \($change.id) (run: tom keyboard cheatsheet --actions)"]
            elif .actions[$index].builtin then .errors += ["\($place): \($change.id) belongs to the apps and cannot be changed"]
            elif .actions[$index].planned then .errors += ["\($place): \($change.id) does not exist yet"]
            elif $words == [] then .errors += ["\($place): give \($change.id) a shortcut, or none"]
            elif $problems != [] then .errors += ($problems | map("\($place): \(.)"))
            else .actions[$index] += {shortcuts: (reduce $shortcuts[] as $s ([]; if any(.[]; .text == $s.text) then . else . + [$s] end)), changed: true, place: $place} end
        end)) as $state

  # Who gets each shortcut. The user wins over the preset.
  | [$state.actions[] | select(.planned | not) | . as $action | .shortcuts[] | {text, id: $action.id, title: $action.title, changed: $action.changed, place: $action.place}] as $uses
  | [$uses | group_by(.text)[] | select(length > 1)] as $shared
  | [$shared[] | select([.[] | select(.changed)] | length != 1)
      | "\(.[0].text) is used for both \(.[0].id) and \(.[1].id)" + (([.[].place // empty] | unique | if . == [] then "" else " (\(join(", ")))" end))] as $collisions
  | [$shared[] | (.[] | select(.changed)) as $winner | .[] | select(.changed | not)
      | {text, id, to: $winner.title, warning: "\(.text) now does \"\($winner.title)\", not \"\(.title)\""}] as $lost
  | {
      preset: $preset,
      errors: ($state.errors + $collisions),
      warnings: (($lost | map(.warning))
        + [$state.actions[] | select(.changed) | .shortcuts[] | select(.text | test("^Ctrl\\+[A-Z]$"))
           | "\(.text) no longer reaches apps and terminals"]),
      groups: .groups,
      actions: [$state.actions[] | . as $action
        | .kept = [.shortcuts[] | select(.text as $text | any($lost[]; .id == $action.id and .text == $text) | not)]
        | .changed = (.changed or .kept != .shortcuts)
        | .lost = [$lost[] | select(.id == $action.id) | {text, to}]
        | .shortcuts = .kept | del(.kept)]
    }
'

# Copy the user's files once, so that reading, the revision and edits all come
# from the same bytes. The revision covers everything the shortcuts follow
# from. Sets TOM_KEYBINDINGS_PATHS, _COPIES and _REVISION.
tom_keybindings_load() {
  local dir file resolved preset mode
  dir=$(tom_keybindings_dir)
  TOM_KEYBINDINGS_PATHS=()
  TOM_KEYBINDINGS_COPIES=()
  for file in "$dir"/*.conf; do
    [[ -e $file || -L $file ]] || continue
    resolved=$(tom_resolve_file "$file") || return 1
    [[ -e $resolved ]] || {
      echo "tom: broken link: $file" >&2
      return 1
    }
    tom_work_file
    cat -- "$resolved" >"$REPLY" || return 1
    TOM_KEYBINDINGS_PATHS+=("$file")
    TOM_KEYBINDINGS_COPIES+=("$REPLY")
  done
  preset=$(tom_keyboard_value shortcut-preset) || return 1
  mode=$(tom_workspace_mode) || return 1
  TOM_KEYBINDINGS_MODE=$mode
  TOM_KEYBINDINGS_REVISION=$({
    printf '%s\n%s\n' "$preset" "$mode" ${TOM_KEYBINDINGS_PATHS[@]+"${TOM_KEYBINDINGS_PATHS[@]}"}
    ((${#TOM_KEYBINDINGS_COPIES[@]} == 0)) || tom_hash_files "${TOM_KEYBINDINGS_COPIES[@]}"
  } | tom_hash_files -)
}

# Evaluate the copies for preset $1 into a scratch file, named in REPLY.
tom_keybindings_evaluate() {
  local preset=$1 lines out i mode=${TOM_KEYBINDINGS_MODE:-}
  if [[ -z $mode ]]; then
    mode=$(tom_workspace_mode) || return 1
  fi
  tom_work_file && lines=$REPLY
  for i in ${TOM_KEYBINDINGS_PATHS[@]+"${!TOM_KEYBINDINGS_PATHS[@]}"}; do
    jq -Rn --arg file "${TOM_KEYBINDINGS_PATHS[i]##*/}" \
      '[inputs] | to_entries[] | {file: $file, line: (.key + 1), text: .value}' "${TOM_KEYBINDINGS_COPIES[i]}" || return 1
  done >"$lines"
  tom_work_file && out=$REPLY
  jq --arg preset "$preset" --arg mode "$mode" --slurpfile changes "$lines" "$TOM_KEYBINDINGS_QUERY" \
    "$TOM_KEYBINDINGS_FILE" >"$out" || {
    echo "tom: cannot read the key bindings: $TOM_KEYBINDINGS_FILE" >&2
    return 1
  }
  REPLY=$out
}

# Print the warnings of an evaluated file; print its problems and fail if there
# are any.
tom_keybindings_report() {
  local errors
  errors=$(jq -r '.errors[]' "$1")
  if [[ -n $errors ]]; then
    printf '%s\n' "$errors" | sed 's/^/tom: /' >&2
    return 1
  fi
  jq -r '.warnings[] | "tom: warning: " + .' "$1" >&2
}

# Resolve preset $1 with the user's changes into a scratch file, named in
# REPLY. Prints warnings; prints problems and fails if there are any.
tom_keybindings_resolve() {
  tom_keybindings_load && tom_keybindings_evaluate "$1" && tom_keybindings_report "$REPLY"
}

# Print the Hyprland bindings of a resolved file.
tom_keybindings_fragment() {
  cat <<'LUA'
-- Generated by Tom from config/hypr/keybindings.json and
-- ~/.config/tom/keybindings/*.conf. Do not edit; run: tom keyboard apply
LUA
  jq -r '
    .actions[] | select(.builtin or .planned | not) | . as $action
    | [if .repeat then "repeating = true" else empty end,
       if .locked then "locked = true" else empty end,
       if .mouse then "mouse = true" else empty end] as $options
    | .shortcuts[]
    | "tom.bind(\(.hyprland | tojson), \($action.id | tojson), \($action.title | tojson)"
      + (if $options == [] then "" else ", { " + ($options | join(", ")) + " }" end) + ")"
  ' "$1"
}

# Stage the generated bindings for preset $1.
tom_keybindings_stage() {
  tom_keybindings_resolve "$1" || return 1
  tom_keybindings_stage_fragment "$REPLY"
}

tom_keybindings_stage_fragment() {
  local resolved=$1
  tom_work_file
  tom_keybindings_fragment "$resolved" >"$REPLY" || return 1
  tom_stage "$(tom_keybindings_fragment_file)" "$REPLY"
}

# Whether the generated bindings match preset $1 (yes/no). Without generated
# bindings Hyprland loads the shipped ones, which are the unchanged default.
tom_keybindings_applied() {
  local wanted resolved
  tom_keybindings_resolve "$1" 2>/dev/null || {
    printf 'no'
    return 0
  }
  wanted=$REPLY
  resolved=$(tom_resolve_file "$(tom_keybindings_fragment_file)") || return 1
  [[ -e $resolved ]] || resolved=$TOM_ROOT/config/hypr/bindings.lua
  if tom_same_text <(tom_keybindings_fragment "$wanted") "$resolved"; then
    printf 'yes'
  else
    printf 'no'
  fi
}

# The cheat sheet of a resolved file as JSON. Numbered actions share one row
# as long as none of them was changed.
# shellcheck disable=SC2016 # jq program
TOM_CHEATSHEET='
  . as $all
  | {
      preset, warnings,
      groups: [.groups[] | . as $group | {id, title, rows: [
        $all.actions[] | select(.group == $group.id) | . as $action
        | if .family then
            (all($all.actions[] | select(.family == $action.family); .changed | not)) as $whole
            | if $whole then select(.number == "1") | {id: .family, title: .group_title, shortcuts: (.template | map(.text))}
              else {id, title, shortcuts: (.shortcuts | map(.text))} end
          else {id, title, shortcuts: (.shortcuts | map(.text))} end
        | select(.shortcuts != [])
        | . + (if $action.planned then {planned: $action.planned} else {} end)
      ]} | select(.rows != [])]
    }
'

tom_cheatsheet_json() {
  jq "$TOM_CHEATSHEET" "$1"
}

tom_cheatsheet_markdown() {
  # Two backticks around a shortcut that contains one.
  jq -r "$TOM_CHEATSHEET"'
    | def code: if contains("`") then "`` \(.) ``" else "`\(.)`" end;
    "| Action | Shortcut |", "|---|---|", (.groups[] | "| **\(.title)** | |",
      (.rows[] | "| \(.title)\(if .planned then " (not available yet)" else "" end) | \(.shortcuts | map(code) | join(", ")) |"))
  ' "$1"
}

tom_cheatsheet_text() {
  jq -r "$TOM_CHEATSHEET"'
    | .groups[] | .title,
      (.rows[] | ("  \(.title)\(if .planned then " (not available yet)" else "" end)"
        | . + " " * ([46 - length, 1] | max)) + (.shortcuts | join(", "))), ""
  ' "$1"
}

# Every action that can be given a shortcut, with its current ones.
tom_cheatsheet_actions() {
  jq -r '.actions[] | select(.builtin or .planned | not)
    | [.id, (.shortcuts | map(.text) | if . == [] then "none" else join(" ") end), .title] | @tsv' "$1" |
    awk -F '\t' '{ printf "%-28s %-26s %s\n", $1, $2, $3 }'
}

# --- changing shortcuts --------------------------------------------------------

# New lines go here; a line that exists is changed where it is.
TOM_KEYBINDINGS_OWN_FILE=settings.conf
# Exit status when a file changed after it was read, as for settings.
TOM_KEYBINDINGS_CONFLICT=3

# Everything an editor needs, also when a file has mistakes.
tom_keybindings_json() {
  local i path resolved
  for i in ${TOM_KEYBINDINGS_PATHS[@]+"${!TOM_KEYBINDINGS_PATHS[@]}"}; do
    path=${TOM_KEYBINDINGS_PATHS[i]}
    resolved=$(tom_resolve_file "$path") || return 1
    printf '%s\037%s\037' "$path" "$resolved"
  done | jq -Rs --slurpfile state "$1" --arg revision "$TOM_KEYBINDINGS_REVISION" \
    --arg own "$(tom_keybindings_dir)/$TOM_KEYBINDINGS_OWN_FILE" '
    split("\u001f") as $all
    | [range(0; ($all | length) - 1; 2)
        | {path: $all[.], exists: true, linked_to: (if $all[. + 1] == $all[.] then null else $all[. + 1] end)}] as $files
    | $state[0] | {
        preset, revision: $revision, errors, warnings, groups,
        files: ($files + if any($files[]; .path == $own) then [] else [{path: $own, exists: false, linked_to: null}] end),
        actions: [.actions[] | select(.planned | not) | {
          id, title, group, shortcuts: (.shortcuts | map(.text)), default: (.default | map(.text)),
          place: (.place // null), lost,
          fixed: (if .builtin then "Belongs to the apps" elif .mouse then "Change it in the file" else null end)}]
      }'
}

# Fail if a file or the preset is no longer what tom_keybindings_load read, or,
# with an argument, if that is not what the caller saw.
tom_keybindings_unchanged() {
  local loaded=$TOM_KEYBINDINGS_REVISION
  if [[ -z ${1:-} || $1 == "$loaded" ]]; then
    [[ $(tom_keybindings_load >/dev/null && printf '%s' "$TOM_KEYBINDINGS_REVISION") != "$loaded" ]] || return 0
  fi
  echo "tom: the shortcuts changed on disk; read them again before changing them" >&2
  return "$TOM_KEYBINDINGS_CONFLICT"
}

# Print the shortcuts $3 for action $2 in their usual spelling, or say what is
# wrong with them. Call it in a subshell: it replaces the copies.
tom_keybindings_check() {
  local problems
  tom_work_file
  echo "$2 = $3" >"$REPLY"
  TOM_KEYBINDINGS_PATHS=("")
  TOM_KEYBINDINGS_COPIES=("$REPLY")
  tom_keybindings_evaluate "$1" || return 1
  problems=$(jq -r '.errors[] | sub("^:1: "; "tom: ")' "$REPLY")
  if [[ -n $problems ]]; then
    printf '%s\n' "$problems" >&2
    return 1
  fi
  jq -r --arg id "$2" '.actions[] | select(.id == $id) | .shortcuts | map(.text)
    | if . == [] then "none" else join(" ") end' "$REPLY"
}

# Set REPLY to the index of the file whose line for action $1 counts, which is
# the last one that has any.
tom_keybindings_index() {
  local i
  REPLY=""
  for i in ${TOM_KEYBINDINGS_PATHS[@]+"${!TOM_KEYBINDINGS_PATHS[@]}"}; do
    if awk -v name="$1" '
      index($0, "=") { key = $0; sub(/=.*$/, "", key); gsub(/^[ \t]+|[ \t]+$/, "", key); if (key == name) found = 1 }
      END { exit !found }
    ' "${TOM_KEYBINDINGS_COPIES[i]}"; then
      REPLY=$i
    fi
  done
  [[ -n $REPLY ]]
}

# Write "<action> = <shortcuts>" into the copies.
tom_keybindings_put() {
  local i
  if ! tom_keybindings_index "$1"; then
    for i in ${TOM_KEYBINDINGS_PATHS[@]+"${!TOM_KEYBINDINGS_PATHS[@]}"}; do
      [[ ${TOM_KEYBINDINGS_PATHS[i]##*/} != "$TOM_KEYBINDINGS_OWN_FILE" ]] || REPLY=$i
    done
  fi
  if [[ -z $REPLY ]]; then
    tom_work_file
    echo "# Shortcuts changed in Settings or with tom keyboard bind. You may edit this file." >"$REPLY"
    TOM_KEYBINDINGS_COPIES+=("$REPLY")
    TOM_KEYBINDINGS_PATHS+=("$(tom_keybindings_dir)/$TOM_KEYBINDINGS_OWN_FILE")
    REPLY=$((${#TOM_KEYBINDINGS_PATHS[@]} - 1))
  fi
  tom_conf_set "${TOM_KEYBINDINGS_COPIES[REPLY]}" "$1" "$2"
}

# Remove every line for the given actions from the copies.
tom_keybindings_drop() {
  local i name
  for name in "$@"; do
    for i in ${TOM_KEYBINDINGS_PATHS[@]+"${!TOM_KEYBINDINGS_PATHS[@]}"}; do
      tom_conf_unset "${TOM_KEYBINDINGS_COPIES[i]}" "$name" || return 1
    done
  done
}

# Stage the edited copies and what follows from them, then write everything.
# tom_keybindings_commit <dry_run> <preset> [<suffix of backups>]
tom_keybindings_commit() {
  local dry_run=$1 preset=$2 backup=${3:-} i path loaded=$TOM_KEYBINDINGS_REVISION
  tom_keybindings_evaluate "$preset" && tom_keybindings_report "$REPLY" || return 1
  tom_keybindings_stage_fragment "$REPLY" || return 1
  for i in ${TOM_KEYBINDINGS_PATHS[@]+"${!TOM_KEYBINDINGS_PATHS[@]}"}; do
    path=${TOM_KEYBINDINGS_PATHS[i]}
    if [[ -n $backup ]]; then
      tom_work_file
      tom_user_file_copy "$path" "$REPLY" || return 1
      tom_same_text "$REPLY" "${TOM_KEYBINDINGS_COPIES[i]}" || tom_stage "$path$backup" "$REPLY"
    fi
    tom_stage "$path" "${TOM_KEYBINDINGS_COPIES[i]}"
  done
  tom_keybindings_unchanged "$loaded" || return
  tom_staged_commit "$dry_run"
}
