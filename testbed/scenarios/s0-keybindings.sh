#!/bin/bash
# S0 (keybindings) — the action model, presets, the user's changes, generated
# bindings and the cheat sheet. The parts use separate target roots, so they
# run at the same time.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

unset XDG_CONFIG_HOME XDG_STATE_HOME TOM_KEYBINDINGS_FILE HYPRLAND_INSTANCE_SIGNATURE
export HOME=/home/ada
MODEL="$PROJECT_ROOT/config/hypr/keybindings.json"

keyboard() {
  "$PROJECT_ROOT/bin/tom" keyboard "$@"
}

begin() { # <part>
  export TOM_TARGET_ROOT="$TMP/$1.root"
  CONFIG="$TOM_TARGET_ROOT/home/ada/.config/tom"
  FRAGMENT="$TOM_TARGET_ROOT/home/ada/.local/state/tom/current/keybindings/hyprland.lua"
  mkdir -p "$TOM_TARGET_ROOT"
}

change() { # <line>...
  mkdir -p "$CONFIG/keybindings"
  printf '%s\n' "$@" >"$CONFIG/keybindings/my.conf"
}

rows() { # <title>: its shortcuts in the cheat sheet
  keyboard cheatsheet --json 2>/dev/null |
    jq -r --arg title "$1" '.groups[].rows[] | select(.title == $title) | .shortcuts | join(" ")'
}

# Every shipped action works; the tests need one that does not exist yet.
plan_action() { # <part>
  jq '.actions += [{id: "files.later", group: "files", title: "Later", modern: ["Super+F12"], classic: [], planned: "Not yet."}]' \
    "$PROJECT_ROOT/config/hypr/keybindings.json" >"$TMP/$1.json"
  export TOM_KEYBINDINGS_FILE="$TMP/$1.json"
}

part_static() {
  for file in "$PROJECT_ROOT"/bin/tom-keyboard-* "$PROJECT_ROOT"/lib/tom/key*.sh; do
    bash -n "$file"
  done
  if command -v shellcheck >/dev/null; then
    (cd "$PROJECT_ROOT/bin" && shellcheck -x --severity=warning tom-keyboard-*)
  fi

  assert_eq "$(jq -r '
    [.groups[].id] as $groups | [.presets[].id] as $presets
    | (.actions | group_by(.id)[] | select(length > 1) | "duplicate action \(.[0].id)"),
      (.actions[] | . as $action
        | (select(.id | test("^[a-z]+([.][a-z{][a-z}-]*)+$") | not) | "bad id \(.id)"),
          (select($groups | index([$action.group]) | not) | "no group for \(.id)"),
          ($presets[] | select($action[.] | type != "array") | "\($action.id) has no list for \(.)"))
  ' "$MODEL")" "" "the action model"
  # Presets have no conflicts of their own.
  begin static
  local preset
  for preset in modern classic; do
    assert_eq "$(keyboard cheatsheet --preset "$preset" 2>&1 >/dev/null)" "" "$preset has no conflicts"
    # Copy and paste must feel the same wherever the user comes from.
    assert_eq "$(keyboard cheatsheet --preset "$preset" --json |
      jq -c '[.groups[].rows[] | select(.title == ("Copy", "Paste", "Cut", "Undo", "Keyboard shortcuts")) | .shortcuts[0]]')" \
      '["Super+C","Super+V","Super+X","Super+Z","Super+/"]' "Super is Command in $preset"
  done
}

part_defaults() {
  begin defaults
  plan_action defaults
  assert_eq "$(keyboard show --json | jq -c '[."shortcut-preset", ."shortcut-preset-source", .applied]')" \
    '["modern","default",true]' "nothing is chosen at first"
  assert_eq "$(rows "Search and open apps") $(rows "Focus the window on the left") $(rows "Move the window left") $(rows "Close window") $(rows "Lock the screen")" \
    "Super+Space Alt+H Alt+Shift+H Super+Shift+W Super+Ctrl+Q" "modern shortcuts"
  assert_eq "$(rows "Go to workspace work") $(rows "Go to workspace random")" \
    "Alt+W Alt+R" "letter workspaces are the default"
  assert_eq "$(keyboard show --json | jq -r '."workspace-mode"')" "letters" "nothing is chosen at first"
  mkdir -p "$CONFIG"
  printf 'workspace-mode = numbers\n' >"$CONFIG/keyboard.conf"
  assert_eq "$(rows "Go to workspace 1–9") $(rows "Go to workspace work")" \
    "Alt+1–9 " "number workspaces replace letter workspaces"
  rm -f "$CONFIG/keyboard.conf"
  keyboard workspace-mode numbers >/dev/null
  assert_eq "$(keyboard show --json | jq -r '."workspace-mode"')" "numbers" "workspace mode command"
  assert_cmd_fails "an invalid workspace mode is rejected" keyboard workspace-mode vim
  keyboard workspace-mode letters >/dev/null
  assert_contains "$(keyboard cheatsheet)" "Later (not available yet)" "what is missing is said"

  keyboard apply >/dev/null
  assert_eq "$(cat "$FRAGMENT")" "$(cat "$PROJECT_ROOT/config/hypr/bindings.lua")" \
    "config/hypr/bindings.lua, the shipped copy of the modern preset"
  assert_eq "$(keyboard apply --dry-run)" "no changes" "a second apply"
  local bindings
  bindings=$(cat "$FRAGMENT")
  assert_contains "$bindings" 'tom.bind("SUPER + SHIFT + code:13", "screenshot.region"' "digits go by position"
  assert_contains "$bindings" 'tom.bind("SUPER + code:49", "window.next-same-app"' "the key above Tab goes by position"
  assert_contains "$bindings" '"sound.up", "Volume up", { repeating = true, locked = true })' "volume keys"
  assert_not_contains "$bindings" "files.later" "bindings"
  assert_not_contains "$bindings" "tab.next" "bindings"
}

part_presets() {
  begin presets
  mkdir -p "$CONFIG" "$TOM_TARGET_ROOT/home/ada/dotfiles"
  printf '# mine\nsuper-position = alt\n' >"$TOM_TARGET_ROOT/home/ada/dotfiles/keyboard.conf"
  ln -s ../../dotfiles/keyboard.conf "$CONFIG/keyboard.conf"
  assert_contains "$(keyboard preset --dry-run classic)" "create $FRAGMENT" "dry-run plan"
  [[ ! -e $FRAGMENT ]] || fail "a dry run wrote the bindings"
  keyboard preset classic >/dev/null
  [[ -L $CONFIG/keyboard.conf ]] || fail "keyboard.conf symlink was replaced"
  assert_eq "$(cat "$CONFIG/keyboard.conf")" $'# mine\nsuper-position = alt\nshortcut-preset = classic' "keyboard.conf"
  assert_contains "$(cat "$FRAGMENT")" 'tom.bind("ALT + H", "focus.left"' "classic vim move"
  assert_eq "$(rows "Full screen") $(rows "Focus the window above")" "Super+F Alt+K" "classic cheat sheet"
  assert_eq "$(keyboard super-position alt >/dev/null; keyboard show --json | jq -r '."shortcut-preset"')" classic \
    "the Super position leaves the preset alone"

  for bad in vim Modern ""; do
    assert_cmd_fails "preset '$bad' is rejected" keyboard preset "$bad"
  done
  assert_cmd_fails "a missing preset is rejected" keyboard preset
  echo "shortcut-preset = vim" >"$CONFIG/keyboard.conf"
  assert_cmd_fails "an invalid preset in the file is reported" keyboard apply
  assert_contains "$(cat "$FRAGMENT")" '"focus.left"' "the bindings after a failed apply"

  # The same through Settings.
  "$PROJECT_ROOT/bin/tom" settings set keyboard.shortcut-preset modern >/dev/null
  assert_eq "$(cat "$CONFIG/keyboard.conf")" "shortcut-preset = modern" "preset set by Settings"
  assert_contains "$(cat "$FRAGMENT")" 'tom.bind("SUPER + Left", "text.line-start"' "bindings after Settings"
  keyboard preset classic >/dev/null
  "$PROJECT_ROOT/bin/tom" settings reset keyboard.shortcut-preset >/dev/null
  assert_eq "$(keyboard show --json | jq -c '[."shortcut-preset", .applied]')" '["modern",true]' "reset by Settings"
}

part_changes() {
  begin changes
  local out
  change '# my keys' 'app.find = Super+Alt+K  super+d # comment' 'workspace.show.work = none' 'zoom.out = cmd+option+Minus'
  assert_cmd_fails "an unknown key name is rejected" keyboard apply
  change '# my keys' 'app.find = Super+Alt+K  super+d # comment' 'workspace.show.work = none' 'zoom.out = cmd+option+-'
  assert_contains "$(keyboard show)" "applied: no" "a changed file is noticed"
  out=$(keyboard apply 2>&1)
  assert_contains "$out" 'Super+D now does "Find", not "Show the desktop, or go back"' "warning"
  assert_contains "$(keyboard show)" "applied: yes" "the change is applied"
  assert_contains "$(cat "$FRAGMENT")" 'tom.bind("SUPER + D", "app.find"' "changed binding"
  assert_not_contains "$(cat "$FRAGMENT")" '"desktop.show"' "bindings"
  assert_not_contains "$(cat "$FRAGMENT")" '"workspace.show.work"' "bindings"
  assert_eq "$(rows Find) | $(rows "Zoom out") | $(rows "Go to workspace random")" \
    "Super+Alt+K Super+D | Super+Alt+- | Alt+R" "the cheat sheet shows the changes"
  assert_contains "$(keyboard cheatsheet --actions 2>/dev/null)" "desktop.show                 none" "actions without a key are listed"

  # Changes stay when the preset changes, and a later file wins.
  keyboard preset classic >/dev/null 2>&1
  assert_eq "$(rows Find)" "Super+Alt+K Super+D" "changes apply to every preset"
  echo 'app.find = Super+F9' >"$CONFIG/keybindings/z.conf"
  assert_eq "$(rows Find)" "Super+F9" "a later file wins"
  rm "$CONFIG/keybindings/z.conf"
  change 'app.find = Ctrl+F'
  assert_contains "$(keyboard apply 2>&1)" "Ctrl+F no longer reaches apps" "warning"

  # Nothing is written when any line is wrong, and every problem is named.
  local before
  before=$(cat "$FRAGMENT")
  plan_action broken
  change 'app.copy = C' 'no.such = Super+C' 'tab.next = Super+J' 'files.later = Super+J' 'words' 'app.cut =' \
    'app.undo = Super+Super+Z' 'open.files = Super+F7' 'open.browser = super+f7'
  out=$(keyboard apply 2>&1) && fail "a broken file was applied"
  for expected in 'my.conf:1: "C" needs Super' 'my.conf:2: unknown action: no.such' 'my.conf:3: tab.next belongs' \
    'my.conf:4: files.later does not exist yet' 'my.conf:5: expected' 'my.conf:6: give app.cut' \
    'my.conf:7: "Super+Super+Z" repeats' 'Super+F7 is used for both open.files and open.browser (my.conf:8, my.conf:9)'; do
    assert_contains "$out" "$expected" "problems"
  done
  assert_eq "$(cat "$FRAGMENT")" "$before" "bindings after a failed apply"
  assert_cmd_fails "the cheat sheet reports a broken file" keyboard cheatsheet
  assert_contains "$(keyboard show)" "applied: no" "show still works with a broken file"
}

part_docs() {
  begin cheatsheet_markdown
  local preset
  for preset in modern classic; do
    out=$(keyboard cheatsheet --markdown --preset "$preset")
    assert_contains "$out" "|" "$preset markdown cheatsheet table"
  done
}

part_reload() {
  # A real root, as in a session, with a stand-in for hyprctl.
  unset TOM_TARGET_ROOT
  export HOME="$TMP/session"
  mkdir -p "$HOME" "$TMP/bin"
  printf '#!/bin/sh\necho "$*" >>"%s/hyprctl"\n' "$TMP" >"$TMP/bin/hyprctl"
  chmod +x "$TMP/bin/hyprctl"
  export PATH="$TMP/bin:$PATH"
  keyboard preset classic >/dev/null
  [[ ! -e $TMP/hyprctl ]] || fail "Hyprland was reloaded outside a session"
  export HYPRLAND_INSTANCE_SIGNATURE=test
  keyboard preset modern >/dev/null
  assert_eq "$(cat "$TMP/hyprctl")" reload "a change reloads Hyprland once"
  keyboard preset modern >/dev/null
  keyboard preset --dry-run classic >/dev/null
  assert_eq "$(cat "$TMP/hyprctl")" reload "no change, no reload"
}

parts=(static defaults presets changes docs reload)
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
((!failed)) || fail "keybindings"
pass "s0-keybindings"
