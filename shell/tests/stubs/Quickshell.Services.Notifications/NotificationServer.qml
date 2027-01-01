import QtQuick

QtObject {
  id: root
  objectName: "notification-server"
  property bool keepOnReload
  property bool persistenceSupported
  property bool actionsSupported
  property bool imageSupported
  property bool bodyMarkupSupported
  property var trackedNotifications: ({ values: [] })

  // The last action that was chosen; the notification then goes, as with most senders.
  property string chosen

  signal notification(var item)

  component Notification: QtObject {
    id: note
    property string appName
    property string desktopEntry
    property string appIcon
    property string image
    property string summary
    property string body
    property int urgency
    property real expireTimeout: -1
    property bool tracked
    property bool lastGeneration
    property var actions: [{ identifier: "default", text: "Open", invoke: function() { note.choose("default") } }, { identifier: "reply", text: "Reply", invoke: function() { note.choose("reply") } }]
    function choose(action) { root.chosen = summary + " " + action; dismiss() }
    signal closed(int reason)
    function dismiss() {
      var self = this
      root.trackedNotifications = { values: root.trackedNotifications.values.filter(function(item) { return item !== self }) }
      closed(2)
    }
  }
  readonly property Component item: Notification {}

  function send(app, summary, urgency) {
    var made = item.createObject(root, { appName: app, summary: summary, urgency: urgency, body: "<b>Plain</b> text body" })
    notification(made)
    if (made.tracked) trackedNotifications = { values: trackedNotifications.values.concat([made]) }
  }
}
