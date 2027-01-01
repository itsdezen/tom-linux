# Tom testbed

Hermetic QEMU test environment with no network during tests. On Arch Linux x86_64, prepare the host with `testbed/bin/tom-setup-env --all`, source `../.tom-env/activate.sh`, then run `testbed/bin/tom-testbed doctor`.

## Usage

```bash
testbed/bin/tom-setup-env --all        # host tools, firmware, pinned cache
testbed/bin/tom-testbed doctor         # check tools, firmware, disk space
testbed/bin/tom-testbed fetch-smoke-x86
testbed/bin/tom-testbed smoke-x86      # cached Alpine x86_64 offline boot (TCG)
testbed/bin/tom-testbed fetch-smoke
testbed/bin/tom-testbed smoke          # cached Alpine aarch64 offline boot (HVF/macOS)
testbed/bin/tom-build-preview          # build the Alpine Tom Preview ISO
testbed/bin/tom-testbed play           # visible preview VM
testbed/bin/tom-testbed run preview    # headless preview wizard/install/reboot check
testbed/bin/tom-testbed run fast       # static/unit/fixture suite
testbed/bin/tom-testbed list
testbed/bin/tom-testbed clean
```

## Layout

- `bin/tom-testbed` — entry point.
- `lib/` — shared helpers and fixture runners.
- `bin/tom-build-arch-iso`, `bin/tom-build-preview` — image builders.
- `scenarios/` — closed test scenarios (`s0-*` fast suites, `s1-preview`, `t*` integration skeletons).
- `fixtures/` — test-only fixtures and mock catalog; never shipped in production data.
- `cache/` — checksum-pinned downloaded inputs (gitignored).
- `runs/<timestamp>/` — serial logs and per-run artifacts (gitignored).

Environment overrides: `TOM_TESTBED_CACHE`, `TOM_TESTBED_RUNS`, `TOM_TESTBED_KEEP=1`, `TOM_PLAY_DISK_SIZE`, `TOM_SMOKE_X86_TIMEOUT`, `TOM_SMOKE_X86_FETCH_TIMEOUT`, `TOM_QEMU_X86_64`, `TOM_QML_PYTHON`.

Tests never use the network, never modify the host, and keep all runtime output under `testbed/runs/`. Cache inputs are checksum-pinned against their manifest/sidecar.
