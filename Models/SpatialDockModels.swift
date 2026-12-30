import AppKit
import CoreGraphics
import SpaceBridge

/// A single scope selector. Scoped modes use current native window membership;
/// unified mode shows the same app launcher on each display and verifies the
/// actual destination only when the person selects an app.
enum SpatialDockMode: String, Codable, CaseIterable {
    case off, multipleDisplays, allDesktops, unified

    var title: String {
        switch self {
        case .off: return L("关闭", "Off")
        case .multipleDisplays: return L("仅多屏启用", "Multiple Displays")
        case .allDesktops: return L("所有普通桌面", "All Desktops")
        case .unified: return L("统一 Dock（不分桌面）", "Unified Dock (No Space Grouping)")
        }
    }
    var enabled: Bool { self != .off }
    func runs(displayCount: Int) -> Bool {
        guard displayCount > 0 else { return false }
        switch self {
        case .off: return false
        case .multipleDisplays: return displayCount > 1
        case .allDesktops, .unified: return true
        }
    }
}

/// A user's preference is retained on upgrades, but the known-rejected
/// single-window bridge is never attempted on macOS 27.3 and newer.
enum SpatialDockAppMoveMode: String, Codable, CaseIterable, Sendable {
    case automatic, singleWindow, entireProcess
    var title: String {
        switch self {
        case .automatic: return L("自动适配", "Automatic")
        case .singleWindow: return L("单个窗口", "Single Window")
        case .entireProcess: return L("整个应用进程", "Entire App Process")
        }
    }

    static func singleWindowSupported(_ version: OperatingSystemVersion) -> Bool {
        version.majorVersion < 27 || (version.majorVersion == 27 && version.minorVersion < 3)
    }
    func effective(version: OperatingSystemVersion, processSupported: Bool, windowSupported: Bool = true) -> Self? {
        if !Self.singleWindowSupported(version) || !windowSupported { return processSupported ? .entireProcess : nil }
        if self == .entireProcess { return processSupported ? .entireProcess : .singleWindow }
        return .singleWindow
    }
    static var availableChoices: [Self] {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if !singleWindowSupported(version) || !FinderXSupportsWindowSpaceMove() { return [.automatic] }
        return FinderXSupportsProcessSpaceAssignment() ? allCases : [.automatic, .singleWindow]
    }
    var effectiveOnCurrentSystem: Self? {
        effective(version: ProcessInfo.processInfo.operatingSystemVersion, processSupported: FinderXSupportsProcessSpaceAssignment(), windowSupported: FinderXSupportsWindowSpaceMove())
    }
}

enum SpatialDockFullscreenEvidence: Equatable, Sendable {
    case regular, fullscreen, unavailable
}

struct SpatialDockSnapshot: Sendable {
    let windows: [SpatialDockWindow]
    let blockedDisplays: Set<CGDirectDisplayID>
    var supplementalApps: [CGDirectDisplayID:[pid_t]] = [:]
    var activeSpaceIDs: [CGDirectDisplayID:UInt64] = [:]
    var authoritativeSpace = false
    /// A fresh native topology plus visible geometry, NOT exact membership.
    /// Only unified app rails consume this; work-area moves still need authority.
    var unifiedTopology = false
    /// A double-verified topology can re-enable an existing ordinary Unified
    /// rail before Quartz geometry arrives. Never use this model for work-area,
    /// reveal/lease decisions, or a render that could imply window ownership.
    var unifiedGeometryPending = false
    /// Exact own rail window IDs missing from both the visible Quartz list
    /// and their expected native Space. Only the full unified probe sets it.
    /// An absent/failed reverse query is not evidence of a detached surface.
    var detachedRailWindowIDs: Set<CGWindowID> = []
    var desktopOrder: [CGDirectDisplayID: [UInt64]] = [:]
    var fullscreenGroups: [SpatialDockAppGroup] = []
    /// Current native type-4 Spaces only. Unknown/auxiliary system Spaces
    /// remain blocked but must never be used as a hover-reveal target.
    var fullscreenDisplays: Set<CGDirectDisplayID> = []
    /// First-stage authoritative membership may omit parked windows whose
    /// live AX state is still unverified. A normal snapshot clears this count.
    var deferredWindowVerificationCount = 0
    var globalPIDs: Set<pid_t> = []
    var unlistedApps: [CGDirectDisplayID:Set<pid_t>] = [:]
    var unlistedEvidence: SpatialDockUnlistedEvidence? = nil
    var hoverWindowEvidence: SpatialDockHoverWindowEvidence = .init()
    /// A scoped provisional picture, not an authoritative result. The
    /// controller intentionally keeps its accepted snapshot and input gates.
    var provisionalSpacePreview = false

    /// Managed Space IDs are opaque. Use the order on this display, even if
    /// Mission Control has reordered desktops since the previous snapshot.
    func movement(on display: CGDirectDisplayID, from previous: Self?) -> SpatialDockDesktopMovement? {
        guard let old = previous?.activeSpaceIDs[display], let new = activeSpaceIDs[display], old != new,
              previous?.blockedDisplays.contains(display) == false, !blockedDisplays.contains(display) else { return nil }
        guard let order = desktopOrder[display],
              let from = order.firstIndex(of: old), let to = order.firstIndex(of: new) else { return .neutral }
        return to > from ? .next : .previous
    }
}

enum SpatialDockDesktopMovement: Sendable { case previous, next, neutral }

/// A public Space change notification lacks the destination ID and may arrive
/// during the system slide. Require matching fresh visible membership, not
/// simply the first CG snapshot. Rapid gestures reset this transaction.
struct SpatialDockSpaceTransition {
    enum Trigger: String, Sendable { case workspace, topology }
    private struct WindowKey: Hashable {
        let id: CGWindowID
        let pid: pid_t
        let display: CGDirectDisplayID
    }
    private struct Signature: Equatable {
        let members: Set<WindowKey>
        let fullscreen: [SpatialDockAppGroup]
        let blocked: Set<CGDirectDisplayID>
        let fullscreenDisplays: Set<CGDirectDisplayID>
        let apps: [CGDirectDisplayID:[pid_t]]
        let activeSpaceIDs: [CGDirectDisplayID:UInt64]
    }
    private var previous: Signature?
    private var firstStableAt: TimeInterval?
    let startedAt: TimeInterval
    let trigger: Trigger
    let allowsMatchingAuthoritative: Bool
    private var retiredStalePresentation = false
    static let minimumSettle: TimeInterval = 0.28
    static let confirmationInterval: TimeInterval = 0.10
    static let retryInterval: TimeInterval = 0.12
    static let identityWatchInterval: TimeInterval = 0.16
    /// 空间切换/活跃交互后的高频突发探测窗口时长（秒）。
    static let identityBurstWindow: TimeInterval = 2.0
    /// 空间身份稳定后的静默低频兜底探测间隔（秒）。
    static let idleIdentityWatchInterval: TimeInterval = 3.0
    /// 低电量模式下静默兜底探测间隔（秒）。
    static let lowPowerIdleIdentityWatchInterval: TimeInterval = 5.0
    /// 活跃态与静默空闲态下的窗口索引刷新间隔（秒）。
    static let activeRefreshInterval: TimeInterval = 2.0
    static let idleRefreshInterval: TimeInterval = 6.0
    static let lowPowerIdleRefreshInterval: TimeInterval = 10.0
    static let stalePresentationTimeout: TimeInterval = 1.2

    /// Space notifications may arrive during the compositor slide. Probe
    /// quickly for exact destination evidence during the first few frames;
    /// retain the original conservative confirmation window for fallbacks.
    static func retryDelay(elapsed: TimeInterval) -> TimeInterval {
        if elapsed < 0.32 { return 0.045 }
        if elapsed < stalePresentationTimeout { return retryInterval }
        // Recover independently of the ordinary 2-second sampling timer;
        // persistent system failures back off without a busy retry loop.
        return elapsed < 4 ? 0.20 : (elapsed < 10 ? 0.40 : 0.60)
    }

    init(startedAt: TimeInterval, trigger: Trigger = .workspace, allowsMatchingAuthoritative: Bool = false) {
        self.startedAt = startedAt
        self.trigger = trigger
        self.allowsMatchingAuthoritative = allowsMatchingAuthoritative
    }

    static func acceptsAuthoritative(_ sample:SpatialDockSnapshot,previous:[CGDirectDisplayID:UInt64]?,
                                     allowMatching: Bool = false) -> Bool {
        guard !sample.provisionalSpacePreview,sample.authoritativeSpace,let previous,!previous.isEmpty,!sample.activeSpaceIDs.isEmpty else{return false}
        return sample.activeSpaceIDs != previous || allowMatching
    }

    /// The unified rail does not depend on window membership. Accept a fresh,
    /// complete native topology without claiming authority over any window.
    /// A matching unverified workspace notification still uses the ordinary
    /// confirmation delay so a click cannot target the old arriving Space.
    mutating func acceptsUnifiedTopology(_ sample:SpatialDockSnapshot,previousIDs:[CGDirectDisplayID:UInt64]?,
                                        displays:[SpatialDockDisplay],now:TimeInterval)->Bool {
        guard sample.unifiedTopology,!sample.authoritativeSpace,!sample.provisionalSpacePreview,
              Set(sample.activeSpaceIDs.keys)==Set(displays.map(\.id)),
              !sample.activeSpaceIDs.isEmpty,sample.activeSpaceIDs.values.allSatisfy({$0 != 0}) else{return false}
        if let previousIDs,Self.identityChanged(sample.activeSpaceIDs,previous:previousIDs) || allowsMatchingAuthoritative {return true}
        // Use only topology, never geometry or changing app membership, for
        // repeated same-Space notification confirmation.
        let signature=Signature(members:[],fullscreen:[],blocked:sample.blockedDisplays,
            fullscreenDisplays:sample.fullscreenDisplays,apps:[:],activeSpaceIDs:sample.activeSpaceIDs)
        if previous != signature {previous=signature;firstStableAt=now;return false}
        return now-startedAt>=Self.minimumSettle && now-(firstStableAt ?? now)>=Self.confirmationInterval
    }

    /// WindowServer identity may change before the public workspace event.
    /// A partial or differently shaped topology is a display reconfiguration,
    /// not sufficient evidence of a desktop transition.
    static func identityChanged(_ observed: [CGDirectDisplayID: UInt64]?,
                                previous: [CGDirectDisplayID: UInt64]) -> Bool {
        guard let observed, isCompleteIdentity(observed, relativeTo: previous) else { return false }
        return observed != previous
    }

    static func isCompleteIdentity(_ observed: [CGDirectDisplayID: UInt64],
                                   relativeTo previous: [CGDirectDisplayID: UInt64]) -> Bool {
        !previous.isEmpty && Set(observed.keys) == Set(previous.keys) && observed.values.allSatisfy { $0 != 0 }
    }

    /// An early picture is never accepted as a committed model. Use only
    /// an exact, changed ordinary destination with the same desktop layout;
    /// a new event can still cancel it before the final result is delivered.
    static func permitsPreview(_ sample:SpatialDockSnapshot,previous:SpatialDockSnapshot?,
                               destination:[CGDirectDisplayID:UInt64]?) -> Bool {
        guard sample.provisionalSpacePreview,!sample.authoritativeSpace,
              let previous,previous.authoritativeSpace,!previous.provisionalSpacePreview,
              previous.blockedDisplays.isEmpty,sample.blockedDisplays.isEmpty,
              sample.desktopOrder==previous.desktopOrder,
              sample.unlistedApps.isEmpty,sample.unlistedEvidence==nil,
              identityChanged(sample.activeSpaceIDs,previous:previous.activeSpaceIDs) else{return false}
        return matchesObservedDestination(sample,destination:destination)
    }

    /// A watchdog read issued before a newer topology validation must not
    /// be interpreted as a reverse gesture merely because delivery is late.
    static func isFreshIdentityObservation(requestedAt:TimeInterval,latestObservedAt:TimeInterval?)->Bool {
        latestObservedAt.map { requestedAt >= $0 } ?? true
    }

    /// A confirmed newer native destination invalidates even an otherwise
    /// authoritative result from the preceding transition.
    static func matchesObservedDestination(_ sample: SpatialDockSnapshot,
                                           destination: [CGDirectDisplayID: UInt64]?) -> Bool {
        destination.map { sample.activeSpaceIDs == $0 } ?? true
    }

    mutating func retireStalePresentationIfNeeded(now: TimeInterval) -> Bool {
        guard !retiredStalePresentation, now-startedAt >= Self.stalePresentationTimeout else { return false }
        retiredStalePresentation = true
        return true
    }

    mutating func accepts(_ sample: SpatialDockSnapshot, displays: [SpatialDockDisplay], now: TimeInterval) -> Bool {
        guard !sample.provisionalSpacePreview else{return false}
        let signature = Signature(members: Set(sample.windows.filter { !$0.minimized }.compactMap { window in
            SpatialDockPolicy.owner(of: window, displays: displays).map {
                WindowKey(id: window.id, pid: window.pid, display: $0)
            }
        }), fullscreen: sample.fullscreenGroups, blocked: sample.blockedDisplays, fullscreenDisplays: sample.fullscreenDisplays, apps: sample.supplementalApps, activeSpaceIDs: sample.activeSpaceIDs)
        if previous != signature {
            previous = signature; firstStableAt = now
            return false
        }
        return now-startedAt >= Self.minimumSettle && now-(firstStableAt ?? now) >= Self.confirmationInterval
    }
}

/// Quartz coordinates are used end-to-end for foreign windows and display
/// ownership. AppKit coordinates are used only to place our own panel.
struct SpatialDockDisplay: Equatable, Sendable {
    let id: CGDirectDisplayID
    let bounds: CGRect
    /// Measured top reservation (menu bar / display safe area), in points.
    /// Used only for native fullscreen Space projection, not ordinary tiling.
    let fullscreenTopInset: CGFloat

    init(id: CGDirectDisplayID, bounds: CGRect, fullscreenTopInset: CGFloat = 0) {
        self.id = id
        self.bounds = bounds
        self.fullscreenTopInset = fullscreenTopInset
    }

    /// AppKit may emit a screen-parameters notification when the menu bar or
    /// native fullscreen safe area changes. That must not destroy the whole
    /// Dock panel/model; only physical display identity or bounds require it.
    static func samePhysicalGeometry(_ lhs: [Self], _ rhs: [Self]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return lhs.allSatisfy { display in rhs.contains { $0.id == display.id && $0.bounds == display.bounds } }
    }
}

struct SpatialDockWindow: Equatable, Sendable {
    let id: CGWindowID
    let pid: pid_t
    let bounds: CGRect
    var minimized = false
    var scopeDisplay:CGDirectDisplayID? = nil
    var scopeSpaceID:UInt64? = nil
}

struct SpatialDockAppGroup: Equatable, Sendable {
    let pid: pid_t
    let windows: [SpatialDockWindow]
    var scopeDisplay:CGDirectDisplayID? = nil
    var scopeSpaceID:UInt64? = nil
}

enum SpatialDockPolicy {
    /// AppKit may return a placeholder outside Quartz's 32-bit range while
    /// creating or tearing down a window. Truncation could select another window.
    static func windowID(for number: Int) -> CGWindowID? {
        guard number > 0 else { return nil }
        return CGWindowID(exactly: number)
    }

    static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull || rect.isEmpty ? 0 : rect.width * rect.height
    }

    /// A spanning window belongs to only one display. A small hysteresis
    /// band avoids bouncing between neighboring docks during a drag.
    static func owner(of bounds: CGRect, displays: [SpatialDockDisplay],
                      previous: CGDirectDisplayID? = nil) -> CGDirectDisplayID? {
        guard area(bounds) > 0 else { return nil }
        var sorted: [(CGDirectDisplayID, CGFloat)] = []
        for display in displays {
            let overlap = area(display.bounds.intersection(bounds))
            if overlap > 0 { sorted.append((display.id, overlap)) }
        }
        sorted.sort { a, b in
            if a.1 == b.1 { return a.0 < b.0 }
            return a.1 > b.1
        }
        guard let top = sorted.first else { return nil }
        if let previous, let old = sorted.first(where: { $0.0 == previous }),
           top.1 - old.1 <= area(bounds) * 0.08 { return previous }
        return top.0
    }

    static func owner(of window:SpatialDockWindow,displays:[SpatialDockDisplay],previous:CGDirectDisplayID?=nil)->CGDirectDisplayID? {
        if let proven=window.scopeDisplay {return displays.contains(where:{$0.id==proven}) ? proven:nil}
        return owner(of:window.bounds,displays:displays,previous:previous)
    }

    static func groups(windows: [SpatialDockWindow], displays: [SpatialDockDisplay],
                       previousOwners: [CGWindowID: CGDirectDisplayID],
                       previousOrder: [CGDirectDisplayID: [pid_t]], supplementalApps: [CGDirectDisplayID:[pid_t]] = [:], activeSpaceIDs:[CGDirectDisplayID:UInt64]=[:])
        -> (groups: [CGDirectDisplayID: [SpatialDockAppGroup]], owners: [CGWindowID: CGDirectDisplayID]) {
        var owners: [CGWindowID: CGDirectDisplayID] = [:]
        var byScreen: [CGDirectDisplayID: [pid_t: [SpatialDockWindow]]] = [:]
        var incomingOrder: [CGDirectDisplayID: [pid_t]] = [:]
        for window in windows {
            guard owners[window.id] == nil,
                  let id = owner(of: window, displays: displays, previous: previousOwners[window.id]) else { continue }
            owners[window.id] = id
            if byScreen[id, default: [:]][window.pid] == nil { incomingOrder[id, default: []].append(window.pid) }
            byScreen[id, default: [:]][window.pid, default: []].append(window)
        }
        for display in displays {
            for pid in supplementalApps[display.id] ?? [] where byScreen[display.id,default:[:]][pid] == nil {
                incomingOrder[display.id,default:[]].append(pid)
                byScreen[display.id,default:[:]][pid] = []
            }
        }
        var result: [CGDirectDisplayID: [SpatialDockAppGroup]] = [:]
        for display in displays {
            let items = byScreen[display.id] ?? [:]
            let existing = (previousOrder[display.id] ?? []).filter { items[$0] != nil }
            let order = existing + (incomingOrder[display.id] ?? []).filter { !existing.contains($0) }
            result[display.id] = order.compactMap { pid in
                guard let values = items[pid] else { return nil }
                return SpatialDockAppGroup(pid:pid,windows:values,scopeDisplay:activeSpaceIDs[display.id] == nil ? nil:display.id,scopeSpaceID:activeSpaceIDs[display.id])
            }
        }
        return (result, owners)
    }

    static func coversFullDisplay(_ window: CGRect, display: CGRect) -> Bool {
        abs(window.minX - display.minX) <= 2 && abs(window.minY - display.minY) <= 2
            && abs(window.width - display.width) <= 2 && abs(window.height - display.height) <= 2
    }

    /// Full-screen Split View can have two tall windows rather than one
    /// display-sized window. Ordinary tiling/maximize is not full-screen.
    static func fullscreenCandidate(_ bounds: CGRect, display: CGRect) -> Bool {
        if coversFullDisplay(bounds, display: display) { return true }
        let fillsHeight = abs(bounds.minY-display.minY) <= 2 && abs(bounds.height-display.height) <= 2
        let touchesEdge = abs(bounds.minX-display.minX) <= 2 || abs(bounds.maxX-display.maxX) <= 2
        return fillsHeight && touchesEdge && area(bounds.intersection(display)) >= area(display)*0.40
    }

    static func blocksCompanion(bounds: CGRect, display: CGRect, evidence: SpatialDockFullscreenEvidence) -> Bool {
        guard fullscreenCandidate(bounds, display: display) else { return false }
        switch evidence {
        case .fullscreen: return true
        case .regular: return false
        // Exact entire-screen uncertain windows are hidden conservatively. A
        // partial-sized tiled window alone is never proof of full-screen.
        case .unavailable: return coversFullDisplay(bounds, display: display)
        }
    }

    /// Reject a reused/foreign window and avoid picking a random newly
    /// created sibling. The caller only passes verified ordinary-Space IDs.
    static func uniqueNewLocalWindow(prior: Set<CGWindowID>, assigned: Set<CGWindowID>) -> CGWindowID? {
        let new = assigned.subtracting(prior)
        return new.count == 1 ? new.first : nil
    }

    /// A cross-Space action is valid only for the same verified fullscreen
    /// window, physical display and Space. Geometry is not an identity.
    static func sameFullscreenTarget(_ requested: SpatialDockWindow, _ live: SpatialDockWindow) -> Bool {
        requested.id == live.id && requested.pid == live.pid &&
        requested.scopeDisplay != nil && requested.scopeDisplay == live.scopeDisplay &&
        requested.scopeSpaceID != nil && requested.scopeSpaceID == live.scopeSpaceID && !live.minimized
    }

    /// Never infer the identity of an AX window from a non-unique geometry match.
    /// A known AX window ID is authoritative even when Stage Manager's visible
    /// thumbnail is scaled or moved; an ID pointing elsewhere must not be
    /// silently remapped to another window by geometry.
    static func windowMatch(id: CGWindowID?, frame: CGRect?, candidates: [SpatialDockWindow]) -> SpatialDockWindow? {
        if let id { return candidates.first { $0.id == id } }
        guard let frame else { return nil }
        return uniqueMatch(frame: frame, candidates: candidates)
    }

    static func canActivateAppFallback(clicked: SpatialDockWindow, display: CGDirectDisplayID,
                                       displays: [SpatialDockDisplay], live: [SpatialDockWindow]) -> Bool {
        let windows = live.filter { $0.pid == clicked.pid }
        guard windows.contains(where: { $0.id == clicked.id }), !windows.isEmpty else { return false }
        return windows.allSatisfy { owner(of: $0.bounds, displays: displays, previous: display) == display }
    }

    static func uniqueMatch(frame: CGRect, candidates: [SpatialDockWindow], tolerance: CGFloat = 8) -> SpatialDockWindow? {
        let matches = candidates.filter {
            abs(frame.minX - $0.bounds.minX) <= tolerance && abs(frame.minY - $0.bounds.minY) <= tolerance
                && abs(frame.width - $0.bounds.width) <= tolerance && abs(frame.height - $0.bounds.height) <= tolerance
        }
        return matches.count == 1 ? matches[0] : nil
    }
}

struct SpatialDockTileGeometry: Equatable {
    let center: CGFloat
    let scale: CGFloat
}

enum SpatialDockMagnification {
    static let baseStride: CGFloat = 56
    static let iconSide: CGFloat = 48
    static let gap: CGFloat = baseStride - iconSide
    static let baseHeight: CGFloat = 64
    static let expandedHeight: CGFloat = 124
    static let iconBottom: CGFloat = (baseHeight-iconSide)/2
    static let dotBottom: CGFloat = 2
    static let maxScale: CGFloat = 2.15
    static let compactSlack: CGFloat = 16
    // Bounded expansion of a 2.25-slot cosine influence field. Reserving the
    // expansion only while the pointer is over the dock keeps its resting
    // aspect ratio much closer to the native Dock.
    static let expandedSlack: CGFloat = 148

    static func tileCapacity(availableWidth: CGFloat) -> Int {
        max(1, Int(max(0, availableWidth - expandedSlack) / baseStride))
    }

    static func panelWidth(count: Int, expanded: Bool = true) -> CGFloat {
        CGFloat(max(1, count)) * baseStride + (expanded ? expandedSlack : compactSlack)
    }

    static let glassEdgePadding: CGFloat = (compactSlack + gap) * 0.5

    static func occupiedGlassFrame(_ geometry: [SpatialDockTileGeometry], in width: CGFloat) -> CGRect {
        guard let first = geometry.first, let last = geometry.last else {
            return CGRect(x: 0, y: 0, width: width, height: baseHeight)
        }
        let left = max(0, first.center - iconSide * first.scale/2 - glassEdgePadding)
        let right = min(width, last.center + iconSide * last.scale/2 + glassEdgePadding)
        return CGRect(x: left, y: 0, width: max(1, right-left), height: baseHeight)
    }

    static func iconCenterY(scale: CGFloat) -> CGFloat { iconBottom + iconSide * scale * 0.5 }

    /// A compact smooth radial falloff and disjoint icon intervals. Each icon
    /// expands upward from the same baseline; adjacent items move aside.
    static func geometry(count: Int, width: CGFloat, pointerX: CGFloat?, reduced: Bool) -> [SpatialDockTileGeometry] {
        guard count > 0 else { return [] }
        let center = width * 0.5
        let baseStart = center - CGFloat(count - 1) * baseStride * 0.5
        let scales = (0..<count).map { i -> CGFloat in
            guard let pointerX, !reduced else { return 1 }
            let x = baseStart + CGFloat(i) * baseStride
            let distance = min(1, abs(x - pointerX) / (baseStride * 2.25))
            let influence = 0.5 + 0.5 * cos(.pi * distance)
            return 1 + (maxScale - 1) * influence
        }
        let widths = scales.map { iconSide * $0 + gap }
        let total = widths.reduce(0, +)
        // Normally the expanded width accommodates all icons. Very narrow
        // screens retain the icon hit areas and limit magnification gracefully.
        let factor = total > width ? max(0, min(1, (width - CGFloat(count) * baseStride) / max(1, total - CGFloat(count) * baseStride))) : 1
        let limited = scales.map { 1 + ($0 - 1) * factor }
        let slots = limited.map { iconSide * $0 + gap }
        var left = center - slots.reduce(0,+) / 2
        return zip(slots, limited).map { w, scale in
            defer { left += w }
            return SpatialDockTileGeometry(center: left + w / 2, scale: scale)
        }
    }
}
