import QtQuick
import QtQuick.Shapes
import "../models/Glyphs.js" as Glyphs

// One symbolic icon from models/Glyphs.js, in any size and color.
Item {
  id: root

  property string name
  property color color
  property real size: 16
  readonly property var paths: Glyphs.glyph(name)

  implicitWidth: size
  implicitHeight: size

  Shape {
    width: 16
    height: 16
    scale: root.size / 16
    transformOrigin: Item.TopLeft
    preferredRendererType: Shape.CurveRenderer
    visible: !!root.paths

    ShapePath {
      strokeWidth: -1
      fillColor: root.color
      PathSvg { path: root.paths && root.paths.fill || "" }
    }
  }
}
