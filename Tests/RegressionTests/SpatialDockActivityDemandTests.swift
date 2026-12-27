import Foundation
import XCTest
@testable import FinderX

final class SpatialDockActivityDemandTests: XCTestCase {
    /// Mirrors the production defaults-scoped notification and calls the exact
    /// reload/demand/provider path used by the Dock controller.
    @MainActor
    private final class Driver {
        let store: SpatialDockActivityStore
        let provider: SpatialDockSystemActivityProvider
        private(set) var preferences: SpatialDockActivityPreferences
        private(set) var reconfigurations = 0
        private(set) var visible: [SpatialDockActivitySnapshot] = []

        init(store: SpatialDockActivityStore, provider: SpatialDockSystemActivityProvider) {
            self.store = store
            self.provider = provider
            preferences = store.load()
            provider.onChange = { [weak self] in self?.visible = $0 }
            provider.start(demand: SpatialDockActivitySourceDemand(preferences))
        }

        func reload() {
            guard let demand = store.reloadSourceDemand(preferences: &preferences) else { return }
            reconfigurations += 1
            provider.start(demand: demand)
        }

        func observe() -> NSObjectProtocol {
            NotificationCenter.default.addObserver(forName: SpatialDockActivityStore.didChange,
                                                   object: store.defaults, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        }
    }

    @MainActor
    private final class PressureFixture {
        let token = UUID()
        private(set) var demand = false
        private(set) var transitions: [Bool] = []
        private(set) var subscribeCount = 0
        private(set) var unsubscribeCount = 0
        var handler: ((SystemPressureSample) -> Void)?

        var source: SpatialDockSystemActivityProvider.PressureSource {
            .init(subscribe: { [unowned self] includeResourceUsage, callback in
                subscribeCount += 1
                demand = includeResourceUsage
                handler = callback
                return token
            }, setResourceUsage: { [unowned self] id, enabled in
                XCTAssertEqual(id, token)
                guard demand != enabled else { return }
                demand = enabled
                transitions.append(enabled)
            }, unsubscribe: { [unowned self] id in
                XCTAssertEqual(id, token)
                unsubscribeCount += 1
                handler = nil
            })
        }

        func tick(cpu: Double = 23) {
            // Emulate the native pressure sampler's demand gate: no memory/GPU
            // measurement for the resident, non-visible pressure consumer.
            handler?(.init(cpuPercent: cpu, memoryPressure: .normal, thermalState: .nominal,
                           memoryPercent: demand ? 54 : nil, gpuPercent: demand ? 17 : nil))
        }
    }

    @MainActor
    func testPersistedPressurePinTransitionsDriveExistingProviderAndRecover() throws {
        let name = "FinderXTests.DockActivityDemand.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SpatialDockActivityStore(defaults: defaults)
        var next = SpatialDockActivityPreferences()
        next.hidden = Set(SpatialDockActivityKind.allCases).subtracting([.music, .pressure])
        XCTAssertTrue(next.pin(.music))
        store.save(next)

        let fixture = PressureFixture()
        let provider = SpatialDockSystemActivityProvider(pressureSource: fixture.source)
        let driver = Driver(store: store, provider: provider)
        let observer = driver.observe()
        defer {
            NotificationCenter.default.removeObserver(observer)
            provider.stop()
        }

        fixture.tick()
        XCTAssertTrue(driver.visible.isEmpty)
        XCTAssertFalse(fixture.demand)
        XCTAssertEqual(fixture.subscribeCount, 1)

        XCTAssertTrue(next.pin(.pressure))
        store.save(next)  // Same notification as the real Dock menu / Settings picker.
        XCTAssertEqual(driver.reconfigurations, 1)
        XCTAssertTrue(fixture.demand)
        fixture.tick()
        XCTAssertEqual(driver.visible.first?.resourceUsage?.values, [23, 54, 17])
        XCTAssertFalse(driver.visible.first?.active ?? true)

        next.move(.pressure, before: .music)
        store.save(next)
        XCTAssertEqual(driver.reconfigurations, 1, "Reordering is not a sampler transition")
        XCTAssertEqual(driver.preferences.order.first, .pressure)

        next.unpin(.pressure)
        store.save(next)
        XCTAssertEqual(driver.reconfigurations, 2)
        XCTAssertFalse(fixture.demand)
        fixture.tick()
        XCTAssertTrue(driver.visible.isEmpty)

        XCTAssertTrue(next.pin(.pressure))
        store.save(next)
        fixture.tick(cpu: 42)
        XCTAssertEqual(driver.reconfigurations, 3)
        XCTAssertEqual(driver.visible.first?.resourceUsage?.values, [42, 54, 17])
        XCTAssertEqual(fixture.transitions, [true, false, true])
        XCTAssertEqual(fixture.subscribeCount, 1, "Pinning must reuse the lightweight subscription")
        XCTAssertEqual(fixture.unsubscribeCount, 0)
    }

    @MainActor
    func testReloadReconcilesMusicAndCalendarPinChangesButNotVisualOrder() throws {
        let name = "FinderXTests.DockActivityDemand.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SpatialDockActivityStore(defaults: defaults)
        var previous = store.load()
        var next = previous
        XCTAssertTrue(next.pin(.music))
        store.save(next)
        XCTAssertEqual(store.reloadSourceDemand(preferences: &previous)?.keepsMusicPaused, true)

        XCTAssertTrue(next.pin(.calendar))
        store.save(next)
        XCTAssertEqual(store.reloadSourceDemand(preferences: &previous)?.liveCalendar, true)
        next.pinned.reverse()
        store.save(next)
        XCTAssertNil(store.reloadSourceDemand(preferences: &previous))
        XCTAssertEqual(previous.pinned, next.pinned)

        next.unpin(.calendar)
        store.save(next)
        XCTAssertEqual(store.reloadSourceDemand(preferences: &previous)?.liveCalendar, false)
        next.hide(.music)
        store.save(next)
        let demand = try XCTUnwrap(store.reloadSourceDemand(preferences: &previous))
        XCTAssertFalse(demand.keepsMusicPaused)
        XCTAssertFalse(demand.enabled.contains(.music))
    }

    /// Uses a real shared lightweight sampler on an isolated preference suite.
    /// This opt-in fixture never enables a dashboard or changes the user's fan mode.
    @MainActor
    func testLivePersistedPressurePinGetsRealUsageWithoutDashboard() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_RESOURCE_SUBSCRIPTION_LIVE"] == "1",
              AppStorage.fanControlModeRaw == FanControlMode.auto.rawValue else {
            throw XCTSkip("Opt-in shared sampler with saved fan mode Auto")
        }
        let service = SystemMonitorService.shared
        guard service.latest == nil else { throw XCTSkip("Requires no dashboard subscriber") }
        let name = "FinderXTests.DockActivityDemand.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SpatialDockActivityStore(defaults: defaults)
        var preferences = SpatialDockActivityPreferences()
        preferences.hidden = Set(SpatialDockActivityKind.allCases).subtracting([.pressure])
        store.save(preferences)
        let provider = SpatialDockSystemActivityProvider()
        let driver = Driver(store: store, provider: provider)
        let observer = driver.observe()
        defer {
            NotificationCenter.default.removeObserver(observer)
            provider.stop()
        }

        let values = expectation(description: "Live provider displays measured CPU and RAM after pin")
        values.assertForOverFulfill = false
        provider.onChange = { snapshots in
            if let usage = snapshots.first?.resourceUsage, usage.cpu != nil, usage.memory != nil {
                values.fulfill()
            }
        }
        XCTAssertTrue(preferences.pin(.pressure))
        store.save(preferences)
        wait(for: [values], timeout: 6)
        XCTAssertEqual(driver.reconfigurations, 1)
        XCTAssertNil(service.latest)
        preferences.unpin(.pressure)
        store.save(preferences)
        XCTAssertEqual(driver.reconfigurations, 2)
        XCTAssertNil(service.latest)
    }
}
