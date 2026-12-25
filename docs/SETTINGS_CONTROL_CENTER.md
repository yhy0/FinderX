# Settings Control Center

December 25, 2026 — replaces the flat ten-item settings toolbar with a native
AppKit, searchable six-group sidebar. The existing preference values, persistence
keys, permissions, feature services, and GlassSurfaceView/SpaceRoundedCardView
visual system remain in place.

## Information architecture

| Group | Routes | Existing controls |
| --- | --- | --- |
| Basics | General, Appearance | Language, login item, menu bar, material, translucency, fonts |
| Files | File Browsing, Archives, Finder Integration | Key behavior, deletion confirmation, folder size/thumbnail, compression/extraction/password book, default viewer, external paths, Finder extension/right-click/dialog |
| Productivity | Search & Commands, Clipboard, File Shelf, Shortcuts & Launch | Palette, clipboard behavior/privacy/retention, Shelf lifecycle & screenshot/file capture, terminal/editor, clipboard and built-in shortcuts |
| System Enhancements | Dock & Windows, Dynamic Island, Input Source, Device Presence | Native Dock actions/hover/exclusions, window snapping, HUD, per-app input rules, shared Presence settings and trusted-device management |
| Maintenance | Storage Cleanup, Developer Index Guard, Performance & Fans | Analysis thresholds and cleanup workspace link, index discovery/reminder/candidate manager, fan helper and live dashboard link |
| Other | Permissions & Privacy, Advanced & Debug, About | Permission-to-feature mapping, debug logs, updates |

Search and window shortcut editors are canonical, not duplicated: the shortcuts
page links to their actual settings. Clipboard drawer and existing menu entry
points route by stable identifiers instead of numeric tab indexes. Presence
reuses the existing view/service with an embedded layout (no nested scroll);
presentation and discovery ownership are scoped to the route. Its original
workspace screen remains available. RSSI tuning and custom window shortcuts are
collapsed by default in settings and can be automatically opened by search.
Cleanup / performance links explicitly activate the relevant existing hub
section (without changing the existing workspace directory or initiating a
cleanup). Selecting settings pages alone does not start BLE discovery, filesystem
scans, indexing probes, or system monitoring.

## Navigation and search

- Fixed 198 pt sidebar plus 660 pt default content region; initial window
  858 × 660 pt, minimum width 758 pt. User resizing is supported. Page changes
  do not resize the window. Legacy (always-visible) scrollbars reserve their
  native gutter rather than changing the document width during a layout pass;
  overlay scrollers retain the system behavior.
- Search uses the actual static preference row titles/descriptions, section
  headings and maintained aliases; no filesystem, Spotlight, network, device
  discovery, or dynamic application/device-list indexing. Related category
  matches are suppressed when a more specific result is available, unless the
  category title itself matches. Results show a breadcrumb, accept click or
  Return, support Up/Down and Escape, expand a collapsed group when appropriate,
  and scroll to/highlight the actual target. Command-F focuses the search field.
- One glass workspace backdrop and one glass sidebar; only the current
  document is mounted. A short live opacity transition uses no screenshot,
  renderer, repeating timer, or event tap, and respects Reduce Motion.
- Shortcut recording is cancelled when its page is detached, when search
  replaces its page, or when the settings window resigns key/closes. Actual
  language changes rebuild localized content, sidebar, and search index together
  while retaining the selected route and current window frame.

## Verification

Run `swift test --filter SettingsLayoutTests`. Optional
`FINDERX_SETTINGS_CAPTURE_DIR=/tmp/finderx-settings-layout` captures the actual
offscreen AppKit view hierarchy; this does not install or launch Finder X.

- Six dedicated regression tests, all passed.
- 19 pages plus return-to-General: 320 route/width transitions
  (Chinese + English, overlay + legacy scrollers, widths 858/758/1058/858 pt).
  Verified window width, viewport/document width, no horizontal scroll,
  visible control bounds with synthetic long app names and paths, and compact
  shortcut controls. Traditional scrollbar gutter was caught in the complete
  suite and addressed; both scroller modes are now forced in the isolated test.
- Actual search navigation exercised `node_modules`, RSSI, Dock hover,
  Bluetooth, archive compression level, window shortcuts, empty results,
  keyboard Return, and exclusion of synthetic user-specific app labels.
  Verified collapsed groups open and target rows enter the document viewport.
- Captured 38 language/page layouts plus search and dark-appearance samples.
  Synthetic offscreen captures demonstrate the actual controls and do not claim
  real OS permission changes or an installed-app hardware interaction test.
- Full regression: 234 definitions, 219 passed, 15 opt-in skipped, 0 failures.
  Production compilation passed (88.89 s). No installed app replacement,
  settings migration, commit, or push was performed.
