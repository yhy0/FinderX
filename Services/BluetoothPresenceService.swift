import AppKit
import CoreBluetooth
import Foundation
import IOBluetooth

/// Coalesces callback delivery without altering the estimator's sample sequence or
/// timestamps. A burst creates one main-queue task, not a task per advertisement.
private struct PresenceAdvertisement: Sendable {
    let manager: ObjectIdentifier
    let uuid: String
    let name: String?
    let localName: String?
    let rssi: Int
    let isApple: Bool
    let timestamp: TimeInterval
    let seenAt: Date
}

private final class PresenceAdvertisementInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [PresenceAdvertisement] = []
    private var scheduled = false
    func append(_ sample: PresenceAdvertisement) -> Bool {
        lock.lock(); defer { lock.unlock() }
        samples.append(sample)
        guard !scheduled else { return false }
        scheduled = true
        return true
    }
    func drain() -> [PresenceAdvertisement] {
        lock.lock(); defer { lock.unlock() }
        let result = samples
        samples.removeAll(keepingCapacity: false)
        scheduled = false
        return result
    }
}

/// Passive CoreBluetooth presence awareness service for FinderX.
///
/// Design highlights:
/// - Zero overhead & zero Bluetooth TCC prompt until enabled or user initiates device discovery.
/// - Passive advertisement scanning (`AllowDuplicates = true`, no active GATT connection) to
///   avoid interfering with Bluetooth mice, keyboards, trackpads, and AWDL.
/// - Continuous-time EMA + Schmitt hysteresis + asymmetric dwell + signal-loss timeout via `ProximityEstimator`.
/// - `IOBluetooth` paired-device MAC/name correlation to survive CoreBluetooth UUID rotations on macOS 26/27.
/// - Sleep/Dark Wake guard (stops scanning on `willSleep`, resumes after grace delay on `didWake`).
/// - Watchdog recovery if macOS CoreBluetooth silently stalls while system is awake.
@MainActor
final class BluetoothPresenceService: NSObject {
    static let shared = BluetoothPresenceService()

    static let statusDidChange = Notification.Name("FinderX.BluetoothPresenceStatusDidChange")

    private let estimator = ProximityEstimator()
    private let screenSecurity = ScreenSecurityService.shared
    private let bleQueue = DispatchQueue(label: "com.local.FinderX.presence.ble", qos: .utility)
    private let advertisementInbox = PresenceAdvertisementInbox()

    private var centralManager: CBCentralManager?
    private var bluetoothState: CBManagerState = .unknown
    private var isScanning = false
    private var discoveryOwners = PresenceDiscoveryOwners()
    private var isDiscoverySessionActive: Bool { discoveryOwners.isActive }
    private var isPausedForSystemSleep = false

    private var evaluationTimer: Timer?
    private var sleepResumeWorkItem: DispatchWorkItem?
    private var lastAnyAdvertisementTime: TimeInterval?
    private var lastScanRestartTime: TimeInterval = 0
    private var lastIOBluetoothRefreshTime: TimeInterval = 0
    private var lastWakeTimestamp: TimeInterval?
    private var lastHUDNotifyTime: TimeInterval = 0

    private var overallState: PresenceState = .unknown
    private var isManualLockGuarded = false
    private var lastEventSummary: String?
    private var trustedTelemetry: [PresenceTrustedDeviceTelemetry] = []

    private struct RawDiscoveredEntry {
        let peripheralUUID: String
        var name: String
        var bluetoothAddress: String?
        var rssi: Int
        var isAppleDevice: Bool
        var lastSeen: Date
    }

    private var discoveredByUUID: [String: RawDiscoveredEntry] = [:]
    /// Cached paired/connected classic+BLE device names and addresses from IOBluetooth.
    private var pairedIOBluetoothByName: [String: String] = [:]

    private override init() {
        super.init()
        wireScreenSecurityCallbacks()
    }

    // MARK: - Public Lifecycle

    var isRunning: Bool {
        isScanning && AppSettings.shared.presenceEnabled
    }

    func syncRunningState() {
        let shouldRun = AppSettings.shared.presenceEnabled || isDiscoverySessionActive
        if shouldRun {
            screenSecurity.startObserving()
            ensureCentralManager()
            startEvaluationTimerIfNeeded()
            refreshIOBluetoothCacheIfNeeded(force: false)
            updateScanningState()
        } else {
            stopEverything()
        }
        publishStatus()
    }

    func stop() {
        discoveryOwners.removeAll()
        stopEverything()
        publishStatus()
    }

    /// Temporarily starts passive scanning while the user is picking devices in Settings,
    /// even if background Presence monitoring is currently turned off.
    func beginDiscoverySession(owner: UUID) {
        guard discoveryOwners.begin(owner) else { return }
        discoveredByUUID.removeAll()
        refreshIOBluetoothCacheIfNeeded(force: true)
        syncRunningState()
    }

    func endDiscoverySession(owner: UUID) {
        guard discoveryOwners.end(owner) else { return }
        discoveredByUUID.removeAll()
        syncRunningState()
    }

    func refreshScanNow() {
        refreshIOBluetoothCacheIfNeeded(force: true)
        guard let central = centralManager, central.state == .poweredOn, !isPausedForSystemSleep else {
            publishStatus()
            return
        }
        central.stopScan()
        isScanning = false
        startPassiveScan(on: central)
        publishStatus()
    }

    @discardableResult
    func addTrustedDevice(from discovered: PresenceDiscoveredDevice) -> PresenceTrustedDevice {
        var list = AppSettings.shared.presenceTrustedDevices
        if let idx = PresencePolicyEngine.matchTrustedDevice(
            peripheralUUID: discovered.peripheralUUID,
            bluetoothAddress: discovered.bluetoothAddress,
            in: list
        ) {
            list[idx].peripheralUUID = discovered.peripheralUUID
            if let addr = discovered.bluetoothAddress {
                list[idx].bluetoothAddress = PresenceTrustedDevice.normalizedAddress(addr)
            }
            if !discovered.name.isEmpty && !discovered.name.hasPrefix("BLE-") {
                list[idx].name = discovered.name
            }
            AppSettings.shared.presenceTrustedDevices = list
            publishStatus()
            return list[idx]
        }

        let newDevice = PresenceTrustedDevice(
            name: discovered.name,
            peripheralUUID: discovered.peripheralUUID,
            bluetoothAddress: discovered.bluetoothAddress,
            isAppleDevice: discovered.isAppleDevice
        )
        list.append(newDevice)
        AppSettings.shared.presenceTrustedDevices = list
        estimator.ingest(
            deviceID: newDevice.id,
            rawRSSI: discovered.rssi,
            timestamp: ProcessInfo.processInfo.systemUptime,
            config: currentConfig()
        )
        DebugLog.info("Presence", "Added trusted device name=\(newDevice.name) uuid=\(newDevice.peripheralUUID) mac=\(newDevice.bluetoothAddress ?? "nil")")
        evaluateNow()
        return newDevice
    }

    func removeTrustedDevice(id: UUID) {
        let updated = AppSettings.shared.presenceTrustedDevices.filter { $0.id != id }
        AppSettings.shared.presenceTrustedDevices = updated
        estimator.pruneTracks(keeping: Set(updated.map(\.id)))
        if updated.isEmpty {
            overallState = .unknown
            trustedTelemetry = []
        }
        publishStatus()
    }

    func testLockScreenNow() {
        _ = screenSecurity.lockScreenNow()
    }

    var liveSnapshot: PresenceRuntimeSnapshot {
        let s = AppSettings.shared
        let trusted = s.presenceTrustedDevices
        let nowDate = Date()
        let activeDiscovered = discoveredByUUID.values
            .filter { nowDate.timeIntervalSince($0.lastSeen) <= 18.0 }
            .sorted { lhs, rhs in
                if lhs.isAppleDevice != rhs.isAppleDevice {
                    return lhs.isAppleDevice && !rhs.isAppleDevice
                }
                return lhs.rssi > rhs.rssi
            }
            .prefix(24)
            .map { entry in
                let trustedMatch = PresencePolicyEngine.matchTrustedDevice(
                    peripheralUUID: entry.peripheralUUID,
                    bluetoothAddress: entry.bluetoothAddress,
                    in: trusted
                ) != nil
                return PresenceDiscoveredDevice(
                    peripheralUUID: entry.peripheralUUID,
                    name: entry.name,
                    bluetoothAddress: entry.bluetoothAddress,
                    rssi: entry.rssi,
                    isAppleDevice: entry.isAppleDevice,
                    lastSeen: entry.lastSeen,
                    isTrusted: trustedMatch
                )
            }

        return PresenceRuntimeSnapshot(
            isEnabled: s.presenceEnabled,
            isScanning: isScanning,
            isBluetoothAuthorized: CBManager.authorization == .allowedAlways,
            isBluetoothPoweredOn: bluetoothState == .poweredOn,
            bluetoothStateDescription: Self.describeBluetoothState(bluetoothState),
            overallState: overallState,
            isScreenLocked: screenSecurity.isScreenLocked,
            isManualLockGuarded: isManualLockGuarded,
            trustedTelemetry: trustedTelemetry,
            discoveredDevices: Array(activeDiscovered),
            lastEventSummary: lastEventSummary
        )
    }

    // MARK: - Private Setup & Scanning

    private func currentConfig() -> PresenceConfig {
        let s = AppSettings.shared
        return PresenceConfig(
            nearThresholdDBm: s.presenceNearThresholdDBm,
            awayThresholdDBm: s.presenceAwayThresholdDBm,
            nearConfirmSeconds: 1.2,
            awayConfirmSeconds: s.presenceAwayConfirmSeconds,
            signalLossTimeoutSeconds: s.presenceSignalLossTimeoutSeconds,
            matchMode: s.presenceMatchMode,
            lockOnAwayEnabled: s.presenceLockOnAwayEnabled,
            wakeOnApproachEnabled: s.presenceWakeOnApproachEnabled,
            pauseMediaOnAway: s.presencePauseMediaOnAway,
            manualLockGuardEnabled: s.presenceManualLockGuardEnabled,
            wakeCooldownSeconds: 12.0
        )
    }

    private func wireScreenSecurityCallbacks() {
        screenSecurity.onScreenLocked = { [weak self] wasTriggeredByFinderX, hidIdleSeconds in
            guard let self else { return }
            let config = self.currentConfig()
            if config.manualLockGuardEnabled && PresencePolicyEngine.isLikelyManualLock(
                wasTriggeredByFinderX: wasTriggeredByFinderX,
                hidIdleSeconds: hidIdleSeconds
            ) {
                self.isManualLockGuarded = true
                self.lastEventSummary = L("检测到手动锁屏，已开启防误唤醒保护", "Manual lock detected — wake guard active")
                DebugLog.info("Presence", "Manual lock heuristic triggered (idle=\(String(format: "%.1f", hidIdleSeconds))s)")
                self.broadcastEvent(.manualLockGuarded)
                self.publishStatus()
            }
        }

        screenSecurity.onScreenUnlocked = { [weak self] in
            guard let self else { return }
            if self.isManualLockGuarded {
                self.isManualLockGuarded = false
                self.publishStatus()
            }
        }

        screenSecurity.onSystemWillSleep = { [weak self] in
            guard let self else { return }
            self.sleepResumeWorkItem?.cancel()
            self.sleepResumeWorkItem = nil
            self.isPausedForSystemSleep = true
            self.stopPassiveScan()
            DebugLog.info("Presence", "Paused BLE scan for macOS system sleep")
            self.publishStatus()
        }

        screenSecurity.onSystemDidWake = { [weak self] in
            guard let self else { return }
            self.sleepResumeWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.isPausedForSystemSleep = false
                    self.lastAnyAdvertisementTime = ProcessInfo.processInfo.systemUptime
                    self.updateScanningState()
                    DebugLog.info("Presence", "Resumed BLE scan after macOS wake grace period")
                    self.publishStatus()
                }
            }
            self.sleepResumeWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
        }
    }

    private func ensureCentralManager() {
        guard centralManager == nil else { return }
        let options: [String: Any] = [
            CBCentralManagerOptionShowPowerAlertKey: false
        ]
        centralManager = CBCentralManager(delegate: self, queue: bleQueue, options: options)
    }

    private func startEvaluationTimerIfNeeded() {
        guard evaluationTimer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluationTick()
            }
        }
        t.tolerance = 0.25
        evaluationTimer = t
    }

    private func stopEverything() {
        sleepResumeWorkItem?.cancel()
        sleepResumeWorkItem = nil
        evaluationTimer?.invalidate()
        evaluationTimer = nil
        stopPassiveScan()
        centralManager?.delegate = nil
        centralManager = nil
        bluetoothState = .unknown
        isPausedForSystemSleep = false
        isManualLockGuarded = false
        overallState = .unknown
        trustedTelemetry = []
        discoveredByUUID.removeAll()
        estimator.reset()
        screenSecurity.stopObserving()
    }

    private func updateScanningState() {
        guard let central = centralManager else { return }
        let wantScan = (AppSettings.shared.presenceEnabled || isDiscoverySessionActive)
            && !isPausedForSystemSleep
            && central.state == .poweredOn

        if wantScan {
            if !isScanning {
                startPassiveScan(on: central)
            }
        } else {
            stopPassiveScan()
        }
    }

    private func startPassiveScan(on central: CBCentralManager) {
        let options: [String: Any] = [
            CBCentralManagerScanOptionAllowDuplicatesKey: true
        ]
        central.scanForPeripherals(withServices: nil, options: options)
        isScanning = true
        lastScanRestartTime = ProcessInfo.processInfo.systemUptime
        lastAnyAdvertisementTime = ProcessInfo.processInfo.systemUptime
        DebugLog.info("Presence", "Started passive BLE scanning")
    }

    private func stopPassiveScan() {
        if let central = centralManager, isScanning {
            central.stopScan()
        }
        isScanning = false
    }

    // MARK: - Periodic Evaluation & Watchdog

    private func evaluationTick() {
        let now = ProcessInfo.processInfo.systemUptime

        // Watchdog: recover if macOS BLE stack silently stops delivering advertisements while awake.
        if isScanning && !isPausedForSystemSleep && !screenSecurity.isSystemAsleep,
           let lastAdv = lastAnyAdvertisementTime,
           (now - lastAdv) >= 20.0,
           (now - lastScanRestartTime) >= 20.0,
           let central = centralManager,
           central.state == .poweredOn {
            DebugLog.warn("Presence", "BLE scan appears stalled (no advertisements for 20s); restarting passive scan")
            central.stopScan()
            isScanning = false
            startPassiveScan(on: central)
        }

        // Prune stale discovered devices when discovery panel is open
        if isDiscoverySessionActive {
            let cutoff = Date().addingTimeInterval(-20.0)
            discoveredByUUID = discoveredByUUID.filter { $0.value.lastSeen >= cutoff }
        }

        evaluateNow()
    }

    private func evaluateNow() {
        let trusted = AppSettings.shared.presenceTrustedDevices
        let config = currentConfig()
        let now = ProcessInfo.processInfo.systemUptime

        let result = estimator.evaluate(trustedDevices: trusted, now: now, config: config)
        let previousState = overallState
        overallState = result.overall
        trustedTelemetry = result.telemetry

        if AppSettings.shared.presenceEnabled && !trusted.isEmpty {
            let policyInput = PresencePolicyInput(
                previousState: previousState,
                currentState: overallState,
                isScreenLocked: screenSecurity.isScreenLocked,
                isDisplayAsleep: screenSecurity.isDisplayAsleep,
                isSystemAsleep: screenSecurity.isSystemAsleep || isPausedForSystemSleep,
                isManualLockGuarded: isManualLockGuarded,
                lastWakeTimestamp: lastWakeTimestamp,
                now: now,
                config: config
            )
            let decision = PresencePolicyEngine.evaluate(policyInput)
            if decision.clearManualLockGuard {
                isManualLockGuarded = false
            }

            if previousState != overallState {
                handleStateTransition(from: previousState, to: overallState, now: now)
            }

            for action in decision.actions {
                switch action {
                case .lockScreen(let pauseMedia):
                    if pauseMedia {
                        screenSecurity.pauseRunningMediaPlayersIfNeeded()
                    }
                    if screenSecurity.lockScreenNow() {
                        lastEventSummary = L("可信设备已离开，自动锁屏", "Trusted device away — locked screen")
                        broadcastEvent(.didAutoLock)
                        if AppSettings.shared.dynamicIslandHUDEnabled {
                            DynamicIslandHUD.shared.showStatus(
                                symbol: "lock.shield.fill",
                                title: L("临场保护", "Presence Guard"),
                                detail: L("设备离开 · 已自动锁屏", "Away · Screen Locked"),
                                accentColor: .systemOrange
                            )
                        }
                    }

                case .wakeDisplay:
                    if screenSecurity.wakeDisplayNow() {
                        lastWakeTimestamp = now
                        lastEventSummary = L("可信设备靠近，已唤醒屏幕", "Trusted device nearby — woke display")
                        broadcastEvent(.didWakeDisplay)
                    }
                }
            }
        }

        publishStatus()
    }

    private func handleStateTransition(from previous: PresenceState, to next: PresenceState, now: TimeInterval) {
        DebugLog.info("Presence", "State transition: \(previous.rawValue) -> \(next.rawValue)")
        switch next {
        case .near:
            let nearestName = trustedTelemetry
                .filter { $0.state == .near }
                .sorted { ($0.smoothedRSSI ?? -999) > ($1.smoothedRSSI ?? -999) }
                .first?.device.name
            lastEventSummary = nearestName.map {
                L("设备「\($0)」已回到附近", "“\($0)” is nearby")
            } ?? L("可信设备已回到附近", "Trusted device is nearby")
            broadcastEvent(.becameNear(deviceName: nearestName))
            if previous == .away && !screenSecurity.isScreenLocked && AppSettings.shared.dynamicIslandHUDEnabled && (now - lastHUDNotifyTime) > 15.0 {
                lastHUDNotifyTime = now
                DynamicIslandHUD.shared.showStatus(
                    symbol: "person.crop.circle.badge.checkmark",
                    title: L("欢迎回来", "Welcome Back"),
                    detail: nearestName ?? L("可信设备在场", "Device Present"),
                    accentColor: .systemGreen
                )
            }

        case .away:
            lastEventSummary = L("可信设备已离开范围", "Trusted devices left range")
            broadcastEvent(.becameAway)

        case .unknown:
            break
        }
    }

    private func broadcastEvent(_ event: PresenceEvent) {
        NotificationCenter.default.post(
            name: .finderXPresenceEvent,
            object: self,
            userInfo: ["event": event]
        )
    }

    private func publishStatus() {
        NotificationCenter.default.post(name: Self.statusDidChange, object: self)
        NotificationCenter.default.post(name: .finderXPresenceDidChange, object: self)
    }

    // MARK: - Advertisement Handling & IOBluetooth Correlation

    private func drainAdvertisements() {
        let samples = advertisementInbox.drain()
        guard let central = centralManager, isScanning, !isPausedForSystemSleep else { return }
        let manager = ObjectIdentifier(central)
        var trusted = AppSettings.shared.presenceTrustedDevices
        let originalTrusted = trusted
        let config = currentConfig()
        for sample in samples where sample.manager == manager && sample.timestamp >= lastScanRestartTime {
            handleDiscoveryOnMain(sample, trusted: &trusted, config: config)
        }
        if trusted != originalTrusted { AppSettings.shared.presenceTrustedDevices = trusted }
    }

    private func handleDiscoveryOnMain(_ sample: PresenceAdvertisement, trusted: inout [PresenceTrustedDevice], config: PresenceConfig) {
        let peripheralUUID = sample.uuid
        let peripheralName = sample.name
        let localName = sample.localName
        let rssi = sample.rssi
        let isAppleDevice = sample.isApple
        let now = sample.timestamp
        lastAnyAdvertisementTime = max(lastAnyAdvertisementTime ?? now, now)

        let candidateName = Self.pickBestDeviceName(
            localName: localName,
            peripheralName: peripheralName,
            peripheralUUID: peripheralUUID,
            isAppleDevice: isAppleDevice
        )
        let matchedMAC = pairedIOBluetoothByName[candidateName.lowercased()]

        // Track in nearby list if discovery session is active
        if isDiscoverySessionActive {
            if var existing = discoveredByUUID[peripheralUUID] {
                existing.rssi = rssi
                existing.lastSeen = sample.seenAt
                if !candidateName.hasPrefix("BLE-") && (existing.name.hasPrefix("BLE-") || existing.name.hasPrefix("Apple ")) {
                    existing.name = candidateName
                }
                if existing.bluetoothAddress == nil, let mac = matchedMAC {
                    existing.bluetoothAddress = mac
                }
                if isAppleDevice { existing.isAppleDevice = true }
                discoveredByUUID[peripheralUUID] = existing
            } else {
                discoveredByUUID[peripheralUUID] = RawDiscoveredEntry(
                    peripheralUUID: peripheralUUID,
                    name: candidateName,
                    bluetoothAddress: matchedMAC,
                    rssi: rssi,
                    isAppleDevice: isAppleDevice,
                    lastSeen: sample.seenAt
                )
            }
        }

        // Match against trusted devices (exact UUID or normalized MAC fallback)
        guard let idx = PresencePolicyEngine.matchTrustedDevice(
            peripheralUUID: peripheralUUID,
            bluetoothAddress: matchedMAC,
            in: trusted
        ) else {
            return
        }

        // Self-heal rotated CoreBluetooth UUID if matched via IOBluetooth MAC
        if trusted[idx].peripheralUUID.caseInsensitiveCompare(peripheralUUID) != .orderedSame {
            DebugLog.info("Presence", "Remapped rotated BLE UUID for \(trusted[idx].name): \(trusted[idx].peripheralUUID) -> \(peripheralUUID)")
            trusted[idx].peripheralUUID = peripheralUUID
        }
        if trusted[idx].bluetoothAddress == nil, let mac = matchedMAC {
            trusted[idx].bluetoothAddress = mac
        }
        // Rotated identities are committed once, after the whole sample batch.
        estimator.ingest(
            deviceID: trusted[idx].id,
            rawRSSI: rssi,
            timestamp: now,
            config: config
        )
    }

    private func refreshIOBluetoothCacheIfNeeded(force: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || (now - lastIOBluetoothRefreshTime) >= 30.0 else { return }
        lastIOBluetoothRefreshTime = now
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return }
        var map: [String: String] = [:]
        for dev in paired {
            guard let name = dev.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  let addr = PresenceTrustedDevice.normalizedAddress(dev.addressString) else { continue }
            map[name.lowercased()] = addr
        }
        pairedIOBluetoothByName = map
    }

    private static func pickBestDeviceName(
        localName: String?,
        peripheralName: String?,
        peripheralUUID: String,
        isAppleDevice: Bool
    ) -> String {
        if let local = localName?.trimmingCharacters(in: .whitespacesAndNewlines), !local.isEmpty {
            return local
        }
        if let name = peripheralName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let shortID = String(peripheralUUID.prefix(6)).uppercased()
        return isAppleDevice ? "Apple BLE (\(shortID))" : "BLE-\(shortID)"
    }

    nonisolated private static func isAppleManufacturerData(_ data: Data?) -> Bool {
        guard let data, data.count >= 2 else { return false }
        // Apple Company Identifier 0x004C in little-endian wire order: [0x4C, 0x00]
        return data[data.startIndex] == 0x4C && data[data.index(after: data.startIndex)] == 0x00
    }

    private static func describeBluetoothState(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return L("蓝牙已开启", "Bluetooth On")
        case .poweredOff: return L("蓝牙已关闭", "Bluetooth Off")
        case .unauthorized: return L("未授予蓝牙权限", "Bluetooth Permission Required")
        case .unsupported: return L("当前设备不支持 BLE", "BLE Unsupported")
        case .resetting: return L("蓝牙正在重置…", "Bluetooth Resetting…")
        case .unknown: return L("正在初始化蓝牙…", "Initializing Bluetooth…")
        @unknown default: return L("蓝牙状态未知", "Unknown Bluetooth State")
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension BluetoothPresenceService: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in
            self.bluetoothState = state
            self.updateScanningState()
            self.publishStatus()
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let rssiValue = RSSI.intValue
        guard ProximityEstimator.isValidRSSI(rssiValue) else { return }
        let uuidString = peripheral.identifier.uuidString
        let peripheralName = peripheral.name
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let isApple = Self.isAppleManufacturerData(mfgData)

        let sample = PresenceAdvertisement(manager: ObjectIdentifier(central), uuid: uuidString,
                                           name: peripheralName, localName: localName, rssi: rssiValue,
                                           isApple: isApple, timestamp: ProcessInfo.processInfo.systemUptime,
                                           seenAt: Date())
        if advertisementInbox.append(sample) {
            Task { @MainActor [weak self] in self?.drainAdvertisements() }
        }
    }
}
