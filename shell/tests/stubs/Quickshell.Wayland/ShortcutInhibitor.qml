import QtQuick
QtObject { property bool enabled: false; property QtObject window; readonly property bool active: enabled && window !== null; signal cancelled() }
