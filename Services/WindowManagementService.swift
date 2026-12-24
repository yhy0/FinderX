import AppKit
import ApplicationServices
import Carbon
import Foundation

// MARK: - Window Snapping Actions

enum WindowSnapAction: String, CaseIterable {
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

    private var isRegistered = false
    private var registeredShortcuts: [WindowSnapAction: ClipboardShortcut] = [:]

    private init() {}

    func syncRunningState() {
        let enabled = AppSettings.shared.windowManagementEnabled
        if enabled {
            reloadHotKeys()
        } else if isRegistered {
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
                _ = WindowManagementService.shared.perform(action, targetApp: nil)
            }) {
                registeredShortcuts[action] = shortcut
            } else {
                registeredShortcuts.removeValue(forKey: action)
            }
        }
        isRegistered = true
    }

    func stop() {
        guard isRegistered || !registeredShortcuts.isEmpty else { return }
        for action in WindowSnapAction.allCases {
            GlobalHotKeyService.shared.unregister(key: action.hotKeyIdentifier)
        }
        registeredShortcuts.removeAll()
        isRegistered = false
    }

    @discardableResult
    func perform(_ action: WindowSnapAction, targetApp: NSRunningApplication? = nil) -> Bool {
        if action == .sideBySideWithFinderX {
            return performSideBySideWithFinderX(targetApp: targetApp)
        }

        let app = targetApp ?? NSWorkspace.shared.frontmostApplication
        // If FinderX itself is the target, we can directly move the active NSWindow without needing AX!
        if let app, app.processIdentifier == getpid() {
            if let window = activeFinderXWindow() {
                return applyActionToNSWindow(action, window: window)
            }
        }

        guard PermissionManager.isGranted(.accessibility) else {
            _ = PermissionManager.requestAccessibilityPrompt()
            return false
        }
        guard let app, let axWindow = focusedAXWindow(for: app.processIdentifier) else {
            NSSound.beep()
            return false
        }
        return applyActionToAXWindow(action, axWindow: axWindow)
    }

    // MARK: - Side-by-Side with Finder X

    private func performSideBySideWithFinderX(targetApp: NSRunningApplication?) -> Bool {
        let activeApp = targetApp ?? NSWorkspace.shared.frontmostApplication
        let screen = screenForAppOrMouse(activeApp)
        let visible = screen.visibleFrame
        let halfW = floor(visible.width / 2.0)
        let leftCocoa = NSRect(x: visible.minX, y: visible.minY, width: halfW, height: visible.height)
        let rightCocoa = NSRect(x: visible.minX + halfW, y: visible.minY, width: visible.width - halfW, height: visible.height)

        var movedOther = false
        if let other = activeApp, other.processIdentifier != getpid() {
            if PermissionManager.isGranted(.accessibility),
               let axWindow = focusedAXWindow(for: other.processIdentifier) {
                other.activate(options: [])
                setAXWindowFrame(axWindow, cocoaFrame: leftCocoa)
                movedOther = true
            } else if !PermissionManager.isGranted(.accessibility) {
                _ = PermissionManager.requestAccessibilityPrompt()
            }
        }

        if let fxWindow = onBringFinderXWindow?() ?? activeFinderXWindow() {
            fxWindow.setFrame(movedOther ? rightCocoa : leftCocoa, display: true, animate: true)
            fxWindow.makeKeyAndOrderFront(nil)
            return true
        }
        return movedOther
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
        let targetFrame = computeTargetCocoaFrame(action: action, currentFrame: window.frame, currentScreen: currentScreen)
        window.setFrame(targetFrame, display: true, animate: true)
        return true
    }

    // MARK: - Accessibility AXUIElement Snapping

    private func focusedAXWindow(for pid: pid_t) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(pid)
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

    private func applyActionToAXWindow(_ action: WindowSnapAction, axWindow: AXUIElement) -> Bool {
        guard let currentCocoa = getAXWindowCocoaFrame(axWindow) else {
            NSSound.beep()
            return false
        }
        let currentScreen = screenContaining(cocoaRect: currentCocoa) ?? NSScreen.main ?? NSScreen.screens.first
        guard let currentScreen else { return false }
        let targetCocoa = computeTargetCocoaFrame(action: action, currentFrame: currentCocoa, currentScreen: currentScreen)
        setAXWindowFrame(axWindow, cocoaFrame: targetCocoa)
        return true
    }

    // MARK: - Geometry & Coordinate Conversion (Cocoa bottom-left <-> AX top-left)

    private var primaryScreenTopY: CGFloat {
        // Primary screen (origin 0,0 in Cocoa) defines the top-left origin for AX coordinates.
        if let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first {
            return primary.frame.maxY
        }
        return 0
    }

    private func getAXWindowCocoaFrame(_ axWindow: AXUIElement) -> NSRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axWindow, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(axWindow, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef else {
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

    private func setAXWindowFrame(_ axWindow: AXUIElement, cocoaFrame: NSRect) {
        let axX = cocoaFrame.origin.x
        let axY = primaryScreenTopY - cocoaFrame.maxY
        var point = CGPoint(x: round(axX), y: round(axY))
        var size = CGSize(width: round(cocoaFrame.width), height: round(cocoaFrame.height))

        if let posVal = AXValueCreate(.cgPoint, &point) {
            AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, posVal)
        }
        if let sizeVal = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, sizeVal)
        }
        // Re-apply position once after resizing (needed when moving across displays or shrinking)
        if let posVal = AXValueCreate(.cgPoint, &point) {
            AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, posVal)
        }
    }

    private func screenContaining(cocoaRect: NSRect) -> NSScreen? {
        let center = NSPoint(x: cocoaRect.midX, y: cocoaRect.midY)
        if let exact = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return exact
        }
        return NSScreen.screens.max { a, b in
            let ia = a.frame.intersection(cocoaRect)
            let ib = b.frame.intersection(cocoaRect)
            return (ia.width * ia.height) < (ib.width * ib.height)
        }
    }

    private func screenForAppOrMouse(_ app: NSRunningApplication?) -> NSScreen {
        if let app, PermissionManager.isGranted(.accessibility),
           let axWin = focusedAXWindow(for: app.processIdentifier),
           let frame = getAXWindowCocoaFrame(axWin),
           let s = screenContaining(cocoaRect: frame) {
            return s
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func computeTargetCocoaFrame(action: WindowSnapAction, currentFrame: NSRect, currentScreen: NSScreen) -> NSRect {
        let v = currentScreen.visibleFrame
        let halfW = floor(v.width / 2.0)
        let halfH = floor(v.height / 2.0)

        switch action {
        case .leftHalf:
            return NSRect(x: v.minX, y: v.minY, width: halfW, height: v.height)
        case .rightHalf:
            return NSRect(x: v.minX + halfW, y: v.minY, width: v.width - halfW, height: v.height)
        case .topHalf:
            return NSRect(x: v.minX, y: v.minY + halfH, width: v.width, height: v.height - halfH)
        case .bottomHalf:
            return NSRect(x: v.minX, y: v.minY, width: v.width, height: halfH)
        case .topLeftQuarter:
            return NSRect(x: v.minX, y: v.minY + halfH, width: halfW, height: v.height - halfH)
        case .topRightQuarter:
            return NSRect(x: v.minX + halfW, y: v.minY + halfH, width: v.width - halfW, height: v.height - halfH)
        case .bottomLeftQuarter:
            return NSRect(x: v.minX, y: v.minY, width: halfW, height: halfH)
        case .bottomRightQuarter:
            return NSRect(x: v.minX + halfW, y: v.minY, width: v.width - halfW, height: halfH)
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
            let screens = NSScreen.screens
            guard screens.count > 1,
                  let idx = screens.firstIndex(of: currentScreen) else {
                return currentFrame
            }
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
