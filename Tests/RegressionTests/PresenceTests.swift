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

        // Fresh deadband readings invalidate old weak evidence, but cannot
        // declare a measured-departure device near before the strict threshold.
        for step in 17...24 {
            estimator.ingest(deviceID: device.id, rawRSSI: -64, timestamp: Double(step) * 0.5, config: config)
            XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: Double(step) * 0.5, config: config).overall, .unknown)
        }
        for step in 25...32 { estimator.ingest(deviceID: device.id, rawRSSI: -50, timestamp: Double(step) * 0.5, config: config) }
        XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: 16, config: config).overall, .near)
    }

    func testSignalLossTimeoutIsUncertainBeforeLongLossConfirmation() {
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
        XCTAssertEqual(timedOut.overall, .unknown)
        XCTAssertEqual(timedOut.telemetry.first?.isTimedOut, true)
        XCTAssertEqual(timedOut.telemetry.first?.evidence, .signalGap)
        let prolonged = estimator.evaluate(trustedDevices: [device], now: 70, config: config)
        XCTAssertEqual(prolonged.overall, .away)
        XCTAssertEqual(prolonged.telemetry.first?.evidence, .lossConfirmed)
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
        for i in 0..<8 { estimator.ingest(deviceID: watch.id, rawRSSI: -48, timestamp: 5 + Double(i) * 0.5, config: allConfig) }
        XCTAssertEqual(estimator.evaluate(trustedDevices: [phone, watch], now: 8.5, config: allConfig).overall, .near)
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
            config: baseConfig,
            autoLockAuthorized: true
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
            config: baseConfig,
            confirmedDepartureForWakeGuard: true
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

    func testDefaultNearThresholdRecognizesTypicalDeskSignalAndLogsCurveEvidence() {
        let estimator = ProximityEstimator(), device = makeDevice(), config = PresenceConfig()
        XCTAssertEqual(config.nearThresholdDBm, -64)
        XCTAssertEqual(config.effectiveAwayThresholdDBm, -75)
        for t in 0...4 { estimator.ingest(deviceID: device.id, rawRSSI: -60, timestamp: Double(t), config: config) }
        let result = estimator.evaluate(trustedDevices: [device], now: 4, config: config)
        XCTAssertEqual(result.overall, .near)
        XCTAssertEqual(result.telemetry[0].validPacketCount, 5)
        XCTAssertEqual(result.telemetry[0].windowBucketCount, 5)
        XCTAssertEqual(result.telemetry[0].windowMinRSSI, -60)
        XCTAssertEqual(result.telemetry[0].windowMaxRSSI, -60)
        XCTAssertEqual(result.telemetry[0].trendDBPerSecond, 0)
    }

    func testRealScreenshotScenarioStrictModePhonePresentWatchAdvertisementsDisappear() {
        let estimator = ProximityEstimator()
        let phone = makeDevice(name: "Phone"), watch = makeDevice(name: "Watch")
        let config = PresenceConfig(nearThresholdDBm: -58, awayThresholdDBm: -75,
            nearConfirmSeconds: 1.2, awayConfirmSeconds: 6, signalLossTimeoutSeconds: 15, matchMode: .allTrustedNear)
        var gate = PresenceAutoLockGate()
        var observedNear = false
        // The screenshot showed phone -60 still present and watch intermittently
        // missing. Both begin near, then the watch stops advertising for 85s.
        for t in 0...100 {
            estimator.ingest(deviceID: phone.id, rawRSSI: t < 4 ? -52 : -60, timestamp: Double(t), config: config)
            if t < 5 || t >= 90 { estimator.ingest(deviceID: watch.id, rawRSSI: t < 4 ? -53 : -60, timestamp: Double(t), config: config) }
            let result = estimator.evaluate(trustedDevices: [phone, watch], now: Double(t), config: config)
            if result.overall == .near { observedNear = true }
            if t < 64 { XCTAssertNotEqual(result.overall, .away, "short gaps aren't departure") }
            XCTAssertNotEqual(gate.evaluate(state: result.overall, telemetry: result.telemetry, now: Double(t),
                hidIdle: 120, scanHealthy: true, screenLocked: false, enabled: true, matchMode: config.matchMode), .eligible,
                "85s advertisement outage must recover before long-loss countdown expires")
        }
        XCTAssertTrue(observedNear)
        XCTAssertEqual(estimator.evaluate(trustedDevices: [phone, watch], now: 100, config: config).overall, .near)
    }

    func testOneWeakReadAndAdvertisementBurstCannotConfirmDepartureByTimer() {
        let estimator = ProximityEstimator(timeConstant: 0.2), device = makeDevice()
        let config = PresenceConfig(nearThresholdDBm: -58, awayThresholdDBm: -75, nearConfirmSeconds: 0,
                                    awayConfirmSeconds: 6, signalLossTimeoutSeconds: 15)
        for t in 0...5 { estimator.ingest(deviceID: device.id, rawRSSI: -50, timestamp: Double(t), config: config) }
        // One abrupt weak sample after a gap, followed by repeated/timestamp-
        // near-identical callbacks; no real sustained weak observations.
        for i in 0..<80 { estimator.ingest(deviceID: device.id, rawRSSI: -95, timestamp: 8 + Double(i) * 0.001, config: config) }
        for t in 9...21 {
            let value = estimator.evaluate(trustedDevices: [device], now: Double(t), config: config)
            XCTAssertNotEqual(value.overall, .away)
            XCTAssertLessThanOrEqual(value.telemetry.first?.weakSamples ?? 99, 1)
        }
        // Even if an old callback is delivered out of order, it cannot move age backwards.
        estimator.ingest(deviceID: device.id, rawRSSI: -100, timestamp: 2, config: config)
        XCTAssertLessThan(estimator.evaluate(trustedDevices: [device], now: 21, config: config).telemetry[0].ageSeconds ?? 100, 14)
    }

    func testMeasuredDepartureRequiresFreshEvidenceAndHIDIdleAndDoesNotRelockAfterUnlock() {
        let estimator = ProximityEstimator(timeConstant: 0.5), device = makeDevice()
        let config = PresenceConfig(nearThresholdDBm: -58, awayThresholdDBm: -75, nearConfirmSeconds: 0,
                                    awayConfirmSeconds: 6, signalLossTimeoutSeconds: 15)
        var gate = PresenceAutoLockGate()
        var confirmedWeak = false
        for t in 0...50 {
            estimator.ingest(deviceID: device.id, rawRSSI: t < 5 ? -52 : -88, timestamp: Double(t), config: config)
            let result = estimator.evaluate(trustedDevices: [device], now: Double(t), config: config)
            if result.overall == .away { confirmedWeak = true }
            let status = gate.evaluate(state: result.overall, telemetry: result.telemetry, now: Double(t),
                hidIdle: 0.2, scanHealthy: true, screenLocked: false, enabled: true)
            XCTAssertNotEqual(status, .eligible, "typing and scrolling must veto every lock")
        }
        XCTAssertTrue(confirmedWeak)
        let result = estimator.evaluate(trustedDevices: [device], now: 50, config: config)
        XCTAssertEqual(gate.evaluate(state: result.overall, telemetry: result.telemetry, now: 50,
            hidIdle: 30, scanHealthy: true, screenLocked: false, enabled: true), .activityVeto)
        XCTAssertEqual(gate.evaluate(state: result.overall, telemetry: result.telemetry, now: 51,
            hidIdle: 100, scanHealthy: true, screenLocked: false, enabled: true), .activityVeto)
        gate.reset() // explicit real screen-unlock callback
        XCTAssertEqual(gate.evaluate(state: result.overall, telemetry: result.telemetry, now: 52,
            hidIdle: 100, scanHealthy: true, screenLocked: false, enabled: true), .notArmed)
        let stale = estimator.evaluate(trustedDevices: [device], now: 56, config: config)
        XCTAssertEqual(stale.overall, .unknown, "old weak evidence must expire, not remain proven away")
    }

    func testActualDepartureAfterLastInputStillLocksOnlyOnce() {
        let estimator = ProximityEstimator(timeConstant: 0.5), device = makeDevice()
        let config = PresenceConfig(nearThresholdDBm: -58, awayThresholdDBm: -75, nearConfirmSeconds: 0,
                                    awayConfirmSeconds: 6, signalLossTimeoutSeconds: 15)
        var gate = PresenceAutoLockGate()
        var eligibleTimes: [Int] = []
        var firstAway: Int?
        for t in 0...75 {
            estimator.ingest(deviceID: device.id, rawRSSI: t < 5 ? -52 : -88, timestamp: Double(t), config: config)
            let result = estimator.evaluate(trustedDevices: [device], now: Double(t), config: config)
            if result.overall == .away && firstAway == nil { firstAway = t }
            // Last meaningful Mac input was before physical departure.
            let status = gate.evaluate(state: result.overall, telemetry: result.telemetry, now: Double(t),
                hidIdle: Double(t), scanHealthy: true, screenLocked: false, enabled: true)
            if status == .eligible { eligibleTimes.append(t); gate.markAttempted() }
        }
        XCTAssertEqual(eligibleTimes, [(firstAway ?? 999) + 10])
    }

    func testSecondsLevelPresetsActuallyControlMeasuredDeparture() {
        for delay in [5, 10, 15] {
            let estimator = ProximityEstimator(timeConstant: 0.5), device = makeDevice()
            let config = PresenceConfig(nearConfirmSeconds: 0, departureProtectionSeconds: Double(delay))
            var gate = PresenceAutoLockGate()
            var candidates: [Int] = []
            var firstAway: Int?
            for t in 0...75 {
                estimator.ingest(deviceID: device.id, rawRSSI: t < 5 ? -52 : -88, timestamp: Double(t), config: config)
                let result = estimator.evaluate(trustedDevices: [device], now: Double(t), config: config)
                if result.overall == .away && firstAway == nil { firstAway = t }
                let status = gate.evaluate(state: result.overall, telemetry: result.telemetry, now: Double(t),
                    hidIdle: Double(t), scanHealthy: true, screenLocked: false, enabled: true,
                    protectionSeconds: config.effectiveProtectionSeconds)
                if status == .eligible {
                    XCTAssertEqual(gate.timing?.evidence, .measured)
                    XCTAssertEqual(gate.timing?.requiredDelay, Double(delay))
                    XCTAssertEqual(gate.timing?.requiredIdle, Double(delay))
                    candidates.append(t); gate.markAttempted()
                }
            }
            XCTAssertEqual(candidates, [(firstAway ?? 999) + delay], "preset \(delay)s")
        }
    }

    func testShortPresetNeverSpeedsUpMixedOrMissingEvidence() {
        let estimator = ProximityEstimator(), device = makeDevice()
        let config = PresenceConfig(nearConfirmSeconds: 0, departureProtectionSeconds: 5)
        estimator.ingest(deviceID: device.id, rawRSSI: -52, timestamp: 0, config: config)
        let initial = estimator.evaluate(trustedDevices: [device], now: 0, config: config)
        var gate = PresenceAutoLockGate()
        XCTAssertEqual(gate.evaluate(state: initial.overall, telemetry: initial.telemetry, now: 0, hidIdle: 0,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .present)
        XCTAssertEqual(estimator.evaluate(trustedDevices: [device], now: 59, config: config).overall, .unknown)
        let lost = estimator.evaluate(trustedDevices: [device], now: 60, config: config)
        XCTAssertEqual(lost.overall, .away)
        XCTAssertEqual(lost.telemetry.first?.hardLossSeconds, 60)
        for t in [60.0, 65, 75, 89] {
            XCTAssertNotEqual(gate.evaluate(state: lost.overall, telemetry: lost.telemetry, now: t, hidIdle: t,
                scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .eligible)
        }
        XCTAssertEqual(gate.timing?.evidence, .loss)
        XCTAssertEqual(gate.timing?.requiredDelay, 30)
        XCTAssertEqual(gate.timing?.requiredIdle, 90)
        XCTAssertEqual(gate.evaluate(state: lost.overall, telemetry: lost.telemetry, now: 90, hidIdle: 90,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .eligible)

        let phone = makeDevice(name: "Phone"), watch = makeDevice(name: "Watch")
        let nearby = PresenceTrustedDeviceTelemetry(device: phone, rawRSSI: -55, smoothedRSSI: -55,
            state: .near, lastSeen: nil, isTimedOut: false, evidence: .near)
        let weak = PresenceTrustedDeviceTelemetry(device: watch, rawRSSI: -88, smoothedRSSI: -88,
            state: .away, lastSeen: nil, isTimedOut: false, evidence: .weakConfirmed)
        let phoneWeak = PresenceTrustedDeviceTelemetry(device: phone, rawRSSI: -88, smoothedRSSI: -88,
            state: .away, lastSeen: nil, isTimedOut: false, evidence: .weakConfirmed)
        gate.reset()
        _ = gate.evaluate(state: .near, telemetry: [nearby], now: 0, hidIdle: 0,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5)
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: [nearby, weak], now: 10, hidIdle: 10,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .deviceConflict)
        XCTAssertNil(gate.timing)
        // Transitioning from contradictory to measured signals must start the
        // short countdown anew, not inherit any conflicting episode.
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: [phoneWeak, weak], now: 20, hidIdle: 20,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .confirming)
        XCTAssertEqual(gate.timing?.confirmedAge, 0)
        XCTAssertEqual(gate.timing?.episodeAge, 0)
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: [phoneWeak, weak], now: 25, hidIdle: 25,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .eligible)
    }

    func testAnyDeviceObservedPhoneWeakWatchNearNeverLocksAndActualDepartureRearms() {
        let phone = makeDevice(name: "Phone"), watch = makeDevice(name: "Watch")
        func value(_ device: PresenceTrustedDevice, _ raw: Int, _ state: PresenceState, _ evidence: PresenceSignalEvidence) -> PresenceTrustedDeviceTelemetry {
            PresenceTrustedDeviceTelemetry(device: device, rawRSSI: raw, smoothedRSSI: Double(raw),
                state: state, lastSeen: nil, isTimedOut: false, evidence: evidence)
        }
        var gate = PresenceAutoLockGate()
        let nearPhone = value(phone, -55, .near, .near)
        let nearWatch = value(watch, -47, .near, .near)
        XCTAssertEqual(gate.evaluate(state: .near, telemetry: [nearPhone, nearWatch], now: 0, hidIdle: 0,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .present)

        // Actual trace from 20:19:33–20:20:11: phone -85/-93, Watch -39…-50,
        // HID idle 17…55s. Even if a caller accidentally passes .away,
        // affirmative presence independently vetoes auto-lock.
        for (t, idle, p, w) in [(17.0,17.0,-85,-39), (20,20,-85,-43), (23,23,-83,-57),
                                (47,47,-93,-42), (50,50,-77,-47), (52,52,-93,-50), (55,55,-78,-50),
                                (100,100,-93,-47), (180,180,-93,-47)] {
            let status = gate.evaluate(state: .away, telemetry: [value(phone,p,.away,.weakConfirmed),value(watch,w,.near,.near)],
                now: t, hidIdle: idle, scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5)
            XCTAssertEqual(status, .deviceConflict)
            XCTAssertNil(gate.timing)
        }
        let bothAway = [value(phone,-93,.away,.weakConfirmed),value(watch,-90,.away,.weakConfirmed)]
        for t in [181.0, 185] {
            XCTAssertEqual(gate.evaluate(state: .away, telemetry: bothAway, now: t, hidIdle: t,
                scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .confirming)
        }
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: bothAway, now: 186, hidIdle: 186,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .eligible)
        gate.markAttempted()
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: bothAway, now: 190, hidIdle: 190,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .alreadyAttempted)
    }

    func testStrictModeWatchLeavesPhoneOnDeskLocksAtSelectedPresetButAnyModeDoesNot() {
        for mode in PresenceDeviceMatchMode.allCases {
            for delay in [5, 10, 15] {
                let estimator = ProximityEstimator(timeConstant: 0.5)
                let phone = makeDevice(name: "Phone"), watch = makeDevice(name: "Watch")
                let config = PresenceConfig(nearConfirmSeconds: 0, matchMode: mode, departureProtectionSeconds: Double(delay))
                var gate = PresenceAutoLockGate()
                var firstAway: Int?
                var authorized: [Int] = []
                for t in 0...70 {
                    estimator.ingest(deviceID: phone.id, rawRSSI: -50, timestamp: Double(t), config: config)
                    estimator.ingest(deviceID: watch.id, rawRSSI: t < 5 ? -50 : -90, timestamp: Double(t), config: config)
                    let result = estimator.evaluate(trustedDevices: [phone, watch], now: Double(t), config: config)
                    if result.overall == .away && firstAway == nil { firstAway = t }
                    let status = gate.evaluate(state: result.overall, telemetry: result.telemetry, now: Double(t),
                        hidIdle: Double(t), scanHealthy: true, screenLocked: false, enabled: true,
                        protectionSeconds: Double(delay), matchMode: mode)
                    if status == .eligible {
                        XCTAssertEqual(gate.timing?.evidence, .measured)
                        XCTAssertEqual(gate.timing?.requiredIdle, Double(delay))
                        authorized.append(t); gate.markAttempted()
                    }
                }
                if mode == .allTrustedNear {
                    XCTAssertNotNil(firstAway)
                    XCTAssertEqual(authorized, [(firstAway ?? 999) + delay])
                } else {
                    XCTAssertNil(firstAway)
                    XCTAssertTrue(authorized.isEmpty)
                }
            }
        }
    }

    func testStrictModeHIDCancelsFalseDepartureButNewMeasuredDepartureCanRearm() {
        let phone = makeDevice(name: "Phone"), watch = makeDevice(name: "Watch")
        func value(_ device: PresenceTrustedDevice, _ state: PresenceState, _ evidence: PresenceSignalEvidence) -> PresenceTrustedDeviceTelemetry {
            PresenceTrustedDeviceTelemetry(device: device, rawRSSI: state == .near ? -50 : -90, smoothedRSSI: state == .near ? -50 : -90,
                state: state, lastSeen: nil, isTimedOut: false, evidence: evidence)
        }
        let pn = value(phone,.near,.near), pa = value(phone,.away,.weakConfirmed)
        let wn = value(watch,.near,.near), wa = value(watch,.away,.weakConfirmed)
        var gate = PresenceAutoLockGate()
        func evaluate(_ state: PresenceState, _ devices: [PresenceTrustedDeviceTelemetry], _ t: Double, _ idle: Double) -> PresenceLockStatus {
            gate.evaluate(state: state, telemetry: devices, now: t, hidIdle: idle, scanHealthy: true,
                screenLocked: false, enabled: true, protectionSeconds: 5, matchMode: .allTrustedNear)
        }
        XCTAssertEqual(evaluate(.near,[pn,wn],0,0), .present)
        XCTAssertEqual(evaluate(.away,[pa,wn],10,1), .activeUser)
        XCTAssertEqual(evaluate(.away,[pa,wn],12,0.1), .activityVeto)
        XCTAssertEqual(evaluate(.away,[pa,wn],80,68), .activityVeto)
        // A mere change to loss evidence is not a measured new departure.
        XCTAssertEqual(evaluate(.away,[pa,value(watch,.away,.lossConfirmed)],81,69), .activityVeto)
        XCTAssertEqual(evaluate(.away,[pa,wa],90,78), .confirming)
        XCTAssertEqual(evaluate(.away,[pa,wa],95,83), .eligible)
        gate.markAttempted()
        XCTAssertEqual(evaluate(.away,[pa,wn],96,84), .alreadyAttempted)
        XCTAssertEqual(evaluate(.near,[pn,wn],100,88), .present)
    }

    func testStrictModeDisjointDepartureWitnessRestartsCountdownAndLossExtendsProtection() {
        let phone = makeDevice(name: "Phone"), watch = makeDevice(name: "Watch")
        func value(_ device: PresenceTrustedDevice, _ state: PresenceState, _ evidence: PresenceSignalEvidence) -> PresenceTrustedDeviceTelemetry {
            PresenceTrustedDeviceTelemetry(device: device, rawRSSI: state == .near ? -50 : -90, smoothedRSSI: state == .near ? -50 : -90,
                state: state, lastSeen: nil, isTimedOut: false, evidence: evidence)
        }
        let pn = value(phone,.near,.near), pa = value(phone,.away,.weakConfirmed)
        let wn = value(watch,.near,.near), wa = value(watch,.away,.weakConfirmed)
        var gate = PresenceAutoLockGate()
        func evaluate(_ state: PresenceState, _ devices: [PresenceTrustedDeviceTelemetry], _ t: Double) -> PresenceLockStatus {
            gate.evaluate(state: state, telemetry: devices, now: t, hidIdle: t, scanHealthy: true,
                screenLocked: false, enabled: true, protectionSeconds: 5, matchMode: .allTrustedNear)
        }
        XCTAssertEqual(evaluate(.near,[pn,wn],0), .present)
        XCTAssertEqual(evaluate(.away,[pa,wn],10), .confirming)
        XCTAssertEqual(evaluate(.away,[pn,wa],14), .confirming)
        XCTAssertEqual(evaluate(.away,[pn,wa],15), .confirming)
        XCTAssertEqual(gate.timing?.confirmedAge, 1)
        XCTAssertEqual(evaluate(.away,[pn,wa],19), .eligible)
        let lost = value(watch,.away,.lossConfirmed)
        XCTAssertEqual(evaluate(.away,[pn,lost],60), .extendedProtection)
        XCTAssertEqual(gate.timing?.requiredIdle, 90)
        XCTAssertEqual(evaluate(.away,[pn,lost],89), .extendedProtection)
        XCTAssertEqual(evaluate(.away,[pn,lost],90), .eligible)
    }

    func testActivityCancellationIsNotAStickyRecentInputLabelDuringUncertainOrConflictingSignals() {
        let phone = makeDevice(name: "Phone"), watch = makeDevice(name: "Watch")
        func value(_ device: PresenceTrustedDevice, _ state: PresenceState, _ evidence: PresenceSignalEvidence) -> PresenceTrustedDeviceTelemetry {
            PresenceTrustedDeviceTelemetry(device: device, rawRSSI: state == .near ? -50 : -88, smoothedRSSI: state == .near ? -50 : -88,
                state: state, lastSeen: nil, isTimedOut: false, evidence: evidence)
        }
        let near = [value(phone,.near,.near),value(watch,.near,.near)]
        let weak = [value(phone,.away,.weakConfirmed),value(watch,.away,.weakConfirmed)]
        var gate = PresenceAutoLockGate()
        _ = gate.evaluate(state: .near, telemetry: near, now: 0, hidIdle: 0, scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5)
        _ = gate.evaluate(state: .away, telemetry: weak, now: 10, hidIdle: 10, scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5)
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: weak, now: 12, hidIdle: 0.1,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .activityVeto)
        // A read/coding pause alone must not re-authorize the same departure.
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: weak, now: 80, hidIdle: 68,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .activityVeto)
        XCTAssertEqual(gate.evaluate(state: .unknown, telemetry: [value(phone,.unknown,.deadband),value(watch,.unknown,.deadband)],
            now: 81, hidIdle: 69, scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .uncertain)
        // A positively present Watch clears stale cancellation even if strict
        // aggregation cannot call all devices present yet.
        XCTAssertEqual(gate.evaluate(state: .unknown, telemetry: [weak[0],near[1]], now: 82, hidIdle: 70,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .deviceConflict)
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: weak, now: 90, hidIdle: 78,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .confirming)
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: weak, now: 95, hidIdle: 83,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .eligible)
    }

    func testLossProtectionAndUnavailableIdleHaveDistinctStatusFromRecentActivity() {
        let phone = makeDevice(name: "Phone"), watch = makeDevice(name: "Watch")
        let near = PresenceTrustedDeviceTelemetry(device: phone, rawRSSI: -50, smoothedRSSI: -50, state: .near, lastSeen: nil, isTimedOut: false, evidence: .near)
        let weak = PresenceTrustedDeviceTelemetry(device: phone, rawRSSI: -88, smoothedRSSI: -88, state: .away, lastSeen: nil, isTimedOut: false, evidence: .weakConfirmed)
        let lost = PresenceTrustedDeviceTelemetry(device: watch, rawRSSI: nil, smoothedRSSI: nil, state: .away, lastSeen: nil, isTimedOut: true, evidence: .lossConfirmed)
        var gate = PresenceAutoLockGate()
        _ = gate.evaluate(state: .near, telemetry: [near], now: 0, hidIdle: 0, scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5)
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: [weak, lost], now: 60, hidIdle: nil,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .activityUnavailable)
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: [weak, lost], now: 61, hidIdle: 4.5,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .activeUser)
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: [weak, lost], now: 65, hidIdle: 8.5,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .extendedProtection)
        XCTAssertEqual(gate.timing?.requiredIdle, 60)
        XCTAssertEqual(gate.evaluate(state: .away, telemetry: [weak, lost], now: 120, hidIdle: 63.5,
            scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: 5), .eligible)
    }

    func testLongLossNeedsExtraIdleAndHealthyScan() {
        let estimator = ProximityEstimator(), device = makeDevice()
        let config = PresenceConfig(nearConfirmSeconds: 0, signalLossTimeoutSeconds: 15)
        estimator.ingest(deviceID: device.id, rawRSSI: -50, timestamp: 0, config: config)
        var gate = PresenceAutoLockGate()
        let initial = estimator.evaluate(trustedDevices: [device], now: 0, config: config)
        XCTAssertEqual(gate.evaluate(state: initial.overall, telemetry: initial.telemetry, now: 0, hidIdle: 0,
            scanHealthy: true, screenLocked: false, enabled: true), .present)
        let gap = estimator.evaluate(trustedDevices: [device], now: 15, config: config)
        XCTAssertEqual(gate.evaluate(state: gap.overall, telemetry: gap.telemetry, now: 15, hidIdle: 100,
            scanHealthy: true, screenLocked: false, enabled: true), .uncertain)
        let lost = estimator.evaluate(trustedDevices: [device], now: 61, config: config)
        XCTAssertEqual(lost.overall, .away)
        XCTAssertEqual(gate.evaluate(state: lost.overall, telemetry: lost.telemetry, now: 61, hidIdle: 30,
            scanHealthy: true, screenLocked: false, enabled: true), .extendedProtection)
        XCTAssertEqual(gate.evaluate(state: lost.overall, telemetry: lost.telemetry, now: 91, hidIdle: 91,
            scanHealthy: true, screenLocked: false, enabled: true), .eligible)
        XCTAssertEqual(gate.evaluate(state: lost.overall, telemetry: lost.telemetry, now: 92, hidIdle: 92,
            scanHealthy: false, screenLocked: false, enabled: true), .unavailable)
        XCTAssertEqual(gate.evaluate(state: lost.overall, telemetry: lost.telemetry, now: 93, hidIdle: 93,
            scanHealthy: true, screenLocked: false, enabled: true), .notArmed)
    }

    func testPolicyCannotAutomaticallyLockOnRawTransitionWithoutIndependentAuthorization() {
        let input = PresencePolicyInput(previousState: .near, currentState: .away,
            isScreenLocked: false, isDisplayAsleep: false, isSystemAsleep: false, isManualLockGuarded: true,
            lastWakeTimestamp: nil, now: 100, config: PresenceConfig())
        let decision = PresencePolicyEngine.evaluate(input)
        XCTAssertTrue(decision.actions.isEmpty)
        XCTAssertFalse(decision.clearManualLockGuard)
    }

    func testManualLockHeuristic() {
        XCTAssertFalse(PresencePolicyEngine.isLikelyManualLock(wasTriggeredByFinderX: true, hidIdleSeconds: 0.2))
        XCTAssertTrue(PresencePolicyEngine.isLikelyManualLock(wasTriggeredByFinderX: false, hidIdleSeconds: 1.5))
        XCTAssertFalse(PresencePolicyEngine.isLikelyManualLock(wasTriggeredByFinderX: false, hidIdleSeconds: 30.0))
    }
}
