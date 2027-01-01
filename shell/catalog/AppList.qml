import QtQuick
import "../ui"
import "../models/AppModel.js" as AppModel
import "../models/CatalogModel.js" as Model
import "../models/SearchModel.js" as SearchModel
import "../models/UiStateModel.js" as State

// The apps of a category, the modules, or what a search found, or why there is
// nothing.
Item {
  id: root

  required property var shell
  readonly property var catalog: shell.catalog
  // The page about modules; a search is about everything.
  readonly property bool sets: catalog.place === "modules" && !searching
  readonly property var listing: sets ? catalog.moduleData : catalog.data
  readonly property string error: sets ? catalog.moduleError : catalog.error
  readonly property bool searching: catalog.query.trim() !== ""
  readonly property bool empty: !!listing && (sets ? Model.offered(catalog.modules) : listing.apps).length === 0
    && (!searching || Model.offered(catalog.modules).length === 0)
  readonly property var rows: listing ? Model.list(catalog.data ? catalog.data.apps : [], catalog.modules, catalog.place, catalog.query, SearchModel.rank, AppModel.fold, shell.i18n.t) : []
  readonly property var state: State.catalog({
    listing: !!root.listing, sets: root.sets, query: root.catalog.query, empty: root.empty,
    error: root.error, rows: root.rows.length
  }, shell.i18n.t)
  readonly property var host: catalog.host
  readonly property int gap: shell.theme.geometry.spacing
  property int selected: 0

  // A search has its best match selected; a category waits for an arrow key.
  readonly property string shown: catalog.place + "\n" + catalog.query
  onShownChanged: selected = searching ? 0 : -1
  Component.onCompleted: selected = searching ? 0 : -1

  function move(step) {
    selected = Math.max(0, Math.min(selected + step, rows.length - 1))
    list.positionViewAtIndex(selected, ListView.Contain)
  }
  function choose() { if (selected >= 0) go(rows[selected]) }
  function go(item) {
    if (item) Model.isModule(item) ? catalog.showModule(item.id) : catalog.show(item.id)
  }

  Column {
    id: heading
    anchors { left: parent.left; right: parent.right; rightMargin: 40 }
    spacing: 4
    Label {
      objectName: "catalog-title"
      shell: root.shell
      width: parent.width
      text: root.searching ? root.shell.i18n.t("shell.catalog.results", {}, "Results") : Model.placeTitle(root.catalog.place, root.shell.i18n.t)
      font.bold: true
      scaleBy: 1.6
      Accessible.role: Accessible.Heading
    }
    StateNotice {
      objectName: "catalog-state"
      shell: root.shell
      width: parent.width
      state: root.state.kind === "error" ? root.state : State.ready()
    }
    Notice {
      shell: root.shell
      width: parent.width
      text: root.sets && !root.empty ? root.shell.i18n.t("shell.catalog.modules_note", {}, "A module adds everything for one purpose at once: programs, settings and services.") : ""
    }
    Notice { shell: root.shell; width: parent.width; problem: true; text: root.sets && root.listing && root.listing.problem || "" }
    Notice { shell: root.shell; width: parent.width; text: root.catalog.say(root.listing && !root.empty && root.listing.obstacle || "") }
    PanelButton {
      objectName: "modules-repair"
      shell: root.shell
      height: 32
      idleColor: shell.theme.colors.surface_raised
      visible: root.sets && root.rows.some(function(item) { return item.state === "incomplete" })
      enabled: !root.catalog.busy && !(root.listing && root.listing.obstacle)
      label: root.shell.i18n.t("shell.common.repair", {}, "Repair\u2026")
      Accessible.name: root.shell.i18n.t("shell.common.repair_modules", {}, "Repair modules")
      onClicked: root.catalog.repair()
    }
  }

  Column {
    anchors { top: heading.bottom; topMargin: root.gap * 2; left: parent.left; right: parent.right }
    visible: root.rows.length === 0
    spacing: root.gap * 1.5
    StateNotice {
      objectName: "catalog-nothing"
      shell: root.shell
      width: parent.width
      state: root.state.kind === "error" ? State.ready() : root.state
    }
    Row {
      spacing: root.gap
      PanelButton {
        objectName: "catalog-again"
        shell: root.shell
        height: 32
        idleColor: shell.theme.colors.surface_raised
        visible: root.error !== ""
        enabled: !root.catalog.reading
        label: root.catalog.reading ? root.shell.i18n.t("shell.common.reading", {}, "Reading\u2026") : root.shell.i18n.t("shell.common.try_again", {}, "Try again")
        onClicked: root.catalog.refresh()
      }
      PanelButton {
        objectName: "catalog-help"
        shell: root.shell
        height: 32
        idleColor: shell.theme.colors.surface_raised
        visible: !!root.listing && !root.sets && (root.empty || root.searching)
        label: root.shell.i18n.t("shell.catalog.open_help", {}, "Open Help")
        onClicked: root.shell.help.open("apps.terminal")
      }
    }
  }

  ListView {
    id: list
    // Or it would take the clicks on what is said instead.
    visible: root.rows.length > 0
    anchors { top: heading.bottom; topMargin: root.gap * 2; left: parent.left; right: parent.right; bottom: parent.bottom }
    clip: true
    bottomMargin: root.shell.skin.space.xl
    spacing: 4
    model: root.rows
    delegate: Pressable {
      id: row
      required property var modelData
      required property int index
      readonly property string unavailable: Model.isModule(row.modelData)
        ? Model.incompatibleReason(row.modelData, root.shell.i18n.t) : ""
      objectName: (Model.isModule(modelData) ? "module-" : "app-") + modelData.id
      shell: root.shell
      radius: shell.skin.radius.item
      width: list.width
      height: Math.max(64, texts.implicitHeight + 20)
      highlighted: index === root.selected
      Accessible.name: [modelData.name, unavailable || modelData.description, badge.text].filter(function(part) { return part }).join(", ")
      onClicked: root.go(modelData)

      CatalogIcon {
        id: icon
        shell: root.shell
        anchors { left: parent.left; leftMargin: shell.skin.space.m; verticalCenter: parent.verticalCenter }
        app: row.modelData
        size: 40
      }
      Column {
        id: texts
        anchors { left: icon.right; leftMargin: 14; right: badge.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
        spacing: 2
        Label {
          id: name
          shell: root.shell
          width: parent.width
          text: row.modelData.name
          font.bold: true
          color: row.highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
        }
        Label {
          shell: root.shell
          width: parent.width
          text: row.unavailable || row.modelData.description
          color: row.highlighted ? shell.theme.colors.selection_foreground
            : row.unavailable ? shell.theme.colors.red : shell.theme.colors.muted
          wrapMode: Text.Wrap
          maximumLineCount: 2
          scaleBy: 0.9
        }
      }
      Label {
        id: badge
        shell: root.shell
        anchors { right: parent.right; rightMargin: shell.skin.space.l; verticalCenter: parent.verticalCenter }
        text: Model.badge(row.modelData, root.searching, root.shell.i18n.t)
        color: row.highlighted ? shell.theme.colors.selection_foreground
          : row.modelData.state === "installed" ? shell.theme.colors.green
          : row.modelData.state === "incomplete" ? shell.theme.colors.red
          : row.unavailable ? shell.theme.colors.red : shell.theme.colors.muted
        scaleBy: 0.85
      }
    }
  }
}
