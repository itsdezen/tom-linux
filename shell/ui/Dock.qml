import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "../models/DockModel.js" as DockModel

// The floating dock: pinned apps then other running ones, with Downloads and
// Trash after one divider. A click starts an app or moves through its windows,
// including minimized ones; the wheel does the same, a middle click opens one
// more, a right click opens a menu and dragging changes the order.
Variants {
  id: root

  required property var shell
  readonly property var settings: DockModel.settings(shell.skin.layout.dock, shell.config.user)
  readonly property bool enabled: settings.enabled
  readonly property var pins: shell.apps.pins
  readonly property var items: DockModel.items(shell.apps.known, pins, shell.windows.list)
  readonly property var keys: DockModel.keys(items, settings.launcher)
  // Apps that were started here and have no window yet.
  property var starting: []

  // The keyboard was asked for; without a dock there is nothing to give it to.
  readonly property bool wanted: shell.surfaces.current === "dock"
  onWantedChanged: if (wanted && !enabled) Qt.callLater(shell.surfaces.close)

  model: enabled ? Quickshell.screens : []
  onItemsChanged: starting = starting.filter(function(id) { return !items.some(function(item) { return item.id === id && item.running }) })

  function launch(id, action) {
    if (!shell.apps.launch(id, action)) return
    starting = starting.concat([id])
    patience.restart()
  }

  function click(id) {
    var windows = shell.windows.forApp(id)
    var target = DockModel.clickTarget(windows)
    if (target < 0) launch(id)
    else shell.windows.act("focus", windows[target].handle)
  }

  function set(key, value) {
    Quickshell.execDetached([shell.config.tomPath + "/bin/tom", "settings", "set", key, String(value)])
  }

  function openPath(path) {
    if (path) Quickshell.execDetached(["xdg-open", path])
  }

  function openPlace(kind) {
    if (kind === "trash") shell.dockPlaces.openTrash()
    else if (kind === "downloads") root.openPath(shell.dockPlaces.downloadsPath)
  }

  // Some never open a window.
  property Timer patience: Timer { interval: 10000; onTriggered: root.starting = [] }

  PanelWindow {
    id: window
    required property var modelData
    readonly property var theme: root.shell.theme
    readonly property bool vertical: root.settings.position !== "bottom"
    readonly property bool autohide: root.settings.autohide
    // Auto-hide state: the input mask and the shelf follow `shown`, never
    // hover directly, so a hover event cannot flip the mask under the pointer.
    property bool shown: false
    // An open menu, a drag, keyboard focus and a tooltip keep the dock up.
    readonly property bool keep: keyed || appMenu.visible || dragged !== "" || held || tip.visible
    readonly property bool revealed: !autohide || shown || keep
    // Whether the keyboard is here: arrow keys move, Enter chooses, the arrow away
    // from the edge opens the menu, Escape leaves.
    readonly property bool keyed: root.wanted && (modelData.name === root.shell.windowActions.display || Quickshell.screens.length < 2)
    onKeyedChanged: if (keyed) { reveal(); reach(0, 1) } else { tip.hide(); if (window.activeFocusItem) window.activeFocusItem.focus = false }
    onKeepChanged: {
      if (keep) {
        hideTimer.stop()
        if (autohide) shown = true
      } else if (autohide) updatePointer()
    }
    onAutohideChanged: {
      hideTimer.stop()
      shown = autohide && pointerActive() && inReveal(hover.point.position)
      updatePointer()
    }
    // The next place from `at` on that is not a line.
    function reach(at, step) {
      for (; at >= 0 && at < row.count; at += step) {
        var place = row.itemAt(at)
        if (place && !place.line) return place.button.forceActiveFocus()
      }
    }
    // The app or place whose menu is open, "" for the dock's own.
    property var asked: ({ id: "", name: "", pinned: false, kind: "" })
    readonly property var askedWindows: root.shell.windows.forApp(asked.id)
    readonly property int outward: root.settings.position === "left" ? Qt.RightEdge : root.settings.position === "right" ? Qt.LeftEdge : Qt.TopEdge
    readonly property int gap: root.shell.skin.window.gaps_out / 2
    readonly property int pad: theme.geometry.spacing
    // Beside the shelf, so that nothing of its corners and shadow is cut off.
    readonly property int air: root.shell.skin.space.xl
    // Easy to hit along the screen edge, still small enough to pass clicks by.
    readonly property int trigger: root.shell.skin.space.s
    // Short grace after the pointer leaves, before hiding again.
    readonly property int grace: Math.max(350, root.shell.skin.motion.slow + root.shell.skin.motion.fast)
    // Smaller than chosen where the screen is too short for all of them.
    readonly property int iconSize: DockModel.fit(root.keys, root.settings.icon_size, pad,
      ((vertical ? modelData.height : modelData.width) || 100000) - (pad + air) * 2, root.settings.magnification)
    readonly property int thickness: window.iconSize + pad * 2

    // --- places along the dock ---
    readonly property var places: DockModel.places(root.keys, window.iconSize, pad)
    readonly property int length: vertical ? height : width
    readonly property bool grows: root.settings.magnification > 100 && root.shell.skin.motion.move
    // Room for enlarged icons, which stand over the shelf.
    readonly property int extra: grows ? window.iconSize * (root.settings.magnification / 100 - 1) : 0
    // Empty room beside the shelf for an app that is dragged away: the
    // compositor reports the pointer only over the window.
    readonly property int room: Math.max(extra, thickness * 2)
    // The old dock window's length, and the screen edge it spans when hidden.
    readonly property int contentLength: Math.ceil(places.length) + (pad + air) * 2 + extra * 4
    readonly property real screenLength: vertical ? ((modelData && modelData.height) || 0) : ((modelData && modelData.width) || 0)
    // Whether an app is held with the button down.
    property bool held: false
    // Sugar over the pointer: only the dock on the screen it last entered wins.
    readonly property bool hoverHere: hover.hovered
    readonly property point hoverPosition: hover.point.position
    onHoverHereChanged: pointerUpdate.restart()
    onHoverPositionChanged: if (shown || hoverHere) pointerUpdate.restart()
    function pointerActive() { return hover.hovered }
    // The pointer, measured from the start of the places; far away without one.
    readonly property real pointer: !grows || !hoverHere || !revealed || dragged !== "" ? -100000
      : (vertical ? hover.point.position.y : hover.point.position.x) - (length - places.length) / 2

    // --- dragging: the app, how far, and the pin it would become ---
    property string dragged: ""
    property real offset: 0
    // Far enough off the dock to leave it.
    property bool leaving: false
    readonly property int slot: window.iconSize + pad
    readonly property var pinnedIds: root.items.filter(function(item) { return item.pinned }).map(function(item) { return item.id })
    readonly property int fromKey: root.keys.indexOf("app:" + dragged)
    readonly property int fromPin: pinnedIds.indexOf(dragged)
    // The dragged app's middle along the dock, including the launcher slot when
    // it sits between pins.
    readonly property real draggedCenter: fromKey >= 0 ? (places.centers[fromKey] || 0) + offset : 0
    // Insertion index among the other pins: how many pin centers lie before
    // the dragged icon. The divider, places and a launcher between pins take
    // their own room and never skew the count.
    readonly property int drop: {
      if (!dragged) return 0
      var count = 0
      for (var i = 0; i < root.items.length; i++) {
        var item = root.items[i]
        if (!item.pinned || item.id === dragged) continue
        var at = root.keys.indexOf("app:" + item.id)
        if (at >= 0 && (places.centers[at] || 0) < draggedCenter) count++
      }
      return count
    }
    function dropped(kept) {
      var id = dragged, next = root.items.filter(function(item) { return item.pinned && item.id !== id })[drop]
      var others = root.pins.filter(function(pin) { return pin !== id })
      var at = next ? others.indexOf(next.id) : others.length
      var leaves = leaving
      dragged = ""
      offset = 0
      leaving = false
      // Past the window the drag ends by itself.
      if (leaves) root.shell.config.savePins(others)
      else if (kept) root.shell.config.savePins(DockModel.reorder(root.pins, id, at))
    }

    screen: modelData
    color: "transparent"
    WlrLayershell.namespace: "tom-dock"
    WlrLayershell.keyboardFocus: keyed ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    implicitWidth: vertical ? thickness + gap + room
      : (autohide && screenLength > 0 ? Math.max(screenLength, contentLength) : contentLength)
    implicitHeight: vertical
      ? (autohide && screenLength > 0 ? Math.max(screenLength, contentLength) : contentLength)
      : thickness + gap + room
    exclusiveZone: autohide ? 0 : thickness + gap
    anchors {
      bottom: root.settings.position === "bottom"
      left: root.settings.position === "left"
      right: root.settings.position === "right"
    }
    // The input region is stable while the dock is shown and never changes
    // under a pressed button: the edge strip plus the corridor from the edge
    // across the shelf and its magnification room. Hidden, only the edge
    // strip accepts the pointer.
    mask: Region {
      item: !window.autohide
        ? (window.held ? whole : shelf)
        : (window.revealed ? corridor : edge)
      Region {
        item: window.autohide && window.revealed ? edge : nothing
      }
    }

    Timer {
      id: hideTimer
      interval: window.grace
      repeat: false
      onTriggered: window.maybeHide()
    }
    Timer {
      id: pointerUpdate
      interval: 0
      repeat: false
      onTriggered: window.updatePointer()
    }
    Timer {
      interval: 50
      repeat: true
      running: window.autohide && hover.hovered && !window.shown && window.inEdge(hover.point.position)
      onTriggered: window.updatePointer()
    }
    function reveal() {
      if (!autohide) return
      hideTimer.stop()
      shown = true
    }
    function maybeHide() {
      if (!autohide || keep) return
      if (pointerActive() && inReveal(hover.point.position)) return
      shown = false
    }
    function scheduleHide() {
      if (!autohide || keep || !shown) return
      if (!hideTimer.running) hideTimer.start()
    }
    function inEdge(p) {
      if (vertical) {
        if (root.settings.position === "right") return p.x >= width - trigger && p.x <= width
        return p.x >= 0 && p.x <= trigger
      }
      return p.y >= height - trigger && p.y <= height
    }
    function inRect(p, item) {
      return p.x >= item.x && p.x <= item.x + item.width && p.y >= item.y && p.y <= item.y + item.height
    }
    function inReveal(p) {
      return inEdge(p) || inRect(p, corridor)
    }
    function updatePointer() {
      if (!autohide) return
      var p = hover.point.position
      var active = pointerActive()
      if (!shown && !keep) {
        if (active && inEdge(p)) reveal()
        return
      }
      if (keep) { hideTimer.stop(); return }
      if (active && inReveal(p)) hideTimer.stop()
      else if (shown) scheduleHide()
    }

    HoverHandler {
      id: hover
      onHoveredChanged: pointerUpdate.restart()
      onPointChanged: pointerUpdate.restart()
    }
    KeyedModel { id: order; keys: root.keys }

    Tooltip { id: tip; shell: root.shell; host: window; side: window.outward }
    PopupMenu {
      id: appMenu
      shell: root.shell
      host: window
      target: shelf
      side: window.outward
      entries: window.asked.kind === "trash" ? DockModel.trashMenu(root.shell.dockPlaces.trashFull, root.shell.i18n.t)
        : window.asked.kind === "downloads" ? DockModel.downloadsMenu(root.shell.dockPlaces.recent, root.shell.i18n.t)
        : window.asked.id ? DockModel.menu(window.asked, window.askedWindows, root.shell.apps.actions(window.asked.id), root.shell.i18n.t)
        : DockModel.ownMenu(root.settings, root.shell.i18n.t)
      onChosen: function(entry) {
        var id = window.asked.id
        if (window.keyed) root.shell.surfaces.close()
        switch (entry.id) {
        case "window": root.shell.windows.act("focus", window.askedWindows[entry.index].handle); break
        case "new": root.launch(id); break
        case "action": root.launch(id, entry.action); break
        case "pin": root.shell.config.savePins(DockModel.togglePin(root.pins, id)); break
        case "hide": root.shell.windows.hideApp(id); break
        case "quit": window.askedWindows.forEach(function(item) { item.handle.close() }); break
        case "settings": root.shell.settings.open("dock.enabled"); break
        case "trash-open": root.openPlace("trash"); break
        case "trash-empty": root.shell.actions.run("trash.empty"); break
        case "download-open": root.openPath(entry.path); break
        case "downloads-open": root.openPath(root.shell.dockPlaces.downloadsPath); break
        default: root.set("dock." + entry.id, entry.value)
        }
      }
    }
    function ask(item, about) {
      tip.hide()
      asked = about
      appMenu.target = item
      appMenu.toggle()
    }

    Item { id: nothing; visible: false; width: 0; height: 0 }
    Item { id: whole; anchors.fill: parent }
    // The screen edge that reveals the dock, on every position.
    Item {
      id: edge
      objectName: "dock-edge"
      width: window.vertical ? window.trigger : window.width
      height: window.vertical ? window.height : window.trigger
      x: root.settings.position === "right" ? window.width - width : 0
      y: root.settings.position === "bottom" ? window.height - height : 0
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        // A click on the hidden edge only brings the dock out; it never
        // activates an item underneath.
        onClicked: if (window.autohide && !window.revealed) {
          window.reveal()
          if (!window.pointerActive()) window.scheduleHide()
        }
      }
    }
    // Between the shelf and its screen edge, including enlarged icons' room.
    Item {
      id: corridor
      objectName: "dock-corridor"
      readonly property real overflow: window.grows ? window.extra : 0
      x: !window.vertical ? shelf.restX : root.settings.position === "right" ? Math.max(0, shelf.restX - overflow) : 0
      y: !window.vertical ? Math.max(0, shelf.restY - overflow) : shelf.restY
      width: !window.vertical ? shelf.width
        : root.settings.position === "right" ? window.width - x : Math.min(window.width, shelf.restX + shelf.width + overflow)
      height: !window.vertical ? Math.max(0, window.height - y) : shelf.height
    }
    RectangularShadow {
      anchors.fill: shelf
      visible: root.shell.skin.window.shadow
      opacity: shelf.opacity
      radius: shelf.radius
      blur: Math.max(8, Math.round(window.theme.effects.shadow.range * 2 / 3))
      offset.y: Math.max(2, Math.round(window.theme.effects.shadow.offset_y * 0.4))
      color: Qt.alpha(window.theme.effects.shadow.color, window.theme.effects.shadow.opacity * 0.85)
    }
    Rectangle {
      id: shelf
      objectName: "dock-shelf"
      readonly property real restX: root.settings.position === "left" ? window.gap
        : root.settings.position === "right" ? window.room : (parent.width - width) / 2
      readonly property real restY: window.vertical ? (parent.height - height) / 2 : window.room
      readonly property real awayX: root.settings.position === "left" ? -width
        : root.settings.position === "right" ? parent.width : restX
      readonly property real awayY: root.settings.position === "bottom" ? parent.height : restY
      readonly property bool sliding: root.shell.skin.motion.move
      width: window.vertical ? window.thickness : grid.width + window.pad * 2
      height: window.vertical ? grid.height + window.pad * 2 : window.thickness
      x: window.revealed ? restX : awayX
      y: window.revealed ? restY : awayY
      radius: Math.min(root.shell.skin.radius.dock, window.thickness / 2)
      color: Qt.alpha(window.theme.colors.surface, root.shell.skin.material.dock.opacity)
      border.width: 0
      enabled: window.revealed
      opacity: window.revealed ? 1 : 0
      Behavior on x {
        enabled: shelf.sliding && window.autohide
        NumberAnimation { duration: root.shell.skin.motion.normal; easing.type: window.revealed ? Easing.OutCubic : Easing.InCubic }
      }
      Behavior on y {
        enabled: shelf.sliding && window.autohide
        NumberAnimation { duration: root.shell.skin.motion.normal; easing.type: window.revealed ? Easing.OutCubic : Easing.InCubic }
      }
      Behavior on opacity { NumberAnimation { duration: root.shell.skin.motion.normal; easing.type: Easing.OutQuad } }

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.RightButton
        onClicked: window.ask(shelf, { id: "", name: "", pinned: false, kind: "" })
      }

      Grid {
        id: grid
        // On the side of the edge, so that enlarged icons grow away from it.
        x: root.settings.position === "right" ? parent.width - width - window.pad : window.pad
        y: window.vertical ? window.pad : parent.height - height - window.pad
        // One more than there are would count as another gap.
        columns: window.vertical ? 1 : Math.max(order.rows.count, 1)
        spacing: window.pad
        verticalItemAlignment: Grid.AlignBottom
        horizontalItemAlignment: root.settings.position === "right" ? Grid.AlignRight : Grid.AlignLeft

        Repeater {
          id: row
          model: order.rows
          Place {}
        }
      }
    }

    component Place: Item {
      id: place
      required property string key
      required property int index
      readonly property string app: key.indexOf("app:") === 0 ? key.slice(4) : ""
      readonly property string kind: key === "trash" || key === "downloads" ? key : ""
      readonly property var item: root.items.find(function(item) { return item.id === place.app }) || null
      property alias button: button
      readonly property int waiting: root.shell.notifications.waiting[app] || 0
      readonly property bool line: key === "line"
      readonly property real tileSize: window.iconSize - 8
      readonly property string label: kind === "trash"
        ? (root.shell.dockPlaces.trashFull ? root.shell.i18n.t("shell.dock.trash_full", {}, "Trash, not empty") : root.shell.i18n.t("shell.dock.trash", {}, "Trash"))
        : kind === "downloads" ? root.shell.i18n.t("shell.dock.downloads", {}, "Downloads")
        : root.shell.i18n.t("shell.dock.applications", {}, "Applications")
      readonly property bool dragging: app !== "" && window.dragged === app
      readonly property real zoom: DockModel.zoom(window.pointer - (window.places.centers[index] || 0), window.iconSize, root.settings.magnification)
      readonly property real across: line ? window.iconSize : window.iconSize * zoom
      readonly property real along: line ? window.iconSize * DockModel.LINE : window.iconSize * zoom
      readonly property int pinIndex: item && item.pinned ? window.pinnedIds.indexOf(place.app) : -1
      // Makes room for the app that is dragged.
      readonly property real shift: {
        if (!window.dragged || dragging || !item || !item.pinned) return 0
        var at = pinIndex, from = window.fromPin
        if (from < 0) return at >= window.drop ? window.slot : 0
        if (from < window.drop) return at > from && at <= window.drop ? -window.slot : 0
        if (from > window.drop) return at < from && at >= window.drop ? window.slot : 0
        return 0
      }

      width: window.vertical ? across : along
      height: window.vertical ? along : across
      z: dragging ? 1 : 0

      Rectangle {
        objectName: "dock-line"
        visible: place.line
        anchors.centerIn: parent
        width: window.vertical ? window.iconSize * 0.5 : 1
        height: window.vertical ? 1 : window.iconSize * 0.5
        radius: width / 2
        color: Qt.alpha(window.theme.colors.foreground, 0.16)
      }

      Pressable {
        id: button
        visible: !place.line
        objectName: place.app ? "dock-" + place.app : place.kind ? "dock-" + place.kind : "dock-launcher"
        shell: root.shell
        width: window.iconSize
        height: window.iconSize
        anchors.centerIn: parent
        radius: root.shell.skin.inner(root.shell.skin.radius.dock, window.pad)
        // Only the icon tile has a background: no outer hover, press or focus fill.
        showBackground: false
        scale: place.zoom * (hovered && !window.grows && root.shell.skin.motion.move ? 1.05 : 1)
        Behavior on scale { enabled: !window.grows; NumberAnimation { duration: root.shell.skin.motion.fast } }
        opacity: !place.dragging ? 1 : window.leaving ? 0.25 : 0.8
        Accessible.name: place.item ? place.item.name + (place.waiting > 0 ? ", " + (place.waiting === 1 ? root.shell.i18n.t("shell.dock.waiting_one", {}, "1 notification") : root.shell.i18n.t("shell.dock.waiting_many", { count: place.waiting }, place.waiting + " notifications")) : "") : place.app ? "" : place.label
        onHoveredChanged: tip.point(this, hovered && !appMenu.visible && !window.dragged, Accessible.name)
        activeFocusOnTab: false
        onActiveFocusChanged: tip.point(this, activeFocus && window.keyed && !appMenu.visible, Accessible.name)
        Keys.onPressed: function(event) {
          var next = window.vertical ? Qt.Key_Down : Qt.Key_Right, back = window.vertical ? Qt.Key_Up : Qt.Key_Left
          var away = root.settings.position === "left" ? Qt.Key_Right : root.settings.position === "right" ? Qt.Key_Left : Qt.Key_Up
          event.accepted = true
          if (event.key === next || event.key === Qt.Key_Tab) window.reach(place.index + 1, 1)
          else if (event.key === back || event.key === Qt.Key_Backtab) window.reach(place.index - 1, -1)
          else if (event.key === Qt.Key_Home) window.reach(0, 1)
          else if (event.key === Qt.Key_End) window.reach(row.count - 1, -1)
          else if (event.key === away || event.key === Qt.Key_Menu) rightClicked()
          else if (event.key === Qt.Key_Escape) root.shell.surfaces.close()
          else event.accepted = false
        }
        onClicked: if (place.app && window.keyed) {
          // The window gets the keyboard only once the dock has let go of it.
          root.shell.surfaces.close()
          Qt.callLater(root.click, place.app)
        } else if (place.app) root.click(place.app)
        else if (place.kind) {
          if (window.keyed) root.shell.surfaces.close()
          root.openPlace(place.kind)
        } else root.shell.surfaces.toggle("launcher", window.modelData)
        onMiddleClicked: if (place.app) root.launch(place.app)
        onRightClicked: window.ask(button, place.item || { id: "", name: "", pinned: false, kind: place.kind })
        wheel: true
        onScrolled: function(steps) { if (place.item && place.item.running) root.click(place.app) }

        transform: Translate {
          readonly property real moved: place.dragging ? window.offset : place.shift
          x: window.vertical ? 0 : moved
          y: (window.vertical ? moved : 0) - hop.height
          Behavior on x { enabled: !place.dragging && window.dragged !== ""; NumberAnimation { duration: root.shell.skin.motion.fast } }
        }

        draggable: place.app !== "" && !(place.item && place.item.own)
        onDragged: function(x, y) {
          window.dragged = place.app
          window.offset = window.vertical ? y : x
          var away = root.settings.position === "left" ? x : root.settings.position === "right" ? -x : -y
          window.leaving = place.item !== null && place.item.pinned && away > window.thickness * 1.5
          tip.hide()
        }
        onDropped: function(kept) { window.dropped(kept) }
        onHeldChanged: window.held = held

        // Hops until the first window is there.
        QtObject {
          id: hop
          property real height: 0
          readonly property bool waiting: root.starting.indexOf(place.app) >= 0
          onWaitingChanged: if (!waiting) height = 0
        }
        SequentialAnimation {
          running: hop.waiting && root.shell.skin.motion.move
          loops: Animation.Infinite
          onStopped: hop.height = 0
          NumberAnimation { target: hop; property: "height"; to: window.iconSize * 0.2; duration: root.shell.skin.motion.slow; easing.type: Easing.OutQuad }
          NumberAnimation { target: hop; property: "height"; to: 0; duration: root.shell.skin.motion.slow; easing.type: Easing.InQuad }
          PauseAnimation { duration: root.shell.skin.motion.slow }
        }

        AppIcon {
          visible: place.item !== null
          shell: root.shell
          anchors.centerIn: parent
          size: place.tileSize
          icon: place.item ? place.item.icon : ""
          name: place.item ? place.item.name : ""
        }
        Rectangle {
          objectName: "dock-badge"
          visible: place.waiting > 0
          anchors { right: parent.right; top: parent.top; margins: -1 }
          height: Math.max(14, Math.round(window.iconSize * 0.36))
          width: Math.max(height, badge.implicitWidth + 6)
          radius: root.shell.skin.pill(height)
          color: window.theme.colors.red
          Label {
            id: badge
            anchors.centerIn: parent
            shell: root.shell
            text: place.waiting > 99 ? "99+" : String(place.waiting)
            color: window.theme.colors.background
            font.bold: true
            font.pointSize: -1
            font.pixelSize: parent.height * 0.7
          }
        }
        Rectangle {
          objectName: "place-tile-" + (place.kind || "launcher")
          visible: place.app === ""
          anchors.centerIn: parent
          width: place.tileSize
          height: place.tileSize
          radius: root.shell.skin.icon(place.tileSize)
          color: window.theme.colors.surface_raised
          border.width: 0
          Glyph {
            objectName: "place-glyph-" + (place.kind || "launcher")
            anchors.centerIn: parent
            name: DockModel.placeGlyph(place.kind, root.shell.dockPlaces.trashFull)
            size: place.tileSize * 0.58
            color: window.theme.colors.foreground
          }
        }
      }
      Rectangle {
        id: mark
        objectName: "dock-mark"
        readonly property bool active: place.item !== null && place.item.active
        readonly property bool wide: root.settings.indicator === "line"
        readonly property real length: wide ? window.iconSize / (active ? 2 : 4) : 4
        readonly property real thick: wide ? 2 : 4
        visible: place.item !== null && place.item.running
        width: window.vertical ? thick : length
        height: window.vertical ? length : thick
        x: root.settings.position === "left" ? -width - 1 : root.settings.position === "right" ? parent.width + 1 : (parent.width - width) / 2
        y: window.vertical ? (parent.height - height) / 2 : parent.height + 1
        radius: thick / 2
        color: active ? window.theme.colors.foreground : window.theme.colors.muted
      }
    }
  }
}
