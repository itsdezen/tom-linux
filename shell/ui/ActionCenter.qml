import QtQuick

// The Action Center: quick controls, what is playing, the session and
// notifications, with a page of its own for Wi-Fi, Bluetooth, sound and power.
// Escape goes back.
PanelScroller {
  id: root

  readonly property string page: shell.surfaces.page
  readonly property var pages: ({
    "wifi": { title: shell.i18n.t("shell.action_center.wifi", {}, "Wi-Fi"), settings: "network", body: wifi },
    "bluetooth": { title: shell.i18n.t("shell.action_center.bluetooth", {}, "Bluetooth"), settings: "bluetooth", body: bluetooth },
    "sound": { title: shell.i18n.t("shell.action_center.sound", {}, "Sound"), settings: "sound", body: sound },
    "power": { title: shell.i18n.t("shell.action_center.power", {}, "Power"), settings: "power", body: power }
  })

  header: titleRow
  onPageChanged: Qt.callLater(focusFirst)
  Component.onCompleted: focusFirst()
  Keys.onEscapePressed: shell.surfaces.back()

  Item {
    id: titleRow
    width: parent.width
    height: 32
    visible: root.page !== ""
    PanelButton { id: back; objectName: "back"; shell: root.shell; visible: root.shell.surfaces.nested; anchors.verticalCenter: parent.verticalCenter; idleColor: "transparent"; glyph: "back"; Accessible.name: root.shell.i18n.t("shell.common.back", {}, "Back"); onClicked: root.shell.surfaces.back() }
    Label {
      shell: root.shell
      anchors { left: back.visible ? back.right : parent.left; leftMargin: 4; verticalCenter: parent.verticalCenter }
      text: root.page ? root.pages[root.page].title : ""
      font.bold: true
      scaleBy: 1.15
    }
    Toggle {
      objectName: "page-toggle"
      shell: root.shell
      anchors { right: parent.right; verticalCenter: parent.verticalCenter }
      visible: root.page === "wifi" ? !!root.shell.network.wifi : root.page === "bluetooth" && root.shell.bluetooth.available
      on: root.page === "wifi" ? root.shell.network.wifiEnabled : root.shell.bluetooth.enabled
      Accessible.name: root.page ? root.pages[root.page].title : ""
      onClicked: if (root.page === "wifi") root.shell.network.toggleWifi(); else root.shell.bluetooth.toggle()
    }
  }
  Loader {
    width: parent.width
    sourceComponent: root.page ? root.pages[root.page].body : first
  }
  PickerRow {
    objectName: "advanced"
    shell: root.shell
    width: parent.width
    implicitHeight: shell.skin.space.row
    visible: root.page !== ""
    glyph: "settings"
    title: root.shell.i18n.t("shell.action_center.advanced", {}, "Advanced\u2026")
    Accessible.description: root.shell.i18n.t("shell.ui.opens_settings", {}, "Opens Settings")
    onClicked: {
      var target = root.pages[root.page].settings
      root.shell.surfaces.close()
      root.shell.settings.open(target)
    }
  }

  Component { id: wifi; WifiPicker { shell: root.shell } }
  Component { id: bluetooth; BluetoothPicker { shell: root.shell } }
  Component { id: sound; SoundPicker { shell: root.shell } }
  Component { id: power; PowerPicker { shell: root.shell } }
  Component {
    id: first
    Column {
      spacing: root.shell.skin.space.l
      QuickControls { shell: root.shell; width: parent.width }
      MediaControls { shell: root.shell; width: parent.width }
      SystemRow { shell: root.shell; width: parent.width }
      // Listed here only where they have no panel of their own.
      NotificationList { visible: root.shell.skin.layout.notifications.center !== "panel"; shell: root.shell; width: parent.width }
    }
  }
}
