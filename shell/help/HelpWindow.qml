import QtQuick
import Quickshell
import "../ui"

// Help: topics with a search field, the user manual, and the diagnostics. An ordinary window,
// like Settings.
FloatingWindow {
  id: root

  required property var shell
  readonly property int gap: shell.theme.geometry.spacing

  title: shell.i18n.t("shell.help.title", {}, "Help")
  color: shell.theme.colors.background
  implicitWidth: 860
  implicitHeight: shell.windowActions.fitHeight(620)
  minimumSize: Qt.size(600, 400)
  onClosed: shell.help.close()

  Item {
    anchors.fill: parent
    Keys.onEscapePressed: root.shell.help.close()

    Rectangle {
      id: side
      // Wider for larger text.
      width: Math.round(Math.min(240 * Math.max(1, root.shell.theme.typography.ui_size / 11), root.width * 0.36))
      height: parent.height
      color: root.shell.theme.colors.surface

      HelpSidebar {
        anchors { fill: parent; margins: root.shell.skin.space.m }
        shell: root.shell
      }
    }

    Loader {
      anchors { left: side.right; right: parent.right; top: parent.top; bottom: parent.bottom; margins: root.shell.skin.space.xl; topMargin: root.shell.skin.space.l; bottomMargin: 0 }
      sourceComponent: root.shell.help.topic === "diagnostics" ? diagnostics : root.shell.help.topic === "manual" ? manual : topic
      Component { id: topic; TopicPage { shell: root.shell } }
      Component { id: manual; ManualPage { shell: root.shell } }
      Component { id: diagnostics; DiagnosticsPage { shell: root.shell } }
    }

  }
}
