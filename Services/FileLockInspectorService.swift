import AppKit
import Darwin
import Foundation

enum LockInspectionTarget {
    case fileOrFolder(URL)
    case volume(url: URL, name: String)

    var url: URL {
        switch self {
        case .fileOrFolder(let url): return url.standardizedFileURL
        case .volume(let url, _): return url.standardizedFileURL
        }
    }

    var displayName: String {
        switch self {
        case .fileOrFolder(let url): return url.lastPathComponent
        case .volume(_, let name): return name
        }
    }

    var isVolume: Bool {
        if case .volume = self { return true }
        return false
    }
}

struct FileLockHolder: Identifiable, Hashable {
    let pid: Int32
    let processName: String
    let userName: String
    let executablePath: String
    let openPaths: [String]
    let isSystemCritical: Bool
    let isCurrentApp: Bool

    var id: Int32 { pid }

    var revealURL: URL {
        if let appRange = executablePath.range(of: ".app/") {
            let appPath = String(executablePath[..<appRange.upperBound].dropLast())
            if FileManager.default.fileExists(atPath: appPath) {
                return URL(fileURLWithPath: appPath)
            }
        }
        if !executablePath.isEmpty, FileManager.default.fileExists(atPath: executablePath) {
            return URL(fileURLWithPath: executablePath)
        }
        return URL(fileURLWithPath: "/Applications")
    }

    var primaryOpenPathSummary: String {
        guard let first = openPaths.first else { return "" }
        let short = URL(fileURLWithPath: first).lastPathComponent
        if openPaths.count <= 1 {
            return short.isEmpty ? first : short
        }
        return L("\(short) 等 \(openPaths.count) 个句柄", "\(short) +\(openPaths.count - 1) more")
    }
}

struct FileLockInspectionResult {
    let holders: [FileLockHolder]
    let timedOut: Bool
}

enum FileLockInspectorService {
    private static let criticalProcessNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow",
        "SystemUIServer", "Dock", "ControlCenter", "mds", "mds_stores"
    ]

    /// Inspects processes holding open file descriptors on the target file, directory, or mounted volume.
    static func inspectLocks(for target: LockInspectionTarget) async -> FileLockInspectionResult {
        await Task.detached(priority: .userInitiated) {
            let stdURL = target.url
            let path = stdURL.path
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
            guard exists else { return FileLockInspectionResult(holders: [], timedOut: false) }

            let args: [String]
            if target.isVolume || isVolumeMountPoint(stdURL) {
                // `+f -- <mountPoint>` queries the mount table directly (fast even on huge drives).
                args = ["-n", "-F", "pcLn", "+f", "--", path]
            } else if isDir.boolValue {
                args = ["-n", "-F", "pcLn", "+D", path]
            } else {
                args = ["-n", "-F", "pcLn", "--", path]
            }

            let (raw, timedOut) = runProcessWithTimeout(
                executable: "/usr/sbin/lsof",
                arguments: args,
                timeout: 6.0
            )
            return FileLockInspectionResult(
                holders: parseHolders(from: raw, targetPath: path),
                timedOut: timedOut
            )
        }.value
    }

    @discardableResult
    static func terminateHolder(_ holder: FileLockHolder, force: Bool) -> Bool {
        guard !holder.isSystemCritical, !holder.isCurrentApp, holder.pid > 1 else { return false }
        if !force, let app = NSRunningApplication(processIdentifier: holder.pid) {
            if app.terminate() { return true }
        }
        return Darwin.kill(holder.pid, force ? SIGKILL : SIGTERM) == 0
    }

    static func terminateAll(_ holders: [FileLockHolder], force: Bool) -> Int {
        var count = 0
        for holder in holders where !holder.isSystemCritical && !holder.isCurrentApp {
            if terminateHolder(holder, force: force) {
                count += 1
            }
        }
        return count
    }

    // MARK: - Helpers

    private static func isVolumeMountPoint(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isVolumeKey])
        return values?.isVolume == true
    }

    private static func parseHolders(from raw: String, targetPath: String) -> [FileLockHolder] {
        guard !raw.isEmpty else { return [] }

        struct Accumulator {
            var command: String
            var user: String
            var paths: [String]
            var seenPaths: Set<String>
        }

        var byPID: [Int32: Accumulator] = [:]
        var currentPID: Int32 = 0
        var currentCommand = ""
        var currentUser = ""

        for lineSub in raw.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tag = lineSub.first else { continue }
            let value = String(lineSub.dropFirst())
            switch tag {
            case "p":
                currentPID = Int32(value) ?? 0
                currentCommand = ""
                currentUser = ""
            case "c":
                currentCommand = value
            case "L":
                currentUser = value
            case "n":
                guard currentPID > 0, currentCommand != "lsof" else { continue }
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if var acc = byPID[currentPID] {
                    if acc.seenPaths.insert(trimmed).inserted {
                        acc.paths.append(trimmed)
                    }
                    byPID[currentPID] = acc
                } else {
                    byPID[currentPID] = Accumulator(
                        command: currentCommand,
                        user: currentUser,
                        paths: [trimmed],
                        seenPaths: [trimmed]
                    )
                }
            default:
                break
            }
        }

        let selfPID = getpid()
        var holders: [FileLockHolder] = []
        for (pid, acc) in byPID {
            let resolved = resolveProcessInfo(pid: pid, fallbackName: acc.command)
            let isCurrent = (pid == selfPID)
            let isCritical = isCurrent || pid <= 1 || criticalProcessNames.contains(resolved.name)
            holders.append(FileLockHolder(
                pid: pid,
                processName: isCurrent ? "\(resolved.name) (\(L("当前应用", "This App")))" : resolved.name,
                userName: acc.user.isEmpty ? "—" : acc.user,
                executablePath: resolved.path,
                openPaths: acc.paths.isEmpty ? [targetPath] : acc.paths,
                isSystemCritical: isCritical,
                isCurrentApp: isCurrent
            ))
        }

        holders.sort { lhs, rhs in
            if lhs.isSystemCritical != rhs.isSystemCritical {
                return !lhs.isSystemCritical && rhs.isSystemCritical
            }
            if lhs.openPaths.count != rhs.openPaths.count {
                return lhs.openPaths.count > rhs.openPaths.count
            }
            return lhs.processName.localizedStandardCompare(rhs.processName) == .orderedAscending
        }
        return holders
    }

    private static func resolveProcessInfo(pid: Int32, fallbackName: String) -> (name: String, path: String) {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        let path = len > 0 ? String(cString: buf) : ""

        var name = fallbackName
        if !path.isEmpty {
            if let appRange = path.range(of: ".app/") {
                let appPath = String(path[..<appRange.upperBound].dropLast())
                name = URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
            } else {
                let last = URL(fileURLWithPath: path).lastPathComponent
                if !last.isEmpty { name = last }
            }
        }
        if name.isEmpty {
            name = "PID \(pid)"
        }
        return (name, path)
    }

    private static func runProcessWithTimeout(executable: String, arguments: [String], timeout: TimeInterval) -> (output: String, timedOut: Bool) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return ("", false)
        }

        let lock = NSLock()
        var didTimeout = false
        let killTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        killTimer.schedule(deadline: .now() + timeout)
        killTimer.setEventHandler {
            if proc.isRunning {
                lock.lock()
                didTimeout = true
                lock.unlock()
                proc.terminate()
            }
        }
        killTimer.resume()

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        killTimer.cancel()

        lock.lock()
        let timedOut = didTimeout
        lock.unlock()
        return (String(data: data, encoding: .utf8) ?? "", timedOut)
    }
}
