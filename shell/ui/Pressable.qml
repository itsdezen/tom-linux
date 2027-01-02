import QtQuick

// A hoverable, focusable click target. Space and Enter work as a click.
Rectangle {
  id: root

  required property var shell
  property bool highlighted: false
  readonly property alias hovered: mouse.containsMouse
  property color idleColor: "transparent"
  // A quiet neutral wash over whatever the control rests on.
  property color hoverColor: idleColor.a === 0 ? Qt.alpha(shell.theme.colors.foreground, 0.08)
    : Qt.tint(idleColor, Qt.alpha(shell.theme.colors.foreground, 0.08))
  // Some targets, such as dock icons, carry their own tile and never paint a
  // background or press wash of their own.
  property bool showBackground: true
  // For the bar: a pill that shows the bar through while it is active, and looks the
  // same under the pointer.
  property bool quiet: false
  readonly property color activeColor: quiet ? Qt.alpha(shell.theme.colors.foreground, shell.theme.mode === "light" ? 0.10 : 0.16) : shell.theme.colors.selection
  // How far beside it a click still counts: above and below, left, and right.
  property real reach: 0
  property real reachLeft: 0
  property real reachRight: 0
  default property alias content: holder.data

  // Holding and moving it drags it instead of clicking: how far it is from where
  // it was taken, until it is let go or the drag ends in another way.
  property bool draggable: false
  readonly property alias dragging: mouse.dragging
  readonly property bool held: draggable && mouse.pressed
  // Where it was taken, in the window.
  readonly property alias taken: mouse.start
  signal dragged(real x, real y)
  signal dropped(bool kept)
  signal clicked()
  signal rightClicked()
  signal middleClicked()
  // What the wheel does here. Without it the page below scrolls.
  property bool wheel: false
  signal scrolled(real steps)

  function shade(base, amount) {
    var ink = Qt.alpha(shell.theme.colors.foreground, amount)
    return base.a === 0 ? ink : Qt.tint(base, ink)
  }

  radius: quiet ? shell.skin.pill(height) : shell.skin.radius.control
  color: !showBackground ? "transparent" : highlighted ? activeColor : quiet && mouse.containsPress ? shade(activeColor, 0.1) : hovered && enabled && !quiet ? mouse.containsPress ? shade(hoverColor, 0.1) : hoverColor : idleColor
  border.width: activeFocus ? 1 : 0
  border.color: shell.theme.colors.accent

  Accessible.role: Accessible.Button
  Accessible.onPressAction: clicked()
  Keys.onReturnPressed: clicked()
  Keys.onEnterPressed: clicked()
  Keys.onSpacePressed: clicked()

  MouseArea {
    id: mouse
    anchors { fill: parent; topMargin: -root.reach; bottomMargin: -root.reach; leftMargin: -root.reachLeft; rightMargin: -root.reachRight }
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
    property point start
    property bool dragging: false
    // A drag ends with a click, too.
    property bool swallow: false
    function end(kept) {
      if (!dragging) return
      dragging = false
      swallow = kept
      root.dropped(kept)
    }
    onPressed: function(event) {
      // A finger that moves scrolls the page instead; a hand on a mouse is never
      // quite still, and its click must not get lost.
      preventStealing = event.source === Qt.MouseEventNotSynthesized
      start = mapToItem(null, event.x, event.y)
      swallow = false
    }
    onPositionChanged: function(event) {
      if (!root.draggable || !(pressedButtons & Qt.LeftButton)) return
      var now = mapToItem(null, event.x, event.y)
      if (!dragging && Math.max(Math.abs(now.x - start.x), Math.abs(now.y - start.y)) > 8) dragging = true
      if (dragging) root.dragged(now.x - start.x, now.y - start.y)
    }
    onReleased: end(true)
    onCanceled: end(false)
    onClicked: function(event) {
      if (swallow) return
      if (event.button === Qt.RightButton) root.rightClicked()
      else if (event.button === Qt.MiddleButton) root.middleClicked()
      else root.clicked()
    }
    onWheel: function(event) {
      event.accepted = root.wheel
      if (root.wheel) root.scrolled(event.angleDelta.y / 120)
    }
  }

  // Above the mouse area, so that buttons inside get their own clicks.
  Item { id: holder; anchors.fill: parent }
}
