// The Bluetooth picker without Quickshell. A device is
// { address, name, icon, connected, paired, busy, battery }, where `battery` is
// 0 to 1, or -1 if the device does not report it.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

// Devices without a name report their address, which helps nobody.
function named(device) {
  var name = String(device.name || "").trim()
  return name !== "" && !/^([0-9a-f]{2}[:-]){5}[0-9a-f]{2}$/i.test(name)
}

function byName(a, b) {
  return a.name.toLowerCase() < b.name.toLowerCase() ? -1 : 1
}

// { mine, nearby }: paired devices with connected ones first, and new ones.
function groups(devices) {
  return {
    mine: devices.filter(function(device) { return device.paired || device.connected })
      .sort(function(a, b) { return Number(b.connected) - Number(a.connected) || byName(a, b) }),
    nearby: devices.filter(function(device) { return !device.paired && !device.connected && named(device) }).sort(byName)
  }
}

// `icon` is a name from the freedesktop icon naming specification.
function isAudio(device) {
  return String(device.icon || "").indexOf("audio-") === 0
}

function glyph(device) {
  var icon = String(device.icon || "")
  if (isAudio(device)) return "headphones"
  if (icon === "input-keyboard") return "keyboard"
  if (icon === "input-mouse" || icon === "input-tablet") return "mouse"
  if (icon === "input-gaming") return "gamepad"
  if (icon === "phone") return "phone"
  if (icon === "computer") return "display"
  return "bluetooth"
}

function detail(device, t) {
  if (device.busy) return device.connected
    ? msg(t, "shell.bluetooth.disconnecting", "Disconnecting\u2026")
    : msg(t, "shell.bluetooth.connecting", "Connecting\u2026")
  if (!device.connected) return device.paired ? msg(t, "shell.bluetooth.not_connected", "Not connected") : ""
  return device.battery >= 0
    ? msg(t, "shell.bluetooth.connected_battery", "Connected, " + Math.round(device.battery * 100) + "%", { percent: Math.round(device.battery * 100) })
    : msg(t, "shell.bluetooth.connected", "Connected")
}

// --- pairing -----------------------------------------------------------------

// bluetoothctl answers BlueZ's questions while a device pairs. It is only a
// carrier: read() turns what it prints into requests, reply() turns an answer
// into a line for it, and nothing it prints is shown.
var REQUESTS = [
  // It listens, and can now be made the agent that BlueZ asks.
  { kind: "ready", pattern: /(?:^|[#>] )Agent registered$/, whole: true },
  { kind: "confirm", pattern: /^\[agent\] Confirm passkey (\d+) \(yes\/no\): ?$/ },
  { kind: "accept", pattern: /^\[agent\] (?:Accept pairing|Authorize service \S+) \(yes\/no\): ?$/ },
  { kind: "pin", pattern: /^\[agent\] Enter PIN code: ?$/ },
  { kind: "passkey", pattern: /^\[agent\] Enter passkey \(number in 0-999999\): ?$/ },
  { kind: "show", pattern: /^\[agent\] (?:PIN code|Passkey): (\S+)$/, whole: true },
  { kind: "cancel", pattern: /^Request canceled$/, whole: true }
]

// Add a piece of output to what was left of the last one. Returns the new rest
// and the requests found: [{ kind, code }]. A question ends without a line
// break, so the last line is read too.
function read(rest, chunk) {
  var text = rest + chunk
  // An escape sequence can be cut in two.
  var cut = /\x1b(\[[0-9;?]*)?$/.exec(text)
  var tail = cut ? cut[0] : ""
  var lines = text.slice(0, text.length - tail.length).replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "").split(/[\r\n]/)
  var requests = []
  lines.forEach(function(line, index) {
    var last = index === lines.length - 1
    for (var i = 0; i < REQUESTS.length; i++) {
      var found = (!last || !REQUESTS[i].whole) && REQUESTS[i].pattern.exec(line.replace(/^\[[^\]]*\]> /, ""))
      if (!found) continue
      requests.push({ kind: REQUESTS[i].kind, code: found[1] || "" })
      if (last) lines[index] = ""
      return
    }
  })
  return { rest: (lines[lines.length - 1] + tail).slice(-400), requests: requests }
}

function needsText(request) {
  return !!request && (request.kind === "pin" || request.kind === "passkey")
}

// Why the text cannot be an answer, or "".
function answerProblem(request, text, t) {
  if (request.kind === "passkey") return /^\d{1,6}$/.test(text) ? "" : msg(t, "shell.bluetooth.answer_passkey", "The code is a number of up to 6 digits.")
  if (request.kind === "pin") return /^[\x21-\x7e]{1,16}$/.test(text) ? "" : msg(t, "shell.bluetooth.answer_pin", "The PIN has 1 to 16 letters or digits, without spaces.")
  return ""
}

// The line that answers a request, or null if there is nothing to answer.
function reply(request, accepted, text) {
  if (!request || request.kind === "show" || request.kind === "cancel" || request.kind === "ready") return null
  if (needsText(request)) return accepted && answerProblem(request, text) === "" ? text : ""
  return accepted ? "yes" : "no"
}

function question(request, name, t) {
  var device = name ? "\u201c" + name + "\u201d" : msg(t, "shell.bluetooth.device_unnamed", "the device")
  if (request.kind === "confirm") return msg(t, "shell.bluetooth.question_confirm", "Does " + device + " show this code?", { device: device })
  if (request.kind === "accept") return msg(t, "shell.bluetooth.question_accept", "Allow " + device + " to pair with this computer?", { device: device })
  if (request.kind === "pin") return msg(t, "shell.bluetooth.question_pin", "Enter the PIN of " + device + ". It is often in the manual; 0000 and 1234 are common.", { device: device })
  if (request.kind === "passkey") return msg(t, "shell.bluetooth.question_passkey", "Enter the code that " + device + " shows.", { device: device })
  if (request.kind === "show") return msg(t, "shell.bluetooth.question_show", "Type this code on " + device + ", then press Enter there.", { device: device })
  return ""
}

function failure(kind, name, t) {
  if (kind === "pair") return msg(t, "shell.bluetooth.failure_pair", "\u201c" + name + "\u201d did not pair. Make sure it is still in pairing mode, then try again.", { name: name })
  return msg(t, "shell.bluetooth.failure_connect", "\u201c" + name + "\u201d did not connect. Make sure it is switched on, nearby and not in use by another computer or phone.", { name: name })
}

if (typeof module !== "undefined") {
  module.exports = {
    groups: groups, isAudio: isAudio, glyph: glyph, detail: detail, read: read, needsText: needsText,
    answerProblem: answerProblem, reply: reply, question: question, failure: failure
  }
}
