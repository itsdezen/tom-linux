import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "services"
import "ui"

// One question with a list, for bin/tom-menu-select, which describes what is
// asked in TOM_MENU_SELECT and reads the answer from TOM_MENU_SELECT_RESULT.
ShellRoot {
  id: root

  readonly property alias config: config
  readonly property alias skin: skin
  readonly property alias i18n: i18n
  readonly property var theme: config.theme
  readonly property var request: JSON.parse(Quickshell.env("TOM_MENU_SELECT") || "{}")
  readonly property bool multiple: request.multiple === true
  property var chosen: request.selected || []
  readonly property bool changing: changer.running

  // null is no choice.
  function finish(result) {
    if (changing) return
    answer.setText(JSON.stringify({ chosen: result }))
    Qt.quit()
  }
  function choose(value) {
    if (changing) return
    if (!multiple) return finish([value])
    var next = chosen.indexOf(value) >= 0 ? chosen.filter(function(item) { return item !== value }) : chosen.concat([value])
    if (!request.change || request.change.length === 0) {
      chosen = next
      return
    }
    changer.command = request.change.concat([JSON.stringify(next)])
    changer.running = true
  }

  Config { id: config }
  Skin { id: skin; config: config }
  I18n { id: i18n; config: config }

  FileView {
    id: answer
    path: Quickshell.env("TOM_MENU_SELECT_RESULT") || ""
    blockWrites: true
    printErrors: false
  }
  // The command itself says why a change failed.
  Process {
    id: changer
    stdout: StdioCollector { id: applied }
    onExited: function(code) { if (code === 0) root.chosen = JSON.parse(applied.text) }
  }

  PanelWindow {
    id: panel
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "tom-menu-select"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    anchors { top: true; bottom: true; left: true; right: true }

    Dialog {
      anchors.fill: parent
      shell: root
      name: "select"
      title: root.request.title || ""
      focusCancel: false
      cancel: root.multiple ? "" : root.i18n.t("shell.common.cancel", {}, "Cancel")
      accept: root.multiple ? root.i18n.t("shell.common.done", {}, "Done") : ""
      ready: !root.changing
      onCancelled: root.finish(null)
      onAccepted: root.finish(root.chosen)

      OptionList {
        shell: root
        width: parent.width
        maximumHeight: Math.max(108, Math.min(480, panel.height - 280))
        options: (root.request.options || []).map(function(label) { return { value: label, label: label } })
        value: root.multiple ? undefined : root.chosen[0]
        values: root.multiple ? root.chosen : null
        onChosen: function(value) { root.choose(value) }
      }
    }
  }
}
