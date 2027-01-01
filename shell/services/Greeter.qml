import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Greetd
import "../models/GreeterModel.js" as GreeterModel
import "../models/LockModel.js" as Model

// Logging in at the start of the computer, for greeter.qml. It offers the same
// members as services/Lock.qml, so LockScreen.qml draws both, but greetd checks
// the password and starts the session.
Scope {
  id: root

  required property var i18n
  property var command: ["/usr/share/tom/config/hypr/greeter-session.sh"]

  // The rules for wrong passwords are those of the lock screen.
  property var state: Model.secured(Model.lock(Model.initial()))
  property string password: ""
  property bool capsLock: false
  property int wait: 0
  // What a further question says, such as one for a code.
  property string question: ""

  readonly property bool locked: true
  readonly property bool checking: state.phase === "checking"
  readonly property bool leaving: state.phase === "unlocking"
  readonly property bool ready: state.phase === "locked" && wait === 0 && user !== ""
  readonly property string hint: question && !checking ? question : Model.hint(state, wait, capsLock, i18n.t)
  readonly property int failures: state.failures
  readonly property int leaveDuration: Model.UNLOCK_MS
  readonly property string submitName: i18n.t("shell.greeter.log_in", {}, "Log in")

  property var people: []
  property string user: ""
  readonly property var person: people.find(function(item) { return item.id === root.user }) || null
  readonly property string userName: person ? person.name : ""
  readonly property string userPicture: ""
  readonly property string initials: Model.initials(userName)

  property var screens: []
  property var main: null
  function addScreen(screen) { screens = screens.concat([screen]); main = Model.mainScreen(screens, null, main) }
  function removeScreen(screen) {
    screens = screens.filter(function(other) { return other !== screen })
    main = Model.mainScreen(screens, null, main)
  }
  function useScreen(screen) { main = Model.mainScreen(screens, screen, main) }

  function choose(id) {
    if (checking || leaving || id === user) return
    if (question) Greetd.cancelSession()
    user = id
    password = ""
    question = ""
    state = Model.secured(Model.lock(Model.initial()))
    wait = 0
  }

  function submit() {
    if (user === "" || !Model.canSubmit(state, password, Date.now())) return
    state = Model.checking(state)
    notes = ""
    if (question) answer()
    else Greetd.createSession(user)
  }

  property string notes: ""
  function answer() {
    question = ""
    var text = password
    password = ""
    Greetd.respond(text)
  }

  function settle(outcome) {
    if (!checking) return
    password = ""
    question = ""
    state = Model.result(state, outcome, notes, Date.now())
    wait = Model.waiting(state, Date.now())
  }

  function typed(text, shift) { capsLock = Model.capsLock(capsLock, text, shift) }
  function readCapsLock() { capsLight.running = true }

  Connections {
    target: Greetd
    function onAuthMessage(message, error, responseRequired, echoResponse) {
      if (!responseRequired) root.notes += message + "\n"
      // The first question is for the password that was typed; the answer to
      // another one has to be typed first.
      else if (root.password !== "") root.answer()
      else {
        root.question = message
        root.state = Model.secured(Model.lock(Model.initial()))
      }
    }
    function onAuthFailure(message) {
      root.notes += message
      refused.restart()
    }
    // greetd reports a refused password as an error, too, and some versions
    // another one for the attempt that has just ended.
    function onError(error) {
      if (refused.running) return
      root.notes += error
      if (GreeterModel.refused(error)) refused.restart()
      else root.settle("error")
    }
    function onReadyToLaunch() {
      root.state = Model.result(root.state, "success", "", Date.now())
      leave.restart()
    }
  }
  // greetd ends the failed attempt first.
  Timer { id: refused; interval: 300; onTriggered: root.settle("failed") }
  Timer { id: leave; interval: Model.UNLOCK_MS; onTriggered: Greetd.launch(root.command) }
  Timer { running: root.wait > 0; interval: 500; repeat: true; onTriggered: root.wait = Model.waiting(root.state, Date.now()) }

  Process {
    running: true
    command: ["getent", "passwd"]
    stdout: StdioCollector {
      onStreamFinished: {
        root.people = GreeterModel.people(text)
        if (root.people.length > 0) root.user = root.people[0].id
      }
    }
  }
  Process {
    id: capsLight
    running: true
    command: ["bash", "-c", "cat /sys/class/leds/*::capslock/brightness 2>/dev/null; :"]
    stdout: StdioCollector { onStreamFinished: root.capsLock = /[1-9]/.test(text) }
  }
}
