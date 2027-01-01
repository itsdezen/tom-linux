// What the on-screen display says: { glyph, name, level, text, off, over }.
// level is 0 to 1, or -1 when there is nothing to measure.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

// The kinds that a program can ask for by name.
var KINDS = ["volume", "microphone", "brightness", "keyboard-light", "media", "power", "keyboard-layout",
  "touchpad-on", "touchpad-off"]

function level(glyph, name, value, off, t) {
  var share = Number(value) || 0
  return {
    glyph: glyph, name: name, level: off ? 0 : Math.min(Math.max(share, 0), 1), off: !!off, over: !off && Math.round(share * 100) > 100,
    text: off ? msg(t, "shell.osd.muted", "Muted") : Math.round(Math.max(share, 0) * 100) + "%"
  }
}

function message(glyph, name, text, off) {
  return { glyph: glyph, name: name, level: -1, text: text || name, off: !!off, over: false }
}

// values: { volume, muted, inputVolume, inputMuted, brightness, keyboardLight,
//   title, playing, powerMode, layoutName }. Null for an unknown kind.
function describe(kind, values, t) {
  switch (kind) {
  case "volume":
    return level(values.muted || !(values.volume > 0) ? "volume-off" : values.volume < 0.5 ? "volume-low" : "volume",
      msg(t, "shell.action_center.volume", "Volume"), values.volume, values.muted, t)
  case "microphone":
    return level(values.inputMuted ? "microphone-off" : "microphone", msg(t, "shell.osd.microphone", "Microphone"), values.inputVolume, values.inputMuted, t)
  case "brightness": return level("sun", msg(t, "shell.action_center.brightness", "Brightness"), values.brightness, false, t)
  case "keyboard-light": return level("keyboard", msg(t, "shell.osd.keyboard_light", "Keyboard light"), values.keyboardLight, false, t)
  case "media": return message(values.playing ? "play" : "pause", msg(t, "shell.osd.media", "Playing"), values.title)
  case "power": return message("gauge", msg(t, "shell.action_center.power", "Power"), values.powerMode)
  case "keyboard-layout": return message("keyboard", msg(t, "shell.osd.keyboard_layout", "Keyboard layout"), values.layoutName)
  case "touchpad-on": return message("mouse", msg(t, "shell.osd.touchpad", "Touchpad"), msg(t, "shell.osd.touchpad_on", "Touchpad on"))
  case "touchpad-off": return message("mouse", msg(t, "shell.osd.touchpad", "Touchpad"), msg(t, "shell.osd.touchpad_off", "Touchpad off"), true)
  }
  return null
}

// The Action Center has the slider for these, so it is not shown twice.
function covered(kind, surface) {
  return surface === "action-center" && ["volume", "microphone", "brightness", "power"].indexOf(kind) >= 0
}

if (typeof module !== "undefined") {
  module.exports = { KINDS: KINDS, describe: describe, covered: covered }
}
