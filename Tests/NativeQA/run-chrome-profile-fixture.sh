#!/usr/bin/env bash
# Explicit opt-in: two fake local Chrome profiles and local HTML only.
# Never use the user's real Chrome profile, cookies, Keychain, or account.
set -euo pipefail
project="$(cd "$(dirname "$0")/../.." && pwd)"
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
test -x "$chrome" || { echo "Google Chrome is not installed"; exit 1; }
root="$(mktemp -d "${TMPDIR:-/tmp}/finderx-disposable-profile.XXXXXX")"
pid=""
cleanup() {
    if [[ -n "$pid" ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    rm -rf "$root"
}
trap cleanup EXIT
python3 - "$root" <<'PY'
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
data = root / "data"
data.mkdir()
profiles = {}
for directory, label, title, name in [
    ("Default", "Work Fixture", "FinderX Fixture Work", "work.html"),
    ("Profile 1", "Personal Fixture", "FinderX Fixture Personal", "personal.html"),
]:
    path = data / directory
    path.mkdir()
    (root / name).write_text(f"<!doctype html><title>{title}</title><p>Disposable local fixture</p>")
    (path / "Preferences").write_text(json.dumps({
        "profile": {"name": label, "avatar_index": 0, "using_default_name": False,
                    "using_default_avatar": True},
        "browser": {"has_seen_welcome_page": True},
    }))
    profiles[directory] = {"name": label, "is_using_default_name": False,
                           "avatar_icon": "chrome://theme/IDR_PROFILE_AVATAR_0",
                           "is_using_default_avatar": True}
(data / "Local State").write_text(json.dumps({
    "profile": {"last_used": "Default", "info_cache": profiles},
}))
PY
flags=(--user-data-dir="$root/data" --no-first-run --no-default-browser-check
       --disable-background-networking --disable-sync --disable-component-update
       --disable-extensions --use-mock-keychain)
"$chrome" "${flags[@]}" --profile-directory=Default --new-window "file://$root/work.html" >"$root/chrome.log" 2>&1 &
pid=$!
sleep 3
"$chrome" "${flags[@]}" --profile-directory="Profile 1" --new-window "file://$root/personal.html" >"$root/second.log" 2>&1 &
sleep 3
cd "$project"
FINDERX_CHROME_PROFILE_FIXTURE_PID="$pid" swift test --filter SpatialDockContextMenuTests/testLiveDisposableChromeProfileLabelsWithoutWindowServerTitles | tee "$root/test.log"
# A conditionally skipped test is not positive fixture evidence.
grep -q "CHROME_SYNTHETIC_PROFILES cards=2 verifiedLabels=2 optOutDismissed=true captureNamesRedacted=true" "$root/test.log"
