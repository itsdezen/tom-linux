import QtQuick
import "../models/ClipboardModel.js" as Model
import "../models/FocusModel.js" as FocusModel

// Paste something that was copied before.
Overlay {
  id: root

  readonly property var clipboard: shell.clipboard
  readonly property int gap: shell.theme.geometry.spacing
  readonly property bool ready: clipboard.enabled && clipboard.installed
  readonly property var results: Model.find(clipboard.rows, field.text)
  property int selected: 0
  onResultsChanged: selected = 0

  function name(row) {
    return row.size ? shell.i18n.t("shell.clipboard.picture", { size: row.size }, "Picture, " + row.size) : row.text
  }

  Card {
    objectName: "clipboard-card"
    shell: root.shell
    anchors.centerIn: parent
    width: Math.min(parent.width - root.gap * 4, 520)
    height: body.implicitHeight + root.gap * 4

    Column {
      id: body
      anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.gap * 2 }
      spacing: root.gap * 2

      SearchField {
        id: field
        width: parent.width
        shell: root.shell
        visible: root.ready
        grabFocus: root.ready
        placeholder: root.shell.i18n.t("shell.clipboard.search", {}, "Search what you copied")
        onMoved: function(step) {
          root.selected = FocusModel.clamp(root.selected + step, root.results.length)
          list.positionViewAtIndex(root.selected, ListView.Contain)
        }
        onAccepted: if (root.results[root.selected]) root.clipboard.paste(root.results[root.selected].id)
      }

      Label {
        shell: root.shell
        width: parent.width
        visible: text !== ""
        wrapMode: Text.Wrap
        color: root.shell.theme.colors.muted
        text: !root.clipboard.installed ? root.shell.i18n.t("shell.clipboard.missing", {}, "The clipboard history needs cliphist, which is not installed.")
          : !root.clipboard.enabled ? root.shell.i18n.t("shell.clipboard.off", {}, "The clipboard history is off. When it is on, Tom keeps the last 50 things you copy until you log out, only in memory. Passwords are left out only if the app marks them as secret.")
          : root.clipboard.rows.length === 0 ? root.shell.i18n.t("shell.clipboard.empty", {}, "Nothing was copied yet.")
          : root.results.length === 0 ? root.shell.i18n.t("shell.ui.no_results", {}, "No results") : ""
      }

      ListView {
        id: list
        objectName: "clipboard-list"
        width: parent.width
        height: Math.min(contentHeight, 380)
        visible: root.ready && count > 0
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: root.results

        delegate: Pressable {
          id: row
          required property var modelData
          required property int index

          shell: root.shell
          radius: shell.skin.radius.item
          width: list.width
          height: shell.skin.space.row
          highlighted: index === root.selected
          Accessible.name: root.name(modelData)
          onClicked: root.clipboard.paste(modelData.id)

          Label {
            shell: root.shell
            anchors { left: parent.left; right: parent.right; margins: shell.skin.space.m; verticalCenter: parent.verticalCenter }
            text: root.name(row.modelData)
            textFormat: Text.PlainText
            color: row.highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
          }
        }
      }

      PanelButton {
        objectName: "clipboard-on"
        shell: root.shell
        visible: root.clipboard.installed && !root.clipboard.enabled
        primary: true
        label: root.shell.i18n.t("shell.clipboard.turn_on", {}, "Turn on")
        Component.onCompleted: if (visible) forceActiveFocus()
        onClicked: { root.clipboard.turnOn(); root.shell.surfaces.close() }
      }
      PanelButton {
        objectName: "clipboard-clear"
        shell: root.shell
        visible: root.ready && root.clipboard.rows.length > 0
        label: root.shell.i18n.t("shell.clipboard.clear", {}, "Clear")
        onClicked: root.clipboard.clear()
      }
    }
  }
}
