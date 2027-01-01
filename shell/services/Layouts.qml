import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "../models/LayoutModel.js" as Model

// The keyboard layouts of the main keyboard, and the one in use.
Scope {
  id: root

  required property var config
  property var keyboard: ({ codes: [], index: 0, name: "" })
  readonly property int count: keyboard.codes.length
  readonly property string name: keyboard.name
  // Two letters for the bar.
  readonly property string code: count > 0 ? String(keyboard.codes[Math.min(keyboard.index, count - 1)]).slice(0, 2).toUpperCase() : ""

  // The same way as the shortcut, which also knows about input methods.
  function next() { Quickshell.execDetached(["bash", config.tomPath + "/config/hypr/input-source.sh"]) }

  Process {
    id: reader
    running: true
    command: ["hyprctl", "devices", "-j"]
    stdout: StdioCollector { onStreamFinished: root.keyboard = Model.keyboard(text) }
  }
  Connections {
    target: Hyprland
    function onRawEvent(event) { if (event.name === "activelayout" || event.name === "configreloaded") again.restart() }
  }
  // One change is reported once for each keyboard.
  Timer { id: again; interval: 60; onTriggered: reader.running = true }
}
