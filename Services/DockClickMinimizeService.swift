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
    var fallbackToHideWhenUnminimizable: Bool = true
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

        let isFrontmostMatch = frontmostApp.map { matches(dockItem: dockItem, runningApp: $0) } ?? false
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

        if isFrontmostMatch && hasVisibleWindow {
            guard clickCount == 1 else { return .failure(.notSingleClick) }
            guard !resolvedTarget.isHidden else { return .failure(.appAlreadyHidden) }
            return .success(DockMouseDownRecord(
                location: location,
                timestamp: timestamp,
                targetApp: resolvedTarget,
                dockItem: dockItem,
                intent: .minimizeOrHide
            ))
        }

        if !hasVisibleWindow && hasMinimizedWindow {
            return .success(DockMouseDownRecord(
                location: location,
                timestamp: timestamp,
                targetApp: resolvedTarget,
                dockItem: dockItem,
                intent: .restoreMinimized
            ))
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

@MainActor
private final class DockAXInspector {
    private static let dockBundleIdentifier = "com.apple.dock"
    private static let isApplicationRunningAttribute = "AXIsApplicationRunning"

    private var cachedDockPID: pid_t?
    private var cachedDockElement: AXUIElement?
    private var bundleIdentifierCache: [URL: String?] = [:]

    func activeDisplayBounds() -> [CGRect] {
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

    func dockItem(at point: CGPoint) -> DockItemSnapshot? {
        guard let dockElement = resolveDockElement() else { return nil }
        var hitElement: AXUIElement?
        var status = AXUIElementCopyElementAtPosition(dockElement, Float(point.x), Float(point.y), &hitElement)

        if status == .invalidUIElement || status == .cannotComplete {
            invalidateCache()
            guard let refreshed = resolveDockElement() else { return nil }
            status = AXUIElementCopyElementAtPosition(refreshed, Float(point.x), Float(point.y), &hitElement)
        }

        guard status == .success, let element = hitElement else { return nil }
        return extractDockItem(from: element)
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

    private func extractDockItem(from element: AXUIElement) -> DockItemSnapshot {
        let target = findDockItemAncestor(startingAt: element) ?? element
        let subrole = copyString(kAXSubroleAttribute, from: target)
        let title = copyString(kAXTitleAttribute, from: target)
        let isRunning = copyBool(Self.isApplicationRunningAttribute, from: target) ?? false
        let url = copyURL(kAXURLAttribute, from: target)
        let bundleID = url.flatMap { resolveBundleIdentifier(for: $0) }
        return DockItemSnapshot(
            title: title,
            bundleURL: url,
            resolvedBundleIdentifier: bundleID,
            isRunning: isRunning,
            subrole: subrole
        )
    }

    private func findDockItemAncestor(startingAt element: AXUIElement) -> AXUIElement? {
        var current: AXUIElement? = element
        for _ in 0..<4 {
            guard let node = current else { break }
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

private struct DockAppWindowState {
    let hasVisibleStandardWindow: Bool
    let hasMinimizedStandardWindow: Bool
}

@MainActor
private enum DockWindowActionExecutor {
    private static let fullScreenAttribute = "AXFullScreen"
    private static let minimizableSubroles: Set<String> = [
        kAXStandardWindowSubrole,
        kAXDialogSubrole,
        kAXFloatingWindowSubrole,
        kAXSystemFloatingWindowSubrole
    ]

    static func hasVisibleWindowOnCurrentSpace(for pid: pid_t) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in windowList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid else { continue }
            let layer = info[kCGWindowLayer as String] as? Int ?? -1
            guard layer == 0 else { continue }
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha > 0.01 else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width > 1, bounds.height > 1 else {
                continue
            }
            return true
        }
        return false
    }

    /// Combines AX window inspection with current-Space CGWindow visibility so helper/ghost
    /// layer-0 windows (common in Finder, Chrome, Electron, WeChat, etc.) never mask the fact
    /// that all real user windows are minimized.
    static func windowState(for pid: pid_t, cachedMinimizedWindows: [AXUIElement] = []) -> DockAppWindowState {
        let hasOnScreenCGWindow = hasVisibleWindowOnCurrentSpace(for: pid)
        let hasCachedMinimized = cachedMinimizedWindows.contains { copyBool(kAXMinimizedAttribute, from: $0) == true }

        let appElement = makeAXApp(pid)
        var windowsRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard status == .success, let windows = windowsRef as? [AXUIElement] else {
            return DockAppWindowState(
                hasVisibleStandardWindow: hasOnScreenCGWindow && !hasCachedMinimized,
                hasMinimizedStandardWindow: hasCachedMinimized
            )
        }

        var visibleCount = 0
        var minimizedCount = 0
        var fullscreenCount = 0

        for window in windows {
            if let subrole = copyString(kAXSubroleAttribute, from: window),
               !minimizableSubroles.contains(subrole) {
                continue
            }
            if copyBool(kAXMinimizedAttribute, from: window) == true {
                minimizedCount += 1
                continue
            }
            if copyBool(fullScreenAttribute, from: window) == true {
                fullscreenCount += 1
                continue
            }
            if let size = copySize(kAXSizeAttribute, from: window), (size.width <= 1 || size.height <= 1) {
                continue
            }
            visibleCount += 1
        }

        if hasCachedMinimized {
            minimizedCount = max(minimizedCount, 1)
        }

        let hasVisibleStandard = (visibleCount > 0 || fullscreenCount > 0) && hasOnScreenCGWindow
        return DockAppWindowState(
            hasVisibleStandardWindow: hasVisibleStandard,
            hasMinimizedStandardWindow: minimizedCount > 0
        )
    }

    /// Detects macOS Stage Manager ("台前调度"). When Stage Manager is active, `AXMinimized = true`
    /// tucks windows into Stage Manager's left strip without reporting `AXMinimized == true` and leaves
    /// the app frontmost, so clicking the Dock icon again triggers a native Stage Manager restore that
    /// collides with a second minimize ("pops briefly then disappears"). Using `app.hide()` avoids this
    /// completely and lets Dock + Stage Manager restore the stage natively on the next click.
    static var isStageManagerEnabled: Bool {
        if let value = CFPreferencesCopyAppValue("GloballyEnabled" as CFString, "com.apple.WindowManager" as CFString) as? NSNumber {
            return value.boolValue
        }
        return false
    }

    @discardableResult
    static func perform(
        _ behavior: DockClickBehavior,
        on app: NSRunningApplication,
        fallbackToHide: Bool,
        cachedMinimizedWindows: [AXUIElement] = []
    ) -> [AXUIElement] {
        let state = windowState(for: app.processIdentifier, cachedMinimizedWindows: cachedMinimizedWindows)
        guard state.hasVisibleStandardWindow else { return [] }
        let effectiveBehavior: DockClickBehavior
        if behavior == .minimizeWindows && isStageManagerEnabled {
            effectiveBehavior = .hideApplication
            DebugLog.info("DockClick", "Stage Manager active: using hide() for \(app.localizedName ?? "unknown") so next Dock click restores natively")
        } else {
            effectiveBehavior = behavior
        }
        switch effectiveBehavior {
        case .hideApplication:
            _ = app.hide()
            return []
        case .minimizeWindows:
            return minimizeVisibleWindows(of: app, fallbackToHide: fallbackToHide)
        }
    }

    @discardableResult
    static func restoreMinimizedWindows(
        of app: NSRunningApplication,
        cachedWindows: [AXUIElement] = []
    ) -> [AXUIElement] {
        if app.isHidden {
            _ = app.unhide()
        }
        let appElement = makeAXApp(app.processIdentifier)
        var candidates: [AXUIElement] = []

        var windowsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
           let axWindows = windowsRef as? [AXUIElement] {
            for window in axWindows {
                if let subrole = copyString(kAXSubroleAttribute, from: window),
                   !minimizableSubroles.contains(subrole) {
                    continue
                }
                if copyBool(kAXMinimizedAttribute, from: window) == true {
                    candidates.append(window)
                }
            }
        }

        for cached in cachedWindows {
            let alreadyIncluded = candidates.contains { CFEqual($0, cached) }
            if !alreadyIncluded, copyBool(kAXMinimizedAttribute, from: cached) == true {
                candidates.append(cached)
            }
        }

        var restoredWindows: [AXUIElement] = []
        for window in candidates {
            if AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success {
                restoredWindows.append(window)
            }
        }

        _ = AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        _ = app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])

        for (index, window) in restoredWindows.enumerated() {
            if index == 0 {
                _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            }
            _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }

        if restoredWindows.isEmpty, let bundleURL = app.bundleURL {
            let openConfig = NSWorkspace.OpenConfiguration()
            openConfig.activates = true
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: openConfig, completionHandler: nil)
        }

        return restoredWindows
    }

    private static func makeAXApp(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }

    static func raiseRestoredWindows(_ windows: [AXUIElement], of app: NSRunningApplication) {
        guard !app.isTerminated else { return }
        let appElement = makeAXApp(app.processIdentifier)
        _ = AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        _ = app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        for (index, window) in windows.enumerated() {
            if index == 0 {
                _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            }
            _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
    }

    private static func minimizeVisibleWindows(of app: NSRunningApplication, fallbackToHide: Bool) -> [AXUIElement] {
        let appElement = makeAXApp(app.processIdentifier)
        var windowsRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard status == .success, let windows = windowsRef as? [AXUIElement], !windows.isEmpty else {
            if fallbackToHide { _ = app.hide() }
            return []
        }

        var minimizedWindows: [AXUIElement] = []
        var alreadyMinimizedCount = 0
        var fullscreenCount = 0

        for window in windows {
            if let subrole = copyString(kAXSubroleAttribute, from: window),
               !minimizableSubroles.contains(subrole) {
                continue
            }
            if copyBool(kAXMinimizedAttribute, from: window) == true {
                alreadyMinimizedCount += 1
                continue
            }
            if copyBool(fullScreenAttribute, from: window) == true {
                fullscreenCount += 1
                continue
            }

            var settable = DarwinBoolean(false)
            guard AXUIElementIsAttributeSettable(window, kAXMinimizedAttribute as CFString, &settable) == .success,
                  settable.boolValue else {
                continue
            }
            if AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success {
                minimizedWindows.append(window)
            }
        }

        if minimizedWindows.isEmpty && fullscreenCount == 0 && alreadyMinimizedCount == 0 && fallbackToHide {
            _ = app.hide()
        }

        return minimizedWindows
    }

    private static func copyString(_ attribute: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func copyBool(_ attribute: String, from element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    private static func copySize(_ attribute: String, from element: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }
}

// MARK: - Service Singleton

@MainActor
final class DockClickMinimizeService {
    static let shared = DockClickMinimizeService()
    static let statusDidChange = Notification.Name("FinderX.dockClickMinimizeStatusDidChange")

    private struct LastTriggerRecord {
        let timestamp: TimeInterval
        let intent: DockMouseDownIntent
    }

    private let inspector = DockAXInspector()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var wakeObserver: NSObjectProtocol?
    private var pendingDownRecord: DockMouseDownRecord?
    private var lastTriggeredByPID: [pid_t: LastTriggerRecord] = [:]
    private var minimizedWindowsByPID: [pid_t: [AXUIElement]] = [:]
    private var pendingActionTask: Task<Void, Never>?

    private(set) var isRunning = false {
        didSet {
            if isRunning != oldValue {
                NotificationCenter.default.post(name: Self.statusDidChange, object: nil)
            }
        }
    }

    private init() {}

    func syncRunningState() {
        let enabled = AppSettings.shared.dockClickMinimizeEnabled
        guard enabled else {
            stop()
            return
        }
        guard PermissionManager.isGranted(.accessibility) else {
            stopEventTapOnly()
            isRunning = false
            return
        }
        startIfNeeded()
    }

    func stop() {
        pendingActionTask?.cancel()
        pendingActionTask = nil
        pendingDownRecord = nil
        minimizedWindowsByPID.removeAll()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        stopEventTapOnly()
        isRunning = false
    }

    private func startIfNeeded() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
            isRunning = true
            return
        }

        let mask =
            (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.eventTapCallback,
            userInfo: userInfo
        ) else {
            DebugLog.info("DockClick", "Failed to create CGEventTap for Dock click minimize")
            isRunning = false
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        eventTap = tap
        runLoopSource = source
        installWakeObserver()
        isRunning = true
        DebugLog.info("DockClick", "Dock click minimize listener started")
    }

    private func stopEventTapOnly() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    private func installWakeObserver() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSystemWake()
            }
        }
    }

    private func handleSystemWake() {
        inspector.invalidateCache()
        pendingDownRecord = nil
        guard AppSettings.shared.dockClickMinimizeEnabled, PermissionManager.isGranted(.accessibility) else { return }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        } else {
            startIfNeeded()
        }
    }

    private func currentPolicyConfig() -> DockClickPolicyConfig {
        let s = AppSettings.shared
        let excludedIDs = Set(s.dockClickExcludedApps.compactMap { $0.bundleIdentifier?.lowercased() })
        return DockClickPolicyConfig(
            isEnabled: s.dockClickMinimizeEnabled,
            behavior: s.dockClickBehavior,
            fallbackToHideWhenUnminimizable: s.dockClickFallbackToHide,
            excludedBundleIdentifiers: excludedIDs
        )
    }

    private static let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let location = event.location
        let modifiers = DockClickModifierMask(cgEventFlags: event.flags)
        let clickCount = event.getIntegerValueField(.mouseEventClickState)

        let service = Unmanaged<DockClickMinimizeService>.fromOpaque(userInfo).takeUnretainedValue()
        MainActor.assumeIsolated {
            service.handleEvent(type: type, location: location, modifiers: modifiers, clickCount: clickCount)
        }
        return Unmanaged.passUnretained(event)
    }

    private func handleEvent(
        type: CGEventType,
        location: CGPoint,
        modifiers: DockClickModifierMask,
        clickCount: Int64
    ) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            pendingDownRecord = nil
            return
        }

        switch type {
        case .leftMouseDown:
            handleMouseDown(location: location, modifiers: modifiers, clickCount: clickCount)
        case .leftMouseUp:
            handleMouseUp(location: location, modifiers: modifiers)
        default:
            break
        }
    }

    private func handleMouseDown(location: CGPoint, modifiers: DockClickModifierMask, clickCount: Int64) {
        pendingDownRecord = nil
        let config = currentPolicyConfig()
        guard config.isEnabled else { return }

        let bounds = inspector.activeDisplayBounds()
        guard DockClickDecisionPolicy.isNearAnyScreenEdge(point: location, screenBounds: bounds) else {
            return
        }

        let dockItem = inspector.dockItem(at: location)
        guard let dockItem, dockItem.isApplicationDockItem, dockItem.isRunning else { return }

        let frontmost = currentFrontmostSnapshot()
        let clickedApp: DockRunningAppSnapshot?
        if let frontmost, DockClickDecisionPolicy.matches(dockItem: dockItem, runningApp: frontmost) {
            clickedApp = frontmost
        } else {
            clickedApp = runningAppSnapshot(matching: dockItem)
        }

        let windowState: DockAppWindowState = clickedApp.map { app in
            let cached = minimizedWindowsByPID[app.processIdentifier] ?? []
            return DockWindowActionExecutor.windowState(for: app.processIdentifier, cachedMinimizedWindows: cached)
        } ?? DockAppWindowState(hasVisibleStandardWindow: false, hasMinimizedStandardWindow: false)

        let result = DockClickDecisionPolicy.evaluateMouseDown(
            location: location,
            timestamp: ProcessInfo.processInfo.systemUptime,
            clickCount: clickCount,
            modifiers: modifiers,
            dockItem: dockItem,
            frontmostApp: frontmost,
            clickedApp: clickedApp,
            hasVisibleWindow: windowState.hasVisibleStandardWindow,
            hasMinimizedWindow: windowState.hasMinimizedStandardWindow,
            config: config
        )

        switch result {
        case .success(let record):
            pendingDownRecord = record
            DebugLog.info(
                "DockClick",
                "mouseDown accepted: app=\(record.targetApp.localizedName ?? record.targetApp.bundleIdentifier ?? "unknown"), intent=\(record.intent), visible=\(windowState.hasVisibleStandardWindow), minimized=\(windowState.hasMinimizedStandardWindow)"
            )
        case .failure(let reason):
            if reason != .notFrontmostApp {
                DebugLog.info(
                    "DockClick",
                    "mouseDown ignored: app=\(clickedApp?.localizedName ?? dockItem.title ?? "unknown"), reason=\(reason.rawValue), visible=\(windowState.hasVisibleStandardWindow), minimized=\(windowState.hasMinimizedStandardWindow)"
                )
            }
        }
    }

    private func handleMouseUp(location: CGPoint, modifiers: DockClickModifierMask) {
        guard let downRecord = pendingDownRecord else { return }
        pendingDownRecord = nil

        let config = currentPolicyConfig()
        let upTimestamp = ProcessInfo.processInfo.systemUptime
        let releaseDockItem = inspector.dockItem(at: location)
        let lastRecord = lastTriggeredByPID[downRecord.targetApp.processIdentifier]

        let decision = DockClickDecisionPolicy.evaluateMouseUp(
            downRecord: downRecord,
            upLocation: location,
            upTimestamp: upTimestamp,
            modifiers: modifiers,
            releaseDockItem: releaseDockItem,
            lastTriggeredTimestamp: lastRecord?.timestamp,
            lastTriggeredIntent: lastRecord?.intent,
            config: config
        )

        switch decision {
        case .perform(let target, let behavior):
            lastTriggeredByPID[target.processIdentifier] = LastTriggerRecord(timestamp: upTimestamp, intent: .minimizeOrHide)
            scheduleWindowAction(for: target, behavior: behavior, fallbackToHide: config.fallbackToHideWhenUnminimizable)
        case .restoreMinimized(let target):
            lastTriggeredByPID[target.processIdentifier] = LastTriggerRecord(timestamp: upTimestamp, intent: .restoreMinimized)
            scheduleRestoreMinimizedAction(for: target)
        case .ignore(let reason):
            DebugLog.info("DockClick", "mouseUp ignored: app=\(downRecord.targetApp.localizedName ?? "unknown"), reason=\(reason.rawValue)")
        }
    }

    private func scheduleWindowAction(
        for target: DockRunningAppSnapshot,
        behavior: DockClickBehavior,
        fallbackToHide: Bool
    ) {
        pendingActionTask?.cancel()
        pendingActionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000)
            guard !Task.isCancelled, let self else { return }
            guard let frontmost = NSWorkspace.shared.frontmostApplication,
                  frontmost.processIdentifier == target.processIdentifier else {
                return
            }
            let cached = self.minimizedWindowsByPID[target.processIdentifier] ?? []
            let minimized = DockWindowActionExecutor.perform(
                behavior,
                on: frontmost,
                fallbackToHide: fallbackToHide,
                cachedMinimizedWindows: cached
            )
            if !minimized.isEmpty {
                self.minimizedWindowsByPID[target.processIdentifier] = minimized
            }
        }
    }

    private func scheduleRestoreMinimizedAction(for target: DockRunningAppSnapshot) {
        pendingActionTask?.cancel()
        pendingActionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000)
            guard !Task.isCancelled, let self else { return }
            guard let app = NSRunningApplication(processIdentifier: target.processIdentifier), !app.isTerminated else {
                self.minimizedWindowsByPID.removeValue(forKey: target.processIdentifier)
                return
            }
            let cached = self.minimizedWindowsByPID[target.processIdentifier] ?? []
            let state = DockWindowActionExecutor.windowState(for: app.processIdentifier, cachedMinimizedWindows: cached)
            // If macOS Dock already restored a standard window natively, avoid interfering.
            guard !state.hasVisibleStandardWindow else {
                self.minimizedWindowsByPID.removeValue(forKey: target.processIdentifier)
                return
            }
            let restored = DockWindowActionExecutor.restoreMinimizedWindows(of: app, cachedWindows: cached)
            self.minimizedWindowsByPID.removeValue(forKey: target.processIdentifier)
            DebugLog.info("DockClick", "restoreMinimized executed: app=\(app.localizedName ?? "unknown"), restoredCount=\(restored.count)")
            if !restored.isEmpty {
                try? await Task.sleep(nanoseconds: 90_000_000)
                guard !Task.isCancelled else { return }
                DockWindowActionExecutor.raiseRestoredWindows(restored, of: app)
            }
        }
    }

    private func currentFrontmostSnapshot() -> DockRunningAppSnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return snapshot(from: app)
    }

    private func runningAppSnapshot(matching dockItem: DockItemSnapshot) -> DockRunningAppSnapshot? {
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            let snap = snapshot(from: app)
            if DockClickDecisionPolicy.matches(dockItem: dockItem, runningApp: snap) {
                return snap
            }
        }
        return nil
    }

    private func snapshot(from app: NSRunningApplication) -> DockRunningAppSnapshot {
        DockRunningAppSnapshot(
            processIdentifier: app.processIdentifier,
            bundleIdentifier: app.bundleIdentifier,
            bundleURL: app.bundleURL,
            localizedName: app.localizedName,
            isHidden: app.isHidden
        )
    }
}
