#!/usr/bin/env python3
"""Refresh Finder X GitHub statistics in D1 using public data only.

Default: write a SQL file without changing anything remotely.
Use --apply to update the remote D1 database; no Worker deployment is needed.
"""
import argparse
import datetime
import glob
import json
import re
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import urllib.error
import urllib.request

HERE = Path(__file__).resolve().parent
API = "https://api.github.com/repos/yhy0/FinderX"
HEADERS = {"User-Agent": "finderx-site-local-refresh", "Accept": "application/vnd.github+json"}


def get_json(url, accept=None):
    headers = dict(HEADERS)
    if accept:
        headers["Accept"] = accept
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=30) as response:
        return json.load(response)


def get_pages(path, accept=None):
    result = []
    for page in range(1, 4):
        chunk = get_json(f"{API}/{path}?per_page=100&page={page}", accept)
        if not isinstance(chunk, list):
            raise ValueError(f"Unexpected GitHub response for {path}")
        result.extend(chunk)
        if len(chunk) < 100:
            break
    else:
        if path != "events":
                raise ValueError(f"Too many pages for {path}; refusing to save incomplete statistics")
    return result


def wrangler_command():
    local = HERE / "node_modules" / ".bin" / "wrangler"
    if local.exists():
        return [str(local)]
    installed = shutil.which("wrangler")
    if installed:
        return [installed]
    cached = sorted(glob.glob(str(Path.home() / ".npm/_npx/*/node_modules/wrangler/bin/wrangler.js")))
    if cached and shutil.which("node"):
        return [shutil.which("node"), cached[-1]]
    npx = shutil.which("npx")
    if npx:
        return [npx, "wrangler"]
    raise RuntimeError("Wrangler was not found")


def previous_history():
    try:
        data = get_json("https://finderx.fireline.fun/api/stats")
        history = data.get("starHistory")
        if isinstance(history, list):
            return history
    except (OSError, ValueError):
        pass
    return []


def build_history(day_counts, stars, previous, preserve_previous):
    if not day_counts and previous:
        return previous
    counts = dict(day_counts)
    if preserve_previous and counts:
        first = min(counts)
        for row in previous:
            if row["date"] < first:
                counts[row["date"]] = int(row["count"])
    history = []
    cumulative = 0
    for date in sorted(counts):
        count = counts[date]
        cumulative += count
        history.append({"date": date, "count": count, "cumulative": cumulative})
    if history and cumulative != stars:
        last = history[-1]
        delta = stars - cumulative
        today = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
        if last["date"] == today:
            last["count"] = max(0, last["count"] + delta)
            last["cumulative"] = stars
        else:
            history.append({"date": today, "count": max(0, delta), "cumulative": stars})
    return history


def collect():
    repo = get_json(API)
    releases = get_pages("releases")
    stars = repo.get("stargazers_count") or 0
    counts = {}
    previous = []
    try:
        # GitHub may require authentication for the stargazers endpoint.
        gazers = get_pages("stargazers", "application/vnd.github.star+json")
        timestamps = [g["starred_at"] for g in gazers if g.get("starred_at")]
        source = "stargazers"
    except urllib.error.HTTPError as error:
        if error.code not in (401, 403, 404):
            raise
        events = get_pages("events")
        timestamps = [
            e["created_at"] for e in events
            if e.get("type") == "WatchEvent"
            and (e.get("payload") or {}).get("action") == "started"
            and e.get("created_at")
        ]
        source = "events"
        previous = previous_history()
    for timestamp in timestamps:
        day = timestamp[:10]
        counts[day] = counts.get(day, 0) + 1

    ordered = sorted(
        (r for r in releases if r and not r.get("draft")),
        key=lambda r: str(r.get("published_at") or ""),
    )
    rows = []
    total = 0
    for release in ordered:
        downloads = sum((a.get("download_count") or 0) for a in release.get("assets") or [])
        total += downloads
        rows.append({
            "tag": release["tag_name"],
            "publishedAt": release.get("published_at"),
            "downloads": downloads,
            "cumulativeDownloads": total,
        })
    now = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")
    return {
        "fetchedAt": now,
        "stars": stars,
        "forks": repo.get("forks_count") or 0,
        "openIssues": repo.get("open_issues_count") or 0,
        "pushedAt": repo.get("pushed_at"),
        "totalDownloads": total,
        "latestRelease": rows[-1]["tag"] if rows else None,
        "starHistory": build_history(counts, stars, previous, source == "events"),
        "releases": rows,
        "fallback": False,
        "starHistorySource": source,
        "source": "d1-snapshot",
    }


def quote(value):
    return "'" + value.replace("'", "''") + "'"


def sql_for(data):
    payload = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
    return (
        "CREATE TABLE IF NOT EXISTS github_snapshot (\n"
        "  id TEXT PRIMARY KEY,\n"
        "  payload TEXT NOT NULL,\n"
        "  updated_at TEXT NOT NULL\n"
        ");\n"
        "INSERT INTO github_snapshot (id, payload, updated_at) VALUES "
        f"('latest', {quote(payload)}, {quote(data['fetchedAt'])})\n"
        "ON CONFLICT(id) DO UPDATE SET payload = excluded.payload, updated_at = excluded.updated_at\n"
        "WHERE excluded.updated_at >= github_snapshot.updated_at;\n"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="write the snapshot to remote D1")
    parser.add_argument("--output", type=Path, help="save generated SQL to this file")
    parser.add_argument("--json", type=Path, help="save generated JSON to this file")
    args = parser.parse_args()

    data = collect()
    sql = sql_for(data)
    print(f"Stars: {data['stars']}, forks: {data['forks']}, downloads: {data['totalDownloads']}, latest: {data['latestRelease']}")
    if args.json:
        args.json.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    if args.output:
        args.output.write_text(sql, encoding="utf-8")
        print(f"SQL saved to {args.output}")
    if args.apply:
        with tempfile.TemporaryDirectory(prefix="finderx-stats-") as directory:
            path = Path(directory) / "snapshot.sql"
            path.write_text(sql, encoding="utf-8")
            env = dict(os.environ, WRANGLER_SEND_METRICS="false")
            subprocess.run(
                wrangler_command() + [
                    "d1", "execute", "finderx-analytics", "--remote",
                    "--config", str(HERE / "wrangler.jsonc"), "--file", str(path), "--yes",
                ],
                cwd=HERE, env=env, check=True,
            )
        print("D1 snapshot updated. No Worker deployment is required.")
    elif not args.output:
        print(sql, end="")


if __name__ == "__main__":
    main()
