# Tom architecture and design

Tom is an opinionated layer on Arch Linux: a complete minimal desktop, a universal hardware layer, declarative modules and an offline-capable installer, update and release pipeline. It does not fork pacman or replace the Arch packaging model.

macOS is the reference standard for user-facing behavior and UX where familiarity helps; every implementation, asset, name and interface in Tom is original.

## Design principles

1. **Nothing you did not choose** — no ghost apps, no placeholder launchers, no unrequested software. Optional apps live in the catalog until installed.
2. **Minimal by default, complete on request** — core is one terminal, one file manager, one browser, settings and the shell; everything else is a module or catalog app.
3. **Universal carrier, minimal target** — install media and offline mirrors carry all drivers, firmware, kernels and quirks; the installed system gets only detected hardware packages.
4. **Predictable and reversible** — everything is a package; updates snapshot first; settings are plain files; module and app removal leaves no leftovers.
5. **One refined desktop** — Hyprland + Quickshell with one unnamed default interface, fixed skeleton, Light/Dark and accent color; style never replaces the window manager.
6. **Offline-first** — install, update, help and diagnostics work without a network where possible; no telemetry or required account.
7. **Respect the user's machine** — lean background processes, quiet startup, plain-text state, explicit confirmation for destructive actions.

## Layers

```
branding / identity: Tom, tom-* identifiers, original cat mark
interface: one unnamed default desktop, Hyprland + Quickshell, Light/Dark + accent
catalog: optional apps, installed on demand, no ghost icons
modules: declarative capabilities (development, containers, gaming, office, media, …)
core.desktop: Hyprland + Quickshell + one terminal/file manager/browser/settings
              + lock/notify/screenshot/capture tools
core.hw: detect hardware → install only matching drivers (all candidates offline)
core.os: Arch base, kernel, firmware, boot, filesystem, systemd, network, audio
```

- **core.os** — Arch base packages every machine needs: kernel variants/microcode, initramfs/UKI tooling, `linux-firmware`, Btrfs/Snapper, bootloader tooling, NetworkManager, PipeWire/WirePlumber and display stack dependencies.
- **core.hw** — ordered idempotent hardware leaves under `install/hardware/**`, platform detection (`bin/tom-hw-platform`), predicates, rollcall, deferred provisioning and boot rebuild. Core/platform package lists never contain hardware packages; all candidates live in `install/tom-hardware-candidates*.packages`. Only leaf-selected packages install. Unknown hardware is reported by `tom rollcall [--json]`.
- **Platforms** — `x86`, `aarch64`, `aarch64-apple`, `aarch64-qualcomm`, `aarch64-n1x`, `aarch64-gb10`. Image targets record platform/identity in `/var/lib/tom/image/target`; deferred leaves are consumed offline on first boot by `tom provision hardware`; `tom-boot-rebuild` regenerates initramfs/UKI when inputs change.
- **core.desktop** — Hyprland compositor, Quickshell shell, greetd login flow, theme engine with shared color tokens, generated state under `~/.local/state/tom/current/`, and exactly one default terminal, file manager, browser, editor, settings/installer UI, lock/notification/screenshot tool.

## Repository map

| Path | Contents |
|---|---|
| `bin/` | `tom` router and `tom-*` commands |
| `lib/` | shell/Python runtime helpers |
| `install/` | hardware leaves and package lists, installer, root/boot/ISO/Apple flows |
| `packages/` | metadata-driven package recipes, install mapping, repo/mirror/release tools |
| `modules/`, `catalog/` | module manifests/catalog and optional app catalog |
| `shell/` | Quickshell QML shell, services, models, settings/help/welcome/catalog windows |
| `config/`, `default/`, `etc/` | shipped Hyprland/desktop defaults, seed files, system units and service configs |
| `styles/`, `themes/`, `cursors/`, `branding/`, `i18n/` | style/theme data, cursor sources, brand assets, base and translated string catalogs |
| `site/`, `preview/` | release website and early bootable preview |
| `testbed/` | hermetic QEMU harness, scenarios, fixtures and cache |
| `docs/` | architecture, user manual, development guide, status |

## Hardware layer

- Predicate commands detect CPU/platform, PCI/USB devices, DMI strings, ACPI and device-tree identity; fixture roots (`TOM_PROC_ROOT`, `TOM_SYS_ROOT`, `TOM_TARGET_ROOT`) keep tests hermetic, while production detection ignores fixture env vars as root.
- `install/hardware/leaves.list` orders idempotent leaves; each leaf selects packages from the candidate carrier and writes runtime config/services under the target root.
- Rollcall reports platform, graphics, network, audio, camera, fingerprint, TPM, power, storage and hints without leaking serials/MACs/SSIDs.
- `tom hw refresh` re-detects hardware; `tom hw preflight [--json]` reports host readiness without mutations.
- Laptop power defaults cover lid, sleep, backlight, power profiles, speaker tuning and webcam relay; per-device audio tunings live under `default/audio/tunings/`.
- Apple Silicon support is carried by the `aarch64-apple` platform lists, leaves and `bin/tom-macos-installer` (plan or explicit `--execute --disk` write); real hardware validation remains hardware-gated.

## Packaging and offline repository

- Package recipes are metadata-driven (`packages/<name>/recipe.json` + generated/checked `PKGBUILD`); `bin/tom-package-render --check` validates them.
- Core/platform lists (`install/tom-base.packages`, `install/tom-<platform>.packages`, `install/tom-x86_64-only.packages`) and hardware candidates are disjoint from modules and each other where required.
- Defaults include the desktop apps and everyday CLI tools (mise, GitHub CLI, direnv, shellcheck, lazygit and the shell tools); optional agents and container stacks such as Docker stay in modules, and `tmux` is the only default multiplexer.
- `tom-package-build` plans or builds with `makepkg`; `tom-repo-build` builds a signed pacman repository; `tom-mirror-build` assembles per-architecture offline mirrors (core/extra/multilib + Tom packages); `tom-repo-catalog-index` generates catalog metadata.
- The offline mirror carries the full hardware candidate universe; only matched packages are installed by leaves/defaults.
- Release keyring and signing live in `packages/tom-keyring/`; private keys stay outside the repository.

## Modules and catalog

- A module is `modules/<id>/module.json` (validated against `modules/schema/module.schema.json`) plus packages and config fragments; installed equals present.
- `tom module list|show|plan|add|remove|apply` is the engine; `tom modules ...` adds polkit-backed user-facing flows. Removing a module leaves no packages, fragments, services, launchers or hotkeys, while user data stays.
- The app catalog (`catalog/index.json`, `catalog/modules.json`) stores optional apps; `tom app search|install|remove` and `tom catalog ...` manage them. Launchers only show real installed `.desktop` entries (no ghost apps). Destructive changes confirm and report plan/status.
- Platform-aware modules mark unsupported architectures as unavailable.

## Desktop, shell and settings

- **Default interface** — one unnamed design with fixed skeleton: a clear top bar by default with a balanced input-source badge, battery icon (optional percentage) and one sliding workspace pill at uniform gaps, a compact centered floating glass launcher with a flat search field showing everyday apps, Spotlight-style search over all installed apps, an auto-hiding dock that slides away at its edge with Files, Launchpad, Settings, terminal and browser by default plus Downloads and Trash, panels, Action Center, notifications and standalone windows; Light/Dark, accent color, menu-bar background and global glass intensity change appearance live without replacing Hyprland.
- **Themes/styles** — neutral gray color tokens drive shell, GTK/Qt, terminal and Hyprland; borders are avoided except hairline neutral separators and minimal keyboard focus, and accent is limited to selected/active states, enabled switches, focus, links and primary actions. Corners use a restrained concentric scale (at default roundness: 14 px windows/panels, 12 px menus, 10 px cards, 8 px controls/fields, 6 px rows, 5 px badges, 18 px dock), with full pills reserved for switches, sliders and status indicators. `tom theme ...` manages themes; legacy style ids remain accepted values for compatibility, while the UI has no style picker. Transparency, blur, reduced-motion and software-rendering fallbacks stay readable; bar popups keep panel blur even with the bar itself clear.
- **Settings** — a macOS-like grouped sidebar with search and inset cards controls plain files under `~/.config/tom`, `~/.config/hypr` and standard app paths; GUI and CLI share the same engine (`tom settings list|get|set|reset|path|edit|diff|refresh|apply`), follow symlinks for linked configuration files, watch external edits and never hide state in a database.
- **User defaults** — `/etc/skel` seeds real Linux files: `~/.zshenv` and `~/.zshrc` (shared zsh defaults with zinit plugins and local environment loading), the LazyVim Neovim bootstrap, `~/.tmux.conf` without a plugin manager, `~/.config/mise/config.toml`, starship/btop/superfile configs, and GTK bookmark seeds (`gtk-3.0/bookmarks`, `gtk-4.0/bookmarks`) that `tom settings apply` expands from existing XDG user folders on first session without overwriting customized bookmarks. No AI agent config, git identity or secrets are seeded.
- **Keyboard and input sources** — Super acts as the primary modifier (Command position option `alt` or `win`), configurable presets (`modern`/`classic`), per-action bindings under `~/.config/tom/keybindings/`, conflict detection and cheatsheet. Fcitx5 (with `ShareInputState=All`) and the Telex engine are base packages; Input Sources manages the keyboard plus generic engines (Mozc, Hangul, Pinyin, Chewing, Cangjie, Vietnamese Telex and m17n) with add/remove/reorder and a menu-bar source badge and menu (Fcitx5's own tray StatusNotifierItem is filtered from the bar). Ctrl+Space, menu-bar switching and Settings share the `shell/services/input-sources.py` helper: switches ask live Fcitx with `-s` when it runs, edits go through its saved profile, and only a missing/single-source Fcitx falls back to the Hyprland layout. Telex is auto-added next to English (US) for region Vietnam, inactive, with English (US) still the default; other engines stay in the `input-methods` module. Fcitx5 starts without blocking login.
- **Lock and pickers** — ext-session-lock/PAM lock screen, Action Center, Wi-Fi/Bluetooth/sound/brightness pickers, keyboard/focus accessibility with named controls and predictable Escape/Tab behavior.
- **Welcome and Help** — first-login Welcome flow (region, network, keyboard, updates, appearance, tour), offline Help topics, manual reader, diagnostics and support report.
- **i18n, language and region** — English is the base catalog and per-key fallback; any shipped catalog covers translations and all 69 installer/Welcome languages are equal choices. Language, region and time zone are separate: language sets LANG/UI and LC_TIME formats, while region selects time zone and region metadata and never changes the display language or date language. Defaults are English, United States, English (US) keyboard and UTC; live language switching is offline only.

## Boot, root, installer and ISO

- **Root image** — `tom root build` assembles an Arch root staging tree from base + platform packages, hardware candidates, package repository/mirror, keyring, user seed and config; `tom root-build` supports fixture and real paths.
- **Boot chain** — `tom boot chain` generates fstab/crypttab and supports systemd-boot/UKI or Limine; LUKS2 encryption, Btrfs subvolumes (`@`, `@home`, `@snapshots`, `@log`), auth/TPM2 PIN options, rollback/finalize/refresh operations. Generated and live cmdlines include `quiet loglevel=3` so normal boot hides kernel error lines; critical/panic messages and systemd failures/delays are not suppressed by these flags, though the splash may still cover them and panic visibility depends on the graphics driver. The Plymouth and QML splash use a neutral white-on-black palette with the mark-only logo (no wordmark) and a thin rounded loader; the greeter background is black.
- **Installer** — terminal installer (`bin/tom-installer`, `lib/tom/installer_tui.py`) supports interactive TUI and `--config FILE` non-interactive plan/execute; profiles Recommended/Custom/Full; language, region locale, keyboard, time zone, disk, account, encryption/TPM2, browser/terminal choices; preflight and progress feedback; confirmation defaults are safe. Region Vietnam seeds Telex without a module and leaves the English (US) keyboard active. The TUI and kmscon console use a neutral black/white palette independent of the desktop theme, the mark-only logo and a thin progress line. Full-screen progress captures install step output to `/var/log/tom-installer.log` (mode 0600, secrets redacted) and shows a static `Details: Ctrl+Alt+F2, /var/log/tom-installer.log` line; failures show the failed step, redacted traceback/tail and log path with Ctrl+Alt+F2 for a root shell. Line mode keeps step output verbose and unexpected errors keep their full traceback.
- **ISO** — `tom live build`, `tom iso build`, `tom iso verify` assemble and verify the live installer and install media; offline install works from Ventoy/ISO with full detected drivers and core desktop.
- **Preview** — `preview/` builds the early bootable Alpine-based preview image used by `tom-testbed play`/`run preview`; it is a preview only, not the final Arch desktop.

## Updates, snapshots and recovery

- `tom update check|status|channel|apply|rollback` is the single update path; direct `pacman -Syu` is intercepted with guidance.
- Apply snapshots with Snapper first, updates Arch and `[tom]` packages, runs per-user migrations/hooks and restart checks; rollback restores a snapshot.
- `tom migrate` and `tom update apply` add missing default user files, replace known unmodified Tom defaults in place, keep customized files and unrelated packages/configs untouched, and install missing default packages only when available; runs are idempotent and never remove packages.
- Channels `stable`, `edge`, `dev` rewrite `/etc/pacman.d/tom.conf`; `channel_used` reports whether the shipped channel config is in use.
- State lives in `/etc/tom.conf`, `~/.config/tom`, `~/.local/state/tom` and `/var/lib/tom`; migrations upgrade existing users; resync/refresh restores defaults.

## Branding, licensing and assets

- Brand name Tom, technical id `tom`, original cat mark (selected concept `concept-paw-beans`) and original light/dark wallpapers, icons, cursors and splash.
- `tom brand export` deterministically exports logo concepts/wordmarks/previews (`branding/exports/`).
- No Apple assets, fonts, icons, wallpapers, sounds, logos or trademarked product names are bundled; user-facing names are Tom's own.
- Core code and original assets are MIT. Keep required third-party license notices in [`../THIRD-PARTY-NOTICES.md`](../THIRD-PARTY-NOTICES.md); never mix GPL assets into MIT-only core packages.

## Development and testing

- `testbed/bin/tom-testbed` is the hermetic QEMU harness: `run fast` covers static/unit/fixture suites, `run preview` checks the bootable preview, `play` opens the interactive VM, `smoke`/`smoke-x86` boot cached Alpine images offline.
- Fixtures and stubs keep tests offline and read-only for the host; hardware, installer, boot, update and UI behaviors each have scenario coverage under `testbed/scenarios/`.
- Build and release tooling: `tom-package-build`, `tom-repo-build`, `tom-mirror-build`, `tom-root-build`, `tom-boot-*`, `tom-iso-build`, `tom-installer`, `tom-release` and related commands; see [`manual.md`](manual.md) for the public CLI.

## Naming and identifiers

- Product: **Tom**; technical id `tom`; repo `tom-linux`; commands `tom`, `tom-*`; packages `tom-*`; paths `/usr/share/tom`, `/etc/tom.conf`, `~/.config/tom`, `~/.local/state/tom`.
- Environment: `TOM_PATH`, `TOM_TARGET_ROOT` and explicit test fixture roots.
- Public descriptor: "Tom — a Linux-based OS".
