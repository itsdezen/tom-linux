import QtQuick
import Quickshell
import Quickshell.Services.Polkit
import "../models/PermissionModel.js" as Model

// Answers programs that need an administrator, as polkit's agent of this
// session. If another agent is already there, that one goes on answering.
Scope {
  id: root

  required property var surfaces
  required property var i18n

  readonly property var flow: agent.flow
  readonly property bool active: agent.isActive && !!flow
  readonly property bool registered: agent.isRegistered
  readonly property bool checking: active && answered && !flow.isResponseRequired
  property bool answered: false
  readonly property var hint: active ? Model.hint(flow, checking, i18n.t) : ({ text: "", problem: false })
  readonly property string placeholder: active
    ? Model.placeholder(flow.inputPrompt, flow.selectedIdentity ? flow.selectedIdentity.displayName : "", i18n.t) : ""

  function submit(text) {
    if (!active || !flow.isResponseRequired) return
    answered = true
    flow.submit(text)
  }

  function cancel() { if (active) flow.cancelAuthenticationRequest() }

  readonly property PolkitAgent agent: PolkitAgent {
    onAuthenticationRequestStarted: {
      root.answered = false
      // An open menu would keep the keyboard.
      root.surfaces.close()
      var person = Model.person(root.flow.identities, Quickshell.env("USER") || "")
      if (person && person !== root.flow.selectedIdentity) root.flow.selectedIdentity = person
    }
  }
}
