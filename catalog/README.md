# Tom app catalog

The catalog lists optional individual applications. Apps are not modules: each app package owns its real `.desktop` entry, icon and executable; the catalog never creates launcher files.

- `index.json` — catalog app index (`schema/catalog.schema.json`), generated from repository/mirror metadata by `bin/tom-repo-catalog-index`. The shipped index stays empty until a real signed repository is generated.
- `modules.json` — module metadata (`schema/modules.schema.json`) generated from `modules/*/module.json` with architecture/platform restrictions and package availability.
- `schema/` — JSON schemas.

## Metadata generation

```bash
bin/tom-repo-catalog-index --manifests-only --out catalog
bin/tom-repo-catalog-index --manifests-only --out catalog --check
bin/tom-repo-catalog-index --mirror build/mirror --modules-dir modules --lists-dir install --out catalog
```

`--mirror DIR`/`--repo DIR --arch ARCH` verifies database/file/tarball hashes, includes only packages with real non-hidden `usr/share/applications/*.desktop` files present in all architectures, and records provenance with explicit `signature_verification: "not-performed"` (it never calls `gpg` or claims verification). `--check` validates existing files byte-for-byte without writing. Offline lists determine `offline: true`; T7 closure verifies mirror coverage.

## Commands

`tom app search <term>`, `tom app install <id>`, `tom app remove <id>` use the package backend (mock default, explicit `pacman`), verify the package provided its desktop entry on install, and roll back otherwise. Search and failed actions create no launcher files.

## No ghost apps

Uninstalled catalog entries never have a `.desktop` file, launcher icon, menu entry or installer stub; there is no `Exec=...install...` placeholder. Static and temporary-launcher tests enforce this.

Test seams: `TOM_CATALOG_FILE`, `TOM_CATALOG_SCHEMA`, `TOM_TARGET_ROOT`, `TOM_MOCK_PAYLOADS_DIR`. Fixtures under `testbed/fixtures/catalog/` are test-only.
