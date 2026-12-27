import AppKit

/// Presentation-only evidence from the already acquired WindowServer inventory.
/// Positive membership says where a standard window exists, not that it is
/// visible, focusable or owned by the current rail. Missing evidence never
/// implies a window on another desktop.
struct SpatialDockHoverWindowEvidence: Equatable, Sendable {
    var spacesByPID: [pid_t: Set<UInt64>] = [:]
    var backgroundPIDs: Set<pid_t> = []

    static func project(regularPIDs: Set<pid_t>, records: [CGWindowID: SpatialDockWindow],
                        workspaceOrders: [UInt64: [CGWindowID]],
                        detached: Set<pid_t>, completeMetadata: Bool) -> Self {
        var locations: [pid_t: Set<UInt64>] = [:]
        for (space, ids) in workspaceOrders {
            for id in ids {
                guard let pid = records[id]?.pid, regularPIDs.contains(pid) else { continue }
                locations[pid, default: []].insert(space)
            }
        }
        // The complete optionAll standard-window list distinguishes a truly
        // windowless app from an app with hidden/remote/minimized windows.
        // The existing reverse-verified detached hints also prove absence of
        // any managed window, even when a detached surface still exists.
        let recorded = Set(records.values.map(\.pid))
        let background = completeMetadata
            ? regularPIDs.subtracting(recorded).union(detached.intersection(regularPIDs))
                .subtracting(locations.keys)
            : []
        return Self(spacesByPID: locations, backgroundPIDs: background)
    }
}

enum SpatialDockHoverStatus: Equatable, Sendable {
    case foreground, local, minimized, elsewhere, fullscreen, global, background, running

    var subtitle: String {
        switch self {
        case .foreground: return L("正在使用", "Currently active")
        case .local: return L("当前桌面运行中", "Running on this desktop")
        case .minimized: return L("窗口已最小化", "Window minimized")
        case .elsewhere: return L("其他桌面运行中", "Running on another desktop")
        case .fullscreen: return L("全屏运行中", "Running full screen")
        case .global: return L("全局运行中", "Running on all desktops")
        case .background: return L("正在后台运行", "Running in the background")
        case .running: return L("运行中", "Running")
        }
    }
}

enum SpatialDockHoverStatusPolicy {
    /// Same path-first, unique bundle fallback as the rail composer.
    /// Never associate one installed copy's status with another copy.
    static func matchedRegularPIDs(_ entry: SpatialDockRailItem,
                                   applications: [SpatialDockAppDescriptor]) -> Set<pid_t> {
        if let pid = entry.group?.pid { return [pid] }
        if !entry.unifiedPIDs.isEmpty { return Set(entry.unifiedPIDs) }
        if let pid = entry.attentionOnlyPID { return [pid] }
        guard let pin = entry.pin ?? entry.pinCandidate, pin.kind == .application else { return [] }
        let exact = applications.filter { $0.path == pin.path }
        if !exact.isEmpty { return Set(exact.map(\.pid)) }
        if let bundle = pin.bundleID {
            let matches = applications.filter { $0.bundleID?.caseInsensitiveCompare(bundle) == .orderedSame }
            if matches.count == 1 { return Set(matches.map(\.pid)) }
        }
        return []
    }

    static func resolve(entry: SpatialDockRailItem, applications: [SpatialDockAppDescriptor],
                        snapshot: SpatialDockSnapshot?, display: CGDirectDisplayID,
                        foregroundPID: pid_t?, nativeRunningWithoutRegularApp: Bool = false) -> SpatialDockHoverStatus? {
        if entry.nativeBackgroundRunning { return .background }
        let pids = matchedRegularPIDs(entry, applications: applications)
        // Running native app tiles may be serviced by a background helper
        // without a regular NSRunningApplication for the exact installed app.
        // Native Dock's positive AXIsApplicationRunning alone is sufficient
        // for presentation only. It never supplies a fake PID/window target.
        guard !pids.isEmpty else {
            return nativeRunningWithoutRegularApp ? .background : nil
        }

        if let group = entry.group, !group.windows.isEmpty {
            if group.windows.allSatisfy(\.minimized) { return .minimized }
            if foregroundPID == group.pid { return .foreground }
            return entry.isFullscreen ? .fullscreen : .local
        }
        if let foregroundPID, pids.contains(foregroundPID) { return .foreground }
        let evidence = snapshot?.hoverWindowEvidence ?? .init()
        if let snapshot,
           snapshot.authoritativeSpace && !snapshot.provisionalSpacePreview {
            let locations = pids.reduce(into: Set<UInt64>()) {
                $0.formUnion(evidence.spacesByPID[$1] ?? [])
            }
            let current = snapshot.activeSpaceIDs[display]
            let fullscreenLocations = Set(snapshot.fullscreenGroups.filter { pids.contains($0.pid) }
                .flatMap { $0.windows.compactMap(\.scopeSpaceID) })
            if let current, locations.contains(current) || fullscreenLocations.contains(current) {
                return snapshot.fullscreenDisplays.contains(display) ? .fullscreen : .local
            }
            if !locations.isEmpty || !fullscreenLocations.isEmpty { return .elsewhere }

            // The normal snapshot may itself provide positively scoped windows
            // even while a fast transition has not read the complete inventory.
            if snapshot.windows.contains(where: { pids.contains($0.pid) && $0.scopeDisplay == display }) {
                return .local
            }
            if snapshot.windows.contains(where: {
                pids.contains($0.pid) && $0.scopeDisplay != nil && $0.scopeDisplay != display
            }) || snapshot.fullscreenGroups.contains(where: { pids.contains($0.pid) }) {
                return .elsewhere
            }
            if pids.isSubset(of: evidence.backgroundPIDs) { return .background }
            if !pids.isDisjoint(with: snapshot.globalPIDs) { return .global }
        }
        // runningElsewhere is a legacy tile-presence flag, not positive
        // WindowServer evidence of a window on another Space.
        return .running
    }
}
