import QtQuick
import Quickshell

// One app in the tray: a click activates it, a right click opens its own menu,
// drawn like every other menu.
Pressable {
  id: root

  required property var item
  required property var window
  // The submenus that were entered, the last one shown.
  property var trail: []
  // Stays until a chosen row has been told, because its rows go with the menu.
  property bool reading: false

  implicitWidth: 16 + shell.skin.space.s * 2
  highlighted: popup.visible
  quiet: true
  Accessible.name: item.tooltipTitle || item.title || item.id
  onClicked: if (item.onlyMenu) open(); else item.activate()
  onMiddleClicked: item.secondaryActivate()
  onRightClicked: open()

  function open() {
    if (!item.hasMenu) return
    trail = []
    reading = true
    popup.toggle()
  }

  Image {
    objectName: "tray-icon"
    anchors.centerIn: parent
    width: 16
    height: 16
    sourceSize: Qt.size(32, 32)
    source: root.item.icon
  }

  // Reads the menu only while it is open, as the app expects.
  QsMenuOpener {
    id: source
    menu: !root.reading ? null : root.trail.length > 0 ? root.trail[root.trail.length - 1].handle : root.item.menu
  }
  PopupMenu {
    id: popup
    shell: root.shell
    host: root.window
    target: root
    title: root.trail.length > 0 ? root.trail[root.trail.length - 1].title : ""
    entries: source.children ? source.children.values.map(function(row) {
      return { title: row.text, separator: row.isSeparator, enabled: row.enabled, opens: row.hasChildren, handle: row,
        checked: row.buttonType === QsMenuButtonType.None ? undefined : row.checkState === Qt.Checked }
    }) : []
    onVisibleChanged: {
      if (visible) root.reading = true
      else Qt.callLater(function() { root.reading = popup.visible })
    }
    onChosen: function(entry) { entry.handle.triggered() }
    onEntered: function(entry) { root.trail = root.trail.concat([entry]) }
    onWentBack: root.trail = root.trail.slice(0, -1)
  }
}
