pragma Singleton
import QtQuick

QtObject {
  component Player: QtObject {
    property string dbusName
    property string identity
    property string trackTitle
    property string trackArtist
    property bool isPlaying
    property bool canTogglePlaying: true
    property bool canGoNext: true
    property bool canGoPrevious
    // Not in Quickshell: lets the test see the request.
    property int skipped
    function togglePlaying() { isPlaying = !isPlaying }
    function next() { skipped += 1 }
    function previous() { skipped -= 1 }
  }
  readonly property Player idle: Player { dbusName: "browser"; identity: "Web Browser"; trackTitle: "A video" }
  readonly property Player music: Player { dbusName: "music"; identity: "Music"; trackTitle: "Nap Song"; trackArtist: "The Cats"; isPlaying: true }
  property var players: ({ values: [idle, music] })
}
