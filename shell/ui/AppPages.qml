import QtQuick
import "../models/AppModel.js" as AppModel
import "../models/DockModel.js" as DockModel
import "../models/GridModel.js" as GridModel
import "../models/SearchModel.js" as SearchModel

// Installed apps as pages of icons below a search field. Typing filters; the
// arrow keys, Page Up and Page Down and Enter work from the field; the wheel, a
// swipe and the dots turn pages; a right click opens a menu.
Item {
  id: root

  required property var shell
  // The window it is in, for menus.
  required property var host
  property real fieldWidth: 560
  property int maximumColumns: 7

  readonly property var apps: SearchModel.rank(shell.apps.launcherApps, field.text, AppModel.fold)
  readonly property int cellWidth: 124
  readonly property int cellHeight: 136
  readonly property int columns: Math.max(Math.min(Math.floor(width / cellWidth), maximumColumns), 1)
  readonly property int rows: Math.max(Math.floor(pages.height / cellHeight), 1)
  readonly property int pageCount: GridModel.pages(apps.length, columns * rows)
  property int selected: 0
  // The highlight appears only after a key or the context menu chooses a cell.
  property bool navigating: false
  readonly property int page: Math.floor(selected / (columns * rows))
  property string query: field.text
  Component.onCompleted: { selected = 0; navigating = false }
  onQueryChanged: {
    selected = 0
    navigating = false
    if (host && host.query !== undefined) host.query = query
  }
  onAppsChanged: {
    selected = Math.min(selected, Math.max(apps.length - 1, 0))
    navigating = false
  }
  onPageChanged: pages.currentIndex = page

  // --- dragging an app to the dock, which lies behind this window ---
  readonly property var dock: DockModel.settings(shell.skin.layout.dock, shell.config.user)
  property var carried: null
  property point pointer: Qt.point(0, 0)
  readonly property int shelf: dock.icon_size + shell.theme.geometry.spacing * 2 + shell.skin.window.gaps_out
  readonly property bool above: carried !== null && dock.enabled && (dock.position === "bottom" ? pointer.y > host.height - shelf
    : dock.position === "left" ? pointer.x < shelf : pointer.x > host.width - shelf)
  function carry(app, x, y) {
    carried = app
    pointer = Qt.point(x, y)
  }
  function release(kept) {
    var app = carried, keeps = kept && above
    carried = null
    if (!keeps) return
    var pins = shell.apps.pins.filter(function(pin) { return pin !== app.id })
    var shown = DockModel.items(shell.apps.list, pins, []), all = DockModel.items(shell.apps.known, pins, shell.windows.list)
    var at = dock.position === "bottom" ? pointer.x - host.width / 2 : pointer.y - host.height / 2
    var keys = DockModel.keys(all, dock.launcher), gap = shell.theme.geometry.spacing
    var size = DockModel.fit(keys, dock.icon_size, gap, (dock.position === "bottom" ? host.width : host.height) - 2 * gap - 48, dock.magnification)
    var next = shown[DockModel.pinAt(keys, size, gap, at)]
    shell.config.savePins(DockModel.reorder(pins, app.id, next ? pins.indexOf(next.id) : pins.length))
  }

  function start(app) {
    if (app && shell.apps.launch(app.id)) shell.surfaces.close()
  }
  function move(key) {
    selected = GridModel.move(selected, apps.length, columns, rows, key)
    navigating = apps.length > 0
  }
  function turn(to) {
    selected = Math.min(Math.max(to, 0) * columns * rows, Math.max(apps.length - 1, 0))
    navigating = false
  }

  SearchField {
    id: field
    objectName: "app-search"
    shell: root.shell
    width: Math.min(root.fieldWidth, parent.width)
    anchors { top: parent.top; horizontalCenter: parent.horizontalCenter }
    large: true
    focusRing: false
    placeholder: root.shell.i18n.t("shell.styles.search_apps", {}, "Search apps")
    sideways: true
    onMovedSideways: function(step) { root.move(step < 0 ? "left" : "right") }
    onMoved: function(step) { root.move(step < 0 ? "up" : "down") }
    onAccepted: root.start(root.apps[root.selected])
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_PageDown) root.move("next-page")
      else if (event.key === Qt.Key_PageUp) root.move("previous-page")
      else return
      event.accepted = true
    }
  }

  Label {
    shell: root.shell
    anchors.centerIn: pages
    visible: root.apps.length === 0
    text: field.text === "" ? root.shell.i18n.t("shell.styles.no_apps", {}, "No apps are installed") : root.shell.i18n.t("shell.ui.no_results", {}, "No results")
    color: root.shell.theme.colors.muted
  }

  ListView {
    id: pages
    objectName: "app-pages"
    anchors { top: field.bottom; topMargin: 18; bottom: dots.top; bottomMargin: 8; horizontalCenter: parent.horizontalCenter }
    width: root.columns * root.cellWidth
    orientation: ListView.Horizontal
    snapMode: ListView.SnapOneItem
    highlightRangeMode: ListView.StrictlyEnforceRange
    highlightMoveDuration: root.shell.skin.motion.move ? root.shell.skin.motion.slow : 0
    boundsBehavior: Flickable.StopAtBounds
    clip: true
    cacheBuffer: width
    model: root.pageCount
    onCurrentIndexChanged: if (moving && currentIndex >= 0 && currentIndex !== root.page) root.turn(currentIndex)

    delegate: Item {
      id: sheet
      required property int index
      width: pages.width
      height: pages.height

      MouseArea {
        property real turned: 0
        anchors.fill: parent
        onClicked: root.shell.surfaces.close()
        // One page for each notch, also from a touchpad's many small steps.
        onWheel: function(event) {
          turned += event.angleDelta.y || event.angleDelta.x
          if (Math.abs(turned) < 120) return
          root.turn(root.page + (turned < 0 ? 1 : -1))
          turned = 0
        }
      }
      readonly property var pack: root.apps.slice(sheet.index * root.columns * root.rows, (sheet.index + 1) * root.columns * root.rows)
      Grid {
        columns: root.columns
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(root.columns, Math.max(sheet.pack.length, 1)) * root.cellWidth
        Repeater {
          model: sheet.pack
          Item {
            required property var modelData
            required property int index
            width: root.cellWidth
            height: root.cellHeight
            Cell { app: parent.modelData; position: sheet.index * root.columns * root.rows + parent.index }
          }
        }
      }
    }
  }

  Row {
    id: dots
    anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
    height: 20
    opacity: root.pageCount > 1 ? 1 : 0
    Repeater {
      model: root.pageCount
      Item {
        required property int index
        objectName: "app-page-" + index
        width: 20
        height: 20
        Accessible.role: Accessible.PageTab
        Accessible.name: root.shell.i18n.t("shell.launcher.page", { page: index + 1, count: root.pageCount }, "Page " + (index + 1) + " of " + root.pageCount)
        Accessible.selected: index === root.page
        Accessible.onPressAction: root.turn(index)
        Rectangle {
          anchors.centerIn: parent
          width: 8
          height: 8
          radius: root.shell.skin.pill(height)
          color: parent.index === root.page ? root.shell.theme.colors.foreground : Qt.alpha(root.shell.theme.colors.foreground, 0.3)
        }
        MouseArea { anchors.fill: parent; onClicked: root.turn(parent.index) }
      }
    }
  }

  Rectangle {
    objectName: "app-dock-target"
    parent: root.host.contentItem
    visible: root.carried !== null && root.dock.enabled
    readonly property bool flat: root.dock.position === "bottom"
    x: root.dock.position === "right" ? parent.width - width : 0
    y: flat ? parent.height - height : 0
    width: flat ? parent.width : root.shelf
    height: flat ? root.shelf : parent.height
    color: Qt.alpha(root.shell.theme.colors.accent, root.above ? 0.35 : 0.12)
    Label {
      visible: parent.flat
      anchors.centerIn: parent
      shell: root.shell
      text: root.shell.i18n.t("shell.dock.pin", {}, "Keep in Dock")
      font.bold: true
    }
  }
  AppIcon {
    objectName: "app-carried"
    parent: root.host.contentItem
    visible: root.carried !== null
    shell: root.shell
    x: root.pointer.x - width / 2
    y: root.pointer.y - height / 2
    size: 64
    icon: root.carried ? root.carried.icon : ""
    name: root.carried ? root.carried.name : ""
  }

  property var asked: ({ id: "", name: "", pinned: false })
  PopupMenu {
    id: menu
    shell: root.shell
    host: root.host
    target: field
    returnTo: field
    side: Qt.BottomEdge
    entries: DockModel.menu(root.asked, [], root.shell.apps.actions(root.asked.id), root.shell.i18n.t)
    onChosen: function(entry) {
      if (entry.id === "pin") root.shell.config.savePins(DockModel.togglePin(root.shell.apps.pins, root.asked.id))
      else if (root.shell.apps.launch(root.asked.id, entry.action)) root.shell.surfaces.close()
    }
  }

  component Cell: Pressable {
    id: cell
    required property var app
    required property int position
    shell: root.shell
    objectName: "app-" + app.id
    width: root.cellWidth - 8
    height: root.cellHeight - 8
    radius: shell.skin.radius.card
    highlighted: root.navigating && position === root.selected
    Accessible.name: app.name
    onClicked: root.start(app)
    draggable: root.dock.enabled
    opacity: root.carried === app ? 0.4 : 1
    onDragged: function(x, y) { root.carry(app, taken.x + x, taken.y + y) }
    onDropped: function(kept) { root.release(kept) }
    wheel: true
    onScrolled: function(steps) { if (Math.abs(steps) >= 1) root.turn(root.page + (steps < 0 ? 1 : -1)) }
    onRightClicked: {
      root.selected = position
      root.navigating = true
      root.asked = { id: app.id, name: app.name, pinned: root.shell.apps.pins.indexOf(app.id) >= 0 }
      menu.target = cell
      menu.toggle()
    }

    AppIcon {
      id: icon
      shell: root.shell
      anchors { top: parent.top; topMargin: 12; horizontalCenter: parent.horizontalCenter }
      size: 60
      icon: cell.app.icon
      name: cell.app.name
    }
    Label {
      shell: root.shell
      anchors { top: icon.bottom; topMargin: 8; left: parent.left; right: parent.right; margins: 6 }
      horizontalAlignment: Text.AlignHCenter
      text: cell.app.name
      scaleBy: 0.9
      wrapMode: Text.Wrap
      maximumLineCount: 2
      elide: Text.ElideRight
      color: cell.highlighted ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
    }
  }
}
