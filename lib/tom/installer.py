#!/usr/bin/env python3
"""Tom terminal installer: profile selection, LUKS2+Btrfs planning and install.

The installer is usable from the live Tom ISO (terminal/kmscon) and from the
hermetic testbed. It validates a JSON install configuration (or prompts for the
interactive choices), resolves the offline installer profile, checks the
offline mirror, and produces a deterministic install plan covering:

  * disk preparation: GPT ESP + LUKS2 (optional) + Btrfs @/@home/@snapshots/@log
  * Tom root assembly through bin/tom-root-build (M3a) with the offline mirror
  * copying the assembled root onto the mounted target
  * boot image generation (mkinitcpio UKI or kernel + initramfs for Limine)
  * UEFI boot loader installation at the ESP fallback path (EFI/BOOT/BOOT*.EFI)
  * a sanitized /etc/tom/install.json manifest without password hashes
  * unmounting the target and closing LUKS2, also after a failed install

On the live ISO the bundled root archive and mirror are the defaults.

`--plan`/`--dry-run` prints the plan as JSON and never writes or executes
anything. `--execute` performs the plan (requires root and real tools). There
is no network access. A login password is only accepted as a hash; the LUKS2
passphrase is passed to cryptsetup on standard input and never written.

The TPM2 can unlock the disk too, when `luks.unlock` asks for it: `tpm2-pin`
with a short PIN, or `tpm2` without any question. The passphrase always works
as well, so a new board or firmware setting cannot lock anybody out.
"""

import argparse
import getpass
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import traceback
import uuid as uuidlib
import zoneinfo
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import boot_chain  # noqa: E402
import choices  # noqa: E402
import i18n  # noqa: E402
import installer_profile  # noqa: E402
import preflight  # noqa: E402
import repo_builder  # noqa: E402
import root_build  # noqa: E402
import target_chroot  # noqa: E402
from choices import Option  # noqa: E402

FORMAT = 1
KIND_PLAN = "tom-install-plan"
KIND_MANIFEST = "tom-arch-install"
CONFIG_KEYS = {
    "format", "platform", "image_profile", "profile", "modules", "boot",
    "encrypt", "autologin", "disk", "mountpoint", "root_staging", "hostname", "user",
    "full_name", "password_hash_file", "timezone", "locale", "keymap",
    "xkb_layout", "xkb_variant",
    "root_uuid", "esp_uuid", "luks_uuid", "base_tar", "mirror",
    "packages_mode", "luks", "btrfs", "luks_passphrase_file",
    "luks_tpm2_pin_file", "language", "super_position", "style", "workspace",
    "browser", "terminal", "font", *choices.MODULES, "advanced",
}
# Part of the configuration as it is; the shell and its tools are in "advanced".
CHOICE_KEYS = ("language", "super_position", "style", "workspace", "browser", "terminal", "font", *choices.MODULES)
# Console keymaps that systemd's kbd-model-map also has a desktop layout for.
KEYMAPS = (
    ("us", "English (US)"), ("uk", "English (UK)"), ("us-acentos", "English (US, international)"),
    ("dvorak", "English (Dvorak)"), ("by", "Беларуская"), ("bg_bds-utf8", "Български"), ("cz-lat2", "Čeština"),
    ("dk-latin1", "Dansk"), ("de-latin1", "Deutsch"), ("sg-latin1", "Deutsch (Schweiz)"), ("et", "Eesti"),
    ("es", "Español"), ("la-latin1", "Español (Latinoamérica)"), ("fr-latin1", "Français"),
    ("be-latin1", "Français / Nederlands (België)"), ("cf", "Français (Canada)"), ("fr_CH-latin1", "Français (Suisse)"),
    ("ie", "Gaeilge"), ("croat", "Hrvatski"), ("is-latin1", "Íslenska"), ("it", "Italiano"), ("lv", "Latviešu"),
    ("lt", "Lietuvių"), ("hu", "Magyar"), ("mk-utf", "Македонски"), ("nl", "Nederlands"), ("no", "Norsk"),
    ("pl2", "Polski"), ("pt-latin1", "Português"), ("br-abnt2", "Português (Brasil)"), ("ro", "Română"),
    ("ru", "Русский"), ("sk-qwertz", "Slovenčina"), ("slovene", "Slovenščina"), ("sr-latin", "Srpski"),
    ("fi", "Suomi"), ("sv-latin1", "Svenska"), ("trq", "Türkçe"), ("ua-utf", "Українська"), ("gr", "Ελληνικά"),
    ("il", "עברית"), ("ge", "ქართული"), ("kazakh", "Қазақша"), ("jp106", "日本語"),
)
BTRFS_SUBVOLUMES = ("@", "@home", "@snapshots", "@log")
BTRFS_COMPRESS = "zstd:3"
BTRFS_MOUNT_OPTIONS = f"compress={BTRFS_COMPRESS},noatime"
MBR_MOUNT_OPTIONS = "fmask=0137,dmask=0027"
DEVICE_RE = re.compile(r"^/dev/[A-Za-z0-9._/-]+$")
LUKS_CIPHER_RE = re.compile(r"^[A-Za-z0-9._-]+$")
PBKDFS = ("argon2id", "argon2i", "pbkdf2")
# Installer names for cryptsetup ciphers; the XTS key is twice the AES key.
LUKS_CIPHERS = {"aes-256-xts": ("aes-xts-plain64", "512")}
MAPPER_NAME = "cryptroot"
UNLOCK_MODES = ("passphrase", "tpm2-pin", "tpm2")
# PCR 7 holds the Secure Boot policy. It is the same on the install medium and on
# the disk, and kernel or boot loader upgrades do not change it. But a system started
# from a UKI extends it (systemd-pcrosseparator.service) before it unlocks the disk, so
# the value of the install medium cannot match there: only the PIN protects those.
TPM2_PCRS = {"limine": "7", "systemd-boot": ""}
TPM2_PIN_MIN = 4
# A smaller disk would be erased and then run full during the installation.
MIN_DISK_BYTES = 8 * 10**9
# Linux lists only TPM 2.0 devices here.
TPM2_CLASS = Path("/sys/class/tpmrm")
# Full-screen install progress sink while execute_plan runs (None otherwise).
_PROGRESS_SINK = None
# Private install log while the full-screen progress screen is active.
INSTALL_LOG = "/var/log/tom-installer.log"
INSTALL_LOG_TAIL = 20
_CAPTURE = None


def set_progress_sink(sink):
    global _PROGRESS_SINK
    previous = _PROGRESS_SINK
    _PROGRESS_SINK = sink
    return previous


def report_progress(event, **values):
    sink = _PROGRESS_SINK
    if sink is not None:
        try:
            sink(event, **values)
        except Exception:
            pass


def install_log_path():
    return Path(os.environ.get("TOM_INSTALLER_LOG") or INSTALL_LOG)


class _InstallCapture:
    """Private log for quiet install steps; secrets are scrubbed as it grows."""

    def __init__(self, path, secrets=()):
        self.path = Path(path)
        flags = os.O_RDWR | os.O_CREAT | os.O_TRUNC
        if hasattr(os, "O_NOFOLLOW"):
            flags |= os.O_NOFOLLOW
        self.fd = os.open(self.path, flags, 0o600)
        try:
            os.fchmod(self.fd, 0o600)
        except OSError:
            pass
        values = {secret.encode("utf-8", "replace") for secret in secrets if secret}
        self.secrets = sorted(values, key=len, reverse=True)

    def stream(self):
        return self.fd

    def write(self, text):
        data = text.encode("utf-8", "replace")
        while data:
            data = data[os.write(self.fd, data):]

    def _scrub(self, data):
        for secret in self.secrets:
            data = data.replace(secret, b"*" * len(secret))
        return data

    def scrub(self, text):
        return self._scrub(text.encode("utf-8", "replace")).decode("utf-8", "replace")

    def redact(self):
        if not self.secrets:
            return
        end = os.lseek(self.fd, 0, os.SEEK_CUR)
        if end <= 0:
            return
        data = os.pread(self.fd, end, 0)
        cleaned = self._scrub(data)
        if cleaned != data:
            os.pwrite(self.fd, cleaned, 0)

    def tail(self, count=INSTALL_LOG_TAIL):
        self.redact()
        end = os.lseek(self.fd, 0, os.SEEK_CUR)
        text = os.pread(self.fd, end, 0).decode("utf-8", "replace") if end > 0 else ""
        return text.splitlines()[-count:] if count else text.splitlines()

    def info(self, step, error):
        return {"step": step or "", "path": str(self.path), "tail": self.tail(), "error": error}

    def close(self):
        if self.fd is not None:
            try:
                self.redact()
            finally:
                os.close(self.fd)
                self.fd = None


def open_install_capture(passphrase=None, pin=None):
    path = install_log_path()
    try:
        return _InstallCapture(path, secrets=(passphrase, pin))
    except OSError as exc:
        override = os.environ.get("TOM_INSTALLER_LOG")
        if override or path != Path(INSTALL_LOG):
            raise InstallerError(f"cannot write the install log {path}: {exc}") from exc
        fallback = Path(tempfile.gettempdir()) / path.name
        try:
            return _InstallCapture(fallback, secrets=(passphrase, pin))
        except OSError:
            raise InstallerError(f"cannot write the install log {path}: {exc}") from exc


def command_output():
    capture = _CAPTURE
    return capture.stream() if capture is not None else None


def redact_capture():
    capture = _CAPTURE
    if capture is not None:
        capture.redact()


class InstallerError(Exception):
    pass


def repo_root():
    return Path(__file__).resolve().parents[2]


ROOT_ARCHIVE_NAMES = ("root.tar.xz", "root.tar.gz")


def bundled_root():
    """The live ISO's prebuilt root: /tom/root next to this /tom/installer.

    New media carry root.tar.xz; root.tar.gz is still read from older ISOs.
    """
    directory = repo_root().parent / "root"
    manifest = directory / "image-build.json"
    if not manifest.is_file():
        return None
    for name in ROOT_ARCHIVE_NAMES:
        archive = directory / name
        if archive.is_file():
            return archive, manifest
    return None


def apply_bundled_defaults(cfg):
    """Default to what the live ISO carries, so an install matches its image."""
    bundle = bundled_root()
    if bundle is None:
        return cfg
    archive, manifest_path = bundle
    try:
        image = json.loads(manifest_path.read_text(encoding="utf-8"))
        defaults = {key: image[source] for key, source in (
            ("platform", "platform"), ("image_profile", "image_profile"), ("boot", "boot_backend"),
        )}
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise InstallerError(f"cannot read the bundled root manifest {manifest_path}: {exc}")
    cfg.update(defaults, base_tar=str(archive), mirror=str(archive.parents[1] / "mirror"))
    return cfg


VERIFY_CHUNK_SIZE = 1 << 20
VERIFY_CACHE_VERSION = 1


def verify_cache_directory():
    """Where a successful medium verification is remembered between retries."""
    override = os.environ.get("TOM_INSTALLER_CACHE_DIR")
    if override:
        candidate = Path(override)
    elif os.environ.get("TMPDIR"):
        candidate = Path(os.environ["TMPDIR"]) / f"tom-installer-cache-{os.geteuid()}"
    elif os.environ.get("XDG_RUNTIME_DIR"):
        candidate = Path(os.environ["XDG_RUNTIME_DIR"]) / "tom-installer"
    elif os.geteuid() == 0:
        candidate = Path("/run/tom/installer")
    else:
        candidate = Path(tempfile.gettempdir()) / f"tom-installer-cache-{os.geteuid()}"
    try:
        if candidate.is_symlink():
            return None
        candidate.mkdir(parents=True, mode=0o700, exist_ok=True)
        info = candidate.stat()
        if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o022:
            return None
        return candidate
    except OSError:
        return None


def verify_cache_key(archive, checksums, expected):
    text = "\0".join((str(archive.resolve()), str(checksums.resolve()), expected))
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def verify_identity(archive, checksums, expected, info):
    return {
        "version": VERIFY_CACHE_VERSION,
        "path": str(archive.resolve()),
        "checksums": str(checksums.resolve()),
        "sha256": expected,
        "size": info.st_size,
        "mtime_ns": info.st_mtime_ns,
        "ctime_ns": info.st_ctime_ns,
        "ino": info.st_ino,
        "dev": info.st_dev,
    }


def cached_verification(path, identity):
    try:
        saved = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError, TypeError):
        return False
    if not isinstance(saved, dict) or saved.get("version") != VERIFY_CACHE_VERSION:
        return False
    return all(saved.get(key) == value for key, value in identity.items())


def save_cached_verification(path, identity):
    temp_path = None
    try:
        with tempfile.NamedTemporaryFile(
                "w", encoding="utf-8", dir=path.parent, prefix=".verify-", delete=False) as handle:
            temp_path = Path(handle.name)
            handle.write(json.dumps(identity, indent=2, sort_keys=True) + "\n")
        os.replace(temp_path, path)
        temp_path = None
    except OSError:
        pass
    finally:
        if temp_path is not None:
            try:
                temp_path.unlink()
            except OSError:
                pass


def verify_bundled_root(base_tar, progress=None):
    """Check the bundled root against the ISO checksums before a disk is erased.

    `progress(done, total)` is called as the archive is read and may raise to
    cancel. A successful check is cached by checksum, path, size and times, so a
    retry skips hashing while any change to the medium checks it again."""
    bundle = bundled_root()
    if bundle is None or base_tar is None or Path(base_tar) != bundle[0]:
        return
    archive = bundle[0]
    checksums = archive.parents[1] / "checksums.sha256"
    try:
        listed = {}
        for line in checksums.read_text(encoding="utf-8").splitlines():
            if len(line) >= 66:
                listed[line[66:]] = line[:64]
        expected = listed.get(f"tom/root/{archive.name}")
        initial = archive.stat()
    except OSError as exc:
        raise InstallerError(f"cannot read the install medium: {exc}")
    identity = verify_identity(archive, checksums, expected, initial)
    cache = None
    if expected:
        directory = verify_cache_directory()
        if directory is not None:
            cache = directory / ("verify-" + verify_cache_key(archive, checksums, expected) + ".json")
            if cached_verification(cache, identity):
                if progress:
                    progress(0, initial.st_size)
                    progress(initial.st_size, initial.st_size)
                return
    digest = hashlib.sha256()
    total = initial.st_size
    try:
        with open(archive, "rb") as handle:
            before = os.fstat(handle.fileno())
            total = before.st_size
            if progress:
                progress(0, total)
            done = 0
            while chunk := handle.read(VERIFY_CHUNK_SIZE):
                digest.update(chunk)
                done += len(chunk)
                if progress:
                    progress(done, total)
            after = os.fstat(handle.fileno())
    except OSError as exc:
        raise InstallerError(f"cannot read the install medium: {exc}")
    if (before.st_size, before.st_mtime_ns, before.st_ctime_ns, before.st_ino, before.st_dev) != (
            after.st_size, after.st_mtime_ns, after.st_ctime_ns, after.st_ino, after.st_dev):
        raise InstallerError("the install medium changed while it was being checked")
    if expected != digest.hexdigest():
        raise InstallerError("the root image on the install medium is damaged (checksum mismatch)")
    if cache is not None:
        save_cached_verification(cache, verify_identity(archive, checksums, expected, after))


def choice_table():
    try:
        return choices.load(repo_root())
    except choices.ChoiceError as exc:
        raise InstallerError(str(exc))


def default_config(platform="aarch64"):
    chosen = choices.defaults(choice_table())
    return {
        "format": FORMAT,
        "platform": platform,
        "image_profile": "desktop",
        "profile": "recommended",
        "modules": [],
        "boot": "systemd-boot",
        "encrypt": True,
        "autologin": None,
        "disk": "/dev/vda",
        "mountpoint": "/mnt/tom",
        "root_staging": None,
        "hostname": "tom",
        "user": "tom",
        "full_name": "Tom User",
        "password_hash_file": None,
        "timezone": "UTC",
        "locale": "en_US.UTF-8",
        "keymap": "us",
        "xkb_layout": None,
        "xkb_variant": None,
        **{key: chosen[key] for key in CHOICE_KEYS},
        "advanced": {"shell": chosen["shell"], "tools": chosen["tools"], "preset": chosen["preset"]},
        "root_uuid": None,
        "esp_uuid": None,
        "luks_uuid": None,
        "base_tar": None,
        "mirror": "/tom/mirror",
        "packages_mode": "pacman",
        "luks_passphrase_file": None,
        "luks_tpm2_pin_file": None,
        "luks": {"type": "luks2", "cipher": "aes-256-xts", "pbkdf": "argon2id", "unlock": "passphrase"},
        "btrfs": {"compress": BTRFS_COMPRESS, "subvolumes": list(BTRFS_SUBVOLUMES)},
    }


def load_config_file(path):
    path = Path(path)
    if not path.is_file():
        raise InstallerError(f"install config not found: {path}")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise InstallerError(f"cannot parse install config {path}: {exc}")
    if not isinstance(data, dict):
        raise InstallerError("install config must be a JSON object")
    unknown = sorted(set(data) - CONFIG_KEYS)
    if unknown:
        raise InstallerError("unknown install config key(s): " + ", ".join(unknown))
    if data.get("format") != FORMAT:
        raise InstallerError("install config format must be 1")
    return data


def advanced_with_preset(cfg, advanced):
    """Merge an advanced configuration object, expanding a preset when no explicit list is given."""
    merged = {**cfg.get("advanced", {}), **advanced}
    if "preset" in advanced and "tools" not in advanced:
        table = choice_table()
        shell = merged.get("shell", "zsh")
        try:
            merged["tools"] = choices.preset_tools(table, advanced["preset"], shell)
        except choices.ChoiceError:
            merged["tools"] = []
    cfg["advanced"] = merged


def merge_config(cfg, loaded):
    """Merge a configuration file into the defaults; nested objects update in place."""
    for key, value in loaded.items():
        if key in ("luks", "btrfs") and isinstance(value, dict):
            cfg.setdefault(key, {}).update(value)
        elif key == "advanced" and isinstance(value, dict):
            advanced_with_preset(cfg, value)
        elif key != "base_tar" or value is not None:  # null: the bundled root, if any
            cfg[key] = value


def prompt_value(prompt, default=None):
    sys.stderr.write(prompt)
    sys.stderr.flush()
    try:
        line = sys.stdin.readline()
    except EOFError:
        line = ""
    if line == "":
        raise InstallerError(f"interactive input required: {prompt.strip()}")
    answer = line.strip()
    return answer if answer else (default if default is not None else "")


# Texts added after the first installed image; an older catalog still shows
# the TUI in English instead of raw keys when only the tom-boot runtime is
# updated. The shipped i18n catalogs are the normal source.
FALLBACK_TEXTS = {
    "installer.tui.welcome.tagline": "A quiet, minimal desktop, complete when needed.",
    "installer.tui.welcome.action": "Install Tom",
    "installer.tui.key.install": "Enter install",
    "installer.tui.tip.prefix": "Tip: {tip}",
    "installer.tui.tip.search": "Super+Space opens search and apps.",
    "installer.tui.tip.updates": "Tom updates through snapshots; you can go back.",
    "installer.tui.tip.apps": "Add apps and modules from Install Software.",
    "installer.tui.tip.shortcuts": "Press Super+/ for the shortcut sheet.",
    "installer.tui.tip.welcome": "Welcome opens at first login for language, time and keyboard.",
    "installer.tui.tip.keep_open": "Keep the computer on while Tom is installed.",
    "installer.tui.install.title": "Installing Tom…",
    "installer.tui.install.starting": "Getting ready…",
    "installer.tui.install.done": "Tom is installed.",
    "installer.tui.install.progress": "{done} of {total} ({percent}%)",
    "installer.tui.install.details": "Details: Ctrl+Alt+F2, /var/log/tom-installer.log",
    "installer.tui.install.step.prepare-disk": "Preparing the disk…",
    "installer.tui.install.step.enroll-tpm2": "Enrolling the TPM2 key…",
    "installer.tui.install.step.install-root": "Assembling the system…",
    "installer.tui.install.step.copy-root": "Copying Tom to the disk…",
    "installer.tui.install.step.boot-images": "Building the boot images…",
    "installer.tui.install.step.install-bootloader": "Installing the boot loader…",
    "installer.tui.install.step.write-manifest": "Writing the installation record…",
    "installer.tui.install.step.close-disk": "Finishing up…",
    "installer.tui.failure.title": "Installation failed",
    "installer.tui.failure.step": "Failed step: {step}",
    "installer.tui.failure.log": "Log: {path}",
    "installer.tui.failure.tail": "Last log lines:",
    "installer.tui.failure.hint": "Switch to the second console with Ctrl+Alt+F2 for a root shell.",
}


def tr(key, **values):
    try:
        return i18n.translate(key, values)[0]
    except i18n.I18nError:
        template = FALLBACK_TEXTS.get(key)
        if template is not None:
            try:
                return i18n.format_text(template, values)
            except i18n.I18nError:
                return template
        return key


def say(text):
    sys.stderr.write(text + "\n")
    sys.stderr.flush()


def ask(prompt, read, default=None):
    """Ask until `read` accepts the answer; it raises InstallerError otherwise.

    A mistake at a terminal is asked again, because starting over would lose the
    other answers. Without a terminal it is an error. Where there is a default,
    the end of the input stands for the Enter key.
    """
    while True:
        try:
            answer = prompt_value(prompt, default)
        except InstallerError:
            if default is None:
                raise
            say("")
            return read(default)
        try:
            return read(answer)
        except InstallerError as exc:
            if not sys.stdin.isatty():
                raise
            say(str(exc))


def prompt_yes_no(prompt, default=True, optional=False):
    def read(answer):
        answer = answer.lower()
        if not answer:
            return default
        if answer in ("y", "yes"):
            return True
        if answer in ("n", "no"):
            return False
        raise InstallerError(tr("installer.error.yes_no", answer=answer))

    return ask(f"{prompt} {tr('installer.yes_no.yes' if default else 'installer.yes_no.no')}: ", read,
               "" if optional else None)


def list_options(options):
    """Number the options; what cannot be chosen says why in its own line."""
    for index, option in enumerate(options, start=1):
        say(f"    {index}) {option.text}" + (f" - {option.reason}" if option.reason else ""))


def usable_option(option):
    if option.reason:
        raise InstallerError(tr("installer.error.choice_disabled", name=option.text, reason=option.reason))
    return option.id


def choose(title, options, default, free=None):
    """Ask for one of the options by number, id or name; Enter takes the default.

    `free` reads any other answer, for lists that show only the likely ones.
    """
    say(title)
    list_options(options)

    def read(answer):
        for index, option in enumerate(options, start=1):
            if answer.lower() in (str(index), option.id.lower(), option.text.split(" - ")[0].lower()):
                return usable_option(option)
        if free is not None:
            return free(answer)
        raise InstallerError(tr("installer.error.choice", answer=answer))

    shown = next((option.text for option in options if option.id == default), default)
    return ask(tr("installer.prompt.choice", default=shown.split(" - ")[0]),
               read, default)


def read_timezone(answer):
    """A time zone by its name, or by a part of it that only one has."""
    zones = sorted(zoneinfo.available_timezones())
    if not zones or answer in zones:
        return answer
    wanted = answer.lower().replace(" ", "_")
    found = zones if answer == "?" else [zone for zone in zones if wanted in zone.lower()]
    exact = [zone for zone in found if zone.lower().split("/")[-1] == wanted or zone.lower() == wanted]
    if len(found) == 1 or len(exact) == 1:
        return (exact if len(exact) == 1 else found)[0]
    raise InstallerError(", ".join(found) if found else tr("installer.error.timezone", answer=answer))


def read_locale(answer):
    if not root_build.LOCALE_RE.match(answer) or "." not in answer:
        raise InstallerError(tr("installer.error.locale", answer=answer))
    return answer


def read_keymap(answer):
    known = Path("/usr/share/kbd/keymaps")
    if not root_build.KEYMAP_RE.match(answer) or (
            known.is_dir() and not any(known.glob(f"**/{answer}.map*"))):
        raise InstallerError(tr("installer.error.keymap", answer=answer))
    return answer


def mirror_packages(cfg):
    """The names in the offline mirror, or None if it cannot be read yet."""
    try:
        return root_build.resolve_repository({"mirror": cfg["mirror"], "platform": cfg["platform"]})[1]
    except root_build.RootBuildError:
        return None  # normalize_and_validate reports it.


def language_options():
    """The same list as Settings and Welcome; the installer text uses the chosen catalog with English fallback."""
    return [
        Option(item["id"], f"{item['name']} - {item['detail']}" if item["detail"] != item["name"] else item["name"])
        for item in choices.LANGUAGES["options"]
    ]


def locale_options():
    path = repo_root() / "config/i18n/regions.json"
    try:
        regions = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise InstallerError(f"cannot read {path}: {exc}")
    seen, options = set(), []
    for key, entry in sorted(regions.items(), key=lambda item: (item[0] != "en-US", item[0])):
        if entry["locale"] in seen:
            continue
        seen.add(entry["locale"])
        options.append(Option(entry["locale"], f"{entry['locale']} - {entry['name']}"))
    return options


def timezone_options():
    return [Option(zone, zone) for zone in sorted(zoneinfo.available_timezones(), key=lambda zone: (zone != "UTC", zone))]


def keymap_options():
    """The common keyboards, then every other PC keymap that this system has."""
    base = Path("/usr/share/kbd/keymaps")
    known = {path.name.split(".map")[0] for path in base.glob("i386/*/*.map*") if path.parent.name != "include"}
    common = [Option(name, f"{text} - {name}") for name, text in KEYMAPS if not known or name in known]
    return common + [Option(name, name) for name in sorted(known - dict(KEYMAPS).keys())]


def super_options():
    return [Option(name, f"{label} - {tr('installer.super_position.' + name)}")
            for name, label in (("alt", "Alt"), ("win", "Win"))]


def style_options():
    return [Option(name, f"{name.capitalize()} - {tr('installer.style.' + name)}") for name in choices.SETTINGS["style"]]


def workspace_options():
    return [Option(item["id"], item["name"]) for item in choice_table()["workspace"]["options"]]


def profile_options():
    """(options, the default)"""
    profiles = installer_profile.list_profiles(repo_root())
    default = next((profile["id"] for profile in profiles if profile.get("default")), "recommended")
    profiles = sorted(profiles, key=lambda profile: (profile["id"] != default, profile["id"]))
    return [Option(profile["id"], f"{profile['name']} - {profile['description']}")
            for profile in map(installer_profile.localized_profile, profiles)], default


class Offers:
    """What this computer and the offline mirror have of the apps, tools and modules."""

    def __init__(self, cfg):
        self.cfg = cfg
        self.platform = cfg["platform"]
        self.arch = root_build.PLATFORM_ARCH.get(self.platform)
        self.available = mirror_packages(cfg) if cfg["packages_mode"] == "pacman" else None
        self.table = choice_table()
        self.known = installer_profile.load_modules(repo_root())

    @staticmethod
    def reason(architectures):
        if architectures:
            return tr("installer.choice.other_architecture", architectures=", ".join(architectures))
        return tr("installer.choice.missing")

    def options(self, kind):
        shell = self.cfg.get("advanced", {}).get("shell", "zsh")
        if kind == choices.PRESET:
            return [Option(item["id"], tr("installer.preset." + item["id"]))
                    for item in choices.presets(self.table, shell)]
        lacking = choices.unavailable(self.table, kind, self.arch, self.available)
        options = []
        for item in self.table[kind]["options"]:
            if kind == choices.SEVERAL and not choices.shell_allowed(item, shell):
                continue
            options.append(
                Option(item["id"], item["name"], self.reason(lacking[item["id"]])) if item["id"] in lacking
                else Option(item["id"], item["name"] + (
                    f" - {tr('installer.tool.' + item['id'])}" if kind == choices.SEVERAL else "")))
        return options

    def missing(self, module):
        return self.available is not None and any(name not in self.available for name in module["packages"])

    def modules(self):
        """The modules of the Custom profile and the fonts of `choices.MODULES` too."""
        titles = {module: tr("installer.module." + kind) for kind, module in choices.MODULES.items()}
        return [
            Option(name, f"{name} - {titles.get(name, module['name'])}", "" if not self.missing(module) else self.reason([]))
            if installer_profile.module_compatible(module, platform=self.platform)
            else Option(name, f"{name} - {titles.get(name, module['name'])}", self.reason(
                [] if self.arch in module["architectures"] else module["architectures"]))
            for name, module in sorted(self.known.items())
            if module["offline"] and not module["hidden"]
        ]


def always_encrypt(cfg, supplied):
    """Whoever is asked gets LUKS2 without a question; only --no-encrypt or a
    configuration file, for tests and automation, leave it out."""
    if "encrypt" not in supplied:
        cfg["encrypt"] = True


def collect_choices(cfg, supplied):
    """Ask for the installer language and workspace mode.

    Browser, terminal, fonts, shell, tools, modules, style and Super position
    use their defaults interactively; --config and flags still set them."""
    if "language" not in supplied:
        cfg["language"] = choose(tr("installer.prompt.language"), language_options(), cfg["language"])
    os.environ["TOM_LANG"] = cfg["language"]
    if "workspace" not in supplied:
        cfg["workspace"] = choose(tr("installer.prompt.workspace"), workspace_options(), cfg["workspace"])


def choose_several(prompt, options, known=(), selected=()):
    """Any number of the options, by number or id. `known` are other ids to accept;
    the check at the end tells what is wrong with them. `selected` pre-fills the list."""
    list_options(options)

    def read(answer):
        found = []
        for word in filter(None, re.split(r"[\s,]+", answer.lower())):
            match = [usable_option(option) for index, option in enumerate(options, start=1) if word in (str(index), option.id)]
            if not match and word not in known:
                raise InstallerError(tr("installer.error.choice", answer=word))
            found += match or [word]
        return list(dict.fromkeys(found))

    default = ",".join(selected)
    return ask(prompt, read, default)


def ask_secret(kind, check):
    """Ask twice for a password, passphrase or PIN until both are the same.

    `check` raises InstallerError for one that cannot be used."""
    while True:
        first = getpass.getpass(tr(f"installer.prompt.{kind}"))
        try:
            check(first)
            if first == getpass.getpass(tr(f"installer.prompt.{kind.removesuffix('_new')}_repeat")):
                return first
            raise InstallerError(tr("installer.error.repeat"))
        except InstallerError as exc:
            if not sys.stdin.isatty():
                raise
            say(str(exc))


def check_password(value):
    if not value:
        raise InstallerError(tr("installer.error.password_empty"))


def check_tpm2_pin(value):
    if len(value) < TPM2_PIN_MIN or "\n" in value or "\0" in value:
        raise InstallerError(tr("installer.error.tpm2_pin", minimum=TPM2_PIN_MIN))


def check_passphrase(value):
    if not value or "\n" in value or "\0" in value:
        raise InstallerError(tr("installer.error.passphrase"))


def read_user(answer):
    if not root_build.USER_RE.match(answer) or answer in ("root", "nobody"):
        raise InstallerError(tr("installer.error.user", answer=answer))
    return answer


def read_disk(answer):
    # Only a person at a terminal is told so early; the rest is checked later.
    if not DEVICE_RE.match(answer) or (sys.stdin.isatty() and not Path(answer).exists()):
        raise InstallerError(tr("installer.error.disk", answer=answer))
    if sys.stdin.isatty():
        check_disk_size(answer)
    return answer


def list_disks(*paths):
    proc = subprocess.run(["lsblk", "--json", "--bytes", "-o", "PATH,SIZE,MODEL,TYPE,RO,RM,TRAN,MOUNTPOINTS", *paths],
                          stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    return json.loads(proc.stdout)["blockdevices"]


def check_disk_size(path):
    """Refuse a disk without room for Tom, before anything on it is erased."""
    try:
        size = next(int(disk["size"]) for disk in list_disks(path) if disk["path"] == path)
    except (OSError, ValueError, KeyError, TypeError, StopIteration):
        return
    if size < MIN_DISK_BYTES:
        raise InstallerError(tr("installer.error.disk_small", disk=path, size=f"{size / 1e9:.0f}",
                                minimum=f"{MIN_DISK_BYTES / 1e9:.0f}"))


def disk_options():
    """The disks that could be erased: neither read-only nor in use, which leaves out
    the install medium. The first is the default, so USB and removable disks, often
    backups, come later, and those without room for Tom at the end, disabled. Empty
    if nobody can tell."""
    try:
        devices = list_disks()

        def used(device):
            return any(device.get("mountpoints") or []) or any(used(child) for child in device.get("children") or [])

        def external(disk):
            return disk.get("tran") == "usb" or bool(disk.get("rm"))

        def small(disk):
            return int(disk["size"]) < MIN_DISK_BYTES

        return [
            Option(disk["path"], disk["path"] + " - " + ", ".join(filter(None, [
                f"{int(disk['size']) / 1e9:.0f} GB", (disk.get("model") or "").strip(),
                "USB" if disk.get("tran") == "usb" else ""])),
                tr("installer.choice.disk_small", minimum=f"{MIN_DISK_BYTES / 1e9:.0f}") if small(disk) else "")
            for disk in sorted(
                (disk for disk in devices if disk["type"] == "disk" and int(disk["size"] or 0) and not disk["ro"]
                 and not used(disk) and not disk["path"].startswith("/dev/zram") and DEVICE_RE.match(disk["path"])),
                key=lambda disk: (small(disk), external(disk)))
        ]
    except (OSError, ValueError, KeyError, TypeError):
        return []


def hash_password(password):
    """The path of a new private file with the hash of the password."""
    openssl = shutil.which("openssl")
    if not openssl:
        raise InstallerError("openssl not found to generate a password hash")
    proc = subprocess.run(
        [openssl, "passwd", "-6", "-stdin"],
        input=password + "\n", text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    if proc.returncode != 0 or not proc.stdout.strip().startswith("$"):
        raise InstallerError("openssl could not generate a password hash")
    handle = tempfile.NamedTemporaryFile(prefix="tom-install-hash-", delete=False, mode="w", encoding="utf-8")
    with handle:
        handle.write(proc.stdout.strip() + "\n")
    os.chmod(handle.name, 0o600)
    return handle.name


def tpm2_present():
    return TPM2_CLASS.is_dir() and any(TPM2_CLASS.glob("tpmrm*"))


def tpm2_offered(cfg):
    return tpm2_present() and any(Path(cfg["mirror"]).glob("*/tpm2-tss-*.pkg.tar.*"))


def complete(cfg, supplied, generate_uuids):
    """Fill in what follows from the answers."""
    # Optional modules of choices.MODULES are answers of their own in the configuration.
    for kind, module in choices.MODULES.items():
        if module in cfg["modules"] and "modules" not in supplied:
            cfg["modules"] = [name for name in cfg["modules"] if name != module]
            cfg[kind] = True
    # What the lock screen shows; `chfn` changes it.
    if "full_name" not in supplied:
        cfg["full_name"] = cfg["user"].capitalize()
    if generate_uuids:
        for key in ("root_uuid", "esp_uuid", *(["luks_uuid"] if cfg["encrypt"] else [])):
            cfg[key] = cfg.get(key) or str(uuidlib.uuid4())
    if not cfg["encrypt"]:
        cfg["luks_uuid"] = None


def full_screen():
    """Whether to ask on the whole screen: at a terminal, unless TOM_INSTALLER_TUI=0."""
    return (sys.stdin.isatty() and sys.stderr.isatty() and os.environ.get("TERM") != "dumb"
            and os.environ.get("TOM_INSTALLER_TUI") != "0"
            and Path(__file__).with_name("installer_tui.py").is_file())


def full_screen_collect(cfg, supplied, generate_uuids, this_computer, check, after=None):
    """Ask for everything, with the secrets and the consent to erase the disk."""
    import installer_tui
    try:
        return installer_tui.collect(
            sys.modules[__name__], cfg, supplied, generate_uuids, this_computer, check, after)
    except installer_tui.Cancelled:
        raise InstallerError(tr("installer.error.cancelled"))


def interactive_collect(cfg, supplied, generate_uuids=True, this_computer=False):
    """Ask line by line for what an installation needs. With `this_computer` its disks
    and TPM are looked at; a plan may be for another one."""
    say(tr("installer.title"))
    collect_choices(cfg, supplied)
    if "profile" not in supplied:
        cfg["profile"] = "recommended"
    always_encrypt(cfg, supplied)
    if cfg["encrypt"]:
        say(f"{tr('installer.tui.label.encrypt')}: {tr('installer.encryption')}")
    if (this_computer and cfg["encrypt"] and "luks_unlock" not in supplied and tpm2_offered(cfg)):
        if prompt_yes_no(tr("installer.prompt.tpm2_pin"), default=False):
            cfg["luks"]["unlock"] = "tpm2-pin"
    if "disk" not in supplied:
        disks = disk_options() if this_computer else []
        if any(not disk.reason for disk in disks):
            cfg["disk"] = choose(tr("installer.prompt.disk_choice"), disks, disks[0].id, read_disk)
        else:
            cfg["disk"] = ask(tr("installer.prompt.disk", default=cfg["disk"]), read_disk, cfg["disk"])
    if "user" not in supplied:
        cfg["user"] = ask(tr("installer.prompt.user", default=cfg["user"]), read_user, cfg["user"])
    complete(cfg, supplied, generate_uuids)
    if not cfg.get("password_hash_file") and sys.stdin.isatty():
        cfg["password_hash_file"] = hash_password(ask_secret("password", check_password))


def read_secret_file(path, what):
    try:
        return Path(path).read_text(encoding="utf-8").removesuffix("\n")
    except (OSError, UnicodeDecodeError) as exc:
        raise InstallerError(f"cannot read the {what} file {path}: {exc}")


def read_tpm2_pin(cfg, interactive):
    """TPM2 PIN for --execute, from a file or the terminal."""
    path = cfg.get("luks_tpm2_pin_file")
    if path:
        value = read_secret_file(path, "TPM2 PIN")
    elif interactive and sys.stdin.isatty():
        value = ask_secret("tpm2_pin_new", check_tpm2_pin)
    else:
        raise InstallerError("unlocking with a TPM2 PIN needs the PIN (use --luks-tpm2-pin-file)")
    check_tpm2_pin(value)
    return value


def read_passphrase(cfg, interactive):
    """LUKS2 passphrase for --execute, from a file or the terminal."""
    path = cfg.get("luks_passphrase_file")
    if path:
        value = read_secret_file(path, "LUKS2 passphrase")
    elif interactive and sys.stdin.isatty():
        value = ask_secret("passphrase", check_passphrase)
    else:
        raise InstallerError("an encrypted install needs a passphrase (use --luks-passphrase-file)")
    check_passphrase(value)
    return value


def confirm_erase(disk):
    answer = prompt_value(tr("installer.prompt.erase", disk=disk))
    if answer != disk:
        raise InstallerError("installation cancelled; no disk was changed")


def notices(info):
    """What the answers lead to without having asked for it."""
    found = [tr("installer.module_skipped", module=module, packages=", ".join(names))
             for module, names in info["resolution"]["skipped_modules"].items()]
    return found + ([tr("installer.tpm2_no_pin_warning")] if info["luks"]["unlock"] == "tpm2" else [])


def apply_overrides(cfg, args):
    supplied = set()
    for key in ("platform", "image_profile", "profile", "boot", "disk", "mountpoint",
                "root_staging", "hostname", "user", "full_name", "timezone",
                "locale", "keymap", "xkb_layout", "xkb_variant", "root_uuid", "esp_uuid", "luks_uuid",
                "mirror", "packages_mode", "luks_passphrase_file", "luks_tpm2_pin_file", *CHOICE_KEYS):
        value = getattr(args, key, None)
        if value is not None:
            cfg[key] = value
            supplied.add(key)
    for key, value in (("shell", args.shell), ("tools", args.tool)):
        if value is not None:
            cfg["advanced"] = {**cfg["advanced"], key: value}
            supplied.add(key)
    if args.tool_preset is not None:
        advanced_with_preset(cfg, {"preset": args.tool_preset})
        if args.tool is None:
            supplied.add("tools")
        supplied.add("preset")
    if args.tool is not None:
        supplied.add("preset")
    if args.module is not None:
        cfg["modules"] = list(args.module)
        supplied.add("modules")
    if args.encrypt is True:
        cfg["encrypt"] = True
        supplied.add("encrypt")
    elif args.encrypt is False:
        cfg["encrypt"] = False
        supplied.add("encrypt")
    if args.autologin is not None:
        cfg["autologin"] = args.autologin
    if args.base_tar is not None:
        cfg["base_tar"] = args.base_tar or None
        supplied.add("base_tar")
    if args.fixture_root:
        cfg["base_tar"] = None
        supplied.add("base_tar")
    if args.password_hash_file is not None:
        cfg["password_hash_file"] = args.password_hash_file or None
        supplied.add("password_hash_file")
    if args.luks_cipher is not None:
        cfg.setdefault("luks", {})["cipher"] = args.luks_cipher
    if args.luks_pbkdf is not None:
        cfg.setdefault("luks", {})["pbkdf"] = args.luks_pbkdf
    if args.luks_unlock is not None:
        cfg.setdefault("luks", {})["unlock"] = args.luks_unlock
        supplied.add("luks_unlock")
    return supplied


def validate_string(cfg, key, regex, what):
    value = cfg.get(key)
    if not isinstance(value, str) or not regex.match(value):
        raise InstallerError(f"invalid {what}: {value!r}")
    return value


def validate_path(value, what, allow_root=False):
    if not isinstance(value, str) or not value or "\x00" in value:
        raise InstallerError(f"invalid {what}: {value!r}")
    if not value.startswith("/") or ".." in Path(value).parts:
        raise InstallerError(f"{what} must be an absolute path without '..': {value!r}")
    normalized = os.path.normpath(value)
    if not allow_root and normalized == "/":
        raise InstallerError(f"refusing {what} '/': {value!r}")
    return normalized


def validate_uuid(value, what):
    if not isinstance(value, str) or not boot_chain.UUID_RE.match(value):
        raise InstallerError(f"invalid {what} UUID: {value!r}")
    return value.lower()


def read_password_state(path_value):
    if path_value in (None, ""):
        return "locked", None
    if not isinstance(path_value, str):
        raise InstallerError("password_hash_file must be a path or null")
    path = Path(path_value)
    if not path.is_file():
        raise InstallerError(f"password hash file not found: {path}")
    value = path.read_text(encoding="utf-8").strip("\n")
    if ":" in value or "\n" in value or "\r" in value:
        raise InstallerError("password hash must be a single shadow field without ':' or newlines")
    if value == "":
        return "locked", None
    if not value.startswith(("$", "!", "*")):
        raise InstallerError(
            "password hash must be a crypt hash starting with '$' or locked '!'/'*'; "
            "plaintext passwords are never accepted"
        )
    return "crypt-hash", str(path)


def normalize_and_validate(cfg):
    cfg = dict(cfg)
    if cfg.get("format") != FORMAT:
        raise InstallerError("config format must be 1")
    platform = cfg.get("platform")
    if platform not in root_build.PLATFORMS:
        raise InstallerError(f"unknown platform: {platform!r}")
    arch = root_build.PLATFORM_ARCH[platform]
    image_profile = cfg.get("image_profile")
    if image_profile not in root_build.IMAGE_PROFILES:
        raise InstallerError(f"unknown image profile: {image_profile!r}")
    profile = cfg.get("profile")
    if profile not in root_build.PROFILE_IDS:
        raise InstallerError(f"unknown installer profile: {profile!r}")
    modules = cfg.get("modules", [])
    if not isinstance(modules, list) or any(not isinstance(m, str) for m in modules):
        raise InstallerError("modules must be a string array")
    boot = cfg.get("boot")
    if boot not in boot_chain.BACKENDS:
        raise InstallerError(f"unknown boot backend: {boot!r}")
    if not isinstance(cfg.get("encrypt"), bool):
        raise InstallerError("encrypt must be a boolean")
    encrypt = cfg["encrypt"]
    disk = cfg.get("disk")
    if not isinstance(disk, str) or not DEVICE_RE.match(disk) or ".." in Path(disk).parts:
        raise InstallerError(f"invalid target disk: {disk!r} (expected /dev/...)")
    mountpoint = validate_path(cfg.get("mountpoint"), "mountpoint")
    # On the target disk: a real root does not fit in the live system's memory.
    root_staging = validate_path(
        cfg.get("root_staging") or f"{mountpoint}/.tom-install/root", "root staging path")
    if mountpoint == root_staging:
        raise InstallerError("root staging path must differ from the target mountpoint")
    hostname = validate_string(cfg, "hostname", root_build.HOSTNAME_RE, "hostname")
    user = validate_string(cfg, "user", root_build.USER_RE, "user name")
    if user in ("root", "nobody"):
        raise InstallerError(f"refusing system account as login user: {user}")
    full_name = cfg.get("full_name", "")
    if full_name is None:
        full_name = ""
    if not isinstance(full_name, str) or ":" in full_name or "\n" in full_name or "\r" in full_name:
        raise InstallerError("invalid full name")
    timezone = validate_string(cfg, "timezone", root_build.TIMEZONE_RE, "timezone")
    if ".." in timezone:
        raise InstallerError("invalid timezone")
    locale = validate_string(cfg, "locale", root_build.LOCALE_RE, "locale")
    keymap = validate_string(cfg, "keymap", root_build.KEYMAP_RE, "keymap")
    # Without a layout, the desktop gets the one that fits the keymap.
    xkb_layout, xkb_variant = cfg.get("xkb_layout") or "", cfg.get("xkb_variant") or ""
    if not isinstance(xkb_layout, str) or not isinstance(xkb_variant, str):
        raise InstallerError("xkb_layout and xkb_variant must be text")
    try:
        root_build.check_xkb(xkb_layout, xkb_variant)
    except root_build.RootBuildError as exc:
        raise InstallerError(str(exc))
    root_uuid = validate_uuid(cfg.get("root_uuid"), "root")
    esp_uuid = validate_uuid(cfg.get("esp_uuid"), "ESP")
    luks_uuid_raw = cfg.get("luks_uuid")
    if encrypt:
        luks_uuid = validate_uuid(luks_uuid_raw, "LUKS2")
    else:
        if luks_uuid_raw not in (None, ""):
            raise InstallerError("luks_uuid requires encrypt=true")
        luks_uuid = None
    packages_mode = cfg.get("packages_mode")
    if packages_mode not in root_build.PACKAGE_MODES:
        raise InstallerError(f"unknown packages mode: {packages_mode!r}")
    base_tar = cfg.get("base_tar")
    if base_tar is not None:
        if not isinstance(base_tar, str) or not base_tar or "\x00" in base_tar:
            raise InstallerError(f"invalid base_tar path: {base_tar!r}")
        if not Path(base_tar).is_file():
            raise InstallerError(f"base tarball not found: {base_tar}")
    passphrase_file = cfg.get("luks_passphrase_file")
    if passphrase_file is not None and (not isinstance(passphrase_file, str) or not passphrase_file):
        raise InstallerError("luks_passphrase_file must be a path or null")
    if passphrase_file is not None and not encrypt:
        raise InstallerError("luks_passphrase_file requires encrypt=true")
    mirror = cfg.get("mirror")
    if not isinstance(mirror, str) or not mirror:
        raise InstallerError("mirror directory is required")
    if not Path(mirror).is_dir():
        raise InstallerError(f"offline mirror directory not found: {mirror}")
    luks_cfg = cfg.get("luks") or {}
    if not isinstance(luks_cfg, dict):
        raise InstallerError("luks must be an object")
    luks_type = luks_cfg.get("type", "luks2")
    if luks_type != "luks2":
        raise InstallerError("only LUKS2 is supported (luks.type must be luks2)")
    luks_cipher = luks_cfg.get("cipher", "aes-256-xts")
    if not isinstance(luks_cipher, str) or not LUKS_CIPHER_RE.match(luks_cipher):
        raise InstallerError(f"invalid LUKS2 cipher: {luks_cipher!r}")
    luks_pbkdf = luks_cfg.get("pbkdf", "argon2id")
    if luks_pbkdf not in PBKDFS:
        raise InstallerError(f"invalid LUKS2 pbkdf: {luks_pbkdf!r} (use {', '.join(PBKDFS)})")
    luks_unlock = luks_cfg.get("unlock", "passphrase")
    if luks_unlock not in UNLOCK_MODES:
        raise InstallerError(f"invalid luks.unlock: {luks_unlock!r} (use {', '.join(UNLOCK_MODES)})")
    tpm2 = luks_unlock != "passphrase"
    if tpm2 and not encrypt:
        raise InstallerError(f"luks.unlock {luks_unlock} requires encrypt=true")
    if luks_unlock == "tpm2" and not TPM2_PCRS.get(cfg.get("boot")):
        raise InstallerError("luks.unlock tpm2 requires boot limine (use tpm2-pin with systemd-boot)")
    # The disk has just asked for a passphrase or PIN, which a second one adds little to.
    autologin = cfg.get("autologin")
    if autologin not in (None, True, False):
        raise InstallerError("autologin must be true, false or null")
    if autologin and (not encrypt or luks_unlock == "tpm2"):
        raise InstallerError("autologin requires a disk that asks for a passphrase or PIN")
    if autologin is None:
        autologin = encrypt and luks_unlock != "tpm2"
    pin_file = cfg.get("luks_tpm2_pin_file")
    if pin_file is not None and (not isinstance(pin_file, str) or not pin_file):
        raise InstallerError("luks_tpm2_pin_file must be a path or null")
    if pin_file is not None and luks_unlock != "tpm2-pin":
        raise InstallerError("luks_tpm2_pin_file requires luks.unlock tpm2-pin")
    btrfs_cfg = cfg.get("btrfs") or {}
    if not isinstance(btrfs_cfg, dict):
        raise InstallerError("btrfs must be an object")
    compress = btrfs_cfg.get("compress", BTRFS_COMPRESS)
    if compress != BTRFS_COMPRESS:
        raise InstallerError(f"btrfs.compress must be {BTRFS_COMPRESS} (matches tom-boot-chain)")
    subvolumes = btrfs_cfg.get("subvolumes", list(BTRFS_SUBVOLUMES))
    if sorted(subvolumes) != sorted(BTRFS_SUBVOLUMES):
        raise InstallerError("btrfs.subvolumes must be @, @home, @snapshots and @log")

    advanced = cfg.get("advanced")
    if not isinstance(advanced, dict) or set(advanced) - {"shell", "tools", "preset"}:
        raise InstallerError("advanced must be an object with shell, tools and preset")

    # Mirror integrity, and everything the root build will ask of it: a mirror
    # without a package must be noticed before the disk is erased.
    try:
        repo_dir, packages, signed = root_build.resolve_repository({
            "mirror": mirror, "platform": platform,
        })
        package_plan = root_build.plan_packages(
            repo_root(), packages, platform=platform, boot=boot, package_mode=packages_mode,
            profile=profile, modules=modules,
            installed=root_build.base_inventory(base_tar) if base_tar and packages_mode == "pacman" else None,
            tpm2=tpm2, choices={**{key: cfg.get(key) for key in CHOICE_KEYS}, **advanced},
        )
        root_build.verify_package_files(repo_dir, packages, package_plan["selected"])
    except root_build.RootBuildError as exc:
        raise InstallerError(str(exc))
    resolution = package_plan["resolution"]
    mirror_manifest_path = Path(mirror) / "mirror.json"
    try:
        mirror_manifest = json.loads(mirror_manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise InstallerError(f"cannot parse {mirror_manifest_path}: {exc}")
    entry = (mirror_manifest.get("repositories") or {}).get(arch) or {}

    password_kind, password_hash_file = read_password_state(cfg.get("password_hash_file"))

    return {
        "platform": platform,
        "arch": arch,
        "image_profile": image_profile,
        "profile": profile,
        "modules": list(modules),
        "boot": boot,
        "encrypt": encrypt,
        "autologin": autologin,
        "disk": disk,
        "mountpoint": mountpoint,
        "root_staging": root_staging,
        "hostname": hostname,
        "user": user,
        "full_name": full_name,
        "timezone": timezone,
        "locale": locale,
        "keymap": keymap,
        "xkb_layout": xkb_layout,
        "xkb_variant": xkb_variant,
        "root_uuid": root_uuid,
        "esp_uuid": esp_uuid,
        "luks_uuid": luks_uuid,
        "luks": {
            "type": "luks2",
            "cipher": luks_cipher,
            "pbkdf": luks_pbkdf,
            "unlock": luks_unlock,
        },
        "btrfs": {
            "compress": BTRFS_COMPRESS,
            "subvolumes": list(BTRFS_SUBVOLUMES),
        },
        "base_tar": base_tar,
        "mirror": mirror,
        "mirror_info": {
            "name": mirror_manifest.get("name"),
            "platform": platform,
            "arch": arch,
            "db_sha256": entry.get("db_sha256"),
            "files_sha256": entry.get("files_sha256"),
            "signed": bool(signed),
            "packages": len(packages),
        },
        "packages_mode": packages_mode,
        "resolution": resolution,
        "choices": package_plan["choices"],
        "package_plan": {
            **package_plan["package_set"], "selected": len(package_plan["selected"]),
        },
        "password_kind": password_kind,
        "password_hash_file": password_hash_file,
        "cfg": cfg,
    }


def partition_paths(disk):
    if disk[-1].isdigit():
        return disk + "p1", disk + "p2"
    return disk + "1", disk + "2"


def base_cmdline(encrypt, luks_uuid, root_uuid, tpm2=False):
    tokens = []
    if encrypt:
        tokens += [f"rd.luks.name={luks_uuid}=cryptroot", f"rd.luks.options={boot_chain.luks_options(tpm2)}"]
    tokens += [f"root=UUID={root_uuid}", boot_chain.root_flags(encrypt), "rw", *boot_chain.CONSOLE_TOKENS]
    return " ".join(tokens)


def boot_manifest(info):
    root_uuid = info["root_uuid"]
    esp_uuid = info["esp_uuid"]
    encrypt = info["encrypt"]
    tpm2 = info["luks"]["unlock"] != "passphrase"
    fstab = [
        f"PARTUUID={esp_uuid} /boot vfat {MBR_MOUNT_OPTIONS} 0 2",
        f"UUID={root_uuid} / btrfs subvol=@,{BTRFS_MOUNT_OPTIONS} 0 0",
        f"UUID={root_uuid} /home btrfs subvol=@home,{BTRFS_MOUNT_OPTIONS} 0 0",
        f"UUID={root_uuid} /.snapshots btrfs subvol=@snapshots,{BTRFS_MOUNT_OPTIONS} 0 0",
        f"UUID={root_uuid} /var/log btrfs subvol=@log,{BTRFS_MOUNT_OPTIONS} 0 0",
    ]
    crypttab = f"cryptroot UUID={info['luks_uuid']} none luks,{boot_chain.luks_options(tpm2)}" if encrypt else None
    crypttab_path = "/etc/crypttab.initramfs" if encrypt else "/etc/crypttab"
    boot = info["boot"]
    loader = [f"/boot/{target}" for _, target in boot_chain.bootloader_files(boot, info["arch"])]
    crypttabs = ["/etc/crypttab"] + (["/etc/crypttab.initramfs"] if encrypt else [])
    if boot == "systemd-boot":
        image_type = "uki"
        expected = loader + [
            "/etc/fstab", *crypttabs, "/etc/kernel/cmdline",
            "/etc/kernel/uki.conf", "/boot/loader/loader.conf",
            "/boot/EFI/Linux/tom-*.efi",
        ]
    else:
        image_type = "limine"
        expected = loader + [
            "/etc/fstab", *crypttabs, "/etc/kernel/cmdline",
            "/etc/default/limine", "/boot/limine.conf",
            "/boot/initramfs-*.img",
        ]
    return {
        "backend": boot,
        "type": image_type,
        "cmdline": base_cmdline(encrypt, info["luks_uuid"], root_uuid, tpm2),
        "crypttab": crypttab,
        "crypttab_path": crypttab_path,
        "fstab": fstab,
        "expected_images": expected,
    }


def build_plan(info):
    disk = info["disk"]
    mountpoint = info["mountpoint"]
    root_staging = info["root_staging"]
    part1, part2 = partition_paths(disk)
    encrypt = info["encrypt"]
    luks_uuid = info["luks_uuid"]
    root_uuid = info["root_uuid"]
    luks_cfg = info["luks"]

    disk_commands = [
        ["wipefs", "-af", disk],
        ["sgdisk", "--zap-all", disk],
        # fstab finds the ESP by partition GUID: a FAT volume has no such UUID.
        [
            "sgdisk", "-n", "1:0:+512M", "-t", "1:ef00", "-c", "1:TOM_ESP",
            "-u", f"1:{info['esp_uuid']}", disk,
        ],
        [
            "sgdisk", "-n", "2:0:0", "-t", "2:8309" if encrypt else "2:8300",
            "-c", "2:TOM_ROOT", disk,
        ],
        ["partx", "-u", disk],
        ["udevadm", "settle"],
    ]
    root_dev = part2
    if encrypt:
        cipher, key_size = LUKS_CIPHERS.get(luks_cfg["cipher"], (luks_cfg["cipher"], None))
        # The passphrase of both commands comes from standard input.
        disk_commands += [
            [
                "cryptsetup", "luksFormat", "--type", "luks2",
                "--cipher", cipher, *(["--key-size", key_size] if key_size else []),
                "--pbkdf", luks_cfg["pbkdf"],
                "--uuid", luks_uuid, "--batch-mode", part2,
            ],
            ["cryptsetup", "open", part2, MAPPER_NAME],
        ]
        root_dev = f"/dev/mapper/{MAPPER_NAME}"
    disk_commands += [
        ["mkfs.vfat", "-F", "32", "-n", "TOM_ESP", part1],
        ["mkfs.btrfs", "-f", "-U", root_uuid, "-L", "tom-root", root_dev],
        ["mkdir", "-p", mountpoint],
        ["mount", "-t", "btrfs", "-o", BTRFS_MOUNT_OPTIONS, root_dev, mountpoint],
        ["btrfs", "subvolume", "create", f"{mountpoint}/@"],
        ["btrfs", "subvolume", "create", f"{mountpoint}/@home"],
        ["btrfs", "subvolume", "create", f"{mountpoint}/@snapshots"],
        ["btrfs", "subvolume", "create", f"{mountpoint}/@log"],
        ["umount", mountpoint],
        ["mount", "-t", "btrfs", "-o", f"{BTRFS_MOUNT_OPTIONS},subvol=@", root_dev, mountpoint],
    ]
    for subvol, rel in (("@home", "home"), ("@snapshots", ".snapshots"), ("@log", "var/log")):
        disk_commands += [
            ["mkdir", "-p", f"{mountpoint}/{rel}"],
            [
                "mount", "-t", "btrfs", "-o", f"{BTRFS_MOUNT_OPTIONS},subvol={subvol}",
                root_dev, f"{mountpoint}/{rel}",
            ],
        ]
    disk_commands += [
        ["mkdir", "-p", f"{mountpoint}/boot"],
        ["mount", "-t", "vfat", "-o", MBR_MOUNT_OPTIONS, part1, f"{mountpoint}/boot"],
    ]

    # Before the long part of the install, so that a TPM that refuses is noticed
    # early. The passphrase and the PIN are passed in the environment.
    enroll_commands = []
    if luks_cfg["unlock"] != "passphrase":
        enroll_commands.append([
            "systemd-cryptenroll", "--tpm2-device=auto", f"--tpm2-pcrs={TPM2_PCRS[info['boot']]}",
            f"--tpm2-with-pin={'yes' if luks_cfg['unlock'] == 'tpm2-pin' else 'no'}", part2,
        ])

    close_commands = [["sync"], ["umount", "-R", mountpoint]]
    if encrypt:
        close_commands.append(["cryptsetup", "close", MAPPER_NAME])

    root_tool = str(repo_root() / "bin" / "tom-root-build")
    root_args = [
        "--root", root_staging,
        "--platform", info["platform"],
        "--mirror", info["mirror"],
        "--packages-mode", info["packages_mode"],
        "--profile", info["profile"],
    ]
    for module_id in info["modules"]:
        root_args += ["--module", module_id]
    root_args += [
        "--image-profile", info["image_profile"],
        "--boot", info["boot"],
        "--root-uuid", root_uuid,
        "--esp-uuid", info["esp_uuid"],
    ]
    if encrypt:
        root_args += ["--encrypt", "--luks-uuid", luks_uuid]
        if enroll_commands:
            root_args += ["--luks-tpm2"]
        if info["autologin"]:
            root_args += ["--autologin"]
    root_args += [
        "--user", info["user"],
        "--hostname", info["hostname"],
        "--timezone", info["timezone"],
        "--locale", info["locale"],
        "--keymap", info["keymap"],
    ]
    if info["xkb_layout"]:
        root_args += ["--xkb-layout", info["xkb_layout"]]
    if info["xkb_variant"]:
        root_args += [f"--xkb-variant={info['xkb_variant']}"]
    chosen = info["choices"]
    for key in ("language", "super_position", "style", "workspace", "browser", "terminal", "font", "shell"):
        root_args += [f"--{key.replace('_', '-')}", chosen[key]]
    for kind in choices.MODULES:
        if chosen[kind]:
            root_args += ["--" + kind.replace("_", "-")]
    for tool in chosen["tools"]:
        root_args += ["--tool", tool]
    if chosen.get("preset"):
        root_args += ["--tool-preset", chosen["preset"]]
    if info["full_name"]:
        root_args += ["--full-name", info["full_name"]]
    if info["password_hash_file"]:
        root_args += ["--password-hash-file", info["password_hash_file"]]
    if info["base_tar"] is None:
        root_args += ["--fixture"]
    else:
        root_args += ["--base-tar", info["base_tar"]]
        # The medium's own root carries the hardware leaves, and the installer
        # runs on the machine that they are to detect.
        bundle = bundled_root()
        if (bundle and Path(info["base_tar"]) == bundle[0] and info["packages_mode"] == "pacman"
                and info["image_profile"] == "desktop"):
            root_args += ["--detect-hardware"]

    boot = boot_manifest(info)
    # Both backends use the presets written by tom-boot-chain: a UKI for
    # systemd-boot, the kernel image and initramfs named in limine.conf.
    boot_commands = [["chroot", mountpoint, "mkinitcpio", "-P"]]
    bootloader = [
        {"source": f"/{source}", "target": f"/boot/{target}"}
        for source, target in boot_chain.bootloader_files(info["boot"], info["arch"])
    ]

    manifest = {
        "format": FORMAT,
        "kind": KIND_MANIFEST,
        "platform": info["platform"],
        "arch": info["arch"],
        "image_profile": info["image_profile"],
        "installer_profile": info["resolution"],
        "boot_backend": info["boot"],
        "encrypted": encrypt,
        "autologin": info["autologin"],
        "luks": {
            "type": "luks2",
            "cipher": luks_cfg["cipher"],
            "pbkdf": luks_cfg["pbkdf"],
            "uuid": luks_uuid,
            "unlock": luks_cfg["unlock"],
            "tpm2_pcrs": TPM2_PCRS[info["boot"]] if enroll_commands else None,
        } if encrypt else None,
        "btrfs": {
            "subvolumes": list(BTRFS_SUBVOLUMES),
            "compress": BTRFS_COMPRESS,
            "noatime": True,
            "root_uuid": root_uuid,
        },
        "esp": {"uuid": info["esp_uuid"], "mount": "/boot", "fstype": "vfat"},
        "disk": disk,
        "user": info["user"],
        "hostname": info["hostname"],
        "timezone": info["timezone"],
        "locale": info["locale"],
        "keymap": info["keymap"],
        "xkb_layout": info["xkb_layout"] or None,
        "xkb_variant": info["xkb_variant"] or None,
        "choices": info["choices"],
        "password": info["password_kind"],
        "root": {
            "source": "fixture" if info["base_tar"] is None else "base-tar",
            "staging": root_staging,
            "packages_mode": info["packages_mode"],
            "mirror": info["mirror_info"],
            "package_set": info["package_plan"],
        },
        "boot": boot,
        "steps": [
            "prepare-disk", *(["enroll-tpm2"] if enroll_commands else []), "install-root", "copy-root", "boot-images",
            "install-bootloader", "write-manifest", "close-disk",
        ],
    }
    manifest_path = f"{mountpoint}/etc/tom/install.json"
    plan = {
        "format": FORMAT,
        "kind": KIND_PLAN,
        "dry_run": True,
        "platform": info["platform"],
        "arch": info["arch"],
        "installer_profile": info["resolution"],
        "encrypted": encrypt,
        "boot_backend": info["boot"],
        "disk": disk,
        "mountpoint": mountpoint,
        "root_staging": root_staging,
        "uuids": {
            "root": root_uuid,
            "esp": info["esp_uuid"],
            "luks": luks_uuid,
        },
        "luks": manifest["luks"],
        "btrfs": manifest["btrfs"],
        "root_build": {"binary": root_tool, "args": root_args},
        "disk_commands": disk_commands,
        "boot_commands": boot_commands,
        "steps": [
            {"id": "prepare-disk", "commands": disk_commands},
            *([{"id": "enroll-tpm2", "commands": enroll_commands}] if enroll_commands else []),
            {"id": "install-root", "command": [root_tool, *root_args]},
            {"id": "copy-root", "source": root_staging, "target": mountpoint},
            {"id": "boot-images", "commands": boot_commands},
            {
                "id": "install-bootloader", "backend": info["boot"],
                "arch": info["arch"], "files": bootloader,
            },
            {"id": "write-manifest", "path": manifest_path, "content": manifest},
            {"id": "close-disk", "commands": close_commands},
        ],
        "manifest": manifest,
    }
    return plan


def run_in_target(mountpoint, command):
    """Run a chroot command with the machine's devices, in a private namespace."""
    try:
        wrapped = target_chroot.namespace_command(mountpoint, command, host_devices=True)
    except target_chroot.ChrootError as exc:
        raise InstallerError(str(exc))
    env = target_chroot.safe_environment(os.environ)
    output = command_output()
    options = {"stdout": output, "stderr": output} if output is not None else {}
    try:
        status = subprocess.run(wrapped, env=env, **options).returncode
    finally:
        redact_capture()
    if status != 0:
        raise InstallerError(f"command failed in the target (exit {status}): {' '.join(command)}")


def run_tool(command, passphrase=None, secrets=None):
    """Run one host command; a failure names the command but never its input."""
    tool = shutil.which(command[0])
    if not tool:
        raise InstallerError(f"required tool not found: {command[0]}")
    stdin = {"stdin": subprocess.DEVNULL}
    if command[0] == "cryptsetup" and command[1] in ("luksFormat", "open"):
        if passphrase is None:
            raise InstallerError("an encrypted install needs a passphrase")
        stdin = {"input": (passphrase + "\n").encode("utf-8")}
    env = {**os.environ, **secrets} if secrets else None
    output = command_output()
    options = {"stdout": output, "stderr": output} if output is not None else {}
    try:
        status = subprocess.run([tool, *command[1:]], env=env, **options, **stdin).returncode
    finally:
        redact_capture()
    if status != 0:
        raise InstallerError(f"command failed (exit {status}): {' '.join(command)}")


def disk_mounts(disk, mountinfo="/proc/self/mountinfo"):
    """Where the disk or one of its partitions is mounted."""
    try:
        lines = Path(mountinfo).read_text(encoding="utf-8", errors="surrogateescape").splitlines()
    except OSError:
        return []
    disk = os.path.realpath(disk)
    device = re.compile(re.escape(disk) + (r"(p\d+)?" if disk[-1].isdigit() else r"\d*") + r"\Z")
    found = []
    for line in lines:
        fields = line.split(" ")
        source = fields[fields.index("-") + 2]
        if source.startswith("/dev/") and device.match(os.path.realpath(source)):
            found.append(fields[4])
    return found


def copy_root(source, target):
    """Copy the assembled root into the mounted target.

    The ESP is FAT and has no owners, modes or links, so /boot is copied by
    content; the rest keeps everything, including capabilities and ACLs.
    """
    source, target = Path(source), Path(target)
    if not source.is_dir():
        raise InstallerError(f"assembled root not found: {source}")
    target.mkdir(parents=True, exist_ok=True)
    entries = sorted(path.name for path in source.iterdir() if path.name != "boot")
    # Plain -a ignores capabilities and ACLs it cannot copy.
    run_tool(["cp", "-a", "--reflink=auto", "--preserve=xattr", "-t", str(target), "--",
              *(str(source / name) for name in entries)])
    os.chmod(target, source.stat().st_mode & 0o7777)
    boot = source / "boot"
    if not boot.is_dir() or boot.is_symlink():
        raise InstallerError("assembled root has no /boot directory")
    for path in boot.rglob("*"):
        if path.is_symlink():
            raise InstallerError(f"/boot cannot hold a symlink on FAT: {path.relative_to(source)}")
    (target / "boot").mkdir(exist_ok=True)
    run_tool(["cp", "-R", "--preserve=timestamps", f"{boot}/.", str(target / "boot")])


def remove_staging(staging, mountpoint):
    """Drop the staging tree from the target disk before it is unmounted."""
    staging, mountpoint = Path(staging), Path(mountpoint)
    if mountpoint not in staging.parents:
        return
    if target_chroot.mounts_below(staging):
        raise InstallerError(f"refusing to delete a staging root with mounts in it: {staging}")
    shutil.rmtree(staging)
    # Its directories were created by the root builder; keep any that is in use.
    for parent in staging.parents:
        if parent == mountpoint:
            break
        try:
            parent.rmdir()
        except OSError:
            break


def close_disk(commands):
    """Best-effort cleanup after a failure, so that a retry finds a free disk."""
    for command in commands:
        tool = shutil.which(command[0])
        if tool:
            output = command_output()
            target = output if output is not None else subprocess.DEVNULL
            try:
                subprocess.run([tool, *command[1:]], stdin=subprocess.DEVNULL,
                               stdout=target, stderr=target)
            finally:
                redact_capture()


def execute_plan(plan, passphrase=None, pin=None):
    global _CAPTURE
    capture = None
    previous_capture = _CAPTURE
    failed_step = ""
    try:
        if _PROGRESS_SINK is not None:
            capture = open_install_capture(passphrase, pin)
            _CAPTURE = capture
        if os.geteuid() != 0:
            raise InstallerError("--execute requires root (use --plan/--dry-run to inspect the plan)")
        disk = plan["disk"]
        if not Path(disk).exists():
            raise InstallerError(f"target disk does not exist: {disk}")
        prepares = any(step["id"] == "prepare-disk" for step in plan["steps"])
        if prepares:
            if plan["encrypted"] and passphrase is None:
                raise InstallerError("an encrypted install needs a passphrase")
            if any(step["id"] == "enroll-tpm2" for step in plan["steps"]):
                if not tpm2_present():
                    raise InstallerError("this computer has no TPM 2.0 that Linux can use (set luks.unlock to passphrase)")
                if not shutil.which("systemd-cryptenroll"):
                    raise InstallerError("required tool not found: systemd-cryptenroll")
                if plan["luks"]["unlock"] == "tpm2-pin" and not pin:
                    raise InstallerError("unlocking with a TPM2 PIN needs the PIN")
            if plan["manifest"]["root"]["source"] == "fixture":
                raise InstallerError("refusing to install the test fixture root on a disk (use --base-tar FILE)")
            mounts = disk_mounts(disk)
            if mounts:
                raise InstallerError(f"target disk is in use, mounted at: {', '.join(mounts)}")
            if os.path.ismount(plan["mountpoint"]):
                raise InstallerError(f"target mountpoint is in use: {plan['mountpoint']}")
        close_commands = next((s["commands"] for s in plan["steps"] if s["id"] == "close-disk"), [])
        steps = plan["steps"]
        report_progress("start", step="", index=0, total=len(steps))
        try:
            for index, step in enumerate(steps):
                failed_step = step["id"]
                report_progress("step", step=step["id"], index=index, total=len(steps))
                if capture is not None:
                    capture.write(f"tom-installer: {step['id']}\n")
                else:
                    print(f"tom-installer: {step['id']}", file=sys.stderr, flush=True)
                execute_step(plan, step, passphrase, pin)
            report_progress("done", step="done", index=len(steps), total=len(steps))
        except BaseException:
            if prepares:
                close_disk(close_commands)
            raise
        return 0
    except BaseException as exc:
        if capture is not None:
            try:
                unexpected = not isinstance(exc, (InstallerError, KeyboardInterrupt))
                if unexpected:
                    capture.write(traceback.format_exc())
                    capture.redact()
                message = capture.scrub(str(exc))
                setattr(exc, "install_message", message)
                setattr(exc, "install_failure", capture.info(failed_step, message))
            except Exception:
                pass
        raise
    finally:
        if capture is not None:
            try:
                capture.close()
            except Exception:
                pass
            _CAPTURE = previous_capture


def execute_step(plan, step, passphrase, pin=None):
    step_id = step["id"]
    mountpoint = plan["mountpoint"]
    if step_id in ("prepare-disk", "close-disk"):
        for command in step["commands"]:
            run_tool(command, passphrase)
    elif step_id == "enroll-tpm2":
        for command in step["commands"]:
            run_tool(command, secrets={"PASSWORD": passphrase, **({"NEWPIN": pin} if pin else {})})
    elif step_id == "install-root":
        command = step["command"]
        if not Path(command[0]).is_file():
            raise InstallerError(f"root builder not found: {command[0]}")
        run_tool(command)
    elif step_id == "copy-root":
        copy_root(step["source"], step["target"])
        remove_staging(step["source"], step["target"])
    elif step_id == "boot-images":
        for command in step["commands"]:
            run_in_target(mountpoint, command)
    elif step_id == "install-bootloader":
        try:
            boot_chain.verify_boot_artifacts(mountpoint)
            boot_chain.install_bootloader(mountpoint, step["backend"], step["arch"])
        except boot_chain.BootChainError as exc:
            raise InstallerError(str(exc))
    elif step_id == "write-manifest":
        path = Path(step["path"])
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(step["content"], indent=2, sort_keys=True) + "\n", encoding="utf-8")
        os.chmod(path, 0o644)
    else:
        raise InstallerError(f"unknown install step: {step_id}")


def preflight_input_hints(message):
    text = message.lower()
    hints = []
    if "mirror" in text:
        hints.append(
            "Provide a valid offline mirror directory (mirror.json + per-arch "
            "repository) with --mirror or config mirror."
        )
    if "profile" in text or "module" in text:
        hints.append(
            "Use --profile recommended, custom or full; custom modules must be "
            "offline module ids satisfying installer profiles "
            "(see tom-installer-profile --list)."
        )
    if "uuid" in text:
        hints.append(
            "Set valid root/esp UUIDs and, when encrypting, a LUKS2 UUID "
            "(or use --no-encrypt without --luks-uuid)."
        )
    if "password" in text:
        hints.append(
            "Use a crypt hash file ($6$...) or omit --password-hash-file for a "
            "locked account; plaintext passwords are never accepted."
        )
    if "config" in text:
        hints.append(
            "Check the install config against "
            "install/installer/install-config.example.json and schema."
        )
    if "base tarball" in text or "base_tar" in text:
        hints.append(
            "Provide an existing Arch base tarball with --base-tar FILE, or use "
            "--fixture for fixture roots."
        )
    if not hints:
        hints.append(
            "Fix the installer configuration/profile validation error and re-run "
            "--preflight."
        )
    return hints


def collect_preflight_inputs(args):
    errors = []
    hints = []
    details = {}
    try:
        loaded = load_config_file(args.config) if args.config else {}
        cfg = apply_bundled_defaults(default_config())
        if loaded:
            merge_config(cfg, loaded)
        supplied = set(loaded) | apply_overrides(cfg, args)
        info = normalize_and_validate(cfg)
        details = {
            "config_source": str(args.config) if args.config else "defaults",
            "platform": info["platform"],
            "arch": info["arch"],
            "image_profile": info["image_profile"],
            "profile": info["profile"],
            "modules": list(info["modules"]),
            "boot": info["boot"],
            "encrypt": info["encrypt"],
            "packages_mode": info["packages_mode"],
            "mirror": info["mirror"],
            "mirror_signed": bool(info["mirror_info"]["signed"]),
            "mirror_packages": info["mirror_info"]["packages"],
            "disk": info["disk"],
            "mountpoint": info["mountpoint"],
            "hostname": info["hostname"],
            "user": info["user"],
            "password_kind": info["password_kind"],
        }
    except InstallerError as exc:
        message = str(exc)
        errors.append(message)
        hints.extend(preflight_input_hints(message))
    return errors, preflight.unique(hints), details


def run_preflight(args):
    return preflight.run_flow_preflight(
        "tom-installer-preflight",
        "installer",
        lambda: collect_preflight_inputs(args),
        json_mode=args.json,
        min_free_gb=args.min_free_gb,
        err_prefix="tom-installer",
    )


def build_parser():
    parser = argparse.ArgumentParser(
        prog="tom-installer",
        description="Tom terminal installer: choose an offline profile, configure "
                    "LUKS2+Btrfs and boot chain, and plan or execute an Arch install.",
    )
    parser.add_argument("--config", help="JSON install configuration")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--plan", "--dry-run", dest="plan", action="store_true",
                      help="print the deterministic install plan as JSON without writing")
    mode.add_argument("--preflight", action="store_true",
                      help="read-only host and installer config preflight (no writes)")
    mode.add_argument("--execute", action="store_true",
                      help="perform the install plan (requires root and real disk tools)")
    parser.add_argument("--json", action="store_true",
                        help="emit JSON for --preflight")
    parser.add_argument("--min-free-gb", dest="min_free_gb",
                        help="minimum free disk space for --preflight (GiB)")
    parser.add_argument("--profile", help="recommended, custom or full")
    parser.add_argument("--module", action="append", help="custom profile module id (repeatable)")
    parser.add_argument("--encrypt", dest="encrypt", action="store_true", default=None)
    parser.add_argument("--no-encrypt", dest="encrypt", action="store_false")
    parser.add_argument("--autologin", dest="autologin", action="store_true", default=None,
                        help="start the desktop right after the disk was unlocked (default with an encrypted "
                             "disk, unless the TPM unlocks it without a PIN)")
    parser.add_argument("--no-autologin", dest="autologin", action="store_false")
    parser.set_defaults(encrypt=None)
    parser.add_argument("--boot", help="systemd-boot or limine")
    parser.add_argument("--platform", help="target platform (aarch64, x86, ...)")
    parser.add_argument("--image-profile", dest="image_profile", help="desktop or cloud")
    parser.add_argument("--disk", help="target disk device (e.g. /dev/vda)")
    parser.add_argument("--mountpoint", help="target mountpoint")
    parser.add_argument("--root-staging", dest="root_staging", help="root build staging directory")
    parser.add_argument("--hostname")
    parser.add_argument("--user")
    parser.add_argument("--full-name", dest="full_name")
    parser.add_argument("--password-hash-file", dest="password_hash_file")
    parser.add_argument("--luks-passphrase-file", dest="luks_passphrase_file",
                        help="file with the disk passphrase for --execute (one line)")
    parser.add_argument("--timezone")
    parser.add_argument("--locale")
    parser.add_argument("--keymap", help="console keymap, also for the disk passphrase")
    parser.add_argument("--xkb-layout", dest="xkb_layout",
                        help="keyboard layouts of the desktop, such as de or us,ru (default: what fits --keymap)")
    parser.add_argument("--xkb-variant", dest="xkb_variant", help="variants of --xkb-layout, by position")
    choices.add_arguments(parser.add_argument_group("choices"))
    parser.add_argument("--root-uuid", dest="root_uuid")
    parser.add_argument("--esp-uuid", dest="esp_uuid")
    parser.add_argument("--luks-uuid", dest="luks_uuid")
    parser.add_argument("--luks-cipher", dest="luks_cipher")
    parser.add_argument("--luks-pbkdf", dest="luks_pbkdf")
    parser.add_argument("--luks-unlock", dest="luks_unlock", choices=UNLOCK_MODES,
                        help="how the disk is unlocked: passphrase (default), tpm2-pin or tpm2; "
                             "the passphrase always works too")
    parser.add_argument("--luks-tpm2-pin-file", dest="luks_tpm2_pin_file",
                        help="file with the PIN for --luks-unlock tpm2-pin (one line)")
    parser.add_argument("--mirror")
    parser.add_argument("--packages-mode", dest="packages_mode")
    parser.add_argument("--base-tar", dest="base_tar", nargs="?", const="",
                        help="Arch base tarball (omit or pass empty for fixture root)")
    parser.add_argument("--fixture", dest="fixture_root", action="store_true",
                        help="use the fixture root source instead of a base tarball")
    return parser


def report_install_failure(message, failure):
    lines = install_failure_lines(failure)
    if lines:
        print(lines[0], file=sys.stderr)
        print(message, file=sys.stderr)
        for line in lines[1:]:
            print(line, file=sys.stderr)
    else:
        print(message, file=sys.stderr)


def install_failure_lines(failure):
    """Localized lines shown after a failed full-screen install."""
    if not failure:
        return []
    lines = [tr("installer.tui.failure.title")]
    step = failure.get("step") or ""
    if step:
        key = "installer.tui.install.step." + step
        label = tr(key)
        if label == key:
            label = step
        shown = label if label == step else f"{label} ({step})"
        lines.append(tr("installer.tui.failure.step", step=shown))
    lines.append(tr("installer.tui.failure.log", path=failure.get("path", "")))
    tail = failure.get("tail") or []
    if tail:
        lines.append(tr("installer.tui.failure.tail"))
        lines.extend(tail)
    lines.append(tr("installer.tui.failure.hint"))
    return lines


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    if not args.preflight:
        if args.json:
            parser.error("--json requires --preflight")
        if args.min_free_gb is not None:
            parser.error("--min-free-gb requires --preflight")
    try:
        if args.fixture_root and args.base_tar not in (None, ""):
            raise InstallerError("--fixture cannot be combined with --base-tar")
        if args.preflight:
            return run_preflight(args)
        loaded = load_config_file(args.config) if args.config else {}
        cfg = apply_bundled_defaults(default_config())
        if loaded:
            merge_config(cfg, loaded)
        supplied = set(loaded) | apply_overrides(cfg, args)

        def check(cfg, progress=None):
            info = normalize_and_validate(cfg)
            if args.execute and os.geteuid() == 0:
                check_disk_size(info["disk"])
                verify_bundled_root(info["base_tar"], progress=progress)
            return info

        def execute_screened(screen, answers):
            info = answers.info
            plan = build_plan(info)
            previous = set_progress_sink(screen.install_status)
            try:
                screen.install_status("start", step="", index=0, total=len(plan["steps"]))
                screen.cooked_input()
                code = execute_plan(plan, answers.passphrase, answers.pin)
                if code == 0:
                    screen.install_status("done", step="done", index=len(plan["steps"]),
                                          total=len(plan["steps"]))
                return code
            finally:
                set_progress_sink(previous)

        answers = None
        if not args.config and full_screen():
            if args.execute and os.geteuid() == 0:
                return full_screen_collect(cfg, supplied, not args.plan, args.execute, check,
                                           after=execute_screened)
            answers = full_screen_collect(cfg, supplied, not args.plan, args.execute, check)
        elif not args.config:
            interactive_collect(cfg, supplied, generate_uuids=not args.plan, this_computer=args.execute)
        info = answers.info if answers else check(cfg)
        for notice in notices(info):
            say(notice)
        plan = build_plan(info)
        if args.execute:
            passphrase = pin = None
            if answers:
                passphrase, pin = answers.passphrase, answers.pin
            elif os.geteuid() == 0:
                if info["encrypt"]:
                    passphrase = read_passphrase(cfg, interactive=not args.config)
                    if info["luks"]["unlock"] == "tpm2-pin":
                        pin = read_tpm2_pin(cfg, interactive=not args.config)
                if not args.config:
                    confirm_erase(info["disk"])
            return execute_plan(plan, passphrase, pin)
        print(json.dumps(plan, indent=2, sort_keys=True))
        return 0
    except InstallerError as exc:
        message = getattr(exc, "install_message", str(exc))
        report_install_failure(f"tom-installer: {message}", getattr(exc, "install_failure", None))
        return 1
    except KeyboardInterrupt as exc:
        report_install_failure("tom-installer: interrupted", getattr(exc, "install_failure", None))
        return 130
    except Exception as exc:
        failure = getattr(exc, "install_failure", None)
        if failure is None:
            raise
        message = getattr(exc, "install_message", None) or failure.get("error") or str(exc)
        report_install_failure(f"tom-installer: {message}", failure)
        return 1


if __name__ == "__main__":
    sys.exit(main())
