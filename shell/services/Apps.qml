import QtQuick
import Quickshell
import Quickshell.Io
import "../models/AppModel.js" as AppModel
import "../models/DockModel.js" as DockModel

// Installed applications. The list holds only entries the scan has confirmed,
// so it is empty until the first scan ends and a new app appears with the next.
Scope {
  id: root

  required property var config
  required property var i18n
  property var confirmed: null
  property bool rescan: false

  readonly property var list: AppModel.installed(DesktopEntries.applications.values, confirmed, config.user.hiddenApps)
  // The everyday launcher grid leaves out terminal tools, file-type viewers,
  // editors and configuration utilities; Search and the dock use the full list.
  readonly property var launcherApps: AppModel.launcherApps(list)
  // Installed terminals as choices for the default terminal setting.
  readonly property var terminals: AppModel.terminals(DesktopEntries.applications.values, confirmed)
  // Installed apps for the default-app and file-association settings.
  readonly property var browsers: AppModel.browsers(DesktopEntries.applications.values, confirmed)
  readonly property var editors: AppModel.editors(DesktopEntries.applications.values, confirmed)
  readonly property var fileManagers: AppModel.fileManagers(DesktopEntries.applications.values, confirmed)
  readonly property var images: AppModel.images(DesktopEntries.applications.values, confirmed)
  readonly property var documents: AppModel.documents(DesktopEntries.applications.values, confirmed)
  readonly property var archives: AppModel.archives(DesktopEntries.applications.values, confirmed)
  readonly property var audio: AppModel.audio(DesktopEntries.applications.values, confirmed)
  readonly property var video: AppModel.video(DesktopEntries.applications.values, confirmed)

  // The apps kept in the dock, by id.
  readonly property var pins: DockModel.effectivePins(config.user.pinned, list)

  // The shell's own windows, and with them every app that can have one.
  readonly property var own: AppModel.own(list, i18n.t)
  readonly property var known: list.concat(own.filter(function(app) { return app.own }))

  function forWindow(appId, title) {
    return appId === AppModel.OWN ? AppModel.ownWindow(own, title, i18n.t) : AppModel.forWindow(list, appId)
  }

  function forNotification(desktopEntry, appName) { return AppModel.forNotification(list, desktopEntry, appName) }

  function entry(id) { return AppModel.byId(list, id) ? DesktopEntries.byId(id) : null }

  // What else the app offers to start with, such as a private window: { id, name }.
  function actions(id) {
    var found = entry(id)
    return found ? AppModel.actions(found.actions) : []
  }

  // Starts the app, or one of its actions.
  function launch(id, action) {
    var app = entry(id)
    var source = app && action ? app.actions.find(function(item) { return item.id === action }) : app
    var command = source ? AppModel.launchCommand(source.command, app.runInTerminal, config.user.terminal) : []
    if (command.length === 0) return false
    Quickshell.execDetached({ command: command, workingDirectory: app.workingDirectory })
    return true
  }

  function refresh() {
    if (scan.running) rescan = true
    else scan.running = true
  }

  Component.onCompleted: refresh()

  // A package transaction changes many entries at once.
  Timer { id: settle; interval: 300; onTriggered: root.refresh() }

  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() { settle.restart() }
  }

  Process {
    id: scan
    command: ["bash", Quickshell.shellDir + "/services/desktop-entries.sh"]
    stdout: StdioCollector { onStreamFinished: root.confirmed = AppModel.parseScan(text) }
    onExited: {
      if (!root.rescan) return
      root.rescan = false
      settle.restart()
    }
  }
}
