import QtQuick
import "../ui"
import "../models/OptionModel.js" as Options
import "../models/SettingsModel.js" as Model

// One setting: its name, its control, and a note or problem only when it helps.
// Simple rows keep the label and control on one line like System Settings;
// colour swatches and long choices take the full width below the label.
Item {
  id: root

  required property var shell
  required property var item
  property bool divided: false
  readonly property var settings: shell.settings
  readonly property bool wanted: settings.key === item.key
  readonly property int pad: shell.skin.space.l
  // Buttons that fit beside the label on one line stay there; more of them use
  // the full width below it.
  readonly property real natural: control.item && control.item.natural || 0
  property bool wide: false
  function arrange() { wide = natural > width * 0.6 }
  // Once all buttons are there: they are made one by one.
  onNaturalChanged: Qt.callLater(arrange)
  onWidthChanged: arrange()
  readonly property string detail: item.error || item.pending || (root.wanted ? item.summary : "")
  // Replaced only when the choices differ, so a chosen button keeps the focus.
  property var options: []
  onItemChanged: if (JSON.stringify(item.options) !== JSON.stringify(options)) options = item.options

  // What a slider shows while it is dragged; it is saved when it is let go.
  property var draft: undefined
  readonly property var shown: draft !== undefined ? draft : item.value

  // The languages Tom itself has texts in.
  readonly property var own: item.key === "language.locale" ? shell.i18n.locales : []
  // Regions of the chosen language come first, and variants are those of the layout.
  readonly property string language: item.key === "language.format" ? valueOf("language.locale") || "" : ""
  readonly property var variants: item.key !== "keyboard.variant" ? []
    : [{ value: "", label: shell.i18n.t("shell.settings.variant.standard", {}, "Standard") }].concat(shell.region.variants[valueOf("keyboard.layout") || "us"] || [])

  signal revealed()

  function valueOf(key) {
    var found = Model.byKey(settings.data.settings, key)
    return found ? found.value : null
  }

  implicitHeight: root.wide
    ? words.implicitHeight + 10 + control.height + shell.skin.space.l * 2
    : Math.max(words.implicitHeight, shell.skin.space.control) + shell.skin.space.s * 2
  height: implicitHeight
  onWantedChanged: if (wanted) revealed()
  Component.onCompleted: if (wanted) revealed()

  function ask(value) { settings.set(item.key, value) }
  // A new choice takes along what follows from the old one.
  function choose(value) {
    if (item.key === "keyboard.layout" && valueOf("keyboard.variant")) settings.reset("keyboard.variant")
    var before = item.value
    ask(value)
    if (item.key !== "language.locale") return
    var usual = function(id) { return (options.filter(function(option) { return option.value === id })[0] || {}).locale }
    var region = Model.byKey(settings.data.settings, "language.format")
    if (region && usual(value) && (region.source !== "config" || region.value === usual(before))) settings.set(region.key, usual(value))
  }
  // A region with its language as the heading.
  function headed(option) {
    var language = Model.byKey(settings.data.settings, "language.locale").choices.filter(function(item) { return item.value === option.group })[0]
    return { value: option.value, label: option.label, detail: option.detail, group: option.group, heading: language ? language.label : "" }
  }
  function drop() {
    if (draft === undefined) return
    draft = undefined
    shell.skin.endPreview()
  }
  Component.onDestruction: drop()

  Rectangle {
    visible: root.divided
    width: parent.width
    height: 1
    color: root.shell.theme.colors.border
  }
  Rectangle {
    visible: root.wanted
    anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
    width: 3
    color: root.shell.theme.colors.accent
  }

  Column {
    id: words
    anchors {
      left: parent.left; leftMargin: root.pad; right: parent.right
      rightMargin: root.pad + resetSlot + (root.wide ? 0 : control.width + shell.skin.space.s)
    }
    y: root.wide ? root.pad : (root.height - implicitHeight) / 2
    spacing: 2
    Label { shell: root.shell; width: parent.width; text: root.item.title; wrapMode: Text.Wrap }
    Label {
      shell: root.shell
      width: parent.width
      visible: text !== ""
      text: root.detail
      color: root.item.error ? shell.theme.colors.red : shell.theme.colors.muted
      wrapMode: Text.Wrap
      scaleBy: 0.85
    }
  }

  // The way back stands before the control, so every control ends at the same edge.
  readonly property real resetSlot: root.item.resettable ? 24 + root.shell.skin.space.xs : 0
  StatusButton {
    id: reset
    shell: root.shell
    anchors {
      right: parent.right; rightMargin: root.pad + (root.wide ? 0 : control.width + root.shell.skin.space.xs)
      verticalCenter: root.wide ? undefined : parent.verticalCenter
      top: root.wide ? parent.top : undefined; topMargin: root.wide ? root.shell.skin.space.m : 0
    }
    width: 24
    height: 24
    visible: root.item.resettable
    activeFocusOnTab: true
    glyph: "reset"
    tint: shell.theme.colors.muted
    Accessible.name: shell.i18n.t("shell.settings.reset_accessibility", { title: root.item.title }, "Reset " + root.item.title)
    onClicked: root.settings.reset(root.item.key)
  }

  Loader {
    id: control
    x: root.wide ? root.pad : root.width - width - root.pad
    y: root.wide ? words.y + words.implicitHeight + 10 : (root.height - height) / 2
    width: root.wide ? root.width - root.pad * 2 : natural || Math.min(implicitWidth, root.width * 0.6)
    sourceComponent: ({ toggle: toggle, slider: slider, text: variants.length > 1 ? variant : entry, choice: choice, picker: picker, color: swatches, list: list })[root.item.control]
  }

  Component {
    id: toggle
    Toggle {
      shell: root.shell
      on: root.item.value === true
      Accessible.name: root.item.title
      onClicked: root.ask(!on)
    }
  }
  Component {
    id: slider
    Row {
      spacing: 10
      Slider {
        objectName: root.item.key
        shell: root.shell
        width: Math.min(200, Math.max(80, root.width * 0.6 - reading.width - parent.spacing))
        value: Model.fraction(root.shown, root.item.min, root.item.max)
        Accessible.name: root.item.title
        onRequested: function(value) {
          var next = Model.fromFraction(value, root.item.min, root.item.max, root.item.step)
          if (root.item.preview && next !== root.shown) root.shell.skin.preview(root.item.key, next)
          if (root.item.preview && dragging) {
            // For Escape.
            forceActiveFocus()
            root.draft = next
          } else if (next !== root.item.value) {
            root.ask(next)
          }
        }
        onReleased: {
          var next = root.draft
          if (next === undefined) return
          if (next === root.item.value) return root.drop()
          root.ask(next)
          root.draft = undefined
        }
        onCancelled: root.drop()
      }
      Label { id: reading; shell: root.shell; width: Math.round(104 * Math.max(1, root.shell.theme.typography.ui_size / 11)); height: 24; horizontalAlignment: Text.AlignRight; text: root.shown === root.item.value ? root.item.text : Model.display(root.item, root.shown, shell.i18n.t); color: shell.theme.colors.muted }
    }
  }
  Component {
    id: entry
    TextEntry {
      shell: root.shell
      value: root.item.value || ""
      placeholder: root.item.text
      name: root.item.key
      label: root.item.title
      // An emptied field means "no value of my own".
      onRequested: function(text) {
        if (text !== "") root.ask(text)
        else if (root.item.resettable) root.settings.reset(root.item.key)
        else value = Qt.binding(function() { return root.item.value || "" })
      }
    }
  }
  Component {
    id: choice
    Choices {
      shell: root.shell
      options: root.options
      value: root.item.value
      prefix: root.item.key + "="
      onChosen: function(value) { if (value === null) root.settings.reset(root.item.key); else root.ask(value) }
    }
  }
  Component {
    id: picker
    OptionPicker {
      shell: root.shell
      objectName: root.item.key
      title: root.item.title
      longest: 220
      none: root.item.text
      note: root.own.length > 0 ? shell.i18n.t("shell.settings.language.own", {}, "Tom\u2019s own menus are in English and Ti\u1ebfng Vi\u1ec7t. With another language they stay in English; apps and the system use the one you choose.") : ""
      options: root.language ? Options.lead(root.options, root.language).map(root.headed) : root.options
      value: root.item.value
      prefix: root.item.key + "="
      onChosen: function(value) { root.choose(value) }
    }
  }
  Component {
    id: variant
    OptionPicker {
      shell: root.shell
      objectName: root.item.key
      title: root.item.title
      longest: 220
      options: root.variants
      value: root.item.value || ""
      prefix: root.item.key + "="
      onChosen: function(value) { if (value) root.ask(value); else root.settings.reset(root.item.key) }
    }
  }
  Component {
    id: swatches
    FittingFlow {
      id: palette
      readonly property bool own: String(root.item.value).charAt(0) === "#"
      spacing: 10
      Repeater {
        model: root.options.filter(function(option) { return !option.colors })
        StatusButton {
          required property var modelData
          readonly property bool chosen: modelData.value === root.item.value
          shell: root.shell
          objectName: root.item.key + "=" + modelData.value
          height: 32
          padding: shell.skin.space.m
          idleColor: Qt.alpha(shell.theme.colors.foreground, 0.08)
          highlighted: chosen
          tint: chosen ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
          label: modelData.label
          activeFocusOnTab: true
          Accessible.role: Accessible.RadioButton
          Accessible.checked: chosen
          onClicked: if (!chosen) root.ask(modelData.value)
        }
      }
      Repeater {
        model: root.options.filter(function(option) { return !!option.colors })
        // The color with a ring around it when it is chosen.
        Pressable {
          id: swatch
          required property var modelData
          readonly property bool chosen: modelData.value === root.item.value
          shell: root.shell
          objectName: root.item.key + "=" + modelData.value
          width: 32
          height: 32
          radius: height / 2
          color: "transparent"
          border.width: activeFocus || chosen ? 2 : 0
          border.color: activeFocus ? shell.theme.colors.accent : disc.color
          activeFocusOnTab: true
          Accessible.role: Accessible.RadioButton
          Accessible.name: modelData.label
          Accessible.checked: chosen
          onClicked: if (!chosen) root.ask(modelData.value)
          Rectangle {
            id: disc
            anchors.centerIn: parent
            width: swatch.chosen || swatch.hovered ? 22 : 24
            height: width
            radius: width / 2
            color: swatch.modelData.colors[swatch.shell.theme.mode === "dark" ? 1 : 0]
          }
        }
      }
      TextEntry {
        shell: root.shell
        width: 120
        value: palette.own ? root.item.value : ""
        placeholder: "#4a7fc1"
        name: root.item.key
        label: root.item.title
        onRequested: function(text) { root.ask(text || "auto") }
      }
    }
  }
  Component {
    id: list
    Item {
      implicitWidth: names.width
      implicitHeight: names.implicitHeight
      Label {
        id: names
        shell: root.shell
        width: Math.min(implicitWidth, root.width * 0.6)
        text: root.item.text
        color: shell.theme.colors.muted
      }
    }
  }
}
