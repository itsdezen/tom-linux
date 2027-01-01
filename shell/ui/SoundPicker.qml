import QtQuick
import "../models/StatusModel.js" as Status
import "../models/UiStateModel.js" as State

// Where sound comes out and goes in, and how loud. Also used on the Sound page
// of Settings.
Column {
  id: root

  required property var shell
  readonly property var audio: shell.audio
  readonly property var outputState: State.sound(root.audio, root.shell.i18n.t)
  readonly property var inputState: State.microphone(root.audio, root.shell.i18n.t)

  spacing: shell.theme.geometry.spacing

  StateNotice { objectName: "sound-output-state"; shell: root.shell; width: parent.width; state: root.outputState }
  LevelRow {
    shell: root.shell
    width: parent.width
    visible: root.audio.available
    glyph: Status.volumeGlyph(root.audio.volume, root.audio.muted)
    title: root.shell.i18n.t("shell.action_center.volume", {}, "Volume")
    toggleName: root.audio.muted ? root.shell.i18n.t("shell.ui.unmute", {}, "Unmute") : root.shell.i18n.t("shell.ui.mute", {}, "Mute")
    value: root.audio.volume
    onToggled: root.audio.toggleMuted()
    onRequested: function(value) { root.audio.setVolume(value) }
  }
  Devices {
    title: root.shell.i18n.t("shell.state.output", {}, "Output")
    rows: root.audio.outputs
    glyph: "volume"
  }

  LevelRow {
    shell: root.shell
    width: parent.width
    visible: root.audio.inputAvailable
    glyph: "microphone"
    off: root.audio.inputMuted
    title: root.shell.i18n.t("shell.action_center.microphone", {}, "Microphone volume")
    toggleName: root.audio.inputMuted ? root.shell.i18n.t("shell.ui.mic_on", {}, "Turn the microphone on") : root.shell.i18n.t("shell.ui.mic_off", {}, "Turn the microphone off")
    value: root.audio.inputVolume
    onToggled: root.audio.toggleInputMuted()
    onRequested: function(value) { root.audio.setInputVolume(value) }
  }
  StateNotice { objectName: "microphone-state"; shell: root.shell; width: parent.width; state: root.inputState }
  Devices {
    title: root.shell.i18n.t("shell.state.input", {}, "Input")
    rows: root.audio.inputs
    glyph: "microphone"
  }

  Label {
    shell: root.shell
    visible: root.audio.players.length > 0
    text: root.shell.i18n.t("shell.state.apps", {}, "Apps")
    color: shell.theme.colors.muted
    scaleBy: 0.9
  }
  Repeater {
    model: root.audio.players
    Column {
      id: player
      required property var modelData
      readonly property string name: modelData.nickname || modelData.description || modelData.name
      objectName: "sound-app"
      width: root.width
      Label { shell: root.shell; width: parent.width; text: player.name }
      LevelRow {
        shell: root.shell
        width: parent.width
        glyph: Status.volumeGlyph(player.modelData.audio.volume, player.modelData.audio.muted)
        off: player.modelData.audio.muted
        title: player.name
        toggleName: (off ? root.shell.i18n.t("shell.ui.unmute", {}, "Unmute") : root.shell.i18n.t("shell.ui.mute", {}, "Mute")) + " " + player.name
        value: player.modelData.audio.volume
        onToggled: player.modelData.audio.muted = !off
        onRequested: function(value) { player.modelData.audio.volume = value }
      }
    }
  }

  component Devices: Column {
    id: devices
    property string title
    property string glyph
    property var rows: []
    width: root.width
    visible: rows.length > 0
    Label { shell: root.shell; text: devices.title; color: shell.theme.colors.muted; scaleBy: 0.9 }
    Repeater {
      model: devices.rows
      PickerRow {
        id: row
        required property var modelData
        shell: root.shell
        width: root.width
        implicitHeight: shell.skin.space.row
        glyph: devices.glyph
        title: modelData.label
        on: modelData.active
        Accessible.role: Accessible.RadioButton
        Accessible.checked: modelData.active
        onClicked: root.audio.choose(modelData.id)
        Glyph { visible: row.on; name: "check"; color: row.shell.theme.colors.accent; size: 14 }
      }
    }
  }
}
