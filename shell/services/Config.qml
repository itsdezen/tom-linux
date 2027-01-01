import QtQuick
import Quickshell
import Quickshell.Io
import "../models/StateModel.js" as StateModel

// Files the shell follows. `tom theme set` and `tom style set` rewrite the two
// manifests; the shell never writes them.
Scope {
  id: root

  readonly property string home: Quickshell.env("HOME")
  readonly property string tomPath: Quickshell.env("TOM_PATH") || Quickshell.shellDir + "/.."
  readonly property string configHome: absolute(Quickshell.env("XDG_CONFIG_HOME"), home + "/.config")
  readonly property string stateHome: absolute(Quickshell.env("XDG_STATE_HOME"), home + "/.local/state")

  readonly property var theme: StateModel.firstManifest([currentTheme.content, shippedTheme.content])
  readonly property var style: StateModel.firstManifest([currentStyle.content, shippedStyle.content])
  readonly property var user: StateModel.shellConfig(userConfig.content)
  // "letters" is the three workspaces work/entertain/random shown as W/E/R;
  // "numbers" is workspaces 1-9. The installer or Settings chooses it.
  readonly property string workspaceMode: workspaceModeOf(keyboardConfig.content)
  // The directories of the generated files exist.
  signal ready()

  onUserChanged: if (!user.valid) console.warn("tom: shell.json is not valid JSON, using defaults")

  function absolute(path, fallback) {
    return String(path || "").charAt(0) === "/" ? path : fallback
  }

  function workspaceModeOf(text) {
    var value = "letters"
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].replace(/#.*$/, "")
      var match = line.match(/^\s*workspace-mode\s*=\s*(\S+)\s*$/)
      if (match) value = match[1]
    }
    return value === "numbers" ? "numbers" : "letters"
  }

  function savePins(pins) {
    var text = StateModel.withPins(userConfig.content, pins)
    if (text === null) console.warn("tom: not saving dock pins: fix the JSON in", userConfig.path)
    else userConfig.write(text)
  }

  // A file can only be watched if its directory exists, which on a first start
  // it may not.
  Process {
    running: true
    command: ["mkdir", "-p", root.stateHome + "/tom/current/theme", root.stateHome + "/tom/current/style", root.configHome + "/tom"]
    onExited: {
      [currentTheme, currentStyle, userConfig, keyboardConfig].forEach(function(file) { file.reread() })
      root.ready()
    }
  }

  WatchedText { id: currentTheme; path: root.stateHome + "/tom/current/theme/theme.json" }
  WatchedText { id: currentStyle; path: root.stateHome + "/tom/current/style/style.json" }
  WatchedText { id: shippedTheme; path: root.tomPath + "/themes/tom-dark/theme.json" }
  WatchedText { id: shippedStyle; path: root.tomPath + "/styles/classic/style.json" }
  WatchedText { id: userConfig; path: root.configHome + "/tom/shell.json" }
  WatchedText { id: keyboardConfig; path: root.configHome + "/tom/keyboard.conf" }
}
