// The keyboard cheat sheet as `tom keyboard cheatsheet --json` prints it.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

function parse(text) {
  try {
    var sheet = JSON.parse(text)
    return sheet && Array.isArray(sheet.groups) ? sheet : null
  } catch (error) {
    return null
  }
}

function errorText(text, t) {
  var lines = String(text || "").split("\n").filter(function(line) {
    return line !== "" && line.indexOf("tom: warning: ") !== 0
  })
  return lines.length > 0 ? lines.map(function(line) { return line.replace(/^tom: /, "") }).join("\n")
    : msg(t, "shell.shortcuts.error", "The shortcuts could not be read. Try: tom keyboard cheatsheet")
}

// A shortcut as people read it: the files say "Alt+VolumeUp", the screen says
// "Alt+Volume Up".
function keysText(shortcut, t) {
  return String(shortcut).split("+").map(function(part) {
    if (!/^[A-Z][a-z]+[A-Z]/.test(part)) return part
    var name = part.replace(/([a-z])([A-Z])/g, "$1 $2")
    return msg(t, "shell.key." + name.toLowerCase().replace(/ /g, "_"), name)
  }).join("+")
}

// A copy of the cheat sheet with key names readable, and group and action names translated. The ids
// stay, so the editor and Help still look actions up the same way.
function localize(groups, t) {
  if (!Array.isArray(groups) || typeof t !== "function") return groups
  return groups.map(function(group) {
    var next = {}
    for (var key in group) next[key] = group[key]
    next.title = msg(t, "shell.shortcuts.group." + group.id, group.title)
    next.rows = group.rows.map(function(row) {
      var copy = {}
      for (var k in row) copy[k] = row[k]
      copy.title = msg(t, "shell.shortcuts.action." + row.id.replace(".{n}", ""), row.title)
      copy.shortcuts = row.shortcuts.map(function(text) { return keysText(text, t) })
      return copy
    })
    return next
  })
}

// Groups in `count` columns, in order and about equally tall. A title takes
// about as much room as two rows.
function columns(groups, count) {
  function height(group) { return group.rows.length + 2 }
  var left = groups.reduce(function(sum, group) { return sum + height(group) }, 0)
  var result = [[]]
  var used = 0
  groups.forEach(function(group) {
    var target = (left + used) / (count - result.length + 1)
    if (used > 0 && result.length < count && used + height(group) / 2 > target) {
      result.push([])
      used = 0
    }
    result[result.length - 1].push(group)
    used += height(group)
    left -= height(group)
  })
  return result
}

if (typeof module !== "undefined") {
  module.exports = { parse: parse, errorText: errorText, localize: localize, keysText: keysText, columns: columns }
}
