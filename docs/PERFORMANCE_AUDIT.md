# Finder X CPU & memory audit

2026-12-25, local 120 Hz Retina Mac. Values below use CPU as a percentage of one CPU core (100% = one full core), and physical memory footprint in MiB rather than equating it to RSS. No settings were toggled for these measurements; no user files were accessed by the fixture. This is a baseline and prioritization, not a claim of leak-free operation or a full app release benchmark.

## Observations from the installed app

The running app was the existing 23:51:31 installation, **not** the newly edited live-pane checkout. Pixel Pet and desktop widgets were enabled; debug/self-performance telemetry was enabled. We did not control user activity or force the app into a specific state.

| Measurement | Observation |
|---|---|
| Existing 60s heartbeats, 00:00–00:11 (12 samples) | CPU 8.5–11.8%, mean 9.55%; footprint 146.2–154.8 MiB, mean 149.8; RSS 220–224.5 MiB |
| Installed app naturally started 00:35, then observed in background | CPU commonly 9–14%; steady footprint ~178–190 MiB, RSS ~264–271 MiB, 20–24 threads |
| 00:37:01 heartbeat | CPU 12.4%, footprint 178 MiB, RSS 263.9 MiB; pet 472 frames/min, avg render time 6.63ms, max 27.29ms |
| Transient memory | Process footprint peaked ~324 MiB but recovered to ~179 MiB; no monotonic increase established in this short observation |
| FinderSync extension alone | CPU 0.0% over six samples, footprint 6.4 MiB, RSS 22.1 MiB |

A read-only 5-second process stack sample after the fixture finished found the `PetCanvasRender` queue most active among sampled application work (~226 active stack samples); `sysmon.sample` was next (~83). Core Graphics rasterization was prominent. The installed binary is stripped: stack sample counts are not percentages of CPU and do not establish the precise cost of any function. Whole-process CPU also includes other modules and debug watchdog overhead. Compare pet/widgets on and off in controlled 60s runs before attributing deltas.

## Live workspace fixture

The XCTest fixture creates four temporary directories with 24 files each. It exercises real native file-pane controllers in a 1040×600-point nonactivating panel, not the installed app or full app lifecycle. Results include display-link instrumentation and XCTest overhead.

| Scene, 120Hz | Callback FPS (run 1 / run 2) | Whole fixture CPU (run 1 / run 2) | Physical footprint |
|---|---:|---:|---|
| Idle | 120.0 / 118.9 | 3.6% / 1.8% | ~188 MiB after settling |
| Repeated layout/focus | 110.9 / 110.3 | 14.8% / 12.9% | ~188 MiB start; ~307–308 MiB sampled peak |
| Directory / list-grid | 107.7 / 109.3 | 16.1% / 12.8% | ~312 MiB sampled peak, ~196 MiB end |

The memory spike recovers substantially after layout stress; it warrants attribution to native view/layer allocations and cached surfaces rather than assuming retained screenshots or a leak. The live layout removes explicit full-workspace CGImage allocation. Sampled peak is not a guaranteed instantaneous maximum. An isolated copy using the prior bounded-snapshot workspace implementation, with the same resource meter and near-identical fixture (four panes/24 files and same refresh cadence), was also tested with the installed app running. This is a process-level A/B, not an allocation trace. The prior and live fixtures are separate XCTest processes; warmup and virtual-memory accounting can vary.

| Layout/focus at 120 Hz | Prior snapshot | Live pane (repeat) |
|---|---:|---:|
| Display callback rate | 88.17 fps | 110.25 fps |
| Whole fixture CPU | 38.5% | 12.9% |
| Max synchronous setup | 131.53 ms | 9.01 ms |
| Settled footprint before stress | 363.1 MiB | 187.7 MiB |
| Sampled peak during stress | 506.8 MiB | 307.2 MiB |
| Peak minus starting footprint | 143.7 MiB | 119.5 MiB |

The direction is favorable for CPU and footprint as well as cadence. Do not interpret the absolute ~200 MiB process-peak difference as an exact production saving; snapshots, working set, allocator and separate-process state differ. The lower incremental peak is a more conservative comparison. Capture-specific cost is removed by construction; a release build allocation trace is still needed to attribute all memory differences.

## Priorities

1. **P0: Measure as one system.** Reuse existing `DebugLogService` self-telemetry and the on-demand Motion Lab (no new always-on sampler). Run release builds for 60s each: hidden/foreground, pet and widgets on/off, idle with clipboard enabled/disabled, each actual high-frequency operation. Keep CPU p50/p95, footprint plateau/peak/recovery, wakeups and frame pacing. Use Xcode Instruments Time Profiler and Allocations/VM Tracker if the numbers point to an expensive component.
2. **P1: Pixel Pet and widgets.** Sampled active work points at rasterization in `PixelPetPanel` and `SystemMonitorService`. Retain the current appearance, adaptive pet FPS, single-flight render queue and reusable context. Avoid rendering identical static frames, and evaluate sampling frequency/visibility of the system monitor. Validate user-facing behavior and CPU delta with A/B before changing frequency or rendering quality.
3. **P1: Combine pasteboard observers.** `ClipboardMonitorService` polls every 0.5s, `ShelfAutoCaptureService` every 0.45s. A shared, tolerance-aware change-count watcher can reduce redundant wakeups from ~4.2/s to ~2/s while preserving per-consumer content handling and capture semantics. No change is made to clipboard privacy or history retention in this audit.
4. **P1: Lifecycle and memory.** Inactive workspace tabs already pause data updates; preserve navigation, selection and scroll state. Minimized/invisible windows should suspend unnecessary UI work; consider a bounded cold-tab LRU only after measuring retained view trees. Focus-hidden panes intentionally retain state; separate data observation from UI lifetime rather than dropping that state. Use byte-cost budgets for shelf/pet decoded image caches, not just item counts. Existing directory sharing, icon/thumbnail bounded caches, memory-pressure response and clipboard drawer delayed surface release are valuable and should remain.
5. **P2: Other periodic work.** Prefer a nearest-expiry timer for hidden shelf TTL instead of per-second scanning; visible countdown can keep its 1Hz display. Avoid polling BatteryGuard when disabled. The new Presence feature's duplicate Bluetooth advertisements can be bursty; batch/filter on its background queue without weakening lock/unlock safety or responsiveness, and benchmark it independently.

Proposed acceptance gates (targets, not measurements): basic file browser idle without opt-in overlays ≤2% one-core CPU after warmup; background/hidden tabs must not continuously redraw; no unbounded memory growth across 100 navigation/layout/clipboard operations; memory plateaus or returns near its baseline after inactivity; 120Hz motion must be checked alongside CPU and footprint, not at their expense. Do not remove the flowing border, transparency, pet behavior or other signature features just to improve a number.

A final repeat after preventing redundant focus button updates / handling immediate reversal reached 110.99 fps, 9.9% fixture CPU, 8.72ms setup maximum and 285.1 MiB sampled peak (166.9 MiB starting footprint). Its P95 callback interval was 19.27ms; idle P95 was also 17.96ms while the installed app was running. Hence a stable 120Hz rendering claim is still unwarranted even with the capture bottleneck gone. Native constraint-recovery warnings appeared in both old and new test fixtures and should be investigated independently. The visible regression passed actual divider hit-testing, live host identity, focus ratio restore, immediate and mid-flight reversals, and final geometry; 48 ordinary selected regression tests also passed.
