import AppKit
import CNVMeSMART
import CryptoKit
import Security
import Darwin
import Foundation
import IOKit
import IOKit.ps

struct ProcessStartIdentity: Equatable, Hashable, Sendable {
    let seconds: UInt64
    let microseconds: UInt64
    let uid: UInt32

    static func read(pid: Int32) -> Self? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Self(seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec, uid: info.pbi_uid)
    }

    func matches(pid: Int32) -> Bool { Self.read(pid: pid) == self }
}

struct SystemProcessUsage: Equatable {
    let pid: Int32
    let name: String
    let executablePath: String
    let cpuPercent: Double
    let memoryBytes: Int64
    var startIdentity: ProcessStartIdentity? = nil

    var appBundleURL: URL? {
        if startIdentity?.matches(pid: pid) == true, let app = NSRunningApplication(processIdentifier: pid), let url = app.bundleURL {
            return url
        }
        var url = URL(fileURLWithPath: executablePath)
        for _ in 0..<6 {
            if url.pathExtension.lowercased() == "app" {
                return url
            }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        return nil
    }

    var revealURL: URL {
        appBundleURL ?? URL(fileURLWithPath: executablePath)
    }

    var isSystemCritical: Bool {
        if pid <= 1 || pid == getpid() { return true }
        let protected: Set<String> = [
            "kernel_task", "launchd", "windowserver", "loginwindow", "finder",
            "dock", "systemuiserver", "mds", "mds_stores", "coreaudiod",
            "bluetoothd", "airportd", "usereventagent", "distnoted",
            "notifyd", "cfprefsd", "securityd", "trustd", "fseventsd", "configd"
        ]
        return protected.contains(name.lowercased())
    }
}

enum MemoryPressureLevel: Int, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4

    var title: String {
        switch self {
        case .normal: return L("压力正常", "Normal")
        case .warning: return L("压力偏高", "Warning")
        case .critical: return L("压力严重", "Critical")
        }
    }
}

enum DiskSMARTStatus: Equatable {
    case verified
    case warning
    case failing
    case notSupported
    case unknown

    var title: String {
        switch self {
        case .verified: return L("正常 (已验证)", "Verified")
        case .warning: return L("告警", "Warning")
        case .failing: return L("异常", "Failing")
        case .notSupported: return L("不支持 S.M.A.R.T.", "Not Supported")
        case .unknown: return L("检测中", "Unknown")
        }
    }

    var shortTitle: String {
        switch self {
        case .verified: return L("健康正常", "Healthy")
        case .warning: return L("健康告警", "Warning")
        case .failing: return L("硬盘异常", "Failing")
        case .notSupported: return L("不支持", "N/A")
        case .unknown: return L("—", "—")
        }
    }
}

struct DiskHealthSnapshot: Equatable {
    let modelName: String
    let protocolName: String?
    let firmwareRevision: String?
    let isSolidState: Bool
    let trimSupported: Bool?
    let smartStatus: DiskSMARTStatus
    let criticalWarning: UInt8
    let percentageUsed: Int?
    let availableSparePercent: Int?
    let availableSpareThreshold: Int?
    let temperatureCelsius: Double?
    let totalBytesRead: Double?
    let totalBytesWritten: Double?
    let powerCycles: UInt64?
    let powerOnHours: UInt64?
    let unsafeShutdowns: UInt64?
    let mediaErrors: UInt64?
    let sessionBytesRead: Double?
    let sessionBytesWritten: Double?
    let ioReadErrors: UInt64?
    let ioWriteErrors: UInt64?
    let ioRetries: UInt64?
    let dataSource: String

    var hasDetailedSMART: Bool {
        percentageUsed != nil || totalBytesWritten != nil || powerOnHours != nil
    }

    var lifeRemainingPercent: Int? {
        guard let used = percentageUsed else { return nil }
        return max(0, min(100, 100 - used))
    }

    func withTemperature(_ temp: Double?) -> DiskHealthSnapshot {
        DiskHealthSnapshot(
            modelName: modelName,
            protocolName: protocolName,
            firmwareRevision: firmwareRevision,
            isSolidState: isSolidState,
            trimSupported: trimSupported,
            smartStatus: smartStatus,
            criticalWarning: criticalWarning,
            percentageUsed: percentageUsed,
            availableSparePercent: availableSparePercent,
            availableSpareThreshold: availableSpareThreshold,
            temperatureCelsius: temp,
            totalBytesRead: totalBytesRead,
            totalBytesWritten: totalBytesWritten,
            powerCycles: powerCycles,
            powerOnHours: powerOnHours,
            unsafeShutdowns: unsafeShutdowns,
            mediaErrors: mediaErrors,
            sessionBytesRead: sessionBytesRead,
            sessionBytesWritten: sessionBytesWritten,
            ioReadErrors: ioReadErrors,
            ioWriteErrors: ioWriteErrors,
            ioRetries: ioRetries,
            dataSource: dataSource
        )
    }

    var shortBadgeText: String {
        if smartStatus == .failing {
            return L("SMART 异常", "SMART Failing")
        }
        if smartStatus == .warning {
            if let life = lifeRemainingPercent {
                return L("告警 · 寿命 \(life)%", "Warn · \(life)%")
            }
            return L("SMART 告警", "SMART Warning")
        }
        if let life = lifeRemainingPercent {
            return L("健康 \(life)%", "Health \(life)%")
        }
        if smartStatus == .verified {
            return L("SMART 正常", "SMART OK")
        }
        return smartStatus.shortTitle
    }

    static func formatDataVolume(_ bytes: Double) -> String {
        let clamped = max(0, bytes)
        let tb = clamped / 1_000_000_000_000.0
        if tb >= 1.0 {
            return String(format: "%.2f TB", tb)
        }
        let gb = clamped / 1_000_000_000.0
        if gb >= 1.0 {
            return String(format: "%.1f GB", gb)
        }
        let mb = clamped / 1_000_000.0
        return String(format: "%.0f MB", mb)
    }

    static func formatHours(_ hours: UInt64) -> String {
        if hours >= 24 {
            let days = hours / 24
            return L("\(hours) 小时 (约 \(days) 天)", "\(hours)h (~\(days)d)")
        }
        return L("\(hours) 小时", "\(hours)h")
    }
}

enum FanControlMode: Int, CaseIterable {
    case auto = 0
    case smartCool = 1
    case maxCool = 2

    var title: String {
        switch self {
        case .auto: return L("系统自动", "Auto")
        case .smartCool: return L("智能控温", "Smart Cool")
        case .maxCool: return L("强力降温", "Max Cool")
        }
    }

    var shortBadge: String {
        switch self {
        case .auto: return L("自动", "Auto")
        case .smartCool: return L("智能控温", "Smart")
        case .maxCool: return L("强力降温", "Max")
        }
    }
}

struct FanUnitTelemetry: Equatable, Sendable {
    let index: Int
    let actualRPM: Int
    let minRPM: Int
    let maxRPM: Int
    let targetRPM: Int?
    let hardwareMode: Int32 // 0 = auto, 1 = manual, 3 = system thermalmonitord, -1 = unknown

    /// Normalized fan load in 0...1 across the hardware's effective RPM range (minRPM...maxRPM).
    var loadFraction: Double {
        guard maxRPM > 0, actualRPM > 0 else { return 0 }
        if maxRPM > minRPM && minRPM > 0 {
            return min(1.0, max(0.0, Double(actualRPM - minRPM) / Double(maxRPM - minRPM)))
        }
        return min(1.0, max(0.0, Double(actualRPM) / Double(maxRPM)))
    }

    var loadPercent: Int {
        Int(round(loadFraction * 100.0))
    }
}

struct SystemTelemetrySnapshot {
    // Device & Health
    let chipModel: String
    let osVersionString: String
    let cpuCoreCount: Int
    let healthScore: Int
    let healthLabel: String
    let healthHint: String

    // CPU
    let cpuPercent: Double
    let cpuUserPercent: Double
    let cpuSystemPercent: Double
    let perCoreCPUUsage: [Double]
    let cpuHistory: [Double]

    // GPU
    let gpuPercent: Double?
    let gpuTempCelsius: Double?
    let gpuHistory: [Double]

    // Memory & Swap
    let memoryUsedBytes: Int64
    let memoryTotalBytes: Int64
    let memoryAppBytes: Int64
    let memoryWiredBytes: Int64
    let memoryCompressedBytes: Int64
    let memoryFraction: Double
    let memoryPressure: MemoryPressureLevel
    let memoryHistory: [Double]
    let swapUsedBytes: Int64
    let swapTotalBytes: Int64

    // Disk Capacity, Live I/O & Health
    let diskAvailableBytes: Int64
    let diskTotalBytes: Int64
    let diskUsedFraction: Double
    let diskReadBytesPerSec: Double
    let diskWriteBytesPerSec: Double
    let diskHealth: DiskHealthSnapshot?

    // Network
    let networkType: String
    let netDownBytesPerSec: Double
    let netUpBytesPerSec: Double
    let netHistory: [Double]

    // Thermal & Fan
    let cpuTempCelsius: Double?
    let fanRPM: Int?
    let fanMinRPM: Int?
    let fanMaxRPM: Int?
    let fanPercent: Int?
    let fanCount: Int
    let fans: [FanUnitTelemetry]
    let fanControlMode: FanControlMode
    let fanTargetPercent: Int?
    let fanControlAuthRequired: Bool
    let fanHelperInstalled: Bool
    let fanControlStatusMessage: String?
    let thermalState: ProcessInfo.ThermalState

    // Battery & Power
    let batteryPercent: Int?
    let isCharging: Bool
    let isExternalPowerConnected: Bool
    let batteryCycleCount: Int?
    let batteryHealthPercent: Int?
    let batteryPowerWatts: Double?
    let adapterWatts: Int?
    let systemPowerWatts: Double?

    // Load, Uptime & Processes
    let loadAverage1m: Double
    let uptimeSeconds: TimeInterval
    let totalProcessCount: Int
    let topCPUProcesses: [SystemProcessUsage]
    let topMemoryProcesses: [SystemProcessUsage]
    let allProcesses: [SystemProcessUsage]

    /// Compact desktop consumers never own the full process table, even when a full subscriber exists.
    func compactProjection() -> Self {
        guard !allProcesses.isEmpty else { return self }
        return Self(
            chipModel: chipModel,
            osVersionString: osVersionString,
            cpuCoreCount: cpuCoreCount,
            healthScore: healthScore,
            healthLabel: healthLabel,
            healthHint: healthHint,
            cpuPercent: cpuPercent,
            cpuUserPercent: cpuUserPercent,
            cpuSystemPercent: cpuSystemPercent,
            perCoreCPUUsage: perCoreCPUUsage,
            cpuHistory: cpuHistory,
            gpuPercent: gpuPercent,
            gpuTempCelsius: gpuTempCelsius,
            gpuHistory: gpuHistory,
            memoryUsedBytes: memoryUsedBytes,
            memoryTotalBytes: memoryTotalBytes,
            memoryAppBytes: memoryAppBytes,
            memoryWiredBytes: memoryWiredBytes,
            memoryCompressedBytes: memoryCompressedBytes,
            memoryFraction: memoryFraction,
            memoryPressure: memoryPressure,
            memoryHistory: memoryHistory,
            swapUsedBytes: swapUsedBytes,
            swapTotalBytes: swapTotalBytes,
            diskAvailableBytes: diskAvailableBytes,
            diskTotalBytes: diskTotalBytes,
            diskUsedFraction: diskUsedFraction,
            diskReadBytesPerSec: diskReadBytesPerSec,
            diskWriteBytesPerSec: diskWriteBytesPerSec,
            diskHealth: diskHealth,
            networkType: networkType,
            netDownBytesPerSec: netDownBytesPerSec,
            netUpBytesPerSec: netUpBytesPerSec,
            netHistory: netHistory,
            cpuTempCelsius: cpuTempCelsius,
            fanRPM: fanRPM,
            fanMinRPM: fanMinRPM,
            fanMaxRPM: fanMaxRPM,
            fanPercent: fanPercent,
            fanCount: fanCount,
            fans: fans,
            fanControlMode: fanControlMode,
            fanTargetPercent: fanTargetPercent,
            fanControlAuthRequired: fanControlAuthRequired,
            fanHelperInstalled: fanHelperInstalled,
            fanControlStatusMessage: fanControlStatusMessage,
            thermalState: thermalState,
            batteryPercent: batteryPercent,
            isCharging: isCharging,
            isExternalPowerConnected: isExternalPowerConnected,
            batteryCycleCount: batteryCycleCount,
            batteryHealthPercent: batteryHealthPercent,
            batteryPowerWatts: batteryPowerWatts,
            adapterWatts: adapterWatts,
            systemPowerWatts: systemPowerWatts,
            loadAverage1m: loadAverage1m,
            uptimeSeconds: uptimeSeconds,
            totalProcessCount: totalProcessCount,
            topCPUProcesses: topCPUProcesses,
            topMemoryProcesses: topMemoryProcesses,
            allProcesses: []
        )
    }

    private static let memoryGBFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .memory
        f.allowedUnits = [.useGB]
        f.isAdaptive = true
        return f
    }()

    private static let memoryMBFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .memory
        f.allowedUnits = [.useMB, .useGB]
        f.isAdaptive = true
        return f
    }()

    static func formatMemoryBytes(_ bytes: Int64) -> String {
        let clamped = max(0, bytes)
        let formatter = clamped >= 1024 * 1024 * 1024 ? memoryGBFormatter : memoryMBFormatter
        return formatter.string(fromByteCount: clamped)
    }

    static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return bytesPerSec < 1 ? "0 B/s" : String(format: "%.0f B/s", bytesPerSec)
        } else if bytesPerSec < 1024 * 1024 {
            return String(format: "%.1f KB/s", bytesPerSec / 1024.0)
        } else {
            return String(format: "%.1f MB/s", bytesPerSec / (1024.0 * 1024.0))
        }
    }

    static func formatUptime(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int(seconds) / 60
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return L("\(days)天 \(hours)小时", "\(days)d \(hours)h")
        }
        if hours > 0 {
            return L("\(hours)小时 \(mins)分", "\(hours)h \(mins)m")
        }
        return L("\(mins)分钟", "\(mins)m")
    }
}

/// Minimal system-pressure projection. Real RAM/GPU measurements are opt-in
/// for a visible Dock component; they share the existing sampling queue/timer.
/// Missing or initial CPU deltas are not represented as zero utilization.
struct SystemPressureSample: Equatable, Sendable {
    let cpuPercent: Double
    let memoryPressure: MemoryPressureLevel
    let thermalState: ProcessInfo.ThermalState
    let cpuAvailable: Bool
    let memoryPercent: Double?
    let gpuPercent: Double?

    init(cpuPercent: Double, memoryPressure: MemoryPressureLevel, thermalState: ProcessInfo.ThermalState,
         cpuAvailable: Bool = true, memoryPercent: Double? = nil, gpuPercent: Double? = nil) {
        self.cpuPercent = cpuPercent
        self.memoryPressure = memoryPressure
        self.thermalState = thermalState
        self.cpuAvailable = cpuAvailable && cpuPercent.isFinite
        self.memoryPercent = Self.validPercent(memoryPercent)
        self.gpuPercent = Self.validPercent(gpuPercent)
    }

    static func validPercent(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return min(100, value)
    }
}

/// Lightweight, native macOS system monitor (CPU per-core, GPU, memory pressure, swap, disk capacity & I/O, network, battery health/cycles/watts, SMC/HID temp & fan, top & full processes).
@MainActor
final class SystemMonitorService {
    static let shared = SystemMonitorService()

    enum SubscriptionMode {
        /// 桌面监控小组件轻量订阅：仅保留 Top 8 摘要，不驻留全系统数百个进程对象。
        case compact
        /// 系统状态大盘完整订阅：加载活跃进程排行表。
        case full
    }

    private struct Subscriber {
        let mode: SubscriptionMode
        let handler: (SystemTelemetrySnapshot) -> Void
    }

    private var timer: Timer?
    private var backgroundFanTimer: Timer?
    private var tickCount = 0
    private var pausedThermalSkipCount = 0
    private var subscribers: [UUID: Subscriber] = [:]
    private struct PressureSubscriber {
        var includesResourceUsage: Bool
        let handler: (SystemPressureSample) -> Void
    }
    private var pressureSubscribers: [UUID: PressureSubscriber] = [:]
    private var hasResourceUsageDemand: Bool { pressureSubscribers.values.contains { $0.includesResourceUsage } }
    private var hasSamplingDemand: Bool { !subscribers.isEmpty || !pressureSubscribers.isEmpty }

    private let sampleQueue = DispatchQueue(label: "com.local.FinderX.sysmon.sample", qos: .utility)
    private let sampler = SystemTelemetrySampler()
    private var isSamplingTelemetry = false
    private var isSamplingBackgroundFan = false
    private var sampleGeneration: UInt64 = 0
    private var isSystemAsleep = false
    private var isScreenAsleep = false
    private var isSessionLocked = false
    private var isDisplayOrSessionPaused: Bool {
        isSystemAsleep || isScreenAsleep || isSessionLocked
    }

    private var cpuHistory: [Double] = []
    private var gpuHistory: [Double] = []
    private var memoryHistory: [Double] = []
    private var netHistory: [Double] = []

    private var latestTotalProcessCount = 0
    private var latestTopCPU: [SystemProcessUsage] = []
    private var latestTopMem: [SystemProcessUsage] = []
    private var latestAllProcesses: [SystemProcessUsage] = []
    private var isSamplingProcesses = false
    private var latestDiskHealth: DiskHealthSnapshot?
    private var isSamplingDiskHealth = false
    private var lastLoggedDiskHealthSignature: String?
    private var forceDiskCapacityRefresh = true

    private var hasFullSubscriber: Bool {
        subscribers.values.contains { $0.mode == .full }
    }

    private let fanController = FanControlManager()
    private let cachedChipModel: String
    private let cachedOSVersion: String
    private let cachedCoreCount: Int

    private(set) var latest: SystemTelemetrySnapshot?

    private init() {
        self.cachedChipModel = Self.readChipModel()
        let v = ProcessInfo.processInfo.operatingSystemVersion
        self.cachedOSVersion = "macOS \(v.majorVersion).\(v.minorVersion)\(v.patchVersion > 0 ? ".\(v.patchVersion)" : "")"
        self.cachedCoreCount = ProcessInfo.processInfo.processorCount
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.fanController.shutdownAndRestoreAuto()
            }
        }
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isSystemAsleep = true
                self?.pausedThermalSkipCount = 0
            }
        }
        wnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSystemAsleep = false
                self.pausedThermalSkipCount = 0
                if !self.isDisplayOrSessionPaused && self.hasSamplingDemand { self.sampleNow() }
            }
        }
        wnc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isScreenAsleep = true
                self?.pausedThermalSkipCount = 0
            }
        }
        wnc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isScreenAsleep = false
                self.pausedThermalSkipCount = 0
                if !self.isDisplayOrSessionPaused && self.hasSamplingDemand { self.sampleNow() }
            }
        }
        wnc.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isSessionLocked = true
                self?.pausedThermalSkipCount = 0
            }
        }
        wnc.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSystemAsleep = false
                self.isScreenAsleep = false
                self.isSessionLocked = false
                self.pausedThermalSkipCount = 0
                if self.hasSamplingDemand { self.sampleNow() }
            }
        }
        // 挂载或卸载卷时立即标记磁盘容量需要刷新，避免低频缓存滞后。
        for mountName in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            wnc.addObserver(forName: mountName, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.forceDiskCapacityRefresh = true
                    if !self.subscribers.isEmpty && !self.isDisplayOrSessionPaused {
                        self.sampleNow()
                    }
                }
            }
        }
        NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileSamplingCadence()
            }
        }
    }

    @discardableResult
    func subscribe(mode: SubscriptionMode = .compact, _ handler: @escaping (SystemTelemetrySnapshot) -> Void) -> UUID {
        let wasFull = hasFullSubscriber
        let wasEmpty = subscribers.isEmpty
        let token = UUID()
        subscribers[token] = Subscriber(mode: mode, handler: handler)
        if let latest {
            handler(mode == .full ? latest : latest.compactProjection())
        }
        if mode == .full {
            forceDiskCapacityRefresh = true
        }
        if wasEmpty { stopBackgroundFanHeartbeat() }
        if timer == nil {
            startIfNeeded()
        } else if wasEmpty || (!wasFull && mode == .full) {
            // 完整仪表盘打开或从纯压力订阅升级时，立刻切回对应高频周期并刷新最新数据。
            reconcileSamplingCadence()
            sampleNow()
            if !wasFull && mode == .full {
                refreshTopProcessesAsync()
            }
        }
        return token
    }

    func unsubscribe(_ token: UUID) {
        let wasFull = hasFullSubscriber
        subscribers.removeValue(forKey: token)
        if subscribers.isEmpty {
            if pressureSubscribers.isEmpty { stop() }
            else {
                clearTelemetryState() // resident pressure-only mode
                reconcileSamplingCadence()
            }
            syncBackgroundFanHeartbeat()
        } else if !hasFullSubscriber {
            // Both the backing array and published snapshot must release the full list.
            latestAllProcesses.removeAll(keepingCapacity: false)
            latest = latest?.compactProjection()
            Self.clearProcessPathCache()
            if wasFull { reconcileSamplingCadence() }
        }
    }

    /// A hidden resident pressure consumer only collects cheap signals;
    /// visible resource rings additionally request real memory/GPU usage.
    /// Both share the existing timer and no process/disk/SMC scans are started.
    @discardableResult
    func subscribePressure(includeResourceUsage: Bool = false, _ handler: @escaping (SystemPressureSample) -> Void) -> UUID {
        let token = UUID()
        pressureSubscribers[token] = PressureSubscriber(includesResourceUsage: includeResourceUsage, handler: handler)
        if timer == nil { startIfNeeded() }
        return token
    }

    func setPressureResourceUsage(_ token: UUID, enabled: Bool) {
        guard let subscriber = pressureSubscribers[token], subscriber.includesResourceUsage != enabled else { return }
        pressureSubscribers[token]?.includesResourceUsage = enabled
        if enabled { sampleNow() }
    }

    func unsubscribePressure(_ token: UUID) {
        guard pressureSubscribers.removeValue(forKey: token) != nil else { return }
        if !hasSamplingDemand {
            stop()
            syncBackgroundFanHeartbeat()
        }
    }

    #if DEBUG
    /// Controlled native read-only fixture: no singleton subscription, fan
    /// controller, process/disk/SMC sampler, timer or persisted settings.
    nonisolated static func probePressureSamplingForTesting(iterations: Int, includeResourceUsage: Bool)
      -> [(sample: SystemPressureSample, milliseconds: Double)] {
        let sampler = SystemTelemetrySampler()
        return (0..<max(1,min(30,iterations))).map { index in
            if index > 0 { Thread.sleep(forTimeInterval: 0.04) }
            let start = ProcessInfo.processInfo.systemUptime
            let sample = sampler.samplePressureOnly(includeResourceUsage: includeResourceUsage)
            return (sample, (ProcessInfo.processInfo.systemUptime - start) * 1000)
        }
    }
    #endif

    private func publishPressure(_ sample: SystemPressureSample) {
        for (id, subscriber) in Array(pressureSubscribers) where pressureSubscribers[id] != nil {
            subscriber.handler(sample)
        }
    }

    /// 应用启动或恢复保存的智能控温模式时按需启动后台轻量温控守护，防止未打开面板时风扇转速无人动态调节。
    func activateSavedFanControlIfNeeded() {
        syncBackgroundFanHeartbeat()
    }

    private func syncBackgroundFanHeartbeat() {
        if subscribers.isEmpty && fanController.mode == .smartCool {
            let interval: TimeInterval = ProcessInfo.processInfo.isLowPowerModeEnabled ? 6.0 : 4.0
            if let existing = backgroundFanTimer, abs(existing.timeInterval - interval) < 0.05 { return }
            let isFirstStart = backgroundFanTimer == nil
            backgroundFanTimer?.invalidate()
            if isFirstStart { backgroundFanTick() }
            let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.backgroundFanTick()
                }
            }
            t.tolerance = interval * 0.25
            backgroundFanTimer = t
        } else {
            stopBackgroundFanHeartbeat()
        }
    }

    private func stopBackgroundFanHeartbeat() {
        backgroundFanTimer?.invalidate()
        backgroundFanTimer = nil
    }

    private func backgroundFanTick() {
        guard subscribers.isEmpty, fanController.mode == .smartCool else {
            stopBackgroundFanHeartbeat()
            return
        }
        guard !isSystemAsleep, !isSamplingBackgroundFan else { return }
        if isDisplayOrSessionPaused {
            pausedThermalSkipCount += 1
            if pausedThermalSkipCount % 3 != 0 { return }
        }
        isSamplingBackgroundFan = true
        let sampler = self.sampler
        sampleQueue.async { [weak self] in
            let thermal = sampler.readThermalOnly()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSamplingBackgroundFan = false
                guard self.subscribers.isEmpty, self.fanController.mode == .smartCool else { return }
                self.fanController.evaluate(
                    hasFans: thermal.fanCount > 0,
                    hardwareManualActive: thermal.fans.contains { $0.hardwareMode == 1 },
                    fans: thermal.fans,
                    cpuTemp: thermal.cpuTempCelsius,
                    gpuTemp: thermal.gpuTempCelsius,
                    diskTemp: thermal.diskTempCelsius,
                    thermalState: ProcessInfo.processInfo.thermalState
                )
            }
        }
    }

    func refreshProcessesNow() {
        refreshTopProcessesAsync()
    }

    func refreshDiskHealthNow() {
        forceDiskCapacityRefresh = true
        refreshDiskHealthAsync()
    }

    /// 供控制中心三环点击原地展开温度+风扇微控时按需查询一次当前风扇模式与传感器温度，绝不升格为 .full 常驻订阅。
    var currentFanControlMode: FanControlMode {
        fanController.mode
    }

    func readThermalSnapshotOnce(completion: @escaping @MainActor (Double?, Double?, Int) -> Void) {
        let sampler = self.sampler
        sampleQueue.async {
            let thermal = sampler.readThermalOnly()
            let rpm = thermal.fans.map(\.actualRPM).max() ?? 0
            DispatchQueue.main.async {
                completion(thermal.cpuTempCelsius, thermal.gpuTempCelsius, rpm)
            }
        }
    }

    func setFanControlMode(_ mode: FanControlMode) {
        fanController.setMode(
            mode,
            cpuTemp: latest?.cpuTempCelsius,
            gpuTemp: latest?.gpuTempCelsius,
            diskTemp: latest?.diskHealth?.temperatureCelsius,
            thermalState: latest?.thermalState ?? ProcessInfo.processInfo.thermalState
        )
        let fanTint: NSColor = {
            switch mode {
            case .auto: return .secondaryLabelColor
            case .smartCool: return .controlAccentColor
            case .maxCool: return .systemOrange
            }
        }()
        DynamicIslandHUD.shared.showStatus(
            symbol: "fan.fill",
            title: L("风扇模式", "Fan Mode"),
            detail: mode.title,
            accentColor: fanTint
        )
        if !subscribers.isEmpty {
            sampleNow()
        } else {
            let wasRunning = backgroundFanTimer != nil
            syncBackgroundFanHeartbeat()
            if mode == .smartCool && wasRunning {
                backgroundFanTick()
            }
        }
    }

    static let fanHelperStatusDidChange = Notification.Name("FinderXFanHelperStatusDidChange")

    var isFanHelperInstalled: Bool {
        fanController.helperInstalled
    }

    @discardableResult
    func refreshFanHelperStatus() -> Bool {
        // 避免在主线程同步调用 Process.waitUntilExit() 导致 RunLoop 重入卡顿，改为异步刷新并在变化时通知 UI。
        let current = fanController.helperInstalled
        fanController.refreshHelperInstalledStatusAsync { [weak self] installed in
            guard let self else { return }
            if !self.subscribers.isEmpty {
                self.sampleNow()
            }
            if installed != current {
                NotificationCenter.default.post(name: Self.fanHelperStatusDidChange, object: nil)
            }
        }
        return current
    }

    func authorizeFanControl(completion: ((Bool) -> Void)? = nil) {
        fanController.authorizeHelper { [weak self] ok in
            Task { @MainActor in
                if let self, !self.subscribers.isEmpty {
                    self.sampleNow()
                }
                NotificationCenter.default.post(name: Self.fanHelperStatusDidChange, object: nil)
                completion?(ok)
            }
        }
    }

    func uninstallFanHelper(completion: ((Bool) -> Void)? = nil) {
        fanController.uninstallHelper { [weak self] ok in
            Task { @MainActor in
                if let self, !self.subscribers.isEmpty {
                    self.sampleNow()
                }
                NotificationCenter.default.post(name: Self.fanHelperStatusDidChange, object: nil)
                completion?(ok)
            }
        }
    }

    static func terminateProcess(_ process: SystemProcessUsage, force: Bool) {
        guard !process.isSystemCritical, let identity = process.startIdentity, identity.uid == getuid(), identity.matches(pid: process.pid) else { return }
        DebugLog.info("Process", "Terminating pid=\(process.pid) name=\(process.name) force=\(force)")
        if let running = NSRunningApplication(processIdentifier: process.pid) {
            if force {
                running.forceTerminate()
            } else {
                running.terminate()
            }
            return
        }
        guard process.startIdentity?.matches(pid: process.pid) == true else { return }
        kill(process.pid, force ? SIGKILL : SIGTERM)
    }

    static func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    static func openDiskUtility() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    private func desiredSamplingInterval() -> TimeInterval {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        // 完整仪表盘前台展示时保持 2.0s 流畅刷帧（低电量 3.0s）；仅桌面小组件或状态栏压力订阅时收紧至 3.0s（低电量 5.0s）。
        if hasFullSubscriber {
            return lowPower ? 3.0 : 2.0
        }
        return lowPower ? 5.0 : 3.0
    }

    private func reconcileSamplingCadence() {
        if timer != nil {
            let interval = desiredSamplingInterval()
            if let existing = timer, abs(existing.timeInterval - interval) >= 0.05 {
                existing.invalidate()
                let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        self?.sampleNow()
                    }
                }
                t.tolerance = interval * 0.25
                timer = t
            }
        }
        if backgroundFanTimer != nil {
            syncBackgroundFanHeartbeat()
        }
    }

    private func startIfNeeded() {
        guard timer == nil else {
            reconcileSamplingCadence()
            return
        }
        tickCount = 0
        sampleNow()
        let interval = desiredSamplingInterval()
        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleNow()
            }
        }
        t.tolerance = max(0.3, interval * 0.25)
        timer = t
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        clearTelemetryState()
    }

    private func clearTelemetryState() {
        sampleGeneration &+= 1
        let sampler = self.sampler
        sampleQueue.async { sampler.reset() }
        cpuHistory.removeAll(keepingCapacity: false)
        gpuHistory.removeAll(keepingCapacity: false)
        memoryHistory.removeAll(keepingCapacity: false)
        netHistory.removeAll(keepingCapacity: false)
        latestTotalProcessCount = 0
        latestTopCPU.removeAll(keepingCapacity: false)
        latestTopMem.removeAll(keepingCapacity: false)
        latestAllProcesses.removeAll(keepingCapacity: false)
        latest = nil
        if !isSamplingProcesses { Self.resetProcessSamplerState() }
    }

    private func sampleNow() {
        guard !isSystemAsleep, hasSamplingDemand else { return }

        // 锁屏/息屏时跳过 UI 全量采集与进程扫描；若开启智能控温则降频至每 10 秒做一次纯温控 SMC 检查
        if isDisplayOrSessionPaused {
            // With pressure-only demand the existing smart-fan heartbeat
            // remains responsible for background fan control.
            guard !subscribers.isEmpty, fanController.mode == .smartCool, !isSamplingBackgroundFan else { return }
            pausedThermalSkipCount += 1
            guard pausedThermalSkipCount % 5 == 0 else { return }
            isSamplingBackgroundFan = true
            let sampler = self.sampler
            sampleQueue.async { [weak self] in
                let thermal = sampler.readThermalOnly()
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isSamplingBackgroundFan = false
                    guard self.fanController.mode == .smartCool else { return }
                    self.fanController.evaluate(
                        hasFans: thermal.fanCount > 0,
                        hardwareManualActive: thermal.fans.contains { $0.hardwareMode == 1 },
                        fans: thermal.fans,
                        cpuTemp: thermal.cpuTempCelsius,
                        gpuTemp: thermal.gpuTempCelsius,
                        diskTemp: thermal.diskTempCelsius ?? self.latestDiskHealth?.temperatureCelsius,
                        thermalState: ProcessInfo.processInfo.thermalState
                    )
                }
            }
            return
        }

        guard !isSamplingTelemetry else { return }
        isSamplingTelemetry = true
        let gen = sampleGeneration
        let sampler = self.sampler
        if subscribers.isEmpty {
            let includeUsage = hasResourceUsageDemand
            sampleQueue.async { [weak self] in
                let pressure = sampler.samplePressureOnly(includeResourceUsage: includeUsage)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isSamplingTelemetry = false
                    guard gen == self.sampleGeneration, self.hasSamplingDemand else {
                        if self.hasSamplingDemand { self.sampleNow() }
                        return
                    }
                    guard !self.isDisplayOrSessionPaused else { return }
                    self.publishPressure(pressure)
                    if !self.subscribers.isEmpty { self.sampleNow() }
                }
            }
        } else {
            // 将 CacheDelete 磁盘可清除空间查询与常规 2-3 秒采样解耦：仪表盘前台 30s 刷新一次，仅桌面小组件/后台 60s（低电量 120s）刷新一次。
            let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            let diskRefreshInterval: TimeInterval = hasFullSubscriber
                ? (lowPower ? 60.0 : 30.0)
                : (lowPower ? 120.0 : 60.0)
            let forceDisk = forceDiskCapacityRefresh
            forceDiskCapacityRefresh = false
            sampleQueue.async { [weak self] in
                let raw = sampler.sampleAll(diskRefreshInterval: diskRefreshInterval, forceDiskRefresh: forceDisk)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isSamplingTelemetry = false
                    guard gen == self.sampleGeneration, self.hasSamplingDemand else {
                        if self.hasSamplingDemand { self.sampleNow() }
                        return
                    }
                    guard !self.isDisplayOrSessionPaused else { return }
                    if self.subscribers.isEmpty {
                        self.publishPressure(raw.pressureSample(thermalState: ProcessInfo.processInfo.thermalState))
                    } else {
                        self.applyRawSample(raw)
                    }
                }
            }
        }
    }

    private func applyRawSample(_ raw: RawTelemetrySample) {
        cpuHistory.append(raw.cpuTotal)
        if cpuHistory.count > 24 { cpuHistory.removeFirst(cpuHistory.count - 24) }

        gpuHistory.append(raw.gpuPercent ?? 0)
        if gpuHistory.count > 24 { gpuHistory.removeFirst(gpuHistory.count - 24) }

        let memFraction = raw.memTotal > 0 ? min(1, max(0, Double(raw.memUsed) / Double(raw.memTotal))) : 0
        memoryHistory.append(memFraction * 100.0)
        if memoryHistory.count > 24 { memoryHistory.removeFirst(memoryHistory.count - 24) }

        let totalNetKB = (raw.netDown + raw.netUp) / 1024.0
        netHistory.append(totalNetKB)
        if netHistory.count > 24 { netHistory.removeFirst(netHistory.count - 24) }

        let thermalState = ProcessInfo.processInfo.thermalState
        if let smcDiskTemp = raw.diskTempCelsius, let currentHealth = latestDiskHealth, !currentHealth.hasDetailedSMART {
            latestDiskHealth = currentHealth.withTemperature(smcDiskTemp)
        }

        fanController.evaluate(
            hasFans: raw.fanCount > 0,
            hardwareManualActive: raw.fans.contains { $0.hardwareMode == 1 },
            fans: raw.fans,
            cpuTemp: raw.cpuTempCelsius,
            gpuTemp: raw.gpuTempCelsius,
            diskTemp: raw.diskTempCelsius ?? latestDiskHealth?.temperatureCelsius,
            thermalState: thermalState
        )

        let health = computeHealthScore(
            cpuPercent: raw.cpuTotal,
            memPressure: raw.memPressure,
            memFraction: memFraction,
            diskUsedFraction: raw.diskUsedFraction,
            diskHealth: latestDiskHealth,
            cpuTemp: raw.cpuTempCelsius,
            thermalState: thermalState
        )

        // 完整大盘模式下每 4 秒刷新进程表；轻量桌面小组件模式下每 8 秒仅刷新 Top 8 摘要
        let processIntervalTicks = hasFullSubscriber ? 2 : 4
        if tickCount % processIntervalTicks == 0 {
            refreshTopProcessesAsync()
        }
        if tickCount % 300 == 0 || latestDiskHealth == nil {
            refreshDiskHealthAsync(smcDiskTemp: raw.diskTempCelsius)
        }
        tickCount += 1

        let snapshot = SystemTelemetrySnapshot(
            chipModel: cachedChipModel,
            osVersionString: cachedOSVersion,
            cpuCoreCount: cachedCoreCount,
            healthScore: health.score,
            healthLabel: health.label,
            healthHint: health.hint,
            cpuPercent: raw.cpuTotal,
            cpuUserPercent: raw.cpuUser,
            cpuSystemPercent: raw.cpuSystem,
            perCoreCPUUsage: raw.perCoreCPU,
            cpuHistory: cpuHistory,
            gpuPercent: raw.gpuPercent,
            gpuTempCelsius: raw.gpuTempCelsius,
            gpuHistory: gpuHistory,
            memoryUsedBytes: raw.memUsed,
            memoryTotalBytes: raw.memTotal,
            memoryAppBytes: raw.memApp,
            memoryWiredBytes: raw.memWired,
            memoryCompressedBytes: raw.memCompressed,
            memoryFraction: memFraction,
            memoryPressure: raw.memPressure,
            memoryHistory: memoryHistory,
            swapUsedBytes: raw.swapUsed,
            swapTotalBytes: raw.swapTotal,
            diskAvailableBytes: raw.diskAvailableBytes,
            diskTotalBytes: raw.diskTotalBytes,
            diskUsedFraction: raw.diskUsedFraction,
            diskReadBytesPerSec: raw.diskRead,
            diskWriteBytesPerSec: raw.diskWrite,
            diskHealth: latestDiskHealth,
            networkType: raw.netType,
            netDownBytesPerSec: raw.netDown,
            netUpBytesPerSec: raw.netUp,
            netHistory: netHistory,
            cpuTempCelsius: raw.cpuTempCelsius,
            fanRPM: raw.fanRPM,
            fanMinRPM: raw.fanMinRPM,
            fanMaxRPM: raw.fanMaxRPM,
            fanPercent: raw.fanPercent,
            fanCount: raw.fanCount,
            fans: raw.fans,
            fanControlMode: fanController.mode,
            fanTargetPercent: fanController.targetPercent,
            fanControlAuthRequired: fanController.authRequired,
            fanHelperInstalled: fanController.helperInstalled,
            fanControlStatusMessage: fanController.statusMessage,
            thermalState: thermalState,
            batteryPercent: raw.batteryPercent,
            isCharging: raw.isCharging,
            isExternalPowerConnected: raw.isExternalPowerConnected,
            batteryCycleCount: raw.batteryCycleCount,
            batteryHealthPercent: raw.batteryHealthPercent,
            batteryPowerWatts: raw.batteryPowerWatts,
            adapterWatts: raw.adapterWatts,
            systemPowerWatts: raw.systemPowerWatts,
            loadAverage1m: raw.load1m,
            uptimeSeconds: ProcessInfo.processInfo.systemUptime,
            totalProcessCount: max(latestTotalProcessCount, latestAllProcesses.count),
            topCPUProcesses: latestTopCPU,
            topMemoryProcesses: latestTopMem,
            allProcesses: latestAllProcesses
        )
        publishSnapshot(snapshot)
        publishPressure(raw.pressureSample(thermalState: thermalState))
    }

    private func publishSnapshot(_ snapshot: SystemTelemetrySnapshot) {
        let compact = snapshot.compactProjection()
        latest = hasFullSubscriber ? snapshot : compact
        // A callback can unsubscribe while being invoked; iterate on a value snapshot.
        for (id, sub) in Array(subscribers) where subscribers[id] != nil {
            sub.handler(sub.mode == .full ? snapshot : compact)
        }
    }

    private func computeHealthScore(
        cpuPercent: Double,
        memPressure: MemoryPressureLevel,
        memFraction: Double,
        diskUsedFraction: Double,
        diskHealth: DiskHealthSnapshot?,
        cpuTemp: Double?,
        thermalState: ProcessInfo.ThermalState
    ) -> (score: Int, label: String, hint: String) {
        var score = 100
        var reasons: [String] = []

        if let dh = diskHealth {
            if dh.smartStatus == .failing {
                score -= 30
                reasons.append(L("硬盘 S.M.A.R.T. 异常", "Disk S.M.A.R.T. failing"))
            } else if dh.smartStatus == .warning {
                score -= 15
                reasons.append(L("硬盘健康告警", "Disk S.M.A.R.T. warning"))
            } else if let life = dh.lifeRemainingPercent, life <= 15 {
                score -= 12
                reasons.append(L("SSD 剩余寿命偏低 (\(life)%)", "Low SSD health (\(life)%)"))
            }
        }

        if cpuPercent >= 85 {
            score -= 18
            reasons.append(L("CPU 负载偏高", "High CPU load"))
        } else if cpuPercent >= 65 {
            score -= 9
            reasons.append(L("CPU 负载中等", "Moderate CPU load"))
        }

        switch memPressure {
        case .critical:
            score -= 22
            reasons.append(L("内存压力严重", "Critical memory pressure"))
        case .warning:
            score -= 12
            reasons.append(L("内存压力偏高", "Elevated memory pressure"))
        case .normal:
            if memFraction >= 0.88 { score -= 5 }
        }

        if diskUsedFraction >= 0.92 {
            score -= 15
            reasons.append(L("磁盘可用空间不足", "Low disk space"))
        } else if diskUsedFraction >= 0.85 {
            score -= 7
        }

        if let t = cpuTemp, t >= 90 {
            score -= 12
            reasons.append(L("温度偏高", "High temperature"))
        } else if thermalState == .serious || thermalState == .critical {
            score -= 12
            reasons.append(L("散热压力较大", "Thermal pressure"))
        }

        score = max(15, min(100, score))
        let label: String
        if score >= 88 { label = L("优秀", "Excellent") }
        else if score >= 72 { label = L("良好", "Good") }
        else if score >= 55 { label = L("偏高", "Fair") }
        else { label = L("需关注", "Attention") }

        let hint = reasons.first ?? L("系统运行流畅", "System running smoothly")
        return (score, label, hint)
    }

    // MARK: - 零子进程原生 libproc 进程采样（替代 fork("/bin/ps")，消除海量短命字符串与 LaunchServices 缓存膨胀）

    nonisolated private static let processSampleLock = NSLock()
    nonisolated(unsafe) private static var prevProcTicksByPID: [pid_t: UInt64] = [:]
    nonisolated(unsafe) private static var prevProcSampleTimeNs: UInt64 = 0
    nonisolated(unsafe) private static var cachedProcPaths: [pid_t: (ProcessStartIdentity, String)] = [:]
    nonisolated private static let timebaseInfo: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t(numer: 1, denom: 1)
        mach_timebase_info(&info)
        return info
    }()

    nonisolated private static func clearProcessPathCache() {
        processSampleLock.lock()
        cachedProcPaths.removeAll(keepingCapacity: false)
        processSampleLock.unlock()
    }

    nonisolated private static func resetProcessSamplerState() {
        processSampleLock.lock()
        prevProcTicksByPID.removeAll(keepingCapacity: false)
        prevProcSampleTimeNs = 0
        cachedProcPaths.removeAll(keepingCapacity: false)
        processSampleLock.unlock()
    }

    private func refreshTopProcessesAsync() {
        guard !isSamplingProcesses, !subscribers.isEmpty else { return }
        isSamplingProcesses = true
        let generation = sampleGeneration
        let includeFullTable = hasFullSubscriber
        var appNamesByPID: [pid_t: String] = [:]
        let runningApps = NSWorkspace.shared.runningApplications
        appNamesByPID.reserveCapacity(runningApps.count)
        for app in runningApps {
            if let name = app.localizedName, !name.isEmpty {
                appNamesByPID[app.processIdentifier] = name
            }
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let sampled = Self.sampleProcessesNative(
                includeFullList: includeFullTable,
                appNamesByPID: appNamesByPID
            )
            DispatchQueue.main.async {
                guard let self else { return }
                self.isSamplingProcesses = false
                guard generation == self.sampleGeneration, !self.subscribers.isEmpty else {
                    Self.resetProcessSamplerState()
                    if !self.subscribers.isEmpty { self.refreshTopProcessesAsync() }
                    return
                }
                let keepFull = includeFullTable && self.hasFullSubscriber
                self.latestTotalProcessCount = sampled.totalCount
                self.latestAllProcesses = keepFull ? sampled.fullList : []
                if includeFullTable && !keepFull { Self.clearProcessPathCache() }
                self.latestTopCPU = sampled.topCPU
                self.latestTopMem = sampled.topMem
                if let current = self.latest {
                    let updated = SystemTelemetrySnapshot(
                        chipModel: current.chipModel,
                        osVersionString: current.osVersionString,
                        cpuCoreCount: current.cpuCoreCount,
                        healthScore: current.healthScore,
                        healthLabel: current.healthLabel,
                        healthHint: current.healthHint,
                        cpuPercent: current.cpuPercent,
                        cpuUserPercent: current.cpuUserPercent,
                        cpuSystemPercent: current.cpuSystemPercent,
                        perCoreCPUUsage: current.perCoreCPUUsage,
                        cpuHistory: current.cpuHistory,
                        gpuPercent: current.gpuPercent,
                        gpuTempCelsius: current.gpuTempCelsius,
                        gpuHistory: current.gpuHistory,
                        memoryUsedBytes: current.memoryUsedBytes,
                        memoryTotalBytes: current.memoryTotalBytes,
                        memoryAppBytes: current.memoryAppBytes,
                        memoryWiredBytes: current.memoryWiredBytes,
                        memoryCompressedBytes: current.memoryCompressedBytes,
                        memoryFraction: current.memoryFraction,
                        memoryPressure: current.memoryPressure,
                        memoryHistory: current.memoryHistory,
                        swapUsedBytes: current.swapUsedBytes,
                        swapTotalBytes: current.swapTotalBytes,
                        diskAvailableBytes: current.diskAvailableBytes,
                        diskTotalBytes: current.diskTotalBytes,
                        diskUsedFraction: current.diskUsedFraction,
                        diskReadBytesPerSec: current.diskReadBytesPerSec,
                        diskWriteBytesPerSec: current.diskWriteBytesPerSec,
                        diskHealth: current.diskHealth,
                        networkType: current.networkType,
                        netDownBytesPerSec: current.netDownBytesPerSec,
                        netUpBytesPerSec: current.netUpBytesPerSec,
                        netHistory: current.netHistory,
                        cpuTempCelsius: current.cpuTempCelsius,
                        fanRPM: current.fanRPM,
                        fanMinRPM: current.fanMinRPM,
                        fanMaxRPM: current.fanMaxRPM,
                        fanPercent: current.fanPercent,
                        fanCount: current.fanCount,
                        fans: current.fans,
                        fanControlMode: current.fanControlMode,
                        fanTargetPercent: current.fanTargetPercent,
                        fanControlAuthRequired: current.fanControlAuthRequired,
                        fanHelperInstalled: current.fanHelperInstalled,
                        fanControlStatusMessage: current.fanControlStatusMessage,
                        thermalState: current.thermalState,
                        batteryPercent: current.batteryPercent,
                        isCharging: current.isCharging,
                        isExternalPowerConnected: current.isExternalPowerConnected,
                        batteryCycleCount: current.batteryCycleCount,
                        batteryHealthPercent: current.batteryHealthPercent,
                        batteryPowerWatts: current.batteryPowerWatts,
                        adapterWatts: current.adapterWatts,
                        systemPowerWatts: current.systemPowerWatts,
                        loadAverage1m: current.loadAverage1m,
                        uptimeSeconds: current.uptimeSeconds,
                        totalProcessCount: sampled.totalCount,
                        topCPUProcesses: sampled.topCPU,
                        topMemoryProcesses: sampled.topMem,
                        allProcesses: self.latestAllProcesses
                    )
                    self.publishSnapshot(updated)
                }
                // A full dashboard may have joined during a compact scan.
                if !includeFullTable && self.hasFullSubscriber { self.refreshTopProcessesAsync() }
            }
        }
    }

    // MARK: - Disk Health / NVMe S.M.A.R.T. (Background IOKit + diskutil fallback)

    private func refreshDiskHealthAsync(smcDiskTemp: Double? = nil) {
        guard !isSamplingDiskHealth else { return }
        isSamplingDiskHealth = true
        let generation = sampleGeneration
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let health = AppleNVMeSMARTReader.readPrimaryDiskHealth(smcDiskTemp: smcDiskTemp)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isSamplingDiskHealth = false
                guard generation == self.sampleGeneration else {
                    if !self.subscribers.isEmpty { self.refreshDiskHealthAsync() }
                    return
                }
                self.latestDiskHealth = health
                if let h = health {
                    let sig = "\(h.modelName)|\(h.smartStatus)|\(h.lifeRemainingPercent.map(String.init) ?? "nil")|\(h.dataSource)"
                    if sig != self.lastLoggedDiskHealthSignature {
                        self.lastLoggedDiskHealthSignature = sig
                        DebugLog.info("DiskHealth", "model=\(h.modelName) status=\(h.smartStatus) life=\(h.lifeRemainingPercent.map(String.init) ?? "nil")% source=\(h.dataSource)")
                    }
                } else if self.lastLoggedDiskHealthSignature != "nil" {
                    self.lastLoggedDiskHealthSignature = "nil"
                    DebugLog.warn("DiskHealth", "Primary disk health returned nil")
                }
                guard let current = self.latest else { return }
                let recomputed = self.computeHealthScore(
                    cpuPercent: current.cpuPercent,
                    memPressure: current.memoryPressure,
                    memFraction: current.memoryFraction,
                    diskUsedFraction: current.diskUsedFraction,
                    diskHealth: health,
                    cpuTemp: current.cpuTempCelsius,
                    thermalState: current.thermalState
                )
                let updated = SystemTelemetrySnapshot(
                    chipModel: current.chipModel,
                    osVersionString: current.osVersionString,
                    cpuCoreCount: current.cpuCoreCount,
                    healthScore: recomputed.score,
                    healthLabel: recomputed.label,
                    healthHint: recomputed.hint,
                    cpuPercent: current.cpuPercent,
                    cpuUserPercent: current.cpuUserPercent,
                    cpuSystemPercent: current.cpuSystemPercent,
                    perCoreCPUUsage: current.perCoreCPUUsage,
                    cpuHistory: current.cpuHistory,
                    gpuPercent: current.gpuPercent,
                    gpuTempCelsius: current.gpuTempCelsius,
                    gpuHistory: current.gpuHistory,
                    memoryUsedBytes: current.memoryUsedBytes,
                    memoryTotalBytes: current.memoryTotalBytes,
                    memoryAppBytes: current.memoryAppBytes,
                    memoryWiredBytes: current.memoryWiredBytes,
                    memoryCompressedBytes: current.memoryCompressedBytes,
                    memoryFraction: current.memoryFraction,
                    memoryPressure: current.memoryPressure,
                    memoryHistory: current.memoryHistory,
                    swapUsedBytes: current.swapUsedBytes,
                    swapTotalBytes: current.swapTotalBytes,
                    diskAvailableBytes: current.diskAvailableBytes,
                    diskTotalBytes: current.diskTotalBytes,
                    diskUsedFraction: current.diskUsedFraction,
                    diskReadBytesPerSec: current.diskReadBytesPerSec,
                    diskWriteBytesPerSec: current.diskWriteBytesPerSec,
                    diskHealth: health,
                    networkType: current.networkType,
                    netDownBytesPerSec: current.netDownBytesPerSec,
                    netUpBytesPerSec: current.netUpBytesPerSec,
                    netHistory: current.netHistory,
                    cpuTempCelsius: current.cpuTempCelsius,
                    fanRPM: current.fanRPM,
                    fanMinRPM: current.fanMinRPM,
                    fanMaxRPM: current.fanMaxRPM,
                    fanPercent: current.fanPercent,
                    fanCount: current.fanCount,
                    fans: current.fans,
                    fanControlMode: current.fanControlMode,
                    fanTargetPercent: current.fanTargetPercent,
                    fanControlAuthRequired: current.fanControlAuthRequired,
                    fanHelperInstalled: current.fanHelperInstalled,
                    fanControlStatusMessage: current.fanControlStatusMessage,
                    thermalState: current.thermalState,
                    batteryPercent: current.batteryPercent,
                    isCharging: current.isCharging,
                    isExternalPowerConnected: current.isExternalPowerConnected,
                    batteryCycleCount: current.batteryCycleCount,
                    batteryHealthPercent: current.batteryHealthPercent,
                    batteryPowerWatts: current.batteryPowerWatts,
                    adapterWatts: current.adapterWatts,
                    systemPowerWatts: current.systemPowerWatts,
                    loadAverage1m: current.loadAverage1m,
                    uptimeSeconds: current.uptimeSeconds,
                    totalProcessCount: current.totalProcessCount,
                    topCPUProcesses: current.topCPUProcesses,
                    topMemoryProcesses: current.topMemoryProcesses,
                    allProcesses: current.allProcesses
                )
                self.publishSnapshot(updated)
            }
        }
    }

    private struct RawProcMetric {
        let pid: pid_t
        let cpuPercent: Double
        let memBytes: Int64
    }

    private nonisolated static func sampleProcessesNative(
        includeFullList: Bool,
        appNamesByPID: [pid_t: String]
    ) -> (totalCount: Int, topCPU: [SystemProcessUsage], topMem: [SystemProcessUsage], fullList: [SystemProcessUsage]) {
        let estBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard estBytes > 0 else { return (0, [], [], []) }

        let capacity = Int(estBytes) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let actualBytes = proc_listpids(
            UInt32(PROC_ALL_PIDS),
            0,
            &pids,
            Int32(capacity * MemoryLayout<pid_t>.stride)
        )
        guard actualBytes > 0 else { return (0, [], [], []) }
        let count = Int(actualBytes) / MemoryLayout<pid_t>.stride

        let tb = timebaseInfo
        let numer = UInt64(max(1, tb.numer))
        let denom = UInt64(max(1, tb.denom))
        let taskInfoStride = Int32(MemoryLayout<proc_taskinfo>.stride)

        func readTicksSnapshot() -> (timeNs: UInt64, metrics: [(pid: pid_t, ticks: UInt64, rss: Int64)], validTotal: Int) {
            let tNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            var items: [(pid: pid_t, ticks: UInt64, rss: Int64)] = []
            items.reserveCapacity(count)
            var totalValid = 0
            for i in 0..<count {
                let pid = pids[i]
                guard pid > 0 else { continue }
                totalValid += 1
                var ti = proc_taskinfo()
                if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, taskInfoStride) == taskInfoStride {
                    let ticks = ti.pti_total_user &+ ti.pti_total_system
                    items.append((pid, ticks, Int64(ti.pti_resident_size)))
                }
            }
            return (tNs, items, totalValid)
        }

        processSampleLock.lock()
        let hadPrevious = prevProcSampleTimeNs > 0 && !prevProcTicksByPID.isEmpty
        processSampleLock.unlock()

        // 首次冷启动采样做一次 80ms 微间隔差分，首屏即可拿到真实实时 CPU%
        if !hadPrevious {
            let first = readTicksSnapshot()
            processSampleLock.lock()
            prevProcSampleTimeNs = first.timeNs
            prevProcTicksByPID.removeAll(keepingCapacity: true)
            for m in first.metrics {
                prevProcTicksByPID[m.pid] = m.ticks
            }
            processSampleLock.unlock()
            usleep(80_000)
        }

        let snap = readTicksSnapshot()

        var rawMetrics: [RawProcMetric] = []
        rawMetrics.reserveCapacity(snap.metrics.count)

        processSampleLock.lock()
        let dtNs = snap.timeNs > prevProcSampleTimeNs ? Double(snap.timeNs - prevProcSampleTimeNs) : 1_000_000_000.0
        var nextTicks = [pid_t: UInt64](minimumCapacity: snap.metrics.count)

        for item in snap.metrics {
            nextTicks[item.pid] = item.ticks
            var cpuPct = 0.0
            if let prev = prevProcTicksByPID[item.pid], item.ticks >= prev, dtNs > 1_000_000 {
                let deltaTicks = item.ticks - prev
                let deltaNs = Double(deltaTicks) * Double(numer) / Double(denom)
                cpuPct = min(1600.0, max(0.0, (deltaNs / dtNs) * 100.0))
            }
            rawMetrics.append(RawProcMetric(pid: item.pid, cpuPercent: cpuPct, memBytes: item.rss))
        }

        prevProcTicksByPID = nextTicks
        prevProcSampleTimeNs = snap.timeNs

        // 清理已退出进程的路径缓存，防止长期运行字典增长
        cachedProcPaths = cachedProcPaths.filter { nextTicks[$0.key] != nil }
        processSampleLock.unlock()

        let byCPURaw = rawMetrics.sorted {
            if $0.cpuPercent != $1.cpuPercent { return $0.cpuPercent > $1.cpuPercent }
            return $0.memBytes > $1.memBytes
        }
        let byMemRaw = rawMetrics.sorted { $0.memBytes > $1.memBytes }

        // 决定需要物化为 SystemProcessUsage（带路径和名称字符串）的目标 PID 集合：
        // - compact 模式只物化 Top 10 CPU + Top 10 内存（最多 20 个对象！）
        // - full 模式物化活跃进程（CPU >= 0.1% 或内存 >= 4MB，上限 150 个，覆盖所有有意义进程同时砍掉 85% 闲置守护进程对象）
        let topCPUSlice = byCPURaw.prefix(10)
        let topMemSlice = byMemRaw.prefix(10)
        let fullSlice: [RawProcMetric] = includeFullList
            ? Array(byCPURaw.filter { $0.cpuPercent >= 0.05 || $0.memBytes >= 3 * 1024 * 1024 || appNamesByPID[$0.pid] != nil }.prefix(160))
            : []

        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        var nameBuffer = [CChar](repeating: 0, count: 256)

        func materialize(_ raw: RawProcMetric) -> SystemProcessUsage? {
            // A PID can be reused; only cache a path for the same process birth identity.
            let identity = ProcessStartIdentity.read(pid: raw.pid)
            processSampleLock.lock()
            let cachedPath = cachedProcPaths[raw.pid]
            processSampleLock.unlock()

            let resolvedPath: String
            if let cachedPath, let identity, cachedPath.0 == identity {
                resolvedPath = cachedPath.1
            } else {
                var p = ""
                if proc_pidpath(raw.pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 {
                    p = String(cString: pathBuffer)
                } else if proc_name(raw.pid, &nameBuffer, UInt32(nameBuffer.count)) > 0 {
                    p = String(cString: nameBuffer)
                }
                guard !p.isEmpty else { return nil }
                processSampleLock.lock()
                if let identity { cachedProcPaths[raw.pid] = (identity, p) }
                processSampleLock.unlock()
                resolvedPath = p
            }

            let name: String
            if let appName = appNamesByPID[raw.pid], !appName.isEmpty {
                name = appName
            } else {
                let lastComp = (resolvedPath as NSString).lastPathComponent
                name = lastComp.isEmpty ? resolvedPath : lastComp
            }
            guard !name.isEmpty else { return nil }
            return SystemProcessUsage(
                pid: raw.pid,
                name: name,
                executablePath: resolvedPath,
                cpuPercent: raw.cpuPercent,
                memoryBytes: raw.memBytes,
                startIdentity: identity
            )
        }

        var materializedByPID: [pid_t: SystemProcessUsage] = [:]
        for r in topCPUSlice {
            if materializedByPID[r.pid] == nil, let m = materialize(r) { materializedByPID[r.pid] = m }
        }
        for r in topMemSlice {
            if materializedByPID[r.pid] == nil, let m = materialize(r) { materializedByPID[r.pid] = m }
        }
        for r in fullSlice {
            if materializedByPID[r.pid] == nil, let m = materialize(r) { materializedByPID[r.pid] = m }
        }

        let topCPU = topCPUSlice.compactMap { materializedByPID[$0.pid] }
        let topMem = topMemSlice.compactMap { materializedByPID[$0.pid] }
        let fullList = fullSlice.compactMap { materializedByPID[$0.pid] }
        return (max(snap.validTotal, fullList.count), topCPU, topMem, fullList)
    }

    // MARK: - Device Info

    private static func readChipModel() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else {
            return "Apple Silicon"
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else {
            return "Apple Silicon"
        }
        let raw = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.replacingOccurrences(of: "Apple ", with: "")
    }

}

// MARK: - Off-Main-Thread System Telemetry Sampler (IOKit / SMC / HID / Mach / Network)

private struct RawThermalSample: Sendable {
    let cpuTempCelsius: Double?
    let gpuTempCelsius: Double?
    let diskTempCelsius: Double?
    let fanCount: Int
    let fans: [FanUnitTelemetry]
}

private struct RawTelemetrySample: Sendable {
    let cpuAvailable: Bool
    let memoryAvailable: Bool
    let cpuTotal: Double
    let cpuUser: Double
    let cpuSystem: Double
    let perCoreCPU: [Double]
    let gpuPercent: Double?
    let memUsed: Int64
    let memTotal: Int64
    let memApp: Int64
    let memWired: Int64
    let memCompressed: Int64
    let memPressure: MemoryPressureLevel
    let swapUsed: Int64
    let swapTotal: Int64
    let diskAvailableBytes: Int64
    let diskTotalBytes: Int64
    let diskUsedFraction: Double
    let diskRead: Double
    let diskWrite: Double
    let netType: String
    let netDown: Double
    let netUp: Double
    let cpuTempCelsius: Double?
    let gpuTempCelsius: Double?
    let diskTempCelsius: Double?
    let fanRPM: Int?
    let fanMinRPM: Int?
    let fanMaxRPM: Int?
    let fanPercent: Int?
    let fanCount: Int
    let fans: [FanUnitTelemetry]
    let batteryPercent: Int?
    let isCharging: Bool
    let isExternalPowerConnected: Bool
    let batteryCycleCount: Int?
    let batteryHealthPercent: Int?
    let batteryPowerWatts: Double?
    let adapterWatts: Int?
    let systemPowerWatts: Double?
    let load1m: Double

    func pressureSample(thermalState: ProcessInfo.ThermalState) -> SystemPressureSample {
        SystemPressureSample(cpuPercent: cpuTotal, memoryPressure: memPressure, thermalState: thermalState,
                             cpuAvailable: cpuAvailable,
                             memoryPercent: memoryAvailable && memTotal > 0 ? Double(memUsed) / Double(memTotal) * 100 : nil,
                             gpuPercent: gpuPercent)
    }
}

private final class SystemTelemetrySampler: @unchecked Sendable {
    private var previousCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var previousPerCoreTicks: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)] = []
    private var previousNetSample: (inBytes: UInt64, outBytes: UInt64, timestamp: TimeInterval)?
    private var previousDiskIOSample: (readBytes: UInt64, writeBytes: UInt64, timestamp: TimeInterval)?
    // Only the full dashboard or smart-fan sampler needs these IOKit
    // connections. A pressure-only subscriber must not open them.
    private lazy var smcReader = AppleSMCReader()
    private lazy var hidThermalReader = AppleSiliconThermalReader()

    func reset() {
        previousCPUTicks = nil
        previousPerCoreTicks = []
        previousNetSample = nil
        previousDiskIOSample = nil
    }

    func readThermalOnly() -> RawThermalSample {
        let smc = smcReader.readThermalAndFan()
        let cpuTemp = smc.cpuTempCelsius ?? hidThermalReader.readAverageTemperature()
        return RawThermalSample(
            cpuTempCelsius: cpuTemp,
            gpuTempCelsius: smc.gpuTempCelsius,
            diskTempCelsius: smc.diskTempCelsius,
            fanCount: smc.fanCount,
            fans: smc.fans
        )
    }

    func samplePressureOnly(includeResourceUsage: Bool = false) -> SystemPressureSample {
        let cpu = readCPU()
        let memory = includeResourceUsage ? readMemory() : nil
        let memoryPercent: Double? = memory.flatMap { value in
            value.valid && value.total > 0 ? Double(value.used) / Double(value.total) * 100 : nil
        }
        let gpu = includeResourceUsage ? readGPUUtilization() : nil
        return SystemPressureSample(cpuPercent: cpu.total, memoryPressure: readMemoryPressureLevel(),
                                    thermalState: ProcessInfo.processInfo.thermalState, cpuAvailable: cpu.valid,
                                    memoryPercent: memoryPercent, gpuPercent: gpu)
    }

    private var cachedRootDiskCapacity: VolumeCapacityInfo?
    private var lastDiskCapacityReadAt: TimeInterval = -.infinity

    func sampleAll(diskRefreshInterval: TimeInterval = 60.0, forceDiskRefresh: Bool = false) -> RawTelemetrySample {
        let cpu = readCPU()
        let gpuPct = readGPUUtilization()
        let mem = readMemory()
        let memPressure = readMemoryPressureLevel()
        let swap = readSwap()
        let now = ProcessInfo.processInfo.systemUptime
        let disk: VolumeCapacityInfo?
        if forceDiskRefresh || cachedRootDiskCapacity == nil || (now - lastDiskCapacityReadAt) >= diskRefreshInterval {
            let fresh = VolumeCapacityInfo.read(for: URL(fileURLWithPath: "/"))
            if let fresh {
                cachedRootDiskCapacity = fresh
                lastDiskCapacityReadAt = now
            }
            disk = fresh ?? cachedRootDiskCapacity
        } else {
            disk = cachedRootDiskCapacity
        }
        let diskIO = readDiskIORates()
        let net = readNetworkRates()
        let battery = readBatteryDetails()
        let smc = smcReader.readThermalAndFan()
        let resolvedCPUTemp = smc.cpuTempCelsius ?? hidThermalReader.readAverageTemperature()
        let load1m = readLoadAverage1m()
        return RawTelemetrySample(
            cpuAvailable: cpu.valid,
            memoryAvailable: mem.valid,
            cpuTotal: cpu.total,
            cpuUser: cpu.user,
            cpuSystem: cpu.system,
            perCoreCPU: cpu.perCore,
            gpuPercent: gpuPct,
            memUsed: mem.used,
            memTotal: mem.total,
            memApp: mem.app,
            memWired: mem.wired,
            memCompressed: mem.compressed,
            memPressure: memPressure,
            swapUsed: swap.used,
            swapTotal: swap.total,
            diskAvailableBytes: disk?.availableBytes ?? 0,
            diskTotalBytes: disk?.totalBytes ?? 0,
            diskUsedFraction: disk?.usedFraction ?? 0,
            diskRead: diskIO.read,
            diskWrite: diskIO.write,
            netType: net.type,
            netDown: net.down,
            netUp: net.up,
            cpuTempCelsius: resolvedCPUTemp,
            gpuTempCelsius: smc.gpuTempCelsius,
            diskTempCelsius: smc.diskTempCelsius,
            fanRPM: smc.fanRPM,
            fanMinRPM: smc.fanMinRPM,
            fanMaxRPM: smc.fanMaxRPM,
            fanPercent: smc.fanPercent,
            fanCount: smc.fanCount,
            fans: smc.fans,
            batteryPercent: battery?.percent,
            isCharging: battery?.isCharging ?? false,
            isExternalPowerConnected: battery?.externalConnected ?? false,
            batteryCycleCount: battery?.cycleCount,
            batteryHealthPercent: battery?.healthPercent,
            batteryPowerWatts: battery?.powerWatts,
            adapterWatts: battery?.adapterWatts,
            systemPowerWatts: battery?.systemPowerWatts,
            load1m: load1m
        )
    }

    // MARK: - CPU / Per-Core / Load

    private func readLoadAverage1m() -> Double {
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 {
            return loads[0]
        }
        return 0
    }

    private func readCPU() -> (total: Double, user: Double, system: Double, perCore: [Double], valid: Bool) {
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0
        var numCPUs: natural_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )
        guard kr == KERN_SUCCESS, let cpuInfo else { return (0, 0, 0, [], false) }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: cpuInfo), size)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0
        var currentCores: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)] = []
        currentCores.reserveCapacity(Int(numCPUs))

        let stride = Int(CPU_STATE_MAX)
        for i in 0..<Int(numCPUs) {
            let base = i * stride
            let cUser = UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_USER)]))
            let cSys = UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_SYSTEM)]))
            let cIdle = UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_IDLE)]))
            let cNice = UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_NICE)]))
            currentCores.append((cUser, cSys, cIdle, cNice))
            user += cUser
            system += cSys
            idle += cIdle
            nice += cNice
        }

        var perCorePct: [Double] = []
        if previousPerCoreTicks.count == currentCores.count {
            perCorePct.reserveCapacity(currentCores.count)
            for i in currentCores.indices {
                let c = currentCores[i]
                let p = previousPerCoreTicks[i]
                let du = c.user >= p.user ? c.user - p.user : 0
                let ds = c.system >= p.system ? c.system - p.system : 0
                let di = c.idle >= p.idle ? c.idle - p.idle : 0
                let dn = c.nice >= p.nice ? c.nice - p.nice : 0
                let tot = du + ds + di + dn
                if tot > 0 {
                    perCorePct.append(min(100, max(0, Double(du + ds + dn) / Double(tot) * 100.0)))
                } else {
                    perCorePct.append(0)
                }
            }
        } else {
            perCorePct = Array(repeating: 0, count: currentCores.count)
        }
        previousPerCoreTicks = currentCores

        let current = (user, system, idle, nice)
        defer { previousCPUTicks = current }

        guard let prev = previousCPUTicks else { return (0, 0, 0, perCorePct, false) }
        let dUser = user >= prev.user ? user - prev.user : 0
        let dSys = system >= prev.system ? system - prev.system : 0
        let dIdle = idle >= prev.idle ? idle - prev.idle : 0
        let dNice = nice >= prev.nice ? nice - prev.nice : 0
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return (0, 0, 0, perCorePct, false) }
        let userPct = min(100, max(0, Double(dUser + dNice) / Double(total) * 100.0))
        let sysPct = min(100, max(0, Double(dSys) / Double(total) * 100.0))
        return (min(100, userPct + sysPct), userPct, sysPct, perCorePct, true)
    }

    // MARK: - GPU Utilization (IOAccelerator)

    private func readGPUUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == kIOReturnSuccess else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var maxUtil: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            // Read just the utilization dictionary, not the device's entire registry.
            if let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString,
                                                            kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                if let util = SystemPressureSample.validPercent((stats["Device Utilization %"] as? NSNumber)?.doubleValue)
                    ?? SystemPressureSample.validPercent((stats["Renderer Utilization %"] as? NSNumber)?.doubleValue) {
                    maxUtil = max(maxUtil ?? 0, util)
                }
            }
        }
        return maxUtil
    }

    // MARK: - Memory, Pressure & Swap

    private func readMemory() -> (used: Int64, total: Int64, app: Int64, wired: Int64, compressed: Int64, valid: Bool) {
        let total = Int64(ProcessInfo.processInfo.physicalMemory)
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, total, 0, 0, 0, false) }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            return (0, total, 0, 0, 0, false)
        }
        let p = Int64(pageSize)
        let app = max(0, Int64(stats.internal_page_count) - Int64(stats.purgeable_count)) * p
        let wired = max(0, Int64(stats.wire_count)) * p
        let compressed = max(0, Int64(stats.compressor_page_count)) * p
        let used = min(total, app + wired + compressed)
        return (used, total, app, wired, compressed, true)
    }

    private func readMemoryPressureLevel() -> MemoryPressureLevel {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.stride
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            if level >= 4 { return .critical }
            if level >= 2 { return .warning }
        }
        return .normal
    }

    private func readSwap() -> (used: Int64, total: Int64) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else {
            return (0, 0)
        }
        return (Int64(swap.xsu_used), Int64(swap.xsu_total))
    }

    // MARK: - Disk Live I/O (IOBlockStorageDriver)

    private func readDiskIORates() -> (read: Double, write: Double) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == kIOReturnSuccess else {
            return (0, 0)
        }
        defer { IOObjectRelease(iterator) }

        var totalRead: UInt64 = 0
        var totalWrite: UInt64 = 0
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
               let dict = props?.takeRetainedValue() as? [String: Any],
               let stats = dict["Statistics"] as? [String: Any] {
                if let r = stats["Bytes (Read)"] as? NSNumber { totalRead &+= r.uint64Value }
                if let w = stats["Bytes (Write)"] as? NSNumber { totalWrite &+= w.uint64Value }
            }
        }

        let now = ProcessInfo.processInfo.systemUptime
        defer { previousDiskIOSample = (totalRead, totalWrite, now) }
        guard let prev = previousDiskIOSample else { return (0, 0) }
        let dt = max(0.25, now - prev.timestamp)
        let readRate = totalRead >= prev.readBytes ? Double(totalRead - prev.readBytes) / dt : 0
        let writeRate = totalWrite >= prev.writeBytes ? Double(totalWrite - prev.writeBytes) / dt : 0
        return (readRate, writeRate)
    }

    // MARK: - Network

    private func readNetworkRates() -> (down: Double, up: Double, type: String) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0, L("离线", "Offline")) }
        defer { freeifaddrs(ifaddr) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var hasEn0 = false
        var hasOtherEn = false
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let namePtr = current.pointee.ifa_name {
                let name = String(cString: namePtr)
                if name.hasPrefix("en") || name.hasPrefix("pdp_ip") || name.hasPrefix("utun") {
                    if name == "en0" { hasEn0 = true }
                    else if name.hasPrefix("en") { hasOtherEn = true }
                    if let data = current.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                        totalIn &+= UInt64(data.pointee.ifi_ibytes)
                        totalOut &+= UInt64(data.pointee.ifi_obytes)
                    }
                }
            }
            cursor = current.pointee.ifa_next
        }

        let netType = hasEn0 ? "Wi-Fi" : (hasOtherEn ? L("以太网", "Ethernet") : L("网络", "Network"))
        let now = ProcessInfo.processInfo.systemUptime
        defer { previousNetSample = (totalIn, totalOut, now) }
        guard let prev = previousNetSample else { return (0, 0, netType) }
        let dt = max(0.25, now - prev.timestamp)
        let down = totalIn >= prev.inBytes ? Double(totalIn - prev.inBytes) / dt : 0
        let up = totalOut >= prev.outBytes ? Double(totalOut - prev.outBytes) / dt : 0
        return (down, up, netType)
    }

    // MARK: - Battery Details (AppleSmartBattery + IOPSCopyPowerSources)

    private func readBatteryDetails() -> (
        percent: Int,
        isCharging: Bool,
        externalConnected: Bool,
        cycleCount: Int?,
        healthPercent: Int?,
        powerWatts: Double?,
        adapterWatts: Int?,
        systemPowerWatts: Double?
    )? {
        var percent: Int?
        var isCharging = false
        var externalConnected = false
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for source in list {
                guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                      let type = desc[kIOPSTypeKey] as? String,
                      type == kIOPSInternalBatteryType,
                      let current = (desc[kIOPSCurrentCapacityKey] as? NSNumber)?.intValue,
                      let maxCap = (desc[kIOPSMaxCapacityKey] as? NSNumber)?.intValue,
                      maxCap > 0 else { continue }
                percent = min(100, max(0, Int(round(Double(current) / Double(maxCap) * 100.0))))
                isCharging = (desc[kIOPSIsChargingKey] as? NSNumber)?.boolValue ?? false
                if let psState = desc[kIOPSPowerSourceStateKey] as? String, psState == kIOPSACPowerValue {
                    externalConnected = true
                }
                break
            }
        }

        var cycleCount: Int?
        var healthPercent: Int?
        var powerWatts: Double?
        var adapterWatts: Int?
        var systemPowerWatts: Double?
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
               let dict = props?.takeRetainedValue() as? [String: Any] {
                let batteryData = dict["BatteryData"] as? [String: Any]

                if let ext = (dict["ExternalConnected"] as? NSNumber)?.boolValue {
                    externalConnected = ext
                }
                if let chg = (dict["IsCharging"] as? NSNumber)?.boolValue {
                    isCharging = chg
                }
                if let c = (dict["CycleCount"] as? NSNumber)?.intValue, c >= 0 {
                    cycleCount = c
                }
                let rawMax = (dict["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue
                    ?? (batteryData?["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue
                    ?? (dict["NominalChargeCapacity"] as? NSNumber)?.doubleValue
                    ?? (batteryData?["NominalChargeCapacity"] as? NSNumber)?.doubleValue
                let design = (dict["DesignCapacity"] as? NSNumber)?.doubleValue
                    ?? (batteryData?["DesignCapacity"] as? NSNumber)?.doubleValue
                if let rawMax, let design, design > 0 {
                    healthPercent = min(100, max(1, Int(round(rawMax / design * 100.0))))
                }
                if let voltageMV = (dict["Voltage"] as? NSNumber)?.doubleValue,
                   let amperageMA = (dict["InstantAmperage"] as? NSNumber)?.int64Value {
                    let watts = abs(Double(amperageMA) * voltageMV) / 1_000_000.0
                    if watts > 0.05 && watts < 250 {
                        powerWatts = watts
                    }
                }
                if let adapter = dict["AdapterDetails"] as? [String: Any],
                   let w = (adapter["Watts"] as? NSNumber)?.intValue, w > 0 {
                    adapterWatts = w
                }
                if let telemetry = dict["PowerTelemetryData"] as? [String: Any] {
                    let mW = (telemetry["SystemLoad"] as? NSNumber)?.doubleValue
                        ?? (telemetry["SystemPowerIn"] as? NSNumber)?.doubleValue
                    if let mW, mW > 100, mW < 300_000 {
                        systemPowerWatts = mW / 1000.0
                    }
                }
            }
        }

        guard let pct = percent else { return nil }
        return (pct, isCharging, externalConnected, cycleCount, healthPercent, powerWatts, adapterWatts, systemPowerWatts)
    }
}

// MARK: - Native AppleSMC Reader (80-byte C ABI Bridge: M1–M5 + Intel)

private final class AppleSMCReader {
    private var connection: io_connect_t = 0
    private var opened = false

    init() {
        connection = fx_smc_open()
        opened = (connection != 0)
        if !opened {
            DebugLog.warn("SMC", "AppleSMC connection failed to open")
        }
    }

    deinit {
        if opened {
            fx_smc_close(connection)
            connection = 0
            opened = false
        }
    }

    func readThermalAndFan() -> (
        cpuTempCelsius: Double?,
        gpuTempCelsius: Double?,
        diskTempCelsius: Double?,
        fanRPM: Int?,
        fanMinRPM: Int?,
        fanMaxRPM: Int?,
        fanPercent: Int?,
        fanCount: Int,
        fans: [FanUnitTelemetry]
    ) {
        guard opened else { return (nil, nil, nil, nil, nil, nil, nil, 0, []) }

        let cpuTempKeys = [
            "Tp09", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X",
            "Tp0b", "Tp0f", "Tp0j", "Tc0a", "Tc0b", "Tc0x", "Te05", "Te0L",
            "TC0P", "TC0E", "TC0F", "TC0D"
        ]
        var cpuSamples: [Double] = []
        for key in cpuTempKeys {
            if let val = readNumericKey(key), val >= 18 && val <= 115 {
                cpuSamples.append(val)
                if cpuSamples.count >= 8 { break }
            }
        }
        // 多传感器采样时剔除单个瞬时最高尖峰后取均值，避免后台单核微脉冲误拉高整机温控
        let cpuTemp: Double? = {
            guard !cpuSamples.isEmpty else { return nil }
            if cpuSamples.count >= 4 {
                let sorted = cpuSamples.sorted()
                let trimmed = sorted.dropLast()
                return trimmed.reduce(0, +) / Double(trimmed.count)
            }
            return cpuSamples.reduce(0, +) / Double(cpuSamples.count)
        }()

        let gpuTempKeys = ["Tg05", "Tg0D", "Tg0L", "Tg0T", "Tg0b", "Tg0f", "TG0P", "TG0D"]
        var gpuSamples: [Double] = []
        for key in gpuTempKeys {
            if let val = readNumericKey(key), val >= 18 && val <= 115 {
                gpuSamples.append(val)
                if gpuSamples.count >= 3 { break }
            }
        }
        let gpuTemp: Double? = gpuSamples.isEmpty ? nil : (gpuSamples.reduce(0, +) / Double(gpuSamples.count))

        let diskTempKeys = ["TH0a", "TH0b", "TH0c", "TH0x", "TH0A", "TH0B", "TH0C", "TN0D", "TN0H", "TN0P", "TS0D"]
        var diskSamples: [Double] = []
        for key in diskTempKeys {
            if let val = readNumericKey(key), val >= 15 && val <= 95 {
                diskSamples.append(val)
                if diskSamples.count >= 2 { break }
            }
        }
        let diskTemp: Double? = diskSamples.isEmpty ? nil : (diskSamples.reduce(0, +) / Double(diskSamples.count))

        let fanSnap = fx_smc_read_fans(connection)
        let fanCount = Int(fanSnap.fanCount)
        var parsedFans: [FanUnitTelemetry] = []
        let rawTuple = fanSnap.fans
        let rawList: [FXSMCFanInfo] = [rawTuple.0, rawTuple.1, rawTuple.2, rawTuple.3]
        for idx in 0..<min(fanCount, rawList.count) {
            let f = rawList[idx]
            guard f.actualRPM >= 0 else { continue }
            parsedFans.append(FanUnitTelemetry(
                index: idx,
                actualRPM: Int(round(f.actualRPM)),
                minRPM: max(0, Int(round(f.minRPM))),
                maxRPM: max(0, Int(round(f.maxRPM))),
                targetRPM: f.targetRPM >= 0 ? Int(round(f.targetRPM)) : nil,
                hardwareMode: f.mode
            ))
        }

        let primaryFan = parsedFans.first
        let fanRPM = primaryFan?.actualRPM
        let fanMinRPM = primaryFan.flatMap { $0.minRPM > 0 ? $0.minRPM : nil }
        let fanMaxRPM = primaryFan.flatMap { $0.maxRPM > 0 ? $0.maxRPM : nil }
        let fanPercent: Int? = primaryFan.flatMap { $0.maxRPM > 0 ? $0.loadPercent : nil }

        return (cpuTemp, gpuTemp, diskTemp, fanRPM, fanMinRPM, fanMaxRPM, fanPercent, fanCount, parsedFans)
    }

    private func readNumericKey(_ keyName: String) -> Double? {
        let res = keyName.withCString { fx_smc_read_key(connection, $0) }
        return res.ok == 1 ? res.value : nil
    }
}

// MARK: - Mole-Style Zero-Config Smart Temperature-Based Fan Control

/// An administrator prompt can complete long after the user selected a new
/// cooling mode, uninstalled the helper, or requested shutdown. Only the most
/// recent authorization may derive a command from the *current* cooling intent.
struct FanAuthorizationGeneration {
    private var generation: UInt64 = 0

    mutating func begin() -> UInt64 {
        invalidate()
        return generation
    }

    mutating func invalidate() { generation &+= 1 }

    var current: UInt64 { generation }

    func permits(_ ticket: UInt64) -> Bool { ticket == generation }

    func command(for ticket: UInt64, mode: FanControlMode, fraction: Double?) -> String? {
        guard permits(ticket) else { return nil }
        switch mode {
        case .auto:
            return "auto\n"
        case .maxCool:
            return "set 1.00\n"
        case .smartCool:
            guard let fraction, fraction > 0.001 else { return "auto\n" }
            return String(format: "set %.2f\n", fraction)
        }
    }
}


/// Shared by the fan and battery controllers. Protocol v4/v5 did not
/// authenticate callers. Never invoke their hardware commands from a new host.
enum FanHelperAuthorizationPolicy {
    static let installedPath = "/Library/PrivilegedHelperTools/FinderXFanHelper"
    static let policyPath = "/Library/PrivilegedHelperTools/FinderXFanHelper.authorization"
    static let version = "6"

    static func acceptsProtocol(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines) == version
    }

    static func trustedBinaryStat(_ st: stat) -> Bool {
        st.st_uid == 0 && (st.st_mode & S_IFMT) == S_IFREG &&
        (st.st_mode & 0o7777) == 0o4755 && st.st_nlink == 1
    }

    static func hasTrustedBinary() -> Bool {
        var st = stat()
        guard lstat(installedPath, &st) == 0 else { return false }
        return trustedBinaryStat(st)
    }

    /// One non-mutating handshake validates protocol and actual signed
    /// caller. Legacy v4/v5 do not recognize --authorized and fail closed.
    static func isInstalledAndAuthorized() -> Bool {
        guard hasTrustedBinary() else { return false }
        let checker = Process()
        checker.executableURL = URL(fileURLWithPath: installedPath)
        checker.arguments = ["--authorized"]
        let pipe = Pipe()
        checker.standardOutput = pipe
        checker.standardError = FileHandle.nullDevice
        do { try checker.run() } catch { return false }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        checker.waitUntilExit()
        return checker.terminationStatus == 0 &&
               acceptsProtocol(String(data: data, encoding: .utf8) ?? "")
    }

    struct InstallationIdentity {
        let uid: uid_t
        let requirementHex: String
        let helperSHA256: String
    }

    /// Bind the administrator's approval to the calling signed application
    /// and the helper bytes inspected before the authorization prompt.
    static func installationIdentity(for helper: URL) -> InstallationIdentity? {
        let uid = getuid()
        guard uid != 0 else { return nil }
        var selfCode: SecCode?
        var staticCode: SecStaticCode?
        var req: SecRequirement?
        var reqData: CFData?
        var bundleCode: SecStaticCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode,
              SecCodeCheckValidity(selfCode, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopyDesignatedRequirement(staticCode, [], &req) == errSecSuccess, let req,
              SecCodeCheckValidity(selfCode, [], req) == errSecSuccess,
              SecRequirementCopyData(req, [], &reqData) == errSecSuccess, let reqData,
              SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &bundleCode) == errSecSuccess,
              let bundleCode else { return nil }
        // Require the packaged bundle's nested signed helper and resources to
        // be valid. The digest is independently verified in the root-owned
        // staging directory, so swapping bytes during the prompt is denied.
        let digest: () -> String? = {
            guard let bytes = try? Data(contentsOf: helper) else { return nil }
            return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        }
        guard let before = digest(),
              SecStaticCodeCheckValidity(bundleCode, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode), req) == errSecSuccess,
              digest() == before else { return nil }
        let bytes = reqData as Data
        guard !bytes.isEmpty, bytes.count <= 8192 else { return nil }
        return InstallationIdentity(uid: uid, requirementHex: bytes.map { String(format: "%02x", $0) }.joined(), helperSHA256: before)
    }

    static func shellEscape(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A root-owned directory and private temporary files protect publication.
    /// Disable the legacy setuid bit before publication; interrupted upgrades
    /// are fail-closed, rather than leaving an unauthenticated helper active.
    static func installCommand(helper: URL, identity: InstallationIdentity) -> String {
        let e = shellEscape
        return """
        set -eu; umask 077; d='/Library/PrivilegedHelperTools'; dst=\(e(installedPath)); policy=\(e(policyPath)); \
        if [ ! -d "$d" ]; then /bin/mkdir -m 755 -p "$d"; fi; \
        [ ! -L "$d" ] && [ -d "$d" ] && [ "$(/usr/bin/stat -f '%u:%Lp' "$d")" = '0:755' ] || exit 1; \
        h=$(/usr/bin/mktemp "$d/.FinderXFanHelper.XXXXXX"); a=$(/usr/bin/mktemp "$d/.FinderXFanAuthorization.XXXXXX"); \
        trap '/bin/rm -f "$h" "$a"' 0; /bin/cp -f \(e(helper.path)) "$h"; \
        got=$(/usr/bin/shasum -a 256 "$h"); [ "${got%% *}" = \(e(identity.helperSHA256)) ] || exit 1; \
        /usr/bin/printf '%s\\n' 'FinderXFanHelper-6' \(e(String(identity.uid))) \(e(identity.requirementHex)) > "$a"; \
        /usr/sbin/chown root:wheel "$h" "$a"; /bin/chmod 700 "$h"; /bin/chmod 600 "$a"; \
        for p in "$dst" "$policy"; do [ ! -L "$p" ] || exit 1; if [ -e "$p" ]; then [ -f "$p" ] && [ "$(/usr/bin/stat -f '%u' "$p")" = '0' ] || exit 1; fi; done; \
        if [ -e "$dst" ]; then /bin/chmod u-s "$dst"; fi; \
        /bin/mv -f "$a" "$policy"; /bin/mv -f "$h" "$dst"; /bin/chmod 4755 "$dst"
        """
    }
}

@MainActor
private final class FanControlManager {
    nonisolated private static let installedHelperPath = FanHelperAuthorizationPolicy.installedPath

    private(set) var mode: FanControlMode
    private(set) var targetPercent: Int?
    private(set) var authRequired = false
    private(set) var helperInstalled = false
    private(set) var statusMessage: String?

    private let isAppleSilicon: Bool
    private let workerQueue = DispatchQueue(label: "com.local.finderx.fancontrol", qos: .utility)
    private var helperRunning = false
    private var authorizationGeneration = FanAuthorizationGeneration()
    private var isApplying = false
    private var lastAppliedFraction: Double?
    private var thermalTemp: Double?
    private var lastSampleTime: TimeInterval?
    private var isActivelyCooling = false
    private var coolingStartedAt: TimeInterval?
    private var needsInitialApply = false
    private var lastLoggedWriteError: String?

    // Continuous-time RC thermal observer + hysteresis with dwell + slew-rate limiter
    // (sampling-interval invariant across 2s foreground dashboard and 4s background ticks).
    private static let thermalTimeConstant: TimeInterval = 10.0     // τ = 10s: naturally filters 2-4s micro-bursts
    private static let hotThermalTimeConstant: TimeInterval = 4.0   // τ_hot = 4s when rawTemp >= 90°C and rising
    private static let hotTempThreshold = 90.0
    private static let minCoolingDwellSeconds: TimeInterval = 30.0  // Minimum active cooling dwell to prevent Manual↔Auto flapping
    private static let maxRampUpRatePerSec = 0.10                   // +10%/s smooth acoustic ramp
    private static let hotRampUpRatePerSec = 0.18                   // +18%/s rapid ramp when rawTemp >= 92°C
    private static let maxCoolDownRatePerSec = 0.04                 // -4%/s gentle spool-down
    private static let minWriteStep = 0.05                          // 5% SMC write deadband

    init() {
        #if arch(arm64)
        self.isAppleSilicon = true
        #else
        self.isAppleSilicon = false
        #endif
        // Never spawn a subprocess / call Process.waitUntilExit() inside singleton init on the main thread:
        // NSConcreteTask.waitUntilExit pumps the main RunLoop, allowing AppKit window restoration to re-enter
        // SystemMonitorService.shared while its dispatch_once is still in progress (recursive lock SIGTRAP).
        let hasBinary = Self.hasPersistentHelperBinary()
        self.helperInstalled = false // legacy/unverified helpers must not be used for writes
        let savedMode = FanControlMode(rawValue: AppStorage.fanControlModeRaw) ?? .auto
        self.mode = savedMode
        self.needsInitialApply = (savedMode != .auto)
        if savedMode == .maxCool {
            self.targetPercent = 100
            self.statusMessage = L("强力全速降温中", "Max cooling active")
        } else if savedMode == .smartCool {
            self.statusMessage = L("智能控温已恢复", "Smart Cool restored")
        }
        if hasBinary {
            refreshHelperInstalledStatusAsync()
        }
    }

    /// Fast filesystem check, before the asynchronous code-identity query.
    nonisolated private static func hasPersistentHelperBinary() -> Bool {
        FanHelperAuthorizationPolicy.hasTrustedBinary()
    }

    nonisolated private static func checkPersistentHelperInstalled() -> Bool {
        FanHelperAuthorizationPolicy.isInstalledAndAuthorized()
    }

    private var helperVerificationInFlight = false

    func refreshHelperInstalledStatusAsync(completion: (@MainActor (Bool) -> Void)? = nil) {
        workerQueue.async { [weak self] in
            let installed = Self.checkPersistentHelperInstalled()
            DispatchQueue.main.async {
                guard let self else { return }
                self.helperInstalled = installed
                if installed {
                    self.authRequired = false
                }
                completion?(installed)
            }
        }
    }

    @discardableResult
    func refreshHelperInstalledStatus() -> Bool {
        // 不再在主线程同步阻塞等待子进程，立即返回当前缓存状态并触发后台异步核验。
        refreshHelperInstalledStatusAsync()
        return helperInstalled
    }

    private var helperProcess: Process?
    private var helperInput: FileHandle?

    /// The anonymous pipe is only writable by the authorized launching
    /// application. A failed/broken write closes it, triggering the helper's
    /// EOF auto-restoration. Small nonblocking writes cannot stall AppKit.
    @discardableResult
    private func sendHelperCommand(_ command: String) -> Bool {
        guard let input = helperInput, let data = command.data(using: .utf8),
              !data.isEmpty, data.count < 64 else { return false }
        let written = data.withUnsafeBytes { bytes in
            Darwin.write(input.fileDescriptor, bytes.baseAddress, bytes.count)
        }
        guard written == data.count else {
            closeHelperInput()
            DebugLog.warn("FanControl", "Fan helper input closed after command delivery failure")
            return false
        }
        return true
    }

    private func closeHelperInput() {
        try? helperInput?.close()
        helperInput = nil
        helperRunning = false
    }

    /// 仅拉起已通过协议校验的持久化控速助手；主线程绝不调用 waitUntilExit()。
    private func launchInstalledHelperDaemon(initialCommand: String) -> Bool {
        if let existing = helperProcess, existing.isRunning {
            guard helperRunning else { return false } // 旧助手正在 EOF 恢复阶段
            return sendHelperCommand(initialCommand)
        }
        guard Self.hasPersistentHelperBinary() else {
            helperInstalled = false
            return false
        }
        // 尚未完成后台签名握手校验时，在后台队列异步校验后再拉起守护进程，避免主线程卡顿与 RunLoop 重入。
        guard helperInstalled else {
            let ticket = authorizationGeneration.current
            guard !helperVerificationInFlight else { return false }
            helperVerificationInFlight = true
            workerQueue.async { [weak self] in
                let installed = Self.checkPersistentHelperInstalled()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.helperVerificationInFlight = false
                    self.helperInstalled = installed
                    guard installed, self.authorizationGeneration.permits(ticket) else { return }
                    self.authRequired = false
                    if let liveCommand = self.authorizationGeneration.command(
                        for: ticket, mode: self.mode, fraction: self.lastAppliedFraction
                    ) {
                        _ = self.launchInstalledHelperDaemon(initialCommand: liveCommand)
                    } else {
                        _ = self.launchInstalledHelperDaemon(initialCommand: initialCommand)
                    }
                }
            }
            return false
        }
        let ticket = authorizationGeneration.current
        guard authorizationGeneration.permits(ticket) else { return false }
        let pipe = Pipe()
        let writer = pipe.fileHandleForWriting
        let fd = writer.fileDescriptor
        guard fcntl(fd, F_SETNOSIGPIPE, 1) == 0,
              fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { return false }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: Self.installedHelperPath)
        proc.arguments = ["--daemon"]
        proc.standardInput = pipe
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        proc.terminationHandler = { [weak self] terminated in
            DispatchQueue.main.async {
                guard let self, self.helperProcess === terminated else { return }
                self.closeHelperInput()
                self.helperProcess = nil
                if terminated.terminationStatus == 5 {
                    self.helperInstalled = false
                    self.authRequired = self.mode != .auto
                    self.statusMessage = L("需要重新授权控速助手", "Fan helper must be reauthorized")
                }
            }
        }
        do {
            try proc.run()
            try? pipe.fileHandleForReading.close()
            helperProcess = proc
            helperInput = writer
            helperRunning = true
            guard authorizationGeneration.permits(ticket) else {
                closeHelperInput()
                return false
            }
            guard sendHelperCommand(initialCommand) else { return false }
            authRequired = false
            DebugLog.info("FanControl", "Launched authorized fan helper (pid=\(proc.processIdentifier))")
            return true
        } catch {
            try? writer.close()
            DebugLog.warn("FanControl", "Failed to launch persistent fan helper: \(error.localizedDescription)")
            return false
        }
    }

    func setMode(
        _ newMode: FanControlMode,
        cpuTemp: Double?,
        gpuTemp: Double?,
        diskTemp: Double?,
        thermalState: ProcessInfo.ThermalState
    ) {
        authorizationGeneration.invalidate()
        mode = newMode
        AppStorage.fanControlModeRaw = newMode.rawValue
        thermalTemp = nil
        lastSampleTime = nil
        isActivelyCooling = false
        coolingStartedAt = nil
        lastAppliedFraction = nil
        needsInitialApply = false
        DebugLog.info("FanControl", "Mode changed to \(newMode.rawValue) (cpuTemp=\(cpuTemp.map { String(format: "%.1f", $0) } ?? "nil"), gpuTemp=\(gpuTemp.map { String(format: "%.1f", $0) } ?? "nil"))")

        switch newMode {
        case .auto:
            targetPercent = nil
            authRequired = false
            statusMessage = L("已交还系统自动温控", "Controlled by macOS")
            restoreAutoAsync()
        case .smartCool:
            statusMessage = L("智能控温已开启", "Smart Cool active")
            evaluate(hasFans: true, hardwareManualActive: false, cpuTemp: cpuTemp, gpuTemp: gpuTemp, diskTemp: diskTemp, thermalState: thermalState, forceApply: true)
        case .maxCool:
            targetPercent = 100
            statusMessage = L("强力全速降温中", "Max cooling active")
            applyManualFractionAsync(1.0)
        }
    }

    func evaluate(
        hasFans: Bool,
        hardwareManualActive: Bool = false,
        fans: [FanUnitTelemetry] = [],
        cpuTemp: Double?,
        gpuTemp: Double?,
        diskTemp: Double?,
        thermalState: ProcessInfo.ThermalState,
        forceApply: Bool = false
    ) {
        guard hasFans, mode != .auto else { return }
        let effectiveForce = forceApply || needsInitialApply
        needsInitialApply = false

        // 若硬件已处于手动控速模式或守护助手正在运行，确保不再误报“需要管理员授权”
        if (helperRunning || hardwareManualActive) && authRequired {
            authRequired = false
            statusMessage = mode == .maxCool
                ? L("强力全速降温中", "Max cooling active")
                : L("智能控温运行中", "Smart Cool active")
        }

        if mode == .maxCool {
            if effectiveForce || lastAppliedFraction != 1.0 {
                targetPercent = 100
                applyManualFractionAsync(1.0)
            }
            return
        }

        // 1. Continuous-time RC thermal observer (invariant to 2s foreground vs 4s background polling)
        // 注意：固态硬盘温度通常仅 24–40°C，仅在异常过热 (>=72°C) 时纳入峰值保护
        let now = ProcessInfo.processInfo.systemUptime
        let dt = lastSampleTime.map { min(10.0, max(0.5, now - $0)) } ?? 2.0
        lastSampleTime = now

        let diskEmergencyTemp: Double? = (diskTemp ?? 0) >= 72.0 ? diskTemp : nil
        let peakTemp = [cpuTemp, gpuTemp, diskEmergencyTemp].compactMap { $0 }.max()

        let filteredTemp: Double?
        if let rawTemp = peakTemp {
            if let prev = thermalTemp {
                let tau = (rawTemp >= Self.hotTempThreshold && rawTemp > prev)
                    ? Self.hotThermalTimeConstant
                    : Self.thermalTimeConstant
                let alpha = 1.0 - exp(-dt / tau)
                let next = prev + (rawTemp - prev) * alpha
                thermalTemp = next
                filteredTemp = next
            } else {
                thermalTemp = rawTemp
                filteredTemp = rawTemp
            }
        } else {
            filteredTemp = thermalTemp
        }

        // 2. Two-state Schmitt hysteresis with minimum active dwell & raw-temp rebound guard
        let startTemp = isAppleSilicon ? 76.0 : 68.0
        let stopTemp = isAppleSilicon ? 68.0 : 60.0

        if !isActivelyCooling {
            let shouldStart: Bool
            if let t = filteredTemp {
                shouldStart = (t >= startTemp) || (thermalState == .critical)
            } else {
                shouldStart = (thermalState != .nominal)
            }
            if shouldStart {
                isActivelyCooling = true
                coolingStartedAt = now
            }
        } else {
            let dwellSatisfied = coolingStartedAt.map { now - $0 >= Self.minCoolingDwellSeconds } ?? true
            let shouldStop: Bool
            if thermalState == .critical || !dwellSatisfied {
                shouldStop = false
            } else if let t = filteredTemp {
                let raw = peakTemp ?? t
                shouldStop = (t <= stopTemp) && (raw <= stopTemp + 3.0)
            } else {
                shouldStop = (thermalState == .nominal)
            }
            if shouldStop {
                isActivelyCooling = false
                coolingStartedAt = nil
            }
        }

        let currentApplied = lastAppliedFraction ?? 0.0
        let fansDesc = fans.isEmpty ? "none" : fans.map { "\($0.actualRPM)rpm(m\($0.hardwareMode))" }.joined(separator: "/")

        // 3. Idle state: restore macOS native Auto control
        if !isActivelyCooling {
            targetPercent = 0
            if effectiveForce || currentApplied > 0.001 || hardwareManualActive {
                lastAppliedFraction = 0.0
                authRequired = false
                let thresholdText = isAppleSilicon ? "76°C" : "68°C"
                statusMessage = L("低温静音待机中 (<\(thresholdText))", "Silent idle (<\(thresholdText))")
                DebugLog.info("FanControl", "Smart Cool entered silent idle (peakTemp=\(peakTemp.map { String(format: "%.1f", $0) } ?? "nil"), thermal=\(filteredTemp.map { String(format: "%.1f", $0) } ?? "nil"), fans=\(fansDesc)); restoring Auto")
                restoreAutoAsync()
            }
            return
        }

        // 4. Active cooling: compute curve target & apply smooth acoustic slew-rate limiting
        let curveTarget = coolingCurveFraction(filteredTemp: filteredTemp, thermalState: thermalState)
        let nextFraction: Double
        if effectiveForce {
            nextFraction = curveTarget
        } else if currentApplied <= 0.001 {
            // Initial gentle engagement from silent idle: cap first jump at 35% unless already >=95°C
            let initialCap = ((peakTemp ?? 0) >= 95.0 || thermalState == .critical) ? 1.0 : 0.35
            nextFraction = min(curveTarget, initialCap)
        } else if curveTarget > currentApplied {
            let rate = ((peakTemp ?? 0) >= 92.0 || thermalState == .critical)
                ? Self.hotRampUpRatePerSec
                : Self.maxRampUpRatePerSec
            nextFraction = min(curveTarget, currentApplied + rate * dt)
        } else {
            nextFraction = max(curveTarget, currentApplied - Self.maxCoolDownRatePerSec * dt)
        }

        let nextPct = Int(round(nextFraction * 100.0))
        targetPercent = nextPct

        let reachingFull = nextFraction >= 0.999 && currentApplied < 0.999
        let enteringActive = currentApplied <= 0.001
        if !effectiveForce && !enteringActive && !reachingFull && abs(nextFraction - currentApplied) < Self.minWriteStep {
            return
        }

        DebugLog.info("FanControl", "Smart Cool target=\(nextPct)% (peakTemp=\(peakTemp.map { String(format: "%.1f", $0) } ?? "nil"), thermal=\(filteredTemp.map { String(format: "%.1f", $0) } ?? "nil"), fans=\(fansDesc))")
        applyManualFractionAsync(nextFraction)
    }

    private func coolingCurveFraction(filteredTemp: Double?, thermalState: ProcessInfo.ThermalState) -> Double {
        guard let effectiveTemp = filteredTemp else {
            switch thermalState {
            case .nominal: return 0.12
            case .fair: return 0.25
            case .serious: return 0.60
            case .critical: return 1.00
            @unknown default: return 0.12
            }
        }

        if isAppleSilicon {
            // Apple Silicon (M1–M5): continuous monotonic curve from 68°C (8%) to 96°C (100%)
            switch effectiveTemp {
            case ..<76:
                return 0.08 + max(0.0, effectiveTemp - 68.0) / 8.0 * 0.10
            case 76..<84:
                return 0.18 + (effectiveTemp - 76.0) / 8.0 * 0.24
            case 84..<92:
                return 0.42 + (effectiveTemp - 84.0) / 8.0 * 0.34
            case 92..<96:
                return 0.76 + (effectiveTemp - 92.0) / 4.0 * 0.24
            default:
                return 1.0
            }
        } else {
            // Intel Macs: continuous monotonic curve from 60°C (8%) to 95°C (100%)
            switch effectiveTemp {
            case ..<68:
                return 0.08 + max(0.0, effectiveTemp - 60.0) / 8.0 * 0.08
            case 68..<78:
                return 0.16 + (effectiveTemp - 68.0) / 10.0 * 0.28
            case 78..<88:
                return 0.44 + (effectiveTemp - 78.0) / 10.0 * 0.38
            case 88..<95:
                return 0.82 + (effectiveTemp - 88.0) / 7.0 * 0.18
            default:
                return 1.0
            }
        }
    }

    func authorizeHelper(completion: @escaping (Bool) -> Void) {
        let ticket = authorizationGeneration.begin()

        // Already installed persistently? Launch silently with zero password prompt.
        // The helper version check can pump the main run loop; recheck intent
        // after returning, just as we do after asynchronous authorization.
        let alreadyInstalled = Self.checkPersistentHelperInstalled()
        guard let initialCmd = authorizationGeneration.command(for: ticket, mode: mode, fraction: lastAppliedFraction) else {
            completion(false)
            return
        }
        if alreadyInstalled {
            helperInstalled = true
            let ok = launchInstalledHelperDaemon(initialCommand: initialCmd)
            if ok {
                switch mode {
                case .auto: statusMessage = L("已交还系统自动温控", "Controlled by macOS")
                case .maxCool: statusMessage = L("强力全速降温中", "Max cooling active")
                case .smartCool: statusMessage = L("智能控温运行中", "Smart Cool active")
                }
            }
            completion(ok)
            return
        }

        guard let helperURL = Bundle.main.url(forResource: "FinderXFanHelper", withExtension: nil, subdirectory: "Helpers")
                ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/FinderXFanHelper").takeIfExists() else {
            statusMessage = L("未找到风扇控制助手", "Fan helper not found")
            DebugLog.error("FanControl", "FinderXFanHelper binary not found in app bundle")
            completion(false)
            return
        }

        let dst = Self.installedHelperPath
        guard let identity = FanHelperAuthorizationPolicy.installationIdentity(for: helperURL) else {
            statusMessage = L("应用签名或控速助手验证失败，未安装", "App signature or fan helper verification failed; not installed")
            completion(false)
            return
        }
        let installCmd = FanHelperAuthorizationPolicy.installCommand(helper: helperURL, identity: identity)
        let appleScriptSource = "do shell script \"\(appleScriptEscape(installCmd))\" with administrator privileges"

        workerQueue.async { [weak self] in
            var errorInfo: NSDictionary?
            let script = NSAppleScript(source: appleScriptSource)
            let result = script?.executeAndReturnError(&errorInfo)
            let installed = (result != nil && errorInfo == nil) && Self.checkPersistentHelperInstalled()
            DispatchQueue.main.async {
                guard let self else { return }
                // Preserve current UI/control intent. The installer may have
                // succeeded, but it must not start a stale manual command.
                guard let liveCommand = self.authorizationGeneration.command(
                    for: ticket, mode: self.mode, fraction: self.lastAppliedFraction
                ) else {
                    completion(false)
                    return
                }
                if installed {
                    self.helperInstalled = true
                    let started = self.launchInstalledHelperDaemon(initialCommand: liveCommand)
                    if started {
                        switch self.mode {
                        case .auto: self.statusMessage = L("已安装控速助手 · 系统自动温控", "Helper installed · macOS Auto")
                        case .maxCool: self.statusMessage = L("已安装控速助手 · 强力全速降温中", "Helper installed · Max cooling")
                        case .smartCool: self.statusMessage = L("已安装控速助手 · 智能控温运行中", "Helper installed · Smart Cool active")
                        }
                        DebugLog.info("FanControl", "Persistent fan helper installed to \(dst) and started")
                    } else {
                        self.statusMessage = L("助手已安装但启动失败", "Helper installed but failed to start")
                    }
                    completion(started)
                } else {
                    self.statusMessage = L("授权已取消", "Authorization cancelled")
                    DebugLog.warn("FanControl", "Persistent helper installation cancelled or failed")
                    completion(false)
                }
            }
        }
    }

    func uninstallHelper(completion: @escaping (Bool) -> Void) {
        authorizationGeneration.invalidate()
        if helperRunning {
            sendHelperCommand("stop\n")
            closeHelperInput()
        }
        mode = .auto
        AppStorage.fanControlModeRaw = FanControlMode.auto.rawValue
        targetPercent = nil
        authRequired = false
        lastAppliedFraction = nil

        let dst = Self.installedHelperPath
        let removeCmd = "/bin/rm -f \(shellEscape(dst)) \(shellEscape(FanHelperAuthorizationPolicy.policyPath))"
        let appleScriptSource = "do shell script \"\(appleScriptEscape(removeCmd))\" with administrator privileges"
        workerQueue.async { [weak self] in
            var errorInfo: NSDictionary?
            let script = NSAppleScript(source: appleScriptSource)
            let result = script?.executeAndReturnError(&errorInfo)
            let ok = (result != nil && errorInfo == nil)
            DispatchQueue.main.async {
                guard let self else { return }
                self.helperInstalled = Self.checkPersistentHelperInstalled()
                self.statusMessage = ok
                    ? L("已卸载控速助手并恢复系统温控", "Fan helper uninstalled; macOS Auto restored")
                    : L("卸载已取消", "Uninstall cancelled")
                completion(ok)
            }
        }
    }

    func shutdownAndRestoreAuto() {
        authorizationGeneration.invalidate()
        if helperRunning {
            sendHelperCommand("stop\n")
            closeHelperInput()
            return
        }
        if helperProcess?.isRunning == true { return }
        let conn = fx_smc_open()
        if conn != 0 {
            _ = fx_smc_restore_all_fans_auto(conn, nil, nil)
            fx_smc_close(conn)
        }
    }

    private func applyManualFractionAsync(_ fraction: Double) {
        let ticket = authorizationGeneration.current
        lastAppliedFraction = fraction
        let line = String(format: "set %.2f\n", fraction)
        if helperRunning {
            sendHelperCommand(line)
            return
        }
        if helperProcess?.isRunning == true { return } // wait for EOF restoration
        // If the persistent setuid helper is already installed, launch it silently without prompting!
        if helperInstalled || Self.hasPersistentHelperBinary() {
            if launchInstalledHelperDaemon(initialCommand: line) {
                helperInstalled = true
                statusMessage = mode == .maxCool
                    ? L("强力全速降温中", "Max cooling active")
                    : L("智能控温运行中", "Smart Cool active")
                return
            }
        }
        guard authorizationGeneration.permits(ticket), helperProcess?.isRunning != true,
              !isApplying else { return }
        isApplying = true
        workerQueue.async { [weak self] in
            let conn = fx_smc_open()
            var kr: Int32 = 0
            var smcRes: UInt8 = 0
            let ok = conn != 0 && fx_smc_set_all_fans_manual_rpm(conn, fraction, &kr, &smcRes) == 1
            if conn != 0 { fx_smc_close(conn) }

            DispatchQueue.main.async {
                guard let self else { return }
                self.isApplying = false
                if ok {
                    self.authRequired = false
                    self.lastLoggedWriteError = nil
                    self.statusMessage = self.mode == .maxCool
                        ? L("强力全速降温中", "Max cooling active")
                        : L("智能控温运行中", "Smart Cool active")
                } else {
                    self.authRequired = true
                    self.statusMessage = L("需要一次管理员授权安装控速助手", "One-time admin authorization required")
                    let errKey = "conn=\(conn != 0 ? "ok" : "0") kr=0x\(String(UInt32(bitPattern: kr), radix: 16)) smcRes=0x\(String(smcRes, radix: 16))"
                    if errKey != self.lastLoggedWriteError {
                        self.lastLoggedWriteError = errKey
                        DebugLog.warn("FanControl", "Direct SMC write failed (fraction=\(String(format: "%.2f", fraction)) \(errKey)); persistent helper not yet installed")
                    }
                }
            }
        }
    }

    private func restoreAutoAsync() {
        let ticket = authorizationGeneration.current
        if helperRunning {
            sendHelperCommand("auto\n")
            return
        }
        if helperProcess?.isRunning == true { return } // EOF restoration in progress
        // 若持久化 setuid-root 助手已安装，优先拉起它静默恢复系统自动温控，避免非 root 进程直写 SMC 静默失败
        if helperInstalled || Self.hasPersistentHelperBinary() {
            if launchInstalledHelperDaemon(initialCommand: "auto\n") {
                helperInstalled = true
                return
            }
        }
        guard authorizationGeneration.permits(ticket), helperProcess?.isRunning != true else { return }
        workerQueue.async {
            let conn = fx_smc_open()
            if conn != 0 {
                _ = fx_smc_restore_all_fans_auto(conn, nil, nil)
                fx_smc_close(conn)
            }
        }
    }

    private func shellEscape(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func appleScriptEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

private extension URL {
    func takeIfExists() -> URL? {
        FileManager.default.isExecutableFile(atPath: path) ? self : nil
    }
}

// MARK: - Apple Silicon IOHID Thermal Sensor Fallback (Dynamic Runtime Lookup)

private final class AppleSiliconThermalReader {
    private typealias CreateClientFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyEventFn = @convention(c) (AnyObject, UInt32, UnsafeRawPointer?, UInt32) -> Unmanaged<AnyObject>?
    private typealias GetFloatValueFn = @convention(c) (AnyObject, UInt32) -> Double

    private var handle: UnsafeMutableRawPointer?
    private var client: AnyObject?
    private var copyServicesFn: CopyServicesFn?
    private var copyEventFn: CopyEventFn?
    private var getFloatValueFn: GetFloatValueFn?

    init() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return }
        handle = h
        guard let pCreate = dlsym(h, "IOHIDEventSystemClientCreate"),
              let pSetMatch = dlsym(h, "IOHIDEventSystemClientSetMatching"),
              let pCopyServices = dlsym(h, "IOHIDEventSystemClientCopyServices"),
              let pCopyEvent = dlsym(h, "IOHIDServiceClientCopyEvent"),
              let pGetFloat = dlsym(h, "IOHIDEventGetFloatValue") else {
            return
        }
        let createClient = unsafeBitCast(pCreate, to: CreateClientFn.self)
        let setMatching = unsafeBitCast(pSetMatch, to: SetMatchingFn.self)
        copyServicesFn = unsafeBitCast(pCopyServices, to: CopyServicesFn.self)
        copyEventFn = unsafeBitCast(pCopyEvent, to: CopyEventFn.self)
        getFloatValueFn = unsafeBitCast(pGetFloat, to: GetFloatValueFn.self)

        guard let c = createClient(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        let matching: [String: Any] = [
            "PrimaryUsagePage": 0xFF00,
            "PrimaryUsage": 5
        ]
        setMatching(c, matching as CFDictionary)
        client = c
    }

    deinit {
        client = nil
        if let h = handle { dlclose(h) }
    }

    func readAverageTemperature() -> Double? {
        guard let client,
              let copyServices = copyServicesFn,
              let copyEvent = copyEventFn,
              let getFloat = getFloatValueFn,
              let servicesCF = copyServices(client)?.takeRetainedValue() else {
            return nil
        }
        let services = servicesCF as [AnyObject]
        var temps: [Double] = []
        for svc in services {
            if let event = copyEvent(svc, 15, nil, 0)?.takeRetainedValue() {
                let value = getFloat(event, 15 << 16)
                if value >= 20 && value <= 110 {
                    temps.append(value)
                }
            }
        }
        guard !temps.isEmpty else { return nil }
        return temps.reduce(0, +) / Double(temps.count)
    }
}

// MARK: - Native NVMe S.M.A.R.T. & Disk Health Reader (Official Apple SDK NVMeSMARTLib C Bridge + diskutil -plist + SPNVMe)

private enum AppleNVMeSMARTReader {
    private struct DiskHardwareMeta {
        let model: String
        let proto: String?
        let firmware: String?
        let isSSD: Bool
        let isSmartCapable: Bool
        let bsdName: String?
        let trimSupported: Bool?
    }

    private struct DriverSessionStats {
        let bytesRead: Double
        let bytesWritten: Double
        let readErrors: UInt64
        let writeErrors: UInt64
        let retries: UInt64
    }

    static func readPrimaryDiskHealth(smcDiskTemp: Double?) -> DiskHealthSnapshot? {
        let bestMeta = readPrimaryHardwareMeta()
        let sessionStats = readPrimaryDriverSessionStats()
        let targetBSD = bestMeta?.bsdName ?? "disk0"

        // 1. Primary: Official Apple SDK NVMeSMARTLibExternal.h C bridge (zero third-party tools, no sudo)
        let nvmeRes = targetBSD.withCString { fx_read_nvme_smart($0) }
        if nvmeRes.ok == 1 {
            let criticalWarning = nvmeRes.criticalWarning
            let tempKelvin = nvmeRes.temperatureKelvin
            let smartTempC: Double? = {
                guard tempKelvin > 200 && tempKelvin < 400 else { return nil }
                let c = Double(tempKelvin) - 273.15
                return (c >= 5 && c <= 110) ? c : nil
            }()
            let availableSpare = Int(nvmeRes.availableSpare)
            let spareThreshold = Int(nvmeRes.availableSpareThreshold)
            let percentageUsed = Int(nvmeRes.percentageUsed)
            let totalReadBytes = Double(nvmeRes.dataUnitsReadLo) * 512_000.0
            let totalWrittenBytes = Double(nvmeRes.dataUnitsWrittenLo) * 512_000.0

            let status: DiskSMARTStatus
            if (criticalWarning & 0x0D) != 0 || nvmeRes.mediaErrorsLo > 0 {
                status = .failing
            } else if criticalWarning != 0 || percentageUsed >= 90 || (spareThreshold > 0 && availableSpare <= spareThreshold) {
                status = .warning
            } else {
                status = .verified
            }

            return DiskHealthSnapshot(
                modelName: bestMeta?.model ?? L("内置硬盘", "Internal Disk"),
                protocolName: bestMeta?.proto ?? "NVMe",
                firmwareRevision: bestMeta?.firmware,
                isSolidState: bestMeta?.isSSD ?? true,
                trimSupported: bestMeta?.trimSupported,
                smartStatus: status,
                criticalWarning: criticalWarning,
                percentageUsed: percentageUsed,
                availableSparePercent: availableSpare,
                availableSpareThreshold: spareThreshold,
                temperatureCelsius: smartTempC ?? smcDiskTemp,
                totalBytesRead: totalReadBytes,
                totalBytesWritten: totalWrittenBytes,
                powerCycles: nvmeRes.powerCyclesLo,
                powerOnHours: nvmeRes.powerOnHoursLo,
                unsafeShutdowns: nvmeRes.unsafeShutdownsLo,
                mediaErrors: nvmeRes.mediaErrorsLo,
                sessionBytesRead: sessionStats?.bytesRead,
                sessionBytesWritten: sessionStats?.bytesWritten,
                ioReadErrors: sessionStats?.readErrors,
                ioWriteErrors: sessionStats?.writeErrors,
                ioRetries: sessionStats?.retries,
                dataSource: "NVMe S.M.A.R.T."
            )
        }

        let diagTag = String(format: "s%d:0x%x", nvmeRes.failStep, UInt32(bitPattern: nvmeRes.lastError))

        // 2. Authoritative macOS diskutil -plist on physical whole disk
        let diskutilSnap = readDiskutilPlistSMART(
            preferredBSD: targetBSD,
            meta: bestMeta,
            session: sessionStats,
            smcDiskTemp: smcDiskTemp,
            diagTag: diagTag
        )
        if let diskutilSnap, diskutilSnap.smartStatus != .notSupported && diskutilSnap.smartStatus != .unknown {
            return diskutilSnap
        }

        // 3. system_profiler SPNVMeDataType -json
        if let spSnap = readSystemProfilerNVMe(
            meta: bestMeta,
            session: sessionStats,
            smcDiskTemp: smcDiskTemp,
            diagTag: diagTag
        ) {
            return spSnap
        }

        if let diskutilSnap {
            return diskutilSnap
        }

        // 4. Hardware + I/O session fallback
        if let meta = bestMeta {
            return DiskHealthSnapshot(
                modelName: meta.model,
                protocolName: meta.proto,
                firmwareRevision: meta.firmware,
                isSolidState: meta.isSSD,
                trimSupported: meta.trimSupported,
                smartStatus: meta.isSmartCapable ? .unknown : .notSupported,
                criticalWarning: 0,
                percentageUsed: nil,
                availableSparePercent: nil,
                availableSpareThreshold: nil,
                temperatureCelsius: smcDiskTemp,
                totalBytesRead: nil,
                totalBytesWritten: nil,
                powerCycles: nil,
                powerOnHours: nil,
                unsafeShutdowns: nil,
                mediaErrors: nil,
                sessionBytesRead: sessionStats?.bytesRead,
                sessionBytesWritten: sessionStats?.bytesWritten,
                ioReadErrors: sessionStats?.readErrors,
                ioWriteErrors: sessionStats?.writeErrors,
                ioRetries: sessionStats?.retries,
                dataSource: "IOKit (\(diagTag))"
            )
        }
        return nil
    }

    private static func readPrimaryHardwareMeta() -> DiskHardwareMeta? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDevice"), &iterator) == kIOReturnSuccess else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var candidates: [(score: Int, meta: DiskHardwareMeta)] = []
        while case let svc = IOIteratorNext(iterator), svc != 0 {
            defer { IOObjectRelease(svc) }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let dict = props?.takeRetainedValue() as? [String: Any] else { continue }
            let devChars = dict["Device Characteristics"] as? [String: Any]
            let protoChars = dict["Protocol Characteristics"] as? [String: Any]
            let storageFeatures = dict["IOStorageFeatures"] as? [String: Any]
            let model = (devChars?["Product Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let firmware = (devChars?["Product Revision Level"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let medium = (devChars?["Medium Type"] as? String) ?? ""
            let isSSD = medium.localizedCaseInsensitiveContains("Solid State") || model.localizedCaseInsensitiveContains("SSD")
            let proto = (protoChars?["Physical Interconnect"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let location = (protoChars?["Physical Interconnect Location"] as? String) ?? ""
            let isRoot = (dict["EmbeddedDeviceTypeRoot"] as? Bool) == true
            let isNVMeSmart = (dict["NVMe SMART Capable"] as? Bool) == true
            let trim = storageFeatures?["Unmap"] as? Bool

            if proto == "Secure Digital" || model.isEmpty { continue }

            let bsdName = findWholeDiskBSDName(under: svc)
            var score = 0
            if isRoot { score += 100 }
            if isNVMeSmart { score += 50 }
            if location.localizedCaseInsensitiveContains("Internal") { score += 30 }
            if bsdName == "disk0" { score += 20 }
            if isSSD { score += 10 }

            let meta = DiskHardwareMeta(
                model: model,
                proto: proto,
                firmware: firmware,
                isSSD: isSSD,
                isSmartCapable: isNVMeSmart,
                bsdName: bsdName,
                trimSupported: trim
            )
            candidates.append((score, meta))
        }
        return candidates.max(by: { $0.score < $1.score })?.meta
    }

    private static func findWholeDiskBSDName(under service: io_service_t) -> String? {
        var iter: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(service, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iter) == kIOReturnSuccess else {
            return nil
        }
        defer { IOObjectRelease(iter) }
        while case let child = IOIteratorNext(iter), child != 0 {
            defer { IOObjectRelease(child) }
            guard IOObjectConformsTo(child, "IOMedia") != 0 else { continue }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(child, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let dict = props?.takeRetainedValue() as? [String: Any] else { continue }
            if (dict["Whole"] as? Bool) == true, let bsd = dict["BSD Name"] as? String, !bsd.isEmpty {
                return bsd
            }
        }
        return nil
    }

    private static func readPrimaryDriverSessionStats() -> DriverSessionStats? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == kIOReturnSuccess else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var best: DriverSessionStats?
        var bestTotalBytes: Double = -1
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let dict = props?.takeRetainedValue() as? [String: Any],
                  let stats = dict["Statistics"] as? [String: Any] else { continue }
            let r = (stats["Bytes (Read)"] as? NSNumber)?.doubleValue ?? 0
            let w = (stats["Bytes (Write)"] as? NSNumber)?.doubleValue ?? 0
            let total = r + w
            if total > bestTotalBytes && total > 0 {
                bestTotalBytes = total
                let rErr = (stats["Errors (Read)"] as? NSNumber)?.uint64Value ?? 0
                let wErr = (stats["Errors (Write)"] as? NSNumber)?.uint64Value ?? 0
                let rRet = (stats["Retries (Read)"] as? NSNumber)?.uint64Value ?? 0
                let wRet = (stats["Retries (Write)"] as? NSNumber)?.uint64Value ?? 0
                best = DriverSessionStats(
                    bytesRead: r,
                    bytesWritten: w,
                    readErrors: rErr,
                    writeErrors: wErr,
                    retries: rRet + wRet
                )
            }
        }
        return best
    }

    private static func readDiskutilPlistSMART(
        preferredBSD: String,
        meta: DiskHardwareMeta?,
        session: DriverSessionStats?,
        smcDiskTemp: Double?,
        diagTag: String
    ) -> DiskHealthSnapshot? {
        var targets = [preferredBSD]
        if let rootDict = runDiskutilPlist("/"),
           let stores = rootDict["APFSPhysicalStores"] as? [[String: Any]],
           let firstStore = stores.first?["APFSPhysicalStore"] as? String {
            let whole = firstStore.replacingOccurrences(of: #"s\d+$"#, with: "", options: .regularExpression)
            if !whole.isEmpty && !targets.contains(whole) {
                targets.append(whole)
            }
        }
        if !targets.contains("disk0") {
            targets.append("disk0")
        }

        for target in targets {
            guard let dict = runDiskutilPlist(target) else { continue }
            guard let smartRaw = dict["SMARTStatus"] as? String, !smartRaw.isEmpty else { continue }
            let lower = smartRaw.lowercased()
            let status: DiskSMARTStatus
            if lower.contains("verified") {
                status = .verified
            } else if lower.contains("failing") || lower.contains("failed") {
                status = .failing
            } else if lower.contains("not supported") {
                status = .notSupported
            } else {
                status = .unknown
            }

            let mediaName = (dict["MediaName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let protoName = (dict["BusProtocol"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let isSSD = (dict["SolidState"] as? Bool) ?? meta?.isSSD ?? true

            return DiskHealthSnapshot(
                modelName: meta?.model ?? mediaName ?? L("内置硬盘", "Internal Disk"),
                protocolName: meta?.proto ?? protoName,
                firmwareRevision: meta?.firmware,
                isSolidState: isSSD,
                trimSupported: meta?.trimSupported,
                smartStatus: status,
                criticalWarning: status == .failing ? 1 : 0,
                percentageUsed: nil,
                availableSparePercent: nil,
                availableSpareThreshold: nil,
                temperatureCelsius: smcDiskTemp,
                totalBytesRead: nil,
                totalBytesWritten: nil,
                powerCycles: nil,
                powerOnHours: nil,
                unsafeShutdowns: nil,
                mediaErrors: nil,
                sessionBytesRead: session?.bytesRead,
                sessionBytesWritten: session?.bytesWritten,
                ioReadErrors: session?.readErrors,
                ioWriteErrors: session?.writeErrors,
                ioRetries: session?.retries,
                dataSource: "diskutil · IOKit (\(diagTag))"
            )
        }
        return nil
    }

    private static func readSystemProfilerNVMe(
        meta: DiskHardwareMeta?,
        session: DriverSessionStats?,
        smcDiskTemp: Double?,
        diagTag: String
    ) -> DiskHealthSnapshot? {
        guard let data = runProcessData(executable: "/usr/sbin/system_profiler", arguments: ["SPNVMeDataType", "-json"]),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPNVMeDataType"] as? [[String: Any]] else {
            return nil
        }

        for ctrl in controllers {
            guard let items = ctrl["_items"] as? [[String: Any]] else { continue }
            for item in items {
                let smartRaw = (item["smart_status"] as? String) ?? ""
                let trimRaw = (item["spnvme_trim_support"] as? String) ?? ""
                let trimSupported: Bool? = trimRaw.isEmpty ? meta?.trimSupported : trimRaw.lowercased().hasPrefix("y")
                let model = (item["device_model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? (item["_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? meta?.model ?? L("内置硬盘", "Internal Disk")
                let fw = (item["device_revision"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? meta?.firmware

                let status: DiskSMARTStatus
                let lower = smartRaw.lowercased()
                if lower.contains("verified") {
                    status = .verified
                } else if lower.contains("failing") || lower.contains("failed") {
                    status = .failing
                } else if lower.contains("not supported") {
                    status = .notSupported
                } else {
                    status = (session != nil && (session!.readErrors + session!.writeErrors) == 0) ? .verified : .unknown
                }

                return DiskHealthSnapshot(
                    modelName: model,
                    protocolName: meta?.proto ?? "NVMe",
                    firmwareRevision: fw,
                    isSolidState: true,
                    trimSupported: trimSupported,
                    smartStatus: status,
                    criticalWarning: status == .failing ? 1 : 0,
                    percentageUsed: nil,
                    availableSparePercent: nil,
                    availableSpareThreshold: nil,
                    temperatureCelsius: smcDiskTemp,
                    totalBytesRead: nil,
                    totalBytesWritten: nil,
                    powerCycles: nil,
                    powerOnHours: nil,
                    unsafeShutdowns: nil,
                    mediaErrors: nil,
                    sessionBytesRead: session?.bytesRead,
                    sessionBytesWritten: session?.bytesWritten,
                    ioReadErrors: session?.readErrors,
                    ioWriteErrors: session?.writeErrors,
                    ioRetries: session?.retries,
                    dataSource: "SPNVMe · IOKit (\(diagTag))"
                )
            }
        }
        return nil
    }

    private static func runDiskutilPlist(_ target: String) -> [String: Any]? {
        guard let data = runProcessData(executable: "/usr/sbin/diskutil", arguments: ["info", "-plist", target]),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        return plist
    }

    private static func runProcessData(executable: String, arguments: [String]) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0, !data.isEmpty else { return nil }
        return data
    }
}
