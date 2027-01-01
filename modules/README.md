# Modules

Each module is `modules/<id>/module.json` validated against [`schema/module.schema.json`](schema/module.schema.json). A module declares packages, standalone config fragments, services, optional idempotent lifecycle hooks, user-facing metadata, size, offline availability, dependencies/capabilities and optional `architectures`/`platforms` restrictions.

Tom ships optional modules for development, containers, gaming, office, media, printing, additional input engines, CJK fonts, screen recording, OCR, AI agents, dictation, webapps, VMs, themes and plugins. Fcitx5 and the Telex engine are base packages, not a module.

```bash
tom module list [--installed|--available]
tom module show <id>
tom module plan [<id>...]
tom module add|remove [--dry-run] <id>...
tom module apply [--dry-run]
```

State lives in `/etc/tom/modules.json` (override with `TOM_STATE_DIR`/`TOM_STATE_FILE`), recording selected modules, managed packages, fragment links and owned services. Auto-dependencies come from `requires`/`provides`; removal drops packages no other selected module needs, unlinks owned fragments, reverses owned service changes, runs remove hooks and prunes unused auto-dependencies. User data and unmanaged files stay.

- Fragments symlink to `$TOM_TARGET_ROOT/etc/tom/fragments/<id>/<rest>`; unmanaged files are never overwritten; collisions fail safely.
- Services reconcile through `TOM_SERVICE_BACKEND` (`mock` default; `systemctl` explicit, target-rooted via `--root`).
- Hooks run in dependency order; failed applies roll back package/fragment/service changes.
- Package backend: `TOM_PACKAGE_BACKEND=mock` default; `pacman` explicit (`pacman -Qq`/`-S --needed --noconfirm`/`-Rns --noconfirm`).
- Hidden core modules (`core.os`, `core.hw`, `core.desktop`) and hardware modules cannot be selected/removed directly.

## Example manifest

```json
{
  "id": "dev",
  "name": "Development",
  "description": "Basic toolchain, editors and terminal development utilities.",
  "category": "work",
  "requires": ["core.desktop"],
  "packages": ["git", "neovim", "ripgrep", "fd"],
  "fragments": ["fragments/env.d/10-dev.conf"],
  "services": { "enable": [], "disable": [] },
  "hooks": [],
  "offline": true,
  "size": "~200 MB",
  "recommended": false
}
```
