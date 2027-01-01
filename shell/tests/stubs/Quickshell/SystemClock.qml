import QtQuick
QtObject {
  enum Precision { Hours = 1, Minutes = 2, Seconds = 3 }
  property int precision
  property date date: new Date(2026, 0, 5, 9, 41)
}
