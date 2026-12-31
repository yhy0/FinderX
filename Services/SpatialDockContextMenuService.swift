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
    // An exact native row reference, never a title-only lookup. The object is
    // accessed only on the bounded AX worker, not while rendering the menu.
    final class Reference: @unchecked Sendable {
        let handle: AXUIElement
        init(_ handle: AXUIElement) { self.handle = handle }
    }
    var reference: Reference? = nil

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title && lhs.menuTitle == rhs.menuTitle &&
            lhs.itemTitle == rhs.itemTitle && lhs.priority == rhs.priority
    }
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
            "打开新的窗口", "open new window",
            "new window", "new finder window", "new browser window", "new terminal window"
        ]),
        (1, [
            "新建无痕式窗口", "新建无痕窗口", "新建私人窗口", "新建隐私窗口", "新建私密窗口",
            "打开新的无痕式窗口", "打开新的隔离窗口", "new incognito window", "new private window", "new inprivate window"
        ]),
        (2, [
            "新建标签页", "新建标签", "新标签页", "new tab", "new terminal tab", "新建终端标签页"
        ]),
        (3, [
            "新建文稿", "新建备忘录", "新建文本文件", "新建文件", "new document", "new note", "new text file", "new file"
        ]),
        (4, ["新聊天", "新建聊天", "发起会话", "新建会话", "new chat", "new session"]),
        (5, ["新建终端", "new terminal", "new agent", "new browser", "new side chat", "new temporary chat", "新建临时聊天"])
    ]

    static func normalizedTitle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // AX titles occasionally keep the mnemonic marker ("New &&Window", "新建窗口(&W)").
        s = s.replacingOccurrences(of: "&&", with: "")
        s = s.replacingOccurrences(of: "&", with: "")
        if s.hasSuffix(")"), let open = s.lastIndex(of: "(") {
            let inner = s[s.index(after: open)..<s.index(before: s.endIndex)]
            if inner.count == 1, inner.first?.isLetter == true {
                s = String(s[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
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
        // This automatic migration policy is intentionally separate from the
        // expanded explicit right-click action catalog.
        let automaticTitles: Set<String> = ["新建窗口", "新建访达窗口", "新建浏览器窗口", "新建终端窗口", "新窗口",
            "new window", "new finder window", "new browser window", "new terminal window"]
        return automaticTitles.contains(key) &&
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

    // Cmd-N/Cmd-T are app-defined commands, not synthetic keyboard events.
    // Require a real enabled AX leaf. For additional localized creation
    // labels accept plain Cmd-N from a verified File menu with its actual title;
    // never label an arbitrary Cmd-N as "New Window" or use it for migration.
    private static let fileMenuTitles: Set<String> = ["file", "文件", "檔案", "ファイル", "datei", "fichier", "archivo", "arquivo", "файл", "파일", "bestand", "dosya", "pliki", "plik"]
    private static let creationMenuTitles = fileMenuTitles.union(["shell", "终端", "terminal", "ターミナル", "shell 命令"])
    static func explicitPriority(title: String, menuTitle: String, command: String?, modifiers: Int?) -> Int? {
        if let rank = priority(for: title) { return rank }
        let key = normalizedTitle(title)
        let newPrefixes = ["new ", "新", "neu", "nouve", "nuev", "nov", "nuov", "nieuw", "нов", "새 ", "新規", "新しい"]
        if fileMenuTitles.contains(normalizedTitle(menuTitle)) &&
            newPrefixes.contains(where: { key.hasPrefix($0) }) &&
            command?.lowercased() == "n" && modifiers == 0 { return 6 }
        return nil
    }

    static func isCreationCommandContext(menuTitle: String, isApplicationMenu: Bool, command: String?) -> Bool {
        creationMenuTitles.contains(normalizedTitle(menuTitle)) || isApplicationMenu ||
            command.map { ["n", "t"].contains($0.lowercased()) } == true
    }

    static let newWindowFallbackMenuTitle = "__new_window_fallback__"

    static func isNewWindowFallback(_ action: SpatialDockAppAction) -> Bool {
        action.menuTitle == newWindowFallbackMenuTitle
    }

    static func isNewWindowAction(_ action: SpatialDockAppAction) -> Bool {
        action.priority == 0 || priority(for: action.itemTitle) == 0 || isNewWindowFallback(action)
    }

    static func rankedUnique(_ actions: [SpatialDockAppAction], limit: Int) -> [SpatialDockAppAction] {
        // Do not drop distinct actions just because their priority matches.
        // Ambiguous same-title rows are withheld rather than guessing a target,
        // except a duplicated New Window command: dropping both hides the one
        // action the native Dock menu exposes. Prefer the File-menu copy.
        let byTitle = Dictionary(grouping: actions) { normalizedTitle($0.title) }
        var chosenDuplicate: [String: SpatialDockAppAction] = [:]
        for (key, group) in byTitle where group.count > 1 && group.allSatisfy({ $0.priority == 0 }) {
            let preferred = group.first(where: { fileMenuTitles.contains(normalizedTitle($0.menuTitle)) }) ?? group[0]
            chosenDuplicate[key] = preferred
        }
        var emittedDuplicate = Set<String>()
        return actions.enumerated().filter { _, action in
            let key = normalizedTitle(action.title)
            let count = byTitle[key]?.count ?? 0
            if count == 1 { return true }
            guard let preferred = chosenDuplicate[key], !emittedDuplicate.contains(key) else { return false }
            if preferred.menuTitle == action.menuTitle && preferred.itemTitle == action.itemTitle && preferred.title == action.title {
                emittedDuplicate.insert(key)
                return true
            }
            return false
        }
            .sorted {
                if $0.element.priority != $1.element.priority { return $0.element.priority < $1.element.priority }
                return $0.offset < $1.offset
            }.prefix(max(0, limit)).map(\.element)
    }

    private struct AXReader {
        let deadline: TimeInterval
        func prepare(_ element: AXUIElement, timeout: TimeInterval = 0.08) -> Bool {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            return remaining > 0 && AXUIElementSetMessagingTimeout(element, Float(min(timeout, remaining))) == .success
        }
        func read<T>(_ element: AXUIElement, _ key: String, timeout: TimeInterval = 0.08) -> T? {
            guard prepare(element, timeout: timeout) else { return nil }
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value as? T
        }
        func canPress(_ item: AXUIElement, pid: pid_t, title: String) -> Bool {
            var owner: pid_t = 0
            guard AXUIElementGetPid(item, &owner) == .success, owner == pid,
                  let actual: String = read(item, kAXTitleAttribute),
                  actual.trimmingCharacters(in: .whitespacesAndNewlines) == title,
                  let role: String = read(item, kAXRoleAttribute), role == kAXMenuItemRole,
                  let enabled: NSNumber = read(item, kAXEnabledAttribute), enabled.boolValue,
                  prepare(item) else { return false }
            var actions: CFArray?
            guard AXUIElementCopyActionNames(item, &actions) == .success,
                  (actions as? [String])?.contains(kAXPressAction) == true else { return false }
            // A submenu parent does not represent a directly executable command.
            guard prepare(item) else { return false }
            var count: CFIndex = 0
            let status = AXUIElementGetAttributeValueCount(item, kAXChildrenAttribute as CFString, &count)
            return (status == .success && count == 0) || status == .noValue || status == .attributeUnsupported
        }
        func canPressAllowingSubmenu(_ item: AXUIElement, pid: pid_t, title: String) -> Bool {
            var owner: pid_t = 0
            guard AXUIElementGetPid(item, &owner) == .success, owner == pid,
                  let actual: String = read(item, kAXTitleAttribute),
                  actual.trimmingCharacters(in: .whitespacesAndNewlines) == title,
                  let role: String = read(item, kAXRoleAttribute), role == kAXMenuItemRole,
                  let enabled: NSNumber = read(item, kAXEnabledAttribute), enabled.boolValue,
                  prepare(item) else { return false }
            var actions: CFArray?
            guard AXUIElementCopyActionNames(item, &actions) == .success,
                  (actions as? [String])?.contains(kAXPressAction) == true else { return false }
            return true
        }
    }

    /// VS Code style launchers accept --new-window and open a window in the
    /// already running app. Used only when the menu bar has no New Window row,
    /// which is the Electron dock-menu case (for example Grok Build / Cursor).
    static func vscodeNewWindowCLI(for bundleURL: URL?) -> URL? {
        guard let bundleURL else { return nil }
        let bin = bundleURL.appendingPathComponent("Contents/Resources/app/bin", isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(at: bin, includingPropertiesForKeys: nil) else { return nil }
        let candidates = items.filter { url in
            let name = url.lastPathComponent.lowercased()
            guard !name.hasSuffix("-tunnel"), !name.contains("shim"), !name.hasPrefix(".") else { return false }
            return FileManager.default.isExecutableFile(atPath: url.path)
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        return candidates.first
    }

    static func launchNewWindowViaCLI(pid: pid_t) -> Bool {
        guard pid != getpid(),
              let running = NSRunningApplication(processIdentifier: pid), !running.isTerminated,
              let cli = vscodeNewWindowCLI(for: running.bundleURL) else { return false }
        let process = Process()
        process.executableURL = cli
        process.arguments = ["--new-window"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return true
        } catch {
            return false
        }
    }

    /// Discover app-provided menu-bar commands without opening menus, activating
    /// the app, reading its windows, or using app-specific bundle lists. Dock-only
    /// custom items are a separate native menu surface, not an AX menu-bar item.
    static func discover(pid: pid_t, limit: Int = .max) -> [SpatialDockAppAction] {
        if pid == getpid() {
            return [
                SpatialDockAppAction(title: L("新建窗口", "New Window"), menuTitle: "__self__", itemTitle: "newWindow", priority: 0),
                SpatialDockAppAction(title: L("新建标签页", "New Tab"), menuTitle: "__self__", itemTitle: "newTab", priority: 2)
            ]
        }
        guard AXIsProcessTrusted(), limit > 0,
              let running = NSRunningApplication(processIdentifier: pid), !running.isTerminated,
              let identity = SpatialDockProcessIdentity.read(running) else { return [] }
        let reader = AXReader(deadline: ProcessInfo.processInfo.systemUptime + 0.48)
        let app = DockWindowActionExecutor.makeAXApp(pid)
        var bar: AXUIElement? = reader.read(app, kAXMenuBarAttribute, timeout: 0.16)
        if bar == nil { bar = reader.read(app, kAXMenuBarAttribute, timeout: 0.12) }
        guard let bar, let top: [AXUIElement] = reader.read(bar, kAXChildrenAttribute, timeout: 0.12), top.count > 2 else { return [] }

        var result: [SpatialDockAppAction] = []
        // File/Shell and neighboring menus first, then remaining direct menus.
        // Also inspect one submenu level so a nested New Window is not missed,
        // but never descend into recent documents, history or window lists.
        let appMenus = Array(top.dropFirst(2).prefix(16)) + Array(top.dropFirst().prefix(1))
        let recentTitles: Set<String> = ["open recent", "打开最近使用的", "打开最近的文件", "最近打开", "recent", "history", "历史记录", "历史"]
        func consider(_ item: AXUIElement, menuTitle: String, menuBarItem: AXUIElement, allowSubmenuParent: Bool) {
            guard ProcessInfo.processInfo.systemUptime < reader.deadline else { return }
            guard let raw: String = reader.read(item, kAXTitleAttribute), !raw.isEmpty else { return }
            var rank = priority(for: raw)
            if rank == nil, fileMenuTitles.contains(normalizedTitle(menuTitle)) {
                let key: String? = reader.read(item, kAXMenuItemCmdCharAttribute)
                if key?.lowercased() == "n" {
                    let mods: NSNumber? = reader.read(item, kAXMenuItemCmdModifiersAttribute)
                    rank = explicitPriority(title: raw, menuTitle: menuTitle, command: key, modifiers: mods?.intValue)
                }
            }
            guard let rank else { return }
            let isAppMenu = CFEqual(menuBarItem, top[1])
            if !isCreationCommandContext(menuTitle: menuTitle, isApplicationMenu: isAppMenu, command: nil) {
                let key: String? = reader.read(item, kAXMenuItemCmdCharAttribute)
                guard isCreationCommandContext(menuTitle: menuTitle, isApplicationMenu: isAppMenu, command: key) else { return }
            }
            let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if reader.canPress(item, pid: pid, title: title) {
                result.append(.init(title: title, menuTitle: menuTitle, itemTitle: title, priority: rank,
                                    reference: .init(item)))
                return
            }
            // A New Window row that owns a profile submenu is still the command
            // when it exposes AXPress. Do not offer ordinary submenu parents.
            guard allowSubmenuParent, rank == 0, reader.canPressAllowingSubmenu(item, pid: pid, title: title) else { return }
            result.append(.init(title: title, menuTitle: menuTitle, itemTitle: title, priority: rank,
                                reference: .init(item)))
        }
        for menuBarItem in appMenus {
            guard ProcessInfo.processInfo.systemUptime < reader.deadline else { break }
            let menuTitle: String = reader.read(menuBarItem, kAXTitleAttribute) ?? ""
            guard let menus: [AXUIElement] = reader.read(menuBarItem, kAXChildrenAttribute), let menu = menus.first,
                  let menuItems: [AXUIElement] = reader.read(menu, kAXChildrenAttribute) else { continue }
            for item in menuItems.prefix(80) {
                guard ProcessInfo.processInfo.systemUptime < reader.deadline else { break }
                consider(item, menuTitle: menuTitle, menuBarItem: menuBarItem, allowSubmenuParent: true)
                guard let raw: String = reader.read(item, kAXTitleAttribute) else { continue }
                if recentTitles.contains(normalizedTitle(raw)) { continue }
                guard let children: [AXUIElement] = reader.read(item, kAXChildrenAttribute),
                      let submenu = children.first,
                      (reader.read(submenu, kAXRoleAttribute) as String?) == kAXMenuRole,
                      let subItems: [AXUIElement] = reader.read(submenu, kAXChildrenAttribute) else { continue }
                for sub in subItems.prefix(40) {
                    consider(sub, menuTitle: menuTitle, menuBarItem: menuBarItem, allowSubmenuParent: false)
                }
            }
        }
        guard !running.isTerminated, SpatialDockProcessIdentity.read(running) == identity else { return [] }
        var ranked = rankedUnique(result, limit: limit)
        if !ranked.contains(where: { $0.priority == 0 }),
           vscodeNewWindowCLI(for: running.bundleURL) != nil {
            let fallback = SpatialDockAppAction(
                title: L("新建窗口", "New Window"),
                menuTitle: newWindowFallbackMenuTitle,
                itemTitle: newWindowFallbackMenuTitle,
                priority: 0
            )
            ranked.insert(fallback, at: 0)
            if ranked.count > limit { ranked = Array(ranked.prefix(limit)) }
        }
        return ranked
    }

    static func perform(_ action: SpatialDockAppAction, pid: pid_t, expectedIdentity: SpatialDockProcessIdentity) {
        if pid == getpid() {
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                switch action.itemTitle {
                case "newWindow": AppDelegate.shared?.openNewWindowFromDock()
                case "newTab": AppDelegate.shared?.openNewTabFromDock()
                default: break
                }
            }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            if !performNative(action, pid: pid, expectedIdentity: expectedIdentity) {
                DispatchQueue.main.async { NSSound.beep() }
            }
        }
    }

    /// Re-find the live menu item by menu-bar path and title. Cached handles
    /// captured when the menu opened are often stale for Electron apps.
    private static func resolveMenuItem(_ action: SpatialDockAppAction, pid: pid_t, reader: AXReader) -> AXUIElement? {
        guard pid != getpid() else { return nil }
        let app = DockWindowActionExecutor.makeAXApp(pid)
        guard let bar: AXUIElement = reader.read(app, kAXMenuBarAttribute, timeout: 0.12),
              let top: [AXUIElement] = reader.read(bar, kAXChildrenAttribute, timeout: 0.12), top.count > 1 else { return nil }
        let wantedTitle = normalizedTitle(action.itemTitle)
        let wantedMenu = normalizedTitle(action.menuTitle)
        let appMenus = Array(top.dropFirst().prefix(18))
        var fallback: AXUIElement?
        func match(_ item: AXUIElement, menuTitle: String) -> Bool {
            guard let raw: String = reader.read(item, kAXTitleAttribute),
                  normalizedTitle(raw) == wantedTitle else { return false }
            let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let pressable = reader.canPress(item, pid: pid, title: title)
                || (priority(for: raw) == 0 && reader.canPressAllowingSubmenu(item, pid: pid, title: title))
            guard pressable else { return false }
            if wantedMenu.isEmpty || normalizedTitle(menuTitle) == wantedMenu || isNewWindowFallback(action) {
                return true
            }
            if fallback == nil { fallback = item }
            return false
        }
        for menuBarItem in appMenus {
            guard ProcessInfo.processInfo.systemUptime < reader.deadline else { break }
            let menuTitle: String = reader.read(menuBarItem, kAXTitleAttribute) ?? ""
            guard let menus: [AXUIElement] = reader.read(menuBarItem, kAXChildrenAttribute), let menu = menus.first,
                  let menuItems: [AXUIElement] = reader.read(menu, kAXChildrenAttribute) else { continue }
            for item in menuItems.prefix(80) {
                if match(item, menuTitle: menuTitle) { return item }
                guard let children: [AXUIElement] = reader.read(item, kAXChildrenAttribute),
                      let submenu = children.first,
                      (reader.read(submenu, kAXRoleAttribute) as String?) == kAXMenuRole,
                      let subItems: [AXUIElement] = reader.read(submenu, kAXChildrenAttribute) else { continue }
                for sub in subItems.prefix(40) where match(sub, menuTitle: menuTitle) {
                    return sub
                }
            }
        }
        return fallback
    }

    private static func activateTarget(_ running: NSRunningApplication) -> Bool {
        if running.isActive { return true }
        _ = running.activate(options: [])
        let end = ProcessInfo.processInfo.systemUptime + 0.45
        while !running.isActive && !running.isTerminated && ProcessInfo.processInfo.systemUptime < end {
            Thread.sleep(forTimeInterval: 0.02)
        }
        return running.isActive
    }

    private static func press(_ item: AXUIElement, reader: AXReader) -> Bool {
        guard reader.prepare(item) else { return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    /// Synchronous worker entry for exactly one explicit action.
    /// Activate the target, re-resolve the menu item, and only then press.
    /// A cached handle is used only when re-resolution fails and the app was already active.
    static func performNative(_ action: SpatialDockAppAction, pid: pid_t,
                              expectedIdentity: SpatialDockProcessIdentity) -> Bool {
        let reader = AXReader(deadline: ProcessInfo.processInfo.systemUptime + 1.2)
        guard pid != getpid(), AXIsProcessTrusted(),
              let running = NSRunningApplication(processIdentifier: pid),
              !running.isTerminated,
              SpatialDockProcessIdentity.read(running) == expectedIdentity else { return false }
        let fallback = isNewWindowFallback(action)
        guard action.reference != nil || fallback else { return false }

        let wasActive = running.isActive
        _ = activateTarget(running)
        guard !running.isTerminated, SpatialDockProcessIdentity.read(running) == expectedIdentity else { return false }

        if !fallback, let fresh = resolveMenuItem(action, pid: pid, reader: reader), press(fresh, reader: reader) {
            return true
        }
        if fallback, let fresh = resolveNewWindowItem(pid: pid, reader: reader), press(fresh, reader: reader) {
            return true
        }
        if let cached = action.reference?.handle,
           wasActive,
           reader.canPress(cached, pid: pid, title: action.itemTitle)
            || (isNewWindowAction(action) && reader.canPressAllowingSubmenu(cached, pid: pid, title: action.itemTitle)),
           press(cached, reader: reader) {
            return true
        }
        if isNewWindowAction(action) {
            if let fresh = resolveNewWindowItem(pid: pid, reader: reader), press(fresh, reader: reader) {
                return true
            }
            return launchNewWindowViaCLI(pid: pid)
        }
        return false
    }

    private static func resolveNewWindowItem(pid: pid_t, reader: AXReader) -> AXUIElement? {
        guard pid != getpid() else { return nil }
        let app = DockWindowActionExecutor.makeAXApp(pid)
        guard let bar: AXUIElement = reader.read(app, kAXMenuBarAttribute, timeout: 0.12),
              let top: [AXUIElement] = reader.read(bar, kAXChildrenAttribute, timeout: 0.12), top.count > 1 else { return nil }
        for menuBarItem in Array(top.dropFirst().prefix(18)) {
            guard ProcessInfo.processInfo.systemUptime < reader.deadline else { break }
            guard let menus: [AXUIElement] = reader.read(menuBarItem, kAXChildrenAttribute), let menu = menus.first,
                  let menuItems: [AXUIElement] = reader.read(menu, kAXChildrenAttribute) else { continue }
            var stack = Array(menuItems.prefix(80))
            var index = 0
            while index < stack.count {
                let item = stack[index]
                index += 1
                if let raw: String = reader.read(item, kAXTitleAttribute), priority(for: raw) == 0 {
                    let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if reader.canPress(item, pid: pid, title: title) || reader.canPressAllowingSubmenu(item, pid: pid, title: title) {
                        return item
                    }
                }
                if let children: [AXUIElement] = reader.read(item, kAXChildrenAttribute),
                   let submenu = children.first,
                   (reader.read(submenu, kAXRoleAttribute) as String?) == kAXMenuRole,
                   let subItems: [AXUIElement] = reader.read(submenu, kAXChildrenAttribute) {
                    stack.append(contentsOf: subItems.prefix(40))
                }
            }
        }
        return nil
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
