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
    // A native app-open was already submitted. Even if LaunchServices or
    // presentation cannot be confirmed, never open a second time for this click.
    case nativeOpenUnconfirmed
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

    // The budget begins BEFORE AXMain/AXFrontmost/raise, not after those
    // potentially slow operations. Every further AX message uses only the
    // time still available; a timed-out action never authorizes a sibling.
    static let exactFocusBudget: TimeInterval = 0.72
    static func axTimeout(remaining: TimeInterval, cap: TimeInterval = 0.10) -> Float? {
        guard remaining.isFinite, remaining > 0, cap.isFinite, cap > 0 else { return nil }
        return Float(min(remaining, cap))
    }

    static func matchesFocusedWindow(expectedPID: pid_t, expectedID: CGWindowID, observedPID: pid_t,
                                     observedID: CGWindowID?, sameReference: Bool) -> Bool {
        guard expectedPID > 0, expectedID != 0, observedPID == expectedPID else { return false }
        // AX providers may vend different references to the same CG window.
        // An observed conflicting native ID always overrides CFEqual.
        if let observedID { return observedID == expectedID }
        return sameReference
    }

    static func preferredLocalTarget(inventory: SpatialDockOrdinaryInventory, pid: pid_t,
                                     observedPID: pid_t, id: CGWindowID?, standard: Bool,
                                     fullscreen: Bool, display: CGDirectDisplayID, space: UInt64,
                                     reverseSpaces: Set<UInt64>?) -> SpatialDockWindow? {
        guard observedPID == pid, let id, id != 0, standard, !fullscreen,
              reverseSpaces == Set([space]),
              let target = inventory.target(id:id,pid:pid,bounds:nil,reverseSpaces:reverseSpaces),
              target.scopeSpaceID == space, target.scopeDisplay == display else { return nil }
        return target
    }
}

/// Only generic app-tile clicks may open a proven parked singleton through
/// LaunchServices. A small real window is not a Stage Manager thumbnail.
enum SpatialDockParkedNativeFocusPolicy {
    static let freshInventoryReuseWindow: TimeInterval = 0.12

    static func canReuseFreshInventory(collectedAt: TimeInterval, now: TimeInterval,
                                       maxAge: TimeInterval = freshInventoryReuseWindow,
                                       topologyMatches: Bool) -> Bool {
        topologyMatches && now >= collectedAt && (now - collectedAt) < maxAge
    }
    static func isThumbnail(native: CGRect, ax: CGRect) -> Bool {
        let values = [native.width, native.height, ax.width, ax.height]
        return values.allSatisfy { $0.isFinite && $0 > 0 } &&
            ax.width >= 320 && ax.height >= 240 &&
            native.width >= 64 && native.height >= 48 &&
            native.width <= min(320, ax.width * 0.45) &&
            native.height <= min(320, ax.height * 0.45)
    }

    static func singleton(inventory: SpatialDockOrdinaryInventory, pid: pid_t, id: CGWindowID,
                          display: CGDirectDisplayID, space: UInt64, axIDs: [CGWindowID],
                          standard: Bool, minimized: Bool?, fullscreen: Bool?, axBounds: CGRect,
                          reverseSpaces: (CGWindowID) -> Set<UInt64>?) -> Bool {
        guard inventory.stageManagerEnabled, standard, minimized == false, fullscreen == false,
              axIDs == [id], let owned = inventory.ownedLayerZeroIDs, owned.contains(id),
              owned.count < 64, let record = inventory.records[id], record.pid == pid,
              isThumbnail(native: record.bounds, ax: axBounds),
              // The complete native inventory (not just visible documents)
              // must contain no contradictory, remote or unknown siblings.
              Set(inventory.records.keys).isSubset(of: owned),
              inventory.desktops.filter({ $0.ordinaryIDs.contains(space) }).count == 1,
              inventory.desktops.contains(where: { $0.display == display && $0.currentID == space && $0.isOrdinary }),
              let target = inventory.target(id:id,pid:pid,bounds:nil,reverseSpaces:Set([space])),
              target.scopeDisplay == display, target.scopeSpaceID == space else { return false }
        for candidate in owned {
            guard candidate != 0, let reverse = reverseSpaces(candidate),
                  inventory.records[candidate].map({ $0.pid == pid && $0.id == candidate }) != false else { return false }
            let forward = Set(inventory.orders.compactMap { $0.value.contains(candidate) ? $0.key : nil })
            if candidate == id {
                guard reverse == Set([space]), forward == reverse else { return false }
            } else {
                guard reverse.isEmpty, forward.isEmpty else { return false }
            }
        }
        return true
    }

    static func isPresented(native: CGRect, ax: CGRect, previouslyParked: CGRect) -> Bool {
        let values = [native.width, native.height, ax.width, ax.height, previouslyParked.width, previouslyParked.height]
        guard values.allSatisfy({ $0.isFinite && $0 > 0 }), !isThumbnail(native:native,ax:ax) else { return false }
        guard native.width >= previouslyParked.width * 1.5,
              native.height >= previouslyParked.height * 1.5 else { return false }
        return abs(native.width - ax.width) <= max(12, ax.width * 0.08) &&
            abs(native.height - ax.height) <= max(12, ax.height * 0.08)
    }
}

/// LaunchServices acceptance is not presentation. The one-shot state
/// machine is driven on the AX worker, with injectable scheduling and
/// observation for deterministic cancellation and timeout tests. It never
/// monopolizes the worker while waiting for an asynchronous system reply.
final class SpatialDockParkedNativeFocusAttempt: @unchecked Sendable {
    enum Observation { case pending, presented, contextChanged }
    private enum State { case idle, awaitingReply, verifying, finished }
    private var state = State.idle
    private var verifyDeadline: TimeInterval = 0
    private let now: () -> TimeInterval
    private let current: () -> Bool
    private let canIssue: () -> Bool
    private let schedule: (TimeInterval, @escaping @Sendable () -> Void) -> Void
    private let issue: (@escaping @Sendable (Bool) -> Void) -> Void
    private let observe: () -> Observation
    private let complete: (SpatialDockPinnedHereResult) -> Void

    init(now: @escaping () -> TimeInterval,
         current: @escaping () -> Bool,
         canIssue: @escaping () -> Bool,
         schedule: @escaping (TimeInterval, @escaping @Sendable () -> Void) -> Void,
         issue: @escaping (@escaping @Sendable (Bool) -> Void) -> Void,
         observe: @escaping () -> Observation,
         complete: @escaping (SpatialDockPinnedHereResult) -> Void) {
        self.now=now; self.current=current; self.canIssue=canIssue; self.schedule=schedule; self.issue=issue
        self.observe=observe; self.complete=complete
    }

    func start() {
        guard state == .idle else { return }
        guard current() else { finish(.contextChanged); return }
        state = .awaitingReply
        schedule(0.8) {
            guard self.state == .awaitingReply else { return }
            self.finish(self.current() ? .nativeOpenUnconfirmed : .contextChanged)
        }
        guard current(), canIssue(), current() else { finish(.contextChanged); return }
        issue { accepted in
            self.schedule(0) { self.reply(accepted) }
        }
    }

    private func reply(_ accepted: Bool) {
        guard state == .awaitingReply else { return }
        guard current() else { finish(.contextChanged); return }
        guard accepted else { finish(.nativeOpenUnconfirmed); return }
        state = .verifying
        verifyDeadline = now() + 0.6
        poll()
    }

    private func poll() {
        guard state == .verifying else { return }
        guard current() else { finish(.contextChanged); return }
        let observation = observe()
        guard current() else { finish(.contextChanged); return }
        switch observation {
        case .presented: finish(.focused)
        case .contextChanged: finish(.contextChanged)
        case .pending:
            if now() >= verifyDeadline { finish(.nativeOpenUnconfirmed) }
            else { schedule(0.05) { self.poll() } }
        }
    }

    private func finish(_ result: SpatialDockPinnedHereResult) {
        guard state != .finished else { return }
        state = .finished
        complete(result)
    }
}

/// Own standard windows are known authoritatively by AppKit, and our own
/// NSPanel/borderless surface IDs can be excluded by exact identity. Do not
/// promote unknown native records into either a document or proof of absence.
enum SpatialDockOwnWindowInventoryPolicy {
    static func permitsCreation(records: Set<CGWindowID>, forward: Set<CGWindowID>,
                                retiredDocuments: Set<CGWindowID>, auxiliary: Set<CGWindowID>,
                                appHidden: Bool, missingLiveDocumentID: Bool,
                                reverseSpaces: (CGWindowID) -> Set<UInt64>?) -> Bool {
        guard !missingLiveDocumentID,
              !appHidden || retiredDocuments.isDisjoint(with: records) else { return false }
        let unexplained = records.subtracting(retiredDocuments).subtracting(auxiliary)
        return unexplained.allSatisfy { id in
            !forward.contains(id) && reverseSpaces(id) == Set<UInt64>()
        }
    }
}

struct SpatialDockWindowChoice: Sendable {
    let window: SpatialDockWindow
    let title: String
    let isFocused: Bool
    let nativeMenuOnly: Bool
    let nativeMenuReference: SpatialDockNativeWindowMenu.Reference?
    let presentationTitle: String?
    let profileName: String?
    let profileReference: SpatialDockNativeWindowMenu.Reference?
    init(window: SpatialDockWindow, title: String, isFocused: Bool = false, nativeMenuOnly: Bool = false,
         nativeMenuReference: SpatialDockNativeWindowMenu.Reference? = nil,
         presentationTitle: String? = nil, profileName: String? = nil,
         profileReference: SpatialDockNativeWindowMenu.Reference? = nil) {
        self.window = window
        self.title = title
        self.isFocused = isFocused
        self.nativeMenuOnly = nativeMenuOnly
        self.nativeMenuReference = nativeMenuReference
        self.presentationTitle = presentationTitle
        self.profileName = profileName
        self.profileReference = profileReference
    }

    var displayTitle: String { presentationTitle ?? title }
    var menuDisplayTitle: String {
        window.minimized ? "◆ " + String(displayTitle.prefix(160)) : String(displayTitle.prefix(160))
    }

    func withProfilePresentation(title: String, label: String?, reference: SpatialDockNativeWindowMenu.Reference?) -> Self {
        .init(window: window, title: self.title, isFocused: isFocused, nativeMenuOnly: nativeMenuOnly,
              nativeMenuReference: nativeMenuReference, presentationTitle: title, profileName: label, profileReference: reference)
    }
}

/// A menu may expose the focused window, the app's main window, both,
/// or neither. Prefer the unique focused window; never guess from a title,
/// list order, or a minimized/ambiguous window.
enum SpatialDockWindowMenuSelection {
    static func selectedIndex(minimized: [Bool], focused: [Int], main: [Int]) -> Int? {
        let matches = focused.isEmpty ? main : focused
        guard matches.count == 1, let index = matches.first,
              minimized.indices.contains(index), !minimized[index] else { return nil }
        return index
    }

    static func supplementaryCandidates<T>(_ enumerated: [T], focused: T?, main: T?,
                                          equal: (T, T) -> Bool) -> [T] {
        var result = Array(enumerated.prefix(64))
        for reference in [main, focused].compactMap({ $0 }) {
            if !result.contains(where: { equal($0, reference) }) { result.insert(reference, at: 0) }
        }
        return result
    }

    static func applying(to rows: [SpatialDockWindowChoice], focused: [Int], main: [Int]) -> [SpatialDockWindowChoice] {
        let selected = selectedIndex(minimized: rows.map { $0.window.minimized }, focused: focused, main: main)
        return rows.enumerated().map { index, row in
            SpatialDockWindowChoice(window: row.window, title: row.title, isFocused: index == selected, nativeMenuOnly: row.nativeMenuOnly, nativeMenuReference: row.nativeMenuReference,
                                    presentationTitle: row.presentationTitle, profileName: row.profileName, profileReference: row.profileReference)
        }
    }
}

/// Only inspect the target application's standard window references. Some
/// apps return a valid main/focused reference even while AXWindows is empty.
private struct SpatialDockMenuAXReferences {
    let focused: AXUIElement?
    let main: AXUIElement?
    let focusedID: CGWindowID?
    let mainID: CGWindowID?

    init(app: AXUIElement, pid: pid_t, deadline: TimeInterval) {
        func read(_ attribute: String) -> AXUIElement? {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0,
                  AXUIElementSetMessagingTimeout(app, Float(min(remaining, 0.08))) == .success else { return nil }
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            let element = value as! AXUIElement
            var owner: pid_t = 0
            guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { return nil }
            return element
        }
        focused = read(kAXFocusedWindowAttribute)
        main = read(kAXMainWindowAttribute)
        focusedID = focused.flatMap { SpatialDockAXWindowID.read($0) }
        mainID = main.flatMap { SpatialDockAXWindowID.read($0) }
    }

    /// Keep AXWindows order; only supplement with real references, not an
    /// invented entry or an arbitrary first window. Compare AX identity first.
    func candidates(_ enumerated: [AXUIElement]) -> [AXUIElement] {
        SpatialDockWindowMenuSelection.supplementaryCandidates(enumerated, focused: focused, main: main,
                                                               equal: { CFEqual($0, $1) })
    }

    func mark(_ rows: [SpatialDockWindowChoice], handles: [AXUIElement]) -> [SpatialDockWindowChoice] {
        guard rows.count == handles.count else { return rows }
        func matches(_ ref: AXUIElement?, _ id: CGWindowID?) -> [Int] {
            guard let ref else { return [] }
            let exact = handles.indices.filter { CFEqual(handles[$0], ref) }
            if !exact.isEmpty { return exact }
            guard let id, id != 0 else { return [] }
            return rows.indices.filter { rows[$0].window.id == id }
        }
        return SpatialDockWindowMenuSelection.applying(to: rows, focused: matches(focused, focusedID), main: matches(main, mainID))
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
    private let windowMenuQueue = DispatchQueue(label: "com.local.FinderX.spatialDock.windowMenu", qos: .userInitiated)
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
        currentWindowInventory(regularPIDs: regularPIDs)?.windows
    }

    private static func currentWindowInventory(regularPIDs: Set<pid_t>,
                                               railWindows: Set<CGWindowID> = []) -> (windows: [SpatialDockWindow], visibleRails: Set<CGWindowID>)? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        var visibleRails = Set<CGWindowID>()
        let windows: [SpatialDockWindow] = info.compactMap { entry in
            if let id = entry[kCGWindowNumber as String] as? CGWindowID,
               railWindows.contains(id), entry[kCGWindowOwnerPID as String] as? pid_t == getpid() {
                visibleRails.insert(id)
            }
            guard let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, regularPIDs.contains(pid),
                  entry[kCGWindowLayer as String] as? Int == 0,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let rect = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: rect as CFDictionary),
                  bounds.width >= 64, bounds.height >= 48 else { return nil }
            return SpatialDockWindow(id: id, pid: pid, bounds: bounds)
        }
        return (windows, visibleRails)
    }

    /// A visible AppKit window can have lost its actual WindowServer Space
    /// membership after being ordered out during a native fullscreen slide.
    /// Verify only the missing, explicitly submitted own rail IDs, using the
    /// already acquired Quartz list and a bounded reverse query per display.
    static func detachedRailWindows(expected: [CGWindowID: CGDirectDisplayID],
                                    visible: Set<CGWindowID>,
                                    topology: [SpatialDockDesktopScope],
                                    spaces: (CGWindowID) -> Set<UInt64>?) -> Set<CGWindowID> {
        let ordinary = Dictionary(uniqueKeysWithValues: topology.filter(\.isOrdinary).map { ($0.display, $0.currentID) })
        return Set(expected.compactMap { id, display in
            guard !visible.contains(id), let current = ordinary[display],
                  let membership = spaces(id), !membership.contains(current) else { return nil }
            return id
        })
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
                         railWindows: [CGWindowID: CGDirectDisplayID] = [:],
                         diagnostic: (@MainActor @Sendable (SpatialDockUnifiedProbeTiming) -> Void)? = nil,
                         completion:@escaping @MainActor @Sendable (SpatialDockSnapshot?, SpatialDockApplicationInventory?)->Void) {
        unifiedSnapshot(regularPIDs:nil, fallbackTitle:fallbackTitle, displays:displays, railWindows:railWindows, diagnostic:diagnostic, completion:completion)
    }

    private func unifiedSnapshot(regularPIDs:Set<pid_t>?, fallbackTitle:String?, displays:[SpatialDockDisplay],
                         railWindows: [CGWindowID: CGDirectDisplayID] = [:],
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
            let sample:SpatialDockSnapshot?=DebugLog.withWorkScope("SpatialDock") { autoreleasepool {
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
                let visible = Self.currentWindowInventory(regularPIDs: regularPIDs, railWindows: Set(railWindows.keys))
                let t2 = tracing ? ProcessInfo.processInfo.systemUptime : 0
                if tracing { timing.visibleWindows = t2 - t1 }
                guard let visible else { timing.result = "windowsUnavailable"; return nil }
                let detached = Self.detachedRailWindows(expected: railWindows, visible: visible.visibleRails, topology: topology,
                                                        spaces: { SpatialDockSpaceScope.spaces(for: [$0]) })
                guard isCurrent(token) else { timing.result = "staleBeforeVerify"; return nil }
                let verified = SpatialDockSpaceScope.topology(displays: displays)
                let t3 = tracing ? ProcessInfo.processInfo.systemUptime : 0
                if tracing { timing.verifyTopology = t3 - t2 }
                guard verified == topology else { timing.result = "topologyChanged"; return nil }
                var result = Self.unifiedTopologyProjection(topology, displays: displays, visibleWindows: visible.windows)
                result?.detachedRailWindowIDs = detached
                if tracing { timing.projection = ProcessInfo.processInfo.systemUptime - t3 }
                timing.result = result == nil ? "projectionUnavailable" : "ready"
                return result
            } }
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

    /// Independent, bounded identity wave for a stable, already-rendered
    /// unified rail. The slow Quartz window geometry query is deliberately
    /// not on this queue. Two matching native topology reads still gate input.
    func unifiedIdentitySnapshot(displays: [SpatialDockDisplay],
                                 completion: @escaping @MainActor @Sendable (SpatialDockSnapshot?) -> Void) {
        let token = epoch()
        let tracing = DebugLog.isEnabled
        let submitted = tracing ? ProcessInfo.processInfo.systemUptime : 0
        spaceIdentityQueue.async { [self] in
            let started = tracing ? ProcessInfo.processInfo.systemUptime : 0
            let result: SpatialDockSnapshot? = DebugLog.withWorkScope("SpatialDock") { autoreleasepool {
                guard isCurrent(token), let topology = SpatialDockSpaceScope.topology(displays: displays),
                      let verified = SpatialDockSpaceScope.topology(displays: displays), verified == topology,
                      isCurrent(token),
                      var sample = Self.unifiedTopologyProjection(topology, displays: displays, visibleWindows: []) else { return nil }
                sample.unifiedGeometryPending = true
                return sample
            } }
            let finished = tracing ? ProcessInfo.processInfo.systemUptime : 0
            DispatchQueue.main.async { [self] in
                let current = isCurrent(token)
                if tracing {
                    let delivered = ProcessInfo.processInfo.systemUptime
                    DebugLog.info("SpatialDock", "spaceIdentityWave epoch=\(token) queueMs=\(Int((started-submitted)*1000)) workerMs=\(Int((finished-started)*1000)) deliveryMs=\(Int((delivered-finished)*1000)) ready=\(current && result != nil)")
                }
                completion(current ? result : nil)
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
        if !local.isEmpty {
            let axApp = DockWindowActionExecutor.makeAXApp(pid)
            var handles = DockWindowActionExecutor.windows(of: axApp) ?? []
            if handles.isEmpty, isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline {
                let references = SpatialDockMenuAXReferences(app: axApp, pid: pid, deadline: deadline)
                handles = Self.menuWindowHandles(app: axApp, references: references, deadline: deadline)
            }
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
                    let pairs = verified.compactMap { item -> (SpatialDockWindowChoice, NSWindow)? in
                        guard let window = NSApp.windows.first(where: { SpatialDockPolicy.windowID(for: $0.windowNumber) == item.id && $0.styleMask.contains(.fullScreen) }) else { return nil }
                        return (SpatialDockWindowChoice(window: item, title: window.title.isEmpty ? "Finder X" : window.title), window)
                    }
                    completion(Self.markOwnMenuRows(pairs))
                }
                return
            }
            let resolved = resolveFullscreen(group.windows, pid: group.pid, displays: displays, expected: expectedLaunch, token: token)
            guard isInteractionCurrent(token) else {
                DispatchQueue.main.async { completion([]) }; return
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.4
            let references = SpatialDockMenuAXReferences(app: DockWindowActionExecutor.makeAXApp(group.pid), pid: group.pid, deadline: deadline)
            let rows = resolved.enumerated().map { i, item in
                let raw = isInteractionCurrent(token) && ProcessInfo.processInfo.systemUptime < deadline
                    ? DockWindowActionExecutor.copyString(kAXTitleAttribute, from: item.1)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : ""
                let title = raw.isEmpty ? L("全屏窗口", "Fullscreen window") + " \(i + 1)" : raw
                let isChrome = NSRunningApplication(processIdentifier: group.pid)?.bundleIdentifier == SpatialDockChromeProfile.bundleID
                return SpatialDockWindowChoice(window: item.0, title: title, presentationTitle: isChrome ? SpatialDockChromeProfile.privacyTitle(title) : nil)
            }
            let marked = references.mark(rows, handles: resolved.map { $0.1 })
            if Set(marked.map { $0.window.id }) == Set(group.windows.map(\.id)) {
                DispatchQueue.main.async { completion(self.isInteractionCurrent(token) ? marked : []) }
                return
            }
            let live = liveFullscreen(group.windows, pid: group.pid, displays: displays, expected: expectedLaunch, token: token)
            let scoped = Dictionary(uniqueKeysWithValues: live.map { ($0.id, $0) })
            let supplement = SpatialDockNativeWindowMenu.supplement(pid: group.pid, existing: marked, deadline: deadline,
                                                                    shouldProceed: { self.isInteractionCurrent(token) }).rows.compactMap { row -> SpatialDockWindowChoice? in
                guard let window = scoped[row.window.id] else { return nil }
                return .init(window: window, title: row.title, nativeMenuOnly: true)
            }
            let result = marked + supplement
            DispatchQueue.main.async { completion(self.isInteractionCurrent(token) ? result : []) }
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

    @MainActor
    private static func markOwnMenuRows(_ pairs: [(SpatialDockWindowChoice, NSWindow)]) -> [SpatialDockWindowChoice] {
        SpatialDockWindowMenuSelection.applying(to: pairs.map { $0.0 },
            focused: pairs.indices.filter { pairs[$0].1.isKeyWindow },
            main: pairs.indices.filter { pairs[$0].1.isMainWindow })
    }

    func choices(group: SpatialDockAppGroup, display: CGDirectDisplayID, displays: [SpatialDockDisplay],
                 expectedLaunch: SpatialDockProcessIdentity, token: UInt64, completion: @escaping @MainActor @Sendable ([SpatialDockWindowChoice]) -> Void) {
        if group.pid == getpid() {
            validatedOwnWindows(group.windows,display:display,displays:displays,token:token){ verified in
                let pairs = verified.compactMap { item -> (SpatialDockWindowChoice, NSWindow)? in
                    guard let window=NSApp.windows.first(where:{$0.windowNumber==Int(item.id)}) else{return nil}
                    return (SpatialDockWindowChoice(window:item, title:window.title.isEmpty ? "Finder X" : window.title), window)
                }
                completion(Self.markOwnMenuRows(pairs))
            }
            return
        }
        let submitted=ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            let started=ProcessInfo.processInfo.systemUptime
            let resolved = resolve(pid: group.pid, requested: group.windows, display: display, displays: displays, expectedLaunch: expectedLaunch, token: token)
            let resolvedAt=ProcessInfo.processInfo.systemUptime
            guard isInteractionCurrent(token), !resolved.isEmpty else {
                DispatchQueue.main.async { completion([]) }; return
            }
            let deadline = resolvedAt + 0.45
            let references = SpatialDockMenuAXReferences(app: DockWindowActionExecutor.makeAXApp(group.pid), pid: group.pid, deadline: deadline)
            let rows = resolved.enumerated().map { index, pair in
                let (item, handle) = pair
                let raw: String
                if isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline {
                    raw = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: handle)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                } else { raw = "" }
                return SpatialDockWindowChoice(
                    window: item,
                    title: raw.isEmpty ? L("窗口", "Window") + " \(index + 1)" : raw,
                    presentationTitle: NSRunningApplication(processIdentifier: group.pid)?.bundleIdentifier == SpatialDockChromeProfile.bundleID && !raw.isEmpty
                        ? SpatialDockChromeProfile.privacyTitle(raw) : nil
                )
            }
            let marked = references.mark(rows, handles: resolved.map { $0.1 })
            let finished=ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async {
                let delivered=ProcessInfo.processInfo.systemUptime
                DebugLog.info("SpatialDock","menuWindowChoices pid=\(group.pid) queueMs=\(Int((started-submitted)*1000)) resolveMs=\(Int((resolvedAt-started)*1000)) titlesMs=\(Int((finished-resolvedAt)*1000)) deliveryMs=\(Int((delivered-finished)*1000)) rows=\(rows.count)")
                completion(self.isInteractionCurrent(token) ? marked : [])
            }
        }
    }

    private static func menuWindowHandles(app: AXUIElement, references: SpatialDockMenuAXReferences,
                                          deadline: TimeInterval) -> [AXUIElement] {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { return references.candidates([]) }
        AXUIElementSetMessagingTimeout(app, Float(min(remaining, 0.08)))
        var handles = DockWindowActionExecutor.windows(of: app) ?? []
        // Some AX providers report a transient zero count while the direct
        // array is already available. Retry at most once, never activate.
        if handles.isEmpty, ProcessInfo.processInfo.systemUptime < deadline {
            AXUIElementSetMessagingTimeout(app, Float(min(deadline - ProcessInfo.processInfo.systemUptime, 0.08)))
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
               let direct = value as? [AXUIElement] { handles = Array(direct.prefix(64)) }
        }
        return references.candidates(handles)
    }

    /// One bounded read shared by the explicit menu and the hover cards.
    /// Keep exact AX references only on the caller's worker until dismissal.
    static func readMenuWindowCandidates(pid: pid_t, deadline: TimeInterval,
                                         shouldProceed: () -> Bool, redactTitles: Bool = false, chromeProfilesEnabled: Bool = false) -> (rows: [SpatialDockWindowChoice], handles: [AXUIElement?], partial: Bool) {
        guard AXIsProcessTrusted(), shouldProceed(), ProcessInfo.processInfo.systemUptime < deadline else { return ([], [], true) }
        let isChrome = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == SpatialDockChromeProfile.bundleID
        let axApp = DockWindowActionExecutor.makeAXApp(pid)
        // Reserve a small second-source budget. A blocked AX provider must
        // not consume the entire explicit-hover/menu deadline.
        let axDeadline = max(ProcessInfo.processInfo.systemUptime, deadline - 0.12)
        let references = SpatialDockMenuAXReferences(app: axApp, pid: pid, deadline: axDeadline)
        let handles = menuWindowHandles(app: axApp, references: references, deadline: axDeadline)
        var rows: [SpatialDockWindowChoice] = []
        var acceptedHandles: [AXUIElement] = []
        var seenIDs = Set<CGWindowID>()
        var partial = handles.count >= 64
        for handle in handles {
            guard shouldProceed(), let timeout = SpatialDockPinnedMotionPolicy.axTimeout(remaining: axDeadline - ProcessInfo.processInfo.systemUptime, cap: 0.08) else { partial = true; break }
            AXUIElementSetMessagingTimeout(handle, timeout)
            var ownerPID: pid_t = 0
            guard AXUIElementGetPid(handle, &ownerPID) == .success, ownerPID == pid,
                  DockWindowActionExecutor.isStandard(handle) else { continue }
            let state = DockWindowActionExecutor.minimizedState(handle)
            guard state != .gone else { continue }
            let wid = SpatialDockAXWindowID.read(handle) ?? 0
            if wid != 0 && !seenIDs.insert(wid).inserted { continue }
            if acceptedHandles.contains(where: { CFEqual($0, handle) }) { continue }
            let raw = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: handle) ?? ""
            let title = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L("窗口", "Window") + " \(rows.count + 1)" : raw
            let frame = DockWindowActionExecutor.frame(of: handle) ?? .zero
            var item = SpatialDockWindow(id: wid, pid: pid, bounds: frame)
            item.minimized = (state == .minimized)
            rows.append(SpatialDockWindowChoice(window: item, title: title,
                presentationTitle: isChrome ? SpatialDockChromeProfile.privacyTitle(title) : nil))
            acceptedHandles.append(handle)
        }
        let marked = references.mark(rows, handles: acceptedHandles)
        let supplement = SpatialDockNativeWindowMenu.supplement(pid: pid, existing: marked, deadline: deadline,
                                                                shouldProceed: shouldProceed, redactTitles: redactTitles,
                                                                chromePresentation: isChrome, chromeProfilesEnabled: chromeProfilesEnabled)
        let retained = marked.indices.filter { supplement.retainedAX?.contains($0) != false }
        return (retained.map { supplement.axPresentation[$0] ?? marked[$0] } + supplement.rows,
                retained.map { Optional.some(acceptedHandles[$0]) } + Array(repeating: nil, count: supplement.rows.count),
                partial || supplement.partial)
    }

    /// Enumerates all currently open standard windows of a running app (across Spaces/displays)
    /// for the Dock right-click menu, matching native macOS Dock behavior.
    func allWindowChoices(pid: pid_t, displays: [SpatialDockDisplay],
                          expectedLaunch: SpatialDockProcessIdentity, token: UInt64,
                          completion: @escaping @MainActor @Sendable ([SpatialDockWindowChoice]) -> Void) {
        if pid == getpid() {
            DispatchQueue.main.async {
                guard self.isInteractionCurrent(token) else { completion([]); return }
                let pairs = NSApp.windows.compactMap { window -> (SpatialDockWindowChoice, NSWindow)? in
                    guard !(window is NSPanel), window.styleMask.contains(.titled),
                          window.isVisible || window.isMiniaturized || window.styleMask.contains(.fullScreen) else { return nil }
                    let wid = SpatialDockPolicy.windowID(for: window.windowNumber) ?? 0
                    var item = SpatialDockWindow(id: wid, pid: pid, bounds: window.frame)
                    item.minimized = window.isMiniaturized
                    return (SpatialDockWindowChoice(window: item, title: window.title.isEmpty ? "Finder X" : window.title), window)
                }
                completion(Self.markOwnMenuRows(pairs))
            }
            return
        }
        let submitted = ProcessInfo.processInfo.systemUptime
        windowMenuQueue.async { [self] in
            let started = ProcessInfo.processInfo.systemUptime
            guard isInteractionCurrent(token),
                  let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
                  SpatialDockProcessIdentity.read(app) == expectedLaunch else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.45
            let initial = Self.readMenuWindowCandidates(pid: pid, deadline: deadline, shouldProceed: { self.isInteractionCurrent(token) })
            var rows = initial.rows
            // The same bounded recovery as hover, without repeating a
            // definitive single-window result. Prefer a complete fresh result.
            if initial.partial, rows.count < 2, isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline {
                let retried = Self.readMenuWindowCandidates(pid: pid, deadline: deadline, shouldProceed: { self.isInteractionCurrent(token) })
                if !retried.partial || retried.rows.count >= rows.count { rows = retried.rows }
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
                completion(self.isInteractionCurrent(token) && !app.isTerminated &&
                    SpatialDockProcessIdentity.read(app) == expectedLaunch ? rows : [])
            }
        }
    }

    /// Activates, deminiaturizes, and raises a specific open window selected from the Dock context menu,
    /// regardless of which Space or display it resides on.
    func activateAnyWindow(_ window: SpatialDockWindow, expectedTitle: String, nativeMenuOnly: Bool = false,
                           nativeMenuReference: SpatialDockNativeWindowMenu.Reference? = nil, expectedLaunch: SpatialDockProcessIdentity, token: UInt64,
                           completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        if window.pid == getpid() {
            DispatchQueue.main.async {
                guard self.isInteractionCurrent(token) else { completion(false); return }
                let candidates = NSApp.windows.filter { !($0 is NSPanel) && $0.styleMask.contains(.titled) }
                let matching = candidates.filter { candidate in
                    if window.id != 0 { return SpatialDockPolicy.windowID(for: candidate.windowNumber) == window.id }
                    return candidate.title == expectedTitle && candidate.frame == window.bounds
                }
                guard matching.count == 1, let native = matching.first else { completion(false); return }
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
                  SpatialDockProcessIdentity.read(app) == expectedLaunch else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            if nativeMenuOnly {
                let ok = SpatialDockNativeWindowMenu.activate(window: window, title: expectedTitle, expected: expectedLaunch,
                                                              reference: nativeMenuReference, shouldProceed: { self.isInteractionCurrent(token) })
                DispatchQueue.main.async { completion(ok) }
                return
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.65
            let axApp = DockWindowActionExecutor.makeAXApp(window.pid)
            let references = SpatialDockMenuAXReferences(app: axApp, pid: window.pid, deadline: deadline)
            let handles = Self.menuWindowHandles(app: axApp, references: references, deadline: deadline)
            var matches: [AXUIElement] = []
            var complete = true
            for handle in handles {
                guard isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline else { complete = false; break }
                AXUIElementSetMessagingTimeout(handle, 0.10)
                var ownerPID: pid_t = 0
                guard AXUIElementGetPid(handle, &ownerPID) == .success, ownerPID == window.pid,
                      DockWindowActionExecutor.isStandard(handle) else { continue }
                // A positive, live window ID is authoritative. If unavailable,
                // require both title and geometry and reject ambiguous matches.
                if window.id != 0 {
                    if SpatialDockAXWindowID.read(handle) == window.id { matches.append(handle); break }
                } else {
                    let title = DockWindowActionExecutor.copyString(kAXTitleAttribute, from: handle)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !expectedTitle.isEmpty, (title == expectedTitle || String(title.prefix(160)) == expectedTitle),
                       window.bounds.width > 1, window.bounds.height > 1,
                       let frame = DockWindowActionExecutor.frame(of: handle),
                       SpatialDockPolicy.uniqueMatch(frame: frame, candidates: [window]) != nil,
                       !matches.contains(where: { CFEqual($0, handle) }) { matches.append(handle) }
                }
            }
            guard complete, matches.count == 1, let handle = matches.first, isInteractionCurrent(token),
                  !app.isTerminated, SpatialDockProcessIdentity.read(app) == expectedLaunch else {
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

    private static func preparePinnedAX(_ element: AXUIElement, deadline: TimeInterval) -> Bool {
        guard let timeout=SpatialDockPinnedMotionPolicy.axTimeout(remaining:deadline-ProcessInfo.processInfo.systemUptime) else { return false }
        return AXUIElementSetMessagingTimeout(element,timeout) == .success
    }

    /// AXWindows can be a counted-only or direct-only implementation. Never
    /// turn a failed read, stale zero count, or truncated array into absence.
    /// Each native message shares the deadline instead of restarting its timeout.
    private static func readPinnedAXWindows(app: AXUIElement, deadline: TimeInterval)
        -> (handles: [AXUIElement]?, truncated: Bool) {
        guard preparePinnedAX(app,deadline:deadline) else { return (nil,false) }
        var count: CFIndex = 0
        let counted = AXUIElementGetAttributeValueCount(app,kAXWindowsAttribute as CFString,&count) == .success && count >= 0
        if counted,count >= 64 { return (nil,true) }
        if counted,count > 0,preparePinnedAX(app,deadline:deadline) {
            var values: CFArray?
            if AXUIElementCopyAttributeValues(app,kAXWindowsAttribute as CFString,0,count,&values) == .success,
               let array=values as? [AXUIElement],array.count==count { return (array,false) }
        }
        guard preparePinnedAX(app,deadline:deadline) else { return (nil,false) }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app,kAXWindowsAttribute as CFString,&value) == .success,
              let array=value as? [AXUIElement] else { return (nil,false) }
        if array.count >= 64 { return (nil,true) }
        guard !counted || count==array.count || count==0 && !array.isEmpty else { return (nil,false) }
        return (array,false)
    }

    private struct OwnPinnedWindow: Sendable {
        let id: CGWindowID
        let bounds: CGRect
        let fullscreen: Bool
        let preferred: Bool
        let liveHint: Bool
    }

    private struct OwnPinnedInventory: Sendable {
        var documents: [OwnPinnedWindow] = []
        var auxiliary = Set<CGWindowID>()
        var missingLiveDocumentID = false
        var appHidden = false

        var documentIDs: Set<CGWindowID> { Set(documents.map(\.id)) }
        var liveDocumentIDs: Set<CGWindowID> { Set(documents.filter(\.liveHint).map(\.id)) }
    }

    @MainActor
    private static func ownPinnedInventory() -> OwnPinnedInventory {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        var result = OwnPinnedInventory(appHidden:NSApp.isHidden)
        for window in NSApp.windows {
            let standard = !(window is NSPanel) && window.styleMask.contains(.titled)
            let live = window.isVisible || window.isMiniaturized || window.styleMask.contains(.fullScreen)
            guard let id = SpatialDockPolicy.windowID(for: window.windowNumber) else {
                if standard && live { result.missingLiveDocumentID = true }
                continue
            }
            guard standard else { result.auxiliary.insert(id); continue }
            let f = window.frame
            result.documents.append(OwnPinnedWindow(id:id,
                bounds:CGRect(x:f.minX,y:top-f.maxY,width:f.width,height:f.height),
                fullscreen:window.styleMask.contains(.fullScreen),
                preferred:window.isKeyWindow || window.isMainWindow,liveHint:live))
        }
        return result
    }

    /// Pinned apps follow the person: focus a local window, otherwise move
    /// one exact existing ordinary window, and create only after confirmed
    /// absence. Neither a failed move nor a fullscreen window means absence.
    @MainActor
    func openRunningPinnedAppHere(pid: pid_t, display: CGDirectDisplayID, displays: [SpatialDockDisplay],
                                  expectedIdentity: SpatialDockProcessIdentity, token: UInt64, expectedSpace: UInt64?,
                                  moveMode: SpatialDockAppMoveMode? = .singleWindow,
                                  allowParkedNativeFocus: Bool = false,
                                  openOwnWindow: @escaping @MainActor @Sendable () -> Bool,
                                  completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        let submitted = ProcessInfo.processInfo.systemUptime
        let own = pid == getpid() ? Self.ownPinnedInventory() : OwnPinnedInventory()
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
            let inventoryStarted = ProcessInfo.processInfo.systemUptime
            guard let inventory = SpatialDockSpaceScope.ordinaryInventory(displays: displays, pid: pid) else {
                unavailable("inventory"); return
            }
            let inventoryCompletedAt = ProcessInfo.processInfo.systemUptime
            DebugLog.info("SpatialDock", "pinnedHereInventoryReady pid=\(pid) ms=\(Int((inventoryCompletedAt-inventoryStarted)*1000)) records=\(inventory.records.count)")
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
               // Reuse the initial full CG list for preliminary proof. A
               // real assignment still independently rechecks all IDs below.
               let owned = inventory.ownedLayerZeroIDs,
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
                let retired = Set(own.documents.filter { !$0.liveHint && !forward.contains($0.id) }.map(\.id))
                for native in own.documents where native.liveHint || forward.contains(native.id) {
                    record(id: native.id, bounds: native.bounds, fullscreen: native.fullscreen, preferred: native.preferred, handle: nil)
                }
                if own.missingLiveDocumentID || (own.appHidden && !retired.intersection(inventory.records.keys).isEmpty) {
                    uncertain = true
                } else if !existing && !SpatialDockOwnWindowInventoryPolicy.permitsCreation(
                    records:Set(inventory.records.keys),forward:forward,retiredDocuments:retired,
                    auxiliary:own.auxiliary,appHidden:own.appHidden,missingLiveDocumentID:own.missingLiveDocumentID,
                    reverseSpaces:{ SpatialDockSpaceScope.spaces(for:[$0]) }) {
                    uncertain = true
                }
                DebugLog.info("SpatialDock", "pinnedHereOwnInventory pid=\(pid) documents=\(own.documents.count) auxiliary=\(own.auxiliary.count) retired=\(retired.count) candidates=\(candidates.count) uncertain=\(uncertain)")
            } else {
                guard AXIsProcessTrusted() else { unavailable("accessibility"); return }
                let axStarted = ProcessInfo.processInfo.systemUptime
                let deadline = axStarted + 0.85
                let axApp = DockWindowActionExecutor.makeAXApp(pid)
                // A positively local AXFocusedWindow already wins the
                // primary click's local/last-focused rank. Do not enumerate
                // every sibling before focusing this exact native identity.
                var focusValue: CFTypeRef?
                var focused: AXUIElement?
                var focusedID: CGWindowID?
                if Self.preparePinnedAX(axApp,deadline:deadline),
                   AXUIElementCopyAttributeValue(axApp,kAXFocusedWindowAttribute as CFString,&focusValue) == .success,
                   let focusValue,CFGetTypeID(focusValue)==AXUIElementGetTypeID(),
                   isInteractionCurrent(token) {
                    let handle = focusValue as! AXUIElement
                    var owner: pid_t = 0
                    if AXUIElementGetPid(handle,&owner) == .success,owner == pid,
                       Self.preparePinnedAX(handle,deadline:deadline) {
                        focused = handle
                        focusedID = SpatialDockAXWindowID.read(handle)
                        if let wid=focusedID,Self.preparePinnedAX(handle,deadline:deadline),
                           DockWindowActionExecutor.copyString(kAXSubroleAttribute,from:handle) == kAXStandardWindowSubrole,
                           Self.preparePinnedAX(handle,deadline:deadline) {
                            var full: CFTypeRef?
                            _ = AXUIElementCopyAttributeValue(handle,"AXFullScreen" as CFString,&full)
                            if let target = SpatialDockPinnedMotionPolicy.preferredLocalTarget(
                                inventory:inventory,pid:pid,observedPID:owner,id:wid,standard:true,
                                fullscreen:(full as? NSNumber)?.boolValue == true,
                                display:display,space:space,reverseSpaces:SpatialDockSpaceScope.spaces(for:[wid])),
                               isInteractionCurrent(token) {
                                DebugLog.info("SpatialDock", "pinnedHerePreferredLocal pid=\(pid) ms=\(Int((ProcessInfo.processInfo.systemUptime-axStarted)*1000))")
                                // A generic tile does not select an explicit
                                // sibling. A positively parked, attached
                                // singleton can use native app-open once,
                                // avoiding AXFrontmost/raise/activate retries.
                                // No remote move or window chooser enters this
                                // path; any missing evidence retains exact AX.
                                if allowParkedNativeFocus, moveMode != nil, app.activationPolicy == .regular,
                                   self.tryParkedNativeFocus(target, handle: handle, initial: inventory,
                                            initialCollectedAt: inventoryCompletedAt,
                                            app: app, display: display, displays: displays, space: space,
                                            expected: expectedIdentity, token: token, completion: completion) {
                                    return
                                }
                                finishPinnedExisting(target,handle:handle,app:app,display:display,displays:displays,
                                                     space:space,expected:expectedIdentity,token:token,moved:false,completion:completion)
                                return
                            }
                        }
                    }
                }
                let read = Self.readPinnedAXWindows(app:axApp,deadline:deadline)
                let axInventory = read.handles
                // AX may reply cannotComplete when an app's only window is
                // on another Space. Unknown is never absence, so it must
                // not permit new/reopen. It does not negate positive exact
                // WindowServer evidence of one ordinary, PID-owned window.
                guard !read.truncated else { unavailable("axInventoryTruncated"); return }
                var handles = axInventory ?? []
                // A transient empty AXWindows array is contradicted by a
                // genuine focused reference. Salvage that exact candidate,
                // never use it as proof that no other window exists.
                if handles.isEmpty,let focused { handles=[focused]; uncertain=true; ambiguousAX=true }
                if axInventory == nil {
                    uncertain = true
                    DebugLog.info("SpatialDock", "pinnedHereAXUnavailableTryingExactQuartz pid=\(pid)")
                }
                for handle in handles {
                    guard isInteractionCurrent(token),Self.preparePinnedAX(handle,deadline:deadline) else {
                        uncertain = true; ambiguousAX = true; break
                    }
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
                    guard Self.preparePinnedAX(handle,deadline:deadline) else {
                        uncertain=true; ambiguousAX=true; break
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
                    let bounds: CGRect?
                    if let native = inventory.records[id]?.bounds { bounds=native }
                    else if Self.preparePinnedAX(handle,deadline:deadline) { bounds=DockWindowActionExecutor.frame(of:handle) }
                    else { uncertain=true; ambiguousAX=true; break }
                    record(id:id,bounds:bounds,fullscreen:(full as? NSNumber)?.boolValue == true,
                           preferred:focusedID==id || focused.map{CFEqual($0,handle)}==true,handle:handle)
                }
                if ProcessInfo.processInfo.systemUptime >= deadline { uncertain = true; ambiguousAX = true }
                DebugLog.info("SpatialDock", "pinnedHereAXDiscovery pid=\(pid) ms=\(Int((ProcessInfo.processInfo.systemUptime-axStarted)*1000)) rows=\(handles.count) candidates=\(candidates.count) uncertain=\(uncertain)")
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
                if pid != getpid(),ambiguousAX {
                    // An incomplete AX list cannot disprove a minimized,
                    // hidden or ambiguous local sibling. Native fallback
                    // remains available, but do not move a different window.
                    unavailable("remoteTargetWithIncompleteAXInventory"); return
                }
                if pid == getpid(), own.missingLiveDocumentID {
                    unavailable("ownUnresolvedLiveDocument"); return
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
                    let latest = Self.ownPinnedInventory()
                    guard self.isInteractionCurrent(token), latest.appHidden == own.appHidden,
                          !latest.missingLiveDocumentID,
                          latest.documentIDs.isSubset(of:own.documentIDs),
                          latest.liveDocumentIDs.isEmpty, openOwnWindow() else { completion(.contextChanged); return }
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

    private static func stageManagerEnabled() -> Bool {
        (CFPreferencesCopyAppValue("GloballyEnabled" as CFString,
                                  "com.apple.WindowManager" as CFString) as? NSNumber)?.boolValue == true
    }

    private static func strictPinnedBool(_ name: String, element: AXUIElement, deadline: TimeInterval) -> Bool? {
        guard preparePinnedAX(element,deadline:deadline) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,name as CFString,&value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    private static func strictPinnedFrame(_ element: AXUIElement, deadline: TimeInterval) -> CGRect? {
        guard preparePinnedAX(element,deadline:deadline) else { return nil }
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,kAXPositionAttribute as CFString,&pos) == .success,
              preparePinnedAX(element,deadline:deadline),
              AXUIElementCopyAttributeValue(element,kAXSizeAttribute as CFString,&size) == .success,
              let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, dimensions = CGSize.zero
        guard AXValueGetValue(pos as! AXValue,.cgPoint,&origin), AXValueGetValue(size as! AXValue,.cgSize,&dimensions),
              origin.x.isFinite, origin.y.isFinite, dimensions.width.isFinite, dimensions.height.isFinite else { return nil }
        return CGRect(origin:origin,size:dimensions)
    }

    /// This is an optimization of a verified generic app tile, not a
    /// compatibility fallback. Fail closed to exact AX before issuing any
    /// command. A native request already issued is terminal for that click.
    private func tryParkedNativeFocus(_ target: SpatialDockWindow, handle: AXUIElement,
                                      initial: SpatialDockOrdinaryInventory, initialCollectedAt: TimeInterval,
                                      app: NSRunningApplication,
                                      display: CGDirectDisplayID, displays: [SpatialDockDisplay], space: UInt64,
                                      expected: SpatialDockProcessIdentity, token: UInt64,
                                      completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) -> Bool {
        let pid = target.pid, wid = target.id
        guard initial.stageManagerEnabled, pid != getpid(), !app.isActive, !app.isHidden,
              let owned = initial.ownedLayerZeroIDs, owned.contains(wid), owned.count < 64,
              Set(initial.orders.values.flatMap { $0 }).intersection(owned) == Set([wid]),
              let initialRecord = initial.records[wid], initialRecord.bounds.width <= 320, initialRecord.bounds.height <= 320,
              let url = app.bundleURL?.standardizedFileURL, url.isFileURL, url.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath:url.path) else { return false }
        // The first inventory may be stale after AX discovery. Re-read a
        // complete singleton AX list, then obtain fresh native forward,
        // reverse and ownership proof on the same worker issuing the open.
        let started = ProcessInfo.processInfo.systemUptime
        let deadline = started + 0.26
        guard let axFrame = Self.strictPinnedFrame(handle,deadline:deadline),
              SpatialDockParkedNativeFocusPolicy.isThumbnail(native:initialRecord.bounds,ax:axFrame) else { return false }
        var proofStage = "axSingleton", proofAccepted = false
        defer {
            if !proofAccepted {
                DebugLog.info("SpatialDock","pinnedParkedNativeProofRejected pid=\(pid) stage=\(proofStage) elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime-started)*1000))")
            }
        }
        let axApp = DockWindowActionExecutor.makeAXApp(pid)
        var count: CFIndex = 0
        guard Self.preparePinnedAX(axApp,deadline:deadline),
              AXUIElementGetAttributeValueCount(axApp,kAXWindowsAttribute as CFString,&count) == .success,count == 1,
              Self.preparePinnedAX(axApp,deadline:deadline) else { return false }
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp,kAXWindowsAttribute as CFString,&windowsValue) == .success,
              let windows = windowsValue as? [AXUIElement],windows.count == 1,
              let only = windows.first,Self.preparePinnedAX(only,deadline:deadline) else { return false }
        var owner: pid_t = 0
        guard AXUIElementGetPid(only,&owner) == .success, owner == pid,
              SpatialDockAXWindowID.read(only) == wid, Self.preparePinnedAX(only,deadline:deadline),
              DockWindowActionExecutor.copyString(kAXSubroleAttribute,from:only) == kAXStandardWindowSubrole,
              Self.strictPinnedBool(kAXMinimizedAttribute,element:only,deadline:deadline) == false,
              Self.strictPinnedBool("AXFullScreen",element:only,deadline:deadline) == false,
              Self.preparePinnedAX(axApp,deadline:deadline) else { return false }
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp,kAXFocusedWindowAttribute as CFString,&focusedValue) == .success,
              let focusedValue,CFGetTypeID(focusedValue) == AXUIElementGetTypeID() else { return false }
        let focused = focusedValue as! AXUIElement
        var focusedOwner: pid_t = 0
        guard Self.preparePinnedAX(focused,deadline:deadline),
              AXUIElementGetPid(focused,&focusedOwner) == .success,focusedOwner == pid,
              SpatialDockAXWindowID.read(focused) == wid else { return false }
        proofStage = "nativeInventory"
        let inventoryNow = ProcessInfo.processInfo.systemUptime
        guard inventoryNow < deadline, isInteractionCurrent(token) else { return false }
        let fresh: SpatialDockOrdinaryInventory
        if SpatialDockParkedNativeFocusPolicy.canReuseFreshInventory(
            collectedAt: initialCollectedAt,
            now: inventoryNow,
            topologyMatches: SpatialDockSpaceScope.topology(displays: displays) == initial.desktops
        ) {
            fresh = initial
        } else {
            guard let reread = SpatialDockSpaceScope.ordinaryInventory(displays: displays, pid: pid) else { return false }
            fresh = reread
        }
        proofStage = "singletonMembership"
        guard
              SpatialDockParkedNativeFocusPolicy.singleton(inventory:fresh,pid:pid,id:wid,display:display,space:space,
                  axIDs:[wid],standard:true,minimized:false,fullscreen:false,axBounds:axFrame,
                  reverseSpaces:{
                    guard ProcessInfo.processInfo.systemUptime < deadline,self.isInteractionCurrent(token) else { return nil }
                    return SpatialDockSpaceScope.spaces(for:[$0])
                  }) else { return false }
        proofStage = "issueContext"
        guard let parkedBounds = fresh.records[wid]?.bounds, ProcessInfo.processInfo.systemUptime < deadline,
              NSWorkspace.shared.runningApplications.filter({ !$0.isTerminated && $0.bundleURL?.standardizedFileURL == url }).map(\.processIdentifier) == [pid],
              pinnedContextCurrent(pid:pid,expected:expected,token:token,display:display,displays:displays,space:space),
              Self.stageManagerEnabled(), !app.isActive, !app.isHidden,
              ProcessInfo.processInfo.systemUptime < deadline else { return false }
        proofAccepted = true
        let proofMs = Int((ProcessInfo.processInfo.systemUptime-started)*1000)
        DebugLog.info("SpatialDock","pinnedParkedNativeProof pid=\(pid) proofMs=\(proofMs) owned=\(fresh.ownedLayerZeroIDs?.count ?? 0)")
        // NSWorkspace's asynchronous open invokes its callback on a
        // concurrent queue; all the verification/state transitions return
        // to this worker. No AppKit view or UI state is touched here.
        let requestStarted = ProcessInfo.processInfo.systemUptime
        let attempt = SpatialDockParkedNativeFocusAttempt(
            now: { ProcessInfo.processInfo.systemUptime },
            current: {
                self.isInteractionCurrent(token) &&
                    NSRunningApplication(processIdentifier:pid).flatMap(SpatialDockProcessIdentity.read) == expected &&
                    Self.stageManagerEnabled()
            },
            canIssue: {
                self.pinnedContextCurrent(pid:pid,expected:expected,token:token,display:display,displays:displays,space:space) &&
                    SpatialDockSpaceScope.spaces(for:[wid]) == Set([space]) && self.isInteractionCurrent(token)
            },
            schedule: { delay, work in self.queue.asyncAfter(deadline:.now()+delay,execute:work) },
            issue: { reply in
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                configuration.createsNewApplicationInstance = false
                configuration.allowsRunningApplicationSubstitution = false
                configuration.promptsUserIfNeeded = false
                NSWorkspace.shared.openApplication(at:url,configuration:configuration) { running,error in
                    let accepted = error == nil && running?.processIdentifier == pid &&
                        running.flatMap(SpatialDockProcessIdentity.read) == expected
                    DebugLog.info("SpatialDock","pinnedParkedNativeAccepted pid=\(pid) accepted=\(accepted) elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime-requestStarted)*1000))")
                    reply(accepted)
                }
            },
            observe: {
                self.parkedNativePresentation(id:wid,pid:pid,display:display,displays:displays,space:space,
                                              previouslyParked:parkedBounds)
            },
            complete: { result in
                DebugLog.info("SpatialDock","pinnedParkedNativeFinished pid=\(pid) result=\(result) elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime-requestStarted)*1000))")
                DispatchQueue.main.async { completion(result) }
            })
        attempt.start()
        return true
    }

    private func parkedNativePresentation(id: CGWindowID, pid: pid_t, display: CGDirectDisplayID,
                                          displays: [SpatialDockDisplay], space: UInt64,
                                          previouslyParked: CGRect) -> SpatialDockParkedNativeFocusAttempt.Observation {
        guard let topology = SpatialDockSpaceScope.topology(displays:displays) else { return .pending }
        guard topology.contains(where:{ $0.display == display && $0.currentID == space && $0.isOrdinary }) else { return .contextChanged }
        guard let reverse = SpatialDockSpaceScope.spaces(for:[id]) else { return .pending }
        guard reverse == Set([space]) else { return .contextChanged }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return .pending }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.12
        let axApp = DockWindowActionExecutor.makeAXApp(pid)
        var value: CFTypeRef?
        guard Self.preparePinnedAX(axApp,deadline:deadline),
              AXUIElementCopyAttributeValue(axApp,kAXFocusedWindowAttribute as CFString,&value) == .success,
              let value,CFGetTypeID(value) == AXUIElementGetTypeID() else { return .pending }
        let focused = value as! AXUIElement
        var owner: pid_t = 0
        guard Self.preparePinnedAX(focused,deadline:deadline), AXUIElementGetPid(focused,&owner) == .success,
              owner == pid,SpatialDockAXWindowID.read(focused) == id,
              Self.strictPinnedBool(kAXMinimizedAttribute,element:focused,deadline:deadline) == false,
              Self.strictPinnedBool("AXFullScreen",element:focused,deadline:deadline) == false,
              let axFrame = Self.strictPinnedFrame(focused,deadline:deadline),
              let rows = CGWindowListCopyWindowInfo([.optionIncludingWindow],id) as? [[String:Any]],
              let row = rows.first(where:{ ($0[kCGWindowNumber as String] as? CGWindowID) == id &&
                                           ($0[kCGWindowOwnerPID as String] as? pid_t) == pid }),
              row[kCGWindowLayer as String] as? Int == 0,
              row[kCGWindowIsOnscreen as String] as? Bool == true,
              (row[kCGWindowAlpha as String] as? Double ?? 0) > 0.01,
              let bounds = row[kCGWindowBounds as String] as? [String:Any],
              let cgFrame = CGRect(dictionaryRepresentation:bounds as CFDictionary),
              SpatialDockParkedNativeFocusPolicy.isPresented(native:cgFrame,ax:axFrame,previouslyParked:previouslyParked) else { return .pending }
        // A thumbnail may have reported isOnscreen throughout; the
        // selected ID, actual expanded geometry and accepted Space all
        // have to agree. Re-read after the foreign AX/CG messages.
        guard let finalTopology = SpatialDockSpaceScope.topology(displays:displays),
              finalTopology.contains(where:{ $0.display == display && $0.currentID == space && $0.isOrdinary }),
              SpatialDockSpaceScope.spaces(for:[id]) == Set([space]),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return .contextChanged }
        return .presented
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
                self.focusOwnPinnedWindow(window,display:display,displays:displays,space:space,
                                          expected:expected,token:token,unable:unable,completion:completion)
            }
        } else if let handle, SpatialDockAXWindowID.read(handle) == window.id {
            // Keep the first proof for read-only AX inspection. Revalidate
            // after the read immediately before each mutating action.
            AXUIElementSetMessagingTimeout(handle,0.10)
            var full: CFTypeRef?
            _ = AXUIElementCopyAttributeValue(handle, "AXFullScreen" as CFString, &full)
            guard (full as? NSNumber)?.boolValue != true else { DispatchQueue.main.async { completion(unable) }; return }
            let state = DockWindowActionExecutor.minimizedState(handle)
            if state == .minimized {
                guard pinnedContextCurrent(pid:window.pid,expected:expected,token:token,display:display,displays:displays,space:space),
                      SpatialDockSpaceScope.spaces(for:[window.id]) == Set([space]) else {
                    DispatchQueue.main.async { completion(.contextChanged) }; return
                }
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
            let focused = focusPinnedExactWindow(handle, windowID:window.id, app: app, token: token, allowNativeRecovery: allowSingleActivation) {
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

    /// Native key-window activation is asynchronous. Do not report
    /// unavailable merely because isKeyWindow is false in the same call
    /// stack as activate(). Verify the same AppKit object/ID, then confirm its
    /// Space on the worker instead of blocking the main actor with queries.
    @MainActor
    private func ownFocusableWindow(id: CGWindowID) -> NSWindow? {
        NSApp.windows.first(where: { SpatialDockPolicy.windowID(for:$0.windowNumber) == id &&
            !($0 is NSPanel) && $0.styleMask.contains(.titled) && !$0.styleMask.contains(.fullScreen) &&
            ($0.isVisible || $0.isMiniaturized || NSApp.isHidden) })
    }

    @MainActor
    private func focusOwnPinnedWindow(_ target: SpatialDockWindow, display: CGDirectDisplayID,
                                      displays: [SpatialDockDisplay], space: UInt64,
                                      expected: SpatialDockProcessIdentity, token: UInt64,
                                      unable: SpatialDockPinnedHereResult,
                                      completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        guard isInteractionCurrent(token), let native = ownFocusableWindow(id:target.id) else { completion(.contextChanged); return }
        let nativeIdentity = ObjectIdentifier(native)
        let started = ProcessInfo.processInfo.systemUptime
        if NSApp.isHidden { NSApp.unhide(nil) }
        if native.isMiniaturized { native.deminiaturize(nil) }
        if !native.isKeyWindow { native.makeKeyAndOrderFront(nil) }
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps:true) }
        verifyOwnPinnedFocus(target,nativeIdentity:nativeIdentity,display:display,displays:displays,
                             space:space,expected:expected,token:token,started:started,unable:unable,completion:completion)
    }

    @MainActor
    private func verifyOwnPinnedFocus(_ target: SpatialDockWindow, nativeIdentity: ObjectIdentifier,
                                      display: CGDirectDisplayID, displays: [SpatialDockDisplay], space: UInt64,
                                      expected: SpatialDockProcessIdentity, token: UInt64, started: TimeInterval,
                                      unable: SpatialDockPinnedHereResult,
                                      completion: @escaping @MainActor @Sendable (SpatialDockPinnedHereResult) -> Void) {
        guard isInteractionCurrent(token),let current=ownFocusableWindow(id:target.id),
              ObjectIdentifier(current)==nativeIdentity else { completion(.contextChanged); return }
        if current.isKeyWindow, NSApp.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
            queue.async {
                let valid = self.pinnedContextCurrent(pid:target.pid,expected:expected,token:token,
                    display:display,displays:displays,space:space) &&
                    SpatialDockSpaceScope.spaces(for:[target.id]) == Set([space])
                DispatchQueue.main.async {
                    guard valid,self.isInteractionCurrent(token),let current=self.ownFocusableWindow(id:target.id),
                          ObjectIdentifier(current)==nativeIdentity,current.isKeyWindow,
                          NSApp.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else {
                        completion(.contextChanged); return
                    }
                    DebugLog.info("SpatialDock","pinnedHereOwnFocus pid=\(target.pid) confirmed=true elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime-started)*1000))")
                    completion(.focused)
                }
            }
        } else if ProcessInfo.processInfo.systemUptime-started < 0.30 {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.03) {
                self.verifyOwnPinnedFocus(target,nativeIdentity:nativeIdentity,display:display,displays:displays,
                    space:space,expected:expected,token:token,started:started,unable:unable,completion:completion)
            }
        } else {
            DebugLog.info("SpatialDock","pinnedHereOwnFocus pid=\(target.pid) confirmed=false elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime-started)*1000))")
            completion(unable)
        }
    }

    /// Choose one exact focus sequence. Only an unconfirmed operation can
    /// receive a bounded recovery; never issue unconditional activation/raise.
    private func focusPinnedExactWindow(_ handle: AXUIElement, windowID: CGWindowID,
                                        app: NSRunningApplication, token: UInt64,
                                        allowNativeRecovery: Bool,
                                        shouldProceed: () -> Bool) -> Bool {
        let started = ProcessInfo.processInfo.systemUptime
        let deadline = started + SpatialDockPinnedMotionPolicy.exactFocusBudget
        // Finder X's own pinned windows are focused natively by `focusOwnPinnedWindow`.
        guard app.processIdentifier != getpid(), isInteractionCurrent(token), shouldProceed() else { return false }
        let axApp = DockWindowActionExecutor.makeAXApp(app.processIdentifier)
        var selectedCode: Int32?, frontmostCode: Int32?, raiseCode: Int32?
        var selectMs = 0, frontmostMs = 0, raiseMs = 0, nativeMs = 0, polls = 0
        var nativeAccepted: Bool?
        func timedAX(_ body: () -> AXError) -> (Int32, Int) {
            let began = ProcessInfo.processInfo.systemUptime
            let status = body()
            return (status.rawValue, Int((ProcessInfo.processInfo.systemUptime-began)*1000))
        }
        func requestNativeActivation() {
            let began = ProcessInfo.processInfo.systemUptime
            nativeAccepted = app.activate(options:[])
            nativeMs += Int((ProcessInfo.processInfo.systemUptime-began)*1000)
        }
        func prepare(_ element: AXUIElement) -> Bool {
            guard isInteractionCurrent(token),
                  let timeout = SpatialDockPinnedMotionPolicy.axTimeout(remaining:deadline-ProcessInfo.processInfo.systemUptime) else { return false }
            return AXUIElementSetMessagingTimeout(element,timeout) == .success
        }
        func active() -> Bool {
            app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
        }
        func exactFocused() -> Bool {
            polls += 1
            guard active(),prepare(axApp) else { return false }
            var current: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp,kAXFocusedWindowAttribute as CFString,&current) == .success,
                  let current,CFGetTypeID(current)==AXUIElementGetTypeID() else { return false }
            let reference = current as! AXUIElement
            var owner: pid_t = 0
            guard prepare(reference), AXUIElementGetPid(reference,&owner) == .success,owner == app.processIdentifier else { return false }
            // Some Electron providers vend a fresh reference to the same
            // window. The exact stable ID/owner, not only CFEqual, confirms it.
            let id = SpatialDockAXWindowID.read(reference)
            return SpatialDockPinnedMotionPolicy.matchesFocusedWindow(expectedPID:app.processIdentifier,
                expectedID:windowID,observedPID:owner,observedID:id,sameReference:CFEqual(reference,handle))
        }
        func mutationAllowed() -> Bool {
            guard ProcessInfo.processInfo.systemUptime < deadline,isInteractionCurrent(token),shouldProceed() else { return false }
            return ProcessInfo.processInfo.systemUptime < deadline && isInteractionCurrent(token)
        }
        let plan = SpatialDockPinnedMotionPolicy.exactFocusPlan(active:active(),focused:exactFocused())
        var stage = "initial"
        func report(_ confirmed: Bool) -> Bool {
            DebugLog.info("SpatialDock", "pinnedHereExactFocus pid=\(app.processIdentifier) plan=\(plan) confirmed=\(confirmed) stage=\(stage) elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime-started)*1000)) selectCode=\(selectedCode.map(String.init) ?? "-") selectMs=\(selectMs) frontmostCode=\(frontmostCode.map(String.init) ?? "-") frontmostMs=\(frontmostMs) raiseCode=\(raiseCode.map(String.init) ?? "-") raiseMs=\(raiseMs) nativeAccepted=\(nativeAccepted.map(String.init) ?? "-") nativeMs=\(nativeMs) polls=\(polls)")
            return confirmed
        }
        var raised = false
        var nativeRecoveryIssued = false
        switch plan {
        case .alreadyFocused:
            return report(shouldProceed())
        case .raiseOnly:
            stage = "raise"
            guard mutationAllowed(),prepare(handle) else { return report(false) }
            (raiseCode,raiseMs) = timedAX { AXUIElementPerformAction(handle,kAXRaiseAction as CFString) }
            raised = true
        case .selectThenActivate:
            stage = "selectMain"
            guard mutationAllowed(),prepare(handle) else { return report(false) }
            (selectedCode,selectMs) = timedAX { AXUIElementSetAttributeValue(handle,kAXMainAttribute as CFString,kCFBooleanTrue) }
            if exactFocused() { return report(shouldProceed()) }
            if app.isHidden {
                stage = "unhide"
                guard mutationAllowed() else { return report(false) }
                _ = app.unhide()
                if exactFocused() { return report(shouldProceed()) }
            }
            if !active() {
                stage = "frontmost"
                guard mutationAllowed(),prepare(axApp) else { return report(false) }
                (frontmostCode,frontmostMs) = timedAX { AXUIElementSetAttributeValue(axApp,kAXFrontmostAttribute as CFString,kCFBooleanTrue) }
                if frontmostCode != AXError.success.rawValue,!active(),allowNativeRecovery,mutationAllowed() {
                    stage = "nativeRecovery"
                    nativeRecoveryIssued = true
                    requestNativeActivation()
                    DebugLog.info("SpatialDock","pinnedHereExactNativeRecovery pid=\(app.processIdentifier) reason=axFrontmostRejected")
                }
            }
        }
        let recoveryStarted = ProcessInfo.processInfo.systemUptime
        while ProcessInfo.processInfo.systemUptime < deadline {
            guard isInteractionCurrent(token) else { return report(false) }
            if exactFocused() { return report(shouldProceed()) }
            let elapsed = ProcessInfo.processInfo.systemUptime-recoveryStarted
            if plan == .selectThenActivate,active(),!raised,elapsed >= 0.075 {
                stage = "raiseRecovery"
                guard mutationAllowed(),prepare(handle) else { return report(false) }
                raised = true
                (raiseCode,raiseMs) = timedAX { AXUIElementPerformAction(handle,kAXRaiseAction as CFString) }
                DebugLog.info("SpatialDock","pinnedHereExactRaiseRecovery pid=\(app.processIdentifier)")
            } else if plan == .selectThenActivate,!active(),allowNativeRecovery,!nativeRecoveryIssued,elapsed >= 0.18 {
                stage = "nativeRecovery"
                guard mutationAllowed() else { return report(false) }
                nativeRecoveryIssued = true
                requestNativeActivation()
                DebugLog.info("SpatialDock","pinnedHereExactNativeRecovery pid=\(app.processIdentifier) reason=axActivationUnconfirmed")
            }
            let remaining = deadline-ProcessInfo.processInfo.systemUptime
            if remaining > 0 { usleep(useconds_t(min(remaining,0.015)*1_000_000)) }
        }
        return report(false)
    }

    /// Only after successful relocation: AX may now expose the exact
    /// window. The caller separately verifies any singleton activation.
    private func exactLocalPinnedHandle(_ window: SpatialDockWindow, token: UInt64) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.55
        let read=Self.readPinnedAXWindows(app:DockWindowActionExecutor.makeAXApp(window.pid),deadline:deadline)
        guard !read.truncated,let handles=read.handles else { return nil }
        var matched: AXUIElement?
        for handle in handles {
            guard isInteractionCurrent(token),Self.preparePinnedAX(handle,deadline:deadline) else { return nil }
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

// MARK: - Unified Spatial Dock repeat-click toggle

/// Decision table for a normal left click on a unified-mode application tile.
/// Pure so the three-click cycle can be verified without live windows.
enum SpatialDockUnifiedTogglePolicy {
    enum Action: Equatable, Sendable { case proceed, restore, minimize, hide }

    struct Input: Equatable, Sendable {
        var enabled: Bool
        var excluded: Bool
        var behavior: DockClickBehavior
        /// Windows this feature minimized earlier and that are still minimized.
        var hasRecordedMinimizedWindows: Bool
        var hidden: Bool
        /// Frontmost application captured at click time.
        var frontmost: Bool
        var hasVisibleWindowsOnCurrentSpace: Bool
        var isFinder: Bool
    }

    static func action(_ input: Input) -> Action {
        guard input.enabled, !input.excluded else { return .proceed }
        // Only windows this feature minimized are restored; manually minimized
        // windows never enter the record.
        if input.hasRecordedMinimizedWindows { return .restore }
        // Hidden, background, or windows living on another Space: this click
        // shows/focuses/migrates through the existing open flow.
        if input.hidden || !input.frontmost || !input.hasVisibleWindowsOnCurrentSpace { return .proceed }
        // Finder cannot be hidden; fall back to minimizing its current windows.
        if input.behavior == .hideApplication && !input.isFinder { return .hide }
        return .minimize
    }

    static func isFinder(bundleIdentifier: String?) -> Bool {
        bundleIdentifier?.lowercased() == "com.apple.finder"
    }
}

enum SpatialDockUnifiedToggleOutcome: Equatable, Sendable {
    /// Minimized, hid or restored. The click is finished; never open again.
    case consumed
    /// Not a toggle click. Continue with the existing open/focus/migration.
    case proceed
}

/// Ledgers for the unified repeat-click toggle. External AX handles are only
/// touched on the window index's serial queue; own window numbers only on main.
enum SpatialDockUnifiedToggleStorage {
    struct ExternalRecord {
        let handle: AXUIElement
        let acceptedAt: TimeInterval
        var confirmed: Bool
    }
    struct ExternalLedger {
        let identity: SpatialDockProcessIdentity
        var windows: [CGWindowID: ExternalRecord]
    }
    struct OwnRecord {
        let acceptedAt: TimeInterval
        var confirmed: Bool
    }
    nonisolated(unsafe) static var external: [pid_t: ExternalLedger] = [:]
    @MainActor static var own: [Int: OwnRecord] = [:]
}

extension SpatialDockWindowIndex {
    /// Normal left click on a unified application tile. Evaluates the repeat
    /// click behavior and either consumes the click (minimize/hide/restore) or
    /// asks the caller to continue with the ordinary open flow.
    func performUnifiedClickToggle(pid: pid_t, identity: SpatialDockProcessIdentity, display: CGDirectDisplayID,
                                   displays: [SpatialDockDisplay], behavior: DockClickBehavior, fallbackToHide: Bool,
                                   frontmostAtClick: Bool, hiddenAtClick: Bool, token: UInt64,
                                   completion: @escaping @MainActor @Sendable (SpatialDockUnifiedToggleOutcome) -> Void) {
        if pid == getpid() {
            // Finder X's own windows: native AppKit only, always on main.
            DispatchQueue.main.async { [self] in
                MainActor.assumeIsolated {
                    completion(self.unifiedOwnToggleNow(behavior: behavior, fallbackToHide: fallbackToHide,
                                                        frontmostAtClick: frontmostAtClick, hiddenAtClick: hiddenAtClick,
                                                        token: token))
                }
            }
            return
        }
        queue.async { [self] in
            let outcome = unifiedExternalToggleNow(pid: pid, identity: identity, display: display, displays: displays,
                                                   behavior: behavior, fallbackToHide: fallbackToHide,
                                                   frontmostAtClick: frontmostAtClick, hiddenAtClick: hiddenAtClick, token: token)
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    private func unifiedExternalToggleNow(pid: pid_t, identity: SpatialDockProcessIdentity, display: CGDirectDisplayID,
                                          displays: [SpatialDockDisplay], behavior: DockClickBehavior, fallbackToHide: Bool,
                                          frontmostAtClick: Bool, hiddenAtClick: Bool, token: UInt64) -> SpatialDockUnifiedToggleOutcome {
        guard pid != getpid(), isInteractionCurrent(token),
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              SpatialDockProcessIdentity.read(app) == identity else { return .proceed }
        let now = ProcessInfo.processInfo.systemUptime

        // Reconcile: keep only windows that are still minimized.
        var recorded: [CGWindowID: SpatialDockUnifiedToggleStorage.ExternalRecord] = [:]
        if let ledger = SpatialDockUnifiedToggleStorage.external[pid] {
            if ledger.identity == identity {
                for (id, record) in ledger.windows {
                    var entry = record
                    switch DockWindowActionExecutor.minimizedState(record.handle) {
                    case .minimized:
                        entry.confirmed = true; recorded[id] = entry
                    case .visible:
                        if !entry.confirmed, now - entry.acceptedAt < 0.9 { recorded[id] = entry }
                    case .unavailable:
                        if entry.confirmed { recorded[id] = entry }
                    case .gone:
                        continue
                    }
                }
            }
            if recorded.isEmpty { SpatialDockUnifiedToggleStorage.external.removeValue(forKey: pid) }
            else { SpatialDockUnifiedToggleStorage.external[pid] = .init(identity: identity, windows: recorded) }
        }
        // Windows parked by the scoped rail's repeat click are also ours.
        let parkedOwned = parked.filter { $0.value.window.pid == pid && $0.value.identity == identity &&
            DockWindowActionExecutor.minimizedState($0.value.handle) == .minimized }

        let hidden = hiddenAtClick || app.isHidden
        let frontmost = frontmostAtClick && !hidden
        var visible: [SpatialDockWindow] = []
        if recorded.isEmpty && parkedOwned.isEmpty && frontmost {
            visible = unifiedCurrentSpaceWindows(pid: pid, display: display, displays: displays)
        }
        let action = SpatialDockUnifiedTogglePolicy.action(.init(
            enabled: true, excluded: false, behavior: behavior,
            hasRecordedMinimizedWindows: !recorded.isEmpty || !parkedOwned.isEmpty,
            hidden: hidden, frontmost: frontmost,
            hasVisibleWindowsOnCurrentSpace: !visible.isEmpty,
            isFinder: SpatialDockUnifiedTogglePolicy.isFinder(bundleIdentifier: app.bundleIdentifier)))
        DebugLog.info("SpatialDock", "unifiedToggle pid=\(pid) action=\(action) recorded=\(recorded.count) parked=\(parkedOwned.count) frontmost=\(frontmost) hidden=\(hidden) visible=\(visible.count)")
        guard action != .proceed else { return .proceed }
        guard AXIsProcessTrusted() || action == .hide else { return .proceed }

        switch action {
        case .proceed:
            return .proceed
        case .restore:
            if app.isHidden { _ = app.unhide() }
            var restored: AXUIElement?
            for (_, record) in recorded where isInteractionCurrent(token) {
                if AXUIElementSetAttributeValue(record.handle, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success {
                    restored = restored ?? record.handle
                }
            }
            for (id, entry) in parkedOwned where isInteractionCurrent(token) {
                if AXUIElementSetAttributeValue(entry.handle, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success {
                    parked.removeValue(forKey: id)
                    restored = restored ?? entry.handle
                }
            }
            SpatialDockUnifiedToggleStorage.external.removeValue(forKey: pid)
            guard let restored else { return .proceed }
            _ = focusWindow(restored, app: app, token: token)
            if !app.isActive { _ = app.activate(options: []) }
            return .consumed
        case .hide:
            guard DockNativeWindowPolicy.permitsHide(bundleIdentifier: app.bundleIdentifier, explicitlyRequested: true,
                                                    fallbackEnabled: false, allEligibleUnsupported: false),
                  isInteractionCurrent(token) else { return .proceed }
            return app.hide() ? .consumed : .proceed
        case .minimize:
            return unifiedExternalMinimize(app: app, identity: identity, visible: visible,
                                           fallbackToHide: fallbackToHide, token: token)
        }
    }

    /// On-screen standard windows of this pid that belong to the clicked
    /// display's current Space.
    private func unifiedCurrentSpaceWindows(pid: pid_t, display: CGDirectDisplayID, displays: [SpatialDockDisplay]) -> [SpatialDockWindow] {
        guard let live = Self.currentWindows(regularPIDs: [pid]) else { return [] }
        let scope = SpatialDockSpaceScope.membership(displays: displays, pids: [pid])
        let assigned = scope?.assignedIDs(pid: pid, display: display)
        return live.filter { window in
            if let assigned { return assigned.contains(window.id) }
            guard window.scopeSpaceID == nil else { return false }
            return SpatialDockPolicy.owner(of: window.bounds, displays: displays, previous: display) == display
        }
    }

    private func unifiedExternalMinimize(app: NSRunningApplication, identity: SpatialDockProcessIdentity,
                                         visible: [SpatialDockWindow],
                                         fallbackToHide: Bool, token: UInt64) -> SpatialDockUnifiedToggleOutcome {
        let pid = app.processIdentifier
        guard pid != getpid(), isInteractionCurrent(token), !visible.isEmpty else { return .proceed }
        let axApp = DockWindowActionExecutor.makeAXApp(pid)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.85
        var handles = DockWindowActionExecutor.windows(of: axApp) ?? []
        if handles.isEmpty {
            let references = SpatialDockMenuAXReferences(app: axApp, pid: pid, deadline: deadline)
            handles = Self.menuWindowHandles(app: axApp, references: references, deadline: deadline)
        }
        // Electron apps may not expose AXFocusedWindow; it only affects order.
        var focusedValue: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedValue)
        let focusedHandle: AXUIElement? = focusedValue.flatMap {
            CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil
        }

        var matches: [CGWindowID: [AXUIElement]] = [:]
        var standardVisible: [AXUIElement] = []
        for handle in handles {
            guard isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline else { break }
            AXUIElementSetMessagingTimeout(handle, 0.12)
            var ownerPID: pid_t = 0
            guard AXUIElementGetPid(handle, &ownerPID) == .success, ownerPID == pid,
                  DockWindowActionExecutor.isStandard(handle),
                  DockWindowActionExecutor.minimizedState(handle) == .visible else { continue }
            var full: CFTypeRef?
            if AXUIElementCopyAttributeValue(handle, "AXFullScreen" as CFString, &full) == .success,
               (full as? NSNumber)?.boolValue == true { continue }
            standardVisible.append(handle)
            let bridged = SpatialDockAXWindowID.read(handle)
            let frame = bridged == nil ? DockWindowActionExecutor.frame(of: handle) : nil
            guard let match = SpatialDockPolicy.windowMatch(id: bridged, frame: frame, candidates: visible) else { continue }
            matches[match.id, default: []].append(handle)
        }
        var targets: [(CGWindowID, AXUIElement)] = matches.compactMap { id, list in list.count == 1 ? (id, list[0]) : nil }
        // Frontmost app with visible current-Space windows, but AX could not be
        // matched by ID or geometry (Electron/custom windows): accept the
        // visible standard AX windows that are not provably on another Space.
        if targets.isEmpty, app.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
            let knownOther = Set((Self.currentWindows(regularPIDs: [pid]) ?? []).map(\.id)).subtracting(visible.map(\.id))
            let loose = standardVisible.filter { handle in
                if let id = SpatialDockAXWindowID.read(handle), knownOther.contains(id) { return false }
                return true
            }
            if !loose.isEmpty, loose.count == visible.count {
                targets = loose.enumerated().map { index, handle in
                    (SpatialDockAXWindowID.read(handle) ?? visible[index].id, handle)
                }
            }
            DebugLog.info("SpatialDock", "unifiedToggleLooseMatch pid=\(pid) loose=\(loose.count) visible=\(visible.count)")
        }
        guard !targets.isEmpty else { return .proceed }
        if let focusedHandle {
            targets.sort { !CFEqual($0.1, focusedHandle) && CFEqual($1.1, focusedHandle) }
        }

        var accepted: [CGWindowID: SpatialDockUnifiedToggleStorage.ExternalRecord] = [:]
        var unsupported = 0
        for (id, handle) in targets {
            guard isInteractionCurrent(token), ProcessInfo.processInfo.systemUptime < deadline + 0.4 else { break }
            var settable = DarwinBoolean(false)
            let capability = AXUIElementIsAttributeSettable(handle, kAXMinimizedAttribute as CFString, &settable)
            if (capability == .success && !settable.boolValue) || capability == .attributeUnsupported || capability == .notImplemented {
                unsupported += 1; continue
            }
            guard capability == .success, settable.boolValue,
                  AXUIElementSetAttributeValue(handle, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success else { continue }
            let stamp = ProcessInfo.processInfo.systemUptime
            accepted[id] = .init(handle: handle, acceptedAt: stamp, confirmed: false)
        }
        if !accepted.isEmpty {
            let confirmationDeadline = ProcessInfo.processInfo.systemUptime + 0.55
            repeat {
                for (id, record) in accepted where !record.confirmed {
                    if DockWindowActionExecutor.minimizedState(record.handle) == .minimized {
                        var updated = record; updated.confirmed = true; accepted[id] = updated
                    }
                }
                if accepted.values.allSatisfy(\.confirmed) { break }
                usleep(35_000)
            } while ProcessInfo.processInfo.systemUptime < confirmationDeadline
            var ledger = SpatialDockUnifiedToggleStorage.external[pid].flatMap { $0.identity == identity ? $0.windows : nil } ?? [:]
            for (id, record) in accepted { ledger[id] = record }
            SpatialDockUnifiedToggleStorage.external[pid] = .init(identity: identity, windows: ledger)
            DebugLog.info("SpatialDock", "unifiedToggleMinimize pid=\(pid) accepted=\(accepted.count) confirmed=\(accepted.values.filter(\.confirmed).count)")
            return .consumed
        }
        if unsupported > 0, unsupported == targets.count, fallbackToHide,
           DockNativeWindowPolicy.permitsHide(bundleIdentifier: app.bundleIdentifier, explicitlyRequested: false,
                                              fallbackEnabled: true, allEligibleUnsupported: true),
           isInteractionCurrent(token) {
            return app.hide() ? .consumed : .proceed
        }
        return .proceed
    }

    @MainActor
    private func unifiedOwnToggleNow(behavior: DockClickBehavior, fallbackToHide: Bool,
                                     frontmostAtClick: Bool, hiddenAtClick: Bool, token: UInt64) -> SpatialDockUnifiedToggleOutcome {
        guard isInteractionCurrent(token) else { return .proceed }
        let now = ProcessInfo.processInfo.systemUptime
        var recorded: [Int: SpatialDockUnifiedToggleStorage.OwnRecord] = [:]
        for (number, record) in SpatialDockUnifiedToggleStorage.own {
            var entry = record
            switch DockWindowActionExecutor.ownWindowState(number) {
            case .minimized: entry.confirmed = true; recorded[number] = entry
            case .visible: if !entry.confirmed, now - entry.acceptedAt < 0.9 { recorded[number] = entry }
            case .gone, .unavailable: continue
            }
        }
        SpatialDockUnifiedToggleStorage.own = recorded
        let hidden = hiddenAtClick || NSApp.isHidden
        let frontmost = (frontmostAtClick || NSApp.isActive) && !hidden
        let manageable = NSApp.windows.filter { DockWindowActionExecutor.isManageableOwnWindow($0) && $0.windowNumber > 0 }
        let visible = manageable.filter {
            $0.isVisible && !$0.isMiniaturized && !$0.styleMask.contains(.fullScreen) && $0.isOnActiveSpace
        }
        let action = SpatialDockUnifiedTogglePolicy.action(.init(
            enabled: true, excluded: false, behavior: behavior, hasRecordedMinimizedWindows: !recorded.isEmpty,
            hidden: hidden, frontmost: frontmost, hasVisibleWindowsOnCurrentSpace: !visible.isEmpty, isFinder: false))
        DebugLog.info("SpatialDock", "unifiedToggleOwn action=\(action) recorded=\(recorded.count) frontmost=\(frontmost) hidden=\(hidden) visible=\(visible.count)")
        switch action {
        case .proceed:
            return .proceed
        case .restore:
            if NSApp.isHidden { NSApp.unhide(nil) }
            var restored: [NSWindow] = []
            for number in recorded.keys.sorted() {
                guard let window = NSApp.windows.first(where: { $0.windowNumber == number }) else { continue }
                if window.isMiniaturized { window.deminiaturize(nil) }
                restored.append(window)
            }
            SpatialDockUnifiedToggleStorage.own.removeAll()
            guard !restored.isEmpty else { return .proceed }
            NSApp.activate(ignoringOtherApps: true)
            (restored.first(where: { $0.canBecomeKey }) ?? restored[0]).makeKeyAndOrderFront(nil)
            return .consumed
        case .hide:
            NSApp.hide(nil)
            return .consumed
        case .minimize:
            let capable = visible.filter { $0.styleMask.contains(.miniaturizable) }
            if capable.isEmpty {
                if fallbackToHide, !visible.isEmpty { NSApp.hide(nil); return .consumed }
                return .proceed
            }
            let key = NSApp.keyWindow
            for window in capable.sorted(by: { $0 !== key && $1 === key }) {
                let number = window.windowNumber
                window.miniaturize(nil)
                SpatialDockUnifiedToggleStorage.own[number] = .init(acceptedAt: ProcessInfo.processInfo.systemUptime,
                                                                    confirmed: window.isMiniaturized)
            }
            return .consumed
        }
    }
}
