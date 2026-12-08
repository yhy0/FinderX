//
//  CGSBridging.swift
//  Orbit
//
//  Private CGS (Window Server) API bridging for menu bar item enumeration
//  and space management. Adapted from Ice's Bridging layer - the core mechanism
//  needs CGS to enumerate menu bar item windows and detect fullscreen spaces,
//  since public CGWindowList APIs don't expose "menu bar item only" filtering.
//

import ApplicationServices
import CoreGraphics
import Foundation
import OSLog

// MARK: - Bridged Types

typealias CGSConnectionID = Int32
typealias CGSSpaceID = size_t

enum CGSSpaceType: UInt32 {
    case user = 0
    case system = 2
    case fullscreen = 4
}

struct CGSSpaceMask: OptionSet {
    let rawValue: UInt32

    static let includesCurrent = CGSSpaceMask(rawValue: 1 << 0)
    static let includesOthers = CGSSpaceMask(rawValue: 1 << 1)
    static let includesUser = CGSSpaceMask(rawValue: 1 << 2)
    static let includesVisible = CGSSpaceMask(rawValue: 1 << 16)

    static let allSpaces: CGSSpaceMask = [.includesUser, .includesOthers, .includesCurrent]
    static let allVisibleSpaces: CGSSpaceMask = [.includesVisible, .allSpaces]
}

// MARK: - CGS Function Declarations

@_silgen_name("CGSMainConnectionID")
func CGSMainConnectionID() -> CGSConnectionID

@_silgen_name("CGSGetActiveSpace")
func CGSGetActiveSpace(_ cid: CGSConnectionID) -> CGSSpaceID

@_silgen_name("CGSCopySpacesForWindows")
func CGSCopySpacesForWindows(
    _ cid: CGSConnectionID,
    _ mask: UInt32,
    _ windowIDs: CFArray
) -> Unmanaged<CFArray>?

@_silgen_name("CGSSpaceGetType")
func CGSSpaceGetType(
    _ cid: CGSConnectionID,
    _ sid: CGSSpaceID
) -> UInt32

@_silgen_name("CGSGetWindowCount")
func CGSGetWindowCount(
    _ cid: CGSConnectionID,
    _ targetCID: CGSConnectionID,
    _ outCount: inout Int32
) -> CGError

@_silgen_name("CGSGetOnScreenWindowCount")
func CGSGetOnScreenWindowCount(
    _ cid: CGSConnectionID,
    _ targetCID: CGSConnectionID,
    _ outCount: inout Int32
) -> CGError

@_silgen_name("CGSGetWindowList")
func CGSGetWindowList(
    _ cid: CGSConnectionID,
    _ targetCID: CGSConnectionID,
    _ count: Int32,
    _ list: UnsafeMutablePointer<CGWindowID>,
    _ outCount: inout Int32
) -> CGError

@_silgen_name("CGSGetOnScreenWindowList")
func CGSGetOnScreenWindowList(
    _ cid: CGSConnectionID,
    _ targetCID: CGSConnectionID,
    _ count: Int32,
    _ list: UnsafeMutablePointer<CGWindowID>,
    _ outCount: inout Int32
) -> CGError

@_silgen_name("CGSGetProcessMenuBarWindowList")
func CGSGetProcessMenuBarWindowList(
    _ cid: CGSConnectionID,
    _ targetCID: CGSConnectionID,
    _ count: Int32,
    _ list: UnsafeMutablePointer<CGWindowID>,
    _ outCount: inout Int32
) -> CGError

@_silgen_name("CGSGetScreenRectForWindow")
func CGSGetScreenRectForWindow(
    _ cid: CGSConnectionID,
    _ wid: CGWindowID,
    _ outRect: inout CGRect
) -> CGError

/// AX extras 子项 → Window Server 窗口号。macOS 26 起菜单栏图标由控制中心
/// 托管，CG 窗口列表不再按 App 拆条，只能靠这个私有入口把 AX 元素对回去。
@_silgen_name("_AXUIElementGetWindow")
func AXUIElementGetWindow(
    _ element: AXUIElement,
    _ identifier: UnsafeMutablePointer<CGWindowID>
) -> AXError

// MARK: - MenuBarBridging

/// A namespace for bridged CGS functionality used by the MenuBar module.
enum MenuBarBridging {
    // MARK: Space

    /// The identifier of the active space.
    static var activeSpaceID: CGSSpaceID {
        CGSGetActiveSpace(CGSMainConnectionID())
    }

    /// Returns `true` if the space with the given identifier is a fullscreen space.
    static func isSpaceFullscreen(_ spaceID: CGSSpaceID) -> Bool {
        CGSSpaceType(rawValue: CGSSpaceGetType(CGSMainConnectionID(), spaceID)) == .fullscreen
    }

    /// Returns `true` if the active space is a fullscreen space.
    static var isActiveSpaceFullscreen: Bool {
        isSpaceFullscreen(activeSpaceID)
    }

    /// Returns the space IDs containing the given window.
    private static func getSpaceList(for windowID: CGWindowID, option: CGSSpaceMask) -> [CGSSpaceID] {
        guard let spaces = CGSCopySpacesForWindows(CGSMainConnectionID(), option.rawValue, [windowID] as CFArray) else {
            return []
        }
        guard let spaceIDs = spaces.takeRetainedValue() as? [CGSSpaceID] else {
            return []
        }
        return spaceIDs
    }

    /// Returns `true` if the window is on the active space.
    static func isWindowOnActiveSpace(_ windowID: CGWindowID) -> Bool {
        getSpaceList(for: windowID, option: .allSpaces).contains(activeSpaceID)
    }

    // MARK: Window List

    /// Options that determine which window IDs to return.
    struct WindowListOption: OptionSet {
        let rawValue: Int

        static let onScreen = WindowListOption(rawValue: 1 << 0)
        static let menuBarItems = WindowListOption(rawValue: 1 << 1)
        static let activeSpace = WindowListOption(rawValue: 1 << 2)
    }

    /// Returns the total window count.
    private static func getWindowCount() -> Int {
        var count: Int32 = 0
        _ = CGSGetWindowCount(CGSMainConnectionID(), 0, &count)
        return max(0, Int(count))
    }

    /// Returns the on-screen window count.
    private static func getOnScreenWindowCount() -> Int {
        var count: Int32 = 0
        _ = CGSGetOnScreenWindowCount(CGSMainConnectionID(), 0, &count)
        return max(0, Int(count))
    }

    /// Returns all window IDs.
    private static func getWindowList() -> [CGWindowID] {
        let count = getWindowCount()
        var list = [CGWindowID](repeating: 0, count: count)
        var realCount: Int32 = 0
        let result = CGSGetWindowList(CGSMainConnectionID(), 0, Int32(count), &list, &realCount)
        guard result == .success else { return [] }
        // Clamp to buffer size - CGS could return more items than the
        // buffer holds if windows were added between count and list calls.
        let safeCount = min(Int(realCount), count)
        return [CGWindowID](list[..<safeCount])
    }

    /// Returns on-screen window IDs.
    private static func getOnScreenWindowList() -> [CGWindowID] {
        let count = getOnScreenWindowCount()
        var list = [CGWindowID](repeating: 0, count: count)
        var realCount: Int32 = 0
        let result = CGSGetOnScreenWindowList(CGSMainConnectionID(), 0, Int32(count), &list, &realCount)
        guard result == .success else { return [] }
        let safeCount = min(Int(realCount), count)
        return [CGWindowID](list[..<safeCount])
    }

    /// Returns menu bar item window IDs (all processes' menu bar windows).
    private static func getMenuBarWindowList() -> [CGWindowID] {
        let count = getWindowCount()
        var list = [CGWindowID](repeating: 0, count: count)
        var realCount: Int32 = 0
        let result = CGSGetProcessMenuBarWindowList(CGSMainConnectionID(), 0, Int32(count), &list, &realCount)
        if result == .success {
            let safeCount = min(Int(realCount), count)
            let ids = [CGWindowID](list[..<safeCount])
            if !ids.isEmpty { return ids }
        }

        // `CGSGetProcessMenuBarWindowList` is a private API and its output
        // changed on macOS 26, where Control Center reparents status items. When
        // it hands back nothing the layout model ends up with zero items: the
        // settings page lists no apps at all and there is nothing to drag. Fall
        // back to the public window list filtered by the status window level.
        let fallback = statusLevelWindowList()
        if !fallback.isEmpty {
            MenuBarLogger.bridging.info(
                "Menu bar window list fell back to CGWindowList (\(fallback.count) windows)"
            )
        }
        return fallback
    }

    /// Public-API fallback for the menu bar item list: every window sitting at
    /// `kCGStatusWindowLevel`, i.e. the level the Window Server uses for menu
    /// bar items of all processes.
    private static func statusLevelWindowList() -> [CGWindowID] {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionAll],
            kCGNullWindowID
        ) as? [CFDictionary] else {
            return []
        }
        return windows.compactMap { window in
            guard let info = window as? [CFString: CFTypeRef],
                  let layer = info[kCGWindowLayer] as? Int,
                  layer == Int(kCGStatusWindowLevel),
                  let number = info[kCGWindowNumber] as? CGWindowID
            else { return nil }
            return number
        }
    }

    /// Returns on-screen menu bar item window IDs.
    private static func getOnScreenMenuBarWindowList() -> [CGWindowID] {
        let onScreen = Set(getOnScreenWindowList())
        return getMenuBarWindowList().filter(onScreen.contains)
    }

    /// Returns a list of window IDs filtered by the given options.
    static func getWindowList(option: WindowListOption = []) -> [CGWindowID] {
        MenuBarLogger.bridging.debug("getWindowList option=\(option.rawValue)")
        let list: [CGWindowID]
        if option.contains(.menuBarItems) {
            list = option.contains(.onScreen) ? getOnScreenMenuBarWindowList() : getMenuBarWindowList()
        } else if option.contains(.onScreen) {
            list = getOnScreenWindowList()
        } else {
            list = getWindowList()
        }
        return option.contains(.activeSpace) ? list.filter(isWindowOnActiveSpace) : list
    }

    /// Returns the screen-space frame for the given window ID.
    static func getWindowFrame(for windowID: CGWindowID) -> CGRect? {
        var rect = CGRect.zero
        let result = CGSGetScreenRectForWindow(CGSMainConnectionID(), windowID, &rect)
        guard result == .success else { return nil }
        return rect
    }
}
