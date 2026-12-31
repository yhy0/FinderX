import AppKit
import ApplicationServices

private final class FinderMenuAnchor: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// 独立后台 RunLoop 线程上的右键 EventTap 共享状态：
/// 彻底将 `CGEventTap` 回调与主线程解耦，避免主线程偶发渲染/布局抖动连带触发系统事件超时与永久熔断。
private final class FinderRightClickTapState: @unchecked Sendable {
    struct PendingClick: @unchecked Sendable {
        let target: FinderMenuTarget.Context
        let down: CGEvent
    }

    let lock = NSLock()
    var tap: CFMachPort?
    var source: CFRunLoopSource?
    var runLoop: CFRunLoop?
    var thread: Thread?
    var isStopping = false
    var canReadFinderWindow = false
    var hasOpenPane = false
    var hasActiveMenu = false
    var pending: PendingClick?
}

@MainActor
final class FinderRightClickMenu {
    static let shared = FinderRightClickMenu()
    static let statusDidChange = Notification.Name("FinderX.finderRightClickStatusDidChange")

    var openPane: ((URL, [URL]) -> FilePaneViewController?)? {
        didSet {
            tapState.lock.lock()
            tapState.hasOpenPane = (openPane != nil)
            tapState.lock.unlock()
        }
    }
    private(set) var canReadFinderWindow = false {
        didSet {
            tapState.lock.lock()
            tapState.canReadFinderWindow = canReadFinderWindow
            tapState.lock.unlock()
        }
    }
    var isRunning: Bool {
        tapState.lock.lock()
        defer { tapState.lock.unlock() }
        return tapState.tap != nil
    }

    private let tapState = FinderRightClickTapState()
    private var waitingForTrust: Timer?
    private var circuitCooldownWork: DispatchWorkItem?
    private var activeMenu: NSMenu? {
        didSet {
            tapState.lock.lock()
            tapState.hasActiveMenu = (activeMenu != nil)
            tapState.lock.unlock()
        }
    }
    private var menuDismissMonitor: Any?
    private var wakeObserver: NSObjectProtocol?
    private var recentTimeoutTimestamps: [TimeInterval] = []
    private var isCircuitBroken = false
    private static let maxTimeoutsInWindow = 3
    private static let timeoutWindowSeconds: TimeInterval = 30
    private static let circuitCooldownSeconds: TimeInterval = 60
    private nonisolated static let replayMarker: Int64 = 0x46494E4445525852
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
                self.clearPendingClick()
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
            circuitCooldownWork?.cancel()
            circuitCooldownWork = nil
            stop()
            return
        }
        if requestAccessibility {
            isCircuitBroken = false
            circuitCooldownWork?.cancel()
            circuitCooldownWork = nil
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
        if !isRunning { startTap() }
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
        FinderMenuTarget.stopTrackingPassThroughWindows()
        waitingForTrust?.invalidate()
        waitingForTrust = nil
        removeMenuDismissMonitor()
        activeMenu?.cancelTracking()
        activeMenu = nil

        let runLoopToStop: CFRunLoop?
        let hadTap: Bool
        tapState.lock.lock()
        tapState.isStopping = true
        tapState.pending = nil
        hadTap = tapState.tap != nil || tapState.thread != nil
        if let tap = tapState.tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        runLoopToStop = tapState.runLoop
        tapState.lock.unlock()

        if let rl = runLoopToStop {
            CFRunLoopStop(rl)
        }
        if hadTap {
            DebugLog.info("FinderRightClick", "Stopped Finder right-click event tap")
        }
    }

    private func clearPendingClick() {
        tapState.lock.lock()
        tapState.pending = nil
        tapState.lock.unlock()
    }

    private func startTap() {
        tapState.lock.lock()
        if tapState.tap != nil || tapState.thread != nil {
            tapState.lock.unlock()
            return
        }
        tapState.isStopping = false
        tapState.hasOpenPane = (openPane != nil)
        tapState.canReadFinderWindow = canReadFinderWindow
        tapState.hasActiveMenu = (activeMenu != nil)
        tapState.pending = nil
        tapState.lock.unlock()

        recentTimeoutTimestamps.removeAll()
        FinderMenuTarget.startTrackingPassThroughWindows()
        let state = tapState

        // 在独立高优先级后台 RunLoop 线程上运行右键 EventTap，彻底隔离主线程 UI/Dock 负载
        let thread = Thread { [weak self] in
            let mask = [CGEventType.rightMouseDown, .rightMouseUp].reduce(CGEventMask(0)) {
                $0 | (CGEventMask(1) << $1.rawValue)
            }
            let callback: CGEventTapCallBack = { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                let menu = Unmanaged<FinderRightClickMenu>.fromOpaque(info).takeUnretainedValue()
                return menu.handleEventOnTapThread(type, event)
                    ? Unmanaged.passUnretained(event)
                    : nil
            }
            guard let self,
                  let tap = CGEvent.tapCreate(
                      tap: .cgSessionEventTap,
                      place: .headInsertEventTap,
                      options: .defaultTap,
                      eventsOfInterest: mask,
                      callback: callback,
                      userInfo: Unmanaged.passUnretained(self).toOpaque()
                  ),
                  let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
                state.lock.lock()
                state.thread = nil
                state.lock.unlock()
                DebugLog.warn("FinderRightClick", "Failed to create Finder right-click event tap on background RunLoop")
                return
            }

            let rl = CFRunLoopGetCurrent()
            state.lock.lock()
            if state.isStopping {
                state.thread = nil
                state.lock.unlock()
                CGEvent.tapEnable(tap: tap, enable: false)
                CFMachPortInvalidate(tap)
                return
            }
            state.tap = tap
            state.source = source
            state.runLoop = rl
            state.lock.unlock()

            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            DebugLog.info("FinderRightClick", "Started Finder right-click event tap on background RunLoop (right-click only)")
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.statusDidChange, object: nil)
            }

            CFRunLoopRun()

            state.lock.lock()
            let cleanupTap = state.tap
            let cleanupSource = state.source
            state.tap = nil
            state.source = nil
            state.runLoop = nil
            state.thread = nil
            state.pending = nil
            state.lock.unlock()

            if let cleanupSource {
                CFRunLoopRemoveSource(rl, cleanupSource, .commonModes)
            }
            if let cleanupTap {
                CGEvent.tapEnable(tap: cleanupTap, enable: false)
                CFMachPortInvalidate(cleanupTap)
            }
        }
        thread.name = "com.local.FinderX.finder-right-click.tap"
        thread.qualityOfService = .userInteractive

        tapState.lock.lock()
        tapState.thread = thread
        tapState.lock.unlock()
        thread.start()
    }

    /// 独立后台 RunLoop 线程上的极轻事件处理：绝不阻塞主线程，也绝不因主线程卡顿而超时。
    private nonisolated func handleEventOnTapThread(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout {
            tapState.lock.lock()
            tapState.pending = nil
            tapState.lock.unlock()
            Task { @MainActor [weak self] in self?.handleTapTimeout() }
            return true
        }
        if type == .tapDisabledByUserInput {
            tapState.lock.lock()
            tapState.pending = nil
            tapState.lock.unlock()
            DebugLog.info("FinderRightClick", "Event tap disabled by user input; scheduling re-enable")
            Task { @MainActor [weak self] in self?.scheduleTapReEnable(delay: 0.25) }
            return true
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.replayMarker else { return true }

        tapState.lock.lock()
        let activeMenuOpen = tapState.hasActiveMenu
        let hasOpenPane = tapState.hasOpenPane
        let canReadWindow = tapState.canReadFinderWindow
        tapState.lock.unlock()

        if activeMenuOpen, type == .rightMouseDown {
            if FinderMenuTarget.process(at: event.location) == getpid() { return true }
            Task { @MainActor [weak self] in self?.activeMenu?.cancelTracking() }
        }

        switch type {
        case .rightMouseDown:
            tapState.lock.lock()
            tapState.pending = nil
            tapState.lock.unlock()
            guard !event.flags.contains(.maskCommand), hasOpenPane,
                  let target = FinderMenuTarget.read(at: event.location, canReadFinderWindow: canReadWindow),
                  let copy = event.copy() else { return true }
            tapState.lock.lock()
            tapState.pending = FinderRightClickTapState.PendingClick(target: target, down: copy)
            tapState.lock.unlock()
            return false

        case .rightMouseUp:
            tapState.lock.lock()
            let click = tapState.pending
            tapState.pending = nil
            tapState.lock.unlock()
            guard let click, let up = event.copy() else { return true }
            Task { @MainActor [weak self] in self?.present(click, up: up) }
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
            DebugLog.error("FinderRightClick", "Event tap timed out \(recentTimeoutTimestamps.count) times within \(Int(Self.timeoutWindowSeconds))s; tripping circuit breaker with \(Int(Self.circuitCooldownSeconds))s auto-recovery")
            isCircuitBroken = true
            stop()
            NotificationCenter.default.post(name: Self.statusDidChange, object: nil)
            // 冷却 60 秒后自动尝试恢复，避免偶发系统高压导致右键增强永久失效
            circuitCooldownWork?.cancel()
            let cooldown = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.isCircuitBroken, AppSettings.shared.replacesFinderContextMenu else { return }
                    self.isCircuitBroken = false
                    self.recentTimeoutTimestamps.removeAll()
                    self.refresh()
                }
            }
            circuitCooldownWork = cooldown
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.circuitCooldownSeconds, execute: cooldown)
            return
        }

        DebugLog.warn("FinderRightClick", "Event tap disabled by timeout (\(recentTimeoutTimestamps.count)/\(Self.maxTimeoutsInWindow)); scheduling delayed re-enable")
        scheduleTapReEnable(delay: 0.5)
    }

    private func scheduleTapReEnable(delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.isCircuitBroken,
                  PermissionManager.isGranted(.accessibility) else { return }
            self.tapState.lock.lock()
            let tap = self.tapState.tap
            self.tapState.lock.unlock()
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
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

    private func present(_ click: FinderRightClickTapState.PendingClick, up: CGEvent) {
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
        down.setIntegerValueField(.eventSourceUserData, value: Self.replayMarker)
        up.setIntegerValueField(.eventSourceUserData, value: Self.replayMarker)
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
    }
}
