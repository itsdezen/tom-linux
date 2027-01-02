# Tom user manual

Tom is a minimal, modular Linux desktop built on Arch Linux, Hyprland and Quickshell. This manual covers daily use and the `tom` command reference. Architecture details are in [architecture.md](architecture.md); current gaps are in [Known limitations and real blockers](#known-limitations-and-real-blockers).

## What Tom is

- Minimal core: one terminal, one file manager, one browser, settings, and the default desktop.
- Modules add optional capabilities; catalog apps install on demand and never appear before installation.
- Universal hardware: the install media carries all drivers and firmware, while only matched packages install.
- One unnamed default desktop interface with Light/Dark, a neutral palette, an accent color and a glass-intensity slider; Hyprland remains the window manager.

## Trying the preview

The early preview is an Alpine-derived bootable image for trying the installer and desktop shape; it is not yet the final Arch/Hyprland desktop.

```bash
testbed/bin/tom-build-preview
testbed/bin/tom-testbed play
testbed/bin/tom-testbed run preview
```

Check host readiness on Linux with `tom hw preflight --json`.

## Installing Tom

The terminal installer (`tom installer`) offers Recommended, Custom and Full profiles. Interactive installs use LUKS2 encryption, Btrfs subvolumes, a user account and either systemd-boot/UKI or Limine. Automation uses `tom installer --config FILE [--plan|--execute]`.

Boot, the splash and the installer use a neutral white-on-black presentation with Tom's mark alone (no wordmark); boot cmdlines include `quiet loglevel=3`, hiding normal kernel error lines (critical/panic and systemd failures or delays are not suppressed by these flags, though the splash may cover them and panic visibility depends on the graphics driver). During the full-screen install, step output is written to the private `/var/log/tom-installer.log` (mode 0600, secrets redacted), and the progress screen shows `Details: Ctrl+Alt+F2, /var/log/tom-installer.log`. On failure the screen shows the failed step, the last log lines (including a redacted traceback for unexpected errors) and the log path; Ctrl+Alt+F2 opens a root shell on the second console. Line mode keeps install output visible and unexpected errors keep their full traceback.

Apple Silicon preparation can plan or write a target with `tom macos installer --target vm|disk-image|usb [--execute --disk PATH]`. Destructive actions require explicit confirmation; secrets are never stored in plans.

## First login and Welcome

Welcome opens on first login and can be reopened with `tom welcome` or `tom welcome record`. It guides region, network, keyboard, Super-key position, updates, appearance and a short tour. State is stored in `~/.local/state/tom/welcome.json`.

## Shell, styles and themes

Tom has one fixed default desktop interface over Hyprland and Quickshell; there is no style picker. Light/Dark, accent and glass intensity can change live. The top bar is transparent by default (with an optional Menu bar background setting; menus and popups opened from it keep blurred glass either way), with a balanced input-source badge (filled rounded square for one-letter layouts, outlined rounded rectangle for two-letter codes; Fcitx5's own tray icon is hidden), a level-and-charge battery icon sized like the other bar glyphs (Appearance can show the battery percentage beside it), and one sliding workspace pill; every visible item uses the same gaps and outer padding. The launcher is a compact centered floating panel with a flat, filled search field and grouped results for Spotlight-style search; its grid shows everyday installed apps only, leaving terminal tools, editors, file-type viewers/archivers and configuration utilities to other surfaces while global Search and file choices keep them. The dock hides by default and slides away at its screen edge; its default order is Files, Launchpad, Settings, the terminal and the browser (the launcher sits between the first pinned app and the rest), followed by other running apps, then only Downloads (a folder with a download arrow) and Trash after its single divider, all on the same rounded tiles as app icons. `tom style ...` remains as a compatibility CLI for legacy config values.

### Themes and cursor

`tom theme list|show|set|apply` inspects and regenerates themes from shared color tokens. `tom cursor build|install|remove|status` manages `tom-cursors`. `tom theme set tom-light` or `tom theme set tom-dark` switches appearance.

## Default apps, tools and user files

Tom installs one terminal (`foot`), one file manager (`nautilus`), one browser (Firefox), Neovim, settings and the default desktop. Everyday tools included by default are mise, GitHub CLI, direnv, shellcheck and lazygit. Docker Engine/Compose/BuildKit and the other container tools are provided by the optional `containers` module. `tmux` is the only default multiplexer, and no AI agent is installed by default.

New users get real default files from `/etc/skel`: `~/.zshenv` and `~/.zshrc` (shared zsh defaults with zinit plugins and local environment loading), `~/.tmux.conf` without a plugin manager, `~/.config/mise/config.toml`, LazyVim Neovim bootstrap files, and starship, btop and superfile configs. AI agent configs, git identity and secrets are never seeded.

Files (Nautilus) starts with sidebar shortcuts from the XDG user folders: Desktop, Documents, Downloads, Pictures, Music and Videos appear under the bookmarks section, plus Other Locations, alongside Nautilus's built-in Home, Recent, Starred, Network and Trash. The seed at `~/.config/gtk-3.0/bookmarks` (and the matching `gtk-4.0/bookmarks` for GTK file dialogs) holds only Other Locations; `tom settings apply` fills in existing XDG folders on the first session using `~/.config/user-dirs.dirs`, skips missing folders and never rewrites an existing or customized bookmark file. Add or remove shortcuts in Files with Ctrl+D. Nautilus has no Applications location, and its sidebar place order is fixed by Nautilus.

## Apps, catalog and modules

- **No ghost apps**: launchers show only real installed `.desktop` entries; the main app grid shows everyday apps and leaves tools and configuration utilities out while Search still finds them.
- `tom catalog`, `tom app search`, `tom catalog install|remove`, `tom catalog plan` and `tom catalog status` manage optional apps from `catalog/index.json`.
- `tom modules list|plan|add|remove|apply` manages the 18 optional modules (for example `containers-podman`, `gaming`); unsupported architectures show as Unavailable.
- Module engine commands: `tom module list|show|plan|add|remove|apply`. Changes requiring admin use polkit; destructive actions confirm and list what changes.

## Settings, configuration and linked files

Settings are plain files under `~/.config/tom`, `~/.config/hypr` and standard app paths. The Settings window and CLI share one engine and two-way sync; symlinks are preserved for linked configuration files.

```bash
tom settings list|get|set|reset|apply|show
tom settings path|edit|diff|refresh
```

`tom config` aliases are not used; use `tom settings`. `tom settings diff` returns status 0 when identical, 1 when different, 2 on error. `refresh` backs up changed files as `.bak.<timestamp>`. `TOM_TARGET_ROOT` and `TOM_CONFIG_DEFAULTS_DIR` redirect writes/defaults in staging and tests. Default Hyprland config is seeded from `/etc/skel/.config/hypr`; user files live in `~/.config/hypr`.

## Keyboard and shortcuts

Super behaves like the primary modifier (Command position). Choose physical placement with `tom keyboard super-position alt|win` (`alt` is next to the space bar; `win` is on the Windows-logo key). Presets: `tom keyboard preset modern|classic`; inspect or change with `tom keyboard show|list|cheatsheet|bind|reset|apply`; bindings are stored under `~/.config/tom/keybindings/`. Useful shortcuts include Super+Space (search), Super+Escape (menu), Super+Shift+C (Action Center), Super+Ctrl+Q (lock).

## Lock screen, Action Center and pickers

`tom lock` locks all displays through ext-session-lock and PAM; the lock screen includes a masked password field and contrast-safe colors. The Action Center combines quick toggles, brightness/volume sliders, system actions, notifications and calendar. Wi-Fi, Bluetooth, Sound, Power and display pickers provide inline connection/device flows with keyboard and focus support.

## Updates and recovery

`tom update check|status|channel|apply|rollback` is the one update path. `apply` snapshots with Snapper first, updates Arch and `[tom]` packages, runs migrations/hooks and records `update-run.json`; rollback restores a snapshot. Channels are stable, edge and dev; `channel_used` reports whether the shipped `updates.conf` channel is active in `/etc/pacman.d/tom.conf`. Use `--yes` for non-interactive rollback; direct `pacman -Syu` is guarded.

`tom migrate` (also run by `tom update apply`) adds missing default user files, replaces known unmodified Tom defaults in place, preserves customized files and unrelated packages/configs, and installs missing default packages only when available; runs are idempotent and never remove packages.

## Language, region and input methods

`language.locale` selects the interface language; `language.conf` and Welcome/Settings update it live. English is the base and any catalog under `shell/i18n/` or `i18n/` loads generically, with missing strings falling back to English per key; all shipped catalogs and all 69 installer/Welcome languages are equal choices. Language, region and time zone are separate plain-file choices. `language.format` (the region choice, stored as legacy `locale`) sets region metadata and its time zone and never changes the interface language or turns dates into another language; the shell displays dates in the chosen interface language. `tom-region-locale` writes `LANG` and `LC_*` formats from the chosen language and applies the region's time zone; `tom-region-timezone <zone>` sets an explicit one. Defaults are English, United States, English (US) keyboard and UTC. `tom i18n locales|list|missing|translate|format|validate` works offline on CLI catalogs; shell catalogs live under `shell/i18n/`.

Fcitx5 and the Telex engine are installed by default, with `ShareInputState=All` so input sources follow the focused window. Input Sources in Settings and the menu bar list the keyboard plus the generic Fcitx5 engines equally (Pinyin, Hangul, Mozc, Telex, …) with add, remove, reorder and Ctrl+Space switching; selecting one adds it without installing a module. Ctrl+Space and the menu-bar/right-click/Action Center switches all use the same helper: when Fcitx is running it switches the live input method and follows its current name; without Fcitx it falls back to the Hyprland keyboard layout when there is nothing to switch in Fcitx. The menu-bar input source is a filled letter badge for keyboard layouts (for example A for English (US), DE for German) and an outlined badge for engines (VI for Vietnamese Telex, JP/KO/PY/ZY/CJ for the CJK engines); engines are treated equally. Choosing region Vietnam automatically adds Telex next to the English (US) keyboard, inactive, and leaves English (US) as the default; other regions only add it when chosen. Other optional engines stay available through the `input-methods` module.

## Accessibility and keyboard focus

Controls have accessible names; focus rings use the accent color. Tab/Shift+Tab move focus, arrows move within lists, Escape cancels or closes, and focus returns to the opener. Accessibility guidance exists, but full screen-reader/assistive technology support has not been verified.

## Help and diagnostics

`tom help`, `tom help-show <topic|diagnostics|manual>` and `tom help-diagnostics [--json]` open offline help topics (`shell/help/topics.json`), the manual reader, or a support report. Copy diagnostics writes the report locally; it sends nothing over the network. The report summarizes system, hardware, updates, connection and `/var/log/pacman.log` changes without secrets.

## Hardware and platform support

`tom rollcall [--json]` reports platform, graphics, network, audio, camera, fingerprint, TPM, power, storage and hints; `tom hw platform` prints the platform (`x86`, `aarch64`, `aarch64-apple`, `aarch64-qualcomm`, `aarch64-n1x`, `aarch64-gb10`; Apple Silicon reports `apple_silicon`). `tom hw refresh` re-detects and applies matching changes; `tom hw preflight` checks host readiness; `tom system info` summarizes the system.

Hardware setup: `tom apply hardware` applies leaves or queues deferred provisioning on image builds; `tom provision hardware` consumes the queue on first boot; `tom boot rebuild` regenerates initramfs/UKI. Optional kernel/driver/firmware meta packages (`tom-kernel-*`, `tom-drivers-*`, `tom-firmware-*`) exist per architecture; hardware drivers stay in candidate lists and install only when matched. Real bare-metal validation remains pending for most hardware.

## Branding exports

The selected final Tom logo is `concept-paw-beans` (`selected_concept: concept-paw-beans`, `final_logo_selected`). `tom brand export` / `tom brand-export` writes deterministic SVG/PNG exports (16, 32, 64, 128, 256, 512, 1024 px; wordmarks; 40x20 layout; `contact-sheet.svg`, `index.md`, `manifest.json`) and `--check` verifies them. Rendering may use the built-in renderer, `rsvg-convert` or `inkscape`.

## Known limitations and real blockers

- The Alpine-derived preview is not the final Arch desktop; full ISO install/boot evidence is tracked in project status.
- Real `makepkg` package builds, signed repository production and `pacman-key` flows need an Arch host; fixture tests cover the logic.
- Bare-metal hardware validation (x86_64, Apple Silicon, Wi-Fi/Bluetooth/GPU/audio/suspend/lid/touchpad, TPM2/PIN, Secure Boot) is pending.
- QML runtime tests need `TOM_QML_PYTHON` with PySide6.
- Some UI and media limits remain: OCR can misread highlighted words, screen recording has no audio, external-display brightness is unsupported, and the installer has no GUI.
- `tom reinstall configs` restores shipped defaults; clipboard history and some shell polish items remain open.

## Command reference

```text
tom version | help [command] | help-show <topic|diagnostics|manual>
tom help-diagnostics [--json] | system info [--json]
tom settings list|get|set|reset|apply|show|path|edit|diff|refresh
tom style list|show|set ; tom theme list|show|set|apply
tom cursor build|install|remove|status
tom lock ; tom welcome
tom keyboard show|super-position|preset|cheatsheet|list|bind|reset|apply|input-methods
tom catalog | app search|install|remove | catalog list|plan|install|remove|status
tom modules list|plan|add|remove|apply ; module list|show|plan|add|remove|apply
tom rollcall [--json] ; tom hw platform|refresh|preflight
tom apply hardware ; tom provision hardware ; tom boot rebuild|chain
tom lifecycle dispatch ; tom audio tuning ; tom capture webcam-list
tom update check|status|channel|apply|rollback ; tom migrate [--pending]
tom i18n locales|list|missing|translate|format|validate
tom brand export
tom package render|build ; tom repo build ; tom mirror build ; tom repo catalog-index
tom root build ; tom live build ; tom iso build|verify ; tom installer ; tom macos installer
tom release ...
```

Use `tom help <command>` for usage details. The repository's `docs/development.md` covers host setup, testbed and release development.
