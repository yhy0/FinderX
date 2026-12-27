import AppKit
import Darwin

/// Read the system's actual application attention flag. This optional,
/// read-only LaunchServices compatibility path is independent of notifications,
/// badges, AX window scans and the native Dock's visibility.
final class SpatialDockAttentionReader: @unchecked Sendable {
    private typealias CreateASN = @convention(c) (CFAllocator?, pid_t) -> Unmanaged<AnyObject>?
    private typealias CopyItem = @convention(c) (Int32, AnyObject, CFString) -> Unmanaged<AnyObject>?
    private let createASN: CreateASN
    private let copyItem: CopyItem
    private let queue = DispatchQueue(label: "com.local.FinderX.spatialDock.attention", qos: .utility)
    private var handles: [pid_t:(SpatialDockProcessIdentity,AnyObject)] = [:]

    init?() {
        let path = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/LaunchServices"
        guard let library = dlopen(path, RTLD_LAZY) else { return nil }
        guard let create = dlsym(library, "_LSASNCreateWithPid"),
              let copy = dlsym(library, "_LSCopyApplicationInformationItem") else {
            dlclose(library)
            return nil
        }
        // Keep the system library loaded for the lifetime of the callable
        // symbols. Never write LS information or intercept another process.
        createASN = unsafeBitCast(create, to: CreateASN.self)
        copyItem = unsafeBitCast(copy, to: CopyItem.self)
    }

    func sample(_ identities: [pid_t:SpatialDockProcessIdentity],
                completion: @escaping @Sendable ([pid_t:SpatialDockProcessIdentity]) -> Void) {
        queue.async { [self] in
            handles = handles.filter { identities[$0.key] == $0.value.0 }
            var active: [pid_t:SpatialDockProcessIdentity] = [:]
            for (pid, identity) in identities where pid > 0 {
                autoreleasepool {
                    if handles[pid] == nil,
                       let handle = createASN(kCFAllocatorDefault,pid)?.takeRetainedValue() {
                        handles[pid] = (identity,handle)
                    }
                    guard let handle = handles[pid]?.1,
                          let flag = copyItem(-1,handle,"LSWantsAttention" as CFString)?.takeRetainedValue() as? NSNumber,
                          flag.boolValue else { return }
                    active[pid] = identity
                }
            }
            completion(active)
        }
    }
}

enum SpatialDockAttentionPolicy {
    /// Never manufacture a window, change a pin, or bind an app to a Space.
    /// Reuse an exact displayed app where possible; an otherwise absent
    /// requester gets a short-lived remote tile with a verified process identity.
    static func project(_ original:[SpatialDockRailItem],
                        apps:[SpatialDockAppDescriptor],
                        requested:[pid_t:SpatialDockProcessIdentity]) -> [SpatialDockRailItem] {
        guard !requested.isEmpty else { return original }
        var result = original
        for app in apps.sorted(by: {$0.pid < $1.pid}) {
            guard let identity=requested[app.pid] else { continue }
            let exactGroup = result.firstIndex { $0.group?.pid == app.pid && !$0.isFullscreen }
            let unified = result.firstIndex { $0.isUnifiedApplication && $0.unifiedPIDs.contains(app.pid) }
            let fixed = result.firstIndex { item in
                guard let pin=item.pin,pin.kind == .application,item.group == nil,!item.isUnifiedApplication else {return false}
                let exact = apps.filter{$0.path == pin.path}
                if !exact.isEmpty { return exact.count == 1 && exact.first?.pid == app.pid }
                guard let bundle=pin.bundleID else {return false}
                let same = apps.filter{$0.bundleID?.caseInsensitiveCompare(bundle) == .orderedSame}
                return same.count == 1 && same.first?.pid == app.pid
            }
            let fullscreen = result.firstIndex { $0.group?.pid == app.pid && $0.isFullscreen }
            if let index=exactGroup ?? unified ?? fixed ?? fullscreen {
                result[index].requestsAttention = true
                continue
            }
            // Preserve the native Finder exclusion outside explicit attention;
            // its actual attention request is an exception, not a saved pin.
            let candidate = app.path.flatMap { SpatialDockPin.make(url:URL(fileURLWithPath:$0),kind:.application,title:app.title,bundleID:app.bundleID) }
            let tile = SpatialDockRailItem(id:.process(app.pid),section:.windows,title:app.title,
                                           pinCandidate:candidate,runningElsewhere:true,
                                           requestsAttention:true,attentionIdentity:identity)
            let index = result.firstIndex { $0.section.rawValue > SpatialDockRailSection.windows.rawValue } ?? result.endIndex
            if !result.contains(where:{$0.id == tile.id}) { result.insert(tile,at:index) }
        }
        return result
    }
}
