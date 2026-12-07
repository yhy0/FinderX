import AppKit
import Foundation

// MARK: - Desktop Widgets Manager

@MainActor
final class DesktopWidgetsController {
    static let shared = DesktopWidgetsController()

    var onOpenSpaceCleanup: ((URL) -> Void)?
    var onOpenDirectory: ((URL, [URL]) -> Void)?

    private var monitorPanel: SystemMonitorWidgetPanel?
    private var boxPanel: DesktopBoxWidgetPanel?

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func refresh() {
        let s = AppSettings.shared
        guard s.desktopWidgetsEnabled else {
            hideAll()
            return
        }

        let shouldHideNativeIcons = s.showDesktopBoxWidget && s.hideNativeDesktopIcons
        NativeDesktopIconsController.sync(shouldHide: shouldHideNativeIcons)

        if s.showSystemMonitorWidget {
            if monitorPanel == nil {
                let panel = SystemMonitorWidgetPanel()
                panel.onOpenSpaceCleanup = { [weak self] in
                    self?.onOpenSpaceCleanup?(URL(fileURLWithPath: "/"))
                }
                panel.onOpenDirectory = { [weak self] dir, sel in
                    self?.onOpenDirectory?(dir, sel)
                }
                monitorPanel = panel
            }
            monitorPanel?.applySettings()
            monitorPanel?.orderFront(nil)
        } else {
            monitorPanel?.stopAndClose()
            monitorPanel = nil
        }

        if s.showDesktopBoxWidget {
            if boxPanel == nil {
                let panel = DesktopBoxWidgetPanel()
                panel.onOpenInFinderX = { [weak self] dir, sel in
                    self?.onOpenDirectory?(dir, sel)
                }
                boxPanel = panel
            }
            boxPanel?.applySettings()
            boxPanel?.orderFront(nil)
        } else {
            boxPanel?.stopAndClose()
            boxPanel = nil
        }
    }

    func hideAll(restoreDesktopIconsSync: Bool = false) {
        monitorPanel?.stopAndClose()
        monitorPanel = nil
        boxPanel?.stopAndClose()
        boxPanel = nil
        if restoreDesktopIconsSync {
            NativeDesktopIconsController.restoreIfHiddenSync()
        } else {
            NativeDesktopIconsController.sync(shouldHide: false)
        }
    }

    func resetPositions() {
        AppSettings.shared.resetDesktopWidgetPositions()
        monitorPanel?.resetToDefaultPosition()
        boxPanel?.resetToDefaultPosition()
    }

    @objc private func settingsDidChange() {
        refresh()
    }
}

// MARK: - Pure Native Liquid Glass Desktop Widget Base Panel

@MainActor
final class AdaptiveGlassContentView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

@MainActor
class DesktopWidgetBasePanel: NSPanel {
    /// Subclasses add all UI views into `widgetContentView`.
    let widgetContentView = AdaptiveGlassContentView()
    private let scrimView = NSView()
    private var glassHostView: NSView?
    private var fallbackVisualEffect: NSVisualEffectView?
    private var dragStartMouseLocation: NSPoint?
    private var dragStartWindowOrigin: NSPoint?
    private static let widgetCornerRadius: CGFloat = 22

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
        level = NSWindow.Level(rawValue: desktopLevel)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false

        let root = NSView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        contentView = root

        widgetContentView.translatesAutoresizingMaskIntoConstraints = false
        widgetContentView.wantsLayer = true
        widgetContentView.onAppearanceChanged = { [weak self] in
            self?.updateGlassAppearance()
        }

        scrimView.translatesAutoresizingMaskIntoConstraints = false
        scrimView.wantsLayer = true
        scrimView.layer?.cornerRadius = Self.widgetCornerRadius
        scrimView.layer?.masksToBounds = true
        widgetContentView.addSubview(scrimView)
        NSLayoutConstraint.activate([
            scrimView.topAnchor.constraint(equalTo: widgetContentView.topAnchor),
            scrimView.bottomAnchor.constraint(equalTo: widgetContentView.bottomAnchor),
            scrimView.leadingAnchor.constraint(equalTo: widgetContentView.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: widgetContentView.trailingAnchor)
        ])

        // Use native macOS 26 NSGlassEffectView (.regular adaptive style so dark mode text never washes out
        // on bright wallpapers, nor flashes bright white when clicked); fall back to .hudWindow on macOS 13–15.
        if let nativeGlass = GlassSurfaceView.makeNativeEffect(
            cornerRadius: Self.widgetCornerRadius,
            content: widgetContentView,
            usesClearStyle: false
        ) {
            nativeGlass.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(nativeGlass)
            NSLayoutConstraint.activate([
                nativeGlass.topAnchor.constraint(equalTo: root.topAnchor),
                nativeGlass.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                nativeGlass.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                nativeGlass.trailingAnchor.constraint(equalTo: root.trailingAnchor)
            ])
            glassHostView = nativeGlass
        } else {
            let visual = NSVisualEffectView()
            visual.material = .hudWindow
            visual.blendingMode = .behindWindow
            visual.state = .active
            visual.wantsLayer = true
            visual.layer?.cornerRadius = Self.widgetCornerRadius
            visual.layer?.masksToBounds = true
            visual.layer?.borderWidth = 1
            visual.translatesAutoresizingMaskIntoConstraints = false
            visual.addSubview(widgetContentView)
            root.addSubview(visual)
            NSLayoutConstraint.activate([
                visual.topAnchor.constraint(equalTo: root.topAnchor),
                visual.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                visual.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                visual.trailingAnchor.constraint(equalTo: root.trailingAnchor),

                widgetContentView.topAnchor.constraint(equalTo: visual.topAnchor),
                widgetContentView.bottomAnchor.constraint(equalTo: visual.bottomAnchor),
                widgetContentView.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
                widgetContentView.trailingAnchor.constraint(equalTo: visual.trailingAnchor)
            ])
            fallbackVisualEffect = visual
        }
        updateGlassAppearance()
    }

    // Keep non-activating so clicking the widget never illuminates the glass or washes out dark mode text.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func updateGlassAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // Subtle dark scrim in Dark Mode guarantees crisp white-text readability even over bright wallpapers
            scrimView.layer?.backgroundColor = (isDark
                ? NSColor.black.withAlphaComponent(0.38)
                : NSColor.white.withAlphaComponent(0.14)).cgColor
            if let fallbackVisualEffect {
                fallbackVisualEffect.layer?.borderColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.20)
                    : NSColor.black.withAlphaComponent(0.12)).cgColor
            }
        }
    }

    func configureMiniButton(_ btn: NSButton, symbol: String, tooltip: String, action: Selector) {
        btn.isBordered = false
        btn.bezelStyle = .inline
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.imagePosition = .imageOnly
        btn.contentTintColor = .secondaryLabelColor
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 18).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    func saveOrigin(_ origin: NSPoint) {}

    override func mouseDown(with event: NSEvent) {
        guard !AppSettings.shared.desktopWidgetsLocked else {
            super.mouseDown(with: event)
            return
        }
        let local = contentView?.convert(event.locationInWindow, from: nil) ?? .zero
        let headerHeight: CGFloat = 44
        if let h = contentView?.bounds.height, local.y >= h - headerHeight {
            dragStartMouseLocation = NSEvent.mouseLocation
            dragStartWindowOrigin = frame.origin
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startMouse = dragStartMouseLocation,
              let startOrigin = dragStartWindowOrigin,
              !AppSettings.shared.desktopWidgetsLocked else {
            super.mouseDragged(with: event)
            return
        }
        let now = NSEvent.mouseLocation
        let nextOrigin = NSPoint(
            x: startOrigin.x + (now.x - startMouse.x),
            y: startOrigin.y + (now.y - startMouse.y)
        )
        setFrameOrigin(nextOrigin)
    }

    override func mouseUp(with event: NSEvent) {
        if dragStartMouseLocation != nil {
            dragStartMouseLocation = nil
            dragStartWindowOrigin = nil
            saveOrigin(frame.origin)
            return
        }
        super.mouseUp(with: event)
    }
}

// MARK: - Sparkline View

final class CPUSparklineView: NSView {
    var values: [Double] = [] {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard values.count >= 2 else { return }

        let bounds = self.bounds.insetBy(dx: 1, dy: 2)
        guard bounds.width > 4, bounds.height > 4 else { return }

        let linePath = NSBezierPath()
        let fillPath = NSBezierPath()
        let step = bounds.width / CGFloat(max(values.count - 1, 1))

        for (i, val) in values.enumerated() {
            let x = bounds.minX + CGFloat(i) * step
            let clamped = CGFloat(min(100, max(0, val))) / 100.0
            let y = bounds.minY + clamped * bounds.height
            let pt = NSPoint(x: x, y: y)
            if i == 0 {
                linePath.move(to: pt)
                fillPath.move(to: NSPoint(x: x, y: bounds.minY))
                fillPath.line(to: pt)
            } else {
                linePath.line(to: pt)
                fillPath.line(to: pt)
            }
        }
        fillPath.line(to: NSPoint(x: bounds.maxX, y: bounds.minY))
        fillPath.close()

        let accent = NSColor.controlAccentColor
        let gradient = NSGradient(
            starting: accent.withAlphaComponent(0.38),
            ending: accent.withAlphaComponent(0.04)
        )
        gradient?.draw(in: fillPath, angle: 270)

        accent.withAlphaComponent(0.95).setStroke()
        linePath.lineWidth = 1.8
        linePath.lineJoinStyle = .round
        linePath.stroke()
    }
}

// MARK: - Mini Progress Bar

final class WidgetMeterBar: NSView {
    var fraction: Double = 0 {
        didSet { needsDisplay = true }
    }
    var tintColor: NSColor = .controlAccentColor {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let bg = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSColor.labelColor.withAlphaComponent(0.14).setFill()
        bg.fill()

        let clamped = CGFloat(min(1, max(0, fraction)))
        let fillWidth = max(bounds.height, bounds.width * clamped)
        if clamped > 0.005 {
            let fillRect = NSRect(x: 0, y: 0, width: min(bounds.width, fillWidth), height: bounds.height)
            let fill = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
            tintColor.setFill()
            fill.fill()
        }
    }
}
