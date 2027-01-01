import QtQuick
import "../ui"
import "../models/ShortcutEditorModel.js" as Model
import "../models/ShortcutModel.js" as ShortcutModel

// One action: its name, its shortcuts as buttons, one to add another, and a
// reset if the user changed it.
Item {
  id: root

  required property var shell
  property var action: ({ id: "", title: "", shortcuts: [], default: [], lost: [], place: null, fixed: null })
  property bool divided: false
  readonly property var editor: shell.shortcutEditor
  readonly property int pad: shell.skin.space.l

  signal moved(int step)

  function focusFirst() {
    var first = keys.children.filter(function(item) { return item.visible && item.activeFocusOnTab })[0]
    if (first) first.forceActiveFocus()
  }

  implicitHeight: Math.max(words.implicitHeight, keys.height) + 20
  height: implicitHeight
  Keys.onUpPressed: moved(-1)
  Keys.onDownPressed: moved(1)

  Rectangle {
    visible: root.divided
    x: root.pad
    width: parent.width - root.pad * 2
    height: 1
    color: root.shell.theme.colors.border
  }

  Column {
    id: words
    anchors { left: parent.left; leftMargin: root.pad; right: keys.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
    Label { shell: root.shell; width: parent.width; text: root.action.title; wrapMode: Text.Wrap }
    Label {
      shell: root.shell
      width: parent.width
      visible: text !== ""
      text: Model.note(root.action, root.shell.i18n.t)
      color: shell.theme.colors.muted
      wrapMode: Text.Wrap
      scaleBy: 0.88
    }
  }

  FittingFlow {
    id: keys
    anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
    width: Math.min(natural, root.width * 0.6)
    spacing: 4

    Repeater {
      model: root.action.shortcuts
      Pressable {
        id: key
        required property string modelData
        readonly property string words: ShortcutModel.keysText(modelData, root.shell.i18n.t)
        shell: root.shell
        objectName: root.action.id + "=" + modelData
        width: label.implicitWidth + (cross.visible ? 34 : 16)
        height: 28
        idleColor: root.action.fixed ? "transparent" : shell.theme.colors.background
        enabled: !root.action.fixed
        activeFocusOnTab: enabled
        Accessible.name: root.shell.i18n.t("shell.settings.replace_action", { keys: words, title: root.action.title }, "Replace " + words + ", " + root.action.title)
        Accessible.description: root.shell.i18n.t("shell.settings.delete_removes", {}, "Delete removes it")
        onClicked: root.editor.record(root.action.id, modelData)
        Keys.onDeletePressed: root.editor.remove(root.action.id, modelData)
        Label {
          id: label
          shell: root.shell
          anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
          text: key.words
          color: root.action.fixed ? shell.theme.colors.muted : shell.theme.colors.foreground
        }
        StatusButton {
          id: cross
          shell: root.shell
          objectName: "remove " + key.objectName
          anchors { right: parent.right; rightMargin: 2; verticalCenter: parent.verticalCenter }
          visible: !root.action.fixed
          width: 22
          height: 22
          glyph: "close"
          tint: shell.theme.colors.muted
          Accessible.name: root.shell.i18n.t("shell.settings.remove_action", { keys: key.words, title: root.action.title }, "Remove " + key.words + ", " + root.action.title)
          onClicked: root.editor.remove(root.action.id, key.modelData)
        }
      }
    }
    StatusButton {
      shell: root.shell
      objectName: "add " + root.action.id
      visible: !root.action.fixed
      width: 28
      height: 28
      glyph: "plus"
      activeFocusOnTab: true
      Accessible.name: root.shell.i18n.t("shell.settings.add_shortcut", { title: root.action.title }, "Add a shortcut, " + root.action.title)
      onClicked: root.editor.record(root.action.id, "")
    }
    StatusButton {
      shell: root.shell
      objectName: "reset " + root.action.id
      visible: !!root.action.place && !root.action.fixed
      width: 28
      height: 28
      glyph: "reset"
      tint: shell.theme.colors.muted
      activeFocusOnTab: true
      Accessible.name: root.shell.i18n.t("shell.settings.reset_action", { title: root.action.title }, "Reset, " + root.action.title)
      onClicked: root.editor.reset(root.action.id)
    }
  }
}
