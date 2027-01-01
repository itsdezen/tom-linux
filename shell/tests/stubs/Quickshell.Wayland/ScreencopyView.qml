import QtQuick
Item {
  property var captureSource
  property bool live
  property bool paintCursor
  property bool hasContent
  property size sourceSize
  property size constraintSize
  function captureFrame() {}
}
