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

struct SystemTelemetrySnapshot {
    let cpuPercent: Double
    let cpuUserPercent: Double
    let cpuSystemPercent: Double
    let cpuHistory: [Double]
    let memoryUsedBytes: Int64
    let memoryTotalBytes: Int64
    let memoryAppBytes: Int64
    let memoryWiredBytes: Int64
    let memoryCompressedBytes: Int64
    let memoryFraction: Double
    let swapUsedBytes: Int64
    let swapTotalBytes: Int64
    let diskAvailableBytes: Int64
    let diskTotalBytes: Int64
    let diskUsedFraction: Double
    let netDownBytesPerSec: Double
    let netUpBytesPerSec: Double
    let cpuTempCelsius: Double?
    let fanRPM: Int?
    let thermalState: ProcessInfo.ThermalState
    let batteryPercent: Int?
    let isCharging: Bool
    let loadAverage1m: Double
    let uptimeSeconds: TimeInterval
    let topCPUProcesses: [SystemProcessUsage]
    let topMemoryProcesses: [SystemProcessUsage]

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
}

/// Lightweight, native macOS system monitor (CPU, memory, swap, disk, network, battery, SMC/HID temp & fan, top processes).
@MainActor
final class SystemMonitorService {
    static let shared = SystemMonitorService()

    private var timer: Timer?
    private var tickCount = 0
    private var subscribers: [UUID: (SystemTelemetrySnapshot) -> Void] = [:]

    private var previousCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var previousNetSample: (inBytes: UInt64, outBytes: UInt64, timestamp: TimeInterval)?
    private var cpuHistory: [Double] = []
    private var latestTopCPU: [SystemProcessUsage] = []
    private var latestTopMem: [SystemProcessUsage] = []
    private var isSamplingProcesses = false
    private let smcReader = AppleSMCReader()
    private let hidThermalReader = AppleSiliconThermalReader()

    private(set) var latest: SystemTelemetrySnapshot?

    private init() {}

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
        previousNetSample = nil
    }

    private func sampleNow() {
        let cpu = readCPU()
        cpuHistory.append(cpu.total)
        if cpuHistory.count > 24 {
            cpuHistory.removeFirst(cpuHistory.count - 24)
        }

        let mem = readMemory()
        let swap = readSwap()
        let disk = VolumeCapacityInfo.read(for: URL(fileURLWithPath: "/"))
        let net = readNetworkRates()
        let battery = readBattery()
        let smc = smcReader.readThermalAndFan()
        let resolvedTemp = smc.tempCelsius ?? hidThermalReader.readAverageTemperature()
        let load1m = readLoadAverage1m()

        // Sample top processes every 4s on background queue (zero main-thread stall)
        if tickCount % 2 == 0 {
            refreshTopProcessesAsync()
        }
        tickCount += 1

        let snapshot = SystemTelemetrySnapshot(
            cpuPercent: cpu.total,
            cpuUserPercent: cpu.user,
            cpuSystemPercent: cpu.system,
            cpuHistory: cpuHistory,
            memoryUsedBytes: mem.used,
            memoryTotalBytes: mem.total,
            memoryAppBytes: mem.app,
            memoryWiredBytes: mem.wired,
            memoryCompressedBytes: mem.compressed,
            memoryFraction: mem.total > 0 ? min(1, max(0, Double(mem.used) / Double(mem.total))) : 0,
            swapUsedBytes: swap.used,
            swapTotalBytes: swap.total,
            diskAvailableBytes: disk?.availableBytes ?? 0,
            diskTotalBytes: disk?.totalBytes ?? 0,
            diskUsedFraction: disk?.usedFraction ?? 0,
            netDownBytesPerSec: net.down,
            netUpBytesPerSec: net.up,
            cpuTempCelsius: resolvedTemp,
            fanRPM: smc.fanRPM,
            thermalState: ProcessInfo.processInfo.thermalState,
            batteryPercent: battery?.percent,
            isCharging: battery?.isCharging ?? false,
            loadAverage1m: load1m,
            uptimeSeconds: ProcessInfo.processInfo.systemUptime,
            topCPUProcesses: latestTopCPU,
            topMemoryProcesses: latestTopMem
        )
        latest = snapshot
        for handler in subscribers.values {
            handler(snapshot)
        }
    }

    // MARK: - Top Processes (Background ps)

    private func refreshTopProcessesAsync() {
        guard !isSamplingProcesses else { return }
        isSamplingProcesses = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let parsed = Self.sampleProcesses()
            let topCPU = Array(parsed.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(10))
            let topMem = Array(parsed.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(10))
            DispatchQueue.main.async {
                guard let self else { return }
                self.isSamplingProcesses = false
                self.latestTopCPU = topCPU
                self.latestTopMem = topMem
                if let current = self.latest {
                    let updated = SystemTelemetrySnapshot(
                        cpuPercent: current.cpuPercent,
                        cpuUserPercent: current.cpuUserPercent,
                        cpuSystemPercent: current.cpuSystemPercent,
                        cpuHistory: current.cpuHistory,
                        memoryUsedBytes: current.memoryUsedBytes,
                        memoryTotalBytes: current.memoryTotalBytes,
                        memoryAppBytes: current.memoryAppBytes,
                        memoryWiredBytes: current.memoryWiredBytes,
                        memoryCompressedBytes: current.memoryCompressedBytes,
                        memoryFraction: current.memoryFraction,
                        swapUsedBytes: current.swapUsedBytes,
                        swapTotalBytes: current.swapTotalBytes,
                        diskAvailableBytes: current.diskAvailableBytes,
                        diskTotalBytes: current.diskTotalBytes,
                        diskUsedFraction: current.diskUsedFraction,
                        netDownBytesPerSec: current.netDownBytesPerSec,
                        netUpBytesPerSec: current.netUpBytesPerSec,
                        cpuTempCelsius: current.cpuTempCelsius,
                        fanRPM: current.fanRPM,
                        thermalState: current.thermalState,
                        batteryPercent: current.batteryPercent,
                        isCharging: current.isCharging,
                        loadAverage1m: current.loadAverage1m,
                        uptimeSeconds: current.uptimeSeconds,
                        topCPUProcesses: topCPU,
                        topMemoryProcesses: topMem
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

        var result: [SystemProcessUsage] = []
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let cpu = Double(parts[1]),
                  let rssKB = Int64(parts[2]) else { continue }
            let comm = String(parts[3]).trimmingCharacters(in: .whitespaces)
            let name = URL(fileURLWithPath: comm).lastPathComponent
            if name.isEmpty || name == "ps" { continue }
            let memBytes = rssKB * 1024
            result.append(SystemProcessUsage(
                pid: pid,
                name: name,
                executablePath: comm,
                cpuPercent: cpu,
                memoryBytes: memBytes
            ))
        }
        return result
    }

    // MARK: - CPU / Load

    private func readLoadAverage1m() -> Double {
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 {
            return loads[0]
        }
        return 0
    }

    private func readCPU() -> (total: Double, user: Double, system: Double) {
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
        guard kr == KERN_SUCCESS, let cpuInfo else { return (0, 0, 0) }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: cpuInfo), size)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0

        let stride = Int(CPU_STATE_MAX)
        for i in 0..<Int(numCPUs) {
            let base = i * stride
            user += UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_USER)]))
            system += UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_SYSTEM)]))
            idle += UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_IDLE)]))
            nice += UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_NICE)]))
        }

        let current = (user, system, idle, nice)
        defer { previousCPUTicks = current }

        guard let prev = previousCPUTicks else { return (0, 0, 0) }
        let dUser = user >= prev.user ? user - prev.user : 0
        let dSys = system >= prev.system ? system - prev.system : 0
        let dIdle = idle >= prev.idle ? idle - prev.idle : 0
        let dNice = nice >= prev.nice ? nice - prev.nice : 0
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return (0, 0, 0) }
        let userPct = min(100, max(0, Double(dUser + dNice) / Double(total) * 100.0))
        let sysPct = min(100, max(0, Double(dSys) / Double(total) * 100.0))
        return (min(100, userPct + sysPct), userPct, sysPct)
    }

    // MARK: - Memory & Swap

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

    private func readSwap() -> (used: Int64, total: Int64) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else {
            return (0, 0)
        }
        return (Int64(swap.xsu_used), Int64(swap.xsu_total))
    }

    // MARK: - Network

    private func readNetworkRates() -> (down: Double, up: Double) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let namePtr = current.pointee.ifa_name {
                let name = String(cString: namePtr)
                if name.hasPrefix("en") || name.hasPrefix("pdp_ip") || name.hasPrefix("utun") {
                    if let data = current.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                        totalIn &+= UInt64(data.pointee.ifi_ibytes)
                        totalOut &+= UInt64(data.pointee.ifi_obytes)
                    }
                }
            }
            cursor = current.pointee.ifa_next
        }

        let now = ProcessInfo.processInfo.systemUptime
        defer { previousNetSample = (totalIn, totalOut, now) }
        guard let prev = previousNetSample else { return (0, 0) }
        let dt = max(0.25, now - prev.timestamp)
        let down = totalIn >= prev.inBytes ? Double(totalIn - prev.inBytes) / dt : 0
        let up = totalOut >= prev.outBytes ? Double(totalOut - prev.outBytes) / dt : 0
        return (down, up)
    }

    // MARK: - Battery

    private func readBattery() -> (percent: Int, isCharging: Bool)? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            return nil
        }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  let type = desc[kIOPSTypeKey] as? String,
                  type == kIOPSInternalBatteryType,
                  let current = desc[kIOPSCurrentCapacityKey] as? Int,
                  let maxCap = desc[kIOPSMaxCapacityKey] as? Int,
                  maxCap > 0 else {
                continue
            }
            let pct = Int(round(Double(current) / Double(maxCap) * 100.0))
            let charging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
            return (min(100, max(0, pct)), charging)
        }
        return nil
    }
}

// MARK: - Native AppleSMC Reader (M1–M4 + Intel)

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

    func readThermalAndFan() -> (tempCelsius: Double?, fanRPM: Int?) {
        guard opened else { return (nil, nil) }

        let tempKeys = [
            "Tp09", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X",
            "Tp0b", "Tp0f", "Tp0j", "Tc0a", "Tc0b", "Tc0x", "Te05", "Te0L",
            "TC0P", "TC0E", "TC0F", "TC0D"
        ]
        var tempSamples: [Double] = []
        for key in tempKeys {
            if let val = readNumericKey(key), val >= 18 && val <= 115 {
                tempSamples.append(val)
                if tempSamples.count >= 4 { break }
            }
        }
        let avgTemp: Double? = tempSamples.isEmpty ? nil : (tempSamples.reduce(0, +) / Double(tempSamples.count))

        var fanRPM: Int?
        if let fNum = readNumericKey("FNum"), fNum >= 1 {
            if let rpm = readNumericKey("F0Ac"), rpm >= 0 && rpm < 12000 {
                fanRPM = Int(round(rpm))
            } else if let rpm1 = readNumericKey("F1Ac"), rpm1 >= 0 && rpm1 < 12000 {
                fanRPM = Int(round(rpm1))
            }
        }
        return (avgTemp, fanRPM)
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
