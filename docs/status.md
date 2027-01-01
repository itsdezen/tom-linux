# Tom project status

_Current snapshot._

## Release state

- Version: `0.1.0-dev` prerelease; packages `0.1.0dev-1`; tag `v0.1.0-dev`.
- Signed package repository and website hosted at `https://tom.dezen.me`; x86_64 ISO published as split GitHub Release assets and streamed at `/iso/tom-x86_64`.
- Build/signing key and private material stay outside the repository.

## Verification

- Fast fixture/unit suite covers static, hardware, installer, modules/catalog, settings/shell, i18n, packaging and release behavior.
- Final x86_64 ISO root configuration and live signed repository were verified; full encrypted install through Ventoy is still pending a host/VM run.

## Open items

- Installer medium check: add progress/cache for root archive hashing.
- Complete a full offline encrypted install from Ventoy on real hardware/VM.
- CI/CD automatic deploy: configure Cloudflare API token and GitHub secrets/vars, verify manual workflow, then enable push/tag triggers.
- Post-release hardware validation: bare-metal x86_64, Apple Silicon, Wi-Fi/Bluetooth/GPU/audio/suspend/lid/touchpad, TPM2/PIN and Secure Boot.
- Update Settings channel wording in the next package build.
