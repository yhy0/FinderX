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
        if let observer = memoryReclaimObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func reclaimTransientCache() {
        guard !isScanning else { return }
        cachedTree = nil
        report?.treeIndex = nil
    }

    func open(_ directory: URL, forceRescan: Bool = false) {
        let target = directory.standardizedFileURL
        if !forceRescan, let tree = cachedTree, tree.contains(target) {
            // Target is inside the active or completed scan tree: switch viewed folder live WITHOUT restarting scan!
            if let subReport = tree.report(for: target, captureIdentity: true) {
                self.directory = target
                self.lastTrashFeedback = nil
                self.report = subReport
                onChange?()
                return
            }
            if isScanning {
                self.directory = target
                self.lastTrashFeedback = nil
                var pending = DirectorySpaceReport(root: target)
                pending.state = .partial
                pending.treeIndex = tree
                self.report = pending
                onChange?()
                return
            }
            // Completed scan did not index this deep/package subfolder: scan it on demand so folders & files appear.
            scan(target)
            return
        }
        if forceRescan {
            scan(target)
            return
        }
        // Do NOT auto-start a heavy directory scan on open or folder switch; wait for user to click "Start Analysis".
        if self.directory != target {
            if isScanning {
                stop()
            }
            self.directory = target
            self.scanRoot = nil
            self.report = nil
            self.cachedTree = nil
            self.stale = false
            self.lastTrashFeedback = nil
            onChange?()
        }
    }

    func scan(_ directory: URL) {
        operation?.cancel()
        let directory = directory.standardizedFileURL
        self.directory = directory
        self.scanRoot = directory
        let control = FileOperationCancellation()
        operation = control
        report = nil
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
                        self.report = snapshot
                    } else if let subReport = tree.report(for: viewed, captureIdentity: false) {
                        self.report = subReport
                    }
                }
            } else if let snapshot = update.snapshot {
                self.report = snapshot
            }
            self.onChange?()
        }, completion: { [weak self] report in
            guard let self, self.operation === control else { return }
            self.operation = nil
            self.progress = nil
            if let tree = report.treeIndex {
                self.cachedTree = tree
            }
            if let viewed = self.directory, let tree = self.cachedTree,
               let subReport = tree.report(for: viewed, captureIdentity: true) {
                self.report = subReport
            } else {
                self.report = report
            }
            FolderSizeCalculator.shared.seedCache(from: report)
            self.onChange?()
        })
    }

    func recordTrashFeedback(_ message: String, removedURLs: [URL] = [], preResolvedPaths: Set<String> = []) {
        lastTrashFeedback = message
        if !removedURLs.isEmpty || !preResolvedPaths.isEmpty {
            let removedPaths = preResolvedPaths.union(DirectorySpaceReport.canonicalRemovalPaths(for: removedURLs))
            if let tree = cachedTree {
                tree.removeTrashed(urls: removedURLs, preResolvedPaths: removedPaths)
                if let viewed = self.directory, let updated = tree.report(for: viewed, captureIdentity: true) {
                    self.report = updated
                } else {
                    self.report?.removeTrashed(paths: removedPaths)
                }
            } else {
                self.report?.removeTrashed(paths: removedPaths)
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
            self.directory = nil
            self.scanRoot = nil
            report = nil
            cachedTree = nil
            stale = false
            lastTrashFeedback = nil
            onChange?()
        }
    }

    func stop() {
        guard let operation else { return }
        operation.cancel()
        self.operation = nil
        progress = nil
        onChange?()
    }
}
