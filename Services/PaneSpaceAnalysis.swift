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
                else if !self.isScanning {
                    // Folder was not indexed (depth/package limit), scan on demand.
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

    var isScanning: Bool { operation != nil }

    init() {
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
            replaceReport(nil)
            self.cachedTree = nil
            self.stale = false
            self.lastTrashFeedback = nil
            onChange?()
        }
    }

    func scan(_ directory: URL) {
        operation?.cancel()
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
            if let tree = report.treeIndex {
                self.cachedTree = tree
            }
            if let viewed = self.directory, let tree = self.cachedTree {
                self.requestCachedReport(tree: tree, target: viewed, captureIdentity: true, replacePending: true, fallback: report)
            } else {
                self.replaceReport(report)
            }
            FolderSizeCalculator.shared.seedCache(from: report)
            self.onChange?()
        })
    }

    func recordTrashFeedback(_ message: String?, removedURLs: [URL] = [], preResolvedPaths: Set<String> = []) {
        lastTrashFeedback = message
        if !removedURLs.isEmpty || !preResolvedPaths.isEmpty {
            let removedPaths = preResolvedPaths.union(DirectorySpaceReport.canonicalRemovalPaths(for: removedURLs))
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
            replaceReport(nil)
            cachedTree = nil
            stale = false
            lastTrashFeedback = nil
            onChange?()
        }
    }

    func stop() {
        let wasLoading = isLoadingCachedReport
        cancelCachedReport()
        guard let operation else { if wasLoading { onChange?() }; return }
        operation.cancel()
        self.operation = nil
        progress = nil
        onChange?()
    }
}
