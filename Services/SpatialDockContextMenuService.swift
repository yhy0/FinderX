import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Pure geometry helper that places a Dock context menu centered above the
/// clicked icon with a crisp clearance gap, clamped inside the screen's
/// visible frame (matching native macOS Dock menu positioning).
enum SpatialDockContextMenuPosition {
    static let defaultGap: CGFloat = 10
    static let defaultMargin: CGFloat = 8

    /// Returns the screen-space top-left origin to pass to
    /// `NSMenu.popUp(positioning: nil, at: ..., in: nonFlippedView)`.
    static func popUpTopLeftInScreen(
        anchorInScreen: CGPoint,
        menuSize: CGSize,
        visibleFrame: CGRect,
        gap: CGFloat = defaultGap,
        margin: CGFloat = defaultMargin
    ) -> CGPoint {
        guard menuSize.width > 0, menuSize.height > 0 else { return anchorInScreen }
        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - margin - menuSize.width)
        let x = min(max(anchorInScreen.x - menuSize.width / 2, minX), maxX)

        // In non-flipped coordinates (y upward), NSMenu.popUp places the menu's
        // top-left corner at `location`, extending downward by `menuSize.height`.
        // Putting topY at `anchor.y + gap + menuSize.height` aligns the menu's
        // bottom edge cleanly `gap` pt above the Dock icon.
        let desiredTopY = anchorInScreen.y + gap + menuSize.height
        let maxTopY = visibleFrame.maxY - margin
        let minTopY = min(maxTopY, visibleFrame.minY + margin + menuSize.height)
        let y = min(max(desiredTopY, minTopY), maxTopY)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }
}

/// High-value standard app menu action discovered from the target app's
/// Accessibility menu bar (e.g., New Window, New Tab, New Private Window).
struct SpatialDockAppAction: Sendable, Equatable {
    let title: String
    let menuTitle: String
    let itemTitle: String
    let priority: Int
}

/// Pre-fetched context menu data for an application icon so the menu pops up
/// in a single bounded pass without blocking the main thread.
struct SpatialDockAppContextPayload: Sendable {
    let recentDocuments: [URL]
    let quickActions: [SpatialDockAppAction]
}

enum SpatialDockRecentDocuments {
    static let defaultLimit = 8

    /// Parses a macOS `.sfl3` / `.sfl2` NSKeyedArchiver recent-documents plist
    /// without mounting remote volumes or triggering UI prompts.
    static func parseArchiveData(_ data: Data, limit: Int = defaultLimit, verifyExistence: Bool = true) -> [URL] {
        guard !data.isEmpty, limit > 0 else { return [] }
        let unarchiver: NSKeyedUnarchiver
        do {
            unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        } catch {
            return []
        }
        unarchiver.requiresSecureCoding = false
        defer { unarchiver.finishDecoding() }
        guard let root = try? unarchiver.decodeTopLevelObject(forKey: NSKeyedArchiveRootObjectKey) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else {
            return []
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.08
        var seen = Set<String>()
        var urls: [URL] = []
        for entry in items {
            if urls.count >= limit || ProcessInfo.processInfo.systemUptime >= deadline { break }
            guard let bookmark = entry["Bookmark"] as? Data else { continue }
            var stale = false
            guard let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ), url.isFileURL else { continue }
            let standardized = url.standardizedFileURL
            if verifyExistence && !FileManager.default.fileExists(atPath: standardized.path) { continue }
            if seen.insert(standardized.path).inserted {
                urls.append(standardized)
            }
        }
        return urls
    }

    static func recentURLs(bundleIdentifier: String?, limit: Int = defaultLimit) -> [URL] {
        guard let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return []
        }
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments", isDirectory: true)
        let lower = raw.lowercased()
        let candidates = Array(NSOrderedSet(array: [
            "\(lower).sfl3", "\(lower).sfl2", "\(raw).sfl3", "\(raw).sfl2"
        ])) as? [String] ?? []
        for name in candidates {
            let fileURL = base.appendingPathComponent(name, isDirectory: false)
            guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { continue }
            let parsed = parseArchiveData(data, limit: limit)
            if !parsed.isEmpty { return parsed }
        }
        return []
    }
}

enum SpatialDockQuickActions {
    private static let priorityRules: [(priority: Int, titles: Set<String>)] = [
        (0, [
            "新建窗口", "新建访达窗口", "新建浏览器窗口", "新建终端窗口", "新窗口",
            "new window", "new finder window", "new browser window", "new terminal window"
        ]),
        (1, [
            "新建无痕式窗口", "新建无痕窗口", "新建私人窗口", "新建隐私窗口", "新建私密窗口",
            "new incognito window", "new private window", "new inprivate window"
        ]),
        (2, [
            "新建标签页", "新建标签", "新标签页", "new tab"
        ]),
        (3, [
            "新建文稿", "新建备忘录", "new document", "new note"
        ])
    ]

    static func normalizedTitle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("…") || s.hasSuffix(".") {
            s.removeLast()
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func priority(for rawTitle: String) -> Int? {
        let key = normalizedTitle(rawTitle)
        guard !key.isEmpty else { return nil }
        for rule in priorityRules where rule.titles.contains(key) {
            return rule.priority
        }
        return nil
    }

    /// Discovers up to 3 high-signal standard actions (e.g. New Window, New Tab)
    /// from the target app's AX menu bar with a strict time budget.
    static func discover(pid: pid_t, limit: Int = 3) -> [SpatialDockAppAction] {
        if pid == getpid() {
            return [
                SpatialDockAppAction(title: L("新建窗口", "New Window"), menuTitle: "__self__", itemTitle: "newWindow", priority: 0),
                SpatialDockAppAction(title: L("新建标签页", "New Tab"), menuTitle: "__self__", itemTitle: "newTab", priority: 2)
            ]
        }
        guard AXIsProcessTrusted() else { return [] }
        let app = DockWindowActionExecutor.makeAXApp(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var barRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &barRef) == .success,
              let bar = barRef, CFGetTypeID(bar) == AXUIElementGetTypeID() else {
            return []
        }
        let menuBar = unsafeDowncast(bar, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(menuBar, 0.08)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBar, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let topItems = childrenRef as? [AXUIElement], topItems.count > 2 else {
            return []
        }

        let deadline = ProcessInfo.processInfo.systemUptime + 0.14
        var bestByPriority: [Int: SpatialDockAppAction] = [:]

        // Skip Apple menu (0) and App menu (1); inspect File / Shell / first few top menus.
        for menuBarItem in topItems.dropFirst(2).prefix(3) {
            if ProcessInfo.processInfo.systemUptime >= deadline { break }
            AXUIElementSetMessagingTimeout(menuBarItem, 0.06)
            let menuTitle = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: menuBarItem) ?? ""
            var subChildrenRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(menuBarItem, kAXChildrenAttribute as CFString, &subChildrenRef) == .success,
                  let submenus = subChildrenRef as? [AXUIElement], let menu = submenus.first else { continue }
            AXUIElementSetMessagingTimeout(menu, 0.06)
            var itemsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(menu, kAXChildrenAttribute as CFString, &itemsRef) == .success,
                  let items = itemsRef as? [AXUIElement] else { continue }

            for item in items.prefix(24) {
                if ProcessInfo.processInfo.systemUptime >= deadline { break }
                AXUIElementSetMessagingTimeout(item, 0.05)
                guard let rawTitle = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: item),
                      let rank = priority(for: rawTitle),
                      bestByPriority[rank] == nil else { continue }
                var enabledRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(item, kAXEnabledAttribute as CFString, &enabledRef) == .success,
                   let enabled = enabledRef as? NSNumber, !enabled.boolValue {
                    continue
                }
                let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                bestByPriority[rank] = SpatialDockAppAction(
                    title: trimmed,
                    menuTitle: menuTitle,
                    itemTitle: trimmed,
                    priority: rank
                )
            }
            if bestByPriority.count >= limit { break }
        }

        return bestByPriority.values.sorted { $0.priority < $1.priority }.prefix(limit).map { $0 }
    }

    static func perform(_ action: SpatialDockAppAction, pid: pid_t, expectedIdentity: SpatialDockProcessIdentity) {
        if pid == getpid() {
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                switch action.itemTitle {
                case "newWindow":
                    AppDelegate.shared?.openNewWindowFromDock()
                case "newTab":
                    AppDelegate.shared?.openNewTabFromDock()
                default:
                    break
                }
            }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            guard AXIsProcessTrusted(),
                  let running = NSRunningApplication(processIdentifier: pid),
                  !running.isTerminated,
                  SpatialDockProcessIdentity.read(running) == expectedIdentity else { return }
            let app = DockWindowActionExecutor.makeAXApp(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            var barRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &barRef) == .success,
                  let bar = barRef, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return }
            let menuBar = unsafeDowncast(bar, to: AXUIElement.self)
            var childrenRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(menuBar, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                  let topItems = childrenRef as? [AXUIElement], topItems.count > 2 else { return }

            let targetNormalized = normalizedTitle(action.itemTitle)
            for menuBarItem in topItems.dropFirst(2).prefix(4) {
                let menuTitle = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: menuBarItem) ?? ""
                if !action.menuTitle.isEmpty && !menuTitle.isEmpty && menuTitle != action.menuTitle { continue }
                var subRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(menuBarItem, kAXChildrenAttribute as CFString, &subRef) == .success,
                      let submenus = subRef as? [AXUIElement], let menu = submenus.first else { continue }
                var itemsRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(menu, kAXChildrenAttribute as CFString, &itemsRef) == .success,
                      let items = itemsRef as? [AXUIElement] else { continue }
                for item in items.prefix(28) {
                    guard let title = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: item),
                          normalizedTitle(title) == targetNormalized else { continue }
                    _ = running.activate(options: [])
                    _ = AXUIElementPerformAction(item, kAXPressAction as CFString)
                    return
                }
            }
        }
    }
}

enum SpatialDockNativeActions {
    private typealias CoreDockSendNotificationFn = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Int32
    private static let sendDockNotification: CoreDockSendNotificationFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") else { return nil }
        return unsafeBitCast(sym, to: CoreDockSendNotificationFn.self)
    }()

    /// Activates the target application and triggers macOS App Exposé ("Show All Windows").
    @MainActor
    static func showAllWindows(pid: pid_t, expectedIdentity: SpatialDockProcessIdentity) {
        guard let running = NSRunningApplication(processIdentifier: pid),
              !running.isTerminated,
              SpatialDockProcessIdentity.read(running) == expectedIdentity else { return }
        if pid == getpid() {
            NSApp.activate(ignoringOtherApps: true)
        } else {
            _ = running.activate(options: [])
        }
        guard let notify = sendDockNotification else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            _ = notify("com.apple.expose.front.awake" as CFString, nil)
        }
    }

    /// Hides every other running regular application (Option + Hide -> Hide Others).
    @MainActor
    static func hideOtherApplications(except pid: pid_t) {
        if pid == getpid() {
            NSApp.hideOtherApplications(nil)
            return
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isTerminated && app.processIdentifier != pid && !app.isHidden {
            _ = app.hide()
        }
    }

    static func trashHasItems() -> Bool {
        let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: trashURL.path) else { return false }
        return items.contains { $0 != ".DS_Store" }
    }

    @MainActor
    static func promptAndEmptyTrash() {
        guard trashHasItems() else { NSSound.beep(); return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("确定要永久抹掉废纸篓中的项目吗？", "Are you sure you want to permanently erase the items in the Trash?")
        alert.informativeText = L("你不能撤销此操作。", "You can't undo this action.")
        alert.addButton(withTitle: L("清倒废纸篓", "Empty Trash"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            if PermissionManager.finderAutomationStatus(prompt: false) == noErr {
                var error: NSDictionary?
                let script = NSAppleScript(source: "tell application \"Finder\" to empty trash")
                _ = script?.executeAndReturnError(&error)
                if error == nil { return }
            }
            let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
            guard let items = try? FileManager.default.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil) else { return }
            var hadFailure = false
            for item in items where item.lastPathComponent != ".DS_Store" {
                do {
                    try FileManager.default.removeItem(at: item)
                } catch {
                    hadFailure = true
                }
            }
            if hadFailure {
                DispatchQueue.main.async { NSSound.beep() }
            }
        }
    }
}

enum SpatialDockContextMenuService {
    private static let queue = DispatchQueue(label: "com.local.FinderX.spatialDock.contextMenu", qos: .userInitiated)

    static func loadPayload(
        bundleIdentifier: String?,
        runningPID: pid_t?,
        completion: @escaping @MainActor @Sendable (SpatialDockAppContextPayload) -> Void
    ) {
        queue.async {
            let recents = SpatialDockRecentDocuments.recentURLs(bundleIdentifier: bundleIdentifier)
            let actions = runningPID.map { SpatialDockQuickActions.discover(pid: $0) } ?? []
            let payload = SpatialDockAppContextPayload(recentDocuments: recents, quickActions: actions)
            DispatchQueue.main.async { completion(payload) }
        }
    }

    static func smallFileIcon(for url: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let sized = (icon.copy() as? NSImage) ?? icon
        sized.size = NSSize(width: 16, height: 16)
        return sized
    }
}
