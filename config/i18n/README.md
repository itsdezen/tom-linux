# Tom i18n data

Active language, region, keyboard and input-method data for the installer, Welcome, Settings and shell:

- `locales.json` — 50 language locale records (name, locale, formatting, digits/decimals, direction, font).
- `regions.json` — regional/locale choices keyed by format locale.
- `format-samples.json` — date/time/number format samples.
- `keyboards.json` — console keymaps, XKB layout/variant mappings, non-Latin layouts and Tom's `tom_layouts` choices.
- `language-defaults.json` — per-language keyboard and timezone defaults.
- `input-methods.json` — input-method presets plus optional Vietnamese Telex, never a default.
- `plural.jq` — CLDR plural/number reference helpers.

`install/installer/languages.json` holds the 69 installer/Settings/Welcome language choices with canonical locale/layout/keyboard metadata and per-language optional metadata. `shell/i18n/` holds the shipped English and Vietnamese shell catalogs. Third-party copyright notices are in `THIRD-PARTY-NOTICES.md`.
