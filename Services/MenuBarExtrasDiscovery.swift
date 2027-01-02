import AppKit
import ApplicationServices
import Foundation

/// Pure filtering for which running apps may contribute menu bar extras.
/// Skips Apple system bundle IDs and Finder X itself; never writes Control Center prefs.
enum MenuBarExtrasCandidatePolicy {
    static func isEligible(bundleID: String?, selfBundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        if let selfBundleID, bundleID == selfBundleID { return false }
        if bundleID.hasPrefix("com.apple.") { return false }
        return true
    }

    static func candidates(
        from apps: [(bundleID: String?, pid: pid_t, isTerminated: Bool)],
        selfBundleID: String?
    ) -> [(bundleID: String, pid: pid_t)] {
        apps.compactMap { app in
            guard !app.isTerminated,
                  isEligible(bundleID: app.bundleID, selfBundleID: selfBundleID),
                  let id = app.bundleID
            else { return nil }
            return (id, app.pid)
        }
    }
}

/// Whether an extras icon should open a readable AX menu or just press the icon.
enum MenuBarExtrasActivationKind: Equatable, Sendable {
    case presentMenu
    case pressIcon
}

enum MenuBarExtrasActivationPolicy {
    /// Counts non-separator menu rows that Accessibility actually exposed.
    static func decide(readableNonSeparatorItemCount: Int) -> MenuBarExtrasActivationKind {
        readableNonSeparatorItemCount > 0 ? .presentMenu : .pressIcon
    }

    static func decide(menuLines: [MenuBarExtrasMenuLine]) -> MenuBarExtrasActivationKind {
        decide(readableNonSeparatorItemCount: menuLines.filter { !$0.isSeparator }.count)
    }
}

struct MenuBarExtraDescriptor: Equatable, Sendable, Hashable {
    let bundleID: String
    let pid: pid_t
    let index: Int
    let title: String?
    let appName: String

    var id: String { "\(bundleID)#\(index)" }

    var displaySubtitle: String? {
        guard let title, !title.isEmpty else { return nil }
        if title == appName { return nil }
        if title.count > 40 { return nil }
        return title
    }
}

struct MenuBarExtrasMenuLine: Equatable, Sendable {
    let title: String
    let isEnabled: Bool
    let isChecked: Bool
    let isSeparator: Bool
    let children: [MenuBarExtrasMenuLine]
    /// Title path from the extras root menu item down to this row (excluding separators).
    let pressPath: [String]
}

/// Discovers third-party menu bar extras via Accessibility without hiding them.
enum MenuBarExtrasDiscovery {
    static let queue = DispatchQueue(label: "finderx.menubar.extras", qos: .userInitiated)
    private static let messagingTimeout: Float = 0.25
    private static let menuDeadline: TimeInterval = 0.9
    private static let menuNodeBudget = 250

    static func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    static func runningCandidates(
        selfBundleID: String? = Bundle.main.bundleIdentifier
    ) -> [(bundleID: String, pid: pid_t, app: NSRunningApplication)] {
        let apps = NSWorkspace.shared.runningApplications.map {
            (bundleID: $0.bundleIdentifier, pid: $0.processIdentifier, isTerminated: $0.isTerminated, app: $0)
        }
        let filtered = MenuBarExtrasCandidatePolicy.candidates(
            from: apps.map { ($0.bundleID, $0.pid, $0.isTerminated) },
            selfBundleID: selfBundleID
        )
        let byPID = Dictionary(uniqueKeysWithValues: apps.map { ($0.pid, $0.app) })
        return filtered.compactMap { pair in
            guard let app = byPID[pair.pid], !app.isTerminated else { return nil }
            return (pair.bundleID, pair.pid, app)
        }
    }

    static func scan(completion: @escaping @Sendable ([MenuBarExtraDescriptor]) -> Void) {
        let selfID = Bundle.main.bundleIdentifier
        let snapshot = runningCandidates(selfBundleID: selfID).map {
            (pid: $0.pid, bundleID: $0.bundleID, name: $0.app.localizedName ?? $0.bundleID)
        }
        queue.async {
            let lock = NSLock()
            var out: [MenuBarExtraDescriptor] = []
            DispatchQueue.concurrentPerform(iterations: snapshot.count) { i in
                let row = snapshot[i]
                let found = extraElements(pid: row.pid).enumerated().map { offset, element in
                    MenuBarExtraDescriptor(
                        bundleID: row.bundleID,
                        pid: row.pid,
                        index: offset,
                        title: text(element, kAXTitleAttribute),
                        appName: row.name
                    )
                }
                lock.lock()
                out.append(contentsOf: found)
                lock.unlock()
            }
            out.sort {
                let name = $0.appName.localizedCaseInsensitiveCompare($1.appName)
                if name != .orderedSame { return name == .orderedAscending }
                return $0.index < $1.index
            }
            completion(out)
        }
    }

    static func loadMenu(
        for descriptor: MenuBarExtraDescriptor,
        completion: @escaping @Sendable ([MenuBarExtrasMenuLine]?) -> Void
    ) {
        queue.async {
            completion(readMenu(of: descriptor))
        }
    }

    static func pressIcon(
        for descriptor: MenuBarExtraDescriptor,
        completion: (@Sendable (Bool) -> Void)? = nil
    ) {
        queue.async {
            let elements = extraElements(pid: descriptor.pid)
            guard elements.indices.contains(descriptor.index) else {
                completion?(false)
                return
            }
            let result = press(elements[descriptor.index])
            completion?(result == .success || result == .cannotComplete)
        }
    }

    static func pressMenuPath(
        for descriptor: MenuBarExtraDescriptor,
        path: [String],
        completion: (@Sendable (Bool) -> Void)? = nil
    ) {
        queue.async {
            let ok = pressLiveMenuItem(descriptor: descriptor, path: path)
                || pressLiveMenuItemFallback(descriptor: descriptor, title: path.last ?? "")
            completion?(ok)
        }
    }

    // MARK: - AX helpers (background queue only)

    private static func attr(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func kids(_ element: AXUIElement) -> [AXUIElement] {
        attr(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func text(_ element: AXUIElement, _ name: String) -> String? {
        guard let value = attr(element, name) as? String, !value.isEmpty else { return nil }
        return value
    }

    private static func extraElements(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        guard let bar = attr(app, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else {
            return []
        }
        let found = kids(bar as! AXUIElement)
        found.forEach { AXUIElementSetMessagingTimeout($0, messagingTimeout) }
        return found
    }

    private static func press(_ element: AXUIElement, wait: Float = 1) -> AXError {
        AXUIElementSetMessagingTimeout(element, wait)
        return AXUIElementPerformAction(element, kAXPressAction as CFString)
    }

    private static func submenu(of element: AXUIElement) -> AXUIElement? {
        kids(element).first { text($0, kAXRoleAttribute) == kAXMenuRole }
    }

    private static func readMenu(of descriptor: MenuBarExtraDescriptor) -> [MenuBarExtrasMenuLine]? {
        let elements = extraElements(pid: descriptor.pid)
        guard elements.indices.contains(descriptor.index) else { return nil }
        guard let root = submenu(of: elements[descriptor.index]) else { return nil }
        let deadline = Date().addingTimeInterval(menuDeadline)
        var nodeCount = 0
        func lines(_ menu: AXUIElement, depth: Int, pathPrefix: [String]) -> [MenuBarExtrasMenuLine]? {
            var out: [MenuBarExtrasMenuLine] = []
            for element in kids(menu) {
                guard Date() < deadline else { return nil }
                nodeCount += 1
                if nodeCount > menuNodeBudget { break }
                let title = text(element, kAXTitleAttribute) ?? ""
                let enabled = attr(element, kAXEnabledAttribute) as? Bool ?? false
                let childMenu = submenu(of: element)
                if title.isEmpty, enabled || childMenu != nil { continue }
                var children: [MenuBarExtrasMenuLine] = []
                let nextPath = title.isEmpty ? pathPrefix : pathPrefix + [title]
                if let childMenu, depth < 3 {
                    guard let nested = lines(childMenu, depth: depth + 1, pathPrefix: nextPath) else { return nil }
                    children = nested
                }
                out.append(
                    MenuBarExtrasMenuLine(
                        title: title,
                        isEnabled: enabled,
                        isChecked: text(element, kAXMenuItemMarkCharAttribute) != nil,
                        isSeparator: title.isEmpty,
                        children: children,
                        pressPath: nextPath
                    )
                )
            }
            return out
        }
        guard let top = lines(root, depth: 0, pathPrefix: []), top.contains(where: { !$0.isSeparator }) else {
            return nil
        }
        return top
    }

    private static func pressLiveMenuItem(descriptor: MenuBarExtraDescriptor, path: [String]) -> Bool {
        let elements = extraElements(pid: descriptor.pid)
        guard elements.indices.contains(descriptor.index),
              let root = submenu(of: elements[descriptor.index])
        else { return false }

        var currentKids = kids(root)
        for (offset, title) in path.enumerated() {
            guard let element = currentKids.first(where: { text($0, kAXTitleAttribute) == title }) else {
                return false
            }
            if offset == path.count - 1 {
                let result = press(element)
                return result == .success || result == .cannotComplete
            }
            guard let nested = submenu(of: element) else { return false }
            _ = press(element, wait: 0.4)
            currentKids = kids(nested)
            if currentKids.isEmpty {
                usleep(80_000)
                currentKids = kids(nested)
            }
        }
        return false
    }

    private static func pressLiveMenuItemFallback(descriptor: MenuBarExtraDescriptor, title: String) -> Bool {
        guard !title.isEmpty else { return false }
        let elements = extraElements(pid: descriptor.pid)
        guard elements.indices.contains(descriptor.index),
              let root = submenu(of: elements[descriptor.index])
        else { return false }
        func search(_ menu: AXUIElement, depth: Int) -> AXUIElement? {
            for element in kids(menu) {
                if text(element, kAXTitleAttribute) == title { return element }
                if depth < 3, let nested = submenu(of: element), let hit = search(nested, depth: depth + 1) {
                    return hit
                }
            }
            return nil
        }
        guard let target = search(root, depth: 0) else { return false }
        let result = press(target)
        return result == .success || result == .cannotComplete
    }
}
