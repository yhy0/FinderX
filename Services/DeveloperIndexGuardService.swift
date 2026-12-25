import AppKit
import CoreServices
import CryptoKit
import Darwin
import Foundation

// The scanner identifies *candidates*, not existing macOS Privacy entries. Apple exposes
// folder exclusions through System Settings; we never rewrite undocumented Spotlight stores.
struct DeveloperIndexCandidate: Equatable, Sendable {
    enum Kind: String, Sendable {
        case nodeDependencies, cargoTarget, pythonBytecode, pythonEnvironment, mavenTarget, gradleBuild
        var title: String {
            switch self {
            case .nodeDependencies: return L("Node.js 依赖", "Node.js dependencies")
            case .cargoTarget: return L("Rust 构建缓存", "Rust build cache")
            case .pythonBytecode: return L("Python 字节码缓存", "Python bytecode cache")
            case .pythonEnvironment: return L("Python 虚拟环境", "Python virtual environment")
            case .mavenTarget: return L("Maven 构建产物", "Maven build output")
            case .gradleBuild: return L("Gradle 构建产物", "Gradle build output")
            }
        }
    }
    let path: String
    let rootPath: String
    let kind: Kind
    let identity: DeveloperIndexIdentity
    let rootIdentity: DeveloperIndexIdentity
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    /// Recheck path, root, filesystem and bookmark identity before exposing it for drag.
    /// No stale path may silently become a different folder or resolve through a symlink.
    func validatedURL() -> URL? {
        let root = URL(fileURLWithPath: rootPath, isDirectory: true)
        guard DeveloperIndexGuardScanner.isDescendant(path, of: rootPath),
              DeveloperIndexGuardScanner.directoryIdentity(root) == rootIdentity,
              DeveloperIndexGuardScanner.directoryIdentity(url) == identity,
              url.resolvingSymlinksInPath().standardizedFileURL.path == path,
              root.resolvingSymlinksInPath().standardizedFileURL.path == rootPath else { return nil }
        return url
    }
}

struct DeveloperIndexIdentity: Codable, Hashable, Sendable {
    let device: Int64
    let inode: UInt64
    let birthSeconds: Int
    let birthNanoseconds: Int
    init(_ info: stat) {
        device = Int64(info.st_dev)
        inode = UInt64(info.st_ino)
        birthSeconds = info.st_birthtimespec.tv_sec
        birthNanoseconds = info.st_birthtimespec.tv_nsec
    }
}

/// A deliberate folder selection, not an automatic development root. Hidden
/// directories are allowed. Saving a candidate does not alter Spotlight.
struct DeveloperIndexCustomDirectory: Codable, Equatable, Sendable {
    static let maximumCount = 64
    let path: String
    let identity: DeveloperIndexIdentity

    init?(_ input: URL) {
        guard let url = Self.validDirectory(input),
              let identity = DeveloperIndexGuardScanner.directoryIdentity(url) else { return nil }
        path = url.path
        self.identity = identity
    }

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    func validatedURL() -> URL? {
        guard let current = Self.validDirectory(url), current.path == path,
              DeveloperIndexGuardScanner.directoryIdentity(current) == identity else { return nil }
        return current
    }

    /// Match the explicit folder identity, and never offer the whole home, volume,
    /// OS directories, network volume, symlink target or application package.
    /// Unlike the automatic scanner we do not reject leading dots or cache names.
    static func validDirectory(_ input: URL) -> URL? {
        guard input.isFileURL else { return nil }
        let url = input.standardizedFileURL
        let path = url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let protectedTrees = ["/System", "/Applications", "/Library", "/usr", "/bin", "/sbin", "/etc",
                              "/private/etc", "/private/var/db", "/var/db", "/dev", "/cores"]
        guard url.pathComponents.count >= 4, path != home, path != "/tmp", path != "/private/tmp",
              !protectedTrees.contains(where: { path == $0 || DeveloperIndexGuardScanner.isDescendant(path, of: $0) }),
              url.resolvingSymlinksInPath().standardizedFileURL.path == path,
              DeveloperIndexGuardScanner.directoryIdentity(url) != nil,
              let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .isPackageKey, .isVolumeKey, .isReadableKey]),
              values.volumeIsLocal == true, values.isVolume != true, values.isPackage != true, values.isReadable == true
        else { return nil }
        return url
    }

    /// Only an explicit add operation may refresh the saved identity. Merge a whole
    /// selection in a single settings transaction and do not duplicate paths.
    static func merging(_ urls: [URL], into existing: [Self]) -> (entries: [Self], accepted: Int) {
        var values = Array(existing.prefix(maximumCount))
        var accepted = 0
        for url in urls {
            guard let entry = Self(url) else { continue }
            if let index = values.firstIndex(where: { $0.path == entry.path }) {
                values[index] = entry
            } else {
                guard values.count < maximumCount else { continue }
                values.append(entry)
            }
            accepted += 1
        }
        return (values, accepted)
    }

}

struct DeveloperIndexScanResult: Sendable, Equatable {
    var candidates: [DeveloperIndexCandidate] = []
    var scannedEntries = 0
    var inaccessible = 0
    var truncated = false
}

enum DeveloperIndexGuardScanner {
    static let maximumRoots = 12
    static let maximumDepth = 6
    static let maximumEntries = 16_000
    static let maximumCandidates = 256
    // .git/.build/.next are skipped; verified .venv is the one hidden candidate exception.
    // Never recurse into deps, version archives, packages or generated output.
    private static let opaqueNames: Set<String> = [
        "node_modules", "target", "__pycache__", "build", "dist", "venv", ".venv", "Pods",
        "DerivedData", "coverage", "vendor", "Library", "Applications"
    ]
    private static let projectMarkers = [
        ".git", "package.json", "Cargo.toml", "pyproject.toml", "setup.py",
        "setup.cfg", "requirements.txt", "Pipfile", "go.mod", "Package.swift",
        "pom.xml", "build.gradle", "build.gradle.kts"
    ]
    private static let nodeMarkers = ["package.json", "package-lock.json", "pnpm-lock.yaml", "pnpm-workspace.yaml", "yarn.lock", "bun.lock", "bun.lockb"]
    private static let pythonMarkers = ["pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", "Pipfile", "uv.lock"]

    static func isDescendant(_ path: String, of root: String) -> Bool {
        path != root && path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    static func directoryIdentity(_ url: URL) -> DeveloperIndexIdentity? {
        guard let info = try? fileStatus(at: url), (info.st_mode & S_IFMT) == S_IFDIR else { return nil }
        return DeveloperIndexIdentity(info)
    }

    /// Guard against selecting top-level system paths, home itself, a volume root,
    /// remote mounts, app packages, or a generated artifact as a development root.
    static func validRoot(_ input: URL) -> URL? {
        guard input.isFileURL else { return nil }
        let url = input.standardizedFileURL
        let path = url.path
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        var ancestor = url
        // An environment named "env" may otherwise look like a nested project.
        // Ordinary source directories called env remain eligible.
        for component in url.pathComponents.reversed() {
            if component == "env", isPythonEnvironment(ancestor) { return nil }
            ancestor = ancestor.deletingLastPathComponent()
        }
        // A root selected through an alias is not a stable exclusion boundary.
        guard path == canonical.path, directoryIdentity(url) != nil,
              url.pathComponents.count >= 4,
              path != FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path,
              !url.pathComponents.contains(where: { $0.hasPrefix(".") || $0.hasSuffix(".noindex") || opaqueNames.contains($0) }),
              !url.lastPathComponent.hasSuffix(".noindex"),
              !path.hasPrefix("/System/"), !path.hasPrefix("/Applications/"),
              !path.hasPrefix("/Library/"), !path.hasPrefix("/usr/"),
              !path.hasPrefix("/bin/"), !path.hasPrefix("/sbin/"),
              !path.hasPrefix("/private/etc/"), !path.hasPrefix("/private/var/db/"),
              let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .isPackageKey, .isVolumeKey, .isReadableKey]),
              values.volumeIsLocal == true, values.isPackage != true, values.isVolume != true, values.isReadable == true
        else { return nil }
        return canonical
    }

    /// Only inspect a few ancestors for known project manifests. Never scan a home
    /// directory or enroll an entire Documents folder just because it was opened.
    static func discoverProject(near input: URL) -> URL? {
        var dir = input.standardizedFileURL
        for _ in 0..<5 {
            if let root = validRoot(dir), hasMarker(root, projectMarkers) { return root }
            let parent = dir.deletingLastPathComponent()
            if parent == dir { break }
            dir = parent
        }
        return nil
    }

    private static func hasMarker(_ parent: URL, _ markers: [String]) -> Bool {
        markers.contains { name in
            let url = parent.appendingPathComponent(name)
            guard let info = try? fileStatus(at: url) else { return false }
            let type = info.st_mode & S_IFMT
            return type == S_IFREG || (name == ".git" && type == S_IFDIR)
        }
    }

    private static func hasAncestorMarker(_ parent: URL, within root: URL, markers: [String]) -> Bool {
        var cursor = parent.standardizedFileURL
        // Check project/workspace roots, bounded to avoid frequent path traversal.
        for _ in 0..<7 {
            guard cursor.path == root.path || isDescendant(cursor.path, of: root.path) else { return false }
            if hasMarker(cursor, markers) { return true }
            if cursor.path == root.path { return false }
            cursor = cursor.deletingLastPathComponent().standardizedFileURL
        }
        return false
    }

    private static func hasDirectory(_ parent: URL, _ names: [String]) -> Bool {
        names.contains { directoryIdentity(parent.appendingPathComponent($0, isDirectory: true)) != nil }
    }

    private static func isPythonEnvironment(_ url: URL) -> Bool {
        hasMarker(url, ["pyvenv.cfg"]) && hasDirectory(url, ["bin"]) && hasDirectory(url, ["lib"])
    }

    private static func kind(of url: URL, root: URL) -> DeveloperIndexCandidate.Kind? {
        let parent = url.deletingLastPathComponent()
        switch url.lastPathComponent {
        case "node_modules":
            return hasAncestorMarker(parent, within: root, markers: nodeMarkers) ? .nodeDependencies : nil
        case "target":
            // Generic "target" is safe to recommend only for the Cargo project at this exact parent.
            if hasMarker(parent, ["Cargo.toml"]) { return .cargoTarget }
            if hasMarker(parent, ["pom.xml"]), hasDirectory(url, ["classes", "test-classes", "maven-status", "generated-sources"]) { return .mavenTarget }
            return nil
        case "build":
            return hasMarker(parent, ["build.gradle", "build.gradle.kts"]) &&
                hasDirectory(url, ["classes", "generated", "libs", "intermediates"]) ? .gradleBuild : nil
        case "venv", ".venv", "env":
            // pyvenv.cfg and the actual environment layout, rather than the generic name.
            return isPythonEnvironment(url) ? .pythonEnvironment : nil
        case "__pycache__":
            return hasAncestorMarker(parent, within: root, markers: pythonMarkers) ? .pythonBytecode : nil
        default:
            return nil
        }
    }

    static func scan(roots: [URL], limit: Int = maximumEntries,
                     candidateLimit: Int = maximumCandidates, durationLimit: TimeInterval = 3,
                     control: FileOperationCancellation? = nil) -> DeveloperIndexScanResult {
        var result = DeveloperIndexScanResult()
        let deadline = ProcessInfo.processInfo.systemUptime + max(0.05, durationLimit)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        var acceptedPaths = Set<String>()
        for input in roots.prefix(maximumRoots) {
            if control?.isCancelled == true { result.truncated = true; break }
            guard let root = validRoot(input), let rootIdentity = directoryIdentity(root) else {
                result.inaccessible += 1; continue
            }
            if acceptedPaths.contains(where: { root.path == $0 || isDescendant(root.path, of: $0) }) { continue }
            acceptedPaths.insert(root.path)
            guard let iterator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                    options: [.skipsPackageDescendants], errorHandler: { _, _ in
                        result.inaccessible += 1; return true
                    }) else { result.inaccessible += 1; continue }
            while let url = iterator.nextObject() as? URL {
                if control?.isCancelled == true || result.scannedEntries >= max(1, limit) ||
                    result.candidates.count >= max(1, candidateLimit) ||
                    ProcessInfo.processInfo.systemUptime >= deadline {
                    result.truncated = true
                    break
                }
                result.scannedEntries += 1
                guard let properties = try? url.resourceValues(forKeys: Set(keys)) else {
                    result.inaccessible += 1; iterator.skipDescendants(); continue
                }
                if properties.isSymbolicLink == true { iterator.skipDescendants(); continue }
                guard properties.isDirectory == true else { continue }
                let name = url.lastPathComponent
                if properties.isPackage == true || (name.hasPrefix(".") && name != ".venv") || name.hasSuffix(".noindex") {
                    iterator.skipDescendants(); continue
                }
                guard iterator.level <= maximumDepth, let identity = directoryIdentity(url),
                      identity.device == rootIdentity.device else {
                    iterator.skipDescendants(); continue
                }
                if let kind = kind(of: url, root: root) {
                    let path = url.standardizedFileURL.path
                    if isDescendant(path, of: root.path), url.resolvingSymlinksInPath().standardizedFileURL.path == path,
                       !result.candidates.contains(where: { $0.path == path }) {
                        result.candidates.append(.init(path: path, rootPath: root.path,
                                                       kind: kind, identity: identity, rootIdentity: rootIdentity))
                    }
                    iterator.skipDescendants()
                } else if opaqueNames.contains(name) || iterator.level >= maximumDepth {
                    iterator.skipDescendants()
                }
            }
            if result.truncated { break }
        }
        result.candidates.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return result
    }
}

/// Native directory-event stream, scoped to selected or session-discovered
/// project roots. It never watches the home directory or a volume root.
final class DeveloperIndexRootWatcher {
    private var stream: FSEventStreamRef?
    private let handler: ([String]) -> Void
    var isActive: Bool { stream != nil }
    init(paths: [String], handler: @escaping ([String]) -> Void) {
        self.handler = handler
        guard !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, context, _, paths, _, _ in
            guard let context else { return }
            let owner = Unmanaged<DeveloperIndexRootWatcher>.fromOpaque(context).takeUnretainedValue()
            let strings = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            owner.handler(strings)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, paths as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 4, flags) else { return }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        if !FSEventStreamStart(stream) { stop() }
    }
    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
    deinit { stop() }
}

/// Remember candidate paths, not directory inodes. Package managers frequently
/// recreate the same dependency directory; that is not a new discovery. Keep a
/// bounded local history of fingerprints (no extra path inventory).
enum DeveloperIndexReminderPolicy {
    static let maximumHistory = 1024

    static func fingerprint(_ candidate: DeveloperIndexCandidate) -> String {
        let hex = Array("0123456789abcdef".utf8)
        let digest = SHA256.hash(data: Data((candidate.kind.rawValue + "\u{0}" + candidate.path).utf8))
        return String(decoding: digest.flatMap { [hex[Int($0 >> 4)], hex[Int($0 & 15)]] }, as: UTF8.self)
    }

    static func normalizedHistory(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return Array(values.suffix(maximumHistory).reversed().filter {
            $0.utf8.count == 64 && $0.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
                && seen.insert($0).inserted
        }.reversed())
    }

    static func unseen(_ candidates: [DeveloperIndexCandidate], roots: Set<String>,
                       customPaths: Set<String>, history: [String]) -> [String] {
        var seen = Set(history)
        return candidates.compactMap { candidate in
            guard roots.contains(candidate.rootPath), !customPaths.contains(candidate.path) else { return nil }
            let key = fingerprint(candidate)
            return seen.insert(key).inserted ? key : nil
        }
    }
}

@MainActor
final class DeveloperIndexGuardService {
    static let shared = DeveloperIndexGuardService()
    static let didChange = Notification.Name("FinderX.DeveloperIndexGuard.didChange")

    enum ManagerState: Equatable { case closed, automatic, other }
    private let settings: AppSettings
    private let isForeground: @MainActor () -> Bool
    private let deliverReminder: @MainActor (Int) -> Bool
    private var managerState: ManagerState = .closed
    private var sessionActive = true
    private var pendingReminderKeys: [String] = []

    init(settings: AppSettings = .shared,
         isForeground: @escaping @MainActor () -> Bool = { NSApp?.isActive == true && !ScreenSecurityService.querySessionScreenIsLocked() },
         deliverReminder: @escaping @MainActor (Int) -> Bool = { count in
             guard !TransferWindowController.hasActiveTransfers else { return false }
             return DynamicIslandHUD.shared.tryShowPassiveStatus(
                 symbol: "magnifyingglass.circle.fill",
                 title: L("发现 \(count) 个开发缓存候选", "\(count) development cache candidates"),
                 detail: L("前往开发者索引优化", "Review Index Guard"),
                 accentColor: .controlAccentColor,
                 duration: 3.0
             )
         }) {
        self.settings = settings
        self.isForeground = isForeground
        self.deliverReminder = deliverReminder
    }

    private(set) var result = DeveloperIndexScanResult()
    private(set) var isScanning = false
    private(set) var knownRoots: [String] = []
    private var discoveredRoots: [String] = []
    private var recentVisits: [String: TimeInterval] = [:]
    private var pendingVisitedPaths: [String] = []
    private var watcher: DeveloperIndexRootWatcher?
    private(set) var monitoredRoots: [String] = []
    private var watcherIdentities: [String: DeveloperIndexIdentity] = [:]
    private var watcherPaths: [String] { monitoredRoots }
    private var pendingScan: DispatchWorkItem?
    private var pendingScanID = UUID()
    private var scanTask: Task<Void, Never>?
    private var control: FileOperationCancellation?
    private var generation = 0
    private var visitTask: Task<Void, Never>?
    private var visitGeneration = 0
    private var lastScanStart: TimeInterval = 0
    private var running = false
    private let eventMinInterval: TimeInterval = 60

    var enabled: Bool { settings.developerIndexGuardEnabled }

    /// Default ON means the discovery engine is enabled. It does not modify
    /// system Privacy or silently enroll broad locations.
    func syncRunningState() {
        guard enabled else { stop(); return }
        running = true
        refreshRoots()
        if !knownRoots.isEmpty { scheduleScan(force: false, delay: 1) }
        notify()
    }

    func stop() {
        running = false
        generation += 1; visitGeneration += 1
        pendingScan?.cancel(); pendingScan = nil; pendingScanID = UUID()
        visitTask?.cancel(); visitTask = nil
        scanTask?.cancel(); scanTask = nil
        control?.cancel(); control = nil
        watcher?.stop(); watcher = nil; monitoredRoots = []; watcherIdentities = [:]
        recentVisits.removeAll(); pendingVisitedPaths.removeAll(); discoveredRoots.removeAll()
        knownRoots = []; result = .init(); isScanning = false; lastScanStart = 0
        pendingReminderKeys.removeAll()
        notify()
    }

    func addRoot(_ url: URL) -> Bool {
        // Revalidate synchronously at explicit user action (single directory only).
        guard let root = DeveloperIndexGuardScanner.validRoot(url) else { return false }
        var paths = settings.developerIndexGuardRoots
        if paths.contains(root.path) { return true }
        guard paths.count < DeveloperIndexGuardScanner.maximumRoots else { return false }
        paths.append(root.path)
        settings.developerIndexGuardRoots = paths
        if enabled { refreshRoots(); scheduleScan(force: true, delay: 0) }
        return true
    }

    func removeRoot(_ path: String) {
        settings.developerIndexGuardRoots =
            settings.developerIndexGuardRoots.filter { $0 != path }
        discoveredRoots.removeAll { $0 == path }
        recentVisits.removeAll()
        refreshRoots()
        result.candidates.removeAll { $0.rootPath == path }
        notify()
        refreshDiscoveryReminder()
        if enabled { scheduleScan(force: true, delay: 0) }
    }

    var customDirectories: [DeveloperIndexCustomDirectory] {
        settings.developerIndexGuardCustomDirectories
    }

    /// Adding the same explicitly selected path confirms its newest identity;
    /// never silently refresh a stale entry on launch or during a scan.
    @discardableResult
    func addCustomDirectories(_ urls: [URL]) -> Int {
        let merged = DeveloperIndexCustomDirectory.merging(urls, into: customDirectories)
        settings.developerIndexGuardCustomDirectories = merged.entries
        notify()
        refreshDiscoveryReminder()
        return merged.accepted
    }

    func removeCustomDirectories(_ paths: Set<String>) {
        guard !paths.isEmpty else { return }
        settings.developerIndexGuardCustomDirectories = customDirectories.filter { !paths.contains($0.path) }
        notify()
        refreshDiscoveryReminder()
    }

    /// Fired solely when navigating FinderX, not on global filesystem changes.
    /// Do a cheap manifest lookup off-main; do not persist an automatically discovered root.
    func noteVisitedDirectory(_ url: URL) {
        guard enabled, url.isFileURL else { return }
        if !running { syncRunningState() }
        let path = url.standardizedFileURL.path
        guard !knownRoots.contains(where: { $0 == path || DeveloperIndexGuardScanner.isDescendant(path, of: $0) }) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = recentVisits[path], now - last < 120 { return }
        if recentVisits.count >= 64 { recentVisits = recentVisits.filter { now - $0.value < 120 }; if recentVisits.count >= 64 { recentVisits.removeAll() } }
        guard pendingVisitedPaths.count < 12 else { return }
        recentVisits[path] = now
        pendingVisitedPaths.append(path)
        scheduleVisitedProjects()
    }

    private func scheduleVisitedProjects() {
        guard running, enabled, visitTask == nil, !pendingVisitedPaths.isEmpty else { return }
        let expected = visitGeneration
        visitTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard let self, self.running, self.enabled, self.visitGeneration == expected, !Task.isCancelled else { return }
            let batch = self.pendingVisitedPaths
            self.pendingVisitedPaths.removeAll()
            let projects = await Task.detached(priority: .utility) {
                batch.compactMap { DeveloperIndexGuardScanner.discoverProject(near: URL(fileURLWithPath: $0, isDirectory: true))?.path }
            }.value
            guard self.running, self.enabled, self.visitGeneration == expected, !Task.isCancelled else { return }
            var changed = false
            for path in projects where !self.discoveredRoots.contains(path) && !self.knownRoots.contains(path) {
                self.discoveredRoots.append(path); changed = true
            }
            if self.discoveredRoots.count > 6 { self.discoveredRoots = Array(self.discoveredRoots.suffix(6)) }
            self.visitTask = nil
            if changed { self.refreshRoots(); self.scheduleScan(force: false, delay: 1) }
            self.scheduleVisitedProjects()
        }
    }

    func scanNow() {
        guard enabled else { return }
        if !running { syncRunningState() }
        refreshRoots(); scheduleScan(force: true, delay: 0)
    }

    private func refreshRoots() {
        let persisted = settings.developerIndexGuardRoots
        let all = persisted + discoveredRoots
        var unique: [String] = []
        for path in all where !unique.contains(path) {
            if unique.count >= DeveloperIndexGuardScanner.maximumRoots { break }
            unique.append(path)
        }
        if knownRoots != unique {
            pendingReminderKeys.removeAll()
            generation += 1
            scanTask?.cancel(); scanTask = nil
            control?.cancel(); control = nil
            isScanning = false
        }
        knownRoots = unique
        // Persist only explicitly selected roots. Recognized projects opened in
        // FinderX also get bounded, in-session monitoring by default.
        var watch: [String] = []
        var identities: [String: DeveloperIndexIdentity] = [:]
        let eligible = unique.compactMap { DeveloperIndexGuardScanner.validRoot(URL(fileURLWithPath: $0)) }
            .sorted { $0.path.count < $1.path.count }
        for url in eligible {
            guard !watch.contains(where: { url.path == $0 || DeveloperIndexGuardScanner.isDescendant(url.path, of: $0) }),
                  let identity = DeveloperIndexGuardScanner.directoryIdentity(url) else { continue }
            watch.append(url.path); identities[url.path] = identity
        }
        if watch != monitoredRoots || identities != watcherIdentities {
            watcher?.stop(); watcher = nil; monitoredRoots = []; watcherIdentities = [:]
            if !watch.isEmpty {
                let next = DeveloperIndexRootWatcher(paths: watch) { [weak self] paths in
                    Task { @MainActor in self?.handleEvents(paths) }
                }
                if next.isActive { watcher = next; monitoredRoots = watch; watcherIdentities = identities }
            }
        }
    }

    private func handleEvents(_ paths: [String]) {
        guard running, enabled, !knownRoots.isEmpty, pendingScan == nil else { return }
        // Directory events are coalesced, but a very large event batch must not
        // produce O(paths × caches) work on the main queue.
        if paths.count > 128 {
            scheduleScan(force: false, delay: 6)
            return
        }
        let candidatePaths = result.candidates.map(\.path)
        let relevant = paths.contains { raw in
            let path = URL(fileURLWithPath: raw).standardizedFileURL.path
            guard let root = watcherPaths.first(where: { $0 == path || DeveloperIndexGuardScanner.isDescendant(path, of: $0) }) else { return false }
            if candidatePaths.contains(where: { DeveloperIndexGuardScanner.isDescendant(path, of: $0) }) { return false }
            let suffix = String(path.dropFirst(root.count))
            if suffix.split(separator: "/").contains(where: { ($0.hasPrefix(".") && $0 != ".venv") || $0.hasSuffix(".noindex") }) { return false }
            return true
        }
        if relevant {
            // A watched root may have been replaced; rebuild stream if its identity changed.
            refreshRoots()
            scheduleScan(force: false, delay: 6)
        }
    }

    private func scheduleScan(force: Bool, delay: TimeInterval) {
        guard running, enabled else { return }
        if knownRoots.isEmpty { result = .init(); pendingReminderKeys.removeAll(); notify(); return }
        // A stream of writes must not keep postponing the scheduled scan forever.
        if pendingScan != nil, !force { return }
        pendingScan?.cancel()
        let now = ProcessInfo.processInfo.systemUptime
        let remaining = force ? 0 : max(0, eventMinInterval - (now - lastScanStart))
        let id = UUID(); pendingScanID = id
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.pendingScanID == id else { return }
                self.beginScan()
            }
        }
        pendingScan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(delay, remaining), execute: work)
    }

    private func beginScan() {
        pendingScan = nil
        guard running, enabled, !knownRoots.isEmpty else { return }
        refreshRoots()
        // Cancellation and generation ensure stale work cannot replace a newer scan.
        generation += 1; let expected = generation
        scanTask?.cancel(); control?.cancel()
        let cancellation = FileOperationCancellation(); control = cancellation
        let roots = knownRoots.map { URL(fileURLWithPath: $0, isDirectory: true) }
        isScanning = true; lastScanStart = ProcessInfo.processInfo.systemUptime
        notify()
        scanTask = Task { [weak self] in
            let next = await Task.detached(priority: .utility) {
                DeveloperIndexGuardScanner.scan(roots: roots, control: cancellation)
            }.value
            guard let self, self.running, self.enabled, self.generation == expected,
                  !cancellation.isCancelled else { return }
            self.result = next; self.isScanning = false
            self.scanTask = nil; self.control = nil
            self.notify()
            self.refreshDiscoveryReminder()
        }
    }

    /// Called on accepted scan results or explicit management/settings changes.
    /// Never runs Spotlight queries or enumerates files to produce a reminder.
    func refreshDiscoveryReminder() {
        guard running, enabled else { pendingReminderKeys.removeAll(); return }
        pendingReminderKeys = DeveloperIndexReminderPolicy.unseen(
            result.candidates, roots: Set(knownRoots), customPaths: Set(customDirectories.map(\.path)),
            history: settings.developerIndexGuardReminderHistory
        )
        flushDiscoveryReminder()
    }

    func setManagerState(_ state: ManagerState) {
        managerState = state
        refreshDiscoveryReminder()
    }

    func setReminderSessionActive(_ active: Bool) {
        sessionActive = active
        if active { flushDiscoveryReminder() }
    }

    /// A busy HUD, ongoing transfer, hidden app or locked session postpones a
    /// single coalesced batch. Retry only on existing idle/activation events.
    /// The automatic list itself is acknowledgement when visibly reviewed.
    func flushDiscoveryReminder() {
        guard running, enabled, !pendingReminderKeys.isEmpty, sessionActive, isForeground() else { return }
        if managerState == .automatic {
            acknowledgeDiscoveryReminder()
            return
        }
        guard managerState == .closed, settings.developerIndexGuardNotificationsEnabled,
              settings.dynamicIslandHUDEnabled, deliverReminder(pendingReminderKeys.count) else { return }
        acknowledgeDiscoveryReminder()
    }

    private func acknowledgeDiscoveryReminder() {
        settings.developerIndexGuardReminderHistory = DeveloperIndexReminderPolicy.normalizedHistory(
            settings.developerIndexGuardReminderHistory + pendingReminderKeys
        )
        pendingReminderKeys.removeAll()
    }

    private func notify() { NotificationCenter.default.post(name: Self.didChange, object: self) }
}
