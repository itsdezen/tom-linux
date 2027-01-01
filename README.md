# Tom

**Tom** is a minimal, modular, universal Linux desktop distribution: Arch Linux underneath, a hardware layer that installs only what the machine needs, and a small coherent desktop built on Hyprland and Quickshell.

- **Minimal by default** — one terminal, one file manager, one browser, settings, and the drivers the hardware actually needs.
- **Modular** — extra capabilities (development, gaming, office, containers, input methods, AI agents, …) are declarative modules chosen at install time or added and removed later.
- **Universal hardware** — install media and offline repositories carry every driver, firmware, kernel variant and hardware quirk; the installed system receives only matched packages.
- **No ghost apps** — uninstalled applications never appear as launcher placeholders. Apps live in the catalog and become visible only when installed.
- **One refined default desktop** — a single unnamed interface over Hyprland + Quickshell, with Light or Dark and an accent color.
- **Plain, reversible configuration** — everything is a package, settings are plain files, and updates, snapshots and rollback follow one guarded path.

macOS is the reference standard for user-facing behavior and UX where a familiar desktop pattern helps; Tom's implementation, code, icons, fonts, names and artwork are original.

## Status

Trial preview / active development. See [`docs/status.md`](docs/status.md) for the current snapshot and open work.

## Documentation

- [`docs/architecture.md`](docs/architecture.md) — the single architecture and design reference: layers, hardware, packages, desktop, boot/installer, updates, i18n, release.
- [`docs/manual.md`](docs/manual.md) — user manual and command reference.
- [`docs/development.md`](docs/development.md) — host setup, testbed, build/release tooling, git workflow.
- [`docs/status.md`](docs/status.md) — current project snapshot and open items.

## Repository layout

- `bin/` — `tom` router and `tom-*` commands.
- `lib/` — runtime helpers (Python and shell).
- `install/` — hardware leaves and package lists, installer, root/boot/ISO builders and inputs.
- `packages/` — package recipes, install mappings and repository tooling.
- `modules/`, `catalog/` — declarative modules and optional app catalog.
- `default/`, `config/`, `etc/`, `shell/`, `styles/`, `themes/`, `cursors/`, `branding/`, `i18n/` — shipped defaults and desktop assets.
- `site/`, `preview/` — release website and early bootable preview.
- `testbed/` — hermetic QEMU harness, scenarios and fixtures.

## Quick start (development)

```bash
testbed/bin/tom-setup-env --all      # fresh Arch x86_64 host: tools, firmware, pinned cache
source ../.tom-env/activate.sh
testbed/bin/tom-testbed doctor
testbed/bin/tom-testbed run fast
```

See [`docs/development.md`](docs/development.md) for the full workflow.

## License

MIT — see [`LICENSE`](LICENSE). Third-party notices are in [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).
