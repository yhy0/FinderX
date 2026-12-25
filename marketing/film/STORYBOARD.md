# Finder X — Your Mac, in motion.

**Format:** 54 seconds, 1920×1080, 30 fps, H.264 MP4. Silent (no music, sound effects or voice-over). Dark navy editorial framing, electric-blue glass highlights, restrained transitions, and crisp English headline typography.

**Truthfulness:** this is a promotional *concept cut*, not a continuous screen recording. The workspace, enhanced search, directory comparison, and dashboard images are current genuine Finder X AppKit views captured from isolated synthetic fixture data. Editorial composition/zoom/crossfade is not a measured capture of the production animation. The shelf sequence is clearly labelled **CONCEPT MOTION · PRODUCTION LIQUID GEOMETRY**; it depicts rather than records the real water-drop design. The standalone capture never accesses the user's desktop, clipboard history, shelf store, globally indexed Spotlight data or real system telemetry. File-pane free-space text is sanitized; all document names, directories and process values are fabricated. The app icon is the existing Finder X asset.

| Time | Scene | Visual direction | On-screen copy |
| --- | --- | --- | --- |
| 00:00–00:06 | Brand opening | Icon settles over moving midnight-blue glow; bold product mark | Finder X / Your Mac, in motion. |
| 00:06–00:16 | Workspace | Actual native one-, two-, and four-pane fixture captures in a single editorial frame; pane-count chip tracks shot | Space to think. / One window. Many workflows. |
| 00:16–00:25 | File Shelf | Stylized glass shelf with synthetic document cards; droplet uses the exact production `ShelfLiquidMergeGeometry` contour with an editorial approach and arrival | A place between. / Gather files. Keep your workspace moving. |
| 00:25–00:34 | Enhanced Spotlight | Actual synthetic file results with preview; editorial top-anchored reveal | Find the flow. / Surface what matters without losing your place. |
| 00:34–00:42 | Diff | Actual directory difference table using two temporary releases; gentle reveal/push | See what changed. / Compare releases, side by side. |
| 00:42–00:49 | Status | Actual status dashboard with synthetic telemetry and made-up processes | Know your Mac. / The essentials, at a glance. |
| 00:49–00:54 | End card | Product icon, brand line, GitHub CTA | Finder X / Your Mac, in motion. / github.com/yhy0/FinderX |

## Source and reproduction

- `assets/` contains the six sanitized, current-isolated view bitmaps.
- `capture_fixture.swift.txt` contains the opt-in XCTest source for regeneration; the `.txt` suffix avoids inadvertently compiling it into Finder X's SwiftPM executable target.
- `capture.sh [output directory]` copies the fixture to the test target temporarily, opens nonactivating fixture panels, caches only their own views into PNG, and removes the temporary test. It refuses to overwrite a preexisting test file or reuse a preexisting demo content folder.
- `render.swift.txt` is a self-contained Core Graphics / AVFoundation editorial renderer. It references the genuine app icon and compiles alongside the production liquid-vector geometry, not a duplicate approximation.
- `render.sh [output directory]` compiles the renderer and exports the silent MP4. It uses previously captured frames or the bundled sanitized frames if the working directory has none.
- Default output: `/tmp/finderx-launch/FinderX-Your-Mac-in-Motion-1080p.mp4`.

This source does not modify application behavior or install Finder X. For release footage, record actual user-approved demonstration data and production transitions separately, then replace the editorial scenes in a new edit.

## Verified export

- Native fixture test passed, with six PNGs saved. The known AppKit constraint-recovery warning appeared while laying out a temporary test panel; capture completed and all six views were visually checked.
- Final export inspected by ffprobe: **54.000 s**, **1920×1080**, **30/1 fps**, **1,620 frames**, H.264, **32,485,749 bytes**. Exactly one video stream, no audio.
- Full FFmpeg decode (`ffmpeg -v error -i ... -map 0:v -f null -`) exited successfully without decoder errors. Ten frames extracted at 2, 9, 13, 18.5, 19.5, 20.5, 28, 37, 45 and 52 seconds show correctly oriented typography, native synthetic UI, drop approach/fusion/arrival and the final CTA.
- Local QA artifacts: `/tmp/finderx-launch/film-contact.jpg`, `poster.jpg`, `poster-workspace.jpg`, and `ffprobe.json`.
