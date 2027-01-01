// Who can log in, from the lines of `getent passwd`: people, not services.
function people(text) {
  return String(text || "").split("\n").map(function(line) { return line.split(":") })
    .filter(function(row) {
      var id = Number(row[2])
      return row.length >= 7 && id >= 1000 && id < 60000 && !/\/(nologin|false)$/.test(row[6].trim())
    })
    .sort(function(a, b) { return Number(a[2]) - Number(b[2]) })
    .map(function(row) { return { id: row[0], name: row[4].split(",")[0].trim() || row[0] } })
}

// Whether an error of greetd means that the password was not accepted, by the
// names PAM gives those answers.
function refused(error) {
  return /\b(AUTH_ERR|PERM_DENIED|USER_UNKNOWN|MAXTRIES|CRED_INSUFFICIENT|ACCT_EXPIRED)\b|authentication (failure|error)|auth_error/i.test(String(error || ""))
}

if (typeof module !== "undefined") {
  module.exports = { people: people, refused: refused }
}
