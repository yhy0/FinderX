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
    func hasPendingTrustedSample(manager: ObjectIdentifier, trustedUUIDs: Set<String>,
                                 since: TimeInterval) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return samples.contains { sample in
            sample.manager == manager && sample.timestamp >= since &&
                trustedUUIDs.contains(sample.uuid.lowercased())
        }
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
/// - System pairing names shown separately for reference; never correlate a BLE UUID to a MAC by name.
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
    // Timestamp only, no identity or retained advertisement payload. This
    // distinguishes a two-peer radio gap from a shared scanner outage.
    private var lastOtherAdvertisementTime: TimeInterval?
    private var lastScanRestartTime: TimeInterval = 0
    private var lastIOBluetoothRefreshTime: TimeInterval = 0
    private var lastWakeTimestamp: TimeInterval?
    private var lastHUDNotifyTime: TimeInterval = 0

    private var overallState: PresenceState = .unknown
    private var isManualLockGuarded = false
    private var lastEventSummary: String?
    private var trustedTelemetry: [PresenceTrustedDeviceTelemetry] = []
    private var autoLockGate = PresenceSessionAutoLockGate()
    private var lockStatus: PresenceLockStatus = .disabled
    private var appliedConfig: PresenceConfig?
    private var appliedTrustedIDs: Set<UUID> = []
    private var lastTraceTime: TimeInterval = -.infinity
    private var lastTraceSignature = ""

    private struct RawDiscoveredEntry {
        let peripheralUUID: String
        var identity: PresenceDiscoveryIdentity
        var rssi: Int
        var isAppleDevice: Bool
        var lastSeen: Date
    }

    private var discoveredByUUID: [String: RawDiscoveredEntry] = [:]
    /// Names from IOBluetooth's pairing database, for user reference only.
    /// No public API maps a CBPeer.identifier to this list by device name.
    private var systemPairedDevices: [PresenceSystemBluetoothDevice] = []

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
        let config = currentConfig()
        let trustedIDs = Set(AppSettings.shared.presenceTrustedDevices.map(\.id))
        // Toggling policies, thresholds or the device set is not physical departure.
        if appliedConfig != config || appliedTrustedIDs != trustedIDs {
            appliedConfig = config; appliedTrustedIDs = trustedIDs
            resetPresenceEvidence()
        }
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
        systemPairedDevices.removeAll()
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

    /// Only a currently displayed, named and unambiguous peer may be approved.
    /// The user confirms the name, but tracking uses its exact Core Bluetooth UUID.
    @discardableResult
    func addTrustedDevice(from discovered: PresenceDiscoveredDevice) -> PresenceTrustedDevice? {
        guard isDiscoverySessionActive,
              let current = presenceDiscoveredDevice(withID: discovered.peripheralUUID, in: liveSnapshot.discoveredDevices),
              current.canBind, current.name == discovered.name,
              current.nameSource == discovered.nameSource else { return nil }
        var list = AppSettings.shared.presenceTrustedDevices
        guard PresencePolicyEngine.matchTrustedDevice(
            peripheralUUID: current.peripheralUUID, bluetoothAddress: nil, in: list
        ) == nil else { return nil }

        let newDevice = PresenceTrustedDevice(
            name: current.name,
            peripheralUUID: current.peripheralUUID,
            isAppleDevice: current.isAppleDevice
        )
        list.append(newDevice)
        AppSettings.shared.presenceTrustedDevices = list
        estimator.ingest(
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
        estimator.pruneTracks(keeping: Set(updated.map(\.id)))
        if updated.isEmpty {
            overallState = .unknown
            trustedTelemetry = []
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
                let bound = PresencePolicyEngine.matchTrustedDevice(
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
            isManualLockGuarded: isManualLockGuarded,
            trustedTelemetry: trustedTelemetry,
            discoveredDevices: PresenceDiscoveredDevice.namedCandidates(from: activeDiscovered),
            anonymousObservationCount: activeDiscovered.filter { !$0.isNamed }.count,
            systemPairedDevices: isDiscoverySessionActive ? systemPairedDevices : [],
            lastEventSummary: lastEventSummary,
            lockStatus: lockStatus,
            lockSession: s.presenceEnabled && s.presenceLockOnAwayEnabled ? autoLockGate.session : nil
        )
    }

    // MARK: - Private Setup & Scanning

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

    private func wireScreenSecurityCallbacks() {
        screenSecurity.onScreenLocked = { [weak self] wasTriggeredByFinderX, hidIdleSeconds in
            guard let self else { return }
            self.autoLockGate.reset(at: ProcessInfo.processInfo.systemUptime)
            let config = self.currentConfig()
            self.lockStatus = AppSettings.shared.presenceEnabled && config.lockOnAwayEnabled ? .screenLocked : .disabled
            DebugLog.info("Presence", "OS confirmed screen lock; prior session baseline cleared")
            if config.manualLockGuardEnabled && PresencePolicyEngine.isLikelyManualLock(
                wasTriggeredByFinderX: wasTriggeredByFinderX,
                hidIdleSeconds: hidIdleSeconds
            ) {
                self.isManualLockGuarded = true
                self.lastEventSummary = L("检测到手动锁屏，已开启防误唤醒保护", "Manual lock detected — wake guard active")
                DebugLog.info("Presence", "Manual lock heuristic triggered (idle=\(String(format: "%.1f", hidIdleSeconds))s)")
                self.broadcastEvent(.manualLockGuarded)
            }
            self.publishStatus()
        }

        screenSecurity.onScreenUnlocked = { [weak self] in
            guard let self else { return }
            // macOS authenticated this session, not the physical identity of
            // whoever unlocked it. Never re-lock the same departure episode
            // while devices are still reported away.
            self.autoLockGate.reset(at: ProcessInfo.processInfo.systemUptime)
            self.lockStatus = AppSettings.shared.presenceEnabled && self.currentConfig().lockOnAwayEnabled ? .notArmed : .disabled
            self.isManualLockGuarded = false
            self.lastEventSummary = nil
            DebugLog.info("Presence", "Screen unlocked; new session waits for independently confirmed nearby devices")
            self.publishStatus()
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
        systemPairedDevices.removeAll()
        resetPresenceEvidence()
        appliedConfig = nil; appliedTrustedIDs.removeAll()
        lockStatus = .disabled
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
        resetPresenceEvidence()
        central.scanForPeripherals(withServices: nil, options: options)
        isScanning = true
        lastScanRestartTime = ProcessInfo.processInfo.systemUptime
        lastAnyAdvertisementTime = nil
        DebugLog.info("Presence", "Started passive BLE scanning")
    }

    private func stopPassiveScan() {
        if let central = centralManager, isScanning {
            central.stopScan()
        }
        isScanning = false
        resetPresenceEvidence()
    }

    private func resetPresenceEvidence() {
        lastOtherAdvertisementTime = nil
        estimator.reset(); autoLockGate.reset(at: ProcessInfo.processInfo.systemUptime)
        overallState = .unknown; trustedTelemetry = []
        lockStatus = AppSettings.shared.presenceEnabled && AppSettings.shared.presenceLockOnAwayEnabled ? .unavailable : .disabled
        lastEventSummary = nil
        lastTraceTime = -.infinity; lastTraceSignature = ""
    }

    // MARK: - Periodic Evaluation & Watchdog

    private func evaluationTick() {
        let now = ProcessInfo.processInfo.systemUptime

        // Watchdog: recover if macOS BLE stack silently stops delivering advertisements while awake.
        let lastAdv = lastAnyAdvertisementTime ?? lastScanRestartTime
        if isScanning && !isPausedForSystemSleep && !screenSecurity.isSystemAsleep,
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
            refreshIOBluetoothCacheIfNeeded(force: false)
            let cutoff = Date().addingTimeInterval(-20.0)
            discoveredByUUID = discoveredByUUID.filter { $0.value.lastSeen >= cutoff }
        }

        evaluateNow()
    }

    private func scanIsHealthy(at now: TimeInterval) -> Bool {
        isScanning && bluetoothState == .poweredOn && centralManager?.state == .poweredOn &&
            CBManager.authorization == .allowedAlways &&
            !isPausedForSystemSleep && !screenSecurity.isSystemAsleep &&
            now - lastScanRestartTime >= 2 &&
            lastAnyAdvertisementTime.map { now >= $0 && now - $0 < 20 } == true
    }

    private func evaluateNow() {
        let trusted = AppSettings.shared.presenceTrustedDevices
        let config = currentConfig()
        let now = ProcessInfo.processInfo.systemUptime

        let result = estimator.evaluate(trustedDevices: trusted, now: now, config: config)
        let previousState = overallState
        let scanHealthy = scanIsHealthy(at: now)
        overallState = scanHealthy ? result.overall : .unknown
        trustedTelemetry = result.telemetry

        if AppSettings.shared.presenceEnabled && !trusted.isEmpty {
            let idle = ScreenSecurityService.currentHIDIdleSeconds()
            lockStatus = autoLockGate.evaluate(state: overallState, telemetry: trustedTelemetry, now: now,
                                               hidIdle: idle, scanHealthy: scanHealthy, screenLocked: screenSecurity.isScreenLocked,
                                               enabled: config.lockOnAwayEnabled, protectionSeconds: config.effectiveProtectionSeconds,
                                               matchMode: config.matchMode,
                                               otherAdvertisementTime: lastOtherAdvertisementTime)
            tracePresence(now: now, idle: idle, scanHealthy: scanHealthy, config: config,
                          force: previousState != overallState)
            let policyInput = PresencePolicyInput(
                previousState: previousState,
                currentState: overallState,
                isScreenLocked: screenSecurity.isScreenLocked,
                isDisplayAsleep: screenSecurity.isDisplayAsleep,
                isSystemAsleep: screenSecurity.isSystemAsleep || isPausedForSystemSleep,
                isManualLockGuarded: isManualLockGuarded,
                lastWakeTimestamp: lastWakeTimestamp,
                now: now,
                config: config,
                autoLockAuthorized: lockStatus == .eligible,
                autoLockEvidence: autoLockGate.timing?.evidence,
                confirmedDepartureForWakeGuard: trustedTelemetry.contains { $0.evidence == .weakConfirmed },
                autoLockState: autoLockGate.session.state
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
                    // Recheck immediately before invoking the real system lock;
                    // the user may have interacted after the periodic decision.
                    // Drain packets already delivered by CoreBluetooth and
                    // recompute both radio and input evidence immediately;
                    // a near/mid packet may have arrived during callbacks.
                    drainAdvertisements()
                    let latestConfig = currentConfig()
                    let latestTrusted = AppSettings.shared.presenceTrustedDevices
                    guard latestConfig == config, Set(latestTrusted.map(\.id)) == Set(trusted.map(\.id)) else {
                        autoLockGate.reset(at: ProcessInfo.processInfo.systemUptime); lockStatus = .notArmed
                        DebugLog.info("Presence", "Pre-lock recheck canceled after settings or trusted-device change")
                        continue
                    }
                    let latestLocked = screenSecurity.isScreenLocked || ScreenSecurityService.querySessionScreenIsLocked()
                    let latestIdle = ScreenSecurityService.currentHIDIdleSeconds()
                    let latestNow = ProcessInfo.processInfo.systemUptime
                    let latestHealthy = scanIsHealthy(at: latestNow)
                    let latest = estimator.evaluate(trustedDevices: latestTrusted, now: latestNow, config: latestConfig)
                    let latestState = latestHealthy ? latest.overall : .unknown
                    lockStatus = autoLockGate.evaluate(state: latestState, telemetry: latest.telemetry,
                        now: latestNow, hidIdle: latestIdle, scanHealthy: latestHealthy,
                        screenLocked: latestLocked,
                        enabled: AppSettings.shared.presenceEnabled && latestConfig.lockOnAwayEnabled,
                        protectionSeconds: latestConfig.effectiveProtectionSeconds,
                        matchMode: latestConfig.matchMode,
                        otherAdvertisementTime: lastOtherAdvertisementTime)
                    guard lockStatus == .eligible else {
                        tracePresence(now: latestNow, idle: latestIdle, scanHealthy: latestHealthy, config: latestConfig, force: true,
                                      stateOverride: latestState, telemetryOverride: latest.telemetry)
                        continue
                    }
                    // If another trusted receipt is already waiting on the
                    // callback queue, do not commit an accelerated lock from a
                    // stale snapshot. The next evaluation handles that packet.
                    if autoLockGate.timing?.evidence.isAcceleratedRadioEvidence == true,
                       let central = centralManager,
                       advertisementInbox.hasPendingTrustedSample(
                        manager: ObjectIdentifier(central),
                        trustedUUIDs: Set(latestTrusted.map { $0.peripheralUUID.lowercased() }),
                        since: lastScanRestartTime) {
                        continue
                    }
                    autoLockGate.markAttempted()
                    tracePresence(now: latestNow, idle: latestIdle, scanHealthy: latestHealthy, config: latestConfig, force: true,
                                      stateOverride: latestState, telemetryOverride: latest.telemetry)
                    if screenSecurity.lockScreenNow(reason: "confirmed-presence-departure") {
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
                        lastWakeTimestamp = now
                        lastEventSummary = L("可信设备靠近，已唤醒屏幕", "Trusted device nearby — woke display")
                        broadcastEvent(.didWakeDisplay)
                    }
                }
            }
        } else {
            autoLockGate.reset(at: now); lockStatus = .disabled
        }

        publishStatus()
    }

    /// Bounded snapshots of trusted peers only; no names, UUIDs, MAC addresses,
    /// raw advertisement payloads, keystrokes or untrusted-device tracking.
    private func tracePresence(now: TimeInterval, idle: TimeInterval, scanHealthy: Bool, config: PresenceConfig,
                               force: Bool, stateOverride: PresenceState? = nil,
                               telemetryOverride: [PresenceTrustedDeviceTelemetry]? = nil) {
        guard DebugLog.isEnabled else { return }
        let traceState = stateOverride ?? overallState
        let traceTelemetry = telemetryOverride ?? trustedTelemetry
        let session = autoLockGate.session
        let monitored = traceTelemetry.enumerated().compactMap { index, item in session.monitoredDeviceIDs.contains(item.device.id) ? "D\(index+1)" : nil }.joined(separator: ",")
        let signature = "\(traceState.rawValue)/\(lockStatus.rawValue)/\(session.state.rawValue)/\(monitored)/" + traceTelemetry.map { $0.evidence.rawValue }.joined(separator: ",")
        guard force || signature != lastTraceSignature || now - lastTraceTime >= 2 else { return }
        lastTraceTime = now; lastTraceSignature = signature
        func number(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "-" }
        let devices = traceTelemetry.enumerated().map { index, t in
            "D\(index + 1){raw=\(t.rawRSSI.map(String.init) ?? "-"),median=\(number(t.medianRSSI)),ema=\(number(t.smoothedRSSI)),packets=\(t.validPacketCount),buckets=\(t.windowBucketCount),range=\(number(t.windowMinRSSI))..\(number(t.windowMaxRSSI)),trend=\(number(t.trendDBPerSecond))dB/s,age=\(number(t.ageSeconds)),p90=\(number(t.intervalP90)),soft=\(number(t.softLossSeconds)),hard=\(number(t.hardLossSeconds)),weakN=\(t.weakSamples),weakS=\(number(t.weakDwellSeconds)),weakGap=\(t.weakGapCandidate),strongNear=\(t.strongNearPacket),evidence=\(t.evidence.rawValue),state=\(t.state.rawValue)}"
        }.joined(separator: " ")
        let timing = autoLockGate.timing
        let gateTiming = "lockEvidence=\(timing?.evidence.rawValue ?? "-") episodeAge=\(number(timing?.episodeAge))s confirmedAge=\(number(timing?.confirmedAge))s requiredDelay=\(number(timing?.requiredDelay))s requiredIdle=\(number(timing?.requiredIdle))s"
        let ambientAge = lastOtherAdvertisementTime.map { max(0, now - $0) }
        let input = ScreenSecurityService.hidIdleDiagnostics()
        let idleBreakdown = "keyIdle=\(number(input.keyboard))s pointerIdle=\(number(input.pointer))s wheelIdle=\(number(input.wheel))s hidSystemIdle=\(number(input.hidSystem))s otherBLEAge=\(number(ambientAge))s"
        DebugLog.info("Presence", "Trace mode=\(config.matchMode.rawValue) near=\(config.nearThresholdDBm) away=\(config.effectiveAwayThresholdDBm) protection=\(number(config.effectiveProtectionSeconds))s scanHealthy=\(scanHealthy) overall=\(traceState.rawValue) idle=\(number(idle >= 0 ? idle : nil))s lockGate=\(lockStatus.rawValue) scope=\(session.state.rawValue) monitored=\(monitored.isEmpty ? "-" : monitored) \(gateTiming) \(idleBreakdown) \(devices)")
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
            lastEventSummary = L("信号暂时不足，等待重新确认", "Signal uncertain — waiting for confirmation")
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
        let trusted = AppSettings.shared.presenceTrustedDevices
        let config = currentConfig()
        for sample in samples where sample.manager == manager && sample.timestamp >= lastScanRestartTime {
            handleDiscoveryOnMain(sample, trusted: trusted, config: config)
        }
    }

    private func handleDiscoveryOnMain(_ sample: PresenceAdvertisement, trusted: [PresenceTrustedDevice], config: PresenceConfig) {
        let peripheralUUID = sample.uuid
        let now = sample.timestamp
        lastAnyAdvertisementTime = max(lastAnyAdvertisementTime ?? now, now)

        if isDiscoverySessionActive {
            let identity = PresenceDiscoveryIdentity.resolve(peripheralName: sample.name, localName: sample.localName)
            if var existing = discoveredByUUID[peripheralUUID] {
                existing.rssi = sample.rssi
                existing.lastSeen = sample.seenAt
                existing.identity = existing.identity.preferring(identity)
                existing.isAppleDevice = existing.isAppleDevice || sample.isApple
                discoveredByUUID[peripheralUUID] = existing
            } else {
                discoveredByUUID[peripheralUUID] = RawDiscoveredEntry(
                    peripheralUUID: peripheralUUID,
                    identity: identity,
                    rssi: sample.rssi,
                    isAppleDevice: sample.isApple,
                    lastSeen: sample.seenAt
                )
            }
        }

        // No MAC is furnished by this callback. Matching a device name from
        // IOBluetooth would incorrectly trust a second device with the same name.
        guard let idx = PresencePolicyEngine.matchTrustedDevice(
            peripheralUUID: peripheralUUID, bluetoothAddress: nil, in: trusted
        ) else {
            lastOtherAdvertisementTime = max(lastOtherAdvertisementTime ?? now, now)
            return
        }
        estimator.ingest(deviceID: trusted[idx].id, rawRSSI: sample.rssi, timestamp: now, config: config)
    }

    private func refreshIOBluetoothCacheIfNeeded(force: Bool) {
        // Read only the already-paired system list during an explicit discovery
        // session, after Core Bluetooth authorization. No inquiry, connect, remote
        // name request, or assignment of an address to a BLE advertisement.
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
        let manager = ObjectIdentifier(central)
        Task { @MainActor in
            // Ignore late events from an invalidated central manager.
            guard let current = self.centralManager, ObjectIdentifier(current) == manager else { return }
            self.bluetoothState = state
            if state == .poweredOn { self.refreshIOBluetoothCacheIfNeeded(force: true) }
            else { self.systemPairedDevices.removeAll() }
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
