import QtQuick

// Settings, updates and the session. The name of the button in use is shown,
// since the pictures alone would be a guess.
Item {
  id: root

  required property var shell
  readonly property var session: ["lock", "sleep", "logout", "restart", "shutdown"].map(function(name) {
    return shell.actions.leaves.find(function(action) { return action.id === "session." + name })
  }).filter(function(action) { return !!action })
  property string hint: ""

  height: 32

  Row {
    id: left
    spacing: 4
    Entry { glyph: "settings"; label: ""; says: root.shell.i18n.t("shell.ui.settings", {}, "Settings"); onClicked: { root.shell.surfaces.close(); root.shell.settings.open("") } }
    Entry {
      objectName: "updates"
      visible: root.shell.controls.updates > 0
      glyph: "update"
      label: String(root.shell.controls.updates)
      says: root.shell.controls.updates === 1 ? root.shell.i18n.t("shell.ui.update_one", {}, "1 update")
        : root.shell.i18n.t("shell.ui.updates_many", { count: root.shell.controls.updates }, root.shell.controls.updates + " updates")
      onClicked: { root.shell.surfaces.close(); root.shell.settings.open("updates") }
    }
  }
  Label {
    shell: root.shell
    anchors { left: left.right; leftMargin: 8; right: right.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
    horizontalAlignment: Text.AlignRight
    text: root.hint || root.shell.lock.userName
    color: root.hint ? shell.theme.colors.foreground : shell.theme.colors.muted
    scaleBy: 0.9
  }
  Row {
    id: right
    anchors.right: parent.right
    spacing: 4
    Repeater {
      model: root.session
      Entry {
        required property var modelData
        glyph: modelData.id === "session.sleep" ? "sleep" : modelData.glyph
        says: modelData.title
        onClicked: root.shell.actions.run(modelData.id)
      }
    }
  }

  component Entry: PanelButton {
    property string says
    shell: root.shell
    implicitHeight: 32
    Accessible.name: says
    readonly property bool named: hovered || activeFocus
    onNamedChanged: if (named) root.hint = says; else if (root.hint === says) root.hint = ""
  }
}
