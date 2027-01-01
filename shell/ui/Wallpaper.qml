import QtQuick
import Quickshell
import Quickshell.Wayland

// The default desktop background: one background layer per screen, behind
// every window and above Hyprland's fallback background color. It is the same
// wallpaper in both styles and every theme; see branding/wallpapers/README.md.
Variants {
  id: root

  required property var shell

  model: Quickshell.screens

  PanelWindow {
    required property var modelData

    screen: modelData
    color: root.shell.theme.colors.background
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "tom-wallpaper"
    anchors { top: true; bottom: true; left: true; right: true }

    WallpaperImage {
      objectName: "tom-wallpaper-image"
      shell: root.shell
      anchors.fill: parent
    }
  }
}
