import AppKit
import CoreGraphics
import ApplicationServices
import Darwin
import SpaceBridge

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

/// A single fresh enumeration feeds both unified visible-window filtering
/// and the rail model. AppKit documents runningApplications and
/// NSRunningApplication's properties as thread-safe; no AppKit view or image
/// is constructed here. Never cache process membership across probes.
struct SpatialDockApplicationInventory: Sendable {
    let applications: [SpatialDockAppDescriptor]
    let identities: [pid_t: SpatialDockProcessIdentity]
    var pids: Set<pid_t> { Set(applications.map(\.pid)) }

    static func read(fallbackTitle: String) -> Self {
        let active = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && $0.activationPolicy == .regular }
        let descriptors = active.map {
            SpatialDockAppDescriptor(pid:$0.processIdentifier,path:$0.bundleURL?.standardizedFileURL.path,title:$0.localizedName ?? fallbackTitle,bundleID:$0.bundleIdentifier)
        }
        var identities: [pid_t: SpatialDockProcessIdentity] = [:]
        for app in active { identities[app.processIdentifier] = SpatialDockProcessIdentity.read(app) }
        return Self(applications:descriptors,identities:identities)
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

/// Same app, same accepted destination and same operation mode is one
/// intent until its terminal callback. A different target or actual Space
/// change still supersedes it immediately.
struct SpatialDockPinnedInteractionKey: Equatable, Sendable {
    let pid: pid_t
    let identity: SpatialDockProcessIdentity
    let display: CGDirectDisplayID
    let space: UInt64
    let moveMode: SpatialDockAppMoveMode?
}

enum SpatialDockPinnedHereResult: Sendable, Equatable {
    case focused, movedHere, createdHere, fullscreenOnly, moveUnavailable, unavailable, contextChanged, notCreatedHere
}

/// Fast initial probes are scoped to an explicit move; back off after the
/// first quarter second. An exact focus attempt chooses just one sequence.
enum SpatialDockPinnedMotionPolicy {
    enum ExactFocusPlan: Equatable { case alreadyFocused, raiseOnly, selectThenActivate }
    static func probeDelay(elapsed: TimeInterval) -> TimeInterval {
        elapsed < 0.25 ? 0.025 : 0.10
    }
    static func shouldTrySingleActivation(elapsed: TimeInterval, attempted: Bool, hasExactHandle: Bool) -> Bool {
        !attempted && !hasExactHandle && elapsed >= 0.10
    }
    static func exactFocusPlan(active: Bool, focused: Bool) -> ExactFocusPlan {
        if active { return focused ? .alreadyFocused : .raiseOnly }
        return .selectThenActivate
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

    var menuDisplayTitle: String {
        window.minimized ? "◆ " + title : title
    }
}

/// Monotonic timestamps from one probe, rather than treating waiting on
/// a queue or delivery to the main actor as WindowServer execution time.
struct SpatialDockProbeTiming: Sendable {
    let generation: UInt64
    let submitted: TimeInterval
    let workerStarted: TimeInterval
    var topology: TimeInterval?
    var metadata: TimeInterval?
    var membership: TimeInterval?
    var workerFinished: TimeInterval = 0
    var delivered: TimeInterval = 0
    var stale = false
    var metadataDetail: SpatialDockSpaceScope.MetadataTiming?
    var membershipDetail: SpatialDockSpaceScope.MembershipTiming?
    var preview:TimeInterval?
    var previewScheduled=false
    var previewProduced=false

    private func ms(_ duration: TimeInterval) -> Int { Int(max(0, duration) * 1000) }
    var queueMs: Int { ms(workerStarted - submitted) }
    var workerMs: Int { ms(workerFinished - workerStarted) }
    var deliveryMs: Int { ms(delivered - workerFinished) }
    var stages: String {
        func stage(_ value: TimeInterval?) -> String { value.map { String(ms($0)) } ?? "na" }
        let post = workerFinished - workerStarted - (topology ?? 0) - (metadata ?? 0) - (membership ?? 0)
        // Monotonic uptime stamps align a generation with the main-thread
        // watchdog and let traces reconstruct overlaps between probes.
        return "epoch=\(generation) submitUptimeMs=\(ms(submitted)) workerStartUptimeMs=\(ms(workerStarted)) workerEndUptimeMs=\(ms(workerFinished)) mainUptimeMs=\(ms(delivered)) queueMs=\(queueMs) workerMs=\(workerMs) topologyMs=\(stage(topology)) metadataMs=\(stage(metadata)) membershipMs=\(stage(membership)) postMs=\(ms(post)) deliveryMs=\(deliveryMs) stale=\(stale)" + (previewScheduled ? " previewScheduled=true previewParallelMs=\(stage(preview)) previewProduced=\(previewProduced)" : "") + (metadataDetail.map { " " + $0.stages } ?? "") + (membershipDetail.map { " " + $0.stages } ?? "")
    }
}

/// A native IPC has no hard cancellation deadline. Try once per epoch,
/// and cool down after a slow first wave instead of piling on calls.
struct SpatialDockPreviewAttemptPolicy {
    private var claimedEpoch:UInt64?
    private var backoffUntil:TimeInterval=0
    private var inFlight=false
    mutating func claim(epoch:UInt64,now:TimeInterval)->Bool {
        // An uninterruptible native call may outlive both its 50ms budget and
        // its Space epoch. Never queue a second speculative wave behind it.
        guard !inFlight,claimedEpoch != epoch,now>=backoffUntil else{return false}
        claimedEpoch=epoch
        inFlight=true
        return true
    }
    mutating func completed(elapsed:TimeInterval,now:TimeInterval) {
        inFlight=false
        if elapsed>=0.050 {backoffUntil=now+30}
    }
}

/// One shared Quartz enumeration for all screens, no screen capture. AX is
/// contacted only after intentional tile interaction or for our own minimized
/// windows. Explicit pin clicks may move one verified window through the
/// optional OS compatibility bridge. Native Dock settings and other apps’
/// content are never changed. Foreign AX handles stay on this serial utility queue.
final class SpatialDockWindowIndex: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.FinderX.spatialDock.windows", qos: .utility)
    // WindowServer-only transition reads must not wait behind a foreign AX
    // menu, focus request, minimize verification or another slow interaction.
    private let transitionQueue = DispatchQueue(label: "com.local.FinderX.spatialDock.transition", qos: .userInitiated)
    // The provisional wave is strictly optional: a native IPC that exceeds
    // its soft budget must never serialize the authoritative input gate.
    private let previewQueue = DispatchQueue(label: "com.local.FinderX.spatialDock.preview", qos: .utility)
    private let unifiedQueue = DispatchQueue(label: "com.local.FinderX.spatialDock.unified", qos: .userInitiated)
    // A tiny managed-Space identity read is independent even of a full
    // transition inventory. It never enumerates windows or contacts AX.
    private let spaceIdentityQueue = DispatchQueue(label: "com.local.FinderX.spatialDock.identity", qos: .utility)
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var previewAttemptPolicy=SpatialDockPreviewAttemptPolicy()
    private var interaction: UInt64 = 0
    private var pendingPinnedInteraction: SpatialDockPinnedInteractionKey?
    private struct Parked {
        let window: SpatialDockWindow
        let handle: AXUIElement
        let identity: SpatialDockProcessIdentity
        let acceptedAt: TimeInterval
        var verifiedAt: TimeInterval
        var confirmed = false
    }
    // AX handles stay on the serial interaction queue. Mirror only scope
    // coordinates under the epoch lock for the independent read-only path.
    private var parkedScopeMirror: [SpatialDockWindow] = []
    private var parked: [CGWindowID: Parked] = [:] {
        didSet {
            let scopes = parked.values.map(\.window)
            lock.lock()
            parkedScopeMirror = scopes
            lock.unlock()
        }
    }
    private struct FullscreenCacheEntry {
        let window: SpatialDockWindow
        let launch: SpatialDockProcessIdentity?
        let evidence: SpatialDockFullscreenEvidence
        let expires: TimeInterval
    }
    private var fullscreenCache: [CGWindowID: FullscreenCacheEntry] = [:]

    func invalidate(preserveScopedParked:Bool=false) {
        lock.lock(); generation &+= 1; interaction &+= 1; pendingPinnedInteraction=nil; lock.unlock()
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
        pendingPinnedInteraction = nil
        return interaction
    }

    /// Returns nil for a repeated click while the identical operation is
    /// still in flight. In particular, don't cancel an already accepted
    /// process assignment while its AX windows are re-registering.
    func beginPinnedInteraction(_ key: SpatialDockPinnedInteractionKey) -> UInt64? {
        lock.lock(); defer { lock.unlock() }
        guard pendingPinnedInteraction != key else { return nil }
        interaction &+= 1
        pendingPinnedInteraction = key
        return interaction
    }

    /// Native fallback belongs to the original click, but retires the
    /// enhancement's token so a late focus/move callback cannot open again.
    /// Retain the same key until LaunchServices has completed the fallback.
    func advancePinnedFallback(_ token: UInt64) -> UInt64? {
        lock.lock(); defer { lock.unlock() }
        guard interaction == token, pendingPinnedInteraction != nil else { return nil }
        interaction &+= 1
        return interaction
    }

    func finishPinnedInteraction(_ token: UInt64) {
        lock.lock(); defer { lock.unlock() }
        guard interaction == token else { return }
        pendingPinnedInteraction = nil
    }

    func isInteractionCurrent(_ token: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }; return interaction == token
    }

    private func epoch() -> UInt64 { lock.lock(); defer { lock.unlock() }; return generation }
    private func isCurrent(_ token: UInt64) -> Bool { epoch() == token }
    private func claimPreview(_ token:UInt64)->Bool {
        lock.lock();defer{lock.unlock()}
        guard generation==token else{return false}
        return previewAttemptPolicy.claim(epoch:token,now:ProcessInfo.processInfo.systemUptime)
    }

    private func recordPreviewDuration(_ elapsed:TimeInterval) {
        lock.lock();defer{lock.unlock()}
        // A synchronous API may stall past the soft budget. Don't repeatedly
        // pay that extra cost during a burst of native space transitions.
        previewAttemptPolicy.completed(elapsed:elapsed,now:ProcessInfo.processInfo.systemUptime)
    }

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

    /// A parked window proven to belong to an inactive Space cannot affect
    /// the new rail. The rest must be rechecked by the serial AX worker, but
    /// need not delay windows with independent WindowServer proof.
    static func deferredTransitionWindows(parked: [SpatialDockWindow],
                                          activeIDs: [CGDirectDisplayID: UInt64]) -> [SpatialDockWindow] {
        parked.filter { window in
            guard let display = window.scopeDisplay, let space = window.scopeSpaceID,
                  let current = activeIDs[display] else { return true }
            return current == space
        }
    }

    private func transitionParkedMirror(token: UInt64) -> [SpatialDockWindow]? {
        lock.lock(); defer { lock.unlock() }
        return generation == token ? parkedScopeMirror : nil
    }

    /// First wave: verified current-Space windows. Do not let a still-parked
    /// Stage Manager proxy appear as visible, and withhold a supplemental-only
    /// app when its only evidence is a deferred AX window. Other windows of
    /// that same app still appear immediately. The next normal snapshot
    /// restores verified minimized windows in one additional batch.
    static func transitionProjection(scope: SpatialDockSpaceMembership,
                                     metadata: SpatialDockSpaceScope.WindowMetadata?,
                                     displays: [SpatialDockDisplay],
                                     parked: [SpatialDockWindow]) -> SpatialDockSnapshot? {
        guard let orders = scope.windowOrderByDisplay, let owners = scope.windowOwners else { return nil }
        let deferred = deferredTransitionWindows(parked: parked, activeIDs: scope.activeIDs)
        let deferredIDs = Set(deferred.map(\.id))
        let deferredPIDs = Set(deferred.map(\.pid))
        var supplemental = scope.apps
        let windows = displays.flatMap { display in
            let order = (orders[display.id] ?? []).filter { !deferredIDs.contains($0) && owners[$0] == display.id }
            let verifiedPIDs = Set(order.compactMap { metadata?.records[$0]?.pid })
            if !deferredPIDs.isEmpty {
                supplemental[display.id] = (supplemental[display.id] ?? []).filter {
                    !deferredPIDs.contains($0) || verifiedPIDs.contains($0) || scope.globalPIDs.contains($0)
                }
            }
            return order.compactMap { id -> SpatialDockWindow? in
                guard var window = metadata?.visible[id] else { return nil }
                window.scopeDisplay = display.id
                window.scopeSpaceID = scope.activeIDs[display.id]
                return window
            }
        }
        return SpatialDockSnapshot(windows: windows, blockedDisplays: scope.blocked,
            supplementalApps: supplemental, activeSpaceIDs: scope.activeIDs, authoritativeSpace: true,
            desktopOrder: Dictionary(uniqueKeysWithValues: scope.desktops.map { ($0.display,$0.ordinaryIDs) }),
            fullscreenGroups: scope.fullscreenGroups,
            fullscreenDisplays: Set(scope.desktops.filter { $0.currentType == 4 }.map(\.display)),
            deferredWindowVerificationCount: deferred.count, globalPIDs: scope.globalPIDs,
            unlistedApps: scope.unlistedApps, unlistedEvidence:scope.unlistedEvidence,
            hoverWindowEvidence:.init(spacesByPID:scope.hoverWindowEvidence.spacesByPID,
                                      backgroundPIDs:scope.hoverWindowEvidence.backgroundPIDs.subtracting(deferredPIDs)))
    }

    /// The fast path already has exact membership. A second immediate full
    /// scan is needed only when AX verification was withheld or a new event
    /// arrived. Otherwise the normal periodic reconciliation remains enough.
    static func needsImmediateReconciliation(_ snapshot: SpatialDockSnapshot?, rescanQueued: Bool) -> Bool {
        rescanQueued || snapshot?.authoritativeSpace != true || (snapshot?.deferredWindowVerificationCount ?? 0) > 0
    }

    /// Coalesce visual work if the full sample has already finished before
    /// the main actor is able to service the provisional callback.
    private final class PreviewDeliveryGate: @unchecked Sendable {
        private let lock=NSLock()
        private var complete=false
        private var duration:TimeInterval?
        private var produced=false
        func finish()->(TimeInterval?,Bool) {
            lock.lock();defer{lock.unlock()}
            complete=true
            return (duration,produced)
        }
        func record(elapsed:TimeInterval,produced:Bool)->Bool {
            lock.lock();defer{lock.unlock()}
            guard !complete else{return false}
            duration=elapsed
            self.produced=produced
            return true
        }
        func allowsDelivery()->Bool {lock.lock();defer{lock.unlock()};return !complete}
    }

    static func provisionalProjection(scope:SpatialDockSpaceMembership,metadata:SpatialDockSpaceScope.WindowMetadata,
                                      displays:[SpatialDockDisplay],parked:[SpatialDockWindow],previous:SpatialDockSnapshot) -> SpatialDockSnapshot? {
        guard previous.authoritativeSpace,!previous.provisionalSpacePreview,previous.blockedDisplays.isEmpty,
              scope.blocked.isEmpty,previous.globalPIDs.isSubset(of:scope.globalPIDs),
              Set(previous.fullscreenGroups.map(\.pid)) == Set(scope.fullscreenGroups.map(\.pid)),
              let candidate=transitionProjection(scope:scope,metadata:metadata,displays:displays,parked:parked) else{return nil}
        guard candidate.desktopOrder==previous.desktopOrder,
              SpatialDockSpaceTransition.identityChanged(candidate.activeSpaceIDs,previous:previous.activeSpaceIDs) else{return nil}
        var result=candidate
        result.authoritativeSpace=false
        result.provisionalSpacePreview=true
        result.unlistedApps=[:]
        result.unlistedEvidence=nil
        return result
    }

    /// Read-only current Space membership, with the same forward window order,
    /// Quartz metadata and topology recheck as normal snapshots. No AX handles
    /// or mutable ledger access. Nil requests the existing conservative path.
    func transitionSnapshot(regularPIDs: Set<pid_t>, displays: [SpatialDockDisplay],
                            previousOwners: [CGWindowID: CGDirectDisplayID] = [:],
                            diagnostic: (@MainActor @Sendable (SpatialDockProbeTiming) -> Void)? = nil,
                            previewBase:SpatialDockSnapshot?=nil,
                            preview: (@MainActor @Sendable (SpatialDockSnapshot,TimeInterval) -> Void)?=nil,
                            completion: @escaping @MainActor @Sendable (SpatialDockSnapshot?) -> Void) {
        let token = epoch()
        let submitted = ProcessInfo.processInfo.systemUptime
        let previewGate=PreviewDeliveryGate()
        transitionQueue.async { [self] in
            let started = ProcessInfo.processInfo.systemUptime
            var timing = SpatialDockProbeTiming(generation: token, submitted: submitted, workerStarted: started)
            let result: SpatialDockSnapshot? = autoreleasepool {
                guard isCurrent(token) else { return nil }
                let topology = SpatialDockSpaceScope.topology(displays: displays)
                var stageStart = ProcessInfo.processInfo.systemUptime
                timing.topology = stageStart - started
                guard isCurrent(token), let topology else { return nil }
                if let previewBase,let preview,let hints=previewBase.unlistedEvidence,
                   topology.allSatisfy(\.isOrdinary),previewBase.blockedDisplays.isEmpty,
                   SpatialDockSpaceTransition.identityChanged(
                    Dictionary(uniqueKeysWithValues:topology.map{($0.display,$0.currentID)}),previous:previewBase.activeSpaceIDs),
                   Dictionary(uniqueKeysWithValues:topology.map{($0.display,$0.ordinaryIDs)})==previewBase.desktopOrder,
                   claimPreview(token) {
                    timing.previewScheduled=true
                    // No await, semaphore, or join between the speculative
                    // worker and the exact inventory. A late preview is
                    // discarded even if its native call eventually succeeds.
                    // Give the authoritative read a small head start; if it
                    // finishes within one frame, avoid the extra IPC entirely.
                    previewQueue.asyncAfter(deadline:.now()+0.012) { [self] in
                        let previewStarted=ProcessInfo.processInfo.systemUptime
                        var produced=false
                        defer {
                            let elapsed=ProcessInfo.processInfo.systemUptime-previewStarted
                            let eligible=previewGate.record(elapsed:elapsed,produced:produced)
                            recordPreviewDuration(elapsed)
                            if diagnostic != nil {
                                DebugLog.info("SpatialDock","spacePreviewProbe epoch=\(token) elapsedMs=\(Int(elapsed*1000)) produced=\(produced) beforeAuthority=\(eligible)")
                            }
                        }
                        let deadline=previewStarted+0.050
                        let shouldContinue={
                            self.isCurrent(token) && previewGate.allowsDelivery() && ProcessInfo.processInfo.systemUptime<deadline
                        }
                        guard shouldContinue() else{return}
                        if let (scope,metadata)=SpatialDockSpaceScope.previewMembership(displays:displays,pids:regularPIDs,
                            topology:topology,previousOwners:previousOwners,hints:hints,shouldContinue:shouldContinue),
                           shouldContinue(),let parked=transitionParkedMirror(token:token),
                           let sample=Self.provisionalProjection(scope:scope,metadata:metadata,displays:displays,parked:parked,previous:previewBase),
                           shouldContinue() {
                            produced=true
                            let previewObservedAt=ProcessInfo.processInfo.systemUptime
                            DispatchQueue.main.async { [self] in
                                guard isCurrent(token),previewGate.allowsDelivery() else{return}
                                preview(sample,previewObservedAt)
                            }
                        }
                    }
                }
                let needsMetadata = topology.contains { $0.isOrdinary || !$0.fullscreenIDs.isEmpty }
                let metadata = needsMetadata ? SpatialDockSpaceScope.windowMetadata(regularPIDs: regularPIDs, measureTiming: diagnostic != nil) : nil
                timing.metadataDetail = metadata?.timing
                let metadataAt = ProcessInfo.processInfo.systemUptime
                timing.metadata = metadataAt - stageStart
                stageStart = metadataAt
                guard isCurrent(token), !needsMetadata || metadata != nil else { return nil }
                let membershipDiagnostic = diagnostic != nil ? SpatialDockSpaceScope.MembershipDiagnostics() : nil
                let scope = SpatialDockSpaceScope.membership(displays: displays, pids: regularPIDs,
                    metadata: metadata, knownTopology: topology, previousOwners: previousOwners, includeFullscreen: true, diagnostics:membershipDiagnostic)
                timing.membershipDetail = membershipDiagnostic?.timing
                timing.membership = ProcessInfo.processInfo.systemUptime - stageStart
                guard let scope, let parked = transitionParkedMirror(token: token) else { return nil }
                return Self.transitionProjection(scope: scope, metadata: metadata, displays: displays, parked: parked)
            }
            let (previewDuration,previewProduced)=previewGate.finish()
            timing.preview=previewDuration
            timing.previewProduced=previewProduced
            timing.workerFinished = ProcessInfo.processInfo.systemUptime
            let workerTiming = timing
            DispatchQueue.main.async { [self] in
                var timing = workerTiming
                timing.delivered = ProcessInfo.processInfo.systemUptime
                timing.stale = !isCurrent(token)
                diagnostic?(timing)
                completion(isCurrent(token) ? result : nil)
            }
        }
    }

    /// Unified Dock is an app launcher, not a window-membership projection.
    /// Only native topology and on-screen geometry (for retreat) are needed.
    /// No per-Space forward/reverse enumeration or foreign AX on this path.
    static func unifiedTopologyProjection(_ topology:[SpatialDockDesktopScope],displays:[SpatialDockDisplay],
                                          visibleWindows:[SpatialDockWindow])->SpatialDockSnapshot? {
        guard !displays.isEmpty,topology.count==displays.count,
              Set(displays.map(\.id)).count==displays.count,
              Set(topology.map(\.display))==Set(displays.map(\.id)),
              topology.allSatisfy({$0.currentID != 0}) else{return nil}
        return SpatialDockSnapshot(windows:visibleWindows,blockedDisplays:Set(topology.filter{!$0.isOrdinary}.map(\.display)),
            activeSpaceIDs:Dictionary(uniqueKeysWithValues:topology.map{($0.display,$0.currentID)}),
            unifiedTopology:true,desktopOrder:Dictionary(uniqueKeysWithValues:topology.map{($0.display,$0.ordinaryIDs)}),
            fullscreenDisplays:Set(topology.filter{$0.currentType==4}.map(\.display)))
    }

    func unifiedSnapshot(regularPIDs:Set<pid_t>,displays:[SpatialDockDisplay],
                         diagnostic: (@MainActor @Sendable (SpatialDockUnifiedProbeTiming) -> Void)? = nil,
                         completion:@escaping @MainActor @Sendable (SpatialDockSnapshot?)->Void) {
        unifiedSnapshot(regularPIDs:regularPIDs, fallbackTitle:nil, displays:displays, diagnostic:diagnostic) { sample,_ in
            completion(sample)
        }
    }

    /// Production unified refresh takes a fresh inventory off-main rather
    /// than repeatedly querying LaunchServices on the render thread.
    func unifiedSnapshot(displays:[SpatialDockDisplay], fallbackTitle:String,
                         diagnostic: (@MainActor @Sendable (SpatialDockUnifiedProbeTiming) -> Void)? = nil,
                         completion:@escaping @MainActor @Sendable (SpatialDockSnapshot?, SpatialDockApplicationInventory?)->Void) {
        unifiedSnapshot(regularPIDs:nil, fallbackTitle:fallbackTitle, displays:displays, diagnostic:diagnostic, completion:completion)
    }

    private func unifiedSnapshot(regularPIDs:Set<pid_t>?, fallbackTitle:String?, displays:[SpatialDockDisplay],
                         diagnostic: (@MainActor @Sendable (SpatialDockUnifiedProbeTiming) -> Void)?,
                         completion:@escaping @MainActor @Sendable (SpatialDockSnapshot?, SpatialDockApplicationInventory?)->Void) {
        let token=epoch()
        let tracing = diagnostic != nil
        let submitted = tracing ? ProcessInfo.processInfo.systemUptime : 0
        // Independent from AX actions, the exact scoped inventory and preview.
        unifiedQueue.async { [self] in
            let started = tracing ? ProcessInfo.processInfo.systemUptime : 0
            var timing = SpatialDockUnifiedProbeTiming(epoch: token, submitted: submitted, workerStarted: started)
            // Both debug and normal modes use precisely the same native
            // queries, ordering and stale-epoch guards. No clocks when off.
            var inventory: SpatialDockApplicationInventory?
            let sample:SpatialDockSnapshot?=autoreleasepool {
                guard isCurrent(token) else { timing.result = "staleBeforeTopology"; return nil }
                if let fallbackTitle {
                    inventory = SpatialDockApplicationInventory.read(fallbackTitle:fallbackTitle)
                    if tracing { timing.applicationInventory = ProcessInfo.processInfo.systemUptime - started }
                }
                guard let regularPIDs = inventory?.pids ?? regularPIDs,
                      isCurrent(token) else { timing.result = "staleBeforeTopology"; return nil }
                let t0 = tracing ? ProcessInfo.processInfo.systemUptime : 0
                let topology = SpatialDockSpaceScope.topology(displays: displays)
                let t1 = tracing ? ProcessInfo.processInfo.systemUptime : 0
                if tracing { timing.topology = t1 - t0 }
                guard let topology else { timing.result = "topologyUnavailable"; return nil }
                let visible = Self.currentWindows(regularPIDs: regularPIDs)
                let t2 = tracing ? ProcessInfo.processInfo.systemUptime : 0
                if tracing { timing.visibleWindows = t2 - t1 }
                guard let visible else { timing.result = "windowsUnavailable"; return nil }
                guard isCurrent(token) else { timing.result = "staleBeforeVerify"; return nil }
                let verified = SpatialDockSpaceScope.topology(displays: displays)
                let t3 = tracing ? ProcessInfo.processInfo.systemUptime : 0
                if tracing { timing.verifyTopology = t3 - t2 }
                guard verified == topology else { timing.result = "topologyChanged"; return nil }
                let result = Self.unifiedTopologyProjection(topology, displays: displays, visibleWindows: visible)
                if tracing { timing.projection = ProcessInfo.processInfo.systemUptime - t3 }
                timing.result = result == nil ? "projectionUnavailable" : "ready"
                return result
            }
            let workerInventory = inventory
            if let diagnostic {
                timing.workerFinished = ProcessInfo.processInfo.systemUptime
                let workerTiming = timing
                DispatchQueue.main.async { [self] in
                    var delivered = workerTiming
                    delivered.delivered = ProcessInfo.processInfo.systemUptime
                    delivered.stale = !isCurrent(token)
                    diagnostic(delivered)
                    completion(delivered.stale ? nil : sample, delivered.stale ? nil : workerInventory)
                }
            } else {
                DispatchQueue.main.async {[self] in
                    let current = isCurrent(token)
                    completion(current ? sample:nil, current ? workerInventory:nil)
                }
            }
        }
    }

    func activeSpaceIdentity(displays: [SpatialDockDisplay],
                             completion: @escaping @MainActor @Sendable ([CGDirectDisplayID: UInt64]?, TimeInterval) -> Void) {
        spaceIdentityQueue.async {
            let result = autoreleasepool { SpatialDockSpaceScope.topology(displays: displays).map { scopes in
                Dictionary(uniqueKeysWithValues: scopes.map { ($0.display, $0.currentID) })
            } }
            let observedAt = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { completion(result, observedAt) }
        }
    }

    #if DEBUG
    /// A deterministic occupied AX queue for transition latency regression.
    /// This never runs during normal application execution.
    func holdUnifiedQueueForTesting(_ release: DispatchSemaphore, started: DispatchSemaphore) {
        unifiedQueue.async { started.signal(); _ = release.wait(timeout: .now() + 3) }
    }
    func holdInteractionQueueForTesting(_ release: DispatchSemaphore, started: DispatchSemaphore) {
        queue.async { started.signal(); _ = release.wait(timeout: .now() + 3) }
    }
    func holdPreviewQueueForTesting(_ release: DispatchSemaphore, started: DispatchSemaphore) {
        previewQueue.async { started.signal(); _ = release.wait(timeout: .now() + 3) }
    }
    #endif

    func snapshot(regularPIDs: Set<pid_t>, displays: [SpatialDockDisplay], previousOwners:[CGWindowID:CGDirectDisplayID]=[:],
                  diagnostic: (@MainActor @Sendable (SpatialDockProbeTiming) -> Void)? = nil,
                  completion: @escaping @MainActor @Sendable (SpatialDockSnapshot?) -> Void) {
        let token = epoch()
        let submitted = ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            let started = ProcessInfo.processInfo.systemUptime
            var timing = SpatialDockProbeTiming(generation: token, submitted: submitted, workerStarted: started)
            func deliver(_ result: SpatialDockSnapshot?) {
                timing.workerFinished = ProcessInfo.processInfo.systemUptime
                let workerTiming = timing
                DispatchQueue.main.async { [self] in
                    var timing = workerTiming
                    timing.delivered = ProcessInfo.processInfo.systemUptime
                    timing.stale = !isCurrent(token)
                    diagnostic?(timing)
                    completion(isCurrent(token) ? result : nil)
                }
            }
            guard isCurrent(token) else { deliver(nil); return }
            let topology=SpatialDockSpaceScope.topology(displays:displays)
            let topologyAt = ProcessInfo.processInfo.systemUptime
            timing.topology = topologyAt - started
            guard isCurrent(token) else { deliver(nil); return }
            let needsMetadata=topology.map { scopes in
                scopes.contains { $0.isOrdinary || !$0.fullscreenIDs.isEmpty }
            } ?? false
            let metadata=needsMetadata ? SpatialDockSpaceScope.windowMetadata(regularPIDs:regularPIDs,measureTiming:diagnostic != nil):nil
            timing.metadataDetail = metadata?.timing
            let metadataAt = ProcessInfo.processInfo.systemUptime
            timing.metadata = metadataAt - topologyAt
            guard isCurrent(token) else { deliver(nil); return }
            let membershipDiagnostic = diagnostic != nil ? SpatialDockSpaceScope.MembershipDiagnostics() : nil
            let scope=topology.flatMap{SpatialDockSpaceScope.membership(displays:displays,pids:regularPIDs,metadata:metadata,knownTopology:$0,previousOwners:previousOwners,includeFullscreen:true,diagnostics:membershipDiagnostic)}
            timing.membershipDetail=membershipDiagnostic?.timing
            timing.membership = ProcessInfo.processInfo.systemUptime - metadataAt
            if !isCurrent(token) || (scope == nil && topology != nil) {
                deliver(nil); return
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
                    deliver(nil);return
                }
                windows=visible
            }
            let visible = Set(windows.map(\.id))
            let now = ProcessInfo.processInfo.systemUptime
            let deadline = now + 0.2
            // Keep the ledger small; no scanning all applications for minimized
            // windows. A manually restored or closed entry is promptly forgotten.
            for id in Array(parked.keys) {
                guard isCurrent(token) else { deliver(nil); return }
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
            // AX verification may take hundreds of milliseconds after the
            // membership query. Never publish B after a native switch to C,
            // even if the public workspace notification has not arrived yet.
            guard isCurrent(token) else { deliver(nil); return }
            if let scope, SpatialDockSpaceScope.topology(displays: displays) != scope.desktops {
                deliver(nil); return
            }
            let result = isCurrent(token) ? SpatialDockSnapshot(windows: windows, blockedDisplays: blocked,
                supplementalApps:scope?.apps ?? [:],activeSpaceIDs:scope?.activeIDs ?? [:], authoritativeSpace:scope?.windowIDsByDisplay != nil,
                desktopOrder: Dictionary(uniqueKeysWithValues: (scope?.desktops ?? []).map { ($0.display, $0.ordinaryIDs) }),
                fullscreenGroups:scope?.fullscreenGroups ?? [],
                fullscreenDisplays: Set((scope?.desktops ?? []).filter { $0.currentType == 4 }.map(\.display)), globalPIDs: scope?.globalPIDs ?? [], unlistedApps: scope?.unlistedApps ?? [:], unlistedEvidence:scope?.unlistedEvidence, hoverWindowEvidence:scope?.hoverWindowEvidence ?? .init()) : nil
            deliver(result)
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

    /// Verify native fullscreen membership at the moment of an explicit
    /// action. These off-Space windows never enter the ordinary resolver.
    private func liveFullscreen(_ requested: [SpatialDockWindow], pid: pid_t, displays: [SpatialDockDisplay],
                                expected: SpatialDockProcessIdentity, token: UInt64) -> [SpatialDockWindow] {
        guard isInteractionCurrent(token), let app = NSRunningApplication(processIdentifier: pid),
              SpatialDockProcessIdentity.read(app) == expected,
              let scope = SpatialDockSpaceScope.membership(displays: displays, pids: [pid], includeFullscreen: true),
              let live = scope.fullscreenGroups.first(where: { $0.pid == pid }) else { return [] }
        return requested.compactMap { target in
            live.windows.first { SpatialDockPolicy.sameFullscreenTarget(target, $0) }
        }
    }

    private func resolveFullscreen(_ requested: [SpatialDockWindow], pid: pid_t, displays: [SpatialDockDisplay],
                                   expected: SpatialDockProcessIdentity, token: UInt64) -> [(SpatialDockWindow, AXUIElement)] {
        guard pid != getpid(), AXIsProcessTrusted() else { return [] }
        let live = liveFullscreen(requested, pid: pid, displays: displays, expected: expected, token: token)
        guard !live.isEmpty, isInteractionCurrent(token),
              let handles = DockWindowActionExecutor.windows(of: DockWindowActionExecutor.makeAXApp(pid)), handles.count < 64 else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.85
        var matches: [CGWindowID: [AXUIElement]] = [:]
        let wanted = Set(live.map(\.id))
        for handle in handles {
            guard isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline else { return [] }
            AXUIElementSetMessagingTimeout(handle, 0.12)
            var owner: pid_t = 0
            guard AXUIElementGetPid(handle, &owner) == .success, owner == pid,
                  let id = SpatialDockAXWindowID.read(handle), wanted.contains(id),
                  DockWindowActionExecutor.isStandard(handle) else { continue }
            var flag: CFTypeRef?
            guard AXUIElementCopyAttributeValue(handle, "AXFullScreen" as CFString, &flag) == .success,
                  (flag as? NSNumber)?.boolValue == true else { continue }
            matches[id, default: []].append(handle)
        }
        guard isInteractionCurrent(token),
              let app = NSRunningApplication(processIdentifier: pid), SpatialDockProcessIdentity.read(app) == expected else { return [] }
        return live.compactMap { window in
            guard let list = matches[window.id], list.count == 1, let handle = list.first else { return nil }
            return (window, handle)
        }
    }

    func fullscreenChoices(group: SpatialDockAppGroup, displays: [SpatialDockDisplay],
                           expectedLaunch: SpatialDockProcessIdentity, token: UInt64,
                           completion: @escaping @MainActor @Sendable ([SpatialDockWindowChoice]) -> Void) {
        queue.async { [self] in
            if group.pid == getpid() {
                let verified = liveFullscreen(group.windows, pid: group.pid, displays: displays, expected: expectedLaunch, token: token)
                DispatchQueue.main.async {
                    guard self.isInteractionCurrent(token) else { completion([]); return }
                    completion(verified.compactMap { item in
                        guard let window = NSApp.windows.first(where: { SpatialDockPolicy.windowID(for: $0.windowNumber) == item.id && $0.styleMask.contains(.fullScreen) }) else { return nil }
                        return SpatialDockWindowChoice(window: item, title: window.title.isEmpty ? "Finder X" : window.title, isFocused: window.isKeyWindow)
                    })
                }
                return
            }
            let resolved = resolveFullscreen(group.windows, pid: group.pid, displays: displays, expected: expectedLaunch, token: token)
            let deadline = ProcessInfo.processInfo.systemUptime + 0.4
            let rows = resolved.enumerated().map { i, item in
                let raw = isInteractionCurrent(token) && ProcessInfo.processInfo.systemUptime < deadline
                    ? DockWindowActionExecutor.copyString(kAXTitleAttribute, from: item.1)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : ""
                return SpatialDockWindowChoice(window: item.0, title: raw.isEmpty ? L("全屏窗口", "Fullscreen window") + " \(i + 1)" : String(raw.prefix(160)))
            }
            DispatchQueue.main.async { completion(rows) }
        }
    }

    func activateFullscreenWindow(_ window: SpatialDockWindow, displays: [SpatialDockDisplay],
                                  expectedLaunch: SpatialDockProcessIdentity, token: UInt64,
                                  completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        queue.async { [self] in
            if window.pid == getpid() {
                let verified = liveFullscreen([window], pid: window.pid, displays: displays, expected: expectedLaunch, token: token)
                DispatchQueue.main.async {
                    guard self.isInteractionCurrent(token), verified.count == 1,
                          let native = NSApp.windows.first(where: { SpatialDockPolicy.windowID(for: $0.windowNumber) == window.id && $0.styleMask.contains(.fullScreen) }) else { completion(false); return }
                    native.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)
                    completion(true)
                }
                return
            }
            guard let (_, handle) = resolveFullscreen([window], pid: window.pid, displays: displays, expected: expectedLaunch, token: token).first,
                  let app = NSRunningApplication(processIdentifier: window.pid), SpatialDockProcessIdentity.read(app) == expectedLaunch,
                  isInteractionCurrent(token) else { DispatchQueue.main.async { completion(false) }; return }
            // Select and raise the exact fullscreen window. Never issue a
            // global reopen, minimize, hide, or private Space-switch command.
            let main = AXUIElementSetAttributeValue(handle, kAXMainAttribute as CFString, kCFBooleanTrue) == .success
            var raised = false
            if isInteractionCurrent(token) { raised = AXUIElementPerformAction(handle, kAXRaiseAction as CFString) == .success }
            if isInteractionCurrent(token), (main || raised), !app.isActive { _ = app.activate(options: []) }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.8
            var confirmed = false
            if main || raised {
                repeat {
                    if let display = window.scopeDisplay, let space = window.scopeSpaceID,
                       SpatialDockSpaceScope.topology(displays: displays)?.contains(where: { $0.display == display && $0.currentID == space }) == true {
                        let axApp = DockWindowActionExecutor.makeAXApp(window.pid)
                        var focused: CFTypeRef?
                        if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focused) == .success,
                           let focused, CFEqual(focused, handle) { confirmed = true; break }
                    }
                    if !isInteractionCurrent(token) { break }
                    usleep(40_000)
                } while ProcessInfo.processInfo.systemUptime < deadline
            }
            let success = confirmed
            DispatchQueue.main.async { completion(success) }
        }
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
        let submitted=ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            let started=ProcessInfo.processInfo.systemUptime
            let resolved = resolve(pid: group.pid, requested: group.windows, display: display, displays: displays, expectedLaunch: expectedLaunch, token: token)
            let resolvedAt=ProcessInfo.processInfo.systemUptime
            let deadline = resolvedAt + 0.45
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
            let finished=ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async {
                let delivered=ProcessInfo.processInfo.systemUptime
                DebugLog.info("SpatialDock","menuWindowChoices pid=\(group.pid) queueMs=\(Int((started-submitted)*1000)) resolveMs=\(Int((resolvedAt-started)*1000)) titlesMs=\(Int((finished-resolvedAt)*1000)) deliveryMs=\(Int((delivered-finished)*1000)) rows=\(rows.count)")
                completion(rows)
            }
        }
    }

    /// Enumerates all currently open standard windows of a running app (across Spaces/displays)
    /// for the Dock right-click menu, matching native macOS Dock behavior.
    func allWindowChoices(pid: pid_t, displays: [SpatialDockDisplay],
                          expectedLaunch: SpatialDockProcessIdentity, token: UInt64,
                          completion: @escaping @MainActor @Sendable ([SpatialDockWindowChoice]) -> Void) {
        if pid == getpid() {
            DispatchQueue.main.async {
                guard self.isInteractionCurrent(token) else { completion([]); return }
                let rows: [SpatialDockWindowChoice] = NSApp.windows.compactMap { window in
                    guard !(window is NSPanel), window.styleMask.contains(.titled),
                          window.isVisible || window.isMiniaturized || window.styleMask.contains(.fullScreen) else { return nil }
                    let wid = SpatialDockPolicy.windowID(for: window.windowNumber) ?? 0
                    var item = SpatialDockWindow(id: wid, pid: pid, bounds: window.frame)
                    item.minimized = window.isMiniaturized
                    return SpatialDockWindowChoice(
                        window: item,
                        title: window.title.isEmpty ? "Finder X" : window.title,
                        isFocused: !window.isMiniaturized && (window.isKeyWindow || window.isMainWindow)
                    )
                }
                completion(rows)
            }
            return
        }
        let submitted = ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            let started = ProcessInfo.processInfo.systemUptime
            guard isInteractionCurrent(token),
                  let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
                  SpatialDockProcessIdentity.read(app) == expectedLaunch else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.45
            var rows: [SpatialDockWindowChoice] = []
            var seenIDs: Set<CGWindowID> = []
            if AXIsProcessTrusted() {
                let axApp = DockWindowActionExecutor.makeAXApp(pid)
                AXUIElementSetMessagingTimeout(axApp, 0.08)
                var focusedRef: CFTypeRef?
                _ = AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedRef)
                if let handles = DockWindowActionExecutor.windows(of: axApp) {
                    for handle in handles.prefix(64) {
                        guard isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline else { break }
                        AXUIElementSetMessagingTimeout(handle, 0.09)
                        var ownerPID: pid_t = 0
                        guard AXUIElementGetPid(handle, &ownerPID) == .success, ownerPID == pid,
                              DockWindowActionExecutor.isStandard(handle) else { continue }
                        let state = DockWindowActionExecutor.minimizedState(handle)
                        guard state != .gone else { continue }
                        let wid = SpatialDockAXWindowID.read(handle) ?? 0
                        if wid != 0 && !seenIDs.insert(wid).inserted { continue }
                        let raw = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: handle)?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let title = raw.isEmpty ? L("窗口", "Window") + " \(rows.count + 1)" : String(raw.prefix(160))
                        let frame = DockWindowActionExecutor.frame(of: handle) ?? .zero
                        var item = SpatialDockWindow(id: wid, pid: pid, bounds: frame)
                        item.minimized = (state == .minimized)
                        let isFocused = !item.minimized && focusedRef.map { CFEqual($0, handle) } == true
                        rows.append(SpatialDockWindowChoice(window: item, title: title, isFocused: isFocused))
                    }
                }
            }
            if rows.isEmpty && isInteractionCurrent(token),
               let visible = SpatialDockSpaceScope.windowMetadata(regularPIDs: [pid])?.visible.values {
                let sorted = visible.sorted { $0.id < $1.id }
                rows = sorted.enumerated().map { index, item in
                    SpatialDockWindowChoice(window: item, title: L("窗口", "Window") + " \(index + 1)", isFocused: false)
                }
            }
            let finished = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async {
                DebugLog.info("SpatialDock", "allWindowChoices pid=\(pid) queueMs=\(Int((started - submitted) * 1000)) workMs=\(Int((finished - started) * 1000)) rows=\(rows.count)")
                completion(self.isInteractionCurrent(token) ? rows : [])
            }
        }
    }

    /// Activates, deminiaturizes, and raises a specific open window selected from the Dock context menu,
    /// regardless of which Space or display it resides on.
    func activateAnyWindow(_ window: SpatialDockWindow, expectedTitle: String,
                           expectedLaunch: SpatialDockProcessIdentity, token: UInt64,
                           completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        if window.pid == getpid() {
            DispatchQueue.main.async {
                guard self.isInteractionCurrent(token) else { completion(false); return }
                let target = NSApp.windows.first(where: { SpatialDockPolicy.windowID(for: $0.windowNumber) == window.id && window.id != 0 })
                    ?? NSApp.windows.first(where: { !($0 is NSPanel) && $0.styleMask.contains(.titled) && $0.title == expectedTitle })
                guard let native = target else { completion(false); return }
                if native.isMiniaturized { native.deminiaturize(nil) }
                NSApp.activate(ignoringOtherApps: true)
                native.makeKeyAndOrderFront(nil)
                completion(true)
            }
            return
        }
        queue.async { [self] in
            guard isInteractionCurrent(token), AXIsProcessTrusted(),
                  let app = NSRunningApplication(processIdentifier: window.pid), !app.isTerminated,
                  SpatialDockProcessIdentity.read(app) == expectedLaunch,
                  let handles = DockWindowActionExecutor.windows(of: DockWindowActionExecutor.makeAXApp(window.pid)) else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.65
            var matched: AXUIElement?
            for handle in handles.prefix(64) {
                guard isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline else { break }
                AXUIElementSetMessagingTimeout(handle, 0.10)
                var ownerPID: pid_t = 0
                guard AXUIElementGetPid(handle, &ownerPID) == .success, ownerPID == window.pid,
                      DockWindowActionExecutor.isStandard(handle) else { continue }
                if window.id != 0 {
                    if SpatialDockAXWindowID.read(handle) == window.id { matched = handle; break }
                } else {
                    let title = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: handle)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !expectedTitle.isEmpty && title == expectedTitle { matched = handle; break }
                }
            }
            guard let handle = matched, isInteractionCurrent(token) else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            if app.isHidden { _ = app.unhide() }
            if DockWindowActionExecutor.minimizedState(handle) == .minimized {
                _ = AXUIElementSetAttributeValue(handle, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                if window.id != 0 { parked.removeValue(forKey: window.id) }
            }
            let ok = focusWindow(handle, app: app, token: token)
            DispatchQueue.main.async { completion(ok) }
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
        let submitted=ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            let started=ProcessInfo.processInfo.systemUptime
            let success = performNow(window: window, display: display, displays: displays, toggleFocused: toggleFocused, allowAppFallback: allowAppFallback, expectedLaunch: expectedLaunch, token: token)
            let finished=ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async {
                let delivered=ProcessInfo.processInfo.systemUptime
                DebugLog.info("SpatialDock","exactClickTiming pid=\(window.pid) queueMs=\(Int((started-submitted)*1000)) workerMs=\(Int((finished-started)*1000)) deliveryMs=\(Int((delivered-finished)*1000)) success=\(success)")
                completion(success)
            }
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

    private struct OwnPinnedWindow: Sendable {
        let id: CGWindowID
        let bounds: CGRect
        let fullscreen: Bool
        let preferred: Bool
        let liveHint: Bool
    }

    /// Pinned apps follow the person: focus a local window, otherwise move
    /// one exact existing ordinary window, and create only after confirmed
    /// absence. Neither a failed move nor a fullscreen window means absence.
    @MainActor
    func openRunningPinnedAppHere(pid: pid_t, display: CGDirectDisplayID, displays: [SpatialDockDisplay],
                                  expectedIdentity: SpatialDockProcessIdentity, token: UInt64, expectedSpace: UInt64?,
                                  moveMode: SpatialDockAppMoveMode? = .singleWindow,
                                  openOwnWindow: @escaping @MainActor @Sendable () -> Bool,
                                  completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        let submitted = ProcessInfo.processInfo.systemUptime
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let ownWasHidden = pid == getpid() && NSApp.isHidden
        let own: [OwnPinnedWindow] = pid == getpid() ? NSApp.windows.compactMap { window in
            guard !(window is NSPanel), window.styleMask.contains(.titled),
                  let id = SpatialDockPolicy.windowID(for: window.windowNumber) else { return nil }
            let f = window.frame
            return OwnPinnedWindow(id: id, bounds: CGRect(x: f.minX, y: top-f.maxY, width: f.width, height: f.height),
                                   fullscreen: window.styleMask.contains(.fullScreen),
                                   preferred: window.isKeyWindow || window.isMainWindow,
                                   liveHint: window.isVisible || window.isMiniaturized || window.styleMask.contains(.fullScreen))
        } : []
        queue.async { [self] in
            DebugLog.info("SpatialDock", "pinnedClickWorker pid=\(pid) token=\(token) queueMs=\(Int((ProcessInfo.processInfo.systemUptime-submitted)*1000))")
            func unavailable(_ reason: String) {
                DebugLog.info("SpatialDock", "pinnedHereUnavailable reason=\(reason) pid=\(pid)")
                DispatchQueue.main.async { completion(.unavailable) }
            }
            guard let space = expectedSpace else { unavailable("missingExpectedSpace"); return }
            guard isInteractionCurrent(token) else {
                DispatchQueue.main.async { completion(.contextChanged) }; return
            }
            guard let app = NSRunningApplication(processIdentifier: pid),
                  SpatialDockProcessIdentity.read(app) == expectedIdentity else { unavailable("processIdentity"); return }
            guard let inventory = SpatialDockSpaceScope.ordinaryInventory(displays: displays, pid: pid) else {
                unavailable("inventory"); return
            }
            guard isInteractionCurrent(token) else {
                DebugLog.info("SpatialDock","pinnedContextRejected pid=\(pid) token=\(token) reason=supersededDuringInventory")
                DispatchQueue.main.async { completion(.contextChanged) }; return
            }
            guard inventory.desktops.contains(where: { $0.display == display && $0.currentID == space && $0.isOrdinary }) else {
                DebugLog.info("SpatialDock","pinnedHereUnavailable reason=desktopMismatch pid=\(pid)")
                DispatchQueue.main.async { completion(.contextChanged) }; return
            }
            // Never replace an explicit native All Desktops assignment with a
            // single-desktop process/window move, even if minimization
            // temporarily demotes the window's observed Space membership.
            let moveMode = SpatialDockSpaceScope.explicitlyGlobal(app) ? nil : moveMode
            // The whole-application action does not need pre-move AX access.
            // AX can omit all off-Space windows; verified WindowServer ownership
            // and membership are sufficient to move the intended process.
            if moveMode == .entireProcess, pid != getpid(), app.activationPolicy == .regular,
               let owned = SpatialDockSpaceScope.processOwnedWindowIDs(pid: pid),
               let ids = inventory.processMoveIDs(pid: pid, currentSpace: space, display: display,
                                                  allOwnedIDs: owned, reverseSpaces: { SpatialDockSpaceScope.spaces(for: [$0]) }) {
                guard pinnedContextCurrent(pid: pid, expected: expectedIdentity, token: token, display: display, displays: displays, space: space),
                      let fresh = SpatialDockSpaceScope.ordinaryInventory(displays: displays, pid: pid),
                      let currentOwned = SpatialDockSpaceScope.processOwnedWindowIDs(pid: pid),
                      fresh.processMoveIDs(pid: pid, currentSpace: space, display: display,
                                           allOwnedIDs: currentOwned, reverseSpaces: { SpatialDockSpaceScope.spaces(for: [$0]) }) == ids else {
                    DispatchQueue.main.async { completion(.contextChanged) }; return
                }
                let result = FinderXAssignProcessToSpace(pid, space)
                guard result == 0 else {
                    DebugLog.info("SpatialDock", "pinnedProcessMoveRejected pid=\(pid) result=\(result)")
                    DispatchQueue.main.async { completion(.moveUnavailable) }; return
                }
                let started = ProcessInfo.processInfo.systemUptime
                DebugLog.info("SpatialDock", "pinnedProcessMoveRequested pid=\(pid) windows=\(ids.count)")
                pollPinnedProcessMove(ids, app: app, display: display, displays: displays, space: space,
                                      expected: expectedIdentity, token: token, started: started, completion: completion)
                return
            }
            var candidates: [(window: SpatialDockWindow, preferred: Bool, handle: AXUIElement?)] = []
            var existing = false, uncertain = false, hasFullscreen = false
            var quartzFallback = false
            var quartzSingleton = false
            var knownAXIDs: Set<CGWindowID> = [], contradictedAXIDs: Set<CGWindowID> = []
            var ambiguousAX = false
            let fullscreenIDs = Set(inventory.desktops.flatMap(\.fullscreenIDs))
            func record(id: CGWindowID, bounds: CGRect?, fullscreen: Bool, preferred: Bool, handle: AXUIElement?) {
                existing = true
                let reverse = SpatialDockSpaceScope.spaces(for: [id])
                if fullscreen || reverse?.isDisjoint(with: fullscreenIDs) == false { hasFullscreen = true; return }
                guard let reverse, reverse.count == 1,
                      let window = inventory.target(id: id, pid: pid, bounds: bounds, reverseSpaces: reverse) else {
                    uncertain = true; return
                }
                candidates.append((window, preferred, handle))
            }
            if pid == getpid() {
                let forward = Set(inventory.orders.values.flatMap { $0 })
                // NSWindow.close() can leave a retained object and reverse
                // Space/CG metadata for an ordered-out surface. Its exact ID
                // alone is not evidence that it remains a document window.
                let retired = Set(own.filter { !$0.liveHint && !forward.contains($0.id) }.map(\.id))
                for native in own where native.liveHint || forward.contains(native.id) {
                    record(id: native.id, bounds: native.bounds, fullscreen: native.fullscreen, preferred: native.preferred, handle: nil)
                }
                if ownWasHidden && !retired.intersection(inventory.records.keys).isEmpty {
                    uncertain = true
                } else if !existing && !Set(inventory.records.keys).subtracting(retired).isEmpty {
                    uncertain = true
                }
            } else {
                guard AXIsProcessTrusted() else { unavailable("accessibility"); return }
                let axApp = DockWindowActionExecutor.makeAXApp(pid)
                let axInventory = DockWindowActionExecutor.windows(of: axApp)
                // AX may reply cannotComplete when an app's only window is
                // on another Space. Unknown is never absence, so it must
                // not permit new/reopen. It does not negate positive exact
                // WindowServer evidence of one ordinary, PID-owned window.
                guard (axInventory?.count ?? 0) < 64 else {
                    unavailable("axInventoryTruncated"); return
                }
                let handles = axInventory ?? []
                if axInventory == nil {
                    uncertain = true
                    DebugLog.info("SpatialDock", "pinnedHereAXUnavailableTryingExactQuartz pid=\(pid)")
                }
                var focused: CFTypeRef?
                if axInventory != nil { _ = AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focused) }
                let deadline = ProcessInfo.processInfo.systemUptime + 1.0
                for handle in handles {
                    guard isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline else {
                        uncertain = true; ambiguousAX = true; break
                    }
                    AXUIElementSetMessagingTimeout(handle, 0.12)
                    let subrole = DockWindowActionExecutor.copyString(kAXSubroleAttribute, from: handle)
                    var owner: pid_t = 0
                    guard AXUIElementGetPid(handle, &owner) == .success, owner == pid else {
                        uncertain = true; ambiguousAX = true; continue
                    }
                    guard let id = SpatialDockAXWindowID.read(handle) else {
                        // A known nonstandard row without an ID still cannot
                        // be compared with a candidate Quartz surface.
                        if subrole == nil || subrole == kAXStandardWindowSubrole { uncertain = true }
                        ambiguousAX = true; continue
                    }
                    if !knownAXIDs.insert(id).inserted {
                        uncertain = true; ambiguousAX = true
                    }
                    if let subrole, subrole != kAXStandardWindowSubrole {
                        contradictedAXIDs.insert(id); continue
                    }
                    var full: CFTypeRef?
                    _ = AXUIElementCopyAttributeValue(handle, "AXFullScreen" as CFString, &full)
                    if (full as? NSNumber)?.boolValue == true { contradictedAXIDs.insert(id) }
                    guard subrole == kAXStandardWindowSubrole else {
                        uncertain = true
                        // A withheld subrole is not proof that the item is a
                        // document window. Only an exact AXWindow role and a
                        // unique Quartz target are admitted by the fallback.
                        if DockWindowActionExecutor.copyString(kAXRoleAttribute, from: handle) != kAXWindowRole {
                            contradictedAXIDs.insert(id)
                        }
                        continue
                    }
                    record(id: id, bounds: inventory.records[id]?.bounds ?? DockWindowActionExecutor.frame(of: handle),
                           fullscreen: (full as? NSNumber)?.boolValue == true,
                           preferred: focused.map { CFEqual($0, handle) } ?? false, handle: handle)
                }
                if !inventory.records.isEmpty && !existing { uncertain = true }
                // Electron and enterprise apps can temporarily return a
                // standard AXWindow whose CG ID is missing (particularly
                // during Space reassignment). Do not guess its identity.
                // If WindowServer positively proves every owned surface is
                // already local/detached, use the native app-level focus
                // route instead of repeatedly blocking on the exact handle.
                if candidates.isEmpty, !hasFullscreen, app.activationPolicy == .regular,
                   let owned = SpatialDockSpaceScope.processOwnedWindowIDs(pid: pid),
                   let local = inventory.localProcessFocusIDs(pid: pid, currentSpace: space, display: display,
                        allOwnedIDs: owned, knownAXIDs: knownAXIDs, contradicted: contradictedAXIDs,
                        reverseSpaces: { SpatialDockSpaceScope.spaces(for: [$0]) }) {
                    DebugLog.info("SpatialDock", "pinnedHereVerifiedLocalActivation pid=\(pid) windows=\(local.count) ambiguousAX=\(ambiguousAX)")
                    focusVerifiedLocalProcess(local, app: app, display: display, displays: displays, space: space,
                                              expected: expectedIdentity, token: token, completion: completion)
                    return
                }
                // AX may hide an inactive-Space window until it arrives on
                // this desktop. Do not infer a window from geometry alone.
                if candidates.isEmpty, app.activationPolicy == .regular, let exact = inventory.orderedQuartzMoveTarget(
                    pid: pid, currentSpace: space, axWindowIDs: knownAXIDs,
                    contradicted: contradictedAXIDs, ambiguousAX: ambiguousAX,
                    reverseSpaces: { SpatialDockSpaceScope.spaces(for: [$0]) }) {
                    candidates.append((exact.window, false, nil))
                    quartzFallback = true
                    quartzSingleton = exact.attachedCount == 1
                    DebugLog.info("SpatialDock", "pinnedHereQuartzFallback pid=\(pid) axCount=\(handles.count) attachedCount=\(exact.attachedCount)")
                }
                if candidates.isEmpty {
                    DebugLog.info("SpatialDock", "pinnedHereInventory pid=\(pid) quartzCount=\(inventory.records.count) axCount=\(handles.count) knownAXCount=\(knownAXIDs.count) contradictedCount=\(contradictedAXIDs.count) ambiguousAX=\(ambiguousAX) existing=\(existing) uncertain=\(uncertain) fullscreen=\(hasFullscreen)")
                }
            }
            let counts = Dictionary(grouping: candidates, by: { $0.window.id })
            if counts.values.contains(where: { $0.count > 1 }) { uncertain = true }
            candidates.removeAll { counts[$0.window.id]?.count != 1 }
            // Local first, then last focused, same physical display, and
            // native front-to-back order. Never reopen on an ambiguous ID.
            func rank(_ target: (window: SpatialDockWindow, preferred: Bool, handle: AXUIElement?)) -> [UInt64] {
                let w = target.window
                return [w.scopeSpaceID == space && w.scopeDisplay == display ? 0 : 1,
                        target.preferred ? 0 : 1, w.scopeDisplay == display ? 0 : 1,
                        UInt64(inventory.orders[w.scopeSpaceID ?? 0]?.firstIndex(of: w.id) ?? Int.max), UInt64(w.id)]
            }
            if let target = candidates.sorted(by: { rank($0).lexicographicallyPrecedes(rank($1)) }).first,
               let source = target.window.scopeSpaceID {
                guard pinnedContextCurrent(pid: pid, expected: expectedIdentity, token: token, display: display, displays: displays, space: space),
                      SpatialDockSpaceScope.spaces(for: [target.window.id]) == Set([source]) else {
                    DispatchQueue.main.async { completion(.contextChanged) }; return
                }
                if source == space && target.window.scopeDisplay == display {
                    finishPinnedExisting(target.window, handle: target.handle, app: app, display: display, displays: displays,
                                         space: space, expected: expectedIdentity, token: token, moved: false, completion: completion)
                    return
                }
                if pid == getpid(), moveMode != .singleWindow {
                    // Never assign Finder X's whole process: panels and global
                    // UI are intentionally shared across desktops. Order only
                    // the verified ordinary native window into the active Space.
                    let id = target.window.id
                    let prior = Set(inventory.records.keys)
                    DispatchQueue.main.async {
                        guard self.isInteractionCurrent(token),
                              self.pinnedContextCurrent(pid: pid, expected: expectedIdentity, token: token, display: display, displays: displays, space: space),
                              let window = NSApp.windows.first(where: { SpatialDockPolicy.windowID(for: $0.windowNumber) == id &&
                                  !($0 is NSPanel) && $0.styleMask.contains(.titled) && !$0.styleMask.contains(.fullScreen) }),
                              SpatialDockSpaceScope.spaces(for: [id]) == Set([source]) else { completion(.contextChanged); return }
                        let old = window.collectionBehavior
                        window.collectionBehavior.remove(.canJoinAllSpaces)
                        window.collectionBehavior.insert(.moveToActiveSpace)
                        if window.isMiniaturized { window.deminiaturize(nil) }
                        window.orderFrontRegardless()
                        // Ordering can commit asynchronously. Keep the temporary
                        // behavior until the bounded arrival check, then restore
                        // it before taking any fallback action.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                            window.collectionBehavior = old
                            if self.pinnedContextCurrent(pid: pid, expected: expectedIdentity, token: token, display: display, displays: displays, space: space),
                               SpatialDockSpaceScope.spaces(for: [id]) == Set([space]) {
                                window.makeKeyAndOrderFront(nil)
                                NSApp.activate(ignoringOtherApps: true)
                                completion(.movedHere)
                            } else if self.pinnedContextCurrent(pid: pid, expected: expectedIdentity, token: token, display: display, displays: displays, space: space),
                                      SpatialDockSpaceScope.spaces(for: [id]) == Set([source]), openOwnWindow() {
                                self.queue.async {
                                    self.pollPinnedWindow(pid: pid, display: display, displays: displays, space: space, prior: prior,
                                                          expected: expectedIdentity, token: token,
                                                          deadline: ProcessInfo.processInfo.systemUptime + 2.3, moveMode: moveMode, completion: completion)
                                }
                            } else { completion(.contextChanged) }
                        }
                    }
                    return
                }
                guard moveMode == .singleWindow else {
                    DebugLog.info("SpatialDock", "pinnedProcessMoveUnavailable reason=unsafeInventory pid=\(pid)")
                    DispatchQueue.main.async { completion(.moveUnavailable) }; return
                }
                guard source != space else { DispatchQueue.main.async { completion(.moveUnavailable) }; return }
                if inventory.hasVerifiedLocalQuartzWindow(pid: pid, currentSpace: space, display: display,
                                                           contradicted: contradictedAXIDs,
                                                           reverseSpaces: { SpatialDockSpaceScope.spaces(for: [$0]) }) {
                    unavailable("localQuartzWindowUnresolved"); return
                }
                // An exact source ID has been checked; do not activate or
                // restore the app before the WindowServer confirms arrival.
                if let handle = target.handle {
                    var full: CFTypeRef?
                    _ = AXUIElementCopyAttributeValue(handle, "AXFullScreen" as CFString, &full)
                    guard SpatialDockAXWindowID.read(handle) == target.window.id, (full as? NSNumber)?.boolValue != true else {
                        DispatchQueue.main.async { completion(.moveUnavailable) }; return
                    }
                }
                // A fresh complete native inventory prevents moving a sibling
                // after a local window appeared during AX discovery.
                guard let live = SpatialDockSpaceScope.ordinaryInventory(displays: displays, pid: pid) else {
                    unavailable("inventoryBeforeMove"); return
                }
                if live.hasVerifiedLocalQuartzWindow(pid: pid, currentSpace: space, display: display,
                                                      contradicted: contradictedAXIDs,
                                                      reverseSpaces: { SpatialDockSpaceScope.spaces(for: [$0]) }) {
                    unavailable("localQuartzWindowAppeared"); return
                }
                // Quartz-only targets additionally re-check native order.
                if quartzFallback {
                    guard let fresh = live.orderedQuartzMoveTarget(pid: pid, currentSpace: space, axWindowIDs: knownAXIDs,
                                                                   contradicted: contradictedAXIDs, ambiguousAX: ambiguousAX,
                                                                   reverseSpaces: { SpatialDockSpaceScope.spaces(for: [$0]) }),
                          fresh.window.id == target.window.id else {
                        DebugLog.info("SpatialDock", "pinnedHereMoveUnavailable reason=quartzChanged pid=\(pid)")
                        DispatchQueue.main.async { completion(.moveUnavailable) }; return
                    }
                    quartzSingleton = quartzSingleton && fresh.attachedCount == 1
                }
                guard pinnedContextCurrent(pid: pid, expected: expectedIdentity, token: token, display: display, displays: displays, space: space),
                      SpatialDockSpaceScope.spaces(for: [target.window.id]) == Set([source]),
                      FinderXRequestWindowSpaceMove(target.window.id, space) else {
                    DebugLog.info("SpatialDock", "pinnedHereMoveUnavailable reason=moveRequest pid=\(pid)")
                    DispatchQueue.main.async { completion(.moveUnavailable) }; return
                }
                DebugLog.info("SpatialDock", "pinnedHereMoveRequested pid=\(pid) quartzOnly=\(quartzFallback)")
                pollPinnedMove(target.window, handle: target.handle, app: app, display: display, displays: displays,
                               space: space, expected: expectedIdentity, token: token,
                               deadline: ProcessInfo.processInfo.systemUptime + 2.0,
                               preferSingleActivation: quartzSingleton, completion: completion)
                return
            }
            guard !existing, !uncertain else {
                let result: SpatialDockPinnedHereResult = hasFullscreen && !uncertain && candidates.isEmpty ? .fullscreenOnly : .unavailable
                DebugLog.info("SpatialDock", "pinnedHereNoTarget pid=\(pid) reason=\(result == .fullscreenOnly ? "fullscreenOnly" : "ambiguousOrUnresolvedInventory")")
                DispatchQueue.main.async { completion(result) }; return
            }
            // Truly windowless, not merely absent from the current desktop.
            let prior = Set(inventory.records.keys)
            guard pinnedContextCurrent(pid: pid, expected: expectedIdentity, token: token, display: display, displays: displays, space: space) else {
                DispatchQueue.main.async { completion(.contextChanged) }; return
            }
            if pid == getpid() {
                DispatchQueue.main.async {
                    guard self.isInteractionCurrent(token), openOwnWindow() else { completion(.contextChanged); return }
                    self.queue.async {
                        self.pollPinnedWindow(pid: pid, display: display, displays: displays, space: space, prior: prior,
                                              expected: expectedIdentity, token: token,
                                              deadline: ProcessInfo.processInfo.systemUptime + 2.3, moveMode: moveMode, completion: completion)
                    }
                }
            } else if let url = app.bundleURL {
                DispatchQueue.main.async {
                    guard self.isInteractionCurrent(token), SpatialDockProcessIdentity.read(app) == expectedIdentity else { completion(.contextChanged); return }
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = false
                    NSWorkspace.shared.openApplication(at: url, configuration: configuration) { running, error in
                        self.queue.async {
                            guard error == nil, let running, running.processIdentifier == pid,
                                  SpatialDockProcessIdentity.read(running) == expectedIdentity else {
                                DispatchQueue.main.async { completion(.unavailable) }; return
                            }
                            self.pollPinnedWindow(pid: pid, display: display, displays: displays, space: space, prior: prior,
                                                  expected: expectedIdentity, token: token,
                                                  deadline: ProcessInfo.processInfo.systemUptime + 2.3, moveMode: moveMode, completion: completion)
                        }
                    }
                }
            } else { DispatchQueue.main.async { completion(.unavailable) } }
        }
    }

    private func pinnedContextCurrent(pid: pid_t, expected: SpatialDockProcessIdentity, token: UInt64,
                                      display: CGDirectDisplayID, displays: [SpatialDockDisplay], space: UInt64) -> Bool {
        func reject(_ reason: String) -> Bool {
            DebugLog.info("SpatialDock", "pinnedContextRejected pid=\(pid) token=\(token) reason=\(reason)")
            return false
        }
        guard isInteractionCurrent(token) else { return reject("superseded") }
        guard NSRunningApplication(processIdentifier: pid).flatMap(SpatialDockProcessIdentity.read) == expected
        else { return reject("processIdentity") }
        guard let topology = SpatialDockSpaceScope.topology(displays: displays) else {
            return reject("topologyUnavailable")
        }
        guard topology.contains(where: { $0.display == display && $0.currentID == space && $0.isOrdinary }) else {
            return reject("destinationChanged")
        }
        return isInteractionCurrent(token) || reject("supersededDuringTopology")
    }

    private func pollPinnedProcessMove(_ ids: Set<CGWindowID>, app: NSRunningApplication,
                                       display: CGDirectDisplayID, displays: [SpatialDockDisplay], space: UInt64,
                                       expected: SpatialDockProcessIdentity, token: UInt64, started: TimeInterval,
                                       completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        let pid = app.processIdentifier
        guard pinnedContextCurrent(pid: pid, expected: expected, token: token, display: display, displays: displays, space: space) else {
            DispatchQueue.main.async { completion(.contextChanged) }; return
        }
        if confirmedProcessArrival(ids, pid: pid, space: space) {
            for id in ids { parked.removeValue(forKey: id) }
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            DebugLog.info("SpatialDock", "pinnedProcessMoveArrived pid=\(pid) elapsedMs=\(elapsed)")
            focusArrivedProcess(ids, app: app, display: display, displays: displays, space: space,
                                expected: expected, token: token, completion: completion)
            return
        }
        guard ProcessInfo.processInfo.systemUptime - started < 0.6 else {
            // Accepted assignment may be partial or late; don't immediately
            // activate an unverified remote window via the global fallback.
            DebugLog.info("SpatialDock", "pinnedProcessMoveUnconfirmed pid=\(pid)")
            DispatchQueue.main.async { completion(.contextChanged) }; return
        }
        queue.asyncAfter(deadline: .now() + 0.015) {
            self.pollPinnedProcessMove(ids, app: app, display: display, displays: displays, space: space,
                                       expected: expected, token: token, started: started, completion: completion)
        }
    }

    private func confirmedProcessArrival(_ ids: Set<CGWindowID>, pid: pid_t, space: UInt64) -> Bool {
        guard let owned = SpatialDockSpaceScope.processOwnedWindowIDs(pid: pid), ids.isSubset(of: owned),
              ids.allSatisfy({ SpatialDockSpaceScope.spaces(for: [$0]) == Set([space]) }) else { return false }
        return owned.allSatisfy { id in
            guard let actual = SpatialDockSpaceScope.spaces(for: [id]) else { return false }
            return actual.isEmpty || actual == Set([space])
        }
    }

    /// The exact local AX ID is unavailable, but all process-owned surfaces
    /// are positively confined to the accepted Space. This route never
    /// moves or selects a guessed window. Activate once, verify actual
    /// foreground/visibility, and only then permit the existing native open
    /// fallback while this click and the local proof remain valid.
    private func focusVerifiedLocalProcess(_ ids: Set<CGWindowID>, app: NSRunningApplication,
                                           display: CGDirectDisplayID, displays: [SpatialDockDisplay], space: UInt64,
                                           expected: SpatialDockProcessIdentity, token: UInt64,
                                           completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        let pid = app.processIdentifier
        func valid() -> Bool {
            pinnedContextCurrent(pid: pid, expected: expected, token: token, display: display, displays: displays, space: space) &&
                confirmedProcessArrival(ids, pid: pid, space: space)
        }
        guard valid() else { DispatchQueue.main.async { completion(.contextChanged) }; return }
        if app.isHidden { _ = app.unhide() }
        guard valid() else { DispatchQueue.main.async { completion(.contextChanged) }; return }
        let requested = !app.isActive
        let accepted = !requested || app.activate(options: [])
        let started = ProcessInfo.processInfo.systemUptime
        func verify() {
            guard valid() else { DispatchQueue.main.async { completion(.contextChanged) }; return }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            let visible = SpatialDockSpaceScope.windowMetadata(regularPIDs: [pid])?.visible.keys.contains(where: { ids.contains($0) }) == true
            if front, visible {
                DebugLog.info("SpatialDock", "pinnedHereLocalActivationConfirmed pid=\(pid) requested=\(requested) elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime-started)*1000))")
                DispatchQueue.main.async { completion(.focused) }
            } else if ProcessInfo.processInfo.systemUptime-started < 0.25 {
                queue.asyncAfter(deadline: .now()+0.04, execute: verify)
            } else {
                DebugLog.info("SpatialDock", "pinnedHereLocalActivationUnconfirmed pid=\(pid) accepted=\(accepted) front=\(front) visible=\(visible)")
                // If the app was moved away while activation was pending, do
                // not allow a native reopen to surprise-switch desktops.
                DispatchQueue.main.async {
                    guard valid() else { completion(.contextChanged); return }
                    completion(.unavailable)
                }
            }
        }
        verify()
    }

    private func focusArrivedProcess(_ ids: Set<CGWindowID>, app: NSRunningApplication,
                                     display: CGDirectDisplayID, displays: [SpatialDockDisplay], space: UInt64,
                                     expected: SpatialDockProcessIdentity, token: UInt64,
                                     completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        let pid = app.processIdentifier
        func valid() -> Bool {
            pinnedContextCurrent(pid: pid, expected: expected, token: token, display: display, displays: displays, space: space) &&
                confirmedProcessArrival(ids, pid: pid, space: space)
        }
        guard valid() else { DispatchQueue.main.async { completion(.contextChanged) }; return }
        // AX is intentionally acquired only AFTER the assignment, so even
        // Stage Manager parked windows are now accessible on this Space.
        if AXIsProcessTrusted(),
           let inventory = SpatialDockSpaceScope.ordinaryInventory(displays: displays, pid: pid),
           let order = inventory.orders[space] {
            for id in order.prefix(64) where ids.contains(id) {
                guard let window = inventory.target(id: id, pid: pid, bounds: nil, reverseSpaces: Set([space])),
                      let handle = exactLocalPinnedHandle(window, token: token), valid() else { continue }
                finishPinnedExisting(window, handle: handle, app: app, display: display, displays: displays,
                                     space: space, expected: expected, token: token, moved: true) { result in
                    if result == .movedHere {
                        self.reopenConfirmedProcess(ids, app: app, display: display, displays: displays, space: space,
                                                    expected: expected, token: token, completion: completion)
                    } else { completion(result) }
                }
                return
            }
        }
        // No handle available: foreground the app once, then verify. If the
        // app declines or no visible window surfaces (e.g. a parked player),
        // use exactly one native app-open only while all windows remain here.
        DispatchQueue.main.async {
            guard valid() else { completion(.contextChanged); return }
            if app.isHidden { _ = app.unhide() }
            let accepted = app.isActive || app.activate(options: [])
            DispatchQueue.main.asyncAfter(deadline: .now() + (accepted ? 0.12 : 0.04)) {
                guard valid() else { completion(.contextChanged); return }
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                let visible = SpatialDockSpaceScope.windowMetadata(regularPIDs:[pid])?.visible.keys.contains(where: { ids.contains($0) }) == true
                if front, visible {
                    DebugLog.info("SpatialDock", "pinnedProcessFocusConfirmed pid=\(pid)")
                    completion(.focused)
                } else {
                    self.reopenConfirmedProcess(ids, app: app, display: display, displays: displays, space: space,
                                                expected: expected, token: token, completion: completion)
                }
            }
        }
    }

    @MainActor
    private func reopenConfirmedProcess(_ ids: Set<CGWindowID>, app: NSRunningApplication,
                                        display: CGDirectDisplayID, displays: [SpatialDockDisplay], space: UInt64,
                                        expected: SpatialDockProcessIdentity, token: UInt64,
                                        completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        let pid = app.processIdentifier
        guard pinnedContextCurrent(pid: pid, expected: expected, token: token, display: display, displays: displays, space: space),
              confirmedProcessArrival(ids, pid: pid, space: space) else { completion(.contextChanged); return }
        guard let url = app.bundleURL else { completion(.movedHere); return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                guard self.pinnedContextCurrent(pid: pid, expected: expected, token: token, display: display, displays: displays, space: space) else {
                    completion(.contextChanged); return
                }
                DebugLog.info("SpatialDock", "pinnedProcessReopen pid=\(pid) accepted=\(error == nil)")
                completion(.movedHere)
            }
        }
    }

    private func pollPinnedMove(_ window: SpatialDockWindow, handle: AXUIElement?, app: NSRunningApplication,
                                display: CGDirectDisplayID, displays: [SpatialDockDisplay], space: UInt64,
                                expected: SpatialDockProcessIdentity, token: UInt64, deadline: TimeInterval,
                                preferSingleActivation: Bool = false, arrivalReported: Bool = false,
                                probeCount: Int = 0, nativeActivationAttempted: Bool = false,
                                completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - (deadline - 2.0))
        let delay = SpatialDockPinnedMotionPolicy.probeDelay(elapsed: elapsed)
        guard pinnedContextCurrent(pid: window.pid, expected: expected, token: token, display: display, displays: displays, space: space) else {
            DispatchQueue.main.async { completion(.contextChanged) }; return
        }
        if SpatialDockSpaceScope.spaces(for: [window.id]) == Set([space]) {
            if !arrivalReported {
                DebugLog.info("SpatialDock", "pinnedHereMoveArrived pid=\(window.pid) elapsedMs=\(Int(elapsed * 1000)) probes=\(probeCount + 1)")
            }
            var attempted = nativeActivationAttempted
            var resolvedHandle = handle
            if window.pid != getpid(), handle.flatMap(SpatialDockAXWindowID.read) != window.id {
                // WindowServer may publish reverse membership before the
                // new CG record or AX window list is available. A transient
                // absence is not a failed move and never justifies re-opening.
                resolvedHandle = exactLocalPinnedHandle(window, token: token)
                if resolvedHandle == nil {
                    let ownerConfirmed = SpatialDockSpaceScope.windowMetadata(regularPIDs: [window.pid])?.records[window.id]?.pid == window.pid
                    if ownerConfirmed, preferSingleActivation,
                       SpatialDockPinnedMotionPolicy.shouldTrySingleActivation(elapsed: elapsed, attempted: attempted, hasExactHandle: false),
                       let outcome = activateVerifiedSingleLocalWindow(window, app: app, display: display, displays: displays,
                                                                      space: space, expected: expected, token: token) {
                        attempted = true
                        if outcome == .contextChanged || app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid {
                            parked.removeValue(forKey: window.id)
                            DispatchQueue.main.async { completion(outcome) }
                            return
                        }
                        // Warp can decline app activation although its moved
                        // exact AX window becomes available a moment later.
                        // Recover that precise focus within the same click,
                        // without issuing a second application-wide activate.
                        DebugLog.info("SpatialDock", "pinnedHereExactRecovery pid=\(window.pid) reason=singleActivationUnconfirmed")
                    }
                    if ProcessInfo.processInfo.systemUptime < deadline {
                        if !ownerConfirmed && !arrivalReported {
                            DebugLog.info("SpatialDock", "pinnedHereArrivalIdentityPending pid=\(window.pid)")
                        }
                        queue.asyncAfter(deadline: .now() + delay) { [self, attempted] in
                            pollPinnedMove(window, handle: nil, app: app, display: display, displays: displays,
                                           space: space, expected: expected, token: token, deadline: deadline,
                                           preferSingleActivation: preferSingleActivation, arrivalReported: true,
                                           probeCount: probeCount + 1, nativeActivationAttempted: attempted, completion: completion)
                        }
                        return
                    }
                }
            }
            // Exact re-acquisition gets first priority even for a singleton:
            // it can focus Warp on the initial click instead of relying on
            // NSRunningApplication.activate's sometimes rejected request.
            parked.removeValue(forKey: window.id)
            finishPinnedExisting(window, handle: resolvedHandle, app: app, display: display, displays: displays,
                                 space: space, expected: expected, token: token, moved: true,
                                 allowSingleActivation: !attempted, completion: completion)
            return
        }
        guard ProcessInfo.processInfo.systemUptime < deadline else {
            let outcome: SpatialDockPinnedHereResult = arrivalReported ? .contextChanged : .moveUnavailable
            DispatchQueue.main.async { completion(outcome) }; return
        }
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            pollPinnedMove(window, handle: handle, app: app, display: display, displays: displays,
                           space: space, expected: expected, token: token, deadline: deadline,
                           preferSingleActivation: preferSingleActivation, arrivalReported: arrivalReported,
                           probeCount: probeCount + 1, nativeActivationAttempted: nativeActivationAttempted,
                           completion: completion)
        }
    }

    /// When AX still omits the moved window after the native relocation,
    /// ordinary app activation is safe only for a positively unique, visible
    /// window already on the originating desktop. No reopen, alternate
    /// window selection or activation before moving is ever permitted.
    private func activateVerifiedSingleLocalWindow(_ window: SpatialDockWindow, app: NSRunningApplication,
                                                   display: CGDirectDisplayID, displays: [SpatialDockDisplay],
                                                   space: UInt64, expected: SpatialDockProcessIdentity, token: UInt64) -> SpatialDockPinnedHereResult? {
        guard app.activationPolicy == .regular, !app.isHidden,
              pinnedContextCurrent(pid: window.pid, expected: expected, token: token, display: display, displays: displays, space: space),
              let inventory = SpatialDockSpaceScope.ordinaryInventory(displays: displays, pid: window.pid),
              let exact = inventory.uniqueQuartzMoveTarget(pid: window.pid, currentSpace: space, axWindowIDs: [window.id],
                   contradicted: [], ambiguousAX: false, requireRemote: false,
                   reverseSpaces: { SpatialDockSpaceScope.spaces(for: [$0]) }),
              exact.id == window.id, exact.scopeSpaceID == space, exact.scopeDisplay == display,
              SpatialDockSpaceScope.windowMetadata(regularPIDs: [window.pid])?.visible[window.id]?.pid == window.pid,
              pinnedContextCurrent(pid: window.pid, expected: expected, token: token, display: display, displays: displays, space: space),
              SpatialDockSpaceScope.spaces(for: [window.id]) == Set([space]) else { return nil }
        let issued = !app.isActive
        // A request may complete asynchronously or report an error after it
        // has been delivered. Never issue another focus request after this.
        let accepted = !issued || app.activate(options: [])
        let started = ProcessInfo.processInfo.systemUptime
        // A synchronous rejection must not hold the first click for half a
        // second. If delivered but not confirmed, reserve time for exact AX
        // recovery rather than sending another coarse app activation.
        let deadline = started + (accepted ? 0.22 : 0.04)
        repeat {
            guard isInteractionCurrent(token) else { return .contextChanged }
            if app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid {
                let stayed = pinnedContextCurrent(pid: window.pid, expected: expected, token: token, display: display, displays: displays, space: space) &&
                    SpatialDockSpaceScope.spaces(for: [window.id]) == Set([space]) &&
                    SpatialDockSpaceScope.windowMetadata(regularPIDs: [window.pid])?.visible[window.id]?.pid == window.pid
                DebugLog.info("SpatialDock", "pinnedHereSingleActivation pid=\(window.pid) issued=\(issued) confirmed=true currentDesktopUnchanged=\(stayed) elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime - started)*1000))")
                return stayed ? .movedHere : .contextChanged
            }
            usleep(15000)
        } while ProcessInfo.processInfo.systemUptime < deadline
        guard pinnedContextCurrent(pid: window.pid, expected: expected, token: token, display: display, displays: displays, space: space),
              SpatialDockSpaceScope.spaces(for: [window.id]) == Set([space]) else { return .contextChanged }
        DebugLog.info("SpatialDock", "pinnedHereSingleActivation pid=\(window.pid) issued=\(issued) accepted=\(accepted) confirmed=false")
        return .movedHere
    }

    private func finishPinnedExisting(_ window: SpatialDockWindow, handle: AXUIElement?, app: NSRunningApplication,
                                      display: CGDirectDisplayID, displays: [SpatialDockDisplay], space: UInt64,
                                      expected: SpatialDockProcessIdentity, token: UInt64, moved: Bool,
                                      allowSingleActivation: Bool = true,
                                      completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        guard pinnedContextCurrent(pid: window.pid, expected: expected, token: token, display: display, displays: displays, space: space),
              SpatialDockSpaceScope.spaces(for: [window.id]) == Set([space]) else {
            DispatchQueue.main.async { completion(.contextChanged) }; return
        }
        let unable: SpatialDockPinnedHereResult = moved ? .movedHere : .unavailable
        if window.pid == getpid() {
            DispatchQueue.main.async {
                guard self.isInteractionCurrent(token),
                      let native = NSApp.windows.first(where: { SpatialDockPolicy.windowID(for: $0.windowNumber) == window.id &&
                          !$0.styleMask.contains(.fullScreen) }) else { completion(unable); return }
                if native.isMiniaturized { native.deminiaturize(nil) }
                native.makeKeyAndOrderFront(nil)
                if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
                completion(native.isKeyWindow ? .focused : unable)
            }
        } else if let handle, SpatialDockAXWindowID.read(handle) == window.id {
            // Resolving AX handles can take time; do not focus after the
            // user changes desktops or the exact window leaves this Space.
            guard pinnedContextCurrent(pid: window.pid, expected: expected, token: token,
                                       display: display, displays: displays, space: space),
                  SpatialDockSpaceScope.spaces(for: [window.id]) == Set([space]) else {
                DispatchQueue.main.async { completion(.contextChanged) }; return
            }
            var full: CFTypeRef?
            _ = AXUIElementCopyAttributeValue(handle, "AXFullScreen" as CFString, &full)
            guard (full as? NSNumber)?.boolValue != true else { DispatchQueue.main.async { completion(unable) }; return }
            let state = DockWindowActionExecutor.minimizedState(handle)
            if state == .minimized {
                guard AXUIElementSetAttributeValue(handle, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success else {
                    DispatchQueue.main.async { completion(unable) }; return
                }
            } else if state != .visible &&
                      SpatialDockSpaceScope.windowMetadata(regularPIDs: [window.pid])?.visible[window.id]?.pid != window.pid {
                DispatchQueue.main.async { completion(unable) }; return
            }
            guard pinnedContextCurrent(pid: window.pid, expected: expected, token: token,
                                       display: display, displays: displays, space: space),
                  SpatialDockSpaceScope.spaces(for: [window.id]) == Set([space]) else {
                DispatchQueue.main.async { completion(.contextChanged) }; return
            }
            let focused = focusPinnedExactWindow(handle, app: app, token: token, allowNativeRecovery: allowSingleActivation) {
                self.pinnedContextCurrent(pid: window.pid, expected: expected, token: token,
                                          display: display, displays: displays, space: space) &&
                    SpatialDockSpaceScope.spaces(for: [window.id]) == Set([space])
            }
            guard pinnedContextCurrent(pid: window.pid, expected: expected, token: token,
                                       display: display, displays: displays, space: space),
                  SpatialDockSpaceScope.spaces(for: [window.id]) == Set([space]) else {
                DispatchQueue.main.async { completion(.contextChanged) }; return
            }
            if !focused { DebugLog.info("SpatialDock", "pinnedHereFocusUnavailable reason=focusNotConfirmed pid=\(window.pid) moved=\(moved)") }
            DispatchQueue.main.async { completion(focused ? .focused : unable) }
        } else {
            if moved && allowSingleActivation, let outcome = activateVerifiedSingleLocalWindow(window, app: app, display: display, displays: displays,
                                                                      space: space, expected: expected, token: token) {
                DispatchQueue.main.async { completion(outcome) }
                return
            }
            DebugLog.info("SpatialDock", "pinnedHereFocusUnavailable reason=missingLocalAXHandle pid=\(window.pid) moved=\(moved)")
            DispatchQueue.main.async { completion(unable) }
        }
    }

    /// Choose one exact focus sequence. Only an unconfirmed operation can
    /// receive a bounded recovery; never issue unconditional activation/raise.
    private func focusPinnedExactWindow(_ handle: AXUIElement, app: NSRunningApplication, token: UInt64,
                                        allowNativeRecovery: Bool,
                                        shouldProceed: () -> Bool) -> Bool {
        guard isInteractionCurrent(token), shouldProceed() else { return false }
        let started = ProcessInfo.processInfo.systemUptime
        let axApp = DockWindowActionExecutor.makeAXApp(app.processIdentifier)
        func active() -> Bool {
            app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
        }
        func exactFocused() -> Bool {
            var current: CFTypeRef?
            guard active(), AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &current) == .success,
                  let current else { return false }
            return CFEqual(current, handle)
        }
        let plan = SpatialDockPinnedMotionPolicy.exactFocusPlan(active: active(), focused: exactFocused())
        func report(_ confirmed: Bool) -> Bool {
            DebugLog.info("SpatialDock", "pinnedHereExactFocus pid=\(app.processIdentifier) plan=\(plan) confirmed=\(confirmed) elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime-started)*1000))")
            return confirmed
        }
        var raised = false
        var nativeRecoveryIssued = false
        switch plan {
        case .alreadyFocused:
            return report(shouldProceed())
        case .raiseOnly:
            guard shouldProceed() else { return report(false) }
            _ = AXUIElementPerformAction(handle, kAXRaiseAction as CFString)
            raised = true
        case .selectThenActivate:
            guard shouldProceed() else { return report(false) }
            // Some Chromium/Electron clients expose AXMain read-only. An
            // exact handle is still valid; don't abandon the same click.
            _ = AXUIElementSetAttributeValue(handle, kAXMainAttribute as CFString, kCFBooleanTrue)
            // Selecting AXMain may itself focus the app; do not follow it
            // with another raise or activation once focus is confirmed.
            if exactFocused() { return report(shouldProceed()) }
            guard shouldProceed() else { return report(false) }
            if app.isHidden { _ = app.unhide() }
            if exactFocused() { return report(shouldProceed()) }
            guard shouldProceed() else { return report(false) }
            if !active() {
                let frontmost = AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                if frontmost != .success, !active(), allowNativeRecovery, shouldProceed() {
                    nativeRecoveryIssued = true
                    _ = app.activate(options: [])
                    DebugLog.info("SpatialDock", "pinnedHereExactNativeRecovery pid=\(app.processIdentifier) reason=axFrontmostRejected")
                }
            }
        }
        let recoveryStarted = ProcessInfo.processInfo.systemUptime
        let deadline = recoveryStarted + 0.55
        repeat {
            guard isInteractionCurrent(token) else { return report(false) }
            if exactFocused() { return report(shouldProceed()) }
            let elapsed = ProcessInfo.processInfo.systemUptime - recoveryStarted
            // Raise the exact target only if activation has completed but
            // selected another window. This is one conditional correction,
            // not the old unconditional activation/raise burst.
            if plan == .selectThenActivate, active(), !raised, elapsed >= 0.075 {
                guard shouldProceed() else { return report(false) }
                raised = true
                _ = AXUIElementPerformAction(handle, kAXRaiseAction as CFString)
                DebugLog.info("SpatialDock", "pinnedHereExactRaiseRecovery pid=\(app.processIdentifier)")
            } else if plan == .selectThenActivate, !active(), allowNativeRecovery, !nativeRecoveryIssued, elapsed >= 0.18 {
                guard shouldProceed() else { return report(false) }
                nativeRecoveryIssued = true
                _ = app.activate(options: [])
                DebugLog.info("SpatialDock", "pinnedHereExactNativeRecovery pid=\(app.processIdentifier) reason=axActivationUnconfirmed")
            }
            usleep(15000)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return report(false)
    }

    /// Only after successful relocation: AX may now expose the exact
    /// window. The caller separately verifies any singleton activation.
    private func exactLocalPinnedHandle(_ window: SpatialDockWindow, token: UInt64) -> AXUIElement? {
        guard AXIsProcessTrusted(), let handles = DockWindowActionExecutor.windows(of: DockWindowActionExecutor.makeAXApp(window.pid)),
              handles.count < 64 else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.55
        var matched: AXUIElement?
        for handle in handles {
            guard isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(handle, 0.10)
            var owner: pid_t = 0
            guard AXUIElementGetPid(handle, &owner) == .success, owner == window.pid,
                  SpatialDockAXWindowID.read(handle) == window.id else { continue }
            let subrole = DockWindowActionExecutor.copyString(kAXSubroleAttribute, from: handle)
            let role = DockWindowActionExecutor.copyString(kAXRoleAttribute, from: handle)
            guard matched == nil,
                  subrole == kAXStandardWindowSubrole || (subrole == nil && role == kAXWindowRole) else { return nil }
            matched = handle
        }
        return matched
    }

    private func pollPinnedWindow(pid: pid_t, display: CGDirectDisplayID, displays: [SpatialDockDisplay], space: UInt64,
                                  prior: Set<CGWindowID>, expected: SpatialDockProcessIdentity, token: UInt64, deadline: TimeInterval,
                                  moveMode: SpatialDockAppMoveMode?,
                                  completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        guard isInteractionCurrent(token),
              let app = NSRunningApplication(processIdentifier: pid), SpatialDockProcessIdentity.read(app) == expected else {
            DispatchQueue.main.async { completion(.contextChanged) }; return
        }
        if let metadata = SpatialDockSpaceScope.windowMetadata(regularPIDs: [pid]),
           let scope = SpatialDockSpaceScope.membership(displays: displays, pids: [pid], metadata: metadata) {
            guard scope.desktops.contains(where: { $0.display == display && $0.currentID == space && $0.isOrdinary }) else {
                DispatchQueue.main.async { completion(.contextChanged) }; return
            }
            if let assigned = scope.assignedIDs(pid: pid, display: display), assigned.subtracting(prior).count > 1 {
                // Multiple windows really appeared here; do not choose a
                // random new sibling. Both are accessible on this desktop.
                DispatchQueue.main.async { completion(.createdHere) }; return
            }
            if let assigned = scope.assignedIDs(pid: pid, display: display),
               let id = SpatialDockPolicy.uniqueNewLocalWindow(prior: prior, assigned: assigned), var target = metadata.records[id] {
                target.scopeDisplay = display; target.scopeSpaceID = space
                if pid == getpid() {
                    DispatchQueue.main.async {
                        guard self.isInteractionCurrent(token) else { completion(.contextChanged); return }
                        guard let native = NSApp.windows.first(where: { SpatialDockPolicy.windowID(for: $0.windowNumber) == id && !$0.styleMask.contains(.fullScreen) }) else {
                            completion(.createdHere); return
                        }
                        if !native.isKeyWindow {
                            native.makeKeyAndOrderFront(nil)
                            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak native] in
                            guard self.isInteractionCurrent(token) else { completion(.contextChanged); return }
                            completion(native?.isKeyWindow == true ? .focused : .createdHere)
                        }
                    }
                } else {
                    let ok = performNow(window: target, display: display, displays: displays, toggleFocused: false,
                                        allowAppFallback: false, expectedLaunch: expected, token: token)
                    DispatchQueue.main.async { completion(ok ? .focused : .createdHere) }
                }
                return
            }
            if pid != getpid(), moveMode == .entireProcess, !scope.globalPIDs.contains(pid), app.activationPolicy == .regular,
               let inventory = SpatialDockSpaceScope.ordinaryInventory(displays: displays, pid: pid),
               let owned = SpatialDockSpaceScope.processOwnedWindowIDs(pid: pid),
               let ids = inventory.processMoveIDs(pid: pid, currentSpace: space, display: display,
                                                  allOwnedIDs: owned, reverseSpaces: { SpatialDockSpaceScope.spaces(for: [$0]) }),
               !ids.isDisjoint(with: Set(metadata.records.keys).subtracting(prior)),
               pinnedContextCurrent(pid: pid, expected: expected, token: token, display: display, displays: displays, space: space),
               FinderXAssignProcessToSpace(pid, space) == 0 {
                pollPinnedProcessMove(ids, app: app, display: display, displays: displays, space: space,
                                      expected: expected, token: token, started: ProcessInfo.processInfo.systemUptime, completion: completion)
                return
            }
            if pid != getpid(), moveMode == .singleWindow, !scope.globalPIDs.contains(pid), AXIsProcessTrusted() {
                let fresh = Set(metadata.records.keys).subtracting(prior)
                if fresh.count == 1, let id = fresh.first,
                   let inventory = SpatialDockSpaceScope.ordinaryInventory(displays: displays, pid: pid),
                   let reverse = SpatialDockSpaceScope.spaces(for: [id]), reverse.count == 1,
                   let source = reverse.first, source != space,
                   let window = inventory.target(id: id, pid: pid, bounds: nil, reverseSpaces: reverse),
                   let handles = DockWindowActionExecutor.windows(of: DockWindowActionExecutor.makeAXApp(pid)) {
                    let matches = handles.filter { DockWindowActionExecutor.isStandard($0) && SpatialDockAXWindowID.read($0) == id }
                    if matches.count == 1, let handle = matches.first {
                        var full: CFTypeRef?
                        _ = AXUIElementCopyAttributeValue(handle, "AXFullScreen" as CFString, &full)
                        if (full as? NSNumber)?.boolValue != true,
                           pinnedContextCurrent(pid: pid, expected: expected, token: token, display: display, displays: displays, space: space),
                           SpatialDockSpaceScope.spaces(for: [id]) == reverse,
                           FinderXRequestWindowSpaceMove(id, space) {
                            pollPinnedMove(window, handle: handle, app: app, display: display, displays: displays, space: space,
                                           expected: expected, token: token, deadline: ProcessInfo.processInfo.systemUptime + 2.0,
                                           completion: completion)
                            return
                        }
                    }
                }
            }
        }
        guard ProcessInfo.processInfo.systemUptime < deadline else { DispatchQueue.main.async { completion(.notCreatedHere) }; return }
        // Release the indexing queue between probes; regular Dock refreshes
        // should not be blocked by an app taking time to create its window.
        queue.asyncAfter(deadline: .now() + 0.20) { [self] in
            pollPinnedWindow(pid: pid, display: display, displays: displays, space: space, prior: prior,
                             expected: expected, token: token, deadline: deadline, moveMode: moveMode, completion: completion)
        }
    }

    /// User clicked a current-Space running app whose window is not in the
    /// on-screen list (e.g. Stage Manager, hidden, or externally minimized).
    /// Revalidate live Space membership, then prefer an exact AX target.
    func activateScopedApp(pid:pid_t,display:CGDirectDisplayID,displays:[SpatialDockDisplay],
                           expectedIdentity:SpatialDockProcessIdentity,token:UInt64,expectedSpace:UInt64?=nil,
                           allowReopenFallback: Bool = true,
                           requiresUnlistedAvailability: Bool = false,
                           completion:@escaping @MainActor @Sendable (Bool)->Void) {
        if pid == getpid() {
            queue.async { [self] in
                guard isInteractionCurrent(token),
                      let scope=SpatialDockSpaceScope.membership(displays:displays,pids:[pid],includeFullscreen:requiresUnlistedAvailability),
                      expectedSpace==nil || scope.activeIDs[display]==expectedSpace,
                      scope.apps[display]?.contains(pid)==true,
                      !requiresUnlistedAvailability || scope.permitsUnlistedApp(pid:pid,display:display,expectedSpace:expectedSpace)
                      else{DispatchQueue.main.async{completion(false)};return}
                let ids=scope.assignedIDs(pid:pid,display:display)
                let single=scope.desktops.count==1 && scope.desktops.first?.ordinaryCount==1
                DispatchQueue.main.async {
                    guard self.isInteractionCurrent(token) else{completion(false);return}
                    let candidates = NSApp.windows.filter { window in
                        guard !(window is NSPanel), !window.styleMask.contains(.fullScreen),
                              let id = SpatialDockPolicy.windowID(for: window.windowNumber) else { return false }
                        return ids?.contains(id) == true || (allowReopenFallback && single && window.isMiniaturized)
                    }
                    if let native=candidates.first(where:{$0.isMiniaturized}) ?? candidates.first(where:{$0.isVisible}) {
                        if native.isMiniaturized {native.deminiaturize(nil)}
                        NSApp.activate(ignoringOtherApps:true);native.makeKeyAndOrderFront(nil);completion(true)
                    } else if allowReopenFallback, (single || requiresUnlistedAvailability),let delegate=AppDelegate.shared {
                        _=delegate.applicationShouldHandleReopen(NSApp,hasVisibleWindows:NSApp.windows.contains{$0.isVisible && !$0.isMiniaturized && !($0 is NSPanel)})
                        NSApp.activate(ignoringOtherApps:true);completion(true)
                    } else {completion(false)}
                }
            }
            return
        }
        queue.async { [self] in
            let success=activateScopedAppNow(pid:pid,display:display,displays:displays,expectedIdentity:expectedIdentity,token:token,expectedSpace:expectedSpace,allowReopenFallback:allowReopenFallback,requiresUnlistedAvailability:requiresUnlistedAvailability)
            DispatchQueue.main.async {completion(success)}
        }
    }

    private func activateScopedAppNow(pid:pid_t,display:CGDirectDisplayID,displays:[SpatialDockDisplay],
                                      expectedIdentity:SpatialDockProcessIdentity,token:UInt64,expectedSpace:UInt64?,allowReopenFallback: Bool = true,requiresUnlistedAvailability: Bool = false)->Bool {
        guard pid != getpid(),isInteractionCurrent(token),
              let app=NSRunningApplication(processIdentifier:pid),SpatialDockProcessIdentity.read(app)==expectedIdentity,
              let scope=SpatialDockSpaceScope.membership(displays:displays,pids:[pid],includeFullscreen:requiresUnlistedAvailability),
              expectedSpace==nil || scope.activeIDs[display]==expectedSpace,
              scope.apps[display]?.contains(pid)==true,
              !requiresUnlistedAvailability || scope.permitsUnlistedApp(pid:pid,display:display,expectedSpace:expectedSpace),
              let desktop=scope.desktops.first(where:{$0.display==display}),desktop.isOrdinary else{return false}
        let singleOrdinary = scope.desktops.count==1 && desktop.ordinaryCount==1
        let workspaceIDs=scope.assignedIDs(pid:pid,display:display)
        let exactGlobalIDs = scope.globalWindowIDs.filter { scope.windowPIDs[$0] == pid }
        if !requiresUnlistedAvailability, AXIsProcessTrusted(),
           let ids=SpatialDockSpaceScope.windowIDs(regularPIDs:[pid])?[pid],
           let handles=DockWindowActionExecutor.windows(of:DockWindowActionExecutor.makeAXApp(pid)) {
            let idsSet=Set(ids)
            let start=ProcessInfo.processInfo.systemUptime
            for handle in handles {
                guard isInteractionCurrent(token),ProcessInfo.processInfo.systemUptime-start<0.55 else{break}
                AXUIElementSetMessagingTimeout(handle,0.12)
                guard DockWindowActionExecutor.isStandard(handle),
                      let id=SpatialDockAXWindowID.read(handle),idsSet.contains(id),
                      ((workspaceIDs?.contains(id) ?? (allowReopenFallback && singleOrdinary)) || exactGlobalIDs.contains(id)) else{continue}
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
        guard allowReopenFallback,isInteractionCurrent(token),SpatialDockProcessIdentity.read(app)==expectedIdentity,
              (requiresUnlistedAvailability || SpatialDockSpaceScope.explicitlyGlobal(app) ||
                SpatialDockSpaceScope.permitsAppReopen(pid:pid,display:display,scope:scope,displays:displays)) else{return false}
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
