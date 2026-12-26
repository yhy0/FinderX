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
    private var folderGrid:SpatialDockFolderGrid?
    private var folderMenu:GlassMorphMenu?
    private var folderBrowserGeneration:UInt64=0
    private var pins: [SpatialDockPin]?
    private var pinIcons: [String: CGImage] = [:]
    private var lastSnapshot: SpatialDockSnapshot?
    private var mediaToken: UUID?
    private var mediaTrack: SpatialMediaTrack?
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
    private var refreshWork: DispatchWorkItem?
    private var scanning = false
    private var rescanQueued = false
    private var lifecycle: UInt64 = 0
    private var spaceTransition: SpatialDockSpaceTransition?
    private var asleep = false
    private var displayAsleep = false
    private var sessionInactive = false
    private var locked = false
    private var menuOpen = false
    private weak var activeMenu: NSMenu?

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

    func syncRunningState() {
        if requested {
            installObservers()
            reconcileRuntime()
        } else { stop() }
    }

    func stop() {
        SpatialNativeDockVisibility.shared.setDesired(false)
        // Default-off must not enqueue work on every normal app activation.
        guard !observerTokens.isEmpty || refreshTimer != nil || !panels.isEmpty else { return }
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
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification
        ]
        for name in events {
            let token = ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                Task { @MainActor in self?.workspaceEvent(note.name) }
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
        case NSWorkspace.activeSpaceDidChangeNotification:
            beginSpaceTransition()
            return
        default: requestRefresh();return
        }
        reconcileRuntime()
        requestRefresh()
    }

    private func beginSpaceTransition() {
        guard shouldRun else { return }
        // Notifications identify a transition, but not the destination Space
        // or display. Keep the existing presentation on unaffected monitors
        // while invalidating all possible stale interactions immediately.
        closeFolderBrowser()
        activeMenu?.cancelTracking(); activeMenu = nil; menuOpen = false
        lifecycle &+= 1
        index.invalidate(preserveScopedParked:true) // confirmed records retain their original Space, never another one
        refreshWork?.cancel(); refreshWork = nil
        scanning = false; rescanQueued = false
        spaceTransition = SpatialDockSpaceTransition(startedAt: ProcessInfo.processInfo.systemUptime)
        for panel in panels.values { panel.setScopeInteractionEnabled(false) }
        requestRefresh(delay: 0.04)
    }

    private func screenChanged() {
        let geometry=displaySnapshot()
        if geometry==lastDisplayGeometry && !panels.isEmpty {
            requestRefresh();return
        }
        lastDisplayGeometry=geometry
        invalidateModel()
        for panel in panels.values { panel.close() }
        panels.removeAll()
        DynamicIslandHUD.shared.setDockTransferVisible(false)
        reconcileRuntime()
    }

    private func invalidateModel() {
        closeFolderBrowser()
        activeMenu?.cancelTracking()
        activeMenu = nil
        lifecycle &+= 1
        index.invalidate()
        owners.removeAll(); order.removeAll(); lastSnapshot=nil
        refreshWork?.cancel(); refreshWork = nil
        scanning = false; rescanQueued = false; spaceTransition = nil
    }

    private func nativeVisibilityChanged() {
        let active = SpatialNativeDockVisibility.shared.active
        for panel in panels.values { panel.setNativeDockSuppressed(active) }
        requestRefresh()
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
        }
        folderStacks.didChange = { [weak self] in
            guard let self, self.shouldRun, self.spaceTransition == nil, !self.menuOpen,
                  let snapshot = self.lastSnapshot else { return }
            autoreleasepool { self.render(snapshot,animatedMembership:false) }
        }
        folderStacks.sync(pins:pins ?? [])
        if !providersRunning {startActivities()}
        if refreshTimer == nil {
            let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            timer.tolerance = 0.35
            refreshTimer = timer
            // Only completed pointer drags justify a window-membership
            // refresh. Ordinary clicks already emit app activation/hide events;
            // querying WindowServer on every mouse-up wastes work.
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
        } else { requestRefresh() }
    }

    private func startActivities() {
        guard !providersRunning else{return}
        providersRunning=true;activityPreferences=activityStore.load()
        transferShelf.onChange={[weak self] values in self?.receiveActivities(values,kinds:[.transfer,.shelf])}
        agentActivity.onChange={[weak self] values in self?.receiveActivities(values,kinds:[.agent])}
        systemActivity.onChange={[weak self] values in self?.receiveActivities(values,kinds:[.calendar,.pressure])}
        reconcileActivitySources()
    }
    private func reconcileActivitySources() {
        guard providersRunning else{return}
        let enabled=Set(SpatialDockActivityKind.allCases).subtracting(activityPreferences.hidden)
        if enabled.contains(.transfer) || enabled.contains(.shelf) {transferShelf.start()}else{transferShelf.stop()}
        if enabled.contains(.agent){agentActivity.start()}else{agentActivity.stop()}
        systemActivity.start(enabled:enabled)
        if enabled.contains(.music) {
            if mediaToken==nil {
                mediaToken=SpatialDockMediaService.shared.subscribe{[weak self] track in
                    guard let self,self.mediaTrack != track else{return}
                    self.mediaTrack=track;if let track {self.lastMediaSource=track.source};self.scheduleActivityRender()
                }
            }
        } else {
            if let mediaToken {SpatialDockMediaService.shared.unsubscribe(mediaToken);self.mediaToken=nil}
            mediaTrack=nil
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
            autoreleasepool{self.render(snapshot,animatedMembership:false)}
        }
        activityRenderWork=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:work)
    }
    private func stopActivities() {
        providersRunning=false;activityRenderWork?.cancel();activityRenderWork=nil
        transferShelf.onChange=nil;agentActivity.onChange=nil;systemActivity.onChange=nil
        transferShelf.stop();agentActivity.stop();systemActivity.stop();activitySnapshots.removeAll()
        DynamicIslandHUD.shared.setDockTransferVisible(false)
    }
    func isShowingActivity(_ kind:SpatialDockActivityKind)->Bool {
        guard shouldRun,spaceTransition==nil else{return false}
        return panels.values.contains{$0.panel.isVisible && $0.bar.visibleActivityKinds.contains(kind)}
    }
    private func selectedActivities(width:CGFloat)->[SpatialDockActivitySnapshot] {
        var snapshots=Array(activitySnapshots.values)
        if let mediaTrack {snapshots.append(.playing(mediaTrack))}
        let limit=width>=560 ? 2:width>=320 ? 1:0
        return SpatialDockActivityPolicy.select(snapshots,preferences:activityPreferences,limit:limit)
    }

    private func pointerEdge(down:Bool,point:NSPoint) {
        if down {dragStart=point;return}
        defer{dragStart=nil}
        guard let start=dragStart, hypot(point.x-start.x,point.y-start.y)>=12 else{return}
        requestRefresh()
    }

    private func suspendRuntime() {
        guard refreshTimer != nil || globalMouseUp != nil || localMouseUp != nil ||
                scanning || refreshWork != nil || !panels.isEmpty || !owners.isEmpty else { return }
        folderStacks.stop()
        dragStart=nil
        refreshTimer?.invalidate(); refreshTimer = nil
        if let mediaToken { SpatialDockMediaService.shared.unsubscribe(mediaToken); self.mediaToken=nil }
        mediaTrack=nil;stopActivities()
        if let globalMouseUp { NSEvent.removeMonitor(globalMouseUp); self.globalMouseUp = nil }
        if let localMouseUp { NSEvent.removeMonitor(localMouseUp); self.localMouseUp = nil }
        invalidateModel()
        autoreleasepool {
            for item in panels.values { item.close() }
            panels.removeAll()
            icons.removeAll(); lastDisplayGeometry=[]; appIdentities.removeAll(); applications.removeAll()
            pinIcons.removeAll(); pins=nil; lastSnapshot=nil
        }
    }

    private func requestRefresh(delay: TimeInterval = 0.12) {
        guard shouldRun else { return }
        // Space samples must not be starved by app activation events during
        // the system animation. One queued retry per transition is sufficient.
        if spaceTransition != nil && refreshWork != nil { return }
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshWork = nil; self?.refresh() }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func displaySnapshot() -> [SpatialDockDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = Self.displayID(screen) else { return nil }
            return SpatialDockDisplay(id: id, bounds: CGDisplayBounds(id))
        }
    }

    private func refresh() {
        guard shouldRun, !menuOpen else { return }
        SpatialNativeDockVisibility.shared.checkForExternalOverride()
        if scanning { rescanQueued = true; return }
        scanning = true
        let current = lifecycle
        let active = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && $0.activationPolicy == .regular }
        let pids = Set(active.map(\.processIdentifier))
        applications = active.map {
            SpatialDockAppDescriptor(pid:$0.processIdentifier,path:$0.bundleURL?.standardizedFileURL.path,title:$0.localizedName ?? L("应用","Application"),bundleID:$0.bundleIdentifier)
        }
        for app in active {
            let pid = app.processIdentifier
            let identity = SpatialDockProcessIdentity.read(app)
            if appIdentities[pid] != identity { icons.removeValue(forKey: pid) }
            appIdentities[pid] = identity
        }
        appIdentities = appIdentities.filter { pids.contains($0.key) }
        icons = icons.filter { pids.contains($0.key) }
        let displays=displaySnapshot();lastDisplayGeometry=displays
        index.snapshot(regularPIDs: pids, displays: displays, previousOwners:owners) { [weak self] snapshot in
            guard let self, self.lifecycle == current else { return }
            self.scanning = false
            if self.shouldRun, !self.menuOpen {
                self.commit(snapshot)
            }
            if self.rescanQueued {
                self.rescanQueued = false
                if self.spaceTransition == nil { self.requestRefresh() }
            }
        }
    }

    private func commit(_ snapshot: SpatialDockSnapshot?) {
        if var transition = spaceTransition {
            let now = ProcessInfo.processInfo.systemUptime
            if let snapshot, (SpatialDockSpaceTransition.acceptsAuthoritative(snapshot,previous:lastSnapshot?.activeSpaceIDs) ||
                transition.accepts(snapshot, displays: displaySnapshot(), now: now)) {
                spaceTransition = nil
                autoreleasepool { render(snapshot, animatedMembership: false) }
                for panel in panels.values { panel.setScopeInteractionEnabled(true) }
            } else {
                spaceTransition = transition
                if now-transition.startedAt < 1.2 {
                    requestRefresh(delay: SpatialDockSpaceTransition.retryInterval)
                } else {
                    // If the system never provides stable membership, hide
                    // stale controls and use the existing 2s fallback tick.
                    for panel in panels.values { panel.hide() }
                    DynamicIslandHUD.shared.setDockTransferVisible(false)
                    SpatialNativeDockVisibility.shared.setDesired(false)
                }
            }
            return
        }
        if let snapshot { autoreleasepool { render(snapshot, animatedMembership: false) } }
    }

    private func render(_ snapshot: SpatialDockSnapshot, animatedMembership: Bool) {
        lastSnapshot = snapshot
        let windows = snapshot.windows
        folderStacks.sync(pins:pins ?? [])
        let displays = displaySnapshot()
        let result = SpatialDockPolicy.groups(windows: windows, displays: displays, previousOwners: owners, previousOrder: order, supplementalApps:snapshot.supplementalApps,activeSpaceIDs:snapshot.activeSpaceIDs)
        owners = result.owners
        order = result.groups.mapValues { $0.map(\.pid) }
        let screens = NSScreen.screens
        let mouse=NSEvent.mouseLocation
        let activeScreen = screens.first(where:{$0.frame.contains(mouse)}) ?? NSScreen.main
        let foregroundPID=NSWorkspace.shared.frontmostApplication?.processIdentifier
        let activeID=windows.first(where:{!$0.minimized && $0.pid==foregroundPID}).flatMap { result.owners[$0.id] }
            ?? activeScreen.flatMap(Self.displayID)
        let screenIDs = Set(screens.compactMap(Self.displayID))
        for id in Array(panels.keys) where !screenIDs.contains(id) { panels.removeValue(forKey: id)?.close() }
        for screen in screens {
            guard let id = Self.displayID(screen) else { continue }
            if snapshot.blockedDisplays.contains(id) { panels.removeValue(forKey:id)?.close(); continue }
            let groups = result.groups[id] ?? []
            let rail = SpatialDockRailPolicy.compose(pins:pins ?? [],groups:groups,applications:applications,hideNativeFinder:true)
            let item: SpatialDockPanel
            if let existing = panels[id] { item = existing }
            else {
                item = SpatialDockPanel(displayID: id)
                item.bar.selectItem = { [weak self,weak item] entry,anchor,menu in
                    if let item { self?.selectRail(entry,in:item,anchor:anchor,forceMenu:menu) }
                }
                item.bar.selectOverflow = { [weak self,weak item] entries,anchor in
                    if let item { self?.overflow(items:entries,in:item,anchor:anchor) }
                }
                item.bar.pinDrop = { [weak self] pin,before in self?.pin(pin,before:before) }
                item.bar.activityOpen={[weak self,weak item] kind in
                    guard let self,let item,self.shouldRun,self.spaceTransition==nil,self.panels[item.displayID]===item else{return}
                    self.openActivity(kind)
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
                item.bar.mediaCommand = { [weak self,weak item] source,command in
                    guard let self,let item,self.shouldRun,self.spaceTransition == nil,
                          self.panels[item.displayID] === item,self.mediaTrack?.source == source else { return }
                    SpatialDockMediaService.shared.perform(command,source:source) { success in
                        if !success {
                            NSSound.beep()
                            DynamicIslandHUD.shared.tryShowPassiveStatus(symbol:"exclamationmark.circle",
                                title:L("无法控制播放器","Player control unavailable"),
                                detail:L("请检查播放器或自动化权限","Check player or Automation permission"),accentColor:.systemOrange)
                        }
                    }
                }
                panels[id] = item
            }
            item.setNativeDockSuppressed(SpatialNativeDockVisibility.shared.active)
            let width=(SpatialNativeDockVisibility.shared.active ? screen.frame:screen.visibleFrame).width-SpatialDockPanel.shadowPadding*2
            let active=id==activeID ? selectedActivities(width:width):[]
            let media=active.contains(where:{$0.kind == .music}) ? mediaTrack:nil
            item.renderRail(rail,media:media,on:screen,activities:active,icon:{ [weak self] entry in
                self?.icon(for:entry)
            },animatedMembership:animatedMembership)
        }
        DynamicIslandHUD.shared.setDockTransferVisible(isShowingActivity(.transfer) && activitySnapshots[.transfer]?.active==true)
        // Only take over once every ordinary screen has a visible working rail.
        // A system fullscreen Space intentionally has no rail: keep an existing
        // lease across this native transition, avoiding repeated Dock restarts.
        let visibleIDs = Set(panels.compactMap { $0.value.panel.isVisible ? $0.key : nil })
        if let desired = SpatialNativeDockVisibilityPolicy.desired(eligible: nativeHideEligible,
            displayCount: screens.count, displays: screenIDs, blocked: snapshot.blockedDisplays, visible: visibleIDs) {
            SpatialNativeDockVisibility.shared.setDesired(desired)
        }
        // Keep rasters for still-running apps across native Space switches.
        // refresh() prunes terminated/reused PIDs; bound retained images.
        if icons.count > 96 {
            let visible=Set(result.groups.values.flatMap { $0.map(\.pid) })
            icons=icons.filter { visible.contains($0.key) }
        }
        let pinnedKeys = Set((pins ?? []).map(\.path)+["__trash__"])
        pinIcons = pinIcons.filter { pinnedKeys.contains($0.key) }
    }

    private func icon(for entry: SpatialDockRailItem) -> CGImage? {
        if let pin = entry.pin {
            if pin.kind == .folder, pin.folderStyle?.display != .folder,
               let stack = folderStacks.preview(pin) { return stack }
            if let cached = pinIcons[pin.path] { return cached }
            let value: CGImage? = autoreleasepool { SpatialDockIconRaster.image(NSWorkspace.shared.icon(forFile:pin.path)) }
            pinIcons[pin.path] = value
            return value
        }
        if entry.id == .trash {
            if let cached = pinIcons["__trash__"] { return cached }
            let value = NSImage(named:NSImage.trashEmptyName).flatMap(SpatialDockIconRaster.image)
            pinIcons["__trash__"] = value; return value
        }
        guard let pid = entry.group?.pid else { return nil }
        if let cached = icons[pid] { return cached }
        let value: CGImage? = autoreleasepool { NSRunningApplication(processIdentifier:pid)?.icon.flatMap(SpatialDockIconRaster.image) }
        icons[pid] = value; return value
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

    private func open(_ entry:SpatialDockRailItem) {
        guard shouldRun,spaceTransition == nil else { return }
        if entry.id == .trash {
            let url=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash",isDirectory:true)
            if !NSWorkspace.shared.open(url) { NSSound.beep() }
            return
        }
        guard let pin=entry.pin ?? entry.pinCandidate else { return }
        if pin.kind == .application {
            // A pinned app without local windows may be in another Space.
            // Navigation to it is only through an explicit native menu action.
            guard FileManager.default.fileExists(atPath:pin.path),pin.url.pathExtension.lowercased()=="app" else { NSSound.beep(); return }
            NSWorkspace.shared.openApplication(at:pin.url,configuration:NSWorkspace.OpenConfiguration()) { _,error in
                if error != nil { DispatchQueue.main.async { NSSound.beep() } }
            }
        } else { SpatialDockFolderActions.open(pin.url) }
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
        let hidden=activityPreferences.hidden
        change(&activityPreferences);activityPreferences=activityPreferences.normalized()
        activityStore.save(activityPreferences)
        if hidden != activityPreferences.hidden {reconcileActivitySources()}
        scheduleActivityRender()
    }

    private func openActivity(_ kind:SpatialDockActivityKind) {
        switch kind {
        case .transfer,.shelf:transferShelf.open(kind)
        case .agent:agentActivity.open(kind)
        case .calendar,.pressure:systemActivity.open(kind)
        case .music:
            let recent=mediaTrack?.source ?? lastMediaSource
            let running=SpatialMediaSource.allCases.filter{!NSRunningApplication.runningApplications(withBundleIdentifier:$0.bundleID).isEmpty}
            let source=recent.flatMap{running.contains($0) ? $0:nil} ?? running.first(where:{$0.bundleID==NSWorkspace.shared.frontmostApplication?.bundleIdentifier}) ?? running.first ?? recent ?? .music
            openPlayer(source)

        }
    }

    private func openPlayer(_ source:SpatialMediaSource) {
        lastMediaSource=source
        if let app=NSRunningApplication.runningApplications(withBundleIdentifier:source.bundleID).first {_=app.activate(options:[])}
        else if let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:source.bundleID) {
            NSWorkspace.shared.openApplication(at:url,configuration:NSWorkspace.OpenConfiguration()){_,_ in}
        }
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

    private func activityChoices(_ kind:SpatialDockActivityKind)->[RailMenuEntry] {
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
            if let qq=qqPlaybackMenu(){rows.append(qq)}
            let players=SpatialMediaSource.allCases.filter{NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0.bundleID) != nil}.map{source in
                RailMenuEntry(title:source.title){[weak self] in self?.openPlayer(source)}
            }
            if !players.isEmpty {rows.append(RailMenuEntry(title:L("打开播放器","Open Player"),children:players))}
        }
        rows.append(RailMenuEntry(title:L("打开","Open")){[weak self] in self?.openActivity(kind)})
        return rows
    }

    private func showActivityMenu(_ kind:SpatialDockActivityKind?,in panel:SpatialDockPanel,anchor:NSPoint) {
        var rows=kind.map(activityChoices) ?? []
        if !rows.isEmpty {rows.append(.divider)}
        let modules=SpatialDockActivityKind.allCases.map { item -> RailMenuEntry in
            RailMenuEntry(title:item.title,children:activityChoices(item))
        }
        rows.append(RailMenuEntry(title:L("活动组件","Activities"),children:modules))
        rows.append(RailMenuEntry(title:L("恢复自动活动","Reset Automatic Activities")){[weak self] in self?.changeActivities{$0=SpatialDockActivityPreferences()}})
        showMenu(kind?.title ?? L("Dock 活动","Dock Activities"),entries:rows,in:panel,anchor:anchor)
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
        if let pid=item.group?.pid {return processIsCurrent(pid) ? pid:nil}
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
        if let pin = item.pin ?? item.pinCandidate, pin.kind == .application { return pin.url }
        return runningPID(for: item).flatMap { NSRunningApplication(processIdentifier: $0)?.bundleURL }
    }

    private func recentDocumentEntries(urls: [URL], appURL: URL?) -> [RailMenuEntry] {
        urls.map { url in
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
                rows.append(RailMenuEntry(title: action.title) {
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

    private func showMenu(_ title:String,entries:[RailMenuEntry],in panel:SpatialDockPanel,anchor:NSPoint) {
        guard shouldRun,spaceTransition == nil,panels[panel.displayID] === panel,!entries.isEmpty else { return }
        // AppKit supplies the actual menu material, keyboard navigation and
        // native submenu tracking. Keep target objects alive throughout tracking.
        let menu=NSMenu(title:title)
        var targets:[SpatialDockMenuAction]=[]
        func add(_ entries:[RailMenuEntry],to menu:NSMenu) {
            menu.autoenablesItems=false
            for entry in entries {
                if entry.separator {menu.addItem(.separator());continue}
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
        }
        add(entries,to:menu)
        if AppSettings.shared.spatialDockHidesNativeDock {
            add([.divider,RailMenuEntry(title:L("恢复原生 Dock","Restore Native Dock")){
                DispatchQueue.main.async {
                    AppSettings.shared.spatialDockHidesNativeDock = false
                    SpatialDockController.shared.syncRunningState()
                }
            }],to:menu)
        }
        menu.update()
        let menuSize = menu.size
        let anchorInWindow = panel.bar.convert(anchor, to: nil)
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
        _=withExtendedLifetime(targets){menu.popUp(positioning:nil,at:popUpLocal,in:panel.bar)}
        menuOpen=false; activeMenu=nil; requestRefresh()
    }

    private func selectRail(_ entry:SpatialDockRailItem,in panel:SpatialDockPanel,anchor:NSPoint,forceMenu:Bool) {
        guard shouldRun,spaceTransition == nil,panels[panel.displayID] === panel else { return }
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
                var emptyRow = RailMenuEntry(title: L("清倒废纸篓…", "Empty Trash…")) {
                    SpatialDockNativeActions.promptAndEmptyTrash()
                }
                emptyRow.enabled = SpatialDockNativeActions.trashHasItems()
                let rows: [RailMenuEntry] = [
                    RailMenuEntry(title: L("打开", "Open")) { [weak self] in self?.open(entry) },
                    .divider,
                    emptyRow
                ]
                showMenu(entry.title, entries: rows, in: panel, anchor: anchor)
                return
            }
            if entry.pin?.kind == .application {
                let token = index.beginInteraction()
                let current = lifecycle
                let bundleID = appBundleID(for: entry)
                let appURL = appBundleURL(for: entry)
                let pid = runningPID(for: entry)
                SpatialDockContextMenuService.loadPayload(bundleIdentifier: bundleID, runningPID: pid) { [weak self, weak panel] payload in
                    guard let self, let panel, self.lifecycle == current, self.shouldRun,
                          self.spaceTransition == nil, self.panels[panel.displayID] === panel,
                          self.index.isInteractionCurrent(token) else { return }
                    var rows: [RailMenuEntry] = []
                    if !payload.recentDocuments.isEmpty {
                        rows += self.recentDocumentEntries(urls: payload.recentDocuments, appURL: appURL)
                        rows.append(.divider)
                    }
                    let openTitle = entry.runningElsewhere
                        ? L("前往已打开的应用（可能切换桌面）", "Go to open app (may switch desktop)")
                        : L("打开", "Open")
                    let openHandler: () -> Void = { [weak self] in self?.open(entry) }
                    if pid == nil {
                        rows.append(RailMenuEntry(title: openTitle, action: openHandler))
                        let extra = self.appMenu(entry, open: openHandler, quickActions: payload.quickActions, hasWindows: false)
                            .filter { $0.title != L("打开", "Open") }
                        if !extra.isEmpty {
                            if extra.first?.separator != true { rows.append(.divider) }
                            rows += extra
                        }
                    } else {
                        rows += self.appMenu(entry, open: openHandler, quickActions: payload.quickActions, hasWindows: false)
                    }
                    self.showMenu(entry.title, entries: rows, in: panel, anchor: anchor)
                }
                return
            }
            let title = L("打开", "Open")
            var rows = [RailMenuEntry(title: title) { [weak self] in self?.open(entry) }]
            if let pin = entry.pin, pin.kind == .folder { rows += [.divider] + folderContextMenu(pin) }
            let pins = pinMenu(entry)
            if !pins.isEmpty { rows += [.divider] + pins }
            showMenu(entry.title,entries:rows,in:panel,anchor:anchor)
        } else { open(entry) }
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
            .action(title:item.title,image:folderStacks.artwork(item,in:pin) ?? FileIconCache.shared.icon(forPath:item.url.path,pointSize:28)) {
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

    private func activateSupplementalApp(_ pid:pid_t,in panel:SpatialDockPanel) {
        guard shouldRun,spaceTransition == nil,processIsCurrent(pid),let identity=appIdentities[pid] else{return}
        let token=index.beginInteraction(), current=lifecycle
        index.activateScopedApp(pid:pid,display:panel.displayID,displays:displaySnapshot(),
                               expectedIdentity:identity,token:token,expectedSpace:lastSnapshot?.activeSpaceIDs[panel.displayID]) { [weak self] success in
            guard let self,self.lifecycle==current else{return}
            if !success {NSSound.beep()}
            self.requestRefresh()
        }
    }

    private func select(group: SpatialDockAppGroup, in panel: SpatialDockPanel, anchor: NSPoint, forceMenu: Bool, entry: SpatialDockRailItem) {
        guard shouldRun, spaceTransition == nil, panels[panel.displayID] === panel else { return }
        guard processIsCurrent(group.pid), let expectedLaunch = appIdentities[group.pid] else {
            DebugLog.info("SpatialDock", "staleAppIdentity pid=\(group.pid)")
            if forceMenu {
                showMenu(entry.title,entries:appMenu(entry,open:{[weak self] in self?.open(entry)}),in:panel,anchor:anchor)
            } else if entry.pin?.kind == .application { open(entry) }
            else { NSSound.beep(); requestRefresh() }
            return
        }
        DebugLog.info("SpatialDock", "appClick pid=\(group.pid) windows=\(group.windows.count) menu=\(forceMenu)")
        if group.windows.isEmpty {
            if forceMenu {
                let token = index.beginInteraction()
                let current = lifecycle
                let bundleID = appBundleID(for: entry)
                let appURL = appBundleURL(for: entry)
                SpatialDockContextMenuService.loadPayload(bundleIdentifier: bundleID, runningPID: group.pid) { [weak self, weak panel] payload in
                    guard let self, let panel, self.lifecycle == current, self.shouldRun,
                          self.spaceTransition == nil, self.panels[panel.displayID] === panel,
                          self.index.isInteractionCurrent(token) else { return }
                    var rows: [RailMenuEntry] = []
                    if !payload.recentDocuments.isEmpty {
                        rows += self.recentDocumentEntries(urls: payload.recentDocuments, appURL: appURL)
                        rows.append(.divider)
                    }
                    let openHandler: () -> Void = { [weak self, weak panel] in
                        if let panel { self?.activateSupplementalApp(group.pid, in: panel) }
                    }
                    rows.append(RailMenuEntry(title: L("打开应用", "Open Application"), action: openHandler))
                    rows.append(.divider)
                    rows += self.appMenu(entry, open: openHandler, quickActions: payload.quickActions, hasWindows: false)
                    self.showMenu(entry.title, entries: rows, in: panel, anchor: anchor)
                }
            } else { activateSupplementalApp(group.pid, in: panel) }
            return
        }
        guard group.pid == getpid() || AXIsProcessTrusted() else {
            if !forceMenu, entry.pin?.kind == .application { open(entry); return }
            // User explicitly invoked a window. No global activation fallback
            // that could pull focus to the wrong monitor.
            if forceMenu {
                let permission = RailMenuEntry(title:L("打开辅助功能设置…","Open Accessibility…")) {
                    PermissionManager.openSettings(for:.accessibility)
                }
                showMenu(entry.title,entries:[permission,.divider]+appMenu(entry,open:{[weak self] in self?.open(entry)}),in:panel,anchor:anchor)
            } else { NSSound.beep(); PermissionManager.openSettings(for:.accessibility) }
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
                        if !outcome {NSSound.beep()}
                        self.requestRefresh()
                    } else {
                        self.perform(window,on:panel.displayID,displays:displays,token:token,toggle:false,allowAppFallback:true)
                    }
                }
            } else {
                perform(window,on:panel.displayID,displays:displays,token:token,toggle:false,allowAppFallback:true)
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
            var menuEntries: [RailMenuEntry] = []
            if !payload.recentDocuments.isEmpty {
                menuEntries += self.recentDocumentEntries(urls: payload.recentDocuments, appURL: appURL)
                menuEntries.append(.divider)
            }
            for row in rows {
                let text = row.window.minimized ? "◆ " + row.title : row.title
                var item = RailMenuEntry(title: text) { [weak self] in
                    self?.perform(row.window, on: panel.displayID, displays: displays, token: token, toggle: false)
                }
                item.checked = row.isFocused
                menuEntries.append(item)
            }
            if !rows.isEmpty { menuEntries.append(.divider) }
            menuEntries += self.appMenu(
                entry,
                open: { [weak self, weak panel] in
                    if let panel { self?.select(group: group, in: panel, anchor: anchor, forceMenu: false, entry: entry) }
                },
                quickActions: payload.quickActions,
                hasWindows: !rows.isEmpty
            )
            guard !menuEntries.isEmpty else { NSSound.beep(); self.requestRefresh(); return }
            self.showMenu(entry.title, entries: menuEntries, in: panel, anchor: anchor)
        }

        index.choices(group: group, display: panel.displayID, displays: displays, expectedLaunch: expectedLaunch, token: token) { [weak self] rows in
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

    private func overflow(items: [SpatialDockRailItem], in panel: SpatialDockPanel, anchor: NSPoint) {
        guard shouldRun,spaceTransition == nil,panels[panel.displayID] === panel else { return }
        let rows=items.map { entry in
            RailMenuEntry(title:entry.group.map{"\(entry.title) · \($0.windows.count)"} ?? entry.title) { [weak self,weak panel] in
                DispatchQueue.main.async { if let panel { self?.selectRail(entry,in:panel,anchor:anchor,forceMenu:true) } }
            }
        }
        showMenu(L("其他项目","More items"),entries:rows,in:panel,anchor:anchor)
    }

    private func perform(_ window: SpatialDockWindow, on display: CGDirectDisplayID, displays: [SpatialDockDisplay], token: UInt64, toggle: Bool, allowAppFallback: Bool = false) {
        guard processIsCurrent(window.pid), let expectedLaunch = appIdentities[window.pid], index.isInteractionCurrent(token), shouldRun, spaceTransition == nil else { return }
        let current = lifecycle
        index.perform(window: window, display: display, displays: displays, toggleFocused: toggle, allowAppFallback: allowAppFallback, expectedLaunch: expectedLaunch, token: token) { [weak self] success in
            guard let self, self.lifecycle == current else { return }
            if !success {
                NSSound.beep()
                DynamicIslandHUD.shared.tryShowPassiveStatus(symbol:"exclamationmark.circle",title:L("窗口未能切换","Could not switch window"),detail:L("请重试或右键选择窗口","Try again or right-click to choose a window"),accentColor:.systemOrange)
            }
            self.requestRefresh()
        }
    }
}
