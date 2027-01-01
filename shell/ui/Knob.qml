import QtQuick

// What a switch or a slider is moved by: light in every theme.
Rectangle {
  required property var shell
  property bool focused: false
  readonly property bool dark: shell.theme.mode === "dark"

  height: width
  radius: height / 2
  color: dark ? shell.theme.colors.foreground : shell.theme.colors.surface_raised
  border.width: focused ? 1 : 0
  border.color: shell.theme.colors.accent
}
