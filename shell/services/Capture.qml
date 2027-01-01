import QtQuick
import Quickshell
import Quickshell.Io

// Screenshots, text and colors from the screen, and recording it. The menu
// offers what the installed programs can do; see MenuModel.js. The work is done
// by config/hypr/capture.sh.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var notifications

  property var programs: []
  readonly property bool recording: file !== ""
  property string file: ""
  readonly property string script: config.tomPath + "/config/hypr/capture.sh"

  function refresh() { probe.running = true }

  function run(mode) {
    if (mode === "stop") recorder.running = false
    else if (mode === "record-screen" || mode === "record-region") record(mode.slice(7))
    else Quickshell.execDetached(["bash", script, mode])
  }

  function record(what) {
    if (recorder.running) return
    recorder.command = ["bash", script, "record", what]
    recorder.running = true
  }

  Process {
    id: probe
    running: true
    command: ["bash", "-c", "for name in grim slurp wl-copy hyprpicker tesseract wf-recorder; do command -v \"$name\" >/dev/null && echo \"$name\"; done; :"]
    stdout: StdioCollector { onStreamFinished: root.programs = text.split("\n").filter(function(name) { return name }) }
  }

  Process {
    id: recorder
    stdout: SplitParser {
      onRead: function(data) { if (data.indexOf("recording ") === 0) root.file = data.slice(10) }
    }
    // Stopped by SIGTERM, the recorder finishes the file and ends with 0.
    onExited: function(code) {
      var saved = root.file
      root.file = ""
      if (code === 0 && saved) {
        root.notifications.tell(root.i18n.t("shell.capture.saved", {}, "Recording saved"), saved)
      } else if (code !== 3) {
        root.notifications.warn(root.i18n.t("shell.capture.failed", {}, "The screen was not recorded"),
          root.i18n.t("shell.capture.failed_body", {}, "The recorder stopped with an error."))
      }
    }
  }
}
