import QtQuick
import Quickshell
import Quickshell.Io
import "../models/RegionModel.js" as Model

// The time zone, and whether the system has the language and region that were
// chosen. Both are changed by helpers that ask for permission.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var settings

  property var zones: Model.ZONES
  property string zone: "UTC"
  // What the system has; `zone` is ahead of it while a change is on its way.
  property string appliedZone: "UTC"
  // "idle", "working", "done" or "problem"
  property string zoneState: "idle"
  property string zoneMessage: ""

  readonly property var wanted: Model.wanted(settings.data.settings)
  readonly property var current: Model.system(localeFile.content)
  readonly property bool pending: wanted !== null && (wanted.language !== current.language || wanted.region !== current.region)
  property string localeState: "idle"
  property string localeMessage: ""

  readonly property var variants: Model.variants(rules.content)

  // Someone looks at the time zone.
  function look() {
    if (!lister.running) lister.running = true
    if (!reader.running && zoneState !== "working") reader.running = true
  }

  function setZone(value) {
    if (zoneState === "working") return
    zone = value
    zoneState = "working"
    zoneMessage = i18n.t("shell.welcome.region_timezone_working", { zone: value }, "Setting the time zone to " + value + "\u2026")
    setter.command = [config.tomPath + "/bin/tom-region-timezone", value]
    setter.running = true
  }

  function useEverywhere() {
    if (localeState === "working") return
    localeState = "working"
    localeMessage = i18n.t("shell.region.system_working", {}, "Changing the system\u2026")
    localizer.running = true
  }

  // pkexec: 126 for a dialog that was closed, 127 without permission.
  function reason(text, code) {
    if (code === 126 || code === 127) return i18n.t("shell.message.permission", {}, "This needs the permission of an administrator, which was not given.")
    return text.trim().replace(/^tom: /, "") || "exit " + code
  }

  WatchedText { id: localeFile; path: (Quickshell.env("TOM_REGION_ROOT") || "") + "/etc/locale.conf" }
  WatchedText { id: rules; path: Quickshell.env("TOM_XKB_RULES") || "/usr/share/X11/xkb/rules/evdev.lst" }

  Process {
    id: lister
    command: ["timedatectl", "list-timezones"]
    stdout: StdioCollector { id: listed }
    onExited: function(code) {
      var lines = listed.text.split("\n").map(function(line) { return line.trim() }).filter(function(line) { return line !== "" })
      if (code === 0 && lines.length > 0) root.zones = lines
    }
  }
  Process {
    id: reader
    command: ["timedatectl", "show", "--property=Timezone", "--value"]
    stdout: StdioCollector { id: read }
    onExited: function(code) {
      var value = read.text.trim()
      if (code === 0 && value !== "") {
        root.zone = value
        root.appliedZone = value
        root.zoneState = "idle"
        root.zoneMessage = ""
      } else if (root.zoneState === "idle") {
        root.zoneState = "problem"
        root.zoneMessage = root.i18n.t("shell.welcome.region_timezone_unavailable", {}, "The time zone could not be read here.")
      }
    }
  }
  Process {
    id: setter
    stderr: StdioCollector { id: setterProblem }
    onExited: function(code) {
      if (code === 0) {
        root.appliedZone = root.zone
        root.zoneState = "done"
        root.zoneMessage = root.i18n.t("shell.welcome.region_timezone_done", { zone: root.zone }, "Time zone set to " + root.zone + ".")
      } else {
        var why = root.reason(setterProblem.text, code)
        root.zone = root.appliedZone
        root.zoneState = "problem"
        root.zoneMessage = root.i18n.t("shell.welcome.region_timezone_failed", { reason: why }, "The time zone was not changed: " + why)
      }
    }
  }
  Process {
    id: localizer
    command: [root.config.tomPath + "/bin/tom-region-locale"]
    stderr: StdioCollector { id: localizerProblem }
    onExited: function(code) {
      localeFile.reread()
      var why = root.reason(localizerProblem.text, code)
      root.localeState = code === 0 ? "done" : "problem"
      root.localeMessage = code === 0 ? root.i18n.t("shell.region.system_done", {}, "Apps follow after the next login.")
        : root.i18n.t("shell.region.system_failed", { reason: why }, "The system was not changed: " + why)
    }
  }
}
