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
    var isOrdinary: Bool { currentType == 0 }
}

struct SpatialDockSpaceMembership: Equatable, Sendable {
    let desktops: [SpatialDockDesktopScope]
    let apps: [CGDirectDisplayID: [pid_t]]
    var windowIDsByDisplay: [CGDirectDisplayID:Set<CGWindowID>]? = nil
    var windowOrderByDisplay:[CGDirectDisplayID:[CGWindowID]]? = nil
    var windowOwners:[CGWindowID:CGDirectDisplayID]? = nil
    var windowPIDs:[CGWindowID:pid_t] = [:]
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
            result.append(SpatialDockDesktopScope(display:display.id,currentID:currentID,currentType:type,ordinaryCount:ordinaryIDs.count,ordinaryIDs:ordinaryIDs,allSpaceIDs:spaces.compactMap{($0["ManagedSpaceID"] as? NSNumber)?.uint64Value}))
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

    /// Core projection: a WindowServer ID has exactly one current display
    /// owner. A single verified workspace wins over stale/proxy geometry. If
    /// the same window is present in multiple active workspace lists (shared
    /// Spaces or sticky windows), geometry only breaks that tie. Crucially,
    /// both visible windows AND supplemental running apps derive from this
    /// single assignment; no PID union can create a phantom dock entry.
    static func project(desktops:[SpatialDockDesktopScope],displays:[SpatialDockDisplay],
                        pids:Set<pid_t>,records:[CGWindowID:SpatialDockWindow],
                        workspaceOrders:[CGDirectDisplayID:[CGWindowID]],
                        previousOwners:[CGWindowID:CGDirectDisplayID]=[:])->SpatialDockSpaceMembership {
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
            apps[desktop.display]=Set(ids.compactMap{records[$0]?.pid}).sorted()
        }
        if desktops.count==1,let one=ordinary.first,one.ordinaryCount==1 {apps[one.display]=pids.sorted()}
        return SpatialDockSpaceMembership(desktops:desktops,apps:apps,windowIDsByDisplay:ordered.mapValues(Set.init),
            windowOrderByDisplay:ordered,windowOwners:owners,windowPIDs:records.mapValues(\.pid))
    }

    static func membership(displays:[SpatialDockDisplay],pids:Set<pid_t>,metadata:WindowMetadata?=nil,
                           knownTopology:[SpatialDockDesktopScope]?=nil,previousOwners:[CGWindowID:CGDirectDisplayID]=[:]) -> SpatialDockSpaceMembership? {
        guard let desktops=knownTopology ?? topology(displays:displays) else{return nil}
        let ordinary=desktops.filter(\.isOrdinary)
        if ordinary.isEmpty {
            guard topology(displays:displays)==desktops else{return nil}
            return project(desktops:desktops,displays:displays,pids:pids,records:[:],workspaceOrders:[:])
        }
        var ordered:[CGDirectDisplayID:[CGWindowID]]=[:],bySpace:[UInt64:[CGWindowID]]=[:]
        for scope in ordinary {
            guard let windows=bySpace[scope.currentID] ?? workspaceWindowOrder(spaceID:scope.currentID) else{break}
            bySpace[scope.currentID]=windows;ordered[scope.display]=windows
        }
        if ordered.count == ordinary.count,let metadata=metadata ?? windowMetadata(regularPIDs:pids) {
            guard topology(displays:displays)==desktops else{return nil}
            return project(desktops:desktops,displays:displays,pids:pids,records:metadata.records,workspaceOrders:ordered,previousOwners:previousOwners)
        }
        guard topology(displays:displays)==desktops else{return nil}
        // Compatibility: single ordinary desktop still shows all running
        // apps; elsewhere use only public on-screen evidence.
        let apps=desktops.count==1 && ordinary.first?.ordinaryCount==1 ? [ordinary[0].display:pids.sorted()]:[:]
        return SpatialDockSpaceMembership(desktops:desktops,apps:apps)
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
