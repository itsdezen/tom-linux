#!/bin/bash
# S0 (standalone windows) — Tom has no custom window decorations: no title-bar
# plugin/package, no title-bar loader/generator, no traffic-light previews or
# GTK CSS/layout, no window-menu surface, and `tom window` keeps the real
# window actions without title-bar commands. Hermetic: no compiler, network or
# Hyprland session.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
OLD="chr""ome"
OLD_BUTTONS="Chr""omeButtons.qml"

# --- no custom window decorations files or package integration -----------------
for path in \
  packages/tom-titlebars \
  "config/hypr/$OLD.lua" \
  "shell/ui/$OLD_BUTTONS" \
  shell/ui/WindowMenu.qml \
  shell/ui/WindowFrame.qml \
  themes/templates/gtk3.css.tpl \
  themes/templates/gtk4.css.tpl; do
  [[ ! -e $path ]] || fail "custom window decorations are still present: $path"
done
for list in install/tom-*.packages; do
  if grep -qE '(^|[[:space:]])tom-titlebars([[:space:]]|$)' "$list"; then
    fail "tom-titlebars is still in $list"
  fi
done
python3 - "$PROJECT_ROOT" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
assert not (root / "packages/tom-titlebars").exists()
for name in ("tom-platform-x86", "tom-platform-aarch64", "tom-platform-aarch64-apple"):
    data = json.loads((root / f"packages/{name}/recipe.json").read_text())
    assert "tom-titlebars" not in data["depends"], name
    pkgbuild = (root / f"packages/{name}/PKGBUILD").read_text()
    assert "tom-titlebars" not in pkgbuild, name
assert "check_titlebar_pair" not in (root / "lib/tom/repo_builder.py").read_text()
assert "tom-titlebars" not in (root / "packages/install-files.sh").read_text()
assert "tom-titlebars" not in (root / "lib/tom/repo_builder.py").read_text()
assert "WaylandWindowDecorations" not in (root / "lib/tom/choices.py").read_text()
hypr = (root / "config/hypr/hyprland.lua").read_text()
old_titlebar = "chr" + "ome"
assert ("config.hypr." + old_titlebar) not in hypr
print("ok - title-bar package, loader and integrations are gone")
PY
pass "no title-bar plugin/package, title-bar loader, traffic-light template or menu surface remains"

# --- Hyprland configuration loads without any plugin --------------------------
# Hyprland reads the configuration with Lua 5.5, where the variable of a for
# loop cannot be assigned. The Lua used here would not notice.
python3 - config/hypr/*.lua <<'PY'
import re, sys
bad = []
for path in sys.argv[1:]:
    lines = open(path).read().splitlines()
    for at, line in enumerate(lines):
        loop = re.match(r"^(\s*)for\s+(.+?)\s*(?:=|\bin\b)", line)
        if not loop:
            continue
        names = [n.strip() for n in loop.group(2).split(",")]
        for inner in lines[at + 1:]:
            if re.match(rf"^{loop.group(1)}end\b", inner):
                break
            for name in names:
                if re.match(rf"^\s*{re.escape(name)}\s*(,[^=]*)?=[^=]", inner):
                    bad.append(f"{path}:{at + 1}: {name}")
assert not bad, bad
PY
LUA=$(command -v luajit || command -v lua || true)
if [[ -n $LUA ]]; then
  mkdir -p "$TMP/home/.config" "$TMP/home/.local/state"
  cp -R config/hypr/user "$TMP/home/.config/hypr"
  cat >"$TMP/script.lua" <<'LUA'
local old = "chr" .. "ome"
print(tom[old] == nil)
for _, rule in ipairs(record.rules) do
  if rule.name and rule.name:match("titlebars") then error("title-bar rule loaded: " .. rule.name) end
end
print(#record.rules)
LUA
  out=$(env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
    HOME="$TMP/home" TOM_PATH="$PROJECT_ROOT" PATH="$TMP/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
    "$LUA" config/hypr/tests/hl.lua "$TMP/home/.config/hypr/hyprland.lua" "$TMP/script.lua" 2>&1) ||
    fail "Hyprland configuration failed without the title-bar loader: $out"
  assert_eq "$(printf '%s\n' "$out" | sed -n '1p')" "true" "no title-bar state is defined"
  [[ $(printf '%s\n' "$out" | sed -n '2p') =~ ^[0-9]+$ ]] || fail "default Hyprland rules load: $out"
  pass "Hyprland configuration loads without any title-bar plugin or rules"
else
  skip "configuration without the title-bar loader" "no Lua interpreter"
fi

# --- tom window: real window actions only ------------------------------------
WIN_HOME="$TMP/window-home"
WIN_BIN="$TMP/window-bin"
mkdir -p "$WIN_HOME/.config/tom" "$WIN_BIN" "$TMP/window-state"
program() { cat >"$WIN_BIN/$1" && chmod +x "$WIN_BIN/$1"; }
program hyprctl <<EOF2
#!/bin/bash
printf '%s\n' "\$*" >>"$TMP/window-state/hyprctl"
if [[ \${1:-} == activewindow ]]; then
  cat "$TMP/window-state/active"
  exit 0
fi
if [[ \${1:-} == clients ]]; then
  cat "$TMP/window-state/clients"
  exit 0
fi
if [[ \${1:-} == dispatch ]]; then
  [[ ! -e $TMP/window-state/refuse ]] || { echo "failed"; exit 1; }
  echo ok
  exit 0
fi
if [[ \${1:-} == reload ]]; then echo ok; exit 0; fi
exit 1
EOF2
printf '{"address":"0xabc123"}\n' >"$TMP/window-state/active"
printf '[{"address":"0xabc123","class":"foot"},{"address":"0xdef456","class":"org.example.App"}]\n' >"$TMP/window-state/clients"
win() {
  env HOME="$WIN_HOME" XDG_CONFIG_HOME="$WIN_HOME/.config" PATH="$WIN_BIN:$PATH" "$PROJECT_ROOT/bin/tom" window "$@"
}
last_dispatch() { tail -n 1 "$TMP/window-state/hyprctl"; }
: >"$TMP/window-state/hyprctl"
assert_eq "$(win close)" "" "close succeeds"
assert_eq "$(last_dispatch)" "dispatch hl.dsp.window.close({ window = \"address:0xabc123\" })" "close targets the active window address"
win minimize 0xDEF456 >/dev/null
assert_eq "$(last_dispatch)" "dispatch hl.dsp.window.move({ workspace = \"special:minimized\", follow = false, window = \"address:0xdef456\" })" "minimize normalizes and passes an address"
win maximize 0xabc123 >/dev/null
assert_eq "$(last_dispatch)" "dispatch hl.dsp.window.fullscreen({ mode = \"maximized\", window = \"address:0xabc123\" })" "maximize uses maximized fullscreen"
win fullscreen 0xabc123 >/dev/null
assert_eq "$(last_dispatch)" "dispatch hl.dsp.window.fullscreen({ mode = \"fullscreen\", window = \"address:0xabc123\" })" "full screen"
win float 0xabc123 >/dev/null
assert_eq "$(last_dispatch)" "dispatch hl.dsp.window.float({ action = \"toggle\", window = \"address:0xabc123\" })" "float toggles"
win pin 0xabc123 >/dev/null
assert_eq "$(last_dispatch)" "dispatch hl.dsp.window.pin({ window = \"address:0xabc123\" })" "pin every workspace"
win workspace 2 0xabc123 >/dev/null
assert_eq "$(last_dispatch)" "dispatch hl.dsp.window.move({ workspace = \"2\", follow = false, window = \"address:0xabc123\" })" "move to workspace"
win display DP-1 0xabc123 >/dev/null
assert_eq "$(last_dispatch)" "dispatch hl.dsp.window.move({ monitor = \"DP-1\", window = \"address:0xabc123\" })" "move to display"
win focus 0xdef456 >/dev/null
assert_eq "$(last_dispatch)" "dispatch hl.dsp.focus({ window = \"address:0xdef456\" })" "focus restores a minimized window"
win restore 0xdef456 >/dev/null
assert_eq "$(last_dispatch)" "dispatch hl.dsp.focus({ window = \"address:0xdef456\" })" "restore is focus"
for action in explode menu hide-titlebar no-bar; do
  assert_cmd_fails "the removed command $action is refused" \
    env HOME="$WIN_HOME" XDG_CONFIG_HOME="$WIN_HOME/.config" PATH="$WIN_BIN:$PATH" "$PROJECT_ROOT/bin/tom" window "$action"
done
assert_cmd_fails "a bad address is refused" env HOME="$WIN_HOME" XDG_CONFIG_HOME="$WIN_HOME/.config" PATH="$WIN_BIN:$PATH" "$PROJECT_ROOT/bin/tom" window close not-an-address
assert_cmd_fails "a bad workspace is refused" env HOME="$WIN_HOME" XDG_CONFIG_HOME="$WIN_HOME/.config" PATH="$WIN_BIN:$PATH" "$PROJECT_ROOT/bin/tom" window workspace 0 0xabc123
[[ ! -e "$WIN_HOME/.config/tom/$OLD.conf" ]] || fail "no title-bar.conf is written"
help=$(env HOME="$WIN_HOME" XDG_CONFIG_HOME="$WIN_HOME/.config" PATH="$WIN_BIN:$PATH" "$PROJECT_ROOT/bin/tom" window --help)
for gone in menu hide-titlebar no-bar; do
  assert_not_contains "$help" "$gone" "tom window --help"
done
touch "$TMP/window-state/refuse"
assert_cmd_fails "a refused dispatch is an error" env HOME="$WIN_HOME" XDG_CONFIG_HOME="$WIN_HOME/.config" PATH="$WIN_BIN:$PATH" "$PROJECT_ROOT/bin/tom" window close 0xabc123
pass "tom window keeps close/minimize/maximize/fullscreen/float/pin/move and has no title-bar commands"

printf '\nS0 standalone window checks passed.\n'
