#!/bin/bash
# Displays: what they can show, and the choice of a mode and size per display.
# Choices are lines of ~/.config/tom/displays.conf; config/hypr/displays.lua
# gives them to Hyprland, and display-sizes.lua there knows which sizes fit.

# shellcheck shell=bash

TOM_DISPLAYS_LIB=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=common.sh
source "$TOM_DISPLAYS_LIB/common.sh"
# shellcheck source=theme-files.sh
source "$TOM_DISPLAYS_LIB/theme-files.sh"
# shellcheck source=config-edit.sh
source "$TOM_DISPLAYS_LIB/config-edit.sh"

tom_displays_init() {
  tom_user_paths_init
  tom_work_dir_init
  TOM_DISPLAYS_CONF=$TOM_CONFIG_DIR/tom/displays.conf
}

# Hyprland's own list, as JSON.
tom_displays_running() {
  local list
  if ! command -v hyprctl >/dev/null || ! list=$(hyprctl monitors -j 2>/dev/null) || ! jq -e 'type == "array"' <<<"$list" >/dev/null 2>&1; then
    echo "tom: displays can be listed and changed only in a running session" >&2
    return 1
  fi
  printf '%s\n' "$list"
}

# The displays with the sizes and rates to choose from, as JSON.
tom_displays_list() {
  local running conf="" lua own=false file
  running=$(tom_displays_running) || return 1
  lua=$(command -v lua || command -v luajit) || {
    echo "tom: the program lua is missing" >&2
    return 1
  }
  file=$(tom_resolve_file "$TOM_DISPLAYS_CONF") || return 1
  [[ ! -r $file ]] || conf=$(<"$file")
  if grep -Eqs '^[^-]*hl\.monitor' "$TOM_CONFIG_DIR/hypr/monitors.lua"; then own=true; fi
  # The first mode is the one the display prefers.
  running=$(jq -c --arg conf "$conf" --argjson own "$own" '
    ($conf | split("\n") | map(capture("^\\s*(?<name>[^=#\\s]+)\\s*=\\s*(?<value>[^#]*?)\\s*(#.*)?$"))) as $lines
    | def value($name): [$lines[] | select(.name == $name) | .value] | last;
    [.[] | select(.disabled != true) | . as $display
      | ([.availableModes[]? | capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9.]+)")] | .[0]) as $first
      | (value("output." + .name) // "" | capture("^(?<mode>[A-Za-z0-9@.]+)\\s*,\\s*(?<scale>[0-9.]+)$") // null) as $choice
      | {name, title: ([.make, .model | select(. != null and . != "")] | join(" ") | if . == "" then $display.name else . end),
         builtin: (.name | test("^(eDP|LVDS|DSI)-")), current: {width, height, rate: .refreshRate, scale}, chosen: ($choice != null), own_rule: $own,
         modes: [.availableModes[]? | rtrimstr("Hz")],
         line: [.name, ($first.w // .width), ($first.h // .height), .physicalWidth // 0, .physicalHeight // 0,
           ([.availableModes[]? | rtrimstr("Hz")] | join(" ")), $choice.mode // "", $choice.scale // "",
           (value("scale") // "" | if test("^[0-9.]+$") then . else "" end)]}]' <<<"$running") || return 1
  jq -r '.[].line | @tsv' <<<"$running" | "$lua" "$TOM_ROOT/config/hypr/display-sizes.lua" |
    jq -s --argjson displays "$running" '. as $sizes | [$displays | to_entries[] | (.value | del(.line)) + $sizes[.key]]'
}

# Whether Hyprland shows display $1 with this scale and, unless they are 0, this
# width and height.
tom_displays_shown() {
  local running
  running=$(tom_displays_running 2>/dev/null) || return 1
  jq -e --arg name "$1" --argjson width "$2" --argjson height "$3" --argjson scale "$4" '
    any(.[]; .name == $name and ($width == 0 or (.width == $width and .height == $height)) and (.scale - $scale | fabs) < 0.01)' <<<"$running" >/dev/null
}

# Write the choice for display $1, or take it back if $2 is empty, and wait
# until the display has it. If it does not, the old file comes back.
# tom_displays_choose <name> <mode or ""> [<scale>]
tom_displays_choose() {
  local name=$1 mode=$2 scale=${3:-} list wanted old file
  [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "tom: not the name of a display: $name" >&2; return 2; }
  list=$(tom_displays_list) || return 1
  if ! jq -e --arg name "$name" 'any(.[]; .name == $name)' <<<"$list" >/dev/null; then
    echo "tom: there is no display $name (run: tom display list)" >&2
    return 2
  fi
  if jq -e --arg name "$name" 'any(.[]; .name == $name and .own_rule)' <<<"$list" >/dev/null; then
    echo "tom: ~/.config/hypr/monitors.lua has rules of its own, which win over a choice here" >&2
    return 1
  fi
  file=$(tom_resolve_file "$TOM_DISPLAYS_CONF") || return 1
  tom_work_file && old=$REPLY
  tom_user_file_copy "$TOM_DISPLAYS_CONF" "$old" || return 1
  tom_work_file && wanted=$REPLY
  cat -- "$old" >"$wanted"
  if [[ -z $mode ]]; then
    tom_conf_unset "$wanted" "output.$name" || return 1
  else
    # Only what is offered: a size by its scale at a resolution, any rate of it.
    if ! jq -e --arg name "$name" --arg mode "$mode" --arg scale "$scale" '
      .[] | select(.name == $name) | . as $display
      | ($mode | split("@")[0]) as $size
      | ($mode == "preferred" or (.modes | index([$mode])))
        and any(.sizes[]; .scale == $scale and if .native then $mode == "preferred" or $size == ($display.modes[0] | split("@")[0])
          else (.mode | split("@")[0]) == $size end)' <<<"$list" >/dev/null 2>&1; then
      echo "tom: $name has no size $mode at scale $scale (run: tom display list $name)" >&2
      return 2
    fi
    tom_conf_set "$wanted" "output.$name" "$mode, $scale" || return 1
  fi
  tom_same_text "$old" "$wanted" && return 0
  tom_write_atomic "$file" "$wanted" || return 1
  tom_hyprland_reload
  # What the display has to show now, by the same rules as Hyprland's configuration.
  read -r mode scale < <(tom_displays_list | jq -r --arg name "$name" '.[] | select(.name == $name)
    | "\(if .mode == "preferred" then "0x0" else .mode end) \(.scale)"')
  mode=${mode%@*}
  for _ in {1..30}; do
    if tom_displays_shown "$name" "${mode%x*}" "${mode#*x}" "$scale"; then return 0; fi
    sleep 0.1
  done
  tom_write_atomic "$file" "$old" || return 1
  tom_hyprland_reload
  echo "tom: $name did not take that size, so it has the one from before" >&2
  return 1
}
