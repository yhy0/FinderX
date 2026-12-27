# Finder X Motion Lab

Open **View → Motion Lab…** (显示 → 动效实验室). The standalone lab uses synthetic rectangles and never performs file operations. Pick Workspace, Navigation, Object flow, Clipboard, or Shelf; compare A (restrained), B (liquid), and C (expressive), or play/reverse repeatedly. Existing production animation tokens and flow-light effects remain untouched.

**Measure 3s** repeatedly plays the selected scene and samples the current screen's native display-link callbacks on macOS 14+. Auto, 60 Hz and 120 Hz requests are clipped to the screen's advertised maximum. FPS, P95 and maximum interval describe main-thread display callback cadence, not compositor/GPU-presented FPS. A hidden view yields no valid result. Reduce Motion skips animation; macOS 13 can still use the previews without native display-link sampling.

The opt-in regression benchmark creates four temporary directories of synthetic files, then runs the actual workspace's layout and focus transitions in a nonactivating panel:

```sh
FINDERX_MOTION_BENCHMARK=1 swift test --filter MotionWorkspaceBenchmarkTests
```

It reports callback cadence and the longest synchronous transition setup. It does not modify the user's workspace. The panel appears briefly, and the fixture directories are removed afterwards. Normal test runs skip this visible benchmark.

For release acceptance, also inspect frame pacing and rendering with Instruments on the real app, especially large directories, multiple monitors, and Reduce Motion. During a presentation/model transition, verify that mouse input cannot fall through to a different live control.

## Local sample (2026-12-25, 120 Hz Retina display)

| Scene | Requested | Observed callbacks/s | P95 interval | Max interval |
| --- | ---: | ---: | ---: | ---: |
| Lightweight lab workspace morph | 60 Hz | 60.00 | 16.75 ms | 17.45 ms |
| Lightweight lab workspace morph | 120 Hz | 120.00 | 8.41 ms | 14.30 ms |
| Real four-pane workspace fixture, after shared snapshot capture | 60 Hz | 58.35 | 26.11 ms | 46.75 ms |
| Real four-pane workspace fixture, after shared snapshot capture | 120 Hz | 108.64 | 23.98 ms | 42.00 ms |

The real workspace benchmark's longest synchronous transition setup was 12.34 ms at 60 Hz and 8.53 ms at 120 Hz. The 120 Hz target is **not consistently met**, and the test logged an Auto Layout constraint-recovery warning when creating its temporary panel. The benchmark passed its functional checks; these results are observations, not a guarantee of smooth rendering across hardware.

## Follow-up: identify missed frames by phase

The opt-in workspace benchmark now separates **idle**, **layout/focus**, and **directory/view change** phases. It records actual display-link timestamps, wall-clock callback intervals, synchronous setup duration, and snapshot cost. A late interval is longer than 1.5 times the requested frame budget; classify it by overlap with a synchronous transition, its following 280ms animation, or neither. These are correlations, not direct GPU measurements.

In a larger 1040×600-point live workspace fixture (different workload from the original baseline), the screen idled at 120.00 callback FPS. Layout/focus stress ran ~80 FPS with an ~80ms mean native snapshot capture; six late intervals overlapped synchronous transition setup. This reproduces even when the concurrent release build is no longer running. The bottleneck is synchronous AppKit capture/layout rather than the animation FPS setting. A per-pane comparison found native 2x capture ~25ms, direct layer.render ~15ms but substantial visual difference, and 1.5x capture ~13ms with a much smaller sampled RGBA difference. We retain AppKit capture and limit *transient* textures to 1.5x (and a bounded area budget); real views remain native Retina.

After the transient snapshot optimization, same-fixture results:

| Real scenario | Before | After | Mean layout snapshot before → after |
| --- | ---: | ---: | ---: |
| Layout/focus, 60 Hz | 41.14 fps | 44.00 fps | 80.49 → 60.07 ms |
| Layout/focus, 120 Hz | 80.00 fps | 86.28 fps | 80.16 → 60.74 ms |
| Directory/view changes, 120 Hz | 107.43 fps | 108.00 fps | — |
| Idle, 120 Hz | 120.00 fps | 120.00 fps | — |

At this historical stage, the stress case remained below the full-refresh target; the live pane design below replaces synchronous capture. Do not claim 120 FPS simply from a display-link setting.

One shared Motion Lab is enough. Add representative scenarios for workspaces, navigation/list grids, clipboard momentum, shelf and file transfers. Actual view benchmarks should cover the same high-frequency flows with synthetic data. For dashboards/desktop widgets/pets, also profile CPU, redraw frequency and idle energy usage instead of forcing constant 120 Hz. Rare settings panels need interaction checks, not their own FPS lab.

## Live pane architecture (2026-12-25)

The workspace no longer captures any CGImage before or during its layout/focus transition. `NSSplitView` is retained as the native divider geometry engine. Each lazily created file pane stays mounted in a persistent clipped view on a sibling canvas. The canvas passes divider gaps through to the real split view. The animation reads only presentation bounds/opacity, then animates position, clipping bounds, and opacity in Core Animation. The real native pane is not stretched and does not reparent; its content is held at a stable size through the morph and reflows once when necessary. Exiting pane observers/data are kept only through the transition, then existing pause/release rules apply. Focus-hidden sibling state is preserved. During the morph the input shield still prevents model/presentation hit-test mismatches; a key/scroll/drag/window-resize interruption settles to real geometry. Reduce Motion and non-visible workspaces settle directly. Other navigation snapshot paths are unchanged.

Same 1040×600, four-pane/24-files-per-pane stress fixture:

| Metric | Bounded snapshot path | Live pane path (first run) | Live pane path (repeat, installed app running) |
|---|---:|---:|---:|
| Layout/focus 60 Hz | 44.00 fps | 58.00 fps | 57.85 fps |
| Layout/focus 120 Hz | 86.28 fps | 110.86 fps | 110.25 fps |
| 120 Hz P95 | — | 11.81 ms | 16.39 ms |
| Longest synchronous layout/focus setup (120 Hz) | > snapshot mean 60.74 ms | 11.00 ms | 9.01 ms |
| Directory/view 120 Hz | 108.00 fps | 107.71 fps | 109.26 fps |

This removes the synchronous capture bottleneck, but does **not** establish stable 120 Hz presentation. Native pane reflow/display work and compositor scheduling remain; the display-link callback cadence is not GPU-presented FPS. For true performance improvement, measure live layout and rasterization separately before further tuning.

Motion Lab's measurement also reports whole-process CPU delta (100% = one fully utilized core), physical footprint start/end, sampled peak, and RSS. It reads at start/end and at most every 0.5s from the existing display-link callbacks; nothing samples continuously when the Lab is closed. Physical footprint is more useful for app memory pressure than RSS alone. The sampled peak can miss brief allocations; neither these numbers nor the FPS isolate the preview scene from other active modules in the process. The real workspace fixture runs in XCTest, with synthetic files and without the app's pet/clipboard/widgets lifecycle.

The isolated prior-snapshot A/B, using the same resource meter, reached 88.17 fps and 38.5% single-core CPU at 120 Hz, with max setup 131.53ms and a sampled footprint peak of 506.8 MiB. The live repeat reached 110.25 fps and 12.9% CPU, setup max 9.01ms, footprint peak 307.2 MiB. Separate-process memory absolute values are sensitive to warmup and allocator state; use the [quality registry and current performance acceptance guidance](qa/README.md) for subsequent measurements.

Final live repeat (including immediate same-turn reversal regression): 110.99 callback fps at 120Hz, 9.9% whole-fixture CPU, setup max 8.72ms, maximum interval 46.07ms. The isolated prior path had 159.38ms maximum interval. The final run's P95 was 19.27ms (idle P95 also 17.96ms), so cadence is still not consistently within 8.33ms. All six Lab/visible tests in that run passed; the wider 48 selected regression tests separately passed.
