import QtQuick
import Quickshell
import Quickshell.Io
import "../models/ClipboardModel.js" as Model

// What was copied before, if keyboard.clipboard-history is on. cliphist keeps it
// in the runtime folder: in memory, only for the user, gone after logging out.
// It leaves out what password managers mark as secret.
Scope {
  id: root

  required property var config
  required property var surfaces

  property bool installed: false
  property var rows: []
  readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
  // Nowhere else, or it would end up on the disk.
  readonly property bool enabled: config.user.clipboardHistory && runtime !== ""
  readonly property string store: runtime + "/tom-clipboard/db"
  readonly property bool shown: surfaces.current === "clipboard"

  onShownChanged: if (shown) refresh()
  onEnabledChanged: if (!enabled) clear()
  // It may have been turned off while the shell was not running.
  Component.onCompleted: if (!enabled) clear()

  function refresh() {
    if (enabled && installed) list.running = true
    else rows = []
  }
  function turnOn() {
    Quickshell.execDetached([config.tomPath + "/bin/tom", "settings", "set", "keyboard.clipboard-history", "true"])
  }
  function clear() {
    rows = []
    if (runtime) forget.running = true
  }
  function paste(id) {
    surfaces.close()
    Quickshell.execDetached(["bash", config.tomPath + "/shell/services/paste-copied.sh", store, id])
  }

  Process {
    running: true
    command: ["bash", "-c", "command -v cliphist && command -v wl-paste"]
    onExited: function(code) { root.installed = code === 0 }
  }
  Process {
    running: root.enabled && root.installed
    command: ["wl-paste", "--watch", "cliphist", "-db-path", root.store, "-max-items", "50", "store"]
  }
  Process { id: forget; command: ["rm", "-f", root.store] }
  Process {
    id: list
    command: ["cliphist", "-db-path", root.store, "-preview-width", "200", "list"]
    stdout: StdioCollector { onStreamFinished: root.rows = Model.parse(text) }
  }
}
