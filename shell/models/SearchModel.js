// Global search: installed apps, a calculator, and system actions. Callers
// pass AppModel.fold, because QML and Node import modules differently.

// 0 means no match. Every word of the query must match somewhere.
function score(app, query, fold) {
  var name = fold(app.name)
  var wanted = fold(query).trim()
  if (!wanted) return 1
  if (name === wanted) return 100
  if (name.indexOf(wanted) === 0) return 90
  var words = name.split(/[^a-z0-9]+/)
  if (words.some(function(word) { return word.indexOf(wanted) === 0 })) return 80
  var initials = words.map(function(word) { return word.charAt(0) }).join("")
  if (wanted.length > 1 && initials.indexOf(wanted) === 0) return 70
  if (name.indexOf(wanted) >= 0) return 60
  var rest = fold([app.genericName, app.keywords.join(" "), app.comment, app.id].join(" "))
  var all = wanted.split(/\s+/).every(function(word) {
    return name.indexOf(word) >= 0 || rest.indexOf(word) >= 0
  })
  return all ? 40 : 0
}

// Apps come in alphabetical order, which ties keep.
function rated(items, query, fold) {
  return items
    .map(function(item, index) { return { item: item, index: index, score: score(item, query, fold) } })
    .filter(function(row) { return row.score > 0 })
    .sort(function(a, b) { return b.score - a.score || a.index - b.index })
}

function rank(items, query, fold) {
  return rated(items, query, fold).map(function(row) { return row.item })
}

// Arithmetic with + - * / ^ % and parentheses, where 10% before nothing more to
// divide is a tenth, and "=" at the end changes nothing. Null when the text is not a
// calculation. A small parser, so typed text is never evaluated as code.
function calculate(input) {
  var source = String(input || "").replace(/\s+/g, "").replace(/\u00d7/g, "*").replace(/\u00f7/g, "/").replace(/(.)=$/, "$1")
  if (!/\d/.test(source) || !/[-+*\/^%(]/.test(source.slice(1)) || /[^-+*\/^%().\d]/.test(source)) return null
  if (source.length > 200) return null
  var at = 0

  function sum() {
    var left = product()
    while (source[at] === "+" || source[at] === "-") {
      left = source[at++] === "+" ? left + product() : left - product()
    }
    return left
  }
  function product() {
    var left = unary()
    while (source[at] === "*" || source[at] === "/" || source[at] === "%" && !percent()) {
      var operator = source[at++]
      var right = unary()
      left = operator === "*" ? left * right : operator === "/" ? left / right : left % right
    }
    return left
  }
  // Whether the % at this place belongs to the number before it.
  function percent() { return source[at] === "%" && !/[\d.(]/.test(source[at + 1] || "") }
  // -2^2 is -(2^2), and 2^-1 is allowed.
  function unary() {
    if (source[at] === "-") { at++; return -unary() }
    if (source[at] === "+") { at++; return unary() }
    return power()
  }
  function power() {
    var base = atom()
    if (percent()) { at++; base /= 100 }
    if (source[at] !== "^") return base
    at++
    return Math.pow(base, unary())
  }
  function atom() {
    if (source[at] === "(") {
      at++
      var inner = sum()
      if (source[at++] !== ")") return NaN
      return inner
    }
    var match = /^(\d+\.?\d*|\.\d+)/.exec(source.slice(at))
    if (!match) return NaN
    at += match[0].length
    return Number(match[0])
  }

  var value = sum()
  if (at !== source.length || !isFinite(value)) return null
  // Hide binary rounding such as 0.1 + 0.2.
  return String(Number(value.toPrecision(12)))
}

function msg(t, key, fallback) {
  return typeof t === "function" ? t(key, {}, fallback) : fallback
}

// Rows of { group, kind, id, title, subtitle, icon, glyph }, group by group, the
// one with the best match first. Without a query only apps are listed. `more`
// is { windows, shortcuts }: open windows as in services/Windows.qml, and the
// groups of the cheat sheet.
function results(query, apps, actions, fold, limit, t, more) {
  var wanted = String(query || "").trim()
  var groups = []
  function add(title, items, most, row) {
    var found = rated(items, wanted, fold).slice(0, most)
    if (found.length > 0) groups.push({ order: groups.length, score: found[0].score, rows: found.map(function(match) {
      return Object.assign({ group: title, subtitle: "", icon: "", glyph: "" }, row(match.item))
    }) })
  }
  function named(id, title, keywords, item) {
    return { id: id, name: title, genericName: "", comment: "", keywords: keywords || [], item: item }
  }

  var answer = calculate(wanted)
  if (answer !== null) {
    groups.push({ order: 0, score: 1000, rows: [{ group: msg(t, "shell.search.group_calculator", "Calculator"), kind: "answer", id: answer, title: answer, subtitle: wanted, icon: "", glyph: "calculator" }] })
  }
  add(msg(t, "shell.search.group_apps", "Apps"), apps, limit || 8, function(app) {
    return { kind: "app", id: app.id, title: app.name, subtitle: app.genericName, icon: app.icon }
  })
  if (wanted) {
    var windows = more && more.windows || [], shortcuts = more && more.shortcuts || []
    add(msg(t, "shell.search.group_windows", "Windows"), windows.map(function(window, index) {
      return named("window-" + index, window.title || window.name, [window.name], window)
    }), 5, function(row) {
      return { kind: "window", id: row.id, title: row.name, subtitle: row.item.name, icon: row.item.icon, appName: row.item.name, handle: row.item.handle }
    })
    var searchable = actions.map(function(action) { return named(action.id, action.title, action.keywords, action) })
    function action(row) { return { kind: "action", id: row.id, title: row.name, glyph: row.item.glyph } }
    function setting(row) { return row.id.indexOf("settings") === 0 }
    add(msg(t, "shell.search.group_settings", "Settings"), searchable.filter(setting), 5, action)
    add(msg(t, "shell.search.group_actions", "Actions"), searchable.filter(function(row) { return !setting(row) }), 5, action)
    // Below everything that can be done from here.
    var keys = []
    shortcuts.forEach(function(group) {
      group.rows.forEach(function(row) { if (row.shortcuts.length > 0) keys.push(named(row.id, row.title, [group.title].concat(row.shortcuts), row)) })
    })
    add(msg(t, "shell.search.group_shortcuts", "Keyboard shortcuts"), keys, 4, function(row) {
      return { kind: "shortcut", id: row.id, title: row.name, subtitle: row.item.shortcuts[0], glyph: "keyboard" }
    })
    groups.forEach(function(group) { if (group.rows[0].kind === "shortcut") group.score = 0 })
  }
  return groups.sort(function(a, b) { return b.score - a.score || a.order - b.order })
    .reduce(function(rows, group) { return rows.concat(group.rows) }, [])
}

if (typeof module !== "undefined") {
  module.exports = { rank: rank, calculate: calculate, results: results }
}
