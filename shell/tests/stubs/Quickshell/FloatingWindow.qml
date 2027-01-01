import QtQuick
import QtQuick.Window

// An ordinary window. Quickshell declares the size as implicit and `closed`.
Window {
  id: root
  objectName: "window"
  property real implicitWidth: 100
  property real implicitHeight: 100
  property size minimumSize
  property bool minimized
  property bool maximized
  property bool fullscreen
  function startSystemMove() { return true }
  signal closed()

  visible: true
  width: implicitWidth
  height: implicitHeight
  onClosing: closed()
}
