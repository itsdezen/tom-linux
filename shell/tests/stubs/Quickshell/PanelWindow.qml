import QtQuick
import QtQuick.Window

// A layer-shell window on a 1280 x 800 screen: opposite anchors stretch it.
Window {
  objectName: "panel"
  property var screen
  property Region mask
  property int exclusiveZone
  property int exclusionMode
  property real implicitWidth: 100
  property real implicitHeight: 100
  readonly property PanelAnchors anchors: PanelAnchors {}
  readonly property PanelMargins margins: PanelMargins {}

  visible: true
  width: anchors.left && anchors.right ? 1280 : implicitWidth
  height: anchors.top && anchors.bottom ? 800 : implicitHeight
}
