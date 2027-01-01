import QtQuick
import Quickshell
import Quickshell.Io
import "../models/SystemModel.js" as Model

// Facts about this computer for the About page, from `tom system info`. They
// are read each time the page opens.
Scope {
  id: root

  required property var config
  required property var i18n
  required property var settings

  readonly property bool active: settings.active && settings.page === "about"
  property var data: null
  property string error: ""

  onActiveChanged: if (active) reader.running = true

  // The same facts as text, to paste into a request for help.
  function copyReport() { reporter.running = true }

  Process {
    id: reader
    environment: ({ TOM_LANG: root.i18n.locale })
    command: [root.config.tomPath + "/bin/tom", "system", "info", "--json"]
    stdout: StdioCollector { id: found }
    stderr: StdioCollector { id: problem }
    onExited: function(code) {
      var next = code === 0 ? Model.parse(found.text, "hardware") : null
      if (next) root.data = next
      root.error = next ? "" : Model.errorText(problem.text, root.i18n.t("shell.state.system_read_failed", {}, "This system could not be described."))
    }
  }

  Process {
    id: reporter
    environment: ({ TOM_LANG: root.i18n.locale })
    command: [root.config.tomPath + "/bin/tom", "system", "info"]
    stdout: StdioCollector { id: report }
    onExited: function(code) {
      if (code === 0) root.settings.copy(report.text)
      root.settings.notice = code === 0
        ? root.i18n.t("shell.settings.about_copied", {}, "Copied") + ". " + root.i18n.t("shell.settings.about_copied_detail", {}, "It names no person, serial number or address.")
        : root.i18n.t("shell.settings.about_copy_failed", {}, "The report could not be made.")
    }
  }
}
