# Tom i18n reference data

Read-only reference translation catalogs for 50 languages (`default/i18n/<locale>/{cli,keybindings,menu,shell}.json`), locale/region metadata, format samples and plural rules. They are not loaded at runtime: Tom's runtime interface catalogs live in `i18n/` and `shell/i18n/`, with English as the base and fallback catalog.

Active language, region and keyboard data lives in `config/i18n/` and `install/installer/languages.json`. These files ship read-only under `/usr/share/tom/default/i18n/`. Required copyright/license notices for third-party source data are in `THIRD-PARTY-NOTICES.md`.
