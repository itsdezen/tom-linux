#!/bin/bash
# S0 (accent) — one accent color everywhere: the registry swatches match the
# renderer's palette, a chosen accent reaches the shell, GTK, Qt and Hyprland,
# and switching from orange to blue leaves no orange behind.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- registry colors equal TOM_ACCENT -------------------------------------------
python3 - <<'PY' || fail "the accent swatches and renderer palette differ"
import json
import re
import subprocess
from pathlib import Path

script = Path("lib/tom/theme-render.sh").read_text(encoding="utf-8")
block = re.search(r"TOM_ACCENT='(.*?)\n'", script, re.S).group(1)
defs = re.search(r"def accents:\s*(\{.*?\});", block, re.S).group(1)
palette = json.loads(subprocess.check_output(["jq", "-n", f"def accents: {defs}; accents"], text=True))
registry = json.loads(Path("shell/settings/registry.json").read_text(encoding="utf-8"))
accent = next(setting for setting in registry["settings"] if setting["key"] == "appearance.accent")
swatches = {choice["value"]: choice["colors"] for choice in accent["choices"] if "colors" in choice}
assert list(palette) == list(swatches), (list(palette), list(swatches))
for name, colors in swatches.items():
    assert palette[name] == colors, (name, palette[name], colors)
assert "auto" in [choice["value"] for choice in accent["choices"]]
PY
pass "the registry accent swatches equal the renderer's TOM_ACCENT palette"

# --- generated files follow the accent -----------------------------------------
unset XDG_CONFIG_HOME XDG_STATE_HOME TOM_THEMES_DIR TOM_STYLES_DIR
export HOME=/home/ada TOM_TARGET_ROOT="$TMP/root"
CONFIG="$TOM_TARGET_ROOT/home/ada/.config"
CURRENT="$TOM_TARGET_ROOT/home/ada/.local/state/tom/current"
THEME="$CURRENT/theme"
mkdir -p "$TOM_TARGET_ROOT" "$CONFIG/tom"

tom() { "$PROJECT_ROOT/bin/tom" "$@"; }
accent_of() { # <theme json> -> ".colors.accent"
  jq -r .colors.accent "$1"
}
apply_accent() { # <theme> <accent value>
  printf '%s\n' "$1" >"$CONFIG/tom/theme"
  printf '{"appearance": {"accent": "%s"}}\n' "$2" >"$CONFIG/tom/shell.json"
  tom theme apply >/dev/null
}
check_theme_files() { # <label> <expected accent>
  local label=$1 expected=$2 json=$THEME/theme.json accent fg selection role
  accent=$(accent_of "$json")
  assert_eq "$accent" "$expected" "$label: theme.json accent"
  fg=$(jq -r .colors.accent_foreground "$json")
  selection=$(jq -r .colors.selection "$json")
  [[ $selection != "$accent" && $selection != "$(jq -r .colors.background "$json")" ]] ||
    fail "$label: selection stays neutral"
  python3 - "$json" <<'PY'
import json, sys
colors = json.load(open(sys.argv[1]))["colors"]
def lum(value):
    parts = [int(value[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    parts = [p / 12.92 if p <= 0.04045 else ((p + 0.055) / 1.055) ** 2.4 for p in parts]
    return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
if colors["accent"] in ("#3478f6", "#5b9bff"):
    assert colors["accent_foreground"] == "#ffffff", "the default blue has white on-accent"
else:
    a, b = sorted((lum(colors["accent"]), lum(colors["accent_foreground"])), reverse=True)
    assert (a + 0.05) / (b + 0.05) >= 4.5, "accent foreground is not readable"
PY
  # GTK
  assert_contains "$(cat "$THEME/gtk.css")" "@define-color accent_color $accent;" "$label: GTK accent"
  assert_contains "$(cat "$THEME/gtk.css")" "@define-color accent_bg_color $accent;" "$label: GTK accent background"
  assert_contains "$(cat "$THEME/gtk.css")" "@define-color accent_fg_color $fg;" "$label: GTK accent text"
  assert_contains "$(cat "$THEME/gtk.css")" "@define-color theme_selected_bg_color $selection;" "$label: GTK neutral selection"
  # Qt: accent and accent text in the active and inactive palettes.
  local qt=$THEME/qt6ct-colors.conf line
  local selection
  selection=$(jq -r .colors.selection "$json")
  local selection_fg
  selection_fg=$(jq -r .colors.selection_foreground "$json")
  for line in active_colors inactive_colors; do
    role=$(grep "^$line=" "$qt" | cut -d, -f13 | tr -d ' ')
    assert_eq "$role" "#ff${selection#\#}" "$label: Qt $line neutral selection"
    role=$(grep "^$line=" "$qt" | cut -d, -f14 | tr -d ' ')
    assert_eq "$role" "#ff${selection_fg#\#}" "$label: Qt $line selection text"
    role=$(grep "^$line=" "$qt" | cut -d, -f22 | tr -d ' ')
    assert_eq "$role" "#ff${accent#\#}" "$label: Qt $line accent role"
  done
  # Hyprland keeps neutral window borders; windows are borderless by default.
  local hypr=$THEME/hyprland.lua border
  border=$(jq -r .colors.border "$json")
  assert_contains "$(cat "$hypr")" "active_border = \"rgb(${border#\#})\"" "$label: neutral active window border"
  assert_contains "$(cat "$hypr")" "border_active = \"rgb(${border#\#})\"" "$label: neutral group border"
  [[ ! -e $CURRENT/style/chr""ome.lua ]] || fail "$label: no title-bar loader is generated"
}

# Every named accent, in both themes, matches TOM_ACCENT's entry for the mode.
while IFS=$'\t' read -r name light dark; do
  apply_accent tom-dark "$name"
  assert_eq "$(accent_of "$THEME/theme.json")" "$dark" "dark $name accent"
  apply_accent tom-light "$name"
  assert_eq "$(accent_of "$THEME/theme.json")" "$light" "light $name accent"
done < <(python3 - <<'PY'
import json, re, subprocess
from pathlib import Path
script = Path("lib/tom/theme-render.sh").read_text()
defs = re.search(r"def accents:\s*(\{.*?\});", script, re.S).group(1)
palette = json.loads(subprocess.check_output(["jq", "-n", f"def accents: {defs}; accents"], text=True))
for name, (light, dark) in palette.items():
    print(f"{name}\t{light}\t{dark}")
PY
)
pass "every named accent reaches both themes and matches TOM_ACCENT"

# Automatic follows each theme's own default blue, with white on-accent.
apply_accent tom-dark auto
check_theme_files "auto dark" "#5b9bff"
apply_accent tom-light auto
check_theme_files "auto light" "#3478f6"
pass "automatic uses the default blue of each theme, with white on-accent"

# Orange, then blue: the blue leaves no orange and reaches every generated file.
apply_accent tom-dark orange
check_theme_files "orange" "#f0a050"
apply_accent tom-dark blue
check_theme_files "blue" "#5b9bff"
if grep -rqiE 'f0a050|a85207|e2a55a|4a3b26' "$CURRENT"; then
  fail "orange is left behind after choosing blue: $(grep -rliE 'f0a050|a85207|e2a55a|4a3b26' "$CURRENT")"
fi
pass "choosing blue after orange leaves no orange in the generated theme"

apply_accent tom-light blue
check_theme_files "blue light" "#3478f6"
apply_accent tom-light orange
check_theme_files "orange light" "#a85207"
apply_accent tom-light blue
if grep -rqiE 'f0a050|a85207|e2a55a|4a3b26' "$CURRENT"; then
  fail "orange is left behind in the light theme after choosing blue"
fi
pass "the light theme follows the accent as well"

# A custom color works the same way.
apply_accent tom-dark "#4a7fc1"
check_theme_files "custom" "#4a7fc1"
pass "a custom accent color reaches every surface"

# --- the menu bar background ----------------------------------------------------
# Off by default: the bar is clear, with no material or surface blur, but its
# popups still use the panel material and ask the compositor to blur them.
printf '%s\n' sleek >"$CONFIG/tom/style"
apply_accent tom-dark "#4a7fc1"
assert_eq "$(tom settings get appearance.menu-bar-background)" "false" "the menu bar is clear by default"
assert_eq "$(jq -c '[.source.effects.menu_bar_background, .material.bar.opacity, .material.bar.blur]' "$CURRENT/style/skin.json")" \
  '[false,0,false]' "the default bar has no material"
bar_rule=$(grep -F 'namespace = "^tom-bar$"' "$CURRENT/style/hyprland.lua")
assert_contains "$bar_rule" 'blur_popups = true' "the default bar still blurs its popups"
assert_not_contains "$bar_rule" 'blur = true' "the default bar surface is not blurred"
assert_contains "$(cat "$CURRENT/style/hyprland.lua")" 'namespace = "^tom-dock$"' "other surfaces keep their blur"
tom settings set appearance.menu-bar-background true >/dev/null
assert_eq "$(jq -r .appearance.menu_bar_background "$CONFIG/tom/shell.json")" "true" "stored in shell.json"
assert_eq "$(jq -c '[.source.effects.menu_bar_background, (.material.bar.opacity * 100 | round | . / 100), .material.bar.blur]' "$CURRENT/style/skin.json")" \
  '[true,0.62,true]' "selective glass reaches the bar when enabled"
bar_rule=$(grep -F 'namespace = "^tom-bar$"' "$CURRENT/style/hyprland.lua")
assert_contains "$bar_rule" 'blur = true, blur_popups = true' "the bar is blurred with its popups when it has a background"
tom settings set appearance.menu-bar-background false >/dev/null
assert_eq "$(jq -c '[.source.effects.menu_bar_background, .material.bar.opacity, .material.bar.blur]' "$CURRENT/style/skin.json")" \
  '[false,0,false]' "off makes the bar clear, without surface blur"
bar_rule=$(grep -F 'namespace = "^tom-bar$"' "$CURRENT/style/hyprland.lua")
assert_contains "$bar_rule" 'blur_popups = true' "off keeps popup blur"
assert_not_contains "$bar_rule" 'blur = true' "off removes the bar surface blur"
tom settings reset appearance.menu-bar-background >/dev/null
assert_eq "$(tom settings get appearance.menu-bar-background)" "false" "reset returns to the clear default"
pass "the menu bar background lives in shell.json and follows live into the skin and Hyprland"

# --- the running shell: menus, toggles, selection, hover, focus, indicators ----
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "the accent in the running shell" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi
S="$TMP/shell"
mkdir -p "$S/home" "$S/bin" "$S/data/applications" "$S/run"
for app in files web foot editor monitor; do
  printf '%s\n' '[Desktop Entry]' 'Type=Application' "Name=$app" "Exec=$app %U" >"$S/data/applications/$app.desktop"
  printf '#!/bin/sh\n' >"$S/bin/$app"
  chmod +x "$S/bin/$app"
done
cat >"$S/bin/hyprctl" <<'EOF'
#!/bin/bash
if [[ $* == *monitors* ]]; then echo '[]'; else echo '{"keyboards":[]}'; fi
EOF
cat >"$S/bin/brightnessctl" <<'EOF'
#!/bin/bash
if [[ $* == *leds* ]]; then echo "kbd,leds,1,50%,2"; else echo "panel,backlight,40,40%,100"; fi
EOF
cat >"$S/bin/powerprofilesctl" <<<'#!/bin/sh'
cat >"$S/bin/gdbus" <<<'#!/bin/sh'
cat >"$S/bin/systemd-inhibit" <<<'#!/bin/sh'
chmod +x "$S/bin/"*
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
if env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
  HOME="$S/home" XDG_DATA_HOME="$S/data" XDG_DATA_DIRS="$S/none" XDG_SESSION_ID=1 XDG_RUNTIME_DIR="$S/run" \
  TOM_PATH="$PROJECT_ROOT" PATH="$S/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/accent.py "$PROJECT_ROOT" "$S" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} >"$TMP/accent.log" 2>&1; then
  cat "$TMP/accent.log"
else
  cat "$TMP/accent.log"
  fail "the accent in the running shell"
fi
pass "menus, toggles, selection, hover, focus and indicators follow the accent in the shell"

pass "s0-accent"
