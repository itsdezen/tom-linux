import QtQuick
import "../ui"
import "../settings"
import "../models/HelpModel.js" as Model
import "../models/MessageModel.js" as Message
import "../models/UiStateModel.js" as State

// The report at a glance, a button to copy it, and all of its text.
Item {
  id: root

  required property var shell
  readonly property var help: shell.help
  readonly property var rows: help.report ? Model.summary(help.report, shell.i18n.t, Message.hint) : []
  readonly property var state: State.diagnostics({ report: !!help.report, gathering: help.gathering, error: help.error }, shell.i18n.t)
  readonly property int gap: shell.theme.geometry.spacing
  property bool all: false

  Column {
    id: heading
    anchors { left: parent.left; right: parent.right; rightMargin: 40 }
    spacing: 2
    Label { shell: root.shell; text: shell.i18n.t("shell.help.get_help", {}, "Get Help"); font.bold: true; scaleBy: 1.6 }
    Label {
      shell: root.shell
      width: parent.width
      text: shell.i18n.t("shell.help.diagnostics_intro", {}, "Copy this report into your question. It is made on this computer, and nothing is sent. It leaves out names, serial numbers and addresses.")
      color: shell.theme.colors.muted
      wrapMode: Text.Wrap
    }
  }

  PageScroller {
    objectName: "help-page"
    anchors { top: heading.bottom; topMargin: root.gap * 2; left: parent.left; right: parent.right; bottom: parent.bottom }
    contentHeight: body.implicitHeight + root.shell.skin.space.xl

    Column {
      id: body
      width: parent.width
      spacing: root.gap * 2

      StateNotice { objectName: "diagnostics-state"; shell: root.shell; width: parent.width; state: root.state }

      Group {
        shell: root.shell
        width: body.width
        visible: root.rows.length > 0
        Repeater {
          model: root.rows
          Item {
            id: row
            required property var modelData
            required property int index
            width: body.width
            height: fact.height
            Fact {
              id: fact
              shell: root.shell
              anchors { left: parent.left; leftMargin: 24; right: parent.right }
              title: row.modelData.title
              detail: row.modelData.detail
            }
            Rectangle { visible: row.index > 0; width: parent.width; height: 1; color: root.shell.theme.colors.border }
            Glyph {
              anchors { left: parent.left; leftMargin: 14; top: parent.top; topMargin: 14 }
              name: row.modelData.good === true ? "check" : "info"
              color: row.modelData.good === false ? root.shell.theme.colors.red
                : row.modelData.good ? root.shell.theme.colors.green : root.shell.theme.colors.muted
              Accessible.role: Accessible.StaticText
              Accessible.name: row.modelData.good === false ? shell.i18n.t("shell.help.needs_attention", {}, "Needs attention") : ""
            }
          }
        }
      }

      Flow {
        width: parent.width
        spacing: root.gap
        PanelButton {
          objectName: "copy-diagnostics"
          shell: root.shell
          height: 32
          primary: true
          enabled: !!root.help.report && !root.help.gathering
          label: root.help.copied ? shell.i18n.t("shell.common.copied", {}, "Copied") : shell.i18n.t("shell.help.copy_diagnostics", {}, "Copy diagnostics")
          onClicked: root.help.copyReport()
        }
        PanelButton {
          objectName: "show-report"
          shell: root.shell
          height: 32
          enabled: !!root.help.report
          label: root.all ? shell.i18n.t("shell.help.hide_text", {}, "Hide the text") : shell.i18n.t("shell.help.show_text", {}, "Show the text")
          onClicked: root.all = !root.all
        }
        PanelButton {
          objectName: "gather-again"
          shell: root.shell
          height: 32
          enabled: !root.help.gathering
          label: root.help.gathering ? shell.i18n.t("shell.common.reading", {}, "Reading\u2026") : shell.i18n.t("shell.help.read_again", {}, "Read again")
          onClicked: root.help.gather()
        }
      }

      Rectangle {
        width: parent.width
        height: text.height + 24
        visible: root.all && !!root.help.report
        radius: root.shell.skin.radius.card
        color: root.shell.theme.colors.surface
        border.width: 1
        border.color: root.shell.theme.colors.border
        Label {
          id: text
          shell: root.shell
          x: 12
          y: 12
          width: body.width - 24
          text: root.help.report ? root.help.report.text : ""
          font.family: shell.theme.typography.mono_family
          wrapMode: Text.WrapAnywhere
          scaleBy: 0.88
        }
      }
    }
  }
}
