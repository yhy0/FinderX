import AppKit
import ApplicationServices

private final class FinderMenuAnchor: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class FinderRightClickMenu {
    static let shared = FinderRightClickMenu()
    static let statusDidChange = Notification.Name("FinderX.finderRightClickStatusDidChange")

    var openPane: ((URL, [URL]) -> FilePaneViewController?)?
    private(set) var canReadFinderWindow = false
    var isRunning: Bool { tap != nil }

    private struct PendingClick {
        let target: FinderMenuTarget.Context
        let down: CGEvent
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var waitingForTrust: Timer?
    private var pending: PendingClick?
    private var activeMenu: NSMenu?
    private var menuDismissMonitor: Any?
    private var wakeObserver: NSObjectProtocol?
    private var recentTimeoutTimestamps: [TimeInterval] = []
    private var isCircuitBroken = false
    private static let maxTimeoutsInWindow = 3
    private static let timeoutWindowSeconds: TimeInterval = 30
    private static let replayMarker: Int64 = 0x46494E4445525852
    private lazy var anchor: NSPanel = {
        let panel = FinderMenuAnchor(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }()

    private init() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pending = nil
                self.recentTimeoutTimestamps.removeAll()
                if self.isCircuitBroken && AppSettings.shared.replacesFinderContextMenu {
                    self.isCircuitBroken = false
                    self.refresh()
                }
            }
        }
    }

    func refresh(requestAccessibility: Bool = false) {
        defer { NotificationCenter.default.post(name: Self.statusDidChange, object: nil) }
        guard AppSettings.shared.replacesFinderContextMenu else {
            isCircuitBroken = false
            stop()
            return
        }
        if requestAccessibility {
            isCircuitBroken = false
            recentTimeoutTimestamps.removeAll()
        }
        guard !isCircuitBroken else { return }
        let trusted = requestAccessibility
            ? PermissionManager.requestAccessibilityPrompt()
            : PermissionManager.isGranted(.accessibility)
        guard trusted else {
            if isRunning { stop() }
            if waitingForTrust == nil {
                waitingForTrust = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    DispatchQueue.main.async {
                        if PermissionManager.isGranted(.accessibility) { self?.refresh() }
                    }
                }
                waitingForTrust?.tolerance = 0.25
            }
            return
        }
        waitingForTrust?.invalidate()
        waitingForTrust = nil
        canReadFinderWindow = PermissionManager.isGranted(.automation)
        if tap == nil { startTap() }
    }

    func requestFinderAutomation() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let status = PermissionManager.finderAutomationStatus(prompt: true)
            DispatchQueue.main.async {
                self?.refresh()
                if status == errAEEventNotPermitted {
                    PermissionManager.openSettings(for: .automation)
                }
            }
        }
    }

    func stop() {
        waitingForTrust?.invalidate()
        waitingForTrust = nil
        removeMenuDismissMonitor()
        activeMenu?.cancelTracking()
        pending = nil
        let hadTap = tap != nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        source = nil
        tap = nil
        if hadTap {
            DebugLog.info("FinderRightClick", "Stopped Finder right-click event tap")
        }
    }

    private func startTap() {
        // Never intercept .leftMouseDown globally: left-click dismissal is handled via a
        // temporary passive NSEvent monitor only while our context menu is actually open.
        let mask = [CGEventType.rightMouseDown, .rightMouseUp].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                let menu = Unmanaged<FinderRightClickMenu>.fromOpaque(info).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    menu.shouldPass(type, event) ? Unmanaged.passUnretained(event) : nil
                }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            DebugLog.warn("FinderRightClick", "Failed to create Finder right-click event tap")
            return
        }

        self.tap = tap
        self.source = source
        self.recentTimeoutTimestamps.removeAll()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        DebugLog.info("FinderRightClick", "Started Finder right-click event tap (right-click only)")
    }

    private func shouldPass(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout {
            pending = nil
            handleTapTimeout()
            return true
        }
        if type == .tapDisabledByUserInput {
            pending = nil
            DebugLog.info("FinderRightClick", "Event tap disabled by user input; scheduling re-enable")
            scheduleTapReEnable(delay: 0.25)
            return true
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.replayMarker else { return true }
        if let menu = activeMenu, type == .rightMouseDown {
            if FinderMenuTarget.process(at: event.location) == getpid() { return true }
            menu.cancelTracking()
        }
        switch type {
        case .rightMouseDown:
            pending = nil
            guard !event.flags.contains(.maskCommand), openPane != nil,
                  let target = FinderMenuTarget.read(at: event.location, canReadFinderWindow: canReadFinderWindow),
                  let copy = event.copy() else { return true }
            pending = PendingClick(target: target, down: copy)
            return false
        case .rightMouseUp:
            guard let click = pending else { return true }
            pending = nil
            guard let up = event.copy() else { return true }
            DispatchQueue.main.async { [weak self] in self?.present(click, up: up) }
            return false
        default:
            return true
        }
    }

    private func handleTapTimeout() {
        let now = Date().timeIntervalSince1970
        recentTimeoutTimestamps.removeAll { now - $0 > Self.timeoutWindowSeconds }
        recentTimeoutTimestamps.append(now)

        if recentTimeoutTimestamps.count >= Self.maxTimeoutsInWindow {
            DebugLog.error("FinderRightClick", "Event tap timed out \(recentTimeoutTimestamps.count) times within \(Int(Self.timeoutWindowSeconds))s; tripping circuit breaker to prevent system input freeze")
            isCircuitBroken = true
            stop()
            NotificationCenter.default.post(name: Self.statusDidChange, object: nil)
            return
        }

        DebugLog.warn("FinderRightClick", "Event tap disabled by timeout (\(recentTimeoutTimestamps.count)/\(Self.maxTimeoutsInWindow)); scheduling delayed re-enable")
        scheduleTapReEnable(delay: 0.5)
    }

    private func scheduleTapReEnable(delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.isCircuitBroken, let tap = self.tap,
                  PermissionManager.isGranted(.accessibility) else { return }
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func installMenuDismissMonitor(for menu: NSMenu) {
        removeMenuDismissMonitor()
        menuDismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak menu] _ in
            Task { @MainActor [weak self, weak menu] in
                guard let self, let menu, self.activeMenu === menu else { return }
                menu.cancelTracking()
            }
        }
    }

    private func removeMenuDismissMonitor() {
        if let monitor = menuDismissMonitor {
            NSEvent.removeMonitor(monitor)
            menuDismissMonitor = nil
        }
    }

    private func present(_ click: PendingClick, up: CGEvent) {
        guard isRunning, activeMenu == nil, let openPane,
              let directory = FinderMenuTarget.resolveDirectory(for: click.target) else {
            replay(click.down, up: up)
            return
        }
        let items = click.target.items.compactMap(FileItem.init(url:))
        guard items.count == click.target.items.count else {
            replay(click.down, up: up)
            return
        }
        let actions = FinderContextMenuActions(directory: directory, openPane: openPane)
        let menu = ContextMenuBuilder.buildMenu(for: items, handler: actions) {
            actions.reveal(click.target.items)
        }
        let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
        anchor.setFrameOrigin(NSPoint(x: click.down.location.x, y: screenTop - click.down.location.y))
        anchor.makeKeyAndOrderFront(nil)
        activeMenu = menu
        installMenuDismissMonitor(for: menu)
        defer {
            removeMenuDismissMonitor()
            activeMenu = nil
            anchor.orderOut(nil)
        }
        menu.popUp(positioning: nil, at: .zero, in: anchor.contentView)
    }

    private func replay(_ down: CGEvent, up: CGEvent) {
        for event in [down, up] {
            event.setIntegerValueField(.eventSourceUserData, value: Self.replayMarker)
            event.post(tap: .cgSessionEventTap)
        }
    }
}
