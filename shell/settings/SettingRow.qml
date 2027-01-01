import QtQuick
import "../ui"
import "../models/OptionModel.js" as Options
import "../models/SettingsModel.js" as Model

// One setting row: name on the left, control at the right edge, and a note or
// problem only when it helps. Wide controls (swatches, long pickers) move
// beneath the label.
Item {
  id: root

  required property var shell
  required property var item
  property bool divided: false
  readonly property var settings: shell.settings
  readonly property bool wanted: settings.key === item.key
  readonly property int pad: shell.skin.space.l
  readonly property real natural: control.item && control.item.natural || 0
  property bool wide: false
  function arrange() { wide = natural > width * 0.6 }
  onNaturalChanged: Qt.callLater(arrange)
  onWidthChanged: arrange()
  readonly property string detail: item.error || item.pending || (root.wanted ? item.summary : "")
  property var options: []
  onItemChanged: if (JSON.stringify(item.options) !== JSON.stringify(options)) options = item.options

  property var draft: undefined
  readonly property var shown: draft !== undefined ? draft : item.value

  // The engines list for the language choice is generic; no special language.
  readonly property var variants: item.key !== "keyboard.variant" ? []
    : [{ value: "", label: shell.i18n.t("shell.settings.variant.standard", {}, "Standard") }].concat(shell.region.variants[valueOf("keyboard.layout") || "us"] || [])
  readonly property string language: item.key === "language.format" ? valueOf("language.locale") || "" : ""

  // Regions of the chosen language come first, under that language's name.
  function headed(option) {
    var setting = Model.byKey(settings.data.settings, "language.locale")
    var language = setting && setting.choices ? setting.choices.filter(function(choice) { return choice.value === option.group })[0] : null
    var copy = { value: option.value, label: option.label, detail: option.detail, group: option.group }
    if (option.group) copy.heading = language ? language.label : option.group
    return copy
  }
  function pickerOptions() {
    return root.language ? Options.lead(root.options, root.language).map(root.headed) : root.options
  }

  signal revealed()

  function valueOf(key) {
    var found = Model.byKey(settings.data.settings, key)
    return found ? found.value : null
  }

  implicitHeight: root.wide
    ? words.implicitHeight + 10 + control.height + shell.skin.space.m * 2
    : Math.max(words.implicitHeight, 28) + shell.skin.space.s * 2 + 6
  height: implicitHeight
  onWantedChanged: if (wanted) revealed()
  Component.onCompleted: if (wanted) revealed()

  function ask(value) { settings.set(item.key, value) }
  function choose(value) {
    if (item.key === "keyboard.layout" && valueOf("keyboard.variant")) settings.reset("keyboard.variant")
    ask(value)
  }
  function drop() {
    if (draft === undefined) return
    draft = undefined
    shell.skin.endPreview()
  }
  Component.onDestruction: drop()

  Rectangle {
    visible: root.divided
    anchors { left: parent.left; right: parent.right; leftMargin: root.pad; rightMargin: root.pad }
    height: 1
    color: root.shell.theme.colors.border
  }
  Rectangle {
    visible: root.wanted
    anchors.fill: parent
    color: Qt.alpha(root.shell.theme.colors.foreground, 0.04)
  }

  Column {
    id: words
    anchors {
      left: parent.left; leftMargin: root.pad; right: parent.right
      rightMargin: root.pad + resetSlot + (root.wide ? 0 : control.width + shell.skin.space.m)
    }
    y: root.wide ? root.shell.skin.space.m : (root.height - implicitHeight) / 2
    spacing: 1
    Label { shell: root.shell; width: parent.width; text: root.item.title; wrapMode: Text.Wrap }
    Label {
      shell: root.shell
      width: parent.width
      visible: text !== ""
      text: root.detail
      color: root.item.error ? shell.theme.colors.red : shell.theme.colors.muted
      wrapMode: Text.Wrap
      scaleBy: 0.82
    }
  }

  readonly property real resetSlot: root.item.resettable ? 22 + root.shell.skin.space.xs : 0
  StatusButton {
    id: reset
    shell: root.shell
    anchors {
      right: parent.right; rightMargin: root.pad + (root.wide ? 0 : control.width + root.shell.skin.space.xs)
      verticalCenter: root.wide ? undefined : parent.verticalCenter
      top: root.wide ? parent.top : undefined; topMargin: root.wide ? root.shell.skin.space.m : 0
    }
    width: 22
    height: 22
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
    sourceComponent: ({ toggle: toggle, slider: slider, text: variants.length > 1 ? variant : entry, choice: picker, picker: picker, color: swatches, list: list })[root.item.control]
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
      Label {
        id: reading
        shell: root.shell
        width: Math.round(74 * Math.max(1, root.shell.theme.typography.ui_size / 11))
        height: 24
        horizontalAlignment: Text.AlignRight
        text: root.shown === root.item.value ? root.item.text : Model.display(root.item, root.shown, shell.i18n.t)
        color: shell.theme.colors.muted
      }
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
      onRequested: function(text) {
        if (text !== "") root.ask(text)
        else if (root.item.resettable) root.settings.reset(root.item.key)
        else value = Qt.binding(function() { return root.item.value || "" })
      }
    }
  }
  Component {
    id: picker
    OptionPicker {
      shell: root.shell
      objectName: root.item.key
      title: root.item.title
      longest: 340
      none: root.item.text
      note: ""
      options: root.pickerOptions()
      value: root.item.value
      prefix: root.item.key + "="
      onChosen: function(value) { if (value === null) root.settings.reset(root.item.key); else root.ask(value) }
    }
  }
  Component {
    id: variant
    OptionPicker {
      shell: root.shell
      objectName: root.item.key
      title: root.item.title
      longest: 340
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
          height: 30
          padding: shell.skin.space.m
          idleColor: Qt.alpha(shell.theme.colors.foreground, 0.07)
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
        Pressable {
          id: swatch
          required property var modelData
          readonly property bool chosen: modelData.value === root.item.value
          shell: root.shell
          objectName: root.item.key + "=" + modelData.value
          width: 28
          height: 28
          radius: height / 2
          color: "transparent"
          border.width: activeFocus || chosen ? 1 : 0
          border.color: activeFocus ? shell.theme.colors.accent : shell.theme.colors.foreground
          activeFocusOnTab: true
          Accessible.role: Accessible.RadioButton
          Accessible.name: modelData.label
          Accessible.checked: chosen
          onClicked: if (!chosen) root.ask(modelData.value)
          Rectangle {
            id: disc
            anchors.centerIn: parent
            width: swatch.chosen || swatch.hovered ? 20 : 22
            height: width
            radius: width / 2
            color: swatch.modelData.colors[swatch.shell.theme.mode === "dark" ? 1 : 0]
          }
        }
      }
      TextEntry {
        shell: root.shell
        width: 110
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
        elide: Text.ElideRight
      }
    }
  }
}
