# Catalog test fixtures

Sample catalog entries and package payloads used only by `testbed/scenarios/s0-catalog.sh`. Not part of the shipped catalog (`catalog/index.json`).

- `index.json` — two sample apps (`inkscape`, `thunderbird`) with package-owned desktop entries.
- `payloads/<package>/...` — files the mock package backend copies into a temporary target root on install and removes on uninstall.
