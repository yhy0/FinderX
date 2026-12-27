import AppKit
import ApplicationServices

/// The public AX interface to macOS's own Dock. The two runtime attributes
/// are observed on AXApplicationDockItem, not on Notification Center, so
/// no message contents, notification history, or estimated unread counts.
struct SpatialDockNativeTileRecord: Equatable, Sendable {
    let path: String
    let bundleID: String?
    let badge: String?
    let isRunning: Bool?
}

struct SpatialDockNativeTileSnapshot: Equatable, Sendable {
    let records: [SpatialDockNativeTileRecord]
    private let byPath: [String:[SpatialDockNativeTileRecord]]
    private let byBundle: [String:[SpatialDockNativeTileRecord]]
    static let empty = Self(records: [])

    init(records: [SpatialDockNativeTileRecord]) {
        self.records = records
        byPath = Dictionary(grouping: records, by: { Self.pathKey($0.path) })
        byBundle = Dictionary(grouping: records.filter { $0.bundleID != nil }, by: { $0.bundleID!.lowercased() })
    }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.records == rhs.records }

    static func pathKey(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }
    func record(path: String?, bundleID: String?) -> SpatialDockNativeTileRecord? {
        let matches: [SpatialDockNativeTileRecord]
        if let path, !path.isEmpty {
            // Exact installed path is authoritative; do not steal another
            // copy's badge merely because its bundle identifier is shared.
            let key = Self.pathKey(path)
            matches = byPath[key] ?? []
        } else if let bundleID, !bundleID.isEmpty {
            matches = byBundle[bundleID.lowercased()] ?? []
        } else { return nil }
        guard let first = matches.first,
              matches.allSatisfy({ $0 == first }) else { return nil }
        return first
    }
}

enum SpatialDockNativeTileSample: Equatable, Sendable {
    case snapshot(SpatialDockNativeTileSnapshot)
    case partial(SpatialDockNativeTileSnapshot, failedPaths: Set<String>, hasUnidentifiedFailure: Bool)
    case denied
    case unavailable
}

/// The live Dock read and synthetic fixtures use the same classification. A
/// missing subrole/URL is missing identity evidence, not proof of removal.
/// Only a positively identified non-app dock item can be ignored.
struct SpatialDockNativeTileScan {
    private static let nonApplicationSubroles: Set<String> = [
        "AXDocumentDockItem", "AXFolderDockItem", "AXMinimizedWindowDockItem",
        "AXURLDockItem", "AXDockExtraDockItem", "AXTrashDockItem", "AXSeparatorDockItem"
    ]
    private(set) var records: [SpatialDockNativeTileRecord] = []
    private(set) var failedPaths: Set<String> = []
    private(set) var hasUnidentifiedFailure = false

    mutating func markUnidentifiedFailure() {
        hasUnidentifiedFailure = true
    }

    mutating func append(_ values: [AnyObject]?, bundleIdentifier: (URL) -> String?) {
        guard let values, values.count == 4,
              let subrole = values[0] as? String else {
            markUnidentifiedFailure()
            return
        }
        if Self.nonApplicationSubroles.contains(subrole) { return }
        guard subrole == "AXApplicationDockItem",
              let url = values[1] as? URL, url.isFileURL, !url.path.isEmpty else {
            // Even an ordinary AX noValue/attributeUnsupported response can
            // hide an application tile's identity during a transient read.
            markUnidentifiedFailure()
            return
        }
        let path = SpatialDockNativeTileSnapshot.pathKey(url.path)
        let badge: String?
        if let value = values[2] as? String {
            badge = SpatialDockBadgePolicy.normalized(value)
        } else if Self.isOrdinaryMissingValue(values[2]) {
            badge = nil
        } else {
            failedPaths.insert(path)
            return
        }
        let running: Bool?
        if let value = values[3] as? NSNumber { running = value.boolValue }
        else if Self.isOrdinaryMissingValue(values[3]) { running = nil }
        else {
            failedPaths.insert(path)
            return
        }
        records.append(.init(path: path, bundleID: bundleIdentifier(url), badge: badge, isRunning: running))
    }

    func finish() -> SpatialDockNativeTileSample {
        let snap = SpatialDockNativeTileSnapshot(records: records.sorted(by: Self.ordered))
        if hasUnidentifiedFailure || !failedPaths.isEmpty {
            // A partial scan with no successful app records can still prove
            // that unrelated paths were removed (if every failure is known).
            return .partial(snap, failedPaths: failedPaths, hasUnidentifiedFailure: hasUnidentifiedFailure)
        }
        return .snapshot(snap)
    }

    static func ordered(_ lhs: SpatialDockNativeTileRecord, _ rhs: SpatialDockNativeTileRecord) -> Bool {
        func runKey(_ running: Bool?) -> Int { running.map { $0 ? 2 : 1 } ?? 0 }
        return (lhs.path, lhs.bundleID ?? "", lhs.badge ?? "", runKey(lhs.isRunning)) <
               (rhs.path, rhs.bundleID ?? "", rhs.badge ?? "", runKey(rhs.isRunning))
    }

    private static func isOrdinaryMissingValue(_ value: AnyObject) -> Bool {
        if value is NSNull { return true }
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .axError else { return false }
        var error = AXError.success
        guard AXValueGetValue(axValue, .axError, &error) else { return false }
        return error == .noValue || error == .attributeUnsupported
    }
}

/// Per-application retention state: a single failing AX tile retains only that
/// application's last verified record for a bounded window, without stalling
/// updates or clearing badges for healthy applications.
struct SpatialDockNativeTileRetentionState: Equatable, Sendable {
    static let validityWindow: TimeInterval = 2.5

    struct Entry: Equatable, Sendable {
        let records: [SpatialDockNativeTileRecord]
        var lastSuccess: TimeInterval
    }

    private(set) var entries: [String: Entry] = [:]

    mutating func reset() {
        entries.removeAll()
    }

    mutating func resolve(_ result: SpatialDockNativeTileSample, now: TimeInterval) -> SpatialDockNativeTileSnapshot? {
        switch result {
        case .denied:
            entries.removeAll()
            return .empty

        case .snapshot(let complete):
            let grouped = Dictionary(grouping: complete.records, by: { SpatialDockNativeTileSnapshot.pathKey($0.path) })
            entries = grouped.mapValues { Entry(records: $0, lastSuccess: now) }
            return complete

        case .unavailable:
            guard !entries.isEmpty else { return .empty }
            let beforeCount = entries.count
            entries = entries.filter { now - $0.value.lastSuccess < Self.validityWindow }
            if entries.isEmpty { return .empty }
            if entries.count == beforeCount { return nil }
            return makeSnapshot()

        case .partial(let partial, let failedPaths, let hasUnidentifiedFailure):
            let grouped = Dictionary(grouping: partial.records, by: { SpatialDockNativeTileSnapshot.pathKey($0.path) })
            var next: [String: Entry] = [:]
            for (path, recs) in grouped where !failedPaths.contains(path) {
                // Multiple Dock tiles can refer to the same installed path.
                // If one failed, the remaining tile cannot prove the path's
                // formerly ambiguous records have converged. Retain that
                // path's previous complete evidence only until its TTL.
                next[path] = Entry(records: recs, lastSuccess: now)
            }
            for (path, existing) in entries where next[path] == nil {
                let maybeAffected = hasUnidentifiedFailure || failedPaths.contains(path)
                if maybeAffected, now - existing.lastSuccess < Self.validityWindow {
                    next[path] = existing
                }
            }
            entries = next
            return makeSnapshot()
        }
    }

    private func makeSnapshot() -> SpatialDockNativeTileSnapshot {
        let all = entries.values.flatMap(\.records).sorted(by: SpatialDockNativeTileScan.ordered)
        return SpatialDockNativeTileSnapshot(records: all)
    }
}

final class SpatialDockNativeTileReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.FinderX.spatialDock.nativeTileReader", qos: .utility)
    private var bundleCache: [String: String?] = [:]

    func sample(completion: @escaping @Sendable (SpatialDockNativeTileSample) -> Void) {
        queue.async { [self] in
            let value = autoreleasepool { readNow() }
            completion(value)
        }
    }

    // Serialized by the reader's worker. Test fixtures call the same path.
    private func readNow() -> SpatialDockNativeTileSample {
        guard AXIsProcessTrusted() else {
            bundleCache.removeAll()
            return .denied
        }
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              !dock.isTerminated else { return .unavailable }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        let started = ProcessInfo.processInfo.systemUptime
        func withinBudget() -> Bool { ProcessInfo.processInfo.systemUptime-started < 0.35 }
        func children(_ element: AXUIElement) -> [AXUIElement]? {
            AXUIElementSetMessagingTimeout(element, 0.08)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
                  let children = value as? [AXUIElement], children.count <= 512 else { return nil }
            return children
        }
        guard let lists = children(root), !lists.isEmpty else { return .unavailable }
        var scan = SpatialDockNativeTileScan()
        let names = ["AXSubrole", "AXURL", "AXStatusLabel", "AXIsApplicationRunning"] as CFArray
        for list in lists {
            guard withinBudget() else {
                scan.markUnidentifiedFailure()
                break
            }
            guard let elements = children(list) else {
                scan.markUnidentifiedFailure()
                continue
            }
            for element in elements {
                guard withinBudget() else {
                    scan.markUnidentifiedFailure()
                    break
                }
                AXUIElementSetMessagingTimeout(element, 0.08)
                var result: CFArray?
                let status = AXUIElementCopyMultipleAttributeValues(element, names, [], &result)
                scan.append(status == .success ? result as? [AnyObject] : nil) { url in
                    let path = SpatialDockNativeTileSnapshot.pathKey(url.path)
                    if let cached = bundleCache[path] { return cached }
                    let bundleID = Bundle(url: url)?.bundleIdentifier
                    bundleCache[path] = .some(bundleID)
                    return bundleID
                }
            }
        }
        // This is only an optimization, not badge retention. Prune even on
        // partial reads so a persistent unidentified tile cannot grow the
        // cache indefinitely as other applications come and go.
        let observedPaths = Set(scan.records.map(\.path)).union(scan.failedPaths)
        bundleCache = bundleCache.filter { observedPaths.contains($0.key) }
        return scan.finish()
    }

}

enum SpatialDockBadgePolicy {
    static func normalized(_ raw: String) -> String? {
        // Preserve the native value (including 0, 99+, a dot or arbitrary
        // short status); discard control characters and cap untrusted length.
        let value = String(raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : String(value.prefix(64))
    }

    static func display(_ badge: String) -> String {
        badge.count > 4 ? String(badge.prefix(3)) + "…" : badge
    }

    static func project(_ items: [SpatialDockRailItem], applications: [SpatialDockAppDescriptor],
                        snapshot: SpatialDockNativeTileSnapshot) -> [SpatialDockRailItem] {
        let apps = Dictionary(applications.map { ($0.pid, $0) }, uniquingKeysWith: { _, new in new })
        return items.map { item in
            var item = item
            let app = (item.group?.pid ?? item.unifiedPIDs.first ?? item.attentionOnlyPID).flatMap { apps[$0] }
            // A bound group identifies its actual installed path. This also
            // handles a relocated single app without matching an unrelated pin.
            let pin = item.pin.flatMap { $0.kind == .application ? $0 : nil }
                ?? item.pinCandidate.flatMap { $0.kind == .application ? $0 : nil }
            if item.pin?.kind == .folder || item.pin?.kind == .file || item.id == .trash {
                item.notificationBadge = nil
            } else {
                item.notificationBadge = snapshot.record(path: app?.path ?? pin?.path,
                    bundleID: app?.bundleID ?? pin?.bundleID)?.badge
            }
            return item
        }
    }
}
