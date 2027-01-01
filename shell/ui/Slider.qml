import QtQuick

// A horizontal 0 to 1 slider. It shows `value` and only asks for changes, so
// the service it controls stays the single source of truth.
Item {
  id: root

  required property var shell
  property real value: 0

  // While the pointer holds it. `released` ends a drag, `cancelled` gives it up.
  property bool dragging: false

  signal requested(real value)
  signal released()
  signal cancelled()

  function cancel() {
    if (!dragging) return
    dragging = false
    cancelled()
  }

  implicitHeight: 24
  activeFocusOnTab: true
  Accessible.role: Accessible.Slider
  Keys.onLeftPressed: requested(Math.max(value - 0.05, 0))
  Keys.onRightPressed: requested(Math.min(value + 0.05, 1))
  Keys.onEscapePressed: function(event) {
    event.accepted = dragging
    cancel()
  }

  Rectangle {
    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter }
    height: 6
    radius: root.shell.skin.pill(height)
    color: root.shell.theme.colors.border

    Rectangle {
      width: parent.width * Math.min(Math.max(root.value, 0), 1)
      height: parent.height
      radius: root.shell.skin.pill(height)
      color: root.shell.theme.colors.accent
    }
  }

  Knob {
    shell: root.shell
    x: (parent.width - width) * Math.min(Math.max(root.value, 0), 1)
    anchors.verticalCenter: parent.verticalCenter
    width: 16
    focused: root.activeFocus
  }

  MouseArea {
    anchors.fill: parent
    // Moving up or down on the way does not end it.
    preventStealing: true
    function request(x) { root.requested(Math.min(Math.max(x / width, 0), 1)) }
    onPressed: function(mouse) {
      root.dragging = true
      request(mouse.x)
    }
    onPositionChanged: function(mouse) { if (root.dragging) request(mouse.x) }
    onReleased: {
      if (!root.dragging) return
      root.dragging = false
      root.released()
    }
    onCanceled: root.cancel()
  }
}
