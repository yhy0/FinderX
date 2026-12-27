import AppKit
#if FINDERX_NATIVE_ACTIVITYKIT
import ActivityKit
#endif

struct NativeIslandProgressSnapshot: Equatable {
    let symbol: String
    let percent: Int?
    let canCancel: Bool

    init(symbol: String, fraction: Double?, canCancel: Bool) {
        // Only a generic icon and normalized percentage cross the process
        // boundary. Never put a file name or path in Live Activity attributes.
        self.symbol = symbol == "doc.zipper" ? symbol : "arrow.up.arrow.down.circle.fill"
        self.percent = fraction.flatMap { $0.isFinite ? Int((min(1,max(0,$0))*100).rounded()) : nil }
        self.canCancel = canCancel
    }
}

@MainActor
protocol NativeIslandProgressDriver: AnyObject {
    var isAvailable: Bool { get }
    var hasPendingCleanup: Bool { get }
    func start(token: String, snapshot: NativeIslandProgressSnapshot,
               lost: @escaping () -> Void) -> Bool
    func update(_ snapshot: NativeIslandProgressSnapshot)
    func end()
    func recoverOrphans()
    func finishForTermination() async
}

/// A session is attempted at most once. A denial, missing widget, dismissal
/// or SDK error cannot turn a 10 Hz transfer into a retry storm.
@MainActor
final class NativeIslandProgressCoordinator {
    private let driver: (any NativeIslandProgressDriver)?
    private let eligible: (Bool) -> Bool
    private var attemptedIDs: Set<String> = []
    private var attemptOrder: [String] = []
    private(set) var activeID: String?
    private var token: String?

    init(driver: (any NativeIslandProgressDriver)? = nil, eligible: ((Bool) -> Bool)? = nil) {
        self.driver = driver ?? Self.makeDriver()
        self.eligible = eligible ?? { notched in
            IslandPresentationPolicy.supportsNativeIsland(model: IslandPresentationPolicy.hardwareModel)
                && notched && NSApp?.isActive == true
        }
    }

    var hasPendingCleanup: Bool { driver?.hasPendingCleanup == true }

    func present(id: String, symbol: String, fraction: Double?, canCancel: Bool,
                 onNativeDisplay: Bool, onLost: @escaping (String) -> Void) -> Bool {
        let snapshot = NativeIslandProgressSnapshot(symbol: symbol, fraction: fraction, canCancel: canCancel)
        if activeID == id {
            // Existing sessions may update while Finder X is backgrounded.
            // The driver's authorization/state streams revoke ownership.
            driver?.update(snapshot)
            return true
        }
        if activeID != nil { end() }
        guard attemptedIDs.insert(id).inserted else { return false }
        attemptOrder.append(id)
        if attemptOrder.count > 256 {
            attemptedIDs.remove(attemptOrder.removeFirst())
        }
        guard eligible(onNativeDisplay), let driver, driver.isAvailable else { return false }
        let newToken = UUID().uuidString
        guard driver.start(token: newToken, snapshot: snapshot, lost: { [weak self] in
            guard let self, self.token == newToken, self.activeID == id else { return }
            self.activeID = nil
            self.token = nil
            self.driver?.end()
            onLost(id)
        }) else { return false }
        token = newToken
        activeID = id
        return true
    }

    func updateIfActive(id: String, symbol: String, fraction: Double?, canCancel: Bool) {
        guard id == activeID else { return }
        driver?.update(.init(symbol: symbol, fraction: fraction, canCancel: canCancel))
    }

    func matches(token: String) -> Bool { self.token == token && activeID != nil }
    func end() {
        if activeID != nil { driver?.end() }
        activeID = nil
        token = nil
    }
    func recoverOrphans() { driver?.recoverOrphans() }
    func finishForTermination() async { end(); await driver?.finishForTermination() }

    private static func makeDriver() -> (any NativeIslandProgressDriver)? {
        #if FINDERX_NATIVE_ACTIVITYKIT
        if #available(macOS 27.3, *) { return ActivityKitIslandProgressDriver() }
        #endif
        return nil
    }
}

#if FINDERX_NATIVE_ACTIVITYKIT
@available(macOS 27.3, *)
@MainActor
private final class ActivityKitIslandProgressDriver: NativeIslandProgressDriver {
    typealias Native = Activity<FinderXNativeProgressAttributes>
    typealias State = FinderXNativeProgressAttributes.ContentState
    private var activity: Native?
    private var stateTask: Task<Void, Never>?
    private var authorizationTask: Task<Void, Never>?
    private var updateTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var pending: NativeIslandProgressSnapshot?

    private var extensionInstalled: Bool {
        guard let plugins = Bundle.main.builtInPlugInsURL, let hostID = Bundle.main.bundleIdentifier else { return false }
        let url = plugins.appendingPathComponent("FinderXLiveActivity.appex")
        return Bundle(url: url)?.bundleIdentifier == hostID + ".LiveActivity"
    }

    var isAvailable: Bool { extensionInstalled && ActivityAuthorizationInfo().areActivitiesEnabled }
    var hasPendingCleanup: Bool { activity != nil || cleanupTask != nil }

    private func content(_ snapshot: NativeIslandProgressSnapshot) -> ActivityContent<State> {
        ActivityContent(state: State(percent: snapshot.percent, canCancel: snapshot.canCancel),
                        staleDate: Date().addingTimeInterval(120))
    }

    func start(token: String, snapshot: NativeIslandProgressSnapshot, lost: @escaping () -> Void) -> Bool {
        guard activity == nil, cleanupTask == nil, isAvailable else { return false }
        do {
            let a = try Native.request(attributes: .init(token: token, symbol: snapshot.symbol),
                                       content: content(snapshot), pushType: nil)
            guard a.activityState == .active else {
                cleanupTask = Task { [weak self] in
                    await a.end(nil, dismissalPolicy: .immediate)
                    self?.cleanupTask = nil
                }
                return false
            }
            activity = a
            stateTask = Task { [weak self] in
                for await state in a.activityStateUpdates {
                    guard !Task.isCancelled, self?.activity?.id == a.id else { return }
                    if state == .ended || state == .dismissed || state == .stale { lost(); return }
                }
            }
            authorizationTask = Task { [weak self] in
                for await enabled in ActivityAuthorizationInfo().activityEnablementUpdates {
                    guard !Task.isCancelled, self?.activity?.id == a.id else { return }
                    if !enabled { lost(); return }
                }
            }
            return true
        } catch {
            // Failure is expected on background-only operations or if the
            // extension is not registered. Don't log attributes/user data.
            DebugLog.info("HUD", "Native Live Activity unavailable: \(String(describing: type(of: error)))")
            return false
        }
    }

    func update(_ snapshot: NativeIslandProgressSnapshot) {
        guard let activity else { return }
        pending = snapshot
        guard updateTask == nil else { return }
        updateTask = Task { [weak self] in
            // Coalesce arbitrary transfer delivery rate to at most 1 Hz.
            while let self, !Task.isCancelled, self.activity?.id == activity.id {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, self.activity?.id == activity.id else { return }
                guard let next = self.pending else { self.updateTask = nil; return }
                self.pending = nil
                // Refresh staleness even for unchanged percentages on long operations.
                await activity.update(self.content(next))
                if self.pending == nil { self.updateTask = nil; return }
            }
        }
    }

    func end() {
        guard let a = activity else { return }
        activity = nil
        stateTask?.cancel(); stateTask = nil
        authorizationTask?.cancel(); authorizationTask = nil
        let outstanding = updateTask
        updateTask?.cancel(); updateTask = nil
        pending = nil
        cleanupTask = Task { [weak self] in
            await outstanding?.value
            await a.end(nil, dismissalPolicy: .immediate)
            self?.cleanupTask = nil
        }
    }

    func recoverOrphans() {
        guard activity == nil, cleanupTask == nil else { return }
        let old = Native.activities
        guard !old.isEmpty else { return }
        cleanupTask = Task { [weak self] in
            for a in old { await a.end(nil, dismissalPolicy: .immediate) }
            self?.cleanupTask = nil
        }
    }

    func finishForTermination() async {
        end()
        await cleanupTask?.value
    }
}
#endif
