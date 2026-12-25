#!/bin/zsh
# Generates isolated AppKit view-local synthetic screenshots, never a screen recording.
set -eu
repo="$(cd "$(dirname "$0")/../.." && pwd)"
work="${1:-/tmp/finderx-launch}"
mkdir -p "$work/frames"
fixture="$repo/Tests/RegressionTests/MarketingFilmCaptureTests.swift"
if [[ -e "$fixture" ]]; then
  echo "The fixture path already exists; refusing to overwrite it." >&2
  exit 1
fi
cp "$repo/marketing/film/capture_fixture.swift.txt" "$fixture"
trap 'rm -f "$fixture"' EXIT
cd "$repo"
FINDERX_FILM_CAPTURE_DIR="$work/frames" swift test --jobs 4 --filter MarketingFilmCaptureTests
