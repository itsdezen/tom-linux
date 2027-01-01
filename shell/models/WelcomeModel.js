// The welcome without Quickshell: its steps, what the record in
// ~/.local/state/tom/welcome.json means, and the tasks of the tour.

function msg(t, key, fallback) {
  return typeof t === "function" ? t(key, {}, fallback) : fallback
}

var STEPS = [
  { id: "hello", title: "Welcome to Tom", summary: "A few choices, then the desktop is yours. All of them can be changed later in Settings." },
  { id: "region", title: "Language and region", summary: "The language, locale and time zone. Changes show at once." },
  { id: "network", title: "Connect to the internet", summary: "Tom also works without. You need it for updates and new apps." },
  { id: "keyboard", title: "Set up your keyboard", summary: "The layout, variant and where the Super key is." },
  { id: "updates", title: "Check for updates", summary: "Tom looks for updates only when you ask." },
  { id: "appearance", title: "Choose a look", summary: "Light, dark and accent color. Changes show at once." },
  { id: "tour", title: "Try the desktop", summary: "Press the keys, or choose Show me. Escape brings you back." },
  { id: "finish", title: "You are ready", summary: "Where to look when you want to know more." }
]

// Each task is done once its surface has been open, whichever way.
var TASKS = [
  { surface: "search", action: "shell.search", title: "Find and open apps", detail: "Also does sums and finds settings." },
  { surface: "menu", action: "shell.menu", title: "Open the system menu", detail: "Settings, help, lock and shut down." },
  { surface: "action-center", action: "shell.action-center", title: "Open the Action Center", detail: "Wi-Fi, sound, brightness and notifications." },
  { surface: "shortcuts", action: "shell.shortcuts", title: "See every shortcut", detail: "The list always shows your own keys." }
]

// Shown when the first-online guard finds seeded template packages missing.
var TOOLS_STEP = { id: "tools", title: "Recommended tools", summary: "Install the tools that match the files Tom put in your home folder." }

// Shown on the last page of the tour, as far as they are set.
var KEYS = ["app.copy", "app.paste", "app.quit", "window.close", "window.next", "window.maximize", "session.lock"]

function hasTools(options) {
  return options === true || !!(options && options.tools)
}

function ids(options) {
  var list = STEPS.map(function(step) { return step.id })
  if (hasTools(options)) list.splice(list.indexOf("network") + 1, 0, TOOLS_STEP.id)
  return list
}

// The steps in the chosen language; without `t` the English constants above.
// The tools step is added after the network step only when needed.
function steps(t, options) {
  var list = STEPS.slice()
  if (hasTools(options)) list.splice(list.map(function(step) { return step.id }).indexOf("network") + 1, 0, TOOLS_STEP)
  return list.map(function(step) {
    return { id: step.id, title: msg(t, "shell.welcome." + step.id + "_title", step.title),
      summary: msg(t, "shell.welcome." + step.id + "_summary", step.summary) }
  })
}

function tasks(t) {
  return TASKS.map(function(task) {
    var word = task.surface === "action-center" ? "action" : task.surface
    return { surface: task.surface, action: task.action,
      title: msg(t, "shell.welcome.task_" + word + "_title", task.title),
      detail: msg(t, "shell.welcome.task_" + word + "_detail", task.detail) }
  })
}

function index(id, options) {
  return ids(options).indexOf(id)
}

// { state, step }. Without a record the state is "new"; a damaged one counts
// as "done", because opening again at every login would be worse.
function record(text) {
  if (String(text || "").trim() === "") return { state: "new", step: STEPS[0].id }
  var value = null
  try { value = JSON.parse(text) } catch (error) {}
  var known = value && ["new", "started", "closed", "done"].indexOf(value.state) >= 0
  return { state: known ? value.state : "done", step: known && index(value.step, true) >= 0 ? value.step : STEPS[0].id }
}

// Whether a login opens it: the first time, and after an interruption.
function opens(record) { return record.state === "new" || record.state === "started" }

// Where it opens. Someone who finished it and comes back starts over.
function first(record) { return record.state === "done" ? STEPS[0].id : record.step }

function neighbor(id, distance, options) {
  var list = ids(options)
  var next = list[list.indexOf(id) + distance]
  return next || ""
}

// The per-machine record of the first-online template tools guard. Without a
// file the state is "pending"; a damaged one counts as "complete" so it does
// not open Welcome at every login.
function toolsRecord(text) {
  if (String(text || "").trim() === "") return { state: "pending" }
  var value = null
  try { value = JSON.parse(text) } catch (error) {}
  var known = value && ["pending", "offered", "dismissed", "installed", "complete"].indexOf(value.state) >= 0
  return { state: known ? value.state : "complete" }
}

// The first-online guard opens the tools step once, and only when packages are missing.
function toolsGuard(record, missingCount, online) {
  return !!online && record.state === "pending" && Number(missingCount || 0) > 0
}

if (typeof module !== "undefined") {
  module.exports = { STEPS: STEPS, TOOLS_STEP: TOOLS_STEP, TASKS: TASKS, KEYS: KEYS, steps: steps, tasks: tasks, index: index, record: record, opens: opens, first: first, neighbor: neighbor, toolsRecord: toolsRecord, toolsGuard: toolsGuard }
}
