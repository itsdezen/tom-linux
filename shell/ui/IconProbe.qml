import QtQuick
import "../models/IconModel.js" as Model

// Looks at the pixels of an app icon once and tells what they are. Draws nothing
// that can be seen.
Item {
  id: root

  required property string source
  signal measured(var art)

  width: Model.SIDE
  height: Model.SIDE
  opacity: 0

  Image {
    id: picture
    visible: false
    source: root.source
    sourceSize: Qt.size(Model.SIDE, Model.SIDE)
    asynchronous: true
    onStatusChanged: canvas.look()
  }
  Canvas {
    id: canvas
    anchors.fill: parent
    onAvailableChanged: look()
    // The first use of a picture only asks for it.
    onImageLoaded: look()

    function look() {
      if (!available || picture.status !== Image.Ready) return
      var context = getContext("2d")
      var fit = Model.SIDE / Math.max(picture.implicitWidth, picture.implicitHeight)
      var wide = picture.implicitWidth * fit, high = picture.implicitHeight * fit
      context.clearRect(0, 0, width, height)
      context.drawImage(picture, (width - wide) / 2, (height - high) / 2, wide, high)
      var art = Model.measure(context.getImageData(0, 0, width, height).data, Model.SIDE)
      if (art) root.measured(art)
    }
  }
}
