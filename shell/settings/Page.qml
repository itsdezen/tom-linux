import QtQuick
import "../ui"
import "../models/SettingsModel.js" as Model

// One page: messages, live status, settings, links, and the files behind it.
// Long pages keep their uncommon settings behind one Advanced row; deep links
// and search results open it so the wanted row is in sight.
Item {
  id: root

  required property var shell
  readonly property var settings: shell.settings
  readonly property var page: Model.byId(settings.view.pages, settings.page)
  // Through text, so that a new reading keeps the rows that are there.
  readonly property string sectionsText: JSON.stringify(Model.sections(settings.view, settings.page))
  readonly property var sections: JSON.parse(sectionsText)
  readonly property var items: Model.items(settings.view, settings.pending, settings.lists, shell.i18n.t)
  readonly property string filesText: JSON.stringify(Model.fileRows(settings.data, settings.page, shell.config.home, shell.i18n.t))
  readonly property var files: JSON.parse(filesText)
  readonly property int gap: shell.theme.geometry.spacing
  readonly property var advancedKeys: root.page && root.page.advanced_keys ? root.page.advanced_keys : []
  readonly property var mainSections: split(false)
  readonly property var advancedSections: split(true)
  readonly property bool hasAdvanced: advancedSections.length > 0
  property bool advancedOpen: false
  readonly property bool canReset: !!root.page && Model.resetQuestion(root.settings.view, root.settings.page, root.settings.extraRows, shell.i18n.t) !== null

  // By name: `page` is a new object after every reading, which must not scroll.
  readonly property string pageId: settings.page
  onPageIdChanged: {
    scroller.contentY = 0
    revealWanted()
  }

  function split(advanced) {
    var result = []
    root.sections.forEach(function(section) {
      var keys = section.keys.filter(function(key) {
        var hidden = root.advancedKeys.indexOf(key) >= 0
        return advanced ? hidden : !hidden
      })
      if (keys.length > 0) result.push({ title: section.title, keys: keys })
    })
    return result
  }

  function revealWanted() {
    root.advancedOpen = root.advancedKeys.indexOf(root.settings.key) >= 0
  }

  Connections {
    target: root.settings
    function onKeyChanged() { root.revealWanted() }
    function onPageChanged() { root.revealWanted() }
  }

  Component.onCompleted: revealWanted()

  Item {
    id: heading
    anchors { left: parent.left; right: parent.right; top: parent.top }
    height: headingWords.implicitHeight

    Column {
      id: headingWords
      anchors { left: parent.left; right: resetPage.left; rightMargin: shell.skin.space.m }
      spacing: 2
      Label { shell: root.shell; width: parent.width; text: root.page ? root.page.title : ""; font.bold: true; scaleBy: 1.55 }
      Label {
        shell: root.shell
        width: parent.width
        visible: text !== ""
        text: root.page ? root.page.summary : ""
        color: shell.theme.colors.muted
        wrapMode: Text.Wrap
        scaleBy: 0.92
      }
    }
    StatusButton {
      id: resetPage
      objectName: "settings-reset-page"
      shell: root.shell
      anchors { right: parent.right; top: parent.top }
      height: 28
      visible: root.canReset
      glyph: "reset"
      tint: shell.theme.colors.muted
      label: shell.i18n.t("shell.settings.reset_page_short", {}, "Reset page")
      activeFocusOnTab: true
      Accessible.name: shell.i18n.t("shell.settings.reset_page", {}, "Reset this page\u2026")
      onClicked: root.settings.askReset()
    }
  }

  // They stay in sight wherever the page is scrolled to.
  Column {
    id: messages
    anchors { top: heading.bottom; topMargin: height > 0 ? root.gap * 2 : 0; left: parent.left; right: parent.right }
    spacing: root.gap

    Message {
      objectName: "settings-error"
      visible: root.settings.error !== ""
      text: root.settings.error
      strong: true
    }
    Message {
      objectName: "settings-notice"
      visible: root.settings.notice !== ""
      text: root.settings.notice
      action: root.settings.canApply ? shell.i18n.t("shell.settings.apply", {}, "Apply") : ""
      onActed: root.settings.apply()
    }
  }

  PageScroller {
    id: scroller
    objectName: "settings-page"
    anchors { top: messages.bottom; topMargin: root.gap * 2; left: parent.left; right: parent.right; bottom: parent.bottom }
    // The page scrolls to the edge of the window and ends with room below it.
    contentHeight: body.implicitHeight + root.shell.skin.space.xl

    Column {
      id: body
      width: parent.width
      spacing: root.shell.skin.space.xl

      StatusSection { shell: root.shell; width: parent.width; page: root.settings.page }
      Loader {
        width: parent.width
        visible: active
        active: root.settings.page === "updates" || root.settings.page === "about"
        sourceComponent: root.settings.page === "about" ? about : updates
        Component { id: updates; UpdateSection { shell: root.shell } }
        Component { id: about; AboutSection { shell: root.shell } }
      }

      Loader {
        width: parent.width
        visible: active
        active: root.settings.page === "displays"
        sourceComponent: DisplaySection { shell: root.shell }
      }

      Repeater {
        model: root.mainSections
        Column {
          id: section
          required property var modelData
          width: body.width
          spacing: root.shell.skin.space.s
          Heading { shell: root.shell; text: section.modelData.title }
          Group {
            shell: root.shell
            width: section.width
            Repeater {
              model: section.modelData.keys
              SettingRow {
                required property string modelData
                required property int index
                shell: root.shell
                width: section.width
                item: root.items[modelData]
                divided: index > 0
                onRevealed: scroller.revealLater(this)
              }
            }
          }
        }
      }

      Loader {
        width: parent.width
        visible: active
        active: root.settings.page === "keyboard"
        sourceComponent: InputSourcesSection { shell: root.shell }
      }

      Group {
        shell: root.shell
        width: parent.width
        visible: root.hasAdvanced
        Pressable {
          objectName: "settings-advanced"
          shell: root.shell
          width: parent.width
          height: 42
          color: "transparent"
          radius: shell.skin.radius.item
          activeFocusOnTab: true
          Accessible.name: root.advancedOpen
            ? shell.i18n.t("shell.settings.advanced_hide", {}, "Hide advanced settings")
            : shell.i18n.t("shell.settings.advanced_show", {}, "Advanced settings")
          Accessible.role: Accessible.Button
          onClicked: root.advancedOpen = !root.advancedOpen
          Glyph {
            id: slidersGlyph
            anchors { left: parent.left; leftMargin: shell.skin.space.l; verticalCenter: parent.verticalCenter }
            name: "sliders"
            size: 14
            color: shell.theme.colors.muted
          }
          Label {
            shell: root.shell
            anchors { left: slidersGlyph.right; leftMargin: shell.skin.space.s; verticalCenter: parent.verticalCenter }
            text: root.advancedOpen
              ? shell.i18n.t("shell.settings.advanced_hide", {}, "Hide advanced settings")
              : shell.i18n.t("shell.settings.advanced_show", {}, "Advanced settings")
          }
          Glyph {
            anchors { right: parent.right; rightMargin: shell.skin.space.l; verticalCenter: parent.verticalCenter }
            name: "forward"
            size: 12
            rotation: root.advancedOpen ? 90 : 0
            color: shell.theme.colors.muted
          }
        }
      }

      Repeater {
        model: root.advancedOpen ? root.advancedSections : []
        Column {
          id: advancedSection
          required property var modelData
          width: body.width
          spacing: root.shell.skin.space.s
          Heading { shell: root.shell; text: advancedSection.modelData.title }
          Group {
            shell: root.shell
            width: advancedSection.width
            Repeater {
              model: advancedSection.modelData.keys
              SettingRow {
                required property string modelData
                required property int index
                shell: root.shell
                width: advancedSection.width
                item: root.items[modelData]
                divided: index > 0
                onRevealed: scroller.revealLater(this)
              }
            }
          }
        }
      }

      Loader {
        width: parent.width
        visible: active
        active: root.settings.page === "language"
        sourceComponent: SystemLanguageRow { shell: root.shell }
      }
      Loader {
        width: parent.width
        visible: active
        active: root.settings.page === "date-time"
        sourceComponent: Group { shell: root.shell; ZoneRow { shell: root.shell; width: parent.width } }
      }

      Loader {
        width: parent.width
        visible: active
        active: root.settings.page === "shortcuts"
        sourceComponent: ShortcutSection { shell: root.shell }
      }

      Column {
        width: parent.width
        spacing: root.shell.skin.space.s
        visible: !!root.page && !!root.page.links && root.page.links.length > 0
        Heading { shell: root.shell; text: shell.i18n.t("shell.settings.related", {}, "More") }
        Group {
          shell: root.shell
          width: parent.width
          Repeater {
            model: root.page && root.page.links || []
            LinkRow {
              required property var modelData
              required property int index
              shell: root.shell
              width: parent.width
              link: modelData
              divided: index > 0
            }
          }
        }
      }

      Column {
        width: parent.width
        spacing: root.shell.skin.space.s
        visible: root.files.length > 0
        Heading { shell: root.shell; text: shell.i18n.t("shell.settings.files", {}, "Configuration files") }
        Group {
          shell: root.shell
          width: parent.width
          Repeater {
            model: root.files
            Item {
              id: file
              required property var modelData
              required property int index
              width: parent.width
              height: Math.max(42, paths.implicitHeight + root.shell.skin.space.m)
              Rectangle { visible: file.index > 0; width: parent.width - root.shell.skin.space.l * 2; x: root.shell.skin.space.l; height: 1; color: root.shell.theme.colors.border }
              Column {
                id: paths
                anchors { left: parent.left; leftMargin: root.shell.skin.space.l; right: buttons.left; rightMargin: root.gap; verticalCenter: parent.verticalCenter }
                spacing: 1
                Label {
                  objectName: "file-path-" + file.modelData.name
                  shell: root.shell
                  width: parent.width
                  text: file.modelData.display
                  color: shell.theme.colors.muted
                  elide: Text.ElideMiddle
                  scaleBy: 0.85
                }
                Label {
                  objectName: "file-absent-" + file.modelData.name
                  shell: root.shell
                  visible: !file.modelData.exists
                  width: parent.width
                  text: file.modelData.createdText
                  color: shell.theme.colors.muted
                  scaleBy: 0.8
                }
                Label {
                  objectName: "file-real-" + file.modelData.name
                  shell: root.shell
                  visible: file.modelData.linked
                  width: parent.width
                  text: file.modelData.realText
                  color: shell.theme.colors.muted
                  elide: Text.ElideMiddle
                  scaleBy: 0.8
                }
              }
              Row {
                id: buttons
                anchors { right: parent.right; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
                spacing: 2
                Small {
                  objectName: "file-copy-" + file.modelData.name
                  label: shell.i18n.t("shell.settings.copy_path", {}, "Copy path")
                  onClicked: root.settings.copy(file.modelData.path)
                }
                Small {
                  objectName: "file-copy-real-" + file.modelData.name
                  visible: file.modelData.linked
                  label: shell.i18n.t("shell.settings.copy_real_path", {}, "Copy real path")
                  onClicked: root.settings.copy(file.modelData.realPath)
                }
                Small {
                  objectName: "file-open-" + file.modelData.name
                  visible: file.modelData.exists
                  label: shell.i18n.t("shell.settings.open_file", {}, "Open config file")
                  onClicked: root.settings.openFile(file.modelData.realPath)
                }
              }
            }
          }
        }
      }
    }
  }

  component Small: StatusButton {
    shell: root.shell
    height: 28
    activeFocusOnTab: true
    tint: shell.theme.colors.accent
  }

  component Message: Rectangle {
    id: message
    property string text
    property string action
    property bool strong: false
    signal acted()
    width: root.width
    height: Math.max(messageText.implicitHeight, 28) + root.shell.skin.space.m * 2
    radius: root.shell.skin.radius.card
    color: strong ? Qt.alpha(root.shell.theme.colors.red, 0.14) : root.shell.theme.colors.surface_raised
    border.width: 0
    Label {
      id: messageText
      shell: root.shell
      anchors { left: parent.left; right: tools.left; leftMargin: root.shell.skin.space.l; rightMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
      text: message.text
      wrapMode: Text.Wrap
    }
    Row {
      id: tools
      anchors { right: parent.right; rightMargin: root.shell.skin.space.m; verticalCenter: parent.verticalCenter }
      Small { visible: message.action !== ""; label: message.action; onClicked: message.acted() }
      Small { glyph: "close"; Accessible.name: shell.i18n.t("shell.common.dismiss", {}, "Dismiss"); onClicked: root.settings.dismiss() }
    }
  }
}
