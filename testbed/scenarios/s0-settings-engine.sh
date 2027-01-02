#!/bin/bash
# S0 (settings engine) — registry, reading, writing, reset, conflicts, linked.
# The parts use separate target roots, so they run at the same time.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

unset XDG_CONFIG_HOME XDG_STATE_HOME TOM_THEMES_DIR TOM_STYLES_DIR
export HOME=/home/ada
REGISTRY="$PROJECT_ROOT/shell/settings/registry.json"

settings() {
  "$PROJECT_ROOT/bin/tom" settings "$@"
}

begin() { # <part>
  export TOM_TARGET_ROOT="$TMP/$1.root"
  CONFIG="$TOM_TARGET_ROOT/home/ada/.config/tom"
  CURRENT="$TOM_TARGET_ROOT/home/ada/.local/state/tom/current"
  FRAGMENT="$CURRENT/settings/hyprland.lua"
  mkdir -p "$TOM_TARGET_ROOT"
}

part_static() {
  for file in "$PROJECT_ROOT"/bin/tom-settings-* "$PROJECT_ROOT"/lib/tom/{settings,settings-query,config-edit}.sh; do
    bash -n "$file"
  done
  if command -v shellcheck >/dev/null; then
    (cd "$PROJECT_ROOT/bin" && shellcheck -x --severity=warning tom-settings-*)
  fi

  # The registry is the contract between the CLI and the app.
  assert_eq "$(jq -r '
    [.pages[].id] as $pages
    | (.pages | map(.id, .aliases[]) | group_by(.)[] | select(length > 1) | "duplicate page name \(.[0])"),
      (.settings | group_by(.key)[] | select(length > 1) | "duplicate key \(.[0].key)"),
      (.settings[] | select(.key | test("^[a-z]+([.][a-z-]+){1,2}$") | not) | "bad key \(.key)"),
      (.settings[] | select(.page as $page | $pages | index([$page]) | not) | "no page for \(.key)"),
      (.settings[] | select((has("default") or has("default_from") or .store.format == "mode") | not) | "no default for \(.key)"),
      (.settings[] | select(.type == "integer" or .type == "number") | select((has("min") and has("max") and has("step")) | not) | "no range for \(.key)"),
      (.settings[] | select(.pattern and (.expected | not)) | "no hint for \(.key)")
  ' "$REGISTRY")" "" "registry"
}

part_defaults() {
  begin defaults
  local out
  out=$(settings list --json)
  assert_eq "$(jq -c '[.settings[] | select(.source == "config" or .error)]' <<<"$out")" "[]" "nothing is set at first"
  assert_eq "$(jq -c '[.settings[].key]' <<<"$out")" "$(jq -c '[.settings[].key]' "$REGISTRY")" "every key is listed"
  assert_eq "$(jq -r '.files[] | select(.name == "shell.json") | "\(.path) \(.revision)"' <<<"$out")" \
    "$CONFIG/shell.json absent" "a missing file has a path and a revision"
  assert_contains "$(settings list mouse)" "mouse.left-handed                false" "text list shows false"
  assert_eq "$(settings get appearance.mode) $(settings get dock.icon-size)" \
    "dark $(jq .layout.dock.icon_size "$PROJECT_ROOT/styles/classic/style.json")" "defaults from theme and style"
  settings set --dry-run keyboard.layout us >/dev/null
  settings set --dry-run appearance.accent "#112233" >/dev/null
  assert_eq "$(find "$TOM_TARGET_ROOT" -mindepth 1)" "" "reading and dry runs write nothing"

  settings set dock.autohide true >/dev/null
  assert_eq "$(jq -c . "$CONFIG/shell.json")" '{"dock":{"autohide":true}}' "a new shell.json"
  assert_eq "$(XDG_CONFIG_HOME=/cfg settings get --json dock.autohide | jq -r '"\(.file) \(.source)"')" \
    "$TOM_TARGET_ROOT/cfg/tom/shell.json default" "XDG_CONFIG_HOME is respected"
}

part_linked() {
  begin linked
  local linked="$TOM_TARGET_ROOT/home/ada/linked"
  mkdir -p "$linked" "$CONFIG"
  printf '# mine\nlayout = us  # work\nfuture-key = 1\n\nlayout = fr\n' >"$linked/keyboard.conf"
  printf '{"mine": {"a": [1, 2]}, "dock": {"pinned": ["web"]}, "launcher": 3}\n' >"$linked/shell.json"
  chmod 0600 "$linked/shell.json"
  ln -s ../../linked/keyboard.conf "$CONFIG/keyboard.conf"
  ln -s /home/ada/linked/shell.json "$CONFIG/shell.json"

  assert_eq "$(settings get keyboard.layout)" "fr" "the last line wins"
  settings set keyboard.layout us,vn >/dev/null
  assert_eq "$(cat "$linked/keyboard.conf")" $'# mine\nlayout = us,vn  # work\nfuture-key = 1' "comments and unknown keys stay"
  settings set dock.autohide false >/dev/null
  settings set launcher.hidden '["a b"]' >/dev/null
  assert_eq "$(jq -c . "$linked/shell.json")" \
    '{"mine":{"a":[1,2]},"dock":{"pinned":["web"],"autohide":false},"launcher":{"hidden":["a b"]}}' "unknown JSON keys and order stay"
  [[ -L $CONFIG/keyboard.conf && -L $CONFIG/shell.json ]] || fail "a symlink was replaced"
  assert_eq "$(ls -l "$linked/shell.json" | cut -c1-10)" "-rw-------" "file mode"
  assert_contains "$(settings get --json dock.autohide)" "$CONFIG/shell.json" "the link, not its target, is shown"

  # Page reset: only this page's keys, a backup, and the link still a link.
  local before
  before=$(cat "$linked/shell.json")
  assert_cmd_fails "a page reset needs confirmation" settings reset --page appearance
  assert_eq "$(cat "$linked/shell.json")" "$before" "shell.json without confirmation"
  settings reset --yes --page appearance >/dev/null
  assert_eq "$(jq -c . "$linked/shell.json")" '{"mine":{"a":[1,2]},"launcher":{"hidden":["a b"]}}' "page reset"
  assert_eq "$(cat "$CONFIG"/shell.json.bak.*)" "$before" "page reset backup"
  [[ -L $CONFIG/shell.json ]] || fail "reset replaced a symlink"
  settings reset keyboard.layout >/dev/null
  assert_eq "$(cat "$linked/keyboard.conf")" $'# mine\nfuture-key = 1' "single reset"
  assert_eq "$(settings reset --yes --page keyboard)" "no changes" "nothing left to reset"
}

part_validation() {
  begin validation
  local bad revision status
  while IFS='|' read -r key bad; do
    assert_cmd_fails "$key rejects '$bad'" settings set "$key" "$bad"
  done <<'ROWS'
keyboard.layout|us"; os.exit()
mouse.speed|1.5
keyboard.repeat-rate|7.5
dock.pinned|["a", 1]
appearance.theme|../tom-dark
appearance.accent|crimson
appearance.menu-bar-background|yes
apps.terminal|bad terminal
time.clock-format|
ROWS
  assert_cmd_fails "an unknown key is rejected" settings set dock.nope 1
  assert_eq "$(find "$TOM_TARGET_ROOT" -type f)" "" "rejected values write nothing"

  # A file with a typo is reported and never overwritten.
  mkdir -p "$CONFIG"
  echo '{oops' >"$CONFIG/shell.json"
  assert_cmd_fails "invalid JSON is reported" settings get dock.autohide
  assert_cmd_fails "invalid JSON is not overwritten" settings set dock.autohide true
  assert_eq "$(cat "$CONFIG/shell.json")" '{oops' "shell.json with a typo"
  assert_eq "$(settings list --json | jq -r '.settings[] | select(.key == "dock.autohide") | .error')" \
    "shell.json is not valid JSON" "list reports the typo"

  # Optimistic locking: a stale revision fails with its own status.
  echo '{}' >"$CONFIG/shell.json"
  revision=$(settings get --json dock.autohide | jq -r .revision)
  settings set --if-revision "$revision" dock.autohide true >/dev/null
  status=0
  settings set --if-revision "$revision" dock.autohide false 2>/dev/null || status=$?
  assert_eq "$status" 3 "status for a stale revision"
  assert_eq "$(settings get dock.autohide)" true "the newer value stays"
}

part_hyprland() {
  begin hyprland
  settings set keyboard.layout us,vn >/dev/null
  settings set mouse.speed -0.3 >/dev/null
  settings set touchpad.tap-to-click false >/dev/null
  settings set displays.scale 1.5 >/dev/null
  local lua
  lua=$(command -v luajit || command -v lua || true)
  if [[ -n $lua ]]; then
    assert_eq "$("$lua" - "$FRAGMENT" <<'LUA'
tom = {}
hl = {
  config = function(c)
    local i = c.input
    print(i.kb_layout, i.kb_variant == "", i.sensitivity, i.touchpad.tap_to_click, i.natural_scroll)
  end,
}
dofile(arg[1])
print(tom.display_scale)
LUA
)" $'us,vn\ttrue\t-0.3\tfalse\tnil\n1.5' "Hyprland fragment holds only what was set"
  else
    assert_contains "$(cat "$FRAGMENT")" 'kb_layout = "us,vn"' "Hyprland fragment"
    skip "fragment behaviour" "no Lua interpreter"
  fi

  # Hand edits: a bad value stops apply, but not the repair of another key.
  echo 'layout = QQ' >"$CONFIG/keyboard.conf"
  assert_cmd_fails "apply reports an invalid value" settings apply
  assert_contains "$(cat "$FRAGMENT")" '"us,vn"' "fragment after a failed apply"
  settings set keyboard.repeat-rate 30 2>/dev/null >/dev/null
  assert_not_contains "$(cat "$FRAGMENT")" QQ "fragment"
  printf 'layout = de\nsuper-position = alt\n' >"$CONFIG/keyboard.conf"
  settings apply >/dev/null
  assert_contains "$(cat "$FRAGMENT")" 'kb_layout = "de"' "applied fragment"
  assert_contains "$(cat "$CURRENT/keyboard/hyprland.lua")" config.hypr.super "applied keyboard fragment"

  # Fonts replace those of the theme until they are reset.
  settings set appearance.mono-font "Maple Mono" >/dev/null
  assert_contains "$(cat "$CURRENT/theme/foot.ini")" "font=Maple Mono:" "the font reaches the terminal"
  assert_eq "$(cat "$CONFIG/fonts.conf")" "mono = Maple Mono" "fonts.conf"
  assert_cmd_fails "a bad font name is rejected" settings set appearance.font 'x;y'
  settings reset appearance.mono-font >/dev/null
  assert_contains "$(cat "$CURRENT/theme/foot.ini")" "font=FantasqueSansM Nerd Font Mono:" "and back"
  settings set apps.terminal test-term >/dev/null
  assert_eq "$(jq -r .terminal "$CONFIG/shell.json")" "test-term" "chosen terminal is stored"
  settings reset apps.terminal >/dev/null
  settings reset --yes --page keyboard >/dev/null
  assert_not_contains "$(cat "$CURRENT/keyboard/hyprland.lua")" altwin "keyboard fragment after reset"
}

part_appearance() {
  begin appearance
  local shipped token
  shipped=$(cat "$PROJECT_ROOT"/themes/*/theme.json)
  settings set appearance.style sleek >/dev/null
  assert_eq "$(settings get appearance.theme) $(settings get appearance.mode)" "tom-light light" "the style's theme"
  settings set appearance.mode dark >/dev/null
  assert_eq "$(cat "$CONFIG/theme")" tom-dark "dark mode selects the counterpart"

  settings set appearance.accent "#4A7FC1" >/dev/null
  settings set appearance.cursor-size 48 >/dev/null
  token=$CONFIG/themes/tom-dark-custom/theme.json
  assert_eq "$(jq -c '[.id, .cursor.size]' "$token")" '["tom-dark-custom",48]' "the user's copy of the theme"
  assert_eq "$(jq -c '[.colors.accent, .colors.accent_foreground]' "$CURRENT/theme/theme.json")" '["#4a7fc1","#000000"]' "the accent of every theme"
  assert_eq "$(cat "$PROJECT_ROOT"/themes/*/theme.json)" "$shipped" "shipped themes"
  assert_contains "$(cat "$CURRENT/theme/gtk.css")" "#4a7fc1" "generated GTK colors"
  settings reset appearance.accent >/dev/null
  assert_eq "$(jq -c '[.colors, .cursor.size]' "$CURRENT/theme/theme.json")" \
    "$(jq -c '[.colors, 48]' "$PROJECT_ROOT/themes/tom-dark/theme.json")" "accent reset"
  assert_eq "$(settings get appearance.accent)" auto "no color of its own by default"

  # Wherever the accent shows, a chosen one replaces that of the theme.
  local old new
  old=$(jq -r '.colors.accent[1:]' "$PROJECT_ROOT/themes/tom-dark/theme.json")
  for new in green orange "#c46a9f"; do
    settings set appearance.accent "$new" >/dev/null
    if grep -rqiF "$old" "$CURRENT/theme/theme.json" "$CURRENT/theme/gtk.css" "$CURRENT/theme/qt6ct-colors.conf"; then fail "$new: the theme's accent is left"; fi
    assert_eq "$(jq -r '.colors | (.accent != .selection) and (.selection != .background)' "$CURRENT/theme/theme.json")" true "$new: selection stays neutral"
  done
  settings set appearance.accent green >/dev/null
  assert_eq "$(jq -r .colors.accent "$CURRENT/theme/theme.json")" "#82c974" "green on dark"
  settings set appearance.mode light >/dev/null
  assert_eq "$(jq -r .colors.accent "$CURRENT/theme/theme.json")" "#2b7030" "green on light"
  settings set appearance.mode dark >/dev/null
  settings reset appearance.accent >/dev/null
  assert_eq "$("$PROJECT_ROOT/bin/tom" theme apply --dry-run)" "no changes" "settings and tom theme agree"

  # The menu bar background lives in shell.json; off by default clears its surface
  # while keeping blur for its popups.
  settings set appearance.style sleek >/dev/null
  assert_eq "$(settings get appearance.menu-bar-background)" false "the menu bar is clear by default"
  assert_eq "$(jq -c '[.source.effects.menu_bar_background, .material.bar.opacity, .material.bar.blur]' "$CURRENT/style/skin.json")" \
    '[false,0,false]' "the default bar has no material"
  bar_rule=$(grep -F 'namespace = "^tom-bar$"' "$CURRENT/style/hyprland.lua")
  assert_contains "$bar_rule" 'blur_popups = true' "the default bar's popups keep blur"
  assert_not_contains "$bar_rule" 'blur = true' "and its surface stays clear"
  settings set appearance.menu-bar-background true >/dev/null
  assert_eq "$(jq -c '.appearance.menu_bar_background' "$CONFIG/shell.json")" true "the menu bar background is stored in shell.json"
  assert_eq "$(jq -c '[.source.effects.menu_bar_background, .material.bar.blur]' "$CURRENT/style/skin.json")" '[true,true]' "on brings the bar back"
  bar_rule=$(grep -F 'namespace = "^tom-bar$"' "$CURRENT/style/hyprland.lua")
  assert_contains "$bar_rule" 'blur = true, blur_popups = true' "and its surface and popup blur rule"
  assert_contains "$(cat "$CURRENT/style/hyprland.lua")" 'namespace = "^tom-dock$"' "while the dock keeps its blur"
  settings reset appearance.menu-bar-background >/dev/null
  assert_eq "$(settings get appearance.menu-bar-background)" false "reset returns to the clear default"

  settings reset --yes --page appearance >/dev/null
  assert_eq "$(jq -r .id "$CURRENT/style/style.json") $(jq -r .id "$CURRENT/theme/theme.json")" "classic tom-dark" "appearance reset"
  assert_file "$token"
}

# Fixed default skin: Shape/Effects controls are gone, tokens are fixed.
part_shape() {
  begin shape
  local skin=$CURRENT/style/skin.json lua=$CURRENT/style/hyprland.lua key
  while IFS= read -r key; do
    assert_cmd_fails "$key is no longer a setting" settings get "$key"
  done <<'KEYS'
appearance.roundness
appearance.radius.window
appearance.radius.panel
appearance.radius.control
appearance.radius.dock
appearance.transparency
appearance.blur
appearance.shadows
appearance.motion
KEYS
  "$PROJECT_ROOT/bin/tom" theme apply >/dev/null
  assert_eq "$(jq -c '[.radius.window, .radius.panel, .radius.control, .radius.dock]' "$skin")" \
    '[14,14,8,18]' "fixed default radii"
  assert_eq "$(jq -c '[.source.effects.transparency, .source.effects.blur, .source.effects.shadows, .source.effects.motion]' "$skin")" \
    '[true,true,true,"full"]' "fixed selective glass and motion"
  assert_eq "$(jq -c '[.material.bar.blur, .material.panel.blur, .material.dock.blur]' "$skin")" \
    '[false,true,true]' "selective glass stays on floating layers, and the bar is clear by default"
  assert_contains "$(cat "$lua")" "rounding = 14" "Hyprland follows the fixed corners"
  assert_contains "$(cat "$lua")" "border_size = 0" "Hyprland windows are borderless"
  assert_contains "$(cat "$lua")" "blur = { enabled = true }" "selective glass reaches Hyprland"
  assert_eq "$(settings get appearance.mode) $(settings get appearance.accent) $(settings get appearance.menu-bar-background)" \
    "dark auto false" "Light/Dark, accent and the menu bar stay"
  assert_eq "$(jq -r '.appearance | keys | join(",")' "$CONFIG/shell.json" 2>/dev/null || true)" "" "no shape or effects keys are written"
}

part_show() {
  begin show
  mkdir -p "$TMP/bin"
  # Answers like the shell: the page it opened.
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >"%s/ipc"\n[ -n "$TOM_NO_SHELL" ] && exit 1\necho page\n' "$TMP" >"$TMP/bin/quickshell"
  chmod +x "$TMP/bin/quickshell"
  export PATH="$TMP/bin:$PATH"
  assert_eq "$(settings show scale)" "settings: page" "show with an alias"
  assert_eq "$(cat "$TMP/ipc")" "ipc -p $PROJECT_ROOT/shell call shell settings scale" "deep link"
  assert_cmd_fails "an unknown page is rejected" settings show nope
  assert_cmd_fails "show reports a missing shell" env TOM_NO_SHELL=1 "$PROJECT_ROOT/bin/tom" settings show
}

parts=(static defaults linked validation hyprland appearance shape show)
pids=()
for part in "${parts[@]}"; do
  ("part_$part") >"$TMP/$part.out" 2>&1 &
  pids+=($!)
done
failed=0
for i in "${!parts[@]}"; do
  wait "${pids[i]}" || failed=1
  cat "$TMP/${parts[i]}.out"
done
((!failed)) || fail "settings engine"
pass "s0-settings-engine"
