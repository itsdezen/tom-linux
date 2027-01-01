import QtQuick
import "../ui"
import "../models/CatalogModel.js" as Model

// Search field and categories. Up, Down and Enter in the field move through the
// apps beside it.
Item {
  id: root

  required property var shell
  readonly property var catalog: shell.catalog
  readonly property bool searching: catalog.query.trim() !== ""

  signal moved(int step)
  signal accepted()

  function take() { field.forceActiveFocus() }

  SearchField {
    id: field
    objectName: "catalog-search"
    shell: root.shell
    width: parent.width
    placeholder: root.shell.i18n.t("shell.catalog.search", {}, "Search")
    onTextChanged: if (text !== root.catalog.query) root.catalog.find(text)
    Keys.onEscapePressed: text = ""
    onMoved: function(step) { root.moved(step) }
    onAccepted: root.accepted()
    Connections {
      target: root.catalog
      function onQueryChanged() { if (field.text !== root.catalog.query) field.text = root.catalog.query }
    }
  }

  ListView {
    anchors { top: field.bottom; topMargin: root.shell.theme.geometry.spacing; left: parent.left; right: parent.right; bottom: parent.bottom }
    clip: true
    model: root.catalog.data || root.catalog.place === "modules"
      ? Model.places(root.catalog.data ? root.catalog.data.apps : [], root.catalog.modules, root.catalog.place, root.shell.i18n.t) : []
    delegate: Pressable {
      id: row
      required property var modelData
      readonly property color ink: highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
      objectName: "place-" + modelData.id
      shell: root.shell
      radius: shell.skin.radius.item
      width: ListView.view.width
      height: root.shell.skin.space.row
      highlighted: !root.searching && modelData.id === root.catalog.place
      activeFocusOnTab: true
      Accessible.name: modelData.title + ", " + modelData.count
      onClicked: root.catalog.go(modelData.id)

      Glyph {
        id: icon
        anchors { left: parent.left; leftMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
        name: row.modelData.glyph
        color: row.ink
      }
      Label {
        shell: root.shell
        anchors { left: icon.right; leftMargin: root.shell.skin.space.m; right: count.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
        text: row.modelData.title
        color: row.ink
      }
      Label {
        id: count
        shell: root.shell
        anchors { right: parent.right; rightMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
        text: row.modelData.count
        color: row.highlighted ? row.ink : shell.theme.colors.muted
        scaleBy: 0.85
      }
    }
  }
}
