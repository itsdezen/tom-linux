import QtQuick

// A raised surface for menus, panels and pop-ups. It is as see-through as the
// skin says, except inside a window, where nothing blurs what is behind it.
Rectangle {
  required property var shell
  property bool floating: true

  color: Qt.alpha(shell.theme.colors.surface_raised, floating ? shell.skin.material.panel.opacity : 1)
  radius: shell.skin.radius.panel
  border.width: shell.theme.geometry.border_width
  border.color: shell.theme.colors.border

  // Clicks on the card must not reach the backdrop behind it.
  MouseArea { anchors.fill: parent; z: -1 }
}
