import AppKit
import CoreGraphics
import ApplicationServices
import Darwin

/// Some system applications (notably Finder) do not expose launchDate.
/// The kernel start stamp remains a PID-reuse guard, rather than treating nil
/// as a permanently invalid app or accepting a recycled PID.
enum SpatialDockProcessIdentity: Equatable, Sendable {
    case launch(Date)
    case kernelStart(seconds: UInt64, microseconds: UInt64)

    static func read(_ app: NSRunningApplication) -> Self? {
        guard !app.isTerminated else { return nil }
        if let date = app.launchDate { return .launch(date) }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(app.processIdentifier, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_start_tvsec > 0 else { return nil }
        return .kernelStart(seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec)
    }
}

/// Optional system compatibility bridge. Stage Manager changes the CG frame
/// of a window into its thumbnail frame but preserves its ID. Lookup only on
/// explicit interaction, never poll this private symbol. If absent, the public
/// geometry path is used. No SkyLight, injected events, or SIP changes.
enum SpatialDockAXWindowID {
    private typealias Bridge = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let bridge: Bridge? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: Bridge.self)
    }()
    static func read(_ element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard let bridge, bridge(element, &id) == .success, id != 0 else { return nil }
        return id
    }
}

struct SpatialDockWindowChoice: Sendable {
    let window: SpatialDockWindow
    let title: String
    let isFocused: Bool
    init(window: SpatialDockWindow, title: String, isFocused: Bool = false) {
        self.window = window
        self.title = title
        self.isFocused = isFocused
    }
}

/// One shared Quartz enumeration for all screens, no screen capture. AX is
/// contacted only after intentional tile interaction or for our own minimized
/// windows. Native Dock settings, private interfaces and other apps' data are
/// never written. Foreign AX handles stay on this serial utility queue.
final class SpatialDockWindowIndex: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.FinderX.spatialDock.windows", qos: .utility)
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var interaction: UInt64 = 0
    private struct Parked {
        let window: SpatialDockWindow
        let handle: AXUIElement
        let identity: SpatialDockProcessIdentity
        let acceptedAt: TimeInterval
        var verifiedAt: TimeInterval
        var confirmed = false
    }
    private var parked: [CGWindowID: Parked] = [:]
    private struct FullscreenCacheEntry {
        let window: SpatialDockWindow
        let launch: SpatialDockProcessIdentity?
        let evidence: SpatialDockFullscreenEvidence
        let expires: TimeInterval
    }
    private var fullscreenCache: [CGWindowID: FullscreenCacheEntry] = [:]

    func invalidate(preserveScopedParked:Bool=false) {
        lock.lock(); generation &+= 1; interaction &+= 1; lock.unlock()
        queue.async { [self] in
            if preserveScopedParked {
                // A confirmed minimized window retains its origin Space.
                // Never reuse a geometry-only or unconfirmed handle across
                // a Space change, but keep verified records for the return.
                parked=parked.filter{$0.value.confirmed && $0.value.window.scopeSpaceID != nil && $0.value.window.scopeDisplay != nil}
            } else {parked.removeAll()}
            fullscreenCache.removeAll()
        }
    }

    func beginInteraction() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        interaction &+= 1
        return interaction
    }

    func isInteractionCurrent(_ token: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }; return interaction == token
    }

    private func epoch() -> UInt64 { lock.lock(); defer { lock.unlock() }; return generation }
    private func isCurrent(_ token: UInt64) -> Bool { epoch() == token }

    static func currentWindows(regularPIDs: Set<pid_t>) -> [SpatialDockWindow]? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        return info.compactMap { entry in
            guard let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, regularPIDs.contains(pid),
                  entry[kCGWindowLayer as String] as? Int == 0,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let rect = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: rect as CFDictionary),
                  bounds.width >= 64, bounds.height >= 48 else { return nil }
            return SpatialDockWindow(id: id, pid: pid, bounds: bounds)
        }
    }

    func snapshot(regularPIDs: Set<pid_t>, displays: [SpatialDockDisplay], previousOwners:[CGWindowID:CGDirectDisplayID]=[:], completion: @escaping @MainActor @Sendable (SpatialDockSnapshot?) -> Void) {
        let token = epoch()
        queue.async { [self] in
            guard isCurrent(token) else{DispatchQueue.main.async{completion(nil)};return}
            let topology=SpatialDockSpaceScope.topology(displays:displays)
            let needsMetadata=topology.map { scopes in
                scopes.contains(where:\.isOrdinary)
            } ?? false
            let metadata=needsMetadata ? SpatialDockSpaceScope.windowMetadata(regularPIDs:regularPIDs):nil
            let scope=topology.flatMap{SpatialDockSpaceScope.membership(displays:displays,pids:regularPIDs,metadata:metadata,knownTopology:$0,previousOwners:previousOwners)}
            if scope == nil, topology != nil {
                DispatchQueue.main.async {completion(nil)};return
            }
            var windows:[SpatialDockWindow]
            if scope?.blocked.count==displays.count {windows=[]}
            else if let metadata,let orders=scope?.windowOrderByDisplay {
                // The workspace window list returns front-to-back IDs. Join
                // them to one metadata read (optionAll itself is NOT z-ordered).
                windows=displays.flatMap { display in
                    (orders[display.id] ?? []).compactMap { id in
                        guard var w=metadata.visible[id],scope?.windowOwners?[id]==display.id else{return nil}
                        w.scopeDisplay=display.id;w.scopeSpaceID=scope?.activeIDs[display.id]
                        return w
                    }
                }
            } else {
                guard let visible=Self.currentWindows(regularPIDs:regularPIDs) else{
                    DispatchQueue.main.async{completion(nil)};return
                }
                windows=visible
            }
            let visible = Set(windows.map(\.id))
            let now = ProcessInfo.processInfo.systemUptime
            let deadline = now + 0.2
            // Keep the ledger small; no scanning all applications for minimized
            // windows. A manually restored or closed entry is promptly forgotten.
            for id in Array(parked.keys) {
                guard var entry = parked[id] else { continue }
                guard regularPIDs.contains(entry.window.pid),
                      let app = NSRunningApplication(processIdentifier: entry.window.pid),
                      !app.isTerminated, SpatialDockProcessIdentity.read(app) == entry.identity else { parked.removeValue(forKey: id); continue }
                if let old=entry.window.scopeSpaceID,let display=entry.window.scopeDisplay {
                    if let owner=scope?.windowOwners?[id],owner != display {parked.removeValue(forKey:id);continue}
                    if let desktops=scope?.desktops,!desktops.contains(where:{$0.display==display && ($0.allSpaceIDs.contains(old) || $0.currentID==old)}) {
                        parked.removeValue(forKey:id);continue
                    }
                    // Do not poll foreign/minimized AX handles while their
                    // original Space is inactive. Reverify when returning.
                    guard scope?.activeIDs[display]==old else{continue}
                }
                // Native Genie can still report the window on screen for a short
                // period after AX accepts minimization. Don't lose its ledger.
                if ProcessInfo.processInfo.systemUptime < deadline {
                    switch DockWindowActionExecutor.minimizedState(entry.handle) {
                    case .minimized:
                        entry.verifiedAt = now; entry.confirmed = true; parked[id] = entry
                    case .visible:
                        if entry.confirmed || now - entry.acceptedAt > 0.9 { parked.removeValue(forKey: id); continue }
                    case .gone:
                        parked.removeValue(forKey: id); continue
                    case .unavailable:
                        if now - entry.verifiedAt > 6 { parked.removeValue(forKey: id); continue }
                    }
                }
                guard entry.confirmed, now - entry.verifiedAt <= 6,
                      let owner=SpatialDockPolicy.owner(of:entry.window,displays:displays),
                      scope?.permitsParked(entry.window,display:owner) ?? (entry.window.scopeSpaceID==nil) else {continue}
                // Stage Manager can retain the proxy in the CG visible list.
                // A confirmed AX minimized state is authoritative.
                if visible.contains(id) {windows.removeAll{$0.id==id}}
                var value = entry.window; value.minimized = true
                windows.append(value)
            }
            let blocked = scope?.blocked ?? fullscreenDisplays(windows: windows, displays: displays, token: token)
            let result = isCurrent(token) ? SpatialDockSnapshot(windows: windows, blockedDisplays: blocked,
                supplementalApps:scope?.apps ?? [:],activeSpaceIDs:scope?.activeIDs ?? [:], authoritativeSpace:scope?.windowIDsByDisplay != nil) : nil
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Inspect only display-filling candidates, on the existing serial AX
    /// queue. Treat the actual AXFullScreen property as evidence; dimensions
    /// alone cannot distinguish a maximized desktop window from a full-screen
    /// Space. Cache short-lived evidence until geometry/Space changes.
    private func fullscreenDisplays(windows: [SpatialDockWindow], displays: [SpatialDockDisplay],
                                    token: UInt64) -> Set<CGDirectDisplayID> {
        let now = ProcessInfo.processInfo.systemUptime
        let deadline = now + 0.35
        let visible = windows.filter { !$0.minimized }
        let candidates = visible.filter { w in
            displays.contains { SpatialDockPolicy.fullscreenCandidate(w.bounds, display: $0.bounds) }
        }
        let ids = Set(candidates.map(\.id))
        fullscreenCache = fullscreenCache.filter { ids.contains($0.key) && $0.value.expires > now }
        var blocked: Set<CGDirectDisplayID> = []
        for window in candidates {
            guard isCurrent(token) else { break }
            let launch = NSRunningApplication(processIdentifier: window.pid).flatMap(SpatialDockProcessIdentity.read)
            let evidence: SpatialDockFullscreenEvidence
            if let cached = fullscreenCache[window.id], cached.window == window, cached.launch == launch {
                evidence = cached.evidence
            } else if ProcessInfo.processInfo.systemUptime < deadline, AXIsProcessTrusted() {
                evidence = inspectFullscreen(window: window, candidates: visible.filter { $0.pid == window.pid },
                                             token: token, deadline: deadline)
                let ttl: TimeInterval = evidence == .unavailable ? 2 : 8
                fullscreenCache[window.id] = FullscreenCacheEntry(window: window, launch: launch, evidence: evidence, expires: now + ttl)
            } else { evidence = .unavailable }
            for display in displays where SpatialDockPolicy.blocksCompanion(bounds: window.bounds, display: display.bounds, evidence: evidence) {
                blocked.insert(display.id)
            }
        }
        return blocked
    }

    private func inspectFullscreen(window: SpatialDockWindow, candidates: [SpatialDockWindow],
                                   token: UInt64, deadline: TimeInterval) -> SpatialDockFullscreenEvidence {
        guard window.pid != getpid(), let handles = DockWindowActionExecutor.windows(of: DockWindowActionExecutor.makeAXApp(window.pid)),
              handles.count < 64 else { return .unavailable }
        var matched: AXUIElement?
        for handle in handles {
            guard isCurrent(token), ProcessInfo.processInfo.systemUptime < deadline else { return .unavailable }
            AXUIElementSetMessagingTimeout(handle, 0.09)
            guard DockWindowActionExecutor.isStandard(handle), DockWindowActionExecutor.minimizedState(handle) == .visible,
                  let frame = DockWindowActionExecutor.frame(of: handle),
                  SpatialDockPolicy.uniqueMatch(frame: frame, candidates: candidates)?.id == window.id else { continue }
            guard matched == nil else { return .unavailable }
            matched = handle
        }
        guard let matched, isCurrent(token), ProcessInfo.processInfo.systemUptime < deadline else { return .unavailable }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(matched, "AXFullScreen" as CFString, &value) == .success,
              let flag = value as? NSNumber else { return .unavailable }
        return flag.boolValue ? .fullscreen : .regular
    }

    /// Resolve using current public CG geometry and unique AX matches across
    /// *all* windows of the same process. Identical ambiguous frames fail closed.
    private func resolve(pid: pid_t, requested: [SpatialDockWindow], display: CGDirectDisplayID,
                         displays: [SpatialDockDisplay], expectedLaunch: SpatialDockProcessIdentity, token: UInt64)
        -> [(SpatialDockWindow, AXUIElement)] {
        guard pid != getpid(), isInteractionCurrent(token), AXIsProcessTrusted(),
              let live = Self.currentWindows(regularPIDs: [pid]),
              let running = NSRunningApplication(processIdentifier: pid), !running.isTerminated, SpatialDockProcessIdentity.read(running) == expectedLaunch else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.85
        let wanted=Dictionary(requested.map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
        let scope=SpatialDockSpaceScope.membership(displays:displays,pids:[pid],previousOwners:Dictionary(requested.compactMap{w in w.scopeDisplay.map{(w.id,$0)}},uniquingKeysWith:{a,_ in a}))
        let allowed=scope?.assignedIDs(pid:pid,display:display)
        var result: [(SpatialDockWindow, AXUIElement)] = []
        let local=live.compactMap { window -> SpatialDockWindow? in
            guard let prior=wanted[window.id] else{return nil}
            if let oldSpace=prior.scopeSpaceID,scope?.activeIDs[display] != oldSpace {return nil}
            if let allowed {
                guard allowed.contains(window.id) else{return nil}
                var verified=window;verified.scopeDisplay=display;verified.scopeSpaceID=scope?.activeIDs[display];return verified
            }
            guard prior.scopeSpaceID==nil,SpatialDockPolicy.owner(of:window.bounds,displays:displays,previous:display)==display else{return nil}
            return window
        }
        if !local.isEmpty, let handles = DockWindowActionExecutor.windows(of: DockWindowActionExecutor.makeAXApp(pid)) {
            var matches: [CGWindowID: [(SpatialDockWindow, AXUIElement)]] = [:]
            var complete = true
            for handle in handles {
                guard isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline else { complete = false; break }
                AXUIElementSetMessagingTimeout(handle, 0.12)
                guard DockWindowActionExecutor.isStandard(handle),
                      DockWindowActionExecutor.minimizedState(handle) == .visible else { continue }
                var ownerPID: pid_t = 0
                guard AXUIElementGetPid(handle, &ownerPID) == .success, ownerPID == pid else { continue }
                let bridged = SpatialDockAXWindowID.read(handle)
                let frame = bridged == nil ? DockWindowActionExecutor.frame(of: handle) : nil
                guard let matching = SpatialDockPolicy.windowMatch(id: bridged, frame: frame, candidates: live),
                      let verified=local.first(where: { $0.id == matching.id }) else { continue }
                matches[matching.id, default: []].append((verified, handle))
            }
            // If AX enumeration was truncated, unseen duplicates may still exist.
            if complete && handles.count < 64 {
                for item in local { if let one = matches[item.id], one.count == 1 { result.append(one[0]) } }
            }
        }
        if !local.isEmpty && result.isEmpty {
            DebugLog.info("SpatialDock", "resolveMiss pid=\(pid) wanted=\(wanted.count) live=\(live.count) local=\(local.count)")
        }
        for item in requested where item.minimized && isInteractionCurrent(token) {
            guard let entry = parked[item.id], entry.window.pid == pid, entry.identity == expectedLaunch,
                  SpatialDockPolicy.owner(of:entry.window,displays:displays,previous:display)==display,
                  scope?.permitsParked(entry.window,display:display) ?? (entry.window.scopeSpaceID==nil),
                  DockWindowActionExecutor.minimizedState(entry.handle) == .minimized else { continue }
            result.append((item, entry.handle))
        }
        return result
    }

    /// Read WindowServer scope once on the worker, then operate on native
    /// self-owned NSWindows on main. Do not perform synchronous metadata or
    /// AX calls on the animation thread.
    private func validatedOwnWindows(_ requested:[SpatialDockWindow],display:CGDirectDisplayID,displays:[SpatialDockDisplay],
                                    token:UInt64,completion:@escaping @MainActor @Sendable ([SpatialDockWindow])->Void) {
        queue.async { [self] in
            guard isInteractionCurrent(token) else{DispatchQueue.main.async{completion([])};return}
            let needsScope=requested.contains{$0.scopeSpaceID != nil}
            let scope=needsScope ? SpatialDockSpaceScope.membership(displays:displays,pids:[getpid()]):nil
            let allowed=scope?.assignedIDs(pid:getpid(),display:display)
            let verified=requested.filter{window in
                guard let expected=window.scopeSpaceID else{return true}
                guard scope?.activeIDs[display]==expected else{return false}
                return allowed?.contains(window.id)==true || (window.minimized && scope?.permitsParked(window,display:display)==true)
            }
            DispatchQueue.main.async {completion(self.isInteractionCurrent(token) ? verified:[])}
        }
    }

    func choices(group: SpatialDockAppGroup, display: CGDirectDisplayID, displays: [SpatialDockDisplay],
                 expectedLaunch: SpatialDockProcessIdentity, token: UInt64, completion: @escaping @MainActor @Sendable ([SpatialDockWindowChoice]) -> Void) {
        if group.pid == getpid() {
            validatedOwnWindows(group.windows,display:display,displays:displays,token:token){ verified in
                completion(verified.compactMap { item in
                    guard let window=NSApp.windows.first(where:{$0.windowNumber==Int(item.id)}) else{return nil}
                    return SpatialDockWindowChoice(
                        window:item,
                        title:window.title.isEmpty ? "Finder X" : window.title,
                        isFocused:!item.minimized && (window.isKeyWindow || window.isMainWindow)
                    )
                })
            }
            return
        }
        queue.async { [self] in
            let resolved = resolve(pid: group.pid, requested: group.windows, display: display, displays: displays, expectedLaunch: expectedLaunch, token: token)
            let deadline = ProcessInfo.processInfo.systemUptime + 0.45
            var focusedRef: CFTypeRef?
            if isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline {
                let axApp = DockWindowActionExecutor.makeAXApp(group.pid)
                AXUIElementSetMessagingTimeout(axApp, 0.08)
                _ = AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedRef)
            }
            let rows = resolved.enumerated().map { index, pair in
                let (item, handle) = pair
                let raw: String
                if isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline {
                    raw = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: handle)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                } else { raw = "" }
                let focused = !item.minimized && focusedRef.map { CFEqual($0, handle) } == true
                return SpatialDockWindowChoice(
                    window: item,
                    title: raw.isEmpty ? L("窗口", "Window") + " \(index + 1)" : String(raw.prefix(160)),
                    isFocused: focused
                )
            }
            DispatchQueue.main.async { completion(rows) }
        }
    }

    /// Repeat-click enhancement uses the same settings and native AX
    /// minimize capability rules as the system Dock. Scope is always exact;
    /// only windows belonging to this rail are eligible for minimization.
    func performEnhancedGroup(_ group:SpatialDockAppGroup, display:CGDirectDisplayID, displays:[SpatialDockDisplay],
                              behavior:DockClickBehavior, fallbackToHide:Bool, expected:SpatialDockProcessIdentity,
                              token:UInt64, completion:@escaping @MainActor @Sendable (Bool?)->Void) {
        if group.pid == getpid() {
            validatedOwnWindows(group.windows,display:display,displays:displays,token:token){ verified in
                guard self.isInteractionCurrent(token),NSApp.isActive else{completion(nil);return}
                let windows=verified.compactMap{item in NSApp.windows.first(where:{$0.windowNumber==Int(item.id)})}
                    .filter{!$0.styleMask.contains(.fullScreen) && $0.isVisible && !$0.isMiniaturized}
                guard windows.contains(where:{$0.isKeyWindow}) else{completion(nil);return}
                if behavior == .hideApplication {NSApp.hide(nil);completion(true);return}
                let capable=windows.filter{$0.styleMask.contains(.miniaturizable)}
                if capable.isEmpty, fallbackToHide,!windows.isEmpty {NSApp.hide(nil);completion(true);return}
                for window in capable.sorted(by:{!$0.isKeyWindow && $1.isKeyWindow}) {window.miniaturize(nil)}
                completion(!capable.isEmpty)
            }
            return
        }
        queue.async { [self] in
            let result=enhancedGroupNow(group,display:display,displays:displays,behavior:behavior,fallbackToHide:fallbackToHide,expected:expected,token:token)
            DispatchQueue.main.async {completion(result)}
        }
    }

    private func enhancedGroupNow(_ group:SpatialDockAppGroup,display:CGDirectDisplayID,displays:[SpatialDockDisplay],
                                  behavior:DockClickBehavior,fallbackToHide:Bool,expected:SpatialDockProcessIdentity,token:UInt64)->Bool? {
        guard group.pid != getpid(),isInteractionCurrent(token),
              let app=NSRunningApplication(processIdentifier:group.pid),SpatialDockProcessIdentity.read(app)==expected else{return false}
        let resolved=resolve(pid:group.pid,requested:group.windows,display:display,displays:displays,expectedLaunch:expected,token:token)
        guard isInteractionCurrent(token) else{return false}
        // Restore precisely the windows this service accepted, not every
        // minimized window belonging to the application on other desktops.
        let owned=resolved.filter{ $0.0.minimized && parked[$0.0.id] != nil }
        if behavior == .minimizeWindows,!owned.isEmpty {
            var restored:AXUIElement?
            for (item,handle) in owned where isInteractionCurrent(token) {
                if AXUIElementSetAttributeValue(handle,kAXMinimizedAttribute as CFString,kCFBooleanFalse) == .success {
                    parked.removeValue(forKey:item.id);restored=restored ?? handle
                }
            }
            if let restored {return focusWindow(restored,app:app,token:token)}
            return false
        }
        guard app.isActive,!app.isHidden else{return nil}
        let visible=resolved.filter{ !$0.0.minimized && DockWindowActionExecutor.minimizedState($0.1) == .visible }
        let axApp=DockWindowActionExecutor.makeAXApp(group.pid)
        var focused:CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp,kAXFocusedWindowAttribute as CFString,&focused) == .success,
              let focused, visible.contains(where:{CFEqual($0.1,focused)}) else{return nil}
        if behavior == .hideApplication {
            guard DockNativeWindowPolicy.permitsHide(bundleIdentifier:app.bundleIdentifier,explicitlyRequested:true,fallbackEnabled:false,allEligibleUnsupported:false),isInteractionCurrent(token) else{return false}
            return app.hide()
        }
        let ordered=visible.sorted{!CFEqual($0.1,focused) && CFEqual($1.1,focused)}
        var unsupported=0,accepted=false,allKnown=visible.count==group.windows.filter{!$0.minimized}.count
        var acceptedIDs:[CGWindowID]=[]
        let deadline=ProcessInfo.processInfo.systemUptime+0.7
        for (item,handle) in ordered {
            guard isInteractionCurrent(token),ProcessInfo.processInfo.systemUptime<deadline else{return accepted}
            var full:CFTypeRef?
            let fullResult=AXUIElementCopyAttributeValue(handle,"AXFullScreen" as CFString,&full)
            if fullResult == .success,(full as? NSNumber)?.boolValue == true {allKnown=false;continue}
            if fullResult != .success {allKnown=false}
            var settable=DarwinBoolean(false)
            let capability=AXUIElementIsAttributeSettable(handle,kAXMinimizedAttribute as CFString,&settable)
            if (capability == .success && !settable.boolValue) || capability == .attributeUnsupported || capability == .notImplemented {
                unsupported += 1;continue
            }
            guard capability == .success,settable.boolValue,isInteractionCurrent(token),
                  AXUIElementSetAttributeValue(handle,kAXMinimizedAttribute as CFString,kCFBooleanTrue) == .success else{allKnown=false;continue}
            if parked.count>=32,let oldest=parked.min(by:{$0.value.acceptedAt<$1.value.acceptedAt})?.key {parked.removeValue(forKey:oldest)}
            let now=ProcessInfo.processInfo.systemUptime
            parked[item.id]=Parked(window:item,handle:handle,identity:expected,acceptedAt:now,verifiedAt:now)
            acceptedIDs.append(item.id)
            accepted=true
        }
        if accepted {
            // AX may return success without changing the window (observed on
            // Stage Manager). Check real state, not just the setter result.
            let confirmationDeadline=ProcessInfo.processInfo.systemUptime+0.55
            var confirmed=Set<CGWindowID>()
            repeat {
                guard isInteractionCurrent(token) else{return !confirmed.isEmpty}
                for id in acceptedIDs where !confirmed.contains(id) {
                    guard var entry=parked[id] else{continue}
                    if DockWindowActionExecutor.minimizedState(entry.handle) == .minimized {
                        entry.confirmed=true;entry.verifiedAt=ProcessInfo.processInfo.systemUptime
                        parked[id]=entry;confirmed.insert(id)
                    }
                }
                if confirmed.count==acceptedIDs.count {break}
                usleep(35_000)
            } while ProcessInfo.processInfo.systemUptime<confirmationDeadline
            DebugLog.info("SpatialDock","groupMinimize pid=\(group.pid) accepted=\(acceptedIDs.count) confirmed=\(confirmed.count)")
            return !confirmed.isEmpty
        }
        // Hide fallback is only safe if all eligible windows are proven
        // unsupported and the app has no other Space/display membership.
        if !accepted,allKnown,unsupported>0,unsupported==visible.count,fallbackToHide,
           let scope=SpatialDockSpaceScope.membership(displays:displays,pids:[group.pid]),
           scope.desktops.count==1,scope.desktops.first?.ordinaryCount==1,
           DockNativeWindowPolicy.permitsHide(bundleIdentifier:app.bundleIdentifier,explicitlyRequested:false,fallbackEnabled:true,allEligibleUnsupported:true),
           isInteractionCurrent(token) {return app.hide()}
        return accepted
    }

    func perform(window: SpatialDockWindow, display: CGDirectDisplayID, displays: [SpatialDockDisplay],
                 toggleFocused: Bool, allowAppFallback: Bool = false, expectedLaunch: SpatialDockProcessIdentity, token: UInt64, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        if window.pid == getpid() {
            validatedOwnWindows([window],display:display,displays:displays,token:token){ verified in
                guard !verified.isEmpty,self.isInteractionCurrent(token),
                      let native=NSApp.windows.first(where:{$0.windowNumber==Int(window.id)}),
                      !native.styleMask.contains(.fullScreen) else{completion(false);return}
                if native.isMiniaturized {native.deminiaturize(nil)}
                else if toggleFocused, NSApp.isActive, native.isKeyWindow, native.styleMask.contains(.miniaturizable) {
                    native.miniaturize(nil);completion(true);return
                }
                NSApp.activate(ignoringOtherApps:true);native.makeKeyAndOrderFront(nil);completion(true)
            }
            return
        }
        queue.async { [self] in
            let success = performNow(window: window, display: display, displays: displays, toggleFocused: toggleFocused, allowAppFallback: allowAppFallback, expectedLaunch: expectedLaunch, token: token)
            DispatchQueue.main.async { completion(success) }
        }
    }

    private func performNow(window: SpatialDockWindow, display: CGDirectDisplayID, displays: [SpatialDockDisplay],
                            toggleFocused: Bool, allowAppFallback: Bool, expectedLaunch: SpatialDockProcessIdentity, token: UInt64) -> Bool {
        guard window.pid != getpid(), isInteractionCurrent(token), let app = NSRunningApplication(processIdentifier: window.pid),
              SpatialDockProcessIdentity.read(app) == expectedLaunch else { return false }
        guard let (item, handle) = resolve(pid: window.pid, requested: [window], display: display, displays: displays, expectedLaunch: expectedLaunch, token: token).first else {
            // Only an intentional APP-icon click may fall back. Never redirect an
            // explicit window-menu action or an app shared by different screens.
            guard allowAppFallback, !window.minimized, isInteractionCurrent(token),
                  SpatialDockProcessIdentity.read(app) == expectedLaunch,
                  let live=Self.currentWindows(regularPIDs:[window.pid]),
                  live.contains(where:{$0.id==window.id}) else{return false}
            if let scope=SpatialDockSpaceScope.membership(displays:displays,pids:[window.pid]) {
                if let oldSpace=window.scopeSpaceID,scope.activeIDs[display] != oldSpace {return false}
                if let ids=scope.assignedIDs(pid:window.pid,display:display),!ids.contains(window.id){return false}
                guard SpatialDockSpaceScope.permitsAppReopen(pid:window.pid,display:display,scope:scope,displays:displays) else{return false}
            } else {
                guard window.scopeSpaceID==nil,SpatialDockPolicy.canActivateAppFallback(clicked:window,display:display,displays:displays,live:live) else{return false}
            }
            DebugLog.info("SpatialDock", "appActivationFallback pid=\(window.pid) window=\(window.id)")
            return activateApp(app, token: token)
        }
        guard isInteractionCurrent(token), SpatialDockProcessIdentity.read(app) == expectedLaunch else { return false }
        var pid: pid_t = 0
        guard AXUIElementGetPid(handle, &pid) == .success, pid == item.pid else { return false }
        let state = DockWindowActionExecutor.minimizedState(handle)
        if state == .minimized {
            var settable = DarwinBoolean(false)
            guard AXUIElementIsAttributeSettable(handle, kAXMinimizedAttribute as CFString, &settable) == .success,
                  settable.boolValue, isInteractionCurrent(token),
                  AXUIElementSetAttributeValue(handle, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success else { return false }
            parked.removeValue(forKey: item.id)
            if isInteractionCurrent(token) {
                return focusWindow(handle, app: app, token: token)
            }
            return false
        }
        guard state == .visible, isInteractionCurrent(token) else { return false }
        if toggleFocused, app.isActive {
            var focused: CFTypeRef?
            let axApp = DockWindowActionExecutor.makeAXApp(item.pid)
            if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focused) == .success,
               let focused, CFEqual(focused, handle) {
                var fullScreen: CFTypeRef?
                let fullscreenResult = AXUIElementCopyAttributeValue(handle, "AXFullScreen" as CFString, &fullScreen)
                guard fullscreenResult != .success || (fullScreen as? NSNumber)?.boolValue != true else { return false }
                var settable = DarwinBoolean(false)
                guard AXUIElementIsAttributeSettable(handle, kAXMinimizedAttribute as CFString, &settable) == .success,
                      settable.boolValue, isInteractionCurrent(token),
                      AXUIElementSetAttributeValue(handle, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success else { return false }
                if parked.count >= 32, let oldest = parked.min(by: { $0.value.acceptedAt < $1.value.acceptedAt })?.key {
                    parked.removeValue(forKey: oldest)
                }
                let now = ProcessInfo.processInfo.systemUptime
                parked[item.id] = Parked(window: item, handle: handle, identity: expectedLaunch, acceptedAt: now, verifiedAt: now)
                return true
            }
        }
        guard isInteractionCurrent(token) else { return false }
        return focusWindow(handle, app: app, token: token)
    }

    /// User clicked a current-Space running app whose window is not in the
    /// on-screen list (e.g. Stage Manager, hidden, or externally minimized).
    /// Revalidate live Space membership, then prefer an exact AX target.
    func activateScopedApp(pid:pid_t,display:CGDirectDisplayID,displays:[SpatialDockDisplay],
                           expectedIdentity:SpatialDockProcessIdentity,token:UInt64,expectedSpace:UInt64?=nil,
                           completion:@escaping @MainActor @Sendable (Bool)->Void) {
        if pid == getpid() {
            queue.async { [self] in
                guard isInteractionCurrent(token),
                      let scope=SpatialDockSpaceScope.membership(displays:displays,pids:[pid]),
                      expectedSpace==nil || scope.activeIDs[display]==expectedSpace,
                      scope.apps[display]?.contains(pid)==true else{DispatchQueue.main.async{completion(false)};return}
                let ids=scope.assignedIDs(pid:pid,display:display)
                let single=scope.desktops.count==1 && scope.desktops.first?.ordinaryCount==1
                DispatchQueue.main.async {
                    guard self.isInteractionCurrent(token) else{completion(false);return}
                    let candidates=NSApp.windows.filter{!($0 is NSPanel) && !$0.styleMask.contains(.fullScreen) &&
                        (ids?.contains(CGWindowID($0.windowNumber)) == true || (single && $0.isMiniaturized))}
                    if let native=candidates.first(where:{$0.isMiniaturized}) ?? candidates.first(where:{$0.isVisible}) {
                        if native.isMiniaturized {native.deminiaturize(nil)}
                        NSApp.activate(ignoringOtherApps:true);native.makeKeyAndOrderFront(nil);completion(true)
                    } else if single,let delegate=AppDelegate.shared {
                        _=delegate.applicationShouldHandleReopen(NSApp,hasVisibleWindows:NSApp.windows.contains{$0.isVisible && !$0.isMiniaturized && !($0 is NSPanel)})
                        NSApp.activate(ignoringOtherApps:true);completion(true)
                    } else {completion(false)}
                }
            }
            return
        }
        queue.async { [self] in
            let success=activateScopedAppNow(pid:pid,display:display,displays:displays,expectedIdentity:expectedIdentity,token:token,expectedSpace:expectedSpace)
            DispatchQueue.main.async {completion(success)}
        }
    }

    private func activateScopedAppNow(pid:pid_t,display:CGDirectDisplayID,displays:[SpatialDockDisplay],
                                      expectedIdentity:SpatialDockProcessIdentity,token:UInt64,expectedSpace:UInt64?)->Bool {
        guard pid != getpid(),isInteractionCurrent(token),
              let app=NSRunningApplication(processIdentifier:pid),SpatialDockProcessIdentity.read(app)==expectedIdentity,
              let scope=SpatialDockSpaceScope.membership(displays:displays,pids:[pid]),
              expectedSpace==nil || scope.activeIDs[display]==expectedSpace,
              scope.apps[display]?.contains(pid)==true,
              let desktop=scope.desktops.first(where:{$0.display==display}),desktop.isOrdinary else{return false}
        let singleOrdinary = scope.desktops.count==1 && desktop.ordinaryCount==1
        let workspaceIDs=scope.assignedIDs(pid:pid,display:display)
        if AXIsProcessTrusted(),
           let ids=SpatialDockSpaceScope.windowIDs(regularPIDs:[pid])?[pid],
           let handles=DockWindowActionExecutor.windows(of:DockWindowActionExecutor.makeAXApp(pid)) {
            let idsSet=Set(ids)
            let start=ProcessInfo.processInfo.systemUptime
            for handle in handles {
                guard isInteractionCurrent(token),ProcessInfo.processInfo.systemUptime-start<0.55 else{break}
                AXUIElementSetMessagingTimeout(handle,0.12)
                guard DockWindowActionExecutor.isStandard(handle),
                      let id=SpatialDockAXWindowID.read(handle),idsSet.contains(id),
                      (workspaceIDs?.contains(id) ?? singleOrdinary) else{continue}
                if app.isHidden,isInteractionCurrent(token) {_=app.unhide()}
                let state=DockWindowActionExecutor.minimizedState(handle)
                if state == .minimized {
                    guard isInteractionCurrent(token),AXUIElementSetAttributeValue(handle,kAXMinimizedAttribute as CFString,kCFBooleanFalse) == .success else{continue}
                } else if state != .visible {continue}
                if isInteractionCurrent(token),SpatialDockProcessIdentity.read(app)==expectedIdentity,
                   focusWindow(handle,app:app,token:token) {return true}
                break
            }
        }
        // On a single screen, a click on the app icon is explicit app-level
        // intent. In multi-display mode avoid jumping to a different display.
        guard isInteractionCurrent(token),SpatialDockProcessIdentity.read(app)==expectedIdentity,
              SpatialDockSpaceScope.permitsAppReopen(pid:pid,display:display,scope:scope,displays:displays) else{return false}
        // Some regular apps have no windows. Native reopen, rather than mere
        // frontmost state, ensures clicking a windowless App does something.
        guard let url=app.bundleURL, isInteractionCurrent(token) else{return activateApp(app,token:token)}
        DispatchQueue.main.async {
            guard self.isInteractionCurrent(token),let running=NSRunningApplication(processIdentifier:pid),
                  SpatialDockProcessIdentity.read(running)==expectedIdentity else{return}
            NSWorkspace.shared.openApplication(at:url,configuration:NSWorkspace.OpenConfiguration()) {_,_ in}
        }
        return true
    }

    private func activateApp(_ app: NSRunningApplication, token: UInt64) -> Bool {
        guard app.processIdentifier != getpid(),isInteractionCurrent(token), !app.isTerminated else { return false }
        let axApp = DockWindowActionExecutor.makeAXApp(app.processIdentifier)
        _ = AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if !app.isActive, isInteractionCurrent(token) { _ = app.activate(options: []) }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.50
        repeat {
            if !isInteractionCurrent(token) { return false }
            if app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return true }
            usleep(25_000)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return false
    }

    /// Public Accessibility focus rather than copying Tungsten's private
    /// SkyLight make-key events. Explicitly select the main window and frontmost
    /// app, raise it, then confirm AppKit's actual focused-window state.
    private func focusWindow(_ handle: AXUIElement, app: NSRunningApplication, token: UInt64) -> Bool {
        guard app.processIdentifier != getpid(),isInteractionCurrent(token) else { return false }
        let axApp = DockWindowActionExecutor.makeAXApp(app.processIdentifier)
        _ = AXUIElementSetAttributeValue(handle, kAXMainAttribute as CFString, kCFBooleanTrue)
        guard isInteractionCurrent(token) else { return false }
        let frontmost = AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success
        if !app.isActive, isInteractionCurrent(token) { _ = app.activate(options: []) }
        guard isInteractionCurrent(token) else { return false }
        let raised = AXUIElementPerformAction(handle, kAXRaiseAction as CFString) == .success
        let deadline = ProcessInfo.processInfo.systemUptime + 0.55
        var active = false
        var focusedRead = false
        repeat {
            guard isInteractionCurrent(token) else { return false }
            active = app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
            if active {
                var focused: CFTypeRef?
                if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focused) == .success,
                   let focused {
                    focusedRead = true
                    if CFEqual(focused, handle) {
                        DebugLog.info("SpatialDock", "focusConfirmed pid=\(app.processIdentifier)")
                        return true
                    }
                }
            }
            usleep(25_000)
        } while ProcessInfo.processInfo.systemUptime < deadline
        // Some apps omit AXFocusedWindow despite successfully becoming active.
        // Do not claim the wrong sibling as a success when the focus was readable.
        let accepted = active && !focusedRead && raised
        DebugLog.info("SpatialDock", "focusResult pid=\(app.processIdentifier) active=\(active) raised=\(raised) frontmost=\(frontmost) focusedRead=\(focusedRead)")
        return accepted
    }
}
