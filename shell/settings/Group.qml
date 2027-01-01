import QtQuick

// The box around the rows that belong together.
Rectangle {
  required property var shell
  default property alias rows: column.data

  height: column.implicitHeight
  radius: shell.skin.radius.card
  color: shell.theme.colors.surface
  border.width: 0

  Column { id: column; width: parent.width }
}
