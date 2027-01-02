"""Use the layout options that the shipped styles do not, against stubs; see harness.py.

The style is shell/tests/styles/compact. Usage: compact.py <repository> <temporary directory> [<screenshot directory>]
"""

import json
import time
from PySide6.QtCore import Q_ARG, QMetaObject, QPoint, QPointF, Qt, QUrl
from PySide6.QtGui import QWheelEvent
from PySide6.QtQml import QQmlComponent
from PySide6.QtTest import QTest

import harness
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

# --- one sliding workspace pill ---------------------------------------------------
PILL = """(function() {
  function find(item, name) {
    if (!item.visible) return null
    if (item.objectName === name) return item
    for (var i = 0; i < item.children.length; i++) { var found = find(item.children[i], name); if (found) return found }
    return null
  }
  function box(item) { var at = item.mapToItem(null, 0, 0); return [at.x, at.y, item.width, item.height] }
  var pill = find(contentItem, "workspace-pill"), entries = {}, used = {}
  for (var n = 1; n <= 6; n++) {
    var entry = find(contentItem, "workspace-" + n)
    if (!entry) continue
    entries[n] = box(entry)
    var fills = 0
    ;(function walk(part) {
      if (part.radius !== undefined && part.color !== undefined && part.color.a > 0.1) fills++
      for (var i = 0; i < part.children.length; i++) walk(part.children[i])
    })(entry)
    used[n] = fills
  }
  return JSON.stringify({ pill: pill ? box(pill) : null, entries: entries, fills: used })
})()"""


def pill_state():
    return json.loads(js(PILL, bar))


def pill_tracks(entry_id):
    state = pill_state()
    entry = state["entries"].get(str(entry_id))
    pill = state["pill"]
    return entry is not None and pill is not None and abs(pill[0] - (entry[0] + 1)) < 0.6 and abs(pill[2] - (entry[2] - 2)) < 0.6


hypr = QQmlComponent(engine)
hypr.setData(b"import QtQuick; import Quickshell.Hyprland; QtObject { property var hypr: Hyprland }", QUrl())
hypr_window = hypr.create()
hypr.setParent(engine)
hypr_window.setParent(engine)
check(hypr_window is not None, "the workspace probe loads " + hypr.errorString())


def focus_workspace(entry_id):
    js(f"hypr.focusWorkspace({entry_id})", hypr_window)


check(pill_state()["pill"] is not None and pill_tracks(1) and pill_state()["fills"]["1"] == 0,
      "one sliding pill sits on the focused workspace instead of filling the entry")
if harness.SHOTS:
    bar.grabWindow().save(str(harness.SHOTS / "compact-workspace-pill-start-tom-bar.png"))
old_x = pill_state()["pill"][0]
target_x = pill_state()["entries"]["2"][0] + 1
focus_workspace(2)
mid_x = old_x
deadline = time.monotonic() + 1.5
while time.monotonic() < deadline:
    QTest.qWait(10)
    mid_x = pill_state()["pill"][0]
    if old_x + 0.2 < mid_x < target_x - 0.2:
        break
if harness.SHOTS:
    bar.grabWindow().save(str(harness.SHOTS / "compact-workspace-pill-mid-tom-bar.png"))
check(old_x + 0.2 < mid_x < target_x - 0.2,
      f"the workspace pill slides towards the newly focused workspace: {old_x} {mid_x} {target_x}")
check(wait(lambda: pill_tracks(2), 2), "and reaches it")
if harness.SHOTS:
    bar.grabWindow().save(str(harness.SHOTS / "compact-workspace-pill-end-tom-bar.png"))
check(pill_state()["fills"]["1"] == 0 and pill_state()["fills"]["2"] == 0,
      "no workspace entry paints its own active pill any more")

for motion in ("reduced", "none"):
    js(f"skin.preview('appearance.motion', '{motion}')")
    check(wait(lambda: js("skin.motion.move") is False), f"{motion} motion turns movement off")
    focus_workspace(1)
    QTest.qWait(25)
    check(pill_tracks(1), f"with {motion} motion the workspace pill is on its target at once")
    focus_workspace(2)
    QTest.qWait(25)
    check(pill_tracks(2), f"with {motion} motion it moves without a slide")
js("skin.endPreview()")
check(wait(lambda: js("skin.motion.move") is True and js("skin.motion.normal") > 0), "full motion returns")
focus_workspace(2)
js("workspaces.first = 4")
check(wait(lambda: js("workspaces.entries.map(e => e.id).join()") == "2,3,4,5,6"), "the workspace window slides")
check(wait(lambda: pill_tracks(2), 2), "and the pill follows the focused entry in the new window")
if harness.SHOTS:
    bar.grabWindow().save(str(harness.SHOTS / "compact-workspace-pill-window-tom-bar.png"))
js("workspaces.first = 1")
focus_workspace(1)
check(wait(lambda: js("workspaces.entries.map(e => e.id).join()") == "1,2,3,4,5" and pill_tracks(1), 2),
      "the workspace window and pill return")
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
battery_glyph = search(bar, "item.objectName === 'bar-battery'",
                       "JSON.stringify([item.glyphSize, (function(){var out=[];(function w(i){if(i.paths && i.visible)out.push(i.size);for(var k=0;k<i.children.length;k++)w(i.children[k])})(item);return out})()])")
check(json.loads(battery_glyph) == [19, [19]], f"the battery glyph is larger than the other bar glyphs: {battery_glyph}")

BAR_GEOMETRY = """(function() {
  function find(item, name) {
    if (!item.visible) return null
    if (item.objectName === name) return item
    for (var i = 0; i < item.children.length; i++) { var found = find(item.children[i], name); if (found) return found }
    return null
  }
  function bounds(item, pad) {
    var at = item.mapToItem(null, 0, 0)
    return { left: at.x + pad, right: at.x + item.width - pad }
  }
  function collect(item, out) {
    if (!item.visible || item.opacity === 0) return
    if (item.objectName === "input-source-badge" || item.objectName === "tray-icon") {
      out.push(bounds(item, 0)); return
    }
    if (typeof item.objectName === "string" && item.objectName.indexOf("workspace-") === 0
        && item.objectName !== "workspace-pill" && item.objectName !== "workspace-used") {
      out.push(bounds(item, skin.space.s)); return
    }
    if (item.padding !== undefined && item.quiet !== undefined) {
      out.push(bounds(item, item.padding)); return
    }
    for (var i = 0; i < item.children.length; i++) collect(item.children[i], out)
  }
  var groups = {}
  ;["bar-start", "bar-center", "bar-end"].forEach(function(groupName) {
    var group = find(contentItem, groupName), items = []
    if (group) for (var i = 0; i < group.children.length; i++) {
      var slot = group.children[i]
      if (!slot.visible) continue
      var target = slot.item
      if (!target || !target.visible) continue
      collect(target, items)
    }
    items.sort(function(a, b) { return a.left - b.left })
    groups[groupName] = items
  })
  var result = { gaps: [], outer: [], items: [] }
  ;["bar-start", "bar-center", "bar-end"].forEach(function(groupName) {
    var items = groups[groupName]
    for (var j = 1; j < items.length; j++) result.gaps.push(Math.round((items[j].left - items[j - 1].right) * 100) / 100)
    result.items = result.items.concat(items)
  })
  var start = groups["bar-start"], end = groups["bar-end"]
  if (start.length > 0) result.outer.push(Math.round(start[0].left * 100) / 100)
  if (end.length > 0) result.outer.push(Math.round((contentItem.width - end[end.length - 1].right) * 100) / 100)
  return JSON.stringify(result)
})()"""
space = js("skin.space.s") * 2 + js("skin.space.xs")
geom = json.loads(js(BAR_GEOMETRY, bar))
check(len(geom["gaps"]) >= 4 and all(abs(gap - space) < 1 for gap in geom["gaps"])
      and len(geom["outer"]) == 2 and all(abs(edge - space) < 1 for edge in geom["outer"]),
      f"compact: visual bar content gaps and outer paddings match {space}: {geom['gaps']} {geom['outer']}")
workspaces = json.loads(js("""(function() {
  function find(item, name) { if (!item.visible) return null; if (item.objectName === name) return item; for (var i = 0; i < item.children.length; i++) { var found = find(item.children[i], name); if (found) return found } return null }
  var row = find(contentItem, 'bar-workspaces'), out = []
  for (var i = 0; i < row.children.length; i++) {
    var entry = row.children[i]; if (!entry.visible) continue
    var label = null
    ;(function walk(part) { if (part.font !== undefined && part.text !== undefined && part.text !== "") label = part; for (var n = 0; n < part.children.length; n++) walk(part.children[n]) })(entry)
    if (!label) continue
    var at = label.mapToItem(null, 0, 0)
    var entryAt = entry.mapToItem(null, 0, 0)
    out.push([at.x, at.x + label.contentWidth, entry.width, entryAt.x])
  }
  return JSON.stringify(out)
})()""", bar))
gaps = [round(workspaces[i][0] - workspaces[i - 1][1], 2) for i in range(1, len(workspaces))]
boxes = [[entry[3] + js("skin.space.s"), entry[3] + entry[2] - js("skin.space.s")] for entry in workspaces]
box_gaps = [round(boxes[i][0] - boxes[i - 1][1], 2) for i in range(1, len(boxes))]
check(len(gaps) >= 2 and all(abs(gap - space) < 1.5 for gap in gaps)
      and all(abs(gap - space) < 0.5 for gap in box_gaps),
      f"compact: workspace content uses the same bar gap {space}: {gaps} {box_gaps}")
check(all(entry[2] - (entry[1] - entry[0]) >= 14 for entry in workspaces),
      f"compact: the active workspace pill has breathing room: {workspaces}")
js("audio.toggleInputMuted()")
check(wait(lambda: item("bar-microphone", "true") is not None), "a muted microphone joins the bar")
geom = json.loads(js(BAR_GEOMETRY, bar))
check(all(abs(gap - space) < 1 for gap in geom["gaps"]) and all(abs(edge - space) < 1 for edge in geom["outer"]),
      f"compact: a dynamic item keeps the same spacing: {geom['gaps']} {geom['outer']}")
tom("settings", "set", "appearance.menu-bar-battery-percent", "true")
check(wait(lambda: js("config.user.menuBarBatteryPercent") is True), "the battery percentage can be shown")
geom = json.loads(js(BAR_GEOMETRY, bar))
check(all(abs(gap - space) < 1 for gap in geom["gaps"]) and all(abs(edge - space) < 1 for edge in geom["outer"]),
      f"compact: the battery label keeps the same spacing: {geom['gaps']} {geom['outer']}")
tom("settings", "reset", "appearance.menu-bar-battery-percent")
check(wait(lambda: js("config.user.menuBarBatteryPercent") is False), "and hides again")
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
