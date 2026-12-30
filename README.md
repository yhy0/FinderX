# Finder X

**English** | [简体中文](README_CN.md) | [Interactive Website](https://finderx.fireline.fun/)

> Current version: **v0.7.3** · [GPL-3.0 open source](LICENSE) · macOS 13+ · [WeChat / Alipay support](#support-finder-x)  / [![`☕ Support on Ko-fi`](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/yhy00)
>
> **Finder X is a free, open-source native macOS multi-pane file manager built with Swift + AppKit — zero Electron.** It combines 2-, 3-, and 4-pane file workspaces with built-in clipboard history (with OCR search), a file shelf, enhanced Spotlight search, disk cleaner, folder diff, and hardware telemetry. It also includes system monitoring, AI agent management, and desktop widgets (Swift + AppKit + QuickLookUI + SQLite3 + libarchive + IOKit), with Liquid Glass / frosted glass effects and switchable light and dark themes.

## Installation and Usage

**Download the app (recommended)**

Go to [GitHub Releases](https://github.com/yhy0/FinderX/releases/latest) to download the latest DMG or ZIP (Apple Silicon / Intel, macOS 13+), then move `Finder X.app` to your Applications folder.

**Install with Homebrew**

```bash
brew tap yhy0/finderx https://github.com/yhy0/FinderX
brew install --cask yhy0/finderx/finder-x
```

If Homebrew says the tap is untrusted (Homebrew 7+), run `brew trust --cask yhy0/finderx/finder-x`, then install again.

Update (quit Finder X normally first):

```bash
brew update
brew upgrade --cask yhy0/finderx/finder-x
```

Uninstall:

```bash
brew uninstall --cask yhy0/finderx/finder-x
```

If macOS blocks the app on first launch, go to System Settings → Privacy & Security and choose "Open Anyway". If it still won't launch, verify that the installer came from an official Release, then run `xattr -dr com.apple.quarantine "/Applications/Finder X.app"`.

**Quick start**

- Open Finder X to start using multi-pane file management, disk space analysis, the clipboard drawer (`⌘⇧V`), and enhanced Spotlight (`⌥ Space`).
- For Finder context menus, Dock, window management, keyboard and mouse heatmaps, and other enhancements, grant system permissions as needed in Settings.
- Press `⌥⇧S` or drag files to the edge of the screen to open the file shelf. Hover over the Dynamic Island at the top of the screen to expand controls for music, file transfers, and meetings.

![Finder X multi-pane workspace preview](Resources/Preview.png)

## Core Features

### 1. Multi-Workspace and Multi-Tab File Management
- **2-, 3-, and 4-pane workspaces with independent directory tabs**: Create and duplicate workspace tabs, assign colors to tabs, pin tabs, and **double-click to rename a tab in place**. Tab sessions, sorting preferences, and browsing modes are saved automatically.
- **Native-style sidebar and smooth navigation**: Includes Recents, Favorites (synced with Finder), Locations (iCloud, Google Drive, volume capacity bars, external drives, AirDrop, and Trash), and color tags that sync both ways with Finder. Switch between list and thumbnail views, double-click an empty area to go to the parent folder, and calculate directory sizes with a cache shared across tabs.
- **Efficient file operations**: Transfer files between panes with progress feedback, undo moves and renames with `⌘Z`, batch rename (`F2`), and inspect media metadata in the right-hand inspector. **Focused Search (`⇧⌘F`)** uses both the Spotlight index and multicore streaming search, while pressing Space opens Quick Look (with built-in Quick Look extensions for syntax-highlighted code, HTML, and Markdown).

### 2. System Monitoring, Drive Health, and Smart Fan Control

![Finder X system status and hardware monitoring preview](Resources/Preview-SystemStatus.jpg)

- **Comprehensive hardware telemetry**: Monitor per-core CPU and GPU usage, memory pressure and swap, real-time disk reads and writes, network speeds, battery health and cycle count, and overall system power consumption, along with a complete process list that you can sort and filter.
- **Developer workload view**: Reuses existing process samples to approximately group CPU and RSS usage for Spotlight, compilation and language indexing, AI agents, WindowServer, syncing, backups, containers, and more. It labels sampling coverage and unidentified items, adds no background sampling, and avoids incorrectly attributing system load to a specific project.
- **Native NVMe S.M.A.R.T. drive health**: Reads the internal SSD's remaining life, spare blocks, temperature, and cumulative read/write totals directly through IOKit / NVMeSMARTLib, with no third-party tools required.
- **Smart fan control**: Switch between "System Automatic / Smart Temperature Control / Maximum Cooling"; your choice is remembered automatically. Smart control uses a **Schmitt-trigger hysteresis (fans start at 76°C and stop at 68°C), asymmetric EMA smoothing, and debouncing (14 seconds to start / 7 seconds to cool down, with emergency protection at ≥95°C)**. Under light to moderate everyday loads, the system stays as quiet as native macOS; under heavy loads, the fans ramp up smoothly and drop back promptly once the load decreases.

### 3. Disk Space Analysis, Junk Cleaning, Complete Uninstallation, and Startup Item Management

![Finder X all-in-one junk cleaner and cleanup trends preview](Resources/Preview-JunkCleaner.jpg)

- **Multicore streaming space analysis**: Visualize usage with a treemap and drill down within a second, even while scanning. Lists the largest directories, large files, old downloads, old installers, and development build artifacts (with content previews and protection for active projects).
- **All-in-one junk cleaning and cleanup trends**: Scan system and app caches, browser caches, logs, developer tool and AI caches, and project build artifacts (`node_modules`, `target`, `.build`, `DerivedData`, and other purge candidates) in one place. Only safe items are selected by default, and you can right-click to add items to a whitelist. The size and time of every cleanup are recorded automatically, and the default view shows a line chart of cumulative space freed along with milestone messages.
- **Complete app uninstallation and leftovers**: Scans the app itself and related items in `~/Library`, `~/.xxx`, and `~/.config` (deleting an `.app` from a workspace automatically guides you through a complete uninstall). Also scans for leftovers from previously deleted apps, with built-in protection for system files and developer tools.
- **Startup items and background services**: Lists user- and system-level `LaunchAgents`, `LaunchDaemons`, and `LoginItems` bundled with apps in one place. Resolves the actual executable paths and trigger mechanisms, links each item to its live PID and memory usage, and highlights orphaned startup items. Enable or disable items with one click, press Space to preview the original `.plist`, and clean up leftovers. Finder X itself can also launch silently at login.

### 4. Unified AI Agent Management Center
- **On-demand streaming management for multiple agents**: Supports five ecosystems: **Claude Code / Codex / Cursor / Gemini / Antigravity**. Scans on demand without keeping full logs in memory.
- **Conversations and user input**: Extracts historical user inputs as a stream and exports them to Markdown (`.md`) with one click.
- **Centralized Skills / instruction files / MCP / Artifacts**: Preview and edit `CLAUDE.md` / `GEMINI.md` / `AGENTS.md` in place. Collect Skills, instruction files, and MCP configurations into `~/.agents` with one click and sync them to each agent through symbolic links. Browse and clean up agent artifacts.

### 5. Native Clipboard History Drawer (Enabled by Default, Can Be Disabled Anytime)

![Finder X clipboard history drawer preview](Resources/Preview-Clipboard.jpg)

- **Liquid Glass bottom drawer (`⌘⇧V`)**: Stores deduplicated history locally with native SQLite3. Automatically recognizes text, rich text, images (with Vision OCR full-text search), files, and colors. Clipboard images can also be pasted directly into any workspace directory with `⌘V` and saved as PNG files.
- **Efficient filtering and quick pasting**: Search in real time by type, source app, keyword, or OCR text. Star favorites, pin the drawer, press Space for Quick Look, and use a modifier key + `1–9` to paste instantly. Sensitive content from password managers is skipped automatically, and monitoring can be turned off anytime in Settings → Clipboard.

### 6. Archive Engine, Finder Context Menus, Color-Ink Chinese Zodiac Desktop Pets, and Desktop Widgets

![Finder X color-ink Chinese zodiac spirits (actual procedural rendering)](docs/images/ink-zodiac-light.png)

[Dark background](docs/images/ink-zodiac-dark.png) · [Ink-drop animation keyframes](docs/images/ink-stage-proof.png) · [Design and performance notes](docs/INK_SPIRIT_DESIGN.md)

![Finder X pixel keyboard and mouse heatmap and input statistics preview](Resources/Preview-InputHeatmap.jpg)

- **Multi-format archives and Keychain password vault**: Uses `libarchive` to create, extract, and preview ZIP, 7z, TAR, and other archives. Can automatically try passwords stored in the login Keychain password vault to decrypt archives.
- **Finder and desktop integration**: Includes a native `FinderSync` context menu extension (no Accessibility permission required), with an option to take over the entire Finder context menu (hold `⌘` to temporarily open the native menu).
- **Color-ink Chinese zodiac desktop pets and keyboard/mouse heatmaps**: Distinctive palettes such as celadon, cinnabar, and antique gold, unique poses, ink-drop glass animations, a desktop pet world, and a screensaver. Paper-cut and shadow-puppet art styles are also retained. Includes global keyboard and mouse statistics and a pixel heatmap (only keypress and click counts are recorded; typed content is never recorded).
- **Desktop widgets (optional)**: Liquid Glass system status cards that sit on the wallpaper, **AI quota and productivity widgets** (monitoring usage for Claude Code, OpenAI Codex, Antigravity, Cursor, Gemini CLI, and OpenRouter), and collapsible desktop file boxes (organize by type with one click, with undo support).

### 7. File Shelf: A Floating Staging Area Across Apps
- **Adding files and opening the shelf**: Drag files onto the toolbar badge or the floating shelf. Open it by shaking a file while dragging, dragging to the outer edge of the actual screen or the notch area, pressing `⌥⇧S`, or clicking the badge. Each drag opens the shelf only once, and even small, quick horizontal shakes are recognized. An empty shelf first appears as a lightweight liquid drop target, then expands automatically after you release files into it, floating above other apps.
- **Automatic capture**: New screenshots (from the system screenshot folder, the clipboard, or third-party screenshot tools) and local files copied in any app automatically fly into the shelf along a droplet-shaped arc, with duplicates removed.
- **Automatic collapsing and expanding**: After about 3 seconds of inactivity, the shelf collapses into a Liquid Glass capsule showing the item count and expiration time; if all items are pinned, it shows a pinned state. Hover to expand it. Ongoing dragging, interactions, and previews are not interrupted.
- **Lifecycle and pinning**: By default, unpinned items are cleared after 5 minutes (the duration is configurable, or items can be kept indefinitely). Pause or reset the countdown and pin individual items. Clearing temporary items keeps pinned ones. **Expiration only clears the shelf; it does not delete the original files on disk.** Automatically captured clipboard bitmaps may be saved as app-specific image copies; managed copies that are unreferenced and older than 24 hours are cleaned up at a subsequent launch.
- **Dragging out all files**: Hold "Drag All" to drag every item at once into email, chat, or any other app. You can also select multiple items, press Space to preview, right-click to open an individual item or copy its path, copy all items, or clear the shelf.

### 8. Enhanced Spotlight, Command Palette, and Quick Launcher
- **One place to search your entire Mac (`⌥ Space` by default; the system `⌘ Space` shortcut is unchanged)**: Customize the global shortcut. Search file names or contents using the Spotlight index and multicore streaming disk search, with a real-time Liquid Glass preview panel on the right and separate categories for file search, processes and ports, window management, and more.
- **Quick launcher**: In the app grid, use the four arrow keys to select an app with automatic scrolling across rows, press Return to launch it, or press `⌘↩` to locate the app. When a search term is entered, the up and down keys navigate the results while still supporting text editing and input method composition. Common targets such as the terminal (`⌘T`) and editor (`⌘E`) are supported.
- **Instant calculations and developer tools**: Built-in safe evaluation of mathematical expressions, unit conversion, two-way timestamp conversion, number base conversion, and local password generation. Results appear in real time without pressing Return.
- **Processes, ports, and windows**: Type commands such as `port 8080` or `kill chrome` to list listening ports or processes, then press Return to terminate (`⌥↩` to force quit). You can also search for and run window tiling actions directly.

### 9. Enhanced Quick Look Previews
- **Code and documents**: A single supported UTF-8 source file is displayed with syntax highlighting in a read-only panel. Markdown is rendered offline (tables, local images, and highlighted code blocks). HTML opens in a safe web preview by default and can be switched to source view (page scripts and remote content are disabled).
- **Structured data**: Large JSONL files are decoded as a stream and loaded in pages (200 entries per page) without lag. Press Space for Quick Look in file lists, the file shelf, the clipboard, focused search, and entries inside archives.
- **Continuous browsing**: Use `←` / `→` to move seamlessly between previews of adjacent files, and combine the arrow keys with Return for a fully keyboard-driven workflow.

### 10. Folder / File Comparison and Incremental Sync
- **Directory-level diff**: Compare left and right directory trees side by side, with real-time indicators for left only / right only / newer / different contents / identical. Filter by name or path, verify contents with `SHA-256`, ignore `.git` / `node_modules`, include hidden files, and view live statistics.
- **Four sync strategies**: Left → right incremental update, right → left incremental update, mirror sync, and two-way merge (keeping newer files). Before running, preview conflicts and items to be copied, overwritten, moved to the Trash, or skipped. You can stop a sync at any time.
- **Side-by-side / Git-style file diff**: Drill into any difference for a line-by-line file comparison, with old and new versions highlighted side by side. Jump between changes, show only changed blocks, and confirm overwrites from left → right or right → left. For binary files, differences in size and SHA-256 are shown.

### 11. Liquid Glass, Dynamic Island HUD, and Window Management
- **Three appearance styles**: Switch between native Liquid Glass on macOS 26+ (`NSGlassEffectView`), classic frosted glass (`NSVisualEffectView`), and solid colors. Adjust window-wide transparency in real time; the app automatically adapts to the system's light and dark appearance.
- **Dynamic Island and system HUD**: A floating capsule at the top of the screen shows real-time feedback for fan mode changes, file undo / redo / copy, showing or hiding hidden files, and more. It displays system volume, brightness on a 16-step scale, and what's playing in Apple Music / Spotify using events (no polling, no focus stealing, and no Accessibility calls).
- **Window management**: A native alternative to Magnet / Rectangle with 13 actions (left / right / top / bottom halves, four corners, center, maximize, move to the upper or lower display, and side-by-side with Finder X). Click to record a custom global shortcut for every action, or trigger actions from the command palette.

### 12. System Enhancements You'll Come to Rely On
- **Automatic per-app input source switching**: Listens only for foreground app changes and uses the system's native TIS interfaces. For example, assign ABC to the terminal / VS Code / Cursor and a Chinese input method to WeChat / QQ / Feishu. Depending on your settings, a non-focus-stealing position bubble appears when switching; no Accessibility or key monitoring permission is required.
- **Click a Dock icon again to minimize / restore**: Uses the standard Accessibility minimized attribute to trigger native window minimization, and restores only the exact windows that this service successfully minimized. It does not force Stage Manager to hide windows or hide the Finder desktop. Optional fallback hiding, an excluded apps list, and a Dock hover window title list (disabled by default; AX only, with no screen recording, no screenshots, and no shortcut hijacking) are available.
- **Spaces-aware Dock and Live Activities**: Organizes windows by the current desktop and display. When you switch desktops, the glass base smoothly expands or contracts according to the number of icons, while pinned items and the player move continuously. Folder stacks, hover magnification, and right-click actions are retained. In Settings → Dock & Windows → Persistent Widgets, choose up to two from Now Playing, File Transfers, File Shelf, Agent Apps, Calendar, and System Pressure. Persistent items remain on regular desktops across displays, while automatic activities follow the display you're using. Right-click to pin or hide items, and drag the icon on the left of a widget to reorder it.
- **Dock player**: Once Now Playing is pinned and there's enough space, it shows the song title, artist, and play button directly; hover to reveal the previous and next buttons. For QQ Music, it uses the existing Accessibility permission to read the native playback controls and menus, and updates based on the process's audio output state. Artwork or progress is shown only when the player provides artwork or reliable timing information. See [Spatial Dock](docs/SPATIAL_DOCK.md) for details.
- **Developer index optimization (discovery enabled by default)**: Identifies development caches in open development projects and user-pinned root directories (node_modules, Cargo target, Python __pycache__/virtual environments, and Maven/Gradle build artifacts). Uses bounded scans and coalesced events to refresh automatically, without traversing dependencies, other hidden directories, symbolic links, entire disks, or network mounts. Optionally identifies shared caches for Go, pip/uv, npm/pnpm, Cargo, Gradle, Maven, Xcode, and others; Docker/OrbStack/Colima/Lima data is view-only. A separate custom candidate list supports hidden directories, and Spotlight hit counts can be checked on demand. When new candidates are discovered in the foreground, notifications are combined into the existing Dynamic Island, deduplicated across launches, and never take priority over file transfers. Drag candidate directories in bulk into the system's search privacy settings while keeping source code searchable. Nothing is automatically written to private system configurations, and no files are deleted or renamed. Test methods and results: [Spotlight Index Lab](docs/SPOTLIGHT_INDEX_LAB.md).
- **File dialog companion panel**: Next to native Open / Save panels, type or paste a path to go directly there (`~` is supported), or jump quickly from Favorites, currently open workspace directories, recent paths, and the file shelf.
- **Finder reveal compatibility**: By default, macOS's native "Show in Finder" behavior is preserved. In Settings → Finder Integration, you can enable automatic compatible revealing. It conservatively identifies ordinary non-sandboxed apps based on their signatures and writes individual associations only for apps without an existing reveal preference. Sandboxed, unknown, and system apps retain the native global handler. No polling, no injection, and no permission changes; some apps need to be restarted after enabling or disabling this feature. Disabling it removes only the associations created by Finder X. Turn it off before uninstalling; it does not affect the default handler for opening folders. See [compatibility tests](docs/FINDER_REVEAL_COMPATIBILITY.md) for details.
- **More native touches**: `⌘K` to connect to servers (SMB / AFP / NFS / FTP / WebDAV), `⌘⇧H` to toggle hidden files globally, secure input lock warnings, file undo history, context menu shortcuts for file / folder comparison and light media processing, quick launch of the default terminal / editor, and `Services → Open in Finder X`.

## Build from Source and Run

```bash
chmod +x build_app.sh
./build_app.sh
open "Finder X.app"
```

> Tip: To keep macOS system permissions (Accessibility, Input Monitoring, Full Disk Access, and Automation) after rebuilding locally, go to Keychain Access → Certificate Assistant → Create a Certificate and create a self-signed "Code Signing" certificate with any name (such as `FinderX Local Dev` or your own name). `build_app.sh` automatically detects and prefers a local self-signed certificate. You can also specify one manually: `SIGNING_IDENTITY="Your Certificate Name" ./build_app.sh`.

See the [development guide](DEVELOPMENT.md) for macOS compatibility, native components, and archive verification.

## Support Finder X

**Good software. Good coffee.**

Finder X is free and open source (GPL-3.0). It runs locally, with no ads and no subscription. If it has made every one of your Macs a little better to use, consider buying the developer a coffee or a cup of milk tea:

- **International (Ko-fi / PayPal)**: [☕ Buy me a coffee on Ko-fi](https://ko-fi.com/yhy00)
- **Mainland China (scan with WeChat / Alipay)**:

<table>
  <tr>
    <td align="center">
      <img src="Resources/Support/wechat_sponsor.jpg" width="200" alt="WeChat support QR code" /><br />
      <sub><b>WeChat</b></sub>
    </td>
    <td align="center">
      <img src="Resources/Support/alipay_sponsor.jpg" width="200" alt="Alipay support QR code" /><br />
      <sub><b>Alipay</b></sub>
    </td>
  </tr>
</table>

> Support is entirely voluntary and does not affect any features. Independent software, supported by people like you.

## Security

To report a security vulnerability, see the [security policy](SECURITY.md).

## License and Copyright

- Since the license change, this project's source code has been released under the [GNU General Public License v3.0 (GPL-3.0)](LICENSE). Versions up to and including v0.6.9 remain under the MIT license under which they were released.
- **Rights reserved for the name and icon**: All rights to the "Finder X" name, the app icon (`Resources/AppIcon.png`), and branding are reserved and are not included in the open-source license for the code. Without permission, you may not use the "Finder X" name or the original icon to repackage and distribute the app or publish it to an app store.
- For commercial closed-source licensing or custom enterprise development, contact the developer to obtain a separate license.
