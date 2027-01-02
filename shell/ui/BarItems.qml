import QtQuick
import Quickshell.Services.SystemTray
import "../models/StatusModel.js" as Status

// The bar items named in the skin (layout.bar.start, center or end).
Row {
  id: root

  required property var shell
  required property var screen
  // The bar window, needed to place menus.
  required property var window
  required property var names
  // How much lower than the bar the items are, on each side.
  property real inset: 0
  // Whether these begin or end the bar.
  property bool first: false
  property bool last: false

  readonly property var builtin: ({
    "menu": menu, "app-menu": appMenu, "workspaces": workspaces, "clock": clock, "tray": tray, "network": network,
    "bluetooth": bluetooth, "audio": audio, "battery": battery, "recording": recording, "search": search, "action-center": controls,
    "active-window": activeWindow, "media": media, "updates": updates, "microphone": microphone, "brightness": brightness,
    "keyboard-layout": layout, "notifications": notifications, "spacer": spacer
  })

  height: parent ? parent.height : implicitHeight
  spacing: root.shell.skin.space.xs

  Repeater {
    model: root.names

    Loader {
      id: slot
      required property string modelData
      required property int index
      // What is left to the ends of the bar belongs to the outermost items.
      readonly property real before: root.first && index === 0 ? root.window.edge : 0
      readonly property real after: root.last && index === root.names.length - 1 ? root.window.edge : 0
      // An invisible or empty item is not in the Row at all: it takes neither
      // its own width nor the spacing between its neighbours.
      readonly property bool shown: slot.item !== null && (slot.item.present === undefined || slot.item.present)
        && slot.item.implicitWidth > 0
      visible: shown
      height: root.height
      sourceComponent: root.builtin[modelData] || null
      Component.onCompleted: if (!sourceComponent) console.warn("tom: unknown bar item", modelData)
    }
  }

  component BarButton: StatusButton {
    shell: root.shell
    property bool present: true
    visible: present
    height: root.height
    reach: root.inset
    reachLeft: parent && parent.before || 0
    reachRight: parent && parent.after || 0
    quiet: true
  }

  component SurfaceItem: BarButton {
    property string surface
    highlighted: shell.surfaces.current !== "" && (shell.surfaces.page || shell.surfaces.current) === surface
    onClicked: shell.surfaces.toggle(surface, root.screen, mapToItem(null, width / 2, 0).x)
  }

  Component { id: menu; SurfaceItem { surface: "menu"; glyph: "tom"; Accessible.name: root.shell.i18n.t("shell.bar.tom_menu", {}, "Tom menu") } }
  Component { id: appMenu; AppMenu { shell: root.shell; window: root.window; inset: root.inset } }
  Component { id: search; SurfaceItem { surface: "search"; glyph: "search"; Accessible.name: root.shell.i18n.t("shell.bar.search", {}, "Search") } }
  Component {
    id: controls
    SurfaceItem {
      surface: "action-center"
      glyph: root.shell.notifications.doNotDisturb ? "bell-off" : "sliders"
      Accessible.name: root.shell.i18n.t("shell.bar.action_center", {}, "Action Center")
    }
  }
  // Only there while the screen is recorded; a click stops it.
  Component {
    id: recording
    BarButton {
      objectName: "bar-recording"
      present: root.shell.capture.recording
      glyph: "stop"
      tint: root.shell.theme.colors.red
      Accessible.name: root.shell.i18n.t("shell.menu.capture_stop", {}, "Stop Recording")
      onClicked: root.shell.capture.run("stop")
    }
  }
  Component {
    id: network
    SurfaceItem {
      surface: "wifi"
      glyph: Status.networkGlyph(root.shell.network.kind, root.shell.network.strength)
      Accessible.name: Status.networkLabel(root.shell.network.kind, root.shell.network.name, root.shell.i18n.t)
    }
  }
  Component {
    id: bluetooth
    SurfaceItem {
      present: root.shell.bluetooth.enabled
      surface: "bluetooth"
      glyph: "bluetooth"
      tint: root.shell.theme.colors.foreground
      Accessible.name: root.shell.i18n.t("shell.bar.bluetooth", {}, "Bluetooth")
    }
  }
  Component {
    id: clock
    SurfaceItem {
      objectName: "bar-clock"
      surface: root.shell.skin.layout.notifications.center === "panel" ? "notification-center" : "calendar"
      label: root.shell.i18n.dateText(root.shell.clock.date, root.shell.config.user.clockFormat)
      Accessible.name: label + ", " + root.shell.clock.date.toLocaleDateString(root.shell.i18n.formats, Locale.LongFormat)
    }
  }
  Component {
    id: audio
    SurfaceItem {
      surface: "sound"
      present: root.shell.audio.available
      glyph: Status.volumeGlyph(root.shell.audio.volume, root.shell.audio.muted)
      Accessible.name: root.shell.i18n.t("shell.bar.volume", { percent: Status.percent(root.shell.audio.volume) }, "Volume " + Status.percent(root.shell.audio.volume) + "%")
      onRightClicked: root.shell.audio.toggleMuted()
      onMiddleClicked: root.shell.audio.toggleMuted()
      wheel: true
      onScrolled: function(steps) { root.shell.audio.setVolume(root.shell.audio.volume + steps * 0.05) }
    }
  }
  Component {
    id: battery
    SurfaceItem {
      objectName: "bar-battery"
      surface: "power"
      present: root.shell.battery.present
      glyph: Status.batteryGlyph(root.shell.battery.level, root.shell.battery.charging)
      glyphSize: 19
      label: root.shell.config.user.menuBarBatteryPercent ? Status.percent(root.shell.battery.level) + "%" : ""
      tint: !root.shell.battery.charging && root.shell.battery.level < 0.15
        ? root.shell.theme.colors.red : root.shell.theme.colors.foreground
      Accessible.name: root.shell.i18n.t("shell.bar.battery", { label: Status.batteryLabel(root.shell.battery.level, root.shell.battery.charging, root.shell.battery.secondsLeft, root.shell.i18n.t) }, "Battery " + Status.batteryLabel(root.shell.battery.level, root.shell.battery.charging, root.shell.battery.secondsLeft, root.shell.i18n.t))
    }
  }
  Component { id: workspaces; WorkspaceList { shell: root.shell; inset: root.inset } }
  Component { id: activeWindow; AppMenu { shell: root.shell; window: root.window; inset: root.inset; titled: true } }
  Component { id: spacer; Item { property bool present: true; implicitWidth: 12; width: 12; height: 1 } }
  // What is playing: a click stops or goes on, the wheel changes the track.
  Component {
    id: media
    BarButton {
      objectName: "bar-media"
      present: root.shell.media.available
      glyph: root.shell.media.playing ? "pause" : "play"
      label: root.shell.media.title.length > 28 ? root.shell.media.title.slice(0, 27) + "\u2026" : root.shell.media.title
      Accessible.name: [root.shell.media.title, root.shell.media.artist].filter(function(part) { return part !== "" }).join(" \u2013 ")
      onClicked: root.shell.media.toggle()
      wheel: true
      onScrolled: function(steps) { if (steps > 0) root.shell.media.previous(); else root.shell.media.next() }
    }
  }
  Component {
    id: updates
    BarButton {
      objectName: "bar-updates"
      present: root.shell.controls.updates > 0
      glyph: "update"
      Accessible.name: root.shell.controls.updates === 1 ? root.shell.i18n.t("shell.ui.update_one", {}, "1 update")
        : root.shell.i18n.t("shell.ui.updates_many", { count: root.shell.controls.updates }, root.shell.controls.updates + " updates")
      onClicked: root.shell.settings.open("updates")
    }
  }
  // While an app listens, or while it is muted.
  Component {
    id: microphone
    BarButton {
      objectName: "bar-microphone"
      present: root.shell.audio.inputAvailable && (root.shell.audio.listening || root.shell.audio.inputMuted)
      glyph: root.shell.audio.inputMuted ? "microphone-off" : "microphone"
      tint: root.shell.theme.colors.foreground
      Accessible.name: root.shell.audio.inputMuted ? root.shell.i18n.t("shell.ui.mic_on", {}, "Turn the microphone on") : root.shell.i18n.t("shell.ui.mic_off", {}, "Turn the microphone off")
      onClicked: root.shell.audio.toggleInputMuted()
    }
  }
  Component {
    id: brightness
    SurfaceItem {
      surface: "action-center"
      present: root.shell.controls.hasBrightness
      glyph: "sun"
      Accessible.name: root.shell.i18n.t("shell.action_center.brightness", {}, "Brightness") + " " + Status.percent(root.shell.controls.brightness) + "%"
      wheel: true
      onScrolled: function(steps) { root.shell.controls.setBrightness(root.shell.controls.brightness + steps * 0.05) }
    }
  }
  Component {
    id: layout
    Item {
      id: inputItem
      objectName: "bar-input-source"
      property bool present: true
      readonly property var sources: root.shell.inputSources
      readonly property string glyph: sources.glyph
      readonly property string short: sources.short
      readonly property string label: sources.label
      Accessible.name: inputButton.Accessible.name
      implicitWidth: inputButton.width
      width: inputButton.width
      height: root.height

      Pressable {
        id: inputButton
        objectName: "bar-layout"
        shell: root.shell
        readonly property string glyph: inputItem.sources.glyph
        readonly property string short: inputItem.sources.short
        readonly property bool filled: inputItem.sources.filled
        height: root.height
        width: badge.width + shell.skin.space.s * 2
        quiet: true
        highlighted: inputMenu.visible
        reach: root.inset
        radius: quiet ? shell.skin.pill(height) : shell.skin.radius.control
        Accessible.role: Accessible.Button
        Accessible.name: root.shell.i18n.t("shell.bar.input_source", { name: inputItem.sources.label }, "Input source: " + inputItem.sources.label)
        Accessible.description: inputItem.sources.active ? root.shell.i18n.t("shell.input_sources.active", {}, "Input method active") : root.shell.i18n.t("shell.input_sources.keyboard", {}, "Keyboard")
        onClicked: inputMenu.toggle()
        onRightClicked: inputItem.sources.next()
        onMiddleClicked: inputItem.sources.next()

        InputSourceBadge {
          id: badge
          anchors.centerIn: parent
          shell: root.shell
          short: inputItem.sources.short
          filled: inputItem.sources.filled
        }
      }
      PopupMenu {
        id: inputMenu
        shell: root.shell
        host: root.window
        target: inputButton
        entries: {
          var rows = inputItem.sources.items.map(function(item) {
            return {
              id: "source", value: item.id, title: item.name,
              glyph: item.kind === "engine" ? "globe" : "keyboard",
              checked: item.id === inputItem.sources.current
            }
          })
          if (rows.length > 0) rows.push({ separator: true })
          rows.push({ id: "settings", title: root.shell.i18n.t("shell.settings.page.keyboard.title", {}, "Keyboard") + " — " + root.shell.i18n.t("shell.settings.input_sources.title", {}, "Input Sources"), glyph: "settings" })
          return rows
        }
        onChosen: function(entry) {
          if (entry.id === "settings") root.shell.settings.open("keyboard")
          else if (entry.id === "source" && entry.value !== inputItem.sources.current) inputItem.sources.activate(entry.value)
        }
      }
    }
  }
  Component {
    id: notifications
    SurfaceItem {
      surface: "notification-center"
      glyph: root.shell.notifications.doNotDisturb ? "bell-off" : "bell"
      tint: root.shell.theme.colors.foreground
      Accessible.name: root.shell.i18n.t("shell.ui.notifications", {}, "Notifications")
    }
  }
  Component {
    id: tray
    Row {
      id: trayRow
      property bool present: true
      spacing: root.shell.skin.space.xs
      // More than these wait behind an arrow.
      readonly property int most: 6
      property bool unfolded: false
      // Fcitx5 exports its own keyboard StatusNotifierItem next to the shell's
      // input-source badge; keep other apps' tray icons.
      function hidden(item) {
        var fields = [item.id, item.title, item.tooltipTitle, item.tooltipDescription, item.icon, item.iconName]
        for (var i = 0; i < fields.length; i++) {
          if (String(fields[i] === undefined || fields[i] === null ? "" : fields[i]).toLowerCase().indexOf("fcitx") >= 0) return true
        }
        return false
      }
      readonly property var entries: SystemTray.items.values.filter(function(item) { return !trayRow.hidden(item) })
      Repeater {
        model: trayRow.entries
        TrayItem {
          required property var modelData
          required property int index
          visible: trayRow.unfolded || index < trayRow.most
          objectName: "tray-" + modelData.id
          shell: root.shell
          window: root.window
          item: modelData
          height: root.height
          reach: root.inset
        }
      }
      BarButton {
        visible: trayRow.entries.length > trayRow.most
        glyph: trayRow.unfolded ? "forward" : "back"
        Accessible.name: trayRow.unfolded ? root.shell.i18n.t("shell.bar.tray_less", {}, "Show fewer apps") : root.shell.i18n.t("shell.bar.tray_more", {}, "Show more apps")
        onClicked: trayRow.unfolded = !trayRow.unfolded
      }
    }
  }
}
