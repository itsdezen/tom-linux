import QtQuick
import "../models/MenuListModel.js" as Model

// The rows of every menu: arrows, Home and End move, typing finds a row, Enter
// and Space choose, Right and Left go into a submenu and back. It shows one
// level at a time; the owner decides what `entered` and `wentBack` lead to.
Column {
  id: root

  required property var shell
  // See MenuListModel.js.
  property var entries: []
  // The name of the submenu being shown, "" at the top.
  property string title: ""
  property int rowHeight: shell.skin.space.control
  property int selected: Model.first(entries)
  // Names stand below each other: with pictures only where every row has one.
  readonly property bool pictured: entries.every(function(entry) { return entry.separator || entry.heading || entry.glyph })
  // How wide the longest row would like to be.
  readonly property real wantedWidth: {
    var widest = 0
    for (var i = 0; i < rows.count; i++) if (rows.itemAt(i)) widest = Math.max(widest, rows.itemAt(i).wanted)
    return widest
  }

  signal chosen(var entry)
  signal entered(var entry)
  signal wentBack()
  // Left or Right where there is no submenu to leave or enter.
  signal walked(int step)

  objectName: "menu"
  focus: true
  Accessible.role: Accessible.PopupMenu
  Accessible.name: title
  onTitleChanged: selected = Model.first(entries)
  onEntriesChanged: selected = Model.keep(entries, selected)

  function choose(entry) {
    if (Model.leads(entry)) entered(entry)
    else if (Model.selectable(entry)) chosen(entry)
  }

  property string sought: ""
  Timer { id: forget; interval: 800; onTriggered: root.sought = "" }

  Keys.onUpPressed: selected = Model.step(entries, selected, -1)
  Keys.onDownPressed: selected = Model.step(entries, selected, 1)
  Keys.onLeftPressed: if (title) wentBack(); else walked(-1)
  Keys.onRightPressed: if (Model.leads(entries[selected])) choose(entries[selected]); else walked(1)
  Keys.onReturnPressed: choose(entries[selected])
  Keys.onEnterPressed: choose(entries[selected])
  Keys.onSpacePressed: choose(entries[selected])
  Keys.onEscapePressed: function(event) {
    event.accepted = title !== ""
    if (title) wentBack()
  }
  Keys.onPressed: function(event) {
    if (event.key === Qt.Key_Home) selected = Model.first(entries)
    else if (event.key === Qt.Key_End) selected = Model.last(entries)
    else if (event.text > " " && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
      sought += event.text
      forget.restart()
      var found = Model.typed(entries, selected, sought)
      if (found >= 0) selected = found
    } else return
    event.accepted = true
  }

  Entry {
    visible: root.title !== ""
    entry: ({ title: root.title, glyph: "back" })
    onClicked: root.wentBack()
  }
  Repeater {
    id: rows
    model: root.entries
    Entry {
      required property var modelData
      required property int index
      entry: modelData
      highlighted: index === root.selected
      onHoveredChanged: if (hovered && enabled) root.selected = index
      onClicked: root.choose(modelData)
    }
  }

  component Entry: Pressable {
    id: row
    property var entry
    readonly property bool line: !!entry.separator
    readonly property bool heading: !!entry.heading
    readonly property color ink: heading ? shell.theme.colors.muted
      : entry.danger ? shell.theme.colors.red
      : highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
    readonly property string tailGlyph: Model.leads(entry) ? "forward" : entry.checked ? "check" : ""
    readonly property real wanted: line ? 0 : lead.width + label.implicitWidth + (keys.text ? keys.implicitWidth + 24 : 0) + tail.width + 48

    shell: root.shell
    enabled: Model.selectable(entry)
    radius: shell.skin.radius.item
    width: root.width
    height: line ? 9 : heading ? 28 : root.rowHeight
    opacity: enabled || line || heading ? 1 : 0.45
    border.width: root.activeFocus && highlighted ? 2 : 0
    Accessible.role: line ? Accessible.Separator : heading ? Accessible.StaticText : Accessible.MenuItem
    Accessible.name: entry.title || ""
    Accessible.checkable: entry.checked !== undefined
    Accessible.checked: entry.checked === true
    Accessible.selected: highlighted

    Rectangle {
      visible: row.line
      anchors.centerIn: parent
      width: parent.width - row.shell.skin.space.m * 2
      height: 1
      color: row.shell.theme.colors.border
    }
    Glyph {
      id: lead
      visible: !row.line && name !== ""
      anchors { left: parent.left; leftMargin: visible ? row.shell.skin.space.m : 0; verticalCenter: parent.verticalCenter }
      width: visible ? size : 0
      name: root.pictured || row.entry.glyph === "back" ? row.entry.glyph || "" : ""
      color: row.ink
      size: 14
    }
    Label {
      id: label
      visible: !row.line
      shell: root.shell
      anchors { left: lead.right; leftMargin: root.shell.skin.space.m; right: keys.left; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
      text: row.entry.title || ""
      color: row.ink
      font.bold: row.heading
      scaleBy: row.heading ? 0.85 : 1
    }
    Label {
      id: keys
      shell: root.shell
      anchors { right: tail.left; rightMargin: text ? root.shell.skin.space.s : 0; verticalCenter: parent.verticalCenter }
      width: text ? implicitWidth : 0
      text: row.entry.shortcut || ""
      color: row.highlighted ? row.ink : shell.theme.colors.muted
      scaleBy: 0.88
    }
    Glyph {
      id: tail
      anchors { right: parent.right; rightMargin: row.shell.skin.space.m; verticalCenter: parent.verticalCenter }
      name: row.tailGlyph
      color: row.ink
      size: 12
    }
  }
}
