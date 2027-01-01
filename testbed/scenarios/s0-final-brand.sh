#!/bin/bash
# S0 (final brand) — the Tom mark in the shell is the selected final logo: the
# same shapes and outline as its SVG, drawn from one place on every surface
# that shows it, and, where PySide6 is available, five separate shapes at 16 px.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

command -v node >/dev/null || { skip "final brand" "node not found"; exit 0; }

assert_eq "$(jq -r '[.final_logo_selected, .selected_concept] | join(" ")' branding/exports/manifest.json)" \
  "true concept-paw-beans" "the selected logo"

TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "the Tom mark"
const assert = require("assert/strict")
const { readFileSync, readdirSync } = require("fs")
const root = process.env.TOM_ROOT, read = path => readFileSync(`${root}/${path}`, "utf8")
const { GLYPHS } = require(`${root}/shell/models/Glyphs.js`)

// Points along each closed shape. Only M, C and Z may occur.
function shapes(path) {
  assert.match(path, /^[MCZ\d\s.-]+$/)
  return path.split("Z").filter(part => part.trim()).map(part => {
    const numbers = part.match(/-?\d+(\.\d+)?/g).map(Number), points = []
    for (let i = 0; i + 7 < numbers.length; i += 6) {
      const [ax, ay, bx, by, cx, cy, dx, dy] = numbers.slice(i, i + 8)
      for (let t = 0; t < 1; t += 0.02) {
        const u = 1 - t, mix = (a, b, c, d) => u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d
        points.push([mix(ax, bx, cx, dx), mix(ay, by, cy, dy)])
      }
    }
    return points
  })
}
const box = points => {
  const x = points.map(p => p[0]), y = points.map(p => p[1])
  return { left: Math.min(...x), right: Math.max(...x), top: Math.min(...y), bottom: Math.max(...y) }
}
const far = (from, to) => Math.max(...from.map(p => Math.min(...to.map(q => Math.hypot(p[0] - q[0], p[1] - q[1])))))

const logo = [...read("branding/logo/concept-paw-beans.svg").matchAll(/ d="([^"]+)"/g)].flatMap(match => shapes(match[1]))
const mark = shapes(GLYPHS.tom.fill)
assert.equal(GLYPHS.tom.line, undefined, "the mark is solid")
assert.deepEqual([logo.length, mark.length], [5, 5], "four beans and the pad")

const edge = box(mark.flat()), from = box(logo.flat())
assert.ok(edge.left >= 0.5 && edge.top >= 0.5 && edge.right <= 15.5 && edge.bottom <= 15.5, "inside the grid")
assert.ok(Math.abs(edge.left + edge.right - 16) < 0.1 && Math.abs(edge.top + edge.bottom - 16) < 0.1, "centered")
const scale = (edge.right - edge.left) / (from.right - from.left)
logo.forEach((shape, index) => {
  const placed = shape.map(([x, y]) => [8 + (x - (from.left + from.right) / 2) * scale, 8 + (y - (from.top + from.bottom) / 2) * scale])
  const off = Math.max(far(placed, mark[index]), far(mark[index], placed))
  assert.ok(off < 0.1, `shape ${index} is ${off.toFixed(3)} of a pixel off the logo`)
})

// --- one drawing, on every surface with the mark ---
const files = ["shell", "styles"].flatMap(directory => readdirSync(`${root}/${directory}`, { recursive: true })
  .map(path => `${directory}/${path}`)).filter(path => /\.(qml|js|json)$/.test(path) && !path.includes("/tests/"))
for (const path of files) {
  const text = read(path)
  assert.ok(!/concept-(head|sitting|paw\b(?!-beans))/.test(text), `${path} names an old concept`)
  if (path !== "shell/models/Glyphs.js") assert.ok(!text.includes(GLYPHS.tom.fill.slice(0, 40)), `${path} copies the mark`)
}
for (const [path, use] of [["shell/ui/BarItems.qml", 'surface: "menu"; glyph: "tom"'], ["shell/welcome/WelcomeWindow.qml", 'name: "tom"'],
  ["shell/help/topics.json", '"glyph": "tom"'], ["shell/models/MenuModel.js", 'glyph: "tom"']]) assert.ok(read(path).includes(use), path)
for (const style of ["classic", "sleek"]) assert.ok(JSON.parse(read(`styles/${style}/style.json`)).layout.bar.start.includes("menu"), style)
EOL
pass "the mark has the outline of concept-paw-beans, and there is only one drawing of it"

PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "the mark at 16 px" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi
PYTHONDONTWRITEBYTECODE=1 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_SCALE_FACTOR=1 \
  "$PYTHON" - "$PROJECT_ROOT" <<'PY' || fail "the mark at 16 px"
import sys

from PySide6.QtCore import QUrl
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent
from PySide6.QtQuick import QQuickView
from PySide6.QtTest import QTest

app = QGuiApplication([])
view = QQuickView()
part = QQmlComponent(view.engine())
part.setData(b'''import QtQuick
import "shell/ui"
Rectangle { width: 16; height: 16; color: "black"; Glyph { name: "tom"; color: "white"; size: 16 } }''',
             QUrl.fromLocalFile(sys.argv[1] + "/probe.qml"))
item = part.create()
assert item, part.errorString()
view.setContent(QUrl(), part, item)
view.show()
QTest.qWait(200)
image = view.grabWindow()
size = image.width() // 16
lit = {(x, y) for x in range(16) for y in range(16)
       if image.pixelColor(x * size + size // 2, y * size + size // 2).lightness() > 127}
count, left = 0, set(lit)
while left:
    count, todo = count + 1, [left.pop()]
    while todo:
        x, y = todo.pop()
        for near in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if near in left:
                left.remove(near)
                todo.append(near)
print("\n".join("  # " + "".join("#" if (x, y) in lit else "." for x in range(16)) for y in range(16)))
assert count == 5, f"{count} shapes instead of 5"
PY
pass "four beans and the pad stay apart at 16 px"

pass "s0-final-brand"
