import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Recovery changes the Dock lease, not any individual application or activity.
enum SpatialDockContextMenuScope: Equatable {
    case item
    case dockBackground

    func showsNativeDockRestore(hidesNativeDock: Bool) -> Bool {
        self == .dockBackground && hidesNativeDock
    }
}

/// Pure geometry helper that places a Dock context menu centered above the
/// clicked icon with a crisp clearance gap, clamped inside the screen's
/// visible frame (matching native macOS Dock menu positioning).
enum SpatialDockContextMenuPosition {
    static let defaultGap: CGFloat = 10
    static let defaultMargin: CGFloat = 8

    /// NSMenu.size includes modifier-only alternates even though AppKit's
    /// tracking window replaces their preceding item instead of showing them
    /// together. Measure a fresh menu using the exact currently visible rows.
    /// Hiding alternates on a copy is not sufficient: AppKit caches the size.
    @MainActor
    static func visibleMenuSize(_ menu: NSMenu, modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) -> CGSize {
        let measuringMenu = NSMenu(title: menu.title)
        measuringMenu.autoenablesItems = false
        measuringMenu.font = menu.font
        var visible: [NSMenuItem] = []
        var primaryIndex: Int?
        for item in menu.items where !item.isHidden {
            if item.isSeparatorItem {
                primaryIndex = nil
                if visible.last?.isSeparatorItem == false { visible.append(item) }
            } else if item.isAlternate {
                let mask = item.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift])
                if let index = primaryIndex, !mask.isEmpty, modifiers.contains(mask) {
                    visible[index] = item
                }
            } else {
                primaryIndex = visible.count
                visible.append(item)
            }
        }
        if visible.last?.isSeparatorItem == true { visible.removeLast() }
        for item in visible {
            guard !item.isSeparatorItem else { measuringMenu.addItem(.separator()); continue }
            let row = item.copy() as! NSMenuItem
            row.isAlternate = false
            measuringMenu.addItem(row)
        }
        measuringMenu.update()
        return measuringMenu.size
    }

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
    static var defaultLimit: Int {
        let configured = UserDefaults.standard.object(forKey: "NSRecentDocumentsLimit") as? NSNumber
        return min(20, max(0, configured?.intValue ?? 10))
    }
    private static let maxArchiveBytes = 2 * 1024 * 1024

    /// Parses macOS .sfl4/.sfl3/.sfl2 NSKeyedArchiver recent-document
    /// lists without invoking arbitrary archived classes or mounting volumes.
    static func parseArchiveData(_ data: Data, limit: Int = defaultLimit, verifyExistence: Bool = true) -> [URL] {
        guard !data.isEmpty, data.count <= maxArchiveBytes, limit > 0 else { return [] }
        let classes: [AnyClass] = [NSDictionary.self, NSArray.self, NSString.self,
                                   NSData.self, NSNumber.self, NSDate.self, NSUUID.self, NSNull.self, NSURL.self]
        guard let root = (try? NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: data)) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.08
        var seen = Set<String>()
        var urls: [URL] = []
        for entry in items {
            if urls.count >= min(limit, 20) || ProcessInfo.processInfo.systemUptime >= deadline { break }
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
            if seen.insert(standardized.path).inserted { urls.append(standardized) }
        }
        return urls
    }

    static func recentURLs(bundleIdentifier: String?, limit: Int = defaultLimit,
                           baseDirectory: URL? = nil) -> [URL] {
        guard limit > 0, let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              raw.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-").contains($0) }) else {
            return []
        }
        let base = baseDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments", isDirectory: true)
        let identities = Array(NSOrderedSet(array: [raw.lowercased(), raw])) as? [String] ?? []
        // The new archive is authoritative, even if the user has cleared its
        // items. Never resurrect old history from a previous format.
        for version in ["sfl4", "sfl3", "sfl2"] {
            for identifier in identities {
                let url = base.appendingPathComponent("\(identifier).\(version)", isDirectory: false)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                      size <= maxArchiveBytes,
                      let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
                return parseArchiveData(data, limit: limit)
            }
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

    /// Automatic current-Space opens must be stricter than an explicitly
    /// selected context menu action. An ellipsis may open a chooser instead.
    static func isEligibleNewWindowAction(title: String, role: String?, enabled: Bool?, actionNames: [String]) -> Bool {
        let key = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return priorityRules.first(where: { $0.priority == 0 })?.titles.contains(key) == true &&
            role == kAXMenuItemRole && enabled == true && actionNames.contains(kAXPressAction)
    }

    /// Invoked only by the caller's background queue after it establishes
    /// that the target has no eligible local window. Never activate before
    /// pressing; the app and WindowServer ultimately choose window placement.
    /// False includes uncertain AX results; callers must not activate as a
    /// fallback or blindly repeat an operation that may have been delivered.
    static func requestNewWindowWithoutActivating(pid: pid_t, expectedIdentity: SpatialDockProcessIdentity,
                                                   shouldProceed: () -> Bool) -> Bool {
        guard pid > 0, pid != getpid(), AXIsProcessTrusted(), shouldProceed(),
              let running = NSRunningApplication(processIdentifier: pid), !running.isTerminated,
              SpatialDockProcessIdentity.read(running) == expectedIdentity else { return false }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.65
        func prepare(_ element: AXUIElement) -> Bool {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return false }
            return AXUIElementSetMessagingTimeout(element, Float(min(remaining, 0.06))) == .success
        }
        func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
            guard prepare(element) else { return nil }
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
            return value
        }
        func eligible(_ item: AXUIElement, title: String) -> Bool {
            guard let role = copy(item, kAXRoleAttribute) as? String,
                  let enabled = copy(item, kAXEnabledAttribute) as? NSNumber,
                  prepare(item) else { return false }
            var names: CFArray?
            guard AXUIElementCopyActionNames(item, &names) == .success, let actions = names as? [String] else { return false }
            return isEligibleNewWindowAction(title: title, role: role, enabled: enabled.boolValue, actionNames: actions)
        }
        let app = AXUIElementCreateApplication(pid)
        guard let bar = copy(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let menus = copy(unsafeDowncast(bar, to: AXUIElement.self), kAXChildrenAttribute) as? [AXUIElement],
              menus.count > 2, menus.count <= 32 else { return false }
        // Inspect only direct items of the first few top-level app menus.
        // Never traverse document/window contents or recurse through submenus.
        for menuBarItem in menus.dropFirst(2).prefix(4) {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
            guard let submenus = copy(menuBarItem, kAXChildrenAttribute) as? [AXUIElement],
                  let menu = submenus.first,
                  copy(menu, kAXRoleAttribute) as? String == kAXMenuRole,
                  let items = copy(menu, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for item in items.prefix(28) {
                guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
                guard let title = copy(item, kAXTitleAttribute) as? String,
                      priority(for: title) == 0,
                      eligible(item, title: title) else { continue }
                // A menu item or app may be replaced while scanning. Validate
                // the AX owner, process identity, timing and caller's current
                // Space/generation gate immediately before sending AXPress.
                var itemPID: pid_t = 0
                guard AXUIElementGetPid(item, &itemPID) == .success, itemPID == pid,
                      let latestTitle = copy(item, kAXTitleAttribute) as? String,
                      normalizedTitle(latestTitle) == normalizedTitle(title),
                      eligible(item, title: latestTitle),
                      !running.isTerminated, SpatialDockProcessIdentity.read(running) == expectedIdentity,
                      shouldProceed(), prepare(item) else { return false }
                return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
            }
        }
        return false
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

    @MainActor
    static func promptAndEmptyTrash(knownNonempty: Bool) {
        // Status is sampled off-main. Never read every Trash filename on a
        // context-menu click; the confirmed destructive action below is unchanged.
        guard knownNonempty else { NSSound.beep(); return }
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
        let submitted=ProcessInfo.processInfo.systemUptime
        queue.async {
            let started=ProcessInfo.processInfo.systemUptime
            let recents = SpatialDockRecentDocuments.recentURLs(bundleIdentifier: bundleIdentifier)
            let recentsAt=ProcessInfo.processInfo.systemUptime
            let actions = runningPID.map { SpatialDockQuickActions.discover(pid: $0) } ?? []
            let finished=ProcessInfo.processInfo.systemUptime
            let payload = SpatialDockAppContextPayload(recentDocuments: recents, quickActions: actions)
            DispatchQueue.main.async {
                let delivered=ProcessInfo.processInfo.systemUptime
                DebugLog.info("SpatialDock","menuPayload queueMs=\(Int((started-submitted)*1000)) recentsMs=\(Int((recentsAt-started)*1000)) actionsMs=\(Int((finished-recentsAt)*1000)) deliveryMs=\(Int((delivered-finished)*1000)) recents=\(recents.count) actions=\(actions.count)")
                completion(payload)
            }
        }
    }

    static func smallFileIcon(for url: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let sized = (icon.copy() as? NSImage) ?? icon
        sized.size = NSSize(width: 16, height: 16)
        return sized
    }
}
