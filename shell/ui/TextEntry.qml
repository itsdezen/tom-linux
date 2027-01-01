import QtQuick

// A one-line text field. Enter or leaving the field asks for the change;
// Escape puts the current value back.
Rectangle {
  id: root

  required property var shell
  property string value
  property string placeholder
  // What a screen reader calls it.
  property string label: placeholder
  property alias name: input.objectName

  signal requested(string text)

  implicitWidth: 220
  implicitHeight: shell.skin.space.control
  radius: shell.skin.radius.field
  color: Qt.alpha(shell.theme.colors.foreground, shell.theme.mode === "light" ? 0.06 : 0.08)
  border.width: input.activeFocus ? 1 : 0
  border.color: shell.theme.colors.accent

  onValueChanged: input.text = value

  TextInput {
    id: input
    anchors { left: parent.left; right: parent.right; margins: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
    activeFocusOnTab: true
    clip: true
    Accessible.role: Accessible.EditableText
    Accessible.name: root.label
    text: root.value
    color: root.shell.theme.colors.foreground
    selectionColor: root.shell.theme.colors.selection
    selectedTextColor: root.shell.theme.colors.selection_foreground
    font.family: root.shell.theme.typography.ui_family
    font.pointSize: root.shell.theme.typography.ui_size
    onEditingFinished: if (text !== root.value) root.requested(text)
    Keys.onEscapePressed: text = root.value

    Label {
      shell: root.shell
      anchors.verticalCenter: parent.verticalCenter
      visible: input.text === ""
      text: root.placeholder
      color: root.shell.theme.colors.muted
    }
  }
}
