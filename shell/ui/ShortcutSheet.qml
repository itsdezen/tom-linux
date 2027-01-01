import QtQuick
import "../models/ShortcutModel.js" as Model

// Every keyboard shortcut in use. Escape or a click outside closes it; the
// arrow and page keys scroll if it does not fit.
Overlay {
  id: root

  readonly property var theme: shell.theme
  readonly property var groups: Model.localize(shell.shortcuts.groups, shell.i18n.t)
  readonly property int gap: theme.geometry.spacing
  readonly property int columnCount: Math.max(1, Math.min(3, Math.floor((width - gap * 8) / 360)))

  Card {
    objectName: "shortcut-sheet-card"
    shell: root.shell
    anchors.centerIn: parent
    width: Math.min(parent.width - root.gap * 4, root.columnCount * 400)
    height: Math.min(parent.height - root.gap * 4, body.implicitHeight + root.gap * 6)
    border.width: view.activeFocus ? 2 : root.shell.theme.geometry.border_width
    border.color: view.activeFocus ? root.theme.colors.accent : root.shell.theme.colors.border

    Flickable {
      id: view
      anchors { fill: parent; margins: root.gap * 3 }
      contentHeight: body.implicitHeight
      clip: true
      focus: true
      boundsBehavior: Flickable.StopAtBounds

      function scroll(distance) {
        contentY = Math.max(0, Math.min(contentHeight - height, contentY + distance))
      }
      Keys.onUpPressed: scroll(-60)
      Keys.onDownPressed: scroll(60)
      Keys.onPressed: function(event) {
        if (event.key !== Qt.Key_PageUp && event.key !== Qt.Key_PageDown) return
        scroll(event.key === Qt.Key_PageUp ? -height : height)
        event.accepted = true
      }

      Column {
        id: body
        width: view.width
        spacing: root.gap * 2

        Item {
          width: parent.width
          height: title.implicitHeight
          Label {
            id: title
            shell: root.shell
            text: shell.i18n.t("shell.shortcuts.title", {}, "Keyboard Shortcuts")
            scaleBy: 1.4
            font.weight: Font.DemiBold
          }
          PanelButton {
            objectName: "open-help"
            shell: root.shell
            anchors { right: parent.right; rightMargin: 2; verticalCenter: parent.verticalCenter }
            glyph: "help"
            label: shell.i18n.t("shell.common.help", {}, "Help")
            onClicked: root.shell.help.open("shortcuts")
          }
        }
        Label {
          shell: root.shell
          visible: text !== ""
          width: parent.width
          wrapMode: Text.Wrap
          text: root.shell.shortcuts.error
          color: root.theme.colors.red
        }

        Row {
          width: parent.width
          spacing: root.gap * 4

          Repeater {
            id: columns
            model: Model.columns(root.groups, root.columnCount)

            Column {
              id: column
              required property var modelData
              width: (body.width - root.gap * 4 * (columns.count - 1)) / columns.count
              spacing: root.gap * 2

              Repeater {
                model: column.modelData

                Column {
                  id: group
                  required property var modelData
                  width: column.width
                  spacing: root.gap / 2

                  Label {
                    shell: root.shell
                    text: group.modelData.title
                    color: root.theme.colors.accent
                    font.weight: Font.DemiBold
                  }

                  Repeater {
                    model: group.modelData.rows

                    Item {
                      id: row
                      required property var modelData
                      width: group.width
                      height: Math.max(name.implicitHeight, keys.implicitHeight)
                      opacity: modelData.planned ? 0.6 : 1

                      Label {
                        id: name
                        shell: root.shell
                        anchors { left: parent.left; right: keys.left; rightMargin: root.gap; verticalCenter: parent.verticalCenter }
                        text: row.modelData.title + (row.modelData.planned ? " " + root.shell.i18n.t("shell.shortcuts.planned", {}, "(not available yet)") : "")
                        wrapMode: Text.Wrap
                      }
                      Label {
                        id: keys
                        shell: root.shell
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        width: Math.min(implicitWidth, group.width * 0.65)
                        horizontalAlignment: Text.AlignRight
                        wrapMode: Text.Wrap
                        text: row.modelData.shortcuts.join("\n")
                        color: root.theme.colors.muted
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
