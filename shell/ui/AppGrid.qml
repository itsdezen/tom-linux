import QtQuick

// The launcher: a compact, centered floating glass panel over a softly dimmed
// desktop. It never fills the screen; a click outside or Escape closes it.
Overlay {
  id: root

  readonly property bool clear: shell.skin.material.panel.blur
  readonly property real maxWidth: Math.min(900, width - shell.skin.space.huge * 2)
  readonly property real maxHeight: Math.min(580, height - 140)
  readonly property int columns: Math.max(1, Math.min(7, Math.floor((maxWidth - shell.skin.space.l * 2) / 124)))
  readonly property int rows: Math.max(1, Math.min(Math.ceil(Math.max(shell.apps.launcherApps.length, 1) / columns),
    Math.max(1, Math.floor((maxHeight - 160) / 136))))
  property string query: ""

  backdrop: Qt.alpha(shell.theme.colors.background, clear ? 0.18 : 0.55)

  Card {
    id: panel
    objectName: "launcher-panel"
    shell: root.shell
    anchors.centerIn: parent
    width: root.maxWidth
    height: Math.min(root.maxHeight, 160 + root.rows * 136)
    radius: shell.skin.radius.panel

    AppPages {
      shell: root.shell
      host: root
      anchors { fill: parent; margins: root.shell.skin.space.l }
      fieldWidth: 560
    }
  }
}
