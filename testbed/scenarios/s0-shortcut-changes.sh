#!/bin/bash
# S0 (shortcut changes) — tom keyboard list, bind and reset: which file is
# edited, conflicts, revisions, backups and links. Reading and generating are
# in s0-keybindings.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
unset XDG_CONFIG_HOME XDG_STATE_HOME TOM_KEYBINDINGS_FILE HYPRLAND_INSTANCE_SIGNATURE

keyboard() {
  "$PROJECT_ROOT/bin/tom" keyboard "$@"
}
begin() { # <part>: everything below happens inside its own root
  export HOME=/home/ada TOM_TARGET_ROOT="$TMP/$1.root"
  DIR="$TOM_TARGET_ROOT/home/ada/.config/tom/keybindings"
  FRAGMENT="$TOM_TARGET_ROOT/home/ada/.local/state/tom/current/keybindings/hyprland.lua"
  mkdir -p "$DIR"
}
keys() { # <action>
  keyboard list --json | jq -r --arg id "$1" '.actions[] | select(.id == $id) | .shortcuts | join(" ")'
}
revision() {
  keyboard list --json | jq -r .revision
}

# Every shipped action works; the tests need one that does not exist yet.
jq '.actions += [{id: "files.later", group: "files", title: "Later", modern: ["Super+F12"], classic: [], planned: "Not yet."}]' \
  "$PROJECT_ROOT/config/hypr/keybindings.json" >"$TMP/keybindings.json"
export TOM_KEYBINDINGS_FILE="$TMP/keybindings.json"

part_static() {
  local file
  for file in list bind reset; do bash -n "$PROJECT_ROOT/bin/tom-keyboard-$file"; done
  begin static
  assert_eq "$(keyboard list --json | jq -c '[.preset, .errors, .warnings, (.files | length), .files[0].exists, .files[0].linked_to]')" \
    '["modern",[],[],1,false,null]' "without files"
  assert_eq "$(keyboard list --json | jq -c '[.actions[] | select(.id == ("app.find", "tab.next", "files.later")) | [.id, .shortcuts, .default, .place, .lost]]')" \
    '[["app.find",["Super+F"],["Super+F"],null,[]],["tab.next",["Ctrl+Tab"],["Ctrl+Tab"],null,[]]]' "actions, without planned ones"
  assert_eq "$(keyboard list --json | jq -c '[.actions[] | select(.fixed) | .fixed] | unique')" \
    '["Belongs to the apps","Change it in the file"]' "what cannot be recorded says why"
  assert_eq "$(keyboard list)" "$(keyboard cheatsheet --actions)" "the text list"
}

part_bind() {
  begin bind
  local before
  assert_contains "$(keyboard bind --dry-run app.find Super+F9)" "create $DIR/settings.conf" "dry run"
  [[ ! -e $DIR/settings.conf && ! -e $FRAGMENT ]] || fail "a dry run wrote something"
  assert_eq "$(keyboard bind app.find super+f9 'cmd+option+k')" "app.find: Super+F9 Super+Alt+K" "usual spelling"
  assert_eq "$(grep -v '^#' "$DIR/settings.conf")" "app.find = Super+F9 Super+Alt+K" "the line in settings.conf"
  assert_contains "$(cat "$FRAGMENT")" 'tom.bind("SUPER + F9", "app.find"' "the generated bindings"
  keyboard bind app.find none >/dev/null
  assert_eq "$(keys app.find)" "" "an action without a key"
  keyboard bind zoom.out Super+= >/dev/null 2>&1
  assert_eq "$(keys zoom.out) | $(keys zoom.in)" "Super+= | Super+Plus" "a default gives way"
  assert_eq "$(keyboard list --json | jq -c '.actions[] | select(.id == "zoom.in") | .lost')" '[{"text":"Super+=","to":"Zoom out"}]' "and it is said who has it"

  # A line is changed where it is, and only that line.
  printf '# mine\napp.save = Super+F2   # keep\n\napp.copy = Super+C\n' >"$DIR/my.conf"
  printf 'app.save = Super+F3\n' >"$DIR/z.conf"
  keyboard bind app.save Super+F4 >/dev/null 2>&1
  assert_eq "$(cat "$DIR/z.conf")" "app.save = Super+F4" "the line that counts is changed"
  assert_eq "$(sed -n 2p "$DIR/my.conf")" "app.save = Super+F2   # keep" "the overridden one is not"
  : >"$DIR/z.conf"
  keyboard bind app.save Super+F5 >/dev/null 2>&1
  assert_eq "$(cat "$DIR/my.conf")" $'# mine\napp.save = Super+F5   # keep\n\napp.copy = Super+C' "comments and other lines stay"

  # A key of another line of the user is only taken on request.
  before=$(cat "$DIR"/*.conf "$FRAGMENT")
  assert_contains "$(keyboard bind app.undo Super+C Super+F6 2>&1 || true)" "Super+C is used for both app.copy and app.undo" "conflict"
  for wrong in "app.undo C" "app.undo Super+Nope" "app.undo Super+Super+Z" "no.such Super+F6" "tab.next Super+F6" "files.later Super+F6" \
    "app.undo" "app.undo Super+F6#x" "app=undo Super+F6"; do
    # shellcheck disable=SC2086 # words
    assert_cmd_fails "'$wrong' is rejected" keyboard bind $wrong
  done
  assert_eq "$(keyboard bind app.undo C 2>&1 || true)" 'tom: "C" needs Super, Ctrl or Alt, or it could not be typed any more' "a problem is named without a file"
  assert_eq "$(cat "$DIR"/*.conf "$FRAGMENT")" "$before" "nothing changed so far"
  keyboard bind app.copy Super+C Super+F8 >/dev/null 2>&1
  keyboard bind --replace app.undo Super+C Super+F6 >/dev/null 2>&1
  assert_eq "$(keys app.copy) | $(keys app.undo)" "Super+F8 | Super+C Super+F6" "--replace takes the key and leaves the rest"
  keyboard bind --replace app.cut Super+F8 >/dev/null 2>&1
  assert_contains "$(cat "$DIR/my.conf")" "app.copy = none" "an action can lose its last key"

  # A mistake in another line stops a change; the line itself can be repaired.
  echo 'app.print = P' >>"$DIR/my.conf"
  assert_contains "$(keyboard list --json | jq -r '.errors[]')" 'my.conf:5: "P" needs Super' "list still answers and names the mistake"
  assert_contains "$(keyboard bind app.open Super+F7 2>&1 || true)" "my.conf:5" "a change is refused"
  keyboard bind app.print Super+F7 >/dev/null 2>&1
  assert_eq "$(keyboard list --json | jq -c .errors) $(keys app.print)" "[] Super+F7" "a mistake is repaired in place"
}

part_revision() {
  begin revision
  local first status=0
  first=$(revision)
  keyboard bind --if-revision "$first" app.find Super+F9 >/dev/null
  [[ $(revision) != "$first" ]] || fail "the revision did not change"
  keyboard bind --if-revision "$first" app.find Super+F8 >/dev/null 2>&1 || status=$?
  assert_eq "$status $(keys app.find)" "3 Super+F9" "an old revision is refused"
  status=0
  keyboard reset --if-revision "$first" app.find >/dev/null 2>&1 || status=$?
  assert_eq "$status $(keys app.find)" "3 Super+F9" "by reset too"
  first=$(revision)
  keyboard preset classic >/dev/null 2>&1
  [[ $(revision) != "$first" ]] || fail "the preset is not part of the revision"
  first=$(revision)
  touch "$DIR/new.conf"
  [[ $(revision) != "$first" ]] || fail "a new file is not part of the revision"
  pass "the revision covers files and preset"
}

part_reset() {
  begin reset
  local before dotfiles="$TOM_TARGET_ROOT/home/ada/dotfiles"
  assert_eq "$(keyboard reset --all --yes)" "no changes" "nothing to reset"
  mkdir "$dotfiles"
  printf '# mine\napp.find = Super+F9\nnonsense\n' >"$dotfiles/keys"
  ln -s ../../../dotfiles/keys "$DIR/my.conf"
  assert_eq "$(keyboard list --json | jq -r '.files[0].linked_to')" "$DIR/../../../dotfiles/keys" "a link names its target"
  assert_cmd_fails "a mistake elsewhere stops a single reset" keyboard reset app.find
  assert_cmd_fails "without --yes nothing is removed" keyboard reset --all </dev/null
  assert_contains "$(keyboard reset --all --dry-run)" "update $DIR/../../../dotfiles/keys" "dry run"
  before=$(cat "$dotfiles/keys")
  assert_contains "$(keyboard reset --all --yes)" "  app.find = Super+F9" "removed lines are shown"
  [[ -L $DIR/my.conf ]] || fail "the link was replaced"
  assert_eq "$(cat "$dotfiles/keys")" "# mine" "comments stay"
  assert_eq "$(cat "$DIR"/my.conf.bak.*)" "$before" "the backup"
  assert_eq "$(keys app.find)" Super+F "the default is back, and the backup is not read"
  assert_eq "$(cat "$FRAGMENT")" "$(cat "$PROJECT_ROOT/config/hypr/bindings.lua")" "the generated bindings are the preset's"

  keyboard bind app.find Super+F9 >/dev/null
  echo 'app.find = Super+F8' >"$DIR/a.conf"
  keyboard bind app.save Super+F7 >/dev/null
  keyboard reset app.find >/dev/null
  assert_eq "$(keys app.find) $(keys app.save)" "Super+F Super+F7" "one action is reset in every file"
  assert_cmd_fails "an unknown action is rejected" keyboard reset no.such
  assert_cmd_fails "--all takes no action" keyboard reset --all app.find
  assert_cmd_fails "something must be named" keyboard reset
}

# The parts use separate roots, so they run at the same time.
parts=(static bind revision reset)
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
((!failed)) || fail "shortcut changes"
pass "s0-shortcut-changes"
