import QtQuick
import Quickshell

// A menu that hangs at an item of the bar or dock. The compositor keeps it on
// the screen, and closes it on a click elsewhere.
PopupWindow {
  id: root

  required property var shell
  // The window and the item it hangs at.
  required property var host
  required property Item target
  // What has the keyboard afterwards.
  property Item returnTo: target
  // The side of the item it opens to: Qt.BottomEdge, TopEdge, LeftEdge or RightEdge.
  property int side: shell.skin.layout.bar.position === "top" ? Qt.BottomEdge : Qt.TopEdge
  property alias entries: menu.entries
  property alias title: menu.title
  readonly property alias menu: menu
  readonly property int pad: 6

  signal chosen(var entry)
  signal entered(var entry)
  signal wentBack()
  signal walked(int step)

  // Only keyboard-opened menus hand the keyboard back on close; a pointer-opened
  // menu would otherwise leave a focus ring on its opener.
  property bool restoreFocus: false

  function toggle(keyboard) {
    if (visible) { visible = false; return }
    restoreFocus = keyboard === true || (keyboard === undefined && !!returnTo && returnTo.activeFocus)
    visible = true
  }
  function close() { visible = false }

  anchor.window: host
  anchor.edges: side === Qt.BottomEdge ? Edges.Bottom | Edges.Left : side === Qt.TopEdge ? Edges.Top : side === Qt.LeftEdge ? Edges.Left : Edges.Right
  anchor.gravity: side === Qt.BottomEdge ? Edges.Bottom | Edges.Right : side === Qt.TopEdge ? Edges.Top : side === Qt.LeftEdge ? Edges.Left : Edges.Right
  anchor.adjustment: PopupAdjustment.Flip | PopupAdjustment.Slide
  anchor.onAnchoring: {
    // An item in the bar is lower than the bar, whose edge the menu hangs at.
    var place = root.target.mapToItem(null, 0, 0), reach = root.target.reach || 0
    anchor.rect = Qt.rect(place.x, place.y - reach, root.target.width, root.target.height + reach * 2)
  }
  implicitWidth: Math.min(Math.max(menu.wantedWidth + pad * 2, 200), 420)
  implicitHeight: Math.min(menu.implicitHeight + pad * 2, 640)
  color: "transparent"
  grabFocus: true
  onVisibleChanged: {
    if (visible) {
      Qt.callLater(function() { menu.forceActiveFocus() })
    } else {
      var back = restoreFocus ? returnTo : null
      restoreFocus = false
      if (back) Qt.callLater(function() { back.forceActiveFocus() })
    }
  }

  Card {
    shell: root.shell
    radius: shell.skin.radius.menu
    anchors.fill: parent
    focus: true
    Keys.onEscapePressed: root.close()

    PageScroller {
      anchors { fill: parent; margins: root.pad }
      contentHeight: menu.implicitHeight
      Menu {
        id: menu
        shell: root.shell
        width: parent.width
        onChosen: function(entry) {
          root.close()
          root.chosen(entry)
        }
        onEntered: function(entry) { root.entered(entry) }
        onWentBack: root.wentBack()
        onWalked: function(step) { root.walked(step) }
      }
    }
  }
}
