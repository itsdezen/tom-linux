import QtQuick
import Quickshell
import Quickshell.Services.Mpris
import "../models/ControlsModel.js" as Model

// What is playing, from any app that speaks MPRIS. Covers are left out: their
// addresses can point to the web, and the shell loads nothing from there.
Scope {
  id: root

  required property var i18n

  property var playerId: null
  readonly property var rows: Mpris.players.values.map(function(player) {
    return { id: player.dbusName, playing: player.isPlaying, title: player.trackTitle }
  })
  onRowsChanged: playerId = Model.player(rows, playerId)

  readonly property var player: Mpris.players.values.find(function(item) { return item.dbusName === root.playerId }) || null
  readonly property bool available: !!player
  readonly property bool playing: available && player.isPlaying
  readonly property string title: available ? player.trackTitle || i18n.t("shell.media.unknown_title", {}, "Unknown title") : ""
  readonly property string artist: available ? player.trackArtist || "" : ""
  readonly property string app: available ? player.identity || "" : ""
  readonly property bool canToggle: available && player.canTogglePlaying
  readonly property bool canNext: available && player.canGoNext
  readonly property bool canPrevious: available && player.canGoPrevious

  function toggle() { if (canToggle) player.togglePlaying() }
  function next() { if (canNext) player.next() }
  function previous() { if (canPrevious) player.previous() }

  // Whether there was something to do.
  function run(action) {
    switch (action) {
    case "play": if (!canToggle) return false; toggle(); return true
    case "next": if (!canNext) return false; next(); return true
    case "previous": if (!canPrevious) return false; previous(); return true
    }
    return false
  }
}
