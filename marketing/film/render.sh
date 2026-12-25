#!/bin/zsh
# Silent editorial concept using local synthetic fixture captures and the original app icon.
set -eu
repo="$(cd "$(dirname "$0")/../.." && pwd)"
work="${1:-/tmp/finderx-launch}"
mkdir -p "$work"
if [[ ! -f "$work/frames/workspace-four.png" ]]; then
  mkdir -p "$work/frames"
  cp "$repo/marketing/film/assets/"*.png "$work/frames/"
fi
cp "$repo/marketing/film/render.swift.txt" "$work/main.swift"
swiftc -O "$work/main.swift" "$repo/Views/Components/ShelfLiquidMergeGeometry.swift" -framework AppKit -framework AVFoundation -framework CoreVideo -framework ImageIO -o "$work/render-film"
"$work/render-film" "$work/frames" "$repo/Resources/AppIcon.png" "$work/FinderX-Your-Mac-in-Motion-1080p.mp4"
