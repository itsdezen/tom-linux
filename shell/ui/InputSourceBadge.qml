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
  implicitWidth: Math.max(18, Math.ceil(label.implicitWidth) + 8)
  implicitHeight: 16

  Rectangle {
    objectName: "input-source-badge-shape"
    anchors.fill: parent
    radius: root.shell.skin.space.xs
    color: root.filled ? root.shell.theme.colors.foreground : "transparent"
    border.width: root.filled ? 0 : 1.5
    border.color: root.shell.theme.colors.foreground
  }
  Text {
    id: label
    objectName: "input-source-badge-text"
    anchors.centerIn: parent
    text: root.short
    color: root.filled ? root.shell.theme.colors.background : root.shell.theme.colors.foreground
    font.family: root.shell.theme.typography.ui_family
    font.pixelSize: Math.max(8, Math.round(root.height * 0.625))
    font.bold: true
    textFormat: Text.PlainText
  }
}
