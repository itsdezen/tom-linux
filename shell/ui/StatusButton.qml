import QtQuick

// A glyph, a label, or both, as used in bars.
Pressable {
  id: root

  property string glyph
  property real glyphSize: 15
  property string label
  // A second glyph, behind the label.
  property string trailing
  property real trailingRotation: 0
  property real glyphRotation: 0
  // How wide the label may get.
  property real longest: 10000
  property bool bold: false
  // Between its edge and what is in it.
  property real padding: shell.skin.space.s
  property color tint: shell.theme.colors.foreground

  readonly property real contentWidth: row.implicitWidth + padding * 2
  implicitWidth: contentWidth
  implicitHeight: row.implicitHeight + shell.theme.geometry.spacing
  Accessible.name: label || glyph

  Row {
    id: row
    anchors.centerIn: parent
    spacing: root.shell.skin.space.xs + root.shell.skin.space.hair

    Glyph {
      anchors.verticalCenter: parent.verticalCenter
      visible: root.glyph !== ""
      name: root.glyph
      color: root.tint
      size: root.glyphSize
      rotation: root.glyphRotation
    }
    Label {
      anchors.verticalCenter: parent.verticalCenter
      shell: root.shell
      visible: text !== ""
      width: Math.min(implicitWidth, root.longest)
      text: root.label
      color: root.tint
      font.bold: root.bold
    }
    Glyph {
      anchors.verticalCenter: parent.verticalCenter
      visible: root.trailing !== ""
      name: root.trailing
      color: root.shell.theme.colors.muted
      size: 12
      rotation: root.trailingRotation
    }
  }
}
