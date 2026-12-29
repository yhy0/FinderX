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
            return L("任一设备（推荐）", "Any Device (Recommended)")
        case .allTrustedNear:
            return L("全部设备", "All Devices")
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

/// Why a device is considered near, uncertain or explicitly away. Missing
/// advertisements are not equivalent to a measurement of distant RSSI.
enum PresenceSignalEvidence: String, Equatable {
    case waiting, near, deadband, weakPending, weakConfirmed, signalGap, lossConfirmed
}

/// Why automatic locking is blocked or allowed. A BLE presence label is not
/// itself authorization to lock an unlocked Mac.
enum PresenceLockStatus: String, Equatable {
    case disabled, unavailable, notArmed, present, deviceConflict, uncertain, confirming, extendedProtection, activeUser, activityUnavailable, activityVeto, screenLocked, alreadyAttempted, eligible

    var title: String {
        switch self {
        case .disabled: return L("自动锁屏已关闭", "Auto-lock off")
        case .unavailable: return L("扫描不可用，暂停自动锁屏", "Scan unavailable · auto-lock paused")
        case .notArmed: return L("尚无本次会话确认在场设备，自动锁屏暂停", "No confirmed nearby device this session · auto-lock paused")
        case .present: return L("在场保护中", "Presence confirmed")
        case .deviceConflict: return L("仍有可信设备在场，暂不锁屏", "A trusted device is still nearby · not locking")
        case .uncertain: return L("信号不确定，暂不锁屏", "Uncertain signal · not locking")
        case .confirming: return L("离开确认中，暂不锁屏", "Confirming departure · not locking")
        case .extendedProtection: return L("设备失联，延长保护中", "Signal loss · extended protection")
        case .activeUser: return L("Mac 最近有操作，暂不锁屏", "Recent Mac activity · not locking")
        case .activityUnavailable: return L("无法确认 Mac 闲置，暂不锁屏", "Mac inactivity unavailable · not locking")
        case .activityVeto: return L("本次离开已被操作取消，等待重新确认在场", "Departure canceled by Mac activity · awaiting confirmed presence")
        case .screenLocked: return L("屏幕已锁定", "Screen locked")
        case .alreadyAttempted: return L("本次离开已处理", "Departure already handled")
        case .eligible: return L("已确认离开与闲置", "Departure and inactivity confirmed")
        }
    }
}

/// Monotonic timestamps retained only across a confirmed-near peer's radio
/// gap. The last receipt and its original soft deadline remain fixed when a
/// real extreme-weak advertisement returns; a non-extreme receipt invalidates
/// the anchor even when several packets are coalesced in one callback batch.
struct PresenceRadioGapAnchor: Equatable {
    let lastNearPacketTime: TimeInterval
    let softLossOnset: TimeInterval
    let nearRSSI: Double
}

struct PresenceRadioGapEvidence: Equatable {
    let anchor: PresenceRadioGapAnchor
    var weakReturnTime: TimeInterval? = nil
}

/// Live telemetry for a single trusted device.
struct PresenceTrustedDeviceTelemetry: Equatable {
    let device: PresenceTrustedDevice
    let rawRSSI: Int?
    let smoothedRSSI: Double?
    let state: PresenceState
    let lastSeen: Date?
    let isTimedOut: Bool
    var evidence: PresenceSignalEvidence = .waiting
    var medianRSSI: Double? = nil
    var ageSeconds: TimeInterval? = nil
    var intervalP90: TimeInterval? = nil
    var softLossSeconds: TimeInterval = 15
    var hardLossSeconds: TimeInterval = 60
    var weakSamples: Int = 0
    var weakDwellSeconds: TimeInterval = 0
    var validPacketCount: Int = 0
    var windowBucketCount: Int = 0
    var windowMinRSSI: Double? = nil
    var windowMaxRSSI: Double? = nil
    var trendDBPerSecond: Double? = nil
    var radioGapEvidence: PresenceRadioGapEvidence? = nil
    // Independent weak buckets and a fresh strong near reading, not a hysteretic label.
    var weakGapCandidate = false
    var strongNearPacket = false
}

/// One meaningful user choice for a confirmed departure. Ambiguous evidence
/// uses independent protective floors; it does not become a 5-second timer.
enum PresenceDepartureProtection {
    static let options = [5, 10, 15]
    static let recommendedSeconds = 10
    static func normalized(_ value: TimeInterval) -> Int {
        guard value.isFinite, value > 0 else { return recommendedSeconds }
        return options.first(where: { TimeInterval($0) >= value }) ?? 15
    }
}

/// Configuration for the proximity estimator and policy engine.
struct PresenceConfig: Equatable {
    var nearThresholdDBm: Int = -64
    var awayThresholdDBm: Int = -75
    var nearConfirmSeconds: TimeInterval = 1.2
    var awayConfirmSeconds: TimeInterval = 6.0
    var signalLossTimeoutSeconds: TimeInterval = 15.0
    var matchMode: PresenceDeviceMatchMode = .anyTrustedNear
    var lockOnAwayEnabled: Bool = true
    var wakeOnApproachEnabled: Bool = false
    var pauseMediaOnAway: Bool = false
    var manualLockGuardEnabled: Bool = true
    var wakeCooldownSeconds: TimeInterval = 12.0
    var departureProtectionSeconds: TimeInterval = TimeInterval(PresenceDepartureProtection.recommendedSeconds)

    var effectiveProtectionSeconds: TimeInterval {
        TimeInterval(PresenceDepartureProtection.normalized(departureProtectionSeconds))
    }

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
    var lockStatus: PresenceLockStatus = .disabled
    var lockSession: PresenceLockSession? = nil
}
