import QtQuick
import "../ui"
import "../settings"

// The seeded template packages that were skipped or missing at install time.
// Installing them always needs the button here; nothing is installed on its own.
Column {
  id: root

  required property var shell
  readonly property var welcome: shell.welcome
  readonly property var missing: welcome.missingTools
  readonly property var installed: welcome.toolsData && welcome.toolsData.present ? welcome.toolsData.present : []
  readonly property bool done: missing.length === 0
  readonly property int gap: shell.skin.space.l

  spacing: gap

  Label {
    shell: root.shell
    width: parent.width
    text: shell.i18n.t("shell.welcome.tools_intro", {}, "These tools match the configuration files Tom placed in your home folder. Install the missing ones now that the computer is online.")
    color: shell.theme.colors.muted
    wrapMode: Text.Wrap
    scaleBy: 0.92
  }

  Group {
    shell: root.shell
    width: parent.width
    Repeater {
      model: root.welcome.toolsData && root.welcome.toolsData.packages ? root.welcome.toolsData.packages : []
      Fact {
        required property var modelData
        required property int index
        shell: root.shell
        width: parent.width
        divided: index > 0
        title: modelData.package
        value: root.missing.indexOf(modelData.package) >= 0
          ? shell.i18n.t("shell.welcome.tools_missing", {}, "missing")
          : shell.i18n.t("shell.welcome.tools_installed", {}, "installed")
        detail: modelData.configs && modelData.configs.length > 0 ? modelData.configs.join(", ") : ""
        detailColor: root.missing.indexOf(modelData.package) >= 0 ? shell.theme.colors.foreground : shell.theme.colors.muted
      }
    }
  }

  Notice {
    objectName: "welcome-tools-notice"
    shell: root.shell
    width: parent.width
    problem: true
    text: root.welcome.toolsError
  }

  Label {
    objectName: "welcome-tools-status"
    shell: root.shell
    width: parent.width
    visible: text !== ""
    text: root.done
      ? shell.i18n.t("shell.welcome.tools_all_installed", {}, "All the recommended tools are installed.")
      : shell.i18n.t("shell.welcome.tools_missing_count", { count: root.missing.length }, "Missing tools: " + root.missing.length)
    color: root.done ? shell.theme.colors.green : shell.theme.colors.muted
    wrapMode: Text.Wrap
    scaleBy: 0.92
  }

  Row {
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: root.gap
    PanelButton {
      objectName: "welcome-tools-install"
      shell: root.shell
      visible: !root.done
      enabled: !root.welcome.toolsBusy
      primary: true
      label: root.welcome.toolsBusy
        ? shell.i18n.t("shell.welcome.tools_installing", {}, "Installing\u2026")
        : shell.i18n.t("shell.welcome.tools_install", {}, "Install missing tools")
      Accessible.name: label
      onClicked: root.welcome.installTools()
    }
    PanelButton {
      objectName: "welcome-tools-skip"
      shell: root.shell
      visible: !root.done
      enabled: !root.welcome.toolsBusy
      label: shell.i18n.t("shell.welcome.tools_not_now", {}, "Not now")
      Accessible.name: label
      onClicked: root.welcome.next()
    }
  }
}
