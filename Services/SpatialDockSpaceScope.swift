import AppKit
import CoreGraphics
import Darwin

/// Read-only WindowServer information. Public CoreGraphics only distinguishes
/// on-screen/off-screen and cannot tell a Stage Manager group from another Space.
/// The optional dynamically bound bridge never switches Spaces or writes settings.
struct SpatialDockDesktopScope: Equatable, Sendable {
    let display: CGDirectDisplayID
    let currentID: UInt64
    let currentType: Int
    let ordinaryCount: Int
    var ordinaryIDs:[UInt64] = []
    var allSpaceIDs:[UInt64] = []
    var fullscreenIDs: [UInt64] = []
    var isOrdinary: Bool { currentType == 0 }
}

struct SpatialDockSpaceMembership: Equatable, Sendable {
    let desktops: [SpatialDockDesktopScope]
    let apps: [CGDirectDisplayID: [pid_t]]
    var windowIDsByDisplay: [CGDirectDisplayID:Set<CGWindowID>]? = nil
    var windowOrderByDisplay:[CGDirectDisplayID:[CGWindowID]]? = nil
    var windowOwners:[CGWindowID:CGDirectDisplayID]? = nil
    var windowPIDs:[CGWindowID:pid_t] = [:]
    var fullscreenGroups: [SpatialDockAppGroup] = []
    // Application availability can be global even when its window has one physical owner.
    var globalPIDs: Set<pid_t> = []
    var globalWindowIDs: Set<CGWindowID> = []
    func assignedIDs(pid:pid_t,display:CGDirectDisplayID)->Set<CGWindowID>? {
        windowIDsByDisplay.map { Set(($0[display] ?? []).filter{windowPIDs[$0]==pid}) }
    }
    func permitsParked(_ window:SpatialDockWindow,display:CGDirectDisplayID)->Bool {
        guard window.scopeDisplay == nil || window.scopeDisplay == display else{return false}
        if let owner=windowOwners?[window.id],owner != display {return false}
        guard let desktop=desktops.first(where:{$0.display==display}),desktop.isOrdinary else{return false}
        if let space=window.scopeSpaceID {return desktop.currentID==space}
        return windowOwners?[window.id]==display || windowOwners==nil
    }
    var blocked: Set<CGDirectDisplayID> { Set(desktops.filter { !$0.isOrdinary }.map(\.display)) }
    var activeIDs: [CGDirectDisplayID:UInt64] { Dictionary(uniqueKeysWithValues: desktops.map { ($0.display,$0.currentID) }) }
}

/// One explicit-click inventory for an existing app, never a periodic scan.
/// Unlike ordinary rail membership this includes inactive ordinary desktops.
/// The source Space and physical display belong to the exact verified window,
/// not to an app-wide PID or whichever window happens to be frontmost.
struct SpatialDockOrdinaryInventory {
    let desktops: [SpatialDockDesktopScope]
    let orders: [UInt64:[CGWindowID]]
    let records: [CGWindowID:SpatialDockWindow]
    let displays: [SpatialDockDisplay]
    var stageManagerEnabled: Bool = false

    /// Stage Manager preserves a native window ID and its workspace order
    /// but can report the tiny strip thumbnail's Quartz bounds rather than
    /// the document's actual frame. This only relaxes geometry; the caller
    /// must still verify forward AND singleton reverse membership. Keep the
    /// usual minimum otherwise, and never admit a 64×64 proxy.
    private func plausibleQuartzFrame(_ frame: CGRect) -> Bool {
        guard !frame.isNull, !frame.isInfinite, frame.minX.isFinite, frame.minY.isFinite,
              frame.width.isFinite, frame.height.isFinite else { return false }
        if frame.width >= 120, frame.height >= 80 { return true }
        return stageManagerEnabled && frame.width >= 64 && frame.height >= 48 &&
            max(frame.width, frame.height) >= 88
    }

    /// The external app may omit its inactive-Space window from AXWindows.
    /// Only one real PID-owned Quartz record, exact ordinary forward order,
    /// and matching singleton reverse membership may authorize a move.
    /// This is never used to prove absence or select a random sibling.
    func uniqueQuartzMoveTarget(pid: pid_t, currentSpace: UInt64,
                                axWindowIDs: Set<CGWindowID>, contradicted: Set<CGWindowID>,
                                ambiguousAX: Bool, requireRemote: Bool = true,
                                reverseSpaces: (CGWindowID) -> Set<UInt64>?) -> SpatialDockWindow? {
        guard !ambiguousAX else { return nil }
        let owned = records.values.filter { $0.pid == pid }
        guard owned.count < 64 else { return nil }
        let forwardIDs = Set(orders.values.flatMap { $0 })
        // Real apps may have a layer-0 detached internal surface. Exclude
        // only when both authoritative sources explicitly prove it belongs
        // to no Space. Unknown reverse membership or any forward record
        // remains ambiguous and prevents choosing a random sibling.
        let attached = owned.map { (record: $0, reverse: reverseSpaces($0.id)) }.filter {
            forwardIDs.contains($0.record.id) || $0.reverse != Set<UInt64>()
        }
        guard attached.count == 1, let item = attached.first, !contradicted.contains(item.record.id),
              plausibleQuartzFrame(item.record.bounds),
              axWindowIDs.isSubset(of: [item.record.id]),
              let reverse = item.reverse, reverse.count == 1,
              let source = reverse.first, (requireRemote ? source != currentSpace : source == currentSpace),
              orders[source]?.contains(item.record.id) == true else { return nil }
        let record = item.record
        return target(id: record.id, pid: pid, bounds: nil, reverseSpaces: reverse)
    }

    /// Whole-process assignment is intentionally restricted to a complete
    /// ordinary, remote, single-display inventory. Unlike per-window moves,
    /// even an auxiliary surface on a different display/Space matters.
    func processMoveIDs(pid: pid_t, currentSpace: UInt64, display: CGDirectDisplayID,
                        allOwnedIDs: Set<CGWindowID>,
                        reverseSpaces: (CGWindowID) -> Set<UInt64>?) -> Set<CGWindowID>? {
        guard let destination = desktops.first(where: { $0.display == display && $0.currentID == currentSpace && $0.isOrdinary }),
              desktops.filter({ $0.ordinaryIDs.contains(currentSpace) }).count == 1,
              !allOwnedIDs.isEmpty, allOwnedIDs.count < 128 else { return nil }
        let permitted = Set(destination.ordinaryIDs).subtracting(Set(desktops.flatMap(\.fullscreenIDs)))
        guard permitted.contains(currentSpace), permitted.isSubset(of: Set(orders.keys)) else { return nil }
        var attached = Set<CGWindowID>(), hasDocument = false
        for id in allOwnedIDs {
            guard let reverse = reverseSpaces(id) else { return nil }
            let forward = Set(orders.compactMap { $0.value.contains(id) ? $0.key : nil })
            if reverse.isEmpty, forward.isEmpty { continue } // known detached surface
            guard reverse.count == 1, let source = reverse.first, source != currentSpace,
                  permitted.contains(source),
                  desktops.filter({ $0.ordinaryIDs.contains(source) }).count == 1,
                  forward.isEmpty || forward == reverse else { return nil }
            attached.insert(id)
            if let record = records[id], record.pid == pid, plausibleQuartzFrame(record.bounds),
               forward == reverse { hasDocument = true }
        }
        guard hasDocument else { return nil }
        return attached
    }

    /// A positively identified real local surface must prevent selecting a
    /// different remote sibling when AX has omitted the local window. This
    /// is a veto only, never a focus target. In shared-Spaces topology an
    /// ambiguous physical display still vetoes the move: the current Space
    /// is certain even when the exact physical owner cannot be established.
    func hasVerifiedLocalQuartzWindow(pid: pid_t, currentSpace: UInt64, display: CGDirectDisplayID,
                                      contradicted: Set<CGWindowID>,
                                      reverseSpaces: (CGWindowID) -> Set<UInt64>?) -> Bool {
        guard desktops.contains(where: { $0.display == display && $0.currentID == currentSpace && $0.isOrdinary }) else { return false }
        let ordinary = Set(desktops.flatMap(\.ordinaryIDs)).subtracting(Set(desktops.flatMap(\.fullscreenIDs)))
        guard ordinary.contains(currentSpace), ordinary.isSubset(of: Set(orders.keys)),
              let localOrder = orders[currentSpace] else { return false }
        return localOrder.contains { id in
            guard id != 0, !contradicted.contains(id), let record = records[id],
                  record.id == id, record.pid == pid,
                  plausibleQuartzFrame(record.bounds),
                  reverseSpaces(id) == Set([currentSpace]) else { return false }
            let forwardSpaces = Set(orders.compactMap { sid, ids in
                ordinary.contains(sid) && ids.contains(id) ? sid : nil
            })
            return forwardSpaces == Set([currentSpace])
        }
    }

    struct OrderedQuartzTarget {
        let window: SpatialDockWindow
        let attachedCount: Int
    }

    /// When all real attached windows are on one inactive ordinary Space,
    /// its WindowServer order identifies the frontmost window. No AX window
    /// list is required to prefer that exact native ID over its siblings.
    /// Different source Spaces have no comparable front-to-back order.
    /// Do not mix unknown, sticky, fullscreen or contradictory surfaces.
    func orderedQuartzMoveTarget(pid: pid_t, currentSpace: UInt64,
                                 axWindowIDs: Set<CGWindowID>, contradicted: Set<CGWindowID>,
                                 ambiguousAX: Bool,
                                 reverseSpaces: (CGWindowID) -> Set<UInt64>?) -> OrderedQuartzTarget? {
        guard !ambiguousAX else { return nil }
        let owned = records.values.filter { $0.pid == pid }
        guard owned.count < 64 else { return nil }
        let forwardIDs = Set(orders.values.flatMap { $0 })
        let attached = owned.map { (record: $0, reverse: reverseSpaces($0.id)) }.filter {
            // Only a positive empty reverse AND no forward membership
            // proves a detached internal surface; unknown is not absence.
            forwardIDs.contains($0.record.id) || $0.reverse != Set<UInt64>()
        }
        guard !attached.isEmpty else { return nil }
        let attachedIDs = Set(attached.map { $0.record.id })
        guard contradicted.isDisjoint(with: attachedIDs) else { return nil }
        let ordinary = Set(desktops.flatMap(\.ordinaryIDs)).subtracting(Set(desktops.flatMap(\.fullscreenIDs)))
        var verified: [CGWindowID:SpatialDockWindow] = [:]
        var sources = Set<UInt64>()
        for item in attached {
            let record = item.record
            guard let reverse = item.reverse, reverse.count == 1,
                  let source = reverse.first, source != currentSpace,
                  ordinary.contains(source) else { return nil }
            sources.insert(source)
            // Chromium/Stage Manager can attach auxiliary layer-0 surfaces
            // to the application's Space in reverse metadata but omit them
            // from the native workspace order. They cannot be selected for
            // a move. Only a positive singleton source shared by every
            // attached surface makes ignoring them safe.
            if !forwardIDs.contains(record.id) { continue }
            guard plausibleQuartzFrame(record.bounds),
                  orders[source]?.contains(record.id) == true,
                  let candidate = target(id:record.id,pid:pid,bounds:nil,reverseSpaces:reverse) else { return nil }
            verified[record.id] = candidate
        }
        guard !verified.isEmpty, axWindowIDs.isSubset(of: verified.keys),
              sources.count == 1, let source = sources.first,
              let order = orders[source],
              let selected = order.lazy.compactMap({ verified[$0] }).first else { return nil }
        return OrderedQuartzTarget(window:selected,attachedCount:attached.count)
    }

    /// `id` must come from the caller's verified, unique AX window identity.
    /// Reverse membership alone is admissible for a minimized/hidden AX
    /// window missing from forward orders, but never for a guessed CG ID.
    func target(id: CGWindowID, pid: pid_t, bounds: CGRect?, reverseSpaces: Set<UInt64>?) -> SpatialDockWindow? {
        guard id != 0, pid > 0 else { return nil }
        let fullscreen = Set(desktops.flatMap(\.fullscreenIDs))
        let ordinary = Set(desktops.flatMap(\.ordinaryIDs)).subtracting(fullscreen)
        guard !ordinary.isEmpty, ordinary.isSubset(of: Set(orders.keys)) else { return nil }
        if let record = records[id], record.id != id || record.pid != pid { return nil }
        let forwardSpaces = Set(orders.compactMap { entry in
            ordinary.contains(entry.key) && entry.value.contains(id) ? entry.key : nil
        })
        guard forwardSpaces.count <= 1 else { return nil }
        let space: UInt64
        if let forward = forwardSpaces.first {
            if let reverseSpaces, reverseSpaces != Set([forward]) { return nil }
            space = forward
        } else {
            guard let reverseSpaces, reverseSpaces.count == 1,
                  let reverse = reverseSpaces.first, ordinary.contains(reverse) else { return nil }
            space = reverse
        }
        guard let frame = bounds ?? records[id]?.bounds,
              !frame.isNull, !frame.isInfinite, frame.width.isFinite, frame.height.isFinite,
              frame.minX.isFinite, frame.minY.isFinite, frame.width > 0, frame.height > 0 else { return nil }
        let eligibleDisplays = Set(desktops.filter { $0.ordinaryIDs.contains(space) }.map(\.display))
        let candidates = displays.filter { eligibleDisplays.contains($0.id) }
        let display: SpatialDockDisplay
        if candidates.count == 1, let exact = candidates.first {
            // Single authoritative owner wins even if offscreen AX/CG geometry
            // is stale (for example a minimized window).
            display = exact
        } else {
            // Shared Spaces may be present on several physical screens; do
            // not break an overlap ambiguity with ID order or a guessed screen.
            let overlaps = candidates.filter { SpatialDockPolicy.area(frame.intersection($0.bounds)) > 0 }
            guard overlaps.count == 1, let exact = overlaps.first else { return nil }
            display = exact
        }
        return SpatialDockWindow(id:id,pid:pid,bounds:frame,minimized:records[id]?.minimized ?? false,
                                 scopeDisplay:display.id,scopeSpaceID:space)
    }
}

enum SpatialDockSpaceScope {
    private typealias Connection = @convention(c) () -> UInt32
    private typealias Managed = @convention(c) (UInt32) -> Unmanaged<CFArray>?
    private typealias WindowSpaces = @convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>?

    private typealias SpaceWindows = @convention(c) (UInt32, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>) -> Unmanaged<CFArray>?

    private final class Bridge: @unchecked Sendable {
        let connection: Connection
        let managed: Managed
        let windowSpaces: WindowSpaces?
        let spaceWindows: SpaceWindows?
        init?() {
            guard let library=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY),
                  let c=Self.symbol(library,["SLSMainConnectionID","CGSMainConnectionID"],Connection.self),
                  let m=Self.symbol(library,["SLSCopyManagedDisplaySpaces","CGSCopyManagedDisplaySpaces"],Managed.self) else {return nil}
            connection=c;managed=m
            windowSpaces=Self.symbol(library,["SLSCopySpacesForWindows","CGSCopySpacesForWindows"],WindowSpaces.self)
            spaceWindows=Self.symbol(library,["SLSCopyWindowsWithOptionsAndTags","CGSCopyWindowsWithOptionsAndTags"],SpaceWindows.self)
        }
        private static func symbol<T>(_ library:UnsafeMutableRawPointer,_ names:[String],_ type:T.Type)->T? {
            for name in names {if let address=dlsym(library,name){return unsafeBitCast(address,to:type)}};return nil
        }
    }
    private static let bridge=Bridge()

    static func topology(displays:[SpatialDockDisplay]) -> [SpatialDockDesktopScope]? {
        guard let bridge,let values=bridge.managed(bridge.connection())?.takeRetainedValue() as? [[String:Any]],!displays.isEmpty else{return nil}
        var result:[SpatialDockDesktopScope]=[]
        let mainUUID=CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID()).map{CFUUIDCreateString(nil,$0.takeRetainedValue()) as String}
        let sharedRow=values.count==1 && displays.count>1 && (values[0]["Display Identifier"] as? String).map {
            $0=="Main" || $0.caseInsensitiveCompare(mainUUID ?? "") == .orderedSame
        }==true ? values[0]:nil
        for display in displays {
            let uuid=CGDisplayCreateUUIDFromDisplayID(display.id).map{CFUUIDCreateString(nil,$0.takeRetainedValue()) as String}
            let row=values.first { row in
                guard let name=row["Display Identifier"] as? String else{return false}
                return name.caseInsensitiveCompare(uuid ?? "") == .orderedSame || (displays.count==1 && name=="Main")
            } ?? sharedRow ?? (displays.count==1 && values.count==1 ? values.first:nil)
            guard let row,let current=row["Current Space"] as? [String:Any],
                  let currentID=(current["ManagedSpaceID"] as? NSNumber)?.uint64Value,currentID != 0,
                  let type=(current["type"] as? NSNumber)?.intValue,
                  let spaces=row["Spaces"] as? [[String:Any]],!spaces.isEmpty else{return nil}
            let ordinaryIDs=spaces.filter{($0["type"] as? NSNumber)?.intValue==0}.compactMap{($0["ManagedSpaceID"] as? NSNumber)?.uint64Value}
            guard !ordinaryIDs.isEmpty || type != 0 else{return nil}
            // Only native fullscreen is type 4; other system workspaces
            // are blocked from the ordinary rail but are not launch targets.
            let fullscreenIDs=spaces.filter{($0["type"] as? NSNumber)?.intValue==4}
                .compactMap{($0["ManagedSpaceID"] as? NSNumber)?.uint64Value}.filter{$0 != 0}
            result.append(SpatialDockDesktopScope(display:display.id,currentID:currentID,currentType:type,ordinaryCount:ordinaryIDs.count,ordinaryIDs:ordinaryIDs,allSpaceIDs:spaces.compactMap{($0["ManagedSpaceID"] as? NSNumber)?.uint64Value},fullscreenIDs:fullscreenIDs))
        }
        return result
    }

    struct WindowMetadata {
        var ids:[pid_t:[CGWindowID]]=[:]
        var visible:[CGWindowID:SpatialDockWindow]=[:]
        var records:[CGWindowID:SpatialDockWindow]=[:]
    }

    /// Reuse one Quartz metadata list for membership and the visible windows.
    /// Offscreen records never become actionable visible windows.
    static func windowMetadata(regularPIDs:Set<pid_t>) -> WindowMetadata? {
        guard let rows=CGWindowListCopyWindowInfo([.optionAll,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else{return nil}
        var result=WindowMetadata()
        for row in rows {
            guard let pid=row[kCGWindowOwnerPID as String] as? pid_t,regularPIDs.contains(pid),
                  row[kCGWindowLayer as String] as? Int==0,
                  let id=row[kCGWindowNumber as String] as? CGWindowID,
                  let dict=row[kCGWindowBounds as String] as? [String:Any],
                  let bounds=CGRect(dictionaryRepresentation:dict as CFDictionary),
                  bounds.width>=64,bounds.height>=48 else{continue}
            guard result.records[id]==nil else{continue}
            let record=SpatialDockWindow(id:id,pid:pid,bounds:bounds)
            result.records[id]=record
            result.ids[pid,default:[]].append(id)
            if row[kCGWindowIsOnscreen as String] as? Bool == true,
               (row[kCGWindowAlpha as String] as? Double ?? 1)>0.01 {
                result.visible[id]=record
            }
        }
        return result
    }

    /// Include even small layer-zero surfaces so a process assignment cannot
    /// overlook a fullscreen or another-display window outside the rail filter.
    static func processOwnedWindowIDs(pid: pid_t) -> Set<CGWindowID>? {
        guard let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        return Set(rows.compactMap { row in
            guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
                  row[kCGWindowLayer as String] as? Int == 0 else { return nil }
            return row[kCGWindowNumber as String] as? CGWindowID
        })
    }

    static func windowIDs(regularPIDs:Set<pid_t>)->[pid_t:[CGWindowID]]? {
        windowMetadata(regularPIDs:regularPIDs)?.ids
    }

    static func spaces(for ids:[CGWindowID])->Set<UInt64>? {
        guard let bridge,let reverse=bridge.windowSpaces else{return nil}
        if ids.isEmpty{return []}
        let numbers=ids.map{NSNumber(value:$0)}
        guard let values=reverse(bridge.connection(),7,numbers as CFArray)?.takeRetainedValue() as? [NSNumber] else {return nil}
        return Set(values.map(\.uint64Value))
    }

    /// Space→window query with the standard workspace window list (option 2).
    /// Option 7 / reverse window→Space includes auxiliary Electron surfaces
    /// mapped to several Spaces even when the actual window is only on one.
    static func workspaceWindowOrder(spaceID:UInt64) -> [CGWindowID]? {
        guard let bridge, let query=bridge.spaceWindows else{return nil}
        var include:UInt64=0,exclude:UInt64=0
        guard let rows=query(bridge.connection(),0,[NSNumber(value:spaceID)] as CFArray,2,&include,&exclude)?.takeRetainedValue() as? [NSNumber] else{return nil}
        return rows.map(\.uint32Value)
    }

    static func workspaceWindows(spaceID:UInt64)->Set<CGWindowID>? {workspaceWindowOrder(spaceID:spaceID).map(Set.init)}

    static func appsForWindows(_ eligible:[pid_t:[CGWindowID]], ids:Set<CGWindowID>)->[pid_t] {
        eligible.compactMap { pid,windows in windows.contains(where:ids.contains) ? pid:nil }.sorted()
    }

    private static func fullscreenDisplayMatches(_ record: SpatialDockWindow, displays: [SpatialDockDisplay],
                                                  allowedDisplays: Set<CGDirectDisplayID>) -> [SpatialDockDisplay] {
        displays.filter { display in
            guard allowedDisplays.contains(display.id) else { return false }
            let frame = display.bounds, bounds = record.bounds
            // Native Split View may use less than 40% of the width.
            let tall = abs(bounds.minY-frame.minY) <= 2 && abs(bounds.height-frame.height) <= 2
            let edge = abs(bounds.minX-frame.minX) <= 2 || abs(bounds.maxX-frame.maxX) <= 2
            let overlap = SpatialDockPolicy.area(bounds.intersection(frame))
            return SpatialDockPolicy.fullscreenCandidate(bounds, display:frame) ||
                (tall && edge && overlap >= SpatialDockPolicy.area(frame)*0.20)
        }
    }

    /// Some native fullscreen apps (e.g. WeTERM) reserve the measured
    /// menu/notch strip, while their actual content extends to the bottom.
    /// Geometry alone is not proof: use this only with exact bidirectional
    /// membership in one native fullscreen Space, never for reverse aliases.
    private static func insetFullscreenDisplay(_ record: SpatialDockWindow, displays: [SpatialDockDisplay],
                                               allowedDisplays: Set<CGDirectDisplayID>) -> SpatialDockDisplay? {
        let matches = displays.filter { display in
            let frame = display.bounds, bounds = record.bounds, inset = display.fullscreenTopInset
            guard inset.isFinite, inset > 2, inset < frame.height,
                  abs(bounds.minY - (frame.minY + inset)) <= 2,
                  abs(bounds.maxY - frame.maxY) <= 2,
                  bounds.minX >= frame.minX - 2, bounds.maxX <= frame.maxX + 2,
                  abs(bounds.minX - frame.minX) <= 2 || abs(bounds.maxX - frame.maxX) <= 2 else { return false }
            return SpatialDockPolicy.area(bounds.intersection(frame)) >= SpatialDockPolicy.area(frame)*0.20
        }
        guard matches.count == 1, let match = matches.first, allowedDisplays.contains(match.id) else { return nil }
        return match
    }

    /// WindowServer can list a fullscreen app's wrapper instead of the
    /// actual AX window. Recover a reverse-only alias only if one specific
    /// native fullscreen Space lists the same PID in its forward order.
    /// Reverse membership alone is never evidence; the normal projection
    /// remains authoritative for ordinary and ambiguous window IDs.
    static func mergingFullscreenAliases(desktops: [SpatialDockDesktopScope], displays: [SpatialDockDisplay],
                                           records: [CGWindowID:SpatialDockWindow], eligiblePIDs: Set<pid_t>,
                                           fullscreenOrders: [UInt64:[CGWindowID]], ordinaryWindows: Set<CGWindowID>,
                                           reverseSpaces: (CGWindowID) -> Set<UInt64>?) -> [UInt64:[CGWindowID]] {
        let ordinarySpaces = Set(desktops.flatMap(\.ordinaryIDs))
        var displayBySpace: [UInt64:Set<CGDirectDisplayID>] = [:]
        for desktop in desktops {
            for id in desktop.fullscreenIDs where id != 0 && !ordinarySpaces.contains(id) {
                displayBySpace[id,default:[]].insert(desktop.display)
            }
        }
        var pidsBySpace: [UInt64:Set<pid_t>] = [:]
        for (id, windows) in fullscreenOrders where displayBySpace[id] != nil {
            pidsBySpace[id] = Set(windows.compactMap { windowID in
                guard !ordinaryWindows.contains(windowID), let record = records[windowID], record.id == windowID,
                      eligiblePIDs.contains(record.pid) else { return nil }
                return record.pid
            })
        }
        let possiblePIDs = Set(pidsBySpace.values.flatMap { $0 })
        let listed = ordinaryWindows.union(fullscreenOrders.values.flatMap { $0 })
        guard !possiblePIDs.isEmpty else { return fullscreenOrders }
        var result = fullscreenOrders
        var remaining = 32 // Bound private reverse queries per background snapshot.
        for id in records.keys.sorted() {
            guard remaining > 0 else { break }
            guard !listed.contains(id), let record = records[id], record.id == id,
                  possiblePIDs.contains(record.pid),
                  pidsBySpace.contains(where: { entry in
                      entry.value.contains(record.pid) &&
                      fullscreenDisplayMatches(record,displays:displays,allowedDisplays:displayBySpace[entry.key] ?? []).count == 1
                  }) else { continue }
            remaining -= 1
            guard let spaces = reverseSpaces(id), spaces.count == 1, let sid = spaces.first,
                  pidsBySpace[sid]?.contains(record.pid) == true,
                  fullscreenDisplayMatches(record,displays:displays,allowedDisplays:displayBySpace[sid] ?? []).count == 1 else { continue }
            result[sid,default:[]].append(id)
        }
        return result
    }

    /// A separate inventory; never feed offscreen records into ordinary
    /// window ownership or the local window action path. A window in more
    /// than one fullscreen Space, or also in an ordinary Space, is ambiguous.
    private static func projectFullscreen(desktops: [SpatialDockDesktopScope], displays: [SpatialDockDisplay],
                                          pids: Set<pid_t>, records: [CGWindowID:SpatialDockWindow],
                                          workspaceOrders: [UInt64:[CGWindowID]], ordinaryWindows: Set<CGWindowID>,
                                          directOrders: [UInt64:[CGWindowID]],
                                          reverseSpaces: (CGWindowID) -> Set<UInt64>?)
        -> [SpatialDockAppGroup] {
        let ordinarySpaces = Set(desktops.flatMap(\.ordinaryIDs))
        var displayBySpace: [UInt64:Set<CGDirectDisplayID>] = [:]
        var spacesInOrder: [UInt64] = []
        for desktop in desktops {
            for id in desktop.fullscreenIDs where id != 0 && !ordinarySpaces.contains(id) {
                if displayBySpace[id] == nil { spacesInOrder.append(id) }
                displayBySpace[id,default:[]].insert(desktop.display)
            }
        }
        var spaceByWindow: [CGWindowID:Set<UInt64>] = [:]
        for id in spacesInOrder {
            for windowID in workspaceOrders[id] ?? [] {
                spaceByWindow[windowID,default:[]].insert(id)
            }
        }
        var order: [pid_t] = []
        var grouped: [pid_t:[SpatialDockWindow]] = [:]
        var seen = Set<CGWindowID>()
        for id in spacesInOrder {
            let allowedDisplays = displayBySpace[id] ?? []
            for windowID in workspaceOrders[id] ?? [] {
                guard !ordinaryWindows.contains(windowID), spaceByWindow[windowID] == Set([id]),
                      seen.insert(windowID).inserted, var record = records[windowID], record.id == windowID,
                      pids.contains(record.pid) else { continue }
                let matches = fullscreenDisplayMatches(record,displays:displays,allowedDisplays:allowedDisplays)
                // A shared topology row may describe more than one display.
                // Never guess which physical display contains a fullscreen target.
                let display: SpatialDockDisplay?
                if matches.count == 1 {
                    display = matches.first
                } else if matches.isEmpty, directOrders[id]?.contains(windowID) == true,
                          let insetDisplay = insetFullscreenDisplay(record, displays:displays, allowedDisplays:allowedDisplays),
                          reverseSpaces(windowID) == Set([id]) {
                    display = insetDisplay
                } else {
                    display = nil
                }
                guard let display else { continue }
                record.scopeDisplay = display.id
                record.scopeSpaceID = id
                if grouped[record.pid] == nil { order.append(record.pid) }
                grouped[record.pid,default:[]].append(record)
            }
        }
        return order.map { SpatialDockAppGroup(pid:$0,windows:grouped[$0] ?? []) }
    }

    /// The native Dock's explicit All Desktops binding is application-level
    /// evidence, independent of whether its windows are visible or minimized.
    static func globallyBoundPIDs(bindings: [String:String], bundleIDs: [pid_t:String]) -> Set<pid_t> {
        let global = Set(bindings.filter { $0.value == "AllSpaces" }.keys.map { $0.lowercased() })
        return Set(bundleIDs.compactMap { pid, bundle in global.contains(bundle.lowercased()) ? pid : nil })
    }

    static func explicitlyGlobal(_ app: NSRunningApplication) -> Bool {
        guard let bundle = app.bundleIdentifier,
              let bindings = CFPreferencesCopyAppValue("app-bindings" as CFString, "com.apple.spaces" as CFString) as? [String:String] else { return false }
        return globallyBoundPIDs(bindings:bindings,bundleIDs:[app.processIdentifier:bundle]).contains(app.processIdentifier)
    }

    /// A real standard-layer window with positive forward membership and
    /// reverse membership covering every distinct ordinary Space is global.
    /// Reverse-only Electron surfaces and unrelated sibling windows cannot
    /// create global availability. This is a tile-only projection, not a move.
    static func globalWindowIDs(desktops: [SpatialDockDesktopScope],
                                 records: [CGWindowID:SpatialDockWindow],
                                 ordinaryOrders: [UInt64:[CGWindowID]],
                                 reverseSpaces: (CGWindowID) -> Set<UInt64>?) -> Set<CGWindowID> {
        let ordinary = Set(desktops.flatMap(\.ordinaryIDs))
        guard ordinary.count > 1 else { return [] }
        guard ordinary.isSubset(of: Set(ordinaryOrders.keys)) else { return [] }
        var ids = Set(records.keys)
        for sid in ordinary { ids.formIntersection(ordinaryOrders[sid] ?? []) }
        return Set(ids.filter { id in
            guard let spaces = reverseSpaces(id), ordinary.isSubset(of: spaces) else { return false }
            return true
        })
    }

    /// Core projection: a WindowServer ID has exactly one current display
    /// owner. A single verified workspace wins over stale/proxy geometry. If
    /// the same window is present in multiple active workspace lists (shared
    /// Spaces or sticky windows), geometry only breaks that tie. Crucially,
    /// both visible windows AND supplemental running apps derive from this
    /// single assignment; no PID union can create a phantom dock entry.
    static func project(desktops:[SpatialDockDesktopScope],displays:[SpatialDockDisplay],
                        pids:Set<pid_t>,records:[CGWindowID:SpatialDockWindow],
                        workspaceOrders:[CGDirectDisplayID:[CGWindowID]],
                        previousOwners:[CGWindowID:CGDirectDisplayID]=[:],
                        fullscreenOrders:[UInt64:[CGWindowID]]=[:],
                        inactiveOrdinaryWindows:Set<CGWindowID>=[],globalPIDs:Set<pid_t>=[],globalWindowIDs:Set<CGWindowID>=[],
                        directFullscreenOrders:[UInt64:[CGWindowID]]?=nil,
                        fullscreenReverseSpaces:(CGWindowID)->Set<UInt64>?={_ in nil})->SpatialDockSpaceMembership {
        let ordinary=desktops.filter(\.isOrdinary)
        let ordinaryIDs=Set(ordinary.map(\.display))
        var candidates:[CGWindowID:Set<CGDirectDisplayID>]=[:]
        for (display,ids) in workspaceOrders where ordinaryIDs.contains(display) {
            for id in ids where records[id].map({pids.contains($0.pid)}) == true {
                candidates[id,default:[]].insert(display)
            }
        }
        var owners:[CGWindowID:CGDirectDisplayID]=[:]
        for (id,choices) in candidates {
            if choices.count==1 {owners[id]=choices.first;continue}
            guard let record=records[id] else{continue}
            // No overlap means no evidence to choose a physical display:
            // do not duplicate or guess from an arbitrary display index.
            owners[id]=SpatialDockPolicy.owner(of:record.bounds,displays:displays.filter{choices.contains($0.id)},previous:previousOwners[id])
        }
        var ordered:[CGDirectDisplayID:[CGWindowID]]=[:]
        var apps:[CGDirectDisplayID:[pid_t]]=[:]
        for desktop in ordinary {
            var seen=Set<CGWindowID>()
            let ids=(workspaceOrders[desktop.display] ?? []).filter{owners[$0]==desktop.display && seen.insert($0).inserted}
            ordered[desktop.display]=ids
            apps[desktop.display]=Set(ids.compactMap{records[$0]?.pid}).union(globalPIDs.intersection(pids)).sorted()
        }
        let ordinaryWindows = inactiveOrdinaryWindows.union(workspaceOrders.filter {
            ordinaryIDs.contains($0.key)
        }.values.flatMap { $0 })
        let fullscreenGroups = projectFullscreen(desktops:desktops,displays:displays,pids:pids,records:records,
                                                 workspaceOrders:fullscreenOrders,ordinaryWindows:ordinaryWindows,
                                                 directOrders:directFullscreenOrders ?? fullscreenOrders,reverseSpaces:fullscreenReverseSpaces)
        if desktops.count==1,let one=ordinary.first,one.ordinaryCount==1 {
            // Suppress only synthetic duplicate app tiles. A PID with a real
            // ordinary window must keep that local group alongside fullscreen.
            let local = Set(ordinaryWindows.compactMap { records[$0]?.pid })
            let fullscreenOnly = Set(fullscreenGroups.map(\.pid)).subtracting(local)
            apps[one.display]=pids.subtracting(fullscreenOnly).sorted()
        }
        return SpatialDockSpaceMembership(desktops:desktops,apps:apps,windowIDsByDisplay:ordered.mapValues(Set.init),
            windowOrderByDisplay:ordered,windowOwners:owners,windowPIDs:records.mapValues(\.pid),fullscreenGroups:fullscreenGroups,globalPIDs:globalPIDs.intersection(pids),globalWindowIDs:globalWindowIDs)
    }

    static func membership(displays:[SpatialDockDisplay],pids:Set<pid_t>,metadata:WindowMetadata?=nil,
                           knownTopology:[SpatialDockDesktopScope]?=nil,previousOwners:[CGWindowID:CGDirectDisplayID]=[:],
                           includeFullscreen: Bool = false) -> SpatialDockSpaceMembership? {
        guard let desktops=knownTopology ?? topology(displays:displays) else{return nil}
        let ordinary=desktops.filter(\.isOrdinary)
        let fullscreenSpaces = includeFullscreen ? Set(desktops.flatMap(\.fullscreenIDs)) : []
        if ordinary.isEmpty && fullscreenSpaces.isEmpty {
            guard topology(displays:displays)==desktops else{return nil}
            return project(desktops:desktops,displays:displays,pids:pids,records:[:],workspaceOrders:[:])
        }
        var ordered:[CGDirectDisplayID:[CGWindowID]]=[:],bySpace:[UInt64:[CGWindowID]]=[:]
        for scope in ordinary {
            guard let windows=bySpace[scope.currentID] ?? workspaceWindowOrder(spaceID:scope.currentID) else{break}
            bySpace[scope.currentID]=windows;ordered[scope.display]=windows
        }
        if ordered.count == ordinary.count,let metadata=metadata ?? windowMetadata(regularPIDs:pids) {
            // Only background snapshots request the extra inventory. Queries
            // are read-only and share the snapshot's already fetched metadata.
            // If any supplemental query fails, keep the ordinary rail intact
            // and omit fullscreen targets rather than publishing partial proof.
            var fullscreenOrders: [UInt64:[CGWindowID]] = [:]
            var inactiveOrdinaryWindows = Set<CGWindowID>()
            var complete = true
            for id in fullscreenSpaces.sorted() {
                guard let windows = workspaceWindowOrder(spaceID:id) else { complete = false; break }
                fullscreenOrders[id] = windows
            }
            if complete && !fullscreenOrders.isEmpty {
                let inactive = Set(desktops.flatMap(\.ordinaryIDs)).subtracting(bySpace.keys)
                for id in inactive.sorted() {
                    guard let windows = workspaceWindowOrder(spaceID:id) else { complete = false; break }
                    inactiveOrdinaryWindows.formUnion(windows)
                    bySpace[id] = windows
                }
            }
            let directFullscreenOrders = fullscreenOrders
            if complete && !fullscreenOrders.isEmpty {
                let ordinaryWindows = inactiveOrdinaryWindows.union(ordered.values.flatMap { $0 })
                fullscreenOrders = mergingFullscreenAliases(desktops:desktops,displays:displays,records:metadata.records,
                    eligiblePIDs:pids,fullscreenOrders:fullscreenOrders,ordinaryWindows:ordinaryWindows,
                    reverseSpaces:{ spaces(for:[$0]) })
            }
            let bindings = CFPreferencesCopyAppValue("app-bindings" as CFString, "com.apple.spaces" as CFString) as? [String:String] ?? [:]
            let bundleIDs = Dictionary(uniqueKeysWithValues: NSWorkspace.shared.runningApplications.compactMap { app -> (pid_t,String)? in
                guard pids.contains(app.processIdentifier), !app.isTerminated, let bundle = app.bundleIdentifier else { return nil }
                return (app.processIdentifier,bundle)
            })
            let boundPIDs = globallyBoundPIDs(bindings:bindings,bundleIDs:bundleIDs)
            let allOrdinary = Set(desktops.flatMap(\.ordinaryIDs))
            if allOrdinary.count <= 16 {
                for sid in allOrdinary.subtracting(bySpace.keys) {
                    guard let windows=workspaceWindowOrder(spaceID:sid) else { break }
                    bySpace[sid] = windows
                }
            }
            let globalIDs = globalWindowIDs(desktops:desktops,records:metadata.records,
                ordinaryOrders:bySpace,reverseSpaces:{ spaces(for:[$0]) })
            let globalPIDs = boundPIDs.union(globalIDs.compactMap { metadata.records[$0]?.pid })
            let projection = project(desktops:desktops,displays:displays,pids:pids,records:metadata.records,workspaceOrders:ordered,
                           previousOwners:previousOwners,fullscreenOrders:complete ? fullscreenOrders : [:],
                           inactiveOrdinaryWindows:inactiveOrdinaryWindows,globalPIDs:globalPIDs,globalWindowIDs:globalIDs,
                           directFullscreenOrders:directFullscreenOrders,fullscreenReverseSpaces:{spaces(for:[$0])})
            guard topology(displays:displays)==desktops else{return nil}
            return projection
        }
        guard topology(displays:displays)==desktops else{return nil}
        // Compatibility: single ordinary desktop still shows all running
        // apps; elsewhere use only public on-screen evidence.
        let apps=desktops.count==1 && ordinary.first?.ordinaryCount==1 ? [ordinary[0].display:pids.sorted()]:[:]
        return SpatialDockSpaceMembership(desktops:desktops,apps:apps)
    }

    /// Explicit-click worker path. Read every known ordinary workspace order
    /// before resolving a source, and stop rather than infer no window from
    /// an incomplete inventory or changing Space topology.
    static func ordinaryInventory(displays: [SpatialDockDisplay], pid: pid_t) -> SpatialDockOrdinaryInventory? {
        guard pid > 0, let desktops = topology(displays:displays) else { return nil }
        let fullscreen = Set(desktops.flatMap(\.fullscreenIDs))
        let ordinary = Set(desktops.flatMap(\.ordinaryIDs)).subtracting(fullscreen)
        guard !ordinary.isEmpty else { return nil }
        var orders: [UInt64:[CGWindowID]] = [:]
        for id in ordinary.sorted() {
            guard let order = workspaceWindowOrder(spaceID:id) else { return nil }
            orders[id] = order
        }
        guard let metadata = windowMetadata(regularPIDs:[pid]), topology(displays:displays) == desktops else { return nil }
        // Read the system preference only for this explicit-click inventory;
        // no preference writes, polling or Stage Manager toggling.
        let stageManagerEnabled = (CFPreferencesCopyAppValue("GloballyEnabled" as CFString,
                                     "com.apple.WindowManager" as CFString) as? NSNumber)?.boolValue == true
        return SpatialDockOrdinaryInventory(desktops:desktops,orders:orders,records:metadata.records,displays:displays,
                                            stageManagerEnabled:stageManagerEnabled)
    }

    /// An explicit dynamic app icon may reopen only if all real workspace
    /// windows of that process are confined to this scope. Global pinned app
    /// actions use the separate (user-intentional cross-Space) route.
    static func permitsAppReopen(pid:pid_t,display:CGDirectDisplayID,scope:SpatialDockSpaceMembership,
                                 displays:[SpatialDockDisplay])->Bool {
        guard let desktop=scope.desktops.first(where:{$0.display==display}),desktop.isOrdinary else{return false}
        if scope.desktops.count==1,desktop.ordinaryCount==1 {return true}
        guard let assigned=scope.assignedIDs(pid:pid,display:display),!assigned.isEmpty,
              let metadata=windowMetadata(regularPIDs:[pid]) else{return false}
        let knownSpaces=Set(scope.desktops.flatMap(\.allSpaceIDs))
        guard knownSpaces.contains(desktop.currentID) else{return false}
        for sid in knownSpaces {
            guard let order=workspaceWindowOrder(spaceID:sid) else{return false}
            let ids=Set(order.filter{metadata.records[$0]?.pid==pid})
            if sid != desktop.currentID,!ids.isEmpty{return false}
            if sid == desktop.currentID,!ids.isSubset(of:assigned){return false}
        }
        return topology(displays:displays)==scope.desktops
    }
}
