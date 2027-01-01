import QtQuick
import "../ui"
import "../models/AppModel.js" as AppModel
import "../models/SearchModel.js" as SearchModel
import "../models/SettingsModel.js" as Model

// Search and the pages grouped by purpose. Typing lists matching pages and
// settings; the arrow keys and Enter work without leaving the field.
Item {
  id: root

  required property var shell
  readonly property var settings: shell.settings
  readonly property bool searching: field.text.trim() !== ""
  // Flat page/search rows for keyboard navigation, and the same rows with a
  // gap between the groups for the list.
  readonly property var rows: Model.search(settings.view, field.text, SearchModel.rank, AppModel.fold)
  readonly property var shown: searching ? rows : grouped(rows)
  property int selected: 0

  onRowsChanged: selected = 0

  function grouped(rows) {
    var result = [], last = ""
    rows.forEach(function(row) {
      var page = Model.byId(root.settings.view.pages, row.page)
      var group = page && page.group ? page.group : ""
      if (last && group !== last) result.push({ gap: true })
      last = group
      result.push(row)
    })
    return result
  }

  function shownIndex(pageId) {
    for (var i = 0; i < shown.length; i++) if (shown[i].page === pageId && !shown[i].key) return i
    return 0
  }

  function choose(row) {
    if (row) settings.show(row.page, row.key)
  }

  Connections {
    target: root.settings
    function onPageChanged() {
      // Opened from elsewhere: a search that does not have the page would hide it.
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
    placeholder: root.shell.i18n.t("shell.settings.search", {}, "Search settings")
    Keys.onEscapePressed: text = ""
    // While searching the arrows move through the results; otherwise they
    // turn the pages.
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
    anchors { top: field.bottom; topMargin: shell.skin.space.l; left: parent.left; leftMargin: shell.skin.space.m }
    visible: root.rows.length === 0
    text: root.shell.i18n.t("shell.settings.no_results", {}, "No results")
    color: root.shell.theme.colors.muted
  }

  ListView {
    id: list
    anchors { top: field.bottom; topMargin: root.shell.skin.space.s; left: parent.left; right: parent.right; bottom: parent.bottom }
    clip: true
    bottomMargin: root.shell.skin.space.m
    model: root.shown
    currentIndex: root.searching ? root.selected : -1

    delegate: Item {
      id: slot
      required property var modelData
      required property int index
      readonly property bool gap: !!modelData.gap
      
      width: list.width
      height: gap ? root.shell.skin.space.s : row.height

      Pressable {
        id: row
        visible: !slot.gap
        readonly property bool highlightedRow: root.searching
          ? index === root.selected
          : slot.modelData.page === root.settings.page && !slot.modelData.key
        readonly property color ink: highlightedRow ? root.shell.theme.colors.selection_foreground : root.shell.theme.colors.foreground

        shell: root.shell
        objectName: slot.modelData.key ? "search-" + slot.modelData.key : "settings-page-" + slot.modelData.page
        width: list.width
        height: slot.modelData.detail ? 46 : 32
        radius: root.shell.skin.radius.item
        highlighted: highlightedRow
        activeFocusOnTab: false
        Accessible.name: (slot.modelData.title || "") + (slot.modelData.detail ? ", " + slot.modelData.detail : "")
        onClicked: root.choose(slot.modelData)

        Rectangle {
          id: badge
          anchors { left: parent.left; leftMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
          width: 24
          height: 24
          radius: Math.min(root.shell.skin.radius.item, 8)
          color: row.highlightedRow ? root.shell.theme.colors.accent : Qt.alpha(root.shell.theme.colors.foreground, 0.08)
          Glyph {
            anchors.centerIn: parent
            name: slot.modelData.glyph || ""
            size: 14
            color: row.highlightedRow ? root.shell.theme.colors.accent_foreground : root.shell.theme.colors.foreground
          }
        }
        Column {
          anchors { left: badge.right; leftMargin: root.shell.skin.space.s; right: parent.right; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
          spacing: 1
          Label {
            shell: root.shell
            width: parent.width
            text: slot.modelData.title || ""
            color: row.ink
            font.bold: row.highlightedRow
          }
          Label {
            shell: root.shell
            width: parent.width
            visible: text !== ""
            text: slot.modelData.detail || ""
            color: row.highlightedRow ? root.shell.theme.colors.selection_foreground : root.shell.theme.colors.muted
            scaleBy: 0.82
            opacity: row.highlightedRow ? 0.8 : 1
          }
        }
      }
    }
  }
}
