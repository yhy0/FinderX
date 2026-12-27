# Dock badge, native background activity, Clipboard card polish — 2026-12-27

## Contract and root causes

Three user-reported real UI examples were reproduced with owned/synthetic
fixtures and bounded read-only macOS Dock accessibility queries.

### Native badges

- NSDockTile's true text label is surfaced by the actual native Dock
  `AXApplicationDockItem` as `AXStatusLabel`. This is runtime observation,
  not a documented guarantee that every tile has this attribute. Read the
  existing Dock via public AXUIElementCopyMultipleAttributeValues only; no
  Notification Center database, message bodies, guessed unread counters,
  private APIs, Dock setting changes or user-app notification mutation.
- Exact installed AXURL is primary; known but different app copies must
  not receive a badge by matching display name or shared bundle identifier.
  A pathless tile may use one unambiguous native bundle. Show numeric,
  symbolic/custom labels (including 0, 99+, NEW); nil means clear. Bound
  arbitrary label length and provide the full normalized accessibility
  label. A partial IPC failure retains only a recent verified snapshot
  (2.5 seconds), then clears. AX denial clears immediately; new valid
  samples recover. Lock/disable/suspend invalidates the generation.
- Sample in a dedicated serial utility queue using the existing watchdog
  (>=0.75 s cadence), batching attributes, bounded per-message timeout and
  total sampling budget. No new repeating timer. Badge-only changes update
  tile artwork and accessibility in place, not rail geometry, icons,
  hover or Space membership. The child badge moves with actual artwork
  during magnification/bounce. Native-style red/white label is upper-right;
  captured pixels verify orientation on a real panel (AppKit layer y is
  top-down, which first produced a bottom-right badge and was corrected).
- Actual disposable regular AppKit app drove native `NSApp.dockTile.badgeLabel`:
  1 → 17 → 99+ → NEW → clear. Production native reader and actual isolated
  FinderX rail consumed those exact values; stable tile identity, no glass
  frame change; repeat no re-raster. Actual screenshot red-pixel position
  tested. Native multi-attribute snapshots (20 reads): P50 4.31ms,
  P95 5.02ms off-main on the integrated run; not system notification
  delivery latency (watchdog cadence is separate).

### Native background activity + hover

- Real system Dock AX exact URL for Obsidian Prism.app had
  `AXIsApplicationRunning=true` and no matching regular NSRunningApplication.
  Production reader and background policy reproduced `running=true,
  regular=false, projected=true`. No helper-name/path guess and no
  fake PID/window or saved pin. Exact native-only positive state adds an
  in-memory dynamic launcher; ordinary app/pin ownership wins; cleared
  evidence removes it. Click uses fresh matching native/regular state and
  normal app URL opening, not Space migration.
- Two-row tooltip shares the native single tooltip surface. Real evidence
  distinguishes foreground, local, elsewhere, minimized, global, fullscreen,
  background; uncertain evidence is conservatively "Running". Complete
  window inventory is reused; no additional window polling. Empty rail
  hides the tooltip. Actual dark/light window capture has 42pt two-line
  and restores 32pt single line, nonactivating. Estimated subtitle
  contrast dark 4.87:1, light 5.25:1, not formal accessibility certification.

### Clipboard cards

- Old quick-action selection lowered the entire footerRow alpha to 0.14
  and drew action pill in the same bottom row. Wrapping label used
  byTruncatingTail, effectively single-line. Footer and action area are
  separate, fixed 248×236pt card; normal AppKit word wrap with last
  visible line truncation. Tests cover selection/deselection/reuse,
  whole (synthetic temporary database) drawer, keyboard selection,
  no content overlap, light and dark backgrounds.
- Owned actual WindowServer card screenshot, 500-character synthetic
  single-line text: selected 6 lines / unselected 8 lines; type, count,
  shortcut remain visible. Integrated real pixels: dark type 5.05:1 and
  count 5.58:1; light type 6.33:1 and count 5.52:1 (background-dependent,
  tested controlled scenes). No actual user clipboard items were read.

## Test entry points

```sh
FINDERX_BADGE_NATIVE=1 FINDERX_DOCK_HOVER_STATUS_LIVE=1 \
FINDERX_CLIPBOARD_VISUAL_QA=1 \
swift test -Xswiftc -D -Xswiftc FINDERX_NATIVE_ACTIVITYKIT \
  --filter 'SpatialDockBadgeTests|SpatialDockHoverStatusTests|ClipboardCardVisualTests'
python3 -B docs/qa/validate_registry.py --base-ref v0.7.0
python3 -B -m unittest discover -s docs/qa -p 'test_*.py'
```

Initial integrated opt-in real imagery and functional suite 11/11 passed
(clipboard 2, badge 5, hover 4); added explicit short-expiry/permission-denial
and recovery policy regression afterwards. User-owned app interaction,
real notification creation/clearing by every third-party app, and complete
signed-app multi-monitor/fullscreen acceptance remain distinct from fixtures.
No actual notification was sent, no real user app opened, no user clipboard
content captured, no installed app changed by this work.

Primary API references:
[Apple AXUIElementCopyMultipleAttributeValues](https://developer.apple.com/documentation/applicationservices/axuielementcopymultipleattributevalues(_:_:_:_:)),
[Apple NSDockTile.badgeLabel](https://developer.apple.com/documentation/appkit/nsdocktile/badgelabel).

Final combined full regression (all three new live fixtures enabled):
**661 tests, 559 passed, 102 conditionally skipped, 0 failures.**
The added bounded timeout/denial/recovery policy passed. Real native
reader P50 4.32ms/P95 11.40ms off-main during the full run with the
release build in parallel. QA registry now covers 195 scenarios (132
partial, 63 missing, 0 fully mapped). Python QA 15/15. New native reader
and badge artwork type-check with macOS SDK 26.5 and host target 13.0.
