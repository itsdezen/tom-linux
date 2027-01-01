// The permission dialog without Quickshell.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

// Who is asked for a password: the user at the computer if they may answer, or
// else the first who may.
function person(identities, user) {
  for (var i = 0; i < identities.length; i++) if (!identities[i].isGroup && identities[i].string === user) return identities[i]
  return identities.length ? identities[0] : null
}

// { text, problem }: what is said below the field.
function hint(flow, checking, t) {
  if (checking) return { text: msg(t, "shell.permission.checking", "Checking\u2026"), problem: false }
  if (flow.supplementaryMessage) return { text: flow.supplementaryMessage, problem: flow.supplementaryIsError }
  if (flow.failed) return { text: msg(t, "shell.permission.wrong", "That was not right. Try again."), problem: true }
  return { text: "", problem: false }
}

// PAM asks "Password: "; anything else, such as a code, is asked as it is.
function placeholder(prompt, name, t) {
  var asked = String(prompt || "").replace(/:\s*$/, "")
  if (asked && !/^password$/i.test(asked)) return asked
  return name
    ? msg(t, "shell.permission.password_of", "Password of " + name, { name: name })
    : msg(t, "shell.permission.password", "Password")
}

if (typeof module !== "undefined") {
  module.exports = { person: person, hint: hint, placeholder: placeholder }
}
