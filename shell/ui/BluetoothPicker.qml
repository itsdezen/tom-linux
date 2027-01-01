import QtQuick
import "../models/BluetoothModel.js" as Model
import "../models/UiStateModel.js" as State

// Bluetooth devices: connect, pair with their questions answered, remove. Also
// used on the Bluetooth page of Settings.
Column {
  id: root

  required property var shell
  readonly property var bluetooth: shell.bluetooth
  readonly property int gap: shell.theme.geometry.spacing
  // Rows look their device up by address; see WifiPicker.
  property var mine: []
  property var nearby: []
  readonly property var state: State.bluetooth(root.bluetooth, { mine: root.mine.length, nearby: root.nearby.length }, root.shell.i18n.t)
  function renew() {
    var next = [bluetooth.groups.mine, bluetooth.groups.nearby].map(function(group) { return group.map(function(device) { return device.address }) })
    if (JSON.stringify(next[0]) !== JSON.stringify(mine)) mine = next[0]
    if (JSON.stringify(next[1]) !== JSON.stringify(nearby)) nearby = next[1]
  }

  spacing: gap

  Connections { target: root.bluetooth; function onGroupsChanged() { root.renew() } }
  Component.onCompleted: { renew(); bluetooth.watch(true) }
  Component.onDestruction: { bluetooth.watch(false); bluetooth.problem = "" }

  StateNotice {
    objectName: "bluetooth-state"
    shell: root.shell
    width: parent.width
    state: root.state.kind === "unavailable" ? root.state : State.ready()
  }
  Notice { objectName: "bluetooth-problem"; shell: root.shell; width: parent.width; problem: true; text: root.bluetooth.problem }

  Loader {
    width: parent.width
    active: !!root.bluetooth.task && root.bluetooth.task.kind === "pair"
    visible: active
    sourceComponent: Column {
      id: guide

      readonly property var request: root.bluetooth.request
      readonly property bool text: Model.needsText(request)
      property string wrong: ""
      function submit() { wrong = root.bluetooth.answer(true, code.text) }
      spacing: root.gap

      // Once the views below follow the request.
      onRequestChanged: Qt.callLater(ready)
      function ready() {
        wrong = ""
        code.text = ""
        if (text) code.take()
        else if (request && request.kind !== "show") yes.forceActiveFocus()
      }

      Label {
        shell: root.shell
        width: parent.width
        text: root.shell.i18n.t("shell.bluetooth.pairing_with", { name: root.bluetooth.task.name }, "Pairing with \u201c" + root.bluetooth.task.name + "\u201d")
        font.bold: true
      }
      Notice { objectName: "pairing-question"; shell: root.shell; width: parent.width; text: root.bluetooth.question || root.shell.i18n.t("shell.state.waiting_device", {}, "Waiting for the device\u2026") }
      Label {
        shell: root.shell
        anchors.horizontalCenter: parent.horizontalCenter
        visible: text !== ""
        text: guide.request ? guide.request.code : ""
        font.family: shell.theme.typography.mono_family
        font.letterSpacing: 4
        scaleBy: 2
      }
      SecretField { id: code; shell: root.shell; width: parent.width; visible: guide.text; secret: false; name: "pairing-code"; placeholder: root.shell.i18n.t("shell.bluetooth.code", {}, "Code"); onAccepted: guide.submit() }
      Notice { shell: root.shell; width: parent.width; problem: true; text: guide.wrong }
      Row {
        anchors.right: parent.right
        spacing: root.gap
        PanelButton {
          shell: root.shell
          label: guide.request && guide.request.kind === "confirm"
            ? root.shell.i18n.t("shell.bluetooth.no", {}, "No")
            : root.shell.i18n.t("shell.common.cancel", {}, "Cancel")
          onClicked: if (guide.request && guide.request.kind !== "show") root.bluetooth.answer(false, ""); else root.bluetooth.cancel()
        }
        PanelButton {
          id: yes
          shell: root.shell
          primary: true
          visible: !!guide.request && guide.request.kind !== "show"
          label: guide.request && guide.request.kind === "confirm"
            ? root.shell.i18n.t("shell.bluetooth.yes", {}, "Yes")
            : guide.text ? root.shell.i18n.t("shell.bluetooth.pair", {}, "Pair")
            : root.shell.i18n.t("shell.ui.allow", {}, "Allow")
          onClicked: guide.submit()
        }
      }
    }
  }

  Column {
    width: parent.width
    visible: root.bluetooth.enabled && !(root.bluetooth.task && root.bluetooth.task.kind === "pair")

    Repeater {
      model: root.mine
      Device {
        id: own
        required property string modelData
        address: modelData
        PanelButton { shell: root.shell; visible: own.device.connected && Model.isAudio(own.device); glyph: "volume"; Accessible.name: root.shell.i18n.t("shell.bluetooth.choose_output", {}, "Choose the sound output"); onClicked: root.shell.surfaces.open("sound", root.shell.surfaces.screen) }
        PanelButton { shell: root.shell; visible: own.device.connected; label: root.shell.i18n.t("shell.bluetooth.disconnect", {}, "Disconnect"); onClicked: root.bluetooth.choose(own.address) }
        RemoveButton { shell: root.shell; what: own.device.name; verb: root.shell.i18n.t("shell.common.remove", {}, "Remove"); onConfirmed: root.bluetooth.forget(own.address) }
      }
    }
    Label { shell: root.shell; visible: root.nearby.length > 0; height: 30; text: root.shell.i18n.t("shell.bluetooth.new_devices", {}, "New devices"); color: shell.theme.colors.muted; scaleBy: 0.9 }
    Repeater {
      model: root.nearby
      Device {
        required property string modelData
        address: modelData
      }
    }
    StateNotice {
      objectName: "bluetooth-list-state"
      shell: root.shell
      width: parent.width
      state: root.state.kind === "loading" || root.state.kind === "empty" ? root.state : State.ready()
    }
    Notice {
      shell: root.shell
      width: parent.width
      text: root.shell.i18n.t("shell.state.bluetooth_hint", {}, "Put the device in pairing mode, usually by holding its power or Bluetooth button until a light flashes.")
    }
  }

  component Device: PickerRow {
    property string address
    readonly property var device: root.bluetooth.devices.find(function(item) { return item.address === address })
      || ({ name: "", icon: "", connected: false, paired: false, busy: false, battery: -1 })
    shell: root.shell
    width: root.width
    glyph: Model.glyph(device)
    title: device.name
    detail: Model.detail(device, root.shell.i18n.t)
    on: device.connected
    // Disconnecting has its own button: a stray click should not do it.
    onClicked: if (!device.connected) root.bluetooth.choose(address)
  }
}
