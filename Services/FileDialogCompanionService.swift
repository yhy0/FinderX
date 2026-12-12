import AppKit
import ApplicationServices
import Foundation

/// Monitors macOS Open/Save dialogs across apps (both sandboxed XPC `openAndSavePanelService`
/// and in-process `AXDialog`/`AXSheet` file dialogs) and attaches `FileDialogCompanionPanel`.
@MainActor
final class FileDialogCompanionService {
    static let shared = FileDialogCompanionService()
    static let statusDidChange = Notification.Name("FinderX.fileDialogCompanionStatusDidChange")

    private static let xpcOpenSaveBundleID = "com.apple.appkit.xpc.openAndSavePanelService"

    private(set) var isRunning = false

    private var observers: [pid_t: AXObserver] = [:]
    private var workspaceTokens: [NSObjectProtocol] = []
    private var panel: FileDialogCompanionPanel?
    private var trackingTimer: Timer?
    private var pendingEvalWork: DispatchWorkItem?

    private var targetWindow: AXUIElement?
    private var targetPID: pid_t = 0
    private var targetIsXPC = false
    private var lastHostAppPID: pid_t = 0

    private init() {}

    func syncRunningState() {
        guard AppSettings.shared.fileDialogCompanionEnabled else {
            stop()
            return
        }
        guard AXIsProcessTrusted() else {
            stopMonitoringOnly()
            postStatus()
            return
        }
        guard !isRunning else {
            attachObserversForCurrentEnvironment()
            scheduleEvaluate()
            postStatus()
            return
        }

        isRunning = true
        installWorkspaceObservers()
        attachObserversForCurrentEnvironment()
        scheduleEvaluate()
        postStatus()
    }

    func stop() {
        let wasRunning = isRunning
        stopMonitoringOnly()
        if wasRunning {
            postStatus()
        }
    }

    private func stopMonitoringOnly() {
        isRunning = false
        pendingEvalWork?.cancel()
        pendingEvalWork = nil
        trackingTimer?.invalidate()
        trackingTimer = nil

        let wsCenter = NSWorkspace.shared.notificationCenter
        for token in workspaceTokens {
            wsCenter.removeObserver(token)
        }
        workspaceTokens.removeAll()

        for (_, observer) in observers {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(observer),
                .defaultMode
            )
        }
        observers.removeAll()

        targetWindow = nil
        targetPID = 0
        targetIsXPC = false
        panel?.orderOut(nil)
    }

    private func postStatus() {
        NotificationCenter.default.post(name: Self.statusDidChange, object: nil)
    }

    // MARK: - Workspace & AX Observers

    private func installWorkspaceObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didWakeNotification
        ]
        for name in names {
            let token = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    self?.handleWorkspaceNotification(note)
                }
            }
            workspaceTokens.append(token)
        }
    }

    private func handleWorkspaceNotification(_ note: Notification) {
        guard isRunning else { return }
        if note.name == NSWorkspace.didTerminateApplicationNotification,
           let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            removeObserver(for: app.processIdentifier)
            if app.processIdentifier == targetPID {
                hideCompanion()
            }
        }
        if note.name == NSWorkspace.didActivateApplicationNotification,
           let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
           app.bundleIdentifier != Self.xpcOpenSaveBundleID {
            lastHostAppPID = app.processIdentifier
        }
        attachObserversForCurrentEnvironment()
        scheduleEvaluate()
    }

    private func attachObserversForCurrentEnvironment() {
        var desiredPIDs = Set<pid_t>()
        if let front = NSWorkspace.shared.frontmostApplication {
            if front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
               front.bundleIdentifier != Self.xpcOpenSaveBundleID {
                lastHostAppPID = front.processIdentifier
            }
            desiredPIDs.insert(front.processIdentifier)
        }
        if targetPID > 0 {
            desiredPIDs.insert(targetPID)
        }
        for xpcApp in NSRunningApplication.runningApplications(withBundleIdentifier: Self.xpcOpenSaveBundleID) {
            desiredPIDs.insert(xpcApp.processIdentifier)
        }

        for existingPID in Array(observers.keys) where !desiredPIDs.contains(existingPID) {
            removeObserver(for: existingPID)
        }
        for pid in desiredPIDs {
            ensureObserver(for: pid)
        }
    }

    private func ensureObserver(for pid: pid_t) {
        guard pid > 0, observers[pid] == nil else { return }
        var observer: AXObserver?
        let err = AXObserverCreate(pid, { _, _, _, refcon in
            guard let refcon else { return }
            let service = Unmanaged<FileDialogCompanionService>.fromOpaque(refcon).takeUnretainedValue()
            DispatchQueue.main.async {
                service.scheduleEvaluate()
            }
        }, &observer)
        guard err == .success, let observer else { return }

        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications: [String] = [
            kAXWindowCreatedNotification,
            kAXFocusedWindowChangedNotification,
            kAXMainWindowChangedNotification,
            kAXSheetCreatedNotification,
            kAXWindowMovedNotification,
            kAXWindowResizedNotification,
            kAXUIElementDestroyedNotification
        ]
        for notif in notifications {
            AXObserverAddNotification(observer, appElement, notif as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private func removeObserver(for pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    private func scheduleEvaluate() {
        pendingEvalWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.evaluateActiveDialog()
        }
        pendingEvalWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    // MARK: - Dialog Detection

    private func evaluateActiveDialog() {
        guard isRunning else { return }

        // If the user is actively typing inside our companion bar, keep the current target attached
        // as long as the target window still exists.
        if NSApp.isActive, let panel, NSApp.keyWindow === panel,
           let targetWindow, let frame = axFrame(of: targetWindow), frame.width >= 360 {
            showCompanion(for: targetWindow, pid: targetPID, isXPC: targetIsXPC, frame: frame)
            return
        }

        if let detected = findActiveFileDialog() {
            showCompanion(for: detected.window, pid: detected.pid, isXPC: detected.isXPC, frame: detected.frame)
        } else {
            hideCompanion()
        }
    }

    private struct DetectedDialog {
        let window: AXUIElement
        let pid: pid_t
        let isXPC: Bool
        let frame: CGRect
    }

    private func findActiveFileDialog() -> DetectedDialog? {
        // 1. Check sandboxed XPC Open/Save Panel Service windows first
        for xpcApp in NSRunningApplication.runningApplications(withBundleIdentifier: Self.xpcOpenSaveBundleID) {
            let pid = xpcApp.processIdentifier
            let appEl = AXUIElementCreateApplication(pid)
            if let windows = axElements(appEl, attribute: kAXWindowsAttribute) {
                for win in windows {
                    if isMinimized(win) { continue }
                    if let frame = axFrame(of: win), frame.width >= 360, frame.height >= 220 {
                        return DetectedDialog(window: win, pid: pid, isXPC: true, frame: frame)
                    }
                }
            }
        }

        // 2. Check frontmost application's sheets or focused dialog window
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let frontPID = front.processIdentifier
        let frontBundle = front.bundleIdentifier
        let appEl = AXUIElementCreateApplication(frontPID)

        if let focused = axElement(appEl, attribute: kAXFocusedWindowAttribute) {
            if let sheets = axElements(focused, attribute: "AXSheets") {
                for sheet in sheets {
                    if let frame = validateInProcessDialog(sheet, bundleID: frontBundle) {
                        return DetectedDialog(window: sheet, pid: frontPID, isXPC: false, frame: frame)
                    }
                }
            }
            if let frame = validateInProcessDialog(focused, bundleID: frontBundle) {
                return DetectedDialog(window: focused, pid: frontPID, isXPC: false, frame: frame)
            }
        }

        if let windows = axElements(appEl, attribute: kAXWindowsAttribute) {
            for win in windows {
                if let frame = validateInProcessDialog(win, bundleID: frontBundle) {
                    return DetectedDialog(window: win, pid: frontPID, isXPC: false, frame: frame)
                }
            }
        }

        return nil
    }

    private func validateInProcessDialog(_ element: AXUIElement, bundleID: String?) -> CGRect? {
        if isMinimized(element) { return nil }
        guard let frame = axFrame(of: element), frame.width >= 360, frame.height >= 220 else {
            return nil
        }
        if bundleID == Self.xpcOpenSaveBundleID {
            return frame
        }

        let subrole = axString(element, attribute: kAXSubroleAttribute) ?? ""
        let identifier = (axString(element, attribute: kAXIdentifierAttribute) ?? "").lowercased()
        let looksLikePanel = subrole == "AXDialog"
            || subrole == "AXSheet"
            || identifier.contains("openpanel")
            || identifier.contains("savepanel")
        guard looksLikePanel else { return nil }

        // Bounded BFS to confirm it contains a file browser (AXOutline/AXBrowser) + dialog action buttons
        var queue: [(AXUIElement, Int)] = [(element, 0)]
        var visited = 0
        var hasFileList = false
        var hasActionBtn = false
        let actionTitles: Set<String> = ["open", "打开", "save", "存储", "choose", "选择", "export", "导出", "cancel", "取消"]

        while !queue.isEmpty && visited < 70 {
            let (node, depth) = queue.removeFirst()
            visited += 1
            let role = axString(node, attribute: kAXRoleAttribute) ?? ""
            if role == kAXOutlineRole as String || role == kAXBrowserRole as String {
                hasFileList = true
            } else if role == kAXButtonRole as String {
                let title = (axString(node, attribute: kAXTitleAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if actionTitles.contains(title) {
                    hasActionBtn = true
                }
            }
            if hasFileList && hasActionBtn {
                return frame
            }
            if depth < 6, let children = axElements(node, attribute: kAXChildrenAttribute) {
                for child in children.prefix(24) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return nil
    }

    // MARK: - Companion Panel Lifecycle

    private func showCompanion(for window: AXUIElement, pid: pid_t, isXPC: Bool, frame: CGRect) {
        targetWindow = window
        targetPID = pid
        targetIsXPC = isXPC

        let companion = panel ?? {
            let p = FileDialogCompanionPanel()
            p.onSubmitPath = { [weak self] rawPath in
                self?.navigateTargetDialog(to: rawPath)
            }
            p.onCancelFocus = { [weak self] in
                self?.refocusTargetDialog()
            }
            panel = p
            return p
        }()

        let openDirs = AppDelegate.shared?.openWorkspaceDirectoryURLs() ?? []
        companion.update(axDialogFrame: frame, openDirectories: openDirs)

        if trackingTimer == nil {
            trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncTrackedDialogGeometry()
                }
            }
        }
    }

    private func syncTrackedDialogGeometry() {
        guard isRunning, let targetWindow else {
            hideCompanion()
            return
        }
        if isMinimized(targetWindow) {
            hideCompanion()
            return
        }
        guard let frame = axFrame(of: targetWindow), frame.width >= 360 else {
            evaluateActiveDialog()
            return
        }
        if !NSApp.isActive, let front = NSWorkspace.shared.frontmostApplication {
            let frontPID = front.processIdentifier
            if !targetIsXPC && frontPID != targetPID && front.bundleIdentifier != Self.xpcOpenSaveBundleID {
                evaluateActiveDialog()
                return
            }
        }
        let openDirs = AppDelegate.shared?.openWorkspaceDirectoryURLs() ?? []
        panel?.update(axDialogFrame: frame, openDirectories: openDirs)
    }

    private func hideCompanion() {
        trackingTimer?.invalidate()
        trackingTimer = nil
        targetWindow = nil
        targetPID = 0
        targetIsXPC = false
        panel?.orderOut(nil)
    }

    // MARK: - Navigation Driver (⌘⇧G)

    private func refocusTargetDialog() {
        let activatePID = (targetIsXPC && lastHostAppPID > 0) ? lastHostAppPID : targetPID
        if activatePID > 0 {
            NSRunningApplication(processIdentifier: activatePID)?.activate(options: [])
        }
        if let targetWindow {
            AXUIElementSetAttributeValue(targetWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(targetWindow, kAXRaiseAction as CFString)
        }
    }

    private func navigateTargetDialog(to rawPath: String) {
        let cleaned = rawPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard !cleaned.isEmpty else { return }

        let expanded = (cleaned as NSString).expandingTildeInPath
        let resolvedURL = URL(fileURLWithPath: expanded).standardizedFileURL
        let resolvedPath = resolvedURL.path

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedPath, isDirectory: &isDir) else {
            panel?.showInvalidPathFeedback()
            return
        }

        let recentDir = isDir.boolValue ? resolvedPath : resolvedURL.deletingLastPathComponent().path
        AppStorage.recordFileDialogRecentPath(recentDir)

        guard let win = targetWindow else { return }
        refocusTargetDialog()

        // 1. Trigger "Go to Folder" (⌘⇧G) in the active Open/Save panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.postKeyCombo(virtualKey: 5, flags: [.maskCommand, .maskShift]) // 'G'

            // 2. Locate the Go-To-Folder sheet text field via AX (never touch the Save As filename field)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                self?.submitGoToFolder(in: win, resolvedPath: resolvedPath, retriesRemaining: 1)
            }
        }
    }

    private func submitGoToFolder(in win: AXUIElement, resolvedPath: String, retriesRemaining: Int) {
        if let inputField = findGoToFolderTextField(in: win) {
            AXUIElementSetAttributeValue(inputField, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            let setErr = AXUIElementSetAttributeValue(inputField, kAXValueAttribute as CFString, resolvedPath as CFTypeRef)
            if setErr == .success {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                    self.postKeyCombo(virtualKey: 36, flags: []) // Return
                }
                return
            }
            pastePathAndSubmit(resolvedPath)
            return
        }

        if retriesRemaining > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                self?.submitGoToFolder(in: win, resolvedPath: resolvedPath, retriesRemaining: retriesRemaining - 1)
            }
            return
        }

        // Only fall back to paste if a Go-To-Folder sheet actually opened; never overwrite Save As filename.
        if let sheets = axElements(win, attribute: "AXSheets"), !sheets.isEmpty {
            pastePathAndSubmit(resolvedPath)
        }
    }

    private func findGoToFolderTextField(in root: AXUIElement) -> AXUIElement? {
        // Only inspect newly opened sheets/popovers attached to the dialog so we never overwrite Save As filename
        guard let sheets = axElements(root, attribute: "AXSheets"), !sheets.isEmpty else {
            return nil
        }

        for sheet in sheets {
            var queue: [(AXUIElement, Int)] = [(sheet, 0)]
            var visited = 0
            while !queue.isEmpty && visited < 80 {
                let (node, depth) = queue.removeFirst()
                visited += 1
                let role = axString(node, attribute: kAXRoleAttribute) ?? ""
                if role == kAXTextFieldRole as String || role == kAXComboBoxRole as String {
                    let subrole = axString(node, attribute: kAXSubroleAttribute) ?? ""
                    if subrole != kAXSearchFieldSubrole as String {
                        return node
                    }
                }
                if depth < 6, let children = axElements(node, attribute: kAXChildrenAttribute) {
                    for child in children.prefix(24) {
                        queue.append((child, depth + 1))
                    }
                }
            }
        }
        return nil
    }

    private func pastePathAndSubmit(_ path: String) {
        let pb = NSPasteboard.general
        let savedItems: [[NSPasteboard.PasteboardType: Data]] = (pb.pasteboardItems ?? []).map { item in
            var payload: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    payload[type] = data
                }
            }
            return payload
        }
        pb.clearContents()
        pb.setString(path, forType: .string)
        let ourChangeCount = pb.changeCount

        postKeyCombo(virtualKey: 9, flags: .maskCommand) // ⌘V
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.postKeyCombo(virtualKey: 36, flags: []) // Return
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard pb.changeCount == ourChangeCount else { return }
                pb.clearContents()
                let restored = savedItems.compactMap { dict -> NSPasteboardItem? in
                    guard !dict.isEmpty else { return nil }
                    let item = NSPasteboardItem()
                    for (type, data) in dict {
                        item.setData(data, forType: type)
                    }
                    return item
                }
                if !restored.isEmpty {
                    pb.writeObjects(restored)
                }
            }
        }
    }

    private func postKeyCombo(virtualKey: CGKeyCode, flags: CGEventFlags) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - AX Helpers

    private func axElement(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    private func axElements(_ element: AXUIElement, attribute: String) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let array = value as? [AXUIElement] else {
            return nil
        }
        return array
    }

    private func axString(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private func isMinimized(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &value) == .success else {
            return false
        }
        return (value as? Bool) == true
    }

    private func axFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef,
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }
}
