import QtQuick
import Quickshell
import Quickshell.Widgets
import "../models/IconModel.js" as Model

// An application's icon, always a rounded tile of the same size. Tom's system
// apps are a glyph in the accent. Other apps keep their picture: one that is a
// tile already fills the shape and is cut to its corners, any other lies on a
// tile with room around it. Falls back to the initial, never to a broken image.
Item {
  id: root

  required property var shell
  property string icon
  property string name
  property real size: 32
  readonly property string glyph: Model.glyph(icon)
  readonly property bool drawn: glyph !== ""
  readonly property string source: drawn || !icon ? "" : icon.charAt(0) === "/" ? "file://" + icon : Quickshell.iconPath(icon, true)
  readonly property bool loaded: image.status === Image.Ready || image.status === Image.Loading
  // What is known of the picture; until then it is treated as a logo.
  readonly property var art: shell.icons.known[source] || null
  readonly property bool full: !drawn && loaded && art !== null && art.tile
  readonly property real tileRadius: Math.max(0, Math.min(size / 2, shell.skin.icon(size)))
  readonly property var place: full ? Model.cover(art, size > 0 ? tileRadius / size : 0) : { size: 0.72, x: 0.14, y: 0.14 }

  objectName: "app-icon"
  implicitWidth: size
  implicitHeight: size

  Rectangle {
    objectName: "app-icon-tile"
    visible: !root.full
    anchors.fill: parent
    radius: root.tileRadius
    color: root.shell.theme.colors.surface_raised
    border.width: root.size >= 24 ? 1 : 0
    border.color: Qt.alpha(root.shell.theme.colors.foreground, 0.08)
  }

  Glyph {
    objectName: "app-icon-glyph"
    visible: root.drawn
    anchors.centerIn: parent
    name: root.glyph
    size: root.size * 0.58
    color: root.shell.theme.colors.accent
  }

  ClippingRectangle {
    objectName: "app-icon-shape"
    visible: !root.drawn && root.loaded
    anchors.fill: parent
    radius: root.tileRadius
    color: "transparent"

    Image {
      id: image
      objectName: "app-icon-image"
      x: root.place.x * root.size
      y: root.place.y * root.size
      width: root.place.size * root.size
      height: width
      source: root.source
      sourceSize: Qt.size(Math.ceil(root.size * 2), Math.ceil(root.size * 2))
      fillMode: Image.PreserveAspectFit
      asynchronous: true
    }
  }
  Loader {
    active: !root.drawn && root.art === null && image.status === Image.Ready
    sourceComponent: IconProbe {
      source: root.source
      onMeasured: function(art) { root.shell.icons.remember(source, art) }
    }
  }

  Label {
    visible: !root.drawn && !root.loaded
    shell: root.shell
    anchors.centerIn: parent
    text: root.name.charAt(0).toUpperCase()
    color: root.shell.theme.colors.muted
    font.pixelSize: root.size / 2
    font.pointSize: -1
  }
}
