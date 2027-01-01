import QtQuick
import Quickshell
import Quickshell.Io
import "../models/LockModel.js" as Model

// Requests from logind: lock before the computer sleeps, and answer
// `loginctl lock-session` and `unlock-session`.
Scope {
  id: root

  required property var lock
  // Holds sleep back, for at most InhibitDelayMaxSec, until the screen is
  // covered.
  property bool holding: true
  onHoldingChanged: {
    if (!holding) inhibitor.released = true
    inhibitor.running = holding
  }

  function handle(event) {
    if (event === "lock" || event === "sleep") lock.lock()
    if (event === "sleep" && lock.state.phase !== "locking") holding = false
    if (event === "sleep") asleep = true
    if (event === "wake") { asleep = false; holding = true }
    if (event === "unlock") lock.release()
  }

  property bool asleep: false
  readonly property string phase: lock.state.phase
  // Locked or not possible: either way there is nothing left to wait for.
  onPhaseChanged: if (asleep && phase !== "locking") holding = false

  // `cat` ends with the shell, however that ends, because its input does.
  Process {
    id: inhibitor
    // Asked to end. It may still be ending when the computer wakes up.
    property bool released: false
    running: true
    stdinEnabled: true
    onExited: {
      var again = released && root.holding
      released = false
      if (again) running = true
    }
    command: ["systemd-inhibit", "--what=sleep", "--mode=delay", "--who=Tom", "--why=Lock the screen before sleep", "cat"]
  }

  Process {
    id: monitor
    running: true
    command: ["gdbus", "monitor", "--system", "--dest", "org.freedesktop.login1"]
    stdout: SplitParser {
      onRead: function(line) { root.handle(Model.loginEvent(line, Quickshell.env("XDG_SESSION_ID"))) }
    }
    onExited: again.start()
  }

  Timer { id: again; interval: 10000; onTriggered: monitor.running = true }
}
