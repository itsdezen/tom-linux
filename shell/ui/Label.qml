import QtQuick

// Text in the theme's font and color. Always plain text: most of what the
// shell shows comes from other programs.
Text {
  required property var shell
  // Relative to the theme's UI size.
  property real scaleBy: 1

  color: shell.theme.colors.foreground
  font.family: shell.theme.typography.ui_family
  font.pointSize: shell.theme.typography.ui_size * scaleBy
  textFormat: Text.PlainText
  elide: Text.ElideRight
  verticalAlignment: Text.AlignVCenter
}
