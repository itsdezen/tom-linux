"""Use a style against stubs: its dock, app grid, search, panels and windows; see harness.py.

TOM_TEST_STYLE names it. The places of everything are written to geometry.json, since
styles differ in looks only. Usage: style.py <repository> <temporary directory> [<screenshot directory>]
"""

import json
import os

from PySide6.QtCore import QPoint, Qt, QUrl
from PySide6.QtQml import QQmlComponent
from PySide6.QtTest import QTest

import harness
from harness import TMP, check, click, engine, finish, js, key, name, names, panels, quickshell, search, shoot, tom, wait

STYLE = os.environ["TOM_TEST_STYLE"]
geometry = {}
# Without the picture behind the app grid, which only solid surfaces have, and the app
# that hops in the dock because it was started, with all that is in it.
PLACES = ('(function all(item) { if (!item.visible || item.objectName === "dock-foot") return [];'
          ' var at = item.mapToItem(null, 0, 0), found = item.objectName && item.objectName !== "grid-wallpaper" ? [[item.objectName, at.x, at.y, item.width, item.height].map(v => typeof v === "number" ? Math.round(v) : v)] : [];'
          ' for (var i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i])); return found })(contentItem)')


def picture(label):
    # At the end of movements, which one style has faster than the other.
    QTest.qWait(350)
    geometry[label] = sorted([name(w), w.width(), w.height(), js(PLACES, w)] for w in panels())
    shoot(f"{STYLE}-{label}")


def panel(surface):
    return next((w for w in panels() if name(w) == "tom-" + surface), None)


def popup():
    return next((w for w in panels() if name(w) == "popup"), None)


def rows():
    return search(popup(), "item.objectName === 'menu'", "item.entries.map(e => e.separator ? '-' : e.title)")


def middle(window, condition):
    return search(window, condition, "item.mapToItem(null, item.width / 2, item.height / 2)").toPoint()


def named(object_name):
    return f"item.objectName === '{object_name}'"


def press(window, condition, button=Qt.MouseButton.LeftButton):
    QTest.mouseClick(window, button, Qt.KeyboardModifier.NoModifier, middle(window, condition))
    QTest.qWait(80)


def bar_geometry():
    query = """(function() {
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
          var item = slot.item
          if (!item || !item.visible) continue
          collect(item, items)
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
    return json.loads(js(query, bar))


def check_bar_spacing(label):
    space = js("skin.space.s") * 2 + js("skin.space.xs")
    info = bar_geometry()
    check(len(info["gaps"]) >= 4 and all(abs(gap - space) < 1 for gap in info["gaps"])
          and len(info["outer"]) == 2 and all(abs(edge - space) < 1 for edge in info["outer"]),
          f"{label}: visual bar content gaps and outer paddings match {space}: {info['gaps']} {info['outer']}")


def probe(code):
    component = QQmlComponent(engine)
    component.setData(f"import QtQuick; import Quickshell; {code}".encode(), QUrl())
    made = component.create()
    component.setParent(engine)
    made.setParent(engine)
    check(made is not None, "the probe loads" + component.errorString())
    return made


tom("style", "set", STYLE)
check(wait(lambda: js("style.id") == STYLE and "tom-dock" in names()), f"{STYLE} is the style")
many = probe("QtObject { Component.onCompleted: { var more = []; for (var i = 1; i <= 40; i++)"
             " more.push(DesktopEntries.entry('app' + i, 'App ' + i, 'Utility'));"
             " DesktopEntries.applications.values = DesktopEntries.applications.values.concat(more) } }")
check(wait(lambda: js("apps.list.length") == 46), "46 apps are installed")
check(js("apps.launcherApps.length") == 44 and "editor" not in js("apps.launcherApps.map(a => a.id)")
      and "monitor" not in js("apps.launcherApps.map(a => a.id)")
      and {"files", "web", "foot", "tom-settings"} <= set(js("apps.launcherApps.map(a => a.id)")),
      "the launcher keeps everyday apps and leaves out editors and terminal tools")
bar, dock = panel("bar"), panel("dock")

# --- dock -----------------------------------------------------------------------
check(js("autohide", dock) is True and search(dock, named("dock-launcher"), "true") is not None,
      "the style hides the dock until needed, with its launcher after the first app")
tom("settings", "set", "dock.autohide", "false")
check(wait(lambda: js("config.user.dockAutohide") is False and js("revealed", dock) is True),
      "the dock can be shown for its checks")
ORDER = ("(function all(item) { var found = item.visible && /^dock-/.test(item.objectName) && !/shelf|mark|edge|corridor/.test(item.objectName) ? [item.objectName.slice(5)] : [];"
         " for (var i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i])); return found })(contentItem)")
order = lambda: js(ORDER, dock)
check(order() == ["files", "launcher", "tom-settings", "foot", "web", "line", "downloads", "trash"],
      "the dock has Files, the launcher, Settings, terminal and browser, a divider, Downloads and Trash")
check(search(dock, named("dock-line"), "true") is not None, "the divider between apps and places is drawn")

# Concentric corners: the shelf and its tiles share one curve.
shelf_radius = search(dock, named("dock-shelf"), "item.radius")
dock_tile_radius = search(dock, named("app-icon-tile") + " && item.visible", "item.radius")
dock_button_radius = search(dock, named("dock-web"), "item.radius")
dock_pad = js("skin.space.s")
check(shelf_radius is not None and dock_tile_radius is not None
      and abs(shelf_radius - (dock_tile_radius + dock_pad)) <= 0.5,
      f"the dock shelf is concentric with its tiles: {shelf_radius} vs {dock_tile_radius} + {dock_pad}")
check(dock_button_radius is not None and abs(dock_button_radius - js("skin.inner(skin.radius.dock, skin.space.s)")) < 0.01,
      f"the dock tile button follows the shelf inset: {dock_button_radius}")
check(js("skin.radius.dock <= 18 && skin.radius.panel <= 14 && skin.radius.menu <= 12 && skin.radius.card <= 10"),
      "the default surface corners stay restrained")

# --- one tile for every dock icon ------------------------------------------------
app_tile = search(dock, named("app-icon-tile") + " && item.visible",
                  "JSON.stringify([item.width, item.height, item.radius, String(item.color)])")
check(app_tile is not None, "the app icons are drawn on tiles")
app_tile = json.loads(app_tile)
foreground = js("String(theme.colors.foreground)")
for kind, glyph_name in (("launcher", "grid"), ("downloads", "folder-download"), ("trash", "trash")):
    tile = search(dock, named("place-tile-" + kind),
                  "JSON.stringify([item.width, item.height, item.radius, String(item.color), item.width * 0.58])")
    check(tile is not None, f"{kind} has a tile")
    if tile is None:
        continue
    width, height, radius, color, glyph_size = json.loads(tile)
    check([width, height, radius, color] == app_tile,
          f"{kind}: the same tile size, corners and surface as an app icon: {tile} vs {app_tile}")
    glyph = json.loads(search(dock, named("place-glyph-" + kind),
                              "JSON.stringify([item.name, item.size, String(item.color)])"))
    check(glyph == [glyph_name, glyph_size, foreground],
          f"{kind}: its glyph is centered on the tile in the foreground color: {glyph}")
    center = json.loads(js("""(function() {
      function find(item, name) { if (item.objectName === name) return item; for (var i = 0; i < item.children.length; i++) { var found = find(item.children[i], name); if (found) return found } return null }
      var tile = find(contentItem, 'place-tile-%s'), glyph = find(contentItem, 'place-glyph-%s')
      function middle(item) { var at = item.mapToItem(null, 0, 0); return [at.x + item.width / 2, at.y + item.height / 2] }
      return JSON.stringify([middle(tile), middle(glyph)])
    })()""" % (kind, kind), dock))
    check(abs(center[0][0] - center[1][0]) < 0.5 and abs(center[0][1] - center[1][1]) < 0.5,
          f"{kind}: glyph and tile share the same center")
check_bar_spacing("classic/sleek")
picture("dock")
press(dock, named("dock-launcher"))
check(js("surfaces.current") == "launcher", "the launcher button opens the app grid")
js("surfaces.close()")
QTest.qWait(60)
press(dock, named("dock-web"), Qt.MouseButton.RightButton)
check("New Private Window" in rows() and "Hide" in rows(), "an app's own actions and Hide are in its menu")
check(rows().index("Hide") < rows().index("Quit"), "Hide sits before Quit")
key_window = popup()
key_window.requestActivate()
QTest.keyClick(key_window, Qt.Key.Key_Escape)
press(dock, named("dock-web"), Qt.MouseButton.MiddleButton)
check(quickshell.commands[-1] == ["web"], "a middle click opens another window")
press(dock, named("dock-foot"))
check(quickshell.commands[-1] == ["foot"], "a click starts an app")

# --- Downloads and Trash at the end of the dock --------------------------------
glyph = lambda kind: search(dock, named("place-glyph-" + kind), "item.name")
check(wait(lambda: js("dockPlaces.downloadsPath") != "" and js("dockPlaces.trashPath") != ""), "the dock reads Downloads and Trash")
home = os.environ["HOME"]
downloads = os.path.join(home, "Downloads")
trash_dir = os.path.join(os.environ["XDG_DATA_HOME"], "Trash/files")
check(js("dockPlaces.downloadsPath") == downloads and js("dockPlaces.trashPath") == trash_dir,
      "XDG_DATA_HOME and a default ~/Downloads set their paths")
check(glyph("downloads") == "folder-download" and glyph("trash") == "trash", "Downloads and an empty Trash have their glyphs")
open_trash = ["bash", str(harness.REPO / "shell/services/open-trash.sh"), trash_dir]
press(dock, named("dock-trash"))
check(quickshell.commands[-1] == open_trash, "a click opens Trash through the file-manager helper, never a browser")
press(dock, named("dock-downloads"))
check(quickshell.commands[-1] == ["xdg-open", downloads], "a click opens Downloads")
press(dock, named("dock-downloads"), Qt.MouseButton.RightButton)
check(rows() == ["Open in Files"], f"an empty Downloads menu still opens the folder: {rows()}")
press(popup(), "item.entry && item.entry.id === 'downloads-open'")
check(quickshell.commands[-1] == ["xdg-open", downloads], "Open in Files opens the folder")
os.makedirs(downloads, exist_ok=True)
older, newer = os.path.join(downloads, "older.txt"), os.path.join(downloads, "newer.txt")
with open(older, "w") as stream: stream.write("old")
with open(newer, "w") as stream: stream.write("new")
os.utime(older, (1700000000, 1700000000))
os.utime(newer, (1700000100, 1700000100))
check(wait(lambda: len(js("dockPlaces.recent")) == 2, 4), "new files in Downloads are followed")
press(dock, named("dock-downloads"), Qt.MouseButton.RightButton)
check(rows() == ["newer.txt", "older.txt", "-", "Open in Files"], f"the newest downloads come first: {rows()}")
press(popup(), "item.entry && item.entry.id === 'download-open' && item.entry.title === 'newer.txt'")
check(quickshell.commands[-1] == ["xdg-open", newer], "a recent row opens that file")
custom = os.path.join(home, "Tải xuống")
os.makedirs(custom, exist_ok=True)
with open(os.path.join(custom, "custom.bin"), "w") as stream: stream.write("x")
user_dirs = os.path.join(home, ".config", "user-dirs.dirs")
os.makedirs(os.path.dirname(user_dirs), exist_ok=True)
with open(user_dirs, "w") as stream: stream.write('XDG_DOWNLOAD_DIR="$HOME/Tải xuống"\n')
check(wait(lambda: js("dockPlaces.downloadsPath") == custom, 4), "user-dirs.dirs chooses Downloads")
press(dock, named("dock-downloads"))
check(quickshell.commands[-1] == ["xdg-open", custom], "and a click opens that folder")
press(dock, named("dock-trash"), Qt.MouseButton.RightButton)
check(rows() == ["Open", "Empty the Trash…"], f"the Trash menu has Open and Empty Trash: {rows()}")
check(search(popup(), "item.entry && item.entry.id === 'trash-empty'", "item.enabled") is False, "an empty Trash cannot be emptied")
press(popup(), "item.entry && item.entry.id === 'trash-open'")
check(quickshell.commands[-1] == open_trash, "Open opens Trash in the file manager")
os.makedirs(trash_dir, exist_ok=True)
with open(os.path.join(trash_dir, "gone.txt"), "w") as stream: stream.write("x")
check(wait(lambda: glyph("trash") == "trash-full", 4), "the Trash glyph changes when it has files")
press(dock, named("dock-trash"), Qt.MouseButton.RightButton)
check(rows() == ["Open", "Empty the Trash…"], "a full Trash has its menu")
check(search(popup(), "item.entry && item.entry.id === 'trash-empty'", "item.enabled") is True, "and Empty Trash is enabled")
press(popup(), "item.entry && item.entry.id === 'trash-empty'")
check(js("surfaces.current") == "confirm" and js("surfaces.question.id") == "trash.empty", "Empty Trash uses the shell action and asks first")
js("surfaces.close()")
os.unlink(os.path.join(trash_dir, "gone.txt"))
check(wait(lambda: glyph("trash") == "trash", 4), "and it returns to empty")
os.unlink(user_dirs)
check(wait(lambda: js("dockPlaces.downloadsPath") == downloads, 4), "removing user-dirs.dirs returns to ~/Downloads")


def drag(window, start, by):
    QTest.mousePress(window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, start)
    for step in range(1, 11):
        QTest.mouseMove(window, start + QPoint(by.x() * step // 10, by.y() * step // 10))
        QTest.qWait(15)
    picture("dock-drag")
    QTest.mouseRelease(window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, start + by)
    QTest.qWait(80)


drag(dock, middle(dock, named("dock-files")), QPoint(130, 0))
check(wait(lambda: js("config.user.pinned") == ["tom-settings", "files", "foot", "web"], 3), "dragging an app changes the order")
check(wait(lambda: order() == ["tom-settings", "launcher", "files", "foot", "web", "line", "downloads", "trash"], 3), "which the dock keeps")
shelf = "item.objectName === 'dock-shelf'"
QTest.mouseClick(dock, Qt.MouseButton.RightButton, Qt.KeyboardModifier.NoModifier,
                 search(dock, shelf, "item.mapToItem(null, 4, item.height / 2)").toPoint())
QTest.qWait(80)
check(popup() is not None and "Enlarge Under the Pointer" in rows(), "the dock has a menu of its own")
picture("dock-own-menu")
press(popup(), "item.entry && item.entry.id === 'magnification'")
check(quickshell.commands[-1][1:] == ["settings", "set", "dock.magnification", "140"], "which changes settings")
tom("settings", "set", "dock.magnification", "160")
check(wait(lambda: js("config.user.dockMagnification") == 160), "icons can grow under the pointer")
QTest.qWait(80)
size = lambda app: search(dock, named("dock-" + app), "item.scale")
rest = dock.width(), dock.height()
QTest.mouseMove(dock, QPoint(4, 2))
QTest.mouseMove(dock, middle(dock, named("dock-web")))
QTest.qWait(60)
check(size("web") > 1.5 > size("foot") > size("files") >= 1, "the nearest most")
check((dock.width(), dock.height()) == rest, "without changing the window")
check(search(dock, named("dock-web"), "item.mapToItem(null, 0, 0).y") >= 0, "and they fit in it")
shoot(f"{STYLE}-dock-magnified")
QTest.mouseMove(dock, QPoint(4, 2))
QTest.qWait(80)
tom("settings", "set", "dock.position", "left")
check(wait(lambda: search(dock, shelf, "item.height > item.width")), "the dock goes to the side")
picture("dock-left")
tom("settings", "reset", "dock.position")
tom("settings", "reset", "dock.magnification")
wait(lambda: js("config.user.dockPosition") is None and js("config.user.dockMagnification") is None)

# --- app grid ----------------------------------------------------------------------
js("surfaces.open('launcher', null)")
check(js("surfaces.current") == "launcher", "the launcher opens the app grid")
QTest.qWait(100)
grid = panel("launcher")
QTest.mouseMove(grid, QPoint(2, 2))
QTest.qWait(40)
pages = lambda what: js(f"(function look(item) {{ if (item.pageCount !== undefined) return item.{what}; for (var i = 0; i < item.children.length; i++) {{ var found = look(item.children[i]); if (found !== null) return found }} return null }})(contentItem)", grid)
CELLS = """(function all(item) {
  if (!item.visible) return []
  var found = item.objectName && item.objectName.indexOf("app-") === 0 && item.position !== undefined
    && item.highlighted !== undefined && item.width > 0
    ? [[item.objectName, item.position, item.highlighted, item.border.width, String(item.color)]] : []
  for (var i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i]))
  return found
})(contentItem)"""
cells = lambda: js(CELLS, grid)
per_page = pages("columns") * pages("rows")
check(pages("pageCount") == -(-44 // per_page) > 1, "in pages")
grid_ids = pages("apps.map(a => a.id)")
check("editor" not in grid_ids and "monitor" not in grid_ids
      and {"files", "web", "foot", "tom-settings", "app1"} <= set(grid_ids),
      "the launcher grid shows its everyday apps only")
panel_radius = search(grid, named("launcher-panel"), "item.radius")
field_radius = search(grid, named("app-search"), "item.radius")
check(panel_radius == js("skin.radius.panel") and field_radius == js("skin.inner(skin.radius.panel, skin.space.xs)")
      and field_radius < panel_radius,
      f"the launcher field nests concentrically inside its panel: {field_radius} in {panel_radius}")
opened_cells = cells()
first_cell = min(opened_cells, key=lambda cell: cell[1]) if opened_cells else None
check(opened_cells and all(not cell[2] for cell in opened_cells),
      f"no launcher cell is highlighted on open: {opened_cells[:4]}")
check(first_cell and first_cell[3] == 0 and first_cell[4] in ("#00000000", "transparent"),
      f"the first cell has a normal border and fill on open: {first_cell}")
key(Qt.Key.Key_Right)
QTest.qWait(40)
chosen = [cell for cell in cells() if cell[2]]
check(pages("selected") == 1 and len(chosen) == 1 and chosen[0][1] == 1,
      f"an arrow key highlights the next cell: {chosen}")
key(None, "files")
QTest.qWait(40)
typed = cells()
check(pages("selected") == 0 and typed and all(not cell[2] for cell in typed),
      f"typing resets the highlight: {typed[:4]}")
for _ in range(5):
    key(Qt.Key.Key_Backspace)
QTest.qWait(40)
check(pages("apps.length") == 44 and all(not cell[2] for cell in cells()),
      "clearing the query keeps the highlight hidden")
key(None, "monitor")
QTest.qWait(40)
check(pages("apps.length") == 0, "the launcher search leaves terminal tools out too")
for _ in range(7):
    key(Qt.Key.Key_Backspace)
check(pages("apps.length") == 44, "clearing the field brings the everyday apps back")
picture("app-grid")
key(Qt.Key.Key_PageDown)
check(pages("page") == 1, "Page Down turns the page")
key(Qt.Key.Key_PageUp)
dots = search(grid, named("app-page-1"), "item.mapToItem(null, 0, item.height).y")
top = dock.height() - search(dock, shelf, "item.mapToItem(null, 0, 0).y")
check(dots <= grid.height() - top, f"the dots are above the dock: {dots}")
click(grid, named("app-page-1"))
check(pages("page") == 1 and pages("selected") == per_page, "a dot, too")
QTest.qWait(400)
picture("app-grid-page-2")
key(Qt.Key.Key_Left)
check(pages("page") == 0, "arrows cross pages")
key(None, "app 3")
check(pages("pageCount") == 1 and pages("apps[0].name") == "App 3", "typing filters")
QTest.qWait(60)
press(grid, named("app-app3"), Qt.MouseButton.RightButton)
check(rows() == ["Open", "Keep in Dock"], "an app there has a menu")
picture("app-grid-menu")
press(popup(), "item.entry && item.entry.id === 'pin'")
check(wait(lambda: js("config.user.pinned") == ["tom-settings", "files", "foot", "web", "app3"], 3), "which puts it in the dock")
grid.requestActivate()
QTest.qWait(50)
key(Qt.Key.Key_Return)
check(quickshell.commands[-1] == ["app3"] and js("surfaces.current") == "", "Enter starts the app and closes the grid")
js("surfaces.open('launcher', null)")
QTest.qWait(50)
key(Qt.Key.Key_Escape)
check(js("surfaces.current") == "", "Escape closes it")

# --- search ------------------------------------------------------------------------
field = lambda what: search(panel("search"), named("search-panel"), "item." + what)
groups = lambda: field("results.map(r => r.group).filter((g, i, all) => all.indexOf(g) === i)")
press(bar, "item.surface === 'search'")
check(js("surfaces.current") == "search", "the bar opens search")
check(field("results.length") == 0, "which starts as a field alone")
picture("search-empty")
key(None, "page")
check(field("results.slice(0, 1).map(r => r.kind + r.title).join()") == "windowPage one" and field("results[1].title") == "Page two", "it finds open windows")
key(Qt.Key.Key_Tab)
check(field("selected") == 1, "Tab goes on")
key(Qt.Key.Key_Backtab)
key(Qt.Key.Key_Down)
check(field("selected") == 1, "and so do the arrows")
picture("search-windows")
key(Qt.Key.Key_Return)
check(js("surfaces.current") == "", "Enter closes search")
js("surfaces.open('search', null)")
check(wait(lambda: js("shortcuts.localized.length") > 0), "shortcuts are read for it")
QTest.qWait(50)
key(None, "lock")
check({"Settings", "Actions", "Keyboard shortcuts"} & set(groups()) == set(groups()) and "Keyboard shortcuts" == groups()[-1],
      f"results are in groups, shortcuts last: {groups()}")
picture("search-groups")
key(Qt.Key.Key_Escape)
check(js("surfaces.current") == "", "Escape closes it")
js("surfaces.open('search', null)")
QTest.qWait(50)
key(None, "qqqq")
check(field("results.length") == 0 and search(panel("search"), named("search-more"), "item.visible"), "nothing found leads to Install Software")
picture("search-nothing")
QTest.mouseClick(panel("search"), Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, QPoint(5, 200))
check(js("surfaces.current") == "", "a click outside closes it")

# --- both search fields are large, on every screen ---------------------------------------
FIELD = """(function() {
  var found = null
  ;(function look(item) {
    if (found || !item.visible) return
    if (item.objectName === '%s') { found = item; return }
    for (var i = 0; i < item.children.length; i++) look(item.children[i])
  })(contentItem)
  if (!found) return null
  var at = found.mapToItem(null, 0, 0), texts = [], glyph = 0
  ;(function look(item) {
    if (item.contentHeight !== undefined && item.font !== undefined) texts.push([item.font.pointSize, item.contentHeight, item.mapToItem(found, 0, 0).x])
    if (item.paths !== undefined) glyph = item.size
    for (var i = 0; i < item.children.length; i++) look(item.children[i])
  })(found)
  return JSON.stringify({ x: at.x, y: at.y, width: found.width, height: found.height, border: found.border.width, glyph: glyph, texts: texts })
})()"""
for surface, name_of, widest in (("search", "search-field", 664), ("launcher", "app-search", 560)):
    for width, height in ((1280, 800), (1920, 1080), (1366, 768), (1024, 768), (800, 600), (640, 480)):
        js(f"surfaces.open('{surface}', null)")
        QTest.qWait(60)
        window, where = panel(surface), f"{surface} on {width} x {height}"
        window.setWidth(width)
        window.setHeight(height)
        QTest.qWait(60)
        box = json.loads(js(FIELD % name_of, window))
        check(box["height"] >= 56 and box["glyph"] >= 26 and min(size for size, _, _ in box["texts"]) >= js("theme.typography.ui_size") * 2 - 0.01,
              f"{where}: a large field with large letters: {box}")
        check(max(tall for _, tall, _ in box["texts"]) <= box["height"] and min(x for _, _, x in box["texts"]) >= 16 + 26, f"{where}: with room around them")
        check(box["x"] >= 8 and box["y"] >= 8 and box["x"] + box["width"] <= width - 8 and abs(box["x"] * 2 + box["width"] - width) <= 1
              and (box["width"] == widest or width < 800), f"{where}: in the middle, and all of it is there")
        if surface == "launcher":
            field_box = search(window, named("app-search"), "[item.color.a, item.border.width]")
            typing = search(window, "item.activeFocus && item.Accessible.name === 'Search apps'", "true")
            check(box["border"] == 0 and field_box[1] == 0 and typing is True,
                  f"{where}: the launchpad field has a neutral fill and no outline, also focused: {field_box} {typing}")
            check(field_box[0] > 0, f"{where}: the launchpad field keeps its fill")
        key(None, "app")
        QTest.qWait(60)
        after = json.loads(js(FIELD % name_of, window))
        if surface == "search":
            card = search(window, named("panel-host"), "[item.y, item.y + item.height]")
            count = field("results.length")
            check(count >= 8 and card[0] >= 0 and card[1] <= height and abs(after["y"] - card[0] - 8) < 0.1, f"{where}: with results below it, on the screen: {count} {card} {after['y']}")
        else:
            cells = search(window, named("app-pages"), "[item.mapToItem(null, 0, 0).y, item.height, item.contentItem.children.length]")
            check(cells[0] >= after["y"] + after["height"] + 12 and cells[1] >= 132, f"{where}: with at least a row of apps below it: {cells}")
        if width == 1280:
            picture(f"{surface}-large-field")
            check(surface == "search" or js(f"(function look(item) {{ if (item.pageCount !== undefined) return item.rows; for (var i = 0; i < item.children.length; i++) {{ var found = look(item.children[i]); if (found !== null) return found }} return null }})(contentItem)", window) == 3, "the compact app grid fits three rows")
        key(Qt.Key.Key_Escape)
        check(js("surfaces.current") == "", f"{where}: Escape closes it")

# --- keyboard shortcuts from the Tom menu ------------------------------------------------
press(bar, "item.surface === 'menu'")
opened_menu = panel("menu")
check(opened_menu is not None and "Keyboard Shortcuts" in search(opened_menu, named("menu-panel"), "item.entries.map(e => e.title)"), "the Tom menu offers the keyboard shortcuts")
picture("tom-menu")
press(opened_menu, "item.entry && item.entry.id === 'shortcuts'")
check(js("surfaces.current") == "shortcuts" and panel("menu") is None, "a click opens their list and closes the menu")
check(wait(lambda: js("shortcuts.groups.length") > 0) and wait(lambda: js("activeFocusItem !== null && activeFocusItem.contentY !== undefined", panel("shortcuts")), 3), "which has the keyboard")
picture("tom-menu-shortcuts")
key(Qt.Key.Key_Escape)
check(js("surfaces.current") == "" and panel("shortcuts") is None, "Escape closes it, and does not lead back to the menu")
press(bar, "item.surface === 'menu'")
opened_menu = panel("menu")
at_row = lambda: search(opened_menu, named("menu-panel"), "item.entries[item.selected].id")
wait(lambda: search(opened_menu, named("menu-panel"), "item.activeFocus") is True)
for _ in range(20):
    if at_row() == "shortcuts":
        break
    key(Qt.Key.Key_Down)
key(Qt.Key.Key_Return)
check(js("surfaces.current") == "shortcuts", "the arrows and Enter open it, too")
QTest.mouseClick(panel("shortcuts"), Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, QPoint(4, 400))
check(js("surfaces.current") == "", "a click beside it closes it")

# --- the bar under the pointer --------------------------------------------------------
ITEMS = ("(function all(item) { if (!item.visible) return []; var found = item.quiet !== undefined && item.width > 0 ? [item] : [];"
         " for (var i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i])); return found })(contentItem)")
spots = js(ITEMS + ".map(item => item.mapToItem(null, item.width / 2, item.height / 2))", bar)
colors = lambda: js(ITEMS + ".map(item => [String(item.color), item.highlighted])", bar)
QTest.mouseMove(dock, QPoint(4, 2))
still = colors()
check(len(spots) >= 7 and all(color == "#00000000" and not on for color, on in still), f"nothing in the bar is lit: {len(spots)} items")
moved = []
for spot in spots:
    QTest.mouseMove(bar, spot.toPoint())
    QTest.qWait(20)
    moved.append(colors())
QTest.qWait(600)
check(all(state == still for state in moved) and "tooltip" not in names(), f"and pointing at any of it changes nothing: {[state for state in moved if state != still][:1]} {names()}")
clock = "item.objectName === 'bar-clock'"
press(bar, clock)
check(search(bar, clock, "item.highlighted") is True and search(bar, clock, "String(item.color)") != "#00000000", "a click opens a panel and lights its item")
key(Qt.Key.Key_Escape)
check(search(bar, clock, "item.highlighted") is False and search(bar, clock, "String(item.color)") == "#00000000", "until it closes")

# --- the pill of the active item -------------------------------------------------------
PILL = """(function all(item) {
  if (!item.visible) return null
  if (item.quiet === true && item.highlighted) {
    var at = item.mapToItem(null, 0, 0), row = item.contentWidth === undefined ? null : item
    var tallest = 0
    ;(function texts(part) {
      if (part.contentHeight !== undefined && part.visible) tallest = Math.max(tallest, part.contentHeight)
      for (var i = 0; i < part.children.length; i++) texts(part.children[i])
    })(item)
    return JSON.stringify([at.x, at.y, item.width, item.height, item.radius, item.color.a, String(Qt.alpha(item.color, 1)), row ? row.contentWidth : 0, tallest])
  }
  for (var i = 0; i < item.children.length; i++) { var found = all(item.children[i]); if (found) return found }
  return null
})(contentItem)"""


def pill():
    return json.loads(js(PILL, bar) or "[]")


def at(x, y):
    QTest.mouseClick(bar, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, QPoint(x, y))
    QTest.qWait(80)


tall, wide, chosen = js("skin.layout.bar.height"), bar.width(), js("theme.id")
for theme in ("tom-dark", "tom-light"):
    tom("theme", "set", theme)
    check(wait(lambda: js("theme.id") == theme), f"{theme} is the theme")
    for roundness in (0, 100, 200):
        js(f"skin.preview('appearance.roundness', {roundness})")
        for surface, opener in (("menu", "item.surface === 'menu'"), ("wifi", "item.surface === 'wifi'"), ("notification-center", clock)):
            press(bar, opener)
            x, y, width, height, radius, alpha, color, inside, text = pill()
            where = f"{theme}, roundness {roundness}: {surface}"
            check(bar.height() == tall == 30 and 2 <= y <= 5 and abs(y * 2 + height - tall) < 0.01, f"{where} is a pill inside a bar that keeps its height: {y} {height} {bar.height()}")
            check(radius == (height / 2 if roundness else 0), f"{where} has round ends, or square ones without roundness: {radius}")
            check(abs(alpha - (0.10 if theme == "tom-light" else 0.16)) < 0.01 and color == js("theme.colors.foreground"), f"{where} is a neutral pill, and lets the bar through: {alpha} {color}")
            check(x >= y - 0.01 and x + width <= wide - y + 0.01, f"{where} is as far from the ends of the bar: {x} {x + width}")
            check(inside <= width + 0.01 and text <= height, f"{where} holds all that is on it: {inside} {width} {text} {height}")
        check(harness.contrast(bar, "item.text && item.parent.parent.parent.objectName === 'bar-clock'") >= 4.5, f"{theme}, roundness {roundness}: the time is readable on it")
        shoot(f"{STYLE}-pill-{theme}-{roundness}")
        js("surfaces.close()")
    js("skin.endPreview()")
tom("theme", "set", chosen)
wait(lambda: js("theme.id") == chosen)
# The corners of the screen are the easiest places to hit.
# Not 0, 0, which Qt's tests take for the middle.
at(1, 0)
check(js("surfaces.current") == "menu", "a click in the corner of the screen opens the menu")
js("surfaces.close()")
at(wide - 1, 0)
check(js("surfaces.current") == "notification-center", "in the other one the notifications")
js("surfaces.close()")
at(4, tall - 1)
check(js("surfaces.current") == "menu", "and so does the lower edge of the bar")
js("surfaces.close()")
QTest.mouseMove(dock, QPoint(4, 2))

# --- menus of the bar ----------------------------------------------------------------
press(bar, named("bar-app"))
check(rows()[0] == "New Window" and rows()[-1] == "Quit" and "Hide Others" in rows(), f"the app has a menu: {rows()}")
menu_radius = search(popup(), "item.floating === true", "item.radius")
row_radius = search(popup(), "item.entry && item.entry.title === 'New Window' && item.radius !== undefined", "item.radius")
menu_pad = js("pad", popup())
check(menu_radius == js("skin.radius.menu") and row_radius == js("skin.radius.item")
      and menu_pad is not None and abs(menu_radius - (row_radius + menu_pad)) <= 0.5,
      f"the popup menu and its rows are concentric: {menu_radius} vs {row_radius} + {menu_pad}")
hung = js("[anchor.rect.y, anchor.rect.height]", popup())
check(hung == [0, tall] and pill()[4] == pill()[3] / 2, f"at the edge of the bar, and its name on a pill: {hung}")
picture("app-menu-active")
QTest.keyClick(popup(), Qt.Key.Key_Right)
QTest.qWait(80)
check("Minimize" in rows() and rows()[-2:] == ["Page one", "Page two"], f"Right leads to its windows: {rows()}")
picture("app-menu-windows")
press(popup(), "item.entry && item.entry.id === 'float'")
requests = probe("import Quickshell.Hyprland; QtObject { property var all: Hyprland.dispatched }")
check(requests.property("all").toVariant()[-1] == 'hl.dsp.window.float({ action = "toggle", window = "address:0xa1" })',
      "whose actions go to the active window")
press(bar, named("bar-app"))
QTest.mouseMove(bar, middle(bar, named("bar-windows")))
QTest.qWait(80)
check(rows()[0] == "New Window", "pointing at the next menu does nothing")
QTest.keyClick(popup(), Qt.Key.Key_Escape)
press(bar, "item.surface === 'wifi'")
check(js("surfaces.page") == "wifi", "a status item opens its panel")
QTest.mouseMove(bar, middle(bar, "item.objectName === 'bar-clock'"))
QTest.qWait(80)
check(js("surfaces.page") == "wifi", "and pointing at another one leaves it open")
press(bar, "item.objectName === 'bar-clock'")
check(js("surfaces.current") == "notification-center", "until that one is clicked")
QTest.mouseClick(bar, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, QPoint(bar.width() // 2, 5))
check(js("surfaces.current") == "", "a click on the bar itself closes it")

# --- the two centers -------------------------------------------------------------------
js("surfaces.open('notification-center', null)")
QTest.qWait(80)
press(panel("notification-center"), named("do-not-disturb"))
check(js("notifications.doNotDisturb") is True, "notifications can be silenced where they are listed")
picture("notifications-silenced")
press(panel("notification-center"), named("do-not-disturb"))
js("surfaces.open('action-center', null)")
QTest.qWait(80)
picture("control-center")
center = panel("action-center")
center_panel_radius = search(center, named("panel-host"), "item.radius")
center_tile_radius = search(center, "item.objectName && item.objectName.indexOf('tile-') === 0 && item.radius !== undefined", "item.radius")
check(center_panel_radius == js("skin.radius.panel") and center_tile_radius == js("skin.radius.card")
      and center_tile_radius < center_panel_radius,
      f"the Action Center tiles nest inside the panel: {center_tile_radius} in {center_panel_radius}")
dark = js("theme.mode") == "dark"
press(panel("action-center"), named("tile-Dark Mode"))
check(quickshell.commands[-1][1:] == ["settings", "set", "appearance.mode", "light" if dark else "dark"], "a tile changes between the light and the dark theme")
js("surfaces.close()")

# --- switching windows ---------------------------------------------------------------------
probe("import Quickshell.Wayland; QtObject { Component.onCompleted: { ToplevelManager.first.activated = true;"
      " ToplevelManager.second.activated = false; ToplevelManager.unknown.activated = false } }")
tops = probe("import Quickshell.Wayland; QtObject { property var on: ToplevelManager.toplevels.values.map(w => w.activated) }")
state = lambda what: js("switcher." + what)
js("switcher.step(1)")
check(state("active") is True and state("shown") is False, "a short press shows nothing")
check(state("entries.map(e => e.windows.length)") == [2, 1] and state("index") == 1, "apps are switched, starting at the last one")
js("switcher.finish()")
check(wait(lambda: js("on[2]", tops), 2) and state("active") is False, "letting go goes there")
probe("import Quickshell.Wayland; QtObject { Component.onCompleted: ToplevelManager.unknown.activated = false }")
js("switcher.step(1)")
check(wait(lambda: state("shown") and "tom-switcher" in names(), 2), "holding the key shows the apps")
picture("switcher")
key(Qt.Key.Key_Tab)
check(state("index") == 0, "Tab goes on, around the end")
key(Qt.Key.Key_Down)
check(state("target.title") == "Page two", "Down goes through the windows of the app")
picture("switcher-inside")
key(Qt.Key.Key_Escape)
check(state("active") is False and "tom-switcher" not in names(), "Escape stays")

# --- overview -----------------------------------------------------------------------------------
js("surfaces.open('overview', null)")
QTest.qWait(100)
over = panel("overview")
check([search(over, named("window-" + a), "true") for a in ("a1", "b2", "c3")] == [True, True, None], "the workspace's windows are shown")
check([search(over, named(f"space-{n}"), "true") for n in range(1, 5)] == [True, True, True, None], "with the workspaces and a new one")
picture("overview")
QTest.mouseMove(over, middle(over, named("window-b2")))
QTest.qWait(50)
closer = "item.glyph === 'close' && item.visible"
check(search(over, closer, "item.idleColor.a") == 1 and search(over, closer, "item.color.a") == 1, "the close button hides the picture under it")
shoot(f"{STYLE}-overview-close")
start, end = middle(over, named("window-b2")), middle(over, named("space-2"))
QTest.mousePress(over, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, start)
for part in range(1, 11):
    QTest.mouseMove(over, start + (end - start) * part / 10)
    QTest.qWait(10)
picture("overview-drag")
QTest.mouseRelease(over, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, end)
QTest.qWait(50)
check(js("all", requests)[-1] == 'hl.dsp.window.move({ workspace = "2", follow = false, window = "address:0xb2" })',
      "a window dragged onto a workspace moves there")
key(Qt.Key.Key_Right)
key(Qt.Key.Key_Return)
check(js("surfaces.current") == "" and wait(lambda: js("on[1]", tops), 2), "the arrows choose a window, Enter goes to it")

# --- standalone windows without custom decorations -----------------------------------------------
check(js("surfaces.open('window-menu', null)") == "", "the removed window-menu surface does not open")
js("settings.open('')")
QTest.qWait(200)
wait(lambda: js("settings.reading !== null && !settings.busy"))
window = next(w for w in panels() if w.title() == "Settings")
picture("window-no-custom-titlebar")
settings_field_radius = search(window, named("settings-search"), "item.radius")
settings_group_radius = search(window, f"item.clip === true && item.color !== undefined && Math.abs(item.radius - {js('skin.radius.card')}) < 0.01", "item.radius")
check(settings_field_radius == js("skin.radius.field") and settings_group_radius == js("skin.radius.card"),
      f"Settings pairs card and field corners: card {settings_group_radius}, field {settings_field_radius}")
check(search(window, "item.objectName && item.objectName.indexOf('chr' + 'ome-') === 0", "true") is None,
      "Tom's windows have no title-bar buttons")
QTest.mouseClick(window, Qt.MouseButton.RightButton, Qt.KeyboardModifier.NoModifier, QPoint(window.width() // 2, 8))
QTest.qWait(80)
check(js("surfaces.current") == "", "a right click on a window does not open a title-bar menu")
js("settings.close()")
check(wait(lambda: js("settings.active") is False) and wait(lambda: next((w for w in panels() if w.title() == "Settings"), None) is None),
      "the standalone window closes without a title-bar button")

# --- the dock again: badges, and dragging in and out -----------------------------------------------
from PySide6.QtCore import Q_ARG, QMetaObject
badge = lambda app: search(dock, f"{named('dock-badge')} && item.parent.parent.objectName === 'dock-{app}'", "true")
for sender in ("Foot", "Foot", "Nobody"):
    QMetaObject.invokeMethod(js("notifications.children[0]"), "send", Qt.ConnectionType.DirectConnection,
                             *[Q_ARG("QVariant", value) for value in (sender, "Hello", 1)])
QTest.qWait(80)
check(js("notifications.waiting") == {"foot": 2} and badge("foot") and not badge("web"), "a badge counts what came in for an app")
picture("dock-badge")
js("notifications.clear()")
check(js("notifications.waiting") == {} and not badge("foot"), "and goes with the notifications")

pinned = lambda: js("config.user.pinned")
check(search(dock, shelf, "item.mapToItem(null, 0, 0).y >= item.height * 1.5"), "the dock's window has room to drag an app away")
check(pinned() == ["tom-settings", "files", "foot", "web", "app3"], "five apps are pinned")
drag(dock, middle(dock, named("dock-app3")), QPoint(0, -160))
check(wait(lambda: pinned() == ["tom-settings", "files", "foot", "web"], 3), "an app dragged off the dock leaves it")
js("surfaces.open('launcher', null)")
QTest.qWait(100)
grid = panel("launcher")
key(None, "app 4")
QTest.qWait(60)
start = middle(grid, named("app-app4"))
drag(grid, start, QPoint(60, 0))
check(pinned() == ["tom-settings", "files", "foot", "web"], "an app dropped elsewhere in the grid stays out")
goal = QPoint(8, grid.height() - 10)
QTest.mousePress(grid, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, start)
for part in range(1, 11):
    QTest.mouseMove(grid, start + (goal - start) * part / 10)
    QTest.qWait(10)
picture("grid-to-dock")
QTest.mouseRelease(grid, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, goal)
check(wait(lambda: pinned() == ["app4", "tom-settings", "files", "foot", "web"], 3), f"dropped on the dock it is kept where it was let go: {pinned()}")

opened = probe("import Quickshell.Wayland; QtObject { property var on: ToplevelManager.toplevels.values }")
# --- Tom's own windows -----------------------------------------------------------------------------
js("surfaces.close()")
js("on[1].appId = 'tom-settings'; on[1].title = 'Help'", opened)
QTest.qWait(80)
check(js("windows.list[1].name") == "Help" and js("windows.list[1].app") == "tom-help", "Help is known by its title")
mark = lambda app: search(dock, f"{named('dock-mark')} && item.visible && item.parent.app === '{app}'", "true")
check(mark("tom-help"), "it is in the dock, with a mark")
js("on[1].title = 'Settings'", opened)
QTest.qWait(80)
check(js("windows.list[1].name") == "Settings" and mark("tom-settings") and not mark("tom-help"), "and Settings by its own")
picture("dock-own")

# --- halves ------------------------------------------------------------------------------------------
js("windows.act('right-half', windows.list[0].handle)")
check(js("all", requests)[-1] == 'hl.dsp.window.move({ direction = "right", window = "address:0xa1" })', "a tile goes to that side")
check(js("windows.halves(windows.list[0].handle)") is True and js("windows.halves(windows.list[2].handle)") is False, "a tile alone has no half")

# --- the dock with the keyboard ----------------------------------------------------------------------
js("surfaces.open('dock', null)")
QTest.qWait(60)
focused = lambda: js("activeFocusItem ? activeFocusItem.objectName : ''", dock)
check(focused() == "dock-app4", f"the dock has the keyboard on the first item: {focused()}")
QTest.keyClick(dock, Qt.Key.Key_Right)
first = focused()
QTest.keyClick(dock, Qt.Key.Key_End)
check(first == "dock-launcher" and focused() == "dock-trash", f"the arrows and End move past the line to the end places: {first} {focused()}")
for _ in range(5):
    QTest.keyClick(dock, Qt.Key.Key_Left)
check(focused() == "dock-tom-settings", f"Left reaches Settings before Files: {focused()}")
check(search(dock, f"item.objectName === '{focused()}'", "String(item.color)") in ("#00000000", "transparent"),
      "a focused dock icon paints no outer fill either")
QTest.keyClick(dock, Qt.Key.Key_Up)
QTest.qWait(80)
check(popup() is not None and rows()[-1] == "Quit", "the arrow away from the edge opens the menu")
QTest.keyClick(popup(), Qt.Key.Key_Escape)
QTest.qWait(60)
js("on[1].activated = false", opened)
QTest.keyClick(dock, Qt.Key.Key_Return)
check(wait(lambda: js("on[1].activated", opened), 2) and js("surfaces.current") == "", "Enter goes to the window and leaves the dock")

# --- two displays --------------------------------------------------------------------------------------
quickshell.plug({"name": "one", "x": 0, "width": 1280, "height": 800}, {"name": "two", "x": 1280, "width": 1280, "height": 800})
QTest.qWait(100)
js("surfaces.open('overview', null)")
QTest.qWait(120)
both = [w for w in panels() if name(w) == "tom-overview"]
shown = lambda w: [a for a in ("a1", "b2", "c3") if search(w, named("window-" + a), "true")]
check(sorted(map(shown, both)) == [["a1", "b2"], ["c3"]], f"each display shows its own workspace: {[shown(w) for w in both]}")
check(sorted(js("main", w) for w in both) == [False, True], "one of them has the keyboard")
used = next(w for w in both if js("main", w))
used.requestActivate()
wait(lambda: js("active", used))
QTest.qWait(60)
QTest.keyClick(used, Qt.Key.Key_Right, Qt.KeyboardModifier.ShiftModifier)
check(js("all", requests)[-1].startswith('hl.dsp.window.move({ monitor = "two", window = "address:0x'), "Shift and an arrow take a window to the next display")
press(next(w for w in both if not js("main", w)), named("space-3"))
check(js("all", requests)[-2:] == ['hl.dsp.focus({ monitor = "two" })', 'hl.dsp.focus({ workspace = "3" })'], "a new workspace starts on the display it was asked on")
js("surfaces.close()")

# --- a dock of any length, on any screen -----------------------------------------------------------------
def whole(width, height, count, *settings):
    """Whether the shelf and all in it, with room for the shadow, fits in the window and on the screen."""
    pins = json.dumps([f"app{n}" for n in range(1, count + 1)])
    js(f"config.savePins({pins})")
    quickshell.plug({"name": "one", "x": 0, "width": width, "height": height})
    wait(lambda: js("config.user.pinned.length") == count)
    QTest.qWait(80)
    window = panel("dock")
    box = search(window, shelf, "[item.x, item.y, item.x + item.width, item.y + item.height]")
    first, last = (search(window, named(f"dock-{app}"), "[item.mapToItem(item.parent.parent.parent, 0, 0).x, item.mapToItem(item.parent.parent.parent, 0, 0).y, item.width]")
                   for app in ("app1", f"app{count}"))
    along = 1 if box[3] - box[1] > box[2] - box[0] else 0
    length = (window.width(), window.height())[along]
    ends = box[along] >= 18 and box[along + 2] <= length - 18 and abs(box[along] + box[along + 2] - length) <= 1
    inside = first[along] >= 0 and last[along] + last[2] <= box[along + 2] - box[along]
    return ends and inside and min(box) >= 0 and box[2] <= window.width() and box[3] <= window.height() and length <= (width, height)[along], box, length


for width, height in ((1280, 800), (1024, 768), (1920, 1080), (640, 480)):
    for count in (1, 3, 5, 12) + ((30,) if width > 1000 else ()):
        fits, box, length = whole(width, height, count)
        check(fits, f"{count} pins on {width} x {height}: the whole dock is there: {box} of {length}")
tom("settings", "set", "dock.position", "left")
wait(lambda: js("config.user.dockPosition") == "left")
fits, box, length = whole(1280, 800, 12)
check(fits, f"also on the side: {box} of {length}")
tom("settings", "set", "dock.position", "bottom")
tom("settings", "set", "dock.magnification", "200")
wait(lambda: js("config.user.dockPosition") == "bottom" and js("config.user.dockMagnification") == 200)
fits, box, length = whole(1280, 800, 12)
check(fits, f"and with enlarged icons: {box} of {length}")
shoot(f"{STYLE}-dock-long")
(TMP / "geometry.json").write_text(json.dumps(geometry, indent=1))
finish()
