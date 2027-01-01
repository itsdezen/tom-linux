// Help without Quickshell: the bundled topics, their search, and words for the
// report of `tom-help-diagnostics --json`.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

function parse(text, key) {
  try {
    var value = JSON.parse(String(text || ""))
    return value && typeof value === "object" && value[key] ? value : null
  } catch (error) {
    return null
  }
}

function byId(data, id) {
  for (var i = 0; i < data.topics.length; i++) if (data.topics[i].id === id) return data.topics[i]
  return null
}

// A deep link: "manual", "diagnostics", a topic, or "topic.section". Nothing leads to
// the first topic; an unknown name leads nowhere.
function resolve(data, target) {
  var name = String(target || "")
  if (name === "diagnostics" || name === "manual") return { topic: name, section: "" }
  if (!name) return data.topics.length ? { topic: data.topics[0].id, section: "" } : null
  var parts = name.split("."), topic = byId(data, parts[0])
  if (!topic || parts.length > 2) return null
  if (parts.length === 1) return { topic: topic.id, section: "" }
  return topic.sections.some(function(section) { return section.id === parts[1] }) ? { topic: topic.id, section: parts[1] } : null
}

// --- translations --------------------------------------------------------------

// A copy of the topics with every text looked up in the catalog. Keys follow
// the structure so a translator can find them:
//   shell.help.topic.<topic>.title / .summary
//   shell.help.topic.<topic>.section.<section>.title
//   shell.help.topic.<topic>.section.<section>.b<index>        paragraph
//   ...b<index>.s<j> / .p<j>                                   steps / points
//   ...b<index>.label, ...b<index>.c<j>.title                  buttons / compare rows
// A missing key keeps the English text from topics.json.
function localize(data, t) {
  if (!data || !Array.isArray(data.topics) || typeof t !== "function") return data
  var copy = {}
  for (var key in data) copy[key] = data[key]
  copy.topics = data.topics.map(function(topic) {
    var base = "shell.help.topic." + topic.id
    var next = {}
    for (var k in topic) next[k] = topic[k]
    next.title = msg(t, base + ".title", topic.title)
    next.summary = msg(t, base + ".summary", topic.summary)
    next.sections = topic.sections.map(function(section) {
      var where = base + ".section." + section.id
      var result = {}
      for (var s in section) result[s] = section[s]
      result.title = msg(t, where + ".title", section.title)
      result.blocks = section.blocks.map(function(block, index) {
        var at = where + ".b" + index
        if (typeof block === "string") return msg(t, at, block)
        var out = {}
        for (var name in block) {
          if (name === "steps" || name === "points") {
            out[name] = block[name].map(function(text, j) {
              return msg(t, at + "." + (name === "steps" ? "s" : "p") + j, text)
            })
          } else if (name === "label") {
            out[name] = msg(t, at + ".label", block.label)
          } else if (name === "compare") {
            out.compare = block.compare.map(function(row, j) {
              var copyRow = {}
              for (var c in row) copyRow[c] = row[c]
              copyRow.title = msg(t, at + ".c" + j + ".title", row.title)
              return copyRow
            })
          } else {
            out[name] = block[name]
          }
        }
        return out
      })
      return result
    })
    return next
  })
  return copy
}

// --- shortcuts in the text -----------------------------------------------------

// The cheat sheet by action. Numbered actions have the name they share.
function keys(groups) {
  var found = {}
  groups.forEach(function(group) {
    group.rows.forEach(function(row) { found[row.id.replace(".{n}", "")] = { title: row.title, shortcuts: row.shortcuts, planned: !!row.planned } })
  })
  return found
}

function key(found, id) {
  var row = Object.prototype.hasOwnProperty.call(found, id) ? found[id] : null
  return row && !row.planned ? row.shortcuts[0] : ""
}

// "{shell.search}" (or its catalog form "{shell_search}") becomes the keys in
// use, so Help is right after a change.
function fill(text, found, t) {
  var byName = {}
  Object.keys(found).forEach(function(id) { byName[id.replace(/[.-]/g, "_")] = id })
  var none = msg(t, "shell.help.no_shortcut", "(no shortcut set)")
  return String(text).replace(/\{([A-Za-z_][A-Za-z0-9_.-]*)\}/g, function(_all, name) {
    if (!/[._-]/.test(name)) return _all
    var id = name.indexOf(".") >= 0 ? name : (byName[name] || "")
    return id ? (key(found, id) || none) : none
  })
}

// --- search --------------------------------------------------------------------

function words(block) {
  if (typeof block === "string") return block
  return [].concat(block.steps || [], block.points || [], block.command || [], block.label || [],
    (block.compare || []).map(function(row) { return row.title + " " + row.mac + " " + row.windows })).join(" ")
}

// Rows { topic, section, title, detail, glyph } for the sidebar: the topics;
// or, for a query, sections and shortcuts that match. `rank` and `fold` are
// SearchModel.rank and AppModel.fold.
function search(data, query, found, rank, fold) {
  if (!String(query || "").trim()) {
    return data.topics.map(function(topic) {
      return { topic: topic.id, section: "", title: topic.title, detail: "", glyph: topic.glyph }
    })
  }
  var rows = []
  data.topics.forEach(function(topic) {
    rows.push({ id: topic.id, name: topic.title, genericName: topic.summary, comment: "", keywords: topic.keywords,
      row: { topic: topic.id, section: "", title: topic.title, detail: topic.summary, glyph: topic.glyph } })
    topic.sections.forEach(function(section) {
      rows.push({ id: "", name: section.title, genericName: topic.title, comment: section.blocks.map(words).join(" "), keywords: section.keywords || [],
        row: { topic: topic.id, section: section.id, title: section.title, detail: topic.title, glyph: topic.glyph } })
    })
  })
  var shortcuts = Object.keys(found).filter(function(id) { return key(found, id) }).map(function(id) {
    return { id: "", name: found[id].title, genericName: found[id].shortcuts.join(" "), comment: "", keywords: ["shortcut", "keys"],
      row: { topic: "shortcuts", section: "", title: found[id].title, detail: found[id].shortcuts.join(", "), glyph: "keyboard" } }
  })
  return rank(rows, query, fold).slice(0, 12).concat(rank(shortcuts, query, fold).slice(0, 6)).map(function(item) { return item.row })
}

// Topics for the launcher and global search.
function actions(data, t) {
  return data.topics.map(function(topic) {
    return { id: "help." + topic.id, title: msg(t, "shell.help.actions_title", "Help: " + topic.title, { title: topic.title }), glyph: "help",
      keywords: topic.keywords.concat(topic.sections.map(function(section) { return section.title })), run: { help: topic.id } }
  })
}

// --- diagnostics ---------------------------------------------------------------

function sentence(text) { return text.charAt(0).toUpperCase() + text.slice(1) + "." }

// The latest day with changes: "3 on 2026-12-27: linux, mesa, zlib".
function lastChanges(log, t) {
  if (!log || !log.available) return msg(t, "shell.help.log_unavailable", "The package log could not be read.")
  if (log.changes.length === 0) return msg(t, "shell.help.none_recorded", "None recorded.")
  var day = log.changes[0].at.slice(0, 10)
  var names = log.changes.filter(function(change) { return change.at.slice(0, 10) === day }).map(function(change) { return change.name })
  var more = names.length === log.changes.length && names.length >= 40
  var shown = names.slice(0, 6).join(", ") + (names.length > 6 ? "\u2026" : "")
  return msg(t, more ? "shell.help.recent_changes_more" : "shell.help.recent_changes",
    names.length + (more ? " or more" : "") + " on " + day + ": " + shown,
    { count: names.length, day: day, names: shown })
}

// The report at a glance: rows { title, detail, good }. `good` is false where
// something needs attention and null where there is nothing to judge.
function summary(report, t, hint) {
  var system = report.system, hardware = report.hardware, updates = report.updates
  var missing = msg(t, "shell.help.could_not_read", "This could not be read.")
  var rows = [{ title: msg(t, "shell.help.summary_system", "System"), good: system ? null : false, detail: !system ? missing
    : [system.tom ? "Tom " + system.tom : "",
        system.kernel ? msg(t, "shell.help.kernel_value", "kernel " + system.kernel, { kernel: system.kernel }) : "",
        system.hardware.model || ""]
      .filter(function(text) { return text }).join(", ") }]
  rows.push({ title: msg(t, "shell.help.summary_hardware", "Hardware"), good: !!hardware && hardware.hints.length === 0, detail: !hardware ? missing
    : hardware.hints.length ? hardware.hints.map(function(text) { return hint ? hint(text, t) : sentence(text) }).join("\n") : msg(t, "shell.help.no_problems", "No known problems.") })
  if (report.connection) {
    rows.push({ title: msg(t, "shell.help.summary_internet", "Internet"), good: report.connection === "full",
      detail: report.connection === "full" ? msg(t, "shell.help.connected", "Connected.")
        : report.connection === "portal" ? msg(t, "shell.help.portal", "This network wants you to sign in first.")
        : report.connection === "limited" ? msg(t, "shell.help.limited", "Connected to a network, but not to the internet.")
        : msg(t, "shell.help.not_connected", "Not connected.") })
  }
  rows.push({ title: msg(t, "shell.help.summary_updates", "Updates"), good: !updates || updates.problem ? false : updates.checked_at && updates.count === 0 ? true : null,
    detail: !updates ? missing : updates.problem ? updates.problem.message
      : !updates.checked_at ? msg(t, "shell.help.not_checked", "Not checked yet.")
      : updates.count === 0 ? msg(t, "shell.help.none_last_check", "None at the last check.")
      : updates.count === 1 ? msg(t, "shell.help.updates_available_one", "1 update available.")
      : msg(t, "shell.help.updates_available", updates.count + " updates available.", { count: updates.count }) })
  rows.push({ title: msg(t, "shell.help.summary_recent", "Recent package changes"), good: null, detail: lastChanges(report.log, t) })
  return rows
}

if (typeof module !== "undefined") {
  module.exports = { parse: parse, byId: byId, resolve: resolve, localize: localize, keys: keys, key: key, fill: fill, search: search, actions: actions, summary: summary }
}
