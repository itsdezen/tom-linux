import QtQuick
import Quickshell
import Quickshell.Io
import "../models/ShortcutModel.js" as Model

// The cheat sheet, read from `tom keyboard cheatsheet` each time something that
// shows it opens, so it always has the keys that are in the user's files.
Scope {
  id: root

  required property var config
  required property var i18n
  // What shows shortcuts now, "" for nothing.
  required property string shownBy
  property var groups: []
  property string preset: ""
  property string error: ""
  // The same groups with translated titles, keeping the action ids.
  readonly property var localized: Model.localize(groups, i18n.t)

  // A reading under way may have missed the latest change.
  property bool again: false
  onShownByChanged: if (shownBy) refresh()
  function refresh() {
    if (reader.running) again = true
    else reader.running = true
  }

  Process {
    id: reader
    command: [root.config.tomPath + "/bin/tom", "keyboard", "cheatsheet", "--json"]
    stdout: StdioCollector { id: sheet }
    stderr: StdioCollector { id: problem }
    onExited: function(code) {
      var read = code === 0 ? Model.parse(sheet.text) : null
      root.error = read ? "" : Model.errorText(problem.text, root.i18n.t)
      if (read) {
        root.groups = read.groups
        root.preset = read.preset
      }
      if (root.again) {
        root.again = false
        root.refresh()
      }
    }
  }
}
