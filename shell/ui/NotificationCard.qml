import QtQuick
import "../models/NotificationModel.js" as Model

// One notification: the picture sent along or the app's icon, the text and the
// actions.
Card {
  id: root

  required property var item

  readonly property var app: shell.apps.forNotification(item.desktopEntry, item.appName)
  readonly property string picture: Model.picture(item.image)

  // Whether a click leads somewhere.
  readonly property bool leads: { var found = shell.notifications.target(item); return found.action !== null || found.window !== null }

  signal closed()

  function follow() {
    if (!leads) return
    // The window gets the keyboard only once a panel has let go of it.
    shell.surfaces.close()
    Qt.callLater(shell.notifications.activate, item)
  }

  implicitHeight: Math.max(body.implicitHeight, 32) + shell.skin.space.m * 2
  border.color: item.urgency === 2 ? shell.theme.colors.red : shell.theme.colors.border
  Accessible.role: Accessible.Notification
  Accessible.name: item.summary
  Accessible.onPressAction: follow()

  Pressable {
    objectName: "notification-open"
    anchors.fill: parent
    shell: root.shell
    radius: root.radius
    enabled: root.leads
    activeFocusOnTab: root.leads
    Accessible.name: root.item.summary
    onClicked: root.follow()
  }

  AppIcon {
    id: icon
    objectName: "notification-icon"
    anchors { left: parent.left; top: parent.top; margins: root.shell.skin.space.m }
    visible: !photo.visible
    shell: root.shell
    icon: root.app ? root.app.icon : root.item.appName === "Tom" ? "glyph:tom" : root.item.appIcon || ""
    name: root.item.appName
  }
  Image {
    id: photo
    anchors.fill: icon
    visible: status === Image.Ready
    source: root.picture.charAt(0) === "/" ? "file://" + root.picture : root.picture
    sourceSize: Qt.size(64, 64)
    fillMode: Image.PreserveAspectFit
    asynchronous: true
  }

  Column {
    id: body
    anchors { left: icon.right; right: close.left; top: parent.top; margins: root.shell.skin.space.m }
    spacing: 4

    Label { shell: root.shell; width: parent.width; text: root.item.appName; color: shell.theme.colors.muted; scaleBy: 0.85 }
    Label { shell: root.shell; width: parent.width; text: root.item.summary; font.bold: true; wrapMode: Text.Wrap; maximumLineCount: 2 }
    Label {
      shell: root.shell
      width: parent.width
      visible: text !== ""
      text: Model.plain(root.item.body)
      wrapMode: Text.Wrap
      maximumLineCount: 4
    }
    Row {
      spacing: root.shell.skin.space.s
      topPadding: root.shell.skin.space.xs
      visible: choices.count > 0
      Repeater {
        id: choices
        // "default" is the action of clicking the notification itself.
        model: root.item.actions.filter(function(action) { return action.identifier !== "default" && action.text !== "" })
        StatusButton {
          required property var modelData
          shell: root.shell
          idleColor: Qt.alpha(shell.theme.colors.foreground, 0.08)
          padding: shell.skin.space.m
          activeFocusOnTab: true
          height: 28
          label: modelData.text
          onClicked: modelData.invoke()
        }
      }
    }
  }

  StatusButton {
    id: close
    shell: root.shell
    anchors { right: parent.right; top: parent.top; margins: root.shell.skin.space.xs }
    width: 28
    height: 28
    glyph: "close"
    activeFocusOnTab: true
    Accessible.name: root.shell.i18n.t("shell.common.dismiss", {}, "Dismiss")
    onClicked: root.closed()
  }
}
