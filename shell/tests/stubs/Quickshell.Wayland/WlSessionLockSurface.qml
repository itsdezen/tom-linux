import QtQuick
import QtQuick.Window

Window {
  property var screen
  objectName: "lock"
  visible: true
  width: screen && screen.width || 1280
  height: screen && screen.height || 800
}
