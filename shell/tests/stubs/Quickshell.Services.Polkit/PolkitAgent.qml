import QtQuick

// Stands in for polkit in tests. The password is "catnap". Not in Quickshell:
// ask(), which begins a request as polkit would, and `outcome`.
QtObject {
  id: root
  property bool isRegistered: true
  readonly property bool isActive: flow !== null
  property var flow: null
  property string outcome
  property string answeredBy

  signal authenticationRequestStarted()

  function ask(message, names) {
    outcome = ""
    flow = request.createObject(root, { message: message, identities: names.map(function(name) {
      return { string: name, displayName: name.charAt(0).toUpperCase() + name.slice(1), isGroup: false } }) })
    flow.selectedIdentity = flow.identities[0]
    authenticationRequestStarted()
  }

  function end(result) {
    outcome = result
    answeredBy = flow.selectedIdentity.string
    var over = flow
    flow = null
    over.destroy()
  }

  readonly property Component request: Component {
    QtObject {
      id: flow
      property string message
      property var identities
      property var selectedIdentity
      property bool isResponseRequired: true
      property string inputPrompt: "Password: "
      property bool responseVisible: false
      property string supplementaryMessage
      property bool supplementaryIsError
      property bool failed: false

      function submit(text) {
        isResponseRequired = false
        inputPrompt = ""
        answer.text = text
        answer.restart()
      }
      function cancelAuthenticationRequest() { root.end("cancelled") }

      readonly property Timer answer: Timer {
        property string text
        interval: 60
        onTriggered: {
          if (text === "catnap") return root.end("allowed")
          flow.failed = true
          flow.inputPrompt = "Password: "
          flow.isResponseRequired = true
        }
      }
    }
  }
}
