import QtQuick

// What a switch or a slider is moved by: light in every theme.
Rectangle {
  required property var shell
  property bool focused: false
  readonly property bool dark: shell.theme.mode === "dark"

  height: width
  radius: height / 2
  color: dark ? shell.theme.colors.foreground : shell.theme.colors.surface_raised
  border.width: focused ? 2 : 1
  border.color: focused ? shell.theme.colors.accent : Qt.alpha(dark ? shell.theme.colors.background : shell.theme.colors.foreground, 0.25)
}
