# Finder X

**English** | [简体中文](README_CN.md) | [Interactive Website](https://finderx.fireline.fun/)

**A free, open-source native macOS multi-pane file manager with everyday utilities built in — written in Swift + AppKit, with no Electron.**

[![Version v0.7.3](https://img.shields.io/badge/version-v0.7.3-blue.svg)](https://github.com/yhy0/FinderX/releases/latest) [![GitHub Downloads](https://img.shields.io/github/downloads/yhy0/FinderX/total?label=downloads&color=brightgreen)](https://github.com/yhy0/FinderX/releases) [![GitHub Stars](https://img.shields.io/github/stars/yhy0/FinderX?style=flat&label=stars&color=yellow)](https://github.com/yhy0/FinderX/stargazers) [![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-green.svg)](LICENSE) ![macOS 13+](https://img.shields.io/badge/macOS-13%2B-lightgrey.svg) [![Support on Ko-fi](https://img.shields.io/badge/Ko--fi-Support-FF5E5B.svg)](https://ko-fi.com/yhy00)

![Finder X multi-pane workspace preview](Resources/Preview.png)

## Highlights

- **Multi-pane workspaces**: Work in 2, 3, or 4 panes with persistent tabs, Finder-synced favorites and tags, batch rename (`F2`), and enhanced Quick Look (`Space`).
- **Clipboard History (`⌘⇧V`)**: Search text, images (including OCR), files, and colors; pin favorites for reuse.
- **File Shelf (`⌥⇧S`) & Enhanced Spotlight (`⌥ Space`)**: Stage files across apps, search your Mac, and run quick commands.
- **Space Analyzer & Junk Cleaner**: Find large files, remove caches, and completely uninstall apps and their leftovers.
- **Folder Diff & Sync**: Compare folders and files, preview conflicts, and sync changes.
- **System Telemetry**: Monitor CPU, memory, disk, network, battery, and processes, with drive health checks and fan control.
- **Liquid Glass UI**: Adapts to light and dark mode, with frosted glass and solid color options.

**Clipboard History (`⌘⇧V`)**

![Finder X clipboard history drawer](Resources/Preview-Clipboard.jpg)

<details open>
<summary>More screenshots: Junk Cleaner & System Status</summary>

**Space Analyzer & Junk Cleaner**

![Finder X junk cleaner](Resources/Preview-JunkCleaner.jpg)

**System Telemetry & Hardware Monitor**

![Finder X system status monitor](Resources/Preview-SystemStatus.jpg)

</details>

<details open>
<summary>More features</summary>

- Create, extract, and preview ZIP, 7z, and TAR archives; connect to servers with `⌘K`.
- Finder context menus, a Dynamic Island, customizable Dock, window management, and desktop widgets.
- Manage AI agent configurations, Skills, and MCP settings for Claude Code, Codex, Cursor, Gemini, and more.
- See the [Spatial Dock](docs/SPATIAL_DOCK.md), [Spotlight index](docs/SPOTLIGHT_INDEX_LAB.md), and [Finder reveal compatibility](docs/FINDER_REVEAL_COMPATIBILITY.md) docs for details.

</details>

## Install

Download the DMG or ZIP from [GitHub Releases](https://github.com/yhy0/FinderX/releases/latest) (Apple Silicon / Intel, macOS 13+) and move `Finder X.app` to Applications. Or install with Homebrew:

```bash
brew tap yhy0/finderx https://github.com/yhy0/FinderX
brew install --cask yhy0/finderx/finder-x
```

- If macOS blocks the app on first launch, go to **System Settings → Privacy & Security** and choose **Open Anyway**.
- If Homebrew 7+ reports an untrusted tap, run `brew trust --cask yhy0/finderx/finder-x` and install again.

<details open>
<summary>Update or uninstall with Homebrew</summary>

Quit Finder X before updating:

```bash
brew update
brew upgrade --cask yhy0/finderx/finder-x
```

Uninstall (if you enabled [Finder reveal compatibility](docs/FINDER_REVEAL_COMPATIBILITY.md), turn it off first):

```bash
brew uninstall --cask yhy0/finderx/finder-x
```

</details>

## Build from Source

```bash
chmod +x build_app.sh
./build_app.sh
open "Finder X.app"
```

See the [development guide](DEVELOPMENT.md) for requirements, code signing, and testing.

## Security & Privacy

Finder X runs locally, with no ads and no analytics; system permissions are requested only as needed. To report a vulnerability privately, see the [security policy](SECURITY.md).

## Support Finder X

Finder X is free, with no ads or subscriptions. If you find it useful, [☕ buy me a coffee on Ko-fi](https://ko-fi.com/yhy00) or scan a code below.

<table>
  <tr>
    <td align="center"><img src="Resources/Support/wechat_sponsor.jpg" width="200" alt="WeChat" /><br /><sub><b>WeChat</b></sub></td>
    <td align="center"><img src="Resources/Support/alipay_sponsor.jpg" width="200" alt="Alipay" /><br /><sub><b>Alipay</b></sub></td>
  </tr>
</table>

Support is voluntary and does not affect any features.

## License

The current version is licensed under [GPL-3.0](LICENSE); v0.6.9 and earlier releases remain under MIT. The **Finder X** name, app icon, and branding are not covered by the code license and require permission for repackaging or distribution. Contact the developer for commercial closed-source licensing or custom enterprise development.

## Star History

<a href="https://star-history.com/#yhy0/FinderX&Date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=yhy0%2Ffinderx&type=Date&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=yhy0%2Ffinderx&type=Date" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=yhy0%2Ffinderx&type=Date" />
 </picture>
</a>
