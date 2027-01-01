import QtQuick
import Quickshell
import "../models/OsdModel.js" as Model

// What the on-screen display shows, and when. Sound, power mode and keyboard
// layout are watched; the keys for light and media ask for theirs over IPC.
Scope {
  id: root

  required property var audio
  required property var controls
  required property var media
  required property var layouts
  required property var surfaces
  required property var i18n

  property string kind: ""
  property bool shown: false
  readonly property var state: Model.describe(kind, {
    volume: audio.volume, muted: audio.muted, inputVolume: audio.inputVolume, inputMuted: audio.inputMuted,
    brightness: controls.brightness, keyboardLight: controls.keyboardLight,
    title: media.title, playing: media.playing, powerMode: controls.powerModeName, layoutName: layouts.name
  }, i18n.t)

  // Whether there is such a kind.
  function show(what) {
    if (Model.KINDS.indexOf(what) < 0) return false
    if (Model.covered(what, surfaces.current)) return true
    kind = what
    shown = true
    hide.restart()
    return true
  }

  // For the keys: the level has to be read again first.
  function ask(what) {
    if (what === "brightness" || what === "keyboard-light") return controls.measure(what)
    return show(what)
  }

  Timer { id: hide; interval: 1200; onTriggered: root.shown = false }

  // The first values after the start or of another device are not changes.
  component Watch: QtObject {
    id: watch
    required property string kind
    required property string source
    required property string value
    property bool armed: false
    property Timer arm: Timer { interval: 1000; running: true; onTriggered: watch.armed = true }
    onSourceChanged: { armed = false; arm.restart() }
    onValueChanged: if (armed) root.show(kind)
  }
  property Watch output: Watch { kind: "volume"; source: root.audio.available ? root.audio.sink.name : ""; value: root.audio.volume + " " + root.audio.muted }
  property Watch input: Watch { kind: "microphone"; source: root.audio.inputAvailable ? root.audio.source.name : ""; value: root.audio.inputVolume + " " + root.audio.inputMuted }
  property Watch power: Watch { kind: "power"; source: String(root.controls.hasPowerMode); value: String(root.controls.powerMode) }
  property Watch layout: Watch { kind: "keyboard-layout"; source: String(root.layouts.count); value: root.layouts.name }

  Connections {
    target: root.controls
    function onMeasured(what) { root.show(what) }
  }
}
