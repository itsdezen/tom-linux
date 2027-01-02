import QtQuick
import Quickshell
import "ui"

// The whole desktop, once, for every style: bar, dock, menu, launcher, search,
// Action Center, notification center, questions and pop-ups. A style only
// changes values in the skin that these read, so changing it rebuilds nothing.
Scope {
  id: root

  required property var shell
  readonly property string surface: shell.surfaces.current
  readonly property string launcher: shell.skin.layout.launcher
  readonly property bool grid: launcher !== "list"

  Bar { shell: root.shell }
  Dock { shell: root.shell }
  Toasts { shell: root.shell }
  OsdPanel { shell: root.shell }

  LazyLoader {
    active: root.shell.switcher.shown
    SwitcherPanel { shell: root.shell }
  }
  LazyLoader {
    active: root.surface === "overview"
    Variants {
      model: Quickshell.screens
      Overview {
        required property var modelData
        shell: root.shell
        screen: modelData
      }
    }
  }
  LazyLoader {
    active: root.surface === "menu"
    PanelHost {
      shell: root.shell
      panelWidth: Math.round(shell.skin.size.menu * Math.max(1, shell.theme.typography.ui_size / 11))
      pad: shell.skin.space.s
      MenuPanel { shell: root.shell; width: parent.width }
    }
  }
  // As a list, the launcher is search that starts with every app.
  LazyLoader {
    active: root.surface === "launcher" && root.launcher === "grid"
    AppGrid { shell: root.shell }
  }
  LazyLoader {
    active: root.surface === "launcher" && root.launcher === "grid-card"
    PanelHost {
      id: card
      shell: root.shell
      panelWidth: 5 * 140 + pad * 2
      side: Qt.AlignHCenter
      middle: true
      AppPages { shell: root.shell; host: card; width: parent.width; height: Math.min(520, card.room) }
    }
  }
  LazyLoader {
    active: root.surface === "search" || root.surface === "launcher" && !root.grid
    PanelHost {
      id: finder
      shell: root.shell
      panelWidth: shell.skin.size.search
      pad: shell.skin.space.s
      side: Qt.AlignHCenter
      middle: true
      SearchPanel {
        shell: root.shell
        width: parent.width
        listAll: !root.grid
        launcherOnly: root.surface === "launcher" && !root.grid
        limit: root.grid ? 8 : 200
        maximumHeight: Math.min(420, finder.room - 100)
        placeholder: root.grid ? root.shell.i18n.t("shell.common.search", {}, "Search") : root.shell.i18n.t("shell.styles.search_apps_actions", {}, "Search apps and actions")
      }
    }
  }
  LazyLoader {
    active: root.surface === "action-center"
    PanelHost {
      id: center
      shell: root.shell
      side: Qt.AlignRight
      ActionCenter { shell: root.shell; width: parent.width; maximumHeight: center.room }
    }
  }
  LazyLoader {
    active: root.surface === "notification-center"
    PanelHost {
      id: day
      shell: root.shell
      side: Qt.AlignRight
      DayPanel { shell: root.shell; width: parent.width; maximumHeight: day.room }
    }
  }
  LazyLoader {
    active: root.surface === "calendar"
    PanelHost {
      id: month
      readonly property var bar: shell.skin.layout.bar
      shell: root.shell
      panelWidth: 320
      side: bar.start.indexOf("clock") >= 0 ? Qt.AlignLeft : bar.center.indexOf("clock") >= 0 ? Qt.AlignHCenter : Qt.AlignRight
      CalendarPanel { shell: root.shell; width: parent.width; maximumHeight: month.room }
    }
  }
  LazyLoader {
    active: root.surface === "confirm"
    PanelHost {
      shell: root.shell
      panelWidth: 380
      pad: shell.skin.space.xl
      side: Qt.AlignHCenter
      middle: true
      ConfirmPanel { shell: root.shell; width: parent.width }
    }
  }
}
