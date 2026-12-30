import AppKit
import CoreBluetooth
import Foundation
import IOBluetooth

/// 后台 BLE 广播轻量样本，避免将 CoreBluetooth 对象跨线程传递。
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

/// 线程安全广播缓冲箱：后台队列只追加，主线程按 1Hz（或发现页激活时节流）批量排空，避免高频广播冲击主线程。
private final class PresenceAdvertisementInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [PresenceAdvertisement] = []
    private static let maxBufferedSamples = 512

    func append(_ sample: PresenceAdvertisement) {
        lock.lock()
        defer { lock.unlock() }
        if samples.count >= Self.maxBufferedSamples {
            samples.removeFirst(samples.count - Self.maxBufferedSamples + 1)
        }
        samples.append(sample)
    }

    func drain() -> [PresenceAdvertisement] {
        lock.lock()
        defer { lock.unlock() }
        guard !samples.isEmpty else { return [] }
        let result = samples
        samples.removeAll(keepingCapacity: true)
        return result
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        samples.removeAll(keepingCapacity: false)
    }
}

/// FinderX 被动 BLE 设备感知与自动落锁协调器（纯适配与副作用执行层）：
/// - 零后台干扰：仅被动扫描广播，不发起 GATT 连接；
/// - 零空转功耗：未开启“靠近唤醒”时，锁屏或系统休眠期间彻底停止扫描与 1Hz 定时器；
/// - 单一真相源：所有决策委托给 `DeviceSignalFilter` + `AwayLockStateMachine`；
/// - 零刷屏日志：仅在状态切换、锁屏/解锁、假解锁告警与看门狗恢复时输出单行精炼日志。
@MainActor
final class BluetoothPresenceService: NSObject {
    static let shared = BluetoothPresenceService()
    static let statusDidChange = Notification.Name("FinderX.BluetoothPresenceStatusDidChange")

    private let signalFilter = DeviceSignalFilter()
    private var stateMachine = AwayLockStateMachine()
    private let screenSecurity = ScreenSecurityService.shared
    private let bleQueue = DispatchQueue(label: "com.local.FinderX.presence.ble", qos: .utility)
    private let advertisementInbox = PresenceAdvertisementInbox()

    private var centralManager: CBCentralManager?
    private var bluetoothState: CBManagerState = .unknown
    private var isScanning = false
    private var isPausedForSystemSleep = false
    private var discoveryOwners = PresenceDiscoveryOwners()
    private var isDiscoverySessionActive: Bool { discoveryOwners.isActive }

    private var evaluationTimer: Timer?
    private var sleepResumeWorkItem: DispatchWorkItem?
    private var lastAnyAdvertisementTime: TimeInterval?
    private var lastScanRestartTime: TimeInterval = 0
    private var lastIOBluetoothRefreshTime: TimeInterval = 0
    private var lastHUDNotifyTime: TimeInterval = 0

    private var overallState: PresenceState = .unknown
    private var lockStatus: PresenceLockStatus = .disabled
    private var lockSession = PresenceLockSession()
    private var trustedTelemetry: [PresenceTrustedDeviceTelemetry] = []
    private var lastEventSummary: String?
    private var appliedConfig: PresenceConfig?
    private var appliedTrustedIDs: Set<UUID> = []

    private struct RawDiscoveredEntry {
        let peripheralUUID: String
        var identity: PresenceDiscoveryIdentity
        var rssi: Int
        var isAppleDevice: Bool
        var lastSeen: Date
    }

    private var discoveredByUUID: [String: RawDiscoveredEntry] = [:]
    private var systemPairedDevices: [PresenceSystemBluetoothDevice] = []

    private override init() {
        super.init()
        wireScreenSecurityCallbacks()
    }

    // MARK: - 对外生命周期接口

    var isRunning: Bool {
        isScanning && AppSettings.shared.presenceEnabled
    }

    func syncRunningState() {
        let shouldObserve = AppSettings.shared.presenceEnabled || isDiscoverySessionActive
        let config = currentConfig()
        let trustedIDs = Set(AppSettings.shared.presenceTrustedDevices.map(\.id))

        // 配置或设备清单变化不等于物理离席，先重置信号与布防基线
        if appliedConfig != config || appliedTrustedIDs != trustedIDs {
            appliedConfig = config
            appliedTrustedIDs = trustedIDs
            resetEvidence(reason: config.lockOnAwayEnabled ? .bluetoothUnavailable : .disabled)
        }

        if shouldObserve {
            screenSecurity.startObserving()
            _ = screenSecurity.refreshScreenLockState()
            ensureCentralManager()
            refreshIOBluetoothCacheIfNeeded(force: false)
            reconcileScanAndTimer()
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

    func beginDiscoverySession(owner: UUID) {
        guard discoveryOwners.begin(owner) else { return }
        discoveredByUUID.removeAll()
        refreshIOBluetoothCacheIfNeeded(force: true)
        syncRunningState()
    }

    func endDiscoverySession(owner: UUID) {
        guard discoveryOwners.end(owner) else { return }
        discoveredByUUID.removeAll()
        systemPairedDevices.removeAll()
        syncRunningState()
    }

    func refreshScanNow() {
        refreshIOBluetoothCacheIfNeeded(force: true)
        guard let central = centralManager, central.state == .poweredOn, wantActiveScanning() else {
            publishStatus()
            return
        }
        central.stopScan()
        isScanning = false
        startPassiveScan(on: central)
        publishStatus()
    }

    @discardableResult
    func addTrustedDevice(from discovered: PresenceDiscoveredDevice) -> PresenceTrustedDevice? {
        guard isDiscoverySessionActive,
              let current = presenceDiscoveredDevice(withID: discovered.peripheralUUID, in: liveSnapshot.discoveredDevices),
              current.canBind, current.name == discovered.name,
              current.nameSource == discovered.nameSource else { return nil }

        var list = AppSettings.shared.presenceTrustedDevices
        guard DeviceSignalFilter.matchTrustedDevice(
            peripheralUUID: current.peripheralUUID, bluetoothAddress: nil, in: list
        ) == nil else { return nil }

        let newDevice = PresenceTrustedDevice(
            name: current.name,
            peripheralUUID: current.peripheralUUID,
            isAppleDevice: current.isAppleDevice
        )
        list.append(newDevice)
        AppSettings.shared.presenceTrustedDevices = list
        signalFilter.ingest(
            deviceID: newDevice.id,
            rawRSSI: current.rssi,
            timestamp: ProcessInfo.processInfo.systemUptime,
            config: currentConfig()
        )
        DebugLog.info("Presence", "Added user-confirmed named BLE peer")
        evaluateNow()
        return newDevice
    }

    func removeTrustedDevice(id: UUID) {
        let updated = AppSettings.shared.presenceTrustedDevices.filter { $0.id != id }
        AppSettings.shared.presenceTrustedDevices = updated
        signalFilter.pruneTracks(keeping: Set(updated.map(\.id)))
        if updated.isEmpty {
            overallState = .unknown
            trustedTelemetry = []
            lockSession = PresenceLockSession()
        }
        publishStatus()
    }

    func testLockScreenNow() {
        _ = screenSecurity.lockScreenNow(reason: "manual-test")
    }

    var liveSnapshot: PresenceRuntimeSnapshot {
        let s = AppSettings.shared
        let trusted = s.presenceTrustedDevices
        let nowDate = Date()
        let activeDiscovered = discoveredByUUID.values
            .filter { nowDate.timeIntervalSince($0.lastSeen) <= 18.0 }
            .map { entry in
                let bound = DeviceSignalFilter.matchTrustedDevice(
                    peripheralUUID: entry.peripheralUUID, bluetoothAddress: nil, in: trusted
                ).map { trusted[$0] }
                let identity = bound.flatMap { device in
                    PresenceDiscoveryIdentity.readableName(device.name).map {
                        PresenceDiscoveryIdentity(name: $0, source: .trustedBinding)
                    }
                } ?? entry.identity
                return PresenceDiscoveredDevice(
                    peripheralUUID: entry.peripheralUUID,
                    name: identity.name,
                    bluetoothAddress: nil,
                    rssi: entry.rssi,
                    isAppleDevice: entry.isAppleDevice,
                    lastSeen: entry.lastSeen,
                    isTrusted: bound != nil,
                    nameSource: identity.source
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
            isManualLockGuarded: stateMachine.isManualLockGuarded,
            trustedTelemetry: trustedTelemetry,
            discoveredDevices: PresenceDiscoveredDevice.namedCandidates(from: activeDiscovered),
            anonymousObservationCount: activeDiscovered.filter { !$0.isNamed }.count,
            systemPairedDevices: isDiscoverySessionActive ? systemPairedDevices : [],
            lastEventSummary: lastEventSummary,
            lockStatus: lockStatus,
            lockSession: s.presenceEnabled && s.presenceLockOnAwayEnabled ? lockSession : nil
        )
    }

    // MARK: - 生命周期与系统事件联动

    private func currentConfig() -> PresenceConfig {
        let s = AppSettings.shared
        return PresenceConfig(
            matchMode: s.presenceMatchMode,
            lockOnAwayEnabled: s.presenceLockOnAwayEnabled,
            wakeOnApproachEnabled: s.presenceWakeOnApproachEnabled,
            pauseMediaOnAway: s.presencePauseMediaOnAway,
            manualLockGuardEnabled: s.presenceManualLockGuardEnabled,
            wakeCooldownSeconds: 12.0,
            departureProtectionSeconds: s.presenceDepartureProtectionSeconds
        )
    }

    private func wantActiveScanning() -> Bool {
        if isDiscoverySessionActive {
            return !isPausedForSystemSleep && !screenSecurity.isSystemAsleep
        }
        let s = AppSettings.shared
        guard s.presenceEnabled, !isPausedForSystemSleep, !screenSecurity.isSystemAsleep else { return false }
        // 锁屏且未开启“靠近唤醒”时彻底停扫省电
        if screenSecurity.isScreenLocked && !s.presenceWakeOnApproachEnabled {
            return false
        }
        return true
    }

    private func wireScreenSecurityCallbacks() {
        screenSecurity.onScreenLocked = { [weak self] wasTriggeredByFinderX, physicalIdle in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let config = self.currentConfig()
            let idleOpt = physicalIdle >= 0 ? physicalIdle : nil
            let manualGuarded = self.stateMachine.handleScreenLocked(
                at: now,
                wasTriggeredByFinderX: wasTriggeredByFinderX,
                physicalIdle: idleOpt,
                config: config
            )
            self.lockStatus = AppSettings.shared.presenceEnabled && config.lockOnAwayEnabled ? .locked : .disabled
            self.lockSession = PresenceLockSession()
            DebugLog.info("Presence", "OS confirmed screen lock (byFinderX=\(wasTriggeredByFinderX), physIdle=\(Self.fmt(idleOpt))s)")
            if manualGuarded {
                self.lastEventSummary = L("检测到手动锁屏，已开启防误唤醒保护", "Manual lock detected — wake guard active")
                self.broadcastEvent(.manualLockGuarded)
            }
            // 未开启靠近唤醒时，锁屏期间彻底停扫描和停表实现 0 后台功耗
            self.reconcileScanAndTimer()
            self.publishStatus()
        }

        screenSecurity.onScreenUnlocked = { [weak self] in
            guard let self else { return }
            // 向系统会话字典复核权威锁屏状态，忽略虚假解锁通知
            guard !self.screenSecurity.refreshScreenLockState() else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let diag = ScreenSecurityService.hidIdleDiagnostics()
            let effects = self.stateMachine.handleScreenUnlocked(at: now, physicalIdle: diag.physical)
            self.lastEventSummary = nil
            DebugLog.info("Presence", "Screen unlocked (physIdle=\(Self.fmt(diag.physical))s, combinedIdle=\(Self.fmt(diag.combined))s)")
            self.executeEffects(effects, now: now, config: self.currentConfig())
            self.reconcileScanAndTimer()
            self.evaluateNow()
        }

        screenSecurity.onSystemWillSleep = { [weak self] in
            guard let self else { return }
            self.sleepResumeWorkItem?.cancel()
            self.sleepResumeWorkItem = nil
            self.isPausedForSystemSleep = true
            self.stopTimer()
            self.stopPassiveScan()
            self.resetEvidence(reason: .systemAsleep)
            DebugLog.info("Presence", "Paused BLE scan and timer for macOS system sleep")
            self.publishStatus()
        }

        screenSecurity.onSystemDidWake = { [weak self] in
            guard let self else { return }
            self.sleepResumeWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.isPausedForSystemSleep = false
                    _ = self.screenSecurity.refreshScreenLockState()
                    self.reconcileScanAndTimer()
                    DebugLog.info("Presence", "Wake grace period completed (locked=\(self.screenSecurity.isScreenLocked), scanning=\(self.isScanning))")
                    self.publishStatus()
                }
            }
            self.sleepResumeWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
        }
    }

    private func ensureCentralManager() {
        guard centralManager == nil else { return }
        centralManager = CBCentralManager(
            delegate: self,
            queue: bleQueue,
            options: [CBCentralManagerOptionShowPowerAlertKey: false]
        )
    }

    private func reconcileScanAndTimer() {
        let shouldScan = wantActiveScanning()
        if shouldScan {
            startTimerIfNeeded()
            if let central = centralManager, central.state == .poweredOn, !isScanning {
                startPassiveScan(on: central)
            }
        } else {
            stopTimer()
            stopPassiveScan()
        }
    }

    private func startTimerIfNeeded() {
        guard evaluationTimer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluationTick()
            }
        }
        t.tolerance = 0.25
        evaluationTimer = t
    }

    private func stopTimer() {
        evaluationTimer?.invalidate()
        evaluationTimer = nil
    }

    private func stopEverything() {
        sleepResumeWorkItem?.cancel()
        sleepResumeWorkItem = nil
        stopTimer()
        stopPassiveScan()
        centralManager?.delegate = nil
        centralManager = nil
        bluetoothState = .unknown
        isPausedForSystemSleep = false
        discoveredByUUID.removeAll()
        systemPairedDevices.removeAll()
        resetEvidence(reason: .disabled)
        appliedConfig = nil
        appliedTrustedIDs.removeAll()
        lockStatus = .disabled
        screenSecurity.stopObserving()
    }

    private func startPassiveScan(on central: CBCentralManager) {
        advertisementInbox.clear()
        signalFilter.reset()
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        isScanning = true
        lastScanRestartTime = ProcessInfo.processInfo.systemUptime
        lastAnyAdvertisementTime = nil
        DebugLog.info("Presence", "Started passive BLE scanning")
    }

    private func stopPassiveScan() {
        if let central = centralManager, isScanning {
            central.stopScan()
            DebugLog.info("Presence", "Stopped passive BLE scanning")
        }
        isScanning = false
        advertisementInbox.clear()
        signalFilter.reset()
        lastAnyAdvertisementTime = nil
    }

    private func resetEvidence(reason: AwayLockState.InactiveReason) {
        advertisementInbox.clear()
        signalFilter.reset()
        stateMachine.reset(reason: reason)
        overallState = .unknown
        trustedTelemetry = []
        lockSession = PresenceLockSession()
        lockStatus = AppSettings.shared.presenceEnabled && AppSettings.shared.presenceLockOnAwayEnabled
            ? (reason == .screenLocked ? .locked : .unavailable)
            : .disabled
        lastEventSummary = nil
    }

    // MARK: - 1Hz 周期评估与看门狗

    private func evaluationTick() {
        drainAdvertisements()
        let now = ProcessInfo.processInfo.systemUptime

        // 看门狗：系统清醒且处于扫描期时，若 20s 未收到任何 BLE 广播则自动重启被动扫描
        let lastAdv = lastAnyAdvertisementTime ?? lastScanRestartTime
        if isScanning && wantActiveScanning(),
           (now - lastAdv) >= 20.0,
           (now - lastScanRestartTime) >= 20.0,
           let central = centralManager,
           central.state == .poweredOn {
            DebugLog.warn("Presence", "BLE scan stalled (no advertisements for 20s); restarting passive scan")
            central.stopScan()
            isScanning = false
            startPassiveScan(on: central)
        }

        if isDiscoverySessionActive {
            refreshIOBluetoothCacheIfNeeded(force: false)
            let cutoff = Date().addingTimeInterval(-20.0)
            discoveredByUUID = discoveredByUUID.filter { $0.value.lastSeen >= cutoff }
        }

        evaluateNow()
    }

    private func scanIsHealthy(at now: TimeInterval) -> Bool {
        isScanning &&
            bluetoothState == .poweredOn &&
            centralManager?.state == .poweredOn &&
            CBManager.authorization == .allowedAlways &&
            !isPausedForSystemSleep &&
            !screenSecurity.isSystemAsleep &&
            (now - lastScanRestartTime) >= 2.0 &&
            lastAnyAdvertisementTime.map { now >= $0 && (now - $0) < 20.0 } == true
    }

    private func evaluateNow() {
        let trusted = AppSettings.shared.presenceTrustedDevices
        let config = currentConfig()
        let now = ProcessInfo.processInfo.systemUptime
        let osLocked = screenSecurity.refreshScreenLockState()
        let scanHealthy = scanIsHealthy(at: now)

        let filterResult = signalFilter.evaluate(trustedDevices: trusted, now: now, config: config)
        let previousOverall = overallState
        let previousLockStatus = lockStatus

        overallState = scanHealthy ? filterResult.overall : .unknown
        trustedTelemetry = filterResult.telemetry

        if AppSettings.shared.presenceEnabled && !trusted.isEmpty {
            let physicalIdleRaw = ScreenSecurityService.currentPhysicalHIDIdleSeconds()
            let physicalIdle: TimeInterval? = physicalIdleRaw >= 0 ? physicalIdleRaw : nil
            let tickInput = AwayLockTickInput(
                now: now,
                enabled: true,
                systemAsleep: screenSecurity.isSystemAsleep || isPausedForSystemSleep,
                displayAsleep: screenSecurity.isDisplayAsleep,
                osScreenLocked: osLocked,
                scanHealthy: scanHealthy,
                physicalHIDIdle: physicalIdle,
                config: config,
                telemetry: trustedTelemetry,
                lastNearConfirmedAt: signalFilter.lastNearConfirmedTimestamps()
            )
            let output = stateMachine.tick(tickInput)
            lockStatus = output.lockStatus
            lockSession = output.session

            if previousOverall != overallState {
                handleStateTransition(from: previousOverall, to: overallState, now: now)
            }
            if previousLockStatus != lockStatus {
                DebugLog.info(
                    "Presence",
                    "LockStatus \(previousLockStatus.rawValue) -> \(lockStatus.rawValue) (overall=\(overallState.rawValue), armed=\(lockSession.monitoredDeviceIDs.count)/\(trusted.count), physIdle=\(Self.fmt(physicalIdle))s)"
                )
            }
            executeEffects(output.effects, now: now, config: config)
        } else {
            stateMachine.reset(reason: .disabled)
            lockStatus = .disabled
            lockSession = PresenceLockSession()
        }

        publishStatus()
    }

    private func executeEffects(_ effects: [AwayLockEffect], now: TimeInterval, config: PresenceConfig) {
        for effect in effects {
            switch effect {
            case .lockScreen(let pauseMedia, let isSafetyRelock):
                // 仅做 O(1) 即时硬核验（系统未锁且物理 HID 仍满足最低闲置），不重复跑状态机
                guard !screenSecurity.refreshScreenLockState() else { continue }
                let physIdle = ScreenSecurityService.currentPhysicalHIDIdleSeconds()
                let minIdle = isSafetyRelock
                    ? AwayLockStateMachine.safetyRelockDelaySeconds
                    : config.effectivePhysicalIdleSeconds
                guard physIdle >= minIdle else {
                    DebugLog.info("Presence", "Pre-lock O(1) veto: recent physical input (physIdle=\(Self.fmt(physIdle))s < \(Int(minIdle))s)")
                    continue
                }
                let reason = isSafetyRelock ? "safety-relock-after-quick-unlock" : "confirmed-presence-departure"
                DebugLog.info("Presence", "Authorizing auto-lock (reason=\(reason), physIdle=\(Self.fmt(physIdle))s, devices=\(Self.deviceSummary(trustedTelemetry)))")
                if screenSecurity.lockScreenNow(reason: reason) {
                    if pauseMedia { screenSecurity.pauseRunningMediaPlayersIfNeeded() }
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
                    stateMachine.markDidWakeDisplay(at: now)
                    lastEventSummary = L("可信设备靠近，已唤醒屏幕", "Trusted device nearby — woke display")
                    broadcastEvent(.didWakeDisplay)
                }

            case .logSuspiciousQuickUnlock(let elapsed, let physicalIdle):
                DebugLog.warn(
                    "Presence",
                    "Suspicious quick unlock \(String(format: "%.1f", elapsed))s after auto-lock with no physical HID input (physIdle=\(Self.fmt(physicalIdle))s); check macOS Require Password = Immediately"
                )
                lastEventSummary = L(
                    "自动锁屏后立即被系统弹回，请将系统“要求输入密码”设为立即",
                    "Screen unlocked immediately with no physical input — set macOS Require Password to Immediately"
                )

            case .logLockRequestTimedOut:
                DebugLog.warn("Presence", "Auto-lock request did not confirm OS screen lock within 3s")
            }
        }
    }

    private func handleStateTransition(from previous: PresenceState, to next: PresenceState, now: TimeInterval) {
        DebugLog.info("Presence", "State transition: \(previous.rawValue) -> \(next.rawValue) (\(Self.deviceSummary(trustedTelemetry)))")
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
            if previous == .away && !screenSecurity.isScreenLocked &&
                AppSettings.shared.dynamicIslandHUDEnabled && (now - lastHUDNotifyTime) > 15.0 {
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
            lastEventSummary = L("信号暂时不足，等待重新确认", "Signal uncertain — waiting for confirmation")
        }
    }

    private func broadcastEvent(_ event: PresenceEvent) {
        NotificationCenter.default.post(name: .finderXPresenceEvent, object: self, userInfo: ["event": event])
    }

    private func publishStatus() {
        NotificationCenter.default.post(name: Self.statusDidChange, object: self)
        NotificationCenter.default.post(name: .finderXPresenceDidChange, object: self)
    }

    // MARK: - BLE 广播批量处理与配对名参考

    private func drainAdvertisements() {
        let samples = advertisementInbox.drain()
        guard !samples.isEmpty, let central = centralManager, isScanning, !isPausedForSystemSleep else { return }
        let manager = ObjectIdentifier(central)
        let trusted = AppSettings.shared.presenceTrustedDevices
        let config = currentConfig()

        for sample in samples where sample.manager == manager && sample.timestamp >= lastScanRestartTime {
            lastAnyAdvertisementTime = max(lastAnyAdvertisementTime ?? sample.timestamp, sample.timestamp)

            if isDiscoverySessionActive {
                let identity = PresenceDiscoveryIdentity.resolve(
                    peripheralName: sample.name,
                    localName: sample.localName
                )
                if var existing = discoveredByUUID[sample.uuid] {
                    existing.rssi = sample.rssi
                    existing.lastSeen = sample.seenAt
                    existing.identity = existing.identity.preferring(identity)
                    existing.isAppleDevice = existing.isAppleDevice || sample.isApple
                    discoveredByUUID[sample.uuid] = existing
                } else {
                    discoveredByUUID[sample.uuid] = RawDiscoveredEntry(
                        peripheralUUID: sample.uuid,
                        identity: identity,
                        rssi: sample.rssi,
                        isAppleDevice: sample.isApple,
                        lastSeen: sample.seenAt
                    )
                }
            }

            if let idx = DeviceSignalFilter.matchTrustedDevice(
                peripheralUUID: sample.uuid,
                bluetoothAddress: nil,
                in: trusted
            ) {
                signalFilter.ingest(
                    deviceID: trusted[idx].id,
                    rawRSSI: sample.rssi,
                    timestamp: sample.timestamp,
                    config: config
                )
            }
        }
    }

    private func refreshIOBluetoothCacheIfNeeded(force: Bool) {
        guard isDiscoverySessionActive, bluetoothState == .poweredOn,
              CBManager.authorization == .allowedAlways else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard force || (now - lastIOBluetoothRefreshTime) >= 30.0 else { return }
        lastIOBluetoothRefreshTime = now
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        systemPairedDevices = paired.compactMap { device in
            guard let name = PresenceDiscoveryIdentity.readableName(device.name) else { return nil }
            return PresenceSystemBluetoothDevice(name: name, isConnected: device.isConnected())
        }.sorted {
            if $0.isConnected != $1.isConnected { return $0.isConnected }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private static func fmt(_ value: TimeInterval?) -> String {
        value.map { String(format: "%.1f", $0) } ?? "-"
    }

    private static func deviceSummary(_ telemetry: [PresenceTrustedDeviceTelemetry]) -> String {
        telemetry.enumerated().map { idx, t in
            let med = t.smoothedRSSI.map { String(format: "%.0f", $0) } ?? "-"
            let age = t.ageSeconds.map { String(format: "%.0f", $0) } ?? "-"
            return "D\(idx + 1)[med=\(med),age=\(age)s,\(t.evidence.rawValue)]"
        }.joined(separator: " ")
    }

    nonisolated private static func isAppleManufacturerData(_ data: Data?) -> Bool {
        guard let data, data.count >= 2 else { return false }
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
        let manager = ObjectIdentifier(central)
        Task { @MainActor in
            guard let current = self.centralManager, ObjectIdentifier(current) == manager else { return }
            self.bluetoothState = state
            if state == .poweredOn {
                self.refreshIOBluetoothCacheIfNeeded(force: true)
            } else {
                self.systemPairedDevices.removeAll()
            }
            self.reconcileScanAndTimer()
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
        guard DeviceSignalFilter.isValidRSSI(rssiValue) else { return }
        let sample = PresenceAdvertisement(
            manager: ObjectIdentifier(central),
            uuid: peripheral.identifier.uuidString,
            name: peripheral.name,
            localName: advertisementData[CBAdvertisementDataLocalNameKey] as? String,
            rssi: rssiValue,
            isApple: Self.isAppleManufacturerData(advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data),
            timestamp: ProcessInfo.processInfo.systemUptime,
            seenAt: Date()
        )
        advertisementInbox.append(sample)
    }
}
