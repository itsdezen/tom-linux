import QtQuick
import "../ui"
import "../settings"
import "../models/CatalogModel.js" as Model

// One app or module: what it is, what installing or removing it changes, and the
// button that asks.
FocusScope {
  id: root

  required property var shell
  readonly property var catalog: shell.catalog
  // Kept while the page goes away.
  property var app: null
  readonly property bool set: Model.isModule(app)
  readonly property string verb: app ? Model.verb(app) : ""
  readonly property var listing: set ? catalog.moduleData : catalog.data
  readonly property var plan: catalog.plan
  readonly property bool here: !!app && Model.here(app)
  readonly property bool blocked: !!plan && !!plan.blocked
  readonly property string obstacle: catalog.say(listing && listing.obstacle || "")
  readonly property int gap: shell.theme.geometry.spacing
  property bool all: false

  function follow() { if (catalog.item) app = catalog.item }
  Connections { target: root.catalog; function onItemChanged() { root.follow() } }
  Component.onCompleted: { follow(); take() }

  function take() { (open.visible ? open : change.enabled ? change : back).forceActiveFocus() }
  Keys.onEscapePressed: catalog.show("")

  PanelButton {
    id: back
    objectName: "catalog-back"
    shell: root.shell
    glyph: "back"
    label: root.catalog.query.trim() ? root.shell.i18n.t("shell.catalog.results", {}, "Results") : Model.placeTitle(root.catalog.place, root.shell.i18n.t)
    Accessible.name: root.shell.i18n.t("shell.catalog.back_to", { label: label }, "Back to " + label)
    onClicked: root.catalog.show("")
  }

  PageScroller {
    anchors { top: back.bottom; topMargin: root.gap * 2; left: parent.left; right: parent.right; bottom: parent.bottom }
    contentHeight: body.implicitHeight + root.shell.skin.space.xl

    Column {
      id: body
      width: parent.width
      spacing: root.gap * 2

      Item {
        width: parent.width
        height: Math.max(icon.height, words.implicitHeight)
        CatalogIcon { id: icon; shell: root.shell; app: root.app; size: 72 }
        Column {
          id: words
          anchors { left: icon.right; leftMargin: 18; right: parent.right }
          spacing: 6
          Label {
            objectName: "app-name"
            shell: root.shell
            width: parent.width
            text: root.app ? root.app.name : ""
            font.bold: true
            scaleBy: 1.6
            Accessible.role: Accessible.Heading
          }
          Label {
            shell: root.shell
            width: parent.width
            text: root.app ? root.app.description : ""
            color: shell.theme.colors.muted
            wrapMode: Text.Wrap
          }
          Flow {
            width: parent.width
            topPadding: 6
            spacing: root.gap
            PanelButton {
              id: open
              objectName: "app-open"
              shell: root.shell
              height: 32
              primary: true
              visible: root.catalog.launchable
              label: root.shell.i18n.t("shell.common.open", {}, "Open")
              Accessible.name: root.shell.i18n.t("shell.catalog.open_named", { name: root.app ? root.app.name : "" }, "Open " + (root.app ? root.app.name : ""))
              onClicked: root.catalog.launch()
            }
            PanelButton {
              id: change
              objectName: "app-change"
              shell: root.shell
              height: 32
              primary: !root.here
              visible: root.verb !== ""
              enabled: !root.catalog.busy && !root.blocked && root.obstacle === ""
              label: Model.verbTitle(root.verb, root.shell.i18n.t) + "\u2026"
              Accessible.name: label + " " + (root.app ? root.app.name : "")
              onClicked: root.catalog.ask()
            }
            PanelButton {
              objectName: "module-repair"
              shell: root.shell
              height: 32
              primary: true
              visible: root.set && root.app.state === "incomplete"
              enabled: !root.catalog.busy && root.obstacle === ""
              label: root.shell.i18n.t("shell.common.repair", {}, "Repair\u2026")
              Accessible.name: root.shell.i18n.t("shell.common.repair_modules", {}, "Repair modules")
              onClicked: root.catalog.repair()
            }
          }
        }
      }

      Notice {
        shell: root.shell
        width: parent.width
        problem: true
        text: !root.set && root.app && root.app.state === "incomplete" ? root.shell.i18n.t("shell.catalog.incomplete_app", {}, "Its package is installed, but the app itself is missing. Remove it, then install it again.") : ""
      }
      Notice {
        id: note
        objectName: "module-note"
        shell: root.shell
        width: parent.width
        problem: root.set && !!root.app && root.app.compatible === false
        text: root.set ? Model.moduleNote(root.app, root.catalog.modules, root.shell.i18n.t) : ""
      }
      Notice {
        objectName: "app-problem"
        shell: root.shell
        width: parent.width
        problem: true
        text: root.obstacle || (root.blocked && !(note.visible && root.plan.blocked.kind === "needed") ? root.plan.blocked.message : root.catalog.planError)
      }
      PanelButton {
        shell: root.shell
        height: 32
        visible: root.obstacle === "" && (root.blocked || root.catalog.planError !== "")
        label: root.shell.i18n.t("shell.catalog.look_again", {}, "Look again")
        onClicked: root.set ? root.catalog.showModule(root.app.id) : root.catalog.show(root.app.id)
      }

      Group {
        shell: root.shell
        width: parent.width
        Repeater {
          model: !root.app ? [] : root.set ? Model.moduleFacts(root.app, root.catalog.modules, root.plan, root.catalog.size, root.shell.i18n.t)
            : Model.facts(root.app, root.plan, root.catalog.size, root.shell.i18n.t)
          Fact {
            required property var modelData
            required property int index
            shell: root.shell
            width: body.width
            divided: index > 0
            title: modelData.title
            value: modelData.link ? "" : modelData.value
            detail: modelData.link ? modelData.value : ""
            action: modelData.link ? root.shell.i18n.t("shell.common.show", {}, "Show") : ""
            onActed: root.catalog.showModule(modelData.link)
          }
        }
        Fact {
          shell: root.shell
          width: parent.width
          divided: true
          title: root.shell.i18n.t("shell.catalog.for_power_users", {}, "For power users")
          detail: !root.app ? "" : root.set ? "tom modules plan " + (root.verb || "remove") + " " + root.app.id
            : root.shell.i18n.t("shell.catalog.power_user_app", {
              package: root.app.package, action: root.here ? "remove" : "install", id: root.app.id
            }, "Package " + root.app.package + ", or tom catalog " + (root.here ? "remove " : "install ") + root.app.id)
            + (!root.set && root.all && root.plan ? "\n" + root.plan.packages.map(function(item) { return Model.packageLine(item, shell.i18n.t) }).join("\n") : "")
            + (!root.set && !root.all && root.plan && Model.alongside(root.plan, shell.i18n.t) ? "\n" + Model.alongside(root.plan, shell.i18n.t) : "")
          action: !root.set && root.plan && root.plan.packages.length > 1 ? (root.all ? shell.i18n.t("shell.catalog.show_less", {}, "Show less") : shell.i18n.t("shell.catalog.show_packages", {}, "Show packages")) : ""
          onActed: root.all = !root.all
        }
      }
    }
  }
}
