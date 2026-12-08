import AppKit
import Darwin
import Foundation
import IOKit
import IOKit.ps

struct SystemProcessUsage: Equatable {
    let pid: Int32
    let name: String
    let executablePath: String
    let cpuPercent: Double
    let memoryBytes: Int64

    var appBundleURL: URL? {
        if let app = NSRunningApplication(processIdentifier: pid), let url = app.bundleURL {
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

enum MemoryPressureLevel: Int {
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

    // Disk Capacity & Live I/O
    let diskAvailableBytes: Int64
    let diskTotalBytes: Int64
    let diskUsedFraction: Double
    let diskReadBytesPerSec: Double
    let diskWriteBytesPerSec: Double

    // Network
    let networkType: String
    let netDownBytesPerSec: Double
    let netUpBytesPerSec: Double
    let netHistory: [Double]

    // Thermal & Fan
    let cpuTempCelsius: Double?
    let fanRPM: Int?
    let fanMaxRPM: Int?
    let fanPercent: Int?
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

/// Lightweight, native macOS system monitor (CPU per-core, GPU, memory pressure, swap, disk capacity & I/O, network, battery health/cycles/watts, SMC/HID temp & fan, top & full processes).
@MainActor
final class SystemMonitorService {
    static let shared = SystemMonitorService()

    private var timer: Timer?
    private var tickCount = 0
    private var subscribers: [UUID: (SystemTelemetrySnapshot) -> Void] = [:]

    private var previousCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var previousPerCoreTicks: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)] = []
    private var previousNetSample: (inBytes: UInt64, outBytes: UInt64, timestamp: TimeInterval)?
    private var previousDiskIOSample: (readBytes: UInt64, writeBytes: UInt64, timestamp: TimeInterval)?

    private var cpuHistory: [Double] = []
    private var gpuHistory: [Double] = []
    private var memoryHistory: [Double] = []
    private var netHistory: [Double] = []

    private var latestTopCPU: [SystemProcessUsage] = []
    private var latestTopMem: [SystemProcessUsage] = []
    private var latestAllProcesses: [SystemProcessUsage] = []
    private var isSamplingProcesses = false

    private let smcReader = AppleSMCReader()
    private let hidThermalReader = AppleSiliconThermalReader()
    private let cachedChipModel: String
    private let cachedOSVersion: String
    private let cachedCoreCount: Int

    private(set) var latest: SystemTelemetrySnapshot?

    private init() {
        self.cachedChipModel = Self.readChipModel()
        let v = ProcessInfo.processInfo.operatingSystemVersion
        self.cachedOSVersion = "macOS \(v.majorVersion).\(v.minorVersion)\(v.patchVersion > 0 ? ".\(v.patchVersion)" : "")"
        self.cachedCoreCount = ProcessInfo.processInfo.processorCount
    }

    @discardableResult
    func subscribe(_ handler: @escaping (SystemTelemetrySnapshot) -> Void) -> UUID {
        let token = UUID()
        subscribers[token] = handler
        if let latest {
            handler(latest)
        }
        startIfNeeded()
        return token
    }

    func unsubscribe(_ token: UUID) {
        subscribers.removeValue(forKey: token)
        if subscribers.isEmpty {
            stop()
        }
    }

    func refreshProcessesNow() {
        refreshTopProcessesAsync()
    }

    static func terminateProcess(_ process: SystemProcessUsage, force: Bool) {
        guard !process.isSystemCritical else { return }
        if let running = NSRunningApplication(processIdentifier: process.pid) {
            if force {
                running.forceTerminate()
            } else {
                running.terminate()
            }
            return
        }
        kill(process.pid, force ? SIGKILL : SIGTERM)
    }

    static func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    private func startIfNeeded() {
        guard timer == nil else { return }
        tickCount = 0
        sampleNow()
        let t = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleNow()
            }
        }
        t.tolerance = 0.3
        timer = t
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        previousCPUTicks = nil
        previousPerCoreTicks = []
        previousNetSample = nil
        previousDiskIOSample = nil
    }

    private func sampleNow() {
        let cpu = readCPU()
        cpuHistory.append(cpu.total)
        if cpuHistory.count > 24 { cpuHistory.removeFirst(cpuHistory.count - 24) }

        let gpuPct = readGPUUtilization()
        gpuHistory.append(gpuPct ?? 0)
        if gpuHistory.count > 24 { gpuHistory.removeFirst(gpuHistory.count - 24) }

        let mem = readMemory()
        let memFraction = mem.total > 0 ? min(1, max(0, Double(mem.used) / Double(mem.total))) : 0
        let memPressure = readMemoryPressureLevel()
        memoryHistory.append(memFraction * 100.0)
        if memoryHistory.count > 24 { memoryHistory.removeFirst(memoryHistory.count - 24) }

        let swap = readSwap()
        let disk = VolumeCapacityInfo.read(for: URL(fileURLWithPath: "/"))
        let diskIO = readDiskIORates()

        let net = readNetworkRates()
        let totalNetKB = (net.down + net.up) / 1024.0
        netHistory.append(totalNetKB)
        if netHistory.count > 24 { netHistory.removeFirst(netHistory.count - 24) }

        let battery = readBatteryDetails()
        let smc = smcReader.readThermalAndFan()
        let resolvedCPUTemp = smc.cpuTempCelsius ?? hidThermalReader.readAverageTemperature()
        let load1m = readLoadAverage1m()
        let thermalState = ProcessInfo.processInfo.thermalState

        let health = computeHealthScore(
            cpuPercent: cpu.total,
            memPressure: memPressure,
            memFraction: memFraction,
            diskUsedFraction: disk?.usedFraction ?? 0,
            cpuTemp: resolvedCPUTemp,
            thermalState: thermalState
        )

        if tickCount % 2 == 0 {
            refreshTopProcessesAsync()
        }
        tickCount += 1

        let snapshot = SystemTelemetrySnapshot(
            chipModel: cachedChipModel,
            osVersionString: cachedOSVersion,
            cpuCoreCount: cachedCoreCount,
            healthScore: health.score,
            healthLabel: health.label,
            healthHint: health.hint,
            cpuPercent: cpu.total,
            cpuUserPercent: cpu.user,
            cpuSystemPercent: cpu.system,
            perCoreCPUUsage: cpu.perCore,
            cpuHistory: cpuHistory,
            gpuPercent: gpuPct,
            gpuTempCelsius: smc.gpuTempCelsius,
            gpuHistory: gpuHistory,
            memoryUsedBytes: mem.used,
            memoryTotalBytes: mem.total,
            memoryAppBytes: mem.app,
            memoryWiredBytes: mem.wired,
            memoryCompressedBytes: mem.compressed,
            memoryFraction: memFraction,
            memoryPressure: memPressure,
            memoryHistory: memoryHistory,
            swapUsedBytes: swap.used,
            swapTotalBytes: swap.total,
            diskAvailableBytes: disk?.availableBytes ?? 0,
            diskTotalBytes: disk?.totalBytes ?? 0,
            diskUsedFraction: disk?.usedFraction ?? 0,
            diskReadBytesPerSec: diskIO.read,
            diskWriteBytesPerSec: diskIO.write,
            networkType: net.type,
            netDownBytesPerSec: net.down,
            netUpBytesPerSec: net.up,
            netHistory: netHistory,
            cpuTempCelsius: resolvedCPUTemp,
            fanRPM: smc.fanRPM,
            fanMaxRPM: smc.fanMaxRPM,
            fanPercent: smc.fanPercent,
            thermalState: thermalState,
            batteryPercent: battery?.percent,
            isCharging: battery?.isCharging ?? false,
            isExternalPowerConnected: battery?.externalConnected ?? false,
            batteryCycleCount: battery?.cycleCount,
            batteryHealthPercent: battery?.healthPercent,
            batteryPowerWatts: battery?.powerWatts,
            adapterWatts: battery?.adapterWatts,
            systemPowerWatts: battery?.systemPowerWatts,
            loadAverage1m: load1m,
            uptimeSeconds: ProcessInfo.processInfo.systemUptime,
            totalProcessCount: latestAllProcesses.count,
            topCPUProcesses: latestTopCPU,
            topMemoryProcesses: latestTopMem,
            allProcesses: latestAllProcesses
        )
        latest = snapshot
        for handler in subscribers.values {
            handler(snapshot)
        }
    }

    private func computeHealthScore(
        cpuPercent: Double,
        memPressure: MemoryPressureLevel,
        memFraction: Double,
        diskUsedFraction: Double,
        cpuTemp: Double?,
        thermalState: ProcessInfo.ThermalState
    ) -> (score: Int, label: String, hint: String) {
        var score = 100
        var reasons: [String] = []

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

    // MARK: - Top & All Processes (Background ps)

    private func refreshTopProcessesAsync() {
        guard !isSamplingProcesses else { return }
        isSamplingProcesses = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let parsed = Self.sampleProcesses()
            let byCPU = parsed.sorted { $0.cpuPercent > $1.cpuPercent }
            let byMem = parsed.sorted { $0.memoryBytes > $1.memoryBytes }
            let topCPU = Array(byCPU.prefix(10))
            let topMem = Array(byMem.prefix(10))
            DispatchQueue.main.async {
                guard let self else { return }
                self.isSamplingProcesses = false
                self.latestAllProcesses = byCPU
                self.latestTopCPU = topCPU
                self.latestTopMem = topMem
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
                        networkType: current.networkType,
                        netDownBytesPerSec: current.netDownBytesPerSec,
                        netUpBytesPerSec: current.netUpBytesPerSec,
                        netHistory: current.netHistory,
                        cpuTempCelsius: current.cpuTempCelsius,
                        fanRPM: current.fanRPM,
                        fanMaxRPM: current.fanMaxRPM,
                        fanPercent: current.fanPercent,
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
                        totalProcessCount: byCPU.count,
                        topCPUProcesses: topCPU,
                        topMemoryProcesses: topMem,
                        allProcesses: byCPU
                    )
                    self.latest = updated
                    for handler in self.subscribers.values {
                        handler(updated)
                    }
                }
            }
        }
    }

    private nonisolated static func sampleProcesses() -> [SystemProcessUsage] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "pid=,pcpu=,rss=,comm="]
        var env = ProcessInfo.processInfo.environment
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [] }

        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        var result: [SystemProcessUsage] = []
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let cpu = Double(parts[1]),
                  let rssKB = Int64(parts[2]) else { continue }

            // Prefer Darwin proc_pidpath for exact, unescaped UTF-8 paths (fixes ps vis(3) garbled CJK like M-dM-<...)
            var resolvedPath = String(parts[3]).trimmingCharacters(in: .whitespaces)
            let len = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            if len > 0 {
                let utf8Path = String(cString: pathBuffer)
                if !utf8Path.isEmpty {
                    resolvedPath = utf8Path
                }
            }
            let runningName = NSRunningApplication(processIdentifier: pid)?.localizedName
            let fallbackName = URL(fileURLWithPath: resolvedPath).lastPathComponent
            let name = (runningName?.isEmpty == false) ? runningName! : fallbackName
            if name.isEmpty || name == "ps" { continue }
            let memBytes = rssKB * 1024
            result.append(SystemProcessUsage(
                pid: pid,
                name: name,
                executablePath: resolvedPath,
                cpuPercent: cpu,
                memoryBytes: memBytes
            ))
        }
        return result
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

    // MARK: - CPU / Per-Core / Load

    private func readLoadAverage1m() -> Double {
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 {
            return loads[0]
        }
        return 0
    }

    private func readCPU() -> (total: Double, user: Double, system: Double, perCore: [Double]) {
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
        guard kr == KERN_SUCCESS, let cpuInfo else { return (0, 0, 0, []) }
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

        guard let prev = previousCPUTicks else { return (0, 0, 0, perCorePct) }
        let dUser = user >= prev.user ? user - prev.user : 0
        let dSys = system >= prev.system ? system - prev.system : 0
        let dIdle = idle >= prev.idle ? idle - prev.idle : 0
        let dNice = nice >= prev.nice ? nice - prev.nice : 0
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return (0, 0, 0, perCorePct) }
        let userPct = min(100, max(0, Double(dUser + dNice) / Double(total) * 100.0))
        let sysPct = min(100, max(0, Double(dSys) / Double(total) * 100.0))
        return (min(100, userPct + sysPct), userPct, sysPct, perCorePct)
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
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
               let dict = props?.takeRetainedValue() as? [String: Any],
               let stats = dict["PerformanceStatistics"] as? [String: Any] {
                if let util = stats["Device Utilization %"] as? NSNumber {
                    maxUtil = max(maxUtil ?? 0, min(100, max(0, util.doubleValue)))
                } else if let util = stats["Renderer Utilization %"] as? NSNumber {
                    maxUtil = max(maxUtil ?? 0, min(100, max(0, util.doubleValue)))
                }
            }
        }
        return maxUtil
    }

    // MARK: - Memory, Pressure & Swap

    private func readMemory() -> (used: Int64, total: Int64, app: Int64, wired: Int64, compressed: Int64) {
        let total = Int64(ProcessInfo.processInfo.physicalMemory)
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, total, 0, 0, 0) }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let p = Int64(pageSize)
        let app = max(0, Int64(stats.internal_page_count) - Int64(stats.purgeable_count)) * p
        let wired = max(0, Int64(stats.wire_count)) * p
        let compressed = max(0, Int64(stats.compressor_page_count)) * p
        let used = min(total, app + wired + compressed)
        return (used, total, app, wired, compressed)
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

// MARK: - Native AppleSMC Reader (M1–M5 + Intel)

private final class AppleSMCReader {
    private var connection: io_connect_t = 0
    private var opened = false

    private struct SMCKeyDataVers {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    private struct SMCKeyDataPLimit {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    private struct SMCKeyDataKeyInfo {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
    }

    private typealias SMCBytes = (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    )

    private struct SMCKeyData {
        var key: UInt32 = 0
        var vers = SMCKeyDataVers()
        var pLimitData = SMCKeyDataPLimit()
        var keyInfo = SMCKeyDataKeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: SMCBytes = (
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        )
    }

    init() {
        let matching = IOServiceMatching("AppleSMC")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        if IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess {
            opened = true
        }
    }

    deinit {
        if opened {
            IOServiceClose(connection)
        }
    }

    func readThermalAndFan() -> (cpuTempCelsius: Double?, gpuTempCelsius: Double?, fanRPM: Int?, fanMaxRPM: Int?, fanPercent: Int?) {
        guard opened else { return (nil, nil, nil, nil, nil) }

        let cpuTempKeys = [
            "Tp09", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X",
            "Tp0b", "Tp0f", "Tp0j", "Tc0a", "Tc0b", "Tc0x", "Te05", "Te0L",
            "TC0P", "TC0E", "TC0F", "TC0D"
        ]
        var cpuSamples: [Double] = []
        for key in cpuTempKeys {
            if let val = readNumericKey(key), val >= 18 && val <= 115 {
                cpuSamples.append(val)
                if cpuSamples.count >= 4 { break }
            }
        }
        let cpuTemp: Double? = cpuSamples.isEmpty ? nil : (cpuSamples.reduce(0, +) / Double(cpuSamples.count))

        let gpuTempKeys = ["Tg05", "Tg0D", "Tg0L", "Tg0T", "Tg0b", "Tg0f", "TG0P", "TG0D"]
        var gpuSamples: [Double] = []
        for key in gpuTempKeys {
            if let val = readNumericKey(key), val >= 18 && val <= 115 {
                gpuSamples.append(val)
                if gpuSamples.count >= 3 { break }
            }
        }
        let gpuTemp: Double? = gpuSamples.isEmpty ? nil : (gpuSamples.reduce(0, +) / Double(gpuSamples.count))

        var fanRPM: Int?
        var fanMaxRPM: Int?
        var fanPercent: Int?
        if let fNum = readNumericKey("FNum"), fNum >= 1 {
            if let rpm = readNumericKey("F0Ac"), rpm >= 0 && rpm < 12000 {
                fanRPM = Int(round(rpm))
                if let mx = readNumericKey("F0Mx"), mx > 500 && mx < 12000 {
                    fanMaxRPM = Int(round(mx))
                    fanPercent = min(100, max(0, Int(round(rpm / mx * 100.0))))
                }
            } else if let rpm1 = readNumericKey("F1Ac"), rpm1 >= 0 && rpm1 < 12000 {
                fanRPM = Int(round(rpm1))
                if let mx = readNumericKey("F1Mx"), mx > 500 && mx < 12000 {
                    fanMaxRPM = Int(round(mx))
                    fanPercent = min(100, max(0, Int(round(rpm1 / mx * 100.0))))
                }
            }
        }
        return (cpuTemp, gpuTemp, fanRPM, fanMaxRPM, fanPercent)
    }

    private func fourCC(_ s: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in s.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    private func readNumericKey(_ keyName: String) -> Double? {
        let keyCode = fourCC(keyName)
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = keyCode
        input.data8 = 9 // kSMCGetKeyInfo
        guard callSMC(input: &input, output: &output), output.keyInfo.dataSize > 0 else { return nil }

        let dataSize = output.keyInfo.dataSize
        let dataType = output.keyInfo.dataType

        input = SMCKeyData()
        input.key = keyCode
        input.keyInfo.dataSize = dataSize
        input.data8 = 5 // kSMCReadKey
        output = SMCKeyData()
        guard callSMC(input: &input, output: &output) else { return nil }

        let bytes: [UInt8] = withUnsafeBytes(of: output.bytes) { Array($0.prefix(Int(dataSize))) }
        guard !bytes.isEmpty else { return nil }

        if dataType == fourCC("flt "), bytes.count >= 4 {
            let bits = UInt32(bytes[0]) | (UInt32(bytes[1]) << 8) | (UInt32(bytes[2]) << 16) | (UInt32(bytes[3]) << 24)
            return Double(Float(bitPattern: bits))
        }
        if dataType == fourCC("sp78"), bytes.count >= 2 {
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0
        }
        if dataType == fourCC("fpe2"), bytes.count >= 2 {
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 4.0
        }
        if dataType == fourCC("ui8 "), bytes.count >= 1 {
            return Double(bytes[0])
        }
        if dataType == fourCC("ui16"), bytes.count >= 2 {
            return Double((UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
        }
        return nil
    }

    private func callSMC(input: inout SMCKeyData, output: inout SMCKeyData) -> Bool {
        let inputSize = MemoryLayout<SMCKeyData>.stride
        var outputSize = MemoryLayout<SMCKeyData>.stride
        let kr = IOConnectCallStructMethod(connection, 2, &input, inputSize, &output, &outputSize)
        return kr == kIOReturnSuccess && output.result == 0
    }
}

// MARK: - Apple Silicon IOHID Thermal Sensor Fallback (Dynamic Runtime Lookup)

private final class AppleSiliconThermalReader {
    private typealias CreateClientFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyEventFn = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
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
            if let event = copyEvent(svc, 15, 0, 0)?.takeRetainedValue() {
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
