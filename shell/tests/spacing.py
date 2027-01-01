"""Nothing touches the edge of what it is on: see harness.py.

Opens the main surfaces at 1280 x 800, once with the usual text and once with
text half as large again, and measures the room around every word and button.
"""

import json
import os

from PySide6.QtCore import Q_ARG, QMetaObject, Qt
from PySide6.QtTest import QTest

import harness
from harness import HOME, check, finish, js, name, panels, quickshell, search, shoot, tom, wait

# Every text with something in it: where its letters are inside a card, and the
# button it is on, if any. What a page has scrolled out of sight is left out.
TEXTS = """(function() {
  var card = null
  ;(function look(item) {
    if (card || !item.visible) return
    if (%s) { card = item; return }
    for (var i = 0; i < item.children.length; i++) look(item.children[i])
  })(contentItem)
  if (!card) return null
  var found = [], buttons = []
  ;(function all(item, button, top, bottom) {
    if (!item.visible || item.opacity === 0) return
    var at = item.mapToItem(card, 0, 0)
    if (item.contentY !== undefined && item.clip) { top = Math.max(top, at.y); bottom = Math.min(bottom, at.y + item.height) }
    if (item !== card && item.idleColor !== undefined) {
      button = item
      if (item.primary !== undefined) buttons.push([item.objectName || item.label || item.glyph, item.width, item.height])
    }
    if (item.contentWidth !== undefined && item.textFormat !== undefined && item.text) {
      var wide = Math.min(item.contentWidth, item.width)
      var from = item.horizontalAlignment === Text.AlignRight ? item.width - wide : item.horizontalAlignment === Text.AlignHCenter ? (item.width - wide) / 2 : 0
      var y = at.y + (item.height - Math.min(item.contentHeight, item.height)) / 2
      if (y >= top && y + item.contentHeight <= bottom) {
        var own = button ? button.mapToItem(card, 0, 0) : null
        found.push([item.text, at.x + from, y, card.width - at.x - from - wide, card.height - y - item.contentHeight,
          own ? Math.min(at.x + from - own.x, own.x + button.width - at.x - from - wide) : 99,
          item.truncated && button !== null && button.label === item.text])
      }
    }
    for (var i = 0; i < item.children.length; i++) all(item.children[i], button, top, bottom)
  })(card, null, -1e6, 1e6)
  return JSON.stringify({ texts: found, buttons: buttons })
})()"""


def panel(surface):
    return next((w for w in panels() if name(w) == "tom-" + surface), None)


def named(object_name):
    return f"item.objectName === '{object_name}'"


def roomy(what, window, card, least, shot=True):
    """Every word is `least` px inside the card, and buttons are large enough."""
    QTest.qWait(250)
    found = js(TEXTS % card, window) if window else None
    if not found:
        return check(False, f"{size}: {what} is open")
    found = json.loads(found)
    tight = [text for text in found["texts"] if min(text[1:5]) < least - 0.6 or text[5] < 5.4 or text[6]]
    small = [button for button in found["buttons"] if button[2] < 27.5 or button[1] < 24]
    check(len(found["texts"]) > 0 and not tight and not small, f"{size}: {what} has {least} px around {len(found['texts'])} texts: {tight[:3]} {small[:3]}")
    if shot:
        shoot(f"spacing-{size}-{what.replace(' ', '-')}")


def surface(what, card="item.objectName === 'panel-host'", least=16, *before):
    js(f"surfaces.open('{what}', null)")
    wait(lambda: js("surfaces.current") == what)
    for step in before:
        js(step)
    window = lambda: next((w for w in panels() if search(w, card, "true")), None)
    wait(lambda: window() is not None)
    roomy(what, window(), card, least)
    js("surfaces.close()")
    QTest.qWait(50)


wait(lambda: js("controls.hasBrightness") and js("layouts.count") == 2)
quickshell.plug({"name": "one", "x": 0, "width": 1280, "height": 800})
QTest.qWait(1000)
tom("style", "set", "sleek")
wait(lambda: js("style.id") == "sleek")
large = HOME / ".config/tom/themes/large"
large.mkdir(parents=True)
source = json.loads((harness.REPO / "themes/tom-dark/theme.json").read_text())
source.update(id="large", name="Large")
source["typography"]["ui_size"] = 16
(large / "theme.json").write_text(json.dumps(source))

for size, theme in (("usual", "tom-dark"), ("large", "large")):
    tom("theme", "set", theme)
    check(wait(lambda: js("theme.typography.ui_size") == (16 if size == "large" else 11)), f"{size} text")
    # Rows and fields have room of their own.
    for what in ("menu", "search"):
        surface(what, named("panel-host"), 9)
    surface("launcher", "item.objectName === 'app-pages' || item.objectName === 'app-grid' || item.objectName === 'panel-host'")
    for what in ("action-center", "notification-center", "wifi", "bluetooth", "sound", "power"):
        surface(what)
    js("surfaces.open('bluetooth', null)")
    wait(lambda: panel("action-center") and search(panel("action-center"), "item.detail === 'Connected, 80%'", "true"))
    lost = harness.cut(panel("action-center"), "item.detail === 'Connected, 80%'")
    check(lost == [], f"{size}: a connected device tells its charge: {lost}")
    js("surfaces.close()")
    js("surfaces.open('action-center', null)")
    wait(lambda: panel("action-center") is not None)
    cut = harness.cut(panel("action-center"), "String(item.objectName).startsWith('tile-')")
    check(cut == [], f"{size}: the switches show their whole names: {cut}")
    js("surfaces.close()")
    js("actions.run('session.shutdown')")
    wait(lambda: js("surfaces.current") == "confirm")
    asked = panel("confirm") or next(w for w in panels() if search(w, named("confirm-panel"), "true"))
    roomy("shut down", asked, named("panel-host"), 24)
    places = [search(asked, named(f"confirm-{part}"), "[item.mapToItem(null, 0, 0).x, item.width, item.height, item.mapToItem(null, 0, 0).y]") for part in ("cancel", "accept")]
    check(places[1][0] - places[0][0] - places[0][1] >= 8 and min(p[1] for p in places) >= 88 and min(p[2] for p in places) >= 32, f"{size}: its buttons are large and apart")
    js("actions.answer(false)")
    QMetaObject.invokeMethod(js("notifications.children[0]"), "send", Qt.ConnectionType.DirectConnection,
                             *[Q_ARG("QVariant", value) for value in ("Foot", "A long summary of something that has happened just now", 1)])
    wait(lambda: panel("toasts") is not None)
    roomy("notification", panel("toasts"), "item.item && item.item.summary", 12)
    js("osd.ask('volume')")
    wait(lambda: js("osd.shown"))
    roomy("osd", panel("osd"), named("osd"), 12)
    js("notifications.clear()")
    for what, start, title in (("settings", "settings.open('appearance')", "Settings"), ("welcome", "welcome.open()", "Welcome"), ("help", "help.open('')", "Help")):
        js(start)
        window = lambda: next((w for w in panels() if title in w.title()), None)
        wait(lambda: window() is not None)
        QTest.qWait(500)
        roomy(what, window(), "true", 10)
        if what == "settings":
            js("settings.open('displays')")
            QTest.qWait(300)
            lost = harness.cut(window(), "String(item.objectName).startsWith('file-')")
            check(search(window(), "item.objectName === 'file-absent-displays.conf'", "true") and lost == [], f"{size}: the configuration files show their whole names: {lost}")
        js(f"{what}.close()")
finish()
