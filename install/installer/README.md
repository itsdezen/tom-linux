# Tom terminal installer

The Arch-based install ISO boots into `tom-installer` on tty1 through `kmscon` (`tom-installer.service`); the same command runs from the repository as `bin/tom-installer`.

## Flow

1. Choose language and workspace mode (`letters` default or `numbers`). Language choices match Settings/Welcome (69 equal languages, English default); installer text uses the chosen catalog with English fallback. Region locale and time zone are separate from the display language: region Vietnam seeds Telex without a module and keeps English (US) as the default keyboard.
2. Defaults: Firefox, foot, Inter + Fantasque Nerd Font, zsh, recommended profile and the fixed default desktop with Super in Command position. Alternate config values/flags remain accepted for automation.
3. Disk encryption is LUKS2 (optional TPM2 PIN); the desktop opens without a second password (autologin, configurable). GPT has an ESP plus Btrfs root with `@`, `@home`, `@snapshots`, `@log` (`compress=zstd:3,noatime`). Install disks must be at least 8 GB; internal disks sort before removable/USB disks.
4. Select disk, account, passphrase, confirm erase (default No). Validation loops on mistakes; confirmation happens only after the medium/root archive check. The root archive check shows progress and caches successful verification. Installation validates the offline mirror, assembles the root with `tom-root-build`, copies it, builds systemd-boot/UKI or Limine images and writes `/etc/tom/install.json` without secrets.

## Screen and keys

The TUI uses the full terminal (80x24 minimum) with the Tom mark, centered questions, `gum`-styled lists/tables when available and an internal renderer fallback; monochrome/`NO_COLOR` works. Keys: Enter continues, arrows/Page/Home/End move, Left/Right choose confirmations, Space marks multi-selects, Esc goes back preserving answers, Ctrl+C cancels without changing the disk. A final summary table allows changing answers without re-answering all; then verification, erase confirmation and progress screens run. Without an interactive terminal or with `TERM=dumb`/`TOM_INSTALLER_TUI=0`, the same questions run line by line.

`tom-installer-console` starts `kmscon` with Tom's monospace font and palette.

## Choices

Interactive questions: language and workspace mode. Fixed defaults or automation flags cover browser (`firefox`), terminal (`foot`), font, shell (`zsh|bash|fish`), tool presets, CJK fonts module (`--cjk-fonts`), region locale, time zone, keymap, Super position (`alt|win`), and style id. Only chosen packages install; unsupported options are shown unavailable and refused. Choices write mime/terminal defaults, `/etc/skel` config and `/etc/tom/install.json`. Fcitx5 and Telex are base packages, never an installer module.

## Non-interactive use

`--config FILE` reads JSON matching `install-config.schema.json` (see `install-config.example.json`):

```bash
bin/tom-installer --config install-config.json --plan     # JSON plan, no writes
bin/tom-installer --config install-config.json --execute  # real install, root only
```

`--plan` validates profile, mirror, options and prints the deterministic plan. `--execute` reads passphrase from `luks_passphrase_file` or a prompt; failures unmount and close the LUKS mapping. On the live ISO, `base_tar: null` and the default mirror use the root/packages on the medium; the live system lives in `install/live` and builds with `bin/tom-live-build`.
