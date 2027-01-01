# macOS-side Tom installer flow

`bin/tom-macos-installer` (`lib/tom/macos_installer.py`, installed by `tom-boot`) is the Apple Silicon entry point from macOS.

1. Detect an Apple Silicon macOS host (Darwin arm64, model/chip/version/HVF); Intel and non-Apple hosts fail clearly. `--fixture`/`--fixture-host FILE` provide deterministic fixtures for tests.
2. Resolve the Tom aarch64 input: explicit `--iso FILE` (verified via `--sha256`/sidecar), cached ISO under `~/Library/Caches/tom/`, `--fetch-url URL --sha256 DIGEST`, or synthetic `--fixture` input.
3. Choose target: `vm`, `disk-image` or `usb`.
4. Plan by default (deterministic text or `--json`); write only with explicit `--execute --disk PATH`.
5. Hand off to Linux-side tools: embed `tom-root-build` (`--platform aarch64-apple`), `tom-installer` and optional `tom-iso-build` commands.

## Safety

- **vm** — plans/creates a sparse VM disk and EDK2 vars for offline HVF `qemu-system-aarch64 -M virt`; install inside the VM with the terminal installer.
- **disk-image** — writes an image only behind `--execute --disk PATH`; refuses existing paths without `--force` and `/dev/*` paths.
- **usb** — requires an explicit whole `/dev/diskN`, external/removable and not the macOS system disk; plan shows `diskutil unmountDisk force` + `dd`/`asr`; execution requires root and refuses fixture input.
- No plaintext password option exists; account/LUKS secrets are entered inside the Linux installer.

```bash
bin/tom-macos-installer --target vm --iso testbed/cache/tom-arch-aarch64.iso --json
bin/tom-macos-installer --fixture --target disk-image --disk "$PWD/build/tom-fixture.img" --plan --json
bin/tom-macos-installer --target usb --disk /dev/disk9 --iso testbed/cache/tom-arch-aarch64.iso --execute
```

Fixture and safety coverage: `s0-macos-installer`. Real Apple Silicon boot-chain support remains hardware-gated; see `docs/status.md`.
