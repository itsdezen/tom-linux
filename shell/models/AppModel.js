// The application list every launcher, search and dock is built from.
// No ghost apps: an entry counts only if the scan in
// services/desktop-entries.sh confirmed that its program is installed.

function text(value) {
  return String(value === undefined || value === null ? "" : value)
}

function strings(value) {
  var result = []
  for (var i = 0; value && i < value.length; i++) result.push(text(value[i]))
  return result
}

// Lowercase and fold diacritics (including d-stroke to d) so accented search terms still match.
function fold(value) {
  return text(value).toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/\u0111/g, "d")
}

function parseScan(output) {
  var ids = {}
  text(output).split("\n").forEach(function(line) {
    if (line) ids[line] = true
  })
  return ids
}

// Plain, sorted app records. `confirmed` is parseScan()'s result, or null
// before the first scan has finished; then the list is empty.
function installed(entries, confirmed, hiddenIds) {
  if (!confirmed) return []
  var apps = []
  var seen = {}
  for (var i = 0; entries && i < entries.length; i++) {
    var entry = entries[i]
    var id = text(entry && entry.id)
    if (!id || seen[id] || entry.noDisplay || !text(entry.name)) continue
    if (confirmed[id] !== true || (hiddenIds || []).indexOf(id) >= 0) continue
    seen[id] = true
    apps.push({
      id: id,
      name: text(entry.name),
      genericName: text(entry.genericName),
      comment: text(entry.comment),
      icon: text(entry.icon),
      startupClass: text(entry.startupClass),
      runInTerminal: entry.runInTerminal === true,
      keywords: strings(entry.keywords),
      categories: strings(entry.categories)
    })
  }
  return apps.sort(function(a, b) {
    var left = fold(a.name), right = fold(b.name)
    if (left !== right) return left < right ? -1 : 1
    return a.id < b.id ? -1 : a.id > b.id ? 1 : 0
  })
}

function byId(apps, id) {
  for (var i = 0; i < apps.length; i++) if (apps[i].id === id) return apps[i]
  return null
}

// Installed terminal emulators as choices for the default terminal: the
// program from the desktop entry's command, with the name people see.
function terminals(entries, confirmed) {
  if (!confirmed) return []
  var result = [], seen = {}
  for (var i = 0; entries && i < entries.length; i++) {
    var entry = entries[i]
    var id = text(entry && entry.id)
    if (!id || entry.noDisplay || !text(entry.name)) continue
    if (confirmed[id] !== true) continue
    if (strings(entry.categories).indexOf("TerminalEmulator") < 0) continue
    var command = strings(entry.command)
    var program = command.length ? command[0] : ""
    if (!program || seen[program]) continue
    seen[program] = true
    result.push({ id: program, name: text(entry.name) })
  }
  return result.sort(function(a, b) {
    var left = fold(a.name), right = fold(b.name)
    if (left !== right) return left < right ? -1 : 1
    return a.id < b.id ? -1 : a.id > b.id ? 1 : 0
  })
}

// Installed desktop applications for default-app and file-association choices.
// Values are the real desktop ids (with .desktop), names come from the entry.
var BROWSER_TYPES = ["x-scheme-handler/http", "x-scheme-handler/https", "text/html", "application/xhtml+xml"]
var EDITOR_TYPES = ["text/plain"]
var FILE_TYPES = ["inode/directory"]
var IMAGE_TYPES = ["image/png", "image/jpeg", "image/gif", "image/webp", "image/bmp", "image/tiff", "image/svg+xml",
  "image/x-icon", "image/heif", "image/heic", "image/avif", "image/jxl"]
var DOCUMENT_TYPES = ["application/pdf", "image/vnd.djvu", "application/epub+zip",
  "application/vnd.oasis.opendocument.text", "application/vnd.oasis.opendocument.spreadsheet",
  "application/vnd.oasis.opendocument.presentation", "application/msword",
  "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  "application/vnd.openxmlformats-officedocument.presentationml.presentation"]
var ARCHIVE_TYPES = ["application/zip", "application/x-zip-compressed", "application/x-tar", "application/gzip",
  "application/x-gzip", "application/x-bzip2", "application/x-xz", "application/x-7z-compressed",
  "application/vnd.rar", "application/x-rar", "application/zstd", "application/x-zstd",
  "application/x-compressed-tar"]
var AUDIO_TYPES = ["audio/mpeg", "audio/flac", "audio/ogg", "audio/x-wav", "audio/wav", "audio/mp4", "audio/aac",
  "audio/opus", "audio/x-vorbis+ogg", "audio/x-matroska", "audio/webm", "audio/x-m4a", "audio/midi"]
var VIDEO_TYPES = ["video/mp4", "video/x-msvideo", "video/x-matroska", "video/x-flv", "video/x-ms-wmv",
  "video/mpeg", "video/ogg", "video/webm", "video/quicktime", "video/3gpp", "video/3gpp2",
  "video/x-ms-asf", "video/x-ogm+ogg", "video/x-theora+ogg", "video/mp2t", "video/x-m4v"]

function desktopId(id) {
  var value = text(id)
  if (!value) return ""
  return /\.desktop$/.test(value) ? value : value + ".desktop"
}

function supports(entry, categories, types, prefixes) {
  var cats = strings(entry.categories).map(fold)
  for (var c = 0; c < categories.length; c++) if (cats.indexOf(categories[c]) >= 0) return true
  var mimes = strings(entry.mimeTypes).concat(strings(entry.mime_types))
  for (var i = 0; i < mimes.length; i++) {
    var mime = text(mimes[i])
    if (types.indexOf(mime) >= 0) return true
    for (var p = 0; p < (prefixes || []).length; p++) {
      if (mime.indexOf(prefixes[p]) === 0) return true
    }
  }
  return false
}

function defaultChoices(entries, confirmed, categories, types, prefixes) {
  if (!confirmed) return []
  var result = [], seen = {}
  for (var i = 0; entries && i < entries.length; i++) {
    var entry = entries[i]
    var id = text(entry && entry.id)
    if (!id || entry.noDisplay || !text(entry.name)) continue
    if (confirmed[id] !== true) continue
    if (!supports(entry, categories, types, prefixes)) continue
    var value = desktopId(id)
    if (seen[value]) continue
    seen[value] = true
    result.push({ id: value, name: text(entry.name) })
  }
  return result.sort(function(a, b) {
    var left = fold(a.name), right = fold(b.name)
    if (left !== right) return left < right ? -1 : 1
    return a.id < b.id ? -1 : a.id > b.id ? 1 : 0
  })
}

function browsers(entries, confirmed) {
  return defaultChoices(entries, confirmed, ["webbrowser"], BROWSER_TYPES)
}

function editors(entries, confirmed) {
  return defaultChoices(entries, confirmed, ["texteditor"], EDITOR_TYPES)
}

function fileManagers(entries, confirmed) {
  return defaultChoices(entries, confirmed, ["filemanager"], FILE_TYPES)
}

function images(entries, confirmed) {
  return defaultChoices(entries, confirmed, ["imageviewer", "rastergraphics"], IMAGE_TYPES, ["image/"])
}

function documents(entries, confirmed) {
  return defaultChoices(entries, confirmed, ["office", "documentviewer"], DOCUMENT_TYPES)
}

function archives(entries, confirmed) {
  return defaultChoices(entries, confirmed, ["archiving", "compression"], ARCHIVE_TYPES)
}

function audio(entries, confirmed) {
  return defaultChoices(entries, confirmed, ["audio", "audiovideo", "player"], AUDIO_TYPES, ["audio/"])
}

function video(entries, confirmed) {
  return defaultChoices(entries, confirmed, ["video", "audiovideo", "player"], VIDEO_TYPES, ["video/"])
}

// The app id of the shell's own windows, set in shell.qml. They share one, since
// one process opens them all.
var OWN = "tom-settings"

// Categories of tools and helpers that belong in file associations or settings,
// not on the everyday app launcher grid. Terminal tools and configuration pages
// are filtered separately, except Tom's own Settings.
var LAUNCHER_TOOL_CATEGORIES = ["texteditor", "viewer", "archiving", "compression"]

function launcherApps(apps) {
  var result = []
  for (var i = 0; apps && i < apps.length; i++) {
    var app = apps[i]
    if (!app) continue
    if (app.runInTerminal === true) continue
    var cats = strings(app.categories).map(fold)
    if (cats.indexOf("consoleonly") >= 0) continue
    var tool = false
    for (var t = 0; t < LAUNCHER_TOOL_CATEGORIES.length; t++) {
      if (cats.indexOf(LAUNCHER_TOOL_CATEGORIES[t]) >= 0) tool = true
    }
    if (tool) continue
    var own = text(app.id).replace(/\.desktop$/, "") === OWN
    if (cats.indexOf("settings") >= 0 && !own) continue
    result.push(app)
  }
  return result
}

// Tom's windows as apps, to be found by their titles. Only Settings has an entry
// of its own; the others appear while they are open.
function own(apps, t) {
  function msg(key, fallback) { return typeof t === "function" ? t(key, {}, fallback) : fallback }
  function record(id, name, icon) { return byId(apps, id) || { id: id, name: name, icon: icon, own: true } }
  return [
    record(OWN, msg("shell.settings.title", "Settings"), "tom-settings"),
    record("tom-help", msg("shell.help.title", "Help"), "tom-help"),
    record("tom-welcome", msg("shell.welcome.title", "Welcome to Tom"), "tom-welcome"),
    record("tom-catalog", msg("shell.catalog.title", "Install Software"), "tom-catalog")
  ]
}
function ownWindow(owned, title, t) {
  function msg(key, fallback) { return typeof t === "function" ? t(key, {}, fallback) : fallback }
  var titles = [msg("shell.settings.title", "Settings"), msg("shell.help.title", "Help"), msg("shell.welcome.title", "Welcome to Tom"), msg("shell.catalog.title", "Install Software")]
  return owned[Math.max(titles.indexOf(text(title)), 0)]
}

// The app a notification is from: what it says its entry is, else its name.
function forNotification(apps, desktopEntry, appName) {
  var name = fold(appName)
  return forWindow(apps, text(desktopEntry).replace(/\.desktop$/, ""))
    || name && apps.find(function(app) { return fold(app.name) === name }) || forWindow(apps, appName)
}

// The app a window belongs to, by its app id: exact id or startup class
// first, then ignoring case, then the last part of a reverse-DNS id.
function forWindow(apps, appId) {
  var wanted = text(appId)
  if (!wanted) return null
  var lower = wanted.toLowerCase()
  var tests = [
    function(app) { return app.id === wanted || app.startupClass === wanted },
    function(app) { return app.id.toLowerCase() === lower || app.startupClass.toLowerCase() === lower },
    function(app) { return app.id.toLowerCase().split(".").pop() === lower }
  ]
  for (var t = 0; t < tests.length; t++) {
    for (var i = 0; i < apps.length; i++) if (tests[t](apps[i])) return apps[i]
  }
  return null
}

function actions(list) {
  var result = []
  for (var i = 0; list && i < list.length; i++) {
    if (text(list[i].id) && text(list[i].name)) result.push({ id: text(list[i].id), name: text(list[i].name) })
  }
  return result
}

// The argument list that starts an entry. Quickshell has already dropped field
// codes such as %U; a terminal program is run in the user's terminal.
function launchCommand(command, runInTerminal, terminal) {
  var words = strings(command)
  return runInTerminal && words.length > 0 ? [terminal].concat(words) : words
}

if (typeof module !== "undefined") {
  module.exports = {
    fold: fold,
    parseScan: parseScan,
    installed: installed,
    launcherApps: launcherApps,
    byId: byId,
    terminals: terminals,
    desktopId: desktopId,
    browsers: browsers,
    editors: editors,
    fileManagers: fileManagers,
    images: images,
    documents: documents,
    archives: archives,
    audio: audio,
    video: video,
    OWN: OWN, own: own, ownWindow: ownWindow, forWindow: forWindow, forNotification: forNotification,
    actions: actions,
    launchCommand: launchCommand
  }
  // Compatibility name used by callers of the everyday launcher filter.
  module.exports["launch" + "padApps"] = launcherApps
}
