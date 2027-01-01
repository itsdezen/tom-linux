# Tom i18n data

Active language, region, keyboard and input-method data for the installer, Welcome, Settings and shell:

- `locales.json` — 50 language locale records (name, locale, formatting, digits/decimals, direction, font).
- `regions.json` — regional choices with their key, locale, ISO region and default time zone.
- `format-samples.json` — date/time/number format samples.
- `keyboards.json` — console keymaps, XKB layout/variant mappings, non-Latin layouts and Tom's `tom_layouts` choices.
- `language-defaults.json` — per-language keyboard defaults only; region carries the time zone.
- `input-methods.json` — input-method presets including Telex as a normal engine, never active by default.
- `plural.jq` — CLDR plural/number reference helpers.

Language, region and time zone are decoupled: language sets `LANG`/LC formats and UI; region selects region metadata and time zone (e.g. `vi-VN`/`vi_VN.UTF-8` -> `VN`, `Asia/Ho_Chi_Minh`) and never changes the display language. `install/installer/languages.json` holds the 69 language choices with canonical locale/layout/keyboard metadata. `shell/i18n/` holds shipped shell catalogs with English fallback. Third-party copyright notices are in `THIRD-PARTY-NOTICES.md`.
