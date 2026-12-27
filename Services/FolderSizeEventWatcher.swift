import CoreServices
import Foundation

/// A recursive, coalesced local filesystem event source. No polling, and no
/// individual file descriptors for the thousands of descendants of a folder.
final class FolderSizeEventWatcher {
    struct Change {
        let path: String
        let subtree: Bool
        let unreliable: Bool
        var watchLost = false
    }

    private var stream: FSEventStreamRef?
    private let root: String
    private let canonicalRoot: String
    private let handler: ([Change]) -> Void
    private let queue = DispatchQueue(label: "com.quadfinder.foldersize.events", qos: .utility)
    private let queueKey = DispatchSpecificKey<Bool>()
    var isActive: Bool { stream != nil }

    init(directory: URL, handler: @escaping ([Change]) -> Void) {
        root = directory.standardizedFileURL.path
        canonicalRoot = directory.resolvingSymlinksInPath().standardizedFileURL.path
        self.handler = handler
        queue.setSpecific(key: queueKey, value: true)
        guard root != "/", root != "/Volumes" else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, context, count, paths, flags, _ in
            guard let context else { return }
            let owner = Unmanaged<FolderSizeEventWatcher>.fromOpaque(context).takeUnretainedValue()
            let strings = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            if count > 4096 {
                owner.handler([Change(path: owner.root, subtree: true, unreliable: true)])
            } else {
                owner.deliver(Array(strings.prefix(count)), flags: flags)
            }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes |
                                             kFSEventStreamCreateFlagFileEvents |
                                             kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(kCFAllocatorDefault, callback, &context,
                                               [canonicalRoot] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               0.75, flags) else { return }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        if !FSEventStreamStart(stream) { stop() }
    }

    private func deliver(_ paths: [String], flags: UnsafePointer<FSEventStreamEventFlags>) {
        let lost = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs |
                                          kFSEventStreamEventFlagUserDropped |
                                          kFSEventStreamEventFlagKernelDropped |
                                          kFSEventStreamEventFlagEventIdsWrapped |
                                          kFSEventStreamEventFlagRootChanged |
                                          kFSEventStreamEventFlagMount |
                                          kFSEventStreamEventFlagUnmount)
        let structure = FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed |
                                               kFSEventStreamEventFlagItemRemoved |
                                               kFSEventStreamEventFlagItemCreated)
        let relevant = structure | FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified |
                                                           kFSEventStreamEventFlagItemInodeMetaMod |
                                                           kFSEventStreamEventFlagItemFinderInfoMod |
                                                           kFSEventStreamEventFlagItemChangeOwner |
                                                           kFSEventStreamEventFlagItemXattrMod)
        var changes: [Change] = []
        for (index, raw) in paths.enumerated() {
            let flag = flags[index]
            if flag & lost != 0 {
                let watchLost = flag & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagUnmount) != 0
                changes.append(Change(path: root, subtree: true, unreliable: true, watchLost: watchLost))
                continue
            }
            guard flag & relevant != 0 else { continue }
            let canonical = URL(fileURLWithPath: raw).standardizedFileURL.path
            guard canonical == canonicalRoot || canonical.hasPrefix(canonicalRoot + "/") else { continue }
            let suffix = canonical.dropFirst(canonicalRoot.count)
            let path = root + suffix
            changes.append(Change(path: path, subtree: flag & structure != 0, unreliable: false))
        }
        if !changes.isEmpty { handler(changes) }
    }

    func stop() {
        if DispatchQueue.getSpecific(key: queueKey) == true { stopStream() }
        else { queue.sync { stopStream() } }
    }

    private func stopStream() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit { stop() }
}
