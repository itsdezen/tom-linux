import QtQuick

// One of a few choices, all in sight. The arrow keys walk through them, Space
// and Enter choose.
FittingFlow {
  id: root

  required property var shell
  // [{ value, label }]
  property var options: []
  property var value
  // The objectName of each is this and its value.
  property string prefix
  property color idleColor: Qt.alpha(shell.theme.colors.foreground, 0.08)

  signal chosen(var value)

  spacing: shell.skin.space.s
  Accessible.role: Accessible.Grouping

  function walk(index, step) {
    var next = buttons.itemAt(index + step)
    if (next) next.forceActiveFocus()
  }

  Repeater {
    id: buttons
    model: root.options
    StatusButton {
      required property var modelData
      required property int index
      shell: root.shell
      height: shell.skin.space.control
      padding: shell.skin.space.m
      objectName: root.prefix + modelData.value
      idleColor: root.idleColor
      highlighted: modelData.value === root.value
      tint: highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
      label: modelData.label
      activeFocusOnTab: true
      Accessible.role: Accessible.RadioButton
      Accessible.checked: highlighted
      Keys.onLeftPressed: root.walk(index, -1)
      Keys.onRightPressed: root.walk(index, 1)
      onClicked: if (!highlighted) root.chosen(modelData.value)
    }
  }
}
