import QtQuick
import Quickshell
import Quickshell.Io
import "../models/SystemModel.js" as Model

// Updates and snapshots for the Settings page, from `tom update`. It looks for
// updates only when asked, and installs nothing.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var settings

  readonly property string tom: config.tomPath + "/bin/tom"
  // Someone else, such as the welcome, shows them.
  property bool shared: false
  readonly property bool active: shared || settings.active && settings.page === "updates"
  property var data: null
  property string error: ""
  readonly property bool checking: checker.running
  // For "5 minutes ago".
  property double now: Date.now()

  // What going back to a snapshot would change: { number, text }, where text
  // is "" until it is known.
  property var preview: null

  onActiveChanged: {
    preview = null
    if (active) refresh()
  }

  function refresh() {
    now = Date.now()
    if (reader.running) again = true
    else reader.running = true
  }
  property bool again: false

  function check() {
    if (checker.running) return
    error = ""
    checker.running = true
  }

  function compare(number) {
    if (comparer.running) return
    if (preview && preview.number === number) {
      preview = null
      return
    }
    preview = { number: number, text: "" }
    comparer.command = [tom, "update", "rollback", "--dry-run", "--json", String(number)]
    comparer.running = true
  }

  Timer { running: root.active; interval: 60000; repeat: true; onTriggered: root.now = Date.now() }

  Process {
    id: reader
    environment: ({ TOM_LANG: root.i18n.locale })
    command: [root.tom, "update", "status", "--json"]
    stdout: StdioCollector { id: found }
    stderr: StdioCollector { id: readProblem }
    onExited: function(code) {
      var next = code === 0 ? Model.parse(found.text, "source") : null
      if (next) root.data = next
      root.error = next ? "" : Model.errorText(readProblem.text, root.i18n.t("shell.state.updates_read_failed", {}, "The state of updates could not be read."))
      if (root.again) {
        root.again = false
        root.refresh()
      }
    }
  }

  // Its outcome, also a failure, is in the record that is watched below. An
  // error without a new record would otherwise go unseen.
  Process {
    id: checker
    environment: ({ TOM_LANG: root.i18n.locale })
    command: [root.tom, "update", "check"]
    onExited: root.refresh()
  }

  Process {
    id: comparer
    stdout: StdioCollector { id: compared }
    stderr: StdioCollector { id: compareProblem }
    onExited: function(code) {
      if (!root.preview) return
      var result = code === 0 ? Model.parse(compared.text, "files") : null
      root.preview = { number: root.preview.number, text: result ? Model.rollbackText(result)
        : Model.errorText(compareProblem.text, root.i18n.t("shell.state.snapshot_compare_failed", {}, "This snapshot could not be compared.")) }
    }
  }

  // Checks made elsewhere, such as in a terminal, and the chosen channel.
  WatchedText {
    path: root.active ? root.config.stateHome + "/tom/updates.json" : ""
    onContentChanged: if (root.active) root.refresh()
  }
}
