import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../models/StatusModel.js" as Status

// Workspaces, read from Hyprland. The only service that knows the compositor.
Scope {
  id: root

  required property var config
  required property var skin
  readonly property string mode: config.workspaceMode

  // Special workspaces have negative ids and stay out of the bar.
  readonly property var list: Hyprland.workspaces.values
    .filter(function(workspace) { return workspace.id > 0 })
    .map(function(workspace) {
      return { id: workspace.id, name: workspace.name, active: workspace.active, focused: workspace.focused,
        urgent: workspace.urgent, windows: workspace.toplevels ? workspace.toplevels.values.length : 0 }
    })

  readonly property int total: Status.workspaceTotal(mode)
  readonly property int limit: Status.workspaceLimit(mode, skin.layout.workspaces.show)
  readonly property int focusedId: {
    var active = 0
    for (var i = 0; i < list.length; i++) {
      if (list[i].focused) return list[i].id
      if (list[i].active && active < 1) active = list[i].id
    }
    return active
  }

  // First workspace id in the sliding window of the number-mode bar.
  property int first: 1
  readonly property var entries: Status.workspaces(list, limit, mode, first)

  function syncWindow() {
    var next = Status.workspaceWindow(focusedId, first, total, limit)
    if (next !== first) first = next
  }
  onFocusedIdChanged: syncWindow()
  onModeChanged: {
    first = 1
    syncWindow()
  }
  onLimitChanged: {
    first = 1
    syncWindow()
  }
  Component.onCompleted: syncWindow()

  // One wheel step through the workspaces of the active mode.
  function step(steps) {
    var direction = steps > 0 ? -1 : steps < 0 ? 1 : 0
    if (direction === 0) return
    var from = focusedId > 0 ? focusedId : first
    var next = from + direction
    if (next < 1 || next > total) return
    first = Status.workspaceWindow(next, first, total, limit)
    activate(next)
  }

  // Also one that does not exist yet, which then starts on `display`.
  function activate(id, display) {
    if (display && !list.some(function(workspace) { return workspace.id === id })) Hyprland.dispatch("hl.dsp.focus({ monitor = " + JSON.stringify(display) + " })")
    Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + Number(id) + "\" })")
  }
}
