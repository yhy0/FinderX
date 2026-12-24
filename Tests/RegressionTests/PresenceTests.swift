import Foundation
import XCTest
@testable import FinderX

final class PresenceTests: XCTestCase {
    func testDiscoveryOwnersAreScopedAndIdempotent() {
        var leases = PresenceDiscoveryOwners()
        let first = UUID(), second = UUID()
        XCTAssertTrue(leases.begin(first))
        XCTAssertFalse(leases.begin(first))
        XCTAssertFalse(leases.begin(second))
        XCTAssertFalse(leases.end(first))
        XCTAssertTrue(leases.isActive)
        XCTAssertFalse(leases.end(first))
        XCTAssertTrue(leases.end(second))
        XCTAssertFalse(leases.isActive)
    }

    func testRenderedDeviceIdentitySurvivesRSSIReordering() {
        let a = PresenceDiscoveredDevice(peripheralUUID: "A", name: "Phone", bluetoothAddress: nil, rssi: -60, isAppleDevice: true, lastSeen: Date(), isTrusted: false)
        let b = PresenceDiscoveredDevice(peripheralUUID: "B", name: "Watch", bluetoothAddress: nil, rssi: -45, isAppleDevice: true, lastSeen: Date(), isTrusted: false)
        let renderedID = a.peripheralUUID
        XCTAssertEqual(presenceDiscoveredDevice(withID: renderedID, in: [b, a]), a)
        XCTAssertNil(presenceDiscoveredDevice(withID: renderedID, in: [b]))
    }

    private func makeDevice(
        name: String = "iPhone",
        uuid: String = UUID().uuidString,
        mac: String? = nil
    ) -> PresenceTrustedDevice {
        PresenceTrustedDevice(
            name: name,
            peripheralUUID: uuid,
            bluetoothAddress: mac
        )
    }

    func testInvalidRSSIValuesAreIgnored() {
        let estimator = ProximityEstimator()
        let device = makeDevice()
        let config = PresenceConfig()

        estimator.ingest(deviceID: device.id, rawRSSI: 127, timestamp: 0, config: config)
        estimator.ingest(deviceID: device.id, rawRSSI: 0, timestamp: 1, config: config)
        estimator.ingest(deviceID: device.id, rawRSSI: -120, timestamp: 2, config: config)

        let result = estimator.evaluate(trustedDevices: [device], now: 2, config: config)
        XCTAssertEqual(result.overall, .unknown)
        XCTAssertNil(result.telemetry.first?.rawRSSI)
        XCTAssertNil(result.telemetry.first?.smoothedRSSI)
    }

    func testEMASmoothingAndAsymmetricDwell() {
        let estimator = ProximityEstimator(timeConstant: 1.5)
        let device = makeDevice()
        let config = PresenceConfig(
            nearThresholdDBm: -58,
            awayThresholdDBm: -75,
            nearConfirmSeconds: 1.2,
            awayConfirmSeconds: 6.0,
            signalLossTimeoutSeconds: 15.0
        )

        // Start near at -50 dBm; requires >= 1.2s dwell to confirm .near
        estimator.ingest(deviceID: device.id, rawRSSI: -50, timestamp: 0.0, config: config)
        XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: 0.5, config: config).overall, .unknown)

        estimator.ingest(deviceID: device.id, rawRSSI: -50, timestamp: 1.3, config: config)
        XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: 1.3, config: config).overall, .near)

        // Single transient pocket dip to -82 dBm should NOT immediately lock or flip state
        estimator.ingest(deviceID: device.id, rawRSSI: -82, timestamp: 2.0, config: config)
        let afterDip = estimator.evaluate(trustedDevices: [device], now: 2.0, config: config)
        XCTAssertEqual(afterDip.overall, .near)
        XCTAssertGreaterThan(afterDip.telemetry.first?.smoothedRSSI ?? -99, -75)

        // Sustained walk-away at -88 dBm: must hold below -75 dBm for >= 6.0s
        var t = 3.0
        while t <= 8.0 {
            estimator.ingest(deviceID: device.id, rawRSSI: -88, timestamp: t, config: config)
            t += 0.5
        }
        XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: 8.0, config: config).overall, .near)

        // Continue holding away until past the 6s dwell window
        while t <= 12.5 {
            estimator.ingest(deviceID: device.id, rawRSSI: -88, timestamp: t, config: config)
            t += 0.5
        }
        XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: 12.5, config: config).overall, .away)
    }

    func testSchmittHysteresisDeadbandPreventsOscillation() {
        let estimator = ProximityEstimator(timeConstant: 0.3)
        let device = makeDevice()
        let config = PresenceConfig(
            nearThresholdDBm: -58,
            awayThresholdDBm: -75,
            nearConfirmSeconds: 0.0,
            awayConfirmSeconds: 0.0,
            signalLossTimeoutSeconds: 20.0
        )

        // Establish .near
        estimator.ingest(deviceID: device.id, rawRSSI: -52, timestamp: 0.0, config: config)
        XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: 0.0, config: config).overall, .near)

        // Drop into deadband (-66 dBm): must stay .near
        for step in 1...8 {
            estimator.ingest(deviceID: device.id, rawRSSI: -66, timestamp: Double(step) * 0.5, config: config)
            XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: Double(step) * 0.5, config: config).overall, .near)
        }

        // Drop below away threshold (-82 dBm): transitions to .away
        for step in 9...16 {
            estimator.ingest(deviceID: device.id, rawRSSI: -82, timestamp: Double(step) * 0.5, config: config)
        }
        XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: 8.0, config: config).overall, .away)

        // Rise back into deadband (-64 dBm): must stay .away until >= -58 dBm
        for step in 17...24 {
            estimator.ingest(deviceID: device.id, rawRSSI: -64, timestamp: Double(step) * 0.5, config: config)
            XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: Double(step) * 0.5, config: config).overall, .away)
        }
    }

    func testSignalLossTimeoutTransitionsToAway() {
        let estimator = ProximityEstimator(timeConstant: 0.5)
        let device = makeDevice()
        let config = PresenceConfig(
            nearThresholdDBm: -58,
            awayThresholdDBm: -75,
            nearConfirmSeconds: 0.0,
            awayConfirmSeconds: 6.0,
            signalLossTimeoutSeconds: 15.0
        )

        estimator.ingest(deviceID: device.id, rawRSSI: -50, timestamp: 10.0, config: config)
        XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: 10.0, config: config).overall, .near)
        XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: 24.5, config: config).overall, .near)

        let timedOut = estimator.evaluate(trustedDevices: [device], now: 25.0, config: config)
        XCTAssertEqual(timedOut.overall, .away)
        XCTAssertEqual(timedOut.telemetry.first?.isTimedOut, true)
    }

    func testMultiDeviceAggregationModes() {
        let estimator = ProximityEstimator(timeConstant: 0.2)
        let phone = makeDevice(name: "iPhone")
        let watch = makeDevice(name: "Apple Watch")

        let anyConfig = PresenceConfig(
            nearConfirmSeconds: 0.0,
            awayConfirmSeconds: 0.0,
            matchMode: .anyTrustedNear
        )
        let allConfig = PresenceConfig(
            nearConfirmSeconds: 0.0,
            awayConfirmSeconds: 0.0,
            matchMode: .allTrustedNear
        )

        // Phone near, Watch away
        estimator.ingest(deviceID: phone.id, rawRSSI: -50, timestamp: 1.0, config: anyConfig)
        estimator.ingest(deviceID: watch.id, rawRSSI: -85, timestamp: 1.0, config: anyConfig)

        XCTAssertEqual(estimator.evaluate(trustedDevices: [phone, watch], now: 1.0, config: anyConfig).overall, .near)
        XCTAssertEqual(estimator.evaluate(trustedDevices: [phone, watch], now: 1.0, config: allConfig).overall, .away)

        // Both near
        estimator.ingest(deviceID: watch.id, rawRSSI: -48, timestamp: 5.0, config: allConfig)
        XCTAssertEqual(estimator.evaluate(trustedDevices: [phone, watch], now: 5.0, config: allConfig).overall, .near)
    }

    func testMatchTrustedDeviceSurvivesUUIDRotationViaMAC() {
        let originalUUID = UUID().uuidString
        let rotatedUUID = UUID().uuidString
        let trusted = [makeDevice(name: "iPhone", uuid: originalUUID, mac: "AA-BB-CC-DD-EE-FF")]

        // Exact UUID match
        XCTAssertEqual(
            PresencePolicyEngine.matchTrustedDevice(peripheralUUID: originalUUID, bluetoothAddress: nil, in: trusted),
            0
        )
        // Rotated UUID, same MAC in colon format
        XCTAssertEqual(
            PresencePolicyEngine.matchTrustedDevice(peripheralUUID: rotatedUUID, bluetoothAddress: "aa:bb:cc:dd:ee:ff", in: trusted),
            0
        )
        // Unrelated device
        XCTAssertNil(
            PresencePolicyEngine.matchTrustedDevice(peripheralUUID: rotatedUUID, bluetoothAddress: "11:22:33:44:55:66", in: trusted)
        )
    }

    func testPolicyEngineLockWakeManualGuardAndCooldown() {
        let baseConfig = PresenceConfig(
            lockOnAwayEnabled: true,
            wakeOnApproachEnabled: true,
            pauseMediaOnAway: true,
            manualLockGuardEnabled: true,
            wakeCooldownSeconds: 12.0
        )

        // 1. Walking away while unlocked -> lockScreen(pauseMedia: true)
        let leaveDecision = PresencePolicyEngine.evaluate(PresencePolicyInput(
            previousState: .near,
            currentState: .away,
            isScreenLocked: false,
            isDisplayAsleep: false,
            isSystemAsleep: false,
            isManualLockGuarded: false,
            lastWakeTimestamp: nil,
            now: 100,
            config: baseConfig
        ))
        XCTAssertEqual(leaveDecision.actions, [.lockScreen(pauseMedia: true)])
        XCTAssertFalse(leaveDecision.clearManualLockGuard)

        // 2. Manual lock guard suppresses wake on approach until user leaves first
        let guardedApproach = PresencePolicyEngine.evaluate(PresencePolicyInput(
            previousState: .away,
            currentState: .near,
            isScreenLocked: true,
            isDisplayAsleep: true,
            isSystemAsleep: false,
            isManualLockGuarded: true,
            lastWakeTimestamp: nil,
            now: 120,
            config: baseConfig
        ))
        XCTAssertTrue(guardedApproach.actions.isEmpty)

        // Leaving while manually locked clears the guard without re-locking
        let leaveWhileLocked = PresencePolicyEngine.evaluate(PresencePolicyInput(
            previousState: .near,
            currentState: .away,
            isScreenLocked: true,
            isDisplayAsleep: true,
            isSystemAsleep: false,
            isManualLockGuarded: true,
            lastWakeTimestamp: nil,
            now: 130,
            config: baseConfig
        ))
        XCTAssertTrue(leaveWhileLocked.actions.isEmpty)
        XCTAssertTrue(leaveWhileLocked.clearManualLockGuard)

        // 3. Returning when display is asleep and guard cleared -> wakeDisplay
        let approachWake = PresencePolicyEngine.evaluate(PresencePolicyInput(
            previousState: .away,
            currentState: .near,
            isScreenLocked: true,
            isDisplayAsleep: true,
            isSystemAsleep: false,
            isManualLockGuarded: false,
            lastWakeTimestamp: nil,
            now: 150,
            config: baseConfig
        ))
        XCTAssertEqual(approachWake.actions, [.wakeDisplay])

        // 4. Cooldown blocks immediate repeated wake within 12s
        let cooldownBlocked = PresencePolicyEngine.evaluate(PresencePolicyInput(
            previousState: .away,
            currentState: .near,
            isScreenLocked: true,
            isDisplayAsleep: true,
            isSystemAsleep: false,
            isManualLockGuarded: false,
            lastWakeTimestamp: 150,
            now: 158,
            config: baseConfig
        ))
        XCTAssertTrue(cooldownBlocked.actions.isEmpty)

        // 5. Full system sleep blocks both lock and wake
        let sleepBlocked = PresencePolicyEngine.evaluate(PresencePolicyInput(
            previousState: .near,
            currentState: .away,
            isScreenLocked: false,
            isDisplayAsleep: true,
            isSystemAsleep: true,
            isManualLockGuarded: false,
            lastWakeTimestamp: nil,
            now: 200,
            config: baseConfig
        ))
        XCTAssertTrue(sleepBlocked.actions.isEmpty)
    }

    func testManualLockHeuristic() {
        XCTAssertFalse(PresencePolicyEngine.isLikelyManualLock(wasTriggeredByFinderX: true, hidIdleSeconds: 0.2))
        XCTAssertTrue(PresencePolicyEngine.isLikelyManualLock(wasTriggeredByFinderX: false, hidIdleSeconds: 1.5))
        XCTAssertFalse(PresencePolicyEngine.isLikelyManualLock(wasTriggeredByFinderX: false, hidIdleSeconds: 30.0))
    }
}
