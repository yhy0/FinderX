import AppKit

@MainActor
enum FileWindowSizing {
    enum Layout {
        case workspace(WorkspaceLayout)
        case singlePane
    }

    static let maximumSidebarWidth: CGFloat = 260

    static var launchScreenFrame: NSRect {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    static func initialFrame(
        in visible: NSRect, layout: Layout, rowHeight: CGFloat, cascadeIndex: Int = 0
    ) -> NSRect {
        let columns: CGFloat
        let rows: CGFloat
        switch layout {
        case .singlePane:
            columns = 1
            rows = 1
        case .workspace(let workspace):
            columns = (workspace == .one || workspace == .twoVertical) ? 1 : 2
            rows = workspace.hasBottomRow ? 2 : 1
        }
        let singleColumn = columns == 1
        let singlePane = columns == 1 && rows == 1
        let usable = visible.insetBy(dx: min(24, visible.width * 0.04), dy: min(20, visible.height * 0.04))
        let preferredWidth = maximumSidebarWidth + columns * (FilePaneViewController.preferredListWidth + 1)
        // Allow ten rows per pane plus the window toolbar and the pane controls.
        let preferredHeight = 56 + rows * (80 + 10 * (rowHeight + 2))
        let width = floor(min(usable.width, singleColumn ? 1280 : 1680,
                              max(preferredWidth, singleColumn ? 880 : 0, usable.width * (singleColumn ? 0.62 : 0.90))))
        let heightFraction = singlePane ? 0.70 : (rows == 1 ? 0.74 : 0.88)
        let maximumHeight: CGFloat = singlePane ? 880 : (rows == 1 ? 840 : 1040)
        let height = floor(min(usable.height, maximumHeight,
                               max(preferredHeight, singlePane ? 580 : 0, usable.height * heightFraction)))
        let offset = singlePane ? CGFloat(max(0, cascadeIndex) % 6) * 26 : 0
        let x = min(usable.maxX - width, max(usable.minX, floor(usable.midX - width / 2 + offset)))
        let y = min(usable.maxY - height, max(usable.minY, floor(usable.midY - height / 2 - offset)))
        return NSRect(x: x, y: y, width: width, height: height)
    }

    static func applyInitialFrame(_ frame: NSRect, to window: NSWindow, autosaveName: String? = nil) {
        let minimum = NSSize(width: min(window.minSize.width, frame.width),
                             height: min(window.minSize.height, frame.height))
        if minimum != window.minSize { window.minSize = minimum }
        // Install the content and toolbar first; AppKit can shrink the window while laying them out.
        let restored = autosaveName.map { window.setFrameUsingName($0) } ?? false
        if !restored { window.setFrame(frame, display: false) }
        if let autosaveName { window.setFrameAutosaveName(autosaveName) }
    }
}
