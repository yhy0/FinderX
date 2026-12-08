//
//  WindowInfo.swift
//  Orbit
//
//  Lightweight window info struct for menu bar item enumeration.
//  Wraps CGWindowListCopyWindowInfo dictionaries to expose the fields
//  the MenuBar module needs (frame, layer, title, ownerPID, isOnScreen).
//

import AppKit

struct WindowInfo: Equatable, Hashable {
    let windowID: CGWindowID
    let frame: CGRect
    let title: String?
    let layer: Int
    let alpha: Double
    let ownerPID: pid_t
    let ownerName: String?
    let isOnScreen: Bool

    /// The application that owns the window.
    var owningApplication: NSRunningApplication? {
        NSRunningApplication(processIdentifier: ownerPID)
    }

    /// `true` if the window represents a menu bar item (status item layer).
    var isMenuBarItem: Bool {
        layer == kCGStatusWindowLevel
    }

    /// `true` if the window belongs to the window server.
    var isWindowServerWindow: Bool {
        ownerName == "Window Server"
    }

    init(
        windowID: CGWindowID,
        frame: CGRect,
        title: String?,
        layer: Int,
        alpha: Double,
        ownerPID: pid_t,
        ownerName: String?,
        isOnScreen: Bool
    ) {
        self.windowID = windowID
        self.frame = frame
        self.title = title
        self.layer = layer
        self.alpha = alpha
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.isOnScreen = isOnScreen
    }

    /// Creates a `WindowInfo` from a CGWindowList dictionary.
    init?(dictionary: CFDictionary) {
        guard
            let info = dictionary as? [CFString: CFTypeRef],
            let windowID = info[kCGWindowNumber] as? CGWindowID,
            let boundsDict = info[kCGWindowBounds] as? NSDictionary,
            let frame = CGRect(dictionaryRepresentation: boundsDict),
            let layer = info[kCGWindowLayer] as? Int,
            let alpha = info[kCGWindowAlpha] as? Double,
            let ownerPID = info[kCGWindowOwnerPID] as? pid_t
        else {
            return nil
        }
        self.windowID = windowID
        self.frame = frame
        self.title = info[kCGWindowName] as? String
        self.layer = layer
        self.alpha = alpha
        self.ownerPID = ownerPID
        self.ownerName = info[kCGWindowOwnerName] as? String
        self.isOnScreen = info[kCGWindowIsOnscreen] as? Bool ?? false
    }

    /// Creates a `WindowInfo` for the given window ID by looking it up
    /// via `CGWindowListCopyWindowInfo`.
    init?(windowID: CGWindowID) {
        guard
            let array = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [CFDictionary],
            let dict = array.first
        else {
            return nil
        }
        self.init(dictionary: dict)
    }

    // MARK: - Bulk Queries

    /// Returns all on-screen windows, optionally excluding desktop windows.
    static func getOnScreenWindows(excludeDesktopWindows: Bool = true) -> [WindowInfo] {
        var option: CGWindowListOption = [.optionOnScreenOnly]
        if excludeDesktopWindows {
            option.insert(.excludeDesktopElements)
        }
        guard let array = CGWindowListCopyWindowInfo(option, kCGNullWindowID) as? [CFDictionary] else {
            return []
        }
        return array.compactMap { WindowInfo(dictionary: $0) }
    }

    /// Returns the menu bar window for the given display.
    static func getMenuBarWindow(from windows: [WindowInfo], for displayID: CGDirectDisplayID) -> WindowInfo? {
        let displayBounds = CGDisplayBounds(displayID)
        return windows.first { window in
            window.layer == CGWindowLevelForKey(.mainMenuWindow)
            && window.frame.intersects(displayBounds)
        }
    }

    /// Returns the wallpaper window for the given display.
    static func getWallpaperWindow(from windows: [WindowInfo], for displayID: CGDirectDisplayID) -> WindowInfo? {
        let displayBounds = CGDisplayBounds(displayID)
        return windows.first { window in
            window.layer == CGWindowLevelForKey(.desktopWindow)
            && window.frame.intersects(displayBounds)
        }
    }
}
