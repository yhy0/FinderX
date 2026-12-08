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
            Task { @MainActor in self?.refresh(url) }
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
                if case .failure? = entry.snapshot, case .success = snapshot {
                    self.attachWatcher(to: entry)
                }
                entry.snapshot = snapshot
                for observer in Array(entry.observers.values) { observer(snapshot) }
            }
        }
    }
}
