import QtQuick

// The scrolling part of a window. Whatever gets the focus by keyboard comes
// into view.
Flickable {
  id: root

  clip: true

  readonly property Item focused: Window.activeFocusItem
  onFocusedChanged: {
    for (var item = focused; item; item = item.parent) if (item === contentItem) return reveal(focused)
  }

  function reveal(item) {
    var y = item.mapToItem(contentItem, 0, 0).y
    if (y < contentY || y + item.height > contentY + height) {
      contentY = Math.max(Math.min(y - 40, contentHeight - height), 0)
    }
  }

  // Once a new page has its final size.
  function revealLater(item) {
    target = item
    settled.restart()
  }
  property Item target: null
  Timer { id: settled; interval: 50; onTriggered: if (root.target) root.reveal(root.target) }
}
