import AppKit
import Darwin

/// Native Dock can represent an app with a LaunchServices-recognized
/// background activity even when its normal application PID is absent.
/// Mirror that positive exact app-URL evidence for presentation only;
/// never guess a helper PID or assign an ordinary Space/window.
enum SpatialDockNativeBackgroundPolicy {
    struct Application: Equatable, Sendable {
        let path: String
        let bundleID: String?
        var pinCandidate: SpatialDockPin? {
            SpatialDockPin.make(url: URL(fileURLWithPath: path), kind: .application,
                                bundleID: bundleID)
        }
    }

    struct ProcessIdentity: Equatable, Sendable {
        let pid: pid_t
        let startSec: UInt64
        let startUsec: UInt64
        let execPath: String
    }

    static func candidates(applications: [SpatialDockAppDescriptor],
                           nativeSnapshot: SpatialDockNativeTileSnapshot) -> [Application] {
        let regularPaths = Set(applications.compactMap { $0.path.map(SpatialDockNativeTileSnapshot.pathKey) })
        // A regular descriptor with unknown URL cannot disprove that it
        // represents a native tile using the same bundle ID. Stay conservative
        // without conflating two positive, distinct installation URLs.
        let unknownPaths = Set(applications.filter { $0.path?.isEmpty != false }
            .compactMap { $0.bundleID?.lowercased() })
        let grouped = Dictionary(grouping: nativeSnapshot.records, by: {
            SpatialDockNativeTileSnapshot.pathKey($0.path)
        })
        return grouped.keys.sorted().compactMap { path in
            guard let records = grouped[path], let first = records.first,
                  first.path.hasPrefix("/"),
                  !regularPaths.contains(path),
                  first.bundleID.map({ !unknownPaths.contains($0.lowercased()) }) ?? true,
                  first.bundleID?.lowercased() != "com.apple.finder",
                  path != "/System/Library/CoreServices/Finder.app",
                  URL(fileURLWithPath: path).pathExtension.lowercased() == "app",
                  records.allSatisfy({ $0.isRunning == true && $0.bundleID == first.bundleID }) else { return nil }
            // Contradictory duplicate native tiles cannot prove background
            // state. Exact URL, not a display title or bundle-ID alias.
            return Application(path: path, bundleID: first.bundleID)
        }
    }

    static func project(_ original: [SpatialDockRailItem], applications: [SpatialDockAppDescriptor],
                        nativeSnapshot: SpatialDockNativeTileSnapshot) -> [SpatialDockRailItem] {
        let active = candidates(applications: applications, nativeSnapshot: nativeSnapshot)
        guard !active.isEmpty else { return original }
        var result = original
        for app in active {
            if let index = result.firstIndex(where: {
                ($0.pin ?? $0.pinCandidate).map { SpatialDockNativeTileSnapshot.pathKey($0.path) } == app.path
            }) {
                // A regular view already owns this tile (including the
                // composer's unambiguous relocated-app fallback). Do not
                // replace its positive PID/group evidence with background.
                if SpatialDockHoverStatusPolicy.matchedRegularPIDs(result[index], applications: applications).isEmpty {
                    result[index].nativeBackgroundRunning = true
                }
                continue
            }
            guard let candidate = app.pinCandidate else { continue }
            let tile = SpatialDockRailItem(id: .nativeBackground(app.path), section: .windows,
                                           title: candidate.title, pinCandidate: candidate,
                                           nativeBackgroundRunning: true)
            let insertion = result.firstIndex { $0.section.rawValue > SpatialDockRailSection.windows.rawValue }
                ?? result.endIndex
            result.insert(tile, at: insertion)
        }
        return result
    }

    /// Fresh regular-app inventory plus current exact native record gates
    /// a background launcher click. An app that meanwhile became regular
    /// is handled by the next normal scoped rail, never by a stale tile.
    static func permitsOpen(_ entry: SpatialDockRailItem, applications: [SpatialDockAppDescriptor],
                            nativeSnapshot: SpatialDockNativeTileSnapshot) -> Bool {
        guard entry.nativeBackgroundRunning,
              case let .nativeBackground(path) = entry.id,
              entry.pinCandidate?.path == path else { return false }
        return candidates(applications: applications, nativeSnapshot: nativeSnapshot).contains { $0.path == path }
    }

    /// Exact installation-path containment check. Matches the .app bundle
    /// itself or any helper/binary packaged inside it; never matches a sibling
    /// installation or unrelated app sharing a prefix or bundle identifier.
    static func pathBelongsToApp(_ candidatePath: String, appPath: String) -> Bool {
        let key = SpatialDockNativeTileSnapshot.pathKey(appPath)
        guard !key.isEmpty, key != "/" else { return false }
        let normalized = SpatialDockNativeTileSnapshot.pathKey(candidatePath)
        return normalized == key || normalized.hasPrefix(key + "/")
    }

    /// Processes that belong to a Dock background tile: the installed .app
    /// itself or helpers packaged inside it. Exact installation path only —
    /// never terminate another product that merely reused a bundle identifier.
    static func belongsToBackgroundApp(_ app: NSRunningApplication, path: String, bundleID: String?) -> Bool {
        _ = bundleID
        guard !app.isTerminated, app.processIdentifier != getpid() else { return false }
        if let bundlePath = app.bundleURL?.standardizedFileURL.path,
           pathBelongsToApp(bundlePath, appPath: path) {
            return true
        }
        if let execPath = app.executableURL?.standardizedFileURL.path,
           pathBelongsToApp(execPath, appPath: path) {
            return true
        }
        return false
    }

    static func runningApplications(path: String, bundleID: String?,
                                    from apps: [NSRunningApplication] = NSWorkspace.shared.runningApplications)
    -> [NSRunningApplication] {
        apps.filter { belongsToBackgroundApp($0, path: path, bundleID: bundleID) }
    }

    static func bsdInfo(for pid: pid_t) -> proc_bsdinfo? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let filled = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        return filled == size ? info : nil
    }

    static func processIdentity(for pid: pid_t) -> ProcessIdentity? {
        guard let info = bsdInfo(for: pid),
              let execPath = executablePath(for: pid) else { return nil }
        return ProcessIdentity(pid: pid, startSec: info.pbi_start_tvsec, startUsec: info.pbi_start_tvusec,
                               execPath: execPath)
    }

    static func executablePath(for pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Enumerates all process IDs currently visible to proc_listallpids.
    /// Darwin's proc_listallpids returns the number of PIDs (NOT byte count,
    /// unlike proc_listpids). Retry with a larger buffer if the process table
    /// grew between the size probe and the fetch so older processes at the tail
    /// of the table are never truncated.
    static func allSystemPIDs() -> [pid_t] {
        let initial = Int(proc_listallpids(nil, 0))
        guard initial > 0 else { return [] }
        var capacity = max(initial, 256) + 128
        for _ in 0..<3 {
            var pids = [pid_t](repeating: 0, count: capacity)
            let returned = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            guard returned > 0 else { return [] }
            let count = Int(returned)
            if count < pids.count {
                return Array(pids.prefix(count))
            }
            capacity = max(count + 256, capacity * 2)
        }
        var pids = [pid_t](repeating: 0, count: capacity)
        let returned = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard returned > 0 else { return [] }
        return Array(pids.prefix(min(Int(returned), pids.count)))
    }

    /// Discovers all current-user BSD processes whose executable lives inside
    /// the exact .app bundle (including non-AppKit helpers, CLI agents, and
    /// crashpad/node/renderer helpers that NSWorkspace.runningApplications
    /// omits or marks .prohibited), plus any current-user descendant processes
    /// spawned by those in-bundle helpers (e.g. MCP/node workers spawned by an
    /// app's language_server) that would otherwise keep the app's coalition
    /// alive in macOS Dock's background state.
    static func matchingProcessPIDs(path: String) -> [pid_t] {
        let key = SpatialDockNativeTileSnapshot.pathKey(path)
        guard !key.isEmpty, key != "/",
              key != "/System/Library/CoreServices/Finder.app" else { return [] }
        let allPIDs = allSystemPIDs()
        guard !allPIDs.isEmpty else { return [] }
        let selfPID = getpid()
        let myUID = getuid()
        var directMatches: [pid_t] = []
        directMatches.reserveCapacity(8)
        var childrenByPPID: [pid_t: [pid_t]] = [:]
        var execPaths: [pid_t: String] = [:]
        for pid in allPIDs {
            guard pid > 0, pid != selfPID else { continue }
            guard let info = bsdInfo(for: pid), info.pbi_uid == myUID else { continue }
            let ppid = pid_t(info.pbi_ppid)
            if ppid > 1 {
                childrenByPPID[ppid, default: []].append(pid)
            }
            guard let execPath = executablePath(for: pid) else { continue }
            execPaths[pid] = execPath
            if pathBelongsToApp(execPath, appPath: key) {
                directMatches.append(pid)
            }
        }
        guard !directMatches.isEmpty else { return [] }
        var matched = directMatches
        var seen = Set(directMatches)
        var queue = directMatches
        var cursor = 0
        while cursor < queue.count {
            let parent = queue[cursor]
            cursor += 1
            for child in childrenByPPID[parent] ?? [] where !seen.contains(child) {
                if let childExec = execPaths[child],
                   pathBelongsToApp(childExec, appPath: "/System/Library/CoreServices/Finder.app") {
                    continue
                }
                seen.insert(child)
                matched.append(child)
                queue.append(child)
            }
        }
        return matched
    }

    /// Mirrors Dock's "Stop Running in Background":
    /// 1. Matches NSRunningApplication instances (by bundleURL or executableURL)
    ///    and current-user BSD helper processes inside the exact .app bundle.
    /// 2. Requests graceful terminate() for .regular/.accessory apps, falling
    ///    back to SIGTERM when terminate() returns false or for .prohibited /
    ///    non-AppKit helpers (which reject AppleEvent quit).
    /// 3. After a short grace period, verifies process identity (UID, start
    ///    timestamp, and executable path) before escalating any stubborn
    ///    survivors with SIGKILL so recycled PIDs are never touched.
    @MainActor
    @discardableResult
    static func stopRunningInBackground(
        path: String,
        bundleID: String?,
        from apps: [NSRunningApplication] = NSWorkspace.shared.runningApplications,
        includeBSDProcesses: Bool = true,
        escalateAfter seconds: TimeInterval = 0.9,
        onComplete: (@MainActor () -> Void)? = nil
    ) -> [pid_t] {
        let key = SpatialDockNativeTileSnapshot.pathKey(path)
        guard !key.isEmpty, key != "/",
              key != "/System/Library/CoreServices/Finder.app" else { return [] }

        let nsTargets = runningApplications(path: key, bundleID: bundleID, from: apps)
        let nsByPID = Dictionary(uniqueKeysWithValues: nsTargets.map { ($0.processIdentifier, $0) })
        var orderedPIDs: [pid_t] = nsTargets.map { $0.processIdentifier }
        var seen = Set(orderedPIDs)

        if includeBSDProcesses {
            for pid in matchingProcessPIDs(path: key) where !seen.contains(pid) {
                seen.insert(pid)
                orderedPIDs.append(pid)
            }
        }

        let selfPID = getpid()
        orderedPIDs.removeAll { $0 <= 0 || $0 == selfPID }
        guard !orderedPIDs.isEmpty else { return [] }

        var identities: [ProcessIdentity] = []
        var stopped: [pid_t] = []

        for pid in orderedPIDs {
            if let identity = processIdentity(for: pid) {
                identities.append(identity)
            }
            if let app = nsByPID[pid] {
                if app.activationPolicy != .prohibited, app.terminate() {
                    stopped.append(pid)
                    continue
                }
                if kill(pid, SIGTERM) == 0 || errno == ESRCH {
                    stopped.append(pid)
                }
            } else {
                if kill(pid, SIGTERM) == 0 || errno == ESRCH {
                    stopped.append(pid)
                }
            }
        }

        if seconds > 0, !identities.isEmpty {
            let myUID = getuid()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) {
                for identity in identities {
                    guard kill(identity.pid, 0) == 0 else { continue }
                    guard let info = bsdInfo(for: identity.pid),
                          info.pbi_uid == myUID,
                          info.pbi_start_tvsec == identity.startSec,
                          info.pbi_start_tvusec == identity.startUsec,
                          let execPath = executablePath(for: identity.pid),
                          execPath == identity.execPath else { continue }
                    _ = kill(identity.pid, SIGKILL)
                }
                if let onComplete {
                    Task { @MainActor in onComplete() }
                }
            }
        } else if let onComplete {
            Task { @MainActor in onComplete() }
        }

        return stopped
    }
}

/// Pure top-level layout for a native-background Dock item. Keep this aligned
/// with macOS Dock: recents → Options → Open → Stop Running in Background.
enum SpatialDockNativeBackgroundMenuLayout {
    enum Row: Equatable {
        case recent(String)
        case divider
        case options
        case open
        case stop
    }

    static func rows(recentNames: [String], includesOptions: Bool) -> [Row] {
        var rows: [Row] = []
        if !recentNames.isEmpty {
            rows += recentNames.map(Row.recent)
            rows.append(.divider)
        }
        if includesOptions {
            rows.append(.options)
            rows.append(.divider)
        }
        rows.append(.open)
        rows.append(.stop)
        return rows
    }
}
