import QtQuick
import Quickshell

// One panel that opens from the bar: at its start, center or end, or below the
// item that opened it. Search and questions stand in the middle instead.
// Overlays cover the whole screen, so the panel steps around the bar itself.
Overlay {
  id: root

  property real panelWidth: shell.skin.size.panel
  // Qt.AlignLeft, Qt.AlignRight or Qt.AlignHCenter.
  property int side: Qt.AlignLeft
  // Placed by layout.search instead of at the bar.
  property bool middle: false
  default property alias items: column.data

  // The bar stays in reach, so that another of its items opens at once.
  mask: Region {
    width: root.width
    height: root.height
    Region {
      intersection: Intersection.Subtract
      y: root.bar.position === "top" ? 0 : root.height - height
      width: root.width
      height: root.bar.height + (root.bar.floating ? root.shell.skin.window.gaps_out : 0)
    }
  }

  // Between the edge and what is in it. Lists whose rows have their own have less.
  property int pad: shell.skin.space.l
  readonly property int gap: shell.theme.geometry.spacing
  readonly property var bar: shell.skin.layout.bar
  readonly property int fromBar: bar.height + (bar.floating ? shell.skin.window.gaps_out : 0) + shell.skin.size.panel_gap
  // How much a long panel can show.
  readonly property real room: height - fromBar - gap - pad * 2
  readonly property string level: middle ? shell.skin.layout.search.position : "bar"
  readonly property bool hangs: !middle && shell.skin.layout.panel.attach === "item" && shell.surfaces.at >= 0

  Card {
    objectName: "panel-host"
    shell: root.shell
    width: Math.min(root.panelWidth, parent.width - root.gap * 2)
    height: column.implicitHeight + root.pad * 2
    x: root.hangs ? Math.max(Math.min(root.shell.surfaces.at - width / 2, parent.width - width - root.gap), root.gap)
      : root.side === Qt.AlignLeft ? root.gap
      : root.side === Qt.AlignRight ? parent.width - width - root.gap : (parent.width - width) / 2
    y: root.level === "upper" ? Math.min(parent.height * 0.22, Math.max(parent.height - height - root.gap, root.gap))
      : root.level === "center" ? (parent.height - height) / 2
      : root.bar.position === "top" ? root.fromBar : parent.height - height - root.fromBar

    Column {
      id: column
      anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.pad }
    }
  }
}
