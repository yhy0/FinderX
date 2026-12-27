# Spatial Dock native desktop switching QA

## 2026-12-27 read-only baseline (running application)

Production log from 10:00–10:08 local: 26 completed Space changes, all `fast` path. Notification-handler→membership confirmation P50 91.5 ms, P95 201 ms, max 342 ms; full rail render P50 4 ms, max 30 ms; background probe P50 48.5 ms, max 114 ms. These timestamps **do not** measure gesture start, compositor present, or time from visible destination to actionable rail; `spaceCommit` is CPU-side publication. No causal blame for the user's perceived 2s from these timings alone.

Identified avoidable delay paths: a delayed/missed `activeSpaceDidChange` notification could wait for 2-second ordinary membership sampling; if exact native query briefly failed, serial AX compatibility work blocked the subsequent fast probes; stale membership after 1.2s waited for ordinary tick. `screenChanged` also compared safe-area/menu-bar inset changes as if physical screen hardware changed, clearing all panels (not proven to have occurred during the reported switches). Main observer enqueue and the 0.2s membership motion were distinct from native compositor time.

The quality-tree change adds a cheap authoritative identity-only query, sampled at 160 ms while the active runtime has native topology proof. One in-flight query, off-main and independent of AX/full inventory; no work when runtime suspended or private topology unavailable. Exact Space reads still prove membership; partial identity is ignored. A new observed native destination rejects a stale result from a previous probe, and serial AX verification rechecks topology before publication. Public events with unchanged observed ID retain conservative stable confirmation; no duplicate desktop morph. Failure path retires stale controls once and keeps bounded 200→400→600 ms recovery attempts independent of the 2-second ordinary sampling clock. Physical geometry changes still invalidate model, but safe inset/menu-bar changes do not clear the panels. Screen geometry is not used as proof to enable stale window actions.

A separate read-only 30-query timing sample used `SLSCopyManagedDisplaySpaces` (160 ms cadence): P50 1.20 ms, P95 6.23 ms, max 59.13 ms, no window/AX enumeration; a passive 45s observation acquired no user transitions and cannot establish notification latency. Candidate is not installed or used to claim complete end-to-end timing.

## Test and diagnostic paths

```sh
swift test --filter SpatialDockScopeTests
FINDERX_SPATIAL_DOCK_SCOPE_LIVE=1 swift test --skip-build --filter SpatialDockScopeTests/testLiveTransitionReadBypassesOccupiedInteractionQueue
FINDERX_SPACE_TIMING_READ_ONLY=1 xcrun swift Tests/NativeQA/SpaceTimingProbe.swift 30
```

The native XCTest deliberately occupies a disposable serial queue while both the lightweight identity and authoritative transition probes run. It does not move windows or request permissions. The standalone probe (requires explicit environment variable; duration limited to 120s) logs native identity-change observations and `NSWorkspace` notification timestamps/counters, with no window titles, Space/display IDs, screen contents or synthetic input. Production `spaceProbe` logs now include `prepMs` (main-thread app inventory/preflight) and `spaceCommit` includes `trigger` (`workspace`/`topology`). Correlate a signed installed build's timestamps with the user initiating their own switch or a controlled disposable-VM gesture; preserve prior data, do not operate real user applications without authorization.

## Required GUI verification (not complete)

On a dedicated disposable GUI session or after the user authorizes the candidate install and chooses to switch their own desktops: record frame-presented time (or video at known frame cadence), native effective destination, workspace notification, main preflight, verified rail publication, and the first *correct usable* tile. Report median/P95/max separately for OS compositor and FinderX. Include two ordinary desktops, rapid A→B→C and reversal, multiple displays, native fullscreen enter/exit and edge reveal, slow/failed membership, reduced motion, held menu/hover, and no stale actionable windows. Verify unaffected displays remain visually stable. Check CPU/energy alongside timing, because a lower polling interval alone is not sufficient proof of a better product.

## Installed verification, 10:24–10:26 local

User authorized replacement/restart; old lease recovery verified before swap, original app archive checksum verified. New arm64 Release app launched with persistent local signing identity and binary SHA-256 `b2cc3787152c51cca6d44c3f64fa2eced56c6a326afaf2e143770254e4194817`. Original tag remains unchanged.

User then manually switched Spaces. The 45s passive observer acquired 282 identity reads, P50 3.51ms/P95 19.12ms/max 63.86ms, 4 native identity changes. Headless observer received no workspace notifications, but installed application's actual logs did. Sample of first 22 logged destination commits: notification-handler to membership min 63ms, median 89.5ms, max 606ms; render min 1ms, median 4ms, max 26ms. In the 606ms outlier the app watchdog logged a 345ms main-thread stall at the same time; the exact blocking stack was not captured. The OS input-to-animation time was not measured. Passive CG geometry reported Dock-owned temporary same-sized overlay surfaces during desktop transitions, consistent with compositor snapshots but not proof of actual system rail rendering. User's later fullscreen screenshot shows a single FinderX rail, unified running apps and real QQ title and artist; it also reveals an oversized hover-magnified overflow entry. Continued polish should favor fitting direct app targets and never magnify the overflow into a dominant black circle. User has not yet explicitly requested a new layout change.
