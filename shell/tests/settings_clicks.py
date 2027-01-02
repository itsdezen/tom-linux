"""Choose settings the way a hand does: with a pointer that is not quite still,
in a small window, on rows that are half in sight."""

import json
import time

from PySide6.QtCore import QPoint, QPointF, Qt
from PySide6.QtGui import QGuiApplication, QWheelEvent
from PySide6.QtTest import QTest

import harness
from harness import HOME, check, finish, js, panels, shoot, wait

CONFIG = HOME / ".config/tom"
SKIN = HOME / ".local/state/tom/current/style/skin.json"
left, none = Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier
TOP = "item.mapToItem(null, 0, 0).y"
SCROLLER = "item.objectName === 'settings-page'"


def window():
    return next(w for w in panels() if w.title() == "Settings")


def search(condition, result):
    return harness.search(window(), condition, result)


def named(name):
    return f"item.objectName === '{name}'"


def idle():
    QTest.qWait(120)
    return wait(lambda: not js("settings.busy") and js("settings.reading !== null"), 20)


def turn(steps):
    """Turn the wheel over the middle of the page."""
    spot = search(SCROLLER, "item.mapToItem(null, item.width / 2, item.height / 2)")
    event = QWheelEvent(
        spot, spot, QPoint(0, 0), QPoint(0, int(steps * 120)), Qt.MouseButton.NoButton, none,
        Qt.ScrollPhase.NoScrollPhase, False)
    # A page scrolls by the time between the events.
    event.setTimestamp(int(time.monotonic() * 1000))
    QGuiApplication.sendEvent(window(), event)
    QTest.qWait(30)
    wait(lambda: not search(SCROLLER, "item.moving"))


def within(name):
    """How much of a control is inside the page, from 0 to 1."""
    top, bottom = search(SCROLLER, TOP), search(SCROLLER, "item.mapToItem(null, 0, item.height).y")
    y, height = search(named(name), TOP), search(named(name), "item.height")
    if y is None:
        return 0
    return max(0, min(y + height, bottom) - max(y, top)) / height


def bring(name):
    """Scroll as far as the page goes to have the control all in sight."""
    if within(name) < 1:
        middle = search(SCROLLER, "item.mapToItem(null, 0, item.height / 2).y")
        way = search(named(name), TOP) - middle
        search(SCROLLER, f"(item.contentY = Math.max(0, Math.min(item.contentY + {way}, item.contentHeight - item.height)), 1)")
        QTest.qWait(30)
    return within(name) == 1


def press(name):
    """A click whose pointer moves up through the control on the way."""
    spot = search(named(name), "item.mapToItem(null, item.width / 2, item.height - 3)").toPoint()
    way = min(int(search(named(name), "item.height")) - 6, 24)
    QTest.mouseMove(window(), spot)
    QTest.mousePress(window(), left, none, spot)
    for part in range(1, way + 1):
        QTest.mouseMove(window(), spot - QPoint(0, part))
    QTest.mouseRelease(window(), left, none, spot - QPoint(0, way))
    QTest.qWait(30)


def mine():
    return json.loads((CONFIG / "shell.json").read_text())


def value(key):
    return js(f"settings.data.settings.find(s => s.key === '{key}').value")


js("settings.open('appearance')")
check(wait(lambda: any(w.title() == "Settings" for w in panels())) and idle(), "Settings opens")
removed = js("""["appearance.roundness", "appearance.radius.window", "appearance.radius.panel",
  "appearance.radius.control", "appearance.radius.dock", "appearance.transparency",
  "appearance.blur", "appearance.shadows", "appearance.motion"]
  .filter(key => settings.registry.settings.some(s => s.key === key))""")
check(removed == [], f"Shape and Effects controls are gone: {removed}")

for width, height in ((640, 420), (900, 640), (1280, 760), (1280, 800)):
    size = f"{width}x{height}"
    window().resize(width, height)
    QTest.qWait(150)
    # The wheel turns the page, whatever is under it.
    before = search(SCROLLER, "item.contentY")
    fits = search(SCROLLER, "item.contentHeight <= item.height")
    turn(-2)
    after = search(SCROLLER, "item.contentY")
    check(fits and after == before or not fits and after > before, f"{size}: the wheel scrolls over the controls")
    # Every control of the page can be brought into sight and lies in its width.
    names = search(SCROLLER, "(function all(item) { var found = item.objectName && item.activeFocusOnTab ? [item.objectName] : [];"
                   " for (var i = 0; i < item.children.length; i++) if (item.children[i].visible) found = found.concat(all(item.children[i]));"
                   " return found })(item.contentItem).join('\\n')").split("\n")
    out = [name for name in names if search(named(name), "item.mapToItem(null, item.width, 0).x") > width]
    check(len(names) > 8 and not out, f"{size}: every control is inside the window: {out}")
    check(bring(names[-1]) and bring(names[0]), f"{size}: from the first to the last")
    shoot(f"settings-clicks-{size}")

# --- rows ---------------------------------------------------------------------
# Every control ends at the same edge, and a name alone is in the middle.
ROWS = """(function all(item) {
  if (!item.visible) return []
  if (item.item && item.item.key && item.wide !== undefined) {
    var control = item.children[4], name = item.children[2]
    return [[item.item.key, item.wide, item.width - control.x - control.width, control.width, control.x - name.x - name.width,
      item.detail ? 0 : name.y + name.height / 2 - item.height / 2]]
  }
  var found = []
  for (var i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i]))
  return found
})(item.contentItem)"""
for width in (640, 900, 1280):
    window().resize(width, 760)
    seen, off = 0, []
    for page in js("settings.registry.pages.map(p => p.id)"):
        js(f"settings.open('{page}')")
        search(named("settings-advanced"), "(item.Accessible.name.indexOf('Hide') < 0 && item.clicked(), true)")
        QTest.qWait(80)
        for key, wide, edge, size, gap, middle in search(SCROLLER, ROWS):
            seen += 1
            if abs(edge - 16) > 1 or size < 8 or not wide and (gap < 7 or abs(middle) > 1):
                off.append((key, edge, size, gap, middle))
    check(seen > 25 and not off, f"{width}: {seen} rows end at one edge with their names in the middle: {off[:3]}")

js("settings.open('appearance')")
window().resize(900, 640)
QTest.qWait(100)
check(search(named("settings-page-about"), "item.mapToItem(null, 0, item.height).y") <= 640, "every page is in sight in a new window")
QTest.qWait(100)

# --- the other choices --------------------------------------------------------
for name, key, wanted in (("appearance.accent=green", "accent", "green"), ("appearance.accent=orange", "accent", "orange")):
    check(bring(name), f"{name} is in reach")
    press(name)
    check(idle() and mine()["appearance"][key] == wanted, "and takes a click")
before = js("theme.colors.accent")
bring("appearance.accent=auto")
press("appearance.accent=auto")
check(idle() and value("appearance.accent") == "auto" and wait(lambda: js("theme.colors.accent") != before), "Automatic takes a click")
for mode in ("light", "dark"):
    check(bring("appearance.mode"), "the appearance popup is in reach")
    check(harness.click(window(), named("appearance.mode")), "and opens")
    QTest.qWait(80)
    target = named(f"appearance.mode={mode}")
    check(wait(lambda: search(target, "true"), 5), f"{mode} is in the popup")
    check(harness.click(window(), target), f"{mode} takes a click")
    check(idle() and wait(lambda: js("theme.mode") == mode), "and takes effect")
toggle = "item.on !== undefined && item.Accessible.name === 'Menu bar background'"
search(toggle, "(function() { for (var up = item; up; up = up.parent) if (up.revealLater) up.revealLater(item) })()")
QTest.qWait(80)
check(harness.click(window(), toggle), "the menu bar background toggle is in reach and takes a click")
check(idle() and mine()["appearance"]["menu_bar_background"] is True, "and is saved")
check(harness.click(window(), toggle), "and turns back off")
check(idle() and mine()["appearance"]["menu_bar_background"] is False, "with the toggle again")
js("settings.reset('appearance.menu-bar-background')")
check(idle() and "menu_bar_background" not in mine().get("appearance", {}), "and resets to its default")
battery = "item.on !== undefined && item.Accessible.name === 'Show battery percentage'"
search(battery, "(function() { for (var up = item; up; up = up.parent) if (up.revealLater) up.revealLater(item) })()")
QTest.qWait(80)
check(harness.click(window(), battery), "the battery percentage toggle is in reach and takes a click")
check(idle() and mine()["appearance"]["menu_bar_battery_percent"] is True, "and is saved")
js("settings.reset('appearance.menu-bar-battery-percent')")
check(idle() and "menu_bar_battery_percent" not in mine().get("appearance", {}), "and resets to hidden")

# --- what cannot be saved is said in sight ------------------------------------
bring("appearance.mode")
js("settings.set('appearance.mode', 'sepia')")
check(idle() and 0 < search(named("settings-error"), TOP) < 300, "a problem is said above the page, wherever it is scrolled to")
js("settings.open('appearance')")
QTest.qWait(100)
search(named("settings-search"), "(item.text = 'zzz', true)")
js("settings.open('about')")
check(wait(lambda: search(named("settings-search"), "item.text") == ""), "a page opened from elsewhere ends a search that does not have it")
js("settings.close()")
finish()
