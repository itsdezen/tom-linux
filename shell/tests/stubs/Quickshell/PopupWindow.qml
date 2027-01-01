import QtQuick
import QtQuick.Window

Window {
  objectName: "popup"
  readonly property PopupAnchor anchor: PopupAnchor {}
  property bool grabFocus
  property var mask
  property real implicitWidth: 100
  property real implicitHeight: 100

  // Only a grab takes the keyboard.
  flags: grabFocus ? Qt.Window : Qt.ToolTip | Qt.WindowDoesNotAcceptFocus
  visible: false
  width: implicitWidth
  height: implicitHeight
  onVisibleChanged: if (visible) anchor.anchoring()
}
