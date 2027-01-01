import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../models/DockModel.js" as DockModel
import "../models/WindowModel.js" as Model

// What the compositor knows about windows and does with them: address, place,
// workspace, minimizing and the like. Like services/Workspaces.qml, it is one
// of the few that know Hyprland.
Scope {
  id: root

  required property var skin
  readonly property string minimized: "special:minimized"
  readonly property var displays: Quickshell.screens.map(function(screen) { return screen.name })
  readonly property int workspace: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1

  function toplevel(handle) {
    return Hyprland.toplevels.values.find(function(item) { return item.wayland === handle }) || null
  }

  // The fields of WindowModel.js that come from the compositor.
  function info(handle) {
    var found = toplevel(handle)
    if (!found) return { address: "", workspace: 0, minimized: false, floating: false, maximized: false, fullscreen: false, pinned: false, display: "", x: 0, y: 0, width: 0, height: 0 }
    var raw = found.lastIpcObject || {}
    var at = raw.at || [0, 0], size = raw.size || [0, 0]
    return {
      address: found.address, workspace: found.workspace ? found.workspace.id : 0,
      minimized: !!found.workspace && found.workspace.name === minimized,
      floating: raw.floating === true, maximized: raw.fullscreen === 1, fullscreen: raw.fullscreen === 2, pinned: raw.pinned === true,
      display: found.monitor ? found.monitor.name : "", x: at[0], y: at[1], width: size[0], height: size[1]
    }
  }

  // The display in use, and what each one shows.
  readonly property string display: Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
  // The display to the left (-1) or right (1) of one, or "".
  function beside(name, step) {
    var row = Quickshell.screens.slice().sort(function(a, b) { return a.x - b.x })
    var next = row[row.findIndex(function(screen) { return screen.name === name }) + step]
    return next ? next.name : ""
  }
  function monitor(name) { return Hyprland.monitors.values.find(function(item) { return item.name === name }) || null }
  function workspaceOn(name) {
    var found = monitor(name)
    return found && found.activeWorkspace ? found.activeWorkspace.id : workspace
  }

  // Places and states are read when something shows them.
  function refresh() {
    Hyprland.refreshMonitors()
    Hyprland.refreshToplevels()
  }

  // Bring a window forward; a minimized one comes back from its app's icon.
  function focus(handle) {
    if (!handle) return false
    var now = info(handle)
    if (now.minimized && now.address !== "") return run("focus", now.address)
    handle.activate()
    return true
  }

  function run(action, address, value) {
    var request = Model.request(action, address, value)
    if (!request) return false
    Hyprland.dispatch(request)
    return true
  }

  // Half of its display: among tiles as the shortcuts do it, while a floating
  // window gets the size and place.
  function half(handle, right) {
    var now = info(handle)
    if (!now.address) return false
    if (now.maximized || now.fullscreen) run(now.maximized ? "maximize" : "fullscreen", now.address)
    if (!now.floating) return run("tile", now.address, right ? "right" : "left")
    var screen = Quickshell.screens.find(function(item) { return item.name === now.display }), found = monitor(now.display)
    if (!screen || !found) return false
    var raw = found.lastIpcObject || {}
    var place = Model.half(screen, raw.reserved || [0, 0, 0, 0], skin.window.gaps_out, right)
    return run("resize", now.address, place) && run("place", now.address, place)
  }

  // The height for a window of Tom's own that opens in the middle of the display
  // in use.
  function fitHeight(wanted) {
    var screen = Quickshell.screens.find(function(item) { return item.name === display }) || Quickshell.screens[0]
    var raw = (monitor(display) || {}).lastIpcObject || {}, reserved = (raw.reserved || [0, 0, 0, 0]).slice()
    var layout = skin.layout, dock = DockModel.settings(layout.dock, skin.config.user)
    var sides = { top: 1, bottom: 3 }
    function keep(side, size) { if (sides[side]) reserved[sides[side]] = Math.max(reserved[sides[side]], size) }
    keep(layout.bar.position, layout.bar.height)
    if (dock.enabled && !dock.autohide) keep(dock.position, dock.icon_size + 16 + skin.window.gaps_out / 2)
    return Model.fitHeight(wanted, screen && screen.height || 0, reserved)
  }
}
