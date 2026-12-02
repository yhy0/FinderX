import Foundation

/// Watches a single directory using native macOS DispatchSource file system events.
final class DirectoryWatcher {
    private var fileDescriptor: CInt = -1
    private var source: DispatchSourceFileSystemObject?
    private let queue = DispatchQueue(label: "com.quadfinder.dirwatcher", qos: .utility)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let debounce: TimeInterval
    private var pendingDebounce: DispatchWorkItem?
    private let onChange: () -> Void

    init(url: URL, debounce: TimeInterval = 0.25, onChange: @escaping () -> Void) {
        self.debounce = debounce
        self.onChange = onChange
        queue.setSpecific(key: queueKey, value: true)
        startWatching(url: url)
    }

    deinit {
        stop()
    }

    private func startWatching(url: URL) {
        fileDescriptor = open(url.path, O_EVTONLY)
        guard fileDescriptor >= 0 else { return }

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fileDescriptor,
            eventMask: [.write, .delete, .rename, .extend, .attrib],
            queue: queue
        )

        src.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.pendingDebounce?.cancel()
            let work = DispatchWorkItem { [weak self] in
                DispatchQueue.main.async {
                    self?.onChange()
                }
            }
            self.pendingDebounce = work
            self.queue.asyncAfter(deadline: .now() + self.debounce, execute: work)
        }

        src.setCancelHandler { [fd = fileDescriptor] in
            if fd >= 0 {
                close(fd)
            }
        }

        source = src
        src.resume()
    }

    func stop() {
        if DispatchQueue.getSpecific(key: queueKey) == true {
            cancelSource()
        } else {
            queue.sync { cancelSource() }
        }
    }

    private func cancelSource() {
        pendingDebounce?.cancel()
        pendingDebounce = nil
        source?.cancel()
        source = nil
        fileDescriptor = -1
    }
}
