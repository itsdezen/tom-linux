import QtQuick

// How far something is, from 0 to 1. Only shows it; Slider.qml can be moved.
Rectangle {
  id: root

  required property var shell
  property real value: 0
  property color tint: shell.theme.colors.accent

  implicitHeight: 6
  radius: shell.skin.pill(height)
  color: shell.theme.colors.border
  Accessible.role: Accessible.ProgressBar

  Rectangle {
    height: parent.height
    width: parent.width * Math.min(Math.max(root.value, 0), 1)
    radius: root.shell.skin.pill(height)
    color: root.tint
    Behavior on width { NumberAnimation { duration: root.shell.skin.motion.fast } }
  }
}
