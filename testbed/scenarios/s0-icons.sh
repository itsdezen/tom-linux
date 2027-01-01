#!/bin/bash
# S0 (icons) — every Tom symbolic glyph is one solid filled shape, the Tom icon
# theme ships original solid app icons for Settings, Foot, Files and Tom's own
# apps through the tom-desktop package, and the shell draws those in the accent
# and gives every other app's icon the same shape.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

command -v node >/dev/null || { skip "icons" "node not found"; exit 0; }

# --- every symbolic glyph is solid and filled ---------------------------------
TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "all glyphs are solid and filled"
const assert = require("assert/strict")
const { GLYPHS } = require(`${process.env.TOM_ROOT}/shell/models/Glyphs.js`)
const names = Object.keys(GLYPHS)
assert.ok(names.length >= 60, `only ${names.length} glyphs`)
for (const name of names) {
  const glyph = GLYPHS[name]
  assert.deepEqual(Object.keys(glyph), ["fill"], `${name}: only one filled shape`)
  assert.match(glyph.fill, /^M[0-9 .MLCZ-]+$/, `${name}: closed polygon or bezier path`)
  assert.ok(glyph.fill.startsWith("M") && glyph.fill.endsWith("Z"), `${name}: closed shape`)
  assert.equal(glyph.line, undefined, `${name}: no outline style`)
  assert.equal(glyph.stroke, undefined, `${name}: no stroke style`)
}
EOL
grep -qF 'strokeWidth: -1' shell/ui/Glyph.qml || fail "Glyph draws fills only"
grep -qF 'fillColor: root.color' shell/ui/Glyph.qml || fail "Glyph uses the theme color"
if grep -qE 'strokeColor|strokeWidth:[[:space:]]*[0-9]|outline' shell/ui/Glyph.qml; then fail "Glyph must not draw outlines"; fi
pass "all symbolic glyphs are solid filled shapes"
# --- every glyph name referenced by the shell has a filled shape ---------------
TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "missing or blank glyph references"
const assert = require("assert/strict")
const fs = require("fs"), path = require("path")
const root = process.env.TOM_ROOT
const { GLYPHS } = require(`${root}/shell/models/Glyphs.js`)
const Status = require(`${root}/shell/models/StatusModel.js`)
const files = []
function walk(dir) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const file = path.join(dir, entry.name)
    if (entry.isDirectory()) { if (!["tests", "__pycache__"].includes(entry.name)) walk(path.join(dir, entry.name)) }
    else if (/\.(qml|js|json)$/.test(entry.name)) files.push(file)
  }
}
walk(`${root}/shell`)
function expression(text, at) {
  let out = "", depth = 0, quote = null, escaped = false
  for (let i = at; i < text.length; i++) {
    const c = text[i]
    if (quote) {
      out += c
      if (escaped) escaped = false
      else if (c === "\\") escaped = true
      else if (c === quote) quote = null
      continue
    }
    if (c === "\"" || c === "'") { quote = c; out += c; continue }
    if ("([{".includes(c)) { depth++; out += c; continue }
    if (")]}".includes(c)) { if (depth === 0) break; depth--; out += c; continue }
    if ((c === "," || c === ";") && depth === 0) break
    if (c === "\n" && depth === 0) break
    out += c
  }
  return out
}
function callArgs(text, at) {
  const args = []
  let current = "", depth = 0, quote = null, escaped = false
  for (let i = at; i < text.length; i++) {
    const c = text[i]
    if (quote) {
      current += c
      if (escaped) escaped = false
      else if (c === "\\") escaped = true
      else if (c === quote) quote = null
      continue
    }
    if (c === "\"" || c === "'") { quote = c; current += c; continue }
    if ("([{".includes(c)) depth++
    else if (")]}".includes(c)) {
      if (depth === 0 && c === ")") { args.push(current); break }
      depth--
    } else if (c === "," && depth === 0) { args.push(current); current = ""; continue }
    current += c
  }
  return args
}
function namesIn(text, expr) {
  const result = []
  for (const match of expr.matchAll(/["']([a-z][a-z0-9-]*)["']/g)) {
    const before = expr.slice(0, match.index).trim()
    if (/(===|!==|==|!=|indexOf\(|includes\(|match\(|startsWith\()$/.test(before)) continue
    if (match[1] === "true" || match[1] === "false" || match[1] === "null") continue
    result.push(match[1])
  }
  return result
}
const used = new Map()
function referenced(name, file, where) { if (!used.has(name)) used.set(name, `${file}: ${where}`) }
for (const file of files) {
  const text = fs.readFileSync(file, "utf8")
  const rel = path.relative(root, file)
  for (const match of text.matchAll(/(?<!["'\w.])glyph["']?\s*:\s*/g)) {
    const expr = expression(text, match.index + match[0].length)
    for (const name of namesIn(text, expr)) referenced(name, rel, expr.trim().slice(0, 80))
  }
  for (const match of text.matchAll(/\brow\(/g)) {
    const args = callArgs(text, match.index + match[0].length)
    if (args.length >= 3) for (const name of namesIn(text, args[2])) referenced(name, rel, args[2].trim())
  }
  for (const match of text.matchAll(/Glyph\s*\{/g)) {
    let depth = 1, i = match.index + match[0].length
    const start = i
    while (i < text.length && depth) { if (text[i] === "{") depth++; else if (text[i] === "}") depth--; i++ }
    const block = text.slice(start, i - 1)
    for (const nameMatch of block.matchAll(/\bname\s*:\s*/g)) {
      const expr = expression(block, nameMatch.index + nameMatch[0].length)
      for (const name of namesIn(block, expr)) referenced(name, rel, expr.trim().slice(0, 80))
    }
  }
}
// Glyphs returned by model helpers.
const Bluetooth = require(`${root}/shell/models/BluetoothModel.js`)
for (const [device, expected] of [
  [{ icon: "audio-headphones" }, "headphones"], [{ icon: "input-keyboard" }, "keyboard"],
  [{ icon: "input-mouse" }, "mouse"], [{ icon: "input-gaming" }, "gamepad"],
  [{ icon: "phone" }, "phone"], [{ icon: "computer" }, "display"], [{ icon: "other" }, "bluetooth"]
]) {
  const name = Bluetooth.glyph(device)
  assert.equal(name, expected)
  referenced(name, "shell/models/BluetoothModel.js", "glyph(device)")
}
const Icon = require(`${root}/shell/models/IconModel.js`)
for (const name of Object.values(Icon.SYSTEM)) referenced(name, "shell/models/IconModel.js", "SYSTEM")
for (const [fraction, charging, expected] of [
  [0, false, "battery-0"], [0.2, false, "battery-25"], [0.5, false, "battery-50"],
  [0.8, false, "battery-75"], [1, false, "battery-100"], [0.5, true, "battery-charging"]
]) {
  assert.equal(Status.batteryGlyph(fraction, charging), expected)
  referenced(expected, "shell/models/StatusModel.js", "batteryGlyph")
}
for (const required of ["airplane", "folder-download", "battery-0", "battery-25", "battery-50", "battery-75", "battery-100", "battery-charging", "input-source", "globe", "keyboard"]) {
  assert.ok(GLYPHS[required], `required glyph ${required} is missing`)
}
const missing = [...used.keys()].filter(name => !GLYPHS[name])
assert.deepEqual(missing, [], `glyph references without a shape: ${missing.map(name => `${name} (${used.get(name)})`).join("; ")}`)
for (const name of used.keys()) assert.ok(GLYPHS[name].fill.length > 20, `${name} is blank`)
console.log(`ok - ${used.size} referenced glyph names all have non-empty shapes`)
EOL
pass "every icon referenced across the shell has a glyph"


# --- which pictures are tiles already --------------------------------------------
TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "app icons are told apart by their pixels"
const assert = require("assert/strict")
const Icon = require(`${process.env.TOM_ROOT}/shell/models/IconModel.js`)
const N = Icon.SIDE
const draw = alpha => {
  const data = new Uint8ClampedArray(N * N * 4)
  for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) data[(y * N + x) * 4 + 3] = alpha((x + 0.5) / N, (y + 0.5) / N) * 255
  return Icon.measure(data, N)
}
// A square from a to b with corners of radius r, as shares of the picture.
const box = (a, b, r) => (x, y) => {
  if (x < a || y < a || x > b || y > b) return 0
  const dx = Math.max(a + r - x, x - b + r, 0), dy = Math.max(a + r - y, y - b + r, 0)
  return Math.hypot(dx, dy) <= r || !dx || !dy ? 1 : 0
}
for (const [a, b, r] of [[0, 1, 0], [0, 1, 0.1], [0, 1, 0.225], [0, 1, 0.33], [0.1, 0.9, 0.18], [0.18, 0.82, 0.1]]) {
  const art = draw(box(a, b, r))
  assert.equal(art.tile, true, `${a} ${b} ${r}`)
  assert.ok(Math.abs(art.x - a) < 0.03 && Math.abs(art.width - (b - a)) < 0.04)
  for (const radius of [0, 0.225, 0.45]) {
    const at = Icon.cover(art, radius)
    assert.ok(at.x + a * at.size <= 0.001 && at.x + b * at.size >= 0.999, "it covers the tile")
    assert.ok(Math.abs(at.x + (a + b) / 2 * at.size - 0.5) < 0.02, "and is centered")
    assert.ok(at.size * (b - a) < 1.25, "and little is cut off")
  }
}
assert.equal(draw(box(0, 1, 0.5)).tile, false, "a circle")
assert.equal(draw(box(0.25, 0.75, 0)).tile, false, "something small")
assert.equal(draw((x, y) => Math.abs(x - 0.5) + Math.abs(y - 0.5) < 0.5 ? 1 : 0).tile, false, "a diamond")
assert.equal(draw((x, y) => x > 0.2 && x < 0.8 ? 1 : 0).tile, false, "a sheet of paper")
assert.equal(draw((x, y) => Math.max(Math.abs(x - 0.5), Math.abs(y - 0.5)) > 0.3 ? 1 : 0).tile, false, "a frame")
assert.equal(draw(() => 0.3).tile, false, "a shadow alone")
assert.equal(draw(() => 0), null, "nothing yet")
const shadowed = draw((x, y) => Math.max(box(0.1, 0.9, 0.18)(x, y), 0.3))
assert.ok(shadowed.tile && Math.abs(shadowed.width - 0.8) < 0.04, "a shadow does not count")
assert.equal(Icon.glyph("glyph:bell"), "bell")
assert.equal(Icon.glyph("firefox"), "")
assert.equal(Icon.glyph("constructor"), "")
assert.equal(Icon.glyph(undefined), "")
EOL
pass "app icons are told apart by their pixels, not by name"

# --- the Tom icon theme --------------------------------------------------------
ICONS=branding/icons/Tom/scalable/apps
for name in tom-settings preferences-system tom-help tom-welcome tom-catalog tom \
  foot org.gnome.Nautilus system-file-manager; do
  assert_file "$PROJECT_ROOT/$ICONS/$name.svg"
done
assert_file "$PROJECT_ROOT/branding/icons/Tom/index.theme"
assert_file "$PROJECT_ROOT/branding/icons/README.md"

python3 - "$PROJECT_ROOT" <<'PY' || fail "the Tom icon theme is original, solid and self-contained"
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

root = Path(sys.argv[1])
theme = root / "branding/icons/Tom"
index = (theme / "index.theme").read_text(encoding="utf-8")
for needle in ("[Icon Theme]", "Name=Tom", "Inherits=Adwaita,hicolor", "Directories=scalable/apps",
               "[scalable/apps]", "Size=128", "Type=Scalable", "Context=Applications"):
    assert needle in index, f"index.theme missing {needle}"

allowed = {"#232a34", "#5aa2f7"}
for path in sorted((theme / "scalable/apps").glob("*.svg")):
    text = path.read_text(encoding="utf-8")
    assert "http" not in text.replace("http://www.w3.org/2000/svg", ""), f"{path.name}: external reference"
    tree = ET.fromstring(text)
    assert tree.tag.endswith("svg") and tree.attrib.get("viewBox") == "0 0 128 128", path.name
    fills = set()
    for element in tree.iter():
        tag = element.tag.rsplit("}", 1)[-1]
        assert tag in {"svg", "rect", "path", "circle", "polygon", "g"}, f"{path.name}: unexpected {tag}"
        for key in element.attrib:
            assert key not in {"stroke", "stroke-width", "stroke-linecap", "stroke-linejoin",
                               "style", "opacity", "fill-opacity", "filter", "href"}, f"{path.name}: {key}"
        if "fill" in element.attrib:
            assert re.fullmatch(r"#[0-9a-f]{6}", element.attrib["fill"]), f"{path.name}: non-solid fill"
            fills.add(element.attrib["fill"])
    assert fills == allowed, f"{path.name}: {sorted(fills)}"
PY
pass "the Tom icon theme is original, solid and self-contained"

# --- ownership and theme wiring ------------------------------------------------
python3 - <<'PY' || fail "Tom icons are installed and chosen"
import json
from pathlib import Path
for theme in ("tom-dark", "tom-light"):
    data = json.loads(Path(f"themes/{theme}/theme.json").read_text())
    assert data["icons"]["theme"] == "Tom", theme
desktop = Path("packages/tom-settings/tom-settings.desktop").read_text()
assert "Icon=tom-settings\n" in desktop
model = Path("shell/models/AppModel.js").read_text()
for icon in ("tom-settings", "tom-help", "tom-welcome", "tom-catalog"):
    assert f'"{icon}"' in model, icon
own = Path("shell/models/IconModel.js").read_text()
for path in Path("branding/icons/Tom/scalable/apps").glob("*.svg"):
    assert f'"{path.stem}"' in own, path.stem
PY
bash packages/install-files.sh tom "$TMP/tom" >/dev/null
bash packages/install-files.sh tom-desktop "$TMP/desktop" >/dev/null
assert_file "$TMP/desktop/usr/share/icons/Tom/index.theme"
assert_eq "$(cat "$TMP/desktop/usr/share/icons/Tom/scalable/apps/tom-settings.svg")" \
  "$(cat "$PROJECT_ROOT/$ICONS/tom-settings.svg")" "tom-desktop installs the Settings icon"
assert_eq "$(cat "$TMP/desktop/usr/share/icons/Tom/scalable/apps/foot.svg")" \
  "$(cat "$PROJECT_ROOT/$ICONS/foot.svg")" "tom-desktop installs the Foot icon"
assert_file "$TMP/tom/usr/share/tom/branding/icons/README.md"
pass "Tom icons are installed by tom-desktop and chosen by both themes"

# --- where PySide6 is available, every icon draws as a solid tile ---------------
PYTHON=${TOM_QML_PYTHON:-python3}
if "$PYTHON" -c 'import PySide6.QtSvg' 2>/dev/null; then
  PYTHONDONTWRITEBYTECODE=1 QT_QPA_PLATFORM=offscreen "$PYTHON" - "$PROJECT_ROOT" <<'PY' || fail "Tom icons draw"
import sys
from pathlib import Path

from PySide6.QtCore import Qt
from PySide6.QtGui import QColor, QGuiApplication, QImage, QPainter
from PySide6.QtSvg import QSvgRenderer

app = QGuiApplication([])
TILE, GLYPH = QColor("#232a34"), QColor("#5aa2f7")
for path in sorted(Path(sys.argv[1], "branding/icons/Tom/scalable/apps").glob("*.svg")):
    renderer = QSvgRenderer(str(path))
    assert renderer.isValid(), path.name
    image = QImage(128, 128, QImage.Format_ARGB32)
    image.fill(Qt.transparent)
    painter = QPainter(image)
    renderer.render(painter)
    painter.end()
    pixels = [image.pixelColor(x, y) for y in range(128) for x in range(128)]
    solid = sum(1 for pixel in pixels if pixel.alpha() == 255)
    assert solid > 5000, f"{path.name}: only {solid} solid pixels"
    assert sum(1 for pixel in pixels if pixel == GLYPH) > 200, f"{path.name}: no solid glyph"
    assert sum(1 for pixel in pixels if pixel == TILE) > 4000, f"{path.name}: no solid tile"
    assert image.pixelColor(0, 0).alpha() == 0, f"{path.name}: tile corners round"
PY
  pass "Tom icons render as solid tiles"

  S="$TMP/shell"
  mkdir -p "$S/home" "$S/bin" "$S/data/applications" "$S/run"
  for utility in gdbus systemd-inhibit hyprctl brightnessctl powerprofilesctl; do
    printf '#!/bin/sh\n' >"$S/bin/$utility"
    chmod +x "$S/bin/$utility"
  done
  [[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
    HOME="$S/home" XDG_DATA_HOME="$S/data" XDG_DATA_DIRS="$S/none" XDG_SESSION_ID=1 XDG_RUNTIME_DIR="$S/run" \
    TOM_PATH="$PROJECT_ROOT" PATH="$S/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
    "$PYTHON" shell/tests/icons.py "$PROJECT_ROOT" "$S" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} >"$TMP/icons.log" 2>&1 ||
    { cat "$TMP/icons.log"; fail "app icons in the running shell"; }
  cat "$TMP/icons.log"
  pass "system apps are neutral monochrome; every other icon has one size and shape, on one tile only"
else
  skip "Tom icons render as solid tiles" "needs a Python with PySide6, see TOM_QML_PYTHON"
fi

pass "s0-icons"
