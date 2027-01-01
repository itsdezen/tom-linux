// Small pieces of the Action Center: what helper programs print, and choices
// between devices and players.

// --- screen ------------------------------------------------------------------

// The first line of `brightnessctl -m`: name,class,value,percent,maximum.
// Null without a backlight, as on most desktop computers.
function backlight(text) { return light(text, "backlight") }

// The same for another class, such as "leds" for a keyboard's light.
function light(text, kind) {
  var parts = String(text || "").split("\n")[0].split(",")
  var value = Number(parts[2]), maximum = Number(parts[4])
  if (parts.length !== 5 || parts[1] !== kind || !(maximum > 0) || !(value >= 0)) return null
  return { name: parts[0], level: Math.min(value / maximum, 1) }
}

// Never fully dark, because then there is no way back that can be seen.
function backlightPercent(level) {
  return Math.max(Math.round(Math.min(Math.max(level, 0), 1) * 100), 1)
}

// --- radios ------------------------------------------------------------------

// `rfkill --json` as [{ id, type, blocked, switched }]; `switched` means off by
// a hardware switch.
function radios(text) {
  var data
  try { data = JSON.parse(text) } catch (error) { return [] }
  var key = data && Object.keys(data)[0]
  var rows = key && Array.isArray(data[key]) ? data[key] : []
  return rows.map(function(row) {
    return { id: String(row.id), type: row.type, blocked: row.soft === "blocked", switched: row.hard === "blocked" }
  })
}

// Airplane mode is on while every radio is off.
function airplane(list) {
  return list.length > 0 && list.every(function(radio) { return radio.blocked || radio.switched })
}

// Leaving airplane mode turns on what it turned off, or everything if that is
// not known, for example because the shell was started in airplane mode.
function radiosToRestore(list, before) {
  var ids = list.map(function(radio) { return radio.id })
  var known = before.filter(function(id) { return ids.indexOf(id) >= 0 })
  return known.length ? known : ids
}

function radiosOn(list) {
  return list.filter(function(radio) { return !radio.blocked }).map(function(radio) { return radio.id })
}

// --- sound -------------------------------------------------------------------

// Devices of one direction by label. `nodes` are { id, name, label, sink,
// stream, audio }; monitors and app streams are not devices.
function soundDevices(nodes, sink, activeId) {
  return nodes.filter(function(node) { return node.audio && !node.stream && node.sink === sink })
    .map(function(node) { return { id: node.id, label: node.label || node.name, active: node.id === activeId } })
    .sort(function(a, b) { return a.label.toLowerCase() < b.label.toLowerCase() ? -1 : 1 })
}

// The device after the one in use, or null if there is no other.
function nextDevice(devices) {
  var at = devices.findIndex(function(device) { return device.active })
  var next = devices[(at + 1) % devices.length]
  return next && !next.active ? next : null
}

// --- media -------------------------------------------------------------------

// The player to control: one that plays, else the one shown before, else the
// first that has something to show. Rows are { id, playing, title }.
function player(rows, previous) {
  var playing = rows.filter(function(row) { return row.playing })
  var same = rows.filter(function(row) { return row.id === previous })
  if (playing.length) return playing.some(function(row) { return row.id === previous }) ? previous : playing[0].id
  if (same.length && same[0].title) return previous
  var other = rows.filter(function(row) { return row.title })[0]
  return other ? other.id : null
}

// --- updates -----------------------------------------------------------------

// ~/.local/state/tom/updates.json, { "count": 3 }, for whatever checks for
// updates to write. 0 if there is none.
function updateCount(text) {
  try {
    var count = JSON.parse(text).count
    return Number.isInteger(count) && count > 0 ? count : 0
  } catch (error) {
    return 0
  }
}

if (typeof module !== "undefined") {
  module.exports = {
    backlight: backlight, light: light, backlightPercent: backlightPercent, radios: radios, airplane: airplane,
    radiosToRestore: radiosToRestore, radiosOn: radiosOn, soundDevices: soundDevices, nextDevice: nextDevice, player: player, updateCount: updateCount
  }
}
