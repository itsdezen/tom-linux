import QtQuick
import Quickshell
import Quickshell.Wayland

// Pop-ups in the corner that the style names. The window exists only while there are any
// and takes neither the keyboard nor clicks outside the cards.
PanelWindow {
  id: root

  required property var shell
  readonly property int gap: shell.skin.window.gaps_out
  readonly property string place: shell.skin.layout.notifications.position

  visible: shell.notifications.toasts.length > 0 && shell.surfaces.current === ""
  // Whoever had the list open has seen them.
  readonly property bool listed: ["action-center", "notification-center"].indexOf(shell.surfaces.current) >= 0
  onListedChanged: if (!listed) shell.notifications.toasts = []
  color: "transparent"
  implicitWidth: 380
  implicitHeight: Math.max(cards.implicitHeight, 1)
  exclusionMode: ExclusionMode.Normal
  exclusiveZone: 0
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "tom-toasts"
  anchors {
    top: root.place !== "bottom-end"
    bottom: root.place === "bottom-end"
    left: root.place === "top-start"
    right: root.place === "top-end" || root.place === "bottom-end"
  }
  // Below the on-screen display while that is in the same corner.
  readonly property int below: shell.osd.shown && shell.skin.layout.osd.position === "top-end" && place === "top-end" ? 76 + gap : 0
  margins { top: root.gap + root.below; bottom: root.gap; left: root.gap; right: root.gap }

  Column {
    id: cards
    width: parent.width
    spacing: root.shell.theme.geometry.spacing

    // A new one leaves the time of the others alone.
    KeyedModel { id: keyed; keys: root.shell.notifications.toasts }
    Repeater {
      model: keyed.rows
      NotificationCard {
        id: card
        required property var key
        readonly property int duration: root.shell.notifications.duration(key)

        shell: root.shell
        width: cards.width
        item: key
        onClosed: item.dismiss()

        // Being read.
        HoverHandler { id: pointer }
        // The pop-up goes, the notification stays in the history. Behind a panel
        // nobody sees it, so its time starts afterwards.
        Timer {
          interval: Math.max(card.duration, 1)
          running: card.duration > 0 && !pointer.hovered && root.visible
          onTriggered: root.shell.notifications.hideToast(card.key)
        }
      }
    }
  }
}
