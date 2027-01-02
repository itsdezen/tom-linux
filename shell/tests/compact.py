"""Use the layout options that the shipped styles do not, against stubs; see harness.py.

The style is shell/tests/styles/compact. Usage: compact.py <repository> <temporary directory> [<screenshot directory>]
"""

import json
from PySide6.QtCore import Q_ARG, QMetaObject, QPoint, QPointF, Qt, QUrl
from PySide6.QtGui import QWheelEvent
from PySide6.QtQml import QQmlComponent
from PySide6.QtTest import QTest

from harness import app, check, click, engine, finish, js, key, name, names, panels, search, shoot, tom, wait


def panel(surface):
    return next((w for w in panels() if name(w) == "tom-" + surface), None)


def item(object_name, result, window=None):
    return search(window or bar, f"item.objectName === '{object_name}'", result)


def wheel(object_name, steps):
    place = QPointF(item(object_name, "item.mapToItem(null, item.width / 2, item.height / 2)"))
    app.sendEvent(bar, QWheelEvent(place, place, QPoint(), QPoint(0, 120 * steps), Qt.MouseButton.NoButton,
                                   Qt.KeyboardModifier.NoModifier, Qt.ScrollPhase.NoScrollPhase, False))
    QTest.qWait(40)


def osd(kind):
    js(f"osd.ask('{kind}')")
    if not wait(lambda: js("osd.shown") and js("osd.kind") == kind, 3):
        return None
    QTest.qWait(40)
    shoot("compact-osd-" + kind)
    return item("osd-text", "item.text", panel("osd"))


wait(lambda: js("controls.hasBrightness") and js("layouts.count") == 2)
QTest.qWait(1200)
tom("style", "set", "compact")
tom("keyboard", "workspace-mode", "numbers")
check(wait(lambda: js("style.id") == "compact" and "tom-dock" not in names()), "a style can be without a dock")
QTest.qWait(300)
bar = panel("bar")

# --- bar ------------------------------------------------------------------------
shoot("compact-bar")
SPACES = "item.entries.map(e => [e.id, e.focused, e.used, e.urgent])"
check(item("bar-workspaces", SPACES) == [[1, True, True, False], [2, False, True, True], [3, False, False, False],
                                         [4, False, False, False], [5, False, False, False]],
      "five workspaces are listed, whether they exist or not")
probe = QQmlComponent(engine)
probe.setData(b"import QtQuick; import Quickshell.Hyprland; QtObject { property var done: Hyprland.dispatched }", QUrl())
requests = probe.create()
sent = lambda: js("done", requests)
check(click(bar, "item.objectName === 'workspace-4'") and "\"4\"" in sent()[-1], "a click goes to one, also an empty one")
wheel("workspace-1", -1)
check("\"2\"" in sent()[-1], "scrolling down goes to the next")
count = len(sent())
wheel("workspace-1", 1)
check(len(sent()) == count, "and stops at the first")
check(item("bar-media", "item.label") == "Nap Song", "what plays is in the bar")
click(bar, "item.objectName === 'bar-media'")
check(js("media.playing") is False, "where a click pauses it")
js("media.toggle()")
check(item("bar-layout", "item.short") == "A" and item("bar-layout", "item.filled") is True
      and "English (US)" in item("bar-layout", "String(item.Accessible.name)"),
      "the input source is a filled letter badge naming the current source")
check(item("bar-updates", "1") is None and item("bar-microphone", "1") is None, "items with nothing to say take no room")

BAR_GEOMETRY = """(function() {
  function find(item, name) {
    if (!item.visible) return null
    if (item.objectName === name) return item
    for (var i = 0; i < item.children.length; i++) { var found = find(item.children[i], name); if (found) return found }
    return null
  }
  var result = { gaps: [], outer: [], items: [] }
  ;["bar-start", "bar-end"].forEach(function(groupName) {
    var group = find(contentItem, groupName)
    if (!group) return
    var items = []
    for (var i = 0; i < group.children.length; i++) {
      var slot = group.children[i]
      if (!slot.visible) continue
      var target = slot.item
      if (!target || !target.visible) continue
      var at = target.mapToItem(null, 0, 0)
      var pad = target.spacing !== undefined ? skin.space.s : target.padding !== undefined ? target.padding : skin.space.s
      items.push({ left: at.x + pad, right: at.x + target.width - pad })
    }
    items.sort(function(a, b) { return a.left - b.left })
    for (var j = 1; j < items.length; j++) result.gaps.push(Math.round((items[j].left - items[j - 1].right) * 100) / 100)
    result.items = result.items.concat(items)
  })
  result.items.sort(function(a, b) { return a.left - b.left })
  if (result.items.length > 0) {
    result.outer = [Math.round(result.items[0].left * 100) / 100,
      Math.round((contentItem.width - result.items[result.items.length - 1].right) * 100) / 100]
  }
  return JSON.stringify(result)
})()"""
space = js("skin.space.s") * 2 + js("skin.space.xs")
geom = json.loads(js(BAR_GEOMETRY, bar))
check(len(geom["gaps"]) >= 4 and all(abs(gap - space) < 1 for gap in geom["gaps"])
      and all(abs(edge - space) < 1 for edge in geom["outer"]),
      f"compact: bar content gaps and outer paddings match {space}: {geom['gaps']} {geom['outer']}")
workspaces = json.loads(js("""(function() {
  function find(item, name) { if (!item.visible) return null; if (item.objectName === name) return item; for (var i = 0; i < item.children.length; i++) { var found = find(item.children[i], name); if (found) return found } return null }
  var row = find(contentItem, 'bar-workspaces'), out = []
  for (var i = 0; i < row.children.length; i++) {
    var entry = row.children[i]; if (!entry.visible) continue
    var label = null
    ;(function walk(part) { if (part.font !== undefined && part.text !== undefined && part.text !== "") label = part; for (var n = 0; n < part.children.length; n++) walk(part.children[n]) })(entry)
    if (!label) continue
    var at = label.mapToItem(null, 0, 0)
    out.push([at.x, at.x + label.contentWidth, entry.width])
  }
  return JSON.stringify(out)
})()""", bar))
gaps = [round(workspaces[i][0] - workspaces[i - 1][1], 2) for i in range(1, len(workspaces))]
check(len(gaps) >= 2 and all(8 <= gap < space for gap in gaps),
      f"compact: workspace letters group tighter than the bar spacing: {gaps}")
check(all(entry[2] - (entry[1] - entry[0]) >= 14 for entry in workspaces),
      f"compact: the active workspace pill has breathing room: {workspaces}")
js("audio.toggleInputMuted()")
check(wait(lambda: item("bar-microphone", "true") is not None), "a muted microphone joins the bar")
geom = json.loads(js(BAR_GEOMETRY, bar))
check(all(abs(gap - space) < 1 for gap in geom["gaps"]) and all(abs(edge - space) < 1 for edge in geom["outer"]),
      f"compact: a dynamic item keeps the same spacing: {geom['gaps']} {geom['outer']}")
js("audio.toggleInputMuted()")
check(wait(lambda: item("bar-microphone", "true") is None), "and leaves without a gap")

# --- on-screen display -------------------------------------------------------------
check(osd("volume") == "60%", "the volume is shown")
window = panel("osd")
check(js("osd.state.level") == 0.6 and js("anchors.bottom && !anchors.top && margins.bottom === 67", window) is True, "as a row at the bottom")
js("audio.toggleMuted()")
check(osd("volume") == "Muted", "or that it is muted")
js("audio.toggleMuted()")
check(osd("microphone") == "60%", "the microphone")
js("audio.toggleInputMuted()")
QTest.qWait(60)
check(item("bar-microphone", "item.glyph") == "microphone-off", "a muted microphone is in the bar")
js("audio.toggleInputMuted()")
check(osd("brightness") == "40%", "the brightness, read again")
check(osd("keyboard-light") == "50%", "the keyboard's light")
check(osd("media") == "Nap Song", "what plays")
check(osd("power") == "Balanced", "the power mode")
check(osd("keyboard-layout") == "German", "the keyboard layout")
check(osd("touchpad-off") == "Touchpad off", "the touchpad")
check(js("osd.ask('nothing')") is False, "an unknown kind is refused")
check(wait(lambda: "tom-osd" not in names(), 3), "it goes by itself")
js("surfaces.open('action-center', null)")
QTest.qWait(60)
js("osd.ask('volume')")
QTest.qWait(60)
check("tom-osd" not in names(), "it stays away while the Action Center shows the same slider")
js("surfaces.close()")

# --- calendar ----------------------------------------------------------------------
check(click(bar, "item.objectName === 'bar-clock'") and js("surfaces.current") == "calendar", "the clock opens a calendar")
QTest.qWait(60)
check(search(panel("calendar"), "item.objectName === 'calendar-month'", "item.label") is not None, "with the month")
shoot("compact-calendar")
key(Qt.Key.Key_Escape)
check(js("surfaces.current") == "", "which Escape closes")

# --- panels ------------------------------------------------------------------------
for page in ("wifi", "bluetooth", "sound", "power"):
    check(js(f"surfaces.open('{page}', null)") == "action-center", f"{page} opens in the Action Center")
    QTest.qWait(80)
    shoot("compact-picker-" + page)
    if page == "sound":
        check(item("sound-app", "item.name", panel("action-center")) == "Music", "an app that plays has a level of its own")
    js("surfaces.close()")
server = js("notifications.children[0]")
for sent_by, summary, urgency in (("Mail", "New message", 1), ("Chat", "Lunch?", 1), ("System", "Battery low", 2)):
    QMetaObject.invokeMethod(server, "send", Qt.ConnectionType.DirectConnection,
                             *[Q_ARG("QVariant", value) for value in (sent_by, summary, urgency)])
QTest.qWait(80)
shoot("compact-notifications")
check(js("anchors.top && anchors.right && !anchors.left && !anchors.bottom", panel("toasts")) is True, "notifications pop up at the top end")
js("surfaces.open('action-center', null)")
QTest.qWait(80)
shoot("compact-action-center-notifications")
js("surfaces.close()")
js("notifications.clear()")
js("surfaces.open('launcher', null)")
QTest.qWait(80)
shoot("compact-launcher-list")
js("surfaces.close()")
js("surfaces.open('menu', null)")
QTest.qWait(60)
key(Qt.Key.Key_End)
key(Qt.Key.Key_Right)
check(item("menu-panel", "item.entries.length", panel("menu")) >= 4, "the end of the menu leads to the session")
shoot("compact-menu-session")
js("surfaces.close()")

# --- switching windows -----------------------------------------------------------
js("switcher.step(1)")
check(wait(lambda: js("switcher.shown") and panel("switcher") is not None, 2), "holding the key shows the windows")
check(js("switcher.entries.map(e => e.name)") == ["Page one", "Page two", "Unknown"], "each by itself")
shoot("compact-switcher")
key(Qt.Key.Key_Escape)
js("surfaces.open('overview', null)")
QTest.qWait(80)
shoot("compact-overview")
key(Qt.Key.Key_Escape)
check(js("surfaces.current") == "", "Escape leaves the overview")
finish()
