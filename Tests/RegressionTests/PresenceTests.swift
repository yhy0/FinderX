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

    func testObservedWaterBreakDualSilenceAndOneWeakPacketRemainsLossProtection() {
        // Replays logged estimator snapshots, not inferred raw BLE packets. Both
        // peers were nearby, their broadcasts went quiet within roughly 3.3s,
        // and one peer later returned exactly one independent -90 dBm sample.
        // Protect the existing distinction between radio loss and measured
        // departure: this historical miss is not a failed system lock call.
        let first = makeDevice(name: "Fixture A"), second = makeDevice(name: "Fixture B")
        func snapshot(_ device: PresenceTrustedDevice, raw: Int, state: PresenceState,
                      evidence: PresenceSignalEvidence, age: Double,
                      weakSamples: Int = 0) -> PresenceTrustedDeviceTelemetry {
            .init(device: device, rawRSSI: raw, smoothedRSSI: Double(raw), state: state,
                  lastSeen: nil, isTimedOut: evidence == .signalGap || evidence == .lossConfirmed,
                  evidence: evidence, ageSeconds: age, weakSamples: weakSamples)
        }
        var gate = PresenceAutoLockGate()
        func step(_ now: Double, idle: Double, state: PresenceState,
                  _ devices: [PresenceTrustedDeviceTelemetry]) -> PresenceLockStatus {
            gate.evaluate(state: state, telemetry: devices, now: now, hidIdle: idle,
                          scanHealthy: true, screenLocked: false, enabled: true,
                          protectionSeconds: 5, matchMode: .allTrustedNear)
        }
        let nearA = snapshot(first, raw: -52, state: .near, evidence: .near, age: 1)
        let nearB = snapshot(second, raw: -60, state: .near, evidence: .near, age: 1)
        XCTAssertEqual(step(0, idle: 0, state: .near, [nearA, nearB]), .present)
        let gapA = snapshot(first, raw: -52, state: .unknown, evidence: .signalGap, age: 33.6)
        let gapB = snapshot(second, raw: -60, state: .unknown, evidence: .signalGap, age: 30.3)
        XCTAssertEqual(step(36.6, idle: 36.6, state: .unknown, [gapA, gapB]), .uncertain)
        let weakA = snapshot(first, raw: -90, state: .unknown, evidence: .weakPending, age: 0, weakSamples: 1)
        let lateGapB = snapshot(second, raw: -60, state: .unknown, evidence: .signalGap, age: 57.3)
        XCTAssertEqual(step(63.6, idle: 63.6, state: .unknown, [weakA, lateGapB]), .uncertain)
        let pendingA = snapshot(first, raw: -90, state: .unknown, evidence: .weakPending, age: 3, weakSamples: 1)
        let lostB = snapshot(second, raw: -60, state: .away, evidence: .lossConfirmed, age: 60.3)
        XCTAssertEqual(step(66.6, idle: 66.6, state: .away, [pendingA, lostB]), .extendedProtection)
        XCTAssertEqual(gate.timing?.evidence, .loss)
        XCTAssertEqual(gate.timing?.requiredDelay, 30)
        XCTAssertEqual(gate.timing?.requiredIdle, 90)
        let deadbandA = snapshot(first, raw: -73, state: .unknown, evidence: .deadband, age: 2.3)
        let stillLostB = snapshot(second, raw: -60, state: .away, evidence: .lossConfirmed, age: 79.4)
        XCTAssertEqual(step(85.7, idle: 85.7, state: .away, [deadbandA, stillLostB]), .extendedProtection)
        XCTAssertEqual(gate.timing?.confirmedAge ?? -1, 19.1, accuracy: 0.01)
        let returningB = snapshot(second, raw: -55, state: .unknown, evidence: .deadband, age: 0)
        XCTAssertEqual(step(87.6, idle: 87.6, state: .unknown, [deadbandA, returningB]), .uncertain)
        XCTAssertNil(gate.timing)
        XCTAssertEqual(step(91.6, idle: 0.6, state: .near, [nearA, nearB]), .present)
    }

    private enum CorroboratedFixtureCase: CaseIterable, Hashable {
        case waterBreak, bothSilent, freshWeakAfterJointGap, onePeerAtDesk, sharedScannerStall,
             missingAmbientReceipts, midReturnInBurst, peerReappearance, inputDuringGap,
             unknownIdle, staleWeakReceipt, singlePeer, anyDeviceMode,
             missingEvaluation, noPriorJointNear, nonSimultaneousGaps
    }

    private func replayCorroboratedFixture(_ scenario: CorroboratedFixtureCase,
                                            protection: Double = 5) -> (eligible: [Int], firstEvidence: PresenceAutoLockGate.EvidenceKind?) {
        // Relative to the last real input in the reported water break:
        // last near packets around +3.0/+6.3s; the earlier soft loss at
        // +27.3s, the second around +36s; -90 dBm at +63.6s; the silent
        // peer's 60s hard loss at +66.3s; reappearance around +87.6s.
        // The source log contains snapshots, not individual advertisements.
        // Recreate the measured cadence and assume continuous independent
        // scan traffic only for cases expressly testing that healthy condition.
        let estimator = ProximityEstimator(), first = makeDevice(name: "Fixture A"), second = makeDevice(name: "Fixture B")
        let config = PresenceConfig(matchMode: scenario == .anyDeviceMode ? .anyTrustedNear : .allTrustedNear,
                                    departureProtectionSeconds: protection)
        let devices = scenario == .singlePeer ? [first] : [first, second]
        var gate = PresenceAutoLockGate()
        var eligible: [Int] = []
        var evidence: PresenceAutoLockGate.EvidenceKind?
        let origin: Double = 200
        func ingest(_ device: PresenceTrustedDevice, _ raw: Int, _ t: Double) {
            estimator.ingest(deviceID: device.id, rawRSSI: raw, timestamp: origin + t, config: config)
        }
        // A close initial burst independently confirms near, then mixed
        // normal intervals establish realistic gap windows without relying
        // on the user's actual device identities.
        for t in [-60.0, -58, -56, -48, -40, -32, -24, -16, -8, 0, 3] {
            ingest(first, -52, t)
        }
        if scenario != .noPriorJointNear {
            for t in [-60.0, -58, -56, -46, -36, -26, -16, -6, 4, 6.3] {
                ingest(second, -60, t)
            }
        }
        // Establish gate's joint near episode at the last nearby evidence.
        let initial = estimator.evaluate(trustedDevices: devices, now: origin + 7, config: config)
        _ = gate.evaluate(state: initial.overall, telemetry: initial.telemetry, now: origin + 7,
                          hidIdle: 7, scanHealthy: true, screenLocked: false, enabled: true,
                          protectionSeconds: protection, matchMode: config.matchMode,
                          otherAdvertisementTime: origin + 6)

        // The 1s production evaluation stream must actually see both soft gaps
        // before the extreme receipt; do not backdate a decision across a gap.
        for t in 8...85 {
            if scenario == .onePeerAtDesk && t.isMultiple(of: 3) { ingest(second, -52, Double(t)) }
            if scenario == .nonSimultaneousGaps && t <= 25 && t.isMultiple(of: 5) { ingest(second, -52, Double(t)) }
            if scenario == .noPriorJointNear && t == 33 { ingest(second, -60, Double(t)) }
            let weakAt = (scenario == .freshWeakAfterJointGap || scenario == .staleWeakReceipt) ? 38 : 64
            if scenario != .bothSilent && t == weakAt { ingest(first, -90, Double(t)) }
            if scenario == .midReturnInBurst && t == 39 {
                ingest(first, -60, Double(t) - 0.1)
                ingest(first, -90, Double(t))
            }
            if scenario == .peerReappearance && t == 40 { ingest(second, -52, Double(t)) }
            if scenario == .missingEvaluation && (38...49).contains(t) { continue }
            let now = origin + Double(t)
            let result = estimator.evaluate(trustedDevices: devices, now: now, config: config)
            // Still initially healthy when both hit their soft deadline, but
            // the missing-ambient case cannot prove a new receipt during guard.
            let ambient = scenario == .missingAmbientReceipts && t >= 35 ? origin + 35 :
                origin + Double(t - t % 5)
            let idle: TimeInterval? = scenario == .unknownIdle && t == 39 ? nil :
                scenario == .inputDuringGap && t >= 39 ? Double(t - 39) : Double(t)
            let status = gate.evaluate(state: result.overall, telemetry: result.telemetry, now: now, hidIdle: idle,
                scanHealthy: !(scenario == .sharedScannerStall && t == 39),
                screenLocked: false, enabled: true, protectionSeconds: protection,
                matchMode: config.matchMode, otherAdvertisementTime: ambient)
            if status == .eligible {
                eligible.append(t)
                evidence = evidence ?? gate.timing?.evidence
                // The action path rechecks the same snapshot immediately; it
                // must not inherit or consume eligibility merely by checking.
                XCTAssertEqual(gate.evaluate(state: result.overall, telemetry: result.telemetry, now: now,
                    hidIdle: idle, scanHealthy: true, screenLocked: false, enabled: true, protectionSeconds: protection,
                    matchMode: config.matchMode, otherAdvertisementTime: ambient), .eligible)
                gate.markAttempted()
            }
        }
        return (eligible, evidence)
    }

    func testCorroboratedWaterBreakUsesSelectedDelayAfterBothAdaptiveSoftGaps() {
        // Source had no weak receipt until +63.6s; do not invent earlier
        // measured attenuation. Joint soft gaps + independent live ambient
        // traffic provide a distinct strict-mode confirmation before that.
        for protection in [5.0, 10, 15] {
            let result = replayCorroboratedFixture(.waterBreak, protection: protection)
            XCTAssertEqual(result.firstEvidence, .dualSignalGap)
            XCTAssertEqual(result.eligible, [37 + Int(protection)])
        }
        let purelySilent = replayCorroboratedFixture(.bothSilent)
        XCTAssertEqual(purelySilent.firstEvidence, .dualSignalGap)
        XCTAssertEqual(purelySilent.eligible, [42])
    }

    func testCorroboratedFreshExtremeReceiptRestartsSelectedGuard() {
        let result = replayCorroboratedFixture(.freshWeakAfterJointGap)
        XCTAssertEqual(result.firstEvidence, .corroboratedLoss)
        XCTAssertEqual(result.eligible, [43], "New real weak receipt starts its own protection interval")
    }

    func testCorroboratedWaterBreakDoesNotRelaxOrdinaryLossAndActivitySafety() {
        let positiveCases: Set<CorroboratedFixtureCase> = [.waterBreak, .bothSilent, .freshWeakAfterJointGap]
        for scenario in CorroboratedFixtureCase.allCases where !positiveCases.contains(scenario) {
            // An old weak receipt cannot be promoted when a longer preferred
            // guard needs fresh independent samples to remain qualifying.
            let protection = scenario == .staleWeakReceipt ? 10.0 : 5.0
            let result = replayCorroboratedFixture(scenario, protection: protection)
            XCTAssertTrue(result.eligible.isEmpty, "Do not authorize early lock: \(scenario)")
        }
    }

    private enum WeakGapScenario: CaseIterable {
        case departure, quietRoom, strongSilence, oneWeakBucket, burst, recovery, input,
             inputDuringGuard, midReturnInBurst, weakRefreshDuringGuard,
             scannerFailed, peerMissing, peerWeak, schedulerStall,
             noPriorNear, anyMode, singleDevice, afterManualLock, peerIDChanged, missingIdle
    }

    private func replayWeakGap(_ scenario: WeakGapScenario, protection: Double = 5, returnAt: Int = 69) -> [Int] {
        let estimator = ProximityEstimator(), phone = makeDevice(name: "Phone"), watch = makeDevice(name: "Watch")
        let replacement = makeDevice(name: "Replacement")
        let config = PresenceConfig(
            matchMode: scenario == .anyMode ? .anyTrustedNear : .allTrustedNear,
            departureProtectionSeconds: protection)
        var gate = PresenceAutoLockGate()
        var locks: [Int] = []
        let origin = 200.0
        func sample(_ device: PresenceTrustedDevice, _ raw: Int, _ t: Double) {
            estimator.ingest(deviceID: device.id, rawRSSI: raw, timestamp: origin + t, config: config)
        }
        // Learn sparse normal Watch advertisements; no inferred individual
        // packets from the source log. Two independent weak buckets follow.
        if scenario != .noPriorNear {
            for t in [-100.0, -99, -97, -89, -81, -73, -56, -36, -16, -1] { sample(watch, -60, t) }
        }
        for t in [-4.0, -2, 0] { sample(phone, -55, t) }
        for t in 0...75 {
            if t.isMultiple(of: 3) && !(scenario == .peerMissing && t >= 30) && !(scenario == .peerWeak && t >= 36) {
                sample(phone, scenario == .peerWeak && t >= 30 ? -80 : -55, Double(t))
            }
            if t == 24 && scenario != .strongSilence { sample(watch, -75, 24) }
            if t == 25 && scenario != .strongSilence && scenario != .oneWeakBucket {
                sample(watch, -76, scenario == .burst ? 24.1 : 25)
            }
            if (scenario == .recovery && t == 58) || t == returnAt { sample(watch, -60, Double(t)) }
            if scenario == .midReturnInBurst && t == 58 {
                sample(watch, -60, 57.9)
                sample(watch, -76, 58)
            }
            if scenario == .weakRefreshDuringGuard && t == 58 { sample(watch, -76, 58) }
            if scenario == .schedulerStall && (35...45).contains(t) { continue }
            let devices = scenario == .singleDevice ? [watch] :
                scenario == .peerIDChanged && t >= 57 ? [replacement, watch] : [phone, watch]
            let now = origin + Double(t)
            let result = estimator.evaluate(trustedDevices: devices, now: now, config: config)
            let idle: Double? = scenario == .missingIdle && t == 57 ? nil :
                scenario == .input && t >= 38 ? Double(t - 38) :
                scenario == .inputDuringGuard && t >= 58 ? Double(t - 58) : Double(t)
            let ambient: Double? = scenario == .quietRoom ? nil : now
            let status = gate.evaluate(state: result.overall, telemetry: result.telemetry,
                now: now, hidIdle: idle, scanHealthy: !(scenario == .scannerFailed && t == 50),
                screenLocked: scenario == .afterManualLock && (45...57).contains(t), enabled: true,
                protectionSeconds: protection, matchMode: config.matchMode, otherAdvertisementTime: ambient)
            if status == .eligible {
                XCTAssertEqual(gate.timing?.evidence, .singleWeakGap)
                let policy = PresencePolicyEngine.evaluate(.init(previousState: .near, currentState: result.overall,
                    isScreenLocked: false, isDisplayAsleep: false, isSystemAsleep: false,
                    isManualLockGuarded: true, lastWakeTimestamp: nil, now: now, config: config,
                    autoLockAuthorized: true, autoLockEvidence: gate.timing?.evidence))
                XCTAssertEqual(policy.actions, [.lockScreen(pauseMedia: false)])
                XCTAssertFalse(policy.clearManualLockGuard)
                XCTAssertEqual(gate.evaluate(state: result.overall, telemetry: result.telemetry,
                    now: now, hidIdle: idle, scanHealthy: true, screenLocked: false, enabled: true,
                    protectionSeconds: protection, matchMode: config.matchMode, otherAdvertisementTime: ambient), .eligible)
                locks.append(t); gate.markAttempted()
            }
        }
        return locks
    }

    func testWeakGapSingleDeviceDepartureUsesSelectedGuard() {
        for delay in [5.0, 10.0, 15.0] {
            XCTAssertEqual(replayWeakGap(.departure, protection: delay, returnAt: 75), [55 + Int(delay)])
        }
        XCTAssertEqual(replayWeakGap(.quietRoom), [60], "The live trusted peer is sufficient scan corroboration; no third BLE device is required")
        // Returns before the longer selected guard finishes.
        XCTAssertTrue(replayWeakGap(.departure, protection: 15).isEmpty)
    }

    func testWeakGapRejectsFalseLockScenarios() {
        for scenario in WeakGapScenario.allCases where scenario != .departure && scenario != .quietRoom {
            for protection in [5.0, 10, 15] {
                XCTAssertTrue(replayWeakGap(scenario, protection: protection).isEmpty,
                              "False lock: \(scenario), protection \(protection)")
            }
        }
    }

    func testPolicyRequiresExplicitCorroborationToAuthorizeUnknownState() {
        func decision(state: PresenceState, authorized: Bool, evidence: PresenceAutoLockGate.EvidenceKind?,
                      asleep: Bool = false, locked: Bool = false,
                      mode: PresenceDeviceMatchMode = .allTrustedNear) -> PresencePolicyDecision {
            PresencePolicyEngine.evaluate(.init(previousState: .near, currentState: state,
                isScreenLocked: locked, isDisplayAsleep: false, isSystemAsleep: asleep,
                isManualLockGuarded: true, lastWakeTimestamp: nil, now: 100,
                config: .init(matchMode: mode), autoLockAuthorized: authorized,
                autoLockEvidence: evidence))
        }
        XCTAssertTrue(decision(state: .unknown, authorized: true, evidence: nil).actions.isEmpty)
        XCTAssertTrue(decision(state: .unknown, authorized: true, evidence: .loss).actions.isEmpty)
        XCTAssertTrue(decision(state: .unknown, authorized: false, evidence: .dualSignalGap).actions.isEmpty)
        XCTAssertEqual(decision(state: .unknown, authorized: true, evidence: .dualSignalGap).actions, [.lockScreen(pauseMedia: false)])
        XCTAssertFalse(decision(state: .unknown, authorized: true, evidence: .dualSignalGap).clearManualLockGuard)
        XCTAssertEqual(decision(state: .unknown, authorized: true, evidence: .corroboratedLoss).actions, [.lockScreen(pauseMedia: false)])
        XCTAssertTrue(decision(state: .near, authorized: true, evidence: .dualSignalGap).actions.isEmpty)
        XCTAssertTrue(decision(state: .unknown, authorized: true, evidence: .dualSignalGap, asleep: true).actions.isEmpty)
        XCTAssertTrue(decision(state: .unknown, authorized: true, evidence: .dualSignalGap, locked: true).actions.isEmpty)
        XCTAssertEqual(decision(state: .unknown, authorized: true, evidence: .singleWeakGap).actions, [.lockScreen(pauseMedia: false)])
        XCTAssertTrue(decision(state: .unknown, authorized: false, evidence: .singleWeakGap).actions.isEmpty)
        XCTAssertTrue(decision(state: .near, authorized: true, evidence: .singleWeakGap).actions.isEmpty)
        XCTAssertTrue(decision(state: .unknown, authorized: true, evidence: .singleWeakGap, asleep: true).actions.isEmpty)
        XCTAssertTrue(decision(state: .unknown, authorized: true, evidence: .singleWeakGap, locked: true).actions.isEmpty)
        XCTAssertTrue(decision(state: .unknown, authorized: true, evidence: .singleWeakGap, mode: .anyTrustedNear).actions.isEmpty)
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
