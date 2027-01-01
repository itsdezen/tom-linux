// Windows as the switcher, the overview and menus need them. A window is
// { handle, app, name, icon, title, active } from services/Windows.qml, with
// { address, workspace, minimized, floating, maximized, fullscreen, x, y,
// width, height } from the compositor where it is known.

// --- what to ask the compositor ----------------------------------------------

function quoted(text) {
  return "\"" + String(text).replace(/\\/g, "\\\\").replace(/"/g, "\\\"").replace(/[\r\n]/g, " ") + "\""
}

// The request for an action on a window, or "" for an unknown one. `value` is
// the number of a workspace or the name of a display.
function request(action, address, value) {
  if (!/^[0-9a-f]+$/i.test(String(address || ""))) return ""
  var window = "window = \"address:0x" + address + "\""
  switch (action) {
  case "close": return "hl.dsp.window.close({ " + window + " })"
  case "minimize": return "hl.dsp.window.move({ workspace = \"special:minimized\", follow = false, " + window + " })"
  // Bringing a minimized window forward brings it back.
  case "focus": return "hl.dsp.focus({ " + window + " })"
  case "maximize": return "hl.dsp.window.fullscreen({ mode = \"maximized\", " + window + " })"
  case "fullscreen": return "hl.dsp.window.fullscreen({ mode = \"fullscreen\", " + window + " })"
  case "resize": return "hl.dsp.window.resize({ x = " + Math.round(value.width) + ", y = " + Math.round(value.height) + ", " + window + " })"
  case "place": return "hl.dsp.window.move({ x = " + Math.round(value.x) + ", y = " + Math.round(value.y) + ", " + window + " })"
  case "tile": return "hl.dsp.window.move({ direction = \"" + (value === "right" ? "right" : "left") + "\", " + window + " })"
  case "float": return "hl.dsp.window.float({ action = \"toggle\", " + window + " })"
  case "pin": return "hl.dsp.window.pin({ " + window + " })"
  case "workspace": return Number(value) > 0 ? "hl.dsp.window.move({ workspace = \"" + Math.round(Number(value)) + "\", follow = false, " + window + " })" : ""
  case "display": return value ? "hl.dsp.window.move({ monitor = " + quoted(value) + ", " + window + " })" : ""
  }
  return ""
}

// Half of a display for a floating window. display: { x, y, width, height };
// reserved: what the bar and dock keep, as [left, top, right, bottom]; `gap`
// around it.
function half(display, reserved, gap, right) {
  var x = display.x + reserved[0], width = display.width - reserved[0] - reserved[2]
  var each = (width - gap * 3) / 2
  return {
    x: x + gap + (right ? each + gap : 0), y: display.y + reserved[1] + gap,
    width: each, height: display.height - reserved[1] - reserved[3] - gap * 2
  }
}

// The height for a window in the middle of a display: what it wants, or what is
// left between the bars.
function fitHeight(wanted, display, reserved) {
  var room = display - reserved[1] - reserved[3] - 8
  return display > 0 ? Math.min(wanted, Math.max(room, 1)) : wanted
}

// The workspaces to offer: up to the last one in use, and one more.
function places(ids) {
  var last = Math.max.apply(null, [0].concat(ids.filter(function(id) { return id > 0 })))
  var result = []
  for (var id = 1; id <= last + 1; id++) if (id > last || last <= 10 || ids.indexOf(id) >= 0) result.push(id)
  return result
}

// --- order of use ------------------------------------------------------------

// The handles by last use, after `handle` got the focus.
function used(order, handle) {
  return handle ? [handle].concat(order.filter(function(item) { return item !== handle })) : order
}

// Windows by last use; those never used after them, and minimized ones last.
function recent(windows, order) {
  function rank(window) {
    var at = order.indexOf(window.handle)
    return (window.minimized ? 1e6 : 0) + (at < 0 ? 1e5 : at)
  }
  return windows.map(function(window, index) { return { window: window, index: index, rank: rank(window) } })
    .sort(function(a, b) { return a.rank - b.rank || a.index - b.index })
    .map(function(row) { return row.window })
}

// What the switcher lists: every window, or one entry for each app with its
// windows in it. Windows are in order of use.
function entries(windows, group) {
  if (group !== "apps") {
    return windows.map(function(window) { return { name: window.title || window.name, icon: window.icon, app: window.name, minimized: !!window.minimized, windows: [window] } })
  }
  var result = [], byApp = {}
  windows.forEach(function(window) {
    var key = "app:" + (window.app || window.name)
    if (!byApp[key]) {
      byApp[key] = { name: window.name, icon: window.icon, app: window.name, minimized: true, windows: [] }
      result.push(byApp[key])
    }
    byApp[key].windows.push(window)
    if (!window.minimized) byApp[key].minimized = false
  })
  return result
}

// Around the ends, so that holding the keys goes on.
function cycle(index, count, step) {
  return count > 0 ? ((index + step) % count + count) % count : 0
}

// --- overview ----------------------------------------------------------------

// Places for pictures of windows in an area, without overlap, as large as
// possible but no larger than the windows, and near where the windows are:
// rows from top to bottom, each from left to right.
function arrange(windows, width, height, gap) {
  var count = windows.length
  if (count === 0 || width <= 0 || height <= 0) return []
  var items = windows.map(function(window, index) {
    var w = window.width > 0 ? window.width : 800, h = window.height > 0 ? window.height : 600
    return { index: index, w: w, h: h, x: (window.x || 0) + w / 2, y: (window.y || 0) + h / 2 }
  })
  var byHeight = items.slice().sort(function(a, b) { return a.y - b.y || a.x - b.x || a.index - b.index })
  var best = null
  for (var rows = 1; rows <= count; rows++) {
    var lines = [], at = 0
    for (var r = 0; r < rows; r++) {
      var size = Math.ceil((count - at) / (rows - r))
      lines.push(byHeight.slice(at, at + size).sort(function(a, b) { return a.x - b.x || a.index - b.index }))
      at += size
    }
    // Every row gets the same height, so a small window is not lost.
    var rowHeight = (height - gap * (rows - 1)) / rows
    lines.forEach(function(line) {
      var wide = line.reduce(function(sum, item) { return sum + item.w / item.h }, 0)
      rowHeight = Math.min(rowHeight, (width - gap * (line.length - 1)) / wide)
    })
    if (rowHeight > 0 && (!best || rowHeight > best.height)) best = { height: rowHeight, lines: lines }
  }
  if (!best) return []
  var result = []
  var total = best.lines.length * best.height + (best.lines.length - 1) * gap
  best.lines.forEach(function(line, row) {
    var sizes = line.map(function(item) {
      var scale = Math.min(best.height / item.h, 1)
      return { w: item.w * scale, h: item.h * scale }
    })
    var x = (width - sizes.reduce(function(sum, size) { return sum + size.w }, 0) - gap * (line.length - 1)) / 2
    line.forEach(function(item, column) {
      var size = sizes[column]
      result[item.index] = { x: x, y: (height - total) / 2 + row * (best.height + gap) + (best.height - size.h) / 2, width: size.w, height: size.h }
      x += size.w + gap
    })
  })
  return result
}

if (typeof module !== "undefined") {
  module.exports = { request: request, half: half, fitHeight: fitHeight, places: places, used: used, recent: recent, entries: entries, cycle: cycle, arrange: arrange }
}
