//@ pragma UseQApplication
//@ pragma AppId tom-settings
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "catalog"
import "services"
import "settings"
import "help"
import "ui"
import "welcome"

// Tom's desktop shell: one instance that owns every service. Components receive
// this object as `shell` and draw it, shaped by `shell.skin`; styles are data
// only. See docs/architecture.md.
ShellRoot {
  id: root

  readonly property alias config: config
  readonly property alias skin: skin
  readonly property alias i18n: i18n
  readonly property alias apps: apps
  readonly property alias icons: icons
  readonly property alias dockPlaces: dockPlaces
  readonly property alias windows: windows
  readonly property alias windowActions: windowActions
  readonly property alias workspaces: workspaces
  readonly property alias switcher: switcher
  readonly property alias audio: audio
  readonly property alias network: network
  readonly property alias bluetooth: bluetooth
  readonly property alias battery: battery
  readonly property alias media: media
  readonly property alias layouts: layouts
  readonly property alias inputSources: inputSources
  readonly property alias osd: osd
  readonly property alias controls: controls
  readonly property alias notifications: notifications
  readonly property alias surfaces: surfaces
  readonly property alias actions: actions
  readonly property alias settings: settings
  readonly property alias shortcuts: shortcuts
  readonly property alias shortcutEditor: shortcutEditor
  readonly property alias updates: updates
  readonly property alias system: system
  readonly property alias region: region
  readonly property alias displays: displays
  readonly property alias help: help
  readonly property alias welcome: welcome
  readonly property alias catalog: catalog
  readonly property alias permission: permission
  readonly property alias lock: lock
  readonly property alias capture: capture
  readonly property alias clipboard: clipboard
  readonly property alias clock: clock
  readonly property var theme: config.theme
  readonly property var style: config.style

  Config { id: config }
  Skin { id: skin; config: config }
  I18n { id: i18n; config: config }
  Apps { id: apps; config: config; i18n: i18n }
  Icons { id: icons }
  DockPlaces { id: dockPlaces }
  WindowActions { id: windowActions; skin: skin }
  Windows { id: windows; apps: apps; actions: windowActions }
  Workspaces { id: workspaces; config: config; skin: skin }
  Switcher { id: switcher; windows: windows; skin: skin; surfaces: surfaces }
  Audio { id: audio }
  Network { id: network; i18n: i18n }
  Bluetooth { id: bluetooth; i18n: i18n }
  Battery { id: battery }
  Media { id: media; i18n: i18n }
  Controls { id: controls; config: config; surfaces: surfaces; i18n: i18n }
  Layouts { id: layouts; config: config }
  InputSources { id: inputSources; config: config }
  Osd { id: osd; audio: audio; controls: controls; media: media; layouts: layouts; surfaces: surfaces; i18n: i18n }
  Notifications { id: notifications; i18n: i18n; apps: apps; windows: windows }
  Surfaces { id: surfaces; skin: skin }
  Actions { id: actions; config: config; i18n: i18n; surfaces: surfaces; settings: settings; help: help; welcome: welcome; catalog: catalog; lock: lock; capture: capture }
  Settings { id: settings; config: config; i18n: i18n; actions: actions; apps: apps; hold: shortcutEditor.changing || displays.busy; extraRows: shortcutEditor.resetRows; shared: welcome.active; onFailed: skin.endPreview() }
  ShortcutEditor { id: shortcutEditor; config: config; i18n: i18n; settings: settings }
  Updates { id: updates; config: config; i18n: i18n; settings: settings; shared: welcome.active && welcome.step === "updates" }
  Displays { id: displays; config: config; i18n: i18n; settings: settings }
  Region { id: region; config: config; i18n: i18n; settings: settings }
  SystemInfo { id: system; config: config; i18n: i18n; settings: settings }
  Shortcuts {
    id: shortcuts
    config: config
    i18n: i18n
    shownBy: surfaces.current === "shortcuts" ? "sheet" : surfaces.current === "search" || surfaces.current === "launcher" ? "search" : help.active ? "help " + help.topic : welcome.active ? "welcome " + welcome.step : ""
  }
  Help { id: help; config: config; i18n: i18n; surfaces: surfaces }
  Welcome { id: welcome; config: config; i18n: i18n; surfaces: surfaces; network: network }
  Catalog { id: catalog; config: config; i18n: i18n; surfaces: surfaces; apps: apps; notifications: notifications }
  Permission { id: permission; surfaces: surfaces; i18n: i18n }
  Lock { id: lock; config: config; i18n: i18n; surfaces: surfaces; onFailed: notifications.warn(i18n.t("shell.lock.failed_title", {}, "The screen is NOT locked"), i18n.t("shell.lock.failed_body", {}, "The desktop refused to lock.")) }
  LoginEvents { lock: lock }
  Capture { id: capture; config: config; i18n: i18n; notifications: notifications }
  Clipboard { id: clipboard; config: config; surfaces: surfaces }
  SystemClock { id: clock; precision: SystemClock.Minutes }

  // The desktop background, behind windows and the shell's own parts, on every
  // screen. It never changes with the style or theme.
  Wallpaper { shell: root }

  // Everything on the desktop except windows, the same in every style.
  Skeleton { shell: root }

  // Ordinary windows.
  LazyLoader {
    active: settings.active
    SettingsWindow { shell: root }
  }

  LazyLoader {
    active: help.active
    HelpWindow { shell: root }
  }
  LazyLoader {
    active: welcome.active
    WelcomeWindow { shell: root }
  }
  LazyLoader {
    active: catalog.active
    CatalogWindow { shell: root }
  }

  LazyLoader {
    active: surfaces.current === "shortcuts"
    ShortcutSheet { shell: root }
  }

  LazyLoader {
    active: surfaces.current === "emoji"
    EmojiPicker { shell: root }
  }
  LazyLoader {
    active: surfaces.current === "clipboard"
    ClipboardPanel { shell: root }
  }
  LazyLoader {
    active: surfaces.current === "capture"
    CapturePanel { shell: root }
  }

  // Always the same, so that a false one is noticed.
  LazyLoader {
    active: permission.active
    PermissionDialog { shell: root }
  }

  // Covers every screen while locked. The compositor shows nothing else then,
  // and keeps the screens covered even if the shell stops.
  WlSessionLock {
    id: sessionLock
    locked: lock.locked
    onLockedChanged: if (!locked && lock.locked) lock.refused()

    WlSessionLockSurface {
      color: root.theme.colors.background
      LockScreen { anchors.fill: parent; shell: root }
    }
  }

  // Asked, not bound: after a reload the lock is taken over already covered, and
  // no change is reported.
  Timer {
    running: lock.state.phase === "locking"
    interval: 30
    repeat: true
    onTriggered: if (sessionLock.secure) lock.secured()
  }

  // quickshell ipc -p <shell dir> call shell toggle search
  IpcHandler {
    target: "shell"

    function open(surface: string): string { return surfaces.open(surface, null) }
    function toggle(surface: string): string { return surfaces.toggle(surface, null) }
    function close(): void { surfaces.close() }
    function settings(target: string): string { return root.settings.open(target) }
    function help(target: string): string { return root.help.open(target) }
    function welcome(): string { return root.welcome.open() }
    function catalog(target: string): string { return root.catalog.open(target) }
    function modules(target: string): string { return root.catalog.openModules(target) }
    function run(action: string): bool { return actions.run(action) }
    // For the media keys: play, next or previous.
    function media(action: string): bool { var done = root.media.run(action); if (done) root.osd.show("media"); return done }
    // For keys that change something the shell cannot watch: brightness,
    // keyboard-light, touchpad-on and the like.
    function osd(kind: string): bool { return root.osd.ask(kind) }
    // For the sound key with Shift: next-output.
    function sound(action: string): bool {
      if (action !== "next-output") return false
      var name = audio.nextOutput()
      notifications.tell(i18n.t("shell.audio.output", {}, "Sound output"), name || i18n.t("shell.audio.only_output", {}, "There is no other output."))
      return name !== ""
    }
    // There is deliberately no way to unlock from here.
    function lock(): void { root.lock.lock() }
    function doNotDisturb(enabled: bool): void { notifications.setDoNotDisturb(enabled) }
    function status(): string {
      return JSON.stringify({
        style: root.style.id,
        theme: root.theme.id,
        surface: surfaces.current,
        page: surfaces.page,
        lock: root.lock.state.phase,
        apps: apps.list.length,
        notifications: notifications.count,
        doNotDisturb: notifications.doNotDisturb
      })
    }
  }
}
