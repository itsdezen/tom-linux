"""App icons: Tom's own in the accent, other apps' pictures in one shape; see harness.py.

Draws made-up pictures of each kind, since what an icon is, is judged by its pixels.
Usage: icons.py <repository> <temporary directory> [<screenshot directory>]
"""

import json

from PySide6.QtGui import QColor
from PySide6.QtQml import QQmlComponent
from PySide6.QtCore import QUrl
from PySide6.QtTest import QTest

from harness import SHOTS, TMP, check, engine, finish, js, quickshell, shell, tom, wait

SIZE = 64
# In a view box of 128, what each picture draws. No color of a theme is used.
INK = "#d03090"
TILES = {
    "square": f'<rect width="128" height="128" fill="{INK}"/>',
    "rounded": f'<rect width="128" height="128" rx="28" fill="{INK}"/>',
    "very-round": f'<rect width="128" height="128" rx="42" fill="{INK}"/>',
    "with-margin": f'<rect x="12" y="12" width="104" height="104" rx="24" fill="{INK}"/>',
    "with-shadow": f'<rect x="8" y="14" width="112" height="112" rx="26" fill="#000000" fill-opacity="0.25"/>'
                   f'<rect x="10" y="10" width="108" height="108" rx="24" fill="{INK}"/>',
}
LOGOS = {
    "disc": f'<circle cx="64" cy="64" r="62" fill="{INK}"/>',
    "ring": f'<path fill="{INK}" fill-rule="evenodd" d="M64 2A62 62 0 1 0 64 126A62 62 0 1 0 64 2ZM64 40A24 24 0 1 1 64 88A24 24 0 1 1 64 40Z"/>',
    "sheet": f'<rect x="22" y="4" width="84" height="120" rx="6" fill="{INK}"/>',
    "wide": f'<rect x="2" y="34" width="124" height="60" rx="10" fill="{INK}"/>',
    "frame": f'<path fill="{INK}" fill-rule="evenodd" d="M4 4H124V124H4ZM24 24V104H104V24Z"/>',
    "diamond": f'<path fill="{INK}" d="M64 0L128 64L64 128L0 64Z"/>',
    "small": f'<rect x="40" y="40" width="48" height="48" fill="{INK}"/>',
}
SYSTEM = {"tom-settings": "settings", "preferences-system": "settings", "tom-help": "help", "tom-welcome": "tom",
          "tom-catalog": "store", "foot": "terminal", "org.gnome.Nautilus": "folder", "system-file-manager": "folder"}

for label, body in (TILES | LOGOS).items():
    (TMP / f"{label}.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">{body}</svg>')
files = {label: str(TMP / f"{label}.svg") for label in TILES | LOGOS}
shown = [*files.values(), *SYSTEM, "no-such-icon"]

component = QQmlComponent(engine)
component.setData(f"""import QtQuick
import "ui"
Window {{
  id: root
  property var shell
  property var icons: []
  property real side: {SIZE}
  width: 1000; height: 300; visible: true
  color: "#000000"
  Flow {{
    anchors.fill: parent
    spacing: 10
    Repeater {{
      model: root.icons
      AppIcon {{ required property string modelData; shell: root.shell; icon: modelData; name: "Zed"; size: root.side }}
    }}
  }}
}}""".encode(), QUrl.fromLocalFile(str(js("Quickshell.shellDir")) + "/icons-test.qml"))
window = component.createWithInitialProperties({"shell": shell, "icons": shown})
check(window is not None, "the icons load " + component.errorString())

FACTS = """(function() {
  var flow = contentItem.children[0], found = {}
  for (var i = 0; i < flow.children.length; i++) {
    var icon = flow.children[i]
    if (icon.objectName !== "app-icon") continue
    var part = {}
    ;(function all(item) {
      if (item.objectName) part[item.objectName] = { visible: item.visible, x: item.mapToItem(icon, 0, 0).x, y: item.mapToItem(icon, 0, 0).y,
        width: item.width, height: item.height, radius: item.radius === undefined ? -1 : item.radius, color: String(item.color), name: item.name || "" }
      for (var n = 0; n < item.children.length; n++) all(item.children[n])
    })(icon)
    part.known = icon.art !== null
    part.full = icon.full
    part.at = [icon.x, icon.y]
    found[icon.icon] = part
  }
  return JSON.stringify(found)
})()"""
facts = lambda: json.loads(js(FACTS, window))
check(wait(lambda: all(facts()[path]["known"] for path in files.values())), "every picture is looked at")


def pixel(picture, part, x, y):
    """The color at a place given as shares of an icon."""
    ratio = picture.width() / window.width()
    return picture.pixelColor(int((part["at"][0] + x * window.property("side")) * ratio), int((part["at"][1] + y * window.property("side")) * ratio))


EDGES = [(0.5, 0.02), (0.5, 0.97), (0.02, 0.5), (0.97, 0.5)]


def look(label):
    QTest.qWait(250)
    side, all_facts, picture = window.property("side"), facts(), window.grabWindow()
    if SHOTS:
        picture.save(str(SHOTS / f"icons-{label}.png"))
    raised, share = QColor(js("theme.colors.surface_raised")), js("skin.radius.icon")
    for name in TILES:
        part = all_facts[files[name]]
        shape, art = part["app-icon-shape"], part["app-icon-image"]
        check(part["full"] and not part["app-icon-tile"]["visible"], f"{label}: {name} is a tile and gets no other behind it")
        check([shape[k] for k in ("x", "y", "width", "height")] == [0, 0, side, side] and abs(shape["radius"] - side * share) < 0.01,
              f"{label}: {name} has the size and corners of every icon")
        check(art["x"] <= 0 and art["y"] <= 0 and art["x"] + art["width"] >= side and art["y"] + art["height"] >= side and art["width"] <= side * 1.5,
              f"{label}: {name} fills it: {art['x']:.1f} {art['width']:.1f}")
        check(all(pixel(picture, part, *spot) == QColor(INK) for spot in EDGES), f"{label}: {name} reaches every edge")
        # Just inside the common corner, where a rounder picture would leave a gap.
        cut = share * 0.293 + 0.035
        check(all(pixel(picture, part, x, y) == QColor(INK) for x in (cut, 1 - cut) for y in (cut, 1 - cut)), f"{label}: {name} fills the corners")
    for name in LOGOS:
        part = all_facts[files[name]]
        tile, art = part["app-icon-tile"], part["app-icon-image"]
        check(not part["full"] and tile["visible"] and tile["width"] == tile["height"] == side and abs(tile["radius"] - side * share) < 0.01,
              f"{label}: {name} lies on a tile of the same size and corners")
        check(abs(art["width"] - side * 0.72) < 0.01 and abs(art["x"] - side * 0.14) < 0.01, f"{label}: {name} has room around it")
        check(all(pixel(picture, part, *spot) == raised for spot in ((0.5, 0.08), (0.5, 0.92), (0.08, 0.5), (0.92, 0.5))), f"{label}: which shows the tile")
    ink = js("theme.colors.foreground")
    for name, glyph in SYSTEM.items():
        part = all_facts[name]
        drawn = part["app-icon-glyph"]
        check(drawn["visible"] and drawn["name"] == glyph and drawn["color"] == ink and part["app-icon-tile"]["visible"] and not part["app-icon-shape"]["visible"],
              f"{label}: {name} is drawn as a neutral monochrome glyph")
        spots = {pixel(picture, part, x / 32, y / 32).name() for x in range(4, 29) for y in range(4, 29)}
        check(ink in spots, f"{label}: {name} shows it")
    check(not any(all_facts[path]["app-icon-glyph"]["visible"] for path in files.values()), f"{label}: other apps are never recolored")
    lost = all_facts["no-such-icon"]
    check(lost["app-icon-tile"]["visible"] and not lost["app-icon-shape"]["visible"] and not lost["app-icon-glyph"]["visible"], f"{label}: an unknown icon is a letter on a tile")


look("dark")
known = js("Object.keys(icons.known).length")
window.setProperty("side", 24)
look("small")
check(js("Object.keys(icons.known).length") == known == len(files), "each picture is looked at once, for every size")
window.setProperty("side", SIZE)
before = js("theme.colors.accent")
tom("settings", "set", "appearance.accent", "green")
check(wait(lambda: js("theme.colors.accent") != before), "another accent is chosen")
look("green")
tom("theme", "set", "tom-light")
check(wait(lambda: js("theme.mode") == "light"), "the light theme is chosen")
look("light")
for roundness in (0, 200):
    js(f"skin.preview('appearance.roundness', {roundness})")
    look(f"roundness-{roundness}")
js("skin.endPreview()")
window.close()
finish()
