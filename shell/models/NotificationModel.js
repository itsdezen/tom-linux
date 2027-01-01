// Notification policy, free of Quickshell types. Urgency follows the
// freedesktop specification: 0 low, 1 normal, 2 critical.

var CRITICAL = 2

function msg(t, key, fallback) {
  return typeof t === "function" ? t(key, {}, fallback) : fallback
}

// Do Not Disturb silences the pop-up, not the history. Critical ones show.
function showsToast(urgency, doNotDisturb) {
  return !doNotDisturb || urgency === CRITICAL
}

// Milliseconds a pop-up stays, 0 for until dismissed. `requested` is the
// sender's wish in milliseconds; 0 or less leaves it to the desktop.
function toastDuration(urgency, requested) {
  if (urgency === CRITICAL) return 0
  if (requested > 0) return Math.min(Math.max(requested, 2000), 30000)
  return urgency === 0 ? 4000 : 6000
}

// Many senders write markup although the shell says it shows none. The tags of
// the specification go, and what was escaped for them is written out; any other
// "<" stays as it is.
var ENTITIES = { "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&#39;": "'", "&amp;": "&" }
function plain(text) {
  return String(text || "").replace(/<br\s*\/?>/gi, "\n").replace(/<\/?(?:b|i|u|a|img)(?:\s[^<>]*)?\/?>/gi, "")
    .replace(/&(?:lt|gt|quot|apos|#39|amp);/g, function(name) { return ENTITIES[name] }).trim()
}

// A picture sent along, unless it would have to be fetched from elsewhere.
function picture(source) { return /^(image:|file:|\/)/.test(source || "") ? source : "" }

// Group by app, newest first in and between groups. `rows` are oldest first,
// each with an `app` name.
function groups(rows, t) {
  var result = []
  var byApp = {}
  var other = msg(t, "shell.notifications.other", "Other")
  for (var i = rows.length - 1; i >= 0; i--) {
    var app = rows[i].app || other
    if (!Object.prototype.hasOwnProperty.call(byApp, app)) {
      byApp[app] = { app: app, rows: [] }
      result.push(byApp[app])
    }
    byApp[app].rows.push(rows[i])
  }
  return result
}

// How many of each app wait, by app id. `rows` are { app, item }; those in `seen`
// were there when the app was last used.
function waiting(rows, seen) {
  var result = {}
  rows.forEach(function(row) {
    if (row.app && seen.indexOf(row.item) < 0) result[row.app] = (result[row.app] || 0) + 1
  })
  return result
}

if (typeof module !== "undefined") {
  module.exports = { showsToast: showsToast, toastDuration: toastDuration, plain: plain, picture: picture, groups: groups, waiting: waiting }
}
