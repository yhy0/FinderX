import AppKit
import CoreGraphics
import Foundation
import XCTest
@testable import FinderX

#if DEBUG
final class MissingHardwareWidgetAcceptanceTests: XCTestCase {
    // All inputs below are synthetic. No real event tap, BLE scan, hardware
    // control, external provider credentials, or desktop mutation is used.
    func testPausedInputIngressDiscardsPendingKeysAndDoesNotReplayOnRecovery() {
        let inbox = InputEventInbox()
        let stamp = Date(timeIntervalSince1970: 100)
        inbox.setAccepting(true)
        XCTAssertTrue(inbox.enqueue(type: .keyDown, key: 11, repeatKey: false, timestamp: stamp))
        // Same ingress operation used by session lock/sleep pause.
        inbox.setAccepting(false)
        XCTAssertFalse(InputRecordingPolicy.acceptsEvents(sessionPaused: true, wantsRunning: true))
        XCTAssertFalse(InputRecordingPolicy.shouldRecord(enabled: true, sessionPaused: true, wantsRunning: true))
        XCTAssertFalse(inbox.enqueue(type: .keyDown, key: 12, repeatKey: false, timestamp: stamp))
        XCTAssertTrue(inbox.drain().isEmpty)
        inbox.setAccepting(true)
        XCTAssertTrue(inbox.enqueue(type: .keyDown, key: 13, repeatKey: false, timestamp: stamp))
        XCTAssertEqual(inbox.drain().map(\.keyCode), [13])
        XCTAssertFalse(InputRecordingPolicy.shouldRecord(enabled: false, sessionPaused: false, wantsRunning: true))
        XCTAssertTrue(InputRecordingPolicy.acceptsEvents(sessionPaused: false, wantsRunning: true))
    }

    @MainActor
    func testPetWorldCanvasStopRestartAndRealExitHitTarget() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        var closeRequests = 0
        let world = PixelPetWorldCanvasView(frame: frame, themes: PixelPetTheme.zodiacCases,
                                            isPrimary: true, onRequestClose: { closeRequests += 1 })
        world.motionFixtureStyle = .inkStorybook
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = world
        defer { world.stopWorld(); window.contentView = nil; window.close() }
        world.startWorld()
        XCTAssertTrue(world.motionFixtureIsRunning)
        world.stopWorld()
        XCTAssertFalse(world.motionFixtureIsRunning)
        XCTAssertEqual(world.motionFixtureCacheBytes, 0)
        world.startWorld()
        XCTAssertTrue(world.motionFixtureIsRunning)
        XCTAssertEqual(world.motionFixtureActorCount, 12)
        let bitmap = try XCTUnwrap(world.bitmapImageRepForCachingDisplay(in: world.bounds))
        world.cacheDisplay(in: world.bounds, to: bitmap)
        let rect = world.motionFixtureExitRect
        XCTAssertTrue(world.bounds.contains(rect))
        XCTAssertGreaterThan(rect.width, 0)
        let location = world.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [],
                                                   timestamp: 1, windowNumber: window.windowNumber,
                                                   context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        world.mouseDown(with: event)
        XCTAssertEqual(closeRequests, 1)
        // Same canvas teardown called from the controller and saver host.
        world.stopWorld()
        XCTAssertFalse(world.motionFixtureIsRunning)
        XCTAssertEqual(world.motionFixtureCacheBytes, 0)
    }

    private actor Gate {
        private var next = 0
        private var waiting: [Int: CheckedContinuation<LLMProviderQuotaSnapshot, Never>] = [:]
        func fetch() async -> LLMProviderQuotaSnapshot {
            next += 1
            let id = next
            return await withCheckedContinuation { waiting[id] = $0 }
        }
        var starts: Int { next }
        func release(_ id: Int, _ result: LLMProviderQuotaSnapshot) {
            waiting.removeValue(forKey: id)?.resume(returning: result)
        }
    }

    private struct FixtureAdapter: LLMQuotaAdapter {
        let provider: LLMProviderKind = .codex
        let gate: Gate
        func fetchSnapshot() async -> LLMProviderQuotaSnapshot { await gate.fetch() }
    }

    private func quota(_ status: LLMQuotaStatus, _ marker: String) -> LLMProviderQuotaSnapshot {
        .init(provider: .codex, status: status, planBadge: "", windows: [],
              detailLine: marker, sourceLabel: "fixture", updatedAt: Date(timeIntervalSince1970: 123))
    }

    @MainActor
    private func eventually(_ message: String, _ predicate: () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await predicate() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail(message)
        return false
    }

    @MainActor
    func testQuotaStopRejectsLateProviderResultAndNextRefreshRecovers() async {
        let gate = Gate()
        let service = LLMQuotaService(adapters: [FixtureAdapter(gate: gate)])
        var publications: [LLMQuotaBundle] = []
        let token = service.subscribe { publications.append($0) }
        defer { service.unsubscribe(token); service.stop() }
        service.refreshNow()
        guard await eventually("First refresh did not start", { await gate.starts == 1 }) else { return }
        XCTAssertTrue(service.latestBundle.isRefreshing)
        service.refreshNow()
        XCTAssertTrue(service.latestBundle.isRefreshing)
        service.stop()
        XCTAssertFalse(service.latestBundle.isRefreshing)
        XCTAssertTrue(service.latestBundle.providers.isEmpty)
        service.refreshNow()
        guard await eventually("Second refresh did not start", { await gate.starts == 2 }) else {
            await gate.release(1, quota(.active, "stale"))
            return
        }
        let current = quota(.active, "fresh")
        await gate.release(2, current)
        _ = await eventually("Fresh refresh did not publish", { service.latestBundle.providers == [current] })
        let count = publications.count
        await gate.release(1, quota(.error("obsolete"), "stale"))
        // Deliberately non-cooperative provider finishes after a newer generation.
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(service.latestBundle.providers, [current])
        XCTAssertFalse(service.latestBundle.isRefreshing)
        XCTAssertEqual(publications.count, count)
        XCTAssertFalse(publications.flatMap(\.providers).contains { $0.detailLine == "stale" })
    }

    @MainActor
    func testQuotaOfflineRetryAndLastSubscriberStopKeepLastSuccessfulSnapshot() async {
        let gate = Gate()
        let service = LLMQuotaService(adapters: [FixtureAdapter(gate: gate)])
        let id = service.subscribe { _ in }
        defer { service.unsubscribe(id); service.stop() }
        service.refreshNow()
        guard await eventually("Offline fetch did not start", { await gate.starts == 1 }) else { return }
        let failure = quota(.error("Offline"), "offline")
        await gate.release(1, failure)
        _ = await eventually("Offline state did not publish", { service.latestBundle.providers == [failure] })
        service.refreshNow()
        XCTAssertEqual(service.latestBundle.providers, [failure])
        guard await eventually("Retry did not start", { await gate.starts == 2 }) else { return }
        let success = quota(.active, "recovered")
        await gate.release(2, success)
        _ = await eventually("Recovered state did not publish", { service.latestBundle.providers == [success] })
        service.refreshNow()
        guard await eventually("Third fetch did not start", { await gate.starts == 3 }) else { return }
        service.unsubscribe(id)
        XCTAssertFalse(service.latestBundle.isRefreshing)
        XCTAssertEqual(service.latestBundle.providers, [success])
        await gate.release(3, failure)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(service.latestBundle.providers, [success])
    }

    func testDesktopWidgetLockRestoresFromIsolatedSettingsAfterRecreation() throws {
        let name = "FinderX.WidgetLockFixture." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertFalse(settings.desktopWidgetsLocked)
        settings.desktopWidgetsLocked = true
        let restored = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: name)),
                                   notificationCenter: NotificationCenter())
        XCTAssertTrue(restored.desktopWidgetsLocked)
        restored.desktopWidgetsLocked = false
        let unlocked = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: name)),
                                   notificationCenter: NotificationCenter())
        XCTAssertFalse(unlocked.desktopWidgetsLocked)
    }

    @MainActor
    func testPresenceNativeStatusDisambiguatesSignalLossPermissionAndManualGuard() throws {
        _ = NSApplication.shared
        let view = PresenceSettingsView.layoutFixture()
        view.frame = NSRect(x: 0, y: 0, width: 680, height: 700)
        let device = PresenceTrustedDevice(name: "Fixture Device", peripheralUUID: UUID().uuidString)
        func make(_ status: PresenceLockStatus, authorized: Bool = true,
                  powered: Bool = true, guarded: Bool = false,
                  evidence: PresenceSignalEvidence = .waiting) -> PresenceRuntimeSnapshot {
            var telemetry = PresenceTrustedDeviceTelemetry(device: device, rawRSSI: -64, smoothedRSSI: -65,
                                                            state: .unknown, lastSeen: nil, isTimedOut: false)
            telemetry.evidence = evidence
            telemetry.ageSeconds = 21
            return .init(isEnabled: true, isScanning: false, isBluetoothAuthorized: authorized,
                         isBluetoothPoweredOn: powered, bluetoothStateDescription: authorized ? L("蓝牙已关闭", "Bluetooth off") : L("缺少权限", "Missing permission"),
                         overallState: .unknown, isScreenLocked: false, isManualLockGuarded: guarded,
                         trustedTelemetry: [telemetry], discoveredDevices: [], lastEventSummary: nil, lockStatus: status)
        }
        for name: NSAppearance.Name in [.aqua, .darkAqua] {
            view.appearance = NSAppearance(named: name)
            view.renderLayoutFixture(make(.confirming, evidence: .lossConfirmed), trusted: [device])
            XCTAssertTrue(view.layoutFixtureStatus.stringValue.contains(PresenceLockStatus.confirming.title))
            XCTAssertTrue(try XCTUnwrap(view.layoutFixtureDeviceLabels.first).stringValue.contains("21s"))
            XCTAssertFalse(try XCTUnwrap(view.layoutFixtureDeviceLabels.first).stringValue.contains("dBm"))
            view.renderLayoutFixture(make(.armed, guarded: true, evidence: .waiting), trusted: [device])
            XCTAssertTrue(view.layoutFixtureStatus.stringValue.contains(L("手动锁屏保护中", "Manual Lock Guard")))
            view.renderLayoutFixture(make(.unavailable, authorized: false, powered: false), trusted: [device])
            XCTAssertFalse(view.layoutFixturePermissionButton.isHidden)
            XCTAssertEqual(view.layoutFixtureStatus.textColor, .systemOrange)
            view.renderLayoutFixture(make(.unavailable, powered: false), trusted: [device])
            XCTAssertTrue(view.layoutFixturePermissionButton.isHidden)
            XCTAssertEqual(view.layoutFixtureStatus.stringValue, L("蓝牙已关闭", "Bluetooth off"))
            view.layoutSubtreeIfNeeded()
        }
    }

    private func hardwareSnapshot(mode: FanControlMode, fans: Bool, temperature: Double?, denied: Bool) -> SystemTelemetrySnapshot {
        .init(chipModel: "Fixture", osVersionString: "Fixture OS", cpuCoreCount: 8,
              healthScore: 90, healthLabel: "", healthHint: "", cpuPercent: 15, cpuUserPercent: 10,
              cpuSystemPercent: 5, perCoreCPUUsage: [], cpuHistory: [], gpuPercent: nil,
              gpuTempCelsius: nil, gpuHistory: [], memoryUsedBytes: 1, memoryTotalBytes: 2,
              memoryAppBytes: 1, memoryWiredBytes: 0, memoryCompressedBytes: 0, memoryFraction: 0.5,
              memoryPressure: .normal, memoryHistory: [], swapUsedBytes: 0, swapTotalBytes: 0,
              diskAvailableBytes: 1, diskTotalBytes: 2, diskUsedFraction: 0.5, diskReadBytesPerSec: 0,
              diskWriteBytesPerSec: 0, diskHealth: nil, networkType: "", netDownBytesPerSec: 0,
              netUpBytesPerSec: 0, netHistory: [], cpuTempCelsius: temperature,
              fanRPM: fans ? 1800 : nil, fanMinRPM: nil, fanMaxRPM: nil, fanPercent: nil, fanCount: fans ? 1 : 0,
              fans: fans ? [FanUnitTelemetry(index: 0, actualRPM: 1800, minRPM: 1200, maxRPM: 5000, targetRPM: nil, hardwareMode: -1)] : [],
              fanControlMode: mode, fanTargetPercent: nil, fanControlAuthRequired: denied,
              fanHelperInstalled: false, fanControlStatusMessage: nil, thermalState: .nominal,
              batteryPercent: nil, isCharging: false, isExternalPowerConnected: false,
              batteryCycleCount: nil, batteryHealthPercent: nil, batteryPowerWatts: nil,
              adapterWatts: nil, systemPowerWatts: nil, loadAverage1m: 0, uptimeSeconds: 0,
              totalProcessCount: 0, topCPUProcesses: [], topMemoryProcesses: [], allProcesses: [])
    }

    func testFanAuthorizationGenerationRejectsCommandsAfterModeChangeUninstallOrQuit() {
        var gate = FanAuthorizationGeneration()
        let original = gate.begin()
        XCTAssertEqual(gate.command(for: original, mode: .maxCool, fraction: 1), "set 1.00\n")
        gate.invalidate()  // The production setMode, uninstall and shutdown all use this.
        XCTAssertNil(gate.command(for: original, mode: .auto, fraction: 1))
        XCTAssertNil(gate.command(for: original, mode: .maxCool, fraction: 1)) // A-B-A is still stale.
        let next = gate.begin()
        XCTAssertEqual(gate.command(for: next, mode: .smartCool, fraction: 0.35), "set 0.35\n")
        XCTAssertEqual(gate.command(for: next, mode: .smartCool, fraction: 0), "auto\n")
        XCTAssertEqual(gate.command(for: next, mode: .auto, fraction: 1), "auto\n")
        let newer = gate.begin()  // A second authorization supersedes the first.
        XCTAssertNil(gate.command(for: next, mode: .maxCool, fraction: 1))
        XCTAssertEqual(gate.command(for: newer, mode: .maxCool, fraction: nil), "set 1.00\n")
        gate.invalidate()
        XCTAssertNil(gate.command(for: newer, mode: .maxCool, fraction: 1))
    }

    @MainActor
    func testFanPopoverNativeMissingHelperAndUnavailableSensorClearPreviousTemperature() {
        _ = NSApplication.shared
        let controller = FanControlPopoverController()
        for name: NSAppearance.Name in [.aqua, .darkAqua] {
            controller.view.appearance = NSAppearance(named: name)
            controller.update(snapshot: hardwareSnapshot(mode: .smartCool, fans: true, temperature: 85, denied: true))
            XCTAssertTrue(controller.layoutFixtureTemperature.stringValue.contains("85°C"))
            XCTAssertEqual(controller.layoutFixtureTemperature.textColor, .systemRed)
            XCTAssertTrue(controller.layoutFixtureAuthVisible)
            XCTAssertTrue(controller.layoutFixtureAuthorization.stringValue.contains("SMC"))
            XCTAssertEqual(controller.layoutFixtureAuthorization.textColor, .systemOrange)
            XCTAssertEqual(controller.layoutFixtureMode.selectedSegment, FanControlMode.smartCool.rawValue)
            // A newer unavailable reading mustn't retain the last hot value.
            controller.update(snapshot: hardwareSnapshot(mode: .auto, fans: true, temperature: nil, denied: false))
            XCTAssertTrue(controller.layoutFixtureTemperature.stringValue.isEmpty)
            XCTAssertEqual(controller.layoutFixtureMode.selectedSegment, FanControlMode.auto.rawValue)
            XCTAssertFalse(controller.layoutFixtureAuthorization.stringValue.contains("SMC"))
            controller.update(snapshot: hardwareSnapshot(mode: .auto, fans: false, temperature: nil, denied: false))
            XCTAssertFalse(controller.layoutFixtureMode.isEnabled)
            XCTAssertFalse(controller.layoutFixtureAuthVisible)
            XCTAssertFalse(controller.layoutFixtureDescription.stringValue.isEmpty)
        }
    }
}
#endif
