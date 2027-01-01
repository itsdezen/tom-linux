import QtQuick
import Quickshell
import Quickshell.Io
import "../models/MenuModel.js" as MenuModel
import "../models/HelpModel.js" as HelpModel
import "../models/SettingsModel.js" as SettingsModel

// The system menu and everything it can do. Appearance changes go through the
// tom CLI, so the menu, a terminal and Settings always agree.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var surfaces
  required property var settings
  required property var help
  required property var welcome
  required property var catalog
  required property var lock
  required property var capture
  property var themes: []
  property var styles: []

  readonly property string tom: config.tomPath + "/bin/tom"
  readonly property var tree: MenuModel.tree({
    themes: themes,
    styles: styles,
    theme: config.theme.id,
    style: config.style.id,
    sessionId: Quickshell.env("XDG_SESSION_ID") || "",
    unwelcomed: welcome.record.state === "closed",
    capture: { programs: capture.programs, recording: capture.recording }
  }, i18n.t)
  // What search offers: the menu, a few more, each Settings page and each Help topic.
  readonly property var leaves: MenuModel.leaves(tree).concat(MenuModel.extra(i18n.t), SettingsModel.actions(settings.view, i18n.t), HelpModel.actions(help.topics, i18n.t))

  function run(id) {
    var action = MenuModel.find(leaves, id)
    if (!action) return false
    if (action.confirm) {
      surfaces.open("confirm", surfaces.screen)
      surfaces.question = action
    } else {
      perform(action)
    }
    return true
  }

  function answer(accepted) {
    var action = surfaces.question
    surfaces.close()
    if (accepted && action) perform(action)
  }

  function perform(action) {
    if (action.run.surface) {
      surfaces.open(action.run.surface, surfaces.screen)
      return
    }
    surfaces.close()
    if (action.run.lock) {
      lock.lock()
      return
    }
    if (action.run.capture) {
      capture.run(action.run.capture)
      return
    }
    if (action.run.settings !== undefined) {
      settings.open(action.run.settings)
      return
    }
    if (action.run.help !== undefined) {
      help.open(action.run.help)
      return
    }
    if (action.run.catalog !== undefined) {
      catalog.open(action.run.catalog)
      return
    }
    if (action.run.modules !== undefined) {
      catalog.openModules(action.run.modules)
      return
    }
    if (action.run.welcome) {
      welcome.open()
      return
    }
    Quickshell.execDetached(action.run.tom ? [tom].concat(action.run.tom) : action.run.exec)
  }

  // Read again when the menu opens, so a new user theme shows up.
  function refresh() {
    capture.refresh()
    themeList.running = true
    styleList.running = true
  }

  function parse(text) {
    try { return JSON.parse(text) } catch (error) { return [] }
  }

  Component.onCompleted: refresh()

  Process {
    id: themeList
    command: [root.tom, "theme", "list", "--json"]
    stdout: StdioCollector { onStreamFinished: root.themes = root.parse(text) }
  }

  Process {
    id: styleList
    command: [root.tom, "style", "list", "--json"]
    stdout: StdioCollector { onStreamFinished: root.styles = root.parse(text) }
  }
}
