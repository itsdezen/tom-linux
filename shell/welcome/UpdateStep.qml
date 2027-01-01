import QtQuick
import "../ui"
import "../settings"
import "../models/SystemModel.js" as Model

// The last check, a button for a new one, and what to do about the result.
Column {
  id: root

  required property var shell
  readonly property var updates: shell.updates
  readonly property var status: updates.data
  readonly property bool found: !!status && status.count > 0

  spacing: shell.theme.geometry.spacing * 2

  Group {
    shell: root.shell
    width: root.width
    Fact {
      shell: root.shell
      width: parent.width
      title: Model.headline(root.status, root.updates.checking, root.shell.i18n.t)
      detail: root.updates.error || Model.problemText(root.status, root.updates.now, root.shell.i18n.t) || Model.checkedText(root.status, root.updates.now, root.shell.i18n.t)
      detailColor: root.updates.error || root.status && root.status.problem ? shell.theme.colors.red : shell.theme.colors.muted
      action: root.status && !root.updates.checking ? root.shell.i18n.t("shell.settings.updates_check_now", {}, "Check now") : ""
      onActed: root.updates.check()
    }
    Fact {
      shell: root.shell
      width: parent.width
      divided: true
      visible: root.found
      height: visible ? implicitHeight : 0
      title: root.shell.i18n.t("shell.settings.updates_install_terminal", {}, "Install them later in a terminal")
      detail: root.shell.i18n.t("shell.settings.updates_install_terminal_detail", {}, "Tom cannot install updates from a window yet. In a terminal, use: tom update apply")
      action: root.shell.i18n.t("shell.common.copy", {}, "Copy")
      onActed: root.shell.settings.copy("tom update apply")
    }
  }
  Label {
    shell: root.shell
    width: parent.width
    text: root.shell.i18n.t("shell.settings.updates_find_again", {}, "You find this again in Settings, under Updates.")
    color: shell.theme.colors.muted
    wrapMode: Text.Wrap
    scaleBy: 0.92
  }
}
