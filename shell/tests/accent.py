"""The accent is focused: enabled switches, keyboard focus, links and primary
actions. Selection and hover use neutral fills. After orange, blue leaves no
orange in the running shell.
Usage: accent.py <repository> <temporary directory> [<screenshot directory>]
"""

import json

from PySide6.QtCore import QPoint, Qt
from PySide6.QtTest import QTest

import harness
from harness import check, finish, js, name, names, panels, search, shoot, tom, wait

BLUE = "#5b9bff"
ORANGE = "#f0a050"

INK = """(function all(item, found) {
  if (!item.visible) return found;
  if ((item.text !== undefined && typeof item.text === 'string' && item.text.length > 0) || item.paths !== undefined) {
    found.push([item.opacity, item.color.a]);
  }
  for (var i = 0; i < item.children.length; i++) all(item.children[i], found);
  return found;
})(contentItem, [])"""


def panel(surface):
    return next((w for w in panels() if name(w) == "tom-" + surface), None)


def set_accent(value, expected):
    tom("settings", "set", "appearance.accent", value)
    check(wait(lambda: js("theme.colors.accent") == expected, 10), f"the accent becomes {expected}")


ROWS = """(function all(item, found) {
  if (!item.visible) return found;
  if (item.entry !== undefined && item.entry && item.highlighted !== undefined && item.enabled === true && item.width > 0) {
    var at = item.mapToItem(null, item.width / 2, item.height / 2);
    found.push([String(item.entry.title || ""), at.x, at.y]);
  }
  for (var i = 0; i < item.children.length; i++) all(item.children[i], found);
  return found;
})(contentItem, [])"""

TOGGLE = """(function all(item) {
  if (!item.visible) return null;
  if (item.on === true && item.idleColor !== undefined && item.radius !== undefined && item.height === 26) return item;
  for (var i = 0; i < item.children.length; i++) { var found = all(item.children[i]); if (found) return found }
  return null;
})(contentItem)"""


def colored(window, color):
    """How much of a window is drawn in a color."""
    picture = window.grabWindow()
    return sum(picture.pixelColor(x, y).name() == color for x in range(0, picture.width(), 2) for y in range(0, picture.height(), 2))


def check_pixels(label, others):
    # What is drawn, in windows without color choices or app icons.
    js("welcome.open()")
    check(wait(lambda: any(w.title() == "Welcome to Tom" for w in panels())), f"{label}: Welcome opens")
    js("settings.open('sound')")
    check(wait(lambda: any(w.title() == "Settings" for w in panels())), f"{label}: Settings opens")
    QTest.qWait(300)
    accent = js("theme.colors.accent")
    for title in ("Welcome to Tom", "Settings"):
        window = next(w for w in panels() if w.title() == title)
        check(colored(window, accent) > 20, f"{label}: {title} is drawn with the accent")
        check(all(colored(window, other) == 0 for other in others), f"{label}: and has nothing of another accent")
        shoot(f"accent-{label}-pixels")
    js("settings.close()")
    js("welcome.close()")
    QTest.qWait(60)


def check_pieces(label):
    accent = js("theme.colors.accent")
    selection = js("theme.colors.selection")
    check(accent not in ("", None) and selection not in ("", None, accent), f"{label}: accent and selection are set")

    # menu: selected row fills with selection, focus ring uses accent, hover selects.
    js("surfaces.open('menu', null)")
    check(wait(lambda: "tom-menu" in names()), f"{label}: the menu opens")
    menu = panel("menu")
    check(wait(lambda: search(menu, "item.objectName === 'menu-panel'", "item.selected") is not None), f"{label}: menu is ready")
    row = search(menu, "item.highlighted === true && item.border !== undefined && item.color !== undefined && item.entry !== undefined",
                 "[String(item.color), item.border.width]")
    check(row is not None and row[0] == selection and row[1] == 0,
          f"{label}: the selected menu row uses the neutral selection fill and no border: {row}")
    wait(lambda: len({row[2] for row in js(ROWS, menu)}) > 1, 2)
    rows = js(ROWS, menu)
    target = next((item for item in rows[1:] if item[0] and item[1] == item[1]), None)
    if target:
        QTest.mouseMove(menu, QPoint(int(target[1]), int(target[2])))
        QTest.qWait(80)
        hovered = search(menu, "item.highlighted === true && item.entry !== undefined && item.color !== undefined",
                         "[String(item.entry.title || ''), String(item.color)]")
        check(hovered == [target[0], selection], f"{label}: hovering a menu row paints it with the accent selection: {hovered}")
    shoot(f"accent-{label}-menu")
    QTest.keyClick(menu, Qt.Key.Key_Escape)
    QTest.qWait(60)
    check(js("surfaces.current") == "", f"{label}: Escape closes the menu")

    # settings: an on toggle and its focus ring use the accent.
    tom("settings", "set", "appearance.menu-bar-background", "true")
    check(wait(lambda: js("skin.barBackground") is True), f"{label}: a toggle can be on for the accent check")
    js("settings.open('appearance')")
    check(wait(lambda: any(w.title() == "Settings" for w in panels())), f"{label}: Settings opens")
    QTest.qWait(200)
    settings = next(w for w in panels() if w.title() == "Settings")
    check(wait(lambda: search(settings, "item.on === true && item.idleColor !== undefined && item.height === 26", "String(item.color)") == accent),
          f"{label}: an on toggle is filled with the accent")
    focused = search(settings, "item.on === true && item.idleColor !== undefined && item.height === 26",
                     "(item.forceActiveFocus(), [String(item.color), String(item.border.color), item.border.width])")
    check(focused == [accent, accent, 1], f"{label}: its focus ring is a thin accent line: {focused}")
    # a text field's focus ring is the accent too.
    field = search(settings, "item.objectName === 'settings-search'", "(item.forceActiveFocus(), [String(item.border.color), item.border.width])")
    check(field[1] == 1 and field[0] in (None, accent), f"{label}: focus rings use the accent: {field}")
    shoot(f"accent-{label}-settings")
    js("settings.close()")
    QTest.qWait(60)
    tom("settings", "reset", "appearance.menu-bar-background")
    check(wait(lambda: js("skin.barBackground") is False), f"{label}: the menu bar returns to the clear default")

    # dock indicator: the active app's mark is the accent.
    dock = panel("dock")
    if dock:
        mark = search(dock, "item.objectName === 'dock-mark' && item.visible && item.active", "String(item.color)")
        check(mark == js("theme.colors.foreground"), f"{label}: the active dock indicator uses the neutral foreground: {mark}")
        # Hover uses a quiet neutral wash, never the accent.
        spot = search(dock, "item.objectName === 'dock-web'", "item.mapToItem(null, item.width / 2, item.height / 2)")
        if spot:
            hover = search(dock, "item.objectName === 'dock-web'", "String(item.hoverColor)")
            check(hover != accent, f"{label}: hover is neutral: {hover}")
            QTest.mouseMove(dock, QPoint(2, 2))


check(js("theme.id") == "tom-dark" and js("theme.colors.accent") == BLUE, "the default accent is blue")
check(js("theme.colors.accent_foreground") == "#ffffff", "the default blue has white on-accent")
check_pieces("blue")
check_pixels("blue", [ORANGE])

# --- the menu bar background ------------------------------------------------------
bar = panel("bar")
check(js("skin.barBackground") is False and js("skin.material.bar.opacity") == 0
      and js("skin.material.bar.blur") is False, "the menu bar is clear by default")
check(wait(lambda: search(bar, "item.objectName === 'bar-surface'", "item.color.a") == 0, 5),
      "the bar surface is transparent")
tom("settings", "set", "appearance.menu-bar-background", "true")
check(wait(lambda: js("skin.barBackground") is True and js("skin.material.bar.opacity") > 0
           and js("skin.material.bar.blur") is True, 10), "turning the menu bar background on gives it material and blur")
check(wait(lambda: search(bar, "item.objectName === 'bar-surface'", "item.color.a") > 0, 5),
      "and its surface is drawn again")
tom("settings", "set", "appearance.menu-bar-background", "false")
check(wait(lambda: js("skin.barBackground") is False and js("skin.material.bar.opacity") == 0
           and js("skin.material.bar.blur") is False, 10), "turning the menu bar background off clears its material and blur")
surface = search(bar, "item.objectName === 'bar-surface'", "[item.color.a, item.border.width, item.visible]")
check(surface == [0, 0, True], f"the bar has no border and keeps its items: {surface}")
probe = search(bar, "item.objectName === 'workspace-1'",
               "JSON.stringify([item.activeColor.a, item.activeColor.r, item.activeColor.g, item.activeColor.b,"
               " String(item.shell.theme.colors.accent), String(item.shell.theme.mode)])")
active = None
if probe:
    alpha, red, green, blue, accent_hex, mode = json.loads(probe)
    active = (abs(alpha - (0.10 if mode == "light" else 0.16)) < 0.01
              and abs(red - green) < 0.01 and abs(green - blue) < 0.01)
check(active is True, f"the active workspace uses a quiet neutral pill: {probe}")
ink = js(INK, bar)
check(len(ink) >= 4 and all(opacity > 0.5 and alpha > 0.5 for opacity, alpha in ink),
      f"text, icons and workspaces stay readable: {len(ink)} items")
shoot("accent-menu-bar-clear")
tom("settings", "set", "appearance.menu-bar-background", "true")
check(wait(lambda: js("skin.barBackground") is True and js("skin.material.bar.opacity") > 0, 10),
      "turning the background back on restores the bar")
check(wait(lambda: search(bar, "item.objectName === 'bar-surface'", "item.color.a") > 0, 5),
      "and its surface is drawn again")

set_accent("orange", ORANGE)
check_pieces("orange")
check_pixels("orange", [BLUE])
colors = js("JSON.stringify(theme.colors)")
check(BLUE not in colors, "no blue is left in the palette after choosing orange")

set_accent("blue", BLUE)
check(js("theme.colors.accent_foreground") == "#ffffff", "blue keeps white on-accent")
colors = js("JSON.stringify(theme.colors)")
check(ORANGE not in colors and "#a85207" not in colors, "blue leaves no orange in the palette")
check_pieces("blue-after-orange")

finish()
