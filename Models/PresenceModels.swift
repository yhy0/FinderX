import Foundation

extension Notification.Name {
    static let finderXPresenceDidChange = Notification.Name("FinderX.PresenceDidChange")
    static let finderXPresenceEvent = Notification.Name("FinderX.PresenceEvent")
}

/// Overall physical proximity state derived from trusted BLE devices.
enum PresenceState: String, Codable, Equatable {
    case unknown
    case near
    case away

    var title: String {
        switch self {
        case .unknown: return L("检测中", "Detecting")
        case .near: return L("在场", "Present")
        case .away: return L("已离开", "Away")
        }
    }

    var symbolName: String {
        switch self {
        case .unknown: return "dot.radiowaves.left.and.right"
        case .near: return "person.crop.circle.badge.checkmark"
        case .away: return "lock.shield"
        }
    }
}

/// Multi-device aggregation rule when multiple trusted devices are bound.
enum PresenceDeviceMatchMode: String, Codable, CaseIterable {
    case anyTrustedNear
    case allTrustedNear

    var title: String {
        switch self {
        case .anyTrustedNear:
            return L("任一可信设备在附近即视为在场（推荐）", "Present if any trusted device is nearby (Recommended)")
        case .allTrustedNear:
            return L("全部可信设备都在附近才视为在场", "Present only when all trusted devices are nearby")
        }
    }
}

/// A user-approved BLE device tracked for presence awareness.
struct PresenceTrustedDevice: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    /// Latest CoreBluetooth peripheral UUID observed on this Mac.
    var peripheralUUID: String
    /// Legacy/independently verified Bluetooth MAC, if one is available. A
    /// matching display name is not an identity mapping from BLE UUID to MAC.
    var bluetoothAddress: String?
    var isAppleDevice: Bool
    var addedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        peripheralUUID: String,
        bluetoothAddress: String? = nil,
        isAppleDevice: Bool = false,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.peripheralUUID = peripheralUUID
        self.bluetoothAddress = Self.normalizedAddress(bluetoothAddress)
        self.isAppleDevice = isAppleDevice
        self.addedAt = addedAt
    }

    static func normalizedAddress(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "-", with: ":")
        return cleaned.isEmpty ? nil : cleaned
    }
}

/// Discovery leases are scoped to the UI that started them. Closing an older page
/// must never cancel a newer page's discovery session.
struct PresenceDiscoveryOwners {
    private var owners: Set<UUID> = []
    var isActive: Bool { !owners.isEmpty }
    @discardableResult mutating func begin(_ owner: UUID) -> Bool {
        let wasActive = isActive
        owners.insert(owner)
        return !wasActive && isActive
    }
    @discardableResult mutating func end(_ owner: UUID) -> Bool {
        let wasActive = isActive
        owners.remove(owner)
        return wasActive && !isActive
    }
    mutating func removeAll() { owners.removeAll() }
}

/// Resolves the actual rendered identity, never a mutable RSSI sort index.
func presenceDiscoveredDevice(withID id: String, in devices: [PresenceDiscoveredDevice]) -> PresenceDiscoveredDevice? {
    devices.first { $0.peripheralUUID.caseInsensitiveCompare(id) == .orderedSame }
}

/// A name's origin is not proof of ownership. In particular an Apple
/// manufacturer identifier and RSSI do not establish the device's identity.
enum PresenceDeviceNameSource: Int, Equatable {
    case anonymous
    case advertisement
    case systemPeripheral
    case trustedBinding

    var title: String {
        switch self {
        case .anonymous: return L("未公开名称", "Name not exposed")
        case .advertisement: return L("广播名称", "Advertised name")
        case .systemPeripheral: return L("系统 BLE 名称", "System BLE name")
        case .trustedBinding: return L("已绑定名称", "Bound name")
        }
    }
}

struct PresenceDiscoveryIdentity: Equatable {
    let name: String
    let source: PresenceDeviceNameSource

    /// Prefer the actual Core Bluetooth peer's GAP name over a broadcast alias.
    /// Never fabricate an identity for anonymous/rotating Apple advertisements.
    static func resolve(peripheralName: String?, localName: String?) -> Self {
        if let name = readableName(peripheralName) { return .init(name: name, source: .systemPeripheral) }
        if let name = readableName(localName) { return .init(name: name, source: .advertisement) }
        return .init(name: "", source: .anonymous)
    }

    static func readableName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let name = raw.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let key = name.lowercased()
        // Filter old synthetic labels and address-only / UUID-only values.
        let syntheticSuffix = key.hasPrefix("ble-") ? String(key.dropFirst(4)) : ""
        if key.hasPrefix("apple ble (") || (syntheticSuffix.count == 6 && syntheticSuffix.allSatisfy({ $0.isHexDigit })) || UUID(uuidString: name) != nil { return nil }
        let address = name.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        if address.count == 12 && address.allSatisfy({ $0.isHexDigit }) { return nil }
        return String(name.prefix(120))
    }

    func preferring(_ newer: Self) -> Self {
        newer.source.rawValue >= source.rawValue ? newer : self
    }
}

/// A separate read-only list from the system pairing database. No relationship
/// to a Core Bluetooth peer UUID is implied, even if both names are identical.
struct PresenceSystemBluetoothDevice: Equatable {
    let name: String
    let isConnected: Bool
}

/// Nearby BLE device seen during active discovery in Settings.
struct PresenceDiscoveredDevice: Equatable, Identifiable {
    var id: String { peripheralUUID }
    let peripheralUUID: String
    let name: String
    let bluetoothAddress: String?
    let rssi: Int
    let isAppleDevice: Bool
    let lastSeen: Date
    let isTrusted: Bool
    var nameSource: PresenceDeviceNameSource = .advertisement
    var isNameAmbiguous = false

    var isNamed: Bool { nameSource != .anonymous && PresenceDiscoveryIdentity.readableName(name) != nil }
    var canBind: Bool { isNamed && !isTrusted && !isNameAmbiguous }

    /// Detect duplicate names among *all* current observations before applying
    /// UI limits. An anonymous high-RSSI beacon cannot hide named choices.
    static func namedCandidates(from observations: [Self], limit: Int = 24) -> [Self] {
        let named = observations.filter(\.isNamed)
        let counts = Dictionary(grouping: named) { $0.name.lowercased() }.mapValues(\.count)
        return Array(named.map { value in
            var item = value
            item.isNameAmbiguous = (counts[item.name.lowercased()] ?? 0) > 1
            return item
        }.sorted { left, right in
            if left.isTrusted != right.isTrusted { return left.isTrusted }
            if left.nameSource != right.nameSource { return left.nameSource.rawValue > right.nameSource.rawValue }
            // Deterministic name order so changing RSSI never swaps the buttons.
            let order = left.name.localizedStandardCompare(right.name)
            return order == .orderedSame ? left.peripheralUUID < right.peripheralUUID : order == .orderedAscending
        }.prefix(max(0, limit)))
    }
}

/// Live telemetry for a single trusted device.
struct PresenceTrustedDeviceTelemetry: Equatable {
    let device: PresenceTrustedDevice
    let rawRSSI: Int?
    let smoothedRSSI: Double?
    let state: PresenceState
    let lastSeen: Date?
    let isTimedOut: Bool
}

/// Configuration for the proximity estimator and policy engine.
struct PresenceConfig: Equatable {
    var nearThresholdDBm: Int = -62
    var awayThresholdDBm: Int = -78
    var nearConfirmSeconds: TimeInterval = 1.2
    var awayConfirmSeconds: TimeInterval = 6.0
    var signalLossTimeoutSeconds: TimeInterval = 15.0
    var matchMode: PresenceDeviceMatchMode = .anyTrustedNear
    var lockOnAwayEnabled: Bool = true
    var wakeOnApproachEnabled: Bool = false
    var pauseMediaOnAway: Bool = false
    var manualLockGuardEnabled: Bool = true
    var wakeCooldownSeconds: TimeInterval = 12.0

    /// Enforces a minimum 6 dB Schmitt hysteresis gap so near/away thresholds never overlap.
    var effectiveAwayThresholdDBm: Int {
        min(awayThresholdDBm, nearThresholdDBm - 6)
    }
}

/// High-level semantic events broadcast to other FinderX modules (HUD, Pixel Pet, etc.).
enum PresenceEvent: Equatable {
    case becameNear(deviceName: String?)
    case becameAway
    case didAutoLock
    case didWakeDisplay
    case manualLockGuarded
}

/// Snapshot consumed by Settings UI and status indicators.
struct PresenceRuntimeSnapshot: Equatable {
    let isEnabled: Bool
    let isScanning: Bool
    let isBluetoothAuthorized: Bool
    let isBluetoothPoweredOn: Bool
    let bluetoothStateDescription: String
    let overallState: PresenceState
    let isScreenLocked: Bool
    let isManualLockGuarded: Bool
    let trustedTelemetry: [PresenceTrustedDeviceTelemetry]
    let discoveredDevices: [PresenceDiscoveredDevice]
    var anonymousObservationCount = 0
    var systemPairedDevices: [PresenceSystemBluetoothDevice] = []
    let lastEventSummary: String?
}
