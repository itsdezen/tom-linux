import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Wayland
import "../models/LockModel.js" as Model

// Whether the session is locked, and the password check. shell.qml holds the
// ext-session-lock object that covers the screens; it follows `locked` and
// reports back through secured() and refused().
Scope {
  id: root

  required property var config
  required property var i18n
  required property var surfaces

  property var state: Model.initial()
  // What is typed, shared by the fields on all screens.
  property string password: ""
  property bool capsLock: false
  // Seconds until another try is allowed.
  property int wait: 0

  readonly property bool locked: Model.isLocked(state)
  readonly property bool checking: state.phase === "checking"
  readonly property bool leaving: state.phase === "unlocking"
  readonly property bool ready: state.phase === "locked" && wait === 0
  readonly property string hint: Model.hint(state, wait, capsLock, i18n.t)
  readonly property int failures: state.failures
  readonly property int leaveDuration: Model.UNLOCK_MS
  readonly property string submitName: i18n.t("shell.lock.unlock", {}, "Unlock")

  // The LockScreen on each screen, and the one that asks for the password.
  property var screens: []
  property var main: null

  function addScreen(screen) {
    screens = screens.concat([screen])
    main = Model.mainScreen(screens, null, main)
  }
  // A screen can be unplugged while it has the keyboard.
  function removeScreen(screen) {
    screens = screens.filter(function(other) { return other !== screen })
    main = Model.mainScreen(screens, null, main)
  }
  function useScreen(screen) { main = Model.mainScreen(screens, screen, main) }

  // For the picture and name on the lock screen.
  property string userName: Quickshell.env("USER") || ""
  property string userPicture: ""
  readonly property string initials: Model.initials(userName)

  // Emitted when the session cannot be locked, so nobody walks away from it.
  signal failed()

  function lock() {
    if (locked) return
    password = ""
    surfaces.close()
    readCapsLock()
    // The password field starts with the first layout, whatever was typed before.
    if (Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")) Quickshell.execDetached(["hyprctl", "switchxkblayout", "all", "0"])
    state = Model.lock(state)
    marker.setText(marker.session)
  }

  function secured() { state = Model.secured(state) }

  function refused() {
    var wasLocking = state.phase === "locking"
    finish()
    if (wasLocking) failed()
  }

  function submit() {
    if (!Model.canSubmit(state, password, Date.now())) return
    state = Model.checking(state)
    pam.notes = ""
    if (!pam.start()) settle("error")
  }

  function settle(outcome) {
    if (!checking) return
    password = ""
    state = Model.result(state, outcome, pam.notes, Date.now())
    wait = Model.waiting(state, Date.now())
  }

  function finish() {
    if (pam.active) pam.abort()
    password = ""
    wait = 0
    state = Model.ended(state)
    marker.setText("")
  }

  function release() { state = Model.released(state) }

  function typed(text, shift) { capsLock = Model.capsLock(capsLock, text, shift) }
  function readCapsLock() { capsLight.running = true }

  Timer {
    running: root.leaving
    interval: Model.UNLOCK_MS
    onTriggered: root.finish()
  }

  Timer {
    running: root.wait > 0
    interval: 500
    repeat: true
    onTriggered: root.wait = Model.waiting(root.state, Date.now())
  }

  PamContext {
    id: pam

    property string notes: ""

    config: "tom-lock"
    configDirectory: Quickshell.shellDir + "/pam"
    onPamMessage: {
      if (responseRequired) respond(root.password)
      else notes += message + "\n"
    }
    onCompleted: function(result) {
      root.settle(result === PamResult.Success ? "success"
        : result === PamResult.Error ? "error" : "failed")
    }
    onError: root.settle("error")
  }

  // Names the session that is locked. If the shell restarts or reloads while
  // it is, it takes over the lock before anything else is shown.
  FileView {
    id: marker

    readonly property string session: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || Quickshell.env("WAYLAND_DISPLAY") || "session"

    path: Quickshell.env("XDG_RUNTIME_DIR") ? Quickshell.env("XDG_RUNTIME_DIR") + "/tom-locked" : ""
    blockLoading: true
    blockWrites: true
    printErrors: false
  }

  Component.onCompleted: {
    if (marker.path !== "" && marker.text().trim() === marker.session) state = Model.lock(state)
  }

  // Lock after a while without input. The monitor is made anew when the time
  // changes, because Quickshell does not reliably re-arm a running one.
  Variants {
    model: root.config.user.lockAfter > 0 ? [root.config.user.lockAfter] : []

    IdleMonitor {
      required property var modelData
      timeout: modelData * 60
      respectInhibitors: true
      onIsIdleChanged: if (isIdle) root.lock()
    }
  }

  // Nobody needs the picture of a lock screen for long. Any key or the pointer
  // turns the screens on again; see misc in config/hypr/input.lua.
  function darken() {
    if (!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")) return
    Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.dpms({ action = \"disable\" })"])
  }

  Variants {
    model: root.locked ? [15] : []

    IdleMonitor {
      required property var modelData
      timeout: modelData
      // What keeps the screen on is behind the lock.
      respectInhibitors: false
      onIsIdleChanged: if (isIdle && root.state.phase === "locked") root.darken()
    }
  }

  // Caps Lock from the keyboard's light, until typing shows it.
  Process {
    id: capsLight
    command: ["bash", "-c", "cat /sys/class/leds/*::capslock/brightness 2>/dev/null; :"]
    stdout: StdioCollector { onStreamFinished: root.capsLock = /[1-9]/.test(text) }
  }

  // The full name, and a picture if the user has one.
  Process {
    running: true
    command: ["bash", "-c", "getent passwd \"$(id -un)\" | cut -d: -f5 | cut -d, -f1; "
      + "for file in ~/.face ~/.face.icon \"/var/lib/AccountsService/icons/$(id -un)\"; do "
      + "[[ -f $file && -r $file ]] && { printf '%s\\n' \"$file\"; break; }; done; :"]
    stdout: StdioCollector {
      onStreamFinished: {
        var lines = text.split("\n")
        if (lines[0]) root.userName = lines[0]
        root.userPicture = lines[1] || ""
      }
    }
  }
}
