"""Generate one changelog for the GitHub release and the in-app updater.

The baseline is the most recent complete published binary release, not the
previous Git tag: a failed release build must not hide changes from upgraders.
"""
import hashlib
import json
import os
import re
import subprocess
from pathlib import Path


def version(tag):
    match = re.fullmatch(r"v(\d+)\.(\d+)\.(\d+)", tag)
    return tuple(map(int, match.groups())) if match else None


def expected_assets(tag):
    return {
        f"Finder-X-{tag}-macOS-universal.dmg",
        f"Finder-X-{tag}-macOS-universal.zip",
        "FinderX-update.json",
        "SHA256SUMS.txt",
    }


def previous_binary_release(tag, releases):
    candidate_version = version(tag)
    if candidate_version is None:
        raise ValueError(f"Invalid version tag: {tag}")
    eligible = []
    for release in releases:
        previous = release["tag_name"]
        previous_version = version(previous)
        if (previous_version is None or previous_version >= candidate_version
                or release["draft"] or release["prerelease"]):
            continue
        uploaded = {asset["name"] for asset in release["assets"]
                    if asset["state"] == "uploaded" and asset["size"] > 0}
        if expected_assets(previous) <= uploaded:
            eligible.append((previous_version, previous))
    return max(eligible)[1] if eligible else None


def git(*args):
    return subprocess.check_output(["git", *args], text=True)


def fetch_releases(repo):
    # API failure must fail the build, not silently fall back to Git tags.
    pages = json.loads(subprocess.check_output(
        ["gh", "api", "--paginate", "--slurp", f"repos/{repo}/releases?per_page=100"],
        text=True,
    ))
    return [release for page in pages for release in page]


def render_notes(tag, repo, previous, raw_log):
    lines = [f"## 更新内容 ({tag})", ""]
    entries = [entry.strip() for entry in raw_log.split("\x1e") if entry.strip()]
    for entry in entries:
        parts = entry.split("\x1f")
        short_sha = parts[0].strip()
        subject = parts[1].strip() if len(parts) > 1 else ""
        body = parts[2].strip() if len(parts) > 2 else ""
        lines.append(f"- {subject} (`{short_sha}`)")
        # Preserve bullet formatting even when a CLI caller supplied literal
        # backslash-n separators; do not decode other escapes in commit text.
        for body_line in body.replace(r"\n- ", "\n- ").splitlines():
            if body_line.strip().startswith("- "):
                lines.append(f"  {body_line.strip()}")
    if not entries:
        lines.append("- 常规维护与构建更新")
    if previous:
        lines += ["", f"**Full Changelog**: https://github.com/{repo}/compare/{previous}...{tag}"]
    return "\n".join(lines) + "\n"


def generate(tag, repo, notes_path, dist):
    previous = previous_binary_release(tag, fetch_releases(repo))
    if previous:
        # A missing or divergent baseline needs maintainer attention; guessing
        # a different baseline can silently omit changes from actual users.
        subprocess.run(["git", "merge-base", "--is-ancestor", previous, tag], check=True)
    revision_range = f"{previous}..{tag}" if previous else tag
    print(f"Release changelog range: {revision_range}")
    notes = render_notes(tag, repo, previous, git("log", "--no-merges", "--format=%h%x1f%s%x1f%b%x1e", revision_range))

    # Verify both expected install artifacts exist before publishing the manifest.
    assets = []
    for extension in ("dmg", "zip"):
        path = dist / f"Finder-X-{tag}-macOS-universal.{extension}"
        if path.stat().st_size == 0:
            raise ValueError(f"Empty release asset: {path}")
        with path.open("rb") as file:
            digest = "sha256:" + hashlib.file_digest(file, "sha256").hexdigest()
        assets.append({"name": path.name, "digest": digest})
    notes_path.write_text(notes, encoding="utf-8")
    manifest = {"tag_name": tag, "body": notes, "assets": assets}
    (dist / "FinderX-update.json").write_text(json.dumps(manifest, ensure_ascii=False), encoding="utf-8")


if __name__ == "__main__":
    generate(os.environ["TAG"], os.environ["GITHUB_REPOSITORY"], Path(os.environ["NOTES"]), Path("dist"))
