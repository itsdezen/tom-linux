import QtQuick

// The launcher: a compact, centered floating glass panel over a softly dimmed
// desktop. It never fills the screen; a click outside or Escape closes it.
Overlay {
  id: root

  readonly property bool clear: shell.skin.material.panel.blur

  backdrop: Qt.alpha(shell.theme.colors.background, clear ? 0.18 : 0.55)

  Card {
    id: panel
    objectName: "launcher-panel"
    shell: root.shell
    anchors.centerIn: parent
    width: Math.min(900, parent.width - root.shell.skin.space.huge * 2)
    height: Math.min(580, parent.height - 140)
    radius: shell.skin.radius.panel

    AppPages {
      shell: root.shell
      host: root
      anchors { fill: parent; margins: root.shell.skin.space.l }
      fieldWidth: 560
    }
  }
}
