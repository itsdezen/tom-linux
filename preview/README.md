# Tom Preview source

Early bootable preview UI and installer for the interactive trial (`testbed/bin/tom-testbed play`). The preview is Alpine-derived and separate from the final Arch desktop.

- `main.go` — framebuffer output (`/dev/fb0`), USB HID input (`/dev/input/event*`), serial markers (`TOM_PREVIEW: ...`).
- `ui.go`, `font.go` — boot splash, installer wizard screens, installed preview shell and bitmap font renderer.
- `install.go` — disk detection, GPT writer, FAT ESP payload writer, config recording and loader.
- `init.sh` — initramfs init for live and installed modes.
- `logo.png` — copy of the selected Tom mark preview.

Built for `linux/arm64` (static, no external Go modules) by `testbed/bin/tom-build-preview` into gitignored `testbed/cache/`; `testbed/bin/tom-testbed run preview` drives the full wizard, install, reboot and installed shell via QMP.
