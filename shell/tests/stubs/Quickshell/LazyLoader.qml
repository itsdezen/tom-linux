import QtQuick

QtObject {
  id: root
  property bool active
  default property Component component
  property var item: null
  function update() {
    if (item) item.destroy()
    item = active && component ? component.createObject(root) : null
  }
  onActiveChanged: update()
  Component.onCompleted: update()
}
