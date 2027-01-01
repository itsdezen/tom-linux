import QtQuick
import "../models/FocusModel.js" as FocusModel

// A column of controls for a panel. It scrolls when it would be taller than
// `maximumHeight`, and the arrow keys move between the controls.
FocusScope {
  id: root

  required property var shell
  property real maximumHeight: 640
  property Item header: null
  default property alias items: content.data
  readonly property int gap: shell.theme.geometry.spacing

  implicitHeight: Math.min(content.implicitHeight, maximumHeight)
  focus: true

  Keys.onPressed: function(event) {
    var direction = event.key === Qt.Key_Up ? "up" : event.key === Qt.Key_Down ? "down"
      : event.key === Qt.Key_Left ? "left" : event.key === Qt.Key_Right ? "right" : ""
    if (!direction) return
    event.accepted = true
    move(direction)
  }

  function controls(item) {
    var found = item.activeFocusOnTab ? [item] : []
    for (var i = 0; i < item.children.length; i++) {
      var child = item.children[i]
      if (child.visible && child.enabled) found = found.concat(controls(child))
    }
    return found
  }

  function move(direction) {
    var items = controls(content)
    var rects = items.map(function(item) {
      var place = item.mapToItem(content, 0, 0)
      return { x: place.x, y: place.y, width: item.width, height: item.height }
    })
    var index = FocusModel.next(rects, items.findIndex(function(item) { return item.activeFocus }), direction)
    if (index >= 0) items[index].forceActiveFocus()
  }

  // The first control below the header, where a stray Enter does the least harm.
  function focusFirst() {
    var items = controls(content)
    // A form that has already taken the focus keeps it.
    if (items.some(function(item) { return item.activeFocus })) return
    var top = header ? controls(header) : []
    var first = items.find(function(item) { return top.indexOf(item) < 0 }) || items[0]
    if (first) first.forceActiveFocus()
  }

  // Keep the focused control in view.
  readonly property Item focused: Window.activeFocusItem
  onFocusedChanged: {
    // The control that had it is gone, for example with its form.
    if (!focused || !controls(content).some(function(item) { return item === focused })) {
      Qt.callLater(focusFirst)
      return
    }
    var top = focused.mapToItem(content, 0, 0).y
    if (top < scroller.contentY) scroller.contentY = Math.max(top - gap, 0)
    else if (top + focused.height > scroller.contentY + scroller.height) scroller.contentY = Math.min(top + focused.height + gap, content.height) - scroller.height
  }

  Flickable {
    id: scroller
    anchors.fill: parent
    contentHeight: content.implicitHeight
    clip: contentHeight > height

    Column {
      id: content
      width: parent.width
      spacing: root.shell.skin.space.m
    }
  }
}
