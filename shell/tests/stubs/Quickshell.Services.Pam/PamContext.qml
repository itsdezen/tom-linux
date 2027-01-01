import QtQuick

// Stands in for PAM in tests. The password is "catnap"; "lockout" answers as
// pam_faillock does, "error" as a broken setup. It answers a little later, as
// PAM does. There is no such stand-in outside the tests.
QtObject {
  id: root
  property string config
  property string configDirectory
  property string user
  property bool active
  property string message
  property bool messageIsError
  property bool responseRequired
  // Not in Quickshell: lets the test see and hold answers.
  property int checks
  property int answerAfter: 60

  signal pamMessage()
  signal completed(int result)
  signal error(int error)

  function start() {
    if (active) return false
    active = true
    say("Password: ", true)
    return true
  }
  function say(text, asks) {
    message = text
    responseRequired = asks
    pamMessage()
  }
  function respond(text) {
    responseRequired = false
    checks += 1
    answer.text = text
    answer.restart()
  }
  function abort() { active = false; answer.stop() }

  readonly property Timer answer: Timer {
    property string text
    interval: root.answerAfter
    onTriggered: {
      if (text === "lockout") {
        root.say("The account is locked due to 10 failed logins.", false)
        root.say("(2 minutes left to unlock)", false)
      }
      root.active = false
      root.completed(text === "catnap" ? PamResult.Success : text === "error" ? PamResult.Error : PamResult.Failed)
    }
  }
}
