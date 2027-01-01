import QtQuick
import "../ui"
import "../models/HelpModel.js" as Model

// One block of a topic: a paragraph, steps, points, shortcuts, a comparison, a
// command to copy, or a button that leads there.
Loader {
  id: root

  required property var shell
  required property var block
  // Shortcuts in use, from HelpModel.keys().
  required property var keys
  readonly property int gap: shell.theme.geometry.spacing

  sourceComponent: typeof block === "string" ? paragraph : block.steps || block.points ? list : block.keys ? shortcuts
    : block.compare ? compare : block.command ? command : button

  Component {
    id: paragraph
    Label {
      shell: root.shell
      text: Model.fill(root.block, root.keys, root.shell.i18n.t)
      wrapMode: Text.Wrap
      lineHeight: 1.15
    }
  }
  Component {
    id: list
    Column {
      spacing: root.gap / 2
      Repeater {
        model: root.block.steps || root.block.points
        Row {
          id: item
          required property string modelData
          required property int index
          Label { shell: root.shell; width: 24; text: root.block.steps ? (item.index + 1) + "." : "\u2022"; color: shell.theme.colors.muted }
          Label { shell: root.shell; width: root.width - 24; text: Model.fill(item.modelData, root.keys, root.shell.i18n.t); wrapMode: Text.Wrap; lineHeight: 1.15 }
        }
      }
    }
  }
  Component {
    id: shortcuts
    Column {
      spacing: root.gap / 2
      Repeater {
        model: root.block.keys
        Item {
          id: row
          required property string modelData
          readonly property string pressed: Model.key(root.keys, modelData)
          width: root.width
          height: visible ? cap.height : 0
          visible: pressed !== ""
          Label { shell: root.shell; anchors { left: parent.left; right: cap.left; verticalCenter: parent.verticalCenter } text: row.pressed ? root.keys[row.modelData].title : "" }
          KeyCap { id: cap; shell: root.shell; anchors.right: parent.right; keys: row.pressed }
        }
      }
    }
  }
  Component {
    id: compare
    Column {
      spacing: 2
      Line { cells: ["", root.shell.i18n.t("shell.help.block_mac", {}, "Mac"), root.shell.i18n.t("shell.help.block_windows", {}, "Windows"), root.shell.i18n.t("shell.help.block_tom", {}, "Tom")]; header: true }
      Repeater {
        model: root.block.compare
        Line {
          required property var modelData
          cells: [modelData.title, modelData.mac, modelData.windows, Model.key(root.keys, modelData.action) || "\u2013"]
        }
      }
    }
  }
  Component {
    id: command
    Rectangle {
      implicitHeight: Math.max(typed.implicitHeight + 16, 40)
      radius: root.shell.skin.radius.field
      color: root.shell.theme.colors.surface
      border.width: 1
      border.color: root.shell.theme.colors.border
      Label {
        id: typed
        shell: root.shell
        anchors { left: parent.left; right: copy.left; margins: root.shell.skin.space.l; verticalCenter: parent.verticalCenter }
        text: root.block.command
        font.family: shell.theme.typography.mono_family
        wrapMode: Text.WrapAnywhere
      }
      PanelButton {
        id: copy
        property bool done: false
        shell: root.shell
        anchors { right: parent.right; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
        label: done ? root.shell.i18n.t("shell.common.copied", {}, "Copied") : root.shell.i18n.t("shell.common.copy", {}, "Copy")
        Accessible.name: label + ", " + root.block.command
        onClicked: { root.shell.help.copy(root.block.command); done = true }
      }
    }
  }
  Component {
    id: button
    Item {
      implicitHeight: 30
      PanelButton {
        shell: root.shell
        objectName: root.block.label
        height: 30
        label: root.block.label
        onClicked: root.shell.actions.perform({ run: root.block.go })
      }
    }
  }

  component Line: Row {
    id: line
    property var cells: []
    property bool header: false
    Repeater {
      model: line.cells
      Label {
        required property string modelData
        required property int index
        shell: root.shell
        width: root.width / 4 - 4
        height: 28
        text: modelData
        color: line.header || index === 1 || index === 2 ? shell.theme.colors.muted : shell.theme.colors.foreground
        font.bold: line.header
        scaleBy: 0.92
      }
    }
  }
}
