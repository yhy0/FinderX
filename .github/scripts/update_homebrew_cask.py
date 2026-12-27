"""Synchronize the tap with a complete, public, immutable GitHub release.

Never derive a downloadable version from an unbuilt Git tag, never use
sha256 :no_check, and never overwrite an already-distributed hash in place.
"""
import argparse
import hashlib
import json
import re
from pathlib import Path

from release_notes import expected_assets, version


REPO = "yhy0/FinderX"
VERSION_LINE = re.compile(r'(?m)^(  version ")[0-9]+\.[0-9]+\.[0-9]+(")$')
CHECKSUM_LINE = re.compile(r'(?m)^(  sha256 ")[0-9a-f]{64}(")$')
CHECKSUM_RECORD = re.compile(rb"([0-9a-f]{64}) [ *]([^\r\n]+)")
URL_LINE = '  url "https://github.com/yhy0/FinderX/releases/download/v#{version}/Finder-X-v#{version}-macOS-universal.dmg"'


def asset_map(release):
    assets = {}
    for asset in release["assets"]:
        name = asset["name"]
        if name in assets:
            raise ValueError(f"Duplicate release asset: {name}")
        assets[name] = asset
    return assets


def digest_of(asset):
    match = re.fullmatch(r"sha256:([0-9a-f]{64})", asset.get("digest") or "")
    if not match or asset.get("state") != "uploaded" or asset.get("size", 0) <= 0:
        raise ValueError(f"Missing verified uploaded asset: {asset.get('name')}")
    return match.group(1)


def sha256_file(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def published_dmg(release, checksums):
    """Verify the official GitHub digest and published SHA256SUMS agree."""
    tag = release["tag_name"]
    if version(tag) is None or release["draft"] or release["prerelease"]:
        raise ValueError("Cask synchronization requires a stable published version")
    assets = asset_map(release)
    if not expected_assets(tag) <= assets.keys():
        raise ValueError("The release is incomplete")
    for name in expected_assets(tag):
        digest_of(assets[name])
    manifest = assets["SHA256SUMS.txt"]
    if (len(checksums) != manifest["size"]
            or hashlib.sha256(checksums).hexdigest() != digest_of(manifest)):
        raise ValueError("Published checksum manifest does not match GitHub metadata")
    parsed = {}
    for line in checksums.splitlines():
        match = CHECKSUM_RECORD.fullmatch(line)
        if not match:
            raise ValueError("Malformed SHA256SUMS.txt")
        name = match.group(2).decode("ascii")
        if name in parsed:
            raise ValueError(f"Duplicate checksum entry: {name}")
        parsed[name] = match.group(1).decode("ascii")
    for extension in ("dmg", "zip"):
        name = f"Finder-X-{tag}-macOS-universal.{extension}"
        asset = assets[name]
        url = f"https://github.com/{REPO}/releases/download/{tag}/{name}"
        if asset.get("browser_download_url") != url:
            raise ValueError(f"Unexpected public asset URL: {name}")
        if parsed.get(name) != digest_of(asset):
            raise ValueError(f"Checksum disagrees with published asset: {name}")
    return tag[1:], parsed[f"Finder-X-{tag}-macOS-universal.dmg"]


def update_text(text, release, checksums):
    next_version, next_sha = published_dmg(release, checksums)
    if (len(VERSION_LINE.findall(text)) != 1 or len(CHECKSUM_LINE.findall(text)) != 1
            or text.splitlines().count(URL_LINE) != 1):
        raise ValueError("Cask layout or checksum is invalid; manual review required")
    current_version = re.search(r'(?m)^  version "([^"]+)"$', text).group(1)
    current_sha = re.search(r'(?m)^  sha256 "([^"]+)"$', text).group(1)
    if version("v" + next_version) < version("v" + current_version):
        return text
    if next_version == current_version:
        if next_sha != current_sha:
            raise ValueError("A released version changed its digest; publish a new version")
        return text
    text = VERSION_LINE.sub(lambda m: m[1] + next_version + m[2], text)
    return CHECKSUM_LINE.sub(lambda m: m[1] + next_sha + m[2], text)


def guard_existing_binaries(release, dist, tag):
    """Prevent --clobber from replacing a public installer pinned by a tap.

    Drafts may be repaired. Published binary bytes must stay immutable.
    """
    if release["tag_name"] != tag or version(tag) is None:
        raise ValueError("Release/tag mismatch")
    if release["draft"]:
        return
    assets = asset_map(release)
    for extension in ("dmg", "zip"):
        name = f"Finder-X-{tag}-macOS-universal.{extension}"
        if name not in assets:
            continue
        path = dist / name
        if not path.is_file() or sha256_file(path) != digest_of(assets[name]):
            raise ValueError(f"Published {name} cannot be replaced; bump the version and tag")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--release-json", required=True, type=Path)
    parser.add_argument("--checksums", type=Path)
    parser.add_argument("--cask", type=Path, default=Path("Casks/finder-x.rb"))
    parser.add_argument("--guard-existing-binaries", action="store_true")
    parser.add_argument("--dist", type=Path, default=Path("dist"))
    parser.add_argument("--tag")
    args = parser.parse_args()
    release = json.loads(args.release_json.read_text())
    if args.guard_existing_binaries:
        guard_existing_binaries(release, args.dist, args.tag)
        print("Published installer immutability verified")
        return
    if args.checksums is None:
        parser.error("--checksums is required for Cask updates")
    before = args.cask.read_text(encoding="utf-8")
    after = update_text(before, release, args.checksums.read_bytes())
    if before != after:
        # Atomic replacement; errors leave the old tap file unchanged.
        temp = args.cask.with_suffix(".rb.tmp")
        temp.write_text(after, encoding="utf-8")
        temp.replace(args.cask)
        print(f"Updated {args.cask} to {release['tag_name']}")
    else:
        print("Cask is already current or ahead; no changes")


if __name__ == "__main__":
    main()
