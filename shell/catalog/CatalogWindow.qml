import QtQuick
import Quickshell
import "../ui"

// Install Software: categories and a search field, the apps or modules or
// one of them, and the change that goes on. An ordinary window, like Settings.
FloatingWindow {
  id: root

  required property var shell
  readonly property var catalog: shell.catalog
  readonly property int gap: shell.theme.geometry.spacing

  title: shell.i18n.t("shell.catalog.title", {}, "Install Software")
  color: shell.theme.colors.background
  implicitWidth: 900
  implicitHeight: 640
  minimumSize: Qt.size(620, 420)
  onClosed: catalog.close()

  function focusPage() {
    if (catalog.asking) return
    if (page.item && page.item.take) page.item.take()
    else sidebar.take()
  }

  Item {
    anchors.fill: parent
    Keys.onEscapePressed: root.catalog.close()

    Rectangle {
      id: side
      // Wider for larger text.
      width: Math.round(Math.min(220 * Math.max(1, root.shell.theme.typography.ui_size / 11), root.width * 0.36))
      height: parent.height
      color: root.shell.theme.colors.surface

      CatalogSidebar {
        id: sidebar
        anchors { fill: parent; margins: root.shell.skin.space.m }
        shell: root.shell
        enabled: !root.catalog.asking
        onMoved: function(step) { if (page.item && page.item.move) page.item.move(step) }
        onAccepted: if (page.item && page.item.choose) page.item.choose()
      }
    }

    Loader {
      id: page
      anchors { left: side.right; right: parent.right; top: parent.top; bottom: bar.top; margins: root.shell.skin.space.xl; topMargin: root.shell.skin.space.l; bottomMargin: 0 }
      enabled: !root.catalog.asking
      sourceComponent: root.catalog.item ? one : list
      // The page that had the keyboard is gone.
      // Later, because in a new window nothing can have it yet.
      onLoaded: Qt.callLater(root.focusPage)
      Component { id: list; AppList { shell: root.shell } }
      Component { id: one; AppPage { shell: root.shell } }
    }

    JobBar {
      id: bar
      shell: root.shell
      anchors { left: side.right; right: parent.right; bottom: parent.bottom }
      enabled: !root.catalog.asking
    }

    Loader {
      anchors.fill: parent
      active: root.catalog.asking
      sourceComponent: ChangeQuestion { shell: root.shell }
      // The question had the keyboard.
      onActiveChanged: if (!active && page.item && page.item.take) page.item.take()
    }
  }
}
