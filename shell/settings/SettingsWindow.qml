import QtQuick
import Quickshell
import Quickshell.Wayland
import "../ui"

// The Settings window: a searchable sidebar and one page. It is a normal
// window that Hyprland manages like any other.
FloatingWindow {
  id: root

  required property var shell
  readonly property var settings: shell.settings
  readonly property int gap: shell.theme.geometry.spacing

  title: shell.i18n.t("shell.settings.title", {}, "Settings")
  color: shell.theme.colors.background
  implicitWidth: 900
  implicitHeight: 640
  minimumSize: Qt.size(640, 420)
  onClosed: settings.close()

  // Put the keyboard back where it was after a reset question closes. The
  // question takes the focus as it opens, so the last one before is kept.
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

  // Behind the question everything is out of reach, for the pointer and keys.
  Item {
    anchors.fill: parent
    enabled: !root.settings.question && !recorder.active
    Window.onActiveFocusItemChanged: if (root.settings && !root.settings.question) root.lastFocused = Window.activeFocusItem
    Keys.onEscapePressed: root.settings.close()

    Rectangle {
      id: side
      // Wider for larger text.
      width: Math.round(Math.min(240 * Math.max(1, root.shell.theme.typography.ui_size / 11), root.width * 0.36))
      height: parent.height
      color: root.shell.theme.colors.surface

      Sidebar {
        anchors { fill: parent; margins: root.shell.skin.space.m; bottomMargin: 0 }
        shell: root.shell
      }
    }

    Page {
      anchors { left: side.right; right: parent.right; top: parent.top; bottom: parent.bottom; margins: root.shell.skin.space.xl; topMargin: root.shell.skin.space.l; bottomMargin: 0 }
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
  // Otherwise the desktop would act on a shortcut that is in use instead of
  // passing it on.
  ShortcutInhibitor {
    window: root
    enabled: recorder.active && !root.shell.shortcutEditor.conflict
  }
}
