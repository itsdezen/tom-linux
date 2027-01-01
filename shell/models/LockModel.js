// The lock screen without Quickshell: which phase it is in, what a password
// check led to, and how long to wait after wrong ones.
//
//   unlocked -> locking -> locked <-> checking -> unlocking -> unlocked
//
// "locking" lasts until the compositor confirms that every screen is covered.
// Only a successful check or logind's own unlock request leads to "unlocking".

var UNLOCK_MS = 160

function initial() {
  return { phase: "unlocked", failures: 0, message: "", retryAt: 0 }
}

function change(state, values) {
  return Object.assign({}, state, values)
}

function isLocked(state) {
  return state.phase !== "unlocked"
}

function lock(state) {
  return isLocked(state) ? state : change(initial(), { phase: "locking" })
}

function secured(state) {
  return state.phase === "locking" ? change(state, { phase: "locked" }) : state
}

// The compositor did not lock, or ended the lock.
function ended(state) {
  return initial()
}

function waiting(state, now) {
  return Math.max(Math.ceil((state.retryAt - now) / 1000), 0)
}

function canSubmit(state, password, now) {
  return state.phase === "locked" && password.length > 0 && waiting(state, now) === 0
}

function checking(state) {
  return change(state, { phase: "checking", message: "" })
}

// Seconds to wait after this many wrong passwords in a row. PAM counts too and
// may refuse for longer.
function delay(failures) {
  return failures < 3 ? 0 : failures < 5 ? 5 : failures < 8 ? 15 : 60
}

// How long pam_faillock says the account stays locked, in minutes; 0 if it
// says nothing about that.
function lockoutMinutes(text) {
  var found = /\((\d+) minutes? left to unlock\)/.exec(String(text || ""))
  return found ? Number(found[1]) : 0
}

// `outcome` is "success", "failed" or "error"; `notes` is what PAM said.
function result(state, outcome, notes, now) {
  if (state.phase !== "checking") return state
  if (outcome === "success") return change(state, { phase: "unlocking", message: "" })
  if (outcome === "error") {
    return change(state, { phase: "locked", message: "The password could not be checked. Try again." })
  }
  var failures = state.failures + 1
  var minutes = lockoutMinutes(notes)
  return change(state, {
    phase: "locked",
    failures: failures,
    retryAt: now + (minutes ? minutes * 60 : delay(failures)) * 1000,
    message: minutes ? "Too many wrong passwords." : "Incorrect password."
  })
}

// logind asks for this after `loginctl unlock-session`, which is the way back
// in from a text console if password checks do not work.
function released(state) {
  return isLocked(state) ? change(state, { phase: "unlocking" }) : state
}

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

function messageText(message, t) {
  if (!message || typeof t !== "function") return message || ""
  if (message === "Incorrect password.") return msg(t, "shell.lock.wrong_password", message)
  if (message === "Too many wrong passwords.") return msg(t, "shell.lock.too_many", message)
  if (message === "The password could not be checked. Try again.") return msg(t, "shell.lock.check_failed", message)
  return message
}

function waitText(seconds, t) {
  if (seconds <= 0) return ""
  if (seconds < 60) {
    return msg(t, seconds === 1 ? "shell.lock.try_again_seconds_one" : "shell.lock.try_again_seconds_many",
      "Try again in " + seconds + (seconds === 1 ? " second." : " seconds."), { seconds: seconds })
  }
  var minutes = Math.ceil(seconds / 60)
  return msg(t, minutes === 1 ? "shell.lock.try_again_minutes_one" : "shell.lock.try_again_minutes_many",
    "Try again in " + minutes + (minutes === 1 ? " minute." : " minutes."), { minutes: minutes })
}

// The line under the password field.
function hint(state, seconds, capsLock, t) {
  if (state.phase === "checking") return msg(t, "shell.lock.checking", "Checking\u2026")
  var text = [messageText(state.message, t), waitText(seconds, t)].filter(function(part) { return part !== "" }).join(" ")
  return text || (capsLock ? msg(t, "shell.lock.caps_lock", "Caps Lock is on") : "")
}

// Whether Caps Lock is on, judged from a typed character. Characters without
// case say nothing, and keep what was known.
function capsLock(known, text, shift) {
  var upper = text.toUpperCase(), lower = text.toLowerCase()
  if (text.length !== 1 || upper === lower) return known
  return (text === upper) !== shift
}

function initials(name) {
  var words = String(name || "").trim().split(/\s+/).filter(function(word) { return word !== "" })
  if (words.length === 0) return "?"
  var last = words.length > 1 ? Array.from(words[words.length - 1])[0] : ""
  return (Array.from(words[0])[0] + last).toUpperCase()
}

// --- several screens ------------------------------------------------------------

// The screen that shows who is asked for the password: the one with the
// keyboard, else the one that had it, else the first. `active` and `previous`
// may have been unplugged. Null only without screens.
function mainScreen(screens, active, previous) {
  return [active, previous].filter(function(screen) { return screen && screens.indexOf(screen) >= 0 })[0] || screens[0] || null
}

// Sizes for a screen of this size, so that nothing overlaps or leaves it:
// also on a small, a very wide or a rotated one.
// centered: the clock right above the person, both in the center.
function layout(width, height, personHeight, centered) {
  var scale = Math.max(Math.min(height / 760, width / 640, 1), 0.35)
  var top = Math.max(Math.min(height * 0.56, height - personHeight - 12), 0)
  var clock = Math.min(height * 0.14, top * 0.25)
  if (centered) {
    // The clock with the date, and a gap.
    var above = 190 * scale
    top = Math.max(Math.min((height - above - personHeight) / 2 + above, top), Math.min(above, top))
    clock = Math.max(top - above, 0)
  }
  return { scale: scale, clockTop: Math.round(clock), personTop: Math.round(top),
    personWidth: Math.max(Math.min(300, width - 32), 0), picture: height >= 560 ? 84 : 0 }
}

// --- logind ------------------------------------------------------------------

// The D-Bus path of a session id. systemd writes every character that is not a
// letter or a digit, and a leading digit, as _ and its hexadecimal code.
function sessionPath(id) {
  var text = String(id || "")
  if (!text) return ""
  return "/org/freedesktop/login1/session/" + text.replace(/[^A-Za-z0-9]|^[0-9]/g, function(letter) {
    return "_" + ("0" + letter.charCodeAt(0).toString(16)).slice(-2)
  })
}

// What a line of `gdbus monitor` asks for: "sleep", "wake", "lock", "unlock"
// or "". Other sessions' requests are ignored.
function loginEvent(line, sessionId) {
  var text = String(line || "")
  if (/^\/org\/freedesktop\/login1: org\.freedesktop\.login1\.Manager\.PrepareForSleep \(true,\)/.test(text)) return "sleep"
  if (/^\/org\/freedesktop\/login1: org\.freedesktop\.login1\.Manager\.PrepareForSleep \(false,\)/.test(text)) return "wake"
  var path = sessionPath(sessionId)
  if (!path) return ""
  if (text.indexOf(path + ": org.freedesktop.login1.Session.Lock ") === 0) return "lock"
  if (text.indexOf(path + ": org.freedesktop.login1.Session.Unlock ") === 0) return "unlock"
  return ""
}

if (typeof module !== "undefined") {
  module.exports = {
    UNLOCK_MS: UNLOCK_MS, initial: initial, isLocked: isLocked, lock: lock, secured: secured, ended: ended,
    waiting: waiting, canSubmit: canSubmit, checking: checking, delay: delay, lockoutMinutes: lockoutMinutes,
    result: result, released: released, waitText: waitText, hint: hint, capsLock: capsLock, initials: initials,
    mainScreen: mainScreen, layout: layout, sessionPath: sessionPath, loginEvent: loginEvent
  }
}
