# Native Live Activity / physical notch compatibility (2026-12-27)

## Presentation contract

- One existing HUD activity state, two backends. The system controls where a
  native Live Activity appears. Do not use private WindowServer or arbitrary
  overlays on a verified native Dynamic Island.
- Native progress requires the macOS 27.3+ SDK, runtime availability, a known
  PROLED Dynamic Island model (Mac17,10 / 11 / 12 / 13), the built-in display,
  a registered WidgetKit extension, ActivityKit authorization, and Finder X
  in the foreground at request time. The request must return an active
  ActivityKit session. Existing sessions can update while backgrounded.
- Older/unknown Mac models use the public AppKit physical-notch geometry
  (`safeAreaInsets`, `auxiliaryTopLeftArea`, `auxiliaryTopRightArea`).
  A closed interactive activity occupies exactly the measured camera strip;
  content stays in both shoulders and never behind the physical camera.
  A single tracking region expands existing micro-controls **inside one
  camera-connected black silhouette**; no separately rendered Dock-glass
  capsule under the camera. Non-notch/ordinary HUD still uses Dock glass.
  Native-hardware background/denied requests use the ordinary non-overlapping
  AppKit HUD, rather than drawing over system-owned Dynamic Island content.
  Non-notched displays also retain the ordinary HUD.
- Transient volume/brightness/status/media/meeting events are not used to
  start arbitrary background ActivityKit sessions. Dock activity ownership
  is retained (no duplicate transfer panel).
- A request is attempted once per operation identity; progress delivery is
  coalesced to 1 Hz. State/authorization changes release ownership and
  restore the compatibility view if the operation still exists. Native
  contents contain only generic symbol, progress, cancellation availability
  and random session token; never copy file names/paths into system UI.
  Opening/cancelling validates the current token and operation identity.
  Normal completion, disable, Dock handoff, termination and crash-relaunch
  clean up native ownership. Cancel continues through existing safe
  FileOperationCancellation or archive cancellation callbacks.
- Builds on SDKs below 27.3 omit all ActivityKit code and the WidgetKit extension.
  New builds retain macOS 13 deployment target and weak-link ActivityKit;
  the extension separately has macOS 27.3 deployment target. Build script,
  including fast builds, builds and signs a new extension only on the new SDK.

## Evidence and limitations

**Machine:** Mac16,7, macOS 27.3.1, SDK 27.3 / Xcode 27.3. This computer has a
physical camera notch, not the native PROLED Dynamic Island hardware.

- Full debug regression with native compile flag: 649 tests, 547 passed,
  102 opt-in/conditional skips, 0 failures. Python QA 15 passed.
- Feature registry: 30 workflows / 192 scenarios; 129 partial, 63 missing,
  0 fully mapped. Never infer full signed-app acceptance from unit tests.
- Opt-in real AppKit fixture + controlled HUD glass: 7/7 passed, no constraint
  warnings. Physical panel top confirmed at WindowServer Y=0; collapsed
  32pt matches measured camera clearance; expanded progress 132pt,
  media/meeting expand and fold; actual NSButton cancellation callback and
  transient meter-to-progress recovery pass. Foreground unchanged.
  Captures show actual owned windows; synthetic hover events drive the real
  view's tracking callback, not a physical mouse gesture.
- 30 compact progress model-to-panel deliveries: P50 0.073ms, P95 0.250ms
  (not a GPU frame-rate measurement).
- Actual controlled HUD glass: light-bright 5.49:1 keyline, dark-bright 3.77:1
  keyline, light/dark on dark backdrop 14.22:1 fill. Transmitted luminance
  delta light .914 / dark .599; mean RGB difference against native Dock
  glass reference .0000. This isolates the optical body, not the black
  physical camera bridge or an accessibility certification.
- Widget extension compiled for arm64 and x86_64. Whole host source
  type-check with SDK 26.5 and native flag omitted passed (existing
  AVAssetExportSession Sendable warning only). Full arm64 optimized release
  packaged successfully from an immutable source snapshot matching the
  working tree, including all four extensions, helper and screensaver.
  Nested WidgetKit extension is sandboxed, versions match, ActivityKit
  dylib weak-load; deep strict code-signature verification passed. The
  candidate in the repository is signed with the same existing designated
  requirement as the installed application. No installation/restart,
  commit, push, tag or release was performed.
- Actual production coordinator and actual extension exercised via a uniquely
  identified disposable background host: extension registered, authorization
  false, request declined/fallback, no surviving activity; removed the
  extension/app afterwards. Earlier SDK prototype independently received
  ActivityKit `visibility` from the background with authorization enabled.
  Neither test is evidence of native Dynamic Island display.
- The production native path still needs physical PROLED Mac acceptance
  (actual system rendering, native foreground request/update/end, explicit
  open/cancel, permission revocation, multiple displays/fullscreen).
  The foreground test fixture is opt-in and briefly changes focus; do not
  run while a user is interacting unless authorized.

## Reproduction

```sh
swift test -Xswiftc -D -Xswiftc FINDERX_NATIVE_ACTIVITYKIT
FINDERX_NOTCH_QA=1 FINDERX_HUD_GLASS_QA=1 \
  swift test -Xswiftc -D -Xswiftc FINDERX_NATIVE_ACTIVITYKIT \
  --filter 'IslandPresentationTests|DynamicIslandHUDLegibilityTests'
python3 -B docs/qa/validate_registry.py --base-ref v0.7.0
python3 -B -m unittest discover -s docs/qa -p 'test_*.py'
# SDK 27.3+, disposable registered app; default does not take focus.
docs/qa/native_island_fixture.sh --background
# Explicitly opt in to a foreground fixture, when safe to interrupt:
docs/qa/native_island_fixture.sh --foreground
```

Apple references: [ActivityKit request](https://developer.apple.com/documentation/activitykit/activity/request(attributes:content:pushtype:)),
[WidgetKit strategy](https://developer.apple.com/documentation/widgetkit/developing-a-widgetkit-strategy),
[MacBook Pro model identification](https://support.apple.com/en-us/108052).


## 23:03 user-visible correction: a single island, not two stacked HUDs

The installed 22:44 candidate failed visual acceptance despite passing
geometry/functional tests. The user's real volume screenshot at 22:56
showed the same 63% event twice: a black bridge above a separate optical
capsule with a second speaker icon and segmented bar. The original
acceptance wrongly required Dock glass inside the physical island.

- The geometry, body and compact shoulders now share one opaque camera-
  connected path, with a measured 40pt shoulder on each side and 10pt top
  flare. On Mac16,7 the compact window measures 285 × 32pt, down from
  357pt wide + an extra 44pt meter body. The volume/brightness path stays
  compact with symbol + percentage; mute is 0%. No detached meter.
- Compact media shows artwork/note and playback glyph; meeting shows
  calendar/clock; expanded controls hide the compact shoulders, use the
  same continuous matte silhouette and explicit dark foreground in both
  system appearances. Transfer percentage is not repeated in the action
  row. Larger activities resize the same window from the fixed top edge;
  repeated equal-size updates do not restart the animation. Regular HUD
  and Dock optical materials are unchanged.
- Updated actual-window fixture verifies 63% has exactly one visible
  symbol and value and 32pt height, media compact/expand/fold, transfer
  cancel/restore, and no Dock-glass surface in attached mode. WindowServer
  screenshot pixels at the camera/body seam must be opaque black;
  bottom corner pixels must be transparent. The separate glass fixture
  keeps its actual opposite-backdrop reference comparison.
- 23:03 opt-in actual window + glass tests: 7/7 pass, no constraint
  warnings. Compact progress actions P95 0.153ms measured in fixture;
  not a GPU frame-rate claim. The isolated window capture is real
  WindowServer output, composited over a neutral background for edge
  inspection. Native PROLED hardware acceptance remains outstanding.

### 23:08 interaction and layout final pass

- The first unified-shape stress run found excessive window morphs on
  mixed 20 Hz events (49.68 display-link callbacks/s, synchronous P95
  46.31ms). Frame animation is now reserved for interaction-driven
  expansion/folding of the same mode. Mode changes use one frame update;
  compact meters/media/meeting/transfer update shoulders directly and do
  not create or animate concealed controls.
- First lazy expansion also exposed conflicting constraints when the
  previous child remained attached; the sole `activateOnly` mount path
  detaches old child before attaching the new one. User focus changes
  during window-only tests are distinguished from fixture activation.
- Final opt-in: **8/8 pass, no conflicting constraints**; real WindowServer
  compact/expanded screenshots and matte seam assertions pass. Mixed
  20Hz: 119.40 callbacks/s, frame interval P95 8.36ms, action P95 3.32ms,
  CPU 6.0% one core, 3 drops; transient recovery 2Hz: 119.63 callbacks/s,
  action P95 3.15ms. Compact progress 30 submissions P95 0.120ms.
  These are fixture callback/submission metrics, not compositor GPU FPS.
- Final full Swift regression on the optimized source: 649 total,
  547 passed, 102 conditional/opt-in skips, 0 failures. Python QA
  15/15; registry validation passed. SDK 26.5 type-check of the updated
  public geometry and header view also passed (macOS 13 target).
