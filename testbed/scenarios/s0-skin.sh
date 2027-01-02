#!/bin/bash
# S0 (skin) — how style, theme and the user's choices become one skin: the
# renderer and the shell agree on every value, damaged input is ignored, and
# text stays readable on see-through surfaces.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
unset XDG_CONFIG_HOME XDG_STATE_HOME TOM_THEMES_DIR TOM_STYLES_DIR
export HOME="$TMP/home" TOM_TARGET_ROOT=""
mkdir -p "$HOME/.config/tom"
CURRENT="$HOME/.local/state/tom/current/style"

tom() {
  "$PROJECT_ROOT/bin/tom" "$@"
}

# --- styles are looks -----------------------------------------------------------
# Where things are and what they do are the same in every style; only colors,
# see-through surfaces, depth, corners and pace differ.
structure='{layout, size: .tokens.size, move: .tokens.motion.move, window: (.window | del(.shadow, .blur))}'
assert_eq "$(jq -S "$structure" styles/classic/style.json)" "$(jq -S "$structure" styles/sleek/style.json)" "the styles have the same structure"
assert_eq "$(jq -c '[.tokens.radius, .tokens.transparency, .tokens.opacity, .window.border]' styles/classic/style.json)" \
  "$(jq -c '[.tokens.radius, .tokens.transparency, .tokens.opacity, .window.border]' styles/sleek/style.json)" "and share the fixed default skin"
assert_eq "$(jq -c '[.layout.dock.enabled, .layout.dock.launcher, .layout.launcher]' styles/classic/style.json)" '[true,"after-first","grid"]' "and it is the expected one"

# --- both resolvers, over every style, theme and a table of choices -----------
cases=(
  '{}'
  '{"roundness": 0}'
  '{"roundness": 50}'
  '{"roundness": 130}'
  '{"roundness": 200}'
  '{"radius": {"control": 12}}'
  '{"roundness": 0, "radius": {"window": 10, "dock": 32}}'
  '{"radius": {"window": 0, "panel": 0, "control": 0, "dock": 0}}'
  '{"radius": {"panel": 7, "control": 5, "dock": 15}}'
  '{"transparency": false}'
  '{"transparency": true, "blur": true, "shadows": true}'
  '{"blur": false, "motion": "reduced"}'
  '{"motion": "none"}'
  '{"roundness": 201, "radius": {"window": 33, "panel": -1, "control": 1.5, "corner": 3}, "blur": "yes", "motion": "fast"}'
  '{"roundness": "100", "radius": [1], "shadows": 1}'
  '{"transparency": true, "blur": true, "menu_bar_background": false}'
  '{"menu_bar_background": false}'
  '{"menu_bar_background": true}'
  '{"menu_bar_background": "no"}'
  '{"glass": 0}'
  '{"glass": 100}'
  '{"glass": 250}'
  '{"glass": "50"}'
)
(
  export TOM_ROOT=$PROJECT_ROOT
  source lib/tom/common.sh
  source lib/tom/theme-files.sh
  source lib/tom/theme-render.sh
  TOM_WORK_DIR=$TMP/work
  mkdir "$TOM_WORK_DIR" "$TMP/skins"
  for style in classic sleek; do
    for theme in tom-dark tom-light; do
      for index in "${!cases[@]}"; do
        printf '{"appearance": %s}\n' "${cases[index]}" >"$TMP/user.json"
        tom_skin_resolve "themes/$theme/theme.json" "styles/$style/style.json" "$TMP/user.json" \
          "$TMP/skins/$style.$theme.$index.json"
      done
    done
  done
  # Without a file, and with one that is not JSON, the style decides.
  echo '{oops' >"$TMP/user.json"
  for user in "" "$TMP/user.json"; do
    tom_skin_resolve themes/tom-dark/theme.json styles/classic/style.json "$user" "$TMP/plain.json"
    cmp -s "$TMP/plain.json" "$TMP/skins/classic.tom-dark.0.json" || exit 1
  done
) || fail "the renderer resolves every case"
pass "the renderer resolves every case, and ignores a missing or broken shell.json"

printf '%s\n' "${cases[@]}" >"$TMP/cases"
node - "$PROJECT_ROOT" "$TMP" <<'JS' || fail "shell and renderer disagree"
const fs = require("fs"), assert = require("assert")
const [root, tmp] = process.argv.slice(2)
const Skin = require(root + "/shell/models/SkinModel.js")
const cases = fs.readFileSync(tmp + "/cases", "utf8").trim().split("\n").map(line => JSON.parse(line))
const read = name => fs.readFileSync(`${tmp}/skins/${name}.json`, "utf8")
// A shell.json object as the settings that Settings would preview.
const changes = own => {
  const result = {}
  for (const [key, value] of Object.entries(own)) {
    if (key === "radius" && !Array.isArray(value)) for (const [group, px] of Object.entries(value)) result["appearance.radius." + group] = px
    else result["appearance." + key] = value
  }
  return result
}

for (const style of ["classic", "sleek"]) for (const theme of ["tom-dark", "tom-light"]) cases.forEach((own, index) => {
  const name = `${style}.${theme}.${index}`, text = read(name)
  assert.deepEqual(Skin.resolve(text, {}, false), JSON.parse(text), name + ": the file as it is")
  assert.deepEqual(Skin.resolve(read(`${style}.${theme}.0`), changes(own), false), JSON.parse(text), name + ": the same choices as a preview")
  const { radius } = JSON.parse(text)
  for (const [role, px] of Object.entries(radius)) assert(role === "pill" || px >= 0 && px <= 64, `${name}: ${role} is ${px}`)
})

const radius = own => Skin.resolve("", changes(own), false).radius
assert.deepEqual(radius({}), { window: 14, panel: 14, card: 10, menu: 12, control: 8, field: 8, item: 6, badge: 5, dock: 18, icon: 0.225, pill: true })
const defaults = radius({})
assert.ok(defaults.dock <= 18 && defaults.window <= 14 && defaults.panel <= 14 && defaults.menu <= 12 && defaults.card <= 10,
  "the default corners stay restrained")
assert.equal(defaults.menu, defaults.item + 6, "the menu radius is its row radius plus the popup padding")
assert.ok(defaults.panel > defaults.card && defaults.card > defaults.item && defaults.field > defaults.item,
  "outer surfaces are rounder than the rows inside them")
const square = radius({ roundness: 0 })
assert(Object.values(square).every(value => !value), "0 is square everywhere")
const own = radius({ radius: { control: 12 } })
assert.deepEqual([own.control, own.field, own.item, own.badge, own.window], [12, 12, 9, 8, 14], "a group keeps its proportions")
assert.equal(radius({ roundness: 200 }).window, 28)

// The built-in values are the classic style. Damage costs only the damaged part.
assert.deepEqual(Skin.resolve("", {}, false), JSON.parse(read("classic.tom-dark.0")), "no file")
for (const text of ["", "{", "[]", "null", "7", '{"source": 3, "layout": []}', '{"radius": {"window": 99}}'])
  assert.deepEqual(Skin.resolve(text, {}, false), Skin.resolve("", {}, false), text)
const damaged = JSON.parse(read("sleek.tom-light.0"))
damaged.layout.bar.start = "menu"
damaged.source.shape.base.window = "big"
damaged.future = { a: 1 }
const repaired = Skin.resolve(JSON.stringify(damaged), {}, false)
assert.deepEqual([repaired.layout.bar.start, repaired.radius.window, repaired.layout.launcher], [["menu", "app-menu"], 14, "grid"])
assert.equal(repaired.future, undefined)

// The fixed default layout still describes the single default desktop.
assert.deepEqual(Skin.DEFAULTS.layout, JSON.parse(read("classic.tom-dark.0")).layout)

// Taking an override back, and drawing on the CPU.
const with10 = JSON.stringify(Object.assign(JSON.parse(read("sleek.tom-light.6"))))
assert.equal(Skin.resolve(with10, { "appearance.radius.window": null }, false).radius.window, 0)
const plain = Skin.resolve(read("sleek.tom-light.0"), {}, true)
assert.deepEqual([plain.material.bar, plain.window.shadow, plain.motion], [{ opacity: 0, blur: false }, false, { move: false, fast: 0, normal: 0, slow: 0 }])
const clearBar = Skin.resolve(read("sleek.tom-light.0"), { "appearance.menu-bar-background": false }, false)
assert.deepEqual([clearBar.source.effects.menu_bar_background, clearBar.material.bar], [false, { opacity: 0, blur: false }])
const defaultBar = JSON.parse(read("sleek.tom-light.0"))
assert.deepEqual([defaultBar.source.effects.menu_bar_background, defaultBar.material.bar], [false, { opacity: 0, blur: false }], "the menu bar is clear by default")
const shownBar = Skin.resolve(read("sleek.tom-light.0"), { "appearance.menu-bar-background": true }, false)
assert.deepEqual([shownBar.source.effects.menu_bar_background, shownBar.material.bar], [true, { opacity: 0.62, blur: true }], "an explicit true brings the bar back")
const glassy = JSON.parse(read("sleek.tom-light.20"))
assert.ok(glassy.material.panel.opacity > JSON.parse(read("sleek.tom-light.0")).material.panel.opacity && glassy.glass === 100, "glass changes the material")
assert.equal(JSON.parse(read("sleek.tom-light.19")).glass, 0)
assert.equal(JSON.parse(read("sleek.tom-light.21")).glass, 50, "out-of-range glass falls back")
JS
pass "the shell and the renderer agree on ${#cases[@]} cases in every style and theme"

# --- text on see-through surfaces, over the default wallpapers -----------
python3 - "$TMP" <<'PY' || fail "contrast on see-through surfaces"
import json, sys

def rgb(color):
    return [int(color[i:i + 2], 16) / 255 for i in (1, 3, 5)]

def luminance(parts):
    parts = [p / 12.92 if p <= 0.04045 else ((p + 0.055) / 1.055) ** 2.4 for p in parts]
    return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]

walls = {
    "tom-light": ("#e2e6ea", "#f5f6f8"),
    "tom-dark": ("#191b1f", "#25292f"),
}
for style in ("classic", "sleek"):
    for name in ("tom-dark", "tom-light"):
        theme = json.load(open(f"themes/{name}/theme.json"))["colors"]
        material = json.load(open(f"{sys.argv[1]}/skins/{style}.{name}.10.json"))["material"]
        for part, surface in (("bar", "surface"), ("panel", "surface_raised"), ("dock", "surface")):
            alpha = material[part]["opacity"]
            assert alpha < 1, (style, part)
            for wallpaper in walls[name]:
                back = luminance([alpha * c + (1 - alpha) * w for c, w in zip(rgb(theme[surface]), rgb(wallpaper))])
                # Panels hold longer texts, secondary ones too.
                for text in ("foreground", "muted") if part == "panel" else ("foreground",):
                    front = luminance(rgb(theme[text]))
                    ratio = (max(front, back) + 0.05) / (min(front, back) + 0.05)
                    assert ratio >= 4.5, f"{style} {name}: {text} on {part} over {wallpaper} is {ratio:.2f}"
PY
pass "text on see-through surfaces keeps its contrast"

# --- the files a session reads --------------------------------------------------
tom style set sleek >/dev/null
rules=$(grep -c 'hl.layer_rule' "$CURRENT/hyprland.lua")
assert_eq "$rules" "3" "blur rules for the clear bar's popups, the dock and the panels"
bar_rule=$(grep -F 'namespace = "^tom-bar$"' "$CURRENT/hyprland.lua")
assert_contains "$bar_rule" 'blur_popups = true' "the clear bar still blurs its popups"
assert_not_contains "$bar_rule" 'blur = true' "the clear bar surface itself is not blurred"
echo '{"appearance": {"roundness": 0, "blur": false, "motion": "none", "radius": {"dock": 9}}, "terminal": "foot"}' >"$HOME/.config/tom/shell.json"
tom theme apply >/dev/null
out=$(cat "$CURRENT/hyprland.lua")
assert_contains "$out" "rounding = 0," "roundness reaches the windows"
assert_contains "$out" "blur = { enabled = false }" "blur reaches the windows"
assert_contains "$out" "animations = { enabled = false }" "motion reaches the windows"
assert_not_contains "$out" "layer_rule" "without blur"
assert_eq "$(jq -c '[.radius.panel, .radius.dock, .material.bar.opacity]' "$CURRENT/skin.json")" "[0,9,0]" "skin.json has the user's choices"
tom style set classic >/dev/null
assert_eq "$(jq -c '[.style, .radius.panel, .radius.dock]' "$CURRENT/skin.json")" '["classic",0,9]' "they survive a change of style"
assert_eq "$(tom theme apply --dry-run)" "no changes" "a second run"
[[ ! -e $CURRENT/chr""ome.lua ]] || fail "title-bar loader is not generated"
OLD_TITLEBAR="chr""ome"
jq -e --arg old "$OLD_TITLEBAR" 'has($old) | not' "$CURRENT/skin.json" >/dev/null || fail "skin.json has no custom title-bar options"
rm "$HOME/.config/tom/shell.json"
echo '{"appearance": {"transparency": true, "blur": true, "menu_bar_background": true}}' >"$HOME/.config/tom/shell.json"
tom theme apply >/dev/null
assert_eq "$(jq -c '[.source.effects.menu_bar_background, .material.bar.opacity, .material.bar.blur]' "$CURRENT/skin.json")" \
  '[true,0.62,true]' "an explicit background restores the bar material"
assert_eq "$(grep -c 'hl.layer_rule' "$CURRENT/hyprland.lua")" "3" "with its blur rule, alongside the dock and panels"
bar_rule=$(grep -F 'namespace = "^tom-bar$"' "$CURRENT/hyprland.lua")
assert_contains "$bar_rule" 'blur = true, blur_popups = true' "the bar asks for surface and popup blur when it has a background"
rm "$HOME/.config/tom/shell.json"
tom theme apply >/dev/null
assert_eq "$(jq -c '[.source.effects.menu_bar_background, .material.bar.opacity, .material.bar.blur]' "$CURRENT/skin.json")" \
  '[false,0,false]' "removing it returns to the clear default"
bar_rule=$(grep -F 'namespace = "^tom-bar$"' "$CURRENT/hyprland.lua")
assert_contains "$bar_rule" 'blur_popups = true' "removing it keeps popup blur"
assert_not_contains "$bar_rule" 'blur = true' "and clears the bar surface blur"

# --- a style in the older form ---------------------------------------------------
mkdir -p "$TMP/styles/older" "$TMP/styles/broken"
jq 'del(.tokens, .layout.search, .layout.notifications, .layout.dock.launcher, .layout.dock.indicator)
  | .id = "older" | .window.rounding = "none"
  | .components = ["bar", "menu", "search", "notification-center"]' \
  styles/sleek/style.json >"$TMP/styles/older/style.json"
TOM_STYLES_DIR="$TMP/styles" tom style set older >/dev/null
assert_eq "$(jq -c '[.radius.window, .radius.pill, .layout.search.position, .layout.notifications.center]' "$CURRENT/skin.json")" \
  '[0,false,"upper","panel"]' "an older style keeps its meaning"
assert_eq "$(jq -r .layout.dock.launcher "$CURRENT/skin.json")" "after-first" "an older style gets the default launcher position"
jq '.window.rounding = "theme"' "$TMP/styles/older/style.json" >"$TMP/new.json" && mv "$TMP/new.json" "$TMP/styles/older/style.json"
TOM_STYLES_DIR="$TMP/styles" tom style set older >/dev/null
assert_eq "$(jq -c '.radius | [.window, .control, .dock]' "$CURRENT/skin.json")" \
  "$(jq -c '.geometry | [.radius, .radius_small, .radius_large]' themes/tom-light/theme.json)" "and takes its radii from the theme"
assert_eq "$(jq -c '.radius | [.window, .panel, .card, .menu, .control, .field, .item, .badge, .dock]' "$CURRENT/skin.json")" \
  '[14,14,10,12,8,8,6,5,18]' "and derives concentric roles for a style without radius tokens"

for change in '.tokens.roundness = 300' '.tokens.radius.window = 65' '.tokens.opacity.bar = 0.1' '.tokens.corner = 1' ".${OLD_TITLEBAR} = {}"; do
  jq ".id = \"broken\" | $change" styles/sleek/style.json >"$TMP/styles/broken/style.json"
  if TOM_STYLES_DIR="$TMP/styles" tom style set broken >/dev/null 2>&1; then fail "accepted $change"; fi
done
pass "a style with values out of range is refused"

echo
echo "Skin checks passed."
