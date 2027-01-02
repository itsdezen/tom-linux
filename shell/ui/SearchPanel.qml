import QtQuick
import Quickshell
import "../models/AppModel.js" as AppModel
import "../models/SearchModel.js" as SearchModel

// Search field and results: installed apps, open windows, settings, actions,
// shortcuts and a calculator. The arrow keys and Tab move, Enter chooses.
// Spacious, it is a large field with the results under headings; compact, a
// field and a dense list.
Column {
  id: root

  required property var shell
  property string placeholder: shell.i18n.t("shell.common.search", {}, "Search")
  property int limit: 8
  // Whether apps are listed before anything is typed.
  property bool listAll: false
  // Whether apps are limited to the everyday launcher grid's entries.
  property bool launcherOnly: false
  // How tall the results may get.
  property real maximumHeight: 420
  readonly property bool spacious: shell.skin.layout.search.layout === "spacious"
  readonly property bool searching: field.text.trim() !== ""
  readonly property var results: !searching && !listAll ? []
    : SearchModel.results(field.text, launcherOnly ? shell.apps.launcherApps : shell.apps.list, shell.actions.leaves, AppModel.fold, limit, shell.i18n.t, {
      windows: shell.windows.list, shortcuts: shell.shortcuts.localized
    })
  // Only what was typed moves the selection back; a new window title does not.
  readonly property string query: field.text
  property int selected: 0

  objectName: "search-panel"
  onQueryChanged: selected = 0
  onResultsChanged: selected = Math.min(selected, Math.max(results.length - 1, 0))
  spacing: root.shell.skin.space.s

  function choose(row) {
    if (!row) return
    if (row.kind === "action") {
      shell.actions.run(row.id)
      return
    }
    if (row.kind === "shortcut") {
      shell.surfaces.open("shortcuts", shell.surfaces.screen)
      return
    }
    // The window gets the keyboard only once search has let go of it.
    shell.surfaces.close()
    if (row.kind === "app") shell.apps.launch(row.id)
    else if (row.kind === "window") row.handle.activate()
    else Quickshell.clipboardText = row.id
  }

  SearchField {
    id: field
    width: root.width
    shell: root.shell
    objectName: "search-field"
    large: root.spacious
    framed: !large
    tabMoves: true
    placeholder: root.placeholder
    onMoved: function(step) {
      root.selected = Math.min(Math.max(root.selected + step, 0), Math.max(root.results.length - 1, 0))
      list.positionViewAtIndex(root.selected, ListView.Contain)
    }
    onAccepted: {
      if (root.results.length > 0) root.choose(root.results[root.selected])
      else if (root.searching) more.clicked()
    }
  }
  Item {
    visible: root.spacious && (root.results.length > 0 || more.visible)
    width: root.width
    height: root.shell.skin.space.xs
  }

  PickerRow {
    id: more
    objectName: "search-more"
    shell: root.shell
    width: root.width
    visible: root.searching && root.results.length === 0
    glyph: "store"
    title: root.shell.i18n.t("shell.search.nothing", { query: field.text.trim() }, "Nothing found for \"" + field.text.trim() + "\"")
    detail: root.shell.i18n.t("shell.search.install", {}, "Look in Install Software")
    onClicked: {
      root.shell.surfaces.close()
      root.shell.catalog.open("")
    }
  }

  ListView {
    id: list
    width: root.width
    height: Math.min(contentHeight, root.maximumHeight)
    visible: count > 0
    clip: true
    model: root.results

    delegate: Item {
      id: slot
      required property var modelData
      required property int index
      readonly property bool first: index === 0 || root.results[index - 1].group !== modelData.group
      readonly property bool headed: first && root.spacious

      width: list.width
      height: row.height + (headed ? 26 : 0)

      Label {
        shell: root.shell
        visible: slot.headed
        x: shell.skin.space.m
        height: 26
        text: slot.modelData.group
        color: shell.theme.colors.muted
        font.bold: true
        scaleBy: 0.78
      }
      Pressable {
        id: row
        shell: root.shell
        objectName: "result-" + slot.modelData.id
        anchors.bottom: parent.bottom
        radius: shell.skin.radius.item
        width: parent.width
        height: root.spacious ? 42 : 38
        highlighted: slot.index === root.selected
        Accessible.role: Accessible.ListItem
        Accessible.name: slot.modelData.title
        Accessible.description: slot.modelData.group
        Accessible.selected: highlighted
        onClicked: root.choose(slot.modelData)

        AppIcon {
          id: appIcon
          shell: root.shell
          visible: slot.modelData.kind === "app" || slot.modelData.kind === "window"
          anchors { left: parent.left; leftMargin: shell.skin.space.m; verticalCenter: parent.verticalCenter }
          size: root.spacious ? 26 : 22
          icon: slot.modelData.icon
          name: slot.modelData.appName || slot.modelData.title
        }
        Glyph {
          visible: !appIcon.visible
          anchors.centerIn: appIcon
          name: slot.modelData.glyph
          color: title.color
          size: 18
        }
        Label {
          id: title
          shell: root.shell
          anchors { left: appIcon.right; leftMargin: shell.skin.space.m; verticalCenter: parent.verticalCenter }
          width: Math.min(implicitWidth, row.width * 0.6)
          text: slot.modelData.title
          color: row.highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
        }
        Label {
          shell: root.shell
          anchors { right: parent.right; rightMargin: shell.skin.space.m; left: title.right; leftMargin: shell.skin.space.m; verticalCenter: parent.verticalCenter }
          horizontalAlignment: Text.AlignRight
          text: slot.modelData.subtitle || (slot.first && !root.spacious ? slot.modelData.group : "")
          color: row.highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.muted
          scaleBy: 0.9
        }
      }
    }
  }
}
