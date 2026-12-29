import AppKit
import Foundation
import XCTest
@testable import FinderX

/// Production session coordinator + estimator + independent action gate.
/// These tests never invoke the system lock API, change settings or use BLE.
final class PresenceSessionLockTests: XCTestCase {
    private let a = PresenceTrustedDevice(name: "Fixture A", peripheralUUID: "fixture-a")
    private let b = PresenceTrustedDevice(name: "Fixture B", peripheralUUID: "fixture-b")

    private func sample(_ device: PresenceTrustedDevice, _ state: PresenceState,
                        _ evidence: PresenceSignalEvidence, age: Double = 0,
                        strong: Bool = false) -> PresenceTrustedDeviceTelemetry {
        let rssi = state == .near ? -52 : -88
        return .init(device: device, rawRSSI: rssi, smoothedRSSI: Double(rssi),
                     state: state, lastSeen: nil, isTimedOut: evidence == .signalGap || evidence == .lossConfirmed,
                     evidence: evidence, ageSeconds: age, intervalP90: 2,
                     strongNearPacket: strong)
    }

    private func step(_ gate: inout PresenceSessionAutoLockGate, _ state: PresenceState,
                      _ devices: [PresenceTrustedDeviceTelemetry], at t: Double,
                      idle: Double? = nil, healthy: Bool = true, locked: Bool = false,
                      enabled: Bool = true, mode: PresenceDeviceMatchMode = .allTrustedNear,
                      protection: Double = 5) -> PresenceLockStatus {
        gate.evaluate(state: state, telemetry: devices, now: t,
                      hidIdle: idle ?? t, scanHealthy: healthy, screenLocked: locked,
                      enabled: enabled, protectionSeconds: protection, matchMode: mode)
    }

    func testForgottenDeviceDoesNotBlockEitherRuleOrShortenDepartureProtection() throws {
        for mode in PresenceDeviceMatchMode.allCases {
            for delay in PresenceDepartureProtection.options {
                for absentBroadcasts in [false, true] {
                    let config = PresenceConfig(matchMode: mode, departureProtectionSeconds: Double(delay))
                    let estimator = ProximityEstimator(timeConstant: 0.5)
                    var gate = PresenceSessionAutoLockGate()
                    gate.reset(at: 0)
                    var firstAway: Int?
                    var eligible: [Int] = []
                    var sawArmed = false
                    for t in 1...100 {
                        estimator.ingest(deviceID: a.id, rawRSSI: t < 35 ? -50 : -90,
                                         timestamp: Double(t), config: config)
                        if absentBroadcasts {
                            estimator.ingest(deviceID: b.id, rawRSSI: -89, timestamp: Double(t), config: config)
                        }
                        let raw = estimator.evaluate(trustedDevices: [a,b], now: Double(t), config: config)
                        let status = step(&gate, raw.overall, raw.telemetry, at: Double(t), mode: mode,
                                          protection: Double(delay))
                        if t < 35 {
                            XCTAssertNotEqual(status, .eligible)
                            if status == .present {
                                sawArmed = true
                                XCTAssertEqual(gate.session.monitoredDeviceIDs, [a.id])
                            }
                        }
                        if gate.session.state == .away && firstAway == nil { firstAway = t }
                        if status == .eligible {
                            XCTAssertEqual(gate.timing?.evidence, .measured)
                            XCTAssertEqual(gate.timing?.requiredDelay, Double(delay))
                            eligible.append(t)
                            gate.markAttempted()
                        }
                    }
                    XCTAssertTrue(sawArmed)
                    XCTAssertEqual(eligible, [(try XCTUnwrap(firstAway)) + delay],
                                   "\(mode) / \(delay)s / absent broadcasts \(absentBroadcasts)")
                }
            }
        }
    }

    func testLoggedUnlockWithOnePeerAwayRearmsFromFreshNearOnly() {
        // 19:40:52 unlock; D2 continued weak; D1 was strongly near at 19:40:57.
        // The old strict gate would remain notArmed indefinitely.
        var gate = PresenceSessionAutoLockGate()
        gate.reset(at: 52)
        let awayA = sample(a,.away,.weakConfirmed), awayB = sample(b,.away,.weakConfirmed)
        let nearA = sample(a,.near,.near,strong:true), nearB = sample(b,.near,.near,strong:true)
        XCTAssertEqual(step(&gate,.away,[awayA,awayB],at:53,idle:100), .notArmed)
        XCTAssertEqual(step(&gate,.away,[nearA,awayB],at:57,idle:0.7), .notArmed)
        XCTAssertEqual(step(&gate,.away,[sample(a,.near,.near,age:1,strong:true),awayB],at:58,idle:1.7), .notArmed,
                       "Polling the same receipt is not a second observation")
        XCTAssertEqual(step(&gate,.away,[nearA,awayB],at:59,idle:2.7), .present)
        XCTAssertEqual(gate.session.monitoredDeviceIDs,[a.id])
        XCTAssertEqual(gate.session.state,.near)
        for t in [60.0, 70, 120, 180] {
            XCTAssertEqual(step(&gate,.away,[nearA,awayB],at:t,idle:99), .present)
        }
        // B returns: both join, and a new B departure restores strict semantics.
        XCTAssertEqual(step(&gate,.near,[nearA,nearB],at:181), .present)
        XCTAssertEqual(step(&gate,.near,[nearA,nearB],at:182), .present)
        XCTAssertEqual(gate.session.monitoredDeviceIDs,[a.id,b.id])
        XCTAssertEqual(step(&gate,.away,[nearA,awayB],at:190), .confirming)
        XCTAssertEqual(gate.session.progress,.init(confirmationRemaining:5,idleRemaining:0))
        XCTAssertEqual(step(&gate,.away,[nearA,awayB],at:192), .confirming)
        XCTAssertEqual(gate.session.progress,.init(confirmationRemaining:3,idleRemaining:0))
        XCTAssertEqual(step(&gate,.away,[nearA,awayB],at:195), .eligible)
    }

    func testAuthorizedVisitorUnlockWithoutDevicesNeverRelocksSameDeparture() {
        for mode in PresenceDeviceMatchMode.allCases {
            var gate = PresenceSessionAutoLockGate()
            let weak = [sample(a,.away,.weakConfirmed),sample(b,.away,.weakConfirmed)]
            let lost = [sample(a,.away,.lossConfirmed,age:100),sample(b,.away,.lossConfirmed,age:100)]
            gate.reset(at: 100)
            for t in 101...1800 {
                let devices = t < 120 ? weak : lost
                // Include idle, active typing and an extended reading pause.
                let idle = t.isMultiple(of: 10) ? 0.1 : Double(t-100)
                XCTAssertEqual(step(&gate,.away,devices,at:Double(t),idle:idle,mode:mode), .notArmed)
                XCTAssertTrue(gate.session.monitoredDeviceIDs.isEmpty)
                XCTAssertNil(gate.timing)
            }
        }
    }

    func testUnlockCannotReuseStaleNearOrArmFromOneRepeatedPacket() {
        var gate = PresenceSessionAutoLockGate()
        let awayB = sample(b,.away,.weakConfirmed)
        gate.reset(at: 100)
        for t in [101.0,102,103] {
            XCTAssertEqual(step(&gate,.away,[sample(a,.near,.near,age:t-99,strong:true),awayB],at:t), .notArmed)
        }
        XCTAssertEqual(step(&gate,.away,[sample(a,.near,.near,strong:true),awayB],at:104), .notArmed)
        for t in [104.1,104.5,105,106] {
            XCTAssertEqual(step(&gate,.away,[sample(a,.near,.near,age:t-104,strong:true),awayB],at:t), .notArmed)
        }
        // Nonqualifying weak receipt cancels the candidate.
        XCTAssertEqual(step(&gate,.away,[sample(a,.near,.weakPending),awayB],at:106.1), .notArmed)
        XCTAssertEqual(step(&gate,.away,[sample(a,.near,.near,strong:true),awayB],at:107), .notArmed)
        XCTAssertEqual(step(&gate,.away,[sample(a,.near,.near,strong:true),awayB],at:108), .present)
        XCTAssertEqual(gate.session.monitoredDeviceIDs,[a.id])
    }

    func testSparseWearableRearmsOnlyOnSecondFreshReceiptWithinAdaptiveCadence() {
        var gate = PresenceSessionAutoLockGate()
        let absent = sample(b,.away,.weakConfirmed)
        gate.reset(at:0)
        func wearable(_ age:Double) -> PresenceTrustedDeviceTelemetry {
            var t=sample(a,.near,.near,age:age,strong:true)
            t.intervalP90=20; t.softLossSeconds=60
            return t
        }
        XCTAssertEqual(step(&gate,.away,[wearable(0),absent],at:1),.notArmed)
        for t in 2...20 {
            XCTAssertEqual(step(&gate,.away,[wearable(Double(t-1)),absent],at:Double(t)),.notArmed)
        }
        XCTAssertEqual(step(&gate,.away,[wearable(0),absent],at:21),.present)
        XCTAssertEqual(gate.session.monitoredDeviceIDs,[a.id])
    }

    func testBothNewlyEnrolledPeersPreserveAcceleratedJointLossSafeguards() {
        for delay in PresenceDepartureProtection.options {
            for healthy in [true,false] {
                let config=PresenceConfig(matchMode:.allTrustedNear,departureProtectionSeconds:Double(delay))
                let estimator=ProximityEstimator()
                var gate=PresenceSessionAutoLockGate()
                gate.reset(at:0)
                var locks:[Int]=[]
                for t in 1...60 {
                    if t<=15 {
                        estimator.ingest(deviceID:a.id,rawRSSI:-50,timestamp:Double(t),config:config)
                        estimator.ingest(deviceID:b.id,rawRSSI:-52,timestamp:Double(t),config:config)
                    }
                    let raw=estimator.evaluate(trustedDevices:[a,b],now:Double(t),config:config)
                    let status=gate.evaluate(state:raw.overall,telemetry:raw.telemetry,now:Double(t),
                        hidIdle:Double(t),scanHealthy:healthy || t<31,screenLocked:false,enabled:true,
                        protectionSeconds:Double(delay),matchMode:.allTrustedNear,otherAdvertisementTime:Double(t)-0.1)
                    if t==15 {XCTAssertEqual(gate.session.monitoredDeviceIDs,[a.id,b.id])}
                    if status == .eligible {
                        XCTAssertEqual(gate.timing?.evidence,.dualSignalGap)
                        locks.append(t);gate.markAttempted()
                    }
                }
                XCTAssertEqual(locks,healthy ? [30+delay]:[])
            }
        }
    }

    func testNewlyReturnedPeerVetoesAnyModeImmediatelyBeforeEnrollment() {
        var gate = PresenceSessionAutoLockGate()
        let nearA = sample(a,.near,.near,strong:true), nearB = sample(b,.near,.near,strong:true)
        let weakA = sample(a,.away,.weakConfirmed), weakB = sample(b,.away,.weakConfirmed)
        gate.reset(at:0)
        XCTAssertEqual(step(&gate,.near,[nearA,weakB],at:1,mode:.anyTrustedNear),.notArmed)
        XCTAssertEqual(step(&gate,.near,[nearA,weakB],at:2,mode:.anyTrustedNear),.present)
        XCTAssertEqual(step(&gate,.away,[weakA,weakB],at:10,mode:.anyTrustedNear),.confirming)
        XCTAssertEqual(step(&gate,.near,[weakA,nearB],at:15,mode:.anyTrustedNear),.deviceConflict)
        XCTAssertFalse(gate.session.monitoredDeviceIDs.contains(b.id))
        XCTAssertNil(gate.timing)
        XCTAssertEqual(step(&gate,.away,[weakA,weakB],at:16,mode:.anyTrustedNear),.notArmed,
                       "A brief returning signal cannot restart the old departure")
        XCTAssertEqual(step(&gate,.near,[weakA,nearB],at:17,mode:.anyTrustedNear),.notArmed)
        XCTAssertEqual(step(&gate,.near,[weakA,nearB],at:18,mode:.anyTrustedNear),.present)
        XCTAssertEqual(gate.session.monitoredDeviceIDs,[b.id])
        XCTAssertEqual(step(&gate,.near,[weakA,nearB],at:30,mode:.anyTrustedNear),.present)
        XCTAssertEqual(step(&gate,.away,[weakA,weakB],at:40,mode:.anyTrustedNear),.confirming)
        XCTAssertEqual(step(&gate,.away,[weakA,weakB],at:45,mode:.anyTrustedNear),.eligible)
    }

    func testHIDCancellationConsumesOldWitnessAndRearmsRemainingPeer() {
        var gate = PresenceSessionAutoLockGate()
        let nearA = sample(a,.near,.near,strong:true), nearB = sample(b,.near,.near,strong:true)
        let weakA = sample(a,.away,.weakConfirmed), weakB = sample(b,.away,.weakConfirmed)
        gate.reset(at:0)
        _ = step(&gate,.near,[nearA,nearB],at:1,idle:0)
        XCTAssertEqual(step(&gate,.near,[nearA,nearB],at:2,idle:0),.present)
        XCTAssertEqual(step(&gate,.away,[weakA,nearB],at:10,idle:10),.confirming)
        XCTAssertEqual(step(&gate,.away,[weakA,nearB],at:12,idle:0.1),.activityVeto)
        XCTAssertTrue(gate.session.monitoredDeviceIDs.isEmpty)
        XCTAssertEqual(step(&gate,.away,[weakA,nearB],at:13,idle:0),.activityVeto)
        XCTAssertEqual(step(&gate,.away,[weakA,nearB],at:14,idle:0),.present)
        XCTAssertEqual(gate.session.monitoredDeviceIDs,[b.id])
        XCTAssertEqual(step(&gate,.away,[weakA,nearB],at:100,idle:86),.present)
        XCTAssertEqual(step(&gate,.away,[weakA,weakB],at:105,idle:91),.confirming)
        XCTAssertEqual(step(&gate,.away,[weakA,weakB],at:110,idle:96),.eligible)
        gate.markAttempted()
        XCTAssertEqual(step(&gate,.away,[weakA,weakB],at:111,idle:97),.alreadyAttempted)
        // A real lock/unlock starts a new session: not the same away episode.
        XCTAssertEqual(step(&gate,.away,[weakA,weakB],at:112,locked:true),.screenLocked)
        gate.reset(at:113)
        XCTAssertEqual(step(&gate,.away,[weakA,weakB],at:120,idle:999),.notArmed)
    }

    func testSingleArmedPeerLossKeepsLongProtectionAndScannerOutageResets() {
        var gate = PresenceSessionAutoLockGate()
        let nearA = sample(a,.near,.near,strong:true), absent = sample(b,.unknown,.waiting)
        let lost = sample(a,.away,.lossConfirmed,age:65)
        gate.reset(at:0)
        _ = step(&gate,.unknown,[nearA,absent],at:1)
        XCTAssertEqual(step(&gate,.unknown,[nearA,absent],at:2),.present)
        for t in [67.0,72,89,96] {
            XCTAssertEqual(step(&gate,.away,[lost,absent],at:t),.extendedProtection)
        }
        XCTAssertEqual(gate.timing?.requiredDelay,30)
        XCTAssertEqual(gate.timing?.requiredIdle,90)
        XCTAssertEqual(step(&gate,.away,[lost,absent],at:97),.eligible)
        XCTAssertEqual(step(&gate,.unknown,[lost,absent],at:98,healthy:false),.unavailable)
        XCTAssertEqual(step(&gate,.away,[lost,absent],at:99),.notArmed)
    }

    func testScreenLockAndConfigurationChangeCanNeverEnrollStaleDevices() {
        var gate = PresenceSessionAutoLockGate()
        let nearA = sample(a,.near,.near,strong:true), nearB = sample(b,.near,.near,strong:true)
        let weakA = sample(a,.away,.weakConfirmed), weakB = sample(b,.away,.weakConfirmed)
        gate.reset(at:0)
        for t in 1...20 {
            XCTAssertEqual(step(&gate,.near,[nearA,nearB],at:Double(t),locked:true),.screenLocked)
            XCTAssertTrue(gate.session.monitoredDeviceIDs.isEmpty)
        }
        XCTAssertEqual(step(&gate,.away,[weakA,weakB],at:21),.notArmed)
        _ = step(&gate,.near,[nearA,nearB],at:22)
        XCTAssertEqual(step(&gate,.near,[nearA,nearB],at:23),.present)
        XCTAssertEqual(step(&gate,.away,[weakA],at:24),.notArmed,"Device removal is not departure")
        XCTAssertEqual(step(&gate,.away,[weakA],at:70,mode:.anyTrustedNear),.notArmed,"Mode change is not departure")
        XCTAssertEqual(step(&gate,.away,[weakA],at:71,enabled:false),.disabled)
        XCTAssertEqual(step(&gate,.away,[weakA],at:72),.notArmed)
        XCTAssertEqual(step(&gate,.near,[nearA,nearA],at:73),.notArmed,"Duplicate identity cannot arm")
    }

    @MainActor
    func testNativePresenceStatusExplainsPausedAndPartialSessionWithoutContradiction() throws {
        _ = NSApplication.shared
        let view=PresenceSettingsView.layoutFixture()
        let weakA=sample(a,.away,.weakConfirmed), weakB=sample(b,.away,.weakConfirmed)
        let nearA=sample(a,.near,.near,strong:true)
        func snapshot(_ status: PresenceLockStatus, _ session: PresenceLockSession,
                      _ devices: [PresenceTrustedDeviceTelemetry]) -> PresenceRuntimeSnapshot {
            .init(isEnabled:true,isScanning:true,isBluetoothAuthorized:true,isBluetoothPoweredOn:true,
                  bluetoothStateDescription:"Bluetooth ready",overallState:.away,isScreenLocked:false,
                  isManualLockGuarded:false,trustedTelemetry:devices,discoveredDevices:[],
                  lastEventSummary:nil,lockStatus:status,lockSession:session)
        }
        for width: CGFloat in [500,680,1000] {
            view.frame=NSRect(x:0,y:0,width:width,height:700)
            for appearance in [NSAppearance.Name.aqua,.darkAqua] {
                view.appearance=NSAppearance(named:appearance)
                view.renderLayoutFixture(snapshot(.notArmed,.init(),[weakA,weakB]),trusted:[a,b])
                XCTAssertEqual(view.layoutFixtureStatus.stringValue,PresenceLockStatus.notArmed.title)
                XCTAssertFalse(view.layoutFixtureStatus.stringValue.hasPrefix(PresenceState.away.title))
                XCTAssertEqual(view.layoutFixtureStatus.textColor,.secondaryLabelColor)
                let partial=PresenceLockSession(monitoredDeviceIDs:[a.id],state:.near)
                view.renderLayoutFixture(snapshot(.present,partial,[nearA,weakB]),trusted:[a,b])
                XCTAssertTrue(view.layoutFixtureStatus.stringValue.contains("1/2"))
                XCTAssertTrue(view.layoutFixtureStatus.stringValue.contains(PresenceLockStatus.present.title))
                XCTAssertFalse(view.layoutFixtureStatus.stringValue.hasPrefix(PresenceState.away.title))
                XCTAssertEqual(view.layoutFixtureStatus.textColor,.systemGreen)
                view.layoutSubtreeIfNeeded()
                XCTAssertFalse(view.layoutFixtureStatus.isHidden)
                let confirming=PresenceLockSession(monitoredDeviceIDs:[a.id],state:.away,
                    progress:.init(confirmationRemaining:3,idleRemaining:2))
                view.renderLayoutFixture(snapshot(.confirming,confirming,[weakA,weakB]),trusted:[a,b])
                XCTAssertTrue(view.layoutFixtureStatus.stringValue.contains("3s"))
                XCTAssertTrue(view.layoutFixtureStatus.stringValue.contains("2s"))
                view.renderLayoutFixture(snapshot(.activityVeto,.init(),[weakA,weakB]),trusted:[a,b])
                XCTAssertTrue(view.layoutFixtureStatus.stringValue.contains(PresenceLockStatus.activityVeto.title))
            }
        }
    }

    func testSessionAuthorizationUsesScopedStateButWakeUsesPhysicalState() {
        let config = PresenceConfig(matchMode:.anyTrustedNear,wakeOnApproachEnabled:true)
        // Registered B has never been seen, so the raw aggregate stays unknown
        // although the sole armed A has measured departure.
        var input = PresencePolicyInput(previousState:.near,currentState:.unknown,isScreenLocked:false,
            isDisplayAsleep:false,isSystemAsleep:false,isManualLockGuarded:false,
            lastWakeTimestamp:nil,now:100,config:config,autoLockAuthorized:true,
            autoLockEvidence:.measured,autoLockState:.away)
        XCTAssertEqual(PresencePolicyEngine.evaluate(input).actions,[.lockScreen(pauseMedia:false)])
        input.autoLockAuthorized=false
        XCTAssertTrue(PresencePolicyEngine.evaluate(input).actions.isEmpty)
        input.autoLockAuthorized=true
        input.autoLockState = .near
        XCTAssertTrue(PresencePolicyEngine.evaluate(input).actions.isEmpty)
        // Scoped presence does not pretend the registered physical aggregate
        // is near while locked or cause a display wake.
        let locked = PresencePolicyInput(previousState:.away,currentState:.unknown,isScreenLocked:true,
            isDisplayAsleep:true,isSystemAsleep:false,isManualLockGuarded:false,
            lastWakeTimestamp:nil,now:101,config:config,autoLockState:.near)
        XCTAssertTrue(PresencePolicyEngine.evaluate(locked).actions.isEmpty)
    }
}
