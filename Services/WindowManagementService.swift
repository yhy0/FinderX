import AppKit
import ApplicationServices
import Carbon
import Foundation

// MARK: - Window Snapping Actions

enum WindowSnapAction: String, CaseIterable, Sendable {
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case topLeftQuarter
    case topRightQuarter
    case bottomLeftQuarter
    case bottomRightQuarter
    case center
    case maximize
    case nextDisplay
    case previousDisplay
    case sideBySideWithFinderX

    var title: String {
        switch self {
        case .leftHalf: return L("左半屏", "Left Half")
        case .rightHalf: return L("右半屏", "Right Half")
        case .topHalf: return L("上半屏", "Top Half")
        case .bottomHalf: return L("下半屏", "Bottom Half")
        case .topLeftQuarter: return L("左上四分屏", "Top Left Quarter")
        case .topRightQuarter: return L("右上四分屏", "Top Right Quarter")
        case .bottomLeftQuarter: return L("左下四分屏", "Bottom Left Quarter")
        case .bottomRightQuarter: return L("右下四分屏", "Bottom Right Quarter")
        case .center: return L("居中窗口", "Center Window")
        case .maximize: return L("最大化铺满", "Maximize")
        case .nextDisplay: return L("移至下一屏幕", "Next Display")
        case .previousDisplay: return L("移至上一屏幕", "Previous Display")
        case .sideBySideWithFinderX: return L("与 Finder X 左右并排", "Side by Side with Finder X")
        }
    }

    var subtitle: String {
        switch self {
        case .leftHalf: return L("将当前窗口贴靠屏幕左侧 50%", "Snap active window to left 50%")
        case .rightHalf: return L("将当前窗口贴靠屏幕右侧 50%", "Snap active window to right 50%")
        case .topHalf: return L("将当前窗口贴靠屏幕上半 50%", "Snap active window to top 50%")
        case .bottomHalf: return L("将当前窗口贴靠屏幕下半 50%", "Snap active window to bottom 50%")
        case .topLeftQuarter: return L("将当前窗口贴靠左上角 1/4", "Snap active window to top-left quarter")
        case .topRightQuarter: return L("将当前窗口贴靠右上角 1/4", "Snap active window to top-right quarter")
        case .bottomLeftQuarter: return L("将当前窗口贴靠左下角 1/4", "Snap active window to bottom-left quarter")
        case .bottomRightQuarter: return L("将当前窗口贴靠右下角 1/4", "Snap active window to bottom-right quarter")
        case .center: return L("在当前屏幕居中显示（保持窗口尺寸）", "Center window on current display")
        case .maximize: return L("铺满当前屏幕可用区域（非系统全屏）", "Fill visible screen area")
        case .nextDisplay: return L("将当前窗口移动到下一个显示器", "Move window to next display")
        case .previousDisplay: return L("将当前窗口移动到上一个显示器", "Move window to previous display")
        case .sideBySideWithFinderX: return L("当前应用居左、Finder X 居右各占 50%", "Active app on left, Finder X on right (50/50)")
        }
    }

    var symbol: String {
        switch self {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .topLeftQuarter: return "square.grid.2x2"
        case .topRightQuarter: return "square.grid.2x2"
        case .bottomLeftQuarter: return "square.grid.2x2"
        case .bottomRightQuarter: return "square.grid.2x2"
        case .center: return "rectangle.center.inset.filled"
        case .maximize: return "rectangle.inset.filled"
        case .nextDisplay: return "display.2"
        case .previousDisplay: return "display.2"
        case .sideBySideWithFinderX: return "rectangle.split.2x1.fill"
        }
    }

    var defaultShortcut: ClipboardShortcut {
        let ctrlOpt = NSEvent.ModifierFlags([.control, .option]).rawValue
        let ctrlOptCmd = NSEvent.ModifierFlags([.control, .option, .command]).rawValue
        switch self {
        case .leftHalf: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_LeftArrow), displayKey: "←")
        case .rightHalf: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_RightArrow), displayKey: "→")
        case .topHalf: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_UpArrow), displayKey: "↑")
        case .bottomHalf: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_DownArrow), displayKey: "↓")
        case .topLeftQuarter: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_ANSI_U), displayKey: "U")
        case .topRightQuarter: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_ANSI_I), displayKey: "I")
        case .bottomLeftQuarter: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_ANSI_J), displayKey: "J")
        case .bottomRightQuarter: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_ANSI_K), displayKey: "K")
        case .center: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_ANSI_C), displayKey: "C")
        case .maximize: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_Return), displayKey: "↩")
        case .nextDisplay: return ClipboardShortcut(modifiersRawValue: ctrlOptCmd, keyCode: UInt16(kVK_RightArrow), displayKey: "→")
        case .previousDisplay: return ClipboardShortcut(modifiersRawValue: ctrlOptCmd, keyCode: UInt16(kVK_LeftArrow), displayKey: "←")
        case .sideBySideWithFinderX: return ClipboardShortcut(modifiersRawValue: ctrlOpt, keyCode: UInt16(kVK_ANSI_S), displayKey: "S")
        }
    }

    var searchKeywords: String {
        switch self {
        case .leftHalf: return "左半屏 左侧 分屏 left half snap window"
        case .rightHalf: return "右半屏 右侧 分屏 right half snap window"
        case .topHalf: return "上半屏 顶部 分屏 top half snap window"
        case .bottomHalf: return "下半屏 底部 分屏 bottom half snap window"
        case .topLeftQuarter: return "左上 四分屏 top left quarter corner window"
        case .topRightQuarter: return "右上 四分屏 top right quarter corner window"
        case .bottomLeftQuarter: return "左下 四分屏 bottom left quarter corner window"
        case .bottomRightQuarter: return "右下 四分屏 bottom right quarter corner window"
        case .center: return "居中 窗口 center middle window"
        case .maximize: return "最大化 全屏 铺满 maximize fill full window"
        case .nextDisplay: return "下一屏 跨屏 显示器 next display screen monitor move"
        case .previousDisplay: return "上一屏 跨屏 显示器 prev previous display screen monitor move"
        case .sideBySideWithFinderX: return "并排 左右并排 终端 编辑器 finderx side by side split pair"
        }
    }

    /// Only deliberate tiled layouts participate in linked divider resizing;
    /// center, maximize and display moves invalidate any previous seam.
    var participatesInLinkedResize: Bool {
        switch self {
        case .leftHalf,.rightHalf,.topHalf,.bottomHalf,.topLeftQuarter,.topRightQuarter,
             .bottomLeftQuarter,.bottomRightQuarter,.sideBySideWithFinderX: return true
        default: return false
        }
    }

    var hotKeyIdentifier: String {
        "wm_\(rawValue)"
    }
}

// MARK: - Window Management Service (AXUIElement)

@MainActor
final class WindowManagementService {
    static let shared = WindowManagementService()

    /// Callback provided by AppDelegate to bring Finder X's main window to front and return it for side-by-side snapping.
    var onBringFinderXWindow: (() -> NSWindow?)?

    private struct ScreenGeometry: Sendable {
        let frame: CGRect
        let visibleFrame: CGRect
        let displayID: CGDirectDisplayID?
    }
    private let linkedResize=LinkedWindowResizeController()
    private let axQueue = DispatchQueue(label: "com.local.FinderX.windowManagement.ax", qos: .userInitiated)
    private var isRegistered = false
    private var registeredShortcuts: [WindowSnapAction: ClipboardShortcut] = [:]

    private init() {}

    func syncRunningState() {
        let enabled = AppSettings.shared.windowManagementEnabled
        if enabled {
            reloadHotKeys()
            linkedResize.syncEnabledState()
        } else {
            stop()
        }
    }

    func reloadHotKeys() {
        guard AppSettings.shared.windowManagementEnabled else {
            stop()
            return
        }
        for action in WindowSnapAction.allCases {
            let shortcut = AppSettings.shared.windowManagementShortcut(for: action)
            if isRegistered && registeredShortcuts[action] == shortcut {
                continue
            }
            GlobalHotKeyService.shared.unregister(key: action.hotKeyIdentifier)
            if GlobalHotKeyService.shared.register(key: action.hotKeyIdentifier, shortcut: shortcut, handler: {
                Task { @MainActor in _ = await WindowManagementService.shared.perform(action, targetApp: nil) }
            }) {
                registeredShortcuts[action] = shortcut
            } else {
                registeredShortcuts.removeValue(forKey: action)
            }
        }
        isRegistered = true
    }

    func stop() {
        linkedResize.stop()
        guard isRegistered || !registeredShortcuts.isEmpty else { return }
        for action in WindowSnapAction.allCases {
            GlobalHotKeyService.shared.unregister(key: action.hotKeyIdentifier)
        }
        registeredShortcuts.removeAll()
        isRegistered = false
    }

    /// The palette owns a target captured during its presentation, not an
    /// implicit later-frontmost app. The native window remains MainActor-only;
    /// the exact AX handle is consumed on this service's serial AX queue.
    @MainActor
    final class CapturedNativeTarget {
        weak var window: NSWindow?
        let windowNumber: Int
        init(_ window: NSWindow) { self.window = window; windowNumber = window.windowNumber }
    }

    struct CapturedExternalTarget: @unchecked Sendable {
        let app: NSRunningApplication
        let identity: SpatialDockProcessIdentity
        let window: AXUIElement
        let windowID: CGWindowID
    }

    enum CapturedCommandTarget {
        case native(CapturedNativeTarget)
        case external(CapturedExternalTarget)
    }

    private final class CommandCancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }

    func captureCommandTarget(app: NSRunningApplication?, nativeWindow: NSWindow?,
                              completion: @escaping @MainActor @Sendable (CapturedCommandTarget?) -> Void) {
        if let nativeWindow {
            guard !(nativeWindow is NSPanel), nativeWindow.windowNumber > 0, nativeWindow.isVisible,
                  !nativeWindow.isMiniaturized else { completion(nil); return }
            completion(.native(CapturedNativeTarget(nativeWindow)))
            return
        }
        guard let app, app.processIdentifier != getpid(),
              let identity = SpatialDockProcessIdentity.read(app),
              PermissionManager.isGranted(.accessibility) else { completion(nil); return }
        let pid = app.processIdentifier
        axQueue.async {
            var captured: CapturedExternalTarget?
            if SpatialDockProcessIdentity.read(app) == identity,
               let window = Self.exactFocusedAXWindow(for: pid),
               let id = SpatialDockAXWindowID.read(window) {
                captured = .init(app: app, identity: identity, window: window, windowID: id)
            }
            let result = captured
            DispatchQueue.main.async { completion(result.map(CapturedCommandTarget.external)) }
        }
    }

    @discardableResult
    func performCapturedCommand(_ action: WindowSnapAction, target: CapturedCommandTarget) async -> Bool {
        guard !Task.isCancelled else { return false }
        switch target {
        case .native(let captured):
            guard let window = captured.window, window.windowNumber == captured.windowNumber,
                  NSApp.windows.contains(where: { $0 === window }), window.isVisible, !window.isMiniaturized,
                  !(window is NSPanel) else { return false }
            linkedResize.cancelGesture()
            return applyActionToNSWindow(action == .sideBySideWithFinderX ? .leftHalf : action, window: window)
        case .external(let captured):
            guard PermissionManager.isGranted(.accessibility),
                  SpatialDockProcessIdentity.read(captured.app) == captured.identity else { return false }
            return await performWindowAction(action, targetApp: captured.app, capturedExternal: captured)
        }
    }

    @discardableResult
    func perform(_ action: WindowSnapAction, targetApp: NSRunningApplication? = nil) async -> Bool {
        await performWindowAction(action, targetApp: targetApp, capturedExternal: nil)
    }

    private func performWindowAction(_ action: WindowSnapAction, targetApp: NSRunningApplication?,
                                     capturedExternal: CapturedExternalTarget?) async -> Bool {
        guard !Task.isCancelled else { return false }
        linkedResize.cancelGesture()
        let app = targetApp ?? NSWorkspace.shared.frontmostApplication
        let nativeScreens = NSScreen.screens
        let screens = nativeScreens.map { screen in
            ScreenGeometry(frame:screen.frame,visibleFrame:SpatialDockWorkArea.shared.visibleFrame(for:screen),
                           displayID:SpatialDockController.displayID(screen))
        }
        let displays=nativeScreens.compactMap{screen in SpatialDockController.displayID(screen).map{SpatialDockDisplay(id:$0,bounds:CGDisplayBounds($0))}}
        guard !screens.isEmpty else { return false }
        let mouse = NSEvent.mouseLocation
        let mouseIndex = screens.firstIndex(where: { $0.frame.contains(mouse) }) ?? 0
        let primaryTop = screens.first(where: { $0.frame.origin == .zero })?.frame.maxY ?? screens[0].frame.maxY
        let splitGap: CGFloat = AppSettings.shared.linkedWindowDividerEnabled ? LinkedWindowTiling.defaultSplitGap : 0
        let isOwn = app?.processIdentifier == getpid()
        if action != .sideBySideWithFinderX, isOwn, let window = activeFinderXWindow() {
            return applyActionToNSWindow(action, window: window)
        }
        if action != .sideBySideWithFinderX && !PermissionManager.isGranted(.accessibility) {
            _ = PermissionManager.requestAccessibilityPrompt()
            return false
        }
        var screenIndex = mouseIndex
        var movedOther = false
        if let app, !isOwn, PermissionManager.isGranted(.accessibility) {
            let pid = app.processIdentifier
            let cancellation = CommandCancellation()
            let result: (Bool, Int, CGWindowID?, LinkedTileRecord?) = await withTaskCancellationHandler(operation: {
                await withCheckedContinuation { continuation in
                axQueue.async {
                    guard !cancellation.isCancelled, !app.isTerminated else {
                        continuation.resume(returning: (false, mouseIndex, nil, nil)); return
                    }
                    let selectedWindow: AXUIElement?
                    if let capturedExternal {
                        // Never fall back to a different focused/main window.
                        var owner: pid_t = 0
                        guard SpatialDockProcessIdentity.read(app) == capturedExternal.identity,
                              AXUIElementGetPid(capturedExternal.window, &owner) == .success, owner == pid,
                              SpatialDockAXWindowID.read(capturedExternal.window) == capturedExternal.windowID else {
                            continuation.resume(returning: (false, mouseIndex, nil, nil)); return
                        }
                        selectedWindow = capturedExternal.window
                    } else {
                        selectedWindow = Self.focusedAXWindow(for: pid)
                    }
                    guard let window = selectedWindow,
                          let current = Self.getAXWindowCocoaFrame(window, primaryScreenTopY: primaryTop) else {
                        continuation.resume(returning: (false, mouseIndex, nil, nil)); return
                    }
                    let index = Self.screenIndex(containing: current, in: screens) ?? mouseIndex
                    let target = Self.computeTargetCocoaFrame(action: action, currentFrame: current, currentScreenIndex: index, screens: screens, gap: splitGap)
                    let id = SpatialDockAXWindowID.read(window)
                    guard !cancellation.isCancelled, !app.isTerminated,
                          capturedExternal.map({ SpatialDockProcessIdentity.read(app) == $0.identity && id == $0.windowID }) ?? true
                    else { continuation.resume(returning: (false, index, id, nil)); return }
                    let ok = Self.setAXWindowFrame(window, cocoaFrame: target, primaryScreenTopY: primaryTop)
                    var linked:LinkedTileRecord?
                    if ok,action.participatesInLinkedResize,let id,let display=screens[index].displayID,
                       DockWindowActionExecutor.isStandard(window),DockWindowActionExecutor.minimizedState(window) == .visible,
                       let frame=Self.getAXWindowCocoaFrame(window,primaryScreenTopY:primaryTop) {
                        var full:CFTypeRef?,owner:pid_t=0
                        _=AXUIElementCopyAttributeValue(window,"AXFullScreen" as CFString,&full)
                        if (full as? NSNumber)?.boolValue != true,
                           AXUIElementGetPid(window,&owner) == .success,owner==pid {
                            linked=LinkedTileRecord.make(id:id,app:app,display:display,displays:displays,
                                                          workArea:screens[index].visibleFrame,frame:frame,
                                                          minimum:LinkedWindowResizeController.axMinimum(window),handle:window)
                        }
                    }
                    if action == .sideBySideWithFinderX && ok { _ = app.activate(options: []) }
                    continuation.resume(returning: (ok, index, id, linked))
                }
                }
            }, onCancel: { cancellation.cancel() })
            guard !Task.isCancelled else { return false }
            movedOther = result.0
            screenIndex = result.1
            if let record=result.3 {linkedResize.record(record)}
            else if let id=result.2 {linkedResize.forget(id)}
        } else if action == .sideBySideWithFinderX && !isOwn && app != nil {
            _ = PermissionManager.requestAccessibilityPrompt()
        }
        if action != .sideBySideWithFinderX {
            if !movedOther { NSSound.beep() }
            return movedOther
        }
        // An explicit unavailable external target must never move a different
        // Finder X window as a fallback.
        if capturedExternal != nil && !movedOther { return false }
        // No cross-process AX is needed on the main thread. The native Finder X
        // window only moves after the other application's read-back is complete.
        let visible = screens[screenIndex].visibleFrame
        let effectiveGap: CGFloat = AppSettings.shared.linkedWindowDividerEnabled ? LinkedWindowTiling.clampedSplitGap(forSpan: visible.width) : 0
        let halfW = floor((visible.width - effectiveGap) / 2)
        let left = NSRect(x: visible.minX, y: visible.minY, width: halfW, height: visible.height)
        let right = NSRect(x: visible.minX + halfW + effectiveGap, y: visible.minY, width: visible.width - halfW - effectiveGap, height: visible.height)
        if let fxWindow = onBringFinderXWindow?() ?? activeFinderXWindow() {
            fxWindow.setFrame(movedOther ? right : left, display: true, animate: true)
            fxWindow.makeKeyAndOrderFront(nil)
            registerNativeTile(fxWindow,screen:screens[screenIndex],displays:displays)
            return isOwn || movedOther || app == nil
        }
        return false
    }

    // MARK: - Native NSWindow Snapping (for FinderX's own windows)

    private func activeFinderXWindow() -> NSWindow? {
        if let key = NSApp.keyWindow, !(key is NSPanel) {
            return key
        }
        return NSApp.windows.first { $0.isVisible && !($0 is NSPanel) }
    }

    private func applyActionToNSWindow(_ action: WindowSnapAction, window: NSWindow) -> Bool {
        let currentScreen = window.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let currentScreen else { return false }
        let screens = NSScreen.screens
        guard let index = screens.firstIndex(of: currentScreen) else { return false }
        let geometries = screens.map { screen in
            ScreenGeometry(frame:screen.frame,visibleFrame:SpatialDockWorkArea.shared.visibleFrame(for:screen),
                           displayID:SpatialDockController.displayID(screen))
        }
        let displays=screens.compactMap{screen in SpatialDockController.displayID(screen).map{SpatialDockDisplay(id:$0,bounds:CGDisplayBounds($0))}}
        let splitGap: CGFloat = AppSettings.shared.linkedWindowDividerEnabled ? LinkedWindowTiling.defaultSplitGap : 0
        let targetFrame = Self.computeTargetCocoaFrame(action: action, currentFrame: window.frame, currentScreenIndex: index, screens: geometries, gap: splitGap)
        window.setFrame(targetFrame, display: true, animate: true)
        if action.participatesInLinkedResize {registerNativeTile(window,screen:geometries[index],displays:displays)}
        else if let id=SpatialDockPolicy.windowID(for:window.windowNumber){linkedResize.forget(id)}
        return true
    }

    private func registerNativeTile(_ window:NSWindow,screen:ScreenGeometry,displays:[SpatialDockDisplay]) {
        guard let id=SpatialDockPolicy.windowID(for:window.windowNumber) else{return}
        guard window.isVisible,!window.isMiniaturized,window.styleMask.contains(.resizable),
              !window.styleMask.contains(.fullScreen),!(window is NSPanel),
              let display=screen.displayID,
              let record=LinkedTileRecord.make(id:id,app:NSRunningApplication.current,display:display,displays:displays,
                                               workArea:screen.visibleFrame,frame:window.frame,
                                               minimum:LinkedWindowTiling.nativeMinimumSize(for: window),handle:nil,
                                               nativeIdentity:LinkedNativeTileIdentity(window)) else{linkedResize.forget(id);return}
        linkedResize.record(record)
    }

    // MARK: - Accessibility AXUIElement Snapping

    nonisolated private static func exactFocusedAXWindow(for pid: pid_t) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.20)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let window = value as! AXUIElement
        var owner: pid_t = 0
        guard AXUIElementGetPid(window, &owner) == .success, owner == pid else { return nil }
        return window
    }

    nonisolated private static func focusedAXWindow(for pid: pid_t) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.20)
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &value) == .success,
           let val = value, CFGetTypeID(val) == AXUIElementGetTypeID() {
            return (val as! AXUIElement)
        }
        if AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &value) == .success,
           let val = value, CFGetTypeID(val) == AXUIElementGetTypeID() {
            return (val as! AXUIElement)
        }
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
           let list = value as? [AXUIElement], let first = list.first {
            return first
        }
        return nil
    }

    #if DEBUG
    /// Native fixture uses an unshown owned window and synthetic work area.
    /// No AX request, real screen work-area lease, registration, or activation.
    static func snapFixture(_ window: NSWindow, action: WindowSnapAction, workArea: CGRect, gap: CGFloat = 0) {
        let target = computeTargetCocoaFrame(action: action, currentFrame: window.frame,
            currentScreenIndex: 0, screens: [.init(frame: workArea, visibleFrame: workArea, displayID: nil)], gap: gap)
        window.setFrame(target, display: false, animate: false)
    }
    #endif

    // MARK: - Geometry & Coordinate Conversion (Cocoa bottom-left <-> AX top-left)

    nonisolated private static func getAXWindowCocoaFrame(_ axWindow: AXUIElement, primaryScreenTopY: CGFloat) -> NSRect? {
        AXUIElementSetMessagingTimeout(axWindow, 0.20)
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axWindow, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(axWindow, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef,
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }
        var axPos = CGPoint.zero
        var axSize = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &axPos),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &axSize) else {
            return nil
        }
        let cocoaY = primaryScreenTopY - axPos.y - axSize.height
        return NSRect(x: axPos.x, y: cocoaY, width: axSize.width, height: axSize.height)
    }

    nonisolated private static func setAXWindowFrame(_ axWindow: AXUIElement, cocoaFrame: NSRect, primaryScreenTopY: CGFloat) -> Bool {
        // In-process AX writes run synchronously on the calling thread and trap off
        // the main thread on macOS 27. Own windows use `applyActionToNSWindow`.
        var owner: pid_t = 0
        guard AXUIElementGetPid(axWindow, &owner) != .success || owner != getpid() else { return false }
        let axX = cocoaFrame.origin.x
        let axY = primaryScreenTopY - cocoaFrame.maxY
        var point = CGPoint(x: round(axX), y: round(axY))
        var size = CGSize(width: round(cocoaFrame.width), height: round(cocoaFrame.height))

        guard let posVal = AXValueCreate(.cgPoint, &point), let sizeVal = AXValueCreate(.cgSize, &size) else { return false }
        AXUIElementSetMessagingTimeout(axWindow, 0.20)
        _ = AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, posVal)
        let sizeResult = AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, sizeVal)
        let positionResult = AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, posVal)
        return verifiesAXFrame(sizeResult: sizeResult, positionResult: positionResult,
                               actual: sizeResult == .success && positionResult == .success
                                   ? getAXWindowCocoaFrame(axWindow, primaryScreenTopY: primaryScreenTopY) : nil,
                               target: cocoaFrame)
    }

    nonisolated static func verifiesAXFrame(sizeResult: AXError, positionResult: AXError,
                                           actual: CGRect?, target: CGRect) -> Bool {
        guard sizeResult == .success, positionResult == .success, let actual else { return false }
        return abs(actual.minX - target.minX) <= 3 && abs(actual.minY - target.minY) <= 3
            && abs(actual.width - target.width) <= 3 && abs(actual.height - target.height) <= 3
    }

    nonisolated private static func screenIndex(containing rect: CGRect, in screens: [ScreenGeometry]) -> Int? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if let exact = screens.firstIndex(where: { $0.frame.contains(center) }) { return exact }
        return screens.indices.max { a, b in
            let ia = screens[a].frame.intersection(rect), ib = screens[b].frame.intersection(rect)
            return ia.width * ia.height < ib.width * ib.height
        }
    }

    nonisolated private static func computeTargetCocoaFrame(action: WindowSnapAction, currentFrame: NSRect, currentScreenIndex: Int, screens: [ScreenGeometry], gap: CGFloat = 0) -> NSRect {
        let v = screens[currentScreenIndex].visibleFrame
        let gx = gap > 0 ? LinkedWindowTiling.clampedSplitGap(forSpan: v.width, desired: gap) : 0
        let gy = gap > 0 ? LinkedWindowTiling.clampedSplitGap(forSpan: v.height, desired: gap) : 0
        let halfW = floor((v.width - gx) / 2.0)
        let halfH = floor((v.height - gy) / 2.0)

        switch action {
        case .leftHalf:
            return NSRect(x: v.minX, y: v.minY, width: halfW, height: v.height)
        case .rightHalf:
            return NSRect(x: v.minX + halfW + gx, y: v.minY, width: v.width - halfW - gx, height: v.height)
        case .topHalf:
            return NSRect(x: v.minX, y: v.minY + halfH + gy, width: v.width, height: v.height - halfH - gy)
        case .bottomHalf:
            return NSRect(x: v.minX, y: v.minY, width: v.width, height: halfH)
        case .topLeftQuarter:
            return NSRect(x: v.minX, y: v.minY + halfH + gy, width: halfW, height: v.height - halfH - gy)
        case .topRightQuarter:
            return NSRect(x: v.minX + halfW + gx, y: v.minY + halfH + gy, width: v.width - halfW - gx, height: v.height - halfH - gy)
        case .bottomLeftQuarter:
            return NSRect(x: v.minX, y: v.minY, width: halfW, height: halfH)
        case .bottomRightQuarter:
            return NSRect(x: v.minX + halfW + gx, y: v.minY, width: v.width - halfW - gx, height: halfH)
        case .center:
            let w = min(currentFrame.width, v.width)
            let h = min(currentFrame.height, v.height)
            return NSRect(
                x: v.minX + floor((v.width - w) / 2.0),
                y: v.minY + floor((v.height - h) / 2.0),
                width: w,
                height: h
            )
        case .maximize:
            return v
        case .nextDisplay, .previousDisplay:
            guard screens.count > 1 else { return currentFrame }
            let idx = currentScreenIndex
            let delta = (action == .nextDisplay) ? 1 : -1
            let nextIdx = (idx + delta + screens.count) % screens.count
            let targetV = screens[nextIdx].visibleFrame
            let w = min(currentFrame.width, targetV.width)
            let h = min(currentFrame.height, targetV.height)
            // Preserve relative position or center cleanly on target display
            let relX = (v.width > 0) ? (currentFrame.minX - v.minX) / v.width : 0.1
            let relY = (v.height > 0) ? (currentFrame.minY - v.minY) / v.height : 0.1
            let x = min(max(targetV.minX + relX * targetV.width, targetV.minX), targetV.maxX - w)
            let y = min(max(targetV.minY + relY * targetV.height, targetV.minY), targetV.maxY - h)
            return NSRect(x: x, y: y, width: w, height: h)
        case .sideBySideWithFinderX:
            return NSRect(x: v.minX, y: v.minY, width: halfW, height: v.height)
        }
    }
}
