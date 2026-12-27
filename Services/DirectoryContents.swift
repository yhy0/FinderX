import Foundation

enum DirectoryReader {
    static func items(at directory: URL) throws -> [FileItem] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(FileItem.resourceKeys)
        )
        return urls.compactMap(FileItem.init(url:))
    }
}

/// One watcher and one scan per open directory, shared by all of its panes.
@MainActor
final class DirectoryContents {
    static let shared = DirectoryContents()
    typealias Snapshot = Result<[FileItem], Error>

    private final class Entry {
        let id = UUID()
        let url: URL
        var observers: [UUID: (Snapshot) -> Void] = [:]
        var watcher: DirectoryWatcher?
        var snapshot: Snapshot?
        var pending: DispatchWorkItem?
        var settleWork: DispatchWorkItem?
        var revision = 0
        var reading = false

        init(url: URL) { self.url = url }
    }

    private let read: (URL) throws -> [FileItem]
    private let observeDisk: Bool
    private let notifications: NotificationCenter
    private var notification: NSObjectProtocol?
    private var entries: [String: Entry] = [:]

    init(read: @escaping (URL) throws -> [FileItem] = DirectoryReader.items,
         observeDisk: Bool = true, notifications: NotificationCenter = .default) {
        self.read = read
        self.observeDisk = observeDisk
        self.notifications = notifications
        notification = notifications.addObserver(forName: .directoryContentsDidChange, object: nil, queue: .main) { [weak self] note in
            guard let url = note.object as? URL else { return }
            Task { @MainActor in self?.refreshIncludingObservedAncestors(url) }
        }
    }

    deinit {
        if let notification { notifications.removeObserver(notification) }
    }

    func observe(_ url: URL, _ observer: @escaping (Snapshot) -> Void) -> UUID {
        let key = url.standardizedFileURL.path
        let token = UUID()
        if let entry = entries[key] {
            entry.observers[token] = observer
            if let snapshot = entry.snapshot { observer(snapshot) }
            return token
        }

        let entry = Entry(url: URL(fileURLWithPath: key, isDirectory: true))
        entry.observers[token] = observer
        entries[key] = entry
        attachWatcher(to: entry)
        schedule(entry, delay: 0)
        return token
    }

    func removeObserver(_ token: UUID, from url: URL) {
        let key = url.standardizedFileURL.path
        guard let entry = entries[key] else { return }
        entry.observers.removeValue(forKey: token)
        if entry.observers.isEmpty {
            entry.pending?.cancel()
            entry.settleWork?.cancel()
            entry.watcher?.stop()
            entries.removeValue(forKey: key)
        }
    }

    func isObserved(_ url: URL) -> Bool {
        guard let entry = entries[url.standardizedFileURL.path] else { return false }
        return !entry.observers.isEmpty
    }

    func refresh(_ url: URL) {
        guard let entry = entries[url.standardizedFileURL.path] else { return }
        entry.revision += 1
        if !entry.reading { schedule(entry) }
    }

    /// Event batches may contain thousands of nested paths; only active
    /// directory readers need a new direct-list snapshot.
    func refreshObservedDirectories(_ paths: Set<String>) {
        for key in Array(entries.keys) where paths.contains(key) {
            if let entry = entries[key] { refresh(entry.url) }
        }
    }

    private func refreshIncludingObservedAncestors(_ url: URL) {
        var cursor = url.standardizedFileURL
        var visited = Set<String>()
        while visited.insert(cursor.path).inserted {
            if entries[cursor.path] != nil {
                refresh(cursor)
            }
            if cursor.path == "/" { break }
            cursor.deleteLastPathComponent()
        }
    }

    private func attachWatcher(to entry: Entry) {
        guard observeDisk else { return }
        let url = entry.url
        let id = entry.id
        entry.watcher?.stop()
        entry.watcher = DirectoryWatcher(url: url, debounce: 0) { [weak self] in
            guard let self, self.entries[url.path]?.id == id else { return }
            FolderSizeCalculator.shared.invalidate(containing: url)
            self.refresh(url)
        }
    }

    private func schedule(_ entry: Entry, delay: TimeInterval = 0.12) {
        entry.pending?.cancel()
        let work = DispatchWorkItem { [weak self, weak entry] in
            guard let self, let entry else { return }
            self.load(entry)
        }
        entry.pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func load(_ entry: Entry) {
        let url = entry.url
        let key = url.path
        let id = entry.id
        guard entries[key] === entry, !entry.reading else { return }
        entry.pending = nil
        entry.reading = true
        let revision = entry.revision
        let read = read
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snapshot = Result { try read(url) }
            DispatchQueue.main.async { [weak self] in
                guard let self, let entry = self.entries[key], entry.id == id else { return }
                entry.reading = false
                guard entry.revision == revision else {
                    self.schedule(entry)
                    return
                }
                let previousSnapshot = entry.snapshot
                if case .failure? = previousSnapshot, case .success = snapshot {
                    self.attachWatcher(to: entry)
                }
                entry.snapshot = snapshot
                if self.observeDisk,
                   case .success(let oldItems)? = previousSnapshot,
                   case .success(let newItems) = snapshot {
                    let oldPaths = Set(oldItems.map { $0.url.standardizedFileURL.path })
                    let added = newItems.filter { !oldPaths.contains($0.url.standardizedFileURL.path) }
                    if !added.isEmpty {
                        for item in added where item.isDirectory {
                            FolderSizeCalculator.shared.invalidate(containing: item.url, includingDescendants: true)
                        }
                        self.scheduleSettleCheck(for: entry, items: Array(added.prefix(32)), attempt: 0)
                    }
                }
                for observer in Array(entry.observers.values) { observer(snapshot) }
            }
        }
    }

    private struct ItemProbe {
        let url: URL
        let isDirectory: Bool
        let size: Int64?
        let modified: Date?
    }

    private func scheduleSettleCheck(for entry: Entry, items: [FileItem], attempt: Int) {
        let probes = items.map {
            ItemProbe(url: $0.url.standardizedFileURL, isDirectory: $0.isDirectory, size: $0.fileSize, modified: $0.modificationDate)
        }
        scheduleSettleCheck(for: entry, probes: probes, attempt: attempt)
    }

    private func scheduleSettleCheck(for entry: Entry, probes: [ItemProbe], attempt: Int) {
        guard observeDisk, !probes.isEmpty, attempt < 4 else { return }
        entry.settleWork?.cancel()
        let key = entry.url.path
        let id = entry.id
        let delay: TimeInterval = attempt == 0 ? 1.0 : 2.0
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.entries[key]?.id == id else { return }
            DispatchQueue.global(qos: .utility).async { [weak self] in
                var changed = false
                var changedDirs: [URL] = []
                var updatedProbes: [ItemProbe] = []
                updatedProbes.reserveCapacity(probes.count)
                for probe in probes {
                    let keys: Set<URLResourceKey> = [.totalFileSizeKey, .fileSizeKey, .contentModificationDateKey]
                    guard let vals = try? probe.url.resourceValues(forKeys: keys) else { continue }
                    let currentMod = vals.contentModificationDate
                    let currentSize: Int64? = probe.isDirectory ? nil : (vals.totalFileSize ?? vals.fileSize).map(Int64.init)
                    let itemChanged = (currentMod != probe.modified) || (!probe.isDirectory && currentSize != probe.size)
                    if itemChanged {
                        changed = true
                        if probe.isDirectory { changedDirs.append(probe.url) }
                    }
                    updatedProbes.append(ItemProbe(url: probe.url, isDirectory: probe.isDirectory, size: currentSize, modified: currentMod))
                }
                guard changed else { return }
                for dir in changedDirs {
                    FolderSizeCalculator.shared.invalidate(containing: dir, includingDescendants: true)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, let entry = self.entries[key], entry.id == id else { return }
                    self.refresh(entry.url)
                    self.scheduleSettleCheck(for: entry, probes: updatedProbes, attempt: attempt + 1)
                }
            }
        }
        entry.settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
