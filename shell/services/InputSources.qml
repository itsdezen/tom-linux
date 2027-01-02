import QtQuick
import Quickshell
import Quickshell.Io
import "../models/StateModel.js" as StateModel

// Input sources for the menu bar and Settings: the compositor keyboard plus
// the generic Fcitx5 engine list, read and changed through the shell helper.
// While Fcitx runs, its live name is the current source; DefaultIM is only an
// offline fallback when no daemon is running.
Scope {
  id: root

  required property var config
  readonly property string helper: Quickshell.shellDir + "/services/input-sources.py"
  readonly property var fallback: ({
    layout: "us", running: false, current: "keyboard-us", active: false,
    items: [{ id: "keyboard-us", name: "English (US)", kind: "keyboard", layout: "", current: true,
      removable: false, short: "A", badge: "A", filled: true }],
    engines: []
  })
  property var data: fallback
  readonly property var items: (data && data.items) || []
  readonly property var engines: (data && data.engines) || []
  readonly property string source: data && data.current ? data.current : ""
  readonly property string current: {
    if (liveCurrent !== "" && items.some(function(item) { return item.id === liveCurrent })) return liveCurrent
    if (source !== "" && items.some(function(item) { return item.id === source })) return source
    return items.length > 0 ? items[0].id : "keyboard-us"
  }
  readonly property var currentItem: items.find(function(item) { return item.id === root.current }) || items[0] || null
  readonly property bool active: liveState !== "" ? liveState === "2" : !!(data && data.active)
  readonly property string glyph: currentItem && currentItem.kind === "engine" ? "globe" : "keyboard"
  readonly property string short: currentItem && (currentItem.short || currentItem.badge) ? (currentItem.short || currentItem.badge) : "A"
  readonly property string badge: short
  readonly property bool filled: currentItem ? currentItem.filled !== false : true
  readonly property string label: currentItem ? currentItem.name : ""
  readonly property bool ready: data !== fallback && items.length > 0
  readonly property string profileText: profile.content
  property string liveCurrent: ""
  property string liveState: ""
  property string error: ""
  property var queue: []
  property bool reading: false
  property bool stale: false
  property bool acting: false

  function refresh() {
    stale = true
    step()
  }

  function run(arguments) {
    queue = queue.concat([arguments])
    step()
  }

  function step() {
    if (acting || reading) return
    if (stale) {
      stale = false
      reading = true
      reader.running = true
    } else if (queue.length > 0) {
      acting = true
      writer.command = ["python3", helper].concat(queue[0])
      queue = queue.slice(1)
      writer.running = true
    }
  }

  function add(id) { if (engines.some(function(engine) { return engine.id === id })) run(["add", id]) }
  function remove(id) { run(["remove", id]) }
  function move(id, direction) { run(["move", id, direction]) }
  function activate(id) { run(["activate", id]) }
  function next() { run(["next"]) }
  function edge() { run(["move", current, "up"]) }

  WatchedText {
    id: profile
    path: root.config.configHome + "/fcitx5/profile"
    onContentChanged: if (content !== "") root.refresh()
  }

  Process {
    id: reader
    command: ["python3", root.helper, "list"]
    stdout: StdioCollector { id: listed }
    stderr: StdioCollector { id: problem }
    onExited: function(code) {
      root.reading = false
      if (code === 0) {
        try {
          var parsed = JSON.parse(listed.text)
          if (parsed && Array.isArray(parsed.items)) {
            root.data = parsed
            root.error = ""
            if (!parsed.running) root.liveCurrent = ""
          }
        } catch (error) {
          root.error = problem.text.trim()
        }
      } else {
        root.error = problem.text.trim()
      }
      root.step()
    }
  }

  Process {
    id: writer
    stderr: StdioCollector { id: writeProblem }
    onExited: function(code) {
      root.acting = false
      if (code !== 0) root.error = writeProblem.text.trim()
      else {
        // A successful switch or profile edit is read back at once; the
        // watcher follows the live name from its next line.
        root.liveCurrent = ""
        root.liveState = ""
      }
      profile.reread()
      root.refresh()
    }
  }

  // Follow Fcitx5's active input method while a real desktop session runs.
  Process {
    id: watcher
    running: root.liveEnabled && profile.content !== ""
    command: ["python3", root.helper, "watch"]
    stdout: SplitParser {
      onRead: function(line) {
        if (!line) return
        var index = line.indexOf("|")
        if (index < 0) return
        var state = line.slice(0, index), name = line.slice(index + 1)
        root.liveState = state === "0" || state === "1" || state === "2" ? state : ""
        // A blank -n keeps the last confirmed source rather than DefaultIM.
        if (name) root.liveCurrent = name
      }
    }
  }
  readonly property bool liveEnabled: !!(data && data.live)
  onLiveEnabledChanged: if (liveEnabled) refresh()

  Component.onCompleted: refresh()
}
