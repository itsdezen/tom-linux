#!/usr/bin/env python3
"""Build the signed static Tom package repository and channel manifest.

Output layout (ready to upload to a static host such as Cloudflare R2):

    <output>/<channel>/x86_64/tom.db.tar.gz(.sig)
    <output>/<channel>/x86_64/tom.files.tar.gz(.sig)
    <output>/<channel>/x86_64/tom*.pkg.tar.zst(.sig)
    <output>/<channel>/channel.json(.sig)

The repository is signed with the Tom release key; packages are signed with it
as well. The channel manifest records the DB checksum and optional ISO checksum
so clients and mirrors can verify what they downloaded.
"""

import argparse
import hashlib
import json
import os
import shutil
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import repo_builder  # noqa: E402

CHANNELS = ("stable", "edge", "dev")


class ReleaseRepoError(Exception):
    pass


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def repo_root():
    return Path(__file__).resolve().parents[2]


def read_version(default=""):
    path = repo_root() / "VERSION"
    try:
        return path.read_text(encoding="utf-8").strip()
    except OSError:
        return default


def parse_epoch(value):
    if value is None or value == "":
        value = os.environ.get("SOURCE_DATE_EPOCH") or str(int(time.time()))
    try:
        epoch = int(value)
    except (TypeError, ValueError) as exc:
        raise ReleaseRepoError(f"invalid --source-date-epoch: {value!r}") from exc
    if epoch < 0:
        raise ReleaseRepoError("--source-date-epoch must not be negative")
    return epoch


def package_paths(packages_dir):
    directory = Path(packages_dir)
    if not directory.is_dir():
        raise ReleaseRepoError(f"packages directory not found: {directory}")
    paths = sorted(
        path for path in directory.iterdir()
        if path.is_file() and ".pkg.tar." in path.name and not path.name.endswith(".sig")
        and not path.name.endswith(".part")
    )
    if not paths:
        raise ReleaseRepoError(f"no package files found in {directory}")
    return paths


def build(args):
    if args.channel not in CHANNELS:
        raise ReleaseRepoError(f"invalid channel: {args.channel!r} (choose from {', '.join(CHANNELS)})")
    sign_key = args.sign_key or os.environ.get("TOM_RELEASE_SIGN_KEY", "")
    if not sign_key:
        raise ReleaseRepoError("signing requires --sign-key or TOM_RELEASE_SIGN_KEY")
    epoch = parse_epoch(args.source_date_epoch)
    version = (args.version or read_version()).strip()
    if not version:
        raise ReleaseRepoError("version is required (pass --version or provide VERSION)")
    packages = package_paths(args.packages_dir)
    output = Path(args.output).resolve()
    if output == Path("/") or output == repo_root():
        raise ReleaseRepoError(f"refusing to replace output directory: {output}")
    channel_dir = output / args.channel
    arch_dir = channel_dir / args.arch
    if channel_dir.exists():
        shutil.rmtree(channel_dir)
    arch_dir.mkdir(parents=True, exist_ok=True)
    try:
        result = repo_builder.build_repository(
            arch_dir,
            "tom",
            package_paths=[str(path) for path in packages],
            epoch=epoch,
            compression="zst",
            arch=args.arch,
            sign_key=sign_key,
            sign_packages=True,
            require_signatures=True,
        )
    except repo_builder.BuildError as exc:
        raise ReleaseRepoError(str(exc)) from exc

    iso = None
    if args.iso:
        iso_path = Path(args.iso)
        if not iso_path.is_file():
            raise ReleaseRepoError(f"ISO not found: {iso_path}")
        iso = {
            "filename": iso_path.name,
            "sha256": sha256_file(iso_path),
            "size": iso_path.stat().st_size,
        }
    manifest = {
        "format": 1,
        "kind": "tom-package-channel",
        "channel": args.channel,
        "architecture": args.arch,
        "version": version,
        "commit": args.commit or None,
        "generated_at": epoch,
        "repository": {
            "name": "tom",
            "url": f"{args.base_url.rstrip('/')}/{args.channel}/$arch" if args.base_url else None,
            "db": result["db_tar_gz"],
            "files": result["files_tar_gz"],
            "db_sha256": result["db_sha256"],
            "files_sha256": result["files_sha256"],
            "packages": len(result["packages"]),
        },
        "packages": result["packages"],
        "iso": iso,
    }
    channel_json = channel_dir / "channel.json"
    channel_json.write_text(json.dumps(manifest, sort_keys=True, indent=2) + "\n", encoding="utf-8")
    os.utime(channel_json, (epoch, epoch))
    try:
        signature = repo_builder.sign_file(channel_json, sign_key)
    except repo_builder.BuildError as exc:
        raise ReleaseRepoError(str(exc)) from exc
    os.utime(signature, (epoch, epoch))
    summary = {
        "output": str(channel_dir),
        "channel": args.channel,
        "architecture": args.arch,
        "packages": result["packages"],
        "db_sha256": result["db_sha256"],
        "channel_sha256": sha256_file(channel_json),
    }
    if args.json:
        print(json.dumps(summary, sort_keys=True))
    else:
        print(
            f"built Tom release repository {channel_dir}: {len(result['packages'])} packages, "
            f"channel {args.channel}, db sha256 {result['db_sha256'][:12]}…"
        )
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="tom-release-repo",
        description="Build the signed static Tom package repository and channel manifest.",
    )
    parser.add_argument("--packages-dir", required=True,
                        help="directory containing built *.pkg.tar.zst files")
    parser.add_argument("--output", required=True, help="output release directory")
    parser.add_argument("--channel", default="stable", choices=CHANNELS)
    parser.add_argument("--arch", default="x86_64", choices=("x86_64", "aarch64"))
    parser.add_argument("--version", default=None, help="Tom version (default: VERSION)")
    parser.add_argument("--commit", default=None, help="optional source commit recorded in the manifest")
    parser.add_argument("--base-url", default=os.environ.get("TOM_RELEASE_BASE_URL", ""),
                        help="public base URL recorded in the manifest, e.g. https://cdn.example/tom")
    parser.add_argument("--sign-key", default=os.environ.get("TOM_RELEASE_SIGN_KEY", ""),
                        help="GPG fingerprint of the Tom release signing key")
    parser.add_argument("--source-date-epoch", default=None)
    parser.add_argument("--iso", default=None, help="optional ISO to record in the channel manifest")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    try:
        return build(args)
    except ReleaseRepoError as exc:
        print(f"tom-release-repo: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
