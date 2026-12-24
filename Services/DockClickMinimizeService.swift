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

private final class DockAXInspector {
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
        AXUIElementSetMessagingTimeout(element, 0.15)
        let target = findDockItemAncestor(startingAt: element) ?? element
        AXUIElementSetMessagingTimeout(target, 0.15)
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

private struct DockAppWindowState {
    let hasVisibleStandardWindow: Bool
    let hasMinimizedStandardWindow: Bool
}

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
            AXUIElementSetMessagingTimeout(window, 0.15)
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
        cachedMinimizedWindows: [AXUIElement] = [],
        shouldProceed: () -> Bool = { true }
    ) -> [AXUIElement] {
        let state = windowState(for: app.processIdentifier, cachedMinimizedWindows: cachedMinimizedWindows)
        guard state.hasVisibleStandardWindow, shouldProceed() else { return [] }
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
            return minimizeVisibleWindows(of: app, fallbackToHide: fallbackToHide, shouldProceed: shouldProceed)
        }
    }

    @discardableResult
    static func restoreMinimizedWindows(
        of app: NSRunningApplication,
        cachedWindows: [AXUIElement] = [],
        shouldProceed: () -> Bool = { true }
    ) -> [AXUIElement] {
        guard shouldProceed() else { return [] }
        if app.isHidden {
            _ = app.unhide()
        }
        let appElement = makeAXApp(app.processIdentifier)
        var candidates: [AXUIElement] = []

        var windowsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
           let axWindows = windowsRef as? [AXUIElement] {
            for window in axWindows {
                AXUIElementSetMessagingTimeout(window, 0.15)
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
            guard shouldProceed() else { return restoredWindows }
            AXUIElementSetMessagingTimeout(window, 0.15)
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

        if restoredWindows.isEmpty, shouldProceed(), let bundleURL = app.bundleURL {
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

    private static func minimizeVisibleWindows(of app: NSRunningApplication, fallbackToHide: Bool, shouldProceed: () -> Bool) -> [AXUIElement] {
        let appElement = makeAXApp(app.processIdentifier)
        var windowsRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard status == .success, let windows = windowsRef as? [AXUIElement], !windows.isEmpty else {
            if fallbackToHide, shouldProceed() { _ = app.hide() }
            return []
        }

        var minimizedWindows: [AXUIElement] = []
        var alreadyMinimizedCount = 0
        var fullscreenCount = 0

        for window in windows {
            AXUIElementSetMessagingTimeout(window, 0.15)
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
            guard shouldProceed() else { return minimizedWindows }
            if AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success {
                minimizedWindows.append(window)
            }
        }

        if minimizedWindows.isEmpty && fullscreenCount == 0 && alreadyMinimizedCount == 0 && fallbackToHide && shouldProceed() {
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
    private var config = DockClickPolicyConfig()
    private let inspector = DockAXInspector()
    private var pendingDown: DockMouseDownRecord?
    private var lastTriggeredByPID: [pid_t: LastTriggerRecord] = [:]
    private var minimizedByPID: [pid_t: [AXUIElement]] = [:]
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
                if !next.isEnabled { lastTriggeredByPID.removeAll(); minimizedByPID.removeAll() }
            }
        }
    }

    func invalidate(pid: pid_t? = nil) {
        queue.async { [self] in
            if let pid { lastTriggeredByPID.removeValue(forKey: pid); minimizedByPID.removeValue(forKey: pid) }
            else { inspector.invalidateCache(); pendingDown = nil; pendingAction?.cancel(); pendingAction = nil }
        }
    }

    private func active(_ token: UInt64, click: UInt64? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return config.isEnabled && generation == token && (click == nil || clickGeneration == click)
    }

    func receive(type: CGEventType, point: CGPoint, modifiers: DockClickModifierMask, count: Int64) {
        let timestamp = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if type == .leftMouseDown { clickGeneration &+= 1 }
        let policy = config, token = generation, click = clickGeneration
        lock.unlock()
        guard policy.isEnabled else { return }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            queue.async { [self] in pendingDown = nil }
            return
        }
        let isDown = type == .leftMouseDown
        guard isDown || type == .leftMouseUp else { return }
        // Capture the pre-click frontmost identity on the passive tap, before its
        // asynchronous AX probe could observe the Dock's native activation.
        let nearEdge = isDown && DockClickDecisionPolicy.isNearAnyScreenEdge(point: point, screenBounds: DockAXInspector.activeDisplayBounds())
        let front = nearEdge ? NSWorkspace.shared.frontmostApplication.map(Self.snapshot) : nil
        let running = nearEdge ? NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map(Self.snapshot) : []
        let frontAtRelease = isDown ? nil : NSWorkspace.shared.frontmostApplication?.processIdentifier
        queue.async { [self] in
            guard active(token, click: click) else { return }
            if isDown {
                pendingDown = nil
                guard nearEdge, modifiers.intersection(.anyBlocking).isEmpty,
                      ProcessInfo.processInfo.systemUptime - timestamp < 0.7,
                      let item = inspector.dockItem(at: point), item.isApplicationDockItem, item.isRunning else { return }
                let clicked = front.flatMap { DockClickDecisionPolicy.matches(dockItem: item, runningApp: $0) ? $0 : nil }
                    ?? running.first(where: { DockClickDecisionPolicy.matches(dockItem: item, runningApp: $0) })
                let state = clicked.map { DockWindowActionExecutor.windowState(for: $0.processIdentifier, cachedMinimizedWindows: minimizedByPID[$0.processIdentifier] ?? []) }
                    ?? DockAppWindowState(hasVisibleStandardWindow: false, hasMinimizedStandardWindow: false)
                let decision = DockClickDecisionPolicy.evaluateMouseDown(location: point, timestamp: timestamp, clickCount: count,
                    modifiers: modifiers, dockItem: item, frontmostApp: front, clickedApp: clicked,
                    hasVisibleWindow: state.hasVisibleStandardWindow, hasMinimizedWindow: state.hasMinimizedStandardWindow, config: policy)
                if case .success(let record) = decision { pendingDown = record }
            } else {
                guard let down = pendingDown else { return }
                pendingDown = nil
                guard ProcessInfo.processInfo.systemUptime - timestamp < 0.7,
                      timestamp - down.timestamp <= policy.maxClickDuration,
                      hypot(point.x - down.location.x, point.y - down.location.y) <= policy.maxDragDistance else { return }
                let last = lastTriggeredByPID[down.targetApp.processIdentifier]
                let decision = DockClickDecisionPolicy.evaluateMouseUp(downRecord: down, upLocation: point, upTimestamp: timestamp,
                    modifiers: modifiers, releaseDockItem: inspector.dockItem(at: point), lastTriggeredTimestamp: last?.timestamp,
                    lastTriggeredIntent: last?.intent, config: policy)
                switch decision {
                case .perform(let target, let behavior):
                    lastTriggeredByPID[target.processIdentifier] = LastTriggerRecord(timestamp: timestamp, intent: .minimizeOrHide)
                    schedule(target: target, behavior: behavior, fallback: policy.fallbackToHideWhenUnminimizable, token: token, click: click, frontAtRelease: frontAtRelease, timestamp: timestamp)
                case .restoreMinimized(let target):
                    lastTriggeredByPID[target.processIdentifier] = LastTriggerRecord(timestamp: timestamp, intent: .restoreMinimized)
                    schedule(target: target, behavior: nil, fallback: false, token: token, click: click, frontAtRelease: frontAtRelease, timestamp: timestamp)
                case .ignore: break
                }
            }
        }
    }

    private func schedule(target: DockRunningAppSnapshot, behavior: DockClickBehavior?, fallback: Bool, token: UInt64, click: UInt64, frontAtRelease: pid_t?, timestamp: TimeInterval) {
        pendingAction?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.active(token, click: click), ProcessInfo.processInfo.systemUptime - timestamp < 0.8,
                  let app = NSRunningApplication(processIdentifier: target.processIdentifier), !app.isTerminated,
                  Self.snapshot(app).bundleIdentifier == target.bundleIdentifier else { return }
            let valid = { self.active(token, click: click) && !app.isTerminated && ProcessInfo.processInfo.systemUptime - timestamp < 1.2 }
            let cached = self.minimizedByPID[target.processIdentifier] ?? []
            if let behavior {
                let stillFront = { valid() && NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier }
                guard stillFront() else { return }
                let minimized = DockWindowActionExecutor.perform(behavior, on: app, fallbackToHide: fallback,
                    cachedMinimizedWindows: cached, shouldProceed: stillFront)
                if !minimized.isEmpty { self.minimizedByPID[target.processIdentifier] = minimized }
            } else {
                let state = DockWindowActionExecutor.windowState(for: app.processIdentifier, cachedMinimizedWindows: cached)
                guard valid(), !state.hasVisibleStandardWindow else { self.minimizedByPID.removeValue(forKey: target.processIdentifier); return }
                // Native Dock activation may already have occurred. Do not steal focus if the
                // user has switched to a different app while the AX probe was pending.
                let currentFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
                guard currentFront == target.processIdentifier || currentFront == frontAtRelease else { return }
                let restored = DockWindowActionExecutor.restoreMinimizedWindows(of: app, cachedWindows: cached, shouldProceed: valid)
                self.minimizedByPID.removeValue(forKey: target.processIdentifier)
                if !restored.isEmpty {
                    self.queue.asyncAfter(deadline: .now() + 0.09) {
                        guard valid(), NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else { return }
                        DockWindowActionExecutor.raiseRestoredWindows(restored, of: app)
                    }
                }
            }
        }
        pendingAction = work
        queue.asyncAfter(deadline: .now() + 0.045, execute: work)
    }

    private static func snapshot(_ app: NSRunningApplication) -> DockRunningAppSnapshot {
        DockRunningAppSnapshot(processIdentifier: app.processIdentifier, bundleIdentifier: app.bundleIdentifier,
            bundleURL: app.bundleURL, localizedName: app.localizedName, isHidden: app.isHidden)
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
    private(set) var isRunning = false {
        didSet { if isRunning != oldValue { NotificationCenter.default.post(name: Self.statusDidChange, object: nil) } }
    }
    private init() {}

    func syncRunningState() {
        let s = AppSettings.shared
        guard s.dockClickMinimizeEnabled, PermissionManager.isGranted(.accessibility) else { stop(); return }
        worker.configure(DockClickPolicyConfig(isEnabled: true, behavior: s.dockClickBehavior,
            fallbackToHideWhenUnminimizable: s.dockClickFallbackToHide,
            excludedBundleIdentifiers: Set(s.dockClickExcludedApps.compactMap { $0.bundleIdentifier?.lowercased() })))
        guard runner == nil else { return }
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
        installWorkspaceObservers()
    }

    func stop() {
        generation &+= 1
        worker.configure(DockClickPolicyConfig())
        runner?.stop(); runner = nil
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        isRunning = false
    }

    private func installWorkspaceObservers() {
        guard workspaceObservers.isEmpty else { return }
        let nc = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.worker.invalidate(); self?.runner?.reenable() }
        })
        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { self?.worker.invalidate(pid: app.processIdentifier) }
        })
    }
}
