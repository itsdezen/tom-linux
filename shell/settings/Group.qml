import QtQuick

// The rounded inset card around rows that belong together. No border; rows
// separate with a hairline inside the card.
Rectangle {
  required property var shell
  default property alias rows: column.data

  height: column.implicitHeight
  radius: shell.skin.radius.card
  color: shell.theme.colors.surface
  border.width: 0
  clip: true

  Column { id: column; width: parent.width }
}
