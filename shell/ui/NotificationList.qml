import QtQuick
import "../models/UiStateModel.js" as State

// The notification history, grouped by app.
Column {
  id: root

  required property var shell
  readonly property var notifications: shell.notifications
  readonly property var state: State.notifications(root.notifications.count, root.shell.i18n.t)

  // For a panel without the switches of the Action Center.
  property bool quietSwitch: false

  spacing: shell.theme.geometry.spacing

  Item {
    width: root.width
    height: shell.skin.space.control
    Label {
      shell: root.shell
      anchors.verticalCenter: parent.verticalCenter
      text: root.shell.i18n.t("shell.ui.notifications", {}, "Notifications")
      font.bold: true
    }
    PanelButton {
      id: quiet
      objectName: "do-not-disturb"
      shell: root.shell
      visible: root.quietSwitch
      anchors { right: parent.right; verticalCenter: parent.verticalCenter }
      readonly property bool on: root.notifications.doNotDisturb
      glyph: on ? "bell-off" : "bell"
      idleColor: on ? shell.theme.colors.accent : Qt.alpha(shell.theme.colors.foreground, 0.08)
      tint: on ? shell.theme.colors.accent_foreground : shell.theme.colors.foreground
      Accessible.role: Accessible.CheckBox
      Accessible.checked: on
      Accessible.name: root.shell.i18n.t("shell.action_center.do_not_disturb", {}, "Do Not Disturb")
      onClicked: root.notifications.setDoNotDisturb(!on)
    }
    PanelButton {
      objectName: "clear-all"
      shell: root.shell
      visible: root.notifications.count > 0
      anchors { right: quiet.visible ? quiet.left : parent.right; rightMargin: quiet.visible ? shell.skin.space.s : 0; verticalCenter: parent.verticalCenter }
      label: root.shell.i18n.t("shell.ui.clear_all", {}, "Clear all")
      onClicked: root.notifications.clear()
    }
  }

  StateNotice { objectName: "notifications-state"; shell: root.shell; width: root.width; state: root.state }

  Repeater {
    model: root.notifications.groups
    Column {
      id: group
      required property var modelData
      width: root.width
      spacing: root.shell.skin.space.s

      // One notification says itself where it is from.
      Item {
        width: parent.width
        height: 28
        visible: group.modelData.rows.length > 1
        Label { shell: root.shell; anchors.verticalCenter: parent.verticalCenter; text: group.modelData.app + " (" + group.modelData.rows.length + ")"; color: shell.theme.colors.muted; scaleBy: 0.9 }
        PanelButton { shell: root.shell; anchors { right: parent.right; verticalCenter: parent.verticalCenter } implicitHeight: 28; padding: shell.skin.space.m; label: root.shell.i18n.t("shell.ui.clear", {}, "Clear"); Accessible.name: root.shell.i18n.t("shell.ui.clear", {}, "Clear") + " " + group.modelData.app; onClicked: root.notifications.clearGroup(group.modelData.app) }
      }
      Repeater {
        model: group.modelData.rows
        NotificationCard {
          required property var modelData
          shell: root.shell
          floating: false
          radius: shell.skin.radius.card
          width: group.width
          item: modelData.item
          onClosed: item.dismiss()
        }
      }
    }
  }
}
