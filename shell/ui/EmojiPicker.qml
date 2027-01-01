import QtQuick
import Quickshell
import Quickshell.Io
import "../models/EmojiModel.js" as Model

// Search for an emoji and put it where the text cursor was.
Overlay {
  id: root

  readonly property int gap: shell.theme.geometry.spacing
  readonly property string folder: shell.config.tomPath + "/shell/emoji"
  readonly property var all: Model.parse(file.text())
  readonly property var results: Model.find(all, field.text)
  property int selected: 0
  onResultsChanged: selected = 0

  function move(step) {
    selected = Model.move(selected, step, results.length)
    grid.positionViewAtIndex(selected, GridView.Contain)
  }

  function choose(item) {
    if (!item) return
    var command = ["bash", folder + "/insert.sh", item.e]
    // The window gets the keyboard back before the text arrives.
    shell.surfaces.close()
    Quickshell.execDetached(command)
  }

  FileView {
    id: file
    path: root.folder + "/emojis.json"
    blockAllReads: true
  }

  Card {
    objectName: "emoji-card"
    shell: root.shell
    anchors.centerIn: parent
    width: Math.min(parent.width - root.gap * 4, 48 * 9 + root.gap * 4)
    height: Math.min(parent.height - root.gap * 4, 440)

    SearchField {
      id: field
      anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.gap * 2 }
      shell: root.shell
      sideways: true
      focus: true
      placeholder: root.shell.i18n.t("shell.emoji.search", {}, "Search emoji")
      onMoved: function(step) { root.move(step * grid.columns) }
      onMovedSideways: function(step) { root.move(step) }
      onAccepted: root.choose(root.results[root.selected])
      Keys.onPressed: function(event) {
        if (event.key !== Qt.Key_PageUp && event.key !== Qt.Key_PageDown) return
        var page = grid.columns * Math.max(1, Math.floor(grid.height / grid.cellHeight))
        root.move(event.key === Qt.Key_PageUp ? -page : page)
        event.accepted = true
      }
    }

    Label {
      shell: root.shell
      anchors.centerIn: grid
      visible: root.results.length === 0
      text: root.shell.i18n.t("shell.ui.no_results", {}, "No results")
      color: root.shell.theme.colors.muted
    }

    GridView {
      id: grid
      objectName: "emoji-grid"
      readonly property int columns: Math.max(1, Math.floor(width / cellWidth))
      anchors { left: parent.left; right: parent.right; top: field.bottom; bottom: parent.bottom; margins: root.gap * 2 }
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      cellWidth: 48
      cellHeight: 48
      model: root.results

      delegate: Pressable {
        id: cell
        required property var modelData
        required property int index

        shell: root.shell
        radius: shell.skin.radius.item
        width: grid.cellWidth
        height: grid.cellHeight
        activeFocusOnTab: false
        highlighted: index === root.selected
        Accessible.name: Model.name(modelData)
        onClicked: root.choose(modelData)

        Text {
          anchors.centerIn: parent
          text: cell.modelData.e
          textFormat: Text.PlainText
          font.pixelSize: 26
        }
      }
    }
  }
}
