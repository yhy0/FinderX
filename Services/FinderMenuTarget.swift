import AppKit
import ApplicationServices

enum FinderMenuTarget {
    static let bundleID = "com.apple.finder"

    struct Context: @unchecked Sendable {
        let directory: URL?
        let items: [URL]
        let window: AXUIElement?
    }

    private static let fileViews: Set<String> = ["IconView", "ListView", "ColumnView", "GalleryView"]
    /// 后台 EventTap 线程与主线程均可安全复用的系统级 AX 句柄（超时收紧至 0.12s，防阻塞 EventTap 触发系统超时）。
    private nonisolated(unsafe) static let system: AXUIElement = {
        let el = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(el, 0.12)
        return el
    }()
    @MainActor
    private static let finderFolder = NSAppleScript(source: """
        with timeout of 1 second
            tell application id "com.apple.finder" to return POSIX path of (target of front Finder window as alias)
        end timeout
        """)

    /// 供独立后台 EventTap 线程调用的极轻命中判定：非 Finder 目标在首步 AX 命中即立即返回 nil。
    nonisolated static func read(at point: CGPoint, canReadFinderWindow: Bool, lookup: WindowLookup? = nil) -> Context? {
        let lookup = lookup ?? .live
        guard lookup.owner(at: point) != ProcessInfo.processInfo.processIdentifier else { return nil }
        guard let hit = lookup.hitTest(point),
              processID(hit) != ProcessInfo.processInfo.processIdentifier,
              processID(hit).flatMap({ NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }) == bundleID
        else { return nil }

        var element: AXUIElement? = hit
        var fileView: AXUIElement?
        var selectionViews: [AXUIElement] = []
        var clicked: URL?
        var markedSelected = false
        var window: AXUIElement?
        var desktop = false

        for _ in 0..<12 {
            guard let current = element else { break }
            let role = string(current, kAXRoleAttribute)
            let identifier = string(current, kAXIdentifierAttribute)
            if role == kAXWindowRole {
                window = current
                break
            }
            if role == kAXScrollBarRole || role == kAXMenuRole || identifier == "ListViewHeader" {
                return nil
            }
            let parent = axElement(current, kAXParentAttribute)
            if role == kAXScrollAreaRole, let parent, string(parent, kAXRoleAttribute) == kAXApplicationRole {
                desktop = true
                selectionViews.append(current)
                break
            }
            if let identifier, fileViews.contains(identifier) { fileView = current }
            if fileView == nil {
                clicked = clicked ?? itemURL(current)
                if value(current, kAXSelectedAttribute) as? Bool == true { markedSelected = true }
            }
            selectionViews.append(current)
            element = parent
        }

        guard fileView != nil || desktop else { return nil }
        if let clicked {
            let items: [URL]
            if markedSelected {
                guard let selected = selectedItems(in: selectionViews, including: clicked) else { return nil }
                items = selected
            } else {
                items = [clicked]
            }
            guard items.allSatisfy({ !isTrash($0) }) else { return nil }
            return Context(directory: clicked.deletingLastPathComponent(), items: items, window: window)
        }
        let directory = desktop
            ? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.standardizedFileURL
            : window.flatMap { windowDirectory($0) }
        if let directory {
            guard !isTrash(directory) else { return nil }
            return Context(directory: directory, items: [], window: window)
        }
        guard canReadFinderWindow, let window, isFront(window) else { return nil }
        return Context(directory: nil, items: [], window: window)
    }

    @MainActor
    static func resolveDirectory(for context: Context) -> URL? {
        if let directory = context.directory { return directory }
        guard let window = context.window, isFront(window) else { return nil }
        var error: NSDictionary?
        guard let path = finderFolder?.executeAndReturnError(&error).stringValue,
              error == nil, path.hasPrefix("/"), isFront(window) else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        return isTrash(url) ? nil : url
    }

    nonisolated static func process(at point: CGPoint, lookup: WindowLookup? = nil) -> pid_t? {
        let lookup = lookup ?? .live
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // Preserve the caller's behavior for a right-click inside Finder X while
        // its context menu is open, without sending an AX request to ourselves.
        if lookup.owner(at: point) == ownPID { return ownPID }
        guard let hit = lookup.hitTest(point) else { return nil }
        return processID(hit)
    }

    /// Injectable WindowServer and AX operations, used by the background event tap and regression tests.
    struct WindowLookup {
        var windows: () -> [[String: Any]]
        var passThroughWindows: () -> Set<Int>
        var dockPIDs: Set<pid_t>?
        var hitTest: (CGPoint) -> AXUIElement?

        static var live: WindowLookup {
            WindowLookup(
                windows: {
                    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
                },
                passThroughWindows: { FinderMenuTarget.currentPassThroughWindows() },
                dockPIDs: nil,
                hitTest: { point in
                    var hit: AXUIElement?
                    guard AXUIElementCopyElementAtPosition(FinderMenuTarget.system, Float(point.x), Float(point.y), &hit) == .success else {
                        return nil
                    }
                    return hit
                }
            )
        }

        func owner(at point: CGPoint) -> pid_t? {
            FinderMenuTarget.topmostWindowOwner(
                at: point,
                windows: windows(),
                passThroughWindows: passThroughWindows,
                dockPIDs: dockPIDs
            )
        }
    }

    /// Both CGEvent.location and kCGWindowBounds use global Quartz coordinates,
    /// whose origin is the upper-left corner of the primary display.
    /// WindowServer returns on-screen windows in front-to-back order.
    nonisolated static func topmostWindowOwner(
        at point: CGPoint,
        windows: [[String: Any]],
        passThroughWindows: () -> Set<Int> = { [] },
        dockPIDs: Set<pid_t>? = nil
    ) -> pid_t? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let dockLayer = Int(CGWindowLevelForKey(.dockWindow))
        let cursorLayer = Int(CGWindowLevelForKey(.cursorWindow))
        var ignored: Set<Int>?
        var dockCache: [pid_t: Bool] = [:]

        for info in windows {
            guard let owner = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  owner > 0 else { continue }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard alpha > 0.01 else { continue }
            if let onscreen = info[kCGWindowIsOnscreen as String] as? NSNumber, !onscreen.boolValue {
                continue
            }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  !bounds.isEmpty, bounds.contains(point) else { continue }

            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            if layer == cursorLayer { continue }

            // macOS Dock maintains a transparent, screen-sized window above normal windows.
            if layer == dockLayer {
                let isDock: Bool
                if let cached = dockCache[owner] {
                    isDock = cached
                } else if let dockPIDs {
                    isDock = dockPIDs.contains(owner)
                } else {
                    isDock = NSRunningApplication(processIdentifier: owner)?.bundleIdentifier == "com.apple.dock"
                }
                dockCache[owner] = isDock
                if isDock { continue }
            }

            if owner == ownPID,
               let number = (info[kCGWindowNumber as String] as? NSNumber)?.intValue {
                if ignored == nil { ignored = passThroughWindows() }
                if ignored?.contains(number) == true { continue }
            }
            return owner
        }
        return nil
    }

    @MainActor
    private static var passThroughObserver: CFRunLoopObserver?

    @MainActor
    static func refreshPassThroughWindows() {
        var ids = Set<Int>()
        if let app = NSApp {
            for window in app.windows where window.ignoresMouseEvents {
                if window.windowNumber > 0 { ids.insert(window.windowNumber) }
            }
        }
        PassThroughState.shared.set(ids)
    }

    nonisolated private static func currentPassThroughWindows() -> Set<Int> {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                refreshPassThroughWindows()
                return PassThroughState.shared.get()
            }
        }
        return PassThroughState.shared.get()
    }

    @MainActor
    static func startTrackingPassThroughWindows() {
        refreshPassThroughWindows()
        guard passThroughObserver == nil else { return }
        // Publish AppKit state after each main-loop iteration. The event tap never
        // reads NSWindow or waits for the main thread.
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.beforeWaiting.rawValue,
            true,
            CFIndex(Int.max)
        ) { _, _ in
            MainActor.assumeIsolated {
                FinderMenuTarget.refreshPassThroughWindows()
            }
        }
        guard let observer else { return }
        passThroughObserver = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, CFRunLoopMode(RunLoop.Mode.modalPanel.rawValue as CFString))
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString))
    }

    @MainActor
    static func stopTrackingPassThroughWindows() {
        guard let observer = passThroughObserver else { return }
        CFRunLoopObserverInvalidate(observer)
        passThroughObserver = nil
    }

    private nonisolated static func isFront(_ window: AXUIElement) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundleID else {
            return false
        }
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appEl, 0.12)
        guard let focused = axElement(appEl, kAXFocusedWindowAttribute) else { return false }
        return CFEqual(focused, window)
    }

    private static func isTrash(_ url: URL) -> Bool {
        url.pathComponents.contains(".Trash") || url.pathComponents.contains(".Trashes")
    }

    private static func selectedItems(in views: [AXUIElement], including clicked: URL) -> [URL]? {
        for view in views {
            for key in [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute] {
                guard let selected = value(view, key) as? [AXUIElement], !selected.isEmpty else { continue }
                let urls = selected.compactMap(itemURL)
                if urls.count == selected.count, urls.contains(clicked) {
                    return Array(NSOrderedSet(array: urls)) as? [URL] ?? urls
                }
            }
        }
        return nil
    }

    private static func windowDirectory(_ window: AXUIElement) -> URL? {
        if let url = fileURL(value(window, kAXDocumentAttribute)) ?? fileURL(value(window, kAXURLAttribute)) {
            return url
        }
        return pathBarDirectory(in: window, depth: 0)
    }

    private static func pathBarDirectory(in element: AXUIElement, depth: Int) -> URL? {
        guard depth <= 4, !fileViews.contains(string(element, kAXIdentifierAttribute) ?? "") else { return nil }
        let children = elements(element)
        if string(element, kAXRoleAttribute) == kAXListRole {
            let urls = children.compactMap { child -> URL? in
                guard string(child, kAXRoleAttribute) == kAXStaticTextRole else { return nil }
                return fileURL(value(child, kAXURLAttribute))
            }
            // Finder's path bar starts at a volume. An intermediate component can be an alias.
            guard let first = urls.first, urls.count == children.count,
                  first.path == "/" || first.deletingLastPathComponent().path == "/Volumes"
            else { return nil }
            return urls.last
        }
        let role = string(element, kAXRoleAttribute)
        guard depth == 0 || role == kAXSplitGroupRole || role == kAXGroupRole else { return nil }
        for child in children {
            if let directory = pathBarDirectory(in: child, depth: depth + 1) { return directory }
        }
        return nil
    }

    private static func itemURL(_ element: AXUIElement) -> URL? {
        if let url = fileURL(value(element, kAXURLAttribute)) { return url }
        guard string(element, kAXRoleAttribute) == kAXRowRole else { return nil }
        for cell in elements(element) {
            if let url = fileURL(value(cell, kAXURLAttribute)) { return url }
            for field in elements(cell) {
                if let url = fileURL(value(field, kAXURLAttribute)) { return url }
            }
        }
        return nil
    }

    private static func fileURL(_ value: CFTypeRef?) -> URL? {
        let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
        guard let url, url.isFileURL else { return nil }
        if url.path.hasPrefix("/.file/id=") {
            return (url as NSURL).filePathURL?.standardizedFileURL
        }
        return url.standardizedFileURL
    }

    private static func processID(_ element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }

    private static func elements(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func axElement(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let result = value(element, attribute), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }
}

private final class PassThroughState: @unchecked Sendable {
    static let shared = PassThroughState()
    private let lock = NSLock()
    private var ids: Set<Int> = []

    func get() -> Set<Int> {
        lock.lock()
        defer { lock.unlock() }
        return ids
    }

    func set(_ value: Set<Int>) {
        lock.lock()
        ids = value
        lock.unlock()
    }
}
