import QtQuick
import "../models/AppModel.js" as AppModel
import "../models/OptionModel.js" as Model

// A searchable list to choose from. The field keeps the keyboard: Up, Down,
// Page Up, Page Down move, Enter chooses.
Column {
  id: root

  required property var shell
  property var options: []
  property var value
  property var values: null
  property string placeholder: shell.i18n.t("shell.common.search", {}, "Search")
  property real maximumHeight: 360
  property alias query: field.text
  property string prefix: "option="
  readonly property var found: Model.find(options, field.text, AppModel.fold)
  property int selected: 0

  signal chosen(var value)

  function start() {
    selected = Math.max(Model.place(found, value), 0)
    list.positionViewAtIndex(selected, ListView.Center)
    field.forceActiveFocus()
  }
  function step(by) {
    selected = Math.max(0, Math.min(selected + by, found.length - 1))
    list.positionViewAtIndex(selected, ListView.Contain)
  }

  objectName: "option-list"
  spacing: shell.skin.space.s
  Accessible.role: Accessible.List
  Component.onCompleted: Qt.callLater(root.start)
  Keys.onPressed: function(event) {
    if (event.key !== Qt.Key_PageDown && event.key !== Qt.Key_PageUp) return
    step((event.key === Qt.Key_PageDown ? 1 : -1) * Math.max(1, Math.floor(list.height / 34) - 1))
    event.accepted = true
  }

  SearchField {
    id: field
    objectName: "option-search"
    shell: root.shell
    width: parent.width
    height: 32
    grabFocus: false
    placeholder: root.placeholder
    onTextChanged: {
      root.selected = text === "" ? Math.max(Model.place(root.found, root.value), 0) : 0
      list.positionViewAtIndex(root.selected, ListView.Contain)
    }
    onMoved: function(by) { root.step(by) }
    onAccepted: if (root.found[root.selected]) root.chosen(root.found[root.selected].value)
  }
  Label {
    objectName: "option-nothing"
    shell: root.shell
    visible: root.found.length === 0
    width: parent.width
    height: shell.skin.space.huge
    horizontalAlignment: Text.AlignHCenter
    text: shell.i18n.t("shell.ui.no_results", {}, "No results")
    color: shell.theme.colors.muted
  }
  ListView {
    id: list
    objectName: "option-rows"
    visible: count > 0
    width: parent.width
    height: Math.min(contentHeight, root.maximumHeight)
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    model: root.found

    delegate: Item {
      id: slot
      required property var modelData
      required property int index
      readonly property bool headed: !!modelData.heading && field.text.trim() === ""
        && (index === 0 || root.found[index - 1].heading !== modelData.heading)

      width: list.width
      height: row.height + (headed ? 26 : 0)

      Label {
        shell: root.shell
        visible: slot.headed
        x: shell.skin.space.m
        width: parent.width - x * 2
        height: 26
        text: slot.modelData.heading || ""
        color: shell.theme.colors.muted
        font.bold: true
        scaleBy: 0.8
      }
      Pressable {
        id: row
        readonly property bool current: root.values ? root.values.indexOf(slot.modelData.value) >= 0 : slot.modelData.value === root.value
        readonly property color ink: highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
        shell: root.shell
        objectName: root.prefix + slot.modelData.value
        anchors.bottom: parent.bottom
        width: parent.width
        height: Math.max(32, name.implicitHeight + shell.skin.space.s * 2)
        radius: shell.skin.radius.item
        highlighted: slot.index === root.selected
        Accessible.role: root.values ? Accessible.CheckBox : Accessible.RadioButton
        Accessible.name: slot.modelData.label + (slot.modelData.detail ? ", " + slot.modelData.detail : "")
        Accessible.checked: current
        onClicked: root.chosen(slot.modelData.value)

        Label {
          id: name
          shell: root.shell
          anchors { left: parent.left; leftMargin: root.shell.skin.space.m; right: extra.left; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
          text: slot.modelData.label
          color: row.ink
          font.bold: row.current
          elide: Text.ElideRight
        }
        Label {
          id: extra
          shell: root.shell
          anchors { right: check.left; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
          width: Math.min(implicitWidth, row.width * 0.42)
          horizontalAlignment: Text.AlignRight
          text: slot.modelData.detail && slot.modelData.detail !== slot.modelData.label ? slot.modelData.detail : ""
          color: row.highlighted ? row.ink : root.shell.theme.colors.muted
          scaleBy: 0.88
          elide: Text.ElideRight
        }
        Glyph {
          id: check
          anchors { right: parent.right; rightMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
          name: "check"
          width: 14
          visible: row.current
          color: row.highlighted ? row.ink : root.shell.theme.colors.accent
          size: 14
        }
      }
    }
  }
}
