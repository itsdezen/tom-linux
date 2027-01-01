import QtQuick
import Quickshell
import Quickshell.Io
import "../models/SettingsModel.js" as Model

// The Settings app's state. Everything is read with `tom settings list` and
// changed with `tom settings set`, `reset` and `apply`, one command at a time,
// so the files stay the only store.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var actions
  required property var apps

  readonly property string tom: config.tomPath + "/bin/tom"
  // Titles and pages are known before the first reading ends.
  readonly property var registry: Model.parse(registryFile.content) || ({ pages: [], settings: [] })
  property var reading: null
  readonly property var data: reading || registry
  // The same, with registry words in the chosen language.
  readonly property var view: Model.localize(reading || registry, i18n.t)
  readonly property var lists: ({
    styles: actions.styles, themes: actions.themes, terminals: apps.terminals,
    browsers: apps.browsers, editors: apps.editors, fileManagers: apps.fileManagers,
    images: apps.images, documents: apps.documents, archives: apps.archives,
    audio: apps.audio, video: apps.video
  })

  property bool active: false
  // Someone else, such as the welcome, shows settings: keep them current.
  property bool shared: false
  readonly property bool live: active || shared
  onSharedChanged: if (shared) start()
  property string page: ""
  // The setting a deep link or search result points at.
  property string key: ""

  property var queue: []
  property var saving: null
  readonly property var pending: Model.pendingValues(saving ? [saving].concat(queue) : queue)
  property string error: ""
  property string notice: ""
  property bool canApply: false
  // The page reset waiting for an answer.
  property var question: null
  // What a reset of the page undoes besides settings, as rows for the
  // question. Its owner does the work on extraReset.
  property var extraRows: []
  signal extraReset()
  // A change was not written, so nothing may go on showing it.
  signal failed()
  // Another service is writing files that follow from settings too.
  property bool hold: false
  onHoldChanged: if (!hold) step()

  readonly property bool busy: reader.running || writer.running || saving !== null || stale || queue.length > 0
  property bool stale: false
  property bool ownChange: false
  property bool refused: false

  // Returns the page that opened, or "" for an unknown name.
  function open(target) {
    var place = Model.resolve(registry, target)
    if (!place) return ""
    show(place.page, place.key)
    if (!active) {
      active = true
      start()
    }
    return page
  }

  function start() {
    dismiss()
    actions.refresh()
    refresh()
  }

  function show(pageId, settingKey) {
    question = null
    if (page !== pageId) dismiss()
    page = pageId
    key = settingKey
  }

  function close() {
    active = false
    question = null
  }

  function dismiss() {
    error = ""
    notice = ""
    canApply = false
  }

  function change(item) {
    dismiss()
    queue = Model.enqueue(queue, item)
    step()
  }

  // Another service, told by the user, is writing a file which Settings also
  // reads (Displays writes displays.conf). The next reading is not news.
  function ownWrite() { ownChange = true }

  function set(settingKey, value) { change({ key: settingKey, value: value }) }
  function reset(settingKey) { change({ key: settingKey }) }
  function apply() { change({ apply: true }) }
  function askReset() { question = Model.resetQuestion(view, page, extraRows, i18n.t, lists) }
  function answer(accepted) {
    var asked = question
    question = null
    if (!accepted || !asked) return
    if (asked.settings) change({ page: asked.page })
    if (asked.extra) extraReset()
  }

  function openFile(path) { Quickshell.execDetached(["xdg-open", path]) }
  function copy(text) { Quickshell.clipboardText = text }

  function refresh() {
    stale = true
    step()
  }

  // Run the next command. Reading comes first, so a change always carries the
  // revision of what is on the screen.
  function step() {
    if (hold || reader.running || writer.running || saving) return
    if (stale) {
      stale = false
      reader.running = true
    } else if (queue.length > 0) {
      saving = queue[0]
      queue = queue.slice(1)
      writer.command = [tom].concat(Model.command(saving, data))
      writer.running = true
    }
  }

  function read(code, output, problem) {
    var next = code === 0 ? Model.parse(output) : null
    var own = ownChange
    if (next) {
      var changed = own ? [] : Model.changedFiles(reading, next)
      if (changed.length > 0 || refused) {
        var event = Model.reloadEvent(changed, refused, i18n.t, changed.length > 0 && Model.renderedChange(reading, next))
        notice = event.notice
        canApply = event.canApply
      }
      reading = next
    } else {
      error = Model.errorText(problem, i18n.t)
    }
    // A reading that finishes while another service still writes is not the
    // one the write was about; keep the mark for the reading after it.
    ownChange = own && hold
    refused = false
    step()
  }

  function written(code, problem) {
    // 3: the file changed after it was read. Nothing was written, and the
    // next reading says what is there now.
    refused = code === 3
    ownChange = !refused
    if (code !== 0) failed()
    if (code !== 0 && !refused) error = Model.errorText(problem, i18n.t)
    // A file that did not exist could not be watched until its directory did.
    if (reading && Model.hasAbsentFile(reading.files)) watched = []
    // An accent or pointer change can create a theme, which the list must show.
    actions.refresh()
    saving = null
    refresh()
  }

  WatchedText { id: registryFile; path: root.config.tomPath + "/shell/settings/registry.json" }

  Process {
    id: reader
    command: [root.tom, "settings", "list", "--json"]
    stdout: StdioCollector { id: listed }
    stderr: StdioCollector { id: listProblem }
    onExited: function(code) { root.read(code, listed.text, listProblem.text) }
  }

  Process {
    id: writer
    stderr: StdioCollector { id: writeProblem }
    onExited: function(code) { root.written(code, writeProblem.text) }
  }

  // Follow the files only while someone looks. A linked file is watched
  // at both ends, because saving replaces the target, not the link.
  property var watched: []
  readonly property var wanted: Model.watchTargets(live && reading ? reading.files : [])
  onWantedChanged: if (wanted.join("\n") !== watched.join("\n")) watched = wanted

  // One save can touch a file several times.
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
