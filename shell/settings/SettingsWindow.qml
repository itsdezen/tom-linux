import QtQuick
import Quickshell
import Quickshell.Wayland
import "../ui"

// The Settings window: a searchable grouped sidebar and one page. It is a
// normal window that Hyprland manages like any other.
FloatingWindow {
  id: root

  required property var shell
  readonly property var settings: shell.settings
  readonly property int gap: shell.theme.geometry.spacing

  title: shell.i18n.t("shell.settings.title", {}, "Settings")
  color: shell.theme.colors.background
  implicitWidth: 920
  implicitHeight: 660
  minimumSize: Qt.size(640, 440)
  onClosed: settings.close()

  property Item lastFocused: null
  property Item returnTo: null
  Connections {
    target: root.settings
    function onQuestionChanged() {
      if (root.settings.question) {
        root.returnTo = root.lastFocused
      } else if (root.returnTo) {
        var item = root.returnTo
        root.returnTo = null
        Qt.callLater(function() {
          if (item && item.visible && item.enabled && !root.settings.question) item.forceActiveFocus()
        })
      }
    }
  }

  Item {
    anchors.fill: parent
    enabled: !root.settings.question && !recorder.active
    Window.onActiveFocusItemChanged: if (root.settings && !root.settings.question) root.lastFocused = Window.activeFocusItem
    Keys.onEscapePressed: root.settings.close()

    Rectangle {
      id: side
      width: Math.round(Math.min(224 * Math.max(1, root.shell.theme.typography.ui_size / 11), root.width * 0.36))
      height: parent.height
      color: root.shell.theme.colors.surface

      Sidebar {
        anchors { fill: parent; margins: root.shell.skin.space.m; topMargin: root.shell.skin.space.m; bottomMargin: root.shell.skin.space.s }
        shell: root.shell
      }
    }

    Page {
      anchors { left: side.right; right: parent.right; top: parent.top; bottom: parent.bottom; margins: root.shell.skin.space.xl; topMargin: root.shell.skin.space.l + root.shell.skin.space.xs; bottomMargin: 0 }
      shell: root.shell
    }
  }

  Loader {
    anchors.fill: parent
    active: !!root.settings.question
    sourceComponent: ResetQuestion { shell: root.shell }
  }

  Loader {
    id: recorder
    anchors.fill: parent
    active: !!root.shell.shortcutEditor.recording
    sourceComponent: ShortcutRecorder { shell: root.shell }
  }
  ShortcutInhibitor {
    window: root
    enabled: recorder.active && !root.shell.shortcutEditor.conflict
  }
}
