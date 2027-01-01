import QtQuick
import Quickshell.Wayland
import Quickshell.Widgets

// A picture of a window, or its icon where there is none (yet).
ClippingRectangle {
  id: root

  required property var shell
  // See WindowModel.js.
  required property var window
  // Whether it moves along. Where the CPU draws, pictures always stand still.
  property bool live: false

  color: shell.theme.colors.surface
  radius: shell.skin.radius.card

  ScreencopyView {
    id: picture
    anchors.centerIn: parent
    captureSource: root.window ? root.window.handle : null
    live: root.live && !root.shell.skin.plain
    constraintSize: Qt.size(root.width, root.height)
  }
  AppIcon {
    anchors.centerIn: parent
    visible: !picture.hasContent
    shell: root.shell
    size: Math.min(64, root.height / 2)
    icon: root.window ? root.window.icon : ""
    name: root.window ? root.window.name : ""
  }
}
