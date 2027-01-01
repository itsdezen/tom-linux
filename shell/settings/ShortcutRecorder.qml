import QtQuick
import "../ui"
import "../models/ShortcutModel.js" as ShortcutModel

// Waits for a key combination. If another action has it, asks before taking
// it. Escape or a click outside leaves everything as it was.
Dialog {
  id: root

  readonly property var editor: shell.shortcutEditor
  readonly property var recording: editor.recording || ({ title: "", old: "" })
  readonly property var conflict: editor.conflict
  function words(keys) { return ShortcutModel.keysText(keys, shell.i18n.t) }
  readonly property string shown: conflict ? words(conflict.shortcut) : editor.held.length > 0 ? editor.held.join("+") + "+\u2026" : shell.i18n.t("shell.settings.recording_press_keys", {}, "Press the keys")

  name: "shortcut"
  wide: 440
  title: recording.old
    ? shell.i18n.t("shell.settings.recording_replace", { old: words(recording.old), title: recording.title }, "Replace " + words(recording.old) + " for \"" + recording.title + "\"")
    : shell.i18n.t("shell.settings.recording_new", { title: recording.title }, "New shortcut for \"" + recording.title + "\"")
  // Every key belongs to the recording, so there are buttons only for a conflict.
  focusCancel: false
  cancel: conflict ? shell.i18n.t("shell.common.cancel", {}, "Cancel") : ""
  other: conflict ? shell.i18n.t("shell.settings.other_keys", {}, "Other keys") : ""
  accept: conflict ? shell.i18n.t("shell.settings.use_here", {}, "Use here") : ""
  onOutside: editor.cancel()
  onCancelled: editor.cancel()
  onAlternative: editor.retry()
  onAccepted: editor.use(conflict.shortcut)
  says: shell.i18n.t("shell.settings.recording", { title: root.recording.title }, "Press the new shortcut for " + root.recording.title + ". Escape cancels.")
  Component.onCompleted: listener.forceActiveFocus()
  onConflictChanged: Qt.callLater(function() { (root.conflict ? root.acceptButton : listener).forceActiveFocus() })

  // Every key belongs to the recording, also Tab and Enter.
  Item {
    id: listener
    objectName: "shortcut-listener"
    Accessible.role: Accessible.StaticText
    Accessible.name: shell.i18n.t("shell.settings.recording", { title: root.recording.title }, "Press the new shortcut for " + root.recording.title + ". Escape cancels.")
    Keys.onShortcutOverride: function(event) { event.accepted = true }
    Keys.onPressed: function(event) {
      event.accepted = true
      if (!event.isAutoRepeat) root.editor.press(event.key, event.modifiers, event.nativeScanCode)
    }
    Keys.onReleased: function(event) {
      event.accepted = true
      root.editor.held = []
    }
  }

  Label {
    shell: root.shell
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    text: root.shown
    color: root.conflict || root.editor.held.length > 0 ? shell.theme.colors.accent : shell.theme.colors.muted
    scaleBy: 1.6
  }
  Label {
    shell: root.shell
    width: parent.width
    text: root.conflict
      ? root.shell.i18n.t("shell.settings.recording_conflict", { owner: root.conflict.owner }, "\"" + root.conflict.owner + "\" uses this now and would lose it.")
      : root.editor.problem || root.shell.i18n.t("shell.settings.recording_escape", {}, "Escape cancels.")
    color: root.editor.problem && !root.conflict ? shell.theme.colors.red : shell.theme.colors.muted
    wrapMode: Text.Wrap
    scaleBy: 0.9
  }
}
