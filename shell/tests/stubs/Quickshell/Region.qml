import QtQuick

// The parts of a window that take the pointer, or are blurred.
QtObject {
  property Item item
  property real x
  property real y
  property real width
  property real height
  property int intersection
  default property list<QtObject> regions
}
