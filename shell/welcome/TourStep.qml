import QtQuick
import "../ui"
import "../settings"
import "../models/HelpModel.js" as Help
import "../models/WelcomeModel.js" as Model

// Four things to try, ticked off once done, and a few more keys.
Column {
  id: root

  required property var shell
  readonly property var welcome: shell.welcome
  readonly property var tasks: Model.tasks(shell.i18n.t)
  readonly property var keys: Help.keys(shell.shortcuts.localized)
  readonly property int gap: shell.theme.geometry.spacing

  spacing: gap * 2

  Group {
    shell: root.shell
    width: root.width
    Repeater {
      model: root.tasks
      Item {
        id: task
        required property var modelData
        required property int index
        readonly property bool done: root.welcome.wasTried(modelData.surface)
        width: root.width
        height: Math.max(60, texts.implicitHeight + 24)
        Accessible.role: Accessible.ListItem
        Accessible.name: modelData.title + (done ? shell.i18n.t("shell.welcome.done_suffix", {}, ", done") : "")

        Rectangle { visible: task.index > 0; width: parent.width; height: 1; color: root.shell.theme.colors.border }
        Rectangle {
          id: tick
          anchors { left: parent.left; leftMargin: shell.skin.space.l; verticalCenter: parent.verticalCenter }
          width: 24
          height: 24
          radius: height / 2
          color: task.done ? root.shell.theme.colors.accent : "transparent"
          border.width: task.done ? 0 : 1
          border.color: root.shell.theme.colors.muted
          Glyph { anchors.centerIn: parent; visible: task.done; name: "check"; size: 14; color: root.shell.theme.colors.accent_foreground }
        }
        Column {
          id: texts
          anchors { left: tick.right; leftMargin: shell.skin.space.l; right: cap.left; rightMargin: root.gap; verticalCenter: parent.verticalCenter }
          Label { shell: root.shell; width: parent.width; text: task.modelData.title; wrapMode: Text.Wrap }
          Label { shell: root.shell; width: parent.width; text: task.modelData.detail; color: shell.theme.colors.muted; wrapMode: Text.Wrap; scaleBy: 0.88 }
        }
        KeyCap { id: cap; shell: root.shell; anchors { right: show.left; rightMargin: root.gap * 1.5; verticalCenter: parent.verticalCenter } keys: Help.key(root.keys, task.modelData.action) }
        PanelButton {
          id: show
          objectName: "show-" + task.modelData.surface
          shell: root.shell
          anchors { right: parent.right; rightMargin: shell.skin.space.l; verticalCenter: parent.verticalCenter }
          label: shell.i18n.t("shell.welcome.try_show_me", {}, "Show me")
          Accessible.name: shell.i18n.t("shell.welcome.try_show_me_title", { title: task.modelData.title }, "Show me: " + task.modelData.title)
          onClicked: root.shell.surfaces.open(task.modelData.surface, null)
        }
      }
    }
  }

  Label { shell: root.shell; text: shell.i18n.t("shell.welcome.good_to_know", {}, "Good to know"); font.bold: true; scaleBy: 0.95 }
  Grid {
    width: parent.width
    columns: 2
    columnSpacing: root.gap * 4
    rowSpacing: root.gap
    Repeater {
      model: Model.KEYS.filter(function(id) { return Help.key(root.keys, id) !== "" })
      Item {
        required property string modelData
        width: (root.width - root.gap * 4) / 2
        height: Math.max(more.height, title.implicitHeight)
        Label { id: title; shell: root.shell; anchors { left: parent.left; right: more.left; rightMargin: 4; verticalCenter: parent.verticalCenter } text: root.keys[parent.modelData].title; wrapMode: Text.Wrap }
        KeyCap { id: more; shell: root.shell; anchors { right: parent.right; verticalCenter: parent.verticalCenter } keys: Help.key(root.keys, parent.modelData) }
      }
    }
  }
}
