# Tom packages

Metadata-driven Arch package recipes (`recipe.json` + generated `PKGBUILD`) and the shared `install-files.sh` ownership map for Tom core packages, platform packages, dependency-only platform profile meta packages and kernel/driver/firmware meta packages.

```bash
bin/tom-package-render --check
bash packages/install-files.sh tom-settings /tmp/pkgroot
bin/tom-repo-build ...    # signed pacman repository
bin/tom-mirror-build ...  # offline per-architecture mirror
```

Package ownership covers every shipped asset exactly once or lists it as dev-only in `dev-only.list`. See [`../docs/architecture.md`](../docs/architecture.md) for architecture and release flow.
