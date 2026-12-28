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
    static func availablePanelFrame(anchor: CGRect, screenFrame: CGRect, visible: CGRect, forceBottom: Bool = false, gap: CGFloat = 8) -> CGRect {
        switch forceBottom ? DockSide.bottom : side(anchor: anchor, screen: screenFrame, visible: visible) {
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

    static func panelFrame(anchor: CGRect, screenFrame: CGRect, visible: CGRect, size: CGSize, forceBottom: Bool = false, gap: CGFloat = 8) -> CGRect {
        let available = availablePanelFrame(anchor: anchor, screenFrame: screenFrame, visible: visible, forceBottom: forceBottom, gap: gap)
        let width = min(size.width, available.width), height = min(size.height, available.height)
        var origin: CGPoint
        switch forceBottom ? DockSide.bottom : side(anchor: anchor, screen: screenFrame, visible: visible) {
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
    let size: CGSize
    var nativeWindowNumber: Int? = nil
}
private struct DockHoverResult: Sendable {
    let app: DockRunningAppSnapshot
    let anchor: CGRect
    let rows: [DockHoverRow]
    let hasMore: Bool
    var localAllowedIDs: Set<CGWindowID>? = nil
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
    private var spatialIdentity: SpatialDockProcessIdentity?
    private var spatialDisplay: SpatialDockDisplay?
    private var spatialDesktopID: UInt64?
    private var spatialDisplays: [SpatialDockDisplay] = []
    private var spatialParkedIDs = Set<CGWindowID>()

    private func nextGeneration() -> UInt64 {
        lock.lock(); defer { lock.unlock() }; generation &+= 1; return generation
    }
    private func current(_ value: UInt64) -> Bool { lock.lock(); defer { lock.unlock() }; return generation == value }
    func invalidate() {
        _ = nextGeneration()
        queue.async { [self] in clearSnapshot() }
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
        clearSnapshot()
        guard let hit = inspector.dockItemHit(at: point), hit.item.isApplicationDockItem, hit.item.isRunning,
              let frame = hit.frame, hit.contains(point: point), current(token) else { return nil }
        let running = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map(Self.snapshot)
        guard let target = DockClickDecisionPolicy.uniquelyResolve(hit.item, running: running),
              !excluded.contains(target.bundleIdentifier?.lowercased() ?? ""), current(token), ProcessInfo.processInfo.systemUptime < deadline,
              let appElement = NSRunningApplication(processIdentifier: target.processIdentifier), target.isSameProcess(as: Self.snapshot(appElement)) else { return nil }
        if target.processIdentifier == getpid() { return DockHoverResult(app: target, anchor: frame, rows: [], hasMore: false) }
        guard let handles = DockWindowActionExecutor.windows(of: DockWindowActionExecutor.makeAXApp(target.processIdentifier)) else { return nil }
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
            let winSize = Self.copySize(from: handle) ?? CGSize(width: 900, height: 620)
            let id = UUID()
            rows.append(DockHoverRow(id: id, title: title, minimized: state == .minimized, size: winSize))
            handlesByID[id] = handle
        }
        guard current(token), !rows.isEmpty else { return nil }
        guard let identity = SpatialDockProcessIdentity.read(appElement) else { return nil }
        windows = handlesByID; app = target; snapshotGeneration = token; spatialIdentity = identity
        return DockHoverResult(app: target, anchor: frame, rows: rows, hasMore: hasMore)
    }

    /// Spatial Dock already knows the intended PID/display. Only fetch actual
    /// windows in that workspace once, after hover dwell. In particular never
    /// turn an all-Space AppKit/Electron auxiliary surface into a window row.
    func inspectSpatial(group: SpatialDockAppGroup, display: SpatialDockDisplay,
                        displays: [SpatialDockDisplay], expected: SpatialDockProcessIdentity,
                        completion: @escaping @MainActor @Sendable (DockHoverResult?) -> Void) {
        let token = nextGeneration()
        queue.async { [self] in
            clearSnapshot()
            let deadline = ProcessInfo.processInfo.systemUptime + 0.7
            guard current(token), let running = NSRunningApplication(processIdentifier: group.pid),
                  SpatialDockProcessIdentity.read(running) == expected else {
                DispatchQueue.main.async { completion(nil) }; return
            }
            // For the modern read-only workspace API prefer exact per-Space
            // IDs. The original grouped visible/parked IDs remain the safe
            // fallback on systems where this private read-only symbol is absent.
            let previous=Dictionary(group.windows.compactMap{w in w.scopeDisplay.map{(w.id,$0)}},uniquingKeysWith:{a,_ in a})
            let scope=SpatialDockSpaceScope.membership(displays:displays,pids:[group.pid],previousOwners:previous)
            let desktop=scope?.desktops.first(where:{$0.display==display.id})
            if let desktop,!desktop.isOrdinary {DispatchQueue.main.async{completion(nil)};return}
            // If a previously verified group has lost topology, do not
            // recover arbitrary neighboring windows from its stale snapshot.
            if (group.scopeSpaceID != nil && group.scopeSpaceID != desktop?.currentID) ||
                group.windows.contains(where:{w in w.scopeSpaceID != nil && w.scopeSpaceID != desktop?.currentID}) {
                DispatchQueue.main.async{completion(nil)};return
            }
            let workspaceIDs=scope?.assignedIDs(pid:group.pid,display:display.id)
            let parked=Set(group.windows.filter{window in window.minimized &&
                (scope?.permitsParked(window,display:display.id) ?? (window.scopeSpaceID==nil))}.map(\.id))
            let fallback=SpatialDockWindowIndex.currentWindows(regularPIDs:[group.pid]) ?? []
            let fallbackIDs=Set(fallback.filter{SpatialDockPolicy.owner(of:$0.bounds,displays:displays,previous:display.id)==display.id}.map(\.id))
                .intersection(group.windows.map(\.id))
            let allowed=(workspaceIDs ?? fallbackIDs).union(parked)
            guard !allowed.isEmpty, current(token) else { DispatchQueue.main.async { completion(nil) }; return }
            let target = Self.snapshot(running)
            if group.pid == getpid() {
                let result = DockHoverResult(app: target, anchor: .zero, rows: [], hasMore: false, localAllowedIDs: allowed)
                DispatchQueue.main.async { completion(result) }; return
            }
            guard let handles = DockWindowActionExecutor.windows(of: DockWindowActionExecutor.makeAXApp(group.pid)) else {
                DispatchQueue.main.async { completion(nil) }; return
            }
            var rows: [DockHoverRow] = [], byID: [UUID: AXUIElement] = [:], seen = Set<CGWindowID>(), hasMore = false
            for handle in handles {
                guard current(token), ProcessInfo.processInfo.systemUptime < deadline else { hasMore = true; break }
                AXUIElementSetMessagingTimeout(handle, 0.12)
                guard let id = SpatialDockAXWindowID.read(handle), allowed.contains(id), seen.insert(id).inserted,
                      DockWindowActionExecutor.isStandard(handle) else { continue }
                let state = DockWindowActionExecutor.minimizedState(handle)
                guard state == .visible || state == .minimized else { continue }
                if rows.count >= DockHoverLayout.maxRows { hasMore = true; break }
                let raw = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: handle)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let row = DockHoverRow(id: UUID(), title: raw.isEmpty ? L("无标题窗口", "Untitled window") : String(raw.prefix(240)),
                                       minimized: state == .minimized, size: Self.copySize(from: handle) ?? CGSize(width: 900, height: 620))
                rows.append(row); byID[row.id] = handle
            }
            guard current(token), !rows.isEmpty,
                  desktop == nil || SpatialDockSpaceScope.topology(displays: displays)?.first(where: { $0.display == display.id })?.currentID == desktop?.currentID else {
                DispatchQueue.main.async { completion(nil) }; return
            }
            windows = byID; app = target; snapshotGeneration = token
            spatialIdentity = expected; spatialDisplay = display; spatialDesktopID = desktop?.currentID; spatialDisplays = displays; spatialParkedIDs = parked
            let result = DockHoverResult(app: target, anchor: .zero, rows: rows, hasMore: hasMore)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func clearSnapshot() {
        windows.removeAll(); app = nil; snapshotGeneration = nil
        spatialIdentity = nil; spatialDisplay = nil; spatialDesktopID = nil; spatialDisplays = []; spatialParkedIDs.removeAll()
    }

    private func validatesSpatialProcessAndDesktop(_ running: NSRunningApplication, window: AXUIElement) -> Bool {
        guard let spatialIdentity else { return true }
        guard SpatialDockProcessIdentity.read(running) == spatialIdentity else { return false }
        guard let display=spatialDisplay,let id=SpatialDockAXWindowID.read(window) else{return false}
        let pid=running.processIdentifier
        if let desktopID=spatialDesktopID {
            guard let scope=SpatialDockSpaceScope.membership(displays:spatialDisplays,pids:[pid]),
                  scope.activeIDs[display.id]==desktopID else{return false}
            if let ids=scope.assignedIDs(pid:pid,display:display.id) {
                if ids.contains(id){return true}
                if let owner=scope.windowOwners?[id],owner != display.id{return false}
                return spatialParkedIDs.contains(id) && DockWindowActionExecutor.minimizedState(window) == .minimized
            }
        }
        return (SpatialDockWindowIndex.currentWindows(regularPIDs:[pid]) ?? []).contains {
            $0.id==id && SpatialDockPolicy.owner(of:$0.bounds,displays:spatialDisplays,previous:display.id)==display.id
        } || (spatialParkedIDs.contains(id) && DockWindowActionExecutor.minimizedState(window) == .minimized)

    }

    private static func copySize(from element: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axVal = value as! AXValue
        guard AXValueGetType(axVal) == .cgSize else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(axVal, .cgSize, &size), size.width >= 120, size.height >= 80 else { return nil }
        return size
    }

    func choose(_ id: UUID, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        lock.lock(); let token = generation; lock.unlock()
        queue.async { [self] in
            let success = activateRow(id, token: token)
            clearSnapshot()
            DispatchQueue.main.async { completion(success) }
        }
    }

    /// Moves a window via Accessibility (`kAXPositionAttribute`) to the target AX top-left origin,
    /// unminimizing and raising it on drop. Uses zero Screen Recording APIs.
    func move(_ id: UUID, toAXOrigin axOrigin: CGPoint, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        lock.lock(); let token = generation; lock.unlock()
        queue.async { [self] in
            let success = moveRow(id, toAXOrigin: axOrigin, token: token)
            clearSnapshot()
            DispatchQueue.main.async { completion(success) }
        }
    }

    private func moveRow(_ id: UUID, toAXOrigin axOrigin: CGPoint, token: UInt64) -> Bool {
        guard current(token), snapshotGeneration == token, let window = windows[id], let target = app,
              let running = NSRunningApplication(processIdentifier: target.processIdentifier), !running.isTerminated,
              target.isSameProcess(as: Self.snapshot(running)), validatesSpatialProcessAndDesktop(running, window: window) else { return false }
        var pid: pid_t = 0
        AXUIElementSetMessagingTimeout(window, 0.2)
        guard AXUIElementGetPid(window, &pid) == .success, pid == target.processIdentifier,
              DockWindowActionExecutor.isStandard(window) else { return false }
        let state = DockWindowActionExecutor.minimizedState(window)
        guard state == .visible || state == .minimized else { return false }
        if state == .minimized {
            var settable = DarwinBoolean(false)
            guard AXUIElementIsAttributeSettable(window, kAXMinimizedAttribute as CFString, &settable) == .success,
                  settable.boolValue, current(token),
                  AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success else { return false }
        }
        var posSettable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &posSettable) == .success,
              posSettable.boolValue, current(token) else { return false }
        var pt = axOrigin
        guard let axPos = AXValueCreate(.cgPoint, &pt) else { return false }
        let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, axPos) == .success
        guard current(token) else { return moved }
        _ = focusExactWindow(window, running: running, token: token)
        return moved
    }

    private func activateRow(_ id: UUID, token: UInt64) -> Bool {
        guard current(token), snapshotGeneration == token, let window = windows[id], let target = app,
              let running = NSRunningApplication(processIdentifier: target.processIdentifier), !running.isTerminated,
              target.isSameProcess(as: Self.snapshot(running)), validatesSpatialProcessAndDesktop(running, window: window) else { return false }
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
        // Do not activate all windows or synthesize keyboard shortcuts.
        return focusExactWindow(window, running: running, token: token)
    }

    private func focusExactWindow(_ window: AXUIElement, running: NSRunningApplication, token: UInt64) -> Bool {
        // Stage Manager can expose the app as active while a sibling remains
        // focused. Select the exact row's window, then verify focused-window
        // identity on this existing bounded queue; never claim the sibling.
        guard running.processIdentifier != getpid(), current(token) else { return false }
        let axApp = DockWindowActionExecutor.makeAXApp(running.processIdentifier)
        _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        guard current(token) else { return false }
        _ = AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if !running.isActive, current(token) { _ = running.activate(options: []) }
        guard current(token) else { return false }
        let raised = AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        var active = false, readable = false
        repeat {
            guard current(token) else { return false }
            active = running.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == running.processIdentifier
            if active {
                var focused: CFTypeRef?
                if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focused) == .success, let focused {
                    readable = true
                    if CFEqual(focused, window) { return true }
                }
            }
            usleep(20_000)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return active && !readable && raised
    }

    private static func snapshot(_ app: NSRunningApplication) -> DockRunningAppSnapshot {
        DockRunningAppSnapshot(processIdentifier: app.processIdentifier, bundleIdentifier: app.bundleIdentifier,
                               bundleURL: app.bundleURL, localizedName: app.localizedName, isHidden: app.isHidden, launchDate: app.launchDate)
    }
}

/// Translucent drop-target outline shown while dragging a window card from the Dock hover list.
/// Displays only the window's title, app icon, and target screen name — zero Screen Recording.
@MainActor
private final class DockWindowDropPreviewPanel: NSPanel {
    private let glass = GlassSurfaceView(role: .floatingPill, cornerRadius: 14, enablesRimGlint: true, allowsNonKeyGlint: true)
    private let badge = GlassSurfaceView(role: .floatingPill, cornerRadius: 12, enablesRimGlint: false, allowsNonKeyGlint: false)
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")
    private var targetWindowSize = CGSize(width: 900, height: 620)

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false; isFloatingPanel = true; level = .floating
        isOpaque = false; backgroundColor = .clear; hasShadow = false; ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        animationBehavior = .none

        glass.wantsLayer = true
        glass.layer?.borderWidth = 2
        glass.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.72).cgColor
        contentView = glass

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 18).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 18).isActive = true

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail

        hintLabel.font = .systemFont(ofSize: 10, weight: .medium)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView(views: [titleLabel, hintLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1

        let row = NSStackView(views: [iconView, textStack])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        badge.contentContainer.addSubview(row)
        badge.translatesAutoresizingMaskIntoConstraints = false
        glass.contentContainer.addSubview(badge)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: badge.contentContainer.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: badge.contentContainer.trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: badge.contentContainer.topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: badge.contentContainer.bottomAnchor, constant: -8),
            badge.centerXAnchor.constraint(equalTo: glass.contentContainer.centerXAnchor),
            badge.centerYAnchor.constraint(equalTo: glass.contentContainer.centerYAnchor),
            badge.widthAnchor.constraint(lessThanOrEqualTo: glass.contentContainer.widthAnchor, constant: -24),
            badge.widthAnchor.constraint(lessThanOrEqualToConstant: 320)
        ])
    }

    func begin(title: String, appIcon: NSImage?, windowSize: CGSize, at screenPoint: CGPoint) {
        targetWindowSize = windowSize
        titleLabel.stringValue = title
        iconView.image = appIcon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
        glass.applyCurrentSettings()
        badge.applyCurrentSettings()
        update(at: screenPoint)
        alphaValue = FinderMotion.shouldReduceMotion ? 0.88 : 0
        orderFrontRegardless()
        if !FinderMotion.shouldReduceMotion {
            FinderMotion.fadeWindow(self, to: 0.88, duration: 0.12, timing: FinderMotion.Timing.easeOut)
        }
    }

    @discardableResult
    func update(at screenPoint: CGPoint) -> NSRect {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(screenPoint) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(max(240, targetWindowSize.width), visible.width)
        let h = min(max(160, targetWindowSize.height), visible.height)
        let rawX = screenPoint.x - w * 0.5
        let rawY = screenPoint.y - h + 28 // align titlebar region with cursor
        let x = min(max(rawX, visible.minX), visible.maxX - w)
        let y = min(max(rawY, visible.minY), visible.maxY - h)
        let target = NSRect(x: round(x), y: round(y), width: round(w), height: round(h))
        let screenName = screen?.localizedName ?? L("当前屏幕", "Current Display")
        hintLabel.stringValue = L("松手移动至 · \(screenName)", "Release to move · \(screenName)")
        if frame != target { setFrame(target, display: false) }
        return target
    }

    func dismiss() {
        orderOut(nil)
    }
}

@MainActor
private final class DockHoverRowButton: NSButton {
    var rowID = UUID()
    var rowTitle = ""
    var windowSize = CGSize(width: 900, height: 620)
    var onTrackingChange: ((Bool) -> Void)?
    var onDragBegan: ((UUID, String, CGSize, CGPoint) -> Void)?
    var onDragMoved: ((CGPoint) -> Void)?
    var onDragEnded: ((UUID, CGPoint, Bool) -> Void)?
    private var hoverArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onTrackingChange?(true)
        defer { onTrackingChange?(false) }

        let startScreen = NSEvent.mouseLocation
        var dragging = false
        var cancelled = false
        var ended = false

        while !ended, let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown, .rightMouseDown]) {
            switch next.type {
            case .leftMouseDragged:
                let pt = NSEvent.mouseLocation
                if !dragging && hypot(pt.x - startScreen.x, pt.y - startScreen.y) >= 6 {
                    dragging = true
                    onDragBegan?(rowID, rowTitle, windowSize, pt)
                } else if dragging {
                    onDragMoved?(pt)
                }
            case .leftMouseUp:
                ended = true
            case .keyDown:
                if next.keyCode == 53 { // Escape cancels drag
                    cancelled = true
                    ended = true
                }
            case .rightMouseDown:
                cancelled = true
                ended = true
            default:
                break
            }
        }

        if dragging {
            onDragEnded?(rowID, NSEvent.mouseLocation, cancelled)
        } else if !cancelled {
            let local = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
            if bounds.contains(local) {
                sendAction(action, to: target)
            }
        }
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
    var onDragBegan: ((UUID, String, CGSize, CGPoint) -> Void)?
    var onDragMoved: ((CGPoint) -> Void)?
    var onDragEnded: ((UUID, CGPoint, Bool) -> Void)?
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
    func render(_ result: DockHoverResult, anchor: CGRect, screen: NSScreen, spatial: Bool = false) -> Bool {
        clearRows()
        let gap: CGFloat = spatial ? 8 : 30
        let available = DockHoverLayout.availablePanelFrame(anchor: anchor, screenFrame: screen.frame, visible: screen.visibleFrame, forceBottom: spatial, gap: gap)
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
            button.rowID = row.id; button.rowTitle = row.title; button.windowSize = row.size
            button.bezelStyle = .inline; button.isBordered = false; button.alignment = .left
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.lineBreakMode = .byTruncatingTail
            button.image = NSImage(systemSymbolName: row.minimized ? "minus.rectangle" : "macwindow", accessibilityDescription: row.minimized ? L("已最小化", "Minimized") : L("窗口", "Window"))
            button.imagePosition = .imageLeading
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.onTrackingChange = { [weak self] tracking in self?.onRowTracking?(tracking) }
            button.onDragBegan = { [weak self] id, title, size, pt in self?.onDragBegan?(id, title, size, pt) }
            button.onDragMoved = { [weak self] pt in self?.onDragMoved?(pt) }
            button.onDragEnded = { [weak self] id, pt, cancelled in self?.onDragEnded?(id, pt, cancelled) }
            button.contentTintColor = row.minimized ? .secondaryLabelColor : .labelColor
            button.toolTip = L("点击切到窗口 · 拖拽移至目标位置或屏幕", "Click to focus · Drag to move window to another position or display")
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
                                                size: CGSize(width: 300, height: metrics.height), forceBottom: spatial, gap: gap)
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
    private let pointerLocation: () -> CGPoint
    private let installEventMonitors: Bool
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?
    private var excluded: Set<String> = []
    private var enabled = false
    private var paused = false
    private var systemAsleep = false, displayAsleep = false, sessionInactive = false
    private var panel: DockHoverPanel?
    private var dropPreview: DockWindowDropPreviewPanel?
    private var currentAppIcon: NSImage?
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
    private struct SpatialIntent {
        weak var owner: AnyObject?
        let id: SpatialDockRailID
        let group: SpatialDockAppGroup
        let display: SpatialDockDisplay
        let displays: [SpatialDockDisplay]
        let identity: SpatialDockProcessIdentity
        let anchor: () -> CGRect?
        let fallbackName: () -> Void
    }
    private var spatial: SpatialIntent?
    private var spatialFallback = false
    private var localRows: [UUID: Int] = [:]
    var isRunning: Bool { globalMonitor != nil && !paused }
    var spatialHoverPanelFrame: CGRect? { spatial == nil ? nil : panel?.frame }

    // Injectable pointer source for deterministic native panel fixtures; the
    // production singleton always uses real NSEvent and one monitor pair.
    init(pointerLocation: @escaping () -> CGPoint = { NSEvent.mouseLocation }, installEventMonitors: Bool = true) {
        self.pointerLocation = pointerLocation
        self.installEventMonitors = installEventMonitors
    }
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
        guard installEventMonitors, enabled, !paused, globalMonitor == nil else { return }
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
    /// Called by the Spatial Dock's existing local hover tracking. No second
    /// event monitor, no per-frame AX: the same dwell/serial probe/presenter
    /// handles both the native Dock and the Spatial Dock. Returning true means
    /// the caller must not present its own name bubble.
    @discardableResult
    func offerSpatialHover(owner: AnyObject, entry: SpatialDockRailItem, displayID: CGDirectDisplayID,
                           anchor: @escaping () -> CGRect?, fallbackName: @escaping () -> Void) -> Bool {
        // A row action already chosen by the user is not cancellable merely
        // because the pointer moves over the rail while AX is resolving it.
        guard !choosing else { return true }
        if let suppressed = suppressUntilMotion {
            let location = pointerLocation()
            guard hypot(suppressed.x-location.x, suppressed.y-location.y) > 6 else { return false }
            suppressUntilMotion = nil
        }
        guard enabled, !paused, let group = entry.group,
              AppSettings.shared.dockHoverWindowListEnabled else {
            endSpatialHover(owner: owner, immediately: true)
            return false
        }
        // Cheap per-frame identity gate first; never repeatedly enumerate apps,
        // screens or AX windows while pointer magnification is animating.
        if let spatial, spatial.owner === owner, spatial.id == entry.id, spatial.group.pid == group.pid,spatial.group.scopeSpaceID == group.scopeSpaceID {
            if spatialFallback { return false }
            cancelLeave(); return true
        }
        // Our own list uses NSApp.windows on the main thread. Only another
        // process needs the Accessibility window probe.
        guard let running = NSRunningApplication(processIdentifier: group.pid),
              !excluded.contains(running.bundleIdentifier?.lowercased() ?? ""),
              let identity = SpatialDockProcessIdentity.read(running),
              group.pid == getpid() || PermissionManager.isGranted(.accessibility) else {
            endSpatialHover(owner: owner, immediately: true)
            return false
        }
        let displays = NSScreen.screens.compactMap { screen -> SpatialDockDisplay? in
            guard let id = SpatialDockController.displayID(screen) else { return nil }
            return SpatialDockDisplay(id: id, bounds: CGDisplayBounds(id))
        }
        guard let display = displays.first(where: { $0.id == displayID }) else { return false }
        dismiss()
        spatial = SpatialIntent(owner: owner, id: entry.id, group: group, display: display, displays: displays,
                                identity: identity, anchor: anchor, fallbackName: fallbackName)
        targetPID = group.pid
        let requested = token
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.token == requested else { return }
            self.pending = nil; self.beginSpatialProbe(token: requested)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + DockHoverLayout.dwellSeconds, execute: work)
        return true
    }

    func endSpatialHover(owner: AnyObject, immediately: Bool = false) {
        guard spatial?.owner === owner else { return }
        if immediately || panel == nil { dismiss() }
        else { handle(type: .mouseMoved, point: pointerLocation()) }
    }

    private func beginSpatialProbe(token requested: UInt64) {
        guard token == requested, let spatial, spatial.owner != nil, enabled, !paused, !choosing,
              let rect = spatial.anchor(), rect.insetBy(dx: -7, dy: -7).contains(pointerLocation()) else {
            if token == requested { dismiss() }; return
        }
        guard !inFlight else { return } // current completion rearms latest intent
        inFlight = true; inFlightInvalidated = false
        probe.inspectSpatial(group: spatial.group, display: spatial.display, displays: spatial.displays, expected: spatial.identity) { [weak self] result in
            guard let self else { return }
            self.inFlight = false; self.inFlightInvalidated = false
            guard self.enabled, !self.paused else { return }
            if self.token != requested {
                self.resumeLatestIntent()
                return
            }
            guard let intent = self.spatial, intent.owner != nil, let anchor = intent.anchor(),
                  anchor.insetBy(dx: -7, dy: -7).contains(self.pointerLocation()),
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) }) else { self.dismiss(); return }
            if let result, self.present(result, anchor: anchor, screen: screen, spatial: true) { return }
            // No matching window/permission/space: show only the app name. The
            // failed hover is remembered until leaving, not reprobed every frame.
            self.probe.invalidate(); self.spatialFallback = true; intent.fallbackName()
        }
    }

    private func resumeLatestIntent() {
        guard pending == nil else { return }
        if spatial != nil, !spatialFallback { beginSpatialProbe(token: token) }
        else if let intended = dwellPoint { beginProbe(token: token, point: intended) }
    }

    private func localResult(_ result: DockHoverResult) -> DockHoverResult? {
        guard result.app.processIdentifier == getpid() else { return result }
        let available = NSApp.windows.compactMap { window -> (NSWindow, CGWindowID)? in
            guard window.styleMask.contains(.titled), !window.styleMask.contains(.fullScreen),
                  window.canBecomeMain, window.isVisible || window.isMiniaturized,
                  let id = SpatialDockPolicy.windowID(for: window.windowNumber),
                  result.localAllowedIDs?.contains(id) ?? true else { return nil }
            return (window, id)
        }
        guard !available.isEmpty else { return nil }
        let rows = available.prefix(DockHoverLayout.maxRows).map { window, id in
            DockHoverRow(id: UUID(), title: window.title.isEmpty ? "Finder X" : String(window.title.prefix(240)),
                         minimized: window.isMiniaturized, size: window.frame.size, nativeWindowNumber: Int(id))
        }
        localRows = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.nativeWindowNumber.map { (row.id, $0) } })
        return DockHoverResult(app: result.app, anchor: result.anchor, rows: rows, hasMore: available.count > rows.count)
    }

    @discardableResult
    private func present(_ unresolved: DockHoverResult, anchor: CGRect, screen: NSScreen, spatial: Bool) -> Bool {
        guard let result = localResult(unresolved) else { return false }
        let panel = DockHoverPanel(); panel.onChoose = { [weak self] id in self?.choose(id) }
        panel.onRowTracking = { [weak self] active in self?.setRowTracking(active) }
        panel.onDragBegan = { [weak self] id, title, size, pt in self?.beginWindowDrag(id: id, title: title, size: size, at: pt) }
        panel.onDragMoved = { [weak self] pt in self?.updateWindowDrag(at: pt) }
        panel.onDragEnded = { [weak self] id, pt, cancelled in self?.endWindowDrag(id: id, at: pt, cancelled: cancelled) }
        guard panel.render(result, anchor: anchor, screen: screen, spatial: spatial) else { localRows.removeAll(); return false }
        currentAppIcon = NSRunningApplication(processIdentifier: result.app.processIdentifier)?.icon
        self.panel = panel; self.anchor = anchor; targetPID = result.app.processIdentifier
        return true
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
        // The owned rail reports hover intent after local event monitors.
        // While awaiting its probe, bypass the native Dock hit test.
        if let spatial, panel == nil {
            if spatial.anchor()?.insetBy(dx: -7, dy: -7).contains(point) == true { return }
            dismiss()
        }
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
        // When the custom Dock has acquired the replacement lease, there is
        // no native rail to probe. Owned rails arm their own spatial intent.
        if SpatialNativeDockVisibility.shared.active {
            if pending != nil || dwellPoint != nil || inFlight { cancelDwell() }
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
                self.resumeLatestIntent()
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
            if !self.present(result, anchor: anchor, screen: screen, spatial: false) { self.probe.invalidate() }
        }
    }

    private func beginWindowDrag(id: UUID, title: String, size: CGSize, at screenPoint: CGPoint) {
        guard !choosing else { return }
        cancelLeave()
        let preview = dropPreview ?? DockWindowDropPreviewPanel()
        dropPreview = preview
        preview.begin(title: title, appIcon: currentAppIcon, windowSize: size, at: screenPoint)
        if let panel {
            if FinderMotion.shouldReduceMotion {
                panel.alphaValue = 0.25
            } else {
                FinderMotion.fadeWindow(panel, to: 0.25, duration: 0.12, timing: FinderMotion.Timing.easeOut)
            }
        }
        FinderHaptics.tap()
    }

    private func updateWindowDrag(at screenPoint: CGPoint) {
        dropPreview?.update(at: screenPoint)
    }

    private func performLocalRow(_ nativeID:Int,selectionToken:UInt64,moveTo:NSPoint?=nil) {
        let intent=spatial
        let complete:@MainActor @Sendable (Bool)->Void = {[weak self] permitted in
            guard let self,self.token==selectionToken else{return}
            let window=NSApp.windows.first(where:{$0.windowNumber==nativeID})
            if permitted,let window,!window.styleMask.contains(.fullScreen) {
                if window.isMiniaturized {window.deminiaturize(nil)}
                if let moveTo {window.setFrameOrigin(moveTo)}
                NSApp.activate(ignoringOtherApps:true);window.makeKeyAndOrderFront(nil)
            } else if self.enabled,!self.paused {NSSound.beep()}
            self.suppressUntilMotion=NSEvent.mouseLocation;self.dismiss()
        }
        guard let id = SpatialDockPolicy.windowID(for: nativeID) else { complete(false); return }
        guard let intent else{complete(true);return}
        let display=intent.display.id,displays=intent.displays,group=intent.group
        // Own process never traverses AX. Only the lightweight WindowServer
        // scope read happens off main, then validate the original row ID.
        DispatchQueue.global(qos:.userInitiated).async {
            let pid=getpid()
            let scope=SpatialDockSpaceScope.membership(displays:displays,pids:[pid])
            let matchesSpace=group.scopeSpaceID==nil || scope?.activeIDs[display]==group.scopeSpaceID
            let current=scope?.assignedIDs(pid:pid,display:display)
            let allowed:Bool
            if let current {allowed=current.contains(id) || group.windows.contains{w in w.id==id && w.minimized && scope?.permitsParked(w,display:display)==true}}
            else {allowed=group.scopeSpaceID==nil && (SpatialDockWindowIndex.currentWindows(regularPIDs:[pid]) ?? []).contains{w in w.id==id && SpatialDockPolicy.owner(of:w.bounds,displays:displays,previous:display)==display}}
            DispatchQueue.main.async {complete(matchesSpace && allowed)}
        }
    }

    private func endWindowDrag(id: UUID, at screenPoint: CGPoint, cancelled: Bool) {
        guard let preview = dropPreview else { return }
        let targetCocoaRect = preview.update(at: screenPoint)
        preview.dismiss()
        dropPreview = nil

        if cancelled {
            if let panel {
                FinderMotion.fadeWindow(panel, to: 1.0, duration: 0.12, timing: FinderMotion.Timing.easeOut)
            }
            return
        }

        guard !choosing else { return }; choosing = true
        rowTracking = false; cancelLeave()
        panel?.orderOut(nil); panel?.clearRows(); panel = nil; anchor = nil; targetPID = nil; currentAppIcon = nil
        let selectionToken = token
        if let nativeID=localRows[id] {
            performLocalRow(nativeID,selectionToken:selectionToken,moveTo:targetCocoaRect.origin);return
        }
        let primaryTop = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.maxY
            ?? NSScreen.screens.first?.frame.maxY ?? 900
        // Convert Cocoa bottom-left target rect to AX top-left origin.
        let axOrigin = CGPoint(x: targetCocoaRect.minX, y: primaryTop - targetCocoaRect.maxY)
        probe.move(id, toAXOrigin: axOrigin) { [weak self] success in
            guard let self, self.token == selectionToken else { return }
            self.choosing = false; self.suppressUntilMotion = NSEvent.mouseLocation; self.dismiss()
            if !success, self.enabled, !self.paused { NSSound.beep() }
        }
    }

    private func choose(_ id: UUID) {
        guard !choosing else { return }; choosing = true
        rowTracking = false; cancelLeave()
        // Hide immediately without clearing the probe's current exact handle until the action completes.
        panel?.orderOut(nil); panel?.clearRows(); panel = nil; anchor = nil; targetPID = nil; currentAppIcon = nil
        let selectionToken = token
        if let nativeID=localRows[id] {
            performLocalRow(nativeID,selectionToken:selectionToken);return
        }
        probe.choose(id) { [weak self] success in
            guard let self, self.token == selectionToken else { return }
            self.choosing = false; self.suppressUntilMotion = NSEvent.mouseLocation; self.dismiss()
            if !success, self.enabled, !self.paused { NSSound.beep() }
        }
    }
    private func dismiss() {
        spatial = nil; spatialFallback = false; localRows.removeAll()
        cancelDwell(); cancelLeave(); rowTracking = false
        dropPreview?.dismiss(); dropPreview = nil; currentAppIcon = nil
        panel?.orderOut(nil); panel?.clearRows(); panel = nil; anchor = nil; targetPID = nil
        invalidateProbe(); choosing = false
    }
    #if DEBUG
    /// Isolated real preview, no AX lookup or workspace notification posted.
    func renderCancellationFixture(anchor: CGRect, screen: NSScreen, count: Int) -> NSPanel? {
        precondition(!installEventMonitors)
        dismiss()
        let rows = (0..<count).map {
            DockHoverRow(id: UUID(), title: "Fixture window \($0)", minimized: $0 % 2 == 1,
                         size: CGSize(width: 300, height: 200))
        }
        let result = DockHoverResult(app: .init(processIdentifier: getpid(), bundleIdentifier: nil,
            bundleURL: nil, localizedName: "Fixture App", isHidden: false), anchor: anchor, rows: rows, hasMore: false)
        let native = DockHoverPanel()
        native.ignoresMouseEvents = true
        guard native.render(result, anchor: anchor, screen: screen) else { return nil }
        panel = native
        targetPID = getpid()
        return native
    }
    var cancellationFixtureToken: UInt64 { token }
    var cancellationFixtureHasTarget: Bool { panel != nil || targetPID != nil || pending != nil }
    func cancelForSpaceChangeFixture() {
        precondition(!installEventMonitors)
        workspaceChanged(Notification(name: NSWorkspace.activeSpaceDidChangeNotification))
    }
    #endif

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
