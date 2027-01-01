import QtQuick
import "../models/StatusModel.js" as Status
import "../models/UiStateModel.js" as State

// Battery and power mode. Also used on the Power page of Settings.
Column {
  id: root

  required property var shell
  readonly property var controls: shell.controls
  readonly property var batteryText: State.power(root.shell.battery, root.shell.i18n.t)
  readonly property var modesState: State.powerModes(root.controls, root.shell.i18n.t)

  spacing: shell.theme.geometry.spacing

  PickerRow {
    shell: root.shell
    width: parent.width
    activeFocusOnTab: false
    glyph: root.shell.battery.present ? Status.batteryGlyph(root.shell.battery.level, root.shell.battery.charging) : "battery"
    title: root.batteryText.title
    detail: root.shell.battery.present
      ? Status.batteryLabel(root.shell.battery.level, root.shell.battery.charging, root.shell.battery.secondsLeft, root.shell.i18n.t) : root.batteryText.detail
  }
  StateNotice { objectName: "power-modes-state"; shell: root.shell; width: parent.width; state: root.modesState }
  Column {
    width: parent.width
    visible: root.controls.hasPowerMode
    Label { shell: root.shell; text: root.shell.i18n.t("shell.state.power_mode", {}, "Power mode"); color: shell.theme.colors.muted; scaleBy: 0.9 }
    Repeater {
      model: root.controls.powerModes
      PickerRow {
        id: row
        required property var modelData
        shell: root.shell
        width: root.width
        glyph: "gauge"
        title: modelData.title
        detail: modelData.detail
        on: modelData.id === root.controls.powerMode
        Accessible.role: Accessible.RadioButton
        Accessible.checked: on
        onClicked: root.controls.setPowerMode(modelData.id)
        Glyph { visible: row.on; name: "check"; color: row.shell.theme.colors.accent; size: 14 }
      }
    }
  }
}
