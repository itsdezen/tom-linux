import QtQuick
import Quickshell
import Quickshell.Io
import "../models/ShortcutEditorModel.js" as Model
import "../models/ShortcutModel.js" as ShortcutModel

// The state of the shortcut editor in Settings. Shortcuts are read with `tom
// keyboard list` and changed with `bind` and `reset`, one command at a time,
// so the user's files stay the only store. Messages use those of Settings.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var settings

  readonly property string tom: config.tomPath + "/bin/tom"
  readonly property bool active: settings.active && settings.page === "shortcuts"
  property var data: null
  // The same, with titles in the chosen language.
  readonly property var view: Model.localize(data, i18n.t)
  property var queue: []
  readonly property bool writing: writer.running || queue.length > 0
  // Only this holds Settings back. A queue must not: it waits for Settings, and
  // each would wait for the other.
  readonly property bool changing: writer.running
  readonly property bool busy: writing || reader.running || stale
  property bool stale: false
  property bool ownChange: false
  property bool refused: false
  readonly property var resetRows: active ? Model.resetRows(view, i18n.t, function(keys) { return ShortcutModel.keysText(keys, i18n.t) }) : []

  // While a shortcut is recorded: { id, title, old }, where old is the one it
  // replaces, or "".
  property var recording: null
  property var held: []
  property string problem: ""
  // A recorded shortcut that another action has: { shortcut, owner }.
  property var conflict: null

  onActiveChanged: {
    if (active) refresh()
    else cancel()
  }

  function refresh() {
    stale = true
    step()
  }

  // --- recording ---

  function record(id, old) {
    var action = Model.byId(view, id)
    if (!action || action.fixed) return
    held = []
    problem = ""
    conflict = null
    recording = { id: id, title: action.title, old: old }
  }

  function retry() { record(recording.id, recording.old) }
  function cancel() { recording = null; conflict = null }

  function press(key, modifiers, scanCode) {
    if (!recording || conflict) return
    var result = Model.pressed(key, modifiers, scanCode, i18n.t)
    held = result.held || []
    problem = result.problem || ""
    if (result.cancel) {
      cancel()
    } else if (result.shortcut) {
      var owner = Model.owner(view, recording.id, result.shortcut)
      if (owner) conflict = { shortcut: result.shortcut, owner: owner.title }
      else use(result.shortcut)
    }
  }

  function use(shortcut) {
    var asked = recording
    cancel()
    var action = Model.byId(data, asked.id)
    if (action && shortcut !== asked.old) set(asked.id, Model.replaced(action, asked.old, shortcut))
  }

  // --- changing ---

  function set(id, shortcuts) { change({ id: id, shortcuts: shortcuts }) }
  function reset(id) { change({ id: id, shortcuts: Model.byId(data, id).default }) }
  function remove(id, shortcut) {
    set(id, Model.byId(data, id).shortcuts.filter(function(text) { return text !== shortcut }))
  }
  function resetAll() { change({ all: true }) }

  function change(item) {
    settings.dismiss()
    queue = queue.concat([item])
    step()
  }

  // Reading comes first, so a change carries the revision of what is on the
  // screen. A change of the preset must be finished, because both write the
  // generated bindings.
  function step() {
    if (reader.running || writer.running || settings.busy) return
    if (stale) {
      stale = false
      reader.running = true
    } else if (queue.length > 0) {
      var next = queue[0]
      queue = queue.slice(1)
      writer.command = [tom].concat(next.all ? ["keyboard", "reset", "--all", "--yes"] : Model.command(data, next.id, next.shortcuts))
      writer.running = true
    }
  }

  function read(code, output, complaint) {
    var next = code === 0 ? Model.parse(output) : null
    if (next) {
      var foreign = !ownChange && data && data.revision !== next.revision && data.preset === next.preset
      if (foreign || refused) {
        settings.notice = i18n.t("shell.settings.shortcuts_changed_disk", {}, "Your shortcuts changed on disk \u2014 reloaded.")
          + (refused ? i18n.t("shell.settings.shortcuts_changed_disk_unsaved", {}, " Your change was not saved.") : "")
        settings.canApply = true
      }
      data = next
    } else {
      settings.error = Model.errorText(complaint, i18n.t)
    }
    ownChange = false
    refused = false
    step()
  }

  function written(code, complaint) {
    refused = code === 3
    ownChange = !refused
    // A file in a directory that did not exist could not be watched.
    if (data.files.some(function(file) { return !file.exists })) watched = []
    if (code !== 0) {
      queue = []
      if (!refused) settings.error = Model.errorText(complaint, i18n.t)
    }
    refresh()
  }

  Connections {
    target: root.settings
    function onBusyChanged() { root.step() }
    // The preset is a setting, and Apply has regenerated the bindings.
    function onReadingChanged() { if (root.active) root.refresh() }
    function onExtraReset() { root.resetAll() }
  }

  Process {
    id: reader
    command: [root.tom, "keyboard", "list", "--json"]
    stdout: StdioCollector { id: listed }
    stderr: StdioCollector { id: listProblem }
    onExited: function(code) { root.read(code, listed.text, listProblem.text) }
  }

  Process {
    id: writer
    stderr: StdioCollector { id: writeProblem }
    onExited: function(code) { root.written(code, writeProblem.text) }
  }

  // Both ends of a link, as in Settings. A new file in the directory is only
  // noticed when the page opens.
  property var watched: []
  readonly property var wanted: !active || !data ? [] : data.files.reduce(function(all, file) {
    return all.concat(file.linked_to ? [file.path, file.linked_to] : [file.path])
  }, [])
  onWantedChanged: if (wanted.join("\n") !== watched.join("\n")) watched = wanted

  Timer { id: settle; interval: 100; onTriggered: root.refresh() }

  Variants {
    model: root.watched
    WatchedText {
      required property string modelData
      path: modelData
      onContentChanged: settle.restart()
    }
  }
}
