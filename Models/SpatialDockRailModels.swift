import AppKit
import CoreFoundation

struct SpatialDockFolderStyle: Codable, Equatable, Hashable, Sendable {
    enum Display: Int, Codable, Sendable { case stack = 0, folder = 1 }
    enum Sort: Int, Codable, Sendable { case name = 1, dateAdded = 2, dateModified = 3, dateCreated = 4, kind = 5 }
    enum View: Int, Codable, Sendable { case automatic = 0, fan = 1, grid = 2, list = 3 }
    var display: Display = .stack
    var sort: Sort = .name
    var view: View = .automatic
    static func native(_ data: [String: Any]) -> Self {
        Self(display: (data["displayas"] as? Int).flatMap(Display.init(rawValue:)) ?? .stack,
             sort: (data["arrangement"] as? Int).flatMap(Sort.init(rawValue:)) ?? .name,
             view: (data["showas"] as? Int).flatMap(View.init(rawValue:)) ?? .automatic)
    }
}

struct SpatialDockPin: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case application, folder, file }
    let path: String
    let kind: Kind
    let title: String
    var bundleID: String? = nil
    var folderStyle: SpatialDockFolderStyle? = nil
    var isNativeFinder: Bool { kind == .application && (bundleID == "com.apple.finder" || path == "/System/Library/CoreServices/Finder.app") }
    var url: URL { URL(fileURLWithPath: path, isDirectory: kind == .folder || kind == .application) }
    var section: SpatialDockRailSection { kind == .application ? .pinnedApps : .resources }
    var id: SpatialDockRailID { .pin(path) }

    static func make(url: URL, kind: Kind, title: String? = nil, bundleID: String? = nil, folderStyle: SpatialDockFolderStyle? = nil) -> Self? {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.isEmpty else { return nil }
        let path = url.standardizedFileURL.path
        guard path != "/", kind != .application || url.pathExtension.lowercased() == "app" else { return nil }
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = kind == .application ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        return Self(path:path,kind:kind,title:String((name?.isEmpty == false ? name! : fallback).prefix(160)),
                    bundleID:kind == .application ? bundleID : nil,
                    folderStyle:kind == .folder ? (folderStyle ?? SpatialDockFolderStyle()) : nil)
    }

    /// User explicitly dragged the item from Finder. Never treat arbitrary
    /// paths in external pasteboards as executable commands or move originals.
    static func dropped(_ url: URL) -> Self? {
        var directory = ObjCBool(false)
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else { return nil }
        return make(url: url, kind: directory.boolValue && url.pathExtension.lowercased() == "app"
                    ? .application : directory.boolValue ? .folder : .file)
    }
}

/// The native preferences keys are an undocumented schema. Import read-only
/// via public CFPreferences, never write or restart Apple's Dock.
enum SpatialDockNativePins {
    static func parse(apps: [[String: Any]], others: [[String: Any]], includeFinder: Bool = true) -> [SpatialDockPin] {
        var result: [SpatialDockPin] = []
        if includeFinder, let finder = SpatialDockPin.make(url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), kind: .application, title: L("访达","Finder")) {
            result.append(finder)
        }
        func parseTile(_ tile: [String: Any], left: Bool) -> SpatialDockPin? {
            guard let type = tile["tile-type"] as? String,
                  type == "file-tile" || type == "directory-tile",
                  let data = tile["tile-data"] as? [String: Any],
                  let file = data["file-data"] as? [String: Any],
                  let raw = file["_CFURLString"] as? String else { return nil }
            let url: URL
            if raw.hasPrefix("/") { url = URL(fileURLWithPath: raw, isDirectory: type == "directory-tile") }
            else { guard let parsed = URL(string: raw), parsed.isFileURL else { return nil }; url = parsed }
            let kind: SpatialDockPin.Kind = left ? .application : type == "directory-tile" ? .folder : .file
            return SpatialDockPin.make(url:url,kind:kind,title:data["file-label"] as? String,bundleID:data["bundle-identifier"] as? String,
                                       folderStyle:kind == .folder ? SpatialDockFolderStyle.native(data) : nil)
        }
        result += apps.compactMap { parseTile($0,left:true) }
        result += others.compactMap { parseTile($0,left:false) }
        return SpatialDockPinsStore.normalized(result)
    }
    static func read() -> [SpatialDockPin] {
        let apps = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
        let others = CFPreferencesCopyAppValue("persistent-others" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
        return parse(apps: apps, others: others)
    }
}

/// Only this app's own small preference record is written. Nil means not yet
/// imported, an empty saved list means the user intentionally unpinned all.
final class SpatialDockPinsStore {
    static let key = "FinderX.spatialDock.pins.v1"
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    static func normalized(_ input: [SpatialDockPin]) -> [SpatialDockPin] {
        var seen: Set<String> = []
        let cleaned = input.compactMap { SpatialDockPin.make(url:$0.url,kind:$0.kind,title:$0.title,bundleID:$0.bundleID,folderStyle:$0.folderStyle) }
            .filter { seen.insert($0.path).inserted }
        let limited = Array(cleaned.prefix(96))
        return limited.filter { $0.kind == .application } + limited.filter { $0.kind != .application }
    }
    func loadOrImport(persist: Bool, importer: () -> [SpatialDockPin] = SpatialDockNativePins.read) -> [SpatialDockPin] {
        if let data = defaults.data(forKey: Self.key) {
            // A corrupt record must not silently restore items the user removed.
            var saved = (try? JSONDecoder().decode([SpatialDockPin].self, from: data)) ?? []
            // v1 previously stored plain folder icons. Import only their display
            // metadata once; never re-add removed pins or reorder custom pins.
            if saved.contains(where: { $0.kind == .folder && $0.folderStyle == nil }) {
                let native = importer()
                for i in saved.indices where saved[i].kind == .folder && saved[i].folderStyle == nil {
                    saved[i].folderStyle = native.first(where: { $0.path == saved[i].path })?.folderStyle ?? SpatialDockFolderStyle()
                }
                if persist { save(saved) }
            }
            return Self.normalized(saved)
        }
        let list = Self.normalized(importer())
        if persist { save(list) }
        return list
    }
    func save(_ list: [SpatialDockPin]) {
        if let data = try? JSONEncoder().encode(Self.normalized(list)) { defaults.set(data, forKey: Self.key) }
    }
    /// Only the app's own rail is modified. The native Dock preference data
    /// and Finder itself remain untouched. Existing Finder X pin wins.
    static func replacingNativeFinder(in pins: [SpatialDockPin], with finderX: SpatialDockPin) -> [SpatialDockPin] {
        guard finderX.kind == .application, !finderX.isNativeFinder,
              pins.contains(where: \.isNativeFinder) else { return pins }
        let alreadyPinned = pins.contains { $0.path == finderX.path ||
            ($0.kind == .application && finderX.bundleID != nil && $0.bundleID == finderX.bundleID) }
        var result: [SpatialDockPin] = []
        var replaced = alreadyPinned
        for pin in pins {
            if pin.isNativeFinder {
                if !replaced { result.append(finderX); replaced = true }
            } else { result.append(pin) }
        }
        return normalized(result)
    }

    static func inserting(_ pin: SpatialDockPin, before beforeID: SpatialDockRailID?, in pins: [SpatialDockPin]) -> [SpatialDockPin] {
        var result = pins.filter { $0.path != pin.path }
        if let beforeID, let index = result.firstIndex(where: { $0.id == beforeID && $0.section == pin.section }) {
            result.insert(pin, at: index)
        } else if let last = result.lastIndex(where: { $0.section == pin.section }) {
            result.insert(pin, at: last + 1)
        } else { result.append(pin) }
        return normalized(result)
    }
}

enum SpatialDockRailSection: Int, Hashable, Sendable { case pinnedApps, windows, fullscreenWindows, activity, resources }
enum SpatialDockRailID: Hashable, Sendable {
    case pin(String), process(pid_t), fullscreen(pid_t), trash, overflow, music, activity(SpatialDockActivityKind)
    var activityKind:SpatialDockActivityKind? {
        switch self {case .music:return .music;case .activity(let kind):return kind;default:return nil}
    }
    static func slot(for kind:SpatialDockActivityKind)->Self {kind == .music ? .music:.activity(kind)}
}

struct SpatialDockRailItem: Equatable, Sendable {
    let id: SpatialDockRailID
    let section: SpatialDockRailSection
    let title: String
    var group: SpatialDockAppGroup? = nil
    var pin: SpatialDockPin? = nil
    var pinCandidate: SpatialDockPin? = nil
    var runningElsewhere = false

    static func dynamic(_ group: SpatialDockAppGroup, name: String) -> Self {
        Self(id: .process(group.pid), section: .windows, title: name, group: group)
    }
    var isFullscreen: Bool { section == .fullscreenWindows }
    var displayTitle: String { isFullscreen ? title + L(" · 全屏", " · Full Screen") : title }
    // WindowServer may publish both a fullscreen window and its composition
    // container. The rail counts Spaces, not internal window candidates.
    var entryCount: Int {
        guard let group else { return 0 }
        return isFullscreen ? Set(group.windows.compactMap(\.scopeSpaceID)).count : group.windows.count
    }
    var indicator: SpatialDockIndicator {
        if isFullscreen { return .elsewhere }
        if let group { return !group.windows.isEmpty && group.windows.allSatisfy(\.minimized) ? .minimized : .local }
        return runningElsewhere ? .elsewhere : .none
    }
}
enum SpatialDockIndicator: Equatable { case none, local, minimized, elsewhere }

/// The enhancement must never hold up ordinary app use. Only a current,
/// unsuccessful primary click may use the native app-opening path. A
/// completed move or new window must not be reopened a second time, and
/// superseded clicks must never switch the desktop unexpectedly.
enum SpatialDockNativeFallbackPolicy {
    static func shouldOpen(for result: SpatialDockPinnedHereResult, current: Bool) -> Bool {
        guard current else { return false }
        switch result {
        case .unavailable, .moveUnavailable, .notCreatedHere, .fullscreenOnly: return true
        case .focused, .movedHere, .createdHere, .contextChanged: return false
        }
    }
}


struct SpatialDockAppDescriptor: Equatable, Sendable {
    let pid: pid_t
    let path: String?
    let title: String
    var bundleID: String? = nil
}

enum SpatialDockRailPolicy {
    /// Dedup by exact installed app URL, not a display name. A pinned App
    /// with local windows is one tile; different Space membership is still
    /// enforced by the window group attached to the tile.
    static func compose(pins: [SpatialDockPin], groups: [SpatialDockAppGroup],
                        applications: [SpatialDockAppDescriptor], fullscreenGroups: [SpatialDockAppGroup] = [],
                        includeTrash: Bool = true, hideNativeFinder: Bool = false) -> [SpatialDockRailItem] {
        let pins = hideNativeFinder ? pins.filter { !$0.isNativeFinder } : pins
        let nativePIDs = Set(applications.filter { $0.bundleID == "com.apple.finder" || $0.path == "/System/Library/CoreServices/Finder.app" }.map(\.pid))
        let fullscreenGroups = fullscreenGroups.filter { !$0.windows.isEmpty && (!hideNativeFinder || !nativePIDs.contains($0.pid)) }
        let fullscreenPIDs = Set(fullscreenGroups.map(\.pid))
        // The single ordinary desktop fallback can supply a windowless app.
        // A verified fullscreen-only app instead belongs to its distinct rail.
        let groups = groups.filter { (!hideNativeFinder || !nativePIDs.contains($0.pid)) &&
                                     (!fullscreenPIDs.contains($0.pid) || !$0.windows.isEmpty) }

        let apps = Dictionary(uniqueKeysWithValues: applications.map { ($0.pid,$0) })
        var consumed: Set<pid_t> = []
        var result: [SpatialDockRailItem] = []
        for pin in pins where pin.kind == .application {
            let exact = applications.filter { $0.path == pin.path }
            let bundleMatches = pin.bundleID.map { bundle in applications.filter { $0.bundleID?.lowercased() == bundle.lowercased() } } ?? []
            // A relocated/symlinked app can still be recognized by bundle ID,
            // but only when there is a single unambiguous running copy.
            let matching = exact.isEmpty && bundleMatches.count == 1 ? bundleMatches : exact
            let pids = Set(matching.map(\.pid))
            let local = groups.first { pids.contains($0.pid) && !consumed.contains($0.pid) }
            if let local { consumed.insert(local.pid) }
            result.append(SpatialDockRailItem(id: pin.id, section: .pinnedApps, title: pin.title, group: local, pin: pin,
                                              runningElsewhere: local == nil && !pids.isEmpty))
        }
        for group in groups where !consumed.contains(group.pid) {
            var item = SpatialDockRailItem.dynamic(group, name: apps[group.pid]?.title ?? L("应用","Application"))
            if let path = apps[group.pid]?.path {
                item.pinCandidate = SpatialDockPin.make(url: URL(fileURLWithPath:path),kind:.application,title:item.title,bundleID:apps[group.pid]?.bundleID)
            }
            result.append(item)
        }
        // Global fullscreen windows remain independent of the fixed pin and
        // of the same application's ordinary windows on this particular Space.
        result += fullscreenGroups.map { group in
            SpatialDockRailItem(id: .fullscreen(group.pid), section: .fullscreenWindows,
                                title: apps[group.pid]?.title ?? L("应用", "Application"), group: group)
        }
        result += pins.filter { $0.kind != .application }.map {
            SpatialDockRailItem(id: $0.id, section: .resources, title: $0.title, pin: $0)
        }
        if includeTrash { result.append(SpatialDockRailItem(id: .trash, section: .resources, title: L("废纸篓","Trash"))) }
        return result
    }

    /// Keep fixed anchors ahead of dynamic items when width is constrained.
    /// Overflow remains accessible; never silently drop a pinned item.
    static func bounded(_ items: [SpatialDockRailItem], capacity: Int) -> (shown: [SpatialDockRailItem], overflow: [SpatialDockRailItem]) {
        guard items.count > capacity else { return (items, []) }
        let limit = max(0, capacity-1)
        let fullscreen = items.filter { $0.section == .fullscreenWindows }
        let prioritized = items.filter { $0.id == .trash } +
            items.filter { $0.section == .pinnedApps } +
            items.filter { $0.section == .resources && $0.id != .trash } +
            Array(fullscreen.prefix(1)) + items.filter { $0.section == .windows } + Array(fullscreen.dropFirst())
        let selected = Set(prioritized.prefix(limit).map(\.id))
        var shown = items.filter { selected.contains($0.id) }
        let overflow = items.filter { !selected.contains($0.id) }
        let insert = shown.firstIndex(where: { $0.section == .resources }) ?? shown.count
        let moreSection: SpatialDockRailSection = shown.prefix(insert).last?.section == .fullscreenWindows ? .fullscreenWindows : .windows
        shown.insert(SpatialDockRailItem(id: .overflow, section: moreSection, title: L("更多","More")), at: insert)
        return (shown, overflow)
    }
}

struct SpatialDockRailSlot: Equatable {
    let id: SpatialDockRailID
    let section: SpatialDockRailSection
    var width: CGFloat = SpatialDockMagnification.iconSide
    var magnifies: Bool { id.activityKind == nil }
}
struct SpatialDockRailPlacement: Equatable {
    let id: SpatialDockRailID
    let baseCenter: CGFloat
    var center: CGFloat
    let width: CGFloat
    let scale: CGFloat
}

enum SpatialDockRailLayout {
    static let separator: CGFloat = 10
    static let mediaSmall: CGFloat = 108
    static let mediaPinned: CGFloat = 172
    static let mediaLarge: CGFloat = 230

    static func separators(_ slots: [SpatialDockRailSlot]) -> CGFloat {
        var width: CGFloat = 0
        for i in slots.indices.dropFirst() where slots[i-1].section != slots[i].section { width += separator }
        return width
    }
    static func total(_ slots: [SpatialDockRailSlot]) -> CGFloat {
        slots.reduce(0) { $0 + $1.width + SpatialDockMagnification.gap } + separators(slots)
    }
    static func width(_ slots: [SpatialDockRailSlot], expanded: Bool) -> CGFloat {
        max(72, total(slots) + (expanded ? SpatialDockMagnification.expandedSlack : SpatialDockMagnification.compactSlack))
    }
    static func placements(_ slots: [SpatialDockRailSlot], width: CGFloat, pointer: CGFloat?, reduced: Bool,
                           playerAnchor: CGFloat? = nil) -> [SpatialDockRailPlacement] {
        guard !slots.isEmpty else { return [] }
        let baseTotal = total(slots)
        var base = (width - baseTotal) / 2
        var extra: CGFloat = 0
        var output: [SpatialDockRailPlacement] = []
        output.reserveCapacity(slots.count)
        for (i, slot) in slots.enumerated() {
            if i>0 && slots[i-1].section != slot.section { base += separator }
            let stride = slot.width + SpatialDockMagnification.gap
            let center = base + stride / 2
            var scale: CGFloat = 1
            if slot.magnifies, let pointer, !reduced {
                let distance = abs(center - pointer) / (SpatialDockMagnification.baseStride * 2.25)
                if distance < 1 {
                    scale += (SpatialDockMagnification.maxScale - 1) * (0.5 + 0.5 * cos(.pi * distance))
                    extra += slot.width * (scale - 1)
                }
            }
            output.append(.init(id: slot.id, baseCenter: center, center: center, width: slot.width, scale: scale))
            base += stride
        }
        // After sweeping from a magnified icon directly to a transport
        // button, let the icons shrink around the player's presented center.
        // Keep the normal outer padding even on a very narrow screen.
        if let playerAnchor, pointer == nil, !reduced,
           let player = output.first(where: { $0.id == .music }) {
            let room = max(0, (width - baseTotal - SpatialDockMagnification.compactSlack) / 2)
            let shift = max(-room, min(room, playerAnchor - player.baseCenter))
            for i in output.indices { output[i].center += shift }
        }
        guard extra > 0 else { return output }
        // Share the available width without allocating parallel center and
        // scale arrays for every pointer event. Keep the whole rail centered.
        let factor = min(1, max(0, (width - baseTotal) / extra))
        var shift = -extra * factor / 2
        for i in output.indices {
            let item = output[i]
            let scale = 1 + (item.scale - 1) * factor
            let growth = item.width * (scale - 1)
            output[i] = .init(id: item.id, baseCenter: item.baseCenter, center: item.baseCenter + shift + growth / 2,
                              width: item.width + growth, scale: scale)
            shift += growth
        }
        return output
    }
    static func glassFrame(_ placements: [SpatialDockRailPlacement], width: CGFloat) -> CGRect {
        guard let first = placements.first, let last = placements.last else { return CGRect(x:0,y:0,width:width,height:SpatialDockMagnification.baseHeight) }
        let left = max(0, first.center-first.width/2-SpatialDockMagnification.glassEdgePadding)
        let right = min(width, last.center+last.width/2+SpatialDockMagnification.glassEdgePadding)
        return CGRect(x:left,y:0,width:max(1,right-left),height:SpatialDockMagnification.baseHeight)
    }
}
