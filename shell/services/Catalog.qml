import QtQuick
import Quickshell
import Quickshell.Io
import "../models/AppModel.js" as AppModel
import "../models/CatalogModel.js" as Model
import "../models/MessageModel.js" as Message
import "../models/SystemModel.js" as SystemModel

// The app catalog, from `tom catalog`, and the modules, from `tom modules`. A change runs on its own and reports in
// a file, so it goes on when the window closes or the shell is reloaded, and
// one that a terminal started is shown just the same.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var surfaces
  required property var apps
  required property var notifications

  readonly property string tom: config.tomPath + "/bin/tom"
  property bool active: false
  property var data: null
  property string error: ""
  readonly property bool reading: reader.running

  // What the window shows: a place in the sidebar, a search, or one app.
  property string place: "all"
  property string query: ""
  property string appId: ""
  readonly property var app: data ? Model.find(data.apps, appId) : null

  property var moduleData: null
  property string moduleError: ""
  // The generated catalog/modules.json (read-only) carries architecture and
  // platform restrictions for the modules the engine listing describes. A
  // missing or malformed file leaves every module unrestricted.
  readonly property var moduleMetadata: Model.parseMetadata(metadataFile.content)
  // The read-only platform detector, run once. Unknown or missing answers stay
  // neutral (no module is hidden or blocked by a guess).
  property string hostPlatform: ""
  readonly property var host: Model.hostFromPlatform(hostPlatform)
  readonly property var modules: Model.modules(moduleData, moduleMetadata, host, i18n.words)
  readonly property var moduleNames: Model.moduleNames(moduleData, i18n.t, i18n.words)
  // What `tom` says, in the language of the shell.
  function say(text) { return Message.translate(text, i18n.t, moduleNames) }
  function told(change) {
    var result = Model.renamed(change, moduleNames, i18n.words)
    if (result && result.blocked) result = Object.assign({}, result, { blocked: Object.assign({}, result.blocked, { message: say(result.blocked.message) }) })
    if (result && result.problem) result = Object.assign({}, result, { problem: Object.assign({}, result.problem, { message: say(result.problem.message) }) })
    return result
  }
  // Or one module.
  property string moduleId: ""
  readonly property var module: Model.find(Model.offered(modules), moduleId)
  readonly property var item: module || app

  // What the button for the shown app or module would change.
  property var plan: null
  property string planError: ""
  // Whether the plan is waiting for a yes or no.
  property bool asking: false
  // Whether the question is about repairing all modules, not about the item.
  property bool repairing: false

  readonly property var job: told(Model.job(file.content))
  readonly property bool busy: Model.running(job) || starter.running
  // Why a change did not even begin.
  property string refusal: ""
  // The key of an ended change that needs no more attention.
  property string seen: ""
  readonly property bool jobShown: !!job && (busy || job.key !== seen)

  // Returns what opened, or "" for an app that is not in the catalog.
  function open(target) {
    var id = String(target || "")
    if (id && data && !Model.find(data.apps, id)) return ""
    surfaces.close()
    if (id || !active) show(id)
    if (active) refresh()
    active = true
    return id || "all"
  }

  // The same for the modules and one of them.
  function openModules(target) {
    var id = String(target || "")
    if (id && moduleData && !Model.find(Model.offered(modules), id)) return ""
    surfaces.close()
    go("modules")
    if (id) showModule(id)
    if (active) refresh()
    active = true
    return id || "modules"
  }

  function close() {
    active = false
    query = ""
    settle()
  }

  function show(id) { turn(id, "") }
  function showModule(id) { turn("", id) }
  function turn(app, module) {
    asking = false
    repairing = false
    plan = null
    planError = ""
    appId = app
    moduleId = module
    look()
  }

  function go(target) {
    query = ""
    place = target
    show("")
  }

  function find(text) {
    query = text
    if (appId || moduleId) show("")
  }

  onActiveChanged: if (active) refresh()
  onItemChanged: if (item && !plan && !planner.running) look()

  function refresh() {
    readApps()
    readModules()
  }
  function readApps() {
    if (reader.running) again = true
    else reader.running = true
  }
  function readModules() {
    if (moduleReader.running) modulesAgain = true
    else moduleReader.running = true
  }
  property bool again: false
  property bool modulesAgain: false

  function launch() { return !!app && apps.launch(Model.entryId(app)) }
  readonly property bool launchable: !!app && !!AppModel.byId(apps.list, Model.entryId(app))

  // --- the plan ----------------------------------------------------------------

  function look() {
    var wanted = subject()
    if (!active || !wanted) return
    if (planner.running) {
      planAgain = true
      return
    }
    planner.about = wanted.join(" ")
    planner.command = [tom].concat(wanted, "--json")
    planner.running = true
  }
  property bool planAgain: false

  // The arguments for a plan of what the window is about, or null.
  function subject() {
    if (repairing) return ["modules", "plan", "apply"]
    if (!item || !Model.verb(item)) return null
    return [module ? "modules" : "catalog", "plan", Model.verb(item), item.id]
  }

  // Asks with a plan made just now.
  function ask() { if (item && Model.verb(item)) question(false) }
  function repair() { question(true) }
  function question(all) {
    if (busy) return
    repairing = all
    refusal = ""
    planError = ""
    plan = null
    asking = true
    look()
  }

  function answer(accepted) {
    var agreed = plan
    asking = false
    if (repairing) {
      repairing = false
      plan = null
      look()
    }
    if (!accepted || !agreed || agreed.blocked || busy) return
    settle()
    // Refused if anything else would change by now than what was shown.
    starter.command = [tom, agreed.kind === "module" ? "modules" : "catalog", agreed.verb, "--yes", "--background", "--if-plan", agreed.digest]
      .concat(agreed.id ? [agreed.id] : [])
    starter.running = true
  }

  // --- the change ----------------------------------------------------------------

  // The outcome has been seen.
  function settle() {
    refusal = ""
    if (job && !Model.running(job)) seen = job.key
  }

  property string watched: ""
  onJobChanged: {
    if (!job) return
    if (Model.running(job)) {
      watched = job.key
      return
    }
    if (watched !== job.key) return
    watched = ""
    apps.refresh()
    if (active) {
      refresh()
      return
    }
    seen = job.key
    if (job.phase === "done") notifications.tell(Model.jobTitle(job, i18n.t), "")
    else if (job.phase === "failed") notifications.warn(Model.jobTitle(job, i18n.t), Model.jobDetail(job, i18n.t))
  }
  // An outcome from before the shell started is old news.
  Component.onCompleted: settle()

  function size(bytes) { return SystemModel.size(bytes) }

  // Installed or removed elsewhere, such as in a terminal.
  Connections {
    target: root.apps
    function onListChanged() { if (root.active) root.refresh() }
  }

  // Changed by `tom module` in a terminal.
  WatchedText {
    path: root.active && root.moduleData ? root.moduleData.record : ""
    onContentChanged: if (path) root.readModules()
  }

  WatchedText { id: file; path: root.config.stateHome + "/tom/catalog-job.json" }
  WatchedText { id: metadataFile; path: root.config.tomPath + "/catalog/modules.json" }

  Process {
    running: true
    command: [root.config.tomPath + "/bin/tom-hw-platform"]
    stdout: StdioCollector { id: platformFound }
    onExited: function(code) {
      root.hostPlatform = code === 0 ? String(platformFound.text || "").trim() : ""
    }
  }

  Process {
    id: reader
    command: [root.tom, "catalog", "list", "--json"]
    stdout: StdioCollector { id: found }
    stderr: StdioCollector { id: problem }
    onExited: function(code) {
      var next = code === 0 ? Model.parse(found.text, "apps") : null
      var before = root.app ? root.app.state : ""
      if (next) root.data = next
      root.error = next ? "" : SystemModel.errorText(problem.text, root.i18n.t("shell.state.catalog_read_failed", {}, "The catalog could not be read."))
      // The other way round now: what can be installed can be removed.
      if (root.app && before && root.app.state !== before) root.show(root.appId)
      if (root.again) {
        root.again = false
        root.readApps()
      }
    }
  }

  Process {
    id: moduleReader
    command: [root.tom, "modules", "list", "--json"]
    stdout: StdioCollector { id: foundModules }
    stderr: StdioCollector { id: moduleProblem }
    onExited: function(code) {
      var next = code === 0 ? Model.parse(foundModules.text, "modules") : null
      var before = root.module ? Model.verb(root.module) + root.module.state : ""
      if (next) root.moduleData = next
      root.moduleError = next ? "" : SystemModel.errorText(moduleProblem.text, root.i18n.t("shell.state.modules_read_failed", {}, "The modules could not be read."))
      if (root.module && before && Model.verb(root.module) + root.module.state !== before) root.showModule(root.moduleId)
      if (root.modulesAgain) {
        root.modulesAgain = false
        root.readModules()
      }
    }
  }

  Process {
    id: planner
    property string about
    stdout: StdioCollector { id: planned }
    stderr: StdioCollector { id: planProblem }
    onExited: function(code) {
      if (root.planAgain) {
        root.planAgain = false
        root.look()
        return
      }
      if (about !== (root.subject() || []).join(" ")) return
      root.plan = code === 0 ? root.told(Model.parse(planned.text, "packages")) : null
      root.planError = root.plan ? "" : root.say(SystemModel.errorText(planProblem.text, root.i18n.t("shell.state.plan_failed", {}, "What would change could not be found out.")))
    }
  }

  Process {
    id: starter
    stderr: StdioCollector { id: refused }
    onExited: function(code) {
      if (code !== 0) root.refusal = root.say(SystemModel.errorText(refused.text, root.i18n.t("shell.state.change_start_failed", {}, "The change could not be started.")))
      // On a first change the directory was not there to be watched.
      file.reread()
    }
  }

  // Notices a change that was cut off and so will never report its end.
  Timer {
    running: Model.running(root.job)
    interval: 5000
    repeat: true
    onTriggered: checker.running = true
  }
  Process {
    id: checker
    command: [root.tom, "catalog", "status", "--json"]
  }
}
