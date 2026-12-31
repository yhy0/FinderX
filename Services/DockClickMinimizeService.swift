import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - Models

enum DockClickBehavior: String, CaseIterable, Codable, Sendable {
    case minimizeWindows
    case hideApplication

    var title: String {
        switch self {
        case .minimizeWindows: return L("最小化窗口", "Minimize Windows")
        case .hideApplication: return L("隐藏应用 (⌘H)", "Hide Application (⌘H)")
        }
    }
}

struct DockClickExcludedApp: Codable, Hashable, Identifiable, Sendable {
    let name: String
    let bundleIdentifier: String?
    let path: String

    var id: String {
        (bundleIdentifier?.lowercased()).flatMap { $0.isEmpty ? nil : $0 } ?? path
    }
}

struct DockClickModifierMask: OptionSet, Equatable, Sendable {
    let rawValue: UInt64

    static let command = DockClickModifierMask(rawValue: 1 << 0)
    static let option  = DockClickModifierMask(rawValue: 1 << 1)
    static let control = DockClickModifierMask(rawValue: 1 << 2)
    static let shift   = DockClickModifierMask(rawValue: 1 << 3)
    static let anyBlocking: DockClickModifierMask = [.command, .option, .control, .shift]

    init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    init(cgEventFlags flags: CGEventFlags) {
        var mask: DockClickModifierMask = []
        if flags.contains(.maskCommand) { mask.insert(.command) }
        if flags.contains(.maskAlternate) { mask.insert(.option) }
        if flags.contains(.maskControl) { mask.insert(.control) }
        if flags.contains(.maskShift) { mask.insert(.shift) }
        self = mask
    }
}

struct DockItemSnapshot: Equatable, Sendable {
    let title: String?
    let bundleURL: URL?
    let resolvedBundleIdentifier: String?
    let isRunning: Bool
    let subrole: String?

    var isApplicationDockItem: Bool {
        subrole == "AXApplicationDockItem"
    }
}

struct DockRunningAppSnapshot: Equatable, Sendable {
    let processIdentifier: pid_t
    let bundleIdentifier: String?
    let bundleURL: URL?
    let localizedName: String?
    let isHidden: Bool
    let launchDate: Date?
    init(processIdentifier: pid_t, bundleIdentifier: String?, bundleURL: URL?, localizedName: String?, isHidden: Bool, launchDate: Date? = nil) {
        self.processIdentifier = processIdentifier; self.bundleIdentifier = bundleIdentifier; self.bundleURL = bundleURL
        self.localizedName = localizedName; self.isHidden = isHidden; self.launchDate = launchDate
    }

    func isSameProcess(as other: Self) -> Bool {
        processIdentifier == other.processIdentifier && bundleIdentifier == other.bundleIdentifier && bundleURL == other.bundleURL && launchDate == other.launchDate
    }
}

enum DockMouseDownIntent: Equatable, Sendable {
    case minimizeOrHide
    case restoreMinimized
}

struct DockMouseDownRecord: Equatable, Sendable {
    let location: CGPoint
    let timestamp: TimeInterval
    let targetApp: DockRunningAppSnapshot
    let dockItem: DockItemSnapshot
    let intent: DockMouseDownIntent
}

struct DockClickPolicyConfig: Equatable, Sendable {
    var isEnabled: Bool = false
    var behavior: DockClickBehavior = .minimizeWindows
    var fallbackToHideWhenUnminimizable: Bool = false
    var excludedBundleIdentifiers: Set<String> = []
    var maxDragDistance: CGFloat = 12
    var maxClickDuration: TimeInterval = 0.45
    var cooldownInterval: TimeInterval = 0.35
}

enum DockClickIgnoreReason: String, Error, Equatable, Sendable {
    case disabled
    case modifierHeld
    case notSingleClick
    case notDockApplicationItem
    case appNotRunning
    case notFrontmostApp
    case excludedApp
    case appAlreadyHidden
    case noVisibleWindow
    case dragExceeded
    case longPressExceeded
    case differentDockItemOnRelease
    case cooldownActive
}

enum DockClickDecision: Equatable, Sendable {
    case perform(target: DockRunningAppSnapshot, behavior: DockClickBehavior)
    case restoreMinimized(target: DockRunningAppSnapshot)
    case ignore(DockClickIgnoreReason)
}

// MARK: - Pure Decision Policy (Deterministic & Unit-Testable)

enum DockClickDecisionPolicy {
    static func isNearAnyScreenEdge(
        point: CGPoint,
        screenBounds: [CGRect],
        margin: CGFloat = 220
    ) -> Bool {
        guard !screenBounds.isEmpty else { return true }
        for rect in screenBounds {
            guard rect.contains(point) else { continue }
            let nearBottom = (rect.maxY - point.y) <= margin
            let nearLeft = (point.x - rect.minX) <= margin
            let nearRight = (rect.maxX - point.x) <= margin
            if nearBottom || nearLeft || nearRight {
                return true
            }
        }
        return false
    }

    static func matches(dockItem: DockItemSnapshot, runningApp: DockRunningAppSnapshot) -> Bool {
        if let dockBundleID = normalizedIdentifier(dockItem.resolvedBundleIdentifier),
           let appBundleID = normalizedIdentifier(runningApp.bundleIdentifier) {
            return dockBundleID == appBundleID
        }

        if let dockURL = normalizedURL(dockItem.bundleURL),
           let appURL = normalizedURL(runningApp.bundleURL),
           dockURL == appURL {
            return true
        }

        if let dockTitle = dockItem.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           let appName = runningApp.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !dockTitle.isEmpty,
           !appName.isEmpty {
            return dockTitle.localizedCaseInsensitiveCompare(appName) == .orderedSame
        }

        return false
    }

    /// AX titles are localized and can collide. Real mutations require an exact
    /// app URL or a unique bundle identifier, not a display-name guess.
    static func uniquelyResolve(_ item: DockItemSnapshot, running: [DockRunningAppSnapshot]) -> DockRunningAppSnapshot? {
        if let url = normalizedURL(item.bundleURL) {
            let matching = running.filter { normalizedURL($0.bundleURL) == url }
            if matching.count == 1 { return matching.first }
            if matching.count > 1 { return nil }
        }
        if let identifier = normalizedIdentifier(item.resolvedBundleIdentifier) {
            let matching = running.filter { normalizedIdentifier($0.bundleIdentifier) == identifier }
            if matching.count == 1 { return matching.first }
        }
        return nil
    }

    /// A listen-only tap does not delay native activation. If Dock has already
    /// activated a different app, do not accidentally treat its first click as
    /// a repeat click. The independent Workspace observation must agree.
    static func establishedFrontmost(current: DockRunningAppSnapshot?, observed: DockRunningAppSnapshot?,
                                     activatedAt: TimeInterval, eventTime: TimeInterval) -> DockRunningAppSnapshot? {
        guard let current, let observed, current.isSameProcess(as: observed), eventTime - activatedAt >= 0.10 else { return nil }
        return current
    }

    /// Native Dock may finish restoring every owned window before our passive
    /// probe reads AX. Never interpret that very gesture as a new minimize.
    static func suppressMinimizeAfterLedgerReconcile(hadOwnedWindows: Bool, stillOwned: Bool) -> Bool {
        hadOwnedWindows && !stillOwned
    }

    static func evaluateMouseDown(
        location: CGPoint,
        timestamp: TimeInterval,
        clickCount: Int64,
        modifiers: DockClickModifierMask,
        dockItem: DockItemSnapshot?,
        frontmostApp: DockRunningAppSnapshot?,
        clickedApp: DockRunningAppSnapshot? = nil,
        hasVisibleWindow: Bool,
        hasMinimizedWindow: Bool = false,
        config: DockClickPolicyConfig
    ) -> Result<DockMouseDownRecord, DockClickIgnoreReason> {
        guard config.isEnabled else { return .failure(.disabled) }
        guard modifiers.intersection(.anyBlocking).isEmpty else { return .failure(.modifierHeld) }
        guard clickCount >= 1 else { return .failure(.notSingleClick) }
        guard let dockItem, dockItem.isApplicationDockItem else { return .failure(.notDockApplicationItem) }
        guard dockItem.isRunning else { return .failure(.appNotRunning) }

        let isFrontmostMatch = frontmostApp.map { front in
            matches(dockItem: dockItem, runningApp: front) && (clickedApp.map { $0.isSameProcess(as: front) } ?? true)
        } ?? false
        let resolvedTarget: DockRunningAppSnapshot
        if isFrontmostMatch, let frontmostApp {
            resolvedTarget = frontmostApp
        } else if let clickedApp, matches(dockItem: dockItem, runningApp: clickedApp) {
            resolvedTarget = clickedApp
        } else {
            return .failure(.notFrontmostApp)
        }

        if let bundleID = normalizedIdentifier(resolvedTarget.bundleIdentifier),
           config.excludedBundleIdentifiers.contains(where: { $0.lowercased() == bundleID }) {
            return .failure(.excludedApp)
        }

        // The production caller passes ONLY windows minimized by Finder X, not
        // every existing AX-minimized window. Native Dock may have restored one of
        // our sibling windows already, or a new window may have appeared.
        if hasMinimizedWindow && config.behavior == .minimizeWindows {
            return .success(DockMouseDownRecord(location: location, timestamp: timestamp, targetApp: resolvedTarget,
                                                 dockItem: dockItem, intent: .restoreMinimized))
        }
        if isFrontmostMatch && hasVisibleWindow {
            guard clickCount == 1 else { return .failure(.notSingleClick) }
            guard !resolvedTarget.isHidden else { return .failure(.appAlreadyHidden) }
            return .success(DockMouseDownRecord(location: location, timestamp: timestamp, targetApp: resolvedTarget,
                                                 dockItem: dockItem, intent: .minimizeOrHide))
        }

        guard !resolvedTarget.isHidden else { return .failure(.appAlreadyHidden) }
        return isFrontmostMatch ? .failure(.noVisibleWindow) : .failure(.notFrontmostApp)
    }

    static func evaluateMouseUp(
        downRecord: DockMouseDownRecord,
        upLocation: CGPoint,
        upTimestamp: TimeInterval,
        modifiers: DockClickModifierMask,
        releaseDockItem: DockItemSnapshot?,
        lastTriggeredTimestamp: TimeInterval?,
        lastTriggeredIntent: DockMouseDownIntent? = nil,
        config: DockClickPolicyConfig
    ) -> DockClickDecision {
        guard config.isEnabled else { return .ignore(.disabled) }
        guard modifiers.intersection(.anyBlocking).isEmpty else { return .ignore(.modifierHeld) }

        let dragDistance = hypot(upLocation.x - downRecord.location.x, upLocation.y - downRecord.location.y)
        guard dragDistance <= config.maxDragDistance else { return .ignore(.dragExceeded) }

        let duration = upTimestamp - downRecord.timestamp
        guard duration >= 0, duration <= config.maxClickDuration else { return .ignore(.longPressExceeded) }

        guard let releaseDockItem,
              releaseDockItem.isApplicationDockItem,
              matches(dockItem: releaseDockItem, runningApp: downRecord.targetApp) else {
            return .ignore(.differentDockItemOnRelease)
        }

        let sameIntent = (lastTriggeredIntent == nil || lastTriggeredIntent == downRecord.intent)
        if sameIntent,
           let lastTriggeredTimestamp,
           (upTimestamp - lastTriggeredTimestamp) < config.cooldownInterval {
            return .ignore(.cooldownActive)
        }

        switch downRecord.intent {
        case .minimizeOrHide:
            return .perform(target: downRecord.targetApp, behavior: config.behavior)
        case .restoreMinimized:
            return .restoreMinimized(target: downRecord.targetApp)
        }
    }

    private static func normalizedIdentifier(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed.lowercased()
    }

    private static func normalizedURL(_ url: URL?) -> URL? {
        url?.standardizedFileURL.resolvingSymlinksInPath()
    }
}

// MARK: - Dock AX Inspector & Window Minimizer

final class DockAXInspector {
    private static let dockBundleIdentifier = "com.apple.dock"
    private static let isApplicationRunningAttribute = "AXIsApplicationRunning"

    private var cachedDockPID: pid_t?
    private var cachedDockElement: AXUIElement?
    private var bundleIdentifierCache: [URL: String?] = [:]

    static func activeDisplayBounds() -> [CGRect] {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return []
        }
        var displays = Array(repeating: CGDirectDisplayID(0), count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else {
            return []
        }
        return displays.prefix(Int(displayCount)).map { CGDisplayBounds($0) }
    }

    struct Hit {
        let item: DockItemSnapshot
        let frame: CGRect?
        func contains(point: CGPoint) -> Bool {
            guard let frame, !frame.isNull, !frame.isInfinite,
                  frame.width > 1, frame.height > 1 else { return false }
            return frame.insetBy(dx: -3, dy: -3).contains(point)
        }
    }

    func dockItem(at point: CGPoint) -> DockItemSnapshot? {
        // Dock-scoped AX element lookup alone is not a geometric hit. Do not
        // recognize a hover panel card or any nearby non-Dock click as a click
        // to minimize/restore an application's windows.
        guard let hit = dockItemHit(at: point), hit.contains(point: point) else { return nil }
        return hit.item
    }

    func dockItemHit(at point: CGPoint, includeFrame: Bool = true) -> Hit? {
        guard let dockElement = resolveDockElement() else { return nil }
        var hitElement: AXUIElement?
        var status = AXUIElementCopyElementAtPosition(dockElement, Float(point.x), Float(point.y), &hitElement)

        if status == .invalidUIElement || status == .cannotComplete {
            invalidateCache()
            guard let refreshed = resolveDockElement() else { return nil }
            status = AXUIElementCopyElementAtPosition(refreshed, Float(point.x), Float(point.y), &hitElement)
        }

        guard status == .success, let element = hitElement else { return nil }
        return extractDockItem(from: element, includeFrame: includeFrame)
    }

    func invalidateCache() {
        cachedDockPID = nil
        cachedDockElement = nil
    }

    private func resolveDockElement() -> AXUIElement? {
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: Self.dockBundleIdentifier).first else {
            invalidateCache()
            return nil
        }
        let pid = dockApp.processIdentifier
        if cachedDockPID == pid, let cachedDockElement {
            return cachedDockElement
        }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.25)
        cachedDockPID = pid
        cachedDockElement = element
        return element
    }

    private func extractDockItem(from element: AXUIElement, includeFrame: Bool) -> Hit {
        AXUIElementSetMessagingTimeout(element, 0.15)
        let target = findDockItemAncestor(startingAt: element) ?? element
        AXUIElementSetMessagingTimeout(target, 0.15)
        let subrole = copyString(kAXSubroleAttribute, from: target)
        let title = copyString(kAXTitleAttribute, from: target)
        let isRunning = copyBool(Self.isApplicationRunningAttribute, from: target) ?? false
        let url = copyURL(kAXURLAttribute, from: target)
        let bundleID = url.flatMap { resolveBundleIdentifier(for: $0) }
        let item = DockItemSnapshot(
            title: title,
            bundleURL: url,
            resolvedBundleIdentifier: bundleID,
            isRunning: isRunning,
            subrole: subrole
        )
        return Hit(item: item, frame: includeFrame ? DockWindowActionExecutor.frame(of: target) : nil)
    }

    private func findDockItemAncestor(startingAt element: AXUIElement) -> AXUIElement? {
        var current: AXUIElement? = element
        for _ in 0..<4 {
            guard let node = current else { break }
            AXUIElementSetMessagingTimeout(node, 0.15)
            if copyString(kAXRoleAttribute, from: node) == "AXDockItem" {
                return node
            }
            var parentRef: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(node, kAXParentAttribute as CFString, &parentRef)
            guard status == .success, let parentRef, CFGetTypeID(parentRef) == AXUIElementGetTypeID() else {
                break
            }
            current = (parentRef as! AXUIElement)
        }
        return nil
    }

    private func resolveBundleIdentifier(for url: URL) -> String? {
        let key = url.standardizedFileURL
        if let cached = bundleIdentifierCache[key] {
            return cached
        }
        let resolvedURL = key.resolvingSymlinksInPath()
        let bundleID = Bundle(url: resolvedURL)?.bundleIdentifier ?? Bundle(url: key)?.bundleIdentifier
        if bundleIdentifierCache.count > 256 {
            bundleIdentifierCache.removeAll(keepingCapacity: true)
        }
        bundleIdentifierCache[key] = bundleID
        return bundleID
    }

    private func copyString(_ attribute: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func copyBool(_ attribute: String, from element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    private func copyURL(_ attribute: String, from element: AXUIElement) -> URL? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        if let url = value as? URL { return url }
        if let str = value as? String { return URL(string: str) }
        return nil
    }
}

/// A ledger contains only exact accessibility handles whose native minimize
/// request succeeded. Never infer ownership from a title or a position. A brief
/// pending window allows AX read-back to settle during the system's animation.
enum DockNativeWindowState: Equatable {
    case minimized, visible, unavailable, gone
}

struct DockMinimizeLedger<Window> {
    struct Entry {
        let window: Window
        let acceptedAt: TimeInterval
        var confirmed: Bool
        var wasFocused: Bool
        var lastVerified: TimeInterval
    }
    private(set) var entries: [Entry] = []
    private let same: (Window, Window) -> Bool
    init(same: @escaping (Window, Window) -> Bool) { self.same = same }

    mutating func recordAccepted(_ window: Window, state: DockNativeWindowState, wasFocused: Bool, now: TimeInterval) {
        guard state != .gone else { return }
        if let index = entries.firstIndex(where: { same($0.window, window) }) {
            entries[index].confirmed = entries[index].confirmed || state == .minimized
            entries[index].wasFocused = entries[index].wasFocused || wasFocused
            entries[index].lastVerified = now
        } else {
            entries.append(Entry(window: window, acceptedAt: now, confirmed: state == .minimized, wasFocused: wasFocused, lastVerified: now))
        }
    }

    /// A manually/native-restored or closed window is removed. Unknown/invalid
    /// AX data never authorizes a restoration; transient failures can retry next click.
    @discardableResult mutating func reconcile(now: TimeInterval, state: (Window) -> DockNativeWindowState) -> Bool {
        var restorable = false
        entries = entries.compactMap { old in
            var entry = old
            switch state(entry.window) {
            case .minimized:
                entry.confirmed = true; entry.lastVerified = now; restorable = true
                return entry
            case .visible:
                if !entry.confirmed, now - entry.acceptedAt < 0.7 { restorable = true; return entry }
                return nil
            case .gone: return nil
            case .unavailable:
                // Keep a confirmed entry through a brief AX outage, but never write to it without a new valid read.
                if entry.confirmed, now - entry.lastVerified < 30 { restorable = true; return entry }
                if !entry.confirmed, now - entry.acceptedAt < 0.7 { restorable = true; return entry }
                return nil
            }
        }
        return restorable
    }

    mutating func forget(_ window: Window) { entries.removeAll { same($0.window, window) } }
}

/// Only matching public CG window geometry is used to constrain minimization to
/// this Space. No Screen Recording permission, screenshot or private CGS API.
enum DockNativeWindowPolicy {
    static func matchesVisibleFrame(_ bounds: CGRect, visibleFrames: [CGRect], tolerance: CGFloat = 10) -> Bool {
        guard bounds.width > 1, bounds.height > 1 else { return false }
        return visibleFrames.contains { candidate in
            abs(candidate.minX - bounds.minX) <= tolerance && abs(candidate.minY - bounds.minY) <= tolerance
                && abs(candidate.width - bounds.width) <= tolerance && abs(candidate.height - bounds.height) <= tolerance
        }
    }
    static func unambiguousCurrentSpace(frame: CGRect, candidateFrames: [CGRect], visibleFrames: [CGRect]) -> Bool {
        let candidates = candidateFrames.filter { matchesVisibleFrame(frame, visibleFrames: [$0]) }.count
        let onscreen = visibleFrames.filter { matchesVisibleFrame(frame, visibleFrames: [$0]) }.count
        return candidates > 0 && onscreen >= candidates
    }
    static func canMinimize(standard: Bool, minimized: DockNativeWindowState, fullScreen: Bool, frame: CGRect?, visibleFrames: [CGRect]) -> Bool {
        standard && minimized == .visible && !fullScreen && frame.map { matchesVisibleFrame($0, visibleFrames: visibleFrames) } == true
    }
    static func permitsHide(bundleIdentifier: String?, explicitlyRequested: Bool, fallbackEnabled: Bool, allEligibleUnsupported: Bool) -> Bool {
        guard let bundleIdentifier, bundleIdentifier.lowercased() != "com.apple.finder" else { return false }
        return explicitlyRequested || (fallbackEnabled && allEligibleUnsupported)
    }
}

enum DockWindowActionExecutor {
    private static let fullScreenAttribute = "AXFullScreen"
    private static let standardSubroles: Set<String> = [kAXStandardWindowSubrole]
    private static let maxWindows = 64

    static func visibleWindowFrames(for pid: pid_t) -> [CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return windowList.compactMap { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let dict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary), bounds.width > 1, bounds.height > 1 else { return nil }
            return bounds
        }
    }

    static func minimizedState(_ window: AXUIElement) -> DockNativeWindowState {
        AXUIElementSetMessagingTimeout(window, 0.15)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value)
        if status == .invalidUIElement { return .gone }
        guard status == .success, let flag = value as? NSNumber else { return .unavailable }
        return flag.boolValue ? .minimized : .visible
    }

    /// Runs `body` on the main thread. A background queue may wait for main,
    /// but a caller already on main never waits on itself (no deadlock).
    static func onMainThread<T>(_ body: () -> T) -> T {
        if Thread.isMainThread { return body() }
        return DispatchQueue.main.sync(execute: body)
    }

    static func isOwnProcess(_ pid: pid_t) -> Bool { pid == getpid() }

    static func perform(_ behavior: DockClickBehavior, on app: NSRunningApplication, fallbackToHide: Bool,
                        ledger: inout DockMinimizeLedger<AXUIElement>, shouldProceed: () -> Bool) -> Bool {
        // Never send in-process AX writes to Finder X from a background queue.
        // Callers that target Finder X use `performOwn` with a window-number ledger.
        if isOwnProcess(app.processIdentifier), behavior != .hideApplication { return false }
        return performExternal(behavior, on: app, fallbackToHide: fallbackToHide, ledger: &ledger, shouldProceed: shouldProceed)
    }

    private static func performExternal(_ behavior: DockClickBehavior, on app: NSRunningApplication, fallbackToHide: Bool,
                        ledger: inout DockMinimizeLedger<AXUIElement>, shouldProceed: () -> Bool) -> Bool {
        guard shouldProceed(), !app.isTerminated else { return false }
        let visible = visibleWindowFrames(for: app.processIdentifier)
        guard !visible.isEmpty else { return false }
        if behavior == .hideApplication {
            guard DockNativeWindowPolicy.permitsHide(bundleIdentifier: app.bundleIdentifier, explicitlyRequested: true,
                                                    fallbackEnabled: false, allEligibleUnsupported: false), shouldProceed() else { return false }
            return app.hide()
        }
        let element = makeAXApp(app.processIdentifier)
        guard let windows = windows(of: element), !windows.isEmpty else { return false }
        let focused = copyElement(kAXFocusedWindowAttribute, from: element)
        // Keep the focused window until last, so native focus does not move away early.
        let ordered = windows.sorted { a, b in
            let af = focused.map { CFEqual(a, $0) } ?? false, bf = focused.map { CFEqual(b, $0) } ?? false
            return !af && bf
        }
        var eligible = 0
        var unsupported = 0
        var safeFallback = windows.count < maxWindows
        var candidates: [(window: AXUIElement, rect: CGRect)] = []
        for window in ordered {
            guard shouldProceed() else { return false }
            AXUIElementSetMessagingTimeout(window, 0.15)
            guard isStandard(window), minimizedState(window) == .visible,
                  copyBool(fullScreenAttribute, from: window) != true,
                  let rect = frame(of: window), DockNativeWindowPolicy.matchesVisibleFrame(rect, visibleFrames: visible) else {
                safeFallback = false; continue
            }
            candidates.append((window, rect))
        }
        let candidateFrames = candidates.map(\.rect)
        var accepted = false
        for candidate in candidates {
            guard shouldProceed() else { return accepted }
            let window = candidate.window
            guard DockNativeWindowPolicy.unambiguousCurrentSpace(frame: candidate.rect, candidateFrames: candidateFrames, visibleFrames: visible) else {
                safeFallback = false; continue
            }
            eligible += 1
            // NSRunningApplication.hide is a different operation, never a Stage Manager workaround.
            var settable = DarwinBoolean(false)
            let capability = AXUIElementIsAttributeSettable(window, kAXMinimizedAttribute as CFString, &settable)
            if capability == .success, !settable.boolValue { unsupported += 1; continue }
            if capability == .attributeUnsupported || capability == .notImplemented { unsupported += 1; continue }
            guard capability == .success, settable.boolValue, shouldProceed(), minimizedState(window) == .visible else { safeFallback = false; continue }
            guard AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success else {
                safeFallback = false; continue
            }
            let now = ProcessInfo.processInfo.systemUptime
            ledger.recordAccepted(window, state: minimizedState(window), wasFocused: focused.map { CFEqual(window, $0) } ?? false, now: now)
            accepted = true
        }
        if !accepted, safeFallback, eligible > 0, eligible == unsupported,
           DockNativeWindowPolicy.permitsHide(bundleIdentifier: app.bundleIdentifier, explicitlyRequested: false,
                fallbackEnabled: fallbackToHide, allEligibleUnsupported: true), shouldProceed() { return app.hide() }
        return accepted
    }

    static func restore(on app: NSRunningApplication, ledger: inout DockMinimizeLedger<AXUIElement>, shouldProceed: () -> Bool) -> Bool {
        if isOwnProcess(app.processIdentifier) { return false }
        guard shouldProceed(), !app.isTerminated else { return false }
        let entries = ledger.entries
        var accepted = false
        var focused: AXUIElement?
        for entry in entries {
            guard shouldProceed() else { break }
            let state = minimizedState(entry.window)
            if state == .gone || (state == .visible && entry.confirmed) { ledger.forget(entry.window); continue }
            guard state == .minimized else { continue }
            var pid: pid_t = 0
            guard AXUIElementGetPid(entry.window, &pid) == .success, pid == app.processIdentifier else { ledger.forget(entry.window); continue }
            var settable = DarwinBoolean(false)
            guard AXUIElementIsAttributeSettable(entry.window, kAXMinimizedAttribute as CFString, &settable) == .success,
                  settable.boolValue, shouldProceed() else { continue }
            if AXUIElementSetAttributeValue(entry.window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success {
                accepted = true
                // A later native click/animation may complete this transition; leave the
                // ledger only if AX still reports minimized or cannot yet answer.
                if minimizedState(entry.window) == .visible { ledger.forget(entry.window) }
                if entry.wasFocused { focused = entry.window }
            }
        }
        if accepted, shouldProceed() {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier { _ = app.activate(options: []) }
            if let focused, shouldProceed(), minimizedState(focused) == .visible { _ = AXUIElementPerformAction(focused, kAXRaiseAction as CFString) }
        }
        return accepted
    }

    // MARK: Finder X's own windows (native AppKit, main thread only)

    /// Windows Finder X itself may minimize from a Dock click: ordinary titled,
    /// miniaturizable document windows. Panels, sheets and fullscreen windows are excluded.
    static func isManageableOwnWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled) && window.sheetParent == nil
    }

    static func ownWindowState(_ windowNumber: Int) -> DockNativeWindowState {
        guard let window = NSApp.windows.first(where: { $0.windowNumber == windowNumber }) else { return .gone }
        return window.isMiniaturized ? .minimized : .visible
    }

    /// Cocoa frame converted to the top-left CG coordinate space used by CGWindowList bounds.
    static func cgFrame(of window: NSWindow) -> CGRect {
        let frame = window.frame
        let primaryTop = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.maxY
            ?? NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Minimizes Finder X's own visible windows with `NSWindow.miniaturize`.
    /// Must be called with the own-window ledger; never touches Accessibility.
    static func performOwn(_ behavior: DockClickBehavior, fallbackToHide: Bool,
                           ledger: inout DockMinimizeLedger<Int>, shouldProceed: () -> Bool) -> Bool {
        var local = ledger
        let accepted = onMainThread { () -> (Bool, DockMinimizeLedger<Int>) in
            var ledger = local
            let ok = performOwnOnMain(behavior, fallbackToHide: fallbackToHide, ledger: &ledger, shouldProceed: shouldProceed)
            return (ok, ledger)
        }
        local = accepted.1
        ledger = local
        return accepted.0
    }

    private static func performOwnOnMain(_ behavior: DockClickBehavior, fallbackToHide: Bool,
                                         ledger: inout DockMinimizeLedger<Int>, shouldProceed: () -> Bool) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard shouldProceed() else { return false }
        if behavior == .hideApplication {
            guard DockNativeWindowPolicy.permitsHide(bundleIdentifier: Bundle.main.bundleIdentifier, explicitlyRequested: true,
                                                    fallbackEnabled: false, allEligibleUnsupported: false), shouldProceed() else { return false }
            NSApp.hide(nil)
            return true
        }
        let visible = visibleWindowFrames(for: getpid())
        guard !visible.isEmpty else { return false }
        let focused = NSApp.keyWindow ?? NSApp.mainWindow
        let windows = NSApp.windows.filter { isManageableOwnWindow($0) && $0.windowNumber > 0 }
        // Keep the focused window until last, so native focus does not move away early.
        let ordered = windows.sorted { a, b in (a !== focused) && (b === focused) }
        var eligible = 0
        var unsupported = 0
        var safeFallback = windows.count < maxWindows
        var candidates: [(window: NSWindow, rect: CGRect)] = []
        for window in ordered.prefix(maxWindows) {
            guard shouldProceed() else { return false }
            let rect = cgFrame(of: window)
            guard window.isVisible, !window.isMiniaturized, !window.styleMask.contains(.fullScreen),
                  DockNativeWindowPolicy.matchesVisibleFrame(rect, visibleFrames: visible) else {
                safeFallback = false; continue
            }
            candidates.append((window, rect))
        }
        let candidateFrames = candidates.map(\.rect)
        var accepted = false
        for candidate in candidates {
            guard shouldProceed() else { return accepted }
            let window = candidate.window
            guard DockNativeWindowPolicy.unambiguousCurrentSpace(frame: candidate.rect, candidateFrames: candidateFrames, visibleFrames: visible) else {
                safeFallback = false; continue
            }
            eligible += 1
            guard window.styleMask.contains(.miniaturizable) else { unsupported += 1; continue }
            guard shouldProceed(), window.isVisible, !window.isMiniaturized else { safeFallback = false; continue }
            let number = window.windowNumber
            window.miniaturize(nil)
            let now = ProcessInfo.processInfo.systemUptime
            ledger.recordAccepted(number, state: window.isMiniaturized ? .minimized : .visible,
                                  wasFocused: window === focused, now: now)
            accepted = true
        }
        if !accepted, safeFallback, eligible > 0, eligible == unsupported,
           DockNativeWindowPolicy.permitsHide(bundleIdentifier: Bundle.main.bundleIdentifier, explicitlyRequested: false,
                fallbackEnabled: fallbackToHide, allEligibleUnsupported: true), shouldProceed() {
            NSApp.hide(nil)
            return true
        }
        return accepted
    }

    static func restoreOwn(ledger: inout DockMinimizeLedger<Int>, shouldProceed: () -> Bool) -> Bool {
        let snapshot = ledger
        let result = onMainThread { () -> (Bool, DockMinimizeLedger<Int>) in
            var ledger = snapshot
            let ok = restoreOwnOnMain(ledger: &ledger, shouldProceed: shouldProceed)
            return (ok, ledger)
        }
        ledger = result.1
        return result.0
    }

    private static func restoreOwnOnMain(ledger: inout DockMinimizeLedger<Int>, shouldProceed: () -> Bool) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard shouldProceed() else { return false }
        let entries = ledger.entries
        var accepted = false
        var focused: NSWindow?
        for entry in entries {
            guard shouldProceed() else { break }
            let state = ownWindowState(entry.window)
            if state == .gone || (state == .visible && entry.confirmed) { ledger.forget(entry.window); continue }
            guard state == .minimized,
                  let window = NSApp.windows.first(where: { $0.windowNumber == entry.window }),
                  shouldProceed() else { continue }
            window.deminiaturize(nil)
            accepted = true
            if !window.isMiniaturized { ledger.forget(entry.window) }
            if entry.wasFocused { focused = window }
        }
        if accepted, shouldProceed() {
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
            if let focused, shouldProceed(), !focused.isMiniaturized { focused.makeKeyAndOrderFront(nil) }
        }
        return accepted
    }

    static func reconcileOwn(ledger: inout DockMinimizeLedger<Int>, now: TimeInterval) -> Bool {
        let snapshot = ledger
        let result = onMainThread { () -> (Bool, DockMinimizeLedger<Int>) in
            var ledger = snapshot
            let ok = ledger.reconcile(now: now, state: ownWindowState)
            return (ok, ledger)
        }
        ledger = result.1
        return result.0
    }

    static func makeAXApp(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }
    static func windows(of element: AXUIElement) -> [AXUIElement]? {
        var count: CFIndex = 0
        if AXUIElementGetAttributeValueCount(element, kAXWindowsAttribute as CFString, &count) == .success, count >= 0 {
            if count == 0 { return [] }
            var values: CFArray?
            if AXUIElementCopyAttributeValues(element, kAXWindowsAttribute as CFString, 0, min(count, maxWindows), &values) == .success,
               let result = values as? [AXUIElement] { return result }
        }
        // Some app accessibility implementations expose an array but do not
        // implement the counted read. Keep the same bounded processing policy.
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        return Array(windows.prefix(maxWindows))
    }
    static func isStandard(_ window: AXUIElement) -> Bool { copyString(kAXSubroleAttribute, from: window).map(standardSubroles.contains) ?? false }
    static func copyString(_ attribute: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
    private static func copyElement(_ attribute: String, from element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    private static func copyBool(_ attribute: String, from element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }
    static func frame(of element: AXUIElement) -> CGRect? {
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, dimensions = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
}

// MARK: - Passive event intake and serial AX work

/// AX queries can take hundreds of milliseconds. Keep them off both the main
/// thread and the passive event-tap run loop. The generation is checked again at
/// each mutation so disabling the feature invalidates already queued actions.
private final class DockClickWorker: @unchecked Sendable {
    private struct LastTriggerRecord { let timestamp: TimeInterval; let intent: DockMouseDownIntent }
    private let queue = DispatchQueue(label: "com.local.FinderX.dockClick.ax", qos: .userInitiated)
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var clickGeneration: UInt64 = 0
    private var suspended = false
    private var observedFrontmost: DockRunningAppSnapshot?
    private var observedActivationTime: TimeInterval = 0
    private var config = DockClickPolicyConfig()
    private let inspector = DockAXInspector()
    private var pendingDown: DockMouseDownRecord?
    private var lastTriggeredByPID: [pid_t: LastTriggerRecord] = [:]
    private struct ProcessLedger { let process: DockRunningAppSnapshot; var ledger: DockMinimizeLedger<AXUIElement> }
    private var minimizedByPID: [pid_t: ProcessLedger] = [:]
    /// Finder X's own minimized windows, tracked by `NSWindow.windowNumber` (never AX handles).
    private var ownMinimized = DockMinimizeLedger<Int>(same: ==)
    private var pendingAction: DispatchWorkItem?

    func configure(_ next: DockClickPolicyConfig) {
        lock.lock()
        let changed = config != next
        if changed { generation &+= 1 }
        config = next
        lock.unlock()
        if changed {
            queue.async { [self] in
                pendingDown = nil
                pendingAction?.cancel(); pendingAction = nil
                if !next.isEnabled { lastTriggeredByPID.removeAll(); minimizedByPID.removeAll(); ownMinimized = DockMinimizeLedger<Int>(same: ==) }
            }
        }
    }

    func observeActiveApp(_ app: NSRunningApplication?) {
        let snapshot = app.map(Self.snapshot)
        lock.lock(); defer { lock.unlock() }
        if let snapshot, let old = observedFrontmost, snapshot.isSameProcess(as: old) { return }
        if snapshot == nil, observedFrontmost == nil { return }
        observedFrontmost = snapshot
        observedActivationTime = ProcessInfo.processInfo.systemUptime
    }

    func setSuspended(_ value: Bool) {
        lock.lock()
        let changed = suspended != value
        if changed { generation &+= 1; suspended = value }
        lock.unlock()
        if changed {
            queue.async { [self] in pendingDown = nil; pendingAction?.cancel(); pendingAction = nil }
        }
    }

    func invalidate(pid: pid_t? = nil) {
        if pid == nil {
            lock.lock(); generation &+= 1; lock.unlock()
        }
        queue.async { [self] in
            if let pid {
                lastTriggeredByPID.removeValue(forKey: pid); minimizedByPID.removeValue(forKey: pid)
                if pid == getpid() { ownMinimized = DockMinimizeLedger<Int>(same: ==) }
            }
            else { inspector.invalidateCache(); pendingDown = nil; pendingAction?.cancel(); pendingAction = nil }
        }
    }

    private func active(_ token: UInt64, click: UInt64? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return !suspended && config.isEnabled && generation == token && (click == nil || clickGeneration == click)
    }

    func receive(type: CGEventType, point: CGPoint, modifiers: DockClickModifierMask, count: Int64) {
        let timestamp = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if type == .leftMouseDown { clickGeneration &+= 1 }
        let policy = config, token = generation, click = clickGeneration, isSuspended = suspended
        let observed = observedFrontmost, activatedAt = observedActivationTime
        lock.unlock()
        guard policy.isEnabled, !isSuspended else { return }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            queue.async { [self] in pendingDown = nil }
            return
        }
        let isDown = type == .leftMouseDown
        guard isDown || type == .leftMouseUp else { return }
        // Capture the pre-click frontmost identity on the passive tap, before its
        // asynchronous AX probe could observe the Dock's native activation.
        let nearEdge = isDown && DockClickDecisionPolicy.isNearAnyScreenEdge(point: point, screenBounds: DockAXInspector.activeDisplayBounds())
        let currentFront = nearEdge ? NSWorkspace.shared.frontmostApplication.map(Self.snapshot) : nil
        let front = DockClickDecisionPolicy.establishedFrontmost(current: currentFront, observed: observed, activatedAt: activatedAt, eventTime: timestamp)
        let running = nearEdge ? NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map(Self.snapshot) : []
        let frontAtRelease = isDown ? nil : NSWorkspace.shared.frontmostApplication?.processIdentifier
        queue.async { [self] in
            guard active(token, click: click) else { return }
            if isDown {
                pendingDown = nil
                guard nearEdge, modifiers.intersection(.anyBlocking).isEmpty,
                      ProcessInfo.processInfo.systemUptime - timestamp < 0.7,
                      let item = inspector.dockItem(at: point), item.isApplicationDockItem, item.isRunning else { return }
                guard let clicked = DockClickDecisionPolicy.uniquelyResolve(item, running: running) else { return }
                let pid = clicked.processIdentifier
                var hasOwnedMinimized = false
                if pid == getpid() {
                    let hadOwnedWindows = !ownMinimized.entries.isEmpty
                    hasOwnedMinimized = DockWindowActionExecutor.reconcileOwn(ledger: &ownMinimized, now: timestamp)
                    if policy.behavior == .minimizeWindows,
                       DockClickDecisionPolicy.suppressMinimizeAfterLedgerReconcile(hadOwnedWindows: hadOwnedWindows, stillOwned: hasOwnedMinimized) {
                        return
                    }
                } else if var tracked = minimizedByPID[pid] {
                    if tracked.process.isSameProcess(as: clicked) {
                        let hadOwnedWindows = !tracked.ledger.entries.isEmpty
                        hasOwnedMinimized = tracked.ledger.reconcile(now: timestamp, state: DockWindowActionExecutor.minimizedState)
                        if tracked.ledger.entries.isEmpty { minimizedByPID.removeValue(forKey: pid) }
                        else { minimizedByPID[pid] = tracked }
                        if policy.behavior == .minimizeWindows,
                           DockClickDecisionPolicy.suppressMinimizeAfterLedgerReconcile(hadOwnedWindows: hadOwnedWindows, stillOwned: hasOwnedMinimized) {
                            return
                        }
                    } else { minimizedByPID.removeValue(forKey: pid); lastTriggeredByPID.removeValue(forKey: pid) }
                }
                let decision = DockClickDecisionPolicy.evaluateMouseDown(location: point, timestamp: timestamp, clickCount: count,
                    modifiers: modifiers, dockItem: item, frontmostApp: front, clickedApp: clicked,
                    hasVisibleWindow: !DockWindowActionExecutor.visibleWindowFrames(for: pid).isEmpty, hasMinimizedWindow: hasOwnedMinimized, config: policy)
                if case .success(let record) = decision { pendingDown = record }
            } else {
                guard let down = pendingDown else { return }
                pendingDown = nil
                guard ProcessInfo.processInfo.systemUptime - timestamp < 0.7,
                      timestamp - down.timestamp <= policy.maxClickDuration,
                      hypot(point.x - down.location.x, point.y - down.location.y) <= policy.maxDragDistance else { return }
                guard let releaseItem = inspector.dockItem(at: point),
                      let releaseTarget = DockClickDecisionPolicy.uniquelyResolve(releaseItem, running: NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map(Self.snapshot)),
                      releaseTarget.isSameProcess(as: down.targetApp) else { return }
                let last = lastTriggeredByPID[down.targetApp.processIdentifier]
                let decision = DockClickDecisionPolicy.evaluateMouseUp(downRecord: down, upLocation: point, upTimestamp: timestamp,
                    modifiers: modifiers, releaseDockItem: releaseItem, lastTriggeredTimestamp: last?.timestamp,
                    lastTriggeredIntent: last?.intent, config: policy)
                switch decision {
                case .perform(let target, let behavior):
                    schedule(target: target, behavior: behavior, fallback: policy.fallbackToHideWhenUnminimizable, token: token, click: click, frontAtRelease: frontAtRelease, timestamp: timestamp)
                case .restoreMinimized(let target):
                    schedule(target: target, behavior: nil, fallback: false, token: token, click: click, frontAtRelease: frontAtRelease, timestamp: timestamp)
                case .ignore: break
                }
            }
        }
    }

    private func schedule(target: DockRunningAppSnapshot, behavior: DockClickBehavior?, fallback: Bool, token: UInt64, click: UInt64, frontAtRelease: pid_t?, timestamp: TimeInterval, retrying: Bool = false) {
        pendingAction?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.active(token, click: click), ProcessInfo.processInfo.systemUptime - timestamp < 0.8,
                  let app = NSRunningApplication(processIdentifier: target.processIdentifier), !app.isTerminated,
                  target.isSameProcess(as: Self.snapshot(app)) else { return }
            let valid = { self.active(token, click: click) && !app.isTerminated && ProcessInfo.processInfo.systemUptime - timestamp < 1.6 }
            let pid = target.processIdentifier
            if pid == getpid() {
                self.performOwnSchedule(behavior: behavior, fallback: fallback, valid: valid, frontAtRelease: frontAtRelease,
                                        target: target, token: token, click: click, timestamp: timestamp, retrying: retrying)
                return
            }
            var tracked = self.minimizedByPID[pid] ?? ProcessLedger(process: target, ledger: DockMinimizeLedger(same: { CFEqual($0, $1) }))
            guard tracked.process.isSameProcess(as: target) else { self.minimizedByPID.removeValue(forKey: pid); return }
            let accepted: Bool
            if let behavior {
                guard valid(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                accepted = DockWindowActionExecutor.perform(behavior, on: app, fallbackToHide: fallback, ledger: &tracked.ledger, shouldProceed: valid)
            } else {
                // Native Dock may already have restored one owned window. Never discard the other handles or touch manually minimized windows.
                let currentFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
                guard currentFront == pid || currentFront == frontAtRelease else { return }
                guard tracked.ledger.reconcile(now: ProcessInfo.processInfo.systemUptime, state: DockWindowActionExecutor.minimizedState) else {
                    if tracked.ledger.entries.isEmpty { self.minimizedByPID.removeValue(forKey: pid) }
                    return
                }
                accepted = DockWindowActionExecutor.restore(on: app, ledger: &tracked.ledger, shouldProceed: valid)
            }
            if tracked.ledger.entries.isEmpty { self.minimizedByPID.removeValue(forKey: pid) }
            else { self.minimizedByPID[pid] = tracked }
            if accepted { self.lastTriggeredByPID[pid] = LastTriggerRecord(timestamp: timestamp, intent: behavior == nil ? .restoreMinimized : .minimizeOrHide) }
            else if behavior == nil, !retrying, !tracked.ledger.entries.isEmpty, valid() {
                self.schedule(target: target, behavior: nil, fallback: false, token: token, click: click,
                    frontAtRelease: frontAtRelease, timestamp: timestamp, retrying: true)
            }
        }
        pendingAction = work
        queue.asyncAfter(deadline: .now() + (retrying ? 0.12 : 0.045), execute: work)
    }

    /// Same minimize/restore bookkeeping as other apps, but Finder X's own
    /// windows are changed on the main thread with native `NSWindow` APIs.
    private func performOwnSchedule(behavior: DockClickBehavior?, fallback: Bool, valid: @escaping () -> Bool,
                                    frontAtRelease: pid_t?, target: DockRunningAppSnapshot, token: UInt64, click: UInt64,
                                    timestamp: TimeInterval, retrying: Bool) {
        let pid = getpid()
        let accepted: Bool
        if let behavior {
            guard valid(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            if behavior == .hideApplication {
                accepted = DockWindowActionExecutor.onMainThread {
                    guard valid() else { return false }
                    NSApp.hide(nil)
                    return true
                }
            } else {
                accepted = DockWindowActionExecutor.performOwn(behavior, fallbackToHide: fallback, ledger: &ownMinimized, shouldProceed: valid)
            }
        } else {
            let currentFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard currentFront == pid || currentFront == frontAtRelease else { return }
            guard DockWindowActionExecutor.reconcileOwn(ledger: &ownMinimized, now: ProcessInfo.processInfo.systemUptime) else { return }
            accepted = DockWindowActionExecutor.restoreOwn(ledger: &ownMinimized, shouldProceed: valid)
        }
        if accepted { lastTriggeredByPID[pid] = LastTriggerRecord(timestamp: timestamp, intent: behavior == nil ? .restoreMinimized : .minimizeOrHide) }
        else if behavior == nil, !retrying, !ownMinimized.entries.isEmpty, valid() {
            schedule(target: target, behavior: nil, fallback: false, token: token, click: click,
                     frontAtRelease: frontAtRelease, timestamp: timestamp, retrying: true)
        }
    }

    private static func snapshot(_ app: NSRunningApplication) -> DockRunningAppSnapshot {
        DockRunningAppSnapshot(processIdentifier: app.processIdentifier, bundleIdentifier: app.bundleIdentifier,
            bundleURL: app.bundleURL, localizedName: app.localizedName, isHidden: app.isHidden, launchDate: app.launchDate)
    }
}

/// A listen-only tap never consumes system clicks. Its separate RunLoop stays
/// responsive even when Finder X is laying out panes, drawing, or waiting for AX.
private final class DockClickTapRunner: @unchecked Sendable {
    let worker: DockClickWorker
    private let lock = NSLock()
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var stopped = false
    init(worker: DockClickWorker) { self.worker = worker }
    func start(completion: @escaping @Sendable (Bool) -> Void) {
        let thread = Thread { [self] in
            Thread.current.name = "com.local.FinderX.DockClickEventTap"
            let mask = (CGEventMask(1) << CGEventType.leftMouseDown.rawValue) | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                eventsOfInterest: mask, callback: { _, type, event, refcon in
                    if let refcon {
                        let runner = Unmanaged<DockClickTapRunner>.fromOpaque(refcon).takeUnretainedValue()
                        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { runner.reenable() }
                        runner.worker.receive(type: type, point: event.location, modifiers: DockClickModifierMask(cgEventFlags: event.flags),
                            count: event.getIntegerValueField(.mouseEventClickState))
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: refcon) else { completion(false); return }
            let loop = CFRunLoopGetCurrent()
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            lock.lock()
            if stopped { lock.unlock(); CFMachPortInvalidate(tap); completion(false); return }
            self.tap = tap; runLoop = loop
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            lock.unlock()
            completion(true)
            CFRunLoopRun()
            CFRunLoopRemoveSource(loop, source, .commonModes)
            CFMachPortInvalidate(tap)
        }
        thread.qualityOfService = .userInitiated
        thread.start()
    }
    func reenable() {
        lock.lock(); defer { lock.unlock() }
        if !stopped, let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }
    func stop() {
        lock.lock(); defer { lock.unlock() }
        stopped = true
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let runLoop { CFRunLoopStop(runLoop); CFRunLoopWakeUp(runLoop) }
        tap = nil; runLoop = nil
    }
}

// MARK: - Service Singleton

@MainActor
final class DockClickMinimizeService {
    static let shared = DockClickMinimizeService()
    static let statusDidChange = Notification.Name("FinderX.dockClickMinimizeStatusDidChange")
    private let worker = DockClickWorker()
    private var runner: DockClickTapRunner?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var generation: UInt64 = 0
    private var systemAsleep = false, screenAsleep = false, sessionInactive = false
    private var paused: Bool { systemAsleep || screenAsleep || sessionInactive }
    private(set) var isRunning = false {
        didSet { if isRunning != oldValue { NotificationCenter.default.post(name: Self.statusDidChange, object: nil) } }
    }
    private init() {}

    func syncRunningState() {
        let s = AppSettings.shared
        let permitted = PermissionManager.isGranted(.accessibility)
        let excluded = Set(s.dockClickExcludedApps.compactMap { $0.bundleIdentifier?.lowercased() })
        DockHoverWindowListService.shared.configure(enabled: permitted && s.dockHoverWindowListEnabled, excluded: excluded,
            showChromeProfiles: s.dockHoverChromeProfileLabelsEnabled)
        guard s.dockClickMinimizeEnabled, permitted else { stopClick(); return }
        worker.configure(DockClickPolicyConfig(isEnabled: true, behavior: s.dockClickBehavior,
            fallbackToHideWhenUnminimizable: s.dockClickFallbackToHide,
            excludedBundleIdentifiers: excluded))
        installWorkspaceObservers()
        guard !paused else { suspendClick(); return }
        worker.setSuspended(false)
        guard runner == nil else { return }
        worker.observeActiveApp(NSWorkspace.shared.frontmostApplication)
        generation &+= 1
        let token = generation
        let newRunner = DockClickTapRunner(worker: worker)
        runner = newRunner
        newRunner.start { [weak self] success in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { newRunner.stop(); return }
                self.isRunning = success
                if !success { self.runner = nil }
            }
        }
    }

    func stop() {
        DockHoverWindowListService.shared.stop()
        stopClick()
    }

    private func stopClick() {
        generation &+= 1
        worker.configure(DockClickPolicyConfig())
        worker.setSuspended(false)
        runner?.stop(); runner = nil
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        systemAsleep = false; screenAsleep = false; sessionInactive = false
        isRunning = false
    }

    private func suspendClick() {
        // Invalidate gestures immediately, but retain the exact ledger of windows
        // we previously minimized so the next awake click can still restore them.
        generation &+= 1
        worker.setSuspended(true)
        worker.invalidate()
        runner?.stop(); runner = nil
        isRunning = false
    }

    private func installWorkspaceObservers() {
        guard workspaceObservers.isEmpty else { return }
        let nc = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.didTerminateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didActivateApplicationNotification]
        for name in names {
            workspaceObservers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { self?.workspaceChanged(note) }
            })
        }
    }

    private func workspaceChanged(_ note: Notification) {
        switch note.name {
        case NSWorkspace.willSleepNotification: systemAsleep = true
        case NSWorkspace.didWakeNotification: systemAsleep = false
        case NSWorkspace.screensDidSleepNotification: screenAsleep = true
        case NSWorkspace.screensDidWakeNotification: screenAsleep = false
        case NSWorkspace.sessionDidResignActiveNotification: sessionInactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionInactive = false; systemAsleep = false; screenAsleep = false
        case NSWorkspace.activeSpaceDidChangeNotification:
            worker.invalidate()
            return
        case NSWorkspace.didActivateApplicationNotification:
            worker.observeActiveApp(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication ?? NSWorkspace.shared.frontmostApplication)
            return
        case NSWorkspace.didTerminateApplicationNotification:
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { worker.invalidate(pid: app.processIdentifier) }
            return
        default: return
        }
        if paused { suspendClick() }
        else { syncRunningState() }
    }
}
