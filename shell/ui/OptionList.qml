import QtQuick
import "../models/AppModel.js" as AppModel
import "../models/OptionModel.js" as Model

// A long list to choose from, with a field that finds what is typed. The field
// keeps the keyboard: Up, Down, Page Up, Page Down move, Enter chooses.
Column {
  id: root

  required property var shell
  // See OptionModel.js.
  property var options: []
  property var value
  // For several answers at once: what is chosen, instead of `value`. `chosen` is
  // then a wish to switch one.
  property var values: null
  property string placeholder: shell.i18n.t("shell.common.search", {}, "Search")
  property real maximumHeight: 360
  property alias query: field.text
  // The objectName of each row is this and its value.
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
    step((event.key === Qt.Key_PageDown ? 1 : -1) * Math.max(1, Math.floor(list.height / shell.skin.space.row) - 1))
    event.accepted = true
  }

  SearchField {
    id: field
    objectName: "option-search"
    shell: root.shell
    width: parent.width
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
      // While searching the best match is first, so headings would be wrong.
      readonly property bool headed: !!modelData.heading && field.text.trim() === ""
        && (index === 0 || root.found[index - 1].heading !== modelData.heading)

      width: list.width
      height: row.height + (headed ? 28 : 0)

      Label {
        shell: root.shell
        visible: slot.headed
        x: shell.skin.space.m
        width: parent.width - x * 2
        height: 28
        text: slot.modelData.heading || ""
        color: shell.theme.colors.muted
        font.bold: true
        scaleBy: 0.85
      }
      Pressable {
        id: row
        readonly property bool current: root.values ? root.values.indexOf(slot.modelData.value) >= 0 : slot.modelData.value === root.value
        readonly property color ink: highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
        shell: root.shell
        objectName: root.prefix + slot.modelData.value
        anchors.bottom: parent.bottom
        width: parent.width
        height: Math.max(shell.skin.space.row, name.implicitHeight + shell.skin.space.m)
        radius: shell.skin.radius.item
        highlighted: slot.index === root.selected
        Accessible.role: root.values ? Accessible.CheckBox : Accessible.RadioButton
        Accessible.name: slot.modelData.label + (slot.modelData.detail ? ", " + slot.modelData.detail : "")
        Accessible.checked: current
        onClicked: root.chosen(slot.modelData.value)

        Glyph {
          anchors { left: parent.left; leftMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
          name: "check"
          visible: row.current
          color: row.highlighted ? row.ink : root.shell.theme.colors.accent
          size: 14
        }
        Label {
          id: name
          shell: root.shell
          anchors { left: parent.left; leftMargin: root.shell.skin.space.m + 14 + root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
          width: Math.min(implicitWidth, row.width * (extra.text ? 0.58 : 0.86))
          text: slot.modelData.label
          color: row.ink
          font.bold: row.current
        }
        Label {
          id: extra
          shell: root.shell
          anchors { left: name.right; leftMargin: root.shell.skin.space.m; right: parent.right; rightMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
          horizontalAlignment: Text.AlignRight
          text: slot.modelData.detail && slot.modelData.detail !== slot.modelData.label ? slot.modelData.detail : ""
          color: row.highlighted ? row.ink : shell.theme.colors.muted
          scaleBy: 0.9
        }
      }
    }
  }
}
