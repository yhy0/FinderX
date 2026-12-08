import Foundation
import OSLog

extension Notification.Name {
    static let menuBarStateDidChange = Notification.Name("FinderX.menuBarStateDidChange")
}

enum MenuBarLogger {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.local.FinderX"

    static let controller = Logger(subsystem: subsystem, category: "MenuBar.Controller")
    static let section = Logger(subsystem: subsystem, category: "MenuBar.Section")
    static let controlItem = Logger(subsystem: subsystem, category: "MenuBar.ControlItem")
    static let eventManager = Logger(subsystem: subsystem, category: "MenuBar.EventManager")
    static let bridging = Logger(subsystem: subsystem, category: "MenuBar.Bridging")
    static let itemManager = Logger(subsystem: subsystem, category: "MenuBar.ItemManager")
    static let iceBar = Logger(subsystem: subsystem, category: "MenuBar.IceBar")
    static let imageCache = Logger(subsystem: subsystem, category: "MenuBar.ImageCache")
}
