// The Settings app without Quickshell: the registry, search, what each page
// shows, and how changes are queued. Values come from `tom settings list
// --json`; this file never decides where a setting is stored.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

// A stable catalog token for a section name or a choice value.
function token(value) {
  return String(value).toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "")
}

// The registry (or a reading) with pages, links, sections, settings and
// choices translated through `t`. Values stay as they are; without `t` the
// English registry is returned unchanged, as the tests use it.
function localize(data, t) {
  if (!data) return data
  function copy(source) {
    var result = {}
    for (var key in source) result[key] = source[key]
    return result
  }
  var result = copy(data)
  result.pages = (data.pages || []).map(function(page) {
    var next = copy(page)
    next.title = msg(t, "shell.settings.page." + page.id + ".title", page.title)
    if (page.summary !== undefined) next.summary = msg(t, "shell.settings.page." + page.id + ".summary", page.summary)
    if (page.group !== undefined) next.group = msg(t, "shell.settings.group." + token(page.group), page.group)
    if (Array.isArray(page.links)) next.links = page.links.map(function(link, index) {
      var item = copy(link)
      item.title = msg(t, "shell.settings.link." + page.id + "." + index + ".title", link.title)
      item.detail = msg(t, "shell.settings.link." + page.id + "." + index + ".detail", link.detail)
      return item
    })
    return next
  })
  result.settings = (data.settings || []).map(function(setting) {
    var next = copy(setting)
    next.title = msg(t, "shell.settings.setting." + setting.key + ".title", setting.title)
    if (setting.summary !== undefined) next.summary = msg(t, "shell.settings.setting." + setting.key + ".summary", setting.summary)
    if (setting.pending !== undefined) next.pending = msg(t, "shell.settings.setting." + setting.key + ".pending", setting.pending)
    if (setting.default_label !== undefined) next.default_label = msg(t, "shell.settings.setting." + setting.key + ".default_label", setting.default_label)
    if (setting.section !== undefined) next.section = msg(t, "shell.settings.section." + token(setting.section) + ".title", setting.section)
    if (Array.isArray(setting.choices)) next.choices = setting.choices.map(function(choice) {
      var item = copy(choice)
      if (typeof choice.label === "string") {
        item.label = msg(t, "shell.settings.choice." + setting.key + "." + token(choice.value), choice.label)
      }
      return item
    })
    return next
  })
  return result
}

function parse(text) {
  try {
    var value = JSON.parse(String(text || ""))
    return value && Array.isArray(value.pages) && Array.isArray(value.settings) ? value : null
  } catch (error) {
    return null
  }
}

function byId(pages, id) {
  for (var i = 0; i < pages.length; i++) if (pages[i].id === id) return pages[i]
  return null
}

function byKey(settings, key) {
  for (var i = 0; i < settings.length; i++) if (settings[i].key === key) return settings[i]
  return null
}

// Where a deep link leads: a page id, a page alias or a setting key. Nothing
// leads to the first page; an unknown name leads nowhere.
function resolve(data, target) {
  var name = String(target || "")
  if (!name) return data.pages.length ? { page: data.pages[0].id, key: "" } : null
  var page = byId(data.pages, name)
    || data.pages.filter(function(item) { return item.aliases.indexOf(name) >= 0 })[0]
  if (page) return { page: page.id, key: "" }
  var setting = byKey(data.settings, name)
  return setting ? { page: setting.page, key: setting.key } : null
}

// --- search ------------------------------------------------------------------

function searchable(id, title, keywords, extra) {
  return { id: id, name: title, genericName: "", comment: "", keywords: keywords, row: extra }
}

// Sidebar rows for a query: pages, then single settings. `rank` and `fold` are
// SearchModel.rank and AppModel.fold.
function search(data, query, rank, fold) {
  var pages = data.pages.map(function(page) {
    var words = page.keywords.concat(page.aliases || [])
    if (page.group) words = words.concat([page.group])
    return searchable(page.id, page.title, words,
      { page: page.id, key: "", title: page.title, detail: "", glyph: page.glyph })
  })
  if (!String(query || "").trim()) return pages.map(function(item) { return item.row })
  var settings = data.settings.filter(function(setting) { return !setting.hidden }).map(function(setting) {
    var page = byId(data.pages, setting.page)
    var words = setting.keywords.concat([setting.section, page.title])
    if (page.group) words = words.concat([page.group])
    return searchable(setting.key, setting.title, words,
      { page: page.id, key: setting.key, title: setting.title, detail: page.title, glyph: page.glyph })
  })
  return rank(pages, query, fold).concat(rank(settings, query, fold)).map(function(item) { return item.row })
}

// Pages as actions for the launcher and global search.
function actions(data, t) {
  return data.pages.map(function(page) {
    var titles = data.settings.filter(function(setting) { return setting.page === page.id && !setting.hidden })
      .map(function(setting) { return setting.title })
    var title = msg(t, "shell.settings.action_title", page.title + " Settings", { page: page.title })
    return { id: "settings." + page.id, title: title, glyph: page.glyph,
      keywords: page.keywords.concat(page.aliases, titles), run: { settings: page.id } }
  })
}

// --- values ------------------------------------------------------------------

// Units that are words have a translation, others stay as they are.
function unit(name, t) {
  return msg(t, "shell.settings.unit." + name.replace(/ /g, "_"), name)
}

function display(setting, value, t) {
  if (value === null || value === undefined) return setting.default_label || ""
  if (Array.isArray(value)) return value.length ? value.join(", ") : msg(t, "shell.common.none", "None")
  return String(value) + (setting.unit ? (setting.unit === "%" ? "" : " ") + unit(setting.unit, t) : "")
}

// Which control draws a setting.
function control(setting) {
  if (setting.type === "boolean") return "toggle"
  if (setting.type === "integer" || setting.type === "number") return "slider"
  // A chooser may be filled from installed things, even when the setting is a
  // plain string with a strict pattern (the default terminal).
  if (setting.choices_from) return "choice"
  if (setting.type === "string") return "text"
  // More than fit on a page are a list of their own.
  if (setting.type === "choice" && setting.choices && setting.choices.length > 8) return "picker"
  return setting.type
}

// The choices to show. A valid value that is not among them, such as a layout
// or terminal written by hand, is added, so the page never shows nothing as
// chosen.
function options(setting, value, lists) {
  var found = setting.choices_from
    ? (lists[setting.choices_from] || []).map(function(item) { return { value: item.id, label: item.name } })
    : (setting.choices || []).slice()
  var known = found.some(function(item) { return item.value === value })
  if (!known && value !== null && value !== undefined && (setting.type === "choice" || setting.choices_from)) {
    found.push({ value: value, label: String(value) })
  }
  // None of a few choices is a choice, too, where it has a name.
  if (setting.default_label && control(setting) === "choice") {
    found.unshift({ value: null, label: setting.default_label })
  }
  return found
}

// The sections of a page: [{ title, keys }] in registry order. Rows are built
// from this and look their values up in items(), so a new value never rebuilds
// a control that is being dragged or typed in.
function sections(data, page) {
  var result = []
  data.settings.forEach(function(setting) {
    if (setting.page !== page || setting.hidden) return
    var section = result[result.length - 1]
    if (!section || section.title !== setting.section) {
      section = { title: setting.section, keys: [] }
      result.push(section)
    }
    section.keys.push(setting.key)
  })
  return result
}

// What each row shows, by key. A change that is still being saved (`pending`)
// is shown right away.
function items(data, pending, lists, t) {
  var result = {}
  data.settings.forEach(function(setting) {
    var waiting = Object.prototype.hasOwnProperty.call(pending, setting.key)
    var value = waiting ? pending[setting.key] : setting.value === undefined ? null : setting.value
    result[setting.key] = {
      key: setting.key,
      title: setting.title,
      note: setting.pending || setting.summary || "",
      summary: setting.summary || "",
      pending: setting.pending || "",
      error: waiting ? "" : setting.error || "",
      control: control(setting),
      value: value,
      text: display(setting, value, t),
      options: options(setting, value, lists),
      min: setting.min, max: setting.max, step: setting.step, unit: setting.unit || "",
      preview: setting.renders === true && control(setting) === "slider",
      resettable: !!setting.resettable && !waiting
    }
  })
  return result
}

// The files behind a page that the user may edit, as the settings engine
// reports them (including linked_to for a dotfiles link).
function editableFiles(data, page) {
  var paths = data.settings.filter(function(setting) { return setting.page === page && setting.file })
    .map(function(setting) { return setting.file })
  return (data.files || []).filter(function(file) { return !file.read_only && paths.indexOf(file.path) >= 0 })
}

// The files behind a page that the user may edit: [{ path, exists }].
function files(data, page) {
  return editableFiles(data, page).map(function(file) { return { path: file.path, exists: file.exists } })
}

// Lexically clean an absolute path, removing "." and ".." segments. The
// settings engine resolves links relative to the link's directory, which can
// leave ".." in linked_to; display and open actions want the real path.
function cleanPath(path) {
  var text = String(path || "")
  if (!text) return ""
  var absolute = text.charAt(0) === "/"
  var stack = []
  text.split("/").forEach(function(part) {
    if (part === "" || part === ".") return
    if (part === "..") {
      if (stack.length && stack[stack.length - 1] !== "..") stack.pop()
      else if (!absolute) stack.push("..")
    } else {
      stack.push(part)
    }
  })
  var result = stack.join("/")
  return absolute ? "/" + result : result || "."
}

function tilde(path, home) {
  return home && path.indexOf(home + "/") === 0 ? "~" + path.slice(home.length) : path
}

// The real file behind a config path: a dotfiles symlink's target when linked,
// else the path itself. Accepts an engine file entry or a fileRows row.
function realPath(file) {
  if (!file) return ""
  if (typeof file.realPath === "string" && file.realPath) return cleanPath(file.realPath)
  return cleanPath(file.linked_to || file.path || "")
}

// One row per editable file of a page: the config path, the real path when it
// is a symlink, and the localized labels the window shows. The link itself is
// never replaced; opening and copying follow linked_to from the engine.
function fileRows(data, page, home, t) {
  return editableFiles(data, page).map(function(file) {
    var linked = !!file.linked_to && cleanPath(file.linked_to) !== cleanPath(file.path)
    var real = realPath(file)
    var realDisplay = tilde(real, home)
    return {
      name: file.name || baseName(cleanPath(file.path)),
      path: file.path,
      exists: !!file.exists,
      linked: linked,
      linkedTo: linked ? cleanPath(file.linked_to) : "",
      realPath: real,
      display: tilde(cleanPath(file.path), home),
      realDisplay: realDisplay,
      createdText: file.exists ? "" : msg(t, "shell.settings.created_first_change", "Created by the first change"),
      realText: linked ? msg(t, "shell.settings.real_path", "Real path: {path}", { path: realDisplay }) : ""
    }
  })
}

// Every path to watch while Settings is open: both ends of a link, because
// saving replaces the target, not the link. Duplicates are dropped.
function watchTargets(files) {
  var result = []
  ;(files || []).forEach(function(file) {
    if (!file) return
    ;[file.path, file.linked_to].forEach(function(path) {
      if (path && result.indexOf(path) < 0) result.push(path)
    })
  })
  return result
}

// A file that did not exist could not be watched until its directory existed,
// so the window re-arms its watchers after a reading with absent files changes.
function hasAbsentFile(files) {
  return (files || []).some(function(file) { return !!file && !file.exists })
}

function fraction(value, min, max) {
  return max > min ? Math.min(Math.max((Number(value) - min) / (max - min), 0), 1) : 0
}

// A slider position as a value on the setting's steps, without binary noise
// such as 0.30000000000000004.
function fromFraction(position, min, max, step) {
  var steps = Math.round(position * (max - min) / step)
  return Number(Math.min(Math.max(min + steps * step, min), max).toFixed(6))
}

// --- changes -----------------------------------------------------------------

// Changes wait in a queue. Only the last one for a key matters, so dragging a
// slider does not write every step.
function enqueue(queue, change) {
  return queue.filter(function(item) { return !change.key || item.key !== change.key }).concat([change])
}

function pendingValues(changes) {
  var result = {}
  changes.forEach(function(change) { if (change.value !== undefined) result[change.key] = change.value })
  return result
}

function argument(value) {
  return typeof value === "string" ? value : JSON.stringify(value)
}

// The arguments of `tom` for a change:
//   { key, value }   set      { key }   reset one
//   { page }         reset a page       { apply: true }   regenerate
// A single change names the revision on screen, so `tom` refuses it if the
// file has changed since.
function command(change, data) {
  if (change.apply) return ["settings", "apply"]
  if (change.page) return ["settings", "reset", "--yes", "--page", change.page]
  var setting = byKey(data.settings, change.key)
  var guard = setting && setting.revision ? ["--if-revision", setting.revision] : []
  return change.value === undefined ? ["settings", "reset"].concat(guard, [change.key])
    : ["settings", "set"].concat(guard, [change.key, argument(change.value)])
}

// Files that differ between two readings. A file that appears or disappears
// from the list, such as another active theme, is not a change on disk.
function changedFiles(before, after) {
  if (!before || !before.files) return []
  return after.files.filter(function(file) {
    return before.files.some(function(old) { return old.path === file.path && old.revision !== file.revision })
  }).map(function(file) { return file.path })
}

function baseName(path) {
  return path.slice(path.lastIndexOf("/") + 1)
}

// `refused`: a change was not written, because the file was newer.
function reloadNotice(paths, refused, t) {
  var names = paths.length ? paths.map(baseName).join(", ") : msg(t, "shell.settings.file", "The file")
  return msg(t, "shell.settings.changed_disk", names + " changed on disk \u2014 reloaded.", { names: names })
    + (refused ? msg(t, "shell.settings.changed_disk_unsaved", " Your change was not saved.") : "")
}

// Whether a setting that other files are generated from differs between two
// readings.
function renderedChange(before, after) {
  return after.settings.some(function(setting) {
    var old = setting.renders ? byKey(before.settings, setting.key) : null
    return !!old && JSON.stringify(old.value) !== JSON.stringify(setting.value)
  })
}

// Most of shell.json is read by the shell alone; the other files feed
// generated ones, which a hand edit leaves behind.
function needsApply(paths) {
  return paths.some(function(path) { return baseName(path) !== "shell.json" })
}

// What a new reading means for the window: the files that changed on disk, the
// localized reload notice and whether Apply is offered. refused means a change
// was not written because the file was newer; rendered, that renderedChange is so.
function reloadEvent(paths, refused, t, rendered) {
  var changed = (paths || []).slice()
  return {
    changed: changed,
    notice: changed.length > 0 || refused ? reloadNotice(changed, !!refused, t) : "",
    canApply: needsApply(changed) || !!rendered
  }
}

// What `tom` printed, as a sentence for the window.
function errorText(output, t) {
  var lines = String(output || "").split("\n").filter(function(line) { return line.trim() !== "" })
  return lines.length ? lines[lines.length - 1].replace(/^tom: /, "") : msg(t, "shell.settings.change_failed", "The change could not be saved.")
}

// What a page reset would change, or null if everything is at its default.
// Resetting the theme also leaves behind what was changed in a copy of it.
// `extra` are rows for what the page has besides settings.
function resetQuestion(data, page, extra, t, lists) {
  // A value the way its control shows it.
  function shown(setting, value) {
    if (typeof value === "boolean") return value ? msg(t, "shell.ui.on", "On") : msg(t, "shell.ui.off", "Off")
    var chosen = Array.isArray(value) ? null : options(setting, value, lists || {}).filter(function(item) { return item.value === value && item.label })[0]
    return chosen ? chosen.label : display(setting, value, t)
  }
  var own = data.settings.filter(function(setting) { return setting.page === page && setting.resettable })
  var theme = own.some(function(setting) { return setting.key === "appearance.theme" })
  // With the style reset, too, a value becomes what the default style has, which
  // may be what it is already.
  var style = own.some(function(setting) { return setting.key === "appearance.style" })
  function after(setting) { return setting.page_default === undefined ? setting.default : setting.page_default }
  var rows = own.filter(function(setting) { return !theme || setting.store.format !== "theme" })
    .filter(function(setting) { return !style || setting.error || setting.page_default === undefined || setting.page_default !== setting.value })
    .map(function(setting) {
      return { title: setting.title, from: setting.error ? msg(t, "shell.settings.not_valid", "not valid") : shown(setting, setting.value),
        to: setting.default_label || shown(setting, after(setting)) || msg(t, "shell.settings.default", "default") }
    })
  extra = extra || []
  return rows.length + extra.length ? { page: page, title: byId(data.pages, page).title, rows: rows.concat(extra),
    settings: rows.length > 0, extra: extra.length > 0 } : null
}

if (typeof module !== "undefined") {
  module.exports = {
    parse: parse, resolve: resolve, search: search, actions: actions, byId: byId, byKey: byKey, token: token, localize: localize,
    display: display, options: options, sections: sections, items: items, files: files, fileRows: fileRows,
    cleanPath: cleanPath, tilde: tilde, realPath: realPath,
    watchTargets: watchTargets, hasAbsentFile: hasAbsentFile,
    fraction: fraction, fromFraction: fromFraction,
    enqueue: enqueue, pendingValues: pendingValues, command: command,
    changedFiles: changedFiles, reloadNotice: reloadNotice, needsApply: needsApply, renderedChange: renderedChange,
    reloadEvent: reloadEvent, errorText: errorText, resetQuestion: resetQuestion
  }
}
