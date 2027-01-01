import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import "../models/DockModel.js" as DockModel
import "../models/NotificationModel.js" as NotificationModel

// The notification daemon. Notifications stay in the history until they are
// dismissed or their sender withdraws them; `toasts` are those popped up now.
Scope {
  id: root

  required property var i18n
  required property var apps
  required property var windows
  // Kept until logging out, so that a shell that starts again stays quiet.
  property bool doNotDisturb: quiet.path !== "" && quiet.text().trim() === "on"
  function setDoNotDisturb(on) {
    doNotDisturb = on
    if (quiet.path !== "") quiet.setText(on ? "on" : "")
  }
  property var toasts: []
  readonly property var history: server.trackedNotifications.values
  readonly property int count: history.length
  readonly property var groups: NotificationModel.groups(history.map(function(item) {
    return { app: item.appName, item: item }
  }), root.i18n.t)

  // For the dock: how many came in for each app since it was last used, by id.
  property var seen: []
  readonly property var owned: history.map(function(item) {
    var app = root.apps.forNotification(item.desktopEntry, item.appName)
    return { app: app ? app.id : "", item: item }
  })
  readonly property var waiting: NotificationModel.waiting(owned, seen)
  readonly property string using: windows.activeApp ? windows.activeApp.id : ""
  onUsingChanged: see()
  onOwnedChanged: see()
  function see() {
    var kept = seen.filter(function(item) { return history.indexOf(item) >= 0 })
    var fresh = owned.filter(function(row) { return using !== "" && row.app === using && kept.indexOf(row.item) < 0 })
    if (fresh.length > 0 || kept.length !== seen.length) seen = kept.concat(fresh.map(function(row) { return row.item }))
  }

  // Messages from the shell itself, sent like any other so that they are kept.
  function tell(title, text) { send("normal", title, text) }
  function warn(title, text) { send("critical", title, text) }
  function send(urgency, title, text) {
    Quickshell.execDetached(["notify-send", "--app-name=Tom", "--urgency=" + urgency, title, text])
  }

  function hideToast(item) {
    toasts = toasts.filter(function(toast) { return toast !== item })
  }

  // What a click does: what the sender offers for it, or else the app's window.
  // Without either nothing happens.
  function target(item) {
    var action = item.actions.find(function(action) { return action.identifier === "default" }) || null
    var app = apps.forNotification(item.desktopEntry, item.appName)
    var open = app ? windows.forApp(app.id) : []
    return { action: action, window: open.length > 0 ? open[Math.max(DockModel.clickTarget(open), 0)] : null }
  }
  function activate(item) {
    var found = target(item)
    if (!found.action && !found.window) return false
    if (found.action) found.action.invoke()
    if (found.window) found.window.handle.activate()
    // An action takes most notifications away by itself.
    if (history.indexOf(item) >= 0) item.dismiss()
    return true
  }

  function clear() {
    history.slice().forEach(function(item) { item.dismiss() })
  }

  function clearGroup(app) {
    var group = groups.find(function(item) { return item.app === app })
    if (group) group.rows.forEach(function(row) { row.item.dismiss() })
  }

  // How long a toast stays; 0 means until dismissed.
  function duration(item) {
    return NotificationModel.toastDuration(item.urgency, item.expireTimeout)
  }

  NotificationServer {
    id: server

    keepOnReload: true
    persistenceSupported: true
    actionsSupported: true
    imageSupported: true
    // Bodies are shown as plain text: markup could load remote images.
    bodyMarkupSupported: false

    onNotification: function(item) {
      item.tracked = true
      item.closed.connect(function() { root.hideToast(item) })
      // Restored after a reload: already seen.
      if (item.lastGeneration || !NotificationModel.showsToast(item.urgency, root.doNotDisturb)) return
      root.toasts = root.toasts.concat([item]).slice(-4)
    }
  }

  FileView {
    id: quiet
    path: Quickshell.env("XDG_RUNTIME_DIR") ? Quickshell.env("XDG_RUNTIME_DIR") + "/tom-do-not-disturb" : ""
    blockLoading: true
    printErrors: false
  }
}
