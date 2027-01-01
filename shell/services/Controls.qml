import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import "../models/ControlsModel.js" as Model

// Screen brightness, night light, airplane mode, power mode and the number of
// updates. Each is offered only if the program or file behind it is there.
Scope {
  id: root

  required property var config
  required property var surfaces
  required property var i18n
  property var programs: []

  function has(program) { return programs.indexOf(program) >= 0 }

  Process {
    running: true
    command: ["bash", "-c", "for name in brightnessctl hyprsunset powerprofilesctl rfkill; do command -v \"$name\" >/dev/null && echo \"$name\"; done; :"]
    stdout: StdioCollector { onStreamFinished: root.programs = text.split("\n") }
  }

  // --- brightness: read when something shows it, because keys change it too ---

  property var backlight: null
  property real wantedBrightness: -1
  readonly property bool hasBrightness: backlight !== null
  readonly property real brightness: wantedBrightness >= 0 ? wantedBrightness : backlight ? backlight.level : 0
  readonly property bool shown: surfaces.current === "action-center" || surfaces.current === "notification-center"

  onProgramsChanged: refresh()
  onShownChanged: if (shown) refresh()

  function refresh() {
    if (has("brightnessctl")) readBacklight.running = true
    if (has("rfkill")) readRadios.running = true
  }

  // The light of the keyboard, read only when its keys ask for it.
  property real keyboardLight: 0
  signal measured(string kind)
  property string measuring: ""

  // Read a level again after a key has changed it, then say so. False without
  // the program for it.
  function measure(kind) {
    if (!has("brightnessctl")) return false
    if (kind === "brightness") {
      measuring = kind
      readBacklight.running = true
    } else {
      readKeyboardLight.running = true
    }
    return true
  }

  function setBrightness(value) {
    wantedBrightness = Math.min(Math.max(value, 0.01), 1)
    if (!writeBacklight.running) write()
  }

  function write() {
    writeBacklight.sent = wantedBrightness
    writeBacklight.command = ["brightnessctl", "-q", "-c", "backlight", "set", Model.backlightPercent(wantedBrightness) + "%"]
    writeBacklight.running = true
  }

  Process {
    id: readBacklight
    command: ["brightnessctl", "-m", "-c", "backlight"]
    stdout: StdioCollector {
      onStreamFinished: {
        root.backlight = Model.backlight(text)
        if (!writeBacklight.running) root.wantedBrightness = -1
        if (root.measuring && root.hasBrightness) root.measured(root.measuring)
        root.measuring = ""
      }
    }
  }
  Process {
    id: readKeyboardLight
    command: ["brightnessctl", "-m", "-c", "leds", "-d", "*kbd_backlight*"]
    stdout: StdioCollector {
      onStreamFinished: {
        var light = Model.light(text, "leds")
        if (!light) return
        root.keyboardLight = light.level
        root.measured("keyboard-light")
      }
    }
  }
  // One at a time: a dragged slider asks for more than can be written.
  Process {
    id: writeBacklight
    property real sent: -1
    onExited: if (sent !== root.wantedBrightness) root.write(); else readBacklight.running = true
  }

  // --- light or dark: the matching theme ---
  readonly property bool dark: config.theme.mode === "dark"
  function toggleDark() { Quickshell.execDetached([config.tomPath + "/bin/tom", "settings", "set", "appearance.mode", dark ? "light" : "dark"]) }

  // --- night light: hyprsunset runs while it is on, and undoes it when it ends ---

  readonly property bool hasNightLight: has("hyprsunset")
  readonly property bool nightLight: config.user.nightLight

  function toggleNightLight() {
    Quickshell.execDetached([config.tomPath + "/bin/tom", "settings", "set", "displays.night-light", String(!nightLight)])
  }

  Process {
    property bool renewing: false
    readonly property int warmth: root.config.user.nightLightWarmth
    // It takes the temperature only when it starts.
    onWarmthChanged: renewing = running
    onExited: renewing = false
    running: root.hasNightLight && root.nightLight && !renewing
    command: ["hyprsunset", "-t", String(warmth)]
  }

  // --- airplane mode ---

  property var radios: []
  property var radiosBefore: []
  readonly property bool hasRadios: radios.length > 0
  readonly property bool airplane: Model.airplane(radios)

  function toggleAirplane() {
    if (!hasRadios || writeRadios.running) return
    if (airplane) {
      writeRadios.command = ["rfkill", "unblock"].concat(Model.radiosToRestore(radios, radiosBefore))
      radiosBefore = []
    } else {
      radiosBefore = Model.radiosOn(radios)
      writeRadios.command = ["rfkill", "block", "all"]
    }
    writeRadios.running = true
  }

  Process {
    id: readRadios
    command: ["rfkill", "--json"]
    stdout: StdioCollector { onStreamFinished: root.radios = Model.radios(text) }
  }
  Process { id: writeRadios; onExited: readRadios.running = true }

  // --- power mode ---

  readonly property bool hasPowerMode: has("powerprofilesctl")
  readonly property var powerModes: [
    { id: PowerProfile.PowerSaver, title: i18n.t("shell.power.saver", {}, "Power saver"),
      detail: i18n.t("shell.power.saver_detail", {}, "Longer battery life, less speed") },
    { id: PowerProfile.Balanced, title: i18n.t("shell.power.balanced", {}, "Balanced"),
      detail: i18n.t("shell.power.balanced_detail", {}, "For most things") }
  ].concat(PowerProfiles.hasPerformanceProfile ? [{
    id: PowerProfile.Performance, title: i18n.t("shell.power.performance", {}, "Performance"),
    detail: i18n.t("shell.power.performance_detail", {}, "Full speed, more heat and noise")
  }] : [])
  readonly property int powerMode: PowerProfiles.profile
  readonly property string powerModeName: (powerModes.find(function(mode) { return mode.id === root.powerMode }) || { title: "" }).title

  function setPowerMode(id) { PowerProfiles.profile = id }

  // --- updates ---

  readonly property int updates: Model.updateCount(updateFile.content)
  WatchedText { id: updateFile; path: root.config.stateHome + "/tom/updates.json" }
}
