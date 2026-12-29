import Foundation

/// Stateful coordinator for directory space scans, live tree caching, and post-trash updates.
@MainActor
final class PaneSpaceAnalysis {
    private(set) var report: DirectorySpaceReport?
    private(set) var progress: DirectorySpaceScanner.Progress?
    private(set) var stale = false
    private(set) var lastTrashFeedback: String?
    private(set) var scanRoot: URL?
    private var cachedTree: SpaceSubtreeIndex?
    private var operation: FileOperationCancellation?
    private var duplicateControl: FileOperationCancellation?
    private let includesDuplicates: Bool
    let duplicatePolicy: DuplicateSpacePolicy
    private(set) var duplicateReport: DuplicateSpaceReport?
    private(set) var duplicateProgress: DuplicateSpaceProgress?
    private(set) var duplicateStale = false
    private(set) var duplicateScanCount = 0
    private var duplicateViewCache: (directory: URL, revision: Int, report: DuplicateSpaceReport)?
    var isVerifyingDuplicates: Bool { duplicateControl != nil }
    var viewedDuplicateReport: DuplicateSpaceReport? {
        guard let duplicateReport, let directory else { return nil }
        if directory == scanRoot { return duplicateReport }
        if let cached = duplicateViewCache, cached.directory == directory, cached.revision == reportRevision { return cached.report }
        let projected = duplicateReport.restricting(to: directory)
        duplicateViewCache = (directory, reportRevision, projected)
        return projected
    }
    private var directory: URL?
    private var cachedReportControl: FileOperationCancellation?
    private var pendingCachedRefresh = false
    private static let reportQueue = DispatchQueue(label: "FinderX.cached-space-report", qos: .userInitiated, attributes: .concurrent)
    var isLoadingCachedReport: Bool { cachedReportControl != nil }
    private(set) var reportRevision = 0

    private func replaceReport(_ value: DirectorySpaceReport?) {
        report = value
        reportRevision &+= 1
    }

    #if DEBUG
    /// Exercise the actual open -> cached materialization -> scoped scan
    /// path with an exhausted index and an independently in-flight
    /// duplicate token, without making a large synthetic disk tree.
    func installCachedTreeFixture(_ tree: SpaceSubtreeIndex, root: URL, duplicateInFlight: Bool) {
        let std = root.standardizedFileURL
        cachedTree = tree
        directory = std
        scanRoot = std
        replaceReport(tree.report(for: std))
        if duplicateInFlight {
            duplicateControl = FileOperationCancellation()
        }
    }
    #endif

    private func cancelCachedReport() {
        cachedReportControl?.cancel()
        cachedReportControl = nil
        pendingCachedRefresh = false
    }

    /// The compact tree is thread-safe, but materializing a folder report enumerates its
    /// direct files and captures identity. Keep that I/O away from the main actor.
    private func requestCachedReport(tree: SpaceSubtreeIndex, target: URL, captureIdentity: Bool, replacePending: Bool = false, fallback: DirectorySpaceReport? = nil) {
        if cachedReportControl != nil && !replacePending { pendingCachedRefresh = true; return }
        cancelCachedReport()
        let control = FileOperationCancellation()
        cachedReportControl = control
        Self.reportQueue.async { [weak self] in
            let loaded = tree.report(for: target, captureIdentity: captureIdentity, control: control)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.cachedReportControl === control, self.directory == target, !control.isCancelled else { return }
                self.cachedReportControl = nil
                let refresh = self.pendingCachedRefresh
                self.pendingCachedRefresh = false
                if let loaded { self.replaceReport(loaded) }
                else if let fallback, fallback.root == target { self.replaceReport(fallback) }
                else if self.operation == nil {
                    // The directory index may know aggregate bytes but not
                    // its immediate children (node/depth/package budget).
                    // Duplicate verification is separate: do not let it
                    // suppress the existing on-demand scoped scan fallback.
                    self.scan(target); return
                }
                self.onChange?()
                if refresh, let latest = self.cachedTree, self.isScanning {
                    self.requestCachedReport(tree: latest, target: target, captureIdentity: false)
                }
            }
        }
    }
    var onChange: (() -> Void)?

    private nonisolated(unsafe) var memoryReclaimObserver: NSObjectProtocol?

    var isScanning: Bool { operation != nil || duplicateControl != nil }

    init(includesDuplicates: Bool = false, duplicatePolicy: DuplicateSpacePolicy = .init()) {
        self.includesDuplicates = includesDuplicates
        self.duplicatePolicy = duplicatePolicy
        memoryReclaimObserver = NotificationCenter.default.addObserver(
            forName: .finderXReclaimTransientMemory,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reclaimTransientCache()
            }
        }
    }

    deinit {
        operation?.cancel()
        duplicateControl?.cancel()
        cachedReportControl?.cancel()
        if let observer = memoryReclaimObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func reclaimTransientCache() {
        guard !isScanning && !isLoadingCachedReport else { return }
        cachedTree = nil
        report?.treeIndex = nil
    }

    func open(_ directory: URL, forceRescan: Bool = false) {
        let target = directory.standardizedFileURL
        if !forceRescan, let tree = cachedTree, tree.contains(target) {
            if self.directory == target && !stale && (report != nil || isLoadingCachedReport) { return }
            self.directory = target
            self.lastTrashFeedback = nil
            var pending = DirectorySpaceReport(root: target)
            pending.state = .partial
            pending.treeIndex = tree
            replaceReport(pending)
            requestCachedReport(tree: tree, target: target, captureIdentity: true, replacePending: true)
            onChange?()
            return
        }
        if forceRescan {
            scan(target)
            return
        }
        // Do NOT auto-start a heavy directory scan on open or folder switch; wait for user to click "Start Analysis".
        if self.directory != target {
            cancelCachedReport()
            if isScanning {
                stop()
            }
            self.directory = target
            self.scanRoot = nil
            clearDuplicateState()
            replaceReport(nil)
            self.cachedTree = nil
            self.stale = false
            self.lastTrashFeedback = nil
            onChange?()
        }
    }

    func scan(_ directory: URL) {
        operation?.cancel()
        clearDuplicateState()
        cancelCachedReport()
        let directory = directory.standardizedFileURL
        self.directory = directory
        self.scanRoot = directory
        let control = FileOperationCancellation()
        operation = control
        replaceReport(nil)
        cachedTree = nil
        stale = false
        lastTrashFeedback = nil
        progress = .init(files: 0, bytes: 0)
        onChange?()
        let sizeSeedRevision = FolderSizeCalculator.shared.seedRevision()
        DirectorySpaceScanner.start(in: directory, control: control, progress: { [weak self] update in
            guard let self, self.operation === control else { return }
            self.progress = update
            if let tree = update.liveTree {
                self.cachedTree = tree
            }
            if let viewed = self.directory, let tree = self.cachedTree {
                // Only rebuild full viewed-folder report when a snapshot tick arrives or report isn't populated yet
                if update.snapshot != nil || self.report == nil {
                    if viewed == self.scanRoot, let snapshot = update.snapshot {
                        self.cancelCachedReport()
                        self.replaceReport(snapshot)
                    } else {
                        self.requestCachedReport(tree: tree, target: viewed, captureIdentity: false)
                    }
                }
            } else if let snapshot = update.snapshot {
                self.replaceReport(snapshot)
            }
            self.onChange?()
        }, completion: { [weak self] report in
            guard let self, self.operation === control else { return }
            self.operation = nil
            self.progress = nil
            if self.includesDuplicates, !control.isCancelled, !self.duplicateStale { self.startDuplicateVerification(directory) }
            if let tree = report.treeIndex {
                self.cachedTree = tree
            }
            if let viewed = self.directory, let tree = self.cachedTree {
                self.requestCachedReport(tree: tree, target: viewed, captureIdentity: true, replacePending: true, fallback: report)
            } else {
                self.replaceReport(report)
            }
            // Only the final walk's explicit logical-size seeds can warm
            // list measurements; allocated-space totals remain for analysis.
            if !self.stale { FolderSizeCalculator.shared.seedCache(from: report, ifUnchangedSince: sizeSeedRevision) }
            self.onChange?()
        })
    }

    private func clearDuplicateState() {
        duplicateControl?.cancel()
        duplicateControl = nil
        duplicateReport = nil
        duplicateViewCache = nil
        duplicateProgress = nil
        duplicateStale = false
    }

    private func startDuplicateVerification(_ target: URL) {
        let token = FileOperationCancellation()
        duplicateControl = token
        duplicateScanCount += 1
        duplicateProgress = .init(phase: .discovering, visited: 0, verified: 0, bytesRead: 0)
        let policy = duplicatePolicy
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let value = HeavyScanCoordinator.shared.run(name: "SpaceDuplicates", control: token) {
                DuplicateSpaceScanner.scan(target, policy: policy, control: token) { progress in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.duplicateControl === token else { return }
                        self.duplicateProgress = progress
                        self.onChange?()
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.duplicateControl === token else { return }
                self.duplicateControl = nil
                self.duplicateProgress = nil
                self.duplicateReport = value
                self.reportRevision &+= 1
                self.onChange?()
            }
        }
    }

    func invalidateDuplicates() {
        guard includesDuplicates else { return }
        duplicateControl?.cancel()
        duplicateControl = nil
        duplicateProgress = nil
        duplicateStale = true
        reportRevision &+= 1
        onChange?()
    }

    func recordTrashFeedback(_ message: String?, removedURLs: [URL] = [], preResolvedPaths: Set<String> = []) {
        lastTrashFeedback = message
        if !removedURLs.isEmpty || !preResolvedPaths.isEmpty {
            let removedPaths = preResolvedPaths.union(DirectorySpaceReport.canonicalRemovalPaths(for: removedURLs))
            duplicateReport = duplicateReport?.removing(removedPaths)
            if duplicateControl != nil {
                duplicateControl?.cancel()
                duplicateControl = nil
                duplicateProgress = nil
                duplicateStale = true
            }
            if let tree = cachedTree {
                tree.removeTrashed(urls: removedURLs, preResolvedPaths: removedPaths)
                // Remove confirmed targets immediately, then reconcile the complete report off-main.
                self.report?.removeTrashed(paths: removedPaths)
                self.reportRevision &+= 1
                if let viewed = self.directory {
                    requestCachedReport(tree: tree, target: viewed, captureIdentity: true, replacePending: true)
                }
            } else {
                self.report?.removeTrashed(paths: removedPaths)
                self.reportRevision &+= 1
            }
            stale = false
        } else {
            stale = true
        }
        onChange?()
    }

    func invalidate(containing changedDirectory: URL) {
        guard let directory, report != nil || isScanning || cachedTree != nil else { return }
        let root = (cachedTree?.rootPath ?? directory.resolvingSymlinksInPath().path)
        let changed = changedDirectory.resolvingSymlinksInPath().path
        guard changed == root || changed.hasPrefix(root == "/" ? "/" : root + "/") else { return }
        if includesDuplicates, !duplicateStale { invalidateDuplicates() }
        if !stale {
            stale = true
            onChange?()
        }
    }

    func leave(_ directory: URL, discard: Bool) {
        guard self.directory == directory.standardizedFileURL else { return }
        if isScanning {
            stop()
        }
        if discard {
            cancelCachedReport()
            self.directory = nil
            self.scanRoot = nil
            clearDuplicateState()
            replaceReport(nil)
            cachedTree = nil
            stale = false
            lastTrashFeedback = nil
            onChange?()
        }
    }

    func stop() {
        let wasLoading = isLoadingCachedReport
        // A completed metadata report may still be materializing from the
        // index while duplicate verification runs. Cancelling only content
        // verification must not throw away the completed space analysis.
        if operation != nil || duplicateControl == nil { cancelCachedReport() }
        let wasScanning = isScanning
        operation?.cancel()
        operation = nil
        progress = nil
        if duplicateControl != nil {
            duplicateControl?.cancel()
            duplicateControl = nil
            duplicateProgress = nil
            duplicateReport = nil
            duplicateStale = true
        }
        if wasScanning || wasLoading { onChange?() }
    }
}
