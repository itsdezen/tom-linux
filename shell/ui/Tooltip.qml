import QtQuick
import Quickshell

// The name of what the pointer rests on. One per window; it moves between the
// items of that window and never holds the only copy of anything.
PopupWindow {
  id: root

  required property var shell
  required property var host
  // Away from the edge of the screen that the window is at.
  property int side: shell.skin.layout.bar.position === "top" ? Qt.BottomEdge : Qt.TopEdge
  property Item target: null
  property string text: ""

  // Items call this when the pointer comes and goes.
  function point(item, on, words) {
    if (on && words) {
      target = item
      text = words
      if (warm.running) show()
      else wait.restart()
    } else if (item === target) {
      hide()
    }
  }
  function show() {
    // Moves an open one, too.
    visible = false
    visible = !!target && target.visible
  }
  function hide() {
    wait.stop()
    if (visible) warm.restart()
    visible = false
    target = null
  }

  objectName: "tooltip"
  anchor.window: host
  anchor.edges: side === Qt.BottomEdge ? Edges.Bottom : side === Qt.TopEdge ? Edges.Top : side === Qt.LeftEdge ? Edges.Left : Edges.Right
  anchor.gravity: anchor.edges
  anchor.adjustment: PopupAdjustment.Slide
  anchor.onAnchoring: {
    if (!root.target) return
    var place = root.target.mapToItem(null, 0, 0)
    var gap = 4
    anchor.rect = Qt.rect(place.x - gap, place.y - gap, root.target.width + gap * 2, root.target.height + gap * 2)
  }
  implicitWidth: words.implicitWidth + shell.skin.space.m * 2
  implicitHeight: words.implicitHeight + shell.skin.space.m
  color: "transparent"
  mask: Region {}

  Timer { id: wait; interval: 500; onTriggered: root.show() }
  Timer { id: warm; interval: 300 }

  Rectangle {
    anchors.fill: parent
    radius: root.shell.skin.radius.badge
    color: root.shell.theme.colors.surface_raised
    border.width: 1
    border.color: root.shell.theme.colors.border
    Accessible.role: Accessible.ToolTip
    Accessible.name: root.text
    Label { id: words; shell: root.shell; anchors.centerIn: parent; text: root.text; scaleBy: 0.9 }
  }
}
