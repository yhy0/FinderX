import AppKit
import ApplicationServices
import CoreGraphics
import QuartzCore

// MARK: - Concentric Geometry

enum DockHoverGeometry {
    static let panel = LiquidGlassTokens.ContainerGeometry(
        outerRadius: LiquidGlassTokens.Radius.popover,
        inset: LiquidGlassTokens.Spacing.control
    )
    static let previewWell = panel.nested(inset: LiquidGlassTokens.Spacing.tight)

    static var panelRadius: CGFloat { panel.outerRadius }        // 20
    static var panelInset: CGFloat { panel.inset }               // 8
    static var cardRadius: CGFloat { panel.innerRadius }         // 12
    static var wellInset: CGFloat { previewWell.inset }          // 4
    static var wellRadius: CGFloat { previewWell.innerRadius }   // 8
}

// MARK: - Geometry and presentation policy (synthetic-testable)

struct DockHoverLayout {
    static let dwellSeconds: TimeInterval = 0.16
    static let leaveGrace: TimeInterval = 0.16
    static func shouldRetryPartial(rows: Int, partial: Bool, retried: Bool) -> Bool {
        partial && rows < 2 && !retried
    }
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
        let chromeHeight = DockHoverGeometry.panelInset * 2 + 17 // 8 top + 17 caption + 8 bottom = 33
        guard maxHeight.isFinite, maxHeight >= chromeHeight + 31, rowCount > 0 else { return nil }
        let visibleRows = min(rowCount, maxRows, Int(min(CGFloat(maxRows), floor((maxHeight - chromeHeight) / 31))))
        let more = hasMore || visibleRows < rowCount
        var count = visibleRows
        // Reserve the overflow indicator when possible; never squeeze or clip a
        // clickable row merely because the display's usable height is smaller.
        if more, count > 1, chromeHeight + CGFloat(count * 31 + 19) > maxHeight { count -= 1 }
        let footer = more && chromeHeight + CGFloat(count * 31 + 19) <= maxHeight
        return (count, footer, chromeHeight + CGFloat(count * 31 + (footer ? 19 : 0)))
    }

    struct CardMetrics {
        static let headerChromeHeight: CGFloat = DockHoverGeometry.panelInset * 2 + 17 + 5 // 38

        let columns: Int
        let cardWidth: CGFloat
        let cardHeight: CGFloat
        let documentHeight: CGFloat
        let viewportHeight: CGFloat
        let width: CGFloat
        var height: CGFloat { viewportHeight + Self.headerChromeHeight }
        var needsScroll: Bool { documentHeight > viewportHeight + 0.5 }
    }

    static func cardMetrics(rowCount: Int, available: CGSize, preferredCardWidth: CGFloat = 144,
                            showsProfiles: Bool = false, preview: Bool = false) -> CardMetrics? {
        let gap = LiquidGlassTokens.Spacing.control
        let inset: CGFloat = DockHoverGeometry.panelInset * 2, minimumWidth: CGFloat = 128
        // Preview cards add a 16:10 thumbnail well above the title line.
        let titleBand: CGFloat = showsProfiles ? 68 : 54
        let previewWidth: CGFloat = preview ? 168 : 0
        let height: CGFloat = preview ? (previewWidth * 10 / 16).rounded() + 30 : titleBand
        let header: CGFloat = CardMetrics.headerChromeHeight
        guard rowCount > 0, available.width.isFinite, available.height.isFinite,
              preferredCardWidth.isFinite, available.width >= minimumWidth + inset,
              available.height >= height + header else { return nil }
        // One window is still a real selectable window, not a background
        // app. Give it a modestly wider single card for useful title text.
        let preferred = preview ? max(previewWidth, rowCount == 1 ? min(218, preferredCardWidth) : 0) :
            rowCount == 1 ? min(218, max(160, preferredCardWidth)) :
            min(164, max(minimumWidth, preferredCardWidth))
        // Four windows form a balanced 2×2 grid, five or more at most
        // three across. Narrow displays naturally reduce the column count.
        let preferredColumns = rowCount == 4 ? 2 : min(rowCount, 3)
        let columns = min(preferredColumns, max(1, Int((available.width - inset + gap) / (minimumWidth + gap))))
        let cardWidth = min(preferred, floor((available.width - inset - CGFloat(columns - 1) * gap) / CGFloat(columns)))
        guard cardWidth >= minimumWidth else { return nil }
        let rows = (rowCount + columns - 1) / columns
        let documentHeight = CGFloat(rows) * height + CGFloat(rows - 1) * gap
        // Never hide an entry behind a More button. The mouse wheel reaches
        // every card; the height is naturally bounded by the usable display.
        let viewport = min(documentHeight, 2 * height + gap, available.height - header)
        return CardMetrics(columns: columns, cardWidth: cardWidth, cardHeight: height,
                           documentHeight: documentHeight, viewportHeight: viewport,
                           width: CGFloat(columns) * cardWidth + CGFloat(columns - 1) * gap + inset)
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
    var focused = false
    var canDrag = true
    var profileName: String? = nil
    /// CGWindowID used only for an already-permitted thumbnail capture.
    var windowID: CGWindowID? = nil
}
private struct DockHoverResult: Sendable {
    let app: DockRunningAppSnapshot
    let anchor: CGRect
    let rows: [DockHoverRow]
    let hasMore: Bool
    var localAllowedIDs: Set<CGWindowID>? = nil
    var allAppWindows = false
}

/// Independent AX probe. No screenshot requests, no screen-recording APIs, no
/// title logging, and no persistent cache. Exact AX window handles exist only
/// while a single hover list is live. A row click is an explicit user action.
private final class DockHoverWindowProbe: @unchecked Sendable {
    private let redactTitles: Bool
    init(redactTitles: Bool = false) { self.redactTitles = redactTitles }
    private let queue = DispatchQueue(label: "com.local.FinderX.dockHover.ax", qos: .userInitiated)
    private let inspector = DockAXInspector()
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var profileMemory = SpatialDockChromeProfileMemory()
    private var windows: [UUID: AXUIElement] = [:] // confined to queue
    private var nativeMenuRows: [UUID: SpatialDockWindowChoice] = [:]
    private var draggable = Set<UUID>()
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

    func clearProfileMemory() {
        queue.async { [self] in profileMemory.clear() }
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
            let visible = target.bundleIdentifier == SpatialDockChromeProfile.bundleID ? SpatialDockChromeProfile.privacyTitle(title) : title
            rows.append(DockHoverRow(id: id, title: visible, minimized: state == .minimized, size: winSize,
                                     windowID: SpatialDockAXWindowID.read(handle)))
            handlesByID[id] = handle
        }
        guard current(token), !rows.isEmpty else { return nil }
        guard let identity = SpatialDockProcessIdentity.read(appElement) else { return nil }
        windows = handlesByID; draggable = Set(handlesByID.keys); app = target; snapshotGeneration = token; spatialIdentity = identity
        return DockHoverResult(app: target, anchor: frame, rows: rows, hasMore: hasMore)
    }

    /// Read all app windows only after the deliberate hover dwell; scope
    /// evidence is still required for a drag, not for an explicit row switch.
    func inspectSpatial(group: SpatialDockAppGroup, display: SpatialDockDisplay,
                        displays: [SpatialDockDisplay], expected: SpatialDockProcessIdentity,
                        allowsScopedDrag: Bool, showChromeProfiles: Bool,
                        completion: @escaping @MainActor @Sendable (DockHoverResult?) -> Void) {
        let token = nextGeneration()
        queue.async { [self] in
            clearSnapshot()
            let deadline = ProcessInfo.processInfo.systemUptime + 0.7
            guard current(token), let running = NSRunningApplication(processIdentifier: group.pid),
                  SpatialDockProcessIdentity.read(running) == expected else {
                DispatchQueue.main.async { completion(nil) }; return
            }
            var allowed = Set<CGWindowID>(), parked = Set<CGWindowID>()
            var desktopID: UInt64?
            if allowsScopedDrag {
                // The rail already owns a verified scoped snapshot. Read only
                // the current topology identity here instead of enumerating
                // every Space and all Quartz metadata a second time. Actual
                // drag/move still revalidates live membership before mutation.
                let desktop = SpatialDockSpaceScope.topology(displays: displays)?.first(where: { $0.display == display.id })
                if let desktop, !desktop.isOrdinary { DispatchQueue.main.async { completion(nil) }; return }
                if (group.scopeSpaceID != nil && group.scopeSpaceID != desktop?.currentID) ||
                    group.windows.contains(where: { w in w.scopeSpaceID != nil && w.scopeSpaceID != desktop?.currentID }) {
                    DispatchQueue.main.async { completion(nil) }; return
                }
                desktopID = desktop?.currentID
                allowed = Set(group.windows.filter { w in
                    if let owner = w.scopeDisplay { return owner == display.id }
                    return SpatialDockPolicy.owner(of: w.bounds, displays: displays, previous: display.id) == display.id
                }.map(\.id))
                parked = Set(group.windows.filter { $0.minimized && allowed.contains($0.id) }.map(\.id))
            }
            guard current(token) else { DispatchQueue.main.async { completion(nil) }; return }
            let target = Self.snapshot(running)
            if group.pid == getpid() {
                let result = DockHoverResult(app: target, anchor: .zero, rows: [], hasMore: false,
                                             localAllowedIDs: allowed, allAppWindows: true)
                DispatchQueue.main.async { completion(result) }; return
            }
            let listStarted = ProcessInfo.processInfo.systemUptime
            let list = SpatialDockWindowIndex.readMenuWindowCandidates(pid: group.pid, deadline: deadline,
                                                                       shouldProceed: { self.current(token) }, redactTitles: redactTitles,
                                                                       chromeProfilesEnabled: showChromeProfiles)
            guard current(token) else { DispatchQueue.main.async { completion(nil) }; return }
            let profiles = target.bundleIdentifier == SpatialDockChromeProfile.bundleID
                ? profileMemory.labels(for: list.rows, identity: expected, now: ProcessInfo.processInfo.systemUptime, enabled: showChromeProfiles)
                : Array<String?>(repeating: nil, count: list.rows.count)
            var rows: [DockHoverRow] = [], byID: [UUID: AXUIElement] = [:]
            var nativeRows: [UUID: SpatialDockWindowChoice] = [:]
            for (index, pair) in zip(list.rows, list.handles).enumerated() {
                let (choice, handle) = pair
                let size = choice.window.bounds.size
                let row = DockHoverRow(id: UUID(), title: String(choice.displayTitle.prefix(240)), minimized: choice.window.minimized,
                    size: size.width >= 120 && size.height >= 80 ? size : CGSize(width: 900, height: 620),
                    focused: choice.isFocused, canDrag: handle != nil && allowed.contains(choice.window.id),
                    profileName: profiles[index],
                    windowID: choice.window.id)
                rows.append(row)
                if let handle { byID[row.id] = handle }
                else if choice.nativeMenuOnly { nativeRows[row.id] = choice }
            }
            guard current(token), !running.isTerminated,
                  SpatialDockProcessIdentity.read(running) == expected,
                  desktopID == nil || SpatialDockSpaceScope.topology(displays: displays)?.first(where: { $0.display == display.id })?.currentID == desktopID else {
                DispatchQueue.main.async { completion(nil) }; return
            }
            // Report a partial empty query to the caller, so one transient
            // AX timeout does not permanently pin the app-name fallback.
            windows = byID; nativeMenuRows = nativeRows; draggable = Set(rows.filter(\.canDrag).map(\.id))
            DebugLog.info("SpatialDock", "hoverWindowChoices pid=\(group.pid) workMs=\(Int((ProcessInfo.processInfo.systemUptime-listStarted)*1000)) rows=\(rows.count) nativeMenu=\(nativeRows.count) unmappedMenu=\(nativeRows.values.filter { $0.nativeMenuReference != nil }.count) partial=\(list.partial)")
            app = target; snapshotGeneration = token; spatialIdentity = expected
            spatialDisplay = allowsScopedDrag ? display : nil
            spatialDesktopID = desktopID; spatialDisplays = displays; spatialParkedIDs = parked
            let result = DockHoverResult(app: target, anchor: .zero, rows: rows, hasMore: list.partial,
                                         allAppWindows: true)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func clearSnapshot() {
        windows.removeAll(); nativeMenuRows.removeAll(); draggable.removeAll(); app = nil; snapshotGeneration = nil
        spatialIdentity = nil; spatialDisplay = nil; spatialDesktopID = nil; spatialDisplays = []; spatialParkedIDs.removeAll()
    }

    private func validatesSpatialProcessAndDesktop(_ running: NSRunningApplication, window: AXUIElement) -> Bool {
        guard let spatialIdentity else { return true }
        guard SpatialDockProcessIdentity.read(running) == spatialIdentity else { return false }
        guard let display = spatialDisplay else { return true }
        guard let id=SpatialDockAXWindowID.read(window) else{return false}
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

    /// Spring-load during a file drag: unminimize/raise the exact window but keep
    /// the snapshot so a later drop on the same card can still resolve it.
    func raise(_ id: UUID, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        lock.lock(); let token = generation; lock.unlock()
        queue.async { [self] in
            let success = activateRow(id, token: token)
            DispatchQueue.main.async { completion(success) }
        }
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
    func closeWindow(_ id: UUID, windowID: CGWindowID?, target: DockRunningAppSnapshot,
                     completion: @escaping @MainActor @Sendable (DockHoverCloseOutcome) -> Void) {
        if target.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            DockHoverWindowCloser.route(pid: target.processIdentifier, windowID: windowID,
                                        queue: queue, external: { .failed }, completion: completion)
            return
        }
        lock.lock(); let token = generation; lock.unlock()
        queue.async { [self] in
            guard target.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            var stored: AXUIElement?
            if current(token), snapshotGeneration == token, let app,
               app.isSameProcess(as: target) {
                stored = windows[id]
            }
            let outcome: DockHoverCloseOutcome
            if stored == nil && (windowID == nil || windowID == 0) {
                outcome = .failed
            } else {
                outcome = DockHoverWindowCloser.closeExternal(target: target, windowID: windowID, stored: stored)
            }
            if outcome == .closed, current(token) {
                windows.removeValue(forKey: id)
                nativeMenuRows.removeValue(forKey: id)
                draggable.remove(id)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(outcome) }
            }
        }
    }

    func move(_ id: UUID, toAXOrigin axOrigin: CGPoint, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        lock.lock(); let token = generation; lock.unlock()
        queue.async { [self] in
            let success = moveRow(id, toAXOrigin: axOrigin, token: token)
            clearSnapshot()
            DispatchQueue.main.async { completion(success) }
        }
    }

    private func moveRow(_ id: UUID, toAXOrigin axOrigin: CGPoint, token: UInt64) -> Bool {
        guard current(token), snapshotGeneration == token, draggable.contains(id), let window = windows[id], let target = app,
              let running = NSRunningApplication(processIdentifier: target.processIdentifier), !running.isTerminated,
              target.isSameProcess(as: Self.snapshot(running)), validatesSpatialProcessAndDesktop(running, window: window) else { return false }
        // Own windows are moved on the main thread by `performLocalRow`; never AX-write Finder X off main.
        guard target.processIdentifier != getpid() else { return false }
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
        guard current(token), snapshotGeneration == token, let target = app,
              let running = NSRunningApplication(processIdentifier: target.processIdentifier), !running.isTerminated,
              target.isSameProcess(as: Self.snapshot(running)),
              spatialIdentity == nil || SpatialDockProcessIdentity.read(running) == spatialIdentity else { return false }
        if let choice = nativeMenuRows[id], let identity = spatialIdentity {
            return SpatialDockNativeWindowMenu.activate(window: choice.window, title: choice.title, expected: identity,
                                                         reference: choice.nativeMenuReference, shouldProceed: { self.current(token) })
        }
        guard let window = windows[id] else { return false }
        // Own windows are activated on the main thread by `performLocalRow`; never AX-write Finder X off main.
        guard target.processIdentifier != getpid() else { return false }
        var pid: pid_t = 0
        AXUIElementSetMessagingTimeout(window, 0.15)
        guard AXUIElementGetPid(window, &pid) == .success, pid == target.processIdentifier,
              DockWindowActionExecutor.isStandard(window) else { return false }
        let state = DockWindowActionExecutor.minimizedState(window)
        guard state != .gone else { return false }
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


enum DockHoverCloseOutcome: Sendable, Equatable {
    case closed
    case stillOpen
    case failed
}

/// Routes an explicit close request. Finder X's own windows are always closed
/// natively on the main actor and never send Accessibility messages off main.
enum DockHoverWindowCloser {
    static let queue = DispatchQueue(label: "com.local.FinderX.dockHover.close", qos: .userInitiated)

    static func route(pid: pid_t, windowID: CGWindowID?, queue: DispatchQueue = DockHoverWindowCloser.queue,
                      external: @escaping @Sendable () -> DockHoverCloseOutcome,
                      completion: @escaping @MainActor @Sendable (DockHoverCloseOutcome) -> Void) {
        if pid == ProcessInfo.processInfo.processIdentifier {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    completion(closeOwnWindow(windowID))
                }
            }
            return
        }
        queue.async {
            let outcome = external()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(outcome) }
            }
        }
    }

    @MainActor
    static func closeOwnWindow(_ windowID: CGWindowID?) -> DockHoverCloseOutcome {
        guard let windowID, windowID != 0,
              let nsWindow = NSApplication.shared.windows.first(where: { $0.windowNumber == Int(windowID) }) else {
            return .failed
        }
        guard nsWindow.styleMask.contains(.closable) else { return .failed }
        var didClose = false
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                              object: nsWindow, queue: nil) { _ in
            didClose = true
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        nsWindow.performClose(nil)
        if didClose { return .closed }
        if !nsWindow.isVisible && !nsWindow.isMiniaturized && nsWindow.attachedSheet == nil { return .closed }
        return .stillOpen
    }

    static func closeExternal(target: DockRunningAppSnapshot, windowID: CGWindowID?,
                              stored: AXUIElement?) -> DockHoverCloseOutcome {
        let pid = target.processIdentifier
        guard pid != ProcessInfo.processInfo.processIdentifier else { return .failed }
        guard let running = NSRunningApplication(processIdentifier: pid), !running.isTerminated,
              target.isSameProcess(as: DockRunningAppSnapshot(processIdentifier: running.processIdentifier,
                  bundleIdentifier: running.bundleIdentifier, bundleURL: running.bundleURL,
                  localizedName: running.localizedName, isHidden: running.isHidden,
                  launchDate: running.launchDate)) else { return .failed }

        let exactID = windowID.flatMap { $0 == 0 ? nil : $0 }
        func owned(_ element: AXUIElement) -> Bool {
            var owner: pid_t = 0
            return AXUIElementGetPid(element, &owner) == .success && owner == pid && owner != getpid()
        }

        var resolved: AXUIElement?
        if let stored, owned(stored) {
            AXUIElementSetMessagingTimeout(stored, 0.2)
            if let exactID {
                let actual = SpatialDockAXWindowID.read(stored)
                if actual == exactID || actual == nil { resolved = stored }
            } else {
                resolved = stored
            }
            if let candidate = resolved {
                var role: CFTypeRef?
                if AXUIElementCopyAttributeValue(candidate, kAXRoleAttribute as CFString, &role) == .invalidUIElement {
                    resolved = nil
                }
            }
        }
        if resolved == nil, let exactID {
            let axApp = DockWindowActionExecutor.makeAXApp(pid)
            let deadline = ProcessInfo.processInfo.systemUptime + 0.6
            for candidate in DockWindowActionExecutor.windows(of: axApp) ?? [] {
                guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                guard owned(candidate) else { continue }
                if SpatialDockAXWindowID.read(candidate) == exactID {
                    resolved = candidate
                    break
                }
            }
        }
        guard let window = resolved, owned(window) else {
            if let exactID, stored != nil, !windowServerContains(exactID, pid: pid) { return .closed }
            return .failed
        }

        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXCloseButtonAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return .failed }
        let closeButton = value as! AXUIElement
        guard owned(closeButton) else { return .failed }
        AXUIElementSetMessagingTimeout(closeButton, 0.3)

        var enabledValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(closeButton, kAXEnabledAttribute as CFString, &enabledValue) == .success,
           let enabled = enabledValue as? NSNumber, !enabled.boolValue { return .failed }

        guard !running.isTerminated,
              target.launchDate == running.launchDate else { return .failed }
        let initiallyInWindowServer = exactID.map { windowServerContains($0, pid: pid) } ?? false
        let pressed = AXUIElementPerformAction(closeButton, kAXPressAction as CFString)
        guard pressed == .success || pressed == .cannotComplete else { return .failed }

        // Preserve the card when an app keeps the window open, for example to
        // ask whether unsaved changes should be saved.
        let deadline = ProcessInfo.processInfo.systemUptime + 0.25
        while true {
            if running.isTerminated { return .closed }
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &role) == .invalidUIElement {
                return .closed
            }
            if let exactID, initiallyInWindowServer, !windowServerContains(exactID, pid: pid) {
                return .closed
            }
            if hasSheet(window) { return .stillOpen }
            if ProcessInfo.processInfo.systemUptime >= deadline { break }
            usleep(30_000)
        }
        // Some applications retain or hide a closed window, or close it after
        // an animation. An accepted close action is sufficient in that case.
        return pressed == .success ? .closed : .failed
    }

    private static func hasSheet(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return false }
        for child in children.prefix(32) {
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &role) == .success,
               let role = role as? String, role == (kAXSheetRole as String) { return true }
        }
        return false
    }

    private static func windowServerContains(_ id: CGWindowID, pid: pid_t) -> Bool {
        guard let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]] else { return false }
        return info.contains {
            ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == id &&
            ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
        }
    }
}

@MainActor
private final class DockHoverCloseButton: NSButton {
    var onClose: (() -> Void)?
    var onPointerEntered: (() -> Void)?
    var onTrackingChange: ((Bool) -> Void)?
    private(set) var revealed = false
    private var hovering = false
    private var pressed = false
    private var tracking: NSTrackingArea?
    private let glyph = NSImageView()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        identifier = .init("dockHover.closeWindow")
        title = ""
        isBordered = false
        imagePosition = .imageOnly
        wantsLayer = true
        alphaValue = 0
        focusRingType = .none
        let label = L("关闭窗口", "Close Window")
        toolTip = label
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        setAccessibilityIdentifier("dockHover.closeWindow")
        cell?.setAccessibilityLabel(label)

        glyph.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold))
        glyph.imageScaling = .scaleNone
        glyph.setAccessibilityElement(false)
        glyph.frame = bounds
        glyph.autoresizingMask = [.width, .height]
        addSubview(glyph)
        target = self
        action = #selector(activateClose(_:))
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { refreshAppearance() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard revealed, !isHidden, bounds.contains(convert(point, from: superview)) else { return nil }
        return self
    }

    func setRevealed(_ visible: Bool, animated: Bool = true) {
        guard revealed != visible else { return }
        revealed = visible
        if !visible { hovering = false; pressed = false }
        refreshAppearance()
        let alpha: CGFloat = visible ? 1 : 0
        let from = layer?.presentation()?.opacity ?? layer?.opacity ?? Float(alphaValue)
        layer?.removeAnimation(forKey: "dockHover.closeFade")
        alphaValue = alpha
        if animated, window != nil, !FinderMotion.shouldReduceMotion, let layer {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = Float(alpha)
            fade.duration = visible ? 0.14 : 0.10
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "dockHover.closeFade")
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshAppearance()
    }

    override func layout() {
        super.layout()
        refreshAppearance()
    }

    private func refreshAppearance() {
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let appearance = effectiveAppearance.bestMatch(from: [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua])
            let dark = appearance == .darkAqua || appearance == .accessibilityHighContrastDarkAqua
            let contrast = appearance == .accessibilityHighContrastAqua || appearance == .accessibilityHighContrastDarkAqua
            let active = hovering || pressed
            let fill: NSColor
            let border: NSColor
            if active {
                fill = pressed
                    ? NSColor(srgbRed: 0.82, green: 0.22, blue: 0.20, alpha: 1)
                    : NSColor(srgbRed: 0.91, green: 0.29, blue: 0.26, alpha: 1)
                border = NSColor.white.withAlphaComponent(dark ? 0.32 : 0.65)
                glyph.contentTintColor = .white
            } else {
                fill = dark ? NSColor(srgbRed: 0.17, green: 0.17, blue: 0.18, alpha: 0.88)
                            : NSColor(srgbRed: 0.99, green: 0.99, blue: 0.99, alpha: 0.92)
                border = contrast ? .labelColor
                    : (dark ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.12))
                glyph.contentTintColor = dark ? NSColor.white.withAlphaComponent(0.90) : NSColor.black.withAlphaComponent(0.72)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.cornerRadius = min(bounds.width, bounds.height) / 2
            layer.backgroundColor = fill.cgColor
            layer.borderColor = border.cgColor
            layer.borderWidth = contrast ? 1 : 0.5
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowOpacity = dark ? 0.30 : 0.16
            layer.shadowRadius = 2
            layer.shadowOffset = CGSize(width: 0, height: -0.5)
            layer.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
            CATransaction.commit()
        }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        onPointerEntered?()
        hovering = true
        refreshAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        refreshAppearance()
    }

    private func contains(_ event: NSEvent) -> Bool {
        bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        guard revealed, isEnabled, event.clickCount <= 1 else { pressed = false; return }
        pressed = true
        onTrackingChange?(true)
        refreshAppearance()
    }

    override func mouseDragged(with event: NSEvent) {
        // Consume the gesture so closing never starts moving or selecting a window.
    }

    override func mouseUp(with event: NSEvent) {
        let shouldClose = pressed && revealed && isEnabled && contains(event)
        let wasPressed = pressed
        pressed = false
        refreshAppearance()
        if shouldClose { closeOnce() }
        if wasPressed { onTrackingChange?(false) }
    }

    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}

    override func performClick(_ sender: Any?) { closeOnce() }

    override func accessibilityPerformPress() -> Bool {
        closeOnce()
    }

    @objc private func activateClose(_ sender: Any?) { _ = closeOnce() }

    private var submitted = false

    @discardableResult
    private func closeOnce() -> Bool {
        guard !submitted, isEnabled, let onClose else { return false }
        submitted = true
        onClose()
        return true
    }

    func resetSubmission() {
        submitted = false
        pressed = false
        refreshAppearance()
    }
}

@MainActor
private final class DockHoverRowButton: NSButton {
    var rowID = UUID()
    var rowTitle = ""
    var windowSize = CGSize(width: 900, height: 620)
    var canDragWindow = true
    var onTrackingChange: ((Bool) -> Void)?
    var onDragBegan: ((UUID, String, CGSize, CGPoint) -> Void)?
    var onDragMoved: ((CGPoint) -> Void)?
    var onDragEnded: ((UUID, CGPoint, Bool) -> Void)?
    private var hoverArea: NSTrackingArea?
    private var cardStyle = false
    private var cardSelected = false
    private var cardHovered = false
    private(set) var previewStyle = false
    private(set) var previewThumbnail: NSImage?
    private var previewMinimized = false
    private(set) var dropTargeted = false
    private weak var thumbnailView: NSImageView?
    private var closeButton: DockHoverCloseButton?
    private weak var compactStatusMark: NSView?
    private var closeSuppressed = false
    var onCloseRequest: ((UUID) -> Void)? {
        didSet { closeButton?.onClose = closeHandler() }
    }

    private func closeHandler() -> () -> Void {
        { [weak self] in
            guard let self else { return }
            self.onCloseRequest?(self.rowID)
        }
    }

    private func installCloseButton() {
        closeButton?.removeFromSuperview()
        let button = DockHoverCloseButton()
        let side: CGFloat = 20
        if previewStyle, let well = subviews.first(where: { $0.identifier?.rawValue == "dockHover.previewWell" }) {
            let inset: CGFloat = 6
            let y = isFlipped ? well.frame.minY + inset : well.frame.maxY - inset - side
            button.frame = CGRect(x: well.frame.maxX - inset - side, y: y, width: side, height: side)
            button.autoresizingMask = isFlipped ? [.minXMargin, .maxYMargin] : [.minXMargin, .minYMargin]
        } else {
            button.frame = CGRect(x: bounds.width - 10 - side, y: (bounds.height - side) / 2, width: side, height: side)
            button.autoresizingMask = [.minXMargin]
        }
        button.onClose = closeHandler()
        button.onPointerEntered = { [weak self] in self?.setCardHovered(true) }
        button.onTrackingChange = { [weak self] active in self?.onTrackingChange?(active) }
        addSubview(button, positioned: .above, relativeTo: nil)
        closeButton = button
    }

    func setCardHovered(_ hovered: Bool, animated: Bool = true) {
        guard cardStyle else { return }
        cardHovered = hovered
        applyCardAppearance()
        let visible = hovered && !closeSuppressed && onCloseRequest != nil
        closeButton?.setRevealed(visible, animated: animated)
        compactStatusMark?.alphaValue = visible ? 0 : 1
    }

    func setCloseSuppressed(_ suppressed: Bool) {
        closeSuppressed = suppressed
        let visible = cardHovered && !suppressed && onCloseRequest != nil
        closeButton?.setRevealed(visible, animated: false)
        compactStatusMark?.alphaValue = visible ? 0 : 1
    }

    func setClosePending(_ pending: Bool) {
        closeButton?.resetSubmission()
        if pending { closeButton?.isEnabled = false }
        else { closeButton?.isEnabled = true }
    }

    override func accessibilityChildren() -> [Any]? {
        if let closeButton, onCloseRequest != nil, !closeSuppressed { return [closeButton] }
        return super.accessibilityChildren()
    }

    /// MorphGlass-style preview card: a thumbnail well (or the app icon when no
    /// live bitmap is available) above a single title line and status badge.
    func configurePreviewCard(rowTitle: String, focused: Bool, minimized: Bool, thumbnail: NSImage?,
                              appIcon: NSImage?, profileName: String? = nil) {
        cardStyle = true; previewStyle = true; cardSelected = focused
        previewThumbnail = thumbnail; previewMinimized = minimized
        wantsLayer = true
        layer?.cornerRadius = DockHoverGeometry.cardRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        let accessibleTitle = profileName.map { rowTitle + ", " + L("个人资料", "Profile") + ": " + $0 } ?? rowTitle
        setAccessibilityLabel(accessibleTitle)
        let status = minimized ? L("已最小化", "Minimized") : focused ? L("当前窗口", "Current window") : L("打开的窗口", "Open window")
        setAccessibilityHelp(status)
        cell?.setAccessibilityLabel(accessibleTitle)
        cell?.setAccessibilityHelp(status)
        let inset: CGFloat = DockHoverGeometry.wellInset
        let footer: CGFloat = profileName == nil ? 26 : 38
        let well = NSView(frame: CGRect(x: inset, y: isFlipped ? inset : footer,
                                       width: bounds.width - inset * 2, height: bounds.height - footer - inset))
        well.identifier = .init("dockHover.previewWell")
        well.wantsLayer = true
        well.layer?.cornerRadius = DockHoverGeometry.wellRadius
        well.layer?.cornerCurve = .continuous
        well.layer?.masksToBounds = true
        well.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        addSubview(well)
        if let thumbnail, !minimized {
            let image = NSImageView(frame: well.bounds)
            image.identifier = .init("dockHover.thumbnail")
            image.image = thumbnail
            image.imageScaling = .scaleProportionallyUpOrDown
            image.autoresizingMask = [.width, .height]
            image.setAccessibilityElement(false)
            well.addSubview(image)
            thumbnailView = image
        } else {
            let side: CGFloat = min(44, max(24, well.bounds.height - 16))
            let icon = NSImageView(frame: CGRect(x: (well.bounds.width - side) / 2, y: (well.bounds.height - side) / 2 + (minimized ? 6 : 0),
                                                 width: side, height: side))
            icon.identifier = .init("dockHover.fallbackIcon")
            icon.image = appIcon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.alphaValue = minimized ? 0.7 : 1
            icon.setAccessibilityElement(false)
            well.addSubview(icon)
            if minimized {
                let badge = NSTextField(labelWithString: L("已最小化", "Minimized"))
                badge.identifier = .init("dockHover.minimizedBadge")
                badge.font = .systemFont(ofSize: 10, weight: .semibold)
                badge.textColor = .labelColor
                badge.alignment = .center
                badge.wantsLayer = true
                badge.layer?.cornerRadius = 7
                badge.layer?.cornerCurve = .continuous
                badge.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.72).cgColor
                badge.sizeToFit()
                let width = min(well.bounds.width - 8, badge.frame.width + 12)
                badge.frame = CGRect(x: (well.bounds.width - width) / 2, y: 5, width: width, height: 15)
                well.addSubview(badge)
            }
        }
        let statusWidth: CGFloat = (focused || minimized) ? 16 : 0
        let titleY: CGFloat = isFlipped ? bounds.height - footer + 5 : (profileName == nil ? 6 : 18)
        let title = NSTextField(labelWithString: rowTitle)
        title.identifier = .init("dockHover.cardTitle")
        title.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.frame = CGRect(x: inset, y: titleY, width: bounds.width - inset * 2 - statusWidth, height: 15)
        title.toolTip = rowTitle
        title.setAccessibilityElement(false)
        addSubview(title)
        if let profileName {
            let profile = NSTextField(labelWithString: profileName)
            profile.identifier = .init("dockHover.profileName")
            profile.font = .systemFont(ofSize: 10, weight: .medium)
            profile.textColor = LiquidGlassTokens.readableSecondaryText
            profile.lineBreakMode = .byTruncatingTail
            profile.frame = CGRect(x: inset, y: isFlipped ? titleY - 14 : 4, width: bounds.width - inset * 2, height: 13)
            profile.setAccessibilityElement(false)
            addSubview(profile)
        }
        if focused || minimized {
            let mark = NSImageView(frame: CGRect(x: bounds.width - inset - 14, y: titleY + 1, width: 12, height: 12))
            mark.image = NSImage(systemSymbolName: minimized ? "minus.rectangle" : "checkmark.circle.fill", accessibilityDescription: nil)
            mark.contentTintColor = focused && !minimized ? .controlAccentColor : LiquidGlassTokens.readableSecondaryText
            mark.setAccessibilityElement(false)
            addSubview(mark)
        }
        installCloseButton()
        applyCardAppearance()
    }

    func setPreviewThumbnail(_ image: NSImage) {
        guard previewStyle, !previewMinimized else { return }
        previewThumbnail = image
        if let thumbnailView { thumbnailView.image = image; return }
        guard let well = subviews.first(where: { $0.identifier?.rawValue == "dockHover.previewWell" }) else { return }
        for sub in well.subviews { sub.removeFromSuperview() }
        let view = NSImageView(frame: well.bounds)
        view.identifier = .init("dockHover.thumbnail")
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        view.autoresizingMask = [.width, .height]
        view.setAccessibilityElement(false)
        well.addSubview(view)
        thumbnailView = view
    }

    func setDropTargeted(_ targeted: Bool) {
        guard dropTargeted != targeted else { return }
        dropTargeted = targeted
        applyCardAppearance()
    }

    func configureCard(rowTitle: String, focused: Bool, minimized: Bool, profileName: String? = nil) {
        cardStyle = true; cardSelected = focused
        wantsLayer = true
        layer?.cornerRadius = DockHoverGeometry.cardRadius
        layer?.cornerCurve = .continuous
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        let accessibleTitle = profileName.map { rowTitle + ", " + L("个人资料", "Profile") + ": " + $0 } ?? rowTitle
        setAccessibilityLabel(accessibleTitle)
        let status = minimized ? L("已最小化", "Minimized") : focused ? L("当前窗口", "Current window") : L("打开的窗口", "Open window")
        setAccessibilityHelp(status)
        cell?.setAccessibilityLabel(accessibleTitle)
        cell?.setAccessibilityHelp(status)
        // The app icon belongs in the panel header once; there is no window
        // screenshot here. Preserve a compact two-line window title and a
        // single clear status glyph rather than repeating the same app icon.
        let inset: CGFloat = 10
        let hasStatus = focused || minimized
        let statusWidth: CGFloat = hasStatus ? 20 : 0
        let textWidth = bounds.width - inset * 2 - statusWidth
        let font = NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
        let text = NSTextField(wrappingLabelWithString: rowTitle)
        text.font = font; text.textColor = .labelColor
        text.maximumNumberOfLines = 2; text.lineBreakMode = .byTruncatingTail
        text.cell?.wraps = true
        text.cell?.truncatesLastVisibleLine = true
        let measured = (rowTitle as NSString).boundingRect(with: CGSize(width: max(1, textWidth-4), height: 1000),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height
        let textHeight = min(34, max(17, ceil(measured)+2))
        let profileHeight: CGFloat = profileName == nil ? 0 : 14
        let profileGap: CGFloat = profileName == nil ? 0 : 3
        let groupStart = (bounds.height - textHeight - profileHeight - profileGap) / 2
        // NSButton's flipped coordinate system places lower visual content
        // at larger y. Keep title above secondary profile in either system.
        let titleY = isFlipped ? groupStart : groupStart + profileHeight + profileGap
        let profileY = isFlipped ? groupStart + textHeight + profileGap : groupStart
        text.frame = CGRect(x: inset, y: titleY, width: textWidth, height: textHeight)
        text.toolTip = rowTitle
        text.setAccessibilityElement(false)
        addSubview(text)
        if let profileName {
            let profile = NSTextField(labelWithString: profileName)
            profile.identifier = .init("dockHover.profileName")
            profile.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
            profile.textColor = LiquidGlassTokens.readableSecondaryText
            profile.lineBreakMode = .byTruncatingTail
            profile.frame = CGRect(x: inset, y: profileY, width: textWidth, height: profileHeight)
            profile.toolTip = profileName
            profile.setAccessibilityElement(false)
            addSubview(profile)
        }
        if hasStatus {
            let mark = NSImageView(frame: CGRect(x: bounds.width - inset - 13, y: (bounds.height-13)/2, width: 13, height: 13))
            mark.image = NSImage(systemSymbolName: focused ? "checkmark.circle.fill" : "minus.rectangle", accessibilityDescription: nil)
            mark.contentTintColor = focused ? .controlAccentColor : LiquidGlassTokens.readableSecondaryText
            mark.setAccessibilityElement(false)
            addSubview(mark)
            compactStatusMark = mark
        }
        installCloseButton()
        applyCardAppearance()
    }

    override func draw(_ dirtyRect: NSRect) {
        if !cardStyle { super.draw(dirtyRect) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard cardStyle else { return super.hitTest(point) }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if let closeButton, closeButton.revealed, !closeButton.isHidden, closeButton.frame.contains(local) {
            return closeButton
        }
        return self
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if cardStyle { applyCardAppearance() }
    }
    private func applyCardAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let highContrast = effectiveAppearance.bestMatch(from: [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua]).map {
                $0 == .accessibilityHighContrastAqua || $0 == .accessibilityHighContrastDarkAqua
            } ?? false
            // One real glass plane; cards only add restrained semantic ink.
            // No nested opaque white backgrounds or harsh blue outline.
            let fill = dropTargeted
                ? NSColor.controlAccentColor.withAlphaComponent(0.28)
                : cardSelected
                ? NSColor.controlAccentColor.withAlphaComponent(cardHovered ? 0.21 : 0.11)
                : NSColor.labelColor.withAlphaComponent(cardHovered ? 0.12 : 0.055)
            layer?.backgroundColor = fill.cgColor
            layer?.borderWidth = dropTargeted ? 1.5 : highContrast ? 0.75 : (cardSelected ? 0.5 : 0)
            layer?.borderColor = (cardSelected ? NSColor.controlAccentColor.withAlphaComponent(highContrast ? 0.85 : 0.28)
                                               : NSColor.separatorColor).cgColor
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let closeButton, closeButton.revealed,
           closeButton.frame.contains(convert(event.locationInWindow, from: nil)) {
            // Never treat a press on the close control as a window selection.
            return
        }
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
                    if canDragWindow {
                        dragging = true
                        onDragBegan?(rowID, rowTitle, windowSize, pt)
                    } else { cancelled = true }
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
        if cardStyle { setCardHovered(true) }
        else { layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.13).cgColor }
    }
    override func mouseExited(with event: NSEvent) {
        if cardStyle { setCardHovered(false) }
        else { layer?.backgroundColor = NSColor.clear.cgColor }
    }
}

@MainActor
private final class DockHoverCardGrid: NSView {
    override var isFlipped: Bool { true }
    weak var dropPanel: DockHoverPanel?

    private func fileURLs(_ sender: NSDraggingInfo) -> [URL] {
        guard dropPanel?.fileDropEnabled == true else { return [] }
        return DockHoverFileDropPolicy.fileURLs(on: sender.draggingPasteboard)
    }
    private func card(at sender: NSDraggingInfo) -> DockHoverRowButton? {
        let local = convert(sender.draggingLocation, from: nil)
        return subviews.compactMap { $0 as? DockHoverRowButton }.first { !$0.isHidden && $0.frame.contains(local) }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard DockHoverFileDropPolicy.accepts(fileURLs: fileURLs(sender)) else { dropPanel?.onFileDragTarget?(nil); return [] }
        let target = card(at: sender)
        dropPanel?.highlightDropTarget(target?.rowID)
        dropPanel?.onFileDragTarget?(target?.rowID)
        return target == nil ? [] : .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropPanel?.highlightDropTarget(nil)
        dropPanel?.onFileDragTarget?(nil)
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        DockHoverFileDropPolicy.accepts(fileURLs: fileURLs(sender)) && card(at: sender) != nil
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        defer { highlightClear() }
        guard DockHoverFileDropPolicy.accepts(fileURLs: urls), let target = card(at: sender) else { return false }
        return dropPanel?.onFileDrop?(target.rowID, urls) ?? false
    }
    private func highlightClear() { dropPanel?.highlightDropTarget(nil) }

    /// Test hook: card frames in grid coordinates, in row order.
    var cardFramesForTesting: [(UUID, CGRect)] {
        subviews.compactMap { view in (view as? DockHoverRowButton).map { ($0.rowID, $0.frame) } }
    }
}

@MainActor
private final class DockHoverPanel: NSPanel {
    private let glass = GlassSurfaceView(role: .popoverCard, cornerRadius: DockHoverGeometry.panelRadius, enablesRimGlint: true, allowsNonKeyGlint: true)
    private let stack = NSStackView()
    var onChoose: ((UUID) -> Void)?
    var onCloseWindow: ((UUID) -> Void)?

    private struct RenderContext {
        var result: DockHoverResult
        let anchor: CGRect
        let screen: NSScreen
        let spatial: Bool
        let fullscreenReveal: Bool
        let previewCardsRequested: Bool
    }
    private var renderContext: RenderContext?
    private var refreshingAfterClose = false
    private var lastCloseRemoval: TimeInterval = -.infinity
    private var swallowDoubleClickRelease = false
    private var pendingCloseIDs = Set<UUID>()

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { swallowDoubleClickRelease = false }
        if event.type == .leftMouseDown, event.clickCount > 1,
           ProcessInfo.processInfo.systemUptime - lastCloseRemoval < NSEvent.doubleClickInterval {
            swallowDoubleClickRelease = true
            return
        }
        if event.type == .leftMouseUp, swallowDoubleClickRelease {
            swallowDoubleClickRelease = false
            return
        }
        super.sendEvent(event)
    }

    func setClosePending(_ id: UUID, _ pending: Bool) {
        if pending { pendingCloseIDs.insert(id) } else { pendingCloseIDs.remove(id) }
        cardButtons.first { $0.rowID == id }?.setClosePending(pending)
    }

    @discardableResult
    func removeClosedWindow(_ id: UUID, pointer: CGPoint?) -> Bool {
        guard var context = renderContext else { return false }
        var thumbnails: [UUID: NSImage] = [:]
        for card in cardButtons {
            if let image = card.previewThumbnail { thumbnails[card.rowID] = image }
        }
        let oldOffset = dropGrid?.enclosingScrollView?.contentView.bounds.origin
        let result = context.result
        let remaining = result.rows.filter { $0.id != id }
        context.result = DockHoverResult(app: result.app, anchor: result.anchor, rows: remaining,
                                         hasMore: result.hasMore, localAllowedIDs: result.localAllowedIDs,
                                         allAppWindows: result.allAppWindows)
        let drop = fileDropEnabled
        pendingCloseIDs.remove(id)
        refreshingAfterClose = true
        defer { refreshingAfterClose = false }
        let ok = render(context.result, anchor: context.anchor, screen: context.screen, spatial: context.spatial,
                        fullscreenReveal: context.fullscreenReveal,
                        previewCardsRequested: context.previewCardsRequested, thumbnails: thumbnails)
        guard ok else { return false }
        setFileDropActive(drop)
        lastCloseRemoval = ProcessInfo.processInfo.systemUptime
        if let oldOffset, let grid = dropGrid, let scroll = grid.enclosingScrollView {
            let maxY = max(0, grid.bounds.height - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: min(max(0, oldOffset.y), maxY)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        for card in cardButtons {
            if pendingCloseIDs.contains(card.rowID) { card.setClosePending(true) }
            if let pointer, frame.contains(pointer) {
                let local = card.convert(convertPoint(fromScreen: pointer), from: nil)
                if card.visibleRect.contains(local) { card.setCardHovered(true, animated: false) }
            }
        }
        return true
    }

    func forgetRenderContext() {
        renderContext = nil
        pendingCloseIDs.removeAll()
    }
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
            stack.leadingAnchor.constraint(equalTo: glass.contentContainer.leadingAnchor, constant: DockHoverGeometry.panelInset),
            stack.trailingAnchor.constraint(equalTo: glass.contentContainer.trailingAnchor, constant: -DockHoverGeometry.panelInset),
            stack.topAnchor.constraint(equalTo: glass.contentContainer.topAnchor, constant: DockHoverGeometry.panelInset),
            stack.bottomAnchor.constraint(equalTo: glass.contentContainer.bottomAnchor, constant: -DockHoverGeometry.panelInset)
        ])
    }
    private(set) var previewCards = false
    private var spatialPlacement = true
    private(set) var renderedRows: [DockHoverRow] = []
    private var cardButtons: [DockHoverRowButton] = []
    private var renderedAppIcon: NSImage?
    var fileDropEnabled = false
    var onFileDragTarget: ((UUID?) -> Void)?
    var onFileDrop: ((UUID, [URL]) -> Bool)?
    private var dropGrid: DockHoverCardGrid?

    @discardableResult
    func render(_ result: DockHoverResult, anchor: CGRect, screen: NSScreen, spatial: Bool = false,
                fullscreenReveal: Bool = false, previewCardsRequested: Bool = false,
                thumbnails: [UUID: NSImage] = [:]) -> Bool {
        clearRows()
        if !refreshingAfterClose { pendingCloseIDs.removeAll() }
        renderContext = RenderContext(result: result, anchor: anchor, screen: screen, spatial: spatial,
                                      fullscreenReveal: fullscreenReveal,
                                      previewCardsRequested: previewCardsRequested)
        let targetLevel:NSWindow.Level=fullscreenReveal ? .init(rawValue:NSWindow.Level.statusBar.rawValue+1):.floating
        let targetBehavior:NSWindow.CollectionBehavior=fullscreenReveal
            ? [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
            : [.canJoinAllSpaces,.transient,.ignoresCycle]
        if level != targetLevel {level=targetLevel}
        if collectionBehavior != targetBehavior {collectionBehavior=targetBehavior}
        let gap: CGFloat = spatial ? 8 : 30
        let available = DockHoverLayout.availablePanelFrame(anchor: anchor, screenFrame: screen.frame, visible: screen.visibleFrame, forceBottom: spatial, gap: gap)
        previewCards = false; spatialPlacement = spatial
        if spatial || previewCardsRequested {
            let font = NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
            let preferred = result.rows.map { row in
                ceil((row.title as NSString).size(withAttributes: [.font: font]).width) + (row.focused || row.minimized ? 44 : 24)
            }.max() ?? 128
            let profiles = result.rows.contains { $0.profileName != nil }
            self.previewCards = false; renderedRows = result.rows; cardButtons = []; dropGrid = nil
            renderedAppIcon = NSRunningApplication(processIdentifier: result.app.processIdentifier)?.icon
            if previewCardsRequested,
               let metrics = DockHoverLayout.cardMetrics(rowCount: result.rows.count, available: available.size, preferredCardWidth: preferred,
                                                         showsProfiles: profiles, preview: true) {
                self.previewCards = true
                return renderCards(result, metrics: metrics, anchor: anchor, screen: screen, gap: gap, thumbnails: thumbnails)
            }
            if let metrics = DockHoverLayout.cardMetrics(rowCount: result.rows.count, available: available.size, preferredCardWidth: preferred,
                                                         showsProfiles: profiles) {
                return renderCards(result, metrics: metrics, anchor: anchor, screen: screen, gap: gap)
            }
        }
        guard available.width >= 160,
              let metrics = DockHoverLayout.listMetrics(rowCount: result.rows.count, hasMore: result.hasMore, maxHeight: available.height) else { return false }
        let appName = result.app.localizedName ?? L("窗口", "Windows")
        let incomplete = result.hasMore || metrics.count < result.rows.count
        let count = result.hasMore ? L(" · 已识别 \(result.rows.count) 个窗口", " · \(result.rows.count) known windows")
                                   : L(" · \(result.rows.count) 个窗口", " · \(result.rows.count) windows")
        let captionText = spatial ? appName + count : incomplete && !metrics.footer ? appName + L(" · 部分窗口", " · Partial list") : appName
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
            button.rowID = row.id; button.rowTitle = row.title; button.windowSize = row.size; button.canDragWindow = row.canDrag
            button.bezelStyle = .inline; button.isBordered = false; button.alignment = .left
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.lineBreakMode = .byTruncatingTail
            button.image = NSImage(systemSymbolName: row.minimized ? "minus.rectangle" : "macwindow", accessibilityDescription: row.minimized ? L("已最小化", "Minimized") : L("窗口", "Window"))
            button.imagePosition = .imageLeading
            button.wantsLayer = true
            button.layer?.cornerRadius = DockHoverGeometry.cardRadius
            button.layer?.cornerCurve = .continuous
            button.onTrackingChange = { [weak self] tracking in self?.onRowTracking?(tracking) }
            button.onDragBegan = { [weak self] id, title, size, pt in self?.onDragBegan?(id, title, size, pt) }
            button.onDragMoved = { [weak self] pt in self?.onDragMoved?(pt) }
            button.onDragEnded = { [weak self] id, pt, cancelled in self?.onDragEnded?(id, pt, cancelled) }
            button.contentTintColor = row.minimized ? .secondaryLabelColor : .labelColor
            button.toolTip = row.canDrag ? L("点击切到窗口 · 拖拽移至目标位置或屏幕", "Click to focus · Drag to move window to another position or display") : L("点击切到窗口", "Click to focus window")
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            stack.addArrangedSubview(button)
            NSLayoutConstraint.activate([button.widthAnchor.constraint(equalTo: stack.widthAnchor), button.heightAnchor.constraint(equalToConstant: 26)])
        }
        if metrics.footer {
            let footer = NSTextField(labelWithString: L("仅显示部分窗口", "More windows not shown"))
            footer.font = .systemFont(ofSize: 10); footer.textColor = LiquidGlassTokens.readableSecondaryText
            footer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            footer.lineBreakMode = .byTruncatingTail
            stack.addArrangedSubview(footer)
            NSLayoutConstraint.activate([footer.widthAnchor.constraint(equalTo: stack.widthAnchor), footer.heightAnchor.constraint(equalToConstant: 14)])
        }
        let target = DockHoverLayout.panelFrame(anchor: anchor, screenFrame: screen.frame, visible: screen.visibleFrame,
                                                size: CGSize(width: 300, height: metrics.height), forceBottom: spatial, gap: gap)
        setFrame(target, display: false); glass.applyCurrentSettings()
        alphaValue = (FinderMotion.shouldReduceMotion || refreshingAfterClose) ? 1 : 0
        orderFrontRegardless()
        if !FinderMotion.shouldReduceMotion && !refreshingAfterClose {
            FinderMotion.fadeWindow(self, to: 1, duration: 0.14, timing: FinderMotion.Timing.easeOut)
        }
        return true
    }
    private func renderCards(_ result: DockHoverResult, metrics: DockHoverLayout.CardMetrics,
                             anchor: CGRect, screen: NSScreen, gap: CGFloat,
                             thumbnails: [UUID: NSImage] = [:]) -> Bool {
        let appName = result.app.localizedName ?? L("窗口", "Windows")
        let count = result.hasMore ? L("已识别 \(result.rows.count) 个窗口", "\(result.rows.count) known windows")
                                   : L("\(result.rows.count) 个窗口", "\(result.rows.count) windows")
        let header = NSStackView()
        header.orientation = .horizontal; header.alignment = .centerY; header.distribution = .fill; header.spacing = 6
        if let icon = NSRunningApplication(processIdentifier: result.app.processIdentifier)?.icon {
            let image = NSImageView(image: icon)
            image.imageScaling = .scaleProportionallyUpOrDown
            image.setAccessibilityElement(false)
            header.addArrangedSubview(image)
            NSLayoutConstraint.activate([image.widthAnchor.constraint(equalToConstant: 16),
                                         image.heightAnchor.constraint(equalToConstant: 16)])
        }
        let caption = NSTextField(labelWithString: appName)
        caption.font = .systemFont(ofSize: 12, weight: .semibold)
        caption.textColor = .labelColor; caption.lineBreakMode = .byTruncatingTail
        caption.toolTip = appName + " · " + count
        caption.setAccessibilityIdentifier("dockHover.appName")
        caption.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let countLabel = NSTextField(labelWithString: count)
        countLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        countLabel.textColor = LiquidGlassTokens.readableSecondaryText
        countLabel.lineBreakMode = .byTruncatingTail
        countLabel.toolTip = count
        countLabel.setAccessibilityIdentifier("dockHover.windowCount")
        header.addArrangedSubview(caption)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        header.addArrangedSubview(spacer)
        header.addArrangedSubview(countLabel)
        if metrics.needsScroll {
            let scrollHint = NSImageView(image: NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil) ?? NSImage())
            scrollHint.contentTintColor = LiquidGlassTokens.readableSecondaryText
            scrollHint.imageScaling = .scaleProportionallyDown
            scrollHint.toolTip = L("滚动查看更多窗口", "Scroll to see more windows")
            scrollHint.setAccessibilityElement(false)
            countLabel.toolTip = count + " · " + L("滚动查看更多窗口", "Scroll to see more windows")
            header.addArrangedSubview(scrollHint)
            NSLayoutConstraint.activate([scrollHint.widthAnchor.constraint(equalToConstant: 10),
                                         scrollHint.heightAnchor.constraint(equalToConstant: 12)])
        }
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        stack.addArrangedSubview(header)
        NSLayoutConstraint.activate([header.widthAnchor.constraint(equalTo: stack.widthAnchor),
                                     header.heightAnchor.constraint(equalToConstant: 17)])
        let scroll = NSScrollView()
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasVerticalScroller = metrics.needsScroll; scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        let grid = DockHoverCardGrid(frame: CGRect(x: 0, y: 0, width: metrics.width - DockHoverGeometry.panelInset * 2, height: metrics.documentHeight))
        scroll.documentView = grid
        dropGrid = grid
        grid.dropPanel = self
        stack.addArrangedSubview(scroll)
        NSLayoutConstraint.activate([scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
                                     scroll.heightAnchor.constraint(equalToConstant: metrics.viewportHeight)])
        var animated: [DockHoverRowButton] = []
        for (index, row) in result.rows.enumerated() {
            let x = CGFloat(index % metrics.columns) * (metrics.cardWidth + 8)
            let y = CGFloat(index / metrics.columns) * (metrics.cardHeight + 8)
            let button = DockHoverRowButton(title: row.title, target: self, action: #selector(picked(_:)))
            button.frame = CGRect(x: x, y: y, width: metrics.cardWidth, height: metrics.cardHeight)
            button.bezelStyle = .inline; button.isBordered = false
            button.rowID = row.id; button.rowTitle = row.title; button.windowSize = row.size; button.canDragWindow = row.canDrag
            if previewCards {
                button.configurePreviewCard(rowTitle: row.title, focused: row.focused, minimized: row.minimized,
                                            thumbnail: thumbnails[row.id], appIcon: renderedAppIcon, profileName: row.profileName)
            } else {
                button.configureCard(rowTitle: row.title, focused: row.focused, minimized: row.minimized, profileName: row.profileName)
            }
            cardButtons.append(button)
            if onCloseWindow != nil {
                button.onCloseRequest = { [weak self] id in self?.onCloseWindow?(id) }
            }
            button.onTrackingChange = { [weak self] tracking in self?.onRowTracking?(tracking) }
            button.onDragBegan = { [weak self] id, title, size, pt in self?.onDragBegan?(id, title, size, pt) }
            button.onDragMoved = { [weak self] pt in self?.onDragMoved?(pt) }
            button.onDragEnded = { [weak self] id, pt, cancelled in self?.onDragEnded?(id, pt, cancelled) }
            let status = row.minimized ? L("已最小化", "Minimized") : row.focused ? L("当前窗口", "Current window") : L("打开的窗口", "Open window")
            button.toolTip = row.title + (row.profileName.map { "\n" + $0 } ?? "") + "\n" + status + " · " + (row.canDrag ? L("点击切换 · 拖拽移动", "Click to switch · Drag to move") : L("点击切换窗口", "Click to switch window"))
            grid.addSubview(button)
            if index < metrics.columns * 2 { animated.append(button) }
        }
        let target = DockHoverLayout.panelFrame(anchor: anchor, screenFrame: screen.frame, visible: screen.visibleFrame,
            size: CGSize(width: metrics.width, height: metrics.height), forceBottom: spatialPlacement, gap: gap)
        setFrame(target, display: false)
        glass.applyCurrentSettings()
        alphaValue = 1
        scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
        if !FinderMotion.shouldReduceMotion && !refreshingAfterClose {
            // A short lift and unfurl, never a long, obstructive transition.
            // Final geometry stays fixed so the existing hit targets and drag
            // corridor are not continually rebuilt as the pointer moves.
            for (i, button) in animated.enumerated() {
                guard let layer = button.layer else { continue }
                let center = (CGFloat(metrics.columns) - 1) / 2
                let position = CGFloat(i % metrics.columns) - center
                var start = CATransform3DMakeTranslation(-position * 12, 7, 0)
                start = CATransform3DRotate(start, position * 0.025, 0, 0, 1)
                let unfold = CABasicAnimation(keyPath: "transform")
                unfold.fromValue = NSValue(caTransform3D: start)
                unfold.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                unfold.duration = 0.19
                unfold.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(unfold, forKey: "windowCards.unfold")
            }
        }
        orderFrontRegardless()
        return true
    }

    @objc private func picked(_ sender: DockHoverRowButton) { onChoose?(sender.rowID) }

    func highlightDropTarget(_ id: UUID?) {
        for button in cardButtons { button.setDropTargeted(id != nil && button.rowID == id) }
    }

    func applyThumbnail(_ image: NSImage, for id: UUID) {
        cardButtons.first { $0.rowID == id }?.setPreviewThumbnail(image)
    }

    var cardButtonsForTesting: [NSButton] { cardButtons }
    var dropGridForTesting: NSView? { dropGrid }

    func setFileDropActive(_ active: Bool) {
        fileDropEnabled = active
        for card in cardButtons { card.setCloseSuppressed(active) }
        if active { dropGrid?.registerForDraggedTypes([.fileURL]) }
        else { dropGrid?.unregisterDraggedTypes(); highlightDropTarget(nil) }
    }

    func clearRows() {
        cardButtons = []; dropGrid = nil
        for view in stack.arrangedSubviews { stack.removeArrangedSubview(view); view.removeFromSuperview() }
    }
}

/// Strictly opt-in and event-driven: no idle timer. A stationary pointer triggers
/// a single bounded probe after dwell; subsequent motion only updates intent.
@MainActor
final class DockHoverWindowListService {
    static let shared = DockHoverWindowListService()
    private let probe: DockHoverWindowProbe
    private let noninteractivePreviewForTesting: Bool
    #if DEBUG
    var qaMotionRecorder: ((String,Double)->Void)?
    #endif
    private func motionTraceStart()->Double? {
        #if DEBUG
        if qaMotionRecorder != nil {return CACurrentMediaTime()}
        #endif
        return nil
    }
    private func motionTraceEnd(_ stage:String,_ start:Double?) {
        #if DEBUG
        if let start {qaMotionRecorder?(stage,(CACurrentMediaTime()-start)*1000)}
        #endif
    }
    private let pointerLocation: () -> CGPoint
    private let installEventMonitors: Bool
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?
    private var excluded: Set<String> = []
    private var enabled = false
    private var showChromeProfiles = false
    private var paused = false
    private var systemAsleep = false, displayAsleep = false, sessionInactive = false
    private var panel: DockHoverPanel?
    private var parkedPreviewPanel: DockHoverPanel?
    private var parkedPreviewRelease: DispatchWorkItem?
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
        let allowsScopedDrag: Bool
        let fullscreenReveal: Bool
        let anchor: () -> CGRect?
        let fallbackName: () -> Void
    }
    /// Pointer sweeps offer a lightweight candidate. Process identity,
    /// accessibility permission and display geometry are verified only
    /// after the existing hover dwell, never on every icon we pass over.
    private struct SpatialCandidate {
        weak var owner: AnyObject?
        let entry: SpatialDockRailItem
        let displayID: CGDirectDisplayID
        let runningPID: (() -> pid_t?)?
        let fullscreenReveal: Bool
        let allowsScopedDrag: Bool
        let anchor: () -> CGRect?
        let fallbackName: () -> Void
    }
    private var spatialCandidate: SpatialCandidate?
    private var spatial: SpatialIntent?
    private var spatialFallback = false
    private var spatialRetried = false
    private var localRows: [UUID: Int] = [:]
    var isRunning: Bool { globalMonitor != nil && !paused }
    var spatialHoverPanelFrame: CGRect? { spatial == nil ? nil : panel?.frame }

    // Injectable pointer source for deterministic native panel fixtures; the
    // production singleton always uses real NSEvent and one monitor pair.
    // Opt-in fixtures can redact CGWindowName to exercise the permission-free
    // flow through the actual hover panel, not just the inventory helper.
    init(pointerLocation: @escaping () -> CGPoint = { NSEvent.mouseLocation }, installEventMonitors: Bool = true,
         redactWindowTitlesForTesting: Bool = false, noninteractivePreviewForTesting: Bool = false) {
        self.noninteractivePreviewForTesting = noninteractivePreviewForTesting
        self.probe = DockHoverWindowProbe(redactTitles: redactWindowTitlesForTesting)
        self.pointerLocation = pointerLocation
        self.installEventMonitors = installEventMonitors
    }
    func configure(enabled: Bool, excluded: Set<String>, showChromeProfiles: Bool = false) {
        let changed = self.excluded != excluded || self.showChromeProfiles != showChromeProfiles
        let profileChanged = self.showChromeProfiles != showChromeProfiles
        self.excluded = excluded
        self.enabled = enabled
        self.showChromeProfiles = showChromeProfiles
        if !enabled { stop(); return }
        if changed { dismiss() }
        if profileChanged { probe.clearProfileMemory() }
        // Fixture services (installEventMonitors: false) must stay isolated from
        // live Workspace/screen notifications; CI VMs emit display-parameter churn
        // that would otherwise cancel an in-flight dwell before it resolves.
        if installEventMonitors {
            installWorkspaceObservers()
        }
        startMonitorsIfNeeded()
    }
    func stop() {
        enabled = false
        removeMonitors(); dismiss(); releaseParkedPreview(); probe.clearProfileMemory()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver); self.screenObserver = nil }
        systemAsleep = false; displayAsleep = false; sessionInactive = false; paused = false
    }
    private func startMonitorsIfNeeded() {
        guard installEventMonitors, enabled, !paused, globalMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .leftMouseUp]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(type: event.type, point: NSEvent.mouseLocation) }
        }
        guard globalMonitor != nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleLocalMonitorEvent(event)
            return event
        }
    }

    private func handleLocalMonitorEvent(_ event: NSEvent) {
        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        handle(type: event.type, point: point, panelEvent: panel != nil && event.window === panel)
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
                           runningPID: (() -> pid_t?)? = nil, fullscreenReveal: Bool = false, anchor: @escaping () -> CGRect?, fallbackName: @escaping () -> Void) -> Bool {
        // A row action already chosen by the user is not cancellable merely
        // because the pointer moves over the rail while AX is resolving it.
        guard !choosing else { return true }
        if let suppressed = suppressUntilMotion {
            let location = pointerLocation()
            guard hypot(suppressed.x-location.x, suppressed.y-location.y) > 6 else { return false }
            suppressUntilMotion = nil
        }
        guard enabled, !paused, AppSettings.shared.dockHoverWindowListEnabled else {
            endSpatialHover(owner: owner, immediately: true)
            return false
        }
        let allowsScopedDrag = entry.group != nil && !entry.isFullscreen && !entry.isUnifiedApplication
        // Cheap per-frame identity gate first; never repeatedly enumerate apps,
        // screens or AX windows while pointer magnification is animating.
        if let spatial, spatial.owner === owner, spatial.id == entry.id,
           entry.appPID == nil || spatial.group.pid == entry.appPID,
           spatial.group.scopeSpaceID == entry.group?.scopeSpaceID, spatial.allowsScopedDrag == allowsScopedDrag,
           spatial.display.id == displayID, spatial.fullscreenReveal == fullscreenReveal {
            if spatialFallback { return false }
            cancelLeave(); return true
        }
        if let candidate=spatialCandidate,candidate.owner === owner,candidate.entry.id==entry.id,
           candidate.entry.appPID==entry.appPID,candidate.entry.unifiedIdentity==entry.unifiedIdentity,
           candidate.entry.group?.scopeSpaceID==entry.group?.scopeSpaceID,
           candidate.entry.runningElsewhere==entry.runningElsewhere,
           candidate.allowsScopedDrag==allowsScopedDrag,candidate.displayID==displayID,
           candidate.fullscreenReveal==fullscreenReveal {
            if spatialFallback {return false}
            cancelLeave();return true
        }
        guard entry.appPID != nil || (entry.runningElsewhere && runningPID != nil) else {
            endSpatialHover(owner:owner,immediately:true);return false
        }
        dismiss()
        spatialCandidate=SpatialCandidate(owner:owner,entry:entry,displayID:displayID,
            runningPID:runningPID,fullscreenReveal:fullscreenReveal,allowsScopedDrag:allowsScopedDrag,
            anchor:anchor,fallbackName:fallbackName)
        targetPID=entry.appPID
        let requested=token
        let work=DispatchWorkItem{[weak self] in
            guard let self,self.token==requested else{return}
            self.pending=nil;self.resolveSpatialCandidate(token:requested)
        }
        pending=work
        DispatchQueue.main.asyncAfter(deadline:.now()+DockHoverLayout.dwellSeconds,execute:work)
        return true
    }

    private func resolveSpatialCandidate(token requested:UInt64) {
        let trace=motionTraceStart();defer{motionTraceEnd("preview.resolve",trace)}
        guard token==requested,let candidate=spatialCandidate,let owner=candidate.owner,
              enabled,!paused,!choosing,
              let rect=candidate.anchor(),rect.insetBy(dx:-7,dy:-7).contains(pointerLocation()) else {
            if token==requested {dismiss()};return
        }
        guard !inFlight else{return} // one live AX probe; completion rearms current intent
        func fallback() {
            spatialFallback=true
            candidate.fallbackName()
        }
        let entry=candidate.entry
        guard let pid=entry.appPID ?? candidate.runningPID?() else {fallback();return}
        let group=entry.group ?? SpatialDockAppGroup(pid:pid,windows:[])
        guard let running=NSRunningApplication(processIdentifier:group.pid),
              !excluded.contains(running.bundleIdentifier?.lowercased() ?? ""),
              let identity=SpatialDockProcessIdentity.read(running),
              !entry.isUnifiedApplication || entry.permitsUnifiedPID(pid,identity:identity),
              group.pid==getpid() || PermissionManager.isGranted(.accessibility) else {fallback();return}
        let displays=NSScreen.screens.compactMap{screen -> SpatialDockDisplay? in
            guard let id=SpatialDockController.displayID(screen) else{return nil}
            return SpatialDockDisplay(id:id,bounds:CGDisplayBounds(id))
        }
        guard let display=displays.first(where:{$0.id==candidate.displayID}) else {fallback();return}
        spatialCandidate=nil
        spatial=SpatialIntent(owner:owner,id:entry.id,group:group,display:display,displays:displays,
            identity:identity,allowsScopedDrag:candidate.allowsScopedDrag,fullscreenReveal:candidate.fullscreenReveal,
            anchor:candidate.anchor,fallbackName:candidate.fallbackName)
        targetPID=group.pid
        beginSpatialProbe(token:requested)
    }

    /// The fullscreen/edge reveal must remain present while a user crosses
    /// the small bridge into a live card panel, not retreat beneath the click.
    func retainsSpatialHover(owner: AnyObject, point: CGPoint) -> Bool {
        guard spatial?.owner === owner, let panel, panel.isVisible, let anchor else { return false }
        return rowTracking || DockHoverLayout.keepsPanelOpen(point: point, anchor: anchor, panel: panel.frame)
    }

    func endSpatialHover(owner: AnyObject, immediately: Bool = false) {
        guard spatial?.owner === owner || spatialCandidate?.owner === owner else { return }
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
        probe.inspectSpatial(group: spatial.group, display: spatial.display, displays: spatial.displays, expected: spatial.identity,
                             allowsScopedDrag: spatial.allowsScopedDrag, showChromeProfiles: showChromeProfiles) { [weak self] result in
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
            if let result, DockHoverLayout.shouldRetryPartial(rows: result.rows.count, partial: result.hasMore, retried: self.spatialRetried) {
                self.spatialRetried = true
                let retry = DispatchWorkItem { [weak self] in
                    guard let self, self.token == requested else { return }
                    self.pending = nil
                    self.beginSpatialProbe(token: requested)
                }
                self.pending = retry
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: retry)
                return
            }
            if let result, self.present(result, anchor: anchor, screen: screen, spatial: true) { return }
            // No matching window/permission/space: show only the app name. The
            // failed hover is remembered until leaving, not reprobed every frame.
            self.probe.invalidate(); self.spatialFallback = true; intent.fallbackName()
        }
    }

    private func resumeLatestIntent() {
        guard pending == nil else { return }
        if spatialCandidate != nil, !spatialFallback {resolveSpatialCandidate(token:token)}
        else if spatial != nil, !spatialFallback { beginSpatialProbe(token: token) }
        else if let intended = dwellPoint { beginProbe(token: token, point: intended) }
    }

    private func localResult(_ result: DockHoverResult) -> DockHoverResult? {
        guard result.app.processIdentifier == getpid() else { return result }
        let available = NSApp.windows.compactMap { window -> (NSWindow, CGWindowID)? in
            guard !(window is NSPanel), window.styleMask.contains(.titled),
                  result.allAppWindows || !window.styleMask.contains(.fullScreen),
                  window.canBecomeMain, window.isVisible || window.isMiniaturized || window.styleMask.contains(.fullScreen),
                  let id = SpatialDockPolicy.windowID(for: window.windowNumber) else { return nil }
            return (window, id)
        }
        guard !available.isEmpty else { return nil }
        let best = available.first(where: { $0.0.isKeyWindow })?.1 ?? available.first(where: { $0.0.isMainWindow })?.1
        let rows = available.prefix(result.allAppWindows ? 64 : DockHoverLayout.maxRows).map { window, id in
            DockHoverRow(id: UUID(), title: window.title.isEmpty ? "Finder X" : String(window.title.prefix(240)),
                         minimized: window.isMiniaturized, size: window.frame.size, nativeWindowNumber: Int(id),
                         focused: id == best && !window.isMiniaturized,
                         canDrag: !window.styleMask.contains(.fullScreen) && (result.localAllowedIDs?.contains(id) ?? true),
                         windowID: id)
        }
        localRows = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.nativeWindowNumber.map { (row.id, $0) } })
        return DockHoverResult(app: result.app, anchor: result.anchor, rows: rows, hasMore: available.count > rows.count,
                               allAppWindows: result.allAppWindows)
    }

    @discardableResult
    private func present(_ unresolved: DockHoverResult, anchor: CGRect, screen: NSScreen, spatial: Bool) -> Bool {
        guard let result = localResult(unresolved), !result.rows.isEmpty else { return false }
        // A single resolved window is not a windowless running app. Present
        // the same compact card, with exact selection/drag capabilities.
        let trace=motionTraceStart()
        defer{motionTraceEnd("preview.present",trace)}
        let initTrace=motionTraceStart()
        let reused = parkedPreviewPanel != nil
        let panel = takeParkedPreview() ?? DockHoverPanel()
        motionTraceEnd(reused ? "preview.reuse":"preview.init",initTrace)
        if noninteractivePreviewForTesting { panel.ignoresMouseEvents=true }
        panel.onChoose = { [weak self] id in self?.choose(id) }
        connectCloseAction(to: panel)
        panel.onRowTracking = { [weak self] active in self?.setRowTracking(active) }
        panel.onDragBegan = { [weak self] id, title, size, pt in self?.beginWindowDrag(id: id, title: title, size: size, at: pt) }
        panel.onDragMoved = { [weak self] pt in self?.updateWindowDrag(at: pt) }
        panel.onDragEnded = { [weak self] id, pt, cancelled in self?.endWindowDrag(id: id, at: pt, cancelled: cancelled) }
        let renderTrace=motionTraceStart()
        let rendered=panel.render(result, anchor: anchor, screen: screen, spatial: spatial,
                                  fullscreenReveal: spatial && self.spatial?.fullscreenReveal == true,
                                  previewCardsRequested: true,
                                  thumbnails: cachedThumbnails(for: result))
        motionTraceEnd("preview.render",renderTrace)
        guard rendered else { panel.close(); localRows.removeAll(); return false }
        currentAppIcon = NSRunningApplication(processIdentifier: result.app.processIdentifier)?.icon
        self.panel = panel; self.anchor = anchor; targetPID = result.app.processIdentifier
        presentedRows = result.rows
        presentedApp = result.app
        panel.setFileDropActive(fileDragSession)
        panel.onFileDragTarget = { [weak self] id in self?.fileDragTargetChanged(id) }
        panel.onFileDrop = { [weak self] id, urls in self?.performFileDrop(id: id, urls: urls) ?? false }
        requestThumbnails(for: result, panel: panel)
        return true
    }

    // MARK: - Window thumbnails

    private var presentedRows: [DockHoverRow] = []
    private var presentedApp: DockRunningAppSnapshot?
    /// Test override; production reads the preflight permission only.
    var thumbnailPermissionOverrideForTesting: Bool?
    private var thumbnailsAllowed: Bool {
        thumbnailPermissionOverrideForTesting ?? DockHoverWindowThumbnailProvider.shared.permissionGranted
    }

    private func thumbnailRequests(for rows: [DockHoverRow]) -> [(row: UUID, id: CGWindowID, size: CGSize)] {
        rows.compactMap { row in
            guard DockHoverThumbnailPolicy.shouldCapture(permissionGranted: thumbnailsAllowed, minimized: row.minimized,
                                                         windowID: row.windowID), let id = row.windowID else { return nil }
            return (row.id, id, row.size)
        }
    }

    private func cachedThumbnails(for result: DockHoverResult) -> [UUID: NSImage] {
        guard thumbnailsAllowed else { return [:] }
        var images: [UUID: NSImage] = [:]
        for request in thumbnailRequests(for: result.rows) {
            if let image = thumbnailFixtures?[request.id] ?? DockHoverWindowThumbnailProvider.shared.cached(request.id) {
                images[request.row] = image
            }
        }
        return images
    }
    private var thumbnailFixtures: [CGWindowID: NSImage]?

    private func requestThumbnails(for result: DockHoverResult, panel: DockHoverPanel) {
        guard panel.previewCards, thumbnailsAllowed, thumbnailFixtures == nil else { return }
        let requests = thumbnailRequests(for: result.rows)
        guard !requests.isEmpty else { return }
        let rowByWindow = Dictionary(requests.map { ($0.id, $0.row) }, uniquingKeysWith: { first, _ in first })
        let hits = DockHoverWindowThumbnailProvider.shared.thumbnails(for: requests.map { ($0.id, $0.size) }) { [weak self, weak panel] windowID, image in
            guard let self, let panel, self.panel === panel, let row = rowByWindow[windowID] else { return }
            panel.applyThumbnail(image, for: row)
        }
        for (windowID, image) in hits {
            if let row = rowByWindow[windowID] { panel.applyThumbnail(image, for: row) }
        }
    }

    // MARK: - File drag onto a Dock icon -> window cards -> drop into a window

    private(set) var fileDragSession = false
    private var fileDragOwner: AnyObject?
    private var fileDragSpringWork: DispatchWorkItem?
    private var fileDragSpringTarget: UUID?
    private(set) var fileDragRaisedWindow: UUID?
    /// Injectable opener so tests never launch applications.
    var fileDropOpener: (URL?, [URL]) -> Void = { appURL, urls in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if let appURL {
            NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration) { _, _ in }
        } else {
            for url in urls { NSWorkspace.shared.open(url) }
        }
    }
    var fileDragSessionActive: Bool { fileDragSession }
    func fileDragPointerInsidePanel(_ point: CGPoint) -> Bool {
        guard fileDragSession, let panel, panel.isVisible, let anchor else { return false }
        return DockHoverLayout.keepsPanelOpen(point: point, anchor: anchor, panel: panel.frame)
    }
    var fileDragPanelVisibleForTesting: Bool { fileDragSession && panel?.isVisible == true }

    /// Native Dock: a file drag arrives as leftMouseDragged. Reveal the window
    /// cards of the app icon under the pointer after a short dwell.
    private func handleFileDrag(point: CGPoint) {
        guard enabled, !paused, !choosing, !SpatialNativeDockVisibility.shared.active else { return }
        if let panel, let anchor, DockHoverLayout.keepsPanelOpen(point: point, anchor: anchor, panel: panel.frame) {
            cancelLeave(); return
        }
        if panel != nil { scheduleFileDragLeave(); return }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
        let f = screen.frame
        guard min(abs(point.x-f.minX), abs(point.x-f.maxX), abs(point.y-f.minY)) <= 200 else { cancelDwell(); return }
        guard DockHoverFileDropPolicy.accepts(fileURLs: DockHoverFileDropPolicy.fileURLs(on: NSPasteboard(name: .drag))) else { return }
        if let old = dwellPoint, hypot(old.x-point.x, old.y-point.y) <= 5 { return }
        token &+= 1; pending?.cancel(); dwellPoint = point
        fileDragSession = true
        let requested = token
        let work = DispatchWorkItem { [weak self] in self?.beginProbe(token: requested, point: point) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + DockHoverFileDropPolicy.revealDwell, execute: work)
    }

    private func scheduleFileDragLeave() {
        guard leaveWork == nil else { return }
        leaveGeneration &+= 1
        let requested = leaveGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.leaveGeneration == requested else { return }
            self.leaveWork = nil
            let location = NSEvent.mouseLocation
            guard let panel = self.panel, let anchor = self.anchor,
                  DockHoverLayout.shouldDismissAfterGrace(point: location, anchor: anchor, panel: panel.frame, rowTracking: false) else { return }
            self.endFileDragSession()
        }
        leaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + DockHoverLayout.leaveGrace, execute: work)
    }

    /// Spatial Dock: called from the rail's drag destination while files hover an app tile.
    @discardableResult
    func offerSpatialFileDrag(owner: AnyObject, entry: SpatialDockRailItem, displayID: CGDirectDisplayID,
                              runningPID: (() -> pid_t?)? = nil, fullscreenReveal: Bool = false,
                              anchor: @escaping () -> CGRect?) -> Bool {
        guard enabled, !paused, AppSettings.shared.dockHoverWindowListEnabled else { return false }
        fileDragSession = true
        fileDragOwner = owner
        let offered = offerSpatialHover(owner: owner, entry: entry, displayID: displayID, runningPID: runningPID,
                                        fullscreenReveal: fullscreenReveal, anchor: anchor, fallbackName: {})
        panel?.setFileDropActive(true)
        return offered
    }

    func endSpatialFileDrag(owner: AnyObject) {
        guard fileDragSession, fileDragOwner === owner || spatial?.owner === owner || spatialCandidate?.owner === owner else { return }
        endFileDragSession()
    }

    func endFileDragSession() {
        guard fileDragSession else { return }
        fileDragSpringWork?.cancel(); fileDragSpringWork = nil; fileDragSpringTarget = nil
        fileDragSession = false; fileDragOwner = nil
        dismiss()
    }

    private func fileDragTargetChanged(_ id: UUID?) {
        guard fileDragSession else { return }
        cancelLeave()
        guard id != fileDragSpringTarget else { return }
        fileDragSpringWork?.cancel(); fileDragSpringWork = nil; fileDragSpringTarget = id
        guard let id else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.fileDragSession, self.fileDragSpringTarget == id, self.panel != nil else { return }
            self.fileDragSpringWork = nil
            self.raiseForFileDrag(id)
        }
        fileDragSpringWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + DockHoverFileDropPolicy.springLoadDelay, execute: work)
    }

    private func raiseForFileDrag(_ id: UUID) {
        fileDragRaisedWindow = id
        if let nativeID = localRows[id], let window = NSApp.windows.first(where: { $0.windowNumber == nativeID }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
            return
        }
        probe.raise(id) { _ in }
    }

    /// Drop on a card: bring that exact window forward (unminimizing if needed),
    /// then open the files with the window's application.
    @discardableResult
    private func performFileDrop(id: UUID, urls: [URL]) -> Bool {
        guard DockHoverFileDropPolicy.accepts(fileURLs: urls), presentedRows.contains(where: { $0.id == id }) else { return false }
        let app = presentedApp
        fileDragSpringWork?.cancel(); fileDragSpringWork = nil
        let nativeID = localRows[id]
        let finish: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            if let nativeID, let window = NSApp.windows.first(where: { $0.windowNumber == nativeID }) {
                if window.isMiniaturized { window.deminiaturize(nil) }
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
            }
            self.fileDropOpener(nativeID == nil ? app?.bundleURL : Bundle.main.bundleURL, urls)
            self.fileDragSession = false; self.fileDragOwner = nil
            self.suppressUntilMotion = NSEvent.mouseLocation
            self.dismiss()
        }
        if nativeID != nil { finish(); return true }
        probe.choose(id) { _ in finish() }
        return true
    }

    private func handle(type: NSEvent.EventType, point: CGPoint, panelEvent: Bool = false) {
        guard enabled, !paused else { return }
        if type == .leftMouseUp, fileDragSession, spatial == nil, spatialCandidate == nil {
            // Let the card's drop destination finish performDragOperation first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.fileDragSession, self.spatial == nil, self.spatialCandidate == nil else { return }
                self.endFileDragSession()
            }
            return
        }
        if type == .leftMouseDragged, !rowTracking {
            if fileDragSession, spatial != nil || spatialCandidate != nil { return }
            if panel != nil, !fileDragSession { dismiss(); suppressUntilMotion = point; return }
            handleFileDrag(point: point); return
        }
        if type != .mouseMoved {
            if type == .leftMouseUp, !fileDragSession {
                // The monitors run before the window receives mouse-up. Close
                // controls perform their action on release, so keep the preview
                // alive. Presses outside the panel already dismissed it on down.
                return
            }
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
        if let candidate=spatialCandidate,panel==nil {
            if candidate.anchor()?.insetBy(dx:-7,dy:-7).contains(point)==true{return}
            dismiss()
        }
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
            if permitted,let window,moveTo == nil || !window.styleMask.contains(.fullScreen) {
                if window.isMiniaturized {window.deminiaturize(nil)}
                if let moveTo {window.setFrameOrigin(moveTo)}
                NSApp.activate(ignoringOtherApps:true);window.makeKeyAndOrderFront(nil)
            } else if self.enabled,!self.paused {NSSound.beep()}
            self.suppressUntilMotion=NSEvent.mouseLocation;self.dismiss()
        }
        guard let id = SpatialDockPolicy.windowID(for: nativeID) else { complete(false); return }
        guard let intent else{complete(true);return}
        if moveTo == nil { complete(true); return }
        guard intent.allowsScopedDrag else { complete(false); return }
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
        hidePreview(reusable:false); anchor = nil; targetPID = nil; currentAppIcon = nil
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

    // MARK: - Close a window from its hover card

    private var closePresentation = UUID()
    private var pendingCloseIDs = Set<UUID>()
    private var deferredCloseObservers: [UUID: NSObjectProtocol] = [:]

    #if DEBUG
    typealias CloseExecutorForTesting = (DockRunningAppSnapshot, CGWindowID?, @escaping @MainActor @Sendable (DockHoverCloseOutcome) -> Void) -> Void
    var closeExecutorForTesting: CloseExecutorForTesting?
    #endif

    private func clearCloseState() {
        closePresentation = UUID()
        pendingCloseIDs.removeAll()
        for observer in deferredCloseObservers.values { NotificationCenter.default.removeObserver(observer) }
        deferredCloseObservers.removeAll()
    }

    private func connectCloseAction(to panel: DockHoverPanel) {
        clearCloseState()
        let presentation = closePresentation
        panel.onCloseWindow = { [weak self, weak panel] id in
            guard let self, let panel, self.panel === panel, self.closePresentation == presentation else { return }
            self.closeWindow(id)
        }
    }

    private func closeWindow(_ id: UUID) {
        guard !choosing, dropPreview == nil, let panel, let target = presentedApp,
              let row = presentedRows.first(where: { $0.id == id }),
              !pendingCloseIDs.contains(id) else { return }
        pendingCloseIDs.insert(id)
        panel.setClosePending(id, true)
        let presentation = closePresentation
        let isOwn = target.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let windowID = row.windowID ?? row.nativeWindowNumber.flatMap { SpatialDockPolicy.windowID(for: $0) }
        let completion: @MainActor @Sendable (DockHoverCloseOutcome) -> Void = { [weak self, weak panel] outcome in
            guard let self, let panel, self.panel === panel, self.closePresentation == presentation else { return }
            self.pendingCloseIDs.remove(id)
            switch outcome {
            case .closed:
                self.removeClosedCard(id)
            case .stillOpen:
                panel.setClosePending(id, false)
                if isOwn, let windowID { self.observeDeferredOwnClose(id: id, windowID: windowID, presentation: presentation) }
            case .failed:
                panel.setClosePending(id, false)
                if self.enabled, !self.paused { NSSound.beep() }
            }
        }
        if isOwn {
            #if DEBUG
            if let executor = closeExecutorForTesting {
                executor(target, windowID, completion)
                return
            }
            #endif
            DockHoverWindowCloser.route(pid: target.processIdentifier, windowID: windowID,
                                        external: { .failed }, completion: completion)
            return
        }
        #if DEBUG
        if let executor = closeExecutorForTesting {
            executor(target, windowID, completion)
            return
        }
        #endif
        probe.closeWindow(id, windowID: windowID, target: target, completion: completion)
    }

    private func observeDeferredOwnClose(id: UUID, windowID: CGWindowID, presentation: UUID) {
        guard deferredCloseObservers[id] == nil,
              let window = NSApplication.shared.windows.first(where: { $0.windowNumber == Int(windowID) }) else { return }
        deferredCloseObservers[id] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.closePresentation == presentation else { return }
                    self.removeClosedCard(id)
                }
            }
        }
    }

    private func removeClosedCard(_ id: UUID) {
        guard let panel, presentedRows.contains(where: { $0.id == id }) else { return }
        if let observer = deferredCloseObservers.removeValue(forKey: id) {
            NotificationCenter.default.removeObserver(observer)
        }
        presentedRows.removeAll { $0.id == id }
        localRows.removeValue(forKey: id)
        pendingCloseIDs.remove(id)
        if presentedRows.isEmpty {
            suppressUntilMotion = pointerLocation()
            dismiss()
            return
        }
        let pointer = installEventMonitors ? pointerLocation() : nil
        if !panel.removeClosedWindow(id, pointer: pointer) { dismiss() }
    }

    private func choose(_ id: UUID) {
        guard !choosing else { return }; choosing = true
        rowTracking = false; cancelLeave()
        // Hide immediately without clearing the probe's current exact handle until the action completes.
        hidePreview(reusable:false); anchor = nil; targetPID = nil; currentAppIcon = nil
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
    /// Retain one empty native surface for the next adjacent hover. Window
    /// titles, AX selection mappings and actions are removed immediately;
    /// a bounded one-shot retirement means no permanently resident preview.
    private func takeParkedPreview()->DockHoverPanel? {
        parkedPreviewRelease?.cancel();parkedPreviewRelease=nil
        let value=parkedPreviewPanel;parkedPreviewPanel=nil
        return value
    }
    private func releaseParkedPreview() {
        takeParkedPreview()?.close()
    }
    private func hidePreview(reusable:Bool) {
        guard let current=panel else{return}
        current.orderOut(nil);current.clearRows()
        current.onChoose=nil;current.onRowTracking=nil
        current.onCloseWindow=nil;current.forgetRenderContext()
        clearCloseState()
        current.onFileDragTarget=nil;current.onFileDrop=nil;current.setFileDropActive(false)
        current.onDragBegan=nil;current.onDragMoved=nil;current.onDragEnded=nil
        panel=nil
        guard reusable,!choosing,enabled,!paused else{current.close();return}
        releaseParkedPreview()
        parkedPreviewPanel=current
        let work=DispatchWorkItem{[weak self,weak current] in
            guard let self,let current,self.parkedPreviewPanel === current else{return}
            self.releaseParkedPreview()
        }
        parkedPreviewRelease=work
        DispatchQueue.main.asyncAfter(deadline:.now()+1.8,execute:work)
    }

    private func dismiss() {
        // A row still inside AppKit's tracking loop must never be rebound to
        // a different app's callbacks. Only an idle preview may be parked.
        let canParkPreview = !rowTracking && !choosing && dropPreview == nil
        let onlyUnresolvedCandidate=spatialCandidate != nil && spatial==nil && panel==nil && !inFlight && lastProbedPoint==nil
        spatialCandidate=nil;spatial = nil; spatialFallback = false; spatialRetried = false; localRows.removeAll()
        cancelDwell(); cancelLeave(); rowTracking = false
        dropPreview?.dismiss(); dropPreview = nil; currentAppIcon = nil
        hidePreview(reusable:canParkPreview); anchor = nil; targetPID = nil
        if !onlyUnresolvedCandidate {invalidateProbe()}
        choosing = false
    }
    #if DEBUG
    /// Isolated real preview, no AX lookup or workspace notification posted.
    func renderCancellationFixture(anchor: CGRect, screen: NSScreen, count: Int, spatialCards: Bool = false,
                                   titles: [String]? = nil, appName: String = "Fixture App",
                                   minimizedIndices: Set<Int>? = nil, appPID: pid_t = getpid(),
                                   profileNames: [String?]? = nil,
                                   onChooseTitle: ((String) -> Void)? = nil) -> NSPanel? {
        precondition(!installEventMonitors)
        dismiss()
        let rows = (0..<count).map {
            let index = $0
            return DockHoverRow(id: UUID(), title: titles.flatMap { values in values.indices.contains(index) ? values[index] : nil } ?? "Fixture window \(index)",
                         minimized: minimizedIndices?.contains(index) ?? (index % 2 == 1),
                         size: CGSize(width: 300, height: 200), focused: index == 0,
                         profileName: profileNames.flatMap { $0.indices.contains(index) ? $0[index] : nil })
        }
        let result = DockHoverResult(app: .init(processIdentifier: appPID, bundleIdentifier: nil,
            bundleURL: nil, localizedName: appName, isHidden: false), anchor: anchor, rows: rows, hasMore: false)
        let native = DockHoverPanel()
        native.onChoose = { id in
            if let title = rows.first(where: { $0.id == id })?.title { onChooseTitle?(title) }
        }
        native.ignoresMouseEvents = true
        guard native.render(result, anchor: anchor, screen: screen, spatial: spatialCards) else { return nil }
        panel = native
        targetPID = getpid()
        return native
    }
    /// Preview-card fixture. `thumbnails` maps row index to a synthetic image;
    /// `permissionGranted` false forces the no-Screen-Recording fallback.
    func renderThumbnailFixture(anchor: CGRect, screen: NSScreen, count: Int,
                                minimizedIndices: Set<Int> = [], permissionGranted: Bool,
                                thumbnails: [Int: NSImage] = [:], fileDrag: Bool = false) -> NSPanel? {
        precondition(!installEventMonitors)
        dismiss()
        thumbnailPermissionOverrideForTesting = permissionGranted
        let rows = (0..<count).map { index in
            DockHoverRow(id: UUID(), title: "Fixture window \(index)",
                         minimized: minimizedIndices.contains(index),
                         size: CGSize(width: 800, height: 500), focused: index == 0,
                         windowID: CGWindowID(9000 + index))
        }
        var images: [UUID: NSImage] = [:]
        if permissionGranted {
            for (index, image) in thumbnails where rows.indices.contains(index) && !rows[index].minimized {
                images[rows[index].id] = image
            }
        }
        let result = DockHoverResult(app: .init(processIdentifier: getpid(), bundleIdentifier: nil,
            bundleURL: nil, localizedName: "Fixture App", isHidden: false), anchor: anchor, rows: rows, hasMore: false)
        let native = DockHoverPanel()
        fileDragSession = fileDrag
        connectCloseAction(to: native)
        guard native.render(result, anchor: anchor, screen: screen, spatial: true, previewCardsRequested: true, thumbnails: images) else { return nil }
        native.setFileDropActive(fileDrag)
        native.onFileDragTarget = { [weak self] id in self?.fileDragTargetChanged(id) }
        native.onFileDrop = { [weak self] id, urls in self?.performFileDrop(id: id, urls: urls) ?? false }
        panel = native
        presentedRows = rows
        presentedApp = result.app
        targetPID = getpid()
        self.anchor = anchor
        return native
    }
    func renderCloseFixture(anchor: CGRect, screen: NSScreen, windowIDs: [CGWindowID],
                            pid: pid_t = getpid(), onChoose: (() -> Void)? = nil) -> NSPanel? {
        precondition(!installEventMonitors)
        dismiss()
        thumbnailPermissionOverrideForTesting = false
        let own = pid == getpid()
        let rows = windowIDs.enumerated().map { index, id in
            DockHoverRow(id: UUID(), title: "Close fixture \(index)", minimized: false,
                         size: CGSize(width: 800, height: 500), nativeWindowNumber: own ? Int(id) : nil,
                         focused: index == 0, windowID: id)
        }
        let result = DockHoverResult(app: .init(processIdentifier: pid, bundleIdentifier: nil,
            bundleURL: nil, localizedName: "Fixture App", isHidden: false), anchor: anchor, rows: rows, hasMore: false)
        let native = DockHoverPanel()
        native.onChoose = { [weak self] _ in
            onChoose?()
            self?.dismiss()
        }
        connectCloseAction(to: native)
        guard native.render(result, anchor: anchor, screen: screen, spatial: true, previewCardsRequested: true) else { return nil }
        panel = native
        presentedRows = rows
        presentedApp = result.app
        localRows = own ? Dictionary(uniqueKeysWithValues: rows.map { ($0.id, Int($0.windowID ?? 0)) }) : [:]
        targetPID = pid
        self.anchor = anchor
        return native
    }

    var thumbnailFixtureCards: [NSButton] { panel?.cardButtonsForTesting ?? [] }
    var thumbnailFixtureDropGrid: NSView? { panel?.dropGridForTesting }
    var thumbnailFixturePreviewCards: Bool { panel?.previewCards ?? false }
    var thumbnailFixtureRowIDs: [UUID] { presentedRows.map(\.id) }
    func thumbnailFixtureTarget(_ id: UUID?) { fileDragTargetChanged(id) }
    @discardableResult
    func thumbnailFixtureDrop(_ id: UUID, urls: [URL]) -> Bool { performFileDrop(id: id, urls: urls) }
    func thumbnailFixtureBeginFileDrag() { dismiss(); fileDragSession = true }
    var thumbnailFixturePanelVisible: Bool { panel?.isVisible == true }

    func deliverMonitorFixtureEvent(_ event: NSEvent, global: Bool = false) {
        precondition(!installEventMonitors)
        enabled = true
        if global {
            handle(type: event.type, point: .zero)
        } else {
            handleLocalMonitorEvent(event)
        }
    }

    var spatialHoverPanelForTesting: NSPanel? { spatial == nil ? nil : panel }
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
                MainActor.assumeIsolated { self?.dismiss();self?.releaseParkedPreview() }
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
            dismiss();releaseParkedPreview()
            return
        case NSWorkspace.didTerminateApplicationNotification:
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                if app.bundleIdentifier == SpatialDockChromeProfile.bundleID { probe.clearProfileMemory() }
                if app.processIdentifier == targetPID { dismiss() }
            }
            return
        default: return
        }
        paused = systemAsleep || displayAsleep || sessionInactive
        if paused { removeMonitors(); dismiss(); releaseParkedPreview(); probe.clearProfileMemory() }
        else { startMonitorsIfNeeded() }
    }
}
