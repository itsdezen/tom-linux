# Tom — agent entry point

Read [`README.md`](README.md) first, then the relevant doc below. Keep instructions and docs current and minimal: state the current design only, never maintain historical notes.

## Identity and invariants

- Brand: **Tom**. Technical id: `tom`. Repository: `tom-linux`.
- Commands `tom`, `tom-*`; packages `tom-*`; paths `/usr/share/tom`, `/etc/tom.conf`, `~/.config/tom`, `~/.local/state/tom`; env `TOM_PATH`.
- One unnamed default desktop interface. macOS is the sole external behavior/UX reference; never copy Apple assets, fonts, logos, names or trademarks.
- Minimal core: Arch + Hyprland + Quickshell + one terminal, file manager, browser, settings.
- One monorepo: everything stays in `tom-linux`; no split repos, submodules or generated subprojects.
- Modular: declarative `modules/<id>/module.json`; add/remove leaves no leftovers.
- Universal carrier, minimal target: all hardware drivers/firmware/kernel variants/quirks live in hardware candidate lists and the offline mirror; core lists never contain hardware packages; only detected hardware installs; unknown hardware is reported.
- No ghost apps: launchers show only real installed `.desktop` entries; uninstalled apps live only in the catalog.
- Style never replaces window management: Hyprland stays.
- Hardware predicates are fixture-tested; production detection ignores fixture env vars as root.
- Core license MIT. Keep third-party license notices in [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).

## Task docs

| Task | Read |
|---|---|
| System design, layers, hardware, packages, desktop, boot, updates, release | [`docs/architecture.md`](docs/architecture.md) |
| User behavior, commands, UX, limitations | [`docs/manual.md`](docs/manual.md) |
| Host setup, tests, builds, git workflow, code conventions | [`docs/development.md`](docs/development.md) |
| Current snapshot and open work | [`docs/status.md`](docs/status.md) |

## Working rules

- Keep changes scoped; do not refactor unrelated code.
- Bash 5 style: `#!/bin/bash`, `[[ ]]`, `(( ))`, quoted paths. JSON manifests use 2-space indent and validate against `modules/schema/module.schema.json`.
- Update docs in place when behavior changes. If new behavior conflicts with an existing rule, replace that rule directly; never append a second version or migration narrative.
- Run the narrow relevant test scenario and `testbed/bin/tom-testbed run fast` before committing (see [`docs/development.md`](docs/development.md)).
- `origin/main` is the only remote branch. Short-lived side branches are local-only; merge into `main` and delete them immediately. Never push side branches.
- Commits follow Conventional Commits; author/committer is the project owner (`itsdezen`), with no AI/assistant co-author trailers. Never commit secrets, caches, logs, ISOs or qcow2 files.
- Do not edit [`docs/status.md`](docs/status.md) unless asked to update the snapshot; keep it short and current.
