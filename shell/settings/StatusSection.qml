import QtQuick
import "../ui"

// Live controls and facts on the pages whose state is in the system, not in a
// file. The pickers are those of the Action Center.
Rectangle {
  id: root

  required property var shell
  required property string page
  readonly property var parts: ({ sound: sound, network: network, bluetooth: bluetooth, power: power })

  visible: !!parts[page]
  height: visible ? content.height + shell.skin.space.l * 2 : 0
  radius: shell.skin.radius.card
  color: shell.theme.colors.surface
  border.width: shell.theme.geometry.border_width
  border.color: shell.theme.colors.border

  Loader {
    id: content
    anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.shell.skin.space.l }
    sourceComponent: root.parts[root.page] || null
  }

  component Line: Item {
    default property alias control: holder.data
    property string title
    property string detail
    width: parent ? parent.width : 0
    height: root.shell.skin.space.row
    Label { id: lineTitle; shell: root.shell; anchors.verticalCenter: parent.verticalCenter; text: parent.title }
    Label {
      shell: root.shell
      anchors { left: lineTitle.right; leftMargin: 12; right: holder.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
      horizontalAlignment: Text.AlignRight
      text: parent.detail
      color: shell.theme.colors.muted
    }
    Row { id: holder; anchors { right: parent.right; verticalCenter: parent.verticalCenter } }
  }

  Component { id: sound; SoundPicker { shell: root.shell } }
  Component {
    id: network
    Column {
      spacing: 8
      Line {
        visible: !!root.shell.network.wifi
        title: root.shell.i18n.t("shell.settings.status_wifi", {}, "Wi-Fi")
        Toggle { shell: root.shell; on: root.shell.network.wifiEnabled; Accessible.name: root.shell.i18n.t("shell.action_center.wifi", {}, "Wi-Fi"); onClicked: root.shell.network.toggleWifi() }
      }
      WifiPicker { shell: root.shell; width: parent.width }
    }
  }
  Component {
    id: bluetooth
    Column {
      spacing: 8
      Line {
        visible: root.shell.bluetooth.available
        title: root.shell.i18n.t("shell.settings.status_bluetooth", {}, "Bluetooth")
        Toggle { shell: root.shell; on: root.shell.bluetooth.enabled; Accessible.name: root.shell.i18n.t("shell.action_center.bluetooth", {}, "Bluetooth"); onClicked: root.shell.bluetooth.toggle() }
      }
      BluetoothPicker { shell: root.shell; width: parent.width }
    }
  }
  Component { id: power; PowerPicker { shell: root.shell } }
}
