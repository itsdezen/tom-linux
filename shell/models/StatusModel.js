// Labels and glyph names for status items. Fractions are 0 to 1.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

function percent(fraction) {
  return Math.round(Math.min(Math.max(Number(fraction) || 0, 0), 1) * 100)
}

function volumeGlyph(volume, muted) {
  return muted || percent(volume) === 0 ? "volume-off" : percent(volume) < 50 ? "volume-low" : "volume"
}

function networkGlyph(kind, strength) {
  if (kind === "wired") return "wired"
  if (kind !== "wifi") return "offline"
  return percent(strength) < 40 ? "wifi-weak" : "wifi"
}

function networkLabel(kind, name, t) {
  if (kind === "wired") return msg(t, "shell.status.wired", "Wired")
  if (kind === "wifi") return name || msg(t, "shell.status.wifi", "Wi-Fi")
  return msg(t, "shell.status.not_connected", "Not connected")
}

function duration(seconds, t) {
  var minutes = Math.round((Number(seconds) || 0) / 60)
  if (minutes <= 0) return ""
  var hours = Math.floor(minutes / 60)
  var rest = minutes % 60
  return hours ? msg(t, "shell.time.hours_minutes", hours + " h " + rest + " min", { hours: hours, minutes: rest })
    : msg(t, "shell.time.minutes", minutes + " min", { minutes: minutes })
}

// secondsLeft is time to full while charging, else time to empty.
function batteryGlyph(fraction, charging) {
  if (charging) return "battery-charging"
  var share = percent(fraction)
  if (share <= 10) return "battery-0"
  if (share < 38) return "battery-25"
  if (share < 63) return "battery-50"
  if (share < 88) return "battery-75"
  return "battery-100"
}

function batteryLabel(fraction, charging, secondsLeft, t) {
  var left = duration(secondsLeft, t)
  var text = percent(fraction) + "%"
  if (charging) return text + (left ? msg(t, "shell.status.full_in", ", full in " + left, { time: left }) : msg(t, "shell.status.charging", ", charging"))
  return text + (left ? msg(t, "shell.status.left", ", " + left + " left", { time: left }) : "")
}

// Workspaces in the bar. Letter mode has exactly three: work, entertain and
// random on workspace ids 1-3, shown W/E/R. Number mode is workspaces 1-9 in a
// sliding window of at most five. list: { id, name, active, focused, urgent, windows }.
var WORKSPACE_LETTERS = [
  { id: 1, name: "work", label: "W" },
  { id: 2, name: "entertain", label: "E" },
  { id: 3, name: "random", label: "R" }
]
var WORKSPACE_MAX = 5
var WORKSPACE_NUMBERS = 9

function workspaceTotal(mode) {
  return mode === "letters" ? WORKSPACE_LETTERS.length : WORKSPACE_NUMBERS
}

function workspaceLimit(mode, show) {
  if (mode === "letters") return WORKSPACE_LETTERS.length
  var value = Number(show)
  if (!isFinite(value) || value <= 0) value = WORKSPACE_MAX
  return Math.min(Math.max(Math.floor(value), 1), WORKSPACE_MAX)
}

// The first visible id for a window of `limit` workspaces. A target inside the
// current window keeps it still; a target outside slides just enough to bring
// it to the near edge. `start` is the previous first id (0 or missing starts at 1).
function workspaceWindow(active, start, total, limit) {
  total = Math.max(1, Math.floor(Number(total) || 1))
  limit = Math.min(Math.max(Math.floor(Number(limit) || 1), 1), total)
  var maxStart = total - limit + 1
  var first = Math.floor(Number(start) || 0)
  if (first < 1 || first > maxStart) first = 1
  var id = Math.round(Number(active) || 0)
  if (id < 1) return first
  if (id < first) first = id
  else if (id > first + limit - 1) first = id - limit + 1
  return Math.min(Math.max(first, 1), maxStart)
}

function workspaceEntry(id, name, label, item) {
  item = item || {}
  return { id: id, name: name, label: label, active: !!item.active, focused: !!item.focused,
    urgent: !!item.urgent, used: (Number(item.windows) || 0) > 0 }
}

function workspaces(list, show, mode, start) {
  var source = Array.isArray(list) ? list : []
  var byId = {}
  source.forEach(function(item) {
    if (item && Number(item.id) > 0) byId[Number(item.id)] = item
  })

  if (mode === "letters") {
    return WORKSPACE_LETTERS.map(function(def) {
      return workspaceEntry(def.id, def.name, def.label, byId[def.id])
    })
  }

  var limit = workspaceLimit(mode, show)
  var active = 0
  source.forEach(function(item) {
    var id = item ? Number(item.id) : 0
    if (id > 0 && id <= WORKSPACE_NUMBERS && item.focused) active = id
  })
  if (!active) source.forEach(function(item) {
    var id = item ? Number(item.id) : 0
    if (id > 0 && id <= WORKSPACE_NUMBERS && item.active) active = id
  })
  var first = workspaceWindow(active, start, WORKSPACE_NUMBERS, limit)
  var result = []
  for (var id = first; id < first + limit; id++) {
    var item = byId[id]
    result.push(workspaceEntry(id, item && item.name ? item.name : String(id), String(id), item))
  }
  return result
}

if (typeof module !== "undefined") {
  module.exports = {
    percent: percent,
    workspaces: workspaces,
    workspaceWindow: workspaceWindow,
    workspaceTotal: workspaceTotal,
    workspaceLimit: workspaceLimit,
    volumeGlyph: volumeGlyph,
    networkGlyph: networkGlyph,
    networkLabel: networkLabel,
    batteryGlyph: batteryGlyph,
    batteryLabel: batteryLabel
  }
}
