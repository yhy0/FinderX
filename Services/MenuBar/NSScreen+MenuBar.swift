//
//  NSScreen+MenuBar.swift
//  FinderX
//
//  NSScreen convenience extensions for the MenuBar module. Provides
//  displayID, screenWithMouse, hasNotch, frameOfNotch, auto-hide-aware
//  menu bar hit testing, and bidirectional AppKit <-> CG coordinate conversion.
//

import AppKit

extension NSScreen {
    /// The screen containing the mouse pointer.
    static var screenWithMouse: NSScreen? {
        screens.first { $0.frame.contains(NSEvent.mouseLocation) }
    }

    /// The CoreGraphics display identifier for this screen.
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
    }

    /// 指针是否落在这块屏幕顶部的菜单栏条带里（含多屏及「自动隐藏菜单栏」模式）。
    func containsMenuBarMouse(_ location: NSPoint) -> Bool {
        guard location.x >= frame.minX && location.x < frame.maxX else { return false }
        let visibleDelta = frame.maxY - visibleFrame.maxY
        let fallbackHeight: CGFloat = hasNotch ? max(safeAreaInsets.top, 33) : 30
        let effectiveBarHeight = max(visibleDelta > 0 ? visibleDelta : fallbackHeight, fallbackHeight)
        return location.y >= frame.maxY - effectiveBarHeight && location.y <= frame.maxY + 1
    }

    /// 指针所在菜单栏对应的屏幕。比 `NSScreen.main` 可靠：主屏是键盘焦点所在，
    /// 不是鼠标所在。Ice 在非全屏时也用 `NSScreen.main`，副屏悬停因此失效。
    static func menuBarScreenContainingMouse(
        _ location: NSPoint = NSEvent.mouseLocation
    ) -> NSScreen? {
        screens.first { $0.containsMenuBarMouse(location) } ?? screenWithMouse
    }

    /// `true` if this screen has a physical notch.
    var hasNotch: Bool {
        if #available(macOS 12.0, *) {
            return auxiliaryTopLeftArea != nil || auxiliaryTopRightArea != nil
        }
        return false
    }

    /// The frame of the notch area in AppKit coordinates, or `nil` if
    /// the screen has no notch.
    var frameOfNotch: CGRect? {
        guard
            hasNotch,
            let leftArea = auxiliaryTopLeftArea,
            let rightArea = auxiliaryTopRightArea
        else { return nil }
        return CGRect(
            x: leftArea.maxX,
            y: frame.maxY - safeAreaInsets.top,
            width: max(0, rightArea.minX - leftArea.maxX),
            height: safeAreaInsets.top
        )
    }

    /// 实际菜单栏窗口高度（带按显示器轻量缓存，避免高频枚举全部窗口；外接无刘海屏自动隐藏时保底 30pt）。
    private static var cachedBarHeights: [CGDirectDisplayID: (height: CGFloat, timestamp: TimeInterval)] = [:]

    var menuBarHeight: CGFloat {
        let did = displayID
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = Self.cachedBarHeights[did], now - cached.timestamp < 5.0 {
            return cached.height
        }

        let windows = WindowInfo.getOnScreenWindows(excludeDesktopWindows: false)
        if let menuBarWindow = WindowInfo.getMenuBarWindow(from: windows, for: did),
           menuBarWindow.frame.height > 0
        {
            Self.cachedBarHeights[did] = (menuBarWindow.frame.height, now)
            return menuBarWindow.frame.height
        }

        let visibleFrameDelta = frame.maxY - visibleFrame.maxY
        let fallback: CGFloat = hasNotch ? max(safeAreaInsets.top, 33) : 30
        let resolved = visibleFrameDelta > 0 ? visibleFrameDelta : fallback
        Self.cachedBarHeights[did] = (resolved, now)
        return resolved
    }
}

/// AppKit ↔ CoreGraphics 菜单栏坐标。CGWindow / AX 用主屏左上原点、Y 向下；
/// `NSWindow.frame` 用全局左下原点、Y 向上。
enum MenuBarGeometry {
    static func cgRect(fromAppKit rect: CGRect) -> CGRect {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) })
            ?? NSScreen.main
        else { return rect }
        let displayBounds = CGDisplayBounds(screen.displayID)
        return CGRect(
            x: displayBounds.minX + (rect.minX - screen.frame.minX),
            y: displayBounds.minY + (screen.frame.maxY - rect.maxY),
            width: rect.width,
            height: rect.height
        )
    }

    /// CoreGraphics (top-left origin) rect → AppKit (bottom-left origin) rect.
    static func appKitRect(fromCG rect: CGRect) -> CGRect {
        guard let screen = screen(containing: rect) ?? NSScreen.main else { return rect }
        let displayBounds = CGDisplayBounds(screen.displayID)
        return CGRect(
            x: screen.frame.minX + (rect.minX - displayBounds.minX),
            y: screen.frame.maxY - (rect.maxY - displayBounds.minY),
            width: rect.width,
            height: rect.height
        )
    }

    static func screen(containing cgFrame: CGRect) -> NSScreen? {
        // 对于展开态的超宽隐藏分隔项（width ≈ 屏宽），midX 会落到左侧屏幕甚至屏外，
        // 优先用右边缘锚点（maxX - 4）定位所属显示器，再回退到中心点与交集。
        let rightAnchor = CGPoint(x: max(cgFrame.minX, cgFrame.maxX - 4), y: cgFrame.midY)
        if cgFrame.width > 300,
           let anchored = NSScreen.screens.first(where: { CGDisplayBounds($0.displayID).contains(rightAnchor) }) {
            return anchored
        }
        let center = CGPoint(x: cgFrame.midX, y: cgFrame.midY)
        if let exact = NSScreen.screens.first(where: { CGDisplayBounds($0.displayID).contains(center) }) {
            return exact
        }
        return NSScreen.screens.first { CGDisplayBounds($0.displayID).intersects(cgFrame) }
    }

    static func screen(containingPoint cgPoint: CGPoint) -> NSScreen? {
        NSScreen.screens.first { CGDisplayBounds($0.displayID).contains(cgPoint) }
    }

    static func displayID(containing frame: CGRect) -> CGDirectDisplayID? {
        screen(containing: frame)?.displayID
    }
}
