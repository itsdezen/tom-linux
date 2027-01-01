#!/usr/bin/env python3
"""Upload a Tom release repository (and optional ISO) to Cloudflare R2.

Uses the `wrangler` CLI with the user's existing wrangler login or
CLOUDFLARE_API_TOKEN + CLOUDFLARE_ACCOUNT_ID. Files are uploaded to
`<bucket>/<prefix>/<channel>/<arch>/...` and the ISO to
`<bucket>/<prefix>/iso/<name>`. Symlinks created by the repository builder are
uploaded as their target bytes so static hosts see plain objects.

Pointers (channel.json and its signature) are uploaded last, after every
package and database object they describe, so a client never sees a manifest
that names a missing object.
"""

import argparse
import os
import subprocess
import sys
import urllib.parse
from pathlib import Path

CHANNELS = ("stable", "edge", "dev")


class UploadError(Exception):
    pass


def default_prefix(base_url):
    if not base_url:
        return "tom"
    path = urllib.parse.urlparse(base_url).path.strip("/")
    return path or ""


def wrangler_put(wrangler, bucket, key, source, dry_run=False):
    object_path = f"{bucket}/{key}"
    command = [wrangler, "r2", "object", "put", object_path,
               "--file", str(source), "--remote", "-y"]
    if dry_run:
        print(f"would upload {source} -> {object_path}")
        return
    print(f"upload {source.name} -> {object_path}", flush=True)
    proc = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if proc.returncode != 0:
        raise UploadError(f"wrangler failed for {object_path}: {proc.stdout.strip()}")


def upload(args):
    if args.channel not in CHANNELS:
        raise UploadError(f"invalid channel: {args.channel!r}")
    release_dir = Path(args.release_dir).resolve()
    channel_dir = release_dir / args.channel
    arch_dir = channel_dir / args.arch
    if not arch_dir.is_dir():
        raise UploadError(f"release repository not found: {arch_dir}")
    channel_json = channel_dir / "channel.json"
    if not channel_json.is_file():
        raise UploadError(f"channel manifest not found: {channel_json}")
    prefix = args.prefix if args.prefix is not None else default_prefix(
        args.base_url or os.environ.get("TOM_RELEASE_BASE_URL", ""))
    prefix = prefix.strip("/")
    base_key = "/".join(part for part in (prefix, args.channel, args.arch) if part)
    wrangler = args.wrangler
    if not args.dry_run and not shutil_which(wrangler):
        raise UploadError(f"wrangler not found in PATH: {wrangler} (install wrangler or pass --wrangler)")

    def key_for(path, relative_to):
        return "/".join(part for part in (prefix, relative_to, path) if part)

    # Packages first, then the database, then channel.json, then its signature.
    def repo_entries():
        entries = []
        for path in sorted(arch_dir.iterdir()):
            if path.name.startswith("tom.db") or path.name.startswith("tom.files"):
                continue
            if path.name.startswith("tom-") and ".pkg.tar." in path.name:
                entries.append((key_for(path.name, f"{args.channel}/{args.arch}"), path))
        for path in sorted(arch_dir.iterdir()):
            if path.name.startswith("tom.db") or path.name.startswith("tom.files"):
                entries.append((key_for(path.name, f"{args.channel}/{args.arch}"), path))
        return entries

    for key, path in repo_entries():
        wrangler_put(wrangler, args.bucket, key, path.resolve(), args.dry_run)
    wrangler_put(wrangler, args.bucket, key_for("channel.json", args.channel),
                 channel_json, args.dry_run)
    signature = channel_dir / "channel.json.sig"
    if not signature.is_file():
        raise UploadError(f"channel signature not found: {signature}")
    wrangler_put(wrangler, args.bucket, key_for("channel.json.sig", args.channel),
                 signature, args.dry_run)
    if args.site_dir:
        site = Path(args.site_dir)
        if not site.is_dir():
            raise UploadError(f"site directory not found: {site}")
        for path in sorted(site.rglob("*")):
            if path.is_file():
                rel = path.relative_to(site).as_posix()
                key = "/".join(part for part in (prefix, rel) if part)
                wrangler_put(wrangler, args.bucket, key, path, args.dry_run)
    if args.iso:
        iso = Path(args.iso)
        if not iso.is_file():
            raise UploadError(f"ISO not found: {iso}")
        wrangler_put(wrangler, args.bucket, key_for(f"iso/{iso.name}", ""), iso, args.dry_run)
        sidecar = Path(str(iso) + ".sha256")
        if sidecar.is_file():
            wrangler_put(wrangler, args.bucket, key_for(f"iso/{sidecar.name}", ""), sidecar, args.dry_run)
    if args.dry_run:
        print("dry run complete")
    else:
        print(f"uploaded {args.channel}/{args.arch} to bucket {args.bucket} prefix {prefix or '(root)'}")
    return 0


def shutil_which(name):
    if "/" in name:
        return Path(name).is_file()
    for directory in os.environ.get("PATH", "").split(os.pathsep):
        if directory and (Path(directory) / name).is_file():
            return True
    return False


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="tom-release-upload",
        description="Upload a Tom release repository and optional ISO to Cloudflare R2.",
    )
    parser.add_argument("--release-dir", required=True)
    parser.add_argument("--channel", default="stable", choices=CHANNELS)
    parser.add_argument("--arch", default="x86_64", choices=("x86_64", "aarch64"))
    parser.add_argument("--bucket", default=os.environ.get("CLOUDFLARE_R2_BUCKET", "tom-release"))
    parser.add_argument("--prefix", default=None,
                        help="R2 key prefix (default: path of TOM_RELEASE_BASE_URL, or 'tom')")
    parser.add_argument("--base-url", default=os.environ.get("TOM_RELEASE_BASE_URL", ""))
    parser.add_argument("--iso", default=None)
    parser.add_argument("--site-dir", default=None,
                        help="optional static site directory to upload at the bucket prefix root")
    parser.add_argument("--wrangler", default="wrangler")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args(argv)
    try:
        return upload(args)
    except UploadError as exc:
        print(f"tom-release-upload: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
