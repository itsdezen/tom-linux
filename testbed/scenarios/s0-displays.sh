#!/bin/bash
# S0 (displays) — which sizes a display is offered and gets, and tom display
# with a stand-in for hyprctl that runs the real configuration on a reload.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
unset XDG_CONFIG_HOME XDG_STATE_HOME TOM_TARGET_ROOT TOM_DRM_PATH
export HOME="$TMP/home" TOM_PATH="$PROJECT_ROOT" HYPRLAND_INSTANCE_SIGNATURE=one
mkdir -p "$HOME/.config" "$TMP/bin"
CONF="$HOME/.config/tom/displays.conf"

for file in lib/tom/displays.sh bin/tom-display-list bin/tom-display-set bin/tom-display-reset; do bash -n "$PROJECT_ROOT/$file"; done
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning -x "$PROJECT_ROOT"/bin/tom-display-* "$PROJECT_ROOT/lib/tom/displays.sh"
fi
LUA=$(command -v luajit || command -v lua || true)
if [[ -z $LUA ]]; then
  skip "displays" "no Lua interpreter"
  exit 0
fi
[[ -n $(command -v lua) ]] || ln -s "$LUA" "$TMP/bin/lua"

# --- resolution and size in mm -> the scale nobody has to choose ---------------
cat >"$TMP/table.lua" <<'EOL'
package.path = os.getenv("TOM_PATH") .. "/?.lua;" .. package.path
local sizes = require("config.hypr.display-sizes")
for line in io.lines() do
  local name, width, height, mm = line:match("^(%S+) (%d+)x(%d+) (%d+)$")
  width, height, mm = tonumber(width), tonumber(height), tonumber(mm)
  local display = { name = name, width = width, height = height, mm_width = mm, mm_height = math.floor(mm * height / width), modes = {} }
  local k = sizes.automatic(display)
  assert(sizes.fits(width, height, k), line)
  for _, each in ipairs(sizes.offered(display, { k })) do assert(sizes.fits(width, height, each), line .. " " .. each) end
  -- Any wish, even an odd one, ends at a scale that fits.
  for wish = 50, 400 do assert(sizes.fits(width, height, sizes.nearest(width, height, wish / 100)), line .. " " .. wish) end
  print(("%s %dx%d"):format(name, width * 120 / k, height * 120 / k))
end
EOL
# <name> <resolution> <width in mm> <the size it works like>
while read -r name mode mm expected; do
  assert_eq "$("$LUA" "$TMP/table.lua" <<<"$name $mode $mm")" "$name $expected" "$name $mode, $mm mm wide"
done <<'EOL'
Virtual-1 1280x800 0 1280x800
Virtual-1 3840x2160 0 3840x2160
Unknown-1 1024x768 0 1024x768
eDP-1 1366x768 309 1366x768
eDP-1 1920x1080 309 1920x1080
eDP-1 1920x1200 302 1920x1200
HDMI-A-1 1920x1080 527 1920x1080
DP-1 2560x1080 798 2560x1080
DP-1 2560x1440 597 2048x1152
DP-1 3440x1440 797 2752x1152
eDP-1 2560x1440 309 1600x900
eDP-1 2256x1504 285 1440x960
eDP-1 2560x1600 286 1600x1000
eDP-1 2880x1800 302 1440x900
eDP-1 3000x2000 285 1500x1000
DP-1 3840x2160 597 1920x1080
HDMI-A-1 3840x2160 1210 1920x1080
HDMI-A-1 3840x2160 0 1920x1080
eDP-1 3840x2400 344 1920x1200
DP-1 5120x2160 0 2560x1080
DP-1 5120x2880 597 2560x1440
DP-1 6016x3384 697 3008x1692
DP-1 7680x4320 697 2560x1440
DP-1 2160x3840 0 1080x1920
EOL

# --- Hyprland's configuration ---------------------------------------------------
cp -R "$PROJECT_ROOT/config/hypr/user" "$HOME/.config/hypr"
cat >"$TMP/rules.lua" <<'EOL'
for at, rule in ipairs(record.monitors) do
  if at > 1 then print(rule.output, rule.mode, rule.scale) end
end
EOL
# <Lua table of displays>: the rules made for them, one line each.
rules() {
  printf 'WORLD_MONITORS = { %s }\narg = { [0] = arg[0], arg[1], arg[2] }\ndofile("%s/config/hypr/tests/hl.lua")\n' "$1" "$PROJECT_ROOT" >"$TMP/world.lua"
  "$LUA" "$TMP/world.lua" "$HOME/.config/hypr/hyprland.lua" "$TMP/rules.lua" | tr '\t' ' '
}
FOUR_K='{ name = "DP-1", description = "Fine Displays 27", width = 3840, height = 2160, physical_width = 597, physical_height = 336,
  available_modes = { { width = 3840, height = 2160, refresh_rate = 60, preferred = true }, { width = 2560, height = 1440, refresh_rate = 60 } } }'
VIRTUAL='{ name = "Virtual-1", width = 1280, height = 800, physical_width = 0, physical_height = 0,
  available_modes = { { width = 1280, height = 800, refresh_rate = 60, preferred = true } } }'
assert_eq "$(rules "$FOUR_K, $VIRTUAL")" $'DP-1 preferred 2\nVirtual-1 preferred 1' "displays without a choice"

mkdir -p "$HOME/.config/tom"
printf '# mine\noutput.DP-1 = 2560x1440@60.00, 1.25 # desk\n' >"$CONF"
assert_eq "$(rules "$FOUR_K")" "DP-1 2560x1440@60.00 1.25" "a choice"
printf 'output.DP-1 = 1920x1200@60.00, 1.25\n' >"$CONF"
assert_eq "$(rules "$FOUR_K")" "DP-1 preferred 2" "a mode the display no longer has"
printf 'output.DP-1 = preferred, 1.7\n' >"$CONF"
assert_eq "$(rules "$FOUR_K")" "DP-1 preferred 1.6666666666667" "a scale by hand becomes the closest that fits"
printf 'nonsense\noutput.DP-1 = , \noutput.DP-1 = preferred, x\n' >"$CONF"
assert_eq "$(rules "$FOUR_K")" "DP-1 preferred 2" "lines that mean nothing"
rm "$CONF"
# What an older version wrote: one scale for every display.
"$PROJECT_ROOT/bin/tom" settings set displays.scale 1.5 >/dev/null
assert_eq "$(rules "$FOUR_K, $VIRTUAL")" $'DP-1 preferred 1.5\nVirtual-1 preferred 1.6' "one scale for all becomes one that fits each"
assert_not_contains "$(cat "$HOME/.local/state/tom/current/settings/hyprland.lua")" "hl.monitor" "no rule without a look at the display"
"$PROJECT_ROOT/bin/tom" settings reset displays.scale >/dev/null

# The user's own rules win.
for rule in 'output = "DP-1", mode = "preferred", position = "0x0", scale = 1' 'output = "desc:Fine Displays", mode = "preferred", position = "0x0", scale = 1' \
  'output = "", mode = "preferred", position = "auto", scale = 1'; do
  printf 'hl.monitor({ %s })\n' "$rule" >"$HOME/.config/hypr/monitors.lua"
  assert_eq "$(rules "$FOUR_K" | tail -n 1 | grep -o 'preferred.*')" "preferred 1" "a rule of one's own: $rule"
done
cp "$PROJECT_ROOT/config/hypr/user/monitors.lua" "$HOME/.config/hypr/monitors.lua"

# At the start the displays come from the kernel, and later ones from an event.
mkdir -p "$TMP/drm/card1-eDP-1" "$TMP/drm/card1-DP-2" "$TMP/drm/card0" "$TMP/drm/renderD128"
echo connected >"$TMP/drm/card1-eDP-1/status"
printf '2880x1800\n1920x1200\n' >"$TMP/drm/card1-eDP-1/modes"
{ head -c 21 /dev/zero; printf '\036\023'; head -c 105 /dev/zero; } >"$TMP/drm/card1-eDP-1/edid"
echo disconnected >"$TMP/drm/card1-DP-2/status"
: >"$TMP/drm/card1-DP-2/modes"
assert_eq "$(TOM_DRM_PATH="$TMP/drm" rules "")" "eDP-1 preferred 2" "the displays before Hyprland has them"
printf 'world.monitors = { %s }\nrecord.events["monitor.added"]()\nrecord.events["monitor.added"]()\n' "$FOUR_K" |
  cat - "$TMP/rules.lua" >"$TMP/added.lua" && mv "$TMP/added.lua" "$TMP/rules-added.lua"
assert_eq "$(TOM_DRM_PATH="$TMP/none" "$LUA" "$PROJECT_ROOT/config/hypr/tests/hl.lua" "$HOME/.config/hypr/hyprland.lua" "$TMP/rules-added.lua" | tr '\t' ' ')" \
  "DP-1 preferred 2" "a display that is plugged in gets one rule"

# --- tom display -----------------------------------------------------------------
cat >"$TMP/state.json" <<'EOL'
[{"name": "DP-1", "make": "Fine", "model": "Displays 27", "width": 2560, "height": 1440, "physicalWidth": 597, "physicalHeight": 336,
  "refreshRate": 144.0, "scale": 1.25, "disabled": false,
  "availableModes": ["2560x1440@144.00Hz", "2560x1440@59.95Hz", "1920x1080@60.00Hz", "1920x1080@50.00Hz", "640x480@60.00Hz"]}]
EOL
cat >"$TMP/bin/hyprctl" <<EOL
#!/bin/bash
case "\$1" in
  monitors) cat "$TMP/state.json" ;;
  reload)
    echo reload >>"$TMP/reloads"
    [[ ! -e "$TMP/stuck" ]] || exit 0
    jq -r '"WORLD_MONITORS = { " + (map("{ name = \(.name | tojson), width = \(.width), height = \(.height), physical_width = \(.physicalWidth), physical_height = \(.physicalHeight), available_modes = { "
      + (.availableModes | to_entries | map((.value | capture("(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9.]+)")) as \$m | "{ width = \(\$m.w), height = \(\$m.h), refresh_rate = \(\$m.r), preferred = \(.key == 0) }") | join(", "))
      + " } }") | join(", ")) + " }"' "$TMP/state.json" >"$TMP/world.lua"
    echo 'dofile("$PROJECT_ROOT/config/hypr/tests/hl.lua")' >>"$TMP/world.lua"
    while read -r name mode scale; do
      [[ \$mode != preferred ]] || mode=\$(jq -r --arg name "\$name" '.[] | select(.name == \$name) | .availableModes[0] | rtrimstr("Hz")' "$TMP/state.json")
      jq --arg name "\$name" --arg mode "\$mode" --argjson scale "\$scale" 'map(if .name == \$name then
        .width = (\$mode | split("x")[0] | tonumber) | .height = (\$mode | split("x")[1] | split("@")[0] | tonumber) | .scale = \$scale
        | .refreshRate = (\$mode | split("@")[1] | tonumber) else . end)' "$TMP/state.json" >"$TMP/state.new" && mv "$TMP/state.new" "$TMP/state.json"
    done < <("$LUA" "$TMP/world.lua" "\$HOME/.config/hypr/hyprland.lua" "$TMP/rules.lua")
    ;;
esac
EOL
chmod +x "$TMP/bin/hyprctl"
export PATH="$TMP/bin:$PATH"
display() { "$PROJECT_ROOT/bin/tom" display "$@"; }
now() { jq -r '.[0] | "\(.width)x\(.height)@\(.refreshRate | floor) \(.scale)"' "$TMP/state.json"; }

list=$(display list --json)
assert_eq "$(jq -r '.[0] | [.title, .mode, .scale, .automatic, .chosen, .own_rule] | map(tostring) | join("|")' <<<"$list")" \
  "Fine Displays 27|preferred|1.25|1.25|false|false" "the display and what it has"
assert_eq "$(jq -r '.[0].sizes[] | "\(.width)x\(.height) \(.mode) \(.scale)\(if .automatic then " automatic" else "" end)"' <<<"$list")" \
  "2560x1440 preferred 1
2048x1152 preferred 1.25 automatic
1920x1080 preferred 1.333333
1600x900 preferred 1.6
1280x720 preferred 2
1920x1080 1920x1080@60.00 1" "the sizes to choose from"
assert_eq "$(jq -r '[.[0].rates[].rate] | join(" ")' <<<"$list")" "144.00 59.95" "the refresh rates of the resolution"
assert_contains "$(display list)" "* 2048 x 1152  (automatic)" "the list to read marks what is used"

display set DP-1 preferred 1 >/dev/null
assert_eq "$(now)" "2560x1440@144 1" "a size"
assert_eq "$(cat "$CONF")" "output.DP-1 = preferred, 1" "is a line in displays.conf"
display set DP-1 1920x1080@60.00 1 >/dev/null
assert_eq "$(now)" "1920x1080@60 1" "another resolution"
display set DP-1 1920x1080@50.00 1 >/dev/null
assert_eq "$(now)" "1920x1080@50 1" "and rate"
printf 'output.HDMI-A-1 = preferred, 2 # the projector\n' >>"$CONF"
"$PROJECT_ROOT/bin/tom" settings set displays.scale 1.5 >/dev/null
display set DP-1 2560x1440@59.95 1.6 >/dev/null
assert_eq "$(now) $(sed -n 2,3p "$CONF" | tr '\n' '|')" "2560x1440@59 1.6 output.HDMI-A-1 = preferred, 2 # the projector|scale = 1.5|" "other lines stay"
before=$(cat "$CONF")
for wrong in "DP-1 preferred 1.5" "DP-1 2560x1440@75.00 1" "DP-1 800x600@60.00 1" "DP-9 preferred 1" "DP-1 preferred nan" "../x preferred 1" "DP-1 bad 1"; do
  # shellcheck disable=SC2086 # three words
  if display set $wrong >/dev/null 2>&1; then fail "must be refused: $wrong"; fi
done
assert_eq "$(cat "$CONF")" "$before" "a refused choice changes nothing"
touch "$TMP/stuck"
if out=$(display set DP-1 preferred 1 2>&1); then fail "a display that does not follow must be noticed"; fi
assert_contains "$out" "did not take that size" "and is said"
assert_eq "$(cat "$CONF")" "$before" "and the choice from before is back"
rm "$TMP/stuck"
display reset DP-1 >/dev/null
assert_eq "$(now)" "2560x1440@144 1.6" "without a choice the scale for all counts"
"$PROJECT_ROOT/bin/tom" settings reset displays.scale >/dev/null
assert_eq "$(now)" "2560x1440@144 1.25" "and without that the automatic one"

# --- the page in Settings ----------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  [[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
  rm "$CONF"
  mkdir -p "$TMP/run/home/.config" "$TMP/data/applications"
  cp -R "$PROJECT_ROOT/config/hypr/user" "$TMP/run/home/.config/hypr"
  HOME="$TMP/run/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_RUNTIME_DIR="$TMP" TOM_TEST_DISPLAYS="$TMP/state.json" \
    PYTHONDONTWRITEBYTECODE=1 "$PYTHON" shell/tests/displays.py "$PROJECT_ROOT" "$TMP/run" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
    fail "the page of the displays"
else
  skip "the page of the displays" "needs a Python with PySide6, see TOM_QML_PYTHON"
fi

printf 'hl.monitor({ output = "DP-1", mode = "preferred", position = "auto", scale = 1 })\n' >"$HOME/.config/hypr/monitors.lua"
if out=$(display set DP-1 preferred 1 2>&1); then fail "a choice that a rule would hide must be refused"; fi
assert_contains "$out" "rules of its own" "with the reason"

pass "s0-displays"
