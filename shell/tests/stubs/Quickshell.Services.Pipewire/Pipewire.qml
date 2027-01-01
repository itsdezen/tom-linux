pragma Singleton
import QtQuick

// Speakers, a headset, a microphone and an app that plays. Nodes are plain
// objects, because QML code cannot set a property named "id".
QtObject {
  id: root
  component Audio: QtObject { property real volume: 0.6; property bool muted }
  readonly property list<QtObject> audios: [Audio {}, Audio {}, Audio {}, Audio {}]
  function node(id, name, description, sink, stream) {
    return { id: id, name: name, description: description, nickname: "", isSink: sink, isStream: stream, ready: true, audio: audios[id - 40] }
  }
  readonly property var nodes: ({ values: [
    node(40, "alsa_output", "Speakers", true, false), node(41, "bluez_output", "Cat Ears", true, false),
    node(42, "alsa_input", "Built-in Microphone", false, false), node(43, "Music", "", true, true)
  ] })
  property var preferredDefaultAudioSink: null
  property var preferredDefaultAudioSource: null
  readonly property var defaultAudioSink: preferredDefaultAudioSink || nodes.values[0]
  readonly property var defaultAudioSource: preferredDefaultAudioSource || nodes.values[2]
}
