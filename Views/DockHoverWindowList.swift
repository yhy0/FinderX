import AppKit
import ApplicationServices
import CoreGraphics

// MARK: - Geometry and presentation policy (synthetic-testable)

struct DockHoverLayout {
    static let dwellSeconds: TimeInterval = 0.24
    static let leaveGrace: TimeInterval = 0.16
    static let maxRows = 8

    /// AX/CoreGraphics top-left global coordinates -> Cocoa bottom-left coordinates.
    static func cocoaRect(_ ax: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: ax.minX, y: primaryTop - ax.maxY, width: ax.width, height: ax.height)
    }
    private enum DockSide { case left, right, bottom }
    private static func side(anchor: CGRect, screen: CGRect, visible: CGRect) -> DockSide {
        // A reserved Dock strip gives a stronger orientation signal than the
        // icon's distance to screen corners (especially large magnified icons).
        let reserved: [(DockSide, CGFloat)] = [(.left, visible.minX - screen.minX),
            (.right, screen.maxX - visible.maxX), (.bottom, visible.minY - screen.minY)]
        let sorted = reserved.sorted { $0.1 > $1.1 }
        if sorted[0].1 > 5, sorted[0].1 - sorted[1].1 > 1 {
            let near: Bool
            switch sorted[0].0 {
            case .left: near = anchor.minX <= visible.minX + 8
            case .right: near = anchor.maxX >= visible.maxX - 8
            case .bottom: near = anchor.minY <= visible.minY + 8
            }
            if near { return sorted[0].0 }
        }
        let distances: [(DockSide, CGFloat)] = [(.left, abs(anchor.midX - screen.minX)),
            (.right, abs(screen.maxX - anchor.midX)), (.bottom, abs(anchor.midY - screen.minY))]
        return distances.min(by: { $0.1 < $1.1 })?.0 ?? .bottom
    }

    /// Restrict the card to the side of the icon facing the usable display.
    /// Clamping against the entire visible frame can otherwise push an oversized
    /// card back over the Dock icon, stealing native clicks on small screens.
    static func availablePanelFrame(anchor: CGRect, screenFrame: CGRect, visible: CGRect) -> CGRect {
        let gap: CGFloat = 8
        switch side(anchor: anchor, screen: screenFrame, visible: visible) {
        case .left:
            let x = min(visible.maxX, max(visible.minX, anchor.maxX + gap))
            return CGRect(x: x, y: visible.minY, width: visible.maxX - x, height: visible.height)
        case .right:
            let x = max(visible.minX, min(visible.maxX, anchor.minX - gap))
            return CGRect(x: visible.minX, y: visible.minY, width: x - visible.minX, height: visible.height)
        case .bottom:
            let y = min(visible.maxY, max(visible.minY, anchor.maxY + gap))
            return CGRect(x: visible.minX, y: y, width: visible.width, height: visible.maxY - y)
        }
    }

    static func panelFrame(anchor: CGRect, screenFrame: CGRect, visible: CGRect, size: CGSize) -> CGRect {
        let available = availablePanelFrame(anchor: anchor, screenFrame: screenFrame, visible: visible)
        let width = min(size.width, available.width), height = min(size.height, available.height)
        let gap: CGFloat = 8
        var origin: CGPoint
        switch side(anchor: anchor, screen: screenFrame, visible: visible) {
        case .left: origin = CGPoint(x: anchor.maxX + gap, y: anchor.midY - height / 2)
        case .right: origin = CGPoint(x: anchor.minX - gap - width, y: anchor.midY - height / 2)
        case .bottom: origin = CGPoint(x: anchor.midX - width / 2, y: anchor.maxY + gap)
        }
        origin.x = min(max(origin.x, available.minX), available.maxX - width)
        origin.y = min(max(origin.y, available.minY), available.maxY - height)
        return CGRect(origin: origin, size: CGSize(width: width, height: height))
    }

    static func listMetrics(rowCount: Int, hasMore: Bool, maxHeight: CGFloat) -> (count: Int, footer: Bool, height: CGFloat)? {
        guard maxHeight.isFinite, maxHeight >= 68, rowCount > 0 else { return nil }
        let visibleRows = min(rowCount, maxRows, Int(min(CGFloat(maxRows), floor((maxHeight - 37) / 31))))
        let more = hasMore || visibleRows < rowCount
        var count = visibleRows
        // Reserve the overflow indicator when possible; never squeeze or clip a
        // clickable row merely because the display's usable height is smaller.
        if more, count > 1, CGFloat(37 + count * 31 + 19) > maxHeight { count -= 1 }
        let footer = more && CGFloat(37 + count * 31 + 19) <= maxHeight
        return (count, footer, CGFloat(37 + count * 31 + (footer ? 19 : 0)))
    }

    static func keepsPanelOpen(point: CGPoint, anchor: CGRect, panel: CGRect) -> Bool {
        if anchor.insetBy(dx: -5, dy: -5).contains(point) || panel.insetBy(dx: -5, dy: -5).contains(point) { return true }
        // A tapered corridor joins the icon's edge to the panel's edge. Unlike
        // the old full-width rectangle, it does not keep the previous panel
        // alive over a neighboring, magnified icon near the Dock boundary.
        func inBridge(_ axis: CGFloat, from: CGFloat, to: CGFloat, cross: CGFloat,
                      startLo: CGFloat, startHi: CGFloat, endLo: CGFloat, endHi: CGFloat) -> Bool {
            guard to > from, axis >= from, axis <= to else { return false }
            let t = (axis - from) / (to - from)
            return cross >= startLo + (endLo - startLo) * t - 5
                && cross <= startHi + (endHi - startHi) * t + 5
        }
        if panel.minY >= anchor.maxY {
            return inBridge(point.y, from: anchor.maxY, to: panel.minY, cross: point.x,
                            startLo: anchor.minX, startHi: anchor.maxX, endLo: panel.minX, endHi: panel.maxX)
        }
        if panel.maxY <= anchor.minY {
            return inBridge(-point.y, from: -anchor.minY, to: -panel.maxY, cross: point.x,
                            startLo: anchor.minX, startHi: anchor.maxX, endLo: panel.minX, endHi: panel.maxX)
        }
        if panel.minX >= anchor.maxX {
            return inBridge(point.x, from: anchor.maxX, to: panel.minX, cross: point.y,
                            startLo: anchor.minY, startHi: anchor.maxY, endLo: panel.minY, endHi: panel.maxY)
        }
        if panel.maxX <= anchor.minX {
            return inBridge(-point.x, from: -anchor.minX, to: -panel.maxX, cross: point.y,
                            startLo: anchor.minY, startHi: anchor.maxY, endLo: panel.minY, endHi: panel.maxY)
        }
        return false
    }

    static func shouldDismissAfterGrace(point: CGPoint, anchor: CGRect, panel: CGRect, rowTracking: Bool) -> Bool {
        !rowTracking && !keepsPanelOpen(point: point, anchor: anchor, panel: panel)
    }
}

private struct DockHoverRow: Sendable {
    let id: UUID
    let title: String
    let minimized: Bool
}
private struct DockHoverResult: Sendable {
    let app: DockRunningAppSnapshot
    let anchor: CGRect
    let rows: [DockHoverRow]
    let hasMore: Bool
}

/// Independent AX probe. No screenshot requests, no screen-recording APIs, no
/// title logging, and no persistent cache. Exact AX window handles exist only
/// while a single hover list is live. A row click is an explicit user action.
private final class DockHoverWindowProbe: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.FinderX.dockHover.ax", qos: .utility)
    private let inspector = DockAXInspector()
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var windows: [UUID: AXUIElement] = [:] // confined to queue
    private var app: DockRunningAppSnapshot?
    private var snapshotGeneration: UInt64?

    private func nextGeneration() -> UInt64 {
        lock.lock(); defer { lock.unlock() }; generation &+= 1; return generation
    }
    private func current(_ value: UInt64) -> Bool { lock.lock(); defer { lock.unlock() }; return generation == value }
    func invalidate() {
        _ = nextGeneration()
        queue.async { [self] in windows.removeAll(); app = nil; snapshotGeneration = nil }
    }

    func inspect(point: CGPoint, excluded: Set<String>, completion: @escaping @MainActor @Sendable (DockHoverResult?) -> Void) {
        let token = nextGeneration()
        queue.async { [self] in
            let deadline = ProcessInfo.processInfo.systemUptime + 0.75
            let result = probe(point: point, excluded: excluded, token: token, deadline: deadline)
            DispatchQueue.main.async { completion(result) }
        }
    }
    private func probe(point: CGPoint, excluded: Set<String>, token: UInt64, deadline: TimeInterval) -> DockHoverResult? {
        guard current(token) else { return nil }
        windows.removeAll(); app = nil; snapshotGeneration = nil
        guard let hit = inspector.dockItemHit(at: point), hit.item.isApplicationDockItem, hit.item.isRunning,
              let frame = hit.frame, hit.contains(point: point), current(token) else { return nil }
        let running = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map(Self.snapshot)
        guard let target = DockClickDecisionPolicy.uniquelyResolve(hit.item, running: running),
              !excluded.contains(target.bundleIdentifier?.lowercased() ?? ""), current(token), ProcessInfo.processInfo.systemUptime < deadline,
              let appElement = NSRunningApplication(processIdentifier: target.processIdentifier), target.isSameProcess(as: Self.snapshot(appElement)),
              let handles = DockWindowActionExecutor.windows(of: DockWindowActionExecutor.makeAXApp(target.processIdentifier)) else { return nil }
        var rows: [DockHoverRow] = []
        var handlesByID: [UUID: AXUIElement] = [:]
        var hasMore = false
        for handle in handles {
            guard current(token), ProcessInfo.processInfo.systemUptime < deadline else { hasMore = true; break }
            AXUIElementSetMessagingTimeout(handle, 0.12)
            guard DockWindowActionExecutor.isStandard(handle) else { continue }
            let state = DockWindowActionExecutor.minimizedState(handle)
            guard state == .visible || state == .minimized else { continue }
            if rows.count >= DockHoverLayout.maxRows { hasMore = true; break }
            let rawTitle = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: handle)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = rawTitle.isEmpty ? L("无标题窗口", "Untitled window") : String(rawTitle.prefix(240))
            let id = UUID()
            rows.append(DockHoverRow(id: id, title: title, minimized: state == .minimized))
            handlesByID[id] = handle
        }
        guard current(token), !rows.isEmpty else { return nil }
        windows = handlesByID; app = target; snapshotGeneration = token
        return DockHoverResult(app: target, anchor: frame, rows: rows, hasMore: hasMore)
    }

    func choose(_ id: UUID, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        lock.lock(); let token = generation; lock.unlock()
        queue.async { [self] in
            let success = activateRow(id, token: token)
            windows.removeAll(); app = nil; snapshotGeneration = nil
            DispatchQueue.main.async { completion(success) }
        }
    }
    private func activateRow(_ id: UUID, token: UInt64) -> Bool {
        guard current(token), snapshotGeneration == token, let window = windows[id], let target = app,
              let running = NSRunningApplication(processIdentifier: target.processIdentifier), !running.isTerminated,
              target.isSameProcess(as: Self.snapshot(running)) else { return false }
        var pid: pid_t = 0
        AXUIElementSetMessagingTimeout(window, 0.15)
        guard AXUIElementGetPid(window, &pid) == .success, pid == target.processIdentifier,
              DockWindowActionExecutor.isStandard(window) else { return false }
        let state = DockWindowActionExecutor.minimizedState(window)
        guard state == .visible || state == .minimized else { return false }
        if state == .minimized {
            var settable = DarwinBoolean(false)
            guard AXUIElementIsAttributeSettable(window, kAXMinimizedAttribute as CFString, &settable) == .success,
                  settable.boolValue, current(token), AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success else { return false }
        }
        guard current(token) else { return false }
        _ = running.activate(options: [])
        // Do not activate all windows or synthesize any keyboard shortcuts.
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success || state == .minimized
    }
    private static func snapshot(_ app: NSRunningApplication) -> DockRunningAppSnapshot {
        DockRunningAppSnapshot(processIdentifier: app.processIdentifier, bundleIdentifier: app.bundleIdentifier,
                               bundleURL: app.bundleURL, localizedName: app.localizedName, isHidden: app.isHidden, launchDate: app.launchDate)
    }
}

@MainActor
private final class DockHoverRowButton: NSButton {
    var rowID = UUID()
    var onTrackingChange: ((Bool) -> Void)?
    private var hoverArea: NSTrackingArea?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        onTrackingChange?(true)
        defer { onTrackingChange?(false) }
        super.mouseDown(with: event)
    }
    override func updateTrackingAreas() {
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area); hoverArea = area
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.13).cgColor
    }
    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
    }
}

@MainActor
private final class DockHoverPanel: NSPanel {
    private let glass = GlassSurfaceView(role: .popoverCard, cornerRadius: 15, enablesRimGlint: true, allowsNonKeyGlint: true)
    private let stack = NSStackView()
    var onChoose: ((UUID) -> Void)?
    var onRowTracking: ((Bool) -> Void)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false; isFloatingPanel = true; level = .floating
        isOpaque = false; backgroundColor = .clear; hasShadow = true; hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        animationBehavior = .none; becomesKeyOnlyIfNeeded = true
        contentView = glass
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 5; stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentContainer.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: glass.contentContainer.leadingAnchor, constant: 11),
            stack.trailingAnchor.constraint(equalTo: glass.contentContainer.trailingAnchor, constant: -11),
            stack.topAnchor.constraint(equalTo: glass.contentContainer.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: glass.contentContainer.bottomAnchor, constant: -10)
        ])
    }
    @discardableResult
    func render(_ result: DockHoverResult, anchor: CGRect, screen: NSScreen) -> Bool {
        clearRows()
        let available = DockHoverLayout.availablePanelFrame(anchor: anchor, screenFrame: screen.frame, visible: screen.visibleFrame)
        guard available.width >= 160,
              let metrics = DockHoverLayout.listMetrics(rowCount: result.rows.count, hasMore: result.hasMore, maxHeight: available.height) else { return false }
        let appName = result.app.localizedName ?? L("窗口", "Windows")
        let incomplete = result.hasMore || metrics.count < result.rows.count
        let captionText = incomplete && !metrics.footer ? appName + L(" · 部分窗口", " · Partial list") : appName
        let caption = NSTextField(labelWithString: captionText)
        caption.toolTip = captionText
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        caption.font = .systemFont(ofSize: 12, weight: .semibold)
        caption.textColor = .secondaryLabelColor; caption.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(caption)
        caption.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        caption.heightAnchor.constraint(equalToConstant: 17).isActive = true
        for row in result.rows.prefix(metrics.count) {
            let button = DockHoverRowButton(title: row.title, target: self, action: #selector(picked(_:)))
            button.rowID = row.id; button.bezelStyle = .inline; button.isBordered = false; button.alignment = .left
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.lineBreakMode = .byTruncatingTail
            button.image = NSImage(systemSymbolName: row.minimized ? "minus.rectangle" : "macwindow", accessibilityDescription: row.minimized ? L("已最小化", "Minimized") : L("窗口", "Window"))
            button.imagePosition = .imageLeading
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.onTrackingChange = { [weak self] tracking in self?.onRowTracking?(tracking) }
            button.contentTintColor = row.minimized ? .secondaryLabelColor : .labelColor
            button.toolTip = row.title // ephemeral; only while the list is visible
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            stack.addArrangedSubview(button)
            NSLayoutConstraint.activate([button.widthAnchor.constraint(equalTo: stack.widthAnchor), button.heightAnchor.constraint(equalToConstant: 26)])
        }
        if metrics.footer {
            let footer = NSTextField(labelWithString: L("仅显示部分窗口", "More windows not shown"))
            footer.font = .systemFont(ofSize: 10); footer.textColor = .tertiaryLabelColor
            footer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            footer.lineBreakMode = .byTruncatingTail
            stack.addArrangedSubview(footer)
            NSLayoutConstraint.activate([footer.widthAnchor.constraint(equalTo: stack.widthAnchor), footer.heightAnchor.constraint(equalToConstant: 14)])
        }
        let target = DockHoverLayout.panelFrame(anchor: anchor, screenFrame: screen.frame, visible: screen.visibleFrame,
                                                size: CGSize(width: 300, height: metrics.height))
        setFrame(target, display: false); glass.applyCurrentSettings()
        alphaValue = FinderMotion.shouldReduceMotion ? 1 : 0
        orderFrontRegardless()
        if !FinderMotion.shouldReduceMotion {
            FinderMotion.fadeWindow(self, to: 1, duration: 0.14, timing: FinderMotion.Timing.easeOut)
        }
        return true
    }
    @objc private func picked(_ sender: DockHoverRowButton) { onChoose?(sender.rowID) }
    func clearRows() {
        for view in stack.arrangedSubviews { stack.removeArrangedSubview(view); view.removeFromSuperview() }
    }
}

/// Strictly opt-in and event-driven: no idle timer. A stationary pointer triggers
/// a single bounded probe after dwell; subsequent motion only updates intent.
@MainActor
final class DockHoverWindowListService {
    static let shared = DockHoverWindowListService()
    private let probe = DockHoverWindowProbe()
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?
    private var excluded: Set<String> = []
    private var enabled = false
    private var paused = false
    private var systemAsleep = false, displayAsleep = false, sessionInactive = false
    private var panel: DockHoverPanel?
    private var anchor: CGRect?
    private var targetPID: pid_t?
    private var token: UInt64 = 0
    private var pending: DispatchWorkItem?
    private var leaveWork: DispatchWorkItem?
    private var leaveGeneration: UInt64 = 0
    private var rowTracking = false
    private var dwellPoint: CGPoint?
    private var lastProbedPoint: CGPoint?
    private var inFlight = false
    private var inFlightInvalidated = false
    private var choosing = false
    private var suppressUntilMotion: CGPoint?
    var isRunning: Bool { globalMonitor != nil && !paused }

    private init() {}
    func configure(enabled: Bool, excluded: Set<String>) {
        let changed = self.excluded != excluded
        self.excluded = excluded
        self.enabled = enabled
        if !enabled { stop(); return }
        if changed { dismiss() }
        installWorkspaceObservers()
        startMonitorsIfNeeded()
    }
    func stop() {
        enabled = false
        removeMonitors(); dismiss()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver); self.screenObserver = nil }
        systemAsleep = false; displayAsleep = false; sessionInactive = false; paused = false
    }
    private func startMonitorsIfNeeded() {
        guard enabled, !paused, globalMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(type: event.type, point: NSEvent.mouseLocation) }
        }
        guard globalMonitor != nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            if let self {
                let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                self.handle(type: event.type, point: point, panelEvent: self.panel != nil && event.window === self.panel)
            }
            return event
        }
    }
    private func removeMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
    }
    private func handle(type: NSEvent.EventType, point: CGPoint, panelEvent: Bool = false) {
        guard enabled, !paused else { return }
        if type != .mouseMoved {
            if choosing {
                if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown { dismiss(); suppressUntilMotion = point }
                return
            }
            if type == .leftMouseDown, panelEvent {
                cancelLeave()
                return
            }
            if type == .leftMouseDragged, rowTracking { return }
            dismiss(); suppressUntilMotion = point; return
        }
        if choosing || rowTracking { return }
        if let suppressed = suppressUntilMotion {
            guard hypot(suppressed.x - point.x, suppressed.y - point.y) > 6 else { return }
            suppressUntilMotion = nil
        }
        if let panel, let anchor, DockHoverLayout.keepsPanelOpen(point: point, anchor: anchor, panel: panel.frame) {
            cancelLeave()
            return
        }
        if panel != nil {
            if leaveWork == nil {
                leaveGeneration &+= 1
                let requested = leaveGeneration
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.leaveGeneration == requested else { return }
                    self.leaveWork = nil
                    let location = NSEvent.mouseLocation
                    guard let panel = self.panel, let anchor = self.anchor,
                          DockHoverLayout.shouldDismissAfterGrace(point: location, anchor: anchor, panel: panel.frame, rowTracking: self.rowTracking) else { return }
                    self.dismiss(); self.handle(type: .mouseMoved, point: location)
                }
                leaveWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + DockHoverLayout.leaveGrace, execute: work)
            }
            return
        }
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.frame.contains(point) }), NSEvent.pressedMouseButtons == 0 else { cancelDwell(); return }
        let f = screen.frame
        guard min(abs(point.x-f.minX), abs(point.x-f.maxX), abs(point.y-f.minY)) <= 200 else { cancelDwell(); return }
        if let old = dwellPoint, hypot(old.x-point.x, old.y-point.y) <= 5 { return }
        if dwellPoint == nil, let already = lastProbedPoint, hypot(already.x-point.x, already.y-point.y) <= 5 { return }
        token &+= 1; pending?.cancel(); dwellPoint = point; lastProbedPoint = nil
        if inFlight { invalidateProbe() }
        let requested = token
        let work = DispatchWorkItem { [weak self] in self?.beginProbe(token: requested, point: point) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + DockHoverLayout.dwellSeconds, execute: work)
    }
    private func cancelLeave() {
        leaveGeneration &+= 1; leaveWork?.cancel(); leaveWork = nil
    }
    private func setRowTracking(_ active: Bool) {
        guard panel != nil, !choosing else { return }
        rowTracking = active
        cancelLeave()
        if !active { handle(type: .mouseMoved, point: NSEvent.mouseLocation) }
    }
    private func invalidateProbe() {
        if inFlight {
            guard !inFlightInvalidated else { return }
            inFlightInvalidated = true
        }
        probe.invalidate()
    }
    private func cancelDwell() {
        token &+= 1; pending?.cancel(); pending = nil; dwellPoint = nil; lastProbedPoint = nil
        if inFlight { invalidateProbe() }
    }
    private func beginProbe(token requested: UInt64, point: CGPoint) {
        guard token == requested, enabled, !paused, !choosing, panel == nil else { return }
        guard PermissionManager.isGranted(.accessibility) else { stop(); return }
        pending = nil
        guard !inFlight else { return } // completion rechecks latest pointer intent
        let location = NSEvent.mouseLocation
        guard hypot(location.x-point.x, location.y-point.y) <= 5 else {
            dwellPoint = nil
            handle(type: .mouseMoved, point: location)
            return
        }
        guard let top = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.maxY ?? NSScreen.screens.first?.frame.maxY else { dwellPoint = nil; return }
        inFlight = true; inFlightInvalidated = false; lastProbedPoint = point
        let axPoint = CGPoint(x: point.x, y: top - point.y)
        probe.inspect(point: axPoint, excluded: excluded) { [weak self] result in
            guard let self else { return }
            self.inFlight = false; self.inFlightInvalidated = false
            guard self.enabled, !self.paused else { return }
            let location = NSEvent.mouseLocation
            if self.token != requested {
                // Honor a newer dwell which is still waiting. If it already
                // expired while the serial AX probe was busy, rearm exactly once.
                if self.pending == nil, let intended = self.dwellPoint {
                    self.beginProbe(token: self.token, point: intended)
                }
                return
            }
            self.dwellPoint = nil
            guard hypot(location.x-point.x, location.y-point.y) <= 5 else {
                self.lastProbedPoint = nil
                self.handle(type: .mouseMoved, point: location)
                return
            }
            guard let result else { return }
            let anchor = DockHoverLayout.cocoaRect(result.anchor, primaryTop: top)
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) }),
                  anchor.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation) else { self.probe.invalidate(); return }
            let panel = DockHoverPanel(); panel.onChoose = { [weak self] id in self?.choose(id) }
            panel.onRowTracking = { [weak self] active in self?.setRowTracking(active) }
            guard panel.render(result, anchor: anchor, screen: screen) else { self.probe.invalidate(); return }
            self.panel = panel; self.anchor = anchor; self.targetPID = result.app.processIdentifier
        }
    }
    private func choose(_ id: UUID) {
        guard !choosing else { return }; choosing = true
        rowTracking = false; cancelLeave()
        // Hide immediately without clearing the probe's current exact handle until the action completes.
        panel?.orderOut(nil); panel?.clearRows(); panel = nil; anchor = nil; targetPID = nil
        let selectionToken = token
        probe.choose(id) { [weak self] success in
            guard let self, self.token == selectionToken else { return }
            self.choosing = false; self.suppressUntilMotion = NSEvent.mouseLocation; self.dismiss()
            if !success, self.enabled, !self.paused { NSSound.beep() }
        }
    }
    private func dismiss() {
        cancelDwell(); cancelLeave(); rowTracking = false
        panel?.orderOut(nil); panel?.clearRows(); panel = nil; anchor = nil; targetPID = nil
        invalidateProbe(); choosing = false
    }
    private func installWorkspaceObservers() {
        guard workspaceObservers.isEmpty else { return }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                     object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            }
        }
        let nc = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.didTerminateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification]
        for name in names {
            workspaceObservers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { self?.workspaceChanged(note) }
            })
        }
    }
    private func workspaceChanged(_ note: Notification) {
        switch note.name {
        case NSWorkspace.willSleepNotification: systemAsleep = true
        case NSWorkspace.didWakeNotification: systemAsleep = false
        case NSWorkspace.screensDidSleepNotification: displayAsleep = true
        case NSWorkspace.screensDidWakeNotification: displayAsleep = false
        case NSWorkspace.sessionDidResignActiveNotification: sessionInactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionInactive = false; systemAsleep = false; displayAsleep = false
        case NSWorkspace.activeSpaceDidChangeNotification:
            dismiss()
            return
        case NSWorkspace.didTerminateApplicationNotification:
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier == targetPID { dismiss() }
            return
        default: return
        }
        paused = systemAsleep || displayAsleep || sessionInactive
        if paused { removeMonitors(); dismiss() }
        else { startMonitorsIfNeeded() }
    }
}
