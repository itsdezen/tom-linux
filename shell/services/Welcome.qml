import QtQuick
import Quickshell
import Quickshell.Io
import "../models/WelcomeModel.js" as Model

// The welcome at the first login. How far it came is in welcome.json, written
// with `tom welcome record`; once closed it does not open by itself again.
// The first-online guard records its own state in welcome-tools.json and opens
// the tools step once when seeded template packages are missing.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var surfaces
  required property var network

  readonly property var record: Model.record(file.content)
  readonly property var toolsRecord: Model.toolsRecord(toolsFile.content)
  readonly property var steps: Model.steps(i18n.t, includeTools)
  property bool active: false
  property string step: Model.STEPS[0].id
  // Surfaces that were open during the tour, by name.
  property var tried: ({})

  // The last answer of `tom welcome tools --json`.
  property var toolsData: ({ version: 1, state: "pending", missing: [], present: [], packages: [] })
  readonly property var missingTools: toolsData && Array.isArray(toolsData.missing) ? toolsData.missing : []
  readonly property bool includeTools: step === "tools" || missingTools.length > 0
  property bool toolsBusy: false
  property string toolsError: ""
  property bool toolsChecked: false
  property bool toolsRefreshing: false
  property bool toolsAgain: false
  property bool installSucceeded: false

  Component.onCompleted: {
    if (Model.opens(record)) greeting.start()
    else if (network.online) guardTools()
  }

  // Hyprland centers a window once, so the bar and the dock have to be there:
  // when they come later, they push it over the edge of a small screen.
  Timer { id: greeting; interval: 500; onTriggered: root.open() }

  // Returns the step it opened at.
  function open() {
    if (!active) {
      surfaces.close()
      step = Model.first(record)
      tried = {}
      active = true
      progress()
    }
    if (step === "tools" || (toolsRecord.state !== "complete" && toolsRecord.state !== "installed")) refreshTools()
    return step
  }

  // Opens the guards' step without changing a finished record.
  function openAt(id) {
    if (Model.index(id, true) < 0) return step
    if (!active) {
      surfaces.close()
      step = id
      tried = {}
      active = true
    } else {
      step = id
    }
    if (id === "tools") refreshTools()
    return step
  }

  function show(id) {
    if (Model.index(id, true) < 0) return
    if (step !== id) leaveTools(id)
    step = id
    if (id === "tools") refreshTools()
    progress()
  }
  function next() { show(Model.neighbor(step, 1, includeTools)) }
  function back() { show(Model.neighbor(step, -1, includeTools)) }

  // Leaving the tools step without installing counts as declining it: the
  // guard does not open it again at the next login, but Help still has Welcome.
  function leaveTools(nextId) {
    if (step !== "tools" || nextId === "tools") return
    if (missingTools.length === 0) return
    if (["installed", "complete", "dismissed"].indexOf(toolsRecord.state) >= 0) return
    recordTools("dismissed")
  }

  // Left before the end: the menu still offers it.
  function close() {
    if (!active) return
    leaveTools("")
    active = false
    if (record.state !== "done") save("closed")
  }

  // Finished, or not wanted.
  function finish() {
    leaveTools("")
    active = false
    save("done")
  }

  // After an interruption the next login goes on here. Someone who opened it
  // again must not get it at the next login.
  function progress() {
    if (Model.opens(record)) save("started")
  }

  // Only the last state matters, so one waiting is enough.
  property var waiting: null
  function save(state) {
    waiting = [config.tomPath + "/bin/tom", "welcome", "record", state, step]
    write()
  }
  function write() {
    if (writer.running || !waiting) return
    writer.command = waiting
    waiting = null
    writer.running = true
  }

  // --- first-online template tools guard ------------------------------------

  property var toolsWaiting: null
  function recordTools(state) {
    toolsWaiting = [config.tomPath + "/bin/tom", "welcome", "tools", "record", state]
    writeTools()
  }
  function writeTools() {
    if (toolsWriter.running || !toolsWaiting) return
    toolsWriter.command = toolsWaiting
    toolsWaiting = null
    toolsWriter.running = true
  }

  function guardTools() {
    if (active || !network.online || toolsChecked || toolsReader.running || toolsWriter.running) return
    if (toolsRecord.state !== "pending") return
    toolsChecked = true
    toolsReader.command = [config.tomPath + "/bin/tom", "welcome", "tools", "--json"]
    toolsReader.running = true
  }

  function startToolsRead() {
    toolsReader.command = [config.tomPath + "/bin/tom", "welcome", "tools", "--json"]
    toolsReader.running = true
  }

  function refreshTools() {
    if (toolsReader.running) {
      toolsAgain = true
      return
    }
    toolsChecked = true
    startToolsRead()
  }

  function installTools() {
    if (toolsBusy) return
    toolsBusy = true
    toolsError = ""
    installSucceeded = false
    toolsInstaller.command = [config.tomPath + "/bin/tom", "welcome", "tools", "install", "--yes"]
    toolsInstaller.running = true
  }

  Connections {
    target: root.network
    function onOnlineChanged() { if (root.network.online) root.guardTools() }
  }
  onActiveChanged: if (!active) Qt.callLater(guardTools)

  function task(name) { return surfaces.target(name) }
  function wasTried(name) { return tried[task(name)] === true }

  Connections {
    target: root.surfaces
    function onCurrentChanged() {
      var name = root.surfaces.current
      if (!root.active || root.step !== "tour" || !name) return
      var next = Object.assign({}, root.tried)
      next[name] = true
      root.tried = next
    }
  }

  WatchedText { id: file; path: root.config.stateHome + "/tom/welcome.json" }
  WatchedText { id: toolsFile; path: root.config.stateHome + "/tom/welcome-tools.json" }

  Process {
    id: writer
    stderr: StdioCollector { id: problem }
    onExited: function(code) {
      if (code !== 0) console.warn("tom: welcome:", problem.text.trim())
      // On a first login the directory was not there to be watched.
      file.reread()
      root.write()
    }
  }

  Process {
    id: toolsWriter
    stderr: StdioCollector { id: toolsRecordProblem }
    onExited: function(code) {
      if (code !== 0) console.warn("tom: welcome tools:", toolsRecordProblem.text.trim())
      toolsFile.reread()
      // The offered state opens the step; a later dismissal can follow in the queue.
      root.writeTools()
    }
  }

  Process {
    id: toolsReader
    environment: ({ TOM_LANG: root.i18n.locale })
    stdout: StdioCollector { id: toolsFound }
    stderr: StdioCollector { id: toolsProblem }
    onExited: function(code) {
      var result = null
      if (code === 0) {
        try { result = JSON.parse(toolsFound.text) } catch (error) {}
      }
      if (result && Array.isArray(result.missing)) {
        root.toolsData = result
      } else if (!root.toolsBusy) {
        var problem = toolsProblem.text.trim().replace(/^tom: /, "")
        root.toolsError = problem || root.i18n.t("shell.welcome.tools_failed", {}, "The tools could not be installed.")
      }
      if (root.toolsRefreshing) {
        if (root.toolsAgain) {
          root.toolsAgain = false
          root.startToolsRead()
          return
        }
        root.toolsRefreshing = false
        if (root.installSucceeded && result && result.missing.length === 0) {
          root.toolsError = ""
          root.recordTools("installed")
        }
        return
      }
      // Only the first online check records and reopens Welcome.
      if (code === 0 && result && root.toolsRecord.state === "pending" && !root.active) {
        if (result.missing.length > 0) {
          root.recordTools("offered")
          root.openAt("tools")
        } else {
          root.recordTools("complete")
        }
      }
      if (root.toolsAgain) {
        root.toolsAgain = false
        root.startToolsRead()
      }
    }
  }

  Process {
    id: toolsInstaller
    environment: ({ TOM_LANG: root.i18n.locale })
    stderr: StdioCollector { id: toolsInstallProblem }
    onExited: function(code) {
      root.toolsBusy = false
      root.installSucceeded = code === 0
      if (code !== 0) {
        var problem = toolsInstallProblem.text.trim().replace(/^tom: /, "")
        root.toolsError = (code === 126 || code === 127)
          ? root.i18n.t("shell.welcome.tools_permission", {}, "This needs the permission of an administrator, which was not given.")
          : (problem || root.i18n.t("shell.welcome.tools_failed", {}, "The tools could not be installed."))
      }
      root.toolsRefreshing = true
      if (toolsReader.running) {
        root.toolsAgain = true
      } else {
        root.startToolsRead()
      }
    }
  }
}
