import QtQuick

// Every installed app over the whole screen. Behind it is the blurred desktop,
// or the dimmed wallpaper where nothing can blur.
Overlay {
  id: root

  readonly property bool clear: shell.skin.material.panel.blur

  backdrop: Qt.alpha(shell.theme.colors.background, clear ? 0.6 : 1)

  WallpaperImage {
    objectName: "grid-wallpaper"
    shell: root.shell
    anchors.fill: parent
    visible: !root.clear
    opacity: 0.18
  }
  AppPages {
    shell: root.shell
    host: root
    anchors { fill: parent; topMargin: Math.min(80, parent.height * 0.08); bottomMargin: Math.max(Math.min(80, parent.height * 0.08), root.beside("bottom")); leftMargin: Math.max(60, root.beside("left")); rightMargin: Math.max(60, root.beside("right")) }
  }
}
