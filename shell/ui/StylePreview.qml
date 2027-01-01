import QtQuick

// A small picture of the default desktop as the skin draws it: the bar,
// two windows, and the dock if there is one; with details, also a panel with a
// field and buttons. Borders stay quiet and glass is limited to floating
// layers, matching the shared shell surfaces.
Rectangle {
  id: root

  required property var shell
  // radius, window and layout, as in Skin.qml.
  required property var look
  property bool details: false
  // Sizes are drawn at this part of their real one.
  property real share: details ? 0.7 : 0.45
  property var colors: shell.theme.colors
  readonly property var material: shell.skin.material
  readonly property real gap: Math.max(look.window.gaps_out * share, 2)
  readonly property bool dockShown: look.layout.dock.enabled || details
  readonly property color barColor: shell.skin.barBackground
    ? Qt.alpha(colors[look.layout.bar.surface] || colors.surface, material.bar.opacity)
    : "transparent"

  implicitHeight: 120
  radius: shell.skin.radius.control
  color: colors.background
  clip: true
  Accessible.ignored: true

  function corner(role, height) { return Math.min(look.radius[role] * share, height / 2) }

  // As on the desktop: the same picture with every theme.
  WallpaperImage { anchors.fill: parent; shell: root.shell }

  Rectangle {
    id: bar
    width: parent.width
    height: Math.round(root.look.layout.bar.height * 0.33)
    color: root.barColor
    Rectangle { x: 5; anchors.verticalCenter: parent.verticalCenter; width: 5; height: 5; radius: height / 2; color: root.colors.accent }
    Rectangle { anchors { right: parent.right; rightMargin: 5; verticalCenter: parent.verticalCenter } width: 22; height: 3; color: root.colors.muted }
  }

  Row {
    id: panes
    anchors {
      top: bar.bottom; bottom: root.dockShown ? dock.top : parent.bottom; left: parent.left; right: parent.right
      margins: root.gap
    }
    spacing: root.gap
    readonly property int count: root.details ? 3 : 2
    readonly property real share: (width - spacing * (count - 1)) / count
    Pane { width: panes.share; height: panes.height }
    Pane { width: panes.share; height: panes.height; front: true }
    Rectangle {
      objectName: "preview-panel"
      visible: root.details
      width: panes.share
      height: panes.height
      radius: root.corner("panel", height)
      color: Qt.alpha(root.colors.surface_raised, root.material.panel.opacity)
      Column {
        anchors { left: parent.left; right: parent.right; margins: 8; verticalCenter: parent.verticalCenter }
        spacing: 6
        Rectangle { width: parent.width; height: 18; radius: root.corner("field", height); color: root.colors.background }
        Rectangle { width: parent.width; height: 14; radius: root.corner("item", height); color: root.colors.selection }
        Rectangle { objectName: "preview-button"; anchors.right: parent.right; width: parent.width / 2; height: 18; radius: root.corner("control", height); color: root.colors.accent }
      }
    }
  }

  Rectangle {
    id: dock
    objectName: "preview-dock"
    visible: root.dockShown
    anchors { bottom: parent.bottom; bottomMargin: 6; horizontalCenter: parent.horizontalCenter }
    width: icons.width + 14
    height: root.details ? 28 : 18
    radius: root.corner("dock", height)
    color: Qt.alpha(root.colors.surface, root.material.dock.opacity)
    Row {
      id: icons
      anchors.centerIn: parent
      spacing: 5
      Repeater {
        model: 5
        Rectangle {
          required property int index
          width: dock.height - (root.details ? 10 : 7)
          height: width
          radius: width * root.look.radius.icon
          color: index === 0 ? root.colors.accent : root.colors.muted
        }
      }
    }
  }

  component Pane: Rectangle {
    id: pane
    property bool front: false
    objectName: "preview-window"
    radius: root.corner("window", height)
    color: Qt.alpha(front ? root.colors.surface_raised : root.colors.surface, root.material.panel.opacity)
  }
}
