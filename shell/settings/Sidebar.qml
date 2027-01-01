import QtQuick
import "../ui"
import "../models/AppModel.js" as AppModel
import "../models/SearchModel.js" as SearchModel
import "../models/SettingsModel.js" as Model

// Search and the pages grouped as in a desktop settings sidebar. Typing lists
// matching pages and settings; the arrow keys and Enter work without leaving
// the field.
Item {
  id: root

  required property var shell
  readonly property var settings: shell.settings
  readonly property bool searching: field.text.trim() !== ""
  readonly property var rows: Model.search(settings.view, field.text, SearchModel.rank, AppModel.fold)
  readonly property var shown: searching ? rows : grouped(rows)
  property int selected: 0

  onRowsChanged: selected = 0

  function grouped(rows) {
    var result = [], last = ""
    rows.forEach(function(row) {
      var page = Model.byId(root.settings.view.pages, row.page)
      var group = page && page.group ? page.group : ""
      if (group !== last) result.push({ heading: true, title: group })
      last = group
      result.push(row)
    })
    return result
  }

  function shownIndex(pageId) {
    for (var i = 0; i < shown.length; i++) if (shown[i].page === pageId && !shown[i].key && !shown[i].heading) return i
    return 0
  }

  function choose(row) {
    if (row && !row.heading) settings.show(row.page, row.key)
  }

  Connections {
    target: root.settings
    function onPageChanged() {
      if (root.searching && !root.rows.some(function(row) { return row.page === root.settings.page })) field.text = ""
      if (root.searching) return
      var at = root.shownIndex(root.settings.page)
      list.positionViewAtIndex(at, ListView.Contain)
    }
  }

  SearchField {
    id: field
    objectName: "settings-search"
    shell: root.shell
    width: parent.width
    height: 34
    placeholder: root.shell.i18n.t("shell.settings.search", {}, "Search settings")
    Keys.onEscapePressed: text = ""
    onMoved: function(step) {
      var from = root.searching ? root.selected
        : root.rows.findIndex(function(row) { return row.page === root.settings.page && !row.key })
      var to = Math.min(Math.max(from + step, 0), root.rows.length - 1)
      if (root.searching) {
        root.selected = to
        list.positionViewAtIndex(to, ListView.Contain)
      } else {
        root.choose(root.rows[to])
      }
    }
    onAccepted: if (root.searching) root.choose(root.rows[root.selected])
  }

  Label {
    shell: root.shell
    anchors { top: field.bottom; topMargin: root.shell.skin.space.l; left: parent.left; leftMargin: root.shell.skin.space.m }
    visible: root.rows.length === 0
    text: root.shell.i18n.t("shell.settings.no_results", {}, "No results")
    color: root.shell.theme.colors.muted
  }

  ListView {
    id: list
    anchors { top: field.bottom; topMargin: root.shell.skin.space.s; left: parent.left; right: parent.right; bottom: parent.bottom }
    clip: true
    bottomMargin: root.shell.skin.space.s
    spacing: 0
    model: root.shown
    currentIndex: root.searching ? root.selected : -1

    delegate: Item {
      id: slot
      required property var modelData
      required property int index
      readonly property bool heading: !!modelData.heading
      width: list.width
      height: heading ? 22 : (modelData.detail ? 42 : 28)

      Label {
        visible: slot.heading
        shell: root.shell
        anchors { left: parent.left; leftMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
        text: slot.heading ? slot.modelData.title || "" : ""
        color: root.shell.theme.colors.muted
        font.bold: true
        scaleBy: 0.78
      }

      Pressable {
        id: row
        visible: !slot.heading
        readonly property bool highlightedRow: root.searching
          ? index === root.selected
          : slot.modelData.page === root.settings.page && !slot.modelData.key
        readonly property color ink: highlightedRow ? root.shell.theme.colors.selection_foreground : root.shell.theme.colors.foreground

        shell: root.shell
        objectName: slot.modelData.key ? "search-" + slot.modelData.key : "settings-page-" + slot.modelData.page
        width: list.width
        height: slot.modelData.detail ? 40 : 28
        radius: shell.skin.radius.item
        highlighted: highlightedRow
        activeFocusOnTab: false
        Accessible.name: (slot.modelData.title || "") + (slot.modelData.detail ? ", " + slot.modelData.detail : "")
        onClicked: root.choose(slot.modelData)

        Glyph {
          id: badge
          anchors { left: parent.left; leftMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
          name: slot.modelData.glyph || ""
          size: 15
          color: row.highlightedRow ? root.shell.theme.colors.selection_foreground : root.shell.theme.colors.muted
        }
        Column {
          anchors { left: badge.right; leftMargin: root.shell.skin.space.s + 2; right: parent.right; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
          spacing: 1
          Label {
            shell: root.shell
            width: parent.width
            text: slot.modelData.title || ""
            color: row.ink
            font.bold: row.highlightedRow
            elide: Text.ElideRight
          }
          Label {
            shell: root.shell
            width: parent.width
            visible: slot.modelData.detail !== undefined && slot.modelData.detail !== ""
            text: slot.modelData.detail || ""
            color: row.highlightedRow ? root.shell.theme.colors.selection_foreground : root.shell.theme.colors.muted
            scaleBy: 0.8
            elide: Text.ElideRight
            opacity: row.highlightedRow ? 0.8 : 1
          }
        }
      }
    }
  }
}
