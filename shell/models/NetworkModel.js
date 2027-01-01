// The Wi-Fi picker without Quickshell. A network is
// { name, strength, security, known, connected, changing }, where `strength` is
// 0 to 1 and `security` is "open", "password" or "enterprise".

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

function bars(strength) {
  var value = Number(strength) || 0
  return value >= 0.75 ? 4 : value >= 0.5 ? 3 : value >= 0.25 ? 2 : 1
}

function better(a, b) {
  return Number(b.connected) - Number(a.connected) || Number(b.known) - Number(a.known)
    || bars(b.strength) - bars(a.strength) || (a.name.toLowerCase() < b.name.toLowerCase() ? -1 : 1)
}

// Networks to list: the connected one, known ones, then the others, each by
// strength. Strength counts in steps, so that the list does not jump about.
// Hidden networks have no name and are left out, and each name appears once.
function list(networks) {
  var byName = {}
  networks.forEach(function(network) {
    if (!network.name) return
    var other = Object.prototype.hasOwnProperty.call(byName, network.name) ? byName[network.name] : null
    if (!other || better(network, other) < 0) byName[network.name] = network
  })
  return Object.keys(byName).map(function(name) { return byName[name] }).sort(better)
}

function find(networks, name) {
  for (var i = 0; i < networks.length; i++) if (networks[i].name === name) return networks[i]
  return null
}

function detail(network, t) {
  if (network.connected) return msg(t, "shell.network.connected", "Connected")
  if (network.changing) return msg(t, "shell.network.connecting", "Connecting\u2026")
  var security = { open: "Open", password: "Secured", enterprise: "Work or school" }[network.security] || ""
  if (!network.known) {
    if (network.security === "open") return msg(t, "shell.network.open", "Open")
    if (network.security === "password") return msg(t, "shell.network.secured", "Secured")
    if (network.security === "enterprise") return msg(t, "shell.network.enterprise", "Work or school")
    return security
  }
  if (network.security === "open") return msg(t, "shell.network.saved_open", "Saved, open")
  if (network.security === "password") return msg(t, "shell.network.saved_secured", "Saved, secured")
  if (network.security === "enterprise") return msg(t, "shell.network.saved_enterprise", "Saved, work or school")
  return msg(t, "shell.network.saved_generic", "Saved, " + security.toLowerCase(), { security: security.toLowerCase() })
}

function strengthLabel(strength, t) {
  var labels = [
    ["shell.network.signal_weak", "Weak signal"],
    ["shell.network.signal_fair", "Fair signal"],
    ["shell.network.signal_good", "Good signal"],
    ["shell.network.signal_strong", "Strong signal"]
  ][bars(strength) - 1]
  return msg(t, labels[0], labels[1])
}

// What choosing a network does: "none", "connect", "ask" for the password, or
// "unsupported".
function choice(network) {
  if (!network || network.connected || network.changing) return "none"
  if (network.known || network.security === "open") return "connect"
  return network.security === "enterprise" ? "unsupported" : "ask"
}

// Why a password cannot be right, or "". WPA takes 8 to 63 characters, or the
// key itself as 64 hexadecimal digits.
function passwordProblem(password, t) {
  if (password.length < 8) return msg(t, "shell.network.password_short", "Wi-Fi passwords have at least 8 characters.")
  if (/[\r\n]/.test(password)) return msg(t, "shell.network.password_line", "A password cannot contain a line break.")
  if (password.length > 63 && !/^[0-9a-fA-F]{64}$/.test(password)) return msg(t, "shell.network.password_long", "Wi-Fi passwords have at most 63 characters.")
  return ""
}

// `reason` is what wifi-join.sh printed, or "saved" when the password that
// NetworkManager has stored did not work.
function failure(reason, name, t) {
  if (reason === "password") return msg(t, "shell.network.failure_password", "That password did not work. Check it and try again.")
  if (reason === "saved") return msg(t, "shell.network.failure_saved", "The saved password no longer works. Enter the new one.")
  if (reason === "missing") return msg(t, "shell.network.failure_missing", "\u201c" + name + "\u201d was not found. It may be out of range or switched off.", { name: name })
  if (reason === "unsupported") return msg(t, "shell.network.failure_unsupported", "\u201c" + name + "\u201d needs a user name or certificate, which Tom cannot set up yet. In a terminal, use nmtui.", { name: name })
  return msg(t, "shell.network.failure_generic", "Could not connect to \u201c" + name + "\u201d. Try again, or move closer to the router.", { name: name })
}

if (typeof module !== "undefined") {
  module.exports = {
    bars: bars, list: list, find: find, detail: detail, strengthLabel: strengthLabel, choice: choice,
    passwordProblem: passwordProblem, failure: failure
  }
}
