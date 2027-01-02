// Parsing of the plain files the shell follows: the generated theme.json and
// style.json, and the user's ~/.config/tom/shell.json.

function parseObject(text) {
  try {
    var value = JSON.parse(String(text || ""))
    return value && typeof value === "object" && !Array.isArray(value) ? value : null
  } catch (error) {
    return null
  }
}

// The first usable document. Generated state may not exist yet on a first
// start, so callers pass the shipped default as the last candidate.
function firstManifest(texts) {
  for (var i = 0; i < texts.length; i++) {
    var value = parseObject(texts[i])
    if (value && typeof value.id === "string" && value.id) return value
  }
  return null
}

function stringList(value) {
  if (!Array.isArray(value)) return []
  return value.filter(function(item, index) {
    return typeof item === "string" && item !== "" && value.indexOf(item) === index
  })
}

// Installed for other programs, not to be opened: tools for the look of Qt and
// GTK apps, which Tom sets up, and test programs that packages bring along.
// A list in shell.json takes the place of this one.
var HIDDEN_APPS = [
  "qt6ct", "qt5ct", "kvantummanager", "nwg-look", "qv4l2", "qvidcap",
  "kbd-layout-viewer5", "org.fcitx.fcitx5-migrator", "avahi-discover", "bssh", "bvnc", "lstopo"
]

// Read shell.json leniently: a wrong value falls back to its default and
// never breaks the desktop. "pinned" is null until the user has chosen pins.
function shellConfig(text) {
  var raw = parseObject(text)
  var blank = String(text || "").trim() === ""
  var source = raw || {}
  var dock = parseObject(JSON.stringify(source.dock || {})) || {}
  var launcher = parseObject(JSON.stringify(source.launcher || {})) || {}
  var idle = parseObject(JSON.stringify(source.idle || {})) || {}
  var clipboard = parseObject(JSON.stringify(source.clipboard || {})) || {}
  var night = parseObject(JSON.stringify(source.night_light || {})) || {}
  var appearance = parseObject(JSON.stringify(source.appearance || {})) || {}
  return {
    valid: blank || raw !== null,
    pinned: Array.isArray(dock.pinned) ? stringList(dock.pinned) : null,
    dockAutohide: typeof dock.autohide === "boolean" ? dock.autohide : null,
    dockIconSize: typeof dock.icon_size === "number" && dock.icon_size >= 16 && dock.icon_size <= 128 ? Math.round(dock.icon_size) : null,
    dockEnabled: typeof dock.enabled === "boolean" ? dock.enabled : null,
    dockPosition: ["bottom", "left", "right"].indexOf(dock.position) >= 0 ? dock.position : null,
    dockMagnification: typeof dock.magnification === "number" && dock.magnification >= 100 && dock.magnification <= 200 ? dock.magnification : null,
    hiddenApps: Array.isArray(launcher.hidden) ? stringList(launcher.hidden) : HIDDEN_APPS,
    // Minutes without input until the screen locks; 0 for never.
    lockAfter: typeof idle.lock_after === "number" && idle.lock_after >= 0 && idle.lock_after <= 240 ? idle.lock_after : 10,
    clipboardHistory: clipboard.history === true,
    nightLight: night.enabled === true,
    nightLightWarmth: typeof night.warmth === "number" && night.warmth >= 1000 && night.warmth <= 6500 ? Math.round(night.warmth) : 4000,
    menuBarBatteryPercent: appearance.menu_bar_battery_percent === true,
    terminal: typeof source.terminal === "string" && source.terminal ? source.terminal : "foot",
    clockFormat: typeof source.clock_format === "string" && source.clock_format ? source.clock_format : "ddd d MMM  HH:mm"
  }
}

// New shell.json text with other pins and every other key kept. Null when the
// current text cannot be parsed: a file with a typo must not be overwritten.
function withPins(text, pins) {
  var raw = String(text || "").trim() === "" ? {} : parseObject(text)
  if (!raw) return null
  if (!raw.dock || typeof raw.dock !== "object" || Array.isArray(raw.dock)) raw.dock = {}
  raw.dock.pinned = stringList(pins)
  return JSON.stringify(raw, null, 2) + "\n"
}

if (typeof module !== "undefined") {
  module.exports = { HIDDEN_APPS: HIDDEN_APPS, firstManifest: firstManifest, shellConfig: shellConfig, withPins: withPins }
}
