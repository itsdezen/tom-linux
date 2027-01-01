import QtQuick
import Quickshell
import "../ui"

// The welcome: one step at a time, with the same controls as Settings. An
// ordinary window outside the styles, so it survives choosing another one.
FloatingWindow {
  id: root

  required property var shell
  readonly property var welcome: shell.welcome
  readonly property int gap: shell.theme.geometry.spacing
  readonly property var steps: shell.welcome.steps
  readonly property int at: steps.findIndex(function(item) { return item.id === welcome.step })
  readonly property var step: steps[Math.max(at, 0)]
  readonly property bool last: at === steps.length - 1
  readonly property var pages: ({ hello: hello, region: region, network: network, tools: tools, keyboard: keyboard, updates: updates, appearance: appearance, tour: tour, finish: finish })

  title: shell.i18n.t("shell.welcome.title", {}, "Welcome to Tom")
  color: shell.theme.colors.background
  implicitWidth: 760
  implicitHeight: shell.windowActions.fitHeight(670)
  minimumSize: Qt.size(560, 440)
  onClosed: welcome.close()

  // Enter goes on, unless the step has taken the focus for a form.
  onStepChanged: { scroller.contentY = 0; Qt.callLater(onward.forceActiveFocus) }

  Item {
    anchors.fill: parent
    Keys.onEscapePressed: root.welcome.close()

    Column {
      id: heading
      anchors { top: parent.top; topMargin: root.gap * 5; horizontalCenter: parent.horizontalCenter }
      width: body.width
      spacing: root.gap
      Glyph { anchors.horizontalCenter: parent.horizontalCenter; visible: root.at === 0; name: "tom"; size: 72; color: root.shell.theme.colors.foreground }
      Label {
        shell: root.shell
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: root.step.title
        font.bold: true
        scaleBy: 1.9
        wrapMode: Text.Wrap
        Accessible.role: Accessible.Heading
        Accessible.name: text
      }
      Label {
        shell: root.shell
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: root.step.summary
        color: shell.theme.colors.muted
        wrapMode: Text.Wrap
      }
    }

    PageScroller {
      id: scroller
      objectName: "welcome-page"
      anchors { top: heading.bottom; topMargin: root.gap * 3; left: parent.left; right: parent.right; bottom: footer.top }
      contentHeight: body.height + root.gap * 2

      Loader {
        id: body
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(root.width - root.gap * 6, 600)
        sourceComponent: root.pages[root.welcome.step]
      }
    }

    Component { id: hello; HelloStep { shell: root.shell } }
    Component { id: region; RegionStep { shell: root.shell } }
    Component { id: network; NetworkStep { shell: root.shell } }
    Component { id: tools; ToolsStep { shell: root.shell } }
    Component { id: keyboard; KeyboardStep { shell: root.shell } }
    Component { id: updates; UpdateStep { shell: root.shell } }
    Component { id: appearance; AppearanceStep { shell: root.shell } }
    Component { id: tour; TourStep { shell: root.shell } }
    Component { id: finish; FinishStep { shell: root.shell } }

    Rectangle {
      id: footer
      anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
      height: 60
      color: root.shell.theme.colors.surface

      // The first time, leaving keeps "Get Started" in the menu. Whoever has
      // left before can also remove that.
      PanelButton {
        objectName: "welcome-skip"
        shell: root.shell
        anchors { left: parent.left; leftMargin: root.gap * 2; verticalCenter: parent.verticalCenter }
        height: 34
        idleColor: "transparent"
        visible: !root.last
        label: root.welcome.record.state === "closed" ? shell.i18n.t("shell.welcome.do_not_offer", {}, "Do not offer again") : shell.i18n.t("shell.welcome.skip", {}, "Skip")
        onClicked: if (root.welcome.record.state === "closed") root.welcome.finish(); else root.welcome.close()
      }
      Row {
        anchors.centerIn: parent
        spacing: 6
        Accessible.role: Accessible.StaticText
        Accessible.name: shell.i18n.t("shell.welcome.step_progress", { current: root.at + 1, total: root.steps.length }, "Step " + (root.at + 1) + " of " + root.steps.length)
        Repeater {
          model: root.steps.length
          Rectangle {
            required property int index
            width: index === root.at ? 18 : 6
            height: 6
            radius: root.shell.skin.pill(height)
            color: index <= root.at ? root.shell.theme.colors.accent : root.shell.theme.colors.border
          }
        }
      }
      Row {
        anchors { right: parent.right; rightMargin: root.gap * 2; verticalCenter: parent.verticalCenter }
        spacing: root.gap
        PanelButton { objectName: "welcome-back"; shell: root.shell; height: 34; visible: root.at > 0; label: shell.i18n.t("shell.welcome.back", {}, "Back"); onClicked: root.welcome.back() }
        PanelButton {
          id: onward
          objectName: "welcome-next"
          shell: root.shell
          height: 34
          primary: true
          focus: true
          label: root.last ? shell.i18n.t("shell.common.done", {}, "Done") : root.at === 0 ? shell.i18n.t("shell.welcome.next_start", {}, "Get started") : shell.i18n.t("shell.welcome.next_continue", {}, "Continue")
          onClicked: if (root.last) root.welcome.finish(); else root.welcome.next()
        }
      }
    }
  }
}
