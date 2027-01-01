import QtQuick
import Quickshell
import Quickshell.Io
import "../models/DisplayModel.js" as Model

// Resolution and size of the displays, through `tom display`. A change that may
// leave the screen without a picture is taken back unless it is confirmed.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var settings

  property var list: []
  property bool known: false
  property string problem: ""
  readonly property bool busy: chooser.running
  // { name, value, left }: the change that waits, what was before it, and seconds.
  property var question: null
  readonly property string tom: config.tomPath + "/bin/tom"

  function look() { if (!lister.running) lister.running = true }

  function find(name) { return list.filter(function(item) { return item.name === name })[0] || null }

  // `value` is a choice of DisplayModel.sizes().
  function choose(name, value) {
    var display = find(name)
    if (!display || busy || question) return
    var part = Model.parts(value)
    chooser.back = value !== Model.AUTOMATIC && Model.risky(display, part.mode) || value === Model.AUTOMATIC && Model.risky(display, "preferred")
      ? { name: name, value: Model.value(display), left: 15 } : null
    run(name, value)
  }
  function chooseRate(name, mode) {
    var display = find(name)
    if (display) choose(name, mode + " " + display.scale)
  }
  function keep() { question = null }
  function revert() {
    if (!question || busy) return
    var before = question
    question = null
    chooser.back = null
    run(before.name, before.value)
  }

  function run(name, value) {
    var part = Model.parts(value)
    problem = ""
    settings.ownWrite()
    chooser.command = value === Model.AUTOMATIC ? [tom, "display", "reset", name] : [tom, "display", "set", name, part.mode, part.scale]
    chooser.running = true
  }

  Timer {
    interval: 1000
    repeat: true
    running: root.question !== null
    onTriggered: {
      if (root.question.left <= 1) root.revert()
      else root.question = { name: root.question.name, value: root.question.value, left: root.question.left - 1 }
    }
  }
  Connections {
    target: Quickshell
    function onScreensChanged() { if (root.known) root.look() }
  }
  Process {
    id: lister
    command: [root.tom, "display", "list", "--json"]
    stdout: StdioCollector { id: listed }
    onExited: function(code) {
      root.known = true
      root.list = code === 0 ? Model.parse(listed.text) : []
    }
  }
  Process {
    id: chooser
    property var back: null
    stderr: StdioCollector { id: refused }
    onExited: function(code) {
      if (code === 0) root.question = back
      else root.problem = refused.text.trim().replace(/^tom: /, "") || "exit " + code
      back = null
      root.look()
    }
  }
}
