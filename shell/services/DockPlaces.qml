import QtQuick
import Quickshell
import Quickshell.Io
import "../models/DockModel.js" as DockModel

// The Trash and Downloads places of the dock. services/dock-places.sh follows
// both folders and prints a line only when their state changes, so a desktop
// at rest updates nothing.
Scope {
  id: root

  property bool trashFull: false
  property string trashPath: ""
  property string downloadsPath: ""
  property var recent: []

  // Trash is not an xdg-open scheme: without a registered handler it falls
  // back to the browser. The helper opens it in the file manager instead.
  function openTrash() {
    Quickshell.execDetached(["bash", Quickshell.shellDir + "/services/open-trash.sh", trashPath])
  }

  Process {
    id: watcher
    running: true
    command: ["bash", Quickshell.shellDir + "/services/dock-places.sh"]
    stdout: SplitParser {
      onRead: function(line) {
        var state = DockModel.parsePlaces(line)
        if (!state) return
        root.trashFull = state.trashFull
        root.trashPath = state.trashPath
        root.downloadsPath = state.downloadsPath
        root.recent = state.recent
      }
    }
  }
}
