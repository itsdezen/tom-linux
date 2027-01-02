#!/bin/bash
# S0 (Hyprland configuration) — loads config/hypr with a strict stub of
# Hyprland's Lua API, with and without generated state and user files, and
# presses the shortcuts. Where Hyprland itself is installed, it checks the
# configuration too.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

unset TOM_VCONSOLE_CONF TOM_INPUT_DEVICES XDG_CONFIG_HOME XDG_STATE_HOME TOM_TARGET_ROOT HYPRLAND_INSTANCE_SIGNATURE
export HOME="$TMP/home" TOM_PATH="$PROJECT_ROOT"
HYPR="$HOME/.config/hypr"
CURRENT="$HOME/.local/state/tom/current"
mkdir -p "$HOME/.config" "$TMP/bin"

# super.lua has to name the keyboards it leaves alone, and lid.lua the lids.
# --- files -------------------------------------------------------------------
if grep -rnwiE 'apple|macos|spotlight|launchpad|mission control' "$PROJECT_ROOT/config/hypr" --exclude='LICENSE*' --exclude=super.lua --exclude=lid.lua; then
  fail "third-party product names"
fi
for file in hyprland monitors input looknfeel bindings autostart; do
  assert_file "$PROJECT_ROOT/config/hypr/$file.lua"
  assert_file "$PROJECT_ROOT/config/hypr/user/$file.lua"
done

bash -n "$PROJECT_ROOT/config/hypr/screenshot.sh"
for script in capture lid touchpad; do bash -n "$PROJECT_ROOT/config/hypr/$script.sh"; done
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning "$PROJECT_ROOT/config/hypr/"*.sh
fi

LUA=$(command -v luajit || command -v lua || true)
if [[ -z $LUA ]]; then
  skip "configuration against the stub" "no Lua interpreter"
  exit 0
fi

# What a new user gets from /etc/skel.
cp -R "$PROJECT_ROOT/config/hypr/user" "$HYPR"
# PATH holds only the programs a check wants to be there.
hypr() { # <script>: run it after the configuration
  printf '%s\n' "$1" >"$TMP/script.lua"
  PATH="$TMP/bin" "$LUA" "$PROJECT_ROOT/config/hypr/tests/hl.lua" "$HYPR/hyprland.lua" "$TMP/script.lua" 2>&1
}
program() { printf '#!/bin/sh\n' >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }
tom() { "$PROJECT_ROOT/bin/tom" "$@" >/dev/null; }

# --- a new user, before anything is generated --------------------------------
assert_eq "$(hypr 'print(record.config["input.kb_layout"], record.config["general.layout"], record.env.TOM_PATH == os.getenv("TOM_PATH"))
print(record.binds["SUPER + C"].options.description, record.binds["SUPER + Left"].options.description)')" \
  $'us\tdwindle\ttrue\nCopy\tStart of the line' "defaults without generated files"
assert_eq "$(hypr 'record.events["hyprland.start"]() print(table.concat(record.commands, "\n"))' | sed "s|$PROJECT_ROOT|TOM|g" | tail -n 4)" \
  "$(printf '%s\n' "'TOM/bin/tom' settings apply; [ \"\$(hyprctl dispatch 'hl.dsp.exec_cmd(\"bash '\\''TOM/config/hypr/shell.sh'\\''\")')\" = ok ] || bash 'TOM/config/hypr/shell.sh'" \
    "bash 'TOM/config/hypr/input-method.sh'" "bash 'TOM/config/hypr/software-rendering.sh'" "'TOM/bin/tom-audio-tuning' login")" "the first session generates the rest, then starts the shell"

# Welcome and Help float whatever language their titles are in.
guides=$(hypr 'for _, rule in ipairs(record.rules) do if rule.name == "tom-guides" then print(rule.match.title) end end')
for catalog in "$PROJECT_ROOT"/shell/i18n/*.json; do
  [[ $(basename "$catalog") != manifest.json ]] || continue
  for key in shell.welcome.title shell.help.title; do
    title=$(jq -r --arg key "$key" '.strings[$key]' "$catalog")
    [[ $title =~ ^${guides}$ ]] || fail "$(basename "$catalog"): '$title' is not in the rule for the guides"
  done
done
pass "Welcome and Help float in every language"

# The input method variables are set when Fcitx5 is installed.
if command -v fcitx5 >/dev/null 2>&1; then
  assert_eq "$(hypr 'for _, name in ipairs({ "GTK_IM_MODULE", "QT_IM_MODULE", "SDL_IM_MODULE", "XMODIFIERS" }) do print(record.env[name] or "-") end' | tr '\n' ' ')" \
    "fcitx fcitx fcitx @im=fcitx " "input method environment"
fi

# Settings shows the registry's defaults, so the configuration must use them.
assert_eq "$(hypr 'for key, value in pairs(record.config) do print(key .. "=" .. tostring(value)) end' | grep '^input' | LC_ALL=C sort)" \
  "$( (jq -r '.settings[] | select(.hyprland[0] == "input" and .default != null) | "\(.hyprland | join("."))=\(.default)"' \
    "$PROJECT_ROOT/shell/settings/registry.json"
  printf '%s\n' input.float_switch_override_focus=0 input.kb_layout=us input.kb_options=altwin:swap_lalt_lwin input.kb_variant= \
    input.touchpad.clickfinger_behavior=true input.touchpad.tap_and_drag=true input.touchpad.drag_lock=1) | LC_ALL=C sort)" "input defaults"

# --- keyboard layouts --------------------------------------------------------
export TOM_VCONSOLE_CONF="$TMP/vconsole.conf"
layouts() { hypr 'local c = record.config print(c["input.kb_layout"], c["input.kb_variant"], (c["input.kb_options"]:gsub(",?altwin:swap_lalt_lwin", "")))'; }
# <XKBLAYOUT> <XKBVARIANT> <expected layouts, variants and options>
while read -r layout variant expected; do
  printf 'KEYMAP=us\nXKBLAYOUT=%s\nXKBVARIANT=%s\n' "$layout" "${variant/#-/}" >"$TOM_VCONSOLE_CONF"
  assert_eq "$(layouts | tr '\t' '|')" "$expected" "the installed layout $layout $variant"
done <<'EOL'
de nodeadkeys de|nodeadkeys|
cz,us qwerty, cz,us|qwerty,|
ru - us,ru||
ru,us - us,ru||
bg,us ,phonetic us,bg|phonetic,|
bg phonetic us,bg|,phonetic|
us,ru - us,ru||
us,us rus, us,us|,rus|
rs latin rs|latin|
rs - us,rs||
ru,ua,by,kz - us,ru,ua,by||
EOL
printf 'XKBLAYOUT=de\n' >"$TOM_VCONSOLE_CONF"
tom settings set keyboard.layout gr
assert_eq "$(layouts)" $'us,gr\t\t' "a layout from Settings"
cat >"$HYPR/input.lua" <<'EOL'
hl.config({ input = { kb_layout = "gr", kb_options = "" } })
EOL
assert_eq "$(layouts)" $'gr\t\t' "the user's own file decides"
cp "$PROJECT_ROOT/config/hypr/user/input.lua" "$HYPR"
assert_eq "$(hypr 'print(press("CTRL + space"), record.binds["CTRL + space"].options.locked)' | sed "s|$PROJECT_ROOT|TOM|g")" \
  $'exec bash \'TOM/config/hypr/input-source.sh\'\ttrue' "the next layout, also on the lock screen"
tom settings reset keyboard.layout
assert_eq "$(hypr 'print((press("CTRL + space")))')" "send_key_state(key=space mods=CTRL state=down)
send_key_state(key=space mods=CTRL state=up)" "with one layout the app gets the key"
program fcitx5-remote
assert_contains "$(hypr 'print(press("CTRL + space"))')" "input-source.sh" "an input method switches without a second layout"
rm "$TMP/bin/fcitx5-remote"
# The script is a thin wrapper around the shell input-sources helper.
profile="$HOME/.config/fcitx5/profile"
mkdir -p "$HOME/.config/fcitx5"
write_profile() { # <items...>
  {
    printf '[Groups/0]\nName=Default\nDefault Layout=us\nDefaultIM=keyboard-us\n\n'
    local index=0
    for item in "$@"; do
      printf '[Groups/0/Items/%s]\nName=%s\nLayout=\n\n' "$index" "$item"
      index=$((index + 1))
    done
    printf '[GroupOrder]\n0=Default\n'
  } >"$profile"
}
cat >"$TMP/bin/fcitx5-remote" <<'EOL'
#!/bin/bash
root=${TOM_INPUT_TEST:?}
if [[ ${1:-} == --check ]]; then [[ $(cat "$root/fcitx_running") == 1 ]]; exit $?; fi
if [[ ${1:-} == -n ]]; then cat "$root/fcitx_current"; exit 0; fi
if [[ ${1:-} == -s ]]; then
  if [[ $(cat "$root/fcitx_noop") == 1 ]]; then exit 0; fi
  printf '%s' "$2" >"$root/fcitx_current"
  exit 0
fi
echo 0
EOL
printf '#!/bin/bash\necho "$*" >>"%s"\n' "$TMP/layouts" >"$TMP/bin/hyprctl"
chmod +x "$TMP/bin/fcitx5-remote" "$TMP/bin/hyprctl"
run_input_source() {
  rm -f "$TMP/layouts"
  TOM_INPUT_TEST="$TMP" TOM_INPUT_LIVE=1 PATH="$TMP/bin:$PATH" bash "$PROJECT_ROOT/config/hypr/input-source.sh"
}
write_profile keyboard-us unikey
echo 1 >"$TMP/fcitx_running"; echo 0 >"$TMP/fcitx_noop"
printf '%s' keyboard-us >"$TMP/fcitx_current"
run_input_source || fail "the input source wrapper switches through the helper"
assert_eq "$(cat "$TMP/fcitx_current") $(cat "$TMP/layouts" 2>/dev/null)" "unikey " "the wrapper asks the helper when Fcitx has multiple sources"
# State 0 with a blank -n is running; the helper switches to the first source, never DefaultIM.
printf '' >"$TMP/fcitx_current"
run_input_source || fail "state 0 with blank -n switches through the helper"
assert_eq "$(cat "$TMP/fcitx_current") $(cat "$TMP/layouts" 2>/dev/null)" "keyboard-us " "state 0 and blank -n switch live"
# A failed helper switch returns non-zero and does not fall back to keyboard layouts when there are several sources.
printf '%s' keyboard-us >"$TMP/fcitx_current"; echo 1 >"$TMP/fcitx_noop"
status=0; run_input_source || status=$?
assert_eq "$status" 1 "a failed live switch is reported"
assert_eq "$(cat "$TMP/fcitx_current") $(cat "$TMP/layouts" 2>/dev/null)" "keyboard-us " "and does not switch the layout instead"
echo 0 >"$TMP/fcitx_noop"
# One Fcitx source falls back to the Hyprland keyboard layout.
write_profile keyboard-us
run_input_source || fail "one source falls back to hyprctl"
assert_eq "$(cat "$TMP/layouts" 2>/dev/null)" "switchxkblayout all next" "one Fcitx source uses hyprctl"
# Without a running Fcitx, the Hyprland keyboard layout switches.
write_profile keyboard-us unikey
echo 0 >"$TMP/fcitx_running"
run_input_source || fail "missing Fcitx falls back to hyprctl"
assert_eq "$(cat "$TMP/layouts" 2>/dev/null)" "switchxkblayout all next" "Fcitx absent switches the layout"
rm "$TMP/bin/fcitx5-remote" "$TMP/bin/hyprctl" "$profile"
rm "$TOM_VCONSOLE_CONF"

# The input method finds the defaults of the module, then those of the system.
mkdir -p "$TMP/fragments/demo/xdg/fcitx5" "$TMP/fragments/office/env.d"
printf '#!/bin/sh\necho "$* $XDG_CONFIG_DIRS"\n' >"$TMP/bin/fcitx5"
chmod +x "$TMP/bin/fcitx5"
input_method() { env -u XDG_CONFIG_DIRS TOM_FRAGMENTS_DIR="$TMP/fragments" PATH="$TMP/bin:$PATH" bash "$PROJECT_ROOT/config/hypr/input-method.sh"; }
assert_eq "$(input_method)" "--replace $TMP/fragments/demo/xdg:/etc/xdg" "input method with a module"
rm -r "$TMP/fragments"
assert_eq "$(input_method)" "--replace /etc/xdg" "input method without a module"
rm "$TMP/bin/fcitx5"

# --- old AMD graphics --------------------------------------------------------
gpu="$TMP/pci/0000:01:00.0"
mkdir -p "$gpu" "$TMP/drivers/amdgpu"
ln -s "$TMP/drivers/amdgpu" "$gpu/driver"
echo 0x1002 >"$gpu/vendor"
echo 0x030000 >"$gpu/class"
modifiers() { # <device id>
  echo "$1" >"$gpu/device"
  printf 'print(record.env.HYPRLAND_EGL_NO_MODIFIERS)\n' >"$TMP/script.lua"
  TOM_PCI_DEVICES_PATH="$TMP/pci" "$LUA" "$PROJECT_ROOT/config/hypr/tests/hl.lua" "$HYPR/hyprland.lua" "$TMP/script.lua" 2>&1
}
assert_eq "$(modifiers 0x67df)" 1 "Polaris does without format modifiers"
assert_eq "$(modifiers 0x73bf)" nil "newer graphics keep them"

# --- NVIDIA --------------------------------------------------------------------
nvidia() { # <device id> <drives the display> [other card]
  printf '%s\n' 0x10de >"$gpu/vendor"
  echo "$1" >"$gpu/device"
  echo "$2" >"$gpu/boot_vga"
  rm -f "$gpu/driver"
  mkdir -p "$TMP/pci/0000:00:02.0"
  echo 0x8086 >"$TMP/pci/0000:00:02.0/vendor"
  echo 0x46a6 >"$TMP/pci/0000:00:02.0/device"
  echo 0x030000 >"$TMP/pci/0000:00:02.0/class"
  echo $((1 - $2)) >"$TMP/pci/0000:00:02.0/boot_vga"
  printf 'for _, name in ipairs({ "GSK_RENDERER", "NVD_BACKEND", "__GLX_VENDOR_LIBRARY_NAME", "LIBVA_DRIVER_NAME" }) do print(record.env[name] or "-") end\n' >"$TMP/script.lua"
  TOM_NVIDIA_VERSION="$TMP/nvidia" TOM_PCI_DEVICES_PATH="$TMP/pci" "$LUA" "$PROJECT_ROOT/config/hypr/tests/hl.lua" \
    "$HYPR/hyprland.lua" "$TMP/script.lua" 2>&1 | xargs
}
assert_eq "$(nvidia 0x2684 1)" "- - - -" "nothing is set for the free driver"
echo "NVRM version" >"$TMP/nvidia"
assert_eq "$(nvidia 0x2684 1)" "gl direct nvidia nvidia" "a current NVIDIA card"
assert_eq "$(nvidia 0x2684 0)" "gl direct - -" "next to the graphics chip that has the display"
assert_eq "$(nvidia 0x1b80 1)" "gl egl nvidia -" "an older NVIDIA card"

# --- X11 apps on dense displays ---------------------------------------------------
gdk_scale() { # <scale>...
  local monitors
  monitors=$(printf '{ name = "a", scale = %s },' "$@")
  hypr "world.monitors = { $monitors } record.events['hyprland.start']() print(record.env.GDK_SCALE)"
}
assert_eq "$(gdk_scale 2) $(gdk_scale 1.5) $(gdk_scale 1.25) $(gdk_scale 2 1)" "2 2 nil nil" "GDK_SCALE follows the least dense display"
assert_eq "$(GDK_SCALE=3 gdk_scale 2)" "nil" "the user's own GDK_SCALE stays"

# --- drawing on the CPU -----------------------------------------------------------
mkdir -p "$TMP/run/hypr/one" "$TMP/tom/bin"
printf '#!/bin/bash\necho try >>"%s"; exit "$(wc -l <"%s" | awk '"'{ print (\$1 < 3) ? 2 : %d }'"')"\n' "$TMP/tries" "$TMP/tries" 0 >"$TMP/tom/bin/tom-hw-software-rendering"
printf '#!/bin/bash\necho "$*" >>"%s"\n' "$TMP/reloads" >"$TMP/bin/hyprctl"
chmod +x "$TMP/tom/bin/tom-hw-software-rendering" "$TMP/bin/hyprctl"
rendering() {
  env TOM_PATH="$TMP/tom" XDG_RUNTIME_DIR="$TMP/run" HYPRLAND_INSTANCE_SIGNATURE=one PATH="$TMP/bin:$PATH" \
    bash "$PROJECT_ROOT/config/hypr/software-rendering.sh"
}
effects() {
  XDG_RUNTIME_DIR="$TMP/run" HYPRLAND_INSTANCE_SIGNATURE=one hypr \
    'print(record.config["animations.enabled"], record.config["decoration.blur.enabled"], record.config["decoration.shadow.enabled"])'
}
assert_not_contains "$(effects)" "false	false	false" "effects with a graphics driver"
rendering
rendering
assert_eq "$(cat "$TMP/reloads")" "reload" "one reload once the renderer is known"
assert_eq "$(effects)" $'false\tfalse\tfalse' "no effects without a graphics driver"
rm -r "${TMP:?}/run" "$TMP/bin/hyprctl"

# --- every action has code, and all code has an action -----------------------
assert_eq "$(hypr 'for id in pairs(tom.actions) do print(id) end' | LC_ALL=C sort)" \
  "$(jq -r '.actions[] | select(.builtin or .planned | not) | .id as $id
    | if .range then range(1; .range + 1) as $n | $id | sub("\\{n\\}"; "\($n)") else $id end' \
    "$PROJECT_ROOT/config/hypr/keybindings.json" | LC_ALL=C sort)" "actions in keybindings.json and actions.lua"

# --- generated state takes effect, in order ----------------------------------
tom settings apply
tom style set sleek
tom settings set keyboard.layout us,vn
tom settings set touchpad.natural-scroll false
tom settings set displays.scale 1.5
tom keyboard super-position win
assert_eq "$(hypr 'print(record.config["input.kb_options"])')" "" "Super on the Windows key"
tom keyboard super-position alt
tom keyboard preset classic
border=$(jq -r '.colors.border[1:]' "$CURRENT/theme/theme.json")
assert_eq "$(hypr 'local c = record.config
print(c["general.col.active_border"], c["general.gaps_out"], c["input.kb_layout"], c["input.touchpad.natural_scroll"], c["input.repeat_rate"])
print(c["input.kb_options"], tom.display_scale, record.binds["ALT + H"].options.description)
record.commands = {} record.events["hyprland.start"]() print(#record.commands)')" \
  "rgb($border)	$(jq .window.gaps_out "$PROJECT_ROOT/styles/sleek/style.json")	us,vn	false	25
altwin:swap_lalt_lwin	1.5	Focus the window on the left
5" "theme, style, settings, Super position and preset"
assert_eq "$(hypr 'print(#record.layers, record.layers[1].match.namespace, record.layers[1].blur == true, record.layers[1].blur_popups == true, record.layers[2].match.namespace, record.layers[2].blur == true)')" \
  "3	^tom-bar$	false	true	^tom-dock$	true" "bar popups, dock and panels blur behind a see-through style; the clear bar surface does not"

# The user's own files come last, except for the Super position.
cat >"$HYPR/input.lua" <<'EOL'
hl.config({ input = { repeat_rate = 60, kb_options = "compose:ralt" } })
EOL
cat >"$HYPR/bindings.lua" <<'EOL'
hl.unbind("SUPER + Left")
tom.bind("SUPER + Left", "window.close", "Mine")
EOL
rm "$HYPR/autostart.lua"
assert_eq "$(hypr 'print(record.config["input.repeat_rate"], record.config["input.kb_options"], record.binds["SUPER + Left"].options.description)')" \
  $'60\tcompose:ralt,altwin:swap_lalt_lwin\tMine' "user files win, and a missing one is fine"
cp "$PROJECT_ROOT"/config/hypr/user/{input,bindings}.lua "$HYPR"
tom keyboard preset modern

# --- shortcuts ---------------------------------------------------------------
assert_eq "$(hypr 'world.active = { class = "firefox", tags = {}, address = "0x1" }
print(press("SUPER + C")) print(press("SUPER + Z")) print(press("SUPER + equal"))
print(press("SUPER + BackSpace"))')" "send_key_state(key=C mods=CTRL state=down)
send_key_state(key=C mods=CTRL state=up)
send_key_state(key=Z mods=CTRL state=down)
send_key_state(key=Z mods=CTRL state=up)
send_key_state(key=KP_Add mods=CTRL state=down)
send_key_state(key=KP_Add mods=CTRL state=up)
send_key_state(key=Home mods=SHIFT state=down)
send_key_state(key=Home mods=SHIFT state=up)
send_key_state(key=BackSpace mods= state=down)
send_key_state(key=BackSpace mods= state=up)" "Super shortcuts in an app"
assert_eq "$(hypr 'world.active = { class = "foot", tags = { "terminal*" }, address = "0x1" }
print(press("SUPER + C")) print(press("SUPER + V"))
for _, key in ipairs({ "X", "Z", "S", "A", "P", "O", "R", "G" }) do assert(press("SUPER + " .. key) == "", key) end' | grep down)" \
  "send_key_state(key=C mods=CTRL SHIFT state=down)
send_key_state(key=V mods=CTRL SHIFT state=down)" "a terminal gets its own copy and paste, and no control keys"

assert_eq "$(hypr 'local one = { address = "0x1" }
local function window(address, class, workspace, age)
  return { address = address, class = class, tags = {}, workspace = { name = workspace }, focus_history_id = age }
end
world.windows = { window("0x3", "web", "1", 0), window("0x1", "web", "2", 3), window("0x2", "web", "special:minimized", 2),
  window("0x4", "mail", "special:minimized", 1) }
world.active = world.windows[1]
print(press("SUPER + Q")) print("-") print(press("SUPER + code:49")) print("-") print(press("SUPER + M")) print("-")
print(press("SUPER + SHIFT + M")) print("-")
record.dispatched = {} record.events["window.active"](world.windows[3]) print(#record.dispatched)
record.dispatched = {} record.events["window.active"](world.windows[1]) print(#record.dispatched)')" \
  "window.close(window=0x1)
window.close(window=0x2)
window.close(window=0x3)
-
focus(window=0x1)
window.bring_to_top()
-
window.move(follow=false window=0x3 workspace=special:minimized)
-
window.move(follow=false window=0x4 workspace=1)
focus(window=0x4)
-
2
0" "quit, windows of one app, minimize and restore"
assert_eq "$(hypr 'local function window(address, class, workspace, age)
  return { address = address, class = class, tags = {}, workspace = { name = workspace }, focus_history_id = age }
end
world.windows = { window("0x5", "web", "special:minimized", 1) }
record.events["workspace.active"]({ id = 3, name = "3", windows = 0 })
world.workspace = { id = -98, name = "special:minimized", windows = 0 }
print(press("SUPER + SHIFT + M"))')" \
  "window.move(follow=false window=0x5 workspace=3)
focus(window=0x5)" "restoring a minimized window while a special workspace is active returns it to the last normal workspace"
assert_eq "$(hypr 'world.workspace = { id = 4, windows = 2 } print(press("SUPER + D"))
world.workspace = { id = 7, windows = 0 } print(press("SUPER + D")) print("[" .. press("SUPER + D") .. "]")')" \
  $'focus(workspace=empty)\nfocus(workspace=4)\n[]' "show the desktop and go back"

assert_eq "$(hypr 'print(press("SUPER + Tab"))')" $'window.cycle_next(next=true)\nwindow.bring_to_top()' "without the shell the next window comes at once"
assert_eq "$(hypr 'world.shell = true
print(press("SUPER + Tab")) print(press("SUPER + SHIFT + Tab")) print(press("SUPER + code:49")) print(press("SUPER + Escape"))
local key = record.events["input.keyboard.key"]
record.dispatched = {} key(23, 0, 0) key(133, 0, 1) print(#record.dispatched)
key(133, 0, 0) print(record.dispatched[1].args, record.events["input.keyboard.key"])')" \
  "global(1=tom:switcher-next)
global(1=tom:switcher-previous)
global(1=tom:switcher-inside)
global(1=tom:switcher-cancel)
0
tom:switcher-done	nil" "the shell is told about each press and when the key is let go"

# Moving and selecting in text, in an app, a terminal and a file manager.
text_keys() { # <class> <tag>
  hypr "world.active = { class = '$1', tags = { '$2' }, address = '0x1' }
    for _, keys in ipairs({ 'ALT + Left', 'ALT + SHIFT + Right', 'ALT + BackSpace', 'ALT + Delete', 'SUPER + Left', 'SUPER + SHIFT + Right',
      'SUPER + Up', 'SUPER + Down', 'SUPER + SHIFT + Down', 'SUPER + BackSpace', 'SUPER + I', 'SUPER + L', 'SUPER + bracketleft', 'SUPER + SHIFT + bracketright' }) do
      local key, mods = press(keys):match('key=([%w_]+) mods=([%u ]*) ?state=down')
      print(key and (mods:gsub(' \$', ''):gsub(' ', '+') .. '+' .. key) or '-')
    end" | xargs
}
assert_eq "$(text_keys firefox tabs)" "CTRL+Left CTRL+SHIFT+Right CTRL+BackSpace CTRL+Delete +Home SHIFT+End CTRL+Home CTRL+End CTRL+SHIFT+End SHIFT+Home CTRL+I CTRL+L ALT+Left CTRL+Page_Down" "text in an app"
assert_eq "$(text_keys foot terminal)" "ALT+Left ALT+SHIFT+Right ALT+BackSpace ALT+Delete +Home ALT+SHIFT+End - - - CTRL+U - CTRL+L - -" "text in a terminal"
assert_eq "$(text_keys org.gnome.Nautilus files)" "CTRL+Left CTRL+SHIFT+Right CTRL+BackSpace CTRL+Delete +Home SHIFT+End ALT+Up +Return CTRL+SHIFT+End +Delete ALT+Return CTRL+L ALT+Left CTRL+Page_Down" "a file manager"
assert_eq "$(hypr 'world.active = { class = "firefox", tags = {}, address = "0x1" }
local handler = record.binds["ALT + Left"].handler record.dispatched, record.timers = {}, {} handler() handler()
for _, timer in ipairs(record.timers) do timer() end
for _, d in ipairs(record.dispatched) do io.write(d.args.state, " ") end print(record.binds["ALT + Left"].options.repeating)')" \
  "down up down up true" "a held key is let go before it is pressed again"
assert_eq "$(hypr 'for _, tags in ipairs({ {}, { "tabs*" }, { "files*" } }) do
  world.active = { class = "x", tags = tags, address = "0x1" } print((press("SUPER + W"):match("^[^\n]*"))) end')" "window.close()
send_key_state(key=W mods=CTRL state=down)
send_key_state(key=W mods=CTRL state=down)" "closing a tab, or the window of an app without tabs"
assert_eq "$(hypr 'local function window(address, class, workspace) return { address = address, class = class, tags = {}, workspace = { name = workspace } } end
world.windows = { window("0x1", "web", "1"), window("0x2", "mail", "1"), window("0x3", "web", "2"), window("0x4", "web", "1") }
world.active = world.windows[1]
print(press("SUPER + H")) print("-") print(press("SUPER + ALT + H")) print("-") print(press("SUPER + ALT + Escape"))')" \
  "window.move(follow=false window=0x1 workspace=special:minimized)
window.move(follow=false window=0x4 workspace=special:minimized)
-
window.move(follow=false window=0x2 workspace=special:minimized)
-
exec hyprctl kill" "hiding, and forcing to quit"

# Super + F, T, W, N, K and SHIFT + ] in each terminal; "-" is nothing.
terminal_keys() { # <class>
  hypr "world.active = { class = '$1', tags = { 'terminal*' }, address = '0x1' }
    for _, key in ipairs({ 'F', 'T', 'W', 'N', 'K', 'SHIFT + bracketright' }) do
      local did = press('SUPER + ' .. key)
      print(did:match('key=([%w_]+) mods=CTRL[ %u]* state=down') or did:match('window.close') or '-')
    end" | xargs
}
assert_eq "$(terminal_keys foot)" "R N window.close N L -" "foot"
assert_eq "$(terminal_keys org.example.Terminal)" "F T W N L Page_Down" "other terminals"
assert_eq "$(hypr 'world.active = { class = "firefox", tags = {}, address = "0x1" } print("[" .. press("SUPER + K") .. "]")')" "[]" "clearing is for terminals"

# Programs: run when there, a message when not.
assert_contains "$(hypr 'print(press("SUPER + space"))')" "needs quickshell, which is not installed" "search without the shell"
assert_contains "$(hypr 'print(press("SUPER + CTRL + Q"))')" "The screen is NOT locked" "lock without a lock screen"
for name in quickshell foot; do program "$name"; done
assert_eq "$(hypr 'for _, keys in ipairs({ "SUPER + space", "SUPER + SHIFT + C", "SUPER + comma", "SUPER + slash", "SUPER + SHIFT + Q",
    "XF86PowerOff", "XF86AudioPlay", "XF86AudioPause", "XF86AudioNext", "XF86AudioPrev", "SUPER + Return" }) do
  print(press(keys)) end' | sed "s|$PROJECT_ROOT|TOM|g")" "exec quickshell ipc -p 'TOM/shell' call shell toggle search
exec quickshell ipc -p 'TOM/shell' call shell toggle action-center
exec quickshell ipc -p 'TOM/shell' call shell settings ''
exec quickshell ipc -p 'TOM/shell' call shell toggle shortcuts
exec quickshell ipc -p 'TOM/shell' call shell run session.logout
exec quickshell ipc -p 'TOM/shell' call shell toggle menu
exec quickshell ipc -p 'TOM/shell' call shell media play
exec quickshell ipc -p 'TOM/shell' call shell media play
exec quickshell ipc -p 'TOM/shell' call shell media next
exec quickshell ipc -p 'TOM/shell' call shell media previous
exec foot " "shell and terminal shortcuts"
assert_contains "$(hypr 'print(press("SUPER + CTRL + Q"))')" "/bin/tom' lock || hyprctl notify" "lock"
program test-term
tom settings set apps.terminal test-term
assert_eq "$(hypr 'print(press("SUPER + Return"))')" "exec test-term " "the terminal from Settings"
assert_contains "$(hypr 'print(press("SUPER + SHIFT + code:13"))')" "screenshot.sh' region 'DP-1'" "part of the screen"
assert_contains "$(hypr 'print(press("SUPER + SHIFT + code:12"))')" "screenshot.sh' screen 'DP-1'" "the whole screen"
assert_contains "$(hypr 'print(press("SUPER + CTRL + SHIFT + code:13"))')" "screenshot.sh' region 'DP-1' copy" "only copied"

# --- groups, displays, scratchpad ---------------------------------------------------
assert_eq "$(hypr 'for _, keys in ipairs({ "SUPER + ALT + G", "CTRL + ALT + SHIFT + Left", "SUPER + ALT + SHIFT + G", "SUPER + ALT + Tab",
    "SUPER + ALT + SHIFT + Tab", "ALT + M", "CTRL + ALT + S" }) do print(press(keys)) end
  world.active = { address = "0x1", workspace = { name = "1" } } print(press("CTRL + ALT + SHIFT + S"))
  world.active.workspace.name = "special:scratchpad" print(press("CTRL + ALT + SHIFT + S"))')" "group.toggle()
window.move(into_group=l)
window.move(out_of_group=true)
group.next()
group.prev()
focus(monitor=+1)
workspace.toggle_special(1=scratchpad)
window.move(follow=false window=0x1 workspace=special:scratchpad)
window.move(window=0x1 workspace=1)" "groups, displays and the scratchpad"

assert_eq "$(hypr 'for _, tag in ipairs({ "tabs", "terminal" }) do
    world.active = { class = "x", tags = { tag }, address = "0x1" }
    for _, keys in ipairs({ "SUPER + SHIFT + T", "SUPER + ALT + SHIFT + V" }) do print(tag, (press(keys):match("key=%w+ mods=CTRL SHIFT") or "-")) end
  end')" $'tabs\tkey=T mods=CTRL SHIFT\ntabs\tkey=V mods=CTRL SHIFT\nterminal\t-\nterminal\tkey=V mods=CTRL SHIFT' "the closed tab again, and plain text"

program brightnessctl
for key in XF86MonBrightnessUp XF86KbdBrightnessUp; do
  assert_contains "$(hypr "print(press(\"$key\"))")" "call shell osd" "$key shows the level"
done

# --- lid and touchpad ----------------------------------------------------------------
assert_eq "$(hypr 'print(press("switch:on:Lid Switch"), record.binds["switch:on:gpio-keys"].options.locked)
  record.commands = {} record.events["monitor.removed"]() print(record.commands[1])' | sed "s|$PROJECT_ROOT|TOM|g")" \
  $'exec bash \'TOM/config/hypr/lid.sh\' closed\ttrue\nbash \'TOM/config/hypr/lid.sh\' display-removed' "the lid is asked about, also while locked"
mkdir -p "$TMP/lid/bin" "$TMP/lid/config/hypr" "$TMP/lid/run"
cp "$PROJECT_ROOT"/config/hypr/{lid,touchpad}.sh "$TMP/lid/config/hypr/"
helper() { # <path> <line>
  printf '#!/bin/bash\n%s\n' "$2" >"$TMP/lid/bin/$1"
  chmod +x "$TMP/lid/bin/$1"
}
helper sleep ''
helper tom 'echo "$*" >>"$CALLS"'
helper hyprctl 'echo "$*" >>"$CALLS"'
helper notify-send 'echo "say $3" >>"$CALLS"'
lidded() { # <script> <argument>
  : >"$TMP/lid/calls"
  CALLS="$TMP/lid/calls" XDG_RUNTIME_DIR="$TMP/lid/run" PATH="$TMP/lid/bin:$PATH" bash "$TMP/lid/config/hypr/$1.sh" "$2"
  cat "$TMP/lid/calls"
}
for row in "closed 1 0:" "closed 1 1:lock" "display-removed 1 1:" "display-removed 0 1:lock" "display-removed 0 0:"; do
  read -r event closed external <<<"${row%:*}"
  helper tom-hw-laptop-closed "exit $closed"
  helper tom-hw-external-monitors "exit $external"
  assert_eq "$(lidded lid "$event")" "${row#*:}" "lid: $event, closed exits $closed, another display exits $external"
done
helper tom-hw-laptop-closed 'exit 1'
assert_eq "$(lidded lid opened)" 'dispatch hl.dsp.dpms({ action = "enable" })' "opening the lid turns the picture on"
helper tom-hw-laptop-closed 'exit 0'
assert_eq "$(lidded lid opened)" "" "an old event does not light a closed laptop"
helper tom 'exit 1'
helper tom-hw-external-monitors 'exit 1'
assert_contains "$(lidded lid closed)" "NOT locked" "a lock that fails is said"
helper tom-hw-touchpad 'echo syna-touchpad'
assert_eq "$(lidded touchpad toggle)" 'eval hl.device({ name = "syna-touchpad", enabled = false })
say Touchpad off' "the touchpad goes off"
assert_eq "$(XDG_RUNTIME_DIR="$TMP/lid/run" hypr 'print(record.devices["syna-touchpad"].enabled)')" false "and stays off after a reload"
assert_eq "$(lidded touchpad toggle)" 'eval hl.device({ name = "syna-touchpad", enabled = true })
say Touchpad on' "and on again"
assert_eq "$(XDG_RUNTIME_DIR="$TMP/lid/run" hypr 'print(record.devices["syna-touchpad"])')" nil "nothing is left of it"
helper tom-hw-touchpad 'echo "x\") os.exit("'
assert_eq "$(lidded touchpad off)" "say No touchpad found" "a name cannot become code"

# --- capture.sh, with programs that only say what they were asked ------------
capture() {
  env -u XDG_VIDEOS_DIR HOME="$TMP/capture" CALLS="$TMP/calls" PATH="$TMP/capture-bin:$PATH" bash "$PROJECT_ROOT/config/hypr/capture.sh" "$@"
}
mkdir -p "$TMP/capture" "$TMP/capture-bin"
fake() { # <program> <line>...
  local name=$1
  shift
  printf '%s\n' '#!/bin/bash' "$@" >"$TMP/capture-bin/$name"
  chmod +x "$TMP/capture-bin/$name"
}
fake sleep ''
fake notify-send 'echo "notify $3 $4" >>"$CALLS"'
fake xdg-user-dir 'echo "$HOME"'
fake hyprctl 'echo "[{\"name\":\"A\",\"focused\":false},{\"name\":\"B\",\"focused\":true}]"'
fake slurp 'echo "1,2 30x40"'
fake grim 'echo "grim $*" >>"$CALLS"; [[ ${*: -1} == - ]] || : >"${*: -1}"'
fake wl-copy 'echo "copy $(cat)" >>"$CALLS"'
fake hyprpicker '[[ $* == --no-fancy ]] && echo "#a1b2c3"'
fake tesseract 'if [[ $1 == --list-langs ]]; then printf "List\neng\nosd\nvie\n"; else echo "tesseract $*" >>"$CALLS"; echo "Xin chào"; fi'
fake wf-recorder 'echo "wf-recorder ${*/%*.mp4/FILE}" >>"$CALLS"'
calls() { cat "$TMP/calls"; rm "$TMP/calls"; }
capture color
assert_eq "$(calls)" $'copy #a1b2c3\nnotify Color copied #a1b2c3' "copying a color"
capture text
assert_contains "$(calls)" $'tesseract stdin stdout -l eng+vie --psm 6 --dpi 300' "the installed languages are read"
capture screen
assert_contains "$(calls)" "grim -o B" "the screen in use"
assert_contains "$(capture record region)" "recording $TMP/capture/Videos/Recordings/" "recording says where"
assert_contains "$(calls)" "wf-recorder -g 1,2 30x40 -c libx264 -f" "recording a part"
capture record screen >/dev/null
assert_contains "$(calls)" "wf-recorder -o B -c libx264" "recording a screen"
fake slurp 'exit 1'
code=0
capture record region || code=$?
assert_eq "$code" 3 "no part chosen"

# --- the real thing ----------------------------------------------------------
if command -v Hyprland >/dev/null; then
  out=$(Hyprland --verify-config --config "$HYPR/hyprland.lua" 2>&1) || true
  assert_contains "$out" "config ok" "Hyprland --verify-config"
else
  skip "Hyprland --verify-config" "Hyprland is not installed"
fi
pass "s0-hyprland-config"
