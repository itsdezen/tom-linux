import QtQuick
import Quickshell.Widgets
import "../models/LockModel.js" as Model
import "../models/StatusModel.js" as Status

// What covers one screen while the session is locked. It shows the time, the
// user and the password field, and nothing about what is open or came in.
//
// With several screens, only the one with the keyboard shows the field. The
// others keep theirs, unseen but ready: whichever window the desktop gives the
// keyboard to can be typed in at once, and becomes the one that shows it.
Rectangle {
  id: root

  required property var shell
  readonly property var lock: shell.lock
  readonly property var colors: shell.theme.colors
  readonly property int gap: shell.theme.geometry.spacing
  readonly property bool main: lock.main === root
  readonly property bool hasKeyboard: Window.active
  onHasKeyboardChanged: if (hasKeyboard) lock.useScreen(root)
  readonly property var sizes: Model.layout(width, height, person.height, shell.skin.layout.lock.clock === "center")

  // Give the field the keyboard.
  function take() { if (field) field.forceActiveFocus() }

  color: root.colors.background

  WallpaperImage {
    objectName: "lock-wallpaper"
    shell: root.shell
    anchors.fill: parent
  }

  // The same wallpaper shows through a theme-colored scrim, so light themes
  // keep dark text readable and dark themes stay quiet behind the clock.
  Rectangle {
    anchors.fill: parent
    color: Qt.alpha(root.colors.background, root.shell.theme.mode === "light" ? 0.92 : 0.25)
  }

  MouseArea {
    anchors.fill: parent
    onClicked: field.forceActiveFocus()
  }

  Item {
    anchors.fill: parent
    opacity: root.lock.leaving ? 0 : 1
    Behavior on opacity { NumberAnimation { duration: root.lock.leaveDuration } }

    Column {
      anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: root.sizes.clockTop }
      Label {
        objectName: "lock-time"
        shell: root.shell
        anchors.horizontalCenter: parent.horizontalCenter
        // The hour and minute part of the bar's clock format, 24-hour if it has none.
        text: root.shell.clock.date.toLocaleTimeString(root.shell.i18n.formats, (/h+:mm( AP)?/i.exec(root.shell.config.user.clockFormat) || ["HH:mm"])[0])
        font.bold: true
        scaleBy: 7 * root.sizes.scale
      }
      Label {
        shell: root.shell
        anchors.horizontalCenter: parent.horizontalCenter
        text: root.shell.clock.date.toLocaleDateString(root.shell.i18n.formats, Locale.LongFormat)
        scaleBy: 1.6 * Math.max(root.sizes.scale, 0.6)
      }
    }

    Column {
      id: person
      objectName: "lock-person"
      anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: root.sizes.personTop }
      width: root.sizes.personWidth
      // Not `visible`, which would take the keyboard from the field.
      opacity: root.main ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: root.shell.skin.motion.fast } }
      spacing: root.gap * 1.5

      ClippingRectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        visible: root.sizes.picture > 0
        width: root.sizes.picture
        height: width
        radius: height / 2
        color: root.colors.accent

        Label {
          shell: root.shell
          anchors.centerIn: parent
          visible: picture.status !== Image.Ready
          text: root.lock.initials
          color: root.colors.accent_foreground
          font.bold: true
          scaleBy: 2.4
        }
        Image {
          id: picture
          anchors.fill: parent
          asynchronous: true
          fillMode: Image.PreserveAspectCrop
          sourceSize: Qt.size(168, 168)
          source: root.lock.userPicture ? "file://" + root.lock.userPicture.split("/").map(encodeURIComponent).join("/") : ""
        }
      }
      Label {
        shell: root.shell
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: root.lock.userName
        font.bold: true
        scaleBy: 1.3
      }

      Rectangle {
        width: parent.width
        height: 44
        radius: Math.min(root.shell.skin.radius.panel, height / 2)
        color: root.colors.background
        border.width: field.activeFocus || root.lock.failures > 0 && field.text === "" ? 1 : 0
        border.color: root.lock.failures > 0 && field.text === "" ? root.colors.red : root.colors.accent
        opacity: root.lock.ready || root.lock.checking ? 1 : 0.6
        transform: Translate { id: shift }

        TextInput {
          id: field
          objectName: "lock-password"
          anchors { left: parent.left; right: submit.left; leftMargin: 18; rightMargin: 6; verticalCenter: parent.verticalCenter }
          focus: true
          clip: true
          readOnly: !root.lock.ready
          echoMode: TextInput.Password
          passwordMaskDelay: 0
          inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
          color: root.colors.foreground
          selectionColor: root.colors.selection
          selectedTextColor: root.colors.selection_foreground
          font.family: root.shell.theme.typography.ui_family
          font.pointSize: root.shell.theme.typography.ui_size * 1.1
          text: root.lock.password
          onTextEdited: {
            root.lock.password = text
            text = Qt.binding(function() { return root.lock.password })
          }
          onAccepted: root.lock.submit()
          Accessible.role: Accessible.EditableText
          Accessible.name: root.shell.i18n.t("shell.lock.password", {}, "Password")
          Accessible.ignored: !root.main
          Accessible.description: root.lock.hint

          Keys.onPressed: function(event) {
            // Whoever types here must see it.
            root.lock.useScreen(root)
            // A key held while a sleeping screen wakes would fill the field.
            if (event.isAutoRepeat && event.key !== Qt.Key_Backspace && event.key !== Qt.Key_Delete) event.accepted = true
            else if (event.key === Qt.Key_Escape) root.lock.password = ""
            else root.lock.typed(event.text, (event.modifiers & Qt.ShiftModifier) !== 0)
          }
          Keys.onReleased: function(event) { if (event.key === Qt.Key_CapsLock) root.lock.readCapsLock() }

          Label {
            shell: root.shell
            anchors.verticalCenter: parent.verticalCenter
            visible: field.text === ""
            text: root.shell.i18n.t("shell.lock.password", {}, "Password")
            color: root.colors.muted
          }
        }

        StatusButton {
          id: submit
          shell: root.shell
          anchors { right: parent.right; rightMargin: 5; verticalCenter: parent.verticalCenter }
          width: 34
          height: 34
          radius: root.shell.skin.pill(height)
          enabled: root.lock.ready && root.main
          glyph: "forward"
          tint: field.text === "" ? root.colors.muted : root.colors.foreground
          Accessible.name: root.lock.submitName
          onClicked: root.lock.submit()
        }
      }
      Label {
        objectName: "lock-hint"
        shell: root.shell
        width: parent.width
        height: 40
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignTop
        wrapMode: Text.Wrap
        text: root.lock.hint
        color: root.lock.failures > 0 && !root.lock.checking ? root.colors.red : root.colors.muted
      }
    }

    Label {
      shell: root.shell
      anchors { right: parent.right; bottom: parent.bottom; margins: root.gap * 3 }
      visible: root.shell.battery.present
      text: Status.batteryLabel(root.shell.battery.level, root.shell.battery.charging, 0, root.shell.i18n.t)
      color: root.colors.foreground
    }
  }

  // Shake the head at a wrong password, unless movement is unwanted.
  Connections {
    target: root.lock
    function onFailuresChanged() { if (root.lock.failures > 0 && root.shell.skin.effects.motion === "full") shake.restart() }
    function onLockedChanged() { field.forceActiveFocus() }
  }
  SequentialAnimation {
    id: shake
    objectName: "lock-shake"
    NumberAnimation { target: shift; property: "x"; to: -12; duration: 45 }
    NumberAnimation { target: shift; property: "x"; to: 10; duration: 65 }
    NumberAnimation { target: shift; property: "x"; to: -6; duration: 55 }
    NumberAnimation { target: shift; property: "x"; to: 0; duration: 45 }
  }

  // Coming back from another console can leave the field without focus.
  Window.onActiveFocusItemChanged: if (Window.activeFocusItem === null) Qt.callLater(root.take)
  Component.onCompleted: {
    lock.addScreen(root)
    if (hasKeyboard) lock.useScreen(root)
    field.forceActiveFocus()
  }
  Component.onDestruction: lock.removeScreen(root)
}
