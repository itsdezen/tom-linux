import QtQuick
import "../ui"
import "../models/ManualModel.js" as Model
import "../models/UiStateModel.js" as State

// The user manual, read from the file that came with Tom: its contents, or one
// chapter. Nothing is started for it, and no link leads out of it.
Item {
  id: root

  required property var shell
  readonly property var help: shell.help
  readonly property var manual: help.manual
  // -1 is the contents.
  readonly property int at: Model.chapterOf(manual, help.section)
  readonly property var chapter: at >= 0 ? manual.chapters[at] : null
  readonly property var state: State.helpManual(manual, help.manualPath, shell.i18n.t)
  readonly property var look: ({ mono: shell.theme.typography.mono_family, link: String(shell.theme.colors.accent) })
  readonly property int gap: shell.theme.geometry.spacing

  onAtChanged: scroller.contentY = 0

  // The row or link that was used goes away with its page, so the text takes
  // the keyboard: it scrolls with the keys, and Escape still closes Help.
  function turn(anchor) {
    help.show("manual", anchor)
    scroller.forceActiveFocus()
  }
  function turnTo(index) { turn(manual.chapters[index].id) }

  Column {
    id: heading
    anchors { left: parent.left; right: parent.right; rightMargin: 40 }
    spacing: root.gap
    Label {
      objectName: "manual-title"
      shell: root.shell
      width: parent.width
      text: root.chapter ? root.chapter.title : root.shell.i18n.t("shell.help.manual_title", {}, "User Manual")
      font.bold: true
      scaleBy: 1.6
      Accessible.role: Accessible.Heading
      Accessible.name: text
    }
    Label {
      shell: root.shell
      width: parent.width
      visible: !root.chapter
      text: root.shell.i18n.t("shell.help.manual_intro", {}, "Everything about Tom, as it came with this version. It works offline and is written in English.")
      color: shell.theme.colors.muted
      wrapMode: Text.Wrap
    }
    StateNotice { objectName: "manual-state"; shell: root.shell; width: parent.width; state: root.state }
    PanelButton {
      objectName: "manual-retry"
      shell: root.shell
      height: 32
      visible: !root.manual
      label: root.shell.i18n.t("shell.common.try_again", {}, "Try again")
      onClicked: root.help.readManual()
    }
    Row {
      visible: !!root.chapter
      spacing: root.gap
      PanelButton {
        objectName: "manual-contents"
        shell: root.shell
        glyph: "back"
        label: root.shell.i18n.t("shell.help.manual_contents", {}, "Contents")
        onClicked: root.turn("")
      }
      PanelButton {
        objectName: "manual-previous"
        shell: root.shell
        enabled: root.at > 0
        label: root.shell.i18n.t("shell.help.manual_previous", {}, "Previous")
        onClicked: root.turnTo(root.at - 1)
      }
      PanelButton {
        objectName: "manual-next"
        shell: root.shell
        enabled: !!root.manual && root.at < root.manual.chapters.length - 1
        label: root.shell.i18n.t("shell.help.manual_next", {}, "Next")
        onClicked: root.turnTo(root.at + 1)
      }
    }
  }

  PageScroller {
    id: scroller
    objectName: "manual-page"
    anchors { top: heading.bottom; topMargin: root.gap * 2; left: parent.left; right: parent.right; bottom: parent.bottom }
    contentHeight: body.implicitHeight + root.shell.skin.space.xl
    visible: !!root.manual
    activeFocusOnTab: true
    Accessible.role: Accessible.Document
    Accessible.name: root.chapter ? root.chapter.title : root.shell.i18n.t("shell.help.manual_title", {}, "User Manual")

    function scrollTo(y) { contentY = Math.max(0, Math.min(y, contentHeight - height)) }
    Keys.onPressed: function(event) {
      var page = height - 40
      if (event.key === Qt.Key_Down) scrollTo(contentY + 40)
      else if (event.key === Qt.Key_Up) scrollTo(contentY - 40)
      else if (event.key === Qt.Key_PageDown || event.key === Qt.Key_Space) scrollTo(contentY + page)
      else if (event.key === Qt.Key_PageUp) scrollTo(contentY - page)
      else if (event.key === Qt.Key_Home) scrollTo(0)
      else if (event.key === Qt.Key_End) scrollTo(contentHeight)
      else return
      event.accepted = true
    }

    Column {
      id: body
      width: parent.width - root.gap
      spacing: root.gap * 1.5

      Repeater {
        model: !root.manual ? [] : root.chapter ? root.chapter.blocks : root.manual.intro
        Block {
          required property var modelData
          width: body.width
          block: modelData
        }
      }
      Column {
        width: parent.width
        spacing: 2
        visible: !root.chapter
        Repeater {
          model: root.manual ? root.manual.chapters : []
          Pressable {
            id: row
            required property var modelData
            required property int index
            objectName: "manual-chapter-" + modelData.id
            shell: root.shell
            radius: shell.skin.radius.item
            width: body.width
            height: 34
            activeFocusOnTab: true
            Accessible.name: modelData.title
            onClicked: root.turnTo(index)
            Label { shell: root.shell; anchors { left: parent.left; right: arrow.left; margins: 10; verticalCenter: parent.verticalCenter } text: row.modelData.title }
            Label { id: arrow; shell: root.shell; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } text: "\u203a"; color: shell.theme.colors.muted; scaleBy: 1.2 }
          }
        }
      }
    }
  }

  Rectangle {
    objectName: "manual-focus"
    anchors { fill: scroller; margins: -6; bottomMargin: 4 }
    visible: scroller.activeFocus
    color: "transparent"
    radius: root.shell.skin.radius.field
    border.width: 2
    border.color: root.shell.theme.colors.accent
  }

  // Text of the manual: escaped by the model, with code, bold and links.
  component Words: Text {
    property string source
    text: Model.rich(source, root.look)
    textFormat: Text.RichText
    wrapMode: Text.Wrap
    color: root.shell.theme.colors.foreground
    font.family: root.shell.theme.typography.ui_family
    font.pointSize: root.shell.theme.typography.ui_size
    Accessible.role: Accessible.StaticText
    Accessible.name: Model.plain(source)
    onLinkActivated: function(link) { if (link.charAt(0) === "#") root.turn(link.slice(1)) }
    HoverHandler { enabled: parent.hoveredLink !== ""; cursorShape: Qt.PointingHandCursor }
  }

  component Block: Loader {
    id: holder
    property var block
    sourceComponent: block.kind === "heading" ? subheading : block.kind === "item" ? item : block.kind === "quote" ? quote
      : block.kind === "code" ? code : block.kind === "table" ? table : paragraph

    Component { id: paragraph; Words { source: holder.block.text } }
    Component {
      id: subheading
      Label {
        readonly property bool wanted: root.help.section === holder.block.id
        shell: root.shell
        text: holder.block.text
        color: wanted ? shell.theme.colors.accent : shell.theme.colors.foreground
        font.bold: true
        scaleBy: 1.15
        wrapMode: Text.Wrap
        Accessible.role: Accessible.Heading
        Accessible.name: text
        onWantedChanged: if (wanted) scroller.revealLater(this)
        Component.onCompleted: if (wanted) scroller.revealLater(this)
      }
    }
    Component {
      id: item
      Row {
        leftPadding: holder.block.depth * 16
        Label { shell: root.shell; width: 24; text: holder.block.marker; color: shell.theme.colors.muted }
        Words { width: holder.width - 24 - holder.block.depth * 16; source: holder.block.text }
      }
    }
    Component {
      id: quote
      Rectangle {
        implicitHeight: quoted.implicitHeight + 20
        radius: root.shell.skin.radius.field
        color: root.shell.theme.colors.surface
        Words { id: quoted; x: 12; y: 10; width: parent.width - 24; source: holder.block.text }
      }
    }
    Component { id: code; HelpBlock { shell: root.shell; block: ({ command: holder.block.text }); keys: ({}) } }
    Component {
      id: table
      Column {
        Repeater {
          model: [holder.block.head].concat(holder.block.rows)
          Item {
            id: line
            required property var modelData
            required property int index
            width: holder.width
            height: columns.implicitHeight + 12
            Rectangle { visible: line.index > 0; width: parent.width; height: 1; color: root.shell.theme.colors.border }
            Row {
              id: columns
              y: 6
              spacing: root.gap * 1.5
              Repeater {
                model: line.modelData
                Words {
                  required property string modelData
                  width: (line.width - columns.spacing * (line.modelData.length - 1)) / line.modelData.length
                  source: modelData
                  font.bold: line.index === 0
                }
              }
            }
          }
        }
      }
    }
  }
}
