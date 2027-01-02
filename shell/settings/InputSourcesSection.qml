import QtQuick
import "../ui"

// The Input Sources section of the Keyboard page: the keyboard and generic
// input engines, with add, remove and reorder controls.
Column {
  id: root

  required property var shell
  readonly property var sources: shell.inputSources
  property bool adding: false
  readonly property var available: sources.engines.filter(function(engine) {
    return !sources.items.some(function(item) { return item.id === engine.id })
  }).map(function(engine) { return { value: engine.id, label: engine.name } })

  spacing: root.shell.skin.space.s

  Heading { shell: root.shell; text: root.shell.i18n.t("shell.settings.input_sources.title", {}, "Input Sources") }

  Group {
    shell: root.shell
    width: root.width
    Column {
      width: parent.width
      Repeater {
        model: root.sources.items
        Pressable {
          id: source
          required property var modelData
          required property int index
          shell: root.shell
          objectName: "input-source-" + modelData.id
          width: parent.width
          height: 46
          color: "transparent"
          radius: root.shell.skin.radius.item
          activeFocusOnTab: true
          Accessible.name: modelData.name
          Accessible.selected: modelData.current
          onClicked: if (!modelData.current) root.sources.activate(modelData.id)
          Rectangle {
            visible: source.index > 0
            x: root.shell.skin.space.l
            width: parent.width - root.shell.skin.space.l * 2
            height: 1
            color: root.shell.theme.colors.border
          }
          Glyph {
            id: kindGlyph
            anchors { left: parent.left; leftMargin: root.shell.skin.space.l; verticalCenter: parent.verticalCenter }
            name: source.modelData.kind === "engine" ? "globe" : "keyboard"
            size: 16
            color: root.shell.theme.colors.muted
          }
          Column {
            anchors { left: kindGlyph.right; leftMargin: root.shell.skin.space.s + 2; right: tools.left; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
            spacing: 1
            Label {
              shell: root.shell
              width: parent.width
              text: source.modelData.name
              font.bold: source.modelData.current
              elide: Text.ElideRight
            }
            Label {
              shell: root.shell
              width: parent.width
              text: source.modelData.kind === "engine"
                ? root.shell.i18n.t("shell.settings.input_sources.engine", {}, "Input method")
                : root.shell.i18n.t("shell.settings.input_sources.keyboard", {}, "Keyboard")
              color: root.shell.theme.colors.muted
              scaleBy: 0.82
            }
          }
          Row {
            id: tools
            anchors { right: parent.right; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
            spacing: 2
            Glyph {
              visible: source.modelData.current
              anchors.verticalCenter: parent.verticalCenter
              name: "check"
              size: 14
              color: root.shell.theme.colors.accent
              Accessible.name: root.shell.i18n.t("shell.settings.input_sources.current", {}, "Current")
            }
            StatusButton {
              shell: root.shell
              width: 26
              height: 26
              visible: source.index > 0
              glyph: "forward"
              glyphRotation: -90
              activeFocusOnTab: true
              Accessible.name: root.shell.i18n.t("shell.settings.input_sources.move_up", { name: source.modelData.name }, "Move up " + source.modelData.name)
              onClicked: root.sources.move(source.modelData.id, "up")
            }
            StatusButton {
              shell: root.shell
              width: 26
              height: 26
              visible: source.index < root.sources.items.length - 1
              glyph: "forward"
              glyphRotation: 90
              activeFocusOnTab: true
              Accessible.name: root.shell.i18n.t("shell.settings.input_sources.move_down", { name: source.modelData.name }, "Move down " + source.modelData.name)
              onClicked: root.sources.move(source.modelData.id, "down")
            }
            StatusButton {
              shell: root.shell
              width: 26
              height: 26
              visible: source.modelData.removable
              glyph: "close"
              activeFocusOnTab: true
              Accessible.name: root.shell.i18n.t("shell.settings.input_sources.remove", { name: source.modelData.name }, "Remove " + source.modelData.name)
              onClicked: root.sources.remove(source.modelData.id)
            }
          }
        }
      }
      Rectangle {
        x: root.shell.skin.space.l
        width: parent.width - root.shell.skin.space.l * 2
        height: 1
        color: root.shell.theme.colors.border
        visible: available.length === 0 && root.sources.items.length > 0
      }
      Pressable {
        id: addRow
        objectName: "input-sources-add"
        shell: root.shell
        width: parent.width
        height: 42
        color: "transparent"
        radius: root.shell.skin.radius.item
        activeFocusOnTab: true
        enabled: root.sources.engines.length > 0
        Accessible.name: root.shell.i18n.t("shell.settings.input_sources.add", {}, "Add Input Source\u2026")
        onClicked: root.adding = true
        Glyph {
          id: plus
          anchors { left: parent.left; leftMargin: root.shell.skin.space.l; verticalCenter: parent.verticalCenter }
          name: "plus"
          size: 14
          color: root.shell.theme.colors.muted
        }
        Label {
          shell: root.shell
          anchors { left: plus.right; leftMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
          text: root.shell.i18n.t("shell.settings.input_sources.add", {}, "Add Input Source\u2026")
          color: root.shell.theme.colors.foreground
        }
      }
    }
  }

  Loader {
    active: root.adding
    parent: root.Window.contentItem
    anchors.fill: parent
    z: 100
    sourceComponent: Dialog {
      shell: root.shell
      name: "input-source-add"
      title: root.shell.i18n.t("shell.settings.input_sources.add", {}, "Add Input Source\u2026")
      focusCancel: false
      onOutside: Qt.callLater(function() { root.adding = false })
      onCancelled: Qt.callLater(function() { root.adding = false })
      OptionList {
        shell: root.shell
        width: parent.width
        maximumHeight: Math.max(140, Math.min(360, root.Window.height - 260))
        options: root.available
        value: null
        prefix: "input-source="
        Keys.onTabPressed: function(event) { event.accepted = true }
        Keys.onBacktabPressed: function(event) { event.accepted = true }
        onChosen: function(value) {
          root.adding = false
          root.sources.add(value)
        }
      }
    }
  }
  Notice {
    shell: root.shell
    visible: root.sources.error !== ""
    width: root.width
    problem: true
    text: root.sources.error
  }
}
