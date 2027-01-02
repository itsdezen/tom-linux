import QtQuick

// The compact menu-bar badge for an input source: a filled rounded square for
// keyboard layouts, an outlined one for input engines, with a short code.
Item {
  id: root

  required property var shell
  property string short: ""
  // Keyboard layouts fill the badge; input engines outline it.
  property bool filled: true

  objectName: "input-source-badge"
  // One consistent badge height, a square for one-letter layouts and a
  // rectangle with equal side padding for two-letter codes.
  readonly property real sidePadding: 5
  implicitWidth: short.length <= 1 ? implicitHeight : Math.max(implicitHeight, Math.ceil(label.implicitWidth) + sidePadding * 2)
  implicitHeight: 18

  Rectangle {
    objectName: "input-source-badge-shape"
    anchors.fill: parent
    radius: Math.min(root.shell.skin.radius.badge, root.height * 0.28)
    color: root.filled ? root.shell.theme.colors.foreground : "transparent"
    border.width: root.filled ? 0 : 1.5
    border.color: root.shell.theme.colors.foreground
  }
  Text {
    id: label
    objectName: "input-source-badge-text"
    anchors.centerIn: parent
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    text: root.short
    color: root.filled ? root.shell.theme.colors.background : root.shell.theme.colors.foreground
    font.family: root.shell.theme.typography.ui_family
    font.pixelSize: Math.max(9, Math.round(root.height * 0.6))
    font.bold: true
    textFormat: Text.PlainText
  }
}
