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
}

enum PortManagerService {
    private static let criticalProcessNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow",
        "Finder", "SystemUIServer", "Dock", "ControlCenter",
        "mDNSResponder", "configd", "syslogd", "UserEventAgent"
    ]

    /// Queries listening TCP ports via `/usr/sbin/lsof -nP -iTCP -sTCP:LISTEN -F pcLPn` off the main thread.
    static func fetchListeningPorts() async -> [ListeningPortEntry] {
        await Task.detached(priority: .userInitiated) {
            let output = runProcessWithTimeout(
                executable: "/usr/sbin/lsof",
                arguments: ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcLPn"],
                timeout: 4.5
            )
            return parseLsofOutput(output)
        }.value
    }

    @discardableResult
    static func terminateProcess(pid: Int32, force: Bool) -> Bool {
        guard pid > 1, pid != getpid() else { return false }
        if !force, let app = NSRunningApplication(processIdentifier: pid) {
            if app.terminate() { return true }
        }
        return Darwin.kill(pid, force ? SIGKILL : SIGTERM) == 0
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
                    isSystemCritical: critical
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

    private static func runProcessWithTimeout(executable: String, arguments: [String], timeout: TimeInterval) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return ""
        }

        let killTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        killTimer.schedule(deadline: .now() + timeout)
        killTimer.setEventHandler {
            if proc.isRunning {
                proc.terminate()
            }
        }
        killTimer.resume()

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        killTimer.cancel()

        return String(data: data, encoding: .utf8) ?? ""
    }
}
