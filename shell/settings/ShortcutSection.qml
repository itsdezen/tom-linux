import QtQuick
import "../ui"
import "../models/ShortcutEditorModel.js" as Model
import "../models/UiStateModel.js" as State

// Every action with its shortcuts. A shortcut is a button that records a new
// one; Up and Down move between actions.
Column {
  id: root

  required property var shell
  readonly property var editor: shell.shortcutEditor
  readonly property int gap: shell.theme.geometry.spacing
  property bool changedOnly: false
  readonly property var sections: Model.sections(editor.view, field.text, changedOnly)
  readonly property int changed: Model.changedCount(editor.data)
  readonly property var state: State.shortcutEditor({
    loaded: !!root.editor.data, errors: root.editor.data ? root.editor.data.errors : [], count: root.sections.length
  }, shell.i18n.t)
  // Rows by action id, for the arrow keys.
  property var rows: ({})
  property string current: ""

  spacing: gap * 2

  function focusRow(id) {
    if (rows[id]) rows[id].focusFirst()
    else field.forceActiveFocus()
  }
  function move(id, distance) {
    var ids = sections.reduce(function(all, section) { return all.concat(section.ids) }, [])
    var next = ids.indexOf(id) + distance
    if (next < 0) field.forceActiveFocus()
    else if (next < ids.length) focusRow(ids[next])
  }

  // The action whose controls have the focus. Its buttons are made anew when
  // its shortcuts change, and out of reach during a recording; afterwards the
  // focus returns to it.
  readonly property Item focused: Window.activeFocusItem
  onFocusedChanged: {
    if (!focused || !focused.activeFocusOnTab || editor.recording) return
    current = ""
    for (var id in rows) if (rows[id].contains(rows[id].mapFromItem(focused, 1, 1))) current = id
  }
  function restore() {
    if (current && !editor.recording && !(focused && focused.activeFocusOnTab)) focusRow(current)
  }
  Connections {
    target: root.editor
    function onRecordingChanged() {
      if (root.editor.recording) root.current = root.editor.recording.id
      else Qt.callLater(root.restore)
    }
    function onDataChanged() { Qt.callLater(root.restore) }
  }

  Item {
    width: parent.width
    height: 34
    SearchField {
      id: field
      objectName: "shortcut-search"
      shell: root.shell
      grabFocus: false
      anchors { left: parent.left; right: only.left; rightMargin: root.gap }
      height: parent.height
      placeholder: root.shell.i18n.t("shell.settings.search_shortcuts", {}, "Search by name or keys")
      onMoved: function(step) { if (step > 0) root.move("", 1) }
      Keys.onEscapePressed: text = ""
    }
    StatusButton {
      id: only
      objectName: "shortcut-changed-only"
      shell: root.shell
      anchors { right: parent.right; verticalCenter: parent.verticalCenter }
      height: 30
      label: root.shell.i18n.t("shell.settings.changed_tab", { count: root.changed }, "Changed (" + root.changed + ")")
      highlighted: root.changedOnly
      tint: highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
      activeFocusOnTab: true
      Accessible.role: Accessible.CheckBox
      Accessible.checked: highlighted
      onClicked: root.changedOnly = !root.changedOnly
    }
  }

  StateNotice { objectName: "shortcut-state"; shell: root.shell; width: parent.width; state: root.state }
  Label {
    shell: root.shell
    width: parent.width
    visible: root.state.kind === "ready"
    text: root.shell.i18n.t("shell.settings.shortcut_hint", {}, "Choose a shortcut to replace it. Delete removes it.")
    color: shell.theme.colors.muted
    wrapMode: Text.Wrap
    scaleBy: 0.9
  }

  Repeater {
    model: root.sections
    Column {
      id: section
      required property var modelData
      width: root.width
      spacing: root.shell.skin.space.s

      Heading { shell: root.shell; text: section.modelData.title }
      Group {
        shell: root.shell
        width: parent.width
        Column {
          id: list
          width: parent.width
          Repeater {
            model: section.modelData.ids
            ShortcutRow {
              id: row
              required property string modelData
              required property int index
              shell: root.shell
              width: list.width
              action: Model.byId(root.editor.view, modelData) || action
              divided: index > 0
              onMoved: function(step) { root.move(modelData, step) }
              Component.onCompleted: root.rows[modelData] = row
              Component.onDestruction: if (root.rows[modelData] === row) delete root.rows[modelData]
            }
          }
        }
      }
    }
  }
}
