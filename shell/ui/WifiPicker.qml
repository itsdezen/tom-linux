import QtQuick
import "../models/NetworkModel.js" as Model
import "../models/StatusModel.js" as Status
import "../models/UiStateModel.js" as State

// Wi-Fi networks: join, leave, forget. Also used on the Network page of
// Settings.
Column {
  id: root

  required property var shell
  readonly property var network: shell.network
  readonly property int gap: shell.theme.geometry.spacing
  // The form for a network that hides its name.
  property bool hidden: false
  readonly property bool form: hidden || network.asking !== ""
  // Rows look their network up by name, so a new signal strength does not
  // rebuild the row that has the focus.
  property var names: []
  readonly property var state: State.wifi(root.network, root.names.length, root.shell.i18n.t)
  function rename() {
    var next = network.networks.map(function(item) { return item.name })
    if (JSON.stringify(next) !== JSON.stringify(names)) names = next
  }

  spacing: gap

  Connections { target: root.network; function onNetworksChanged() { root.rename() } }
  Component.onCompleted: { rename(); network.watch(true) }
  Component.onDestruction: { network.watch(false); network.reset() }

  StateNotice {
    objectName: "wifi-state"
    shell: root.shell
    width: parent.width
    state: root.state.kind === "unavailable" ? root.state : State.ready()
  }
  PickerRow {
    shell: root.shell
    width: parent.width
    visible: root.network.kind === "wired"
    activeFocusOnTab: false
    glyph: "wired"
    title: root.shell.i18n.t("shell.status.wired", {}, "Wired")
    detail: root.shell.i18n.t("shell.network.connected", {}, "Connected")
    on: true
  }
  Notice { objectName: "wifi-problem"; shell: root.shell; width: parent.width; problem: true; text: root.network.problem }

  Loader {
    width: parent.width
    active: root.form
    visible: active
    sourceComponent: Column {
      id: form

      property string wrong: ""
      function submit() {
        var name = root.hidden ? hiddenName.text : root.network.asking
        form.wrong = name === "" ? root.shell.i18n.t("shell.network.enter_name", {}, "Enter the name of the network.")
          : root.network.join(name, password.text, root.hidden, remember.on)
      }
      spacing: root.shell.skin.space.m

      Label {
        shell: root.shell
        width: parent.width
        text: root.hidden ? root.shell.i18n.t("shell.network.join_hidden", {}, "Join a hidden network")
          : root.shell.i18n.t("shell.network.password_for", { name: root.network.asking }, "Password for \u201c" + root.network.asking + "\u201d")
        font.bold: true
      }
      SecretField { id: hiddenName; shell: root.shell; width: parent.width; visible: root.hidden; secret: false; placeholder: root.shell.i18n.t("shell.network.network_name", {}, "Network name"); name: "wifi-name"; onAccepted: password.take() }
      SecretField {
        id: password
        shell: root.shell
        width: parent.width
        placeholder: root.hidden ? root.shell.i18n.t("shell.network.password_optional", {}, "Password, if it has one")
          : root.shell.i18n.t("shell.network.password", {}, "Password")
        name: "wifi-password"
        onAccepted: form.submit()
      }
      Notice { shell: root.shell; width: parent.width; problem: true; text: form.wrong }
      Item {
        width: parent.width
        height: 28
        Label { shell: root.shell; anchors.verticalCenter: parent.verticalCenter; text: root.shell.i18n.t("shell.network.remember", {}, "Remember this network") }
        Toggle { id: remember; shell: root.shell; anchors { right: parent.right; verticalCenter: parent.verticalCenter } on: true; Accessible.name: root.shell.i18n.t("shell.network.remember", {}, "Remember this network"); onClicked: on = !on }
      }
      Row {
        anchors.right: parent.right
        spacing: root.gap
        PanelButton { shell: root.shell; label: root.shell.i18n.t("shell.common.cancel", {}, "Cancel"); enabled: root.network.joining === ""; onClicked: { root.hidden = false; root.network.reset() } }
        PanelButton { shell: root.shell; primary: true; enabled: root.network.joining === ""; label: root.network.joining !== "" ? root.shell.i18n.t("shell.network.connecting", {}, "Connecting\u2026") : root.shell.i18n.t("shell.network.connect", {}, "Connect"); onClicked: form.submit() }
      }
      Component.onCompleted: if (root.hidden) hiddenName.take(); else password.take()
    }
  }
  // Joining a hidden network ends its form.
  Connections {
    target: root.network
    function onJoiningChanged() { if (root.network.joining === "" && root.network.problem === "") root.hidden = false }
  }

  Column {
    width: parent.width
    visible: !root.form && !!root.network.wifi && root.network.wifiEnabled

    StateNotice {
      objectName: "wifi-list-state"
      shell: root.shell
      width: parent.width
      state: root.state.kind === "loading" || root.state.kind === "empty" ? root.state : State.ready()
    }
    Repeater {
      model: root.names
      PickerRow {
        id: row
        required property string modelData
        readonly property var item: Model.find(root.network.networks, modelData) || ({ name: modelData, strength: 0, security: "", known: false, connected: false, changing: false })
        shell: root.shell
        width: root.width
        glyph: Status.networkGlyph("wifi", item.strength)
        title: item.name
        detail: root.network.joining === item.name ? root.shell.i18n.t("shell.network.connecting", {}, "Connecting\u2026") : Model.detail(item, root.shell.i18n.t)
        on: item.connected
        Accessible.description: Model.strengthLabel(item.strength, root.shell.i18n.t)
        onClicked: root.network.choose(item.name)

        Glyph { visible: row.item.security !== "open" && row.item.security !== ""; anchors.verticalCenter: parent.verticalCenter; name: "lock"; color: row.shell.theme.colors.muted; size: 12 }
        PanelButton { shell: root.shell; visible: row.item.connected; label: root.shell.i18n.t("shell.network.disconnect", {}, "Disconnect"); onClicked: root.network.disconnect(row.item.name) }
        RemoveButton { shell: root.shell; visible: row.item.known; what: row.item.name; onConfirmed: root.network.forget(row.item.name) }
      }
    }
    PickerRow { shell: root.shell; width: parent.width; glyph: "plus"; title: root.shell.i18n.t("shell.network.join_hidden_ellipsis", {}, "Join a hidden network\u2026"); onClicked: { root.network.reset(); root.hidden = true } }
  }
}
