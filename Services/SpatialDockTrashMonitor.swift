import AppKit
import Darwin
import Foundation

/// Trash is a system-wide resource. An inaccessible directory does not prove
/// empty, and a nonempty directory on any mounted volume wins.
enum SpatialDockTrashState: String, Sendable {
    case unknown, empty, full

    static func combined(_ states: [Self]) -> Self {
        if states.contains(.full) { return .full }
        if states.isEmpty || states.contains(.unknown) { return .unknown }
        return .empty
    }
}

enum SpatialDockTrashProbe {
    /// Stop at the first actual entry. Do not enumerate descendants, load
    /// metadata, retain individual filenames or mistake Finder's .DS_Store
    /// for a trashed file. Hidden user files still count.
    static func state(at root: URL) -> SpatialDockTrashState {
        guard let directory = opendir(root.path) else {
            return errno == ENOENT ? .empty : .unknown
        }
        defer { closedir(directory) }
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                return errno == 0 ? .empty : .unknown
            }
            let isDecoration = withUnsafePointer(to: &entry.pointee.d_name) { name in
                name.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                    strcmp($0, ".") == 0 || strcmp($0, "..") == 0 || strcmp($0, ".DS_Store") == 0
                }
            }
            if !isDecoration { return .full }
        }
    }

    static var homeTrash: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
    }

    static func currentState() -> SpatialDockTrashState {
        let home = state(at: homeTrash)
        if home == .full { return .full }
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeIsReadOnlyKey]
        let homeVolume = try? fm.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeURLKey]).volume
        var states = [home]
        if let volumes = fm.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) {
            for volume in volumes {
                guard volume.path != "/", volume.standardizedFileURL != homeVolume?.standardizedFileURL else { continue }
                guard let values = try? volume.resourceValues(forKeys: keys),
                      values.volumeIsLocal != nil else { states.append(.unknown); continue }
                guard values.volumeIsLocal == true, values.volumeIsReadOnly != true else { continue }
                let root = volume.appendingPathComponent(".Trashes", isDirectory: true)
                    .appendingPathComponent(String(getuid()), isDirectory: true)
                let candidate = state(at: root)
                if candidate == .full { return .full }
                states.append(candidate)
            }
        } else { states.append(.unknown) }
        let found = SpatialDockTrashState.combined(states)
        // Finder can see the aggregate Trash even when direct access is
        // restricted. Only use existing Automation authorization; never
        // request permission or launch a prompt just to draw an icon.
        if found == .unknown, PermissionManager.finderAutomationStatus(prompt: false) == noErr {
            var error: NSDictionary?
            let script = NSAppleScript(source: "with timeout of 1 second\ntell application id \"com.apple.finder\" to return (count items of trash) > 0\nend timeout")
            if let reply = script?.executeAndReturnError(&error), error == nil {
                return reply.booleanValue ? .full : .empty
            }
        }
        return found
    }
}

/// One coalesced off-main state probe for every display. Home Trash changes
/// trigger a debounced event; the existing Dock fallback tick catches external
/// volumes, late permission grants, and replaced directory nodes.
@MainActor
final class SpatialDockTrashMonitor {
    private let watchURL: URL
    private let probe: @Sendable () -> SpatialDockTrashState
    private let queue = DispatchQueue(label: "com.local.FinderX.dock.trash", qos: .utility)
    private var watcher: DirectoryWatcher?
    private var running = false
    private var pending = false
    private var dirty = false
    private var generation: UInt64 = 0
    private(set) var state: SpatialDockTrashState = .unknown
    private var lastKnown: SpatialDockTrashState = .unknown
    var displayState: SpatialDockTrashState { state == .unknown ? lastKnown : state }
    var onChange: (() -> Void)?

    init(watchURL: URL = SpatialDockTrashProbe.homeTrash,
         probe: @escaping @Sendable () -> SpatialDockTrashState = { SpatialDockTrashProbe.currentState() }) {
        self.watchURL = watchURL
        self.probe = probe
    }

    func start() {
        guard !running else { return }
        running = true
        generation &+= 1
        watcher = DirectoryWatcher(url: watchURL, debounce: 0.12) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        guard running else { return }
        if pending { dirty = true; return }
        pending = true
        let token = generation
        let probe = self.probe
        queue.async { [weak self] in
            let result = autoreleasepool { probe() }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.running, self.generation == token else { return }
                self.pending = false
                let previous = self.state
                self.state = result
                if result != .unknown { self.lastKnown = result }
                if result != previous {
                    DebugLog.info("SpatialDock", "Trash state=\(result.rawValue) artwork=\(self.displayState.rawValue)")
                    self.onChange?()
                }
                if self.dirty { self.dirty = false; self.refresh() }
            }
        }
    }

    func stop() {
        running = false
        generation &+= 1
        watcher = nil
        pending = false
        dirty = false
        state = .unknown
        lastKnown = .unknown
    }
}

@MainActor
enum SpatialDockTrashArtwork {
    static func raster(for state: SpatialDockTrashState) -> CGImage? {
        let source: NSImage?
        switch state {
        case .empty: source = NSImage(named: NSImage.trashEmptyName)
        case .full: source = NSImage(named: NSImage.trashFullName)
        case .unknown:
            // A neutral glyph is preferable to falsely presenting the
            // detailed native *empty* bucket with unavailable information.
            source = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        }
        return source.flatMap(SpatialDockIconRaster.image)
    }
}
