import QtQuick
import Quickshell
import Quickshell.Io
import "../models/HelpModel.js" as Model
import "../models/ManualModel.js" as Manual

// Help: the bundled topics, the user manual, and the diagnostics from
// `tom-help-diagnostics`. All of it comes from this computer only, and nothing is sent.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var surfaces

  readonly property var rawTopics: Model.parse(file.content, "topics") || ({ topics: [] })
  readonly property var topics: Model.localize(rawTopics, i18n.t)
  property bool active: false
  // A topic id, "manual" or "diagnostics", and the section a link points at.
  property string topic: ""
  property string section: ""

  // The manual is read while it is shown; null if there is none to read.
  property string manualPath: config.tomPath + "/docs/manual.md"
  readonly property bool reading: active && topic === "manual"
  readonly property var manual: reading ? Manual.parse(manualFile.content) : null

  property var report: null
  property string error: ""
  readonly property bool gathering: gatherer.running
  property bool copied: false

  // Returns what opened, or "" for an unknown name. Help is a window, which
  // the open surface would cover.
  function open(target) {
    var place = Model.resolve(topics, target)
    if (!place) return ""
    surfaces.close()
    show(place.topic, place.section)
    active = true
    return topic
  }

  function show(topicId, sectionId) {
    // Set last, so a link to the section that is shown scrolls there again.
    section = ""
    topic = topicId
    section = sectionId
  }

  function close() { active = false }

  readonly property bool diagnosing: active && topic === "diagnostics"
  onDiagnosingChanged: if (diagnosing) gather()

  function gather() {
    copied = false
    gatherer.running = true
  }

  function readManual() { manualFile.reread() }

  // Exactly the text on the screen.
  function copyReport() {
    if (!report) return
    Quickshell.clipboardText = report.text
    copied = true
  }

  function copy(text) { Quickshell.clipboardText = text }

  WatchedText { id: file; path: root.config.tomPath + "/shell/help/topics.json" }
  WatchedText { id: manualFile; path: root.reading ? root.manualPath : "" }

  Process {
    id: gatherer
    environment: ({ TOM_LANG: root.i18n.locale })
    command: [root.config.tomPath + "/bin/tom-help-diagnostics", "--json"]
    stdout: StdioCollector { id: found }
    onExited: function(code) {
      var next = code === 0 ? Model.parse(found.text, "text") : null
      if (next) root.report = next
      root.error = next ? "" : root.i18n.t("shell.help.report_failed", {}, "The report could not be made. In a terminal, try tom-help-diagnostics.")
    }
  }
}
