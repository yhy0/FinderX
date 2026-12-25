# FinderX launch website : Liquid Universe

A bilingual, buildless product microsite. Brand line: **Your Mac, in motion. / 让你的 Mac，流动起来。**

- `dist/index.html` — landing page, illustrative interactive workspace, product story, film, native UI gallery, feature catalog, source and release links.
- `dist/style.css` — midnight/navy base, blue-violet liquid accents, responsive layout, reduced-motion support.
- `dist/app.js` — layout control, simulated drag/click shelf, local-only demo search, translated copy, screenshot gallery and film player.
- `dist/assets` — genuine FinderX icon, safe synthetic AppKit screenshots, web-optimized video from the film source in `../film/`. No personal user files or device data.
- Native screen assets are isolated actual AppKit test capture; the live webpage is an interpretation, not a Mac app embedded in the browser. Film is an editorial concept cut, not a continuous recording or a performance benchmark.

Open `dist/index.html` or serve `dist/` with a static host. No dependencies, analytics, credential storage, or back end; language preference is the sole localStorage entry. Start a normal local HTTP server on a permitted port to test.

## Launch plan

1. Review private website and film concept cut, naming, Chinese/English copy and accurate UI notes.
2. Capture continuous real app interactions on an isolated demo environment, replacing the editorial motion scenes; add sound only with separately authorized audio-generation workflow or user-provided licensed source.
3. Deploy public site on an approved brand domain or GitHub Pages; wire release downloads to a specific approved release (current buttons intentionally target the release list).
4. Reuse 16:9 video and key product scenes for a 9:16 launch cut, one-feature clips, README embed, and release posts. Do not claim full 120fps until actual presented-frame and pressure tests establish it.

## Share / publication status

First version is a private review preview; don't expose a public domain or publish the app release without approval.

## Validation (2026-12-25)

- Node parse/syntax and DOM integration tests passed: all four layouts, shelf click/dedup/clear, search/filter/empty/close, all four screenshot tabs, bilingual switch, unique IDs, local file links / anchors.
- Run again with `npm install && npm test` from this folder (test-only dependency; actual site has no runtime dependencies).
- Web film 720p H.264, 54 seconds, about 1.8 MB. Full decode verified. Full-resolution 1080p export reproduced by the film renderer.
- Static private-site deployment succeeded. Independent browser access was blocked by Cloudflare in the current browser, so rendered desktop/mobile pixel-level verification is still pending (don't claim that passed).
- SwiftPM manifest parsing and Git whitespace check passed; `marketing/` is excluded from App source/resource discovery.

## Mobile release 2 (2026-12-25)

- Phone-specific layout for <=740px: full-size pane with touch tabs, 44px minimum targets, film-first CTAs, 2-row navigation, one-column feature catalog, full-screen scrollable native screenshots with fit/actual-size toggle, 16px search input and safe-area support.
- Fixed nested `scrollIntoView` moving the hidden-overflow hero itself and exposing a blank area. `overflow:clip` preserves glass masking without nested scrolling.
- Actual Chrome browser via local server: 320×568 English, 390×844 Chinese, 430×932 Chinese, 768×1024 tablet, 1440×900 desktop all reported viewport-sized document width (zero horizontal overflow). Mobile layout/pane selection, shelf, search, 16:9 video playback (54s, 1280×720, inline), image zoom/fit/dismiss and desktop three/four-pane states tested. After the overflow fix, hero scrollTop=0 and note-to-next-section gap=22px. Actual Safari on physical iPhone still requires owner verification.
- DOM integration tests also cover breakpoint transition and gallery modal. CSS/JS asset revision query prevents stale client cache from mixing v1/v2.
