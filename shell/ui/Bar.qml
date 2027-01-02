import QtQuick
import Quickshell
import Quickshell.Wayland

// The bar on every screen. The skin says where it is, what is on it, and in
// which order.
Variants {
  id: root

  required property var shell

  model: Quickshell.screens

  PanelWindow {
    id: barWindow
    required property var modelData
    readonly property var bar: root.shell.skin.layout.bar

    screen: modelData
    readonly property int gap: bar.floating ? root.shell.skin.window.gaps_out : 0
    color: "transparent"
    implicitHeight: bar.height
    WlrLayershell.namespace: "tom-bar"
    anchors { left: true; right: true; top: bar.position === "top"; bottom: bar.position === "bottom" }
    margins { left: barWindow.gap; right: barWindow.gap; top: bar.position === "top" ? barWindow.gap : 0; bottom: bar.position === "bottom" ? barWindow.gap : 0 }

    Rectangle {
      objectName: "bar-surface"
      anchors.fill: parent
      radius: barWindow.bar.floating ? Math.min(root.shell.skin.radius.panel, height / 2) : 0
      // With the background off the bar is clear over the wallpaper, with no
      // border; the items keep their own ink and shapes.
      color: root.shell.skin.barBackground
        ? Qt.alpha(root.shell.theme.colors[barWindow.bar.surface], root.shell.skin.material.bar.opacity)
        : "transparent"
      border.width: 0
    }

    // Beside the items a click only closes what is open.
    MouseArea { anchors.fill: parent; onPressed: root.shell.surfaces.close() }

    // Between the edges of the bar and the pill of an active item, which is lower
    // than the bar by that. Clicks count up to the edge of the screen all the same.
    readonly property int inset: Math.max(2, Math.round(barWindow.bar.height * 0.1))
    // The outer content gap matches the gap between two bar items:
    // StatusButton padding on each side plus the row spacing.
    readonly property int edge: root.shell.skin.space.s + root.shell.skin.space.xs
    component Items: BarItems {
      shell: root.shell
      screen: barWindow.modelData
      window: barWindow
      inset: barWindow.inset
      height: barWindow.bar.height - barWindow.inset * 2
      anchors.verticalCenter: parent.verticalCenter
    }

    Items { objectName: "bar-start"; names: barWindow.bar.start; first: true; anchors.left: parent.left; anchors.leftMargin: barWindow.edge }
    Items { objectName: "bar-center"; names: barWindow.bar.center; anchors.horizontalCenter: parent.horizontalCenter }
    Items { objectName: "bar-end"; names: barWindow.bar.end; last: true; anchors.right: parent.right; anchors.rightMargin: barWindow.edge }
  }
}
