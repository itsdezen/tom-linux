// What the dock shows and what a click does. Apps are AppModel records, so a
// pin of an app that is not installed never appears; it stays in shell.json
// and comes back if the app is installed again.

// Until the user chooses pins: one app for each everyday job, if installed, in
// the default order Files, Settings, terminal, browser.
var DEFAULT_CATEGORIES = ["FileManager", "Settings", "TerminalEmulator", "WebBrowser"]

function defaultPins(apps) {
  var pins = []
  // Other apps have settings too, such as the one of the input methods.
  apps = apps.slice().sort(function(a, b) { return (b.id === "tom-settings") - (a.id === "tom-settings") })
  DEFAULT_CATEGORIES.forEach(function(category) {
    for (var i = 0; i < apps.length; i++) {
      if (apps[i].categories.indexOf(category) >= 0) {
        if (pins.indexOf(apps[i].id) < 0) pins.push(apps[i].id)
        return
      }
    }
  })
  return pins
}

function effectivePins(configured, apps) {
  return configured === null || configured === undefined ? defaultPins(apps) : configured
}

// Pinned apps in pin order, then running apps in window order. `windows` are
// { app, active } where app is the owning app's id, or "" when unknown.
function items(apps, pins, windows) {
  var result = []
  var byApp = {}
  function add(id, pinned) {
    if (byApp[id]) return
    for (var i = 0; i < apps.length; i++) {
      if (apps[i].id !== id) continue
      byApp[id] = { id: id, name: apps[i].name, icon: apps[i].icon, own: !!apps[i].own, pinned: pinned, running: false, active: false }
      result.push(byApp[id])
      return
    }
  }
  pins.forEach(function(id) { add(id, true) })
  windows.forEach(function(window) {
    if (!window.app) return
    add(window.app, false)
    var item = byApp[window.app]
    if (!item) return
    item.running = true
    if (window.active) item.active = true
  })
  return result
}

// The app grid button sits at the start, between the first pinned app and the
// rest, at the end, or is off. Disabled, none and empty all mean no button.
function launcherOf(value) {
  return value === "start" || value === "end" || value === "after-first" ? value : "off"
}

// The style's dock with the user's choices.
function settings(layout, user) {
  function own(value, fallback) { return value === null || value === undefined ? fallback : value }
  return {
    enabled: own(user.dockEnabled, layout.enabled), position: own(user.dockPosition, layout.position),
    autohide: own(user.dockAutohide, layout.autohide), icon_size: own(user.dockIconSize, layout.icon_size),
    magnification: own(user.dockMagnification, layout.magnification), launcher: launcherOf(layout.launcher),
    indicator: layout.indicator
  }
}

// What stands in the dock, in order: the launcher if asked for, pinned apps
// then running apps as "app:<id>", one "line", then Downloads and Trash.
// "after-first" puts the launcher after the first pinned app (or at the start
// when nothing is pinned).
function keys(items, launcher) {
  var place = launcherOf(launcher), result = []
  var hasPinned = items.some(function(item) { return item.pinned })
  if (place === "start" || place === "after-first" && !hasPinned) result.push("launcher")
  var placed = place !== "after-first" || !hasPinned
  items.forEach(function(item) {
    result.push("app:" + item.id)
    if (!placed && item.pinned) { result.push("launcher"); placed = true }
  })
  if (place === "end") result.push("launcher")
  if (result.some(function(key) { return key.indexOf("app:") === 0 })) result.push("line")
  return result.concat(["downloads", "trash"])
}

// How much of its full size a "line" takes.
var LINE = 0.25

// Where the middle of each is along the dock while nothing is enlarged, and
// how long that is.
function places(keys, size, gap) {
  var at = 0
  var centers = keys.map(function(key) {
    var length = key === "line" ? size * LINE : size
    var center = at + length / 2
    at += length + gap
    return center
  })
  return { centers: centers, length: Math.max(at - gap, 0) }
}

// The size of the icons at which all fit into `room` along the dock, with those
// under the pointer enlarged, or the wanted one if that does.
function fit(keys, size, gap, room, magnification) {
  var lines = keys.filter(function(key) { return key === "line" }).length
  var parts = keys.length - lines + lines * LINE + (magnification > 100 ? 4 * (magnification / 100 - 1) : 0)
  return Math.max(Math.min(size, Math.floor((room - gap * (keys.length - 1)) / parts)), 16)
}

// How much an icon grows with the pointer `distance` away from its middle. The
// two on each side take part.
function zoom(distance, size, magnification) {
  var reach = size * 2.5
  if (!(magnification > 100) || !(Math.abs(distance) < reach)) return 1
  return 1 + (magnification / 100 - 1) * (1 + Math.cos(Math.PI * distance / reach)) / 2
}

// The pins after an app was dropped at a place among them.
function reorder(pins, id, index) {
  var others = pins.filter(function(pin) { return pin !== id })
  var at = Math.min(Math.max(index, 0), others.length)
  return others.slice(0, at).concat([id], others.slice(at))
}

// Which pin an app becomes when it is let go `at` along the shelf, measured from
// the middle of the dock.
function pinAt(keys, size, gap, at) {
  var row = places(keys, size, gap)
  return row.centers.filter(function(center, index) {
    return keys[index].indexOf("app:") === 0 && center < at + row.length / 2
  }).length
}

// Which of an app's windows a click brings forward: the next one when the app
// is in front, otherwise a visible one if there is one, or the first minimized
// one to bring it back. -1 means start the app.
function clickTarget(windows) {
  if (!windows || windows.length === 0) return -1
  for (var i = 0; i < windows.length; i++) {
    if (windows[i].active && !windows[i].minimized) return (i + 1) % windows.length
  }
  for (i = 0; i < windows.length; i++) {
    if (!windows[i].minimized) return i
  }
  return 0
}

function togglePin(pins, id) {
  return pins.indexOf(id) >= 0 ? pins.filter(function(pin) { return pin !== id }) : pins.concat([id])
}

// The menu of an app in the dock: its windows, what else it can start,
// then what can be done with it.
function menu(item, windows, actions, t) {
  function msg(key, fallback) { return typeof t === "function" ? t(key, {}, fallback) : fallback }
  var rows = windows.map(function(window, index) {
    return { id: "window", index: index, title: window.title || item.name, checked: window.active }
  })
  if (rows.length) rows.push({ separator: true })
  // A window of Tom itself is there while it is open.
  if (!item.own) rows.push({ id: "new", title: windows.length ? msg("shell.app_menu.new_window", "New Window") : msg("shell.dock.open", "Open") })
  actions.forEach(function(action) { rows.push({ id: "action", action: action.id, title: action.name }) })
  if (!item.own) rows.push({ id: "pin", title: item.pinned ? msg("shell.dock.unpin", "Remove from Dock") : msg("shell.dock.pin", "Keep in Dock") })
  var quit = { id: "quit", title: msg("shell.app_menu.quit", "Quit") }
  if (windows.length) {
    var hide = { id: "hide", title: msg("shell.app_menu.hide", "Hide") }
    rows.push.apply(rows, item.own ? [hide, quit] : [{ separator: true }, hide, quit])
  }
  return rows
}

// One line from services/dock-places.sh:
//   T <0|1> <trash-path> <downloads-path> <recent-name>...
// Returns null for a line that is not a state.
function parsePlaces(line) {
  var parts = String(line || "").split("\t")
  if (parts.length < 4 || parts[0] !== "T") return null
  var downloads = parts[3], recent = []
  for (var i = 4; i < parts.length; i++) {
    if (!parts[i]) continue
    recent.push({ name: parts[i], path: joinPath(downloads, parts[i]) })
  }
  return { trashFull: parts[1] === "1", trashPath: parts[2], downloadsPath: downloads, recent: recent }
}

function joinPath(directory, name) {
  var base = String(directory || "").replace(/\/+$/, "")
  return base + "/" + String(name || "")
}

// The glyph of a place in the dock.
function placeGlyph(kind, trashFull) {
  if (kind === "trash") return trashFull ? "trash-full" : "trash"
  if (kind === "downloads") return "folder-download"
  return "grid"
}

// The menu of the Trash in the dock.
function trashMenu(full, t) {
  function msg(key, fallback) { return typeof t === "function" ? t(key, {}, fallback) : fallback }
  return [
    { id: "trash-open", title: msg("shell.dock.open", "Open"), glyph: "folder" },
    { id: "trash-empty", title: msg("shell.menu.empty_trash", "Empty the Trash\u2026"), glyph: "trash", danger: true, enabled: !!full }
  ]
}

// The menu of Downloads in the dock: the newest files, then the folder itself.
function downloadsMenu(recent, t) {
  function msg(key, fallback) { return typeof t === "function" ? t(key, {}, fallback) : fallback }
  var rows = (recent || []).slice(0, 8).map(function(item) {
    return { id: "download-open", title: item.name, glyph: "document", path: item.path }
  })
  if (rows.length > 0) rows.push({ separator: true })
  rows.push({ id: "downloads-open", title: msg("shell.dock.open_in_files", "Open in Files"), glyph: "folder" })
  return rows
}

// The menu of the dock itself.
function ownMenu(settings, t) {
  function msg(key, fallback) { return typeof t === "function" ? t(key, {}, fallback) : fallback }
  function place(value, title) { return { id: "position", value: value, title: title, checked: settings.position === value } }
  return [
    { id: "autohide", value: !settings.autohide, title: msg("shell.dock.autohide", "Hide When Not in Use"), checked: settings.autohide },
    { id: "magnification", value: settings.magnification > 100 ? 100 : 140, title: msg("shell.dock.magnify", "Enlarge Under the Pointer"), checked: settings.magnification > 100 },
    { separator: true },
    place("left", msg("shell.dock.left", "Left")), place("bottom", msg("shell.dock.bottom", "Bottom")), place("right", msg("shell.dock.right", "Right")),
    { separator: true },
    { id: "settings", title: msg("shell.dock.settings", "Dock Settings\u2026") }
  ]
}

if (typeof module !== "undefined") {
  module.exports = {
    launcherOf: launcherOf,
    placeGlyph: placeGlyph,
    effectivePins: effectivePins,
    items: items,
    settings: settings,
    keys: keys,
    places: places,
    fit: fit,
    zoom: zoom,
    reorder: reorder,
    pinAt: pinAt,
    parsePlaces: parsePlaces,
    joinPath: joinPath,
    trashMenu: trashMenu,
    downloadsMenu: downloadsMenu,
    ownMenu: ownMenu,
    menu: menu,
    clickTarget: clickTarget,
    togglePin: togglePin
  }
}
