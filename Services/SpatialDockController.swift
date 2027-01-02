import AppKit
import CoreGraphics
import ApplicationServices

/// One model and one enumeration regardless of monitor count. The optional
/// native-Dock lease is kept separate from ordinary Space and preview rendering.
@MainActor
final class SpatialDockController {
    static let shared = SpatialDockController()
    private let index = SpatialDockWindowIndex()
    private var panels: [CGDirectDisplayID: SpatialDockPanel] = [:]
    private var owners: [CGWindowID: CGDirectDisplayID] = [:]
    private var order: [CGDirectDisplayID: [pid_t]] = [:]
    private var appIdentities: [pid_t: SpatialDockProcessIdentity] = [:]
    private var icons: [pid_t: CGImage] = [:]
    private var lastDisplayGeometry:[SpatialDockDisplay]=[]
    private var applications: [SpatialDockAppDescriptor] = []
    private let pinStore = SpatialDockPinsStore()
    private let folderStacks = SpatialDockFolderStacks()
    private let trashMonitor = SpatialDockTrashMonitor()
    private var trashIcons: [SpatialDockTrashState: CGImage] = [:]
    private var folderGrid:SpatialDockFolderGrid?
    private var folderMenu:GlassMorphMenu?
    private var folderBrowserGeneration:UInt64=0
    private var pins: [SpatialDockPin]?
    private var pinIcons: [String: CGImage] = [:]
    private let iconQueue = DispatchQueue(label: "com.local.FinderX.spatialDock.icons", qos: .userInitiated)
    private var pendingPinIconPaths: Set<String> = []
    private var pendingAppIconPIDs: Set<pid_t> = []
    private var unresolvedPinIconPaths: Set<String> = []
    private var unresolvedAppIconPIDs: Set<pid_t> = []
    private var lastSnapshot: SpatialDockSnapshot?
    // Separate pixels from authority; even while a provisional picture is
    // visible the old accepted model remains the identity watchdog baseline.
    private var presentedPreview: SpatialDockSnapshot?
    private var provisionalOrder: [CGDirectDisplayID:[pid_t]]?
    private var lastCompleteSnapshotAt: TimeInterval = 0
    private var lastCompleteIdentities: [pid_t:SpatialDockProcessIdentity] = [:]
    private var mediaToken: UUID?
    private var mediaTrack: SpatialMediaTrack?
    private var mediaIdleSource: SpatialMediaSource?
    private var lastMediaSource:SpatialMediaSource?
    private let activityStore=SpatialDockActivityStore()
    private var activityPreferences=SpatialDockActivityPreferences()
    private var activitySnapshots:[SpatialDockActivityKind:SpatialDockActivitySnapshot]=[:]
    private let transferShelf=SpatialDockTransferShelfProvider()
    private let agentActivity=SpatialDockAgentProvider()
    private let systemActivity=SpatialDockSystemActivityProvider()
    private var providersRunning=false
    private var activityRenderWork:DispatchWorkItem?
    private var observerTokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var distributedTokens: [NSObjectProtocol] = []
    private var globalMouseUp: Any?
    private var localMouseUp: Any?
    private var dragStart: NSPoint?
    private var refreshTimer: Timer?
    private var spaceIdentityTimer: Timer?
    private var identityBurstUntil: TimeInterval = 0
    private var identityTimerInterval: TimeInterval = 0
    private var refreshTimerInterval: TimeInterval = 0
    private lazy var attentionReader = SpatialDockAttentionReader()
    private let nativeTileReader = SpatialDockNativeTileReader()
    private var nativeTileSnapshot = SpatialDockNativeTileSnapshot.empty
    private var nativeTileProbeInFlight = false
    private var nativeTileLastProbe: TimeInterval = -.infinity
    private var nativeTileRetention = SpatialDockNativeTileRetentionState()
    private var nativeTileGeneration: UInt64 = 0
    private var attentionRequests:[pid_t:SpatialDockProcessIdentity]=[:]
    private var attentionProbeInFlight=false
    private var attentionLastProbe:TimeInterval = -.infinity
    private var attentionRuntimeGeneration:UInt64=0
    private var spaceIdentityProbeInFlight = false
    private var spaceSerialFallbackInFlight = false
    private var observedTransitionDestination: [CGDirectDisplayID: UInt64]?
    private var observedTransitionDestinationAt:TimeInterval?
    private var refreshWork: DispatchWorkItem?
    private var refreshDeadline: TimeInterval?
    private var probeAttempt: UInt64 = 0
    private var scanning = false
    private var rescanQueued = false
    private var lifecycle: UInt64 = 0
    private var runtimeMode:SpatialDockMode = .off
    private var spaceTransition: SpatialDockSpaceTransition?
    private var pendingUnifiedIdentityStartedAt: TimeInterval?
    private var ordinaryRefreshAfter: TimeInterval = 0
    private var asleep = false
    private var displayAsleep = false
    private var sessionInactive = false
    private var locked = false
    private var menuOpen = false
    private weak var activeMenu: NSMenu?
    private var edgeGlobalMonitor: Any?
    private var edgeLocalMonitor: Any?
    private var edgeDisplays: [CGDirectDisplayID: CGRect] = [:]
    private var edgeCandidate: CGDirectDisplayID?
    private var edgeRevealedDisplay: CGDirectDisplayID?
    private var edgeDwellWork: DispatchWorkItem?
    private var edgeRetreatWork: DispatchWorkItem?
    private var lastEdgeRevealDiagnostic: String?
    private var lastLoggedUnifiedTopology: Bool?
    // 每个物理屏至多保留一块隐藏的非交互停放面板；超期 30 秒或触发内存压力时自动卸壳释放 IOSurface。
    private var parkedPanels: [CGDirectDisplayID: SpatialDockPanel] = [:]
    private var parkedReleaseWorks: [CGDirectDisplayID: DispatchWorkItem] = [:]

    private init() {}

    struct RuntimeSnapshot {
        let visiblePanels: Int
        let sampling: Bool
        let monitoringMouseUp: Bool
        let switchingSpace: Bool
        let interactivePanels: Int
    }
    var runtimeSnapshot: RuntimeSnapshot {
        RuntimeSnapshot(visiblePanels: panels.values.filter { $0.panel.isVisible }.count,
                        sampling: refreshTimer != nil,
                        monitoringMouseUp: globalMouseUp != nil || localMouseUp != nil,
                        switchingSpace: spaceTransition != nil,
                        interactivePanels: panels.values.filter { $0.panel.isVisible && !$0.panel.ignoresMouseEvents }.count)
    }

    #if DEBUG
    /// An isolated controller using the real panel, render and transaction
    /// entry points. No observers, timer, native window/Space mutation or
    /// real user application handles are installed by this test adapter.
    static func isolatedPreviewFixture(applications:[SpatialDockAppDescriptor])->SpatialDockController {
        let fixture=SpatialDockController()
        fixture.pins=[]
        fixture.runtimeMode=AppSettings.shared.spatialDockMode
        fixture.applications=applications
        fixture.lastDisplayGeometry=fixture.displaySnapshot()
        return fixture
    }
    func fixtureBeginPreview(destination:[CGDirectDisplayID:UInt64],at:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        beginSpaceTransition(at:at,trigger:.topology,destination:destination)
        cancelPendingRefresh()
    }
    func fixturePresentPreview(_ snapshot:SpatialDockSnapshot) { presentSpacePreview(snapshot,observedAt:ProcessInfo.processInfo.systemUptime) }
    func fixtureCommitPreview(_ snapshot:SpatialDockSnapshot?) { commit(snapshot);cancelPendingRefresh() }
    func fixtureCommitUnifiedIdentity(_ snapshot: SpatialDockSnapshot) { commitUnifiedIdentity(snapshot);cancelPendingRefresh() }
    var fixtureGeometryPending: Bool { lastSnapshot?.unifiedGeometryPending == true }
    func fixtureParkedPanel(display: CGDirectDisplayID) -> SpatialDockPanel? { parkedPanels[display] }
    func fixtureActivePanel(display: CGDirectDisplayID) -> SpatialDockPanel? { panels[display] }

    var fixtureMainTraceObserver: ((String) -> Void)?

    func fixtureReconcileScopeMode() {
        reconcileScopeMode(AppSettings.shared.spatialDockMode);cancelPendingRefresh()
    }
    func fixtureExpirePreview() { probeSpaceIdentity();cancelPendingRefresh() }
    func fixturePreviewBar(display:CGDirectDisplayID)->SpatialDockBarView? { panels[display]?.bar }
    func fixturePinActivity(_ activity:SpatialDockActivitySnapshot) {
        _=activityPreferences.pin(activity.kind)
        activitySnapshots[activity.kind]=activity
    }
    func fixtureSetAttentionIdentities(_ identities:[pid_t:SpatialDockProcessIdentity]) {appIdentities=identities}
    func fixtureAcceptAttention(_ result:[pid_t:SpatialDockProcessIdentity]) {applyAttentionResult(result)}
    func fixturePreviewState(display:CGDirectDisplayID,pid:pid_t)->(confirmed:UInt64?,presented:UInt64?,visible:Bool,interactive:Bool,ids:[SpatialDockRailID],tile:ObjectIdentifier?) {
        let panel=panels[display]
        return (lastSnapshot?.activeSpaceIDs[display],presentedPreview?.activeSpaceIDs[display],
                panel?.panel.isVisible == true,panel?.panel.ignoresMouseEvents == false,
                panel?.bar.railItemIDs ?? [],panel?.bar.membershipObjectID(for:pid))
    }
    #endif

    static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private var nativeHideEligible: Bool {
        let settings = AppSettings.shared
        return SpatialNativeDockVisibilityPolicy.eligible(enabled: settings.spatialDockHidesNativeDock,
            mode: settings.spatialDockMode, displayCount: NSScreen.screens.count,
            supported: SpatialNativeDockLease.isSupported, accessibility: AXIsProcessTrusted())
    }

    private var requested: Bool { AppSettings.shared.spatialDockEnabled }
    private var shouldRun: Bool {
        AppSettings.shared.spatialDockMode.runs(displayCount: NSScreen.screens.count)
            && !asleep && !displayAsleep && !sessionInactive && !locked
    }

    private func reconcileScopeMode(_ mode:SpatialDockMode) {
        guard runtimeMode != mode else{return}
        let prior=runtimeMode
        runtimeMode=mode
        guard prior.enabled,mode.enabled,shouldRun else{return}
        // The old rail remains visible but cannot act while the new scope is
        // established. If the native query fails, the existing transition
        // deadline restores the native Dock instead of leaving both absent.
        invalidateModel()
        menuOpen=false
        cancelPendingRefresh()
        spaceTransition=SpatialDockSpaceTransition(startedAt:ProcessInfo.processInfo.systemUptime)
        for panel in panels.values {
            panel.setScopeInteractionEnabled(false,preserveViewport:mode == .unified)
        }
        requestRefresh(delay:0)
    }

    func syncRunningState() {
        reconcileScopeMode(AppSettings.shared.spatialDockMode)
        if requested {
            installObservers()
            reconcileRuntime()
        } else { stop() }
    }

    func stop() {
        SpatialNativeDockVisibility.shared.setDesired(false)
        // Default-off must not enqueue work on every normal app activation.
        guard !observerTokens.isEmpty || refreshTimer != nil || !panels.isEmpty || !parkedPanels.isEmpty else { return }
        suspendRuntime()
        for (center, token) in observerTokens { center.removeObserver(token) }
        observerTokens.removeAll()
        for token in distributedTokens { DistributedNotificationCenter.default().removeObserver(token) }
        distributedTokens.removeAll()
        asleep = false; displayAsleep = false; sessionInactive = false; locked = false
    }

    private func installObservers() {
        guard observerTokens.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter
        let events: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification
        ]
        for name in events {
            let token = ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                // This event is already delivered on the main operation
                // queue. Invalidate the old Space's interactions immediately,
                // rather than waiting behind a second main-actor enqueue.
                if note.name == NSWorkspace.activeSpaceDidChangeNotification {
                    let notifiedAt = ProcessInfo.processInfo.systemUptime
                    MainActor.assumeIsolated { self?.beginSpaceTransition(at: notifiedAt) }
                } else {
                    Task { @MainActor in self?.workspaceEvent(note.name) }
                }
            }
            observerTokens.append((ws, token))
        }
        let nc = NotificationCenter.default
        let screenToken = nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.screenChanged() }
        }
        observerTokens.append((nc, screenToken))
        let nativeToken = nc.addObserver(forName: SpatialNativeDockVisibility.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.nativeVisibilityChanged() }
        }
        observerTokens.append((nc, nativeToken))
        let activityToken = nc.addObserver(forName: SpatialDockActivityStore.didChange,
                                           object: activityStore.defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadActivities() }
        }
        observerTokens.append((nc, activityToken))
        let powerToken = nc.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange,
                                        object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncPollingCadence() }
        }
        observerTokens.append((nc, powerToken))
        let memoryToken = nc.addObserver(forName: .finderXReclaimTransientMemory,
                                         object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.reclaimTransientMemory() }
        }
        observerTokens.append((nc, memoryToken))
        for (name, value) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            let token = DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.locked = value; self?.reconcileRuntime() }
            }
            distributedTokens.append(token)
        }
    }

    private func workspaceEvent(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.willSleepNotification: asleep = true
        case NSWorkspace.didWakeNotification: asleep = false
        case NSWorkspace.screensDidSleepNotification: displayAsleep = true
        case NSWorkspace.screensDidWakeNotification: displayAsleep = false
        case NSWorkspace.sessionDidResignActiveNotification: sessionInactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionInactive = false
        case NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification:
            trashMonitor.refresh()
            armIdentityBurst()
            requestRefresh()
            return
        case NSWorkspace.activeSpaceDidChangeNotification:
            beginSpaceTransition()
            return
        default:
            armIdentityBurst()
            requestRefresh()
            return
        }
        reconcileRuntime()
        armIdentityBurst()
        requestRefresh()
    }

    private func beginSpaceTransition(at notifiedAt: TimeInterval = ProcessInfo.processInfo.systemUptime,
                                      trigger: SpatialDockSpaceTransition.Trigger = .workspace,
                                      destination: [CGDirectDisplayID: UInt64]? = nil) {
        guard shouldRun else { return }
        // Only an independently observed native destination may permit a
        // return to the prior ID without waiting for conservative settle.
        // Public events do not say whether they are delayed duplicates or
        // new gestures, so matching public samples still need confirmation.
        let allowsMatching = trigger == .topology && destination != nil
        pendingUnifiedIdentityStartedAt = nil
        observedTransitionDestination = destination
        observedTransitionDestinationAt = destination == nil ? nil:notifiedAt
        // Fullscreen auxiliary rails never ride a native Space slide.
        stopEdgeReveal(restoreOrdinary: false)
        ordinaryRefreshAfter = 0
        // Notifications identify a transition, but not the destination Space
        // or display. Keep the existing presentation on unaffected monitors
        // while invalidating all possible stale interactions immediately.
        closeFolderBrowser()
        activeMenu?.cancelTracking(); activeMenu = nil; menuOpen = false
        lifecycle &+= 1
        index.invalidate(preserveScopedParked:true) // confirmed records retain their original Space, never another one
        cancelPendingRefresh()
        scanning = false; rescanQueued = false; spaceSerialFallbackInFlight = false
        spaceTransition = SpatialDockSpaceTransition(startedAt: notifiedAt, trigger: trigger, allowsMatchingAuthoritative: allowsMatching)
        armIdentityBurst()
        for panel in panels.values {
            panel.setScopeInteractionEnabled(false,preserveViewport:AppSettings.shared.spatialDockMode == .unified)
        }
        requestRefresh(delay: 0)
    }

    private func probeSpaceIdentity() {
        // The safety deadline does not depend on a potentially blocked
        // WindowServer/AX probe completing and returning to the main queue.
        if var transition = spaceTransition, transition.retireStalePresentationIfNeeded(now: ProcessInfo.processInfo.systemUptime) {
            spaceTransition = transition
            retireStaleSpacePresentation()
        }
        // This watchdog supplements late/missing public notifications. The
        // cheap read waits for neither the AX queue nor a full window scan.
        // While disabled/suspended it does no work. During a transition it
        // can invalidate a previously observed destination (rapid A→B→C)
        // before the public notification for C has arrived.
        guard refreshTimer != nil, !spaceIdentityProbeInFlight,
              let snapshot = lastSnapshot, (snapshot.authoritativeSpace || snapshot.unifiedTopology), !snapshot.activeSpaceIDs.isEmpty,
              !lastDisplayGeometry.isEmpty else { return }
        let baseline = snapshot.activeSpaceIDs
        let current = lifecycle
        spaceIdentityProbeInFlight = true
        let requestedAt=ProcessInfo.processInfo.systemUptime
        index.activeSpaceIdentity(displays: lastDisplayGeometry) { [weak self] observed, observedAt in
            guard let self else { return }
            self.spaceIdentityProbeInFlight = false
            guard self.lifecycle == current, self.lastSnapshot?.activeSpaceIDs == baseline,
                  let observed, SpatialDockSpaceTransition.isCompleteIdentity(observed, relativeTo: baseline) else { return }
            if self.spaceTransition != nil {
                if let destination = self.observedTransitionDestination {
                    // A read submitted before the latest independently
                    // validated preview may arrive later on the main actor.
                    // Ignore it rather than interpreting old A as B→A.
                    guard SpatialDockSpaceTransition.isFreshIdentityObservation(requestedAt:requestedAt,
                        latestObservedAt:self.observedTransitionDestinationAt),observed != destination else{return}
                    self.beginSpaceTransition(at: observedAt, trigger: .topology, destination: observed)
                } else if observed != baseline {
                    self.observedTransitionDestination = observed
                    self.observedTransitionDestinationAt=observedAt
                    if !self.scanning {
                        self.cancelPendingRefresh()
                        self.requestRefresh(delay: 0)
                    }
                }
            } else if observed != baseline {
                self.beginSpaceTransition(at: observedAt, trigger: .topology, destination: observed)
            }
        }
    }

    private func screenChanged() {
        let geometry=displaySnapshot()
        if SpatialDockDisplay.samePhysicalGeometry(geometry, lastDisplayGeometry) {
            let insetChanged = geometry != lastDisplayGeometry
            lastDisplayGeometry = geometry
            armIdentityBurst()
            requestRefresh(delay: insetChanged ? 0 : 0.12);return
        }
        lastDisplayGeometry=geometry
        invalidateModel()
        for panel in panels.values { panel.close() }
        panels.removeAll()
        DynamicIslandHUD.shared.setDockTransferVisible(false)
        DynamicIslandHUD.shared.setDockMusicVisible(false)
        reconcileRuntime()
    }

    private func invalidateModel() {
        stopEdgeReveal(restoreOrdinary: false, discardParked: true)
        lastEdgeRevealDiagnostic = nil
        SpatialDockWorkArea.shared.clear()
        closeFolderBrowser()
        activeMenu?.cancelTracking()
        activeMenu = nil
        lifecycle &+= 1
        index.invalidate()
        owners.removeAll(); order.removeAll(); lastSnapshot=nil
        presentedPreview=nil;provisionalOrder=nil;lastCompleteSnapshotAt=0;lastCompleteIdentities.removeAll()
        cancelPendingRefresh()
        scanning = false; rescanQueued = false; spaceTransition = nil; pendingUnifiedIdentityStartedAt = nil; ordinaryRefreshAfter = 0
        spaceSerialFallbackInFlight = false; observedTransitionDestination = nil;observedTransitionDestinationAt=nil
    }

    private func nativeVisibilityChanged() {
        let active = SpatialNativeDockVisibility.shared.active
        if !active { stopEdgeReveal(restoreOrdinary: true); SpatialDockWorkArea.shared.clear() }
        for panel in panels.values { panel.setNativeDockSuppressed(active) }
        armIdentityBurst()
        requestRefresh()
    }

    private var isIdentityBurstActive: Bool {
        spaceTransition != nil || ProcessInfo.processInfo.systemUptime < identityBurstUntil
    }

    private var hasVisiblePanel: Bool {
        panels.values.contains { $0.panel.isVisible && !$0.edgeHidden }
    }

    /// 触发空间身份高频突发探测窗口；窗口结束后若空间稳定则自动降频至低频宽容差兜底。
    private func armIdentityBurst(duration: TimeInterval = SpatialDockSpaceTransition.identityBurstWindow) {
        let target = ProcessInfo.processInfo.systemUptime + duration
        if target > identityBurstUntil {
            identityBurstUntil = target
        }
        syncPollingCadence()
    }

    /// 按当前是否处于空间切换/交互突发窗口以及系统低电量状态，动态调整轮询频率与容差。
    private func syncPollingCadence() {
        guard shouldRun, refreshTimer != nil || spaceIdentityTimer != nil else { return }
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let burst = isIdentityBurstActive

        let desiredRefreshInterval: TimeInterval
        let desiredRefreshTolerance: TimeInterval
        if burst {
            desiredRefreshInterval = SpatialDockSpaceTransition.activeRefreshInterval
            desiredRefreshTolerance = 0.4
        } else if lowPower {
            desiredRefreshInterval = SpatialDockSpaceTransition.lowPowerIdleRefreshInterval
            desiredRefreshTolerance = 2.5
        } else {
            desiredRefreshInterval = SpatialDockSpaceTransition.idleRefreshInterval
            desiredRefreshTolerance = 1.5
        }

        if refreshTimer == nil || abs(refreshTimerInterval - desiredRefreshInterval) >= 0.01 {
            refreshTimer?.invalidate()
            refreshTimerInterval = desiredRefreshInterval
            let timer = Timer.scheduledTimer(withTimeInterval: desiredRefreshInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.shouldRun else { return }
                    self.trashMonitor.refresh()
                    if self.refreshWork == nil { self.refresh() }
                    self.syncPollingCadence()
                }
            }
            timer.tolerance = desiredRefreshTolerance
            refreshTimer = timer
        }

        let desiredIdentityInterval: TimeInterval
        let desiredIdentityTolerance: TimeInterval
        if burst {
            desiredIdentityInterval = SpatialDockSpaceTransition.identityWatchInterval
            desiredIdentityTolerance = 0.03
        } else if lowPower {
            desiredIdentityInterval = SpatialDockSpaceTransition.lowPowerIdleIdentityWatchInterval
            desiredIdentityTolerance = 1.2
        } else {
            desiredIdentityInterval = SpatialDockSpaceTransition.idleIdentityWatchInterval
            desiredIdentityTolerance = 0.8
        }

        if spaceIdentityTimer == nil || abs(identityTimerInterval - desiredIdentityInterval) >= 0.01 {
            spaceIdentityTimer?.invalidate()
            identityTimerInterval = desiredIdentityInterval
            let identityTimer = Timer(timeInterval: desiredIdentityInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.probeSpaceIdentity()
                    self.probeAttention()
                    self.probeNativeTiles()
                    // 突发窗口到期且空间已稳定时自动回落至静默低频兜底，消除空闲 6.25Hz 空转。
                    self.syncPollingCadence()
                }
            }
            identityTimer.tolerance = desiredIdentityTolerance
            RunLoop.main.add(identityTimer, forMode: .common)
            spaceIdentityTimer = identityTimer
        }
    }

    private func reconcileRuntime() {
        // Sleep/lock do not cause a needless pair of Dock restarts. Off, a
        // single-display fallback in multi-only mode, and lost AX permission do.
        if !nativeHideEligible { SpatialNativeDockVisibility.shared.setDesired(false) }
        guard shouldRun else { suspendRuntime(); return }
        if pins == nil {
            let imported = pinStore.loadOrImport(persist:true)
            if Bundle.main.bundleIdentifier == "com.local.FinderX",
               let own = SpatialDockPin.make(url:Bundle.main.bundleURL,kind:.application,title:"Finder X",bundleID:"com.local.FinderX") {
                pins = SpatialDockPinsStore.replacingNativeFinder(in:imported,with:own)
                if pins != imported { pinStore.save(pins ?? []) }
            } else { pins = imported }
            prewarmPinIcons(pins ?? [])
        }
        folderStacks.didChange = { [weak self] in
            guard let self, self.shouldRun, self.spaceTransition == nil, !self.menuOpen,
                  let snapshot = self.lastSnapshot else { return }
            autoreleasepool { self.render(snapshot,animatedMembership:false) }
        }
        folderStacks.sync(pins:pins ?? [])
        trashMonitor.onChange = { [weak self] in
            guard let self, self.shouldRun else { return }
            let picture = self.trashArtwork()
            // Update only this existing tile across displays. The rail does
            // not relayout, magnify again, or re-enumerate windows.
            for panel in self.panels.values { panel.bar.updateTrashPicture(picture) }
        }
        trashMonitor.start()
        if !providersRunning {startActivities()}
        SpatialDockWorkArea.shared.onGeometryChange = { [weak self] in self?.requestRefresh(delay: 0) }
        if refreshTimer == nil {
            identityBurstUntil = ProcessInfo.processInfo.systemUptime + SpatialDockSpaceTransition.identityBurstWindow
            // 通过统一的动态节拍调度同时初始化 refreshTimer 与 spaceIdentityTimer，
            // 启动期进入 2 秒高频突发探测窗口，稳定后自动降频至低频宽容差兜底。
            let placeholder = Timer(timeInterval: SpatialDockSpaceTransition.activeRefreshInterval, repeats: false) { _ in }
            refreshTimer = placeholder
            refreshTimerInterval = -1
            identityTimerInterval = -1
            syncPollingCadence()
            // 仅在完整拖拽结束后触发窗口成员刷新；普通点击已有应用激活/隐藏通知。
            globalMouseUp = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                let down=event.type == .leftMouseDown
                let point=NSEvent.mouseLocation
                Task { @MainActor in self?.pointerEdge(down:down,point:point) }
            }
            localMouseUp = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown,.leftMouseUp]) { [weak self] event in
                let down=event.type == .leftMouseDown
                let point=NSEvent.mouseLocation
                Task { @MainActor in self?.pointerEdge(down:down,point:point) }
                return event
            }
            refresh()
        } else {
            armIdentityBurst()
            requestRefresh()
        }
    }

    private func startActivities() {
        guard !providersRunning else{return}
        providersRunning=true;activityPreferences=activityStore.load()
        transferShelf.onChange={[weak self] values in self?.receiveActivities(values,kinds:[.transfer,.shelf])}
        agentActivity.onChange={[weak self] values in self?.receiveActivities(values,kinds:[.agent])}
        systemActivity.onChange={[weak self] values in self?.receiveActivities(values,kinds:[.calendar,.pressure])}
        reconcileActivitySources()
    }
    private func reconcileActivitySources(_ demand: SpatialDockActivitySourceDemand? = nil) {
        guard providersRunning else{return}
        let demand = demand ?? SpatialDockActivitySourceDemand(activityPreferences)
        let enabled = demand.enabled
        if enabled.contains(.transfer) || enabled.contains(.shelf) {
            transferShelf.start(showsShelfCountdown: enabled.contains(.shelf))
        } else { transferShelf.stop() }
        if enabled.contains(.agent){agentActivity.start()}else{agentActivity.stop()}
        systemActivity.start(demand: demand)
        if enabled.contains(.music) {
            let pinned = demand.keepsMusicPaused
            if let mediaToken {
                SpatialDockMediaService.shared.setKeepsPaused(pinned, for: mediaToken)
            } else {
                mediaToken=SpatialDockMediaService.shared.subscribe(keepsPaused: pinned) { [weak self] track, idleSource in
                    guard let self, self.mediaTrack != track || self.mediaIdleSource != idleSource else{return}
                    let trackChanged = self.mediaTrack != track
                    self.mediaTrack=track
                    self.mediaIdleSource=idleSource
                    // A detected running player with no track is not a
                    // presentation change; keep its hint for routing only.
                    guard trackChanged else { return }
                    if let track {self.lastMediaSource=track.source}
                    // Playback feedback should not queue behind file-transfer progress.
                    if self.providersRunning, self.shouldRun, !self.menuOpen, self.spaceTransition == nil,
                       let track, self.panels.values.contains(where: { $0.bar.hasMediaControls }) {
                        for panel in self.panels.values { panel.bar.updatePlayback(track) }
                    } else { self.scheduleActivityRender() }
                }
            }
        } else {
            if let mediaToken {SpatialDockMediaService.shared.unsubscribe(mediaToken);self.mediaToken=nil}
            mediaTrack=nil; mediaIdleSource=nil
        }
    }

    private func receiveActivities(_ values:[SpatialDockActivitySnapshot],kinds:Set<SpatialDockActivityKind>) {
        guard providersRunning else{return}
        var next=activitySnapshots
        for kind in kinds {next.removeValue(forKey:kind)}
        for value in values where kinds.contains(value.kind) {next[value.kind]=value}
        guard next != activitySnapshots else{return}
        activitySnapshots=next;scheduleActivityRender()
    }
    private func scheduleActivityRender() {
        guard providersRunning,activityRenderWork==nil,lastSnapshot != nil else{return}
        let work=DispatchWorkItem{[weak self] in
            guard let self else{return};self.activityRenderWork=nil
            guard self.shouldRun,self.spaceTransition==nil,!self.menuOpen,let snapshot=self.lastSnapshot else{return}
            autoreleasepool {
                if !self.refreshActivityContent(snapshot) {
                    // A content-only tick may update in place during motion;
                    // a changed activity selection waits until the glass
                    // geometry settles instead of interrupting its animation.
                    if ProcessInfo.processInfo.systemUptime < self.ordinaryRefreshAfter {
                        self.scheduleActivityRender()
                    } else {
                        self.render(snapshot, animatedMembership: false)
                    }
                }
            }
        }
        activityRenderWork=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:work)
    }

    /// Activity ticks cannot change the window index or pinned/folder model.
    /// Reuse each existing panel's last authoritative frame while its activity
    /// kinds stay the same; a changed selection falls back to the full render.
    private func refreshActivityContent(_ snapshot: SpatialDockSnapshot) -> Bool {
        guard !snapshot.unifiedGeometryPending else { return false }
        let screens = NSScreen.screens
        let ordinaryIDs = Set(screens.compactMap(Self.displayID)).subtracting(snapshot.blockedDisplays)
        let ids = ordinaryIDs.union(edgeRevealedDisplay.map { [$0] } ?? [])
        guard !ids.isEmpty, ids == Set(panels.keys) else { return false }
        let mouse = NSEvent.mouseLocation
        let activeScreen = screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let foregroundPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let activeID = snapshot.windows.first { !$0.minimized && $0.pid == foregroundPID }.flatMap { owners[$0.id] }
            ?? activeScreen.flatMap(Self.displayID)
        let pinned = activityPreferences.prefersDetailedMusic
        for (id, panel) in panels {
            guard let width = panel.activityContentWidth else { return false }
            let activities = selectedActivities(width: width, includeAutomatic: id == activeID)
            let track = activities.contains(where: { $0.kind == .music }) ? mediaTrack : nil
            guard panel.refreshActivityContent(media: track, activities: activities, musicPinned: pinned) else { return false }
        }
        DynamicIslandHUD.shared.setDockTransferVisible(isShowingActivity(.transfer) && activitySnapshots[.transfer]?.active == true)
        DynamicIslandHUD.shared.setDockMusicVisible(isShowingActivity(.music))
        return true
    }
    private func stopActivities() {
        providersRunning=false;activityRenderWork?.cancel();activityRenderWork=nil
        transferShelf.onChange=nil;agentActivity.onChange=nil;systemActivity.onChange=nil
        transferShelf.stop();agentActivity.stop();systemActivity.stop();activitySnapshots.removeAll()
        DynamicIslandHUD.shared.setDockTransferVisible(false)
        DynamicIslandHUD.shared.setDockMusicVisible(false)
    }
    func isShowingActivity(_ kind:SpatialDockActivityKind)->Bool {
        guard shouldRun,spaceTransition==nil else{return false}
        return panels.values.contains{$0.panel.isVisible && $0.bar.visibleActivityKinds.contains(kind)}
    }
    private func selectedActivities(width:CGFloat, includeAutomatic: Bool)->[SpatialDockActivitySnapshot] {
        var snapshots=Array(activitySnapshots.values)
        if let mediaTrack {snapshots.append(.playing(mediaTrack))}
        return SpatialDockActivityPolicy.select(snapshots, preferences: activityPreferences,
            limit: SpatialDockActivityPolicy.capacity(width: width), includeAutomatic: includeAutomatic)
    }

    private func pointerEdge(down:Bool,point:NSPoint) {
        if down {dragStart=point;return}
        defer{dragStart=nil}
        guard let start=dragStart, hypot(point.x-start.x,point.y-start.y)>=12 else{return}
        armIdentityBurst()
        requestRefresh()
    }

    private func suspendRuntime() {
        nativeTileGeneration &+= 1
        nativeTileSnapshot = .empty
        nativeTileLastProbe = -.infinity
        nativeTileRetention.reset()
        attentionRuntimeGeneration &+= 1
        attentionRequests.removeAll()
        attentionLastProbe = -.infinity
        stopEdgeReveal(restoreOrdinary: false, discardParked: true)
        SpatialDockWorkArea.shared.clear()
        guard refreshTimer != nil || spaceIdentityTimer != nil || globalMouseUp != nil || localMouseUp != nil ||
                scanning || refreshWork != nil || !panels.isEmpty || !owners.isEmpty else { return }
        folderStacks.stop()
        trashMonitor.stop()
        trashIcons.removeAll()
        dragStart=nil
        refreshTimer?.invalidate(); refreshTimer = nil
        spaceIdentityTimer?.invalidate(); spaceIdentityTimer = nil
        identityBurstUntil = 0
        identityTimerInterval = 0
        refreshTimerInterval = 0
        if let mediaToken { SpatialDockMediaService.shared.unsubscribe(mediaToken); self.mediaToken=nil }
        mediaTrack=nil;mediaIdleSource=nil;stopActivities()
        if let globalMouseUp { NSEvent.removeMonitor(globalMouseUp); self.globalMouseUp = nil }
        if let localMouseUp { NSEvent.removeMonitor(localMouseUp); self.localMouseUp = nil }
        invalidateModel()
        autoreleasepool {
            for item in panels.values { item.close() }
            panels.removeAll()
            icons.removeAll(); lastDisplayGeometry=[]; appIdentities.removeAll(); applications.removeAll()
            pinIcons.removeAll(); pins=nil; lastSnapshot=nil
            pendingPinIconPaths.removeAll(); pendingAppIconPIDs.removeAll()
            unresolvedPinIconPaths.removeAll(); unresolvedAppIconPIDs.removeAll()
        }
    }

    /// Hidden rails own no window at the edge. These monitors observe
    /// pointer motion passively and never consume or synthesize events.
    private func reconcileEdgeReveal(snapshot: SpatialDockSnapshot, screens: [NSScreen]) {
        let native = SpatialNativeDockVisibility.shared.active && nativeHideEligible
        let fullscreen = SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: snapshot, nativeSuppressed: native)
        let ordinary: Set<CGDirectDisplayID> = native ? Set(screens.compactMap(Self.displayID).filter {
            !snapshot.blockedDisplays.contains($0) && SpatialDockWorkArea.shared.shouldRetreat(displayID: $0)
        }) : []
        let eligible = fullscreen.union(ordinary)
        if DebugLog.isEnabled {
            let summary = "native=\(native) topology=\(snapshot.unifiedTopology) authority=\(snapshot.authoritativeSpace) fullscreen=\(snapshot.fullscreenDisplays.sorted()) eligible=\(eligible.sorted()) transitioning=\(spaceTransition != nil)"
            if lastEdgeRevealDiagnostic != summary {
                lastEdgeRevealDiagnostic = summary
                DebugLog.info("SpatialDock", "edgeRevealEligibility " + summary)
            }
        }
        guard !eligible.isEmpty, spaceTransition == nil else {
            // Native Dock remains available when replacement is off. An
            // overlapping companion rail stays hidden rather than fighting it.
            stopEdgeReveal(restoreOrdinary: native)
            return
        }
        edgeDisplays = Dictionary(uniqueKeysWithValues: screens.compactMap { screen -> (CGDirectDisplayID, CGRect)? in
            guard let id = Self.displayID(screen), eligible.contains(id) else { return nil }
            return (id, screen.frame)
        })
        if let shown = edgeRevealedDisplay, edgeDisplays[shown] == nil {
            edgeRetreatWork?.cancel(); edgeRetreatWork = nil
            edgeRevealedDisplay = nil
            if let panel = panels[shown] {
                if panel.isFullscreenReveal { parkPanel(display: shown) }
                else { panel.showNormally() }
            }
        }
        if let candidate = edgeCandidate, edgeDisplays[candidate] == nil {
            edgeDwellWork?.cancel(); edgeDwellWork = nil; edgeCandidate = nil
        }
        if edgeGlobalMonitor == nil {
            edgeGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
                let point = NSEvent.mouseLocation
                // AppKit delivers both NSEvent monitor handlers on the
                // main thread; no Task per mouse movement to build up.
                MainActor.assumeIsolated { self?.edgePointerMoved(point) }
            }
        }
        if edgeLocalMonitor == nil {
            edgeLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
                let point = NSEvent.mouseLocation
                // AppKit delivers both NSEvent monitor handlers on the
                // main thread; no Task per mouse movement to build up.
                MainActor.assumeIsolated { self?.edgePointerMoved(point) }
                return event
            }
        }
        edgePointerMoved(NSEvent.mouseLocation)
    }

    /// Move the existing surface out of all active collections immediately.
    /// The short exit animation is generation guarded by the panel; reuse
    /// cancels it before new geometry or input can be published.
    private func parkPanel(display id: CGDirectDisplayID, animated: Bool = false) {
        guard let item = panels.removeValue(forKey: id) else { return }
        parkedReleaseWorks.removeValue(forKey: id)?.cancel()
        parkedPanels.removeValue(forKey: id)?.close()
        parkedPanels[id] = item
        item.parkForReuse(animated: animated)
        // 停放超 30 秒仍未复用时拆壳释放底层 NSPanel 显存，保留 bar 层级供后续 renewNativeSurface 零重建复用。
        let work = DispatchWorkItem { [weak self, weak item] in
            MainActor.assumeIsolated {
                guard let self, let item, self.parkedPanels[id] === item else { return }
                self.parkedReleaseWorks.removeValue(forKey: id)
                item.releaseBackingForParkedReuse()
            }
        }
        parkedReleaseWorks[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30.0, execute: work)
    }

    /// 响应系统内存压力通知：立即卸壳停放面板并裁剪非活跃光栅图标缓存。
    private func reclaimTransientMemory() {
        for (id, panel) in parkedPanels {
            parkedReleaseWorks.removeValue(forKey: id)?.cancel()
            panel.releaseBackingForParkedReuse()
        }
        let activePIDs = Set(appIdentities.keys)
        if !icons.isEmpty {
            icons = icons.filter { activePIDs.contains($0.key) }
        }
        let activePinPaths = Set((pins ?? []).map(\.path))
        if !pinIcons.isEmpty {
            pinIcons = pinIcons.filter { activePinPaths.contains($0.key) }
        }
    }

    private func stopEdgeReveal(restoreOrdinary: Bool, discardParked: Bool = false) {
        if let edgeGlobalMonitor { NSEvent.removeMonitor(edgeGlobalMonitor); self.edgeGlobalMonitor = nil }
        if let edgeLocalMonitor { NSEvent.removeMonitor(edgeLocalMonitor); self.edgeLocalMonitor = nil }
        edgeDwellWork?.cancel(); edgeDwellWork = nil
        edgeRetreatWork?.cancel(); edgeRetreatWork = nil
        edgeCandidate = nil; edgeRevealedDisplay = nil; edgeDisplays.removeAll()
        for (id, panel) in Array(panels) {
            if panel.isFullscreenReveal { parkPanel(display: id) }
            else if restoreOrdinary, panel.edgeHidden,
                    !SpatialDockWorkArea.shared.shouldRetreat(displayID: id) { panel.showNormally() }
        }
        if discardParked {
            for work in parkedReleaseWorks.values { work.cancel() }
            parkedReleaseWorks.removeAll()
            for panel in parkedPanels.values { panel.close() }
            parkedPanels.removeAll()
        } else {
            // A Space switch must synchronously finish any retiring overlay.
            for panel in parkedPanels.values where panel.panel.isVisible {
                panel.parkForReuse(animated: false)
            }
        }
    }

    private func edgePointerMoved(_ point: CGPoint) {
        guard shouldRun, spaceTransition == nil, !edgeDisplays.isEmpty,
              SpatialNativeDockVisibility.shared.active else { return }
        // Interior motion with no dwell/reveal in progress has no work.
        if edgeCandidate == nil, edgeRevealedDisplay == nil,
           !edgeDisplays.values.contains(where: { SpatialDockEdgeRevealPolicy.touchesBottom(point, of: $0) }) { return }
        let interactingWithMenu = menuOpen || folderGrid != nil || folderMenu != nil
        if let shown = edgeRevealedDisplay, let screen = edgeDisplays[shown], let item = panels[shown] {
            let retain = interactingWithMenu || DockHoverWindowListService.shared.retainsSpatialHover(owner: item.bar, point: point)
                || SpatialDockEdgeRevealPolicy.retains(point, screen: screen, dockFrame: item.panel.frame)
            if retain { edgeRetreatWork?.cancel(); edgeRetreatWork = nil }
            else if edgeRetreatWork == nil {
                let work = DispatchWorkItem { [weak self, weak item] in
                    guard let self, let item, self.edgeRevealedDisplay == shown else { return }
                    self.edgeRetreatWork = nil
                    guard !self.menuOpen, self.folderGrid == nil, self.folderMenu == nil,
                          let frame = self.edgeDisplays[shown],
                          !DockHoverWindowListService.shared.retainsSpatialHover(owner: item.bar, point: NSEvent.mouseLocation),
                          !SpatialDockEdgeRevealPolicy.retains(NSEvent.mouseLocation, screen: frame, dockFrame: item.panel.frame) else { return }
                    self.edgeRevealedDisplay = nil
                    if item.isFullscreenReveal {
                        self.parkPanel(display: shown, animated: true)
                    } else { item.hideForEdgeRetreat(animated: true) }
                    DynamicIslandHUD.shared.setDockTransferVisible(self.isShowingActivity(.transfer) && self.activitySnapshots[.transfer]?.active == true)
                    DynamicIslandHUD.shared.setDockMusicVisible(self.isShowingActivity(.music))
                }
                edgeRetreatWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + SpatialDockEdgeRevealPolicy.retreat, execute: work)
            }
        }
        let target = edgeDisplays.first { SpatialDockEdgeRevealPolicy.touchesBottom(point, of: $0.value) }?.key
        guard !interactingWithMenu, let target, target != edgeRevealedDisplay else {
            edgeDwellWork?.cancel(); edgeDwellWork = nil; edgeCandidate = nil; return
        }
        if edgeCandidate == target, edgeDwellWork != nil { return }
        edgeDwellWork?.cancel()
        edgeCandidate = target
        let expectedSpace = lastSnapshot?.activeSpaceIDs[target]
        let dwellStarted = ProcessInfo.processInfo.systemUptime
        DebugLog.info("SpatialDock", "edgeRevealDwellStart display=\(target)")
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.edgeCandidate == target else { return }
            self.edgeDwellWork = nil; self.edgeCandidate = nil
            guard self.shouldRun, self.spaceTransition == nil, !self.menuOpen,
                  SpatialNativeDockVisibility.shared.active, let snapshot = self.lastSnapshot,
                  snapshot.activeSpaceIDs[target] == expectedSpace, let frame = self.edgeDisplays[target],
                  SpatialDockEdgeRevealPolicy.touchesBottom(NSEvent.mouseLocation, of: frame) else {
                DebugLog.info("SpatialDock", "edgeRevealDwellRejected display=\(target) runtime=\(self.shouldRun) transitioning=\(self.spaceTransition != nil) native=\(SpatialNativeDockVisibility.shared.active) sameSpace=\(self.lastSnapshot?.activeSpaceIDs[target] == expectedSpace)")
                return
            }
            if let old = self.edgeRevealedDisplay, old != target, let panel = self.panels[old] {
                self.edgeRetreatWork?.cancel(); self.edgeRetreatWork = nil
                if panel.isFullscreenReveal { self.parkPanel(display: old) }
                else { panel.hideForEdgeRetreat(animated: false) }
            }
            self.edgeRevealedDisplay = target
            let isFullscreen = SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: snapshot, nativeSuppressed: true).contains(target)
            if isFullscreen, self.panels[target] == nil { self.render(snapshot, animatedMembership: false) }
            guard let panel = self.panels[target] else {
                self.edgeRevealedDisplay = nil
                DebugLog.info("SpatialDock", "edgeRevealPanelMissing display=\(target) fullscreen=\(isFullscreen)")
                return
            }
            panel.setScopeInteractionEnabled(true)
            panel.showForEdgeDwell()
            self.armIdentityBurst()
            DebugLog.info("SpatialDock", "edgeRevealPresented display=\(target) fullscreen=\(isFullscreen) visible=\(panel.panel.isVisible) elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime-dwellStarted)*1000))")
            DynamicIslandHUD.shared.setDockTransferVisible(self.isShowingActivity(.transfer) && self.activitySnapshots[.transfer]?.active == true)
            DynamicIslandHUD.shared.setDockMusicVisible(self.isShowingActivity(.music))
        }
        edgeDwellWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + SpatialDockEdgeRevealPolicy.dwell, execute: work)
    }

    private func cancelPendingRefresh() {
        refreshWork?.cancel(); refreshWork = nil; refreshDeadline = nil
    }

    private func requestRefresh(delay: TimeInterval = 0.12) {
        guard shouldRun else { return }
        // An event can arrive while the worker is running and before its
        // delayed refresh fires. Record demand immediately; otherwise the
        // committing fast path could cancel the queued event and skip AX/
        // inventory reconciliation even though it is required.
        if scanning { rescanQueued = true; return }
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, delay)
        // Keep the first Space retry; for ordinary events allow a request
        // to accelerate an existing refresh, never postpone it indefinitely.
        // The periodic timer also skips an already queued demand.
        if let pending = refreshDeadline, refreshWork != nil,
           spaceTransition != nil || pending <= deadline { return }
        cancelPendingRefresh()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshWork = nil; self?.refreshDeadline = nil
            self?.refresh()
        }
        refreshWork = work
        refreshDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: work)
    }

    static func displayGeometry(_ screen: NSScreen) -> SpatialDockDisplay? {
        displayGeometry(screen, visibleFrame: screen.visibleFrame)
    }

    private static func displayGeometry(_ screen: NSScreen, visibleFrame: CGRect) -> SpatialDockDisplay? {
        guard let id = displayID(screen) else { return nil }
        // AppKit is bottom-up; the Quartz reservation begins at minY.
        let topInset = max(0, screen.safeAreaInsets.top, screen.frame.maxY - visibleFrame.maxY)
        return SpatialDockDisplay(id: id, bounds: CGDisplayBounds(id), fullscreenTopInset: topInset)
    }

    private func displaySnapshot(includeVisibleInset: Bool = true) -> [SpatialDockDisplay] {
        NSScreen.screens.compactMap { screen in
            if includeVisibleInset { return Self.displayGeometry(screen) }
            guard let id = Self.displayID(screen) else { return nil }
            return SpatialDockDisplay(id: id, bounds: CGDisplayBounds(id), fullscreenTopInset: screen.safeAreaInsets.top)
        }
    }

    private func refresh() {
        guard shouldRun, !menuOpen else { return }
        let prepStart = ProcessInfo.processInfo.systemUptime
        // App activation during the native slide can emit redundant refreshes.
        // Don't replace a newly committed rail mid-morph; a new Space event
        // clears this floor immediately and is never delayed.
        let delay = ordinaryRefreshAfter - ProcessInfo.processInfo.systemUptime
        if spaceTransition == nil, delay > 0 {
            requestRefresh(delay: delay)
            return
        }
        let diagnosticUnified = DebugLog.isEnabled && AppSettings.shared.spatialDockMode == .unified
        let prepTrace = diagnosticUnified ? SpatialDockMainTrace(context: "g\(lifecycle).a\(probeAttempt &+ 1).prep") : nil
        let prepTransition = spaceTransition != nil
        var prepSubmitted = false
        defer {
            if let prepTrace {
                prepTrace.finish()
                if (prepTransition && prepSubmitted) || prepTrace.totalMs >= 80 {
                    DebugLog.info("SpatialDock", "unifiedPrepStages outcome=\(prepSubmitted ? "submitted" : "coalesced") trace=\(prepTrace.stages)")
                }
            }
        }
        prepTrace?.advance("leaseCheck")
        SpatialNativeDockVisibility.shared.checkForExternalOverride()
        if scanning { rescanQueued = true; return }
        scanning = true
        let current = lifecycle
        let unified = AppSettings.shared.spatialDockMode == .unified
        let pids: Set<pid_t>
        if unified {
            // The serial unified worker obtains fresh process metadata and
            // window geometry together, without blocking the UI.
            pids = []
        } else {
            prepTrace?.advance("runningApps")
            let inventory = SpatialDockApplicationInventory.read(fallbackTitle:L("应用","Application"))
            prepTrace?.advance("processIdentity")
            applyApplicationInventory(inventory)
            pids = inventory.pids
        }
        prepTrace?.advance("displayGeometry")
        let displays=displaySnapshot(includeVisibleInset: !unified);lastDisplayGeometry=displays
        prepTrace?.finish()
        let started = ProcessInfo.processInfo.systemUptime
        let transitioning = spaceTransition != nil
        let previousOwners = owners
        probeAttempt &+= 1
        let attempt = probeAttempt
        prepSubmitted = true
        let finish: @MainActor @Sendable (SpatialDockSnapshot?, Bool) -> Void = { [weak self] snapshot, fast in
            guard let self, self.lifecycle == current else { return }
            self.scanning = false
            if transitioning && self.spaceTransition == nil && self.lastSnapshot?.unifiedGeometryPending == true {
                // The user may already be tracking a menu on the restored
                // launcher. Do not replace its surface during that gesture.
                guard self.shouldRun, !self.menuOpen else { self.rescanQueued = true; return }
                let queued = self.rescanQueued
                self.rescanQueued = false
                if let snapshot {
                    self.commit(snapshot)
                    if queued && self.spaceTransition == nil { self.requestRefresh() }
                } else { self.requestRefresh(delay: 0.12) }
                return
            }
            if transitioning && self.spaceTransition == nil {
                // The concurrent compatibility sample already committed.
                // Never publish this superseded first wave as an ordinary
                // refresh; request a new sample after the accepted motion.
                let queued = self.rescanQueued
                self.rescanQueued = false
                if queued { self.requestRefresh(delay: SpatialDockScopeMotion.duration + 0.04) }
                return
            }
            if self.shouldRun, !self.menuOpen {
                if transitioning, DebugLog.isEnabled {
                    let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                    let prepMs = Int((started - prepStart) * 1000)
                    let path=AppSettings.shared.spatialDockMode == .unified ? "unified" : (fast ? "fast" : "serial")
                    DebugLog.info("SpatialDock", "spaceProbe path=\(path) ms=\(elapsed) prepMs=\(prepMs) authoritative=\(snapshot?.authoritativeSpace == true) unifiedTopology=\(snapshot?.unifiedTopology == true) deferred=\(snapshot?.deferredWindowVerificationCount ?? 0) gen=\(current) attempt=\(attempt)")
                }
                self.commit(snapshot)
            }
            let queued = self.rescanQueued
            self.rescanQueued = false
            if self.spaceTransition == nil {
                // A fast commit uses exact Space proof. Reconcile the serial
                // ledger after the short geometry animation, not during it.
                if fast {
                    if SpatialDockWindowIndex.needsImmediateReconciliation(self.lastSnapshot, rescanQueued: queued) {
                        self.requestRefresh(delay: SpatialDockScopeMotion.duration + 0.04)
                    }
                } else if queued { self.requestRefresh() }
            }
        }
        if AppSettings.shared.spatialDockMode == .unified {
            if transitioning, canUseUnifiedIdentityWave {
                index.unifiedIdentitySnapshot(displays: displays) { [weak self] sample in
                    guard let self, self.lifecycle == current, self.probeAttempt == attempt,
                          let sample else { return }
                    self.commitUnifiedIdentity(sample)
                }
            }
            // Unified rails never need to wait for a per-Space window
            // inventory. A fresh topology still anchors a click, and visible
            // Quartz geometry supports retreat without guessing ownership.
            let diagnostic: (@MainActor @Sendable (SpatialDockUnifiedProbeTiming) -> Void)?
            if diagnosticUnified {
                diagnostic = { timing in
                    if transitioning || timing.totalMs >= 200 || timing.stale {
                        DebugLog.info("SpatialDock", "spaceProbeStages path=unified gen=\(current) attempt=\(attempt) \(timing.stages)")
                    }
                }
            } else { diagnostic = nil }
            let railWindows = Dictionary(uniqueKeysWithValues: panels.compactMap { id, panel in
                panel.ordinaryNativeWindowID.map { ($0, id) }
            })
            index.unifiedSnapshot(displays:displays,fallbackTitle:L("应用","Application"),railWindows:railWindows,diagnostic:diagnostic) { [weak self] sample,inventory in
                guard let self,self.lifecycle==current else{return}
                if sample != nil, let inventory { self.applyApplicationInventory(inventory) }
                if DebugLog.isEnabled {
                    let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                    let topology = sample?.unifiedTopology == true
                    // 仅在拓扑状态变化、空间切换中或慢耗时异常（>= 200ms）时记日志，彻底消除 2 秒无条件刷屏
                    if transitioning || elapsedMs >= 200 || self.lastLoggedUnifiedTopology != topology {
                        self.lastLoggedUnifiedTopology = topology
                        DebugLog.info("SpatialDock", "unifiedProbe ms=\(elapsedMs) topology=\(topology) gen=\(current)")
                    }
                }
                finish(sample,false)
            }
            return
        }
        if transitioning {
            // No provisional hints with stale/changed process identity,
            // missing inventory, a hidden rail, or a fullscreen transition.
            // The complete path is retained in every case.
            let previous=lastSnapshot
            let visuallyReady=displays.allSatisfy { display in
                guard let panel=panels[display.id] else{return false}
                return panel.panel.isVisible && !panel.edgeHidden && !panel.isFullscreenReveal
            }
            let previewBase:SpatialDockSnapshot?
            if let previous,previous.authoritativeSpace,previous.unlistedEvidence != nil,previous.blockedDisplays.isEmpty,
               !displays.isEmpty,visuallyReady,Set(appIdentities.keys)==pids,appIdentities==lastCompleteIdentities,
               ProcessInfo.processInfo.systemUptime-lastCompleteSnapshotAt<=3.0 {
                previewBase=previous
            } else {previewBase=nil}
            let diagnostic:(@MainActor @Sendable (SpatialDockProbeTiming)->Void)?
            if DebugLog.isEnabled {
                diagnostic={ timing in DebugLog.info("SpatialDock", "spaceProbeStages path=fast gen=\(current) attempt=\(attempt) \(timing.stages)") }
            } else {diagnostic=nil}
            index.transitionSnapshot(regularPIDs: pids, displays: displays, previousOwners: previousOwners, diagnostic:diagnostic,
                previewBase:previewBase,preview: { [weak self] sample,observedAt in
                    guard let self,self.lifecycle==current else{return}
                    self.presentSpacePreview(sample,observedAt:observedAt)
                }) { [weak self] sample in
                guard let self, self.lifecycle == current else { return }
                if sample == nil { self.requestSerialTransitionFallback(pids: pids, displays: displays, owners: previousOwners) }
                // A failed native sample must not serialize all further
                // reads behind the foreign AX queue. The fallback and the
                // next exact first-wave probe proceed independently.
                finish(sample, true)
            }
        } else {
            let diagnostic:(@MainActor @Sendable (SpatialDockProbeTiming)->Void)?
            if DebugLog.isEnabled {
                diagnostic={ timing in
                    // Passive scans share the AX queue with click actions. Log
                    // only long tails to distinguish queue wait from native IPC.
                    if timing.queueMs>=100 || timing.workerMs>=200 || timing.deliveryMs>=100 {
                        DebugLog.info("SpatialDock","spaceProbeStages path=ordinary gen=\(current) attempt=\(attempt) \(timing.stages)")
                    }
                }
            } else {diagnostic=nil}
            index.snapshot(regularPIDs: pids, displays: displays, previousOwners: previousOwners,diagnostic:diagnostic) { finish($0, false) }
        }
    }

    private func applyApplicationInventory(_ inventory: SpatialDockApplicationInventory) {
        for pid in inventory.pids where appIdentities[pid] != inventory.identities[pid] {
            icons.removeValue(forKey:pid)
        }
        applications = inventory.applications
        appIdentities = inventory.identities
        let pids = inventory.pids
        icons = icons.filter { pids.contains($0.key) }
    }

    private func requestSerialTransitionFallback(pids: Set<pid_t>, displays: [SpatialDockDisplay],
                                                 owners: [CGWindowID: CGDirectDisplayID]) {
        guard spaceTransition != nil, !spaceSerialFallbackInFlight else { return }
        let current = lifecycle
        let started = ProcessInfo.processInfo.systemUptime
        spaceSerialFallbackInFlight = true
        probeAttempt &+= 1
        let attempt = probeAttempt
        let diagnostic:(@MainActor @Sendable (SpatialDockProbeTiming)->Void)?
        if DebugLog.isEnabled {
            diagnostic={ timing in DebugLog.info("SpatialDock", "spaceProbeStages path=serial gen=\(current) attempt=\(attempt) \(timing.stages)") }
        } else {diagnostic=nil}
        index.snapshot(regularPIDs: pids, displays: displays, previousOwners: owners, diagnostic:diagnostic) { [weak self] snapshot in
            guard let self, self.lifecycle == current else { return }
            self.spaceSerialFallbackInFlight = false
            guard self.spaceTransition != nil, self.shouldRun, !self.menuOpen else { return }
            if DebugLog.isEnabled {
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                DebugLog.info("SpatialDock", "spaceProbe path=serial ms=\(elapsed) authoritative=\(snapshot?.authoritativeSpace == true) gen=\(current) attempt=\(attempt)")
            }
            self.commit(snapshot)
            if self.spaceTransition == nil,
               SpatialDockWindowIndex.needsImmediateReconciliation(self.lastSnapshot, rescanQueued: self.rescanQueued) {
                // A compatibility result must still be reconciled promptly;
                // skipping an eager scan is safe only with exact proof.
                if !self.scanning { self.rescanQueued = false }
                self.requestRefresh(delay: SpatialDockScopeMotion.duration + 0.04)
            }
        }
    }

    private func presentSpacePreview(_ sample:SpatialDockSnapshot,observedAt:TimeInterval) {
        guard shouldRun,!menuOpen,let transition=spaceTransition,
              SpatialDockSpaceTransition.isFreshIdentityObservation(requestedAt:observedAt,latestObservedAt:observedTransitionDestinationAt),
              ProcessInfo.processInfo.systemUptime-transition.startedAt<SpatialDockSpaceTransition.stalePresentationTimeout,
              SpatialDockSpaceTransition.permitsPreview(sample,previous:lastSnapshot,destination:observedTransitionDestination),
              presentedPreview?.activeSpaceIDs != sample.activeSpaceIDs,
              sample.activeSpaceIDs.keys.allSatisfy({ id in
                  guard let panel=panels[id] else{return false}
                  return panel.panel.isVisible && !panel.edgeHidden && !panel.isFullscreenReveal && panel.panel.ignoresMouseEvents
              }) else{return}
        // Native topology was revalidated by the preview worker. Track it
        // as observed, not accepted, so B→A/C invalidates a blocked full B.
        observedTransitionDestination=sample.activeSpaceIDs
        observedTransitionDestinationAt=observedAt
        let now=ProcessInfo.processInfo.systemUptime
        autoreleasepool { render(sample,animatedMembership:true,presentationOnly:true) }
        if DebugLog.isEnabled,presentedPreview?.activeSpaceIDs==sample.activeSpaceIDs {
            let renderMs=Int((ProcessInfo.processInfo.systemUptime-now)*1000)
            let presentedMs=Int((now-transition.startedAt)*1000)
            DebugLog.info("SpatialDock","spacePreview presentedMs=\(presentedMs) renderMs=\(renderMs) gen=\(lifecycle)")
        }
    }

    private func rememberCompleteSnapshot(_ sample:SpatialDockSnapshot) {
        if sample.authoritativeSpace && !sample.provisionalSpacePreview {
            lastCompleteSnapshotAt=ProcessInfo.processInfo.systemUptime
            lastCompleteIdentities=appIdentities
        } else {
            lastCompleteSnapshotAt=0
            lastCompleteIdentities.removeAll()
        }
    }

    private func makeUnifiedMainTrace(_ context: String, unified: Bool) -> SpatialDockMainTrace? {
        guard unified else { return nil }
        #if DEBUG
        if fixtureMainTraceObserver != nil { return SpatialDockMainTrace(context: context) }
        #endif
        return DebugLog.isEnabled ? SpatialDockMainTrace(context: context) : nil
    }

    private func finishUnifiedMainTrace(_ trace: SpatialDockMainTrace?, transition: Bool) {
        guard let trace else { return }
        trace.finish()
        #if DEBUG
        fixtureMainTraceObserver?(trace.stages)
        #endif
        if DebugLog.isEnabled, transition || trace.totalMs >= 80 {
            let event = transition ? "spaceCommitStages path=unified" : "unifiedRenderStages"
            DebugLog.info("SpatialDock", "\(event) gen=\(lifecycle) attempt=\(probeAttempt) trace=\(trace.stages)")
        }
    }

    private var canUseUnifiedIdentityWave: Bool {
        guard let previous = lastSnapshot, previous.unifiedTopology,
              !previous.unifiedGeometryPending, !previous.activeSpaceIDs.isEmpty,
              Set(previous.activeSpaceIDs.keys) == Set(lastDisplayGeometry.map(\.id)) else { return false }
        return panels.contains { id, panel in
            !previous.blockedDisplays.contains(id) && panel.panel.isVisible && !panel.edgeHidden && !panel.isFullscreenReveal
        }
    }

    /// Unified app membership is identical on ordinary Spaces. Only already
    /// visible ordinary launchers can regain input before Quartz visibility.
    /// Park newly blocked screens; a newly ordinary/revealed screen must wait
    /// for the complete geometry. Never change the native Dock lease here.
    /// Every actual click/window action still revalidates the exact destination.
    private func commitUnifiedIdentity(_ sample: SpatialDockSnapshot) {
        guard shouldRun, !menuOpen, AppSettings.shared.spatialDockMode == .unified,
              canUseUnifiedIdentityWave, sample.unifiedGeometryPending,
              sample.unifiedTopology, !sample.authoritativeSpace, !sample.provisionalSpacePreview,
              sample.windows.isEmpty, let previous = lastSnapshot, let transition = spaceTransition,
              SpatialDockSpaceTransition.identityChanged(sample.activeSpaceIDs, previous: previous.activeSpaceIDs),
              Set(sample.activeSpaceIDs.keys) == Set(lastDisplayGeometry.map(\.id)),
              SpatialDockSpaceTransition.matchesObservedDestination(sample, destination: observedTransitionDestination)
              else { return }
        let ready = panels.filter { id, panel in
            !previous.blockedDisplays.contains(id) && !sample.blockedDisplays.contains(id) &&
                panel.panel.isVisible && !panel.edgeHidden && !panel.isFullscreenReveal
        }
        guard !ready.isEmpty else { return }
        // Any new Space notification advances lifecycle and invalidates this
        // pending geometry. Work-area and native lease stay untouched here.
        lastSnapshot = sample
        pendingUnifiedIdentityStartedAt = transition.startedAt
        owners.removeAll()
        presentedPreview = nil; provisionalOrder = nil
        spaceTransition = nil
        observedTransitionDestination = nil; observedTransitionDestinationAt = nil
        rescanQueued = rescanQueued || refreshWork != nil
        cancelPendingRefresh()
        for id in Array(panels.keys) where sample.blockedDisplays.contains(id) { parkPanel(display: id) }
        for panel in ready.values {
            panel.setScopeInteractionEnabled(true, readyMetric: (transition.startedAt, lifecycle))
        }
        DebugLog.info("SpatialDock", "spaceIdentityReady geometryPending=true displays=\(ready.count) gen=\(lifecycle) readyMs=\(Int((ProcessInfo.processInfo.systemUptime-transition.startedAt)*1000))")
    }

    private func commit(_ snapshot: SpatialDockSnapshot?) {
        let unified=AppSettings.shared.spatialDockMode == .unified
        guard snapshot?.provisionalSpacePreview != true, snapshot?.unifiedGeometryPending != true,
              snapshot.map({$0.unifiedTopology == unified}) ?? true else{return}
        // The full worker can discover another Space before a public event.
        // Do not reconcile against the already-confirmed identity if it differs.
        if spaceTransition == nil, let previous = lastSnapshot, previous.unifiedGeometryPending,
           let snapshot, (snapshot.activeSpaceIDs != previous.activeSpaceIDs || snapshot.blockedDisplays != previous.blockedDisplays) {
            beginSpaceTransition(trigger: .topology, destination: snapshot.activeSpaceIDs)
            return
        }
        if var transition = spaceTransition {
            let now = ProcessInfo.processInfo.systemUptime
            if let snapshot, SpatialDockSpaceTransition.matchesObservedDestination(snapshot, destination: observedTransitionDestination),
               (unified ? transition.acceptsUnifiedTopology(snapshot,previousIDs:lastSnapshot?.activeSpaceIDs,
                                                             displays:lastDisplayGeometry,now:now) :
               (SpatialDockSpaceTransition.acceptsAuthoritative(snapshot,previous:lastSnapshot?.activeSpaceIDs,
                                                                allowMatching: transition.allowsMatchingAuthoritative) ||
                transition.accepts(snapshot, displays: lastDisplayGeometry, now: now))) {
                let confirmedMs = Int((now - transition.startedAt) * 1000)
                let changedDesktop = lastSnapshot?.activeSpaceIDs != snapshot.activeSpaceIDs
                spaceTransition = nil
                observedTransitionDestination = nil
                observedTransitionDestinationAt=nil
                // A queued event/retry may not have executed by the time the
                // parallel compatibility sample arrives. Preserve its demand.
                rescanQueued = rescanQueued || refreshWork != nil
                cancelPendingRefresh()
                let renderStart = ProcessInfo.processInfo.systemUptime
                let trace = makeUnifiedMainTrace("g\(lifecycle).a\(probeAttempt).commit", unified: unified)
                trace?.advance("commitBookkeeping")
                rememberCompleteSnapshot(snapshot)
                let samePreview=presentedPreview.map {
                    $0.activeSpaceIDs==snapshot.activeSpaceIDs && $0.windows==snapshot.windows &&
                    $0.supplementalApps==snapshot.supplementalApps && $0.fullscreenGroups==snapshot.fullscreenGroups
                } ?? false
                autoreleasepool { render(snapshot, animatedMembership: !unified && !samePreview && (changedDesktop || !snapshot.authoritativeSpace), trace: trace) }
                trace?.advance("inputRestore")
                for panel in panels.values { panel.setScopeInteractionEnabled(true,readyMetric: changedDesktop ? (transition.startedAt,lifecycle):nil) }
                trace?.finish()
                let renderEnd = ProcessInfo.processInfo.systemUptime
                if changedDesktop && !unified && !FinderMotion.shouldReduceMotion {
                    ordinaryRefreshAfter = ProcessInfo.processInfo.systemUptime + SpatialDockScopeMotion.duration
                }
                if DebugLog.isEnabled {
                    let renderMs = Int((renderEnd - renderStart) * 1000)
                    DebugLog.info("SpatialDock", "spaceCommit confirmedMs=\(confirmedMs) renderMs=\(renderMs) changedDesktop=\(changedDesktop) authoritative=\(snapshot.authoritativeSpace) unifiedTopology=\(snapshot.unifiedTopology) trigger=\(transition.trigger.rawValue) gen=\(lifecycle)")
                }
                finishUnifiedMainTrace(trace, transition: true)
            } else {
                let retire = transition.retireStalePresentationIfNeeded(now: now)
                spaceTransition = transition
                if retire { retireStaleSpacePresentation() }
                requestRefresh(delay: SpatialDockSpaceTransition.retryDelay(elapsed: now-transition.startedAt))
            }
            return
        }
        if let snapshot {
            // A second wave only adds or corrects data once AX re-verifies it.
            // No new desktop identity is inferred and the initial pinned rail
            // is already usable. Render any genuinely new tile with motion.
            let completesDeferredWave = (lastSnapshot?.deferredWindowVerificationCount ?? 0) > 0
                && snapshot.authoritativeSpace && lastSnapshot?.activeSpaceIDs == snapshot.activeSpaceIDs
            let trace = makeUnifiedMainTrace("g\(lifecycle).a\(probeAttempt).refresh", unified: unified)
            trace?.advance("commitBookkeeping")
            let pendingStarted = pendingUnifiedIdentityStartedAt
            pendingUnifiedIdentityStartedAt = nil
            let previouslyReady = Set(panels.filter { !$0.value.panel.ignoresMouseEvents }.map(\.key))
            rememberCompleteSnapshot(snapshot)
            autoreleasepool { render(snapshot, animatedMembership: completesDeferredWave, trace: trace) }
            if let pendingStarted {
                trace?.advance("inputRestore")
                for (id, panel) in panels {
                    panel.setScopeInteractionEnabled(true, readyMetric: previouslyReady.contains(id) ? nil : (pendingStarted, lifecycle))
                }
                DebugLog.info("SpatialDock", "spaceIdentityGeometryReady gen=\(lifecycle) totalMs=\(Int((ProcessInfo.processInfo.systemUptime-pendingStarted)*1000))")
            }
            finishUnifiedMainTrace(trace, transition: false)
        }
    }

    private func retireStaleSpacePresentation() {
        // If exact membership stays unknown, keep controls safe and allow
        // the native launcher back. Each transaction retires its stale
        // presentation once, so repeated retries cannot restart the Dock.
        for panel in panels.values { panel.hide() }
        DynamicIslandHUD.shared.setDockTransferVisible(false)
        DynamicIslandHUD.shared.setDockMusicVisible(false)
        SpatialNativeDockVisibility.shared.setDesired(false)
    }

    private func probeNativeTiles(force: Bool = false) {
        // 复用现有节拍并在独立 utility 队列执行有界 AX IPC；空闲或面板隐藏时大幅降低唤醒频率。
        let now = ProcessInfo.processInfo.systemUptime
        let burst = isIdentityBurstActive
        let minInterval: TimeInterval
        if burst {
            minInterval = 0.75
        } else if ProcessInfo.processInfo.isLowPowerModeEnabled {
            minInterval = 5.0
        } else {
            minInterval = 3.0
        }
        guard refreshTimer != nil, shouldRun, !nativeTileProbeInFlight,
              force || hasVisiblePanel || burst,
              force || now - nativeTileLastProbe >= minInterval else { return }
        nativeTileProbeInFlight = true
        nativeTileLastProbe = now
        let generation = nativeTileGeneration
        nativeTileReader.sample { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.nativeTileProbeInFlight = false
                guard self.nativeTileGeneration == generation, self.shouldRun else { return }
                self.applyNativeTileSample(result)
            }
        }
    }

    private func applyNativeTileSample(_ result: SpatialDockNativeTileSample) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let next = nativeTileRetention.resolve(result, now: now) else { return }
        let previous = nativeTileSnapshot
        guard previous != next else { return }
        nativeTileSnapshot = next
        if !nativeTileSnapshotDidChange(previous: previous) {
            // Artwork-only update: no AppKit rail layout, Space probe,
            // icon regeneration, pointer/hover cancellation or magnification.
            for panel in panels.values {
                panel.bar.updateNativeBadges(next, applications: applications)
            }
        }
    }

    private func probeAttention() {
        // 复用现有空间探测节拍；活跃/突发窗口维持 0.24s 高敏度，空闲或低电量时自动降频且面板全隐藏时跳过。
        let now = ProcessInfo.processInfo.systemUptime
        let burst = isIdentityBurstActive
        let minInterval: TimeInterval
        if burst {
            minInterval = 0.24
        } else if ProcessInfo.processInfo.isLowPowerModeEnabled {
            minInterval = 5.0
        } else {
            minInterval = 3.0
        }
        guard refreshTimer != nil, shouldRun, !attentionProbeInFlight,
              hasVisiblePanel || burst,
              now - attentionLastProbe >= minInterval, !appIdentities.isEmpty,
              let reader = attentionReader else { return }
        attentionProbeInFlight=true
        attentionLastProbe=now
        let generation=attentionRuntimeGeneration
        reader.sample(appIdentities) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else{return}
                self.attentionProbeInFlight=false
                guard self.attentionRuntimeGeneration==generation,self.shouldRun else{return}
                self.applyAttentionResult(result)
            }
        }
    }

    private func applyAttentionResult(_ result:[pid_t:SpatialDockProcessIdentity]) {
        let valid=result.filter { appIdentities[$0.key]==$0.value && processIsCurrent($0.key) }
        guard valid != attentionRequests else{return}
        attentionRequests=valid
        guard spaceTransition==nil,!menuOpen,let snapshot=lastSnapshot else{return}
        autoreleasepool {render(snapshot,animatedMembership:false)}
    }

    private func render(_ snapshot: SpatialDockSnapshot, animatedMembership: Bool, presentationOnly:Bool=false,
                        trace: SpatialDockMainTrace? = nil) {
        guard presentationOnly == snapshot.provisionalSpacePreview, !snapshot.unifiedGeometryPending else{return}
        let unified=AppSettings.shared.spatialDockMode == .unified
        let previous = presentedPreview ?? lastSnapshot
        let priorOrder=provisionalOrder ?? order
        let windows = snapshot.windows
        // The visible frame consults WindowServer synchronously. Reuse the
        // same fresh measurement for grouping and rail layout in this commit.
        trace?.advance("renderGeometry")
        let screens = NSScreen.screens
        trace?.advance("visibleFrames")
        let screenFrames = screens.map { ($0, $0.visibleFrame) }
        trace?.advance("displayBounds")
        let displays = screenFrames.compactMap { Self.displayGeometry($0.0, visibleFrame: $0.1) }
        trace?.advance("renderProjection")
        if presentationOnly {
            guard Set(displays.map(\.id))==Set(snapshot.activeSpaceIDs.keys),
                  SpatialDockDisplay.samePhysicalGeometry(displays,lastDisplayGeometry),
                  displays.allSatisfy({ display in
                      guard let panel=panels[display.id] else{return false}
                      return panel.panel.isVisible && !panel.edgeHidden && panel.panel.ignoresMouseEvents
                  }) else{return}
            presentedPreview=snapshot
        } else {
            lastSnapshot=snapshot;presentedPreview=nil;provisionalOrder=nil
            folderStacks.sync(pins:pins ?? [])
        }
        let result = SpatialDockPolicy.groups(windows: windows, displays: displays, previousOwners: owners, previousOrder: priorOrder, supplementalApps:snapshot.supplementalApps,activeSpaceIDs:snapshot.activeSpaceIDs)
        if presentationOnly {provisionalOrder=result.groups.mapValues{$0.map(\.pid)}}
        else {owners=result.owners;order=result.groups.mapValues{$0.map(\.pid)}}
        let mouse=NSEvent.mouseLocation
        let activeScreen = screens.first(where:{$0.frame.contains(mouse)}) ?? NSScreen.main
        let foregroundPID=NSWorkspace.shared.frontmostApplication?.processIdentifier
        let activeID=windows.first(where:{!$0.minimized && $0.pid==foregroundPID}).flatMap { result.owners[$0.id] }
            ?? activeScreen.flatMap(Self.displayID)
        let screenIDs = Set(screens.compactMap(Self.displayID))
        let native = SpatialNativeDockVisibility.shared.active
        let fullscreen = SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: snapshot, nativeSuppressed: native && nativeHideEligible)
        var ordinaryDockFrames: [CGDirectDisplayID: CGRect] = [:]
        // All unified displays render the same ordered application model.
        // Construct its app/background list once per commit, not per screen.
        var unifiedBackgroundRail:[SpatialDockRailItem]?
        let attention=attentionRequests.filter{appIdentities[$0.key]==$0.value}
        trace?.advance("panelLifecycle")
        for id in Array(panels.keys) where !screenIDs.contains(id) {
            trace?.advance("panelClose")
            panels.removeValue(forKey: id)?.close()
        }
        for id in Array(parkedPanels.keys) where !screenIDs.contains(id) {
            trace?.advance("panelClose")
            parkedReleaseWorks.removeValue(forKey: id)?.cancel()
            parkedPanels.removeValue(forKey: id)?.close()
        }
        for (screen, visibleFrame) in screenFrames {
            trace?.advance("panelLifecycle")
            guard let id = Self.displayID(screen) else { continue }
            let nativeFullscreen = fullscreen.contains(id)
            if snapshot.blockedDisplays.contains(id), !nativeFullscreen || edgeRevealedDisplay != id {
                if panels[id] != nil { trace?.advance("panelPark"); parkPanel(display: id) }
                continue
            }
            // Fullscreen has no ordinary destination. Both unified contexts
            // use the same stable list, while scoped ordinary rails retain
            // their own exact local window groups.
            trace?.advance("railModel")
            let backgroundRail:[SpatialDockRailItem]
            if nativeFullscreen || unified {
                if let cached=unifiedBackgroundRail { backgroundRail=cached }
                else {
                    let base=SpatialDockRailPolicy.composeUnifiedApplications(pins:pins ?? [],applications:applications,identities:appIdentities,hideNativeFinder:true)
                    let projected=SpatialDockNativeBackgroundPolicy.project(base,applications:applications,nativeSnapshot:nativeTileSnapshot)
                    unifiedBackgroundRail=projected;backgroundRail=projected
                }
            } else {
                let base=SpatialDockRailPolicy.compose(pins:pins ?? [],groups:result.groups[id] ?? [],applications:applications,
                                                     fullscreenGroups:snapshot.fullscreenGroups,hideNativeFinder:true)
                backgroundRail=SpatialDockNativeBackgroundPolicy.project(base,applications:applications,nativeSnapshot:nativeTileSnapshot)
            }
            let attentionRail = id == activeID ? SpatialDockAttentionPolicy.project(backgroundRail,apps:applications,requested:attention) : backgroundRail
            let rail = SpatialDockBadgePolicy.project(attentionRail, applications: applications, snapshot: nativeTileSnapshot)
            trace?.advance("panelLifecycle")
            let item: SpatialDockPanel
            let reusedParked: Bool
            if let existing = panels[id] { item = existing; reusedParked = false }
            else if let parked = parkedPanels.removeValue(forKey: id) {
                parkedReleaseWorks.removeValue(forKey: id)?.cancel()
                trace?.advance("panelReuse")
                if parked.panel.isVisible { parked.parkForReuse(animated: false) }
                item = parked; panels[id] = item; reusedParked = true
            } else {
                reusedParked = false
                trace?.advance("panelCreate")
                item = SpatialDockPanel(displayID: id, fullscreen: nativeFullscreen)
                item.bar.hoverStatusResolver = { [weak self] entry in self?.hoverStatus(for:entry,display:id) }
                item.bar.hoverPIDResolver = { [weak self] entry in self?.runningPID(for: entry) }
                item.bar.selectItem = { [weak self,weak item] entry,anchor,menu in
                    if let item { self?.selectRail(entry,in:item,anchor:anchor,forceMenu:menu) }
                }
                item.bar.pinDrop = { [weak self] pin,before in self?.pin(pin,before:before) }
                item.bar.activityOpen={[weak self,weak item] kind in
                    guard let self,let item,self.shouldRun,self.spaceTransition==nil,self.panels[item.displayID]===item else{return}
                    self.openActivity(kind, in: item)
                }
                item.bar.activityMenu={[weak self,weak item] kind,anchor in
                    guard let self,let item else{return}
                    self.showActivityMenu(kind,in:item,anchor:anchor)
                }
                item.bar.activityMove={[weak self,weak item] kind,before in
                    guard let self,let item,self.panels[item.displayID]===item,self.spaceTransition==nil else{return}
                    self.changeActivities{$0.move(kind,before:before)}
                }
                item.bar.shelfDrop={[weak self,weak item] urls in
                    guard let self,let item,self.shouldRun,self.spaceTransition==nil,self.panels[item.displayID]===item else{return false}
                    return self.transferShelf.acceptFiles(urls)
                }
                item.bar.mediaCommand = { [weak self,weak item] rendered,command in
                    guard let self,let item,self.shouldRun,self.spaceTransition == nil,
                          self.panels[item.displayID] === item, let live = self.mediaTrack,
                          rendered.matchesTransportTrack(live), rendered.canPerform(command) else { return }
                    let source = rendered.source
                    let expectedBundleID = rendered.resolvedBundleID
                    SpatialDockMediaService.shared.perform(command, source: source, expectedBundleID: expectedBundleID) { success in
                        if !success {
                            NSSound.beep()
                            let help: String
                            switch source {
                            case .qqMusic: help = L("请检查 QQ 音乐和辅助功能权限", "Check QQ Music and Accessibility access")
                            case .system: help = L("当前播放器暂不支持此控制指令", "This player does not support that command")
                            default: help = L("请检查播放器和自动化权限", "Check the player and Automation access")
                            }
                            DynamicIslandHUD.shared.tryShowPassiveStatus(symbol:"exclamationmark.circle",
                                title:L("无法控制播放器","Player control unavailable"),
                                detail:help,accentColor:.systemOrange)
                        }
                    }
                }
                panels[id] = item
            }
            trace?.advance("panelMode")
            if reusedParked, !nativeFullscreen, !item.isFullscreenReveal {
                // Even when the mode flag stayed ordinary, an intervening
                // fullscreen Space may have invalidated its native window.
                // Reuse only the content hierarchy, not that native surface.
                item.renewNativeSurface()
            }
            item.setFullscreenReveal(nativeFullscreen)
            item.setNativeDockSuppressed(native)
            let alreadyRevealed = edgeRevealedDisplay == id && item.panel.isVisible && !item.edgeHidden
            let ordinarilyRetreated = !nativeFullscreen && SpatialDockWorkArea.shared.shouldRetreat(displayID: id)
            let present = nativeFullscreen ? alreadyRevealed : (!ordinarilyRetreated || alreadyRevealed)
            let availableFrame = (native || nativeFullscreen) ? screen.frame : visibleFrame
            let width = availableFrame.width - SpatialDockPanel.shadowPadding * 2
            trace?.advance("railActivities")
            let active=selectedActivities(width:width, includeAutomatic: id == activeID)
            let media=active.contains(where:{$0.kind == .music}) ? mediaTrack:nil
            item.renderRail(rail, media:media, on:screen, availableFrame:availableFrame, activities:active,
                            musicPinned: activityPreferences.prefersDetailedMusic, icon:{ [weak self] entry in
                trace?.advance("iconResolve")
                defer { trace?.advance("railBuild") }
                return self?.icon(for:entry)
            }, animatedMembership: animatedMembership && !nativeFullscreen,
                desktopMovement: nativeFullscreen || unified ? nil : snapshot.movement(on: id, from: previous), present: present, trace: trace)
            // Reused ordinary surfaces are enabled only after fresh mode,
            // geometry and membership have been applied. Fullscreen input
            // is restored by the existing verified dwell entry point.
            if reusedParked, !nativeFullscreen, spaceTransition == nil {
                item.setScopeInteractionEnabled(true)
            }
            trace?.advance("hoverStatus")
            item.bar.refreshVisibleHoverStatus()
            if !nativeFullscreen {
                ordinaryDockFrames[id] = item.restingDockContentFrame
            }
        }
        // Visual-only wave must not grant actions, alter work-area/native
        // leases, edge reveal eligibility or replace authoritative ownership.
        if presentationOnly {return}
        trace?.advance("workArea")
        SpatialDockWorkArea.shared.update(snapshot: snapshot, screenFrames: screenFrames, displays: displays, nativeSuppressed: native,
                                          dockFrames: ordinaryDockFrames, foregroundPID: foregroundPID)
        var retreatedIDs = Set<CGDirectDisplayID>()
        for id in ordinaryDockFrames.keys {
            guard let panel = panels[id] else { continue }
            if SpatialDockWorkArea.shared.shouldRetreat(displayID: id) {
                retreatedIDs.insert(id)
                if edgeRevealedDisplay != id, !panel.edgeHidden { panel.hideForEdgeRetreat(animated: false) }
            } else {
                if panel.edgeHidden { panel.showNormally() }
                if panel.repairDetachedOrdinaryRail(snapshot.detachedRailWindowIDs) {
                    DebugLog.info("SpatialDock", "nativeRailReattached display=\(id) gen=\(lifecycle)")
                }
            }
        }
        trace?.advance("edgePolicy")
        reconcileEdgeReveal(snapshot: snapshot, screens: screens)
        DynamicIslandHUD.shared.setDockTransferVisible(isShowingActivity(.transfer) && activitySnapshots[.transfer]?.active==true)
        DynamicIslandHUD.shared.setDockMusicVisible(isShowingActivity(.music))
        // Only take over once every ordinary screen has a visible working rail.
        // A system fullscreen Space intentionally has no rail: keep an existing
        // lease across this native transition, avoiding repeated Dock restarts.
        trace?.advance("nativeLease")
        let visibleIDs = Set(panels.compactMap { id, panel -> CGDirectDisplayID? in
            guard panel.panel.isVisible else { return nil }
            // A confirmed orphan cannot justify suppressing the system Dock
            // if a repair was throttled or the previous repair did not attach.
            if let window = panel.ordinaryNativeWindowID, snapshot.detachedRailWindowIDs.contains(window) { return nil }
            return id
        }).union(retreatedIDs)
        if let desired = SpatialNativeDockVisibilityPolicy.desired(eligible: nativeHideEligible,
            displayCount: screens.count, displays: screenIDs, blocked: snapshot.blockedDisplays, visible: visibleIDs) {
            SpatialNativeDockVisibility.shared.setDesired(desired)
        }
        // Keep rasters for still-running apps across native Space switches.
        // refresh() prunes terminated/reused PIDs; bound retained images.
        trace?.advance("cacheTrim")
        if icons.count > 96 {
            let visible=Set(result.groups.values.flatMap { $0.map(\.pid) })
            icons=icons.filter { visible.contains($0.key) }
        }
        let backgroundKeys = Set(SpatialDockNativeBackgroundPolicy.candidates(applications:applications,
            nativeSnapshot:nativeTileSnapshot).map(\.path))
        let pinnedKeys = Set((pins ?? []).map(\.path)).union(backgroundKeys)
        pinIcons = pinIcons.filter { pinnedKeys.contains($0.key) }
    }

    private func trashArtwork() -> CGImage? {
        let state = trashMonitor.displayState
        if let cached = trashIcons[state] { return cached }
        let art = SpatialDockTrashArtwork.raster(for: state)
        trashIcons[state] = art
        return art
    }

    private func cachedIconOnly(for entry: SpatialDockRailItem) -> CGImage? {
        if let pin = entry.pin {
            if pin.kind == .folder, pin.folderStyle?.display != .folder,
               let stack = folderStacks.preview(pin) { return stack }
            return pinIcons[pin.path]
        }
        if entry.id == .trash { return trashArtwork() }
        if entry.nativeBackgroundRunning, let candidate = entry.pinCandidate {
            return pinIcons[candidate.path]
        }
        guard let pid = entry.group?.pid ?? entry.unifiedPIDs.first ?? entry.attentionOnlyPID else { return nil }
        return icons[pid]
    }

    private func prewarmPinIcons(_ pinList: [SpatialDockPin]) {
        let paths = pinList.compactMap { pin -> String? in
            if pin.kind == .folder, pin.folderStyle?.display != .folder { return nil }
            guard pinIcons[pin.path] == nil,
                  !pendingPinIconPaths.contains(pin.path),
                  !unresolvedPinIconPaths.contains(pin.path) else { return nil }
            return pin.path
        }
        guard !paths.isEmpty else { return }
        schedulePinIconBatch(paths)
    }

    private func schedulePinIconBatch(_ paths: [String]) {
        let unique = paths.filter { path in
            pinIcons[path] == nil && !unresolvedPinIconPaths.contains(path) && pendingPinIconPaths.insert(path).inserted
        }
        guard !unique.isEmpty else { return }
        let current = lifecycle
        iconQueue.async { [weak self] in
            var loaded: [String: CGImage] = [:]
            var missing: [String] = []
            for path in unique {
                if let img = SpatialDockIconRaster.backgroundImage(forFile: path) {
                    loaded[path] = img
                } else {
                    missing.append(path)
                }
            }
            DispatchQueue.main.async {
                guard let self, self.lifecycle == current, self.shouldRun else { return }
                for path in unique { self.pendingPinIconPaths.remove(path) }
                for (path, img) in loaded { self.pinIcons[path] = img }
                for path in missing { self.unresolvedPinIconPaths.insert(path) }
                guard !loaded.isEmpty else { return }
                for panel in self.panels.values {
                    panel.bar.updateTilePictures { [weak self] item in self?.cachedIconOnly(for: item) }
                }
            }
        }
    }

    private func scheduleAppIconLoad(pid: pid_t, bundlePath: String?) {
        guard icons[pid] == nil,
              !unresolvedAppIconPIDs.contains(pid),
              pendingAppIconPIDs.insert(pid).inserted else { return }
        let current = lifecycle
        if let bundlePath {
            iconQueue.async { [weak self] in
                let img = SpatialDockIconRaster.backgroundImage(forFile: bundlePath)
                DispatchQueue.main.async {
                    guard let self, self.lifecycle == current, self.shouldRun else { return }
                    self.pendingAppIconPIDs.remove(pid)
                    if let img {
                        self.icons[pid] = img
                        if self.pinIcons[bundlePath] == nil { self.pinIcons[bundlePath] = img }
                        for panel in self.panels.values {
                            panel.bar.updateTilePictures { [weak self] item in self?.cachedIconOnly(for: item) }
                        }
                    } else {
                        self.unresolvedAppIconPIDs.insert(pid)
                    }
                }
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lifecycle == current, self.shouldRun else { return }
                self.pendingAppIconPIDs.remove(pid)
                let value: CGImage? = autoreleasepool {
                    NSRunningApplication(processIdentifier: pid)?.icon.flatMap(SpatialDockIconRaster.image)
                }
                if let value {
                    self.icons[pid] = value
                    for panel in self.panels.values {
                        panel.bar.updateTilePictures { [weak self] item in self?.cachedIconOnly(for: item) }
                    }
                } else {
                    self.unresolvedAppIconPIDs.insert(pid)
                }
            }
        }
    }

    private func icon(for entry: SpatialDockRailItem) -> CGImage? {
        if let pin = entry.pin {
            if pin.kind == .folder, pin.folderStyle?.display != .folder,
               let stack = folderStacks.preview(pin) { return stack }
            if let cached = pinIcons[pin.path] { return cached }
            schedulePinIconBatch([pin.path])
            return nil
        }
        if entry.id == .trash { return trashArtwork() }
        if entry.nativeBackgroundRunning, let candidate = entry.pinCandidate {
            if let cached = pinIcons[candidate.path] { return cached }
            schedulePinIconBatch([candidate.path])
            return nil
        }
        guard let pid = entry.group?.pid ?? entry.unifiedPIDs.first ?? entry.attentionOnlyPID else { return nil }
        if let cached = icons[pid] { return cached }
        let bundlePath = applications.first(where: { $0.pid == pid })?.path
            ?? NSRunningApplication(processIdentifier: pid)?.bundleURL?.path
        if let bundlePath, let cachedPin = pinIcons[bundlePath] {
            icons[pid] = cachedPin
            return cachedPin
        }
        scheduleAppIconLoad(pid: pid, bundlePath: bundlePath)
        return nil
    }

    private func pin(_ pin:SpatialDockPin,before:SpatialDockRailID?) {
        guard shouldRun,spaceTransition == nil,!pin.isNativeFinder else { return }
        pins=SpatialDockPinsStore.inserting(pin,before:before,in:pins ?? [])
        pinStore.save(pins ?? [])
        redrawAfterPinChange()
    }

    private func unpin(_ pin:SpatialDockPin) {
        guard shouldRun,spaceTransition == nil else { return }
        pins=(pins ?? []).filter { $0.path != pin.path }
        pinStore.save(pins ?? [])
        redrawAfterPinChange()
    }

    private func redrawAfterPinChange() {
        // A context menu target fires while NSMenu is tracking. Defer until
        // the originating menu has unwound, not into a reentrant panel layout.
        DispatchQueue.main.async { [weak self] in
            guard let self,self.shouldRun,self.spaceTransition == nil,!self.menuOpen,let snapshot=self.lastSnapshot else { return }
            autoreleasepool { self.render(snapshot,animatedMembership:true) }
        }
    }

    /// This is the macOS app-open behavior used by ordinary Dock clicks.
    /// It may naturally activate another Space. Never show a custom HUD or
    /// beep on failure: diagnostics belong in the log, not over the user's
    /// workspace. Prefer the concrete running app's URL when verified.
    private func nativeOpenApplication(_ entry: SpatialDockRailItem? = nil, preferredPID: pid_t? = nil, reason: String? = nil,
                                       pinnedFallbackToken: UInt64? = nil) {
        let fallbackStarted = ProcessInfo.processInfo.systemUptime
        func finishFallback() {
            if let pinnedFallbackToken { index.finishPinnedInteraction(pinnedFallbackToken) }
        }
        guard shouldRun, spaceTransition == nil,
              pinnedFallbackToken.map(index.isInteractionCurrent) != false else { finishFallback(); return }
        let pinned = entry?.pin ?? entry?.pinCandidate
        let running = preferredPID.flatMap { pid -> NSRunningApplication? in
            guard processIsCurrent(pid) else { return nil }
            if let entry, entry.isUnifiedApplication, !entry.permitsUnifiedPID(pid, identity: appIdentities[pid]) { return nil }
            return NSRunningApplication(processIdentifier: pid)
        }
        let url = running?.bundleURL ?? (pinned?.kind == .application ? pinned?.url : nil)
        guard let url, url.isFileURL, url.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath: url.path) else {
            // A regular running app can have no bundle URL. Only a verified,
            // explicitly selected unified launcher may use app activation.
            if entry?.isUnifiedApplication == true, let running {
                if pinnedFallbackToken == nil { _ = index.beginInteraction() }
                _ = running.activate(options: [])
                requestRefresh()
            } else {
                DebugLog.info("SpatialDock", "nativeAppOpenUnavailable reason=\(reason ?? "missingBundle") pid=\(preferredPID ?? 0)")
            }
            finishFallback()
            return
        }
        if let reason {
            // Invalidate the enhancement before issuing native app-open,
            // even if an earlier asynchronous move/focus callback arrives
            // late. A second completion for that token cannot open again.
            if pinnedFallbackToken == nil { _ = index.beginInteraction() }
            DebugLog.info("SpatialDock", "nativeAppFallback reason=\(reason) pid=\(preferredPID ?? 0)")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    DebugLog.info("SpatialDock", "nativeAppOpenFailed code=\((error as NSError).code)")
                }
                if let pinnedFallbackToken {
                    DebugLog.info("SpatialDock","pinnedNativeFallbackComplete pid=\(preferredPID ?? 0) token=\(pinnedFallbackToken) accepted=\(error == nil) elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime-fallbackStarted)*1000))")
                    self?.index.finishPinnedInteraction(pinnedFallbackToken)
                }
            }
        }
    }

    private func open(_ entry:SpatialDockRailItem) {
        guard shouldRun,spaceTransition == nil else { return }
        if entry.isUnifiedApplication {
            _ = index.beginInteraction()
            nativeOpenApplication(entry, preferredPID: entry.appPID)
            return
        }
        if entry.id == .trash {
            let url=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash",isDirectory:true)
            if !NSWorkspace.shared.open(url) { NSSound.beep() }
            return
        }
        guard let pin=entry.pin ?? entry.pinCandidate else {
            if let pid=entry.group?.pid { _ = index.beginInteraction(); nativeOpenApplication(entry, preferredPID: pid) }
            return
        }
        if pin.kind == .application {
            _ = index.beginInteraction()
            nativeOpenApplication(entry, preferredPID: entry.group?.pid)
        } else { SpatialDockFolderActions.open(pin.url) }
    }

    /// Returns true when this normal left click on a unified application tile
    /// is owned by the repeat-click toggle (asynchronously decided). Right-click
    /// "Open on This Desktop", launching non-running apps and fullscreen native
    /// open never reach this path.
    private func beginUnifiedClickToggle(_ entry: SpatialDockRailItem, in panel: SpatialDockPanel) -> Bool {
        let settings = AppSettings.shared
        guard settings.dockClickMinimizeEnabled, entry.isUnifiedApplication, !entry.unifiedPIDs.isEmpty,
              !panel.isFullscreenReveal else { return false }
        guard let pid = entry.appPID, entry.permitsUnifiedPID(pid, identity: appIdentities[pid]), processIsCurrent(pid),
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let identity = SpatialDockProcessIdentity.read(app) else { return false }
        let descriptor = applications.first { $0.pid == pid }
        let bundle = app.bundleIdentifier ?? descriptor?.bundleID
        let path = app.bundleURL?.standardizedFileURL.path ?? descriptor?.path
        let excluded = settings.dockClickExcludedApps.contains { item in
            (item.bundleIdentifier != nil && item.bundleIdentifier?.lowercased() == bundle?.lowercased()) ||
            (!item.path.isEmpty && (item.path == path || item.path == descriptor?.path))
        }
        guard !excluded else { return false }
        // Capture the frontmost application at click time, before any async work.
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let own = pid == getpid()
        let frontmost = frontmostPID == pid || (own && NSApp.isActive)
        let hidden = app.isHidden || (own && NSApp.isHidden)
        let token = index.beginInteraction()
        let current = lifecycle
        index.performUnifiedClickToggle(pid: pid, identity: identity, display: panel.displayID, displays: displaySnapshot(),
                                        behavior: settings.dockClickBehavior, fallbackToHide: settings.dockClickFallbackToHide,
                                        frontmostAtClick: frontmost, hiddenAtClick: hidden, token: token) { [weak self, weak panel] outcome in
            guard let self, self.lifecycle == current, self.index.isInteractionCurrent(token) else { return }
            switch outcome {
            case .consumed:
                DebugLog.info("SpatialDock", "unifiedToggleConsumed pid=\(pid)")
                self.requestRefresh()
            case .proceed:
                guard let panel, self.shouldRun, self.spaceTransition == nil, self.panels[panel.displayID] === panel else { return }
                if hidden, let live = NSRunningApplication(processIdentifier: pid), !live.isTerminated,
                   SpatialDockProcessIdentity.read(live) == identity {
                    if own { NSApp.unhide(nil) } else { _ = live.unhide() }
                }
                self.openPinnedHere(entry, in: panel)
            }
        }
        return true
    }

    /// Try the enhancement first, then use native app activation for the
    /// same current primary click if exact local opening was unavailable.
    private func openPinnedHere(_ entry: SpatialDockRailItem, in panel: SpatialDockPanel) {
        guard shouldRun,spaceTransition == nil,panels[panel.displayID] === panel else{return}
        let ordinaryUnified=AppSettings.shared.spatialDockMode == .unified
        if entry.isUnifiedApplication && !ordinaryUnified && !panel.isFullscreenReveal {return}
        if panel.isFullscreenReveal {open(entry);return}
        let current=lifecycle
        let app:NSRunningApplication
        let identity:SpatialDockProcessIdentity
        if entry.isUnifiedApplication {
            // A running app tile represents an installed path, not a window.
            // Only a single positively matched process can be moved here.
            if entry.unifiedPIDs.isEmpty {_ = index.beginInteraction();nativeOpenApplication(entry);return}
            guard let pid=entry.appPID,entry.permitsUnifiedPID(pid,identity:appIdentities[pid]),
                  processIsCurrent(pid),let live=NSRunningApplication(processIdentifier:pid),
                  let liveIdentity=SpatialDockProcessIdentity.read(live) else {
                // Ambiguous running copies are not targets for process moves.
                // Use standard native open only when an installed URL exists.
                _ = index.beginInteraction()
                if entry.unifiedPIDs.count>1 {nativeOpenApplication(entry,reason:"ambiguousUnifiedAppIdentity")}
                else {requestRefresh()}
                return
            }
            app=live;identity=liveIdentity
        } else {
            guard let pin=entry.pin,pin.kind == .application else{return}
            let running=NSWorkspace.shared.runningApplications.filter{!$0.isTerminated}
            let exact=running.filter{$0.bundleURL?.standardizedFileURL.path==pin.path}
            let matches=exact.isEmpty ? running.filter{ candidate in
                guard let bundle=pin.bundleID else{return false}
                return candidate.bundleIdentifier?.caseInsensitiveCompare(bundle) == .orderedSame
            } : exact
            if matches.isEmpty {_ = index.beginInteraction();nativeOpenApplication(entry);return}
            guard matches.count==1,let live=matches.first,let liveIdentity=SpatialDockProcessIdentity.read(live) else {
                _ = index.beginInteraction()
                DebugLog.info("SpatialDock","pinnedHereUnavailable reason=ambiguousAppIdentity matches=\(matches.count)")
                nativeOpenApplication(entry,reason:"ambiguousAppIdentity")
                return
            }
            app=live;identity=liveIdentity
        }
        // The lightweight unified snapshot proves only the actual current
        // Space. Never attempt a move from an unknown/stale destination.
        if ordinaryUnified && (lastSnapshot?.unifiedTopology != true || lastSnapshot?.activeSpaceIDs[panel.displayID] == nil) {
            _ = index.beginInteraction()
            DebugLog.info("SpatialDock","pinnedClickDeferred pid=\(app.processIdentifier) reason=unconfirmedDestination")
            requestRefresh(delay:0);return
        }
        if lastSnapshot?.globalPIDs.contains(app.processIdentifier) == true {
            _ = index.beginInteraction()
            activateSupplementalApp(app.processIdentifier,in:panel,entry:entry)
            return
        }
        guard let expectedSpace = lastSnapshot?.activeSpaceIDs[panel.displayID] else {
            _ = index.beginInteraction()
            DebugLog.info("SpatialDock","pinnedClickDeferred pid=\(app.processIdentifier) reason=missingExpectedSpace")
            if !ordinaryUnified { nativeOpenApplication(entry, preferredPID: app.processIdentifier, reason: "missingExpectedSpace") }
            requestRefresh(delay:0);return
        }
        let mode = AppSettings.shared.spatialDockAppMoveMode.effectiveOnCurrentSystem
        let key = SpatialDockPinnedInteractionKey(pid: app.processIdentifier, identity: identity,
                                                 display: panel.displayID, space: expectedSpace, moveMode: mode)
        guard let token = index.beginPinnedInteraction(key) else {
            DebugLog.info("SpatialDock","pinnedClickCoalesced pid=\(app.processIdentifier) display=\(panel.displayID)")
            return
        }
        let started = ProcessInfo.processInfo.systemUptime
        DebugLog.info("SpatialDock","pinnedClickStart pid=\(app.processIdentifier) token=\(token) display=\(panel.displayID) unified=\(ordinaryUnified)")
        index.openRunningPinnedAppHere(pid: app.processIdentifier, display: panel.displayID, displays: displaySnapshot(),
                                      expectedIdentity: identity, token: token, expectedSpace: expectedSpace,
                                      moveMode: mode, allowParkedNativeFocus:true,
                                      openOwnWindow: { [weak self, weak panel] in
            guard let self, let panel, self.lifecycle == current, self.shouldRun, self.spaceTransition == nil,
                  self.panels[panel.displayID] === panel, self.index.isInteractionCurrent(token),
                  let screen = panel.panel.screen, let delegate = AppDelegate.shared else { return false }
            delegate.openNewWindowOnCurrentDockDesktop(screen: screen)
            return true
        }, completion: { [weak self, weak panel] result in
            guard let self else { return }
            guard self.lifecycle == current else { self.index.finishPinnedInteraction(token);return }
            DebugLog.info("SpatialDock", "pinnedHereResult pid=\(app.processIdentifier) result=\(result) token=\(token) totalMs=\(Int((ProcessInfo.processInfo.systemUptime-started)*1000))")
            let stillCurrent = self.shouldRun && self.spaceTransition == nil && self.index.isInteractionCurrent(token) &&
                panel.map { self.panels[$0.displayID] === $0 } == true
            if SpatialDockNativeFallbackPolicy.shouldOpen(for: result, current: stillCurrent),
               let fallbackToken = self.index.advancePinnedFallback(token) {
                self.nativeOpenApplication(entry, preferredPID: app.processIdentifier, reason: "pinnedHere.\(result)",
                                           pinnedFallbackToken:fallbackToken)
            } else {
                self.index.finishPinnedInteraction(token)
            }
            self.requestRefresh()
        })
    }

    /// Opt-in real installed-entry QA, restricted to our disposable AppKit
    /// fixtures in uniquely named temporary bundles. No saved pins, real
    /// user windows, or normal launch behavior are modified.
    func runOwnedExternalPinQAIfRequested() {
        let args = CommandLine.arguments
        let cases: [(pid_t,CGWindowID,UInt64)] = args.indices.compactMap { i in
            guard args[i] == "--finderx-owned-pin-qa", args.count > i + 3,
                  let pid = pid_t(args[i+1]), let wid = CGWindowID(args[i+2]),
                  let here = UInt64(args[i+3]) else { return nil }
            return (pid,wid,here)
        }
        guard !cases.isEmpty else { return }
        func runCase(_ position: Int) {
            guard cases.indices.contains(position) else { return }
            let (pid,wid,here) = cases[position]
            let windowless = wid == 0
            let expectedBundle = windowless ? "com.local.FinderX.PinNativeFallbackFixture" : "com.local.FinderX.PinMoveFixture"
            let expectedName = windowless ? "FinderXPinNativeFallbackFixture.app" : "FinderXPinFixture.app"
            func finish() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { runCase(position+1) }
            }
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
                  app.bundleIdentifier == expectedBundle, let url = app.bundleURL,
                  url.lastPathComponent == expectedName,
                  ["/private/tmp/FinderX-pin-qa.", "/tmp/FinderX-pin-qa."].contains(where: {
                    url.resolvingSymlinksInPath().path.hasPrefix($0)
                  }),
                  let pin = SpatialDockPin.make(url: url, kind: .application, title: "Disposable Pin QA", bundleID: app.bundleIdentifier) else {
                DebugLog.info("SpatialDock", "ownedPinQA unavailable=fixtureIdentity pid=\(pid)")
                finish(); return
            }
            func tryWhenReady(_ retries: Int) {
                let displays = self.displaySnapshot()
                guard let desktop = SpatialDockSpaceScope.topology(displays: displays)?.first(where: {
                    $0.currentID == here && $0.isOrdinary && (windowless || $0.ordinaryIDs.count >= 2)
                }), let panel = self.panels[desktop.display], self.lastSnapshot?.activeSpaceIDs[desktop.display] == here,
                      self.spaceTransition == nil, self.shouldRun else {
                    if retries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { tryWhenReady(retries - 1) } }
                    else { DebugLog.info("SpatialDock", "ownedPinQA unavailable=desktopOrPanel pid=\(pid)"); finish() }
                    return
                }
                var from = "none"
                if windowless {
                    guard let inv = SpatialDockSpaceScope.ordinaryInventory(displays: displays, pid: pid),
                          inv.records.keys.allSatisfy({ id in
                              !inv.orders.values.contains(where: { $0.contains(id) }) &&
                                  SpatialDockSpaceScope.spaces(for:[id]) == []
                          }) else {
                        DebugLog.info("SpatialDock", "ownedPinQA unavailable=notWindowlessFixture pid=\(pid)"); finish(); return
                    }
                } else {
                    guard let owner = SpatialDockSpaceScope.windowMetadata(regularPIDs: [pid])?.records[wid],
                          owner.pid == pid, let source = SpatialDockSpaceScope.spaces(for: [wid]),
                          source.count == 1, let remote = source.first, remote != here,
                          desktop.ordinaryIDs.contains(remote) else {
                        DebugLog.info("SpatialDock", "ownedPinQA unavailable=windowOrSource pid=\(pid)"); finish(); return
                    }
                    from = String(remote)
                }
                let entry = SpatialDockRailItem(id: pin.id, section: .pinnedApps, title: pin.title, pin: pin, runningElsewhere: !windowless)
                DebugLog.info("SpatialDock", "ownedPinQA invokeActualController pid=\(pid) window=\(wid) from=\(from) to=\(here)")
                self.openPinnedHere(entry, in: panel)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
                    let stayed = SpatialDockSpaceScope.topology(displays: displays)?.contains(where: {
                        $0.display == desktop.display && $0.currentID == here && $0.isOrdinary
                    }) == true
                    let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                    if windowless {
                        DebugLog.info("SpatialDock", "ownedPinQA result pid=\(pid) nativeFallbackCase=true currentDesktopUnchanged=\(stayed) frontmost=\(frontmost)")
                    } else {
                        let moved = SpatialDockSpaceScope.spaces(for: [wid]) == [here]
                        let sameID = SpatialDockSpaceScope.windowMetadata(regularPIDs: [pid])?.records[wid]?.pid == pid
                        DebugLog.info("SpatialDock", "ownedPinQA result pid=\(pid) moved=\(moved) sameWindowID=\(sameID) currentDesktopUnchanged=\(stayed) frontmost=\(frontmost)")
                    }
                    finish()
                }
            }
            tryWhenReady(16)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { runCase(0) }
    }

    private struct RailMenuEntry {
        let title:String
        var children:[RailMenuEntry] = []
        var checked = false
        var separator = false
        var image: NSImage? = nil
        var isAlternate = false
        var keyEquivalentModifierMask: NSEvent.ModifierFlags = []
        var enabled = true
        var action:(()->Void)? = nil
        init(title:String, action: (() -> Void)? = nil) {self.title=title;self.action=action}
        init(title:String, children:[RailMenuEntry]) {self.title=title;self.children=children}
        static var divider:Self {var row=Self(title:"");row.separator=true;return row}
    }

    private func changeActivities(_ change:(inout SpatialDockActivityPreferences)->Void) {
        guard shouldRun,spaceTransition==nil else{return}
        var next = activityPreferences
        change(&next)
        activityStore.save(next)
    }

    private func reloadActivities() {
        guard providersRunning else { return }
        if let demand = activityStore.reloadSourceDemand(preferences: &activityPreferences) {
            reconcileActivitySources(demand)
        }
        scheduleActivityRender()
    }

    private func openActivity(_ kind:SpatialDockActivityKind, in panel:SpatialDockPanel) {
        guard shouldRun,spaceTransition==nil,panels[panel.displayID]===panel else{return}
        switch kind {
        case .transfer,.shelf:transferShelf.open(kind)
        case .agent:agentActivity.open(kind)
        case .calendar,.pressure:systemActivity.open(kind)
        case .music:
            // Open the player the user sees, including a detected idle player.
            // An unrelated running player must not steal a stale track click.
            let displayed=panel.bar.displayedMediaSource
            let recent=mediaTrack?.source ?? mediaIdleSource ?? lastMediaSource
            let running=SpatialMediaSource.knownApps.filter{NSRunningApplication.runningApplications(withBundleIdentifier:$0.bundleID).contains{!$0.isTerminated}}
            let source = SpatialMediaSource.openTarget(displayed: displayed, recent: recent, running: running,
                                                       frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
            openPlayer(source, in:panel)
        }
    }

    private func openPlayer(_ source:SpatialMediaSource, in panel:SpatialDockPanel) {
        guard shouldRun,spaceTransition==nil,panels[panel.displayID]===panel else{return}
        let resolvedBundleID = source == .system ? (mediaTrack?.appBundleID ?? "") : source.bundleID
        guard !resolvedBundleID.isEmpty else {
            DebugLog.info("SpatialDock", "mediaOpenUnavailable source=\(source.rawValue) reason=missingBundleID")
            return
        }
        let resolvedTitle = source == .system ? (mediaTrack?.displaySourceName ?? source.title) : source.title
        let running=NSRunningApplication.runningApplications(withBundleIdentifier:resolvedBundleID).filter{!$0.isTerminated}
        let url=running.count==1 ? running.first?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:resolvedBundleID) : NSWorkspace.shared.urlForApplication(withBundleIdentifier:resolvedBundleID)
        guard let url,let pin=SpatialDockPin.make(url:url,kind:.application,title:resolvedTitle,bundleID:resolvedBundleID) else {
            DebugLog.info("SpatialDock", "mediaOpenUnavailable source=\(source.rawValue) reason=missingBundle")
            return
        }
        lastMediaSource=source
        DebugLog.info("SpatialDock", "mediaOpen source=\(source.rawValue) display=\(panel.displayID) running=\(running.count)")
        // A transport-independent app open is the same Space-aware operation
        // as a pinned app click, including native reopen when no usable window
        // is available. The transient entry never changes the saved pin list.
        let entry=SpatialDockRailItem(id:pin.id,section:.pinnedApps,title:pin.title,pin:pin,runningElsewhere:!running.isEmpty)
        openPinnedHere(entry,in:panel)
    }

    private func qqPlaybackMenu()->RailMenuEntry? {
        let apps=NSRunningApplication.runningApplications(withBundleIdentifier:SpatialMediaSource.qqMusic.bundleID).filter{!$0.isTerminated}
        guard apps.count==1,let app=apps.first,let identity=SpatialDockProcessIdentity.read(app) else{return nil}
        let pid=app.processIdentifier
        func command(_ title:String,_ action:SpatialMediaCommand)->RailMenuEntry {
            RailMenuEntry(title:title){[weak self] in
                guard let self,self.shouldRun,self.spaceTransition==nil,
                      let current=NSRunningApplication(processIdentifier:pid),!current.isTerminated,
                      SpatialDockProcessIdentity.read(current)==identity else{return}
                DispatchQueue.main.async {
                    SpatialDockMediaService.shared.perform(action,source:.qqMusic){success in if !success {NSSound.beep()}}
                }
            }
        }
        return RailMenuEntry(title:L("QQ 音乐播放控制","QQ Music Controls"),children:[
            command(L("播放 / 暂停","Play / Pause"),.toggle),
            command(L("上一首","Previous"),.previous),
            command(L("下一首","Next"),.next)
        ])
    }

    private func activityChoices(_ kind:SpatialDockActivityKind,in panel:SpatialDockPanel)->[RailMenuEntry] {
        var rows:[RailMenuEntry]=[]
        if activityPreferences.pinned.contains(kind) {
            var row=RailMenuEntry(title:L("取消固定","Unpin Activity")){[weak self] in self?.changeActivities{$0.unpin(kind)}}
            row.checked=true;rows.append(row)
        } else if activityPreferences.pinned.count < SpatialDockActivityPreferences.limit {
            rows.append(RailMenuEntry(title:L("保留在 Dock","Keep in Dock")){[weak self] in self?.changeActivities{_=$0.pin(kind)}})
        } else {
            let options=activityPreferences.pinned.map { old in
                RailMenuEntry(title:L("替换 \(old.title)","Replace \(old.title)")){[weak self] in self?.changeActivities{_=$0.pin(kind,replacing:old)}}
            }
            rows.append(RailMenuEntry(title:L("固定并替换…","Pin and Replace…"),children:options))
        }
        if activityPreferences.hidden.contains(kind) {
            rows.append(RailMenuEntry(title:L("自动显示活动","Show Automatically")){[weak self] in self?.changeActivities{$0.show(kind)}})
        } else {
            rows.append(RailMenuEntry(title:L("隐藏此活动","Hide Activity")){[weak self] in self?.changeActivities{$0.hide(kind)}})
        }
        if kind == .music {
            let styles=SpatialDockMusicStyle.allCases.map { style -> RailMenuEntry in
                var row=RailMenuEntry(title:style.title){[weak self] in self?.changeActivities{$0.musicStyle=style}}
                row.checked = activityPreferences.musicStyle == style
                return row
            }
            rows.append(RailMenuEntry(title:L("音乐显示样式","Music Display Style"),children:styles))
            if let qq=qqPlaybackMenu(){rows.append(qq)}
            let players=SpatialMediaSource.knownApps.filter{NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0.bundleID) != nil}.map{source in
                RailMenuEntry(title:source.title){[weak self,weak panel] in if let panel {self?.openPlayer(source,in:panel)}}
            }
            if !players.isEmpty {rows.append(RailMenuEntry(title:L("打开播放器","Open Player"),children:players))}
        }
        rows.append(RailMenuEntry(title:L("打开","Open")){[weak self,weak panel] in if let panel {self?.openActivity(kind,in:panel)}})
        return rows
    }

    private func showActivityMenu(_ kind:SpatialDockActivityKind?,in panel:SpatialDockPanel,anchor:NSPoint) {
        var rows=kind.map{activityChoices($0,in:panel)} ?? []
        if !rows.isEmpty {rows.append(.divider)}
        let modules=SpatialDockActivityKind.allCases.map { item -> RailMenuEntry in
            RailMenuEntry(title:item.title,children:activityChoices(item,in:panel))
        }
        rows.append(RailMenuEntry(title:L("活动组件","Activities"),children:modules))
        rows.append(RailMenuEntry(title:L("恢复自动活动","Reset Automatic Activities")){[weak self] in self?.changeActivities{$0=SpatialDockActivityPreferences()}})
        showMenu(kind?.title ?? L("Dock 活动","Dock Activities"),entries:rows,in:panel,anchor:anchor,
                 anchorID:kind.map(SpatialDockRailID.slot(for:)),scope:kind == nil ? .dockBackground : .item)
    }

    private func pinMenu(_ item:SpatialDockRailItem)->[RailMenuEntry] {
        if let existing=item.pin {
            return [RailMenuEntry(title:L("从 Dock 中移除","Remove from Dock")){ [weak self] in self?.unpin(existing) }]
        }
        if let candidate=item.pinCandidate {
            return [RailMenuEntry(title:L("在 Dock 中保留","Keep in Dock")){ [weak self] in self?.pin(candidate,before:nil) }]
        }
        return []
    }

    /// Explicit context-menu actions are application-wide, like the native
    /// Dock. Never attach these to a recycled PID or invoke private Dock menus.
    private func runningPID(for item:SpatialDockRailItem)->pid_t? {
        if item.isUnifiedApplication {
            guard let pid = item.appPID, item.permitsUnifiedPID(pid, identity: appIdentities[pid]), processIsCurrent(pid) else { return nil }
            return pid
        }
        if let pid=item.group?.pid {return processIsCurrent(pid) ? pid:nil}
        if let pid=item.attentionOnlyPID,let identity=item.attentionIdentity {
            return appIdentities[pid] == identity && processIsCurrent(pid) ? pid:nil
        }
        guard let pin=item.pin, pin.kind == .application else{return nil}
        let exact=applications.filter{$0.path==pin.path}
        let matches=exact.isEmpty ? applications.filter{pin.bundleID != nil && $0.bundleID==pin.bundleID} : exact
        guard matches.count==1,let pid=matches.first?.pid,processIsCurrent(pid) else{return nil}
        return pid
    }

    private func appBundleID(for item: SpatialDockRailItem) -> String? {
        (item.pin ?? item.pinCandidate)?.bundleID
            ?? runningPID(for: item).flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
    }

    private func appBundleURL(for item: SpatialDockRailItem) -> URL? {
        if item.isUnifiedApplication, let pid = runningPID(for: item),
           let url = NSRunningApplication(processIdentifier: pid)?.bundleURL { return url }
        if let pin = item.pin ?? item.pinCandidate, pin.kind == .application { return pin.url }
        return runningPID(for: item).flatMap { NSRunningApplication(processIdentifier: $0)?.bundleURL }
    }

    private func windowMenuEntries(_ choices: [SpatialDockWindowChoice], expected: SpatialDockProcessIdentity?) -> [RailMenuEntry] {
        guard !choices.isEmpty, let expected else { return [] }
        var heading = RailMenuEntry(title: L("窗口（\(choices.count)）", "Windows (\(choices.count))"))
        heading.enabled = false
        var rows = [heading]
        for choice in choices {
            var row = RailMenuEntry(title: choice.menuDisplayTitle) { [weak self] in
                self?.activateAnyWindow(choice.window, title: choice.title, expectedIdentity: expected, nativeMenuOnly: choice.nativeMenuOnly, nativeMenuReference: choice.nativeMenuReference)
            }
            row.checked = choice.isFocused
            rows.append(row)
        }
        rows.append(.divider)
        return rows
    }

    private func recentDocumentEntries(urls: [URL], appURL: URL?) -> [RailMenuEntry] {
        let started=ProcessInfo.processInfo.systemUptime
        let rows=urls.map { url in
            var row = RailMenuEntry(title: url.lastPathComponent) {
                if let appURL {
                    NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                        if error != nil { DispatchQueue.main.async { NSSound.beep() } }
                    }
                } else {
                    if !NSWorkspace.shared.open(url) { NSSound.beep() }
                }
            }
            row.image = SpatialDockContextMenuService.smallFileIcon(for: url)
            return row
        }
        DebugLog.info("SpatialDock","menuRecentRows count=\(rows.count) mainMs=\(Int((ProcessInfo.processInfo.systemUptime-started)*1000))")
        return rows
    }

    private func appMenu(
        _ item:SpatialDockRailItem,
        open: @escaping ()->Void,
        quickActions: [SpatialDockAppAction] = [],
        hasWindows: Bool = false
    )->[RailMenuEntry] {
        let bundle = appBundleID(for: item)
        let isSelfApp = bundle == Bundle.main.bundleIdentifier || runningPID(for: item) == getpid()

        var options = pinMenu(item)
        if isSelfApp {
            var loginRow = RailMenuEntry(title: L("登录时打开", "Open at Login")) {
                do {
                    try LaunchAtLoginManager.setEnabled(!LaunchAtLoginManager.isEnabled)
                } catch let conflict as LaunchAtLoginPathConflict {
                    LaunchAtLoginManager.presentPathConflict(conflict, in: nil)
                } catch {
                    LaunchAtLoginManager.openLoginItemsSettings()
                }
            }
            loginRow.checked = LaunchAtLoginManager.isEnabled
            options.append(loginRow)
        } else if item.pin?.kind == .application || item.pinCandidate?.kind == .application {
            options.append(RailMenuEntry(title: L("登录项设置…", "Login Items Settings…")) {
                LaunchAtLoginManager.openLoginItemsSettings()
            })
        }
        if let pin = item.pin ?? item.pinCandidate {
            options.append(RailMenuEntry(title:L("在访达中显示","Show in Finder")) {
                FileActions.revealInFinder([pin.url])
            })
        }

        var rows:[RailMenuEntry]=[]
        let pid = runningPID(for: item)
        let expected = pid.flatMap { appIdentities[$0] }

        if !quickActions.isEmpty, let pid, let expected {
            for action in quickActions {
                rows.append(RailMenuEntry(title: action.title) { [weak self] in
                    guard let self, self.shouldRun, self.spaceTransition == nil,
                          self.appIdentities[pid] == expected, self.processIsCurrent(pid) else { return }
                    SpatialDockQuickActions.perform(action, pid: pid, expectedIdentity: expected)
                })
            }
        }
        if bundle == SpatialMediaSource.qqMusic.bundleID, let qq = qqPlaybackMenu() {
            rows.append(qq)
        }
        if !rows.isEmpty { rows.append(.divider) }
        if !options.isEmpty { rows.append(RailMenuEntry(title:L("选项","Options"),children:options)) }

        guard let pid, let expected,
              let app = NSRunningApplication(processIdentifier: pid) else {
            if !rows.isEmpty { rows.append(.divider) }
            rows.append(RailMenuEntry(title:L("打开","Open"),action:open))
            if item.nativeBackgroundRunning {
                let path = (item.pin ?? item.pinCandidate)?.path
                rows.append(RailMenuEntry(title: L("停止在后台运行", "Stop Running in Background")) { [weak self] in
                    self?.stopNativeBackground(item, path: path)
                })
            }
            return rows
        }

        rows.append(.divider)
        if hasWindows {
            rows.append(RailMenuEntry(title: L("显示所有窗口", "Show All Windows")) {
                SpatialDockNativeActions.showAllWindows(pid: pid, expectedIdentity: expected)
            })
        }
        if app.isHidden {
            rows.append(RailMenuEntry(title:L("显示","Show"),action:open))
        } else {
            rows.append(RailMenuEntry(title:L("隐藏","Hide")) { [weak self] in
                guard let self,self.appIdentities[pid]==expected,self.processIsCurrent(pid),
                      let running=NSRunningApplication(processIdentifier:pid) else{return}
                if pid==getpid(){NSApp.hide(nil)}else{running.hide()}
                self.requestRefresh()
            })
        }
        var hideOthers = RailMenuEntry(title: L("隐藏其他", "Hide Others")) { [weak self] in
            guard let self, self.appIdentities[pid] == expected, self.processIsCurrent(pid) else { return }
            SpatialDockNativeActions.hideOtherApplications(except: pid)
            self.requestRefresh()
        }
        hideOthers.isAlternate = true
        hideOthers.keyEquivalentModifierMask = .option
        rows.append(hideOthers)

        rows.append(RailMenuEntry(title:L("退出","Quit")) { [weak self] in
            guard let self,self.appIdentities[pid]==expected,self.processIsCurrent(pid),
                  let running=NSRunningApplication(processIdentifier:pid) else{return}
            if pid==getpid(){NSApp.terminate(nil)}else{running.terminate()}
            self.requestRefresh()
        })
        var forceQuit = RailMenuEntry(title: L("强制退出", "Force Quit")) { [weak self] in
            guard let self, self.appIdentities[pid] == expected, self.processIsCurrent(pid),
                  let running = NSRunningApplication(processIdentifier: pid) else { return }
            if pid == getpid() { NSApp.terminate(nil) } else { running.forceTerminate() }
            self.requestRefresh()
        }
        forceQuit.isAlternate = true
        forceQuit.keyEquivalentModifierMask = .option
        rows.append(forceQuit)
        return rows
    }

    private func folderContextMenu(_ pin:SpatialDockPin)->[RailMenuEntry] {
        let style=pin.folderStyle ?? SpatialDockFolderStyle()
        func options<T:Equatable>(_ values:[(T,String)],current:T, update:@escaping (inout SpatialDockFolderStyle,T)->Void)->[RailMenuEntry] {
            values.map { value,title in
                var row=RailMenuEntry(title:title){[weak self] in
                    guard let self,let i=self.pins?.firstIndex(where:{$0.path==pin.path}) else{return}
                    var next=self.pins?[i].folderStyle ?? SpatialDockFolderStyle()
                    update(&next,value); self.pins?[i].folderStyle=next
                    self.pinStore.save(self.pins ?? []); self.redrawAfterPinChange()
                }
                row.checked=value==current;return row
            }
        }
        return [
            RailMenuEntry(title:L("排序方式","Sort By"),children:options([
                (.name,L("名称","Name")),(.dateAdded,L("添加日期","Date Added")),(.dateModified,L("修改日期","Date Modified")),
                (.dateCreated,L("创建日期","Date Created")),(.kind,L("种类","Kind"))],current:style.sort){$0.sort=$1}),
            RailMenuEntry(title:L("显示为","Display As"),children:options([(.stack,L("叠放","Stack")),(.folder,L("文件夹","Folder"))],current:style.display){$0.display=$1}),
            RailMenuEntry(title:L("查看内容方式","View Content As"),children:options([(.automatic,L("自动","Automatic")),(.fan,L("扇形","Fan")),(.grid,L("网格","Grid")),(.list,L("列表","List"))],current:style.view){$0.view=$1})
        ]
    }

    private func showMenu(_ title:String,entries:[RailMenuEntry],in panel:SpatialDockPanel,anchor:NSPoint,
                          anchorID:SpatialDockRailID? = nil,scope:SpatialDockContextMenuScope = .item) {
        guard shouldRun,spaceTransition == nil,panels[panel.displayID] === panel,!entries.isEmpty else { return }
        let preparationStart=ProcessInfo.processInfo.systemUptime
        // AppKit supplies the actual menu material, keyboard navigation and
        // native submenu tracking. Keep target objects alive throughout tracking.
        let menu=NSMenu(title:title)
        var targets:[SpatialDockMenuAction]=[]
        func add(_ entries:[RailMenuEntry],to menu:NSMenu) {
            menu.autoenablesItems=false
            for entry in entries {
                if entry.separator {
                    // Separate meaningful sections only, including submenus.
                    if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
                    continue
                }
                let row=NSMenuItem(title:entry.title,action:nil,keyEquivalent:"")
                row.state=entry.checked ? .on:.off
                row.image=entry.image
                row.isAlternate=entry.isAlternate
                row.keyEquivalentModifierMask=entry.keyEquivalentModifierMask
                row.isEnabled=entry.enabled
                if !entry.children.isEmpty {
                    let submenu=NSMenu(title:entry.title);add(entry.children,to:submenu);row.submenu=submenu
                } else if let action=entry.action, entry.enabled {
                    let target=SpatialDockMenuAction(action);targets.append(target);row.target=target;row.action=#selector(SpatialDockMenuAction.run)
                }
                menu.addItem(row)
            }
            if let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
        }
        add(entries,to:menu)
        if scope.showsNativeDockRestore(hidesNativeDock:AppSettings.shared.spatialDockHidesNativeDock) {
            add([.divider,RailMenuEntry(title:L("恢复原生 Dock","Restore Native Dock")){
                DispatchQueue.main.async {
                    AppSettings.shared.spatialDockHidesNativeDock = false
                    SpatialDockController.shared.syncRunningState()
                }
            }],to:menu)
        }
        menu.update()
        let menuSize = SpatialDockContextMenuPosition.visibleMenuSize(menu)
        let liveAnchor: NSPoint
        if let anchorID {
            guard let resolved = panel.bar.contextMenuAnchor(for: anchorID) else { return }
            liveAnchor = resolved
        } else { liveAnchor = anchor }
        let anchorInWindow = panel.bar.convert(liveAnchor, to: nil)
        let anchorInScreen = panel.panel.convertToScreen(NSRect(origin: anchorInWindow, size: .zero)).origin
        let visibleFrame = panel.panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(origin: .zero, size: CGSize(width: 1440, height: 900))
        let popUpScreen = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: anchorInScreen,
            menuSize: menuSize,
            visibleFrame: visibleFrame
        )
        let popUpWindow = panel.panel.convertPoint(fromScreen: popUpScreen)
        let popUpLocal = panel.bar.convert(popUpWindow, from: nil)

        menuOpen=true; activeMenu=menu
        let trackingStart=ProcessInfo.processInfo.systemUptime
        DebugLog.info("SpatialDock","menuTracking begin prepMs=\(Int((trackingStart-preparationStart)*1000)) rows=\(menu.items.count)")
        _=withExtendedLifetime(targets){menu.popUp(positioning:nil,at:popUpLocal,in:panel.bar)}
        DebugLog.info("SpatialDock","menuTracking end trackingMs=\(Int((ProcessInfo.processInfo.systemUptime-trackingStart)*1000))")
        menuOpen=false; activeMenu=nil; requestRefresh()
    }

    private func openAttentionHere(_ entry:SpatialDockRailItem,in panel:SpatialDockPanel) {
        guard shouldRun,spaceTransition==nil,panels[panel.displayID]===panel,
              let pid=entry.attentionOnlyPID,let identity=entry.attentionIdentity,
              attentionRequests[pid]==identity,appIdentities[pid]==identity,processIsCurrent(pid) else{return}
        let token=index.beginInteraction(),current=lifecycle
        index.openRunningPinnedAppHere(pid:pid,display:panel.displayID,displays:displaySnapshot(),
            expectedIdentity:identity,token:token,expectedSpace:lastSnapshot?.activeSpaceIDs[panel.displayID],
            moveMode:AppSettings.shared.spatialDockAppMoveMode.effectiveOnCurrentSystem,
            openOwnWindow:{false}) { [weak self,weak panel] result in
                guard let self,let panel,self.lifecycle==current,self.shouldRun,self.spaceTransition==nil,
                      self.panels[panel.displayID]===panel,self.index.isInteractionCurrent(token),
                      self.appIdentities[pid]==identity,self.processIsCurrent(pid) else{return}
                // Explicit user click only. Use the same confirmed fallback
                // policy as pinned-app routing; receiving attention never opens.
                if SpatialDockNativeFallbackPolicy.shouldOpen(for:result,current:true) {
                    self.nativeOpenApplication(entry,preferredPID:pid,reason:"attentionHere.\(result)")
                }
                self.requestRefresh()
            }
    }

    /// A native-only app is a presentation launcher, not a process/window
    /// identity. Refresh real regular-app inventory at the explicit click;
    /// never send a move/activation request to a guessed background helper.
    /// Native Dock keeps recent documents, Options, Open, and
    /// "Stop Running in Background" for LaunchServices background tiles.
    /// Spatial Dock must mirror that full menu when the native Dock is hidden.
    private func presentNativeBackgroundMenu(_ entry: SpatialDockRailItem, in panel: SpatialDockPanel, anchor: NSPoint) {
        guard shouldRun, spaceTransition == nil, panels[panel.displayID] === panel else { return }
        let current = lifecycle
        let bundleID = appBundleID(for: entry)
        let appURL = appBundleURL(for: entry)
        let path: String? = {
            if case let .nativeBackground(value) = entry.id { return value }
            return (entry.pin ?? entry.pinCandidate)?.path
        }()
        let panelID = panel.displayID
        SpatialDockContextMenuService.loadPayload(bundleIdentifier: bundleID, runningPID: nil) { [weak self] payload in
            guard let self, self.lifecycle == current, self.shouldRun, self.spaceTransition == nil,
                  let panel = self.panels[panelID], self.panels[panelID] === panel else { return }
            self.showMenu(entry.title,
                          entries: self.nativeBackgroundMenuEntries(entry,
                                                                    in: panel,
                                                                    recentDocuments: payload.recentDocuments,
                                                                    appURL: appURL,
                                                                    path: path),
                          in: panel, anchor: anchor, anchorID: entry.id)
        }
    }

    private func nativeBackgroundMenuEntries(_ entry: SpatialDockRailItem,
                                             in panel: SpatialDockPanel,
                                             recentDocuments: [URL],
                                             appURL: URL?,
                                             path: String?) -> [RailMenuEntry] {
        var options = pinMenu(entry)
        if let pin = entry.pin ?? entry.pinCandidate {
            options.append(RailMenuEntry(title: L("在访达中显示", "Show in Finder")) {
                FileActions.revealInFinder([pin.url])
            })
            if pin.kind == .application {
                options.append(RailMenuEntry(title: L("登录项设置…", "Login Items Settings…")) {
                    LaunchAtLoginManager.openLoginItemsSettings()
                })
            }
        }

        let layout = SpatialDockNativeBackgroundMenuLayout.rows(
            recentNames: recentDocuments.map(\.lastPathComponent),
            includesOptions: !options.isEmpty
        )
        var rows: [RailMenuEntry] = []
        var recentIndex = 0
        for item in layout {
            switch item {
            case .recent(_):
                guard recentIndex < recentDocuments.count else { continue }
                let url = recentDocuments[recentIndex]
                recentIndex += 1
                rows.append(contentsOf: self.recentDocumentEntries(urls: [url], appURL: appURL))
            case .divider:
                rows.append(.divider)
            case .options:
                rows.append(RailMenuEntry(title: L("选项", "Options"), children: options))
            case .open:
                rows.append(RailMenuEntry(title: L("打开", "Open")) { [weak self, weak panel] in
                    guard let self, let panel else { return }
                    if case .nativeBackground = entry.id {
                        self.openNativeBackground(entry, in: panel)
                    } else {
                        self.open(entry)
                    }
                })
            case .stop:
                rows.append(RailMenuEntry(title: L("停止在后台运行", "Stop Running in Background")) { [weak self] in
                    self?.stopNativeBackground(entry, path: path)
                })
            }
        }
        return rows
    }

    private func stopNativeBackground(_ entry: SpatialDockRailItem, path: String?) {
        guard shouldRun else { return }
        let resolvedPath = path
            ?? (entry.pin ?? entry.pinCandidate)?.path
            ?? {
                if case let .nativeBackground(value) = entry.id { return value }
                return nil
            }()
        guard let resolvedPath else { return }
        let bundleID = (entry.pin ?? entry.pinCandidate)?.bundleID ?? appBundleID(for: entry)
        let stopped = SpatialDockNativeBackgroundPolicy.stopRunningInBackground(
            path: resolvedPath,
            bundleID: bundleID,
            onComplete: { [weak self] in
                guard let self, self.shouldRun else { return }
                self.probeNativeTiles(force: true)
                self.requestRefresh()
            }
        )
        DebugLog.info("SpatialDock", "nativeBackgroundStop path=\(resolvedPath) stopped=\(stopped.count) pids=\(stopped)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.shouldRun else { return }
            self.probeNativeTiles(force: true)
            self.requestRefresh()
        }
        requestRefresh()
    }

    private func openNativeBackground(_ entry:SpatialDockRailItem,in panel:SpatialDockPanel) {
        guard shouldRun,spaceTransition == nil,panels[panel.displayID] === panel else{return}
        let regular = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && $0.activationPolicy == .regular }.map {
            SpatialDockAppDescriptor(pid:$0.processIdentifier,path:$0.bundleURL?.standardizedFileURL.path,
                title:$0.localizedName ?? "",bundleID:$0.bundleIdentifier)
        }
        guard SpatialDockNativeBackgroundPolicy.permitsOpen(entry,applications:regular,nativeSnapshot:nativeTileSnapshot) else {
            requestRefresh();return
        }
        _ = index.beginInteraction()
        nativeOpenApplication(entry)
    }

    private func hoverStatus(for entry:SpatialDockRailItem,display:CGDirectDisplayID) -> SpatialDockHoverStatus? {
        SpatialDockHoverStatusPolicy.resolve(entry:entry,applications:applications,snapshot:lastSnapshot,
            display:display,foregroundPID:NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }

    private func refreshHoverStatuses() {
        for panel in panels.values {panel.bar.refreshVisibleHoverStatus()}
    }

    /// A native status/badge-only refresh must not recalculate rail geometry.
    /// Real background app appearance/disappearance is membership, however.
    /// If input is gated let the accepted scope/normal menu reconciliation
    /// consume the new snapshot. Return true only if we rendered membership.
    @discardableResult
    private func nativeTileSnapshotDidChange(previous: SpatialDockNativeTileSnapshot) -> Bool {
        let before=SpatialDockNativeBackgroundPolicy.candidates(applications:applications,nativeSnapshot:previous)
        let after=SpatialDockNativeBackgroundPolicy.candidates(applications:applications,nativeSnapshot:nativeTileSnapshot)
        guard before != after else {refreshHoverStatuses();return false}
        guard shouldRun,spaceTransition == nil,!menuOpen,let snapshot=lastSnapshot else {
            requestRefresh();refreshHoverStatuses();return false
        }
        autoreleasepool {render(snapshot,animatedMembership:false)}
        return true
    }

    private func selectRail(_ entry:SpatialDockRailItem,in panel:SpatialDockPanel,anchor:NSPoint,forceMenu:Bool) {
        guard shouldRun,spaceTransition == nil,panels[panel.displayID] === panel else {
            DebugLog.info("SpatialDock","railClickRejected stage=route reason=scopeChanged pid=\(entry.appPID ?? 0)");return
        }
        DebugLog.info("SpatialDock","railClickRoute pid=\(entry.appPID ?? 0) menu=\(forceMenu) fullscreen=\(panel.isFullscreenReveal)")
        if case .nativeBackground = entry.id {
            if forceMenu {
                presentNativeBackgroundMenu(entry, in: panel, anchor: anchor)
            } else {
                openNativeBackground(entry, in: panel)
            }
            return
        }
        if let pid=entry.attentionOnlyPID {
            guard let identity=entry.attentionIdentity,attentionRequests[pid]==identity,
                  appIdentities[pid]==identity,processIsCurrent(pid) else {requestRefresh();return}
            if forceMenu {
                var rows=[RailMenuEntry(title:L("在这里打开","Open Here")) { [weak self,weak panel] in
                    guard let self,let panel else{return}
                    self.openAttentionHere(entry,in:panel)
                }]
                let pins=pinMenu(entry)
                if !pins.isEmpty {rows += [.divider]+pins}
                showMenu(entry.title,entries:rows,in:panel,anchor:anchor,anchorID:entry.id)
            } else {openAttentionHere(entry,in:panel)}
            return
        }
        switch SpatialDockRailPolicy.unifiedSelection(entry,fullscreenReveal:panel.isFullscreenReveal,forceMenu:forceMenu,
                                                    ordinaryUnified:AppSettings.shared.spatialDockMode == .unified) {
        case .some(.nativeOpen): open(entry); return
        case .some(.openHere):
            // Unified tiles route every normal left click to "open here".
            // Apply the repeat-click minimize/hide toggle first; only a click
            // that is not a toggle continues into open/focus/migration.
            if beginUnifiedClickToggle(entry, in: panel) { return }
            openPinnedHere(entry,in:panel); return
        case .some(.ignore): return
        case .some(.contextMenu), nil: break
        }
        if entry.isFullscreen, let group = entry.group {
            if forceMenu { select(group: group, in: panel, anchor: anchor, forceMenu: true, entry: entry) }
            else { selectFullscreen(group: group, in: panel, anchor: anchor, forceMenu: false, title: entry.displayTitle) }
            return
        }
        if let group=entry.group {
            select(group:group,in:panel,anchor:anchor,forceMenu:forceMenu,entry:entry)
            return
        }
        if !forceMenu, let pin=entry.pin,pin.kind == .folder,
           let items=folderStacks.items(pin), !items.isEmpty {
            showFolder(pin,items:items,in:panel,anchor:anchor)
            return
        }
        if forceMenu {
            if entry.id == .trash {
                var emptyRow = RailMenuEntry(title: L("清倒废纸篓…", "Empty Trash…")) { [weak self] in
                    // The existing explicit confirmation remains required.
                    SpatialDockNativeActions.promptAndEmptyTrash(knownNonempty: self?.trashMonitor.displayState == .full)
                }
                emptyRow.enabled = trashMonitor.displayState == .full
                let rows: [RailMenuEntry] = [
                    RailMenuEntry(title: L("打开", "Open")) { [weak self] in self?.open(entry) },
                    .divider,
                    emptyRow
                ]
                showMenu(entry.title, entries: rows, in: panel, anchor: anchor, anchorID: entry.id)
                return
            }
            if entry.pin?.kind == .application || entry.isUnifiedApplication {
                // A pinned tile can still be LaunchServices-background-only.
                // Reuse the native background menu (Options / Stop) instead of
                // the cold-start Open+Options shell that omits Stop.
                if entry.nativeBackgroundRunning, runningPID(for: entry) == nil {
                    presentNativeBackgroundMenu(entry, in: panel, anchor: anchor)
                    return
                }
                let token = index.beginInteraction()
                let current = lifecycle
                let bundleID = appBundleID(for: entry)
                let appURL = appBundleURL(for: entry)
                let pid = runningPID(for: entry)
                let expectedLaunch = pid.flatMap { appIdentities[$0] }
                let displays = displaySnapshot()
                var resolvedPayload: SpatialDockAppContextPayload?
                var resolvedWindows: [SpatialDockWindowChoice]? = (pid != nil && expectedLaunch != nil) ? nil : []

                func presentIfReady() {
                    guard let payload = resolvedPayload, let windowRows = resolvedWindows,
                          self.lifecycle == current, self.shouldRun,
                          self.spaceTransition == nil, self.panels[panel.displayID] === panel,
                          self.index.isInteractionCurrent(token) else { return }
                    var rows = self.windowMenuEntries(windowRows, expected: expectedLaunch)
                    if !payload.recentDocuments.isEmpty {
                        rows += self.recentDocumentEntries(urls: payload.recentDocuments, appURL: appURL)
                        rows.append(.divider)
                    }
                    let openTitle = entry.runningElsewhere
                        ? L("前往已打开的应用（可能切换桌面）", "Go to open app (may switch desktop)")
                        : L("打开", "Open")
                    let openHandler: () -> Void = { [weak self, weak panel] in
                        guard let self, let panel, self.panels[panel.displayID] === panel else { return }
                        if entry.isUnifiedApplication {
                            guard (panel.isFullscreenReveal || AppSettings.shared.spatialDockMode == .unified),
                                  self.lifecycle == current,self.index.isInteractionCurrent(token) else { return }
                        }
                        self.open(entry)
                    }
                    if pid != nil || entry.runningElsewhere {
                        if !panel.isFullscreenReveal {
                            rows.append(RailMenuEntry(title: L("在当前桌面打开", "Open on This Desktop")) { [weak self, weak panel] in
                                if let panel { self?.openPinnedHere(entry, in: panel) }
                            })
                        }
                        rows.append(RailMenuEntry(title: L("前往已有窗口（可能切换桌面）", "Go to Existing Window (May Switch Desktop)"), action: openHandler))
                        rows.append(.divider)
                    }
                    // A new-window command creates a new instance of a window;
                    // opening here may instead focus or move an existing one.
                    // Keep the app's actual command alongside both routes.
                    if pid == nil {
                        if !entry.runningElsewhere { rows.append(RailMenuEntry(title: openTitle, action: openHandler)) }
                        let extra = self.appMenu(entry, open: openHandler, quickActions: payload.quickActions, hasWindows: false)
                            .filter { $0.title != L("打开", "Open") }
                        if !extra.isEmpty {
                            if extra.first?.separator != true { rows.append(.divider) }
                            rows += extra
                        }
                    } else {
                        rows += self.appMenu(entry, open: openHandler, quickActions: payload.quickActions, hasWindows: !windowRows.isEmpty)
                    }
                    self.showMenu(entry.title, entries: rows, in: panel, anchor: anchor, anchorID: entry.id)
                }

                if let pid, let expectedLaunch {
                    index.allWindowChoices(pid: pid, displays: displays, expectedLaunch: expectedLaunch, token: token) { [weak self] choices in
                        guard self != nil else { return }
                        resolvedWindows = choices
                        presentIfReady()
                    }
                }
                SpatialDockContextMenuService.loadPayload(bundleIdentifier: bundleID, runningPID: pid) { [weak self] payload in
                    guard self != nil else { return }
                    resolvedPayload = payload
                    presentIfReady()
                }
                return
            }
            let title = L("打开", "Open")
            var rows = [RailMenuEntry(title: title) { [weak self] in self?.open(entry) }]
            if let pin = entry.pin, pin.kind == .folder { rows += [.divider] + folderContextMenu(pin) }
            let pins = pinMenu(entry)
            if !pins.isEmpty { rows += [.divider] + pins }
            showMenu(entry.title,entries:rows,in:panel,anchor:anchor,anchorID:entry.id)
        } else if entry.pin?.kind == .application { openPinnedHere(entry, in: panel) }
        else { open(entry) }
    }

    private func selectFullscreen(group: SpatialDockAppGroup, in panel: SpatialDockPanel, anchor: NSPoint,
                                  forceMenu: Bool, title: String) {
        guard shouldRun, spaceTransition == nil, panels[panel.displayID] === panel,
              processIsCurrent(group.pid), let identity = appIdentities[group.pid], !group.windows.isEmpty else {
            requestRefresh(); return
        }
        if group.windows.count == 1, !forceMenu {
            activateFullscreen(group.windows[0], in: panel, fallbackToNative: true)
            return
        }
        let token = index.beginInteraction(), current = lifecycle
        index.fullscreenChoices(group: group, displays: displaySnapshot(), expectedLaunch: identity, token: token) { [weak self, weak panel] choices in
            guard let self, let panel, self.lifecycle == current, self.shouldRun, self.spaceTransition == nil,
                  self.panels[panel.displayID] === panel, self.index.isInteractionCurrent(token) else { return }
            if choices.isEmpty {
                if !forceMenu { self.nativeOpenApplication(preferredPID: group.pid, reason: "fullscreenChoicesUnavailable") }
                else { DebugLog.info("SpatialDock", "fullscreenChoicesUnavailable pid=\(group.pid)") }
                self.requestRefresh(); return
            }
            // A native fullscreen Space may contain an internal composition
            // window alongside the real AX window. Only the resolved choices
            // determine whether a picker is necessary.
            if choices.count == 1, !forceMenu {
                if choices[0].nativeMenuOnly {
                    self.activateAnyWindow(choices[0].window, title: choices[0].title, expectedIdentity: identity, nativeMenuOnly: true)
                } else { self.activateFullscreen(choices[0].window, in: panel, fallbackToNative: true) }
                return
            }
            let rows = choices.map { choice in
                var row = RailMenuEntry(title: choice.menuDisplayTitle) { [weak self, weak panel] in
                    guard let panel else { return }
                    if choice.nativeMenuOnly {
                        self?.activateAnyWindow(choice.window, title: choice.title, expectedIdentity: identity, nativeMenuOnly: true)
                    } else { self?.activateFullscreen(choice.window, in: panel) }
                }
                row.checked = choice.isFocused
                return row
            }
            self.showMenu(title, entries: rows, in: panel, anchor: anchor, anchorID: .fullscreen(group.pid))
        }
    }

    private func activateFullscreen(_ window: SpatialDockWindow, in panel: SpatialDockPanel, fallbackToNative: Bool = false) {
        guard shouldRun, spaceTransition == nil, panels[panel.displayID] === panel,
              processIsCurrent(window.pid), let identity = appIdentities[window.pid] else { return }
        let token = index.beginInteraction(), current = lifecycle
        index.activateFullscreenWindow(window, displays: displaySnapshot(), expectedLaunch: identity, token: token) { [weak self] success in
            // The desired Space change itself invalidates the old ordinary
            // rail. Do not display a false failure over the fullscreen app.
            guard let self, self.lifecycle == current else { return }
            if !success, self.index.isInteractionCurrent(token), self.shouldRun, self.spaceTransition == nil {
                if fallbackToNative { self.nativeOpenApplication(preferredPID: window.pid, reason: "fullscreenFocusUnavailable") }
                else { DebugLog.info("SpatialDock", "fullscreenFocusUnavailable pid=\(window.pid)") }
            }
            self.requestRefresh()
        }
    }

    private func closeFolderBrowser() {
        folderBrowserGeneration &+= 1
        let grid=folderGrid, menu=folderMenu
        folderGrid=nil;folderMenu=nil
        if grid != nil || menu != nil {menuOpen=false}
        grid?.close()
        menu?.dismiss(animated:false)
    }

    private func showFolder(_ pin:SpatialDockPin,items:[SpatialDockFolderItem],in panel:SpatialDockPanel,anchor:NSPoint) {
        closeFolderBrowser()
        let generation=folderBrowserGeneration
        let close:()->Void = { [weak self] in
            guard let self,self.folderBrowserGeneration==generation else{return}
            self.folderGrid=nil;self.folderMenu=nil;self.menuOpen=false;self.requestRefresh()
        }
        menuOpen=true
        let rect=NSRect(x:anchor.x-24,y:anchor.y-48,width:48,height:48)
        let style=pin.folderStyle?.view ?? .automatic
        if style == .grid || (style == .automatic && items.count>8) {
            let browser=SpatialDockFolderGrid();folderGrid=browser
            browser.present(pin:pin,items:items,from:panel.bar,anchor:rect,artwork:{ [weak self] item in
                self?.folderStacks.artwork(item,in:pin)
            },onClose:close)
            if browser.isPresented {return}
            browser.close()
            menuOpen=true
        }
        var rows:[GlassMorphMenuItem]=[.sectionHeader(pin.title)]
        rows += items.prefix(style == .fan ? 12:24).map { item in
            let isFolder = item.kind == "public.folder" || item.kind == "public.directory"
            let ext = item.url.pathExtension
            let hint: String? = isFolder ? L("文件夹","Folder") : (ext.isEmpty ? nil : "." + ext.lowercased())
            return .action(title:item.title,image:folderStacks.artwork(item,in:pin) ?? FileIconCache.shared.icon(forPath:item.url.path,pointSize:28),trailingHint:hint) {
                SpatialDockFolderActions.open(item.url)
            }
        }
        rows += [.separator(),.action(title:L("打开文件夹","Open Folder"),symbol:"folder") {
SpatialDockFolderActions.open(pin.url)
        }]
        let screenRect=panel.panel.convertToScreen(panel.bar.convert(rect,to:nil))
        folderMenu=GlassMorphMenu.present(items:rows,anchorScreenRect:screenRect,preferredWidth:300,alignment:.trailing,onDismiss:close)
        if folderMenu == nil {menuOpen=false}
    }

    private func processIsCurrent(_ pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let expected = appIdentities[pid] else { return false }
        return SpatialDockProcessIdentity.read(app) == expected
    }

    private func activateSupplementalApp(_ pid:pid_t,in panel:SpatialDockPanel, entry: SpatialDockRailItem) {
        guard shouldRun,spaceTransition == nil else{return}
        let token=index.beginInteraction(), current=lifecycle
        let appOnly = lastSnapshot?.unlistedApps[panel.displayID]?.contains(pid) == true
        guard processIsCurrent(pid),let identity=appIdentities[pid] else {
            if !appOnly { nativeOpenApplication(entry, preferredPID: pid, reason: "supplementalProcessIdentity") }
            else { requestRefresh() }
            return
        }
        index.activateScopedApp(pid:pid,display:panel.displayID,displays:displaySnapshot(),
                               expectedIdentity:identity,token:token,expectedSpace:lastSnapshot?.activeSpaceIDs[panel.displayID],
                               requiresUnlistedAvailability:appOnly) { [weak self] success in
            guard let self,self.lifecycle==current else{return}
            if !success, self.index.isInteractionCurrent(token) {
                // A global icon may have a shared window on another physical
                // display and a non-global sibling elsewhere. Never let an
                // unverified application-wide fallback select that sibling.
                if !appOnly, self.lastSnapshot?.globalPIDs.contains(pid) != true {
                    self.nativeOpenApplication(entry, preferredPID: pid, reason: "supplementalActivation")
                }
            }
            self.requestRefresh()
        }
    }

    private func select(group: SpatialDockAppGroup, in panel: SpatialDockPanel, anchor: NSPoint, forceMenu: Bool, entry: SpatialDockRailItem) {
        guard shouldRun, spaceTransition == nil, panels[panel.displayID] === panel else { return }
        guard processIsCurrent(group.pid), let expectedLaunch = appIdentities[group.pid] else {
            DebugLog.info("SpatialDock", "staleAppIdentity pid=\(group.pid)")
            if forceMenu {
                showMenu(entry.title,entries:appMenu(entry,open:{[weak self] in self?.open(entry)}),in:panel,anchor:anchor,anchorID:entry.id)
            } else if entry.pin?.kind == .application { openPinnedHere(entry, in: panel) }
            else {
                _ = index.beginInteraction()
                if lastSnapshot?.unlistedApps[panel.displayID]?.contains(group.pid) != true {
                    nativeOpenApplication(entry, preferredPID: group.pid, reason: "staleAppIdentity")
                }
                requestRefresh()
            }
            return
        }
        DebugLog.info("SpatialDock", "appClick pid=\(group.pid) windows=\(group.windows.count) menu=\(forceMenu)")
        if group.windows.isEmpty {
            if forceMenu {
                let token = index.beginInteraction()
                let current = lifecycle
                let bundleID = appBundleID(for: entry)
                let appURL = appBundleURL(for: entry)
                let displays = displaySnapshot()
                var resolvedPayload: SpatialDockAppContextPayload?
                var resolvedWindows: [SpatialDockWindowChoice]?

                func presentIfReady() {
                    guard let payload = resolvedPayload, let windowRows = resolvedWindows,
                          self.lifecycle == current, self.shouldRun,
                          self.spaceTransition == nil, self.panels[panel.displayID] === panel,
                          self.index.isInteractionCurrent(token) else { return }
                    var rows = self.windowMenuEntries(windowRows, expected: expectedLaunch)
                    if !payload.recentDocuments.isEmpty {
                        rows += self.recentDocumentEntries(urls: payload.recentDocuments, appURL: appURL)
                        rows.append(.divider)
                    }
                    let openHandler: () -> Void = { [weak self, weak panel] in
                        guard let self, let panel else { return }
                        if entry.pin?.kind == .application { self.openPinnedHere(entry, in: panel) }
                        else { self.activateSupplementalApp(group.pid, in: panel, entry: entry) }
                    }
                    let pinned = entry.pin?.kind == .application
                    rows.append(RailMenuEntry(title: pinned ? L("在当前桌面打开", "Open on This Desktop") : L("打开应用", "Open Application"), action: openHandler))
                    if pinned {
                        rows.append(RailMenuEntry(title: L("前往已有窗口（可能切换桌面）", "Go to Existing Window (May Switch Desktop)")) { [weak self] in self?.open(entry) })
                    }
                    rows.append(.divider)
                    rows += self.appMenu(entry, open: openHandler, quickActions: payload.quickActions, hasWindows: !windowRows.isEmpty)
                    self.showMenu(entry.title, entries: rows, in: panel, anchor: anchor, anchorID: entry.id)
                }

                index.allWindowChoices(pid: group.pid, displays: displays, expectedLaunch: expectedLaunch, token: token) { [weak self] choices in
                    guard self != nil else { return }
                    resolvedWindows = choices
                    presentIfReady()
                }
                SpatialDockContextMenuService.loadPayload(bundleIdentifier: bundleID, runningPID: group.pid) { [weak self] payload in
                    guard self != nil else { return }
                    resolvedPayload = payload
                    presentIfReady()
                }
            } else if entry.pin?.kind == .application { openPinnedHere(entry, in: panel) }
            else { activateSupplementalApp(group.pid, in: panel, entry: entry) }
            return
        }
        guard group.pid == getpid() || AXIsProcessTrusted() else {
            if !forceMenu, entry.pin?.kind == .application { openPinnedHere(entry, in: panel); return }
            // User explicitly invoked a window. No global activation fallback
            // that could pull focus to the wrong monitor.
            if forceMenu {
                let permission = RailMenuEntry(title:L("打开辅助功能设置…","Open Accessibility…")) {
                    PermissionManager.openSettings(for:.accessibility)
                }
                showMenu(entry.title,entries:[permission,.divider]+appMenu(entry,open:{[weak self] in self?.open(entry)}),in:panel,anchor:anchor,anchorID:entry.id)
            } else { _ = index.beginInteraction(); nativeOpenApplication(entry, preferredPID: group.pid, reason: "accessibilityUnavailable") }
            return
        }
        let token = index.beginInteraction()
        let current = lifecycle
        let displays = displaySnapshot()
        if !forceMenu, let window = group.windows.first(where: { !$0.minimized }) ?? group.windows.first {
            // CG enumeration is front-to-back; directly activate the most
            // recent local window. Right click lists the group's exact windows.
            let settings=AppSettings.shared
            let app=applications.first(where:{$0.pid==group.pid})
            let exclusions=settings.dockClickExcludedApps
            let excluded=exclusions.contains { item in
                (item.bundleIdentifier != nil && item.bundleIdentifier?.lowercased()==app?.bundleID?.lowercased()) ||
                (!item.path.isEmpty && item.path==app?.path)
            }
            let enhanced=settings.dockClickMinimizeEnabled && !excluded
            if enhanced && (NSRunningApplication(processIdentifier:group.pid)?.isActive == true || group.windows.contains(where:\.minimized)) {
                index.performEnhancedGroup(group,display:panel.displayID,displays:displays,behavior:settings.dockClickBehavior,
                    fallbackToHide:settings.dockClickFallbackToHide,expected:expectedLaunch,token:token) { [weak self,weak panel] outcome in
                    guard let self,let panel,self.lifecycle==current,self.index.isInteractionCurrent(token) else{return}
                    if let outcome {
                        if !outcome {
                            DebugLog.info("SpatialDock", "enhancedGroupUnavailable pid=\(group.pid)")
                            if group.windows.contains(where: \.minimized) &&
                                NSRunningApplication(processIdentifier:group.pid)?.isActive != true {
                                self.nativeOpenApplication(entry, preferredPID: group.pid, reason: "enhancedRestore")
                            }
                        }
                        self.requestRefresh()
                    } else {
                        self.perform(window,on:panel.displayID,displays:displays,token:token,toggle:false,allowAppFallback:false,nativeFallback:entry)
                    }
                }
            } else {
                perform(window,on:panel.displayID,displays:displays,token:token,toggle:false,allowAppFallback:false,nativeFallback:entry)
            }
            return
        }
        let bundleID = appBundleID(for: entry)
        let appURL = appBundleURL(for: entry)
        var resolvedChoices: [SpatialDockWindowChoice]?
        var resolvedPayload: SpatialDockAppContextPayload?

        func presentIfReady() {
            guard let rows = resolvedChoices, let payload = resolvedPayload,
                  self.lifecycle == current, self.shouldRun, self.spaceTransition == nil,
                  self.panels[panel.displayID] === panel, self.index.isInteractionCurrent(token) else { return }
            var menuEntries = self.windowMenuEntries(rows, expected: expectedLaunch)
            if !payload.recentDocuments.isEmpty {
                menuEntries += self.recentDocumentEntries(urls: payload.recentDocuments, appURL: appURL)
                menuEntries.append(.divider)
            }
            menuEntries += self.appMenu(
                entry,
                open: { [weak self, weak panel] in
                    if let panel { self?.select(group: group, in: panel, anchor: anchor, forceMenu: false, entry: entry) }
                },
                quickActions: payload.quickActions,
                hasWindows: !rows.isEmpty
            )
            guard !menuEntries.isEmpty else { NSSound.beep(); self.requestRefresh(); return }
            self.showMenu(entry.title, entries: menuEntries, in: panel, anchor: anchor, anchorID: entry.id)
        }

        // Right click is an explicit app-wide switcher, independent of the
        // current desktop's membership. The ordinary primary click above
        // retains its precise current-desktop behavior.
        index.allWindowChoices(pid: group.pid, displays: displays, expectedLaunch: expectedLaunch, token: token) { [weak self] rows in
            guard self != nil else { return }
            resolvedChoices = rows
            presentIfReady()
        }
        SpatialDockContextMenuService.loadPayload(bundleIdentifier: bundleID, runningPID: group.pid) { [weak self] payload in
            guard self != nil else { return }
            resolvedPayload = payload
            presentIfReady()
        }
    }

    private func activateAnyWindow(_ window: SpatialDockWindow, title: String, expectedIdentity: SpatialDockProcessIdentity, nativeMenuOnly: Bool = false,
                                   nativeMenuReference: SpatialDockNativeWindowMenu.Reference? = nil) {
        guard shouldRun, spaceTransition == nil else { return }
        guard processIsCurrent(window.pid), let expectedLaunch = appIdentities[window.pid],
              expectedLaunch == expectedIdentity else {
            requestRefresh()
            return
        }
        let token = index.beginInteraction()
        let current = lifecycle
        index.activateAnyWindow(window, expectedTitle: title, nativeMenuOnly: nativeMenuOnly, nativeMenuReference: nativeMenuReference, expectedLaunch: expectedLaunch, token: token) { [weak self] success in
            guard let self, self.lifecycle == current else { return }
            if !success, self.index.isInteractionCurrent(token), self.shouldRun, self.spaceTransition == nil {
                // A specific row may have disappeared while the menu was open.
                // Do not activate an arbitrary sibling window in another Space.
                DebugLog.info("SpatialDock", "anyWindowFocusUnavailable pid=\(window.pid)")
            }
            self.requestRefresh()
        }
    }

    private func perform(_ window: SpatialDockWindow, on display: CGDirectDisplayID, displays: [SpatialDockDisplay], token: UInt64, toggle: Bool,
                         allowAppFallback: Bool = false, nativeFallback: SpatialDockRailItem? = nil) {
        guard index.isInteractionCurrent(token), shouldRun, spaceTransition == nil else { return }
        guard processIsCurrent(window.pid), let expectedLaunch = appIdentities[window.pid] else {
            if let nativeFallback { nativeOpenApplication(nativeFallback, preferredPID: window.pid, reason: "windowProcessIdentity") }
            else { DebugLog.info("SpatialDock", "exactWindowUnavailable reason=processIdentity pid=\(window.pid)") }
            return
        }
        let current = lifecycle
        index.perform(window: window, display: display, displays: displays, toggleFocused: toggle, allowAppFallback: allowAppFallback, expectedLaunch: expectedLaunch, token: token) { [weak self] success in
            guard let self, self.lifecycle == current else { return }
            if !success, self.index.isInteractionCurrent(token), self.shouldRun, self.spaceTransition == nil {
                if let nativeFallback {
                    self.nativeOpenApplication(nativeFallback, preferredPID: window.pid, reason: "windowFocusUnavailable")
                } else { DebugLog.info("SpatialDock", "exactWindowUnavailable reason=focus pid=\(window.pid)") }
            }
            self.requestRefresh()
        }
    }
}
