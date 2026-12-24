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
    /// Optional resolved Bluetooth MAC address (from IOBluetooth) used to recover
    /// tracking if CoreBluetooth rotates the peripheral UUID after reboot/disconnect.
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
    let lastEventSummary: String?
}
