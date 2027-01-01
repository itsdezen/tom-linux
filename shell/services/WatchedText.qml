// Copyright (c) David Heinemeier Hansson, MIT License; see THIRD-PARTY-NOTICES.md.
import QtQuick
import Quickshell.Io

// The text of a small local file, kept current as the file changes or is
// replaced. Empty while the file does not exist.
//
// Two views, because FileView's reload() joins a background read already
// running, which can keep a replaced file's old contents. The reader is always
// synchronous, so the first frame is already themed; the other only watches.
QtObject {
  id: root

  property string path
  readonly property string content: reader.text()

  // Watch first, then read: reload() reads before it replaces its watcher, so
  // a change landing between the two would be lost.
  function reread() {
    watcher.reload()
    reader.reload()
  }

  function write(text) {
    reader.setText(text)
  }

  // Both views follow `path` in no set order; read again once both have.
  onPathChanged: Qt.callLater(root.reread)

  readonly property FileView reader: FileView {
    path: root.path
    printErrors: false
    preload: false
    blockAllReads: true
    atomicWrites: true
  }

  readonly property FileView watcher: FileView {
    path: root.path
    watchChanges: true
    printErrors: false
    preload: false
    onFileChanged: root.reread()
  }
}
