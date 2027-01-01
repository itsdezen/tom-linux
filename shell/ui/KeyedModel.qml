import QtQuick

// Rows for a Repeater, one for each key. A changed list moves, adds and removes
// only the rows that differ, so the others keep their state.
QtObject {
  property var keys: []
  // One role: `key`.
  readonly property ListModel rows: ListModel {}

  onKeysChanged: sync()
  Component.onCompleted: sync()

  function sync() {
    for (var i = rows.count - 1; i >= 0; i--) if (keys.indexOf(rows.get(i).key) < 0) rows.remove(i)
    for (var at = 0; at < keys.length; at++) {
      var from = at
      while (from < rows.count && rows.get(from).key !== keys[at]) from++
      if (from === rows.count) rows.insert(at, { key: keys[at] })
      else if (from !== at) rows.move(from, at, 1)
    }
  }
}
