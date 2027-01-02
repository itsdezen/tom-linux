pragma Singleton
import QtQuick
import Quickshell.Wayland

QtObject {
  id: root
  signal rawEvent(var event)
  property var dispatched: []
  function dispatch(request) { dispatched = dispatched.concat([request]) }
  function refreshToplevels() {}
  function refreshMonitors() {}
  readonly property var monitors: ({ values: [
    { name: "one", activeWorkspace: workspaces.values[2], lastIpcObject: { reserved: [0, 30, 0, 70] } },
    { name: "two", activeWorkspace: workspaces.values[1], lastIpcObject: {} }
  ] })
  readonly property var focusedMonitor: ({ name: "one", x: 0, y: 0 })
  property var workspaceValues: [
    { id: -98, name: "special:minimized", active: false, focused: false, urgent: false, toplevels: ({ values: [1] }) },
    { id: 2, name: "2", active: false, focused: false, urgent: true, toplevels: ({ values: [1] }) },
    { id: 1, name: "1", active: true, focused: true, urgent: false, toplevels: ({ values: [1, 2] }) }
  ]
  property var workspaces: ({ values: workspaceValues })
  function focusWorkspace(id) {
    workspaceValues.forEach(function(workspace) {
      if (workspace.id > 0) { workspace.active = workspace.id === id; workspace.focused = workspace.id === id }
    })
    workspaces = ({ values: workspaceValues })
  }
  readonly property var focusedWorkspace: workspaces.values[2]
  function window(handle, address, workspace, x, y) {
    return { wayland: handle, address: address, workspace: workspaces.values[workspace], monitor: focusedMonitor,
      lastIpcObject: { at: [x, y], size: [900, 600], floating: false, fullscreen: 0, pinned: false } }
  }
  // The two of the browser here, the unknown one on workspace 2.
  readonly property var toplevels: ({ values: [
    window(ToplevelManager.first, "a1", 2, 0, 0), window(ToplevelManager.second, "b2", 2, 900, 0), window(ToplevelManager.unknown, "c3", 1, 0, 0)
  ] })
}
