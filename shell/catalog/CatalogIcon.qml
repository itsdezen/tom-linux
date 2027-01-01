import QtQuick
import "../ui"
import "../models/AppModel.js" as AppModel
import "../models/CatalogModel.js" as Model

// An installed app has its own icon. The others have none on this computer, so
// they show their category, and so do modules.
Item {
  id: root

  required property var shell
  required property var app
  property real size: 40
  readonly property var installed: app && !Model.isModule(app) ? AppModel.byId(shell.apps.list, Model.entryId(app)) : null

  width: size
  height: size

  AppIcon {
    anchors.fill: parent
    visible: !!root.installed
    shell: root.shell
    size: root.size
    icon: root.installed ? root.installed.icon : ""
    name: root.app ? root.app.name : ""
  }
  Rectangle {
    anchors.fill: parent
    visible: !root.installed
    radius: root.shell.skin.icon(root.size)
    color: root.shell.theme.colors.border
    Glyph {
      anchors.centerIn: parent
      name: root.app ? Model.about(root.app).glyph : ""
      size: root.size / 2
      color: root.shell.theme.colors.foreground
    }
  }
}
