import AppKit
import Darwin
import Foundation

struct ListeningPortEntry: Identifiable, Hashable {
    let id: String
    let port: Int
    let protocolName: String
    let bindAddress: String
    let endpointDisplay: String
    let pid: Int32
    let processName: String
    let userName: String
    let executablePath: String
    let revealURL: URL
    let isSystemCritical: Bool
    var startIdentity: ProcessStartIdentity? = nil
}

enum PortManagerService {
    private static let criticalProcessNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow",
        "Finder", "SystemUIServer", "Dock", "ControlCenter",
        "mDNSResponder", "configd", "syslogd", "UserEventAgent"
    ]

    private static let broker = PortScanBroker()

    /// Coalesce all callers (dashboard, search) to one lsof. A disappearing caller
    /// detaches its own continuation; when the last caller leaves the subprocess is cancelled.
    static func fetchListeningPorts() async -> [ListeningPortEntry] {
        let id = UUID()
        return await withTaskCancellationHandler(operation: {
            await broker.request(id: id)
        }, onCancel: {
            Task { await broker.cancel(id: id) }
        })
    }

    fileprivate static func scan() async -> [ListeningPortEntry] {
        let runner = PortProcessRunner()
        return await withTaskCancellationHandler(operation: {
            guard !Task.isCancelled else { return [] }
            let output = runner.run(executable: "/usr/sbin/lsof",
                                    arguments: ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcLPn"], timeout: 4.5)
            guard !Task.isCancelled else { return [] }
            return parseLsofOutput(output)
        }, onCancel: { runner.cancel() })
    }

    @discardableResult
    static func terminateProcess(_ entry: ListeningPortEntry, force: Bool) -> Bool {
        guard !entry.isSystemCritical, let identity = entry.startIdentity,
              identity.matches(pid: entry.pid) else { return false }
        return terminateProcess(pid: entry.pid, expectedIdentity: identity, force: force)
    }

    @discardableResult
    static func terminateProcess(pid: Int32, expectedIdentity: ProcessStartIdentity?, force: Bool) -> Bool {
        guard pid > 1, pid != getpid(), let expectedIdentity, expectedIdentity.uid == getuid(), expectedIdentity.matches(pid: pid) else { return false }
        if !force, let app = NSRunningApplication(processIdentifier: pid) {
            // Do not silently turn a refused graceful GUI quit into a POSIX signal.
            return app.terminate()
        }
        guard expectedIdentity.matches(pid: pid) else { return false }
        return Darwin.kill(pid, force ? SIGKILL : SIGTERM) == 0
    }

    enum ExitObservation: Equatable, Sendable { case running, exited, unknown }
    enum ExitResult: Equatable, Sendable { case exited, stillRunning, unverified, cancelled }

    /// A missing identity can also mean a failed read; only ESRCH or a different
    /// start identity positively establish that the original process is gone.
    static func observeExit(pid: Int32, expected: ProcessStartIdentity) -> ExitObservation {
        if let actual = ProcessStartIdentity.read(pid: pid) {
            return actual == expected ? .running : .exited
        }
        if Darwin.kill(pid, 0) == -1 && errno == ESRCH { return .exited }
        return .unknown
    }

    /// Signal delivery is not termination. Poll the original identity with a
    /// bounded cancellable observation; never signal a replacement PID again.
    static func verifyExit(pid: Int32, expected: ProcessStartIdentity,
                           attempts: Int = 30, interval: UInt64 = 100_000_000,
                           observe: @Sendable (Int32, ProcessStartIdentity) -> ExitObservation = { pid, expected in PortManagerService.observeExit(pid: pid, expected: expected) }) async -> ExitResult {
        var last: ExitObservation = .unknown
        for index in 0..<max(1, attempts) {
            guard !Task.isCancelled else { return .cancelled }
            last = observe(pid, expected)
            if last == .exited { return .exited }
            if index + 1 < max(1, attempts) {
                do { try await Task.sleep(nanoseconds: interval) }
                catch { return .cancelled }
            }
        }
        return Task.isCancelled ? .cancelled : (last == .running ? .stillRunning : .unverified)
    }

    // MARK: - Parsing & Process Enrichment

    private static func parseLsofOutput(_ raw: String) -> [ListeningPortEntry] {
        guard !raw.isEmpty else { return [] }

        var currentPID: Int32 = 0
        var currentCommand = ""
        var currentUser = ""
        var currentProto = "TCP"

        var pathCache: [Int32: (name: String, path: String, revealURL: URL)] = [:]
        var seenKeys = Set<String>()
        var results: [ListeningPortEntry] = []

        for lineSub in raw.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tag = lineSub.first else { continue }
            let value = String(lineSub.dropFirst())
            switch tag {
            case "p":
                currentPID = Int32(value) ?? 0
                currentCommand = ""
                currentUser = ""
                currentProto = "TCP"
            case "c":
                currentCommand = value
            case "L":
                currentUser = value
            case "P":
                currentProto = value.uppercased()
            case "n":
                guard currentPID > 0, let parsed = parseEndpoint(value) else { continue }
                let key = "\(currentPID)|\(currentProto)|\(parsed.bindAddress)|\(parsed.port)"
                guard seenKeys.insert(key).inserted else { continue }

                let resolved = resolveProcessInfo(pid: currentPID, fallbackName: currentCommand, cache: &pathCache)
                let critical = isCritical(pid: currentPID, name: resolved.name, path: resolved.path)
                let entry = ListeningPortEntry(
                    id: key,
                    port: parsed.port,
                    protocolName: currentProto.isEmpty ? "TCP" : currentProto,
                    bindAddress: parsed.bindAddress,
                    endpointDisplay: "\(parsed.bindAddress):\(parsed.port)",
                    pid: currentPID,
                    processName: resolved.name,
                    userName: currentUser.isEmpty ? "—" : currentUser,
                    executablePath: resolved.path,
                    revealURL: resolved.revealURL,
                    isSystemCritical: critical,
                    startIdentity: ProcessStartIdentity.read(pid: currentPID)
                )
                results.append(entry)
            default:
                break
            }
        }

        results.sort { lhs, rhs in
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.pid < rhs.pid
        }
        return results
    }

    private static func parseEndpoint(_ raw: String) -> (bindAddress: String, port: Int)? {
        // Examples: "*:3000", "127.0.0.1:8080", "[::1]:5173", "192.168.1.5:443"
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colonIdx = trimmed.lastIndex(of: ":") else { return nil }
        let portStr = String(trimmed[trimmed.index(after: colonIdx)...])
        guard let port = Int(portStr), port > 0 else { return nil }
        var host = String(trimmed[..<colonIdx])
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.isEmpty { host = "*" }
        return (host, port)
    }

    private static func resolveProcessInfo(
        pid: Int32,
        fallbackName: String,
        cache: inout [Int32: (name: String, path: String, revealURL: URL)]
    ) -> (name: String, path: String, revealURL: URL) {
        if let cached = cache[pid] {
            return cached
        }
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        let path = len > 0 ? String(cString: buf) : ""

        var name = fallbackName
        var revealURL = URL(fileURLWithPath: "/Applications")
        let fm = FileManager.default
        if !path.isEmpty {
            if let appRange = path.range(of: ".app/") {
                let appPath = String(path[..<appRange.upperBound].dropLast())
                name = URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
                if fm.fileExists(atPath: appPath) {
                    revealURL = URL(fileURLWithPath: appPath)
                } else if fm.fileExists(atPath: path) {
                    revealURL = URL(fileURLWithPath: path)
                }
            } else {
                let last = URL(fileURLWithPath: path).lastPathComponent
                if !last.isEmpty { name = last }
                if fm.fileExists(atPath: path) {
                    revealURL = URL(fileURLWithPath: path)
                }
            }
        }
        if name.isEmpty {
            name = "PID \(pid)"
        }
        let result = (name, path, revealURL)
        cache[pid] = result
        return result
    }

    private static func isCritical(pid: Int32, name: String, path: String) -> Bool {
        if pid <= 1 || pid == getpid() { return true }
        if criticalProcessNames.contains(name) { return true }
        if path.hasPrefix("/System/Library/CoreServices/") && name == "Finder" { return true }
        return false
    }

}

actor PortScanBroker {
    private var waiters: [UUID: CheckedContinuation<[ListeningPortEntry], Never>] = [:]
    private var worker: Task<Void, Never>?
    private var cancelling = false
    private let scan: @Sendable () async -> [ListeningPortEntry]

    init(scan: @escaping @Sendable () async -> [ListeningPortEntry] = { await PortManagerService.scan() }) {
        self.scan = scan
    }

    func request(id: UUID) async -> [ListeningPortEntry] {
        guard !Task.isCancelled else { return [] }
        return await withCheckedContinuation { continuation in
            waiters[id] = continuation
            startIfNeeded()
        }
    }

    func cancel(id: UUID) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.resume(returning: [])
        if waiters.isEmpty, let worker {
            cancelling = true
            worker.cancel()
        }
    }

    private func startIfNeeded() {
        guard worker == nil, !waiters.isEmpty else { return }
        let scan = self.scan
        worker = Task.detached(priority: .utility) { [weak self] in
            let result = await scan()
            await self?.finish(result)
        }
    }

    private func finish(_ result: [ListeningPortEntry]) {
        worker = nil
        if cancelling {
            // New waiters might have arrived while the previous lsof was terminating.
            cancelling = false
            startIfNeeded()
            return
        }
        let completed = Array(waiters.values)
        waiters.removeAll()
        for waiter in completed { waiter.resume(returning: result) }
    }
}

private final class PortProcessRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        if let process, process.isRunning { process.terminate() }
        lock.unlock()
    }

    func run(executable: String, arguments: [String], timeout: TimeInterval) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let output = Pipe()
        proc.standardOutput = output
        proc.standardError = FileHandle.nullDevice
        lock.lock()
        if cancelled { lock.unlock(); return "" }
        do { try proc.run() } catch { lock.unlock(); return "" }
        process = proc
        lock.unlock()
        let killTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        killTimer.schedule(deadline: .now() + timeout)
        killTimer.setEventHandler { [weak self] in self?.cancel() }
        killTimer.resume()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        killTimer.cancel()
        lock.lock(); process = nil; let wasCancelled = cancelled; lock.unlock()
        return wasCancelled ? "" : (String(data: data, encoding: .utf8) ?? "")
    }
}
