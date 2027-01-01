pragma Singleton
import QtQuick

// Stands in for greetd in tests. The password is "catnap"; "code" is asked for
// one more thing, the answer to which is "42"; "broken" is an error, "denied" a
// wrong password that is reported as one, and "twice" one that is followed by one.
QtObject {
  id: root
  property bool available: true
  property string user
  // Not in Quickshell: lets the test see what was asked.
  property var launched_command: null
  property var asked: []
  property bool second: false

  signal authMessage(string message, bool error, bool responseRequired, bool echoResponse)
  signal authFailure(string message)
  signal readyToLaunch()
  signal launched()
  signal error(string error)

  function createSession(name) {
    user = name
    second = false
    asked = asked.concat([name])
    later(function() { root.authMessage("Password: ", false, true, false) })
  }
  function cancelSession() { second = false }
  function respond(text) {
    later(function() {
      if (second ? text === "42" : text === "catnap") root.readyToLaunch()
      else if (!second && text === "code") { root.second = true; root.authMessage("Code: ", false, true, true) }
      else if (text === "broken") root.error("no")
      else if (text === "denied") root.error("pam_authenticate: AUTH_ERR")
      else if (text === "twice") { root.authFailure("pam_authenticate: AUTH_ERR"); root.error("no session active") }
      else root.authFailure("pam_authenticate: AUTH_ERR")
    })
  }
  function launch(command) { launched_command = command; launched() }
  function later(what) { timer.what = what; timer.restart() }
  readonly property Timer timer: Timer { property var what; interval: 20; onTriggered: what() }
}
