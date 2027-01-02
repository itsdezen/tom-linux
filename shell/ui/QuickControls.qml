import QtQuick
import "../models/StatusModel.js" as Status

// The first page of the Action Center: switches that say what state they are
// in, brightness and sound. What the computer does not have is left out.
Column {
  id: root

  required property var shell
  readonly property int gap: shell.theme.geometry.spacing

  spacing: shell.skin.space.m

  Grid {
    columns: 2
    spacing: root.gap
    readonly property real cell: (root.width - spacing) / 2

    Tile {
      visible: root.shell.network.available
      width: parent.cell
      readonly property var network: root.shell.network
      glyph: Status.networkGlyph(network.kind, network.strength)
      title: network.wifi ? root.shell.i18n.t("shell.action_center.wifi", {}, "Wi-Fi") : root.shell.i18n.t("shell.settings.status_network", {}, "Network")
      detail: network.wifi && !network.wifiEnabled ? (network.kind === "wired" ? root.shell.i18n.t("shell.ui.off_cable", {}, "Off, using a cable") : root.shell.i18n.t("shell.ui.off", {}, "Off")) : Status.networkLabel(network.kind, network.name, root.shell.i18n.t)
      on: network.wifi ? network.wifiEnabled : network.kind !== "none"
      switches: !!network.wifi
      page: "wifi"
      onClicked: if (network.wifi) network.toggleWifi(); else more()
    }
    Tile {
      visible: root.shell.bluetooth.available
      width: parent.cell
      readonly property var connected: root.shell.bluetooth.connected
      glyph: "bluetooth"
      title: root.shell.i18n.t("shell.action_center.bluetooth", {}, "Bluetooth")
      detail: !root.shell.bluetooth.enabled ? root.shell.i18n.t("shell.ui.off", {}, "Off") : connected.length === 1 ? connected[0].name : connected.length > 1 ? root.shell.i18n.t("shell.ui.devices", { count: connected.length }, connected.length + " devices") : root.shell.i18n.t("shell.ui.on", {}, "On")
      on: root.shell.bluetooth.enabled
      page: "bluetooth"
      onClicked: root.shell.bluetooth.toggle()
    }
    Tile {
      visible: root.shell.controls.hasRadios
      width: parent.cell
      glyph: "airplane"
      title: root.shell.i18n.t("shell.action_center.airplane", {}, "Airplane Mode")
      detail: on ? root.shell.i18n.t("shell.ui.on", {}, "On") : root.shell.i18n.t("shell.ui.off", {}, "Off")
      on: root.shell.controls.airplane
      onClicked: root.shell.controls.toggleAirplane()
    }
    Tile {
      width: parent.cell
      glyph: root.shell.notifications.doNotDisturb ? "bell-off" : "bell"
      title: root.shell.i18n.t("shell.action_center.do_not_disturb", {}, "Do Not Disturb")
      detail: on ? root.shell.i18n.t("shell.ui.on", {}, "On") : root.shell.i18n.t("shell.ui.off", {}, "Off")
      on: root.shell.notifications.doNotDisturb
      onClicked: root.shell.notifications.setDoNotDisturb(!root.shell.notifications.doNotDisturb)
    }
    Tile {
      visible: root.shell.controls.hasNightLight
      width: parent.cell
      glyph: "moon"
      title: root.shell.i18n.t("shell.action_center.night_light", {}, "Night Light")
      detail: on ? root.shell.i18n.t("shell.ui.on", {}, "On") : root.shell.i18n.t("shell.ui.off", {}, "Off")
      on: root.shell.controls.nightLight
      onClicked: root.shell.controls.toggleNightLight()
    }
    Tile {
      width: parent.cell
      glyph: "palette"
      title: root.shell.i18n.t("shell.action_center.dark", {}, "Dark Mode")
      detail: on ? root.shell.i18n.t("shell.ui.on", {}, "On") : root.shell.i18n.t("shell.ui.off", {}, "Off")
      on: root.shell.controls.dark
      onClicked: root.shell.controls.toggleDark()
    }
    Tile {
      objectName: "tile-input-source"
      width: parent.cell
      glyph: root.shell.inputSources.glyph
      short: root.shell.inputSources.short
      filledBadge: root.shell.inputSources.filled
      title: root.shell.i18n.t("shell.action_center.input_source", {}, "Input Sources")
      detail: root.shell.inputSources.label
      switches: false
      onClicked: root.shell.inputSources.next()
    }
    Tile {
      visible: root.shell.capture.programs.indexOf("wf-recorder") >= 0
      width: parent.cell
      glyph: on ? "stop" : "record"
      title: root.shell.i18n.t("shell.action_center.recording", {}, "Screen Recording")
      detail: on ? root.shell.i18n.t("shell.ui.on", {}, "On") : root.shell.i18n.t("shell.ui.off", {}, "Off")
      on: root.shell.capture.recording
      // Closed first, so that the panel is not in the picture.
      onClicked: { var stop = on; root.shell.surfaces.close(); root.shell.capture.run(stop ? "stop" : "record-screen") }
    }
    Tile {
      visible: root.shell.controls.hasPowerMode || root.shell.battery.present
      width: parent.cell
      glyph: root.shell.battery.present ? Status.batteryGlyph(root.shell.battery.level, root.shell.battery.charging) : "gauge"
      title: root.shell.battery.present ? root.shell.i18n.t("shell.ui.battery_percent", { percent: Status.percent(root.shell.battery.level) }, "Battery " + Status.percent(root.shell.battery.level) + "%") : root.shell.i18n.t("shell.action_center.power", {}, "Power")
      detail: root.shell.controls.hasPowerMode ? root.shell.controls.powerModeName : root.shell.battery.charging ? root.shell.i18n.t("shell.ui.charging", {}, "Charging") : root.shell.i18n.t("shell.ui.in_use", {}, "In use")
      switches: false
      page: "power"
      onClicked: more()
    }
  }

  LevelRow {
    shell: root.shell
    width: parent.width
    visible: root.shell.controls.hasBrightness
    glyph: "sun"
    title: root.shell.i18n.t("shell.action_center.brightness", {}, "Brightness")
    value: root.shell.controls.brightness
    onRequested: function(value) { root.shell.controls.setBrightness(value) }
  }
  Item {
    width: parent.width
    height: 32
    visible: root.shell.audio.available
    LevelRow {
      shell: root.shell
      anchors { left: parent.left; right: soundPage.left; rightMargin: 4 }
      glyph: Status.volumeGlyph(root.shell.audio.volume, root.shell.audio.muted)
      title: root.shell.i18n.t("shell.action_center.volume", {}, "Volume")
      toggleName: root.shell.audio.muted ? root.shell.i18n.t("shell.ui.unmute", {}, "Unmute") : root.shell.i18n.t("shell.ui.mute", {}, "Mute")
      value: root.shell.audio.volume
      onToggled: root.shell.audio.toggleMuted()
      onRequested: function(value) { root.shell.audio.setVolume(value) }
    }
    PanelButton { id: soundPage; objectName: "more-sound"; shell: root.shell; anchors.right: parent.right; idleColor: "transparent"; glyph: "forward"; Accessible.name: root.shell.i18n.t("shell.ui.sound_devices", {}, "Sound devices"); onClicked: root.shell.surfaces.open("sound", null) }
  }
  LevelRow {
    shell: root.shell
    width: parent.width - soundPage.width - 4
    visible: root.shell.audio.inputAvailable
    glyph: "microphone"
    off: root.shell.audio.inputMuted
    title: root.shell.i18n.t("shell.action_center.microphone", {}, "Microphone volume")
    toggleName: root.shell.audio.inputMuted ? root.shell.i18n.t("shell.ui.mic_on", {}, "Turn the microphone on") : root.shell.i18n.t("shell.ui.mic_off", {}, "Turn the microphone off")
    value: root.shell.audio.inputVolume
    onToggled: root.shell.audio.toggleInputMuted()
    onRequested: function(value) { root.shell.audio.setInputVolume(value) }
  }

  // A click switches; the arrow at the end opens the page behind the tile.
  component Tile: Pressable {
    id: tile
    property string glyph
    property string short: ""
    property bool filledBadge: true
    property string title
    property string detail
    property string page: ""
    property bool on: false
    property bool switches: true
    function more() { shell.surfaces.open(page, null) }

    shell: root.shell
    objectName: "tile-" + title
    // Larger text gets a second line for the name instead of being cut.
    readonly property real enlarged: Math.max(1, shell.theme.typography.ui_size / 11)
    height: Math.round(56 * enlarged)
    radius: shell.skin.radius.card
    idleColor: Qt.alpha(shell.theme.colors.foreground, 0.06)
    activeFocusOnTab: true
    Accessible.role: switches ? Accessible.CheckBox : Accessible.Button
    Accessible.checked: on
    Accessible.name: title + ", " + detail

    Rectangle {
      id: badge
      anchors { left: parent.left; leftMargin: shell.skin.space.m; verticalCenter: parent.verticalCenter }
      width: 32
      height: 32
      radius: height / 2
      color: tile.short !== "" ? "transparent" : tile.on ? tile.shell.theme.colors.accent : tile.shell.theme.colors.border
      Glyph {
        visible: tile.short === ""
        anchors.centerIn: parent
        name: tile.glyph
        color: tile.on ? tile.shell.theme.colors.accent_foreground : tile.shell.theme.colors.foreground
      }
      InputSourceBadge {
        visible: tile.short !== ""
        anchors.centerIn: parent
        shell: tile.shell
        short: tile.short
        filled: tile.filledBadge
        scale: 1.35
      }
    }
    Column {
      anchors { left: badge.right; leftMargin: 8; right: arrow.visible ? arrow.left : parent.right; rightMargin: arrow.visible ? 0 : root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
      Label { shell: root.shell; width: parent.width; text: tile.title; font.bold: true; scaleBy: 0.9; wrapMode: Text.Wrap; maximumLineCount: tile.enlarged > 1.1 ? 2 : 1 }
      Label { shell: root.shell; width: parent.width; text: tile.detail; color: shell.theme.colors.muted; scaleBy: 0.85 }
    }
    PanelButton {
      id: arrow
      objectName: "more-" + tile.page
      shell: root.shell
      anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
      width: 24
      height: 40
      visible: tile.page !== ""
      idleColor: "transparent"
      glyph: "forward"
      Accessible.name: tile.shell.i18n.t("shell.ui.options_for", { title: tile.title }, tile.title + " options")
      onClicked: tile.more()
    }
  }
}
