# Development guide

## Host setup

On an Arch Linux x86_64 host, prepare testbed/VM/ISO tooling and pinned cache artifacts:

```bash
testbed/bin/tom-setup-env --all
source ../.tom-env/activate.sh
testbed/bin/tom-testbed doctor
```

`tom-setup-env` installs missing official Arch packages (system-wide when passwordless sudo is available, otherwise into a rootless sibling `.tom-env` prefix), downloads pinned Arch/Alpine artifacts with checksum/signature verification into the shared testbed cache, and writes the activation script. Options: `--check`, `--install-only`, `--fetch-only`, `--system`, `--rootless`, `--no-arch-iso`, `--release-iso`, `--env-dir DIR`.

Environment overrides: `TOM_TESTBED_CACHE` (shared cache), `TOM_TESTBED_RUNS` (run logs), `TOM_TESTBED_KEEP=1`, `TOM_QEMU_X86_64`, `TOM_SMOKE_X86_TIMEOUT`, `TOM_SMOKE_X86_FETCH_TIMEOUT`, `TOM_QML_PYTHON` for QML runtime tests.

## Testing

Tests are hermetic: no network, no host mutation, runtime output only under `testbed/runs/`, cached inputs checksum-pinned under `testbed/cache/`.

```bash
testbed/bin/tom-testbed run fast       # static, fixture and unit scenarios (S0)
testbed/bin/tom-testbed run <scenario> # one scenario from testbed/scenarios/
testbed/bin/tom-testbed run preview    # headless preview install/reboot check (QMP)
testbed/bin/tom-testbed play           # visible preview VM
testbed/bin/tom-testbed smoke          # cached Alpine aarch64 offline boot (HVF/macOS)
testbed/bin/tom-testbed smoke-x86      # cached Alpine x86_64 offline boot (TCG)
testbed/bin/tom-testbed list           # all scenarios
```

- Run the narrow scenario for a change, then `run fast` before committing.
- User defaults, default package lists and the existing-user migration are covered by `s0-zsh`, `s0-pkg-lists`, `s0-welcome`, `s0-files-bookmarks`, `s0-install-tree-smoke` and `s0-user-defaults-migration`.
- Add regression coverage for real logic changes; skip tests only for text/declarative-only edits.
- Never weaken checks or delete assertions to hide a failure.
- Visual changes need rendered output or screenshots inspected, not just unit tests.
- Real hardware, real Arch/makepkg, ISO boots and update rollback evidence must be stated honestly as fixture vs real evidence.

## Build and release tooling

Core commands (all offline unless explicitly noted): `tom package render|build`, `tom repo build`, `tom mirror build`, `tom repo catalog-index`, `tom root build`, `tom boot chain`, `tom live build`, `tom iso build|verify`, `tom installer`, `tom release ...`.

- Package recipes: `packages/<name>/recipe.json` + `PKGBUILD`; `bin/tom-package-render --check` validates.
- Offline mirror/repo: `bin/tom-repo-build`, `bin/tom-mirror-build`; signing key handling stays outside the repo.
- ISO/root builders need Arch tooling (`pacman`, `mkinitcpio`, `ukify`, `limine`, `squashfs-tools`, `xorriso`, `mtools`) and privileges for namespace/mount steps; dry-run/fixture modes work unprivileged.
- Release: `bin/tom-release` builds deterministic metadata, checksums, changelog/notes and signing seam; see `docs/manual.md` and `site/` for hosting/deploy inputs.

## Code conventions

- Bash 5: `#!/bin/bash`, `set -euo pipefail`, `[[ ]]`, `(( ))`, quote paths with spaces.
- JSON manifests: 2-space indent, schema-validated (`modules/schema/module.schema.json`).
- Python helpers are standard-library-first; keep offline and deterministic.
- Keep changes scoped; no unrelated refactors. Update `docs/architecture.md`, `docs/manual.md` or this guide in place when behavior changes; never append historical notes or duplicate versions of a rule.

## Git workflow

- Default branch: `main`; keep it releasable. `origin/main` is the only remote branch; never push side branches.
- Short-lived side branches are local-only: `<type>/<short-topic>` (lowercase, hyphenated, ≤3 words); merge into `main` and delete immediately after verification.
- Conventional Commits: `<type>(<optional scope>): <imperative summary>`; types `feat`, `fix`, `docs`, `test`, `refactor`, `perf`, `build`, `ci`, `chore`; lowercase subject, no trailing period, body explains why when non-obvious; `!`/`BREAKING CHANGE:` for breaking changes.
- Atomic completed commits only; no WIP/fixup chains. Review `git status`, `git diff` and staged diff before committing.
- Author/committer is the project owner (`itsdezen`); do not add AI/assistant co-author trailers.
- Commit only task files; never commit secrets, credentials, caches, logs, build output, ISOs or qcow2 images.
- Push verified steps to `origin/main`; do not force-push unless the user explicitly approves. Leave the tree clean when yielding.
