"""The dock's layout, auto-hide state machine, places and minimized windows against stubs.

Usage: dock.py <repository> <temporary directory> [<screenshot directory>]
"""

import json
import time

from PySide6.QtCore import QPoint, Qt, QUrl
from PySide6.QtQml import QQmlComponent
from PySide6.QtTest import QTest

import harness
from harness import check, engine, finish, js, name, names, panels, quickshell, search, tom, wait

POSITION = "bottom"


def panel(surface):
    return next((w for w in panels() if name(w) == "tom-" + surface), None)


def docks():
    return [w for w in panels() if name(w) == "tom-dock"]


def state(dock, key):
    return js(key, dock)


def hidden(dock):
    return (state(dock, "shown") is False and state(dock, "revealed") is False
            and state(dock, "mask.item.objectName") == "dock-edge")


def revealed(dock):
    return (state(dock, "shown") is True and state(dock, "revealed") is True
            and state(dock, "mask.item.objectName") == "dock-corridor")


def middle(window, condition):
    # A layout pass after a window resize can trail the new window size by a
    # tick; wait until the target maps inside the window before clicking it.
    point = None
    end = time.monotonic() + 3
    while time.monotonic() < end:
        found = search(window, condition, "item.mapToItem(null, item.width / 2, item.height / 2)")
        if found is not None:
            point = found.toPoint()
            if 0 <= point.x() < window.width() and 0 <= point.y() < window.height():
                return point
        QTest.qWait(20)
    if point is None:
        raise RuntimeError("target not found: " + condition)
    return point


def settled(window):
    """Wait until the dock shelf is centred for the current window size."""
    def centred():
        box = search(window, named("dock-shelf"),
                     "[item.mapToItem(null, 0, 0).x, item.mapToItem(null, 0, 0).y, item.width, item.height]")
        if not box:
            return False
        vertical = state(window, "vertical")
        if vertical:
            return abs(box[1] + box[3] / 2 - window.height() / 2) <= 1
        return abs(box[0] + box[2] / 2 - window.width() / 2) <= 1
    return wait(centred, 3)


def named(object_name):
    return f"item.objectName === '{object_name}'"


def count(window, object_name):
    return js(f"(function count(item) {{ var n = item.visible && item.objectName === '{object_name}' ? 1 : 0;"
              " for (var i = 0; i < item.children.length; i++) n += count(item.children[i]); return n })(contentItem)", window)


def probe(code):
    component = QQmlComponent(engine)
    component.setData(f"import QtQuick; import Quickshell; {code}".encode(), QUrl())
    made = component.create()
    component.setParent(engine)
    made.setParent(engine)
    check(made is not None, "the probe loads" + component.errorString())
    return made


def press(window, condition, button=Qt.MouseButton.LeftButton):
    QTest.mouseClick(window, button, Qt.KeyboardModifier.NoModifier, middle(window, condition))
    QTest.qWait(80)


def away(dock):
    if POSITION == "left":
        return QPoint(dock.width() - 2, 4)
    return QPoint(4, 4)


def edge_point(dock):
    if POSITION == "left":
        return QPoint(1, 5)
    if POSITION == "right":
        return QPoint(dock.width() - 2, 5)
    return QPoint(5, dock.height() - 2)


def rows(window):
    return search(window, "item.objectName === 'menu'", "item.entries.map(e => e.separator ? '-' : e.title)")


def popup():
    return next((w for w in panels() if name(w) == "popup"), None)


def close_menu():
    menu = popup()
    if menu:
        menu.requestActivate()
        QTest.keyClick(menu, Qt.Key.Key_Escape)
        QTest.qWait(60)


def hide_dock(dock):
    if not hidden(dock):
        QTest.mouseMove(dock, away(dock))
        wait(lambda: hidden(dock), 2)


quickshell.plug({"name": "one", "x": 0, "width": 1280, "height": 800})
wait(lambda: js("apps.list.length") > 0 and "tom-dock" in names())
wait(lambda: js("dockPlaces.downloadsPath") != "" and js("dockPlaces.trashPath") != "")
QTest.qWait(100)
tom("settings", "set", "dock.position", "bottom")
tom("settings", "set", "dock.magnification", "100")
tom("settings", "set", "dock.autohide", "false")
wait(lambda: js("config.user.dockPosition") == "bottom" and js("config.user.dockMagnification") == 100
     and js("config.user.dockAutohide") is False)
dock = panel("dock")
check(settled(dock), "the dock shelf settles inside its smaller window")

# --- normal dock: one divider, neutral material and distinct places ----------
check(state(dock, "mask.item.objectName") == "dock-shelf", "without auto-hide the input region is the shelf")
check(dock.width() < 1280, "without auto-hide the dock window hugs the shelf")
check(count(dock, "dock-line") == 1, "exactly one divider stands before Downloads and Trash")
line_x = search(dock, named("dock-line"), "item.mapToItem(null, item.width / 2, 0).x")
foot_x = search(dock, named("dock-foot"), "item.mapToItem(null, item.width / 2, 0).x")
places_x = search(dock, named("dock-downloads"), "item.mapToItem(null, item.width / 2, 0).x")
check(foot_x < line_x < places_x, f"the divider is between apps and places: {foot_x} {line_x} {places_x}")
check(search(dock, named("dock-shelf"), "item.border.width") == 0, "the dock shelf has no border")
check(search(dock, named("place-glyph-downloads"), "item.name") == "folder-download",
      "Downloads has its own folder and download glyph")
check(search(dock, named("place-glyph-trash"), "item.name") == "trash", "Trash keeps its glyph")
check(search(dock, named("dock-mark") + " && item.visible && item.parent.app === 'web'", "String(item.color)")
      == js("String(theme.colors.foreground)"), "the active app mark uses the neutral foreground")
open_trash = ["bash", str(harness.REPO / "shell/services/open-trash.sh"), js("dockPlaces.trashPath")]
press(dock, named("dock-trash"))
check(quickshell.commands[-1] == open_trash, "Trash opens through the file-manager helper, never xdg-open")
downloads = js("dockPlaces.downloadsPath")
press(dock, named("dock-downloads"))
check(quickshell.commands[-1] == ["xdg-open", downloads], "Downloads still opens its folder")

# A minimized window belongs to its app icon; clicking cycles to and restores it.
hypr = probe("import Quickshell.Hyprland; import Quickshell.Wayland;"
             "QtObject { property var hypr: Hyprland; property var tops: ToplevelManager.toplevels.values }")
js("hypr.dispatched = []; hypr.toplevels.values[1].workspace = hypr.workspaces.values[0]", hypr)
QTest.qWait(60)
check(js("windows.forApp('web')[1].minimized") is True, "the app's second window is minimized")
before = len(quickshell.commands)
press(dock, named("dock-web"))
check(js("hypr.dispatched[hypr.dispatched.length - 1]", hypr) == 'hl.dsp.focus({ window = "address:0xb2" })',
      "a click on the app icon restores its minimized window")
check(js("tops[1].activated", hypr) is False and len(quickshell.commands) == before,
      "and does not only ask the compositor to activate the hidden window")
js("hypr.toplevels.values[1].workspace = hypr.workspaces.values[2]; hypr.dispatched = []", hypr)
QTest.qWait(60)

# --- auto-hide: hidden, edge trigger, corridor and first click ----------------
QTest.mouseMove(dock, QPoint(4, 4))
tom("settings", "set", "dock.autohide", "true")
check(wait(lambda: js("config.user.dockAutohide") is True and hidden(dock)), "auto-hide starts hidden")
check(wait(lambda: dock.width() == 1280) and settled(dock), "auto-hide spans the screen edge so the whole edge triggers it")
check(wait(lambda: search(dock, named("dock-shelf"), "item.opacity") == 0), "the hidden shelf is faded out")
check(search(dock, named("dock-shelf"), "item.enabled") is False, "the hidden shelf takes no clicks")
tom("settings", "set", "dock.autohide", "false")
check(wait(lambda: js("config.user.dockAutohide") is False and state(dock, "revealed") is True
           and state(dock, "mask.item.objectName") == "dock-shelf"),
      "turning auto-hide off reveals the dock at once")
check(wait(lambda: dock.width() < 1280) and settled(dock), "and it hugs the shelf again")
QTest.mouseMove(dock, QPoint(4, 4))
tom("settings", "set", "dock.autohide", "true")
check(wait(lambda: js("config.user.dockAutohide") is True and hidden(dock) and dock.width() == 1280)
      and settled(dock), "turning auto-hide on hides it again and spans the edge")
QTest.qWait(50)

# A click on a hidden item never reaches it; a click on the edge only reveals.
before = len(quickshell.commands)
QTest.mouseClick(dock, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, middle(dock, named("dock-foot")))
QTest.qWait(60)
check(js("revealed", dock) is False and len(quickshell.commands) == before,
      "a hidden item does not reveal or launch")
edge = edge_point(dock)
edge = QPoint(int(search(dock, named("dock-web"), "item.mapToItem(null, item.width / 2, 0).x")), edge.y())
QTest.mouseClick(dock, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, edge)
check(wait(lambda: revealed(dock)), "a click on the hidden edge reveals the dock")
check(len(quickshell.commands) == before, "and does not activate the item above the pointer")
hide_dock(dock)

# Hovering the edge at the far side reveals it; crossing to an icon keeps it.
QTest.mouseMove(dock, edge_point(dock))
check(wait(lambda: revealed(dock)), "the pointer at the screen edge reveals the dock")
check(wait(lambda: search(dock, named("dock-shelf"), "item.opacity") == 1), "the shelf fades in")
QTest.mouseMove(dock, middle(dock, named("dock-web")))
QTest.qWait(100)
check(revealed(dock), "moving from the edge to an icon stays revealed")
QTest.qWait(600)
check(revealed(dock), "and does not flicker or hide while the pointer is on it")

press(dock, named("dock-foot"))
check(quickshell.commands[-1] == ["foot"], "the first click on an app works with auto-hide on")
press(dock, named("dock-web"), Qt.MouseButton.MiddleButton)
check(quickshell.commands[-1] == ["web"], "a middle click works while revealed")
press(dock, named("dock-trash"))
check(quickshell.commands[-1] == open_trash, "Trash is clickable while revealed")
press(dock, named("dock-downloads"))
check(quickshell.commands[-1] == ["xdg-open", downloads], "Downloads is clickable while revealed")

# An open menu keeps the dock shown after the pointer leaves.
press(dock, named("dock-web"), Qt.MouseButton.RightButton)
check(popup() is not None and "New Private Window" in rows(popup()), "a right click opens the app menu")
QTest.mouseMove(dock, away(dock))
QTest.qWait(600)
check(revealed(dock), "an open menu keeps the dock revealed")
close_menu()
check(wait(lambda: hidden(dock), 2), "after the menu closes, leaving hides it after the grace")

# Leaving starts the grace delay; re-entering cancels it.
QTest.mouseMove(dock, edge_point(dock))
check(wait(lambda: revealed(dock)), "the edge reveals it again")
QTest.mouseMove(dock, away(dock))
QTest.qWait(100)
check(js("shown", dock) is True, "leaving starts the hide delay instead of hiding at once")
QTest.mouseMove(dock, middle(dock, named("dock-web")))
QTest.qWait(600)
check(revealed(dock), "re-entering cancels the pending hide")
QTest.mouseMove(dock, away(dock))
check(wait(lambda: hidden(dock), 2), "leaving again hides it after the grace")

# Keyboard focus keeps it revealed.
js("surfaces.open('dock', null)")
dock.requestActivate()
check(wait(lambda: revealed(dock) and js("activeFocusItem && activeFocusItem.objectName"
           " && activeFocusItem.objectName.indexOf('dock-') === 0"
           " && activeFocusItem.objectName !== 'dock-line'", dock)),
      "keyboard focus reveals the auto-hide dock on its first item")
QTest.mouseMove(dock, away(dock))
QTest.qWait(600)
check(revealed(dock), "keyboard focus keeps it revealed")
js("surfaces.close()")
check(wait(lambda: hidden(dock), 2), "leaving the dock's keyboard lets it hide after the grace")

# A drag keeps it revealed and the mask does not change under the button.
QTest.mouseMove(dock, edge_point(dock))
check(wait(lambda: revealed(dock)), "ready for a drag")
start = middle(dock, named("dock-web"))
QTest.mousePress(dock, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, start)
for step in range(1, 7):
    QTest.mouseMove(dock, start + QPoint(step * 4, -step * 8))
    QTest.qWait(15)
check(js("dragged", dock) != "", "the app is being dragged")
check(state(dock, "mask.item.objectName") == "dock-corridor", "the mask stays the same while the button is down")
far = QPoint(4, start.y())
QTest.mouseMove(dock, far)
QTest.qWait(600)
check(revealed(dock), "a drag keeps the dock revealed")
QTest.mouseRelease(dock, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, far)
QTest.qWait(100)
check(js("dragged", dock) == "", "the drag ends")
check(wait(lambda: hidden(dock), 2), "after the drop, leaving hides it after the grace")

# --- left and right positions follow the same edge rule -----------------------
for position_edge, away_point in (("left", lambda w: QPoint(w.width() - 2, 4)),
                                  ("right", lambda w: QPoint(4, 4))):
    tom("settings", "set", "dock.position", position_edge)
    wait(lambda: js("config.user.dockPosition") == position_edge)
    QTest.qWait(120)
    dock = panel("dock")
    settled(dock)
    QTest.mouseMove(dock, away_point(dock))
    wait(lambda: hidden(dock))
    check(wait(lambda: dock.height() == 800), f"{position_edge}: the dock spans the whole vertical edge")
    point = QPoint(1, 5) if position_edge == "left" else QPoint(dock.width() - 2, 5)
    QTest.mouseMove(dock, point)
    check(wait(lambda: revealed(dock)), f"{position_edge}: the vertical edge reveals the dock")
    QTest.mouseMove(dock, middle(dock, named("dock-web")))
    QTest.qWait(100)
    QTest.qWait(600)
    check(revealed(dock), f"{position_edge}: crossing the gap to an icon keeps it revealed")
    press(dock, named("dock-foot"))
    check(quickshell.commands[-1] == ["foot"], f"{position_edge}: a click works on the side dock")
    QTest.mouseMove(dock, away_point(dock))
    check(wait(lambda: hidden(dock), 2), f"{position_edge}: leaving hides it after the grace")

tom("settings", "set", "dock.position", "bottom")
wait(lambda: js("config.user.dockPosition") == "bottom")
QTest.qWait(120)
dock = panel("dock")
settled(dock)
QTest.mouseMove(dock, QPoint(4, 4))
wait(lambda: hidden(dock))

# --- two displays have independent reveal state --------------------------------
quickshell.plug({"name": "one", "x": 0, "width": 1280, "height": 800},
                {"name": "two", "x": 1280, "width": 1280, "height": 800})
QTest.qWait(150)
both = docks()
check(len(both) == 2, "each display has a dock")
if len(both) == 2:
    one = next(w for w in both if state(w, "modelData.name") == "one")
    two = next(w for w in both if state(w, "modelData.name") == "two")
    one.setPosition(0, 0)
    two.setPosition(1280, 0)
    QTest.qWait(100)
    one.requestActivate()
    QTest.qWait(200)
    settled(one)
    settled(two)
    QTest.mouseMove(one, QPoint(100, 10))
    QTest.qWait(100)
    QTest.mouseMove(one, QPoint(5, one.height() - 2))
    check(wait(lambda: revealed(one)), "the first display's dock reveals on its edge")
    check(js("revealed", two) is False, "the other stays hidden")
    QTest.mouseMove(one, away_point(one))
    two.requestActivate()
    QTest.qWait(200)
    QTest.mouseMove(two, QPoint(100, 10))
    QTest.qWait(100)
    QTest.mouseMove(two, QPoint(5, two.height() - 2))
    check(wait(lambda: revealed(two)), "the second display reveals independently")
    check(wait(lambda: js("revealed", one) is False, 2), "and the first hides after the grace, with no stale hover")
quickshell.plug({"name": "one", "x": 0, "width": 1280, "height": 800})
QTest.qWait(150)
dock = panel("dock")
settled(dock)
wait(lambda: hidden(dock))

# --- reduced motion / no motion keeps the same hit-testing ---------------------
settings_file = harness.TMP / "home/.config/tom/shell.json"
kept_settings = settings_file.read_text()
changed = json.loads(kept_settings)
changed.setdefault("appearance", {})["motion"] = "none"
settings_file.write_text(json.dumps(changed))
tom("theme", "apply")
check(wait(lambda: js("skin.motion.normal") == 0), "motion can be off")
QTest.qWait(80)
QTest.mouseMove(dock, QPoint(4, 4))
QTest.qWait(50)
QTest.mouseMove(dock, QPoint(5, dock.height() - 2))
check(wait(lambda: revealed(dock)), "with no motion the edge still reveals the dock")
QTest.qWait(500)
check(revealed(dock), "without oscillation")
QTest.mouseMove(dock, middle(dock, named("dock-web")))
press(dock, named("dock-foot"))
check(quickshell.commands[-1] == ["foot"], "and items are still clickable without motion")
QTest.mouseMove(dock, QPoint(4, 4))
check(wait(lambda: hidden(dock), 2), "and it hides after the grace")
settings_file.write_text(kept_settings)
tom("theme", "apply")
check(wait(lambda: js("skin.motion.normal") > 0), "motion returns")

finish()
