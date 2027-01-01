import QtQuick
import "../ui"
import "../models/HelpModel.js" as Model
import "../models/UiStateModel.js" as State

// One topic: its sections, one below the other.
Item {
  id: root

  required property var shell
  readonly property var help: shell.help
  readonly property var topic: Model.byId(help.topics, help.topic)
  readonly property var keys: Model.keys(shell.shortcuts.localized)
  readonly property var state: State.helpTopic(root.topic, root.shell.i18n.t)
  readonly property int gap: shell.theme.geometry.spacing

  onTopicChanged: scroller.contentY = 0

  Column {
    id: heading
    anchors { left: parent.left; right: parent.right; rightMargin: 40 }
    spacing: 4
    Label { shell: root.shell; text: root.topic ? root.topic.title : shell.i18n.t("shell.help.title", {}, "Help"); font.bold: true; scaleBy: 1.6 }
    Label {
      shell: root.shell
      width: parent.width
      visible: !!root.topic
      text: root.topic ? root.topic.summary : ""
      color: shell.theme.colors.muted
      wrapMode: Text.Wrap
    }
    StateNotice { objectName: "help-topic-state"; shell: root.shell; width: parent.width; state: root.state }
  }

  PageScroller {
    id: scroller
    objectName: "help-page"
    anchors { top: heading.bottom; topMargin: root.gap * 2; left: parent.left; right: parent.right; bottom: parent.bottom }
    contentHeight: body.implicitHeight + root.shell.skin.space.xl

    Column {
      id: body
      width: parent.width
      spacing: root.gap * 3

      Repeater {
        model: root.topic ? root.topic.sections : []
        Column {
          id: section
          required property var modelData
          readonly property bool wanted: root.help.section === modelData.id
          width: body.width
          spacing: root.gap
          onWantedChanged: if (wanted) scroller.revealLater(this)
          Component.onCompleted: if (wanted) scroller.revealLater(this)

          Label {
            shell: root.shell
            width: parent.width
            text: section.modelData.title
            color: section.wanted ? shell.theme.colors.accent : shell.theme.colors.foreground
            font.bold: true
            scaleBy: 1.1
            wrapMode: Text.Wrap
            Accessible.role: Accessible.Heading
            Accessible.name: text
          }
          Repeater {
            model: section.modelData.blocks
            HelpBlock {
              required property var modelData
              shell: root.shell
              width: section.width
              block: modelData
              keys: root.keys
            }
          }
        }
      }
      Item { width: 1; height: root.gap }
    }
  }
}
