import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import "../models/ControlsModel.js" as Model

// Sound devices, and the volume of the ones in use.
Scope {
  id: root

  readonly property var sink: Pipewire.defaultAudioSink
  readonly property var source: Pipewire.defaultAudioSource
  readonly property bool available: !!sink && sink.ready && !!sink.audio
  readonly property bool inputAvailable: !!source && source.ready && !!source.audio
  readonly property real volume: available ? sink.audio.volume : 0
  readonly property real inputVolume: inputAvailable ? source.audio.volume : 0
  readonly property bool muted: available && sink.audio.muted
  readonly property bool inputMuted: inputAvailable && source.audio.muted

  // [{ id, label, active }]
  readonly property var nodes: Pipewire.nodes.values.map(function(node) {
    return { id: node.id, name: node.name, label: node.description || node.nickname, sink: node.isSink, stream: node.isStream, audio: !!node.audio }
  })
  readonly property var outputs: Model.soundDevices(nodes, true, sink ? sink.id : -1)
  readonly property var inputs: Model.soundDevices(nodes, false, source ? source.id : -1)

  // Apps that play, each with a level of its own, and whether one listens.
  readonly property var players: Pipewire.nodes.values.filter(function(node) { return node.isStream && node.isSink && !!node.audio })
  readonly property bool listening: Pipewire.nodes.values.some(function(node) { return node.isStream && !node.isSink && !!node.audio })

  function choose(id) {
    var node = Pipewire.nodes.values.find(function(item) { return item.id === id })
    if (!node) return
    if (node.isSink) Pipewire.preferredDefaultAudioSink = node
    else Pipewire.preferredDefaultAudioSource = node
  }

  // The name of the output that is used from now on, or "" with no other one.
  function nextOutput() {
    var next = Model.nextDevice(outputs)
    if (!next) return ""
    choose(next.id)
    return next.label
  }

  function setVolume(value) {
    if (!available) return
    sink.audio.volume = Math.min(Math.max(value, 0), 1)
    if (value > 0) sink.audio.muted = false
  }

  function setInputVolume(value) {
    if (!inputAvailable) return
    source.audio.volume = Math.min(Math.max(value, 0), 1)
    if (value > 0) source.audio.muted = false
  }

  function toggleMuted() {
    if (available) sink.audio.muted = !sink.audio.muted
  }

  function toggleInputMuted() {
    if (inputAvailable) source.audio.muted = !source.audio.muted
  }

  // Node properties are only valid while the node is tracked.
  PwObjectTracker {
    objects: [root.sink, root.source].concat(root.players).filter(function(node) { return !!node })
  }
}
