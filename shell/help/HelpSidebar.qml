import QtQuick
import "../ui"
import "../models/AppModel.js" as AppModel
import "../models/HelpModel.js" as Model
import "../models/SearchModel.js" as SearchModel
import "../models/UiStateModel.js" as State

// Search field and topics; the manual and "Get Help" stay below them. The arrow keys and
// Enter work without leaving the field.
Item {
  id: root

  required property var shell
  readonly property var help: shell.help
  readonly property bool searching: field.text.trim() !== ""
  readonly property var rows: Model.search(help.topics, field.text, Model.keys(shell.shortcuts.localized), SearchModel.rank, AppModel.fold)
  readonly property var state: State.helpSidebar({ topics: help.topics.length, searching: root.searching, rows: root.rows.length }, shell.i18n.t)
  property int selected: 0

  onRowsChanged: selected = 0

  function choose(row) { if (row) help.show(row.topic, row.section) }

  SearchField {
    id: field
    objectName: "help-search"
    shell: root.shell
    width: parent.width
    placeholder: root.shell.i18n.t("shell.help.search", {}, "Search help")
    Keys.onEscapePressed: text = ""
    onMoved: function(step) {
      var from = root.searching ? root.selected : root.rows.findIndex(function(row) { return row.topic === root.help.topic })
      var to = Math.min(Math.max(from + step, 0), root.rows.length - 1)
      if (root.searching) root.selected = to
      else root.choose(root.rows[to])
      list.positionViewAtIndex(Math.max(to, 0), ListView.Contain)
    }
    onAccepted: if (root.searching) root.choose(root.rows[root.selected])
  }

  StateNotice {
    objectName: "help-sidebar-state"
    shell: root.shell
    anchors { top: field.bottom; topMargin: 10; left: parent.left; right: parent.right }
    state: root.state
  }

  ListView {
    id: list
    anchors { top: field.bottom; topMargin: root.shell.theme.geometry.spacing; left: parent.left; right: parent.right; bottom: book.top; bottomMargin: root.shell.theme.geometry.spacing }
    clip: true
    model: root.rows
    delegate: Entry {
      required property var modelData
      required property int index
      width: list.width
      glyph: modelData.glyph
      title: modelData.title
      detail: modelData.detail
      highlighted: root.searching ? index === root.selected : modelData.topic === root.help.topic
      onClicked: root.choose(modelData)
    }
  }

  Entry {
    id: book
    objectName: "open-manual"
    anchors { left: parent.left; right: parent.right; bottom: ask.top }
    glyph: "document"
    title: root.shell.i18n.t("shell.help.manual_title", {}, "User Manual")
    detail: root.shell.i18n.t("shell.help.manual_detail", {}, "The full guide, offline")
    activeFocusOnTab: true
    highlighted: !root.searching && root.help.topic === "manual"
    onClicked: root.help.show("manual", "")
  }

  Entry {
    id: ask
    objectName: "get-help"
    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
    glyph: "info"
    title: root.shell.i18n.t("shell.help.get_help", {}, "Get Help")
    detail: root.shell.i18n.t("shell.help.get_help_detail", {}, "A report to copy")
    activeFocusOnTab: true
    highlighted: !root.searching && root.help.topic === "diagnostics"
    onClicked: root.help.show("diagnostics", "")
  }

  component Entry: Pressable {
    id: row
    property string glyph
    property string title
    property string detail

    shell: root.shell
    radius: shell.skin.radius.item
    height: Math.max(detail ? 44 : 34, texts.implicitHeight + 12)
    Accessible.name: title + (detail ? ", " + detail : "")

    Glyph {
      id: icon
      anchors { left: parent.left; leftMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
      name: row.glyph
      color: name.color
    }
    Column {
      id: texts
      anchors { left: icon.right; leftMargin: root.shell.skin.space.m; right: parent.right; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
      Label {
        id: name
        shell: root.shell
        width: parent.width
        text: row.title
        wrapMode: Text.Wrap
        color: row.highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
      }
      Label {
        shell: root.shell
        width: parent.width
        visible: text !== ""
        text: row.detail
        wrapMode: Text.Wrap
        color: row.highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.muted
        scaleBy: 0.85
      }
    }
  }
}
