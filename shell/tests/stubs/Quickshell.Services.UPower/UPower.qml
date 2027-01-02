pragma Singleton
import QtQuick
QtObject {
  property bool present: true
  property real percentage: 0.72
  property int state: 2
  property real timeToEmpty: 9000
  property real timeToFull: 0
  readonly property var displayDevice: ({ ready: true, isPresent: present, percentage: percentage, state: state, timeToEmpty: timeToEmpty, timeToFull: timeToFull })
}
