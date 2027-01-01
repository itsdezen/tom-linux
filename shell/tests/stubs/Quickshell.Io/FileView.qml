import QtQuick
import Quickshell.Io

// text() reads a property, which is also how Quickshell makes it reactive.
FileViewBase {
  function text(): string { return loaded }
}
