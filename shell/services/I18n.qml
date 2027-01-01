import QtQuick
import Quickshell
import "../models/I18nModel.js" as Model

// The language of the shell. The choice is the plain file
// ~/.config/tom/language.conf written by `tom settings set language.locale`.
// Catalogs live in shell/i18n for the shell and in i18n for the shared CLI
// strings; English is the base and every missing translation falls back to
// English at run time. Following the files makes the switch live.
Scope {
  id: root

  required property var config

  // What language.conf says, or English when it is missing or malformed.
  readonly property string locale: Model.localeFrom(languageFile.content, locales)
  // Display dates follow the interface language; the region sets system formats
  // and apps, not the shell's display language.
  readonly property string formatsName: Model.formatLocale(locale, languageData.content)
  readonly property var formats: Qt.locale(formatsName)
  // The shipped shell catalogs, from the manifest.
  readonly property var locales: Model.catalogLocales(manifest.content)
  // English catalogs and the chosen locale's catalogs, merged with fallback.
  readonly property var strings: Model.merge(coreEn.content, coreLocalized.content, shellEn.content, shellLocalized.content)
  readonly property var missing: Model.missingTranslations(shellEn.content, shellLocalized.content)

  function dateText(date, format) {
    return date.toLocaleString(formats, Model.dateFormat(format, date.toLocaleString(formats, "ddd")))
  }

  // t(key, values, fallback) — the fallback is shown when a key is not in the
  // catalogs yet, so a new setting never breaks a window. Reading `strings`
  // and `locale` here makes every QML binding that calls t() follow a switch.
  function t(key, values, fallback) {
    var map = root.strings
    var _locale = root.locale
    return Model.translate(map, key, values, fallback)
  }

  // What a manifest says in English, translated only as long as it still says
  // what the catalog was made for.
  readonly property var english: Model.stringsOf(shellEn.content)
  function words(key, text) { return english[key] === text ? t(key, {}, text) : text }

  WatchedText { id: languageFile; path: root.config.configHome + "/tom/language.conf" }
  WatchedText { id: manifest; path: root.config.tomPath + "/shell/i18n/manifest.json" }
  WatchedText { id: languageData; path: root.config.tomPath + "/config/i18n/locales.json" }

  WatchedText { id: coreEn; path: root.config.tomPath + "/i18n/en.json" }
  WatchedText { id: shellEn; path: root.config.tomPath + "/shell/i18n/en.json" }
  // Selected after `locale`, so the path follows the file and the live switch.
  WatchedText { id: coreLocalized; path: root.config.tomPath + "/i18n/" + root.locale + ".json" }
  WatchedText { id: shellLocalized; path: root.config.tomPath + "/shell/i18n/" + root.locale + ".json" }
}
