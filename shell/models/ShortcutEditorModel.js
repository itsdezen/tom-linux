// The shortcut editor without Quickshell: which keys were pressed, what is
// shown, and what a change means. Data comes from `tom keyboard list --json`.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

function parse(text) {
  try {
    var value = JSON.parse(String(text || ""))
    return value && Array.isArray(value.actions) && Array.isArray(value.groups) ? value : null
  } catch (error) {
    return null
  }
}

function byId(data, id) {
  var found = data ? data.actions.filter(function(action) { return action.id === id }) : []
  return found.length ? found[0] : null
}

// The reading with the titles of its groups and actions, and why some cannot be
// changed, in the chosen language. `words` keeps the English for the search.
function localize(data, t) {
  if (!data || typeof t !== "function") return data
  var names = {}
  function title(action) {
    var number = /^(.*)\.(\d)$/.exec(action.id)
    var named = msg(t, "shell.shortcuts.action." + (number ? number[1] : action.id), action.title)
    return number ? named.replace("1\u20139", number[2]) : named
  }
  data.actions.forEach(function(action) { names[action.title] = title(action) })
  var fixed = {
    "Belongs to the apps": msg(t, "shell.settings.shortcut_fixed_apps", "Belongs to the apps"),
    "Change it in the file": msg(t, "shell.settings.shortcut_fixed_file", "Change it in the file")
  }
  return Object.assign({}, data, {
    groups: data.groups.map(function(group) {
      return Object.assign({}, group, { title: msg(t, "shell.shortcuts.group." + group.id, group.title), words: group.title })
    }),
    actions: data.actions.map(function(action) {
      return Object.assign({}, action, { title: names[action.title], words: action.title, fixed: fixed[action.fixed] || action.fixed,
        lost: action.lost.map(function(item) { return { text: item.text, to: names[item.to] || item.to } }) })
    })
  })
}

// --- pressed keys ------------------------------------------------------------

// The numbers are Qt's: this file also runs without Qt.
var MODIFIERS = [["Super", 0x10000000], ["Ctrl", 0x04000000], ["Alt", 0x08000000], ["Shift", 0x02000000]]
var KEYPAD = 0x20000000
// Keys that only change others, and the locks.
var HELD = [0x01000020, 0x01000021, 0x01000022, 0x01000023, 0x01001103, 0x01000024, 0x01000025, 0x01000026,
  0x01000053, 0x01000054, 0x01000056, 0x01000057, 0]
var NAMED = {
  0x01000000: "Escape", 0x01000001: "Tab", 0x01000002: "Tab", 0x01000003: "Backspace", 0x01000004: "Enter", 0x01000005: "Enter",
  0x01000006: "Insert", 0x01000007: "Delete", 0x01000009: "Print", 0x01000010: "Home", 0x01000011: "End",
  0x01000012: "Left", 0x01000013: "Up", 0x01000014: "Right", 0x01000015: "Down", 0x01000016: "PageUp", 0x01000017: "PageDown",
  0x01000070: "VolumeDown", 0x01000071: "VolumeMute", 0x01000072: "VolumeUp", 0x01000080: "MediaPlay", 0x01000082: "MediaPrevious",
  0x01000083: "MediaNext", 0x01000085: "MediaPause", 0x010000b2: "BrightnessUp", 0x010000b3: "BrightnessDown",
  0x010000b4: "KeyboardLight", 0x010000b5: "KeyboardLightUp", 0x010000b6: "KeyboardLightDown",
  0x01000110: "TouchpadToggle", 0x01000111: "TouchpadOn", 0x01000112: "TouchpadOff",
  0x01000113: "MicrophoneMute", 0x010000b7: "PowerButton", 0x20: "Space"
}
// With Shift, Qt reports the other sign on the key. This is the usual (US)
// place of the signs; digits and ` go by position, see POSITIONS.
var SHIFTED = { "<": ",", ">": ".", "?": "/", ":": ";", "\"": "'", "{": "[", "}": "]", "|": "\\", "_": "-", "+": "=", "~": "`",
  "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0" }
var POSITIONS = { 10: "1", 11: "2", 12: "3", 13: "4", 14: "5", 15: "6", 16: "7", 17: "8", 18: "9", 19: "0", 49: "`" }

function heldKeys(modifiers) {
  return MODIFIERS.filter(function(item) { return modifiers & item[1] }).map(function(item) { return item[0] })
}

function keyName(key, modifiers, scanCode) {
  if (NAMED[key]) return NAMED[key]
  if (key >= 0x01000030 && key <= 0x0100003b) return "F" + (key - 0x0100002f)
  if (modifiers & KEYPAD) return ""
  if (POSITIONS[scanCode]) return POSITIONS[scanCode]
  if (key <= 0x20 || key >= 0x7f) return ""
  var sign = String.fromCharCode(key)
  if (modifiers & MODIFIERS[3][1] && SHIFTED[sign]) return SHIFTED[sign]
  if (sign === "+") return "Plus"
  return /[A-Z0-9`,.\/;'\[\]\\=-]/.test(sign) ? sign : ""
}

var ALONE = /^(F\d+|Print|Volume.*|Brightness.*|Media.*|MicrophoneMute|PowerButton)$/

// What a key press means while recording:
//   { held }          only modifiers so far, for showing them
//   { cancel: true }  Escape alone
//   { shortcut }      a complete shortcut in Tom's spelling
//   { problem }       not usable, with the reason
function pressed(key, modifiers, scanCode, t) {
  var held = heldKeys(modifiers)
  if (HELD.indexOf(key) >= 0) {
    // The modifier itself may not be reported as held yet.
    var own = { 0x01000020: "Shift", 0x01000021: "Ctrl", 0x01000022: "Super", 0x01000023: "Alt", 0x01000053: "Super", 0x01000054: "Super" }[key]
    return { held: MODIFIERS.map(function(item) { return item[0] })
      .filter(function(name) { return name === own || held.indexOf(name) >= 0 }) }
  }
  var name = keyName(key, modifiers, scanCode)
  if (name === "Escape" && held.length === 0) return { cancel: true }
  if (!name) return { problem: msg(t, "shell.settings.shortcut_bad_key", "This key cannot be used in a shortcut.") }
  if (!ALONE.test(name) && held.filter(function(item) { return item !== "Shift" }).length === 0) {
    var keys = held.concat([name]).join("+")
    return { problem: msg(t, "shell.settings.shortcut_needs_modifier", keys + " needs Super, Ctrl or Alt, or it could not be typed any more.", { keys: keys }) }
  }
  return { shortcut: held.concat([name]).join("+") }
}

// --- list ----------------------------------------------------------------------

function note(action, t) {
  var lost = action.lost.map(function(item) {
    return msg(t, "shell.settings.shortcut_lost", item.text + " is used by \"" + item.to + "\".", { keys: item.text, owner: item.to })
  })
  if (action.fixed) return action.fixed + "."
  if (action.place) {
    var keys = action.default.join(", ") || msg(t, "shell.settings.shortcut_none", "none")
    lost.unshift(msg(t, "shell.settings.shortcut_changed", "Changed. Default: " + keys + ".", { keys: keys }))
  }
  return lost.join(" ")
}

// Every word must be in the title, the group, the id or one of the keys, so
// both "find" and "super d" work. A single letter is that key, not Down.
function matches(action, group, query) {
  var words = String(query || "").toLowerCase().split(/[\s+]+/).filter(function(word) { return word !== "" })
  var keys = action.shortcuts.map(function(text) { return text.toLowerCase().split("+") })
  var text = [action.title, group.title, action.id, action.words || "", group.words || ""].join(" ").toLowerCase()
  if (words.every(function(word) { return text.indexOf(word) >= 0 })) return true
  return words.length > 0 && keys.some(function(parts) {
    return words.every(function(word) { return parts.some(function(part) {
      return word.length > 1 ? part.indexOf(word) === 0 : part === word
    }) })
  })
}

// The groups that have something to show: [{ title, ids }]. Rows look their
// action up by id, so a new reading does not rebuild the button in use.
function sections(data, query, changedOnly) {
  if (!data) return []
  return data.groups.map(function(group) {
    return { title: group.title, ids: data.actions.filter(function(action) {
      return action.group === group.id && (!changedOnly || action.place || action.lost.length > 0) && matches(action, group, query)
    }).map(function(action) { return action.id }) }
  }).filter(function(section) { return section.ids.length > 0 })
}

function changedCount(data) {
  return data ? data.actions.filter(function(action) { return action.place }).length : 0
}

// --- changes ---------------------------------------------------------------------

// The other action that has a shortcut now, or null.
function owner(data, id, shortcut) {
  var found = data.actions.filter(function(action) { return action.id !== id && action.shortcuts.indexOf(shortcut) >= 0 })
  return found.length ? found[0] : null
}

// The shortcuts of an action after `shortcut` replaces `old`, or is added if
// `old` is "".
function replaced(action, old, shortcut) {
  var next = action.shortcuts.map(function(text) { return text === old ? shortcut : text })
  if (!old) next.push(shortcut)
  return next.filter(function(text, index) { return next.indexOf(text) === index })
}

function same(a, b) {
  return a.length === b.length && a.every(function(text) { return b.indexOf(text) >= 0 })
}

// The arguments of `tom` that give an action these shortcuts. The defaults are
// restored rather than written down, unless another action has one of them.
function command(data, id, shortcuts) {
  var action = byId(data, id)
  var guard = ["--if-revision", data.revision]
  if (same(shortcuts, action.default) && shortcuts.every(function(text) { return !owner(data, id, text) })) {
    return ["keyboard", "reset"].concat(guard, [id])
  }
  return ["keyboard", "bind", "--replace"].concat(guard, [id], shortcuts.length ? shortcuts : ["none"])
}

// The rows a reset of the page adds to its question.
function resetRows(data, t, words) {
  if (!data) return []
  var none = msg(t, "shell.settings.shortcut_none", "none")
  function text(shortcuts) { return (words ? shortcuts.map(words) : shortcuts).join(", ") || none }
  return data.actions.filter(function(action) { return action.place }).map(function(action) {
    return { title: action.title, from: text(action.shortcuts), to: text(action.default) }
  })
}

function errorText(output, t) {
  // Error lines from the CLI are already plain text; only the empty fallback
  // needs translation.
  var lines = String(output || "").split("\n").filter(function(line) {
    return line.trim() !== "" && line.indexOf("tom: warning: ") !== 0
  })
  return lines.length ? lines.map(function(line) { return line.replace(/^tom: /, "") }).join("\n")
    : msg(t, "shell.settings.shortcut_change_failed", "The shortcut could not be changed.")
}

if (typeof module !== "undefined") {
  module.exports = {
    parse: parse, localize: localize, byId: byId, pressed: pressed, note: note, sections: sections, changedCount: changedCount,
    owner: owner, replaced: replaced, command: command, resetRows: resetRows, errorText: errorText
  }
}
