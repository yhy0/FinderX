import AppKit
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import UserNotifications

// MARK: - Pure Testable Policy

struct BatteryGuardDecision: Equatable, Sendable {
    /// Whether the app should hold a `PreventUserIdleSystemSleep` IOPMAssertion.
    let shouldHoldSleepAssertion: Bool
    /// True when Keep-Awake was suppressed because battery dropped to/below the safety threshold on battery power.
    let isLowBatteryProtectionActive: Bool
    /// Desired SMC charge-inhibit transition: `true` = stop charging, `false` = resume charging, `nil` = keep current state.
    let nextChargeInhibit: Bool?
}

enum BatteryGuardPolicy {
    /// Hysteresis deadband below the target charge limit before resuming charging (prevents micro-cycling).
    static let sailingDeadbandPercent = 5

    static func evaluate(
        hasBattery: Bool,
        onBattery: Bool,
        capacity: Int,
        keepAwakeEnabled: Bool,
        lowProtectionEnabled: Bool,
        lowProtectionThreshold: Int,
        chargeLimitEnabled: Bool,
        chargeLimitPercent: Int,
        currentlyInhibitingCharge: Bool
    ) -> BatteryGuardDecision {
        let clampedLow = max(5, min(60, lowProtectionThreshold))
        let clampedLimit = max(50, min(95, chargeLimitPercent))

        let lowBatteryTriggered = hasBattery && lowProtectionEnabled && onBattery && (capacity <= clampedLow)
        let shouldHoldSleep = keepAwakeEnabled && !lowBatteryTriggered

        let nextInhibit: Bool?
        if !hasBattery || !chargeLimitEnabled || onBattery {
            nextInhibit = currentlyInhibitingCharge ? false : nil
        } else {
            let resumeThreshold = max(20, clampedLimit - sailingDeadbandPercent)
            if capacity >= clampedLimit && !currentlyInhibitingCharge {
                nextInhibit = true
            } else if capacity <= resumeThreshold && currentlyInhibitingCharge {
                nextInhibit = false
            } else {
                nextInhibit = nil
            }
        }

        return BatteryGuardDecision(
            shouldHoldSleepAssertion: shouldHoldSleep,
            isLowBatteryProtectionActive: lowBatteryTriggered,
            nextChargeInhibit: nextInhibit
        )
    }
}

/// Pure retry/backoff & log-deduplication state machine for SMC charge-inhibit
/// commands. Prevents unbounded 15-second subprocess + error storms when the
/// host SMC rejects charge-inhibit writes, while resetting immediately whenever
/// power state, helper availability, target polarity, or settings change.
struct BatteryGuardSMCRetryPolicy: Equatable, Sendable {
    static let backoffSeconds: [TimeInterval] = [60, 300, 900]

    struct FailureOutcome: Equatable, Sendable {
        let consecutiveFailures: Int
        let nextRetryDelay: TimeInterval?
        let circuitOpened: Bool
        let shouldLog: Bool
    }

    private(set) var consecutiveFailures = 0
    private(set) var lastFailedTarget: Bool?
    private(set) var nextRetryUptime: TimeInterval?
    private(set) var lastLoggedFailureTarget: Bool?
    private(set) var circuitOpen = false

    func canAttempt(target: Bool, now: TimeInterval) -> Bool {
        guard lastFailedTarget == target else { return true }
        if circuitOpen { return false }
        if let nextRetryUptime { return now >= nextRetryUptime }
        return true
    }

    mutating func recordFailure(target: Bool, now: TimeInterval) -> FailureOutcome {
        if lastFailedTarget != target {
            consecutiveFailures = 0
            circuitOpen = false
            nextRetryUptime = nil
            lastLoggedFailureTarget = nil
        }
        lastFailedTarget = target
        consecutiveFailures += 1
        if consecutiveFailures <= Self.backoffSeconds.count {
            let delay = Self.backoffSeconds[consecutiveFailures - 1]
            nextRetryUptime = now + delay
            let shouldLog = (lastLoggedFailureTarget != target)
            lastLoggedFailureTarget = target
            return FailureOutcome(
                consecutiveFailures: consecutiveFailures,
                nextRetryDelay: delay,
                circuitOpened: false,
                shouldLog: shouldLog
            )
        }
        let newlyOpened = !circuitOpen
        circuitOpen = true
        nextRetryUptime = nil
        lastLoggedFailureTarget = target
        return FailureOutcome(
            consecutiveFailures: consecutiveFailures,
            nextRetryDelay: nil,
            circuitOpened: newlyOpened,
            shouldLog: newlyOpened
        )
    }

    mutating func recordSuccess() {
        reset()
    }

    mutating func reset() {
        consecutiveFailures = 0
        lastFailedTarget = nil
        nextRetryUptime = nil
        lastLoggedFailureTarget = nil
        circuitOpen = false
    }
}

// MARK: - Live Snapshot & Service

struct BatteryGuardStatus: Equatable, Sendable {
    let hasBattery: Bool
    let capacity: Int
    let isOnBattery: Bool
    let isCharging: Bool
    let isCharged: Bool
    let adapterWatts: Int
    let timeRemainingMinutes: Int
    let isSleepAssertionActive: Bool
    let isLowBatteryProtectionActive: Bool
    let isSMCChargeInhibited: Bool
    let smcHelperSupportsChargeControl: Bool
    let nativeChargeLimitPercent: Int?
    let chargeLimitSummary: String
}

private func finderXBatteryPowerSourceCallback(context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let service = Unmanaged<BatteryGuardService>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async {
        service.handlePowerSourceChanged()
    }
}

@MainActor
final class BatteryGuardService {
    static let shared = BatteryGuardService()
    static let stateDidChangeNotification = Notification.Name("FinderX.batteryGuardStateDidChange")

    nonisolated private static let helperPath = FanHelperAuthorizationPolicy.installedPath

    private var runLoopSource: CFRunLoopSource?
    private var pollTimer: Timer?
    private var sleepAssertionID: IOPMAssertionID = 0
    private var settingsObserver: NSObjectProtocol?
    private var helperObserver: NSObjectProtocol?

    private let workerQueue = DispatchQueue(label: "com.local.finderx.batteryguard", qos: .utility)

    private var hasBattery = false
    private var capacity = 100
    private var isOnBattery = false
    private var isCharging = false
    private var isCharged = false
    private var adapterWatts = 0
    private var timeRemainingMinutes = -1

    private var lastPowerOnBattery: Bool?
    private var wasLowBatteryProtectionActive = false
    private var isSMCChargeInhibited = false
    private var isApplyingSMC = false
    private var reevaluateAfterSMC = false
    private var smcRetryPolicy = BatteryGuardSMCRetryPolicy()
    private var nativeChargePlistModification: Date?
    private var smcHelperSupportsChargeControl = false
    private var nativeChargeLimitPercent: Int?

    private(set) var currentStatus = BatteryGuardStatus(
        hasBattery: false,
        capacity: 100,
        isOnBattery: false,
        isCharging: false,
        isCharged: false,
        adapterWatts: 0,
        timeRemainingMinutes: -1,
        isSleepAssertionActive: false,
        isLowBatteryProtectionActive: false,
        isSMCChargeInhibited: false,
        smcHelperSupportsChargeControl: false,
        nativeChargeLimitPercent: nil,
        chargeLimitSummary: ""
    )

    private init() {}

    func start() {
        guard runLoopSource == nil else { return }

        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource(finderXBatteryPowerSourceCallback, context)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .appSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.smcRetryPolicy.reset()
                self?.syncPolling()
                self?.evaluateNow(allowNotifications: false)
            }
        }

        helperObserver = NotificationCenter.default.addObserver(
            forName: SystemMonitorService.fanHelperStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.smcRetryPolicy.reset()
                self?.refreshHelperCapabilityAsync()
            }
        }

        readPowerSourceSnapshot()
        lastPowerOnBattery = isOnBattery
        refreshNativeChargeLimit()
        refreshHelperCapabilityAsync()
        evaluateNow(allowNotifications: false)

        syncPolling()
    }

    private func syncPolling() {
        let settings = AppSettings.shared
        let needsPoll = hasBattery && (settings.batteryKeepAwakeEnabled || settings.batteryChargeLimitEnabled || settings.batteryPowerAlertsEnabled)
        guard needsPoll else { pollTimer?.invalidate(); pollTimer = nil; return }
        guard pollTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.readPowerSourceSnapshot()
                self?.refreshNativeChargeLimit()
                self?.evaluateNow(allowNotifications: false)
            }
        }
        timer.tolerance = 1.0
        pollTimer = timer
    }

    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        pollTimer?.invalidate()
        pollTimer = nil
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
            self.settingsObserver = nil
        }
        if let helperObserver {
            NotificationCenter.default.removeObserver(helperObserver)
            self.helperObserver = nil
        }
        releaseSleepAssertion()
    }

    func refreshNow() {
        smcRetryPolicy.reset()
        readPowerSourceSnapshot()
        refreshNativeChargeLimit()
        refreshHelperCapabilityAsync()
        evaluateNow(allowNotifications: false)
    }

    func handlePowerSourceChanged() {
        smcRetryPolicy.reset()
        readPowerSourceSnapshot()
        syncPolling()
        refreshNativeChargeLimit()
        evaluateNow(allowNotifications: true)
    }

    // MARK: - Evaluation

    private func evaluateNow(allowNotifications: Bool) {
        let s = AppSettings.shared
        let decision = BatteryGuardPolicy.evaluate(
            hasBattery: hasBattery,
            onBattery: isOnBattery,
            capacity: capacity,
            keepAwakeEnabled: s.batteryKeepAwakeEnabled,
            lowProtectionEnabled: s.batteryLowProtectionEnabled,
            lowProtectionThreshold: s.batteryLowProtectionThreshold,
            chargeLimitEnabled: s.batteryChargeLimitEnabled,
            chargeLimitPercent: s.batteryChargeLimitPercent,
            currentlyInhibitingCharge: isSMCChargeInhibited
        )

        // 1. Sleep assertion management
        if decision.shouldHoldSleepAssertion {
            acquireSleepAssertion()
        } else {
            releaseSleepAssertion()
        }

        // 2. Power transition & low-battery alerts
        if allowNotifications && s.batteryPowerAlertsEnabled && hasBattery {
            if let prev = lastPowerOnBattery, prev != isOnBattery {
                if isOnBattery {
                    let estText: String
                    if timeRemainingMinutes > 0 {
                        let h = timeRemainingMinutes / 60
                        let m = timeRemainingMinutes % 60
                        let dur = h > 0 ? L("\(h)小时\(m)分钟", "\(h)h \(m)m") : L("\(m)分钟", "\(m)m")
                        estText = L("，预计续航约 \(dur)", ", est. \(dur) remaining")
                    } else {
                        estText = ""
                    }
                    postSystemNotification(
                        id: "finderx.power.disconnect",
                        title: L("外部电源已断开", "AC Power Disconnected"),
                        body: L("已切换至电池供电，当前电量 \(capacity)%\(estText)。", "Switched to battery power (\(capacity)%\(estText)).")
                    )
                } else {
                    let adp = adapterWatts > 0 ? L("（\(adapterWatts)W 适配器）", " (\(adapterWatts)W adapter)") : ""
                    postSystemNotification(
                        id: "finderx.power.restore",
                        title: L("外部电源已恢复", "AC Power Restored"),
                        body: L("已恢复交流供电\(adp)，当前电量 \(capacity)%。", "Back on AC power\(adp), battery at \(capacity)%.")
                    )
                }
            }

            if decision.isLowBatteryProtectionActive && !wasLowBatteryProtectionActive && s.batteryKeepAwakeEnabled {
                postSystemNotification(
                    id: "finderx.power.lowprotect",
                    title: L("低电量保护已触发", "Low Battery Protection Active"),
                    body: L(
                        "电池电量降至 \(capacity)%（≤ \(s.batteryLowProtectionThreshold)%），Finder X 已自动释放防休眠，避免过度放电损坏电池。",
                        "Battery dropped to \(capacity)% (≤ \(s.batteryLowProtectionThreshold)%). Keep-Awake has been released to protect battery health."
                    )
                )
            }
        }
        lastPowerOnBattery = isOnBattery
        wasLowBatteryProtectionActive = decision.isLowBatteryProtectionActive

        // 3. SMC Charge Limit (Sailing Mode)
        if let desiredInhibit = decision.nextChargeInhibit {
            applyChargeInhibitAsync(desiredInhibit)
        }

        publishStatus(lowProtectionActive: decision.isLowBatteryProtectionActive)
    }

    private func publishStatus(lowProtectionActive: Bool) {
        let s = AppSettings.shared
        let summary: String
        if !hasBattery {
            summary = L("台式机（无内置电池）", "Desktop (No internal battery)")
        } else if s.batteryChargeLimitEnabled {
            if isSMCChargeInhibited {
                summary = L("已停充守护（上限 \(s.batteryChargeLimitPercent)%）", "Charging paused (limit \(s.batteryChargeLimitPercent)%)")
            } else if smcHelperSupportsChargeControl {
                summary = L("Sailing 守护中（上限 \(s.batteryChargeLimitPercent)%）", "Sailing guard active (limit \(s.batteryChargeLimitPercent)%)")
            } else {
                summary = L("需安装/更新特权助手以启用硬件限充", "Install/update privileged helper for SMC limit")
            }
        } else if let native = nativeChargeLimitPercent {
            summary = L("macOS 原生限充（\(native)%）", "macOS Native Limit (\(native)%)")
        } else {
            summary = L("未开启限充", "Charge limit off")
        }

        let next = BatteryGuardStatus(
            hasBattery: hasBattery,
            capacity: capacity,
            isOnBattery: isOnBattery,
            isCharging: isCharging,
            isCharged: isCharged,
            adapterWatts: adapterWatts,
            timeRemainingMinutes: timeRemainingMinutes,
            isSleepAssertionActive: sleepAssertionID != 0,
            isLowBatteryProtectionActive: lowProtectionActive,
            isSMCChargeInhibited: isSMCChargeInhibited,
            smcHelperSupportsChargeControl: smcHelperSupportsChargeControl,
            nativeChargeLimitPercent: nativeChargeLimitPercent,
            chargeLimitSummary: summary
        )
        if next != currentStatus {
            currentStatus = next
            NotificationCenter.default.post(name: Self.stateDidChangeNotification, object: self)
        }
    }

    // MARK: - IOPM Sleep Assertion

    private func acquireSleepAssertion() {
        guard sleepAssertionID == 0 else { return }
        var id: IOPMAssertionID = 0
        let reason = "Finder X: Smart Battery Guard Keep-Awake" as CFString
        let kr = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &id
        )
        if kr == kIOReturnSuccess {
            sleepAssertionID = id
            DebugLog.info("BatteryGuard", "Acquired keep-awake sleep assertion id=\(id)")
        } else {
            DebugLog.error("BatteryGuard", "Failed to acquire sleep assertion kr=\(kr)")
        }
    }

    private func releaseSleepAssertion() {
        guard sleepAssertionID != 0 else { return }
        let id = sleepAssertionID
        IOPMAssertionRelease(id)
        sleepAssertionID = 0
        DebugLog.info("BatteryGuard", "Released keep-awake sleep assertion id=\(id)")
    }

    // MARK: - SMC Charge Inhibit via FinderXFanHelper

    private func refreshHelperCapabilityAsync() {
        workerQueue.async { [weak self] in
            let supported = Self.checkHelperSupportsChargeControl()
            DispatchQueue.main.async {
                guard let self else { return }
                let changed = (self.smcHelperSupportsChargeControl != supported)
                self.smcHelperSupportsChargeControl = supported
                if changed {
                    self.evaluateNow(allowNotifications: false)
                }
            }
        }
    }

    nonisolated private static func checkHelperSupportsChargeControl() -> Bool {
        FanHelperAuthorizationPolicy.isInstalledAndAuthorized()
    }

    private func applyChargeInhibitAsync(_ inhibit: Bool) {
        guard smcHelperSupportsChargeControl else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard smcRetryPolicy.canAttempt(target: inhibit, now: now) else { return }
        if isApplyingSMC { reevaluateAfterSMC = true; return }
        isApplyingSMC = true
        let limitPercent = AppSettings.shared.batteryChargeLimitPercent
        workerQueue.async { [weak self] in
            let ok = Self.runHelperChargeInhibit(inhibit: inhibit, fallbackIntelLimit: inhibit ? limitPercent : 100)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isApplyingSMC = false
                if ok {
                    self.smcRetryPolicy.recordSuccess()
                    self.isSMCChargeInhibited = inhibit
                    DebugLog.info("BatteryGuard", "SMC charge inhibit set to \(inhibit) (cap=\(self.capacity)%, limit=\(limitPercent)%)")
                } else {
                    let outcome = self.smcRetryPolicy.recordFailure(
                        target: inhibit,
                        now: ProcessInfo.processInfo.systemUptime
                    )
                    if outcome.shouldLog {
                        if outcome.circuitOpened {
                            DebugLog.warn(
                                "BatteryGuard",
                                "SMC charge inhibit failed \(outcome.consecutiveFailures)x (target=\(inhibit)); pausing retries until power/helper/settings change"
                            )
                        } else {
                            let delay = Int(outcome.nextRetryDelay ?? 0)
                            DebugLog.error(
                                "BatteryGuard",
                                "SMC charge inhibit failed (target=\(inhibit)); next retry in \(delay)s"
                            )
                        }
                    }
                }
                self.publishStatus(lowProtectionActive: self.wasLowBatteryProtectionActive)
                if self.reevaluateAfterSMC {
                    self.reevaluateAfterSMC = false
                    self.evaluateNow(allowNotifications: false)
                }
            }
        }
    }

    nonisolated private static func runHelperChargeInhibit(inhibit: Bool, fallbackIntelLimit: Int) -> Bool {
        // Fresh check: do not allow a stale capability result to reach an
        // older unauthorized protocol after helper replacement.
        guard FanHelperAuthorizationPolicy.isInstalledAndAuthorized() else { return false }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: helperPath)
        proc.arguments = ["--charge-inhibit", inhibit ? "1" : "0"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                return true
            }
        } catch {
            return false
        }

        // Intel fallback via BCLM
        guard FanHelperAuthorizationPolicy.isInstalledAndAuthorized() else { return false }
        let intelProc = Process()
        intelProc.executableURL = URL(fileURLWithPath: helperPath)
        intelProc.arguments = ["--charge-limit", "\(max(20, min(100, fallbackIntelLimit)))"]
        intelProc.standardOutput = FileHandle.nullDevice
        intelProc.standardError = FileHandle.nullDevice
        do {
            try intelProc.run()
            intelProc.waitUntilExit()
            return intelProc.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Power Source & Native Limit Readers

    private func readPowerSourceSnapshot() {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            hasBattery = false
            isOnBattery = false
            return
        }

        var found = false
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            let type = info[kIOPSTypeKey] as? String ?? ""
            if type == kIOPSInternalBatteryType {
                found = true
                hasBattery = true
                let state = info[kIOPSPowerSourceStateKey] as? String ?? kIOPSACPowerValue
                isOnBattery = (state == kIOPSBatteryPowerValue)
                capacity = info[kIOPSCurrentCapacityKey] as? Int ?? 100
                isCharging = info[kIOPSIsChargingKey] as? Bool ?? false
                isCharged = info[kIOPSIsChargedKey] as? Bool ?? false
                if isOnBattery, let tte = info[kIOPSTimeToEmptyKey] as? Int, tte > 0 && tte < 60000 {
                    timeRemainingMinutes = tte
                } else {
                    timeRemainingMinutes = -1
                }
                break
            }
        }

        if !found {
            hasBattery = false
            isOnBattery = false
            capacity = 100
            isCharging = false
            isCharged = false
            timeRemainingMinutes = -1
        }

        if let adapterDetails = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any],
           let watts = adapterDetails[kIOPSPowerAdapterWattsKey] as? Int {
            adapterWatts = watts
        } else if isOnBattery {
            adapterWatts = 0
        }
    }

    private func refreshNativeChargeLimit() {
        let path = "/Library/Preferences/com.apple.powerd.charging.plist"
        guard hasBattery, let modification = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date else {
            nativeChargeLimitPercent = nil; nativeChargePlistModification = nil; return
        }
        guard modification != nativeChargePlistModification else { return }
        nativeChargePlistModification = modification
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let policiesData = plist["policies"] as? Data,
              let rawPlist = try? PropertyListSerialization.propertyList(from: policiesData, options: [], format: nil) as? [String: Any],
              let objects = rawPlist["$objects"] as? [Any] else {
            nativeChargeLimitPercent = nil
            return
        }

        for item in objects {
            guard let dict = item as? [String: Any],
                  let limit = dict["soclimit"] as? Int else { continue }
            let terminated = (dict["terminated"] as? Bool) ?? ((dict["terminated"] as? Int) == 1)
            let noChargeToFull = (dict["noChargeToFull"] as? Bool) ?? ((dict["noChargeToFull"] as? Int) == 1)
            if !terminated && (noChargeToFull || limit < 100) {
                nativeChargeLimitPercent = limit
                return
            }
        }
        nativeChargeLimitPercent = nil
    }

    private func postSystemNotification(id: String, title: String, body: String) {
        // Guard UNUserNotificationCenter when running as an unbundled debug binary
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            DebugLog.info("BatteryGuard", "Notification: \(title) — \(body)")
            return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        }
    }
}
