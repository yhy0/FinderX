import Foundation
import XCTest
@testable import FinderX

/// Pure fixtures: no Core Bluetooth manager, pairing, live scan, or lock action.
final class PresenceDiscoveryIdentityTests: XCTestCase {
    func testSystemGAPNameWinsOverAdvertisementAliasAndSurvivesAnonymousSamples() {
        let system = PresenceDiscoveryIdentity.resolve(peripheralName: "  My Watch  ", localName: "Accessory")
        XCTAssertEqual(system.name, "My Watch")
        XCTAssertEqual(system.source, .systemPeripheral)
        let advertised = PresenceDiscoveryIdentity.resolve(peripheralName: nil, localName: "Accessory")
        XCTAssertEqual(advertised.source, .advertisement)
        let anonymous = PresenceDiscoveryIdentity.resolve(peripheralName: nil, localName: " ")
        XCTAssertEqual(anonymous.source, .anonymous)
        XCTAssertEqual(system.preferring(anonymous), system)
        XCTAssertEqual(system.preferring(advertised), system)
        XCTAssertEqual(advertised.preferring(system), system)
    }

    func testAnonymousAndSyntheticNamesDoNotBecomeIdentities() {
        for name in ["Apple BLE (BA3E3D)", "BLE-76FA25", "AA:BB:CC:DD:EE:FF", UUID().uuidString, "\n\t"] {
            XCTAssertEqual(PresenceDiscoveryIdentity.resolve(peripheralName: name, localName: nil).source, .anonymous)
        }
        XCTAssertEqual(PresenceDiscoveryIdentity.resolve(peripheralName: "BLE-Keyboard", localName: nil).name, "BLE-Keyboard")
    }

    private func observation(_ id: String, name: String, source: PresenceDeviceNameSource,
                             rssi: Int = -55, trusted: Bool = false) -> PresenceDiscoveredDevice {
        PresenceDiscoveredDevice(peripheralUUID: id, name: name, bluetoothAddress: nil,
                                 rssi: rssi, isAppleDevice: true, lastSeen: Date(), isTrusted: trusted,
                                 nameSource: source)
    }

    func testAnonymousAppleBeaconsNeverCrowdOutNamedCandidates() {
        let noise = (0..<50).map { observation("noise-\($0)", name: "", source: .anonymous, rssi: -35) }
        let phone = observation("phone", name: "My iPhone", source: .systemPeripheral, rssi: -80)
        let watch = observation("watch", name: "Watch", source: .advertisement, rssi: -85)
        let candidates = PresenceDiscoveredDevice.namedCandidates(from: noise + [watch, phone], limit: 2)
        XCTAssertEqual(candidates.map(\.id), ["phone", "watch"])
        XCTAssertTrue(candidates.allSatisfy(\.canBind))
        XCTAssertFalse(noise[0].canBind)
    }

    func testDuplicateNamesAreAmbiguousBeforeTruncationAndCannotBind() {
        let first = observation("a", name: "My Phone", source: .systemPeripheral)
        let second = observation("b", name: "my phone", source: .advertisement, rssi: -33)
        let candidates = PresenceDiscoveredDevice.namedCandidates(from: [first, second], limit: 1)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertTrue(candidates[0].isNameAmbiguous)
        XCTAssertFalse(candidates[0].canBind)
    }

    func testExistingBindingCannotRebindAndSameNameCannotChangeUUID() {
        let trusted = PresenceTrustedDevice(name: "My Watch", peripheralUUID: "known", bluetoothAddress: "AA:BB:CC:DD:EE:FF")
        let named = observation("known", name: trusted.name, source: .trustedBinding, trusted: true)
        XCTAssertFalse(named.canBind)
        XCTAssertNil(PresencePolicyEngine.matchTrustedDevice(peripheralUUID: "other", bluetoothAddress: nil, in: [trusted]))
        XCTAssertEqual(PresencePolicyEngine.matchTrustedDevice(peripheralUUID: "KNOWN", bluetoothAddress: nil, in: [trusted]), 0)
    }
}
