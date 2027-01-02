import QtQuick
import Quickshell
import Quickshell.Wayland
import "../models/WindowModel.js" as Model

// Open windows through the wlr foreign-toplevel protocol: the shell observes
// and activates windows but leaves their management to the compositor.
Scope {
  id: root

  required property var apps
  required property var actions

  // { app, active, title, handle }; app is "" when no installed app matches.
  readonly property var list: ToplevelManager.toplevels.values.map(function(toplevel) {
    var app = root.apps.forWindow(toplevel.appId, toplevel.title)
    return { app: app ? app.id : "", name: app ? app.name : toplevel.appId, icon: app ? app.icon : "",
      active: toplevel.activated, title: toplevel.title, handle: toplevel }
  })

  readonly property var activeHandle: ToplevelManager.activeToplevel
  readonly property var activeApp: activeHandle ? apps.forWindow(activeHandle.appId, activeHandle.title) : null
  readonly property string activeName: activeApp ? activeApp.name : activeHandle ? (activeHandle.title || activeHandle.appId) : ""

  // Handles by last use.
  property var order: []
  onActiveHandleChanged: order = Model.used(order.filter(function(handle) { return ToplevelManager.toplevels.values.indexOf(handle) >= 0 }), activeHandle)
  Component.onCompleted: order = Model.used(order, activeHandle)

  // Every window with what the compositor knows, the last used first.
  function recent() {
    return Model.recent(list.map(function(window) { return Object.assign({}, window, root.actions.info(window.handle)) }), order)
  }

  // An app's windows by last use, minimized ones last, with the compositor's
  // state so a click can restore one.
  function forApp(id) {
    var mine = list.filter(function(window) { return window.app === id })
    if (mine.length === 0) return []
    return Model.recent(mine.map(function(window) {
      return Object.assign({}, window, root.actions.info(window.handle))
    }), order)
  }

  // Do something with a window, by handle; see WindowModel.request().
  function act(action, handle, value) {
    if (!handle) return false
    if (action === "focus") return actions.focus(handle)
    else if (action === "close") handle.close()
    else if (action === "left-half" || action === "right-half") return actions.half(handle, action === "right-half")
    else return actions.run(action, actions.info(handle).address, value)
    return true
  }

  // Whether half of the screen makes sense: a tile without another beside it has
  // all of it.
  function halves(handle) {
    var info = actions.info(handle)
    return info.address !== "" && !info.minimized && (info.floating || list.some(function(window) {
      var other = window.handle === handle ? null : root.actions.info(window.handle)
      return other !== null && !other.floating && other.workspace === info.workspace
    }))
  }

  function closeActive() { act("close", activeHandle) }

  function quitActive() {
    if (activeApp) forApp(activeApp.id).forEach(function(window) { window.handle.close() })
    else closeActive()
  }

  // Minimize every window of one app, leaving its dock icon and restore.
  function hideApp(id) {
    forApp(id).forEach(function(window) { if (!window.minimized) root.act("minimize", window.handle) })
  }

  // The windows of the active app, or all the others.
  function hideActive(others) {
    if (!activeHandle) return
    var app = activeApp ? activeApp.id : "", appId = activeHandle.appId
    list.forEach(function(window) {
      if ((window.app === app && (app !== "" || window.handle.appId === appId)) !== others) root.act("minimize", window.handle)
    })
  }
}
