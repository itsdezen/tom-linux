import QtQuick
import Quickshell.Wayland
import "../models/FocusModel.js" as FocusModel
import "../models/WindowModel.js" as Model

// The windows of the workspace side by side, and the workspaces above. A click
// goes to one, a middle click closes a window, dragging a window onto a
// workspace moves it there. Each display has one; the keyboard is with the
// display in use.
Overlay {
  id: root

  readonly property bool clear: shell.skin.material.panel.blur
  readonly property int gap: shell.theme.geometry.spacing
  readonly property var all: shell.windows.recent().filter(function(window) { return window.address !== "" && !window.minimized })
  readonly property string display: screen ? screen.name : ""
  readonly property bool main: display === shell.windowActions.display || shell.windowActions.displays.length < 2
  readonly property int workspace: shell.windowActions.workspaceOn(display)
  readonly property var shown: all.filter(function(window) { return window.workspace === root.workspace })
  readonly property var places: Model.arrange(shown, area.width, area.height - 32, 40)
  // One more than there are, to start a new one.
  readonly property var spaces: Model.places(shell.workspaces.list.map(function(item) { return item.id }))
  property int selected: 0
  // Whether the arrow keys are among the workspaces.
  property bool above: false
  property int space: 0
  // The workspace under a window that is being dragged, or 0.
  property int over: 0

  WlrLayershell.keyboardFocus: main ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
  backdrop: Qt.alpha(shell.theme.colors.background, clear ? 0.6 : 1)
  onShownChanged: selected = Math.min(selected, Math.max(shown.length - 1, 0))
  Component.onCompleted: shell.windowActions.refresh()

  function go(window) {
    // The window gets the keyboard only once the overview has let go of it.
    if (window) Qt.callLater(shell.windows.act, "focus", window.handle)
    shell.surfaces.close()
  }
  function visit(id) {
    shell.surfaces.close()
    shell.workspaces.activate(id, display)
  }
  function find(address) { return shown.findIndex(function(window) { return window.address === address }) }

  WallpaperImage {
    shell: root.shell
    anchors.fill: parent
    visible: !root.clear
    opacity: 0.18
  }

  Item {
    anchors.fill: parent
    focus: true
    Accessible.role: Accessible.List
    Accessible.name: root.shell.i18n.t("shell.overview.title", {}, "All Windows")
    Keys.onTabPressed: { root.above = !root.above; root.space = Math.max(root.spaces.indexOf(root.workspace), 0) }
    Keys.onReturnPressed: if (root.above) root.visit(root.spaces[root.space]); else root.go(root.shown[root.selected])
    Keys.onEnterPressed: function(event) { Keys.returnPressed(event) }
    Keys.onDeletePressed: if (!root.above && root.shown[root.selected]) root.shell.windows.act("close", root.shown[root.selected].handle)
    Keys.onPressed: function(event) {
      var direction = event.key === Qt.Key_Up ? "up" : event.key === Qt.Key_Down ? "down" : event.key === Qt.Key_Left ? "left" : event.key === Qt.Key_Right ? "right" : ""
      if (!direction) return
      event.accepted = true
      if ((event.modifiers & Qt.ShiftModifier) && (direction === "left" || direction === "right")) {
        var to = root.shell.windowActions.beside(root.display, direction === "right" ? 1 : -1)
        if (to && !root.above && root.shown[root.selected]) root.shell.windows.act("display", root.shown[root.selected].handle, to)
        return
      }
      if (root.above) {
        if (direction === "down") root.above = false
        else root.space = FocusModel.clamp(root.space + (direction === "right" ? 1 : direction === "left" ? -1 : 0), root.spaces.length)
        return
      }
      var next = FocusModel.next(root.places, root.selected, direction)
      if (direction === "up" && next === root.selected || root.shown.length === 0) {
        root.above = true
        root.space = Math.max(root.spaces.indexOf(root.workspace), 0)
      } else root.selected = next
    }

    Row {
      id: strip
      anchors { top: parent.top; topMargin: root.gap * 4 + (root.shell.skin.layout.bar.position === "top" ? root.shell.skin.layout.bar.height : 0); horizontalCenter: parent.horizontalCenter }
      spacing: root.gap * 1.5
      Repeater {
        model: root.spaces
        Pressable {
          id: tile
          required property int modelData
          required property int index
          readonly property var inside: root.all.filter(function(window) { return window.workspace === tile.modelData })
          readonly property bool last: index === root.spaces.length - 1 && inside.length === 0
          shell: root.shell
          objectName: "space-" + modelData
          width: 120
          height: 68
          radius: shell.skin.radius.card
          idleColor: Qt.alpha(shell.theme.colors.surface_raised, 0.8)
          highlighted: root.over === modelData
          border.width: root.above && root.space === index || modelData === root.workspace ? 2 : 0
          border.color: root.above && root.space === index ? shell.theme.colors.foreground : shell.theme.colors.accent
          Accessible.name: last ? shell.i18n.t("shell.overview.new", {}, "New workspace") : shell.i18n.t("shell.bar.workspace", { name: modelData }, "Workspace " + modelData)
          onClicked: root.visit(modelData)

          Glyph { anchors.centerIn: parent; visible: tile.last; name: "plus"; size: 20; color: root.shell.theme.colors.foreground }
          Label {
            shell: root.shell
            visible: !tile.last
            anchors { top: parent.top; topMargin: 8; horizontalCenter: parent.horizontalCenter }
            text: String(tile.modelData)
            font.bold: tile.modelData === root.workspace
          }
          Row {
            visible: !tile.last
            anchors { bottom: parent.bottom; bottomMargin: 10; horizontalCenter: parent.horizontalCenter }
            spacing: 4
            Repeater {
              model: tile.inside.slice(0, 5)
              AppIcon { required property var modelData; shell: root.shell; size: 18; icon: modelData.icon; name: modelData.name }
            }
          }
        }
      }
    }

    Label {
      shell: root.shell
      anchors.centerIn: area
      visible: root.shown.length === 0
      text: root.shell.i18n.t("shell.overview.empty", {}, "No windows on this workspace")
      color: root.shell.theme.colors.muted
    }

    Item {
      id: area
      anchors { top: strip.bottom; topMargin: root.gap * 4; left: parent.left; leftMargin: Math.max(60, root.beside("left")); right: parent.right; rightMargin: Math.max(60, root.beside("right")); bottom: parent.bottom; bottomMargin: Math.max(60, root.beside("bottom")) }

      // Rows are kept, so that a picture goes on when another window changes.
      KeyedModel { id: keyed; keys: root.shown.map(function(window) { return window.address }) }
      Repeater {
        model: keyed.rows
        Pressable {
          id: item
          required property string key
          readonly property int at: root.find(key)
          readonly property var window: root.shown[at] || null
          readonly property var place: root.places[at] || ({ x: 0, y: 0, width: 1, height: 1 })
          property point moved: Qt.point(0, 0)

          shell: root.shell
          objectName: "window-" + key
          draggable: true
          x: place.x + moved.x
          y: place.y + moved.y
          z: dragging ? 1 : 0
          width: place.width
          height: place.height
          scale: dragging ? Math.min(1, 180 / width) : 1
          opacity: dragging ? 0.85 : 1
          radius: shell.skin.radius.card
          color: "transparent"
          Accessible.role: Accessible.ListItem
          Accessible.name: window ? window.title || window.name : ""
          Accessible.selected: at === root.selected && !root.above
          onClicked: root.go(window)
          onMiddleClicked: if (window) root.shell.windows.act("close", window.handle)
          onDragged: function(x, y) {
            // Its middle comes to the pointer, small enough to see the workspaces.
            var here = area.mapFromItem(null, taken.x + x, taken.y + y)
            moved = Qt.point(here.x - place.x - width / 2, here.y - place.y - height / 2)
            var above = strip.mapFromItem(null, taken.x + x, taken.y + y)
            var tile = strip.childAt(above.x, above.y)
            root.over = tile && tile.modelData !== undefined ? tile.modelData : 0
          }
          onDropped: function(kept) {
            var to = root.over
            moved = Qt.point(0, 0)
            root.over = 0
            if (kept && to && window && to !== root.workspace) root.shell.windows.act("workspace", window.handle, to)
          }

          WindowPicture { anchors.fill: parent; shell: root.shell; window: item.window; live: true }
          // A dark window on a dark desktop has no edge of its own.
          Rectangle {
            objectName: "edge"
            anchors.fill: parent
            color: "transparent"
            radius: item.radius
            border.width: 1
            border.color: root.shell.theme.colors.border
          }
          Rectangle {
            anchors { fill: parent; margins: -4 }
            color: "transparent"
            radius: item.radius
            visible: item.hovered || root.main && item.at === root.selected && !root.above
            border.width: 3
            border.color: root.shell.theme.colors.accent
          }
          Row {
            anchors { top: parent.bottom; topMargin: 8; horizontalCenter: parent.horizontalCenter }
            spacing: 6
            AppIcon { shell: root.shell; size: 18; icon: item.window ? item.window.icon : ""; name: item.window ? item.window.name : "" }
            Label {
              shell: root.shell
              width: Math.min(implicitWidth, item.width - 24)
              text: item.window ? item.window.title || item.window.name : ""
            }
          }
          PanelButton {
            shell: root.shell
            visible: item.hovered || hovered
            anchors { left: parent.left; top: parent.top; margins: 6 }
            activeFocusOnTab: false
            // It lies on the picture of a window, which must not show through.
            idleColor: root.shell.theme.colors.surface_raised
            glyph: "close"
            Accessible.name: root.shell.i18n.t("shell.app_menu.close_window", {}, "Close Window")
            onClicked: if (item.window) root.shell.windows.act("close", item.window.handle)
          }
        }
      }
    }
  }
}
