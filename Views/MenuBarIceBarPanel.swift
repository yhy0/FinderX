import AppKit
import Foundation

/// Pure AppKit floating Ice Bar using Finder X's GlassSurfaceView.
/// Displays hidden menu bar items below the macOS menu bar with per-display
/// positioning, accurate per-item scaling, and first-mouse left/right click forwarding.
@MainActor
final class IceBarPanel: NSPanel {
    private weak var targetScreen: NSScreen?
    private(set) var currentSection: MenuBarSection.Name?

    private var presentationID: UUID?
    private var notificationTokens: [NSObjectProtocol] = []
    private var outsideClickMonitor: UniversalEventMonitor?
    private var lastOutsideClickDismissDate: Date?

    var didDismissFromOutsideClickRecently: Bool {
        guard let date = lastOutsideClickDismissDate else { return false }
        return Date().timeIntervalSince(date) < 0.25
    }

    private let containerView = IceBarContainerView()
    private let glassView = GlassSurfaceView()
    private let scrollView = NSScrollView()
    private let itemsStack = NSStackView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let openSettingsBtn = SpacePillButton(title: L("打开菜单栏设置", "Menu Bar Settings"), symbol: "slider.horizontal.3", tone: .accent)
    private let statusStack = NSStackView()

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 38),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered,
            defer: false
        )
        title = "Finder X Bar"
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        allowsToolTipsWhenApplicationIsInactive = true
        isFloatingPanel = true
        animationBehavior = .none
        backgroundColor = .clear
        isOpaque = false
        isReleasedWhenClosed = false
        hasShadow = true
        level = .mainMenu + 1
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle, .canJoinAllSpaces]

        setupUI()
        configureObservers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 38))
        root.wantsLayer = true
        contentView = root

        containerView.wantsLayer = true
        containerView.layer?.cornerRadius = 10
        containerView.layer?.cornerCurve = .continuous
        containerView.layer?.masksToBounds = true
        containerView.layer?.borderWidth = 0.75
        containerView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(containerView)

        glassView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(glassView)

        itemsStack.orientation = .horizontal
        itemsStack.alignment = .centerY
        itemsStack.spacing = 2
        itemsStack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        itemsStack.translatesAutoresizingMaskIntoConstraints = false

        scrollView.documentView = itemsStack
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(scrollView)

        statusLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        openSettingsBtn.target = self
        openSettingsBtn.action = #selector(openMenuBarManagerSettings)

        statusStack.orientation = .horizontal
        statusStack.alignment = .centerY
        statusStack.spacing = 8
        statusStack.addArrangedSubview(statusLabel)
        statusStack.addArrangedSubview(openSettingsBtn)
        statusStack.translatesAutoresizingMaskIntoConstraints = false
        statusStack.isHidden = true
        containerView.addSubview(statusStack)

        NSLayoutConstraint.activate([
            containerView.topAnchor.constraint(equalTo: root.topAnchor, constant: 2),
            containerView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -2),
            containerView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 2),
            containerView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -2),

            glassView.topAnchor.constraint(equalTo: containerView.topAnchor),
            glassView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            glassView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: containerView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),

            statusStack.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            statusStack.centerYAnchor.constraint(equalTo: containerView.centerYAnchor)
        ])

        containerView.onAppearanceChanged = { [weak self] in
            self?.updateBorderColor()
        }
        updateBorderColor()
    }

    private func updateBorderColor() {
        containerView.effectiveAppearance.performAsCurrentDrawingAppearance {
            containerView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        }
    }

    private func configureObservers() {
        let wsToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.close() }
        }
        let screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.close() }
        }
        let settingsToken = NotificationCenter.default.addObserver(
            forName: .appSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.glassView.applyCurrentSettings()
                self?.updateBorderColor()
            }
        }
        notificationTokens = [wsToken, screenToken, settingsToken]
    }

    func show(section: MenuBarSection.Name, on screen: NSScreen) async {
        let requestID = UUID()
        presentationID = requestID
        targetScreen = screen
        currentSection = section

        let controller = MenuBarController.shared
        await controller.refreshMenuBarAssets(on: screen)
        guard presentationID == requestID else { return }

        glassView.applyCurrentSettings()
        updateBorderColor()

        let items = controller.layoutModel.items(in: section)
        rebuildItems(items, on: screen)

        let panelSize = preferredSize(for: items, on: screen)
        setContentSize(panelSize)
        updateOrigin(for: screen)
        orderFrontRegardless()
        installOutsideClickMonitor()
    }

    override func close() {
        presentationID = nil
        removeOutsideClickMonitor()
        super.close()
        currentSection = nil
        targetScreen = nil
    }

    private func rebuildItems(_ items: [MenuBarItem], on screen: NSScreen) {
        for v in itemsStack.arrangedSubviews {
            itemsStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let cache = MenuBarItemImageCache.shared
        if items.isEmpty {
            scrollView.isHidden = true
            statusStack.isHidden = false
            statusLabel.stringValue = L("当前隐藏区暂无图标", "No hidden icons yet")
            openSettingsBtn.isHidden = false
            return
        }

        scrollView.isHidden = false
        statusStack.isHidden = true

        let rowHeight = max(24, screen.menuBarHeight)

        for item in items {
            let img: NSImage?
            let itemWidth: CGFloat
            if let nsImg = cache.nsImage(for: item) {
                let w = min(max(22, nsImg.size.width), 120)
                img = nsImg
                itemWidth = w + 6
            } else if let fallback = MenuBarItemNaming.fallbackIcon(for: item) {
                let copy = (fallback.copy() as? NSImage) ?? fallback
                copy.size = NSSize(width: 18, height: 18)
                img = copy
                itemWidth = 28
            } else {
                img = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: item.displayName)
                itemWidth = 28
            }

            let tile = IceBarItemTileView(
                item: item,
                image: img,
                size: NSSize(width: itemWidth, height: rowHeight)
            ) { [weak self] button in
                self?.close()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(25))
                    MenuBarItemManager.shared.tempShowItem(
                        item,
                        clickWhenFinished: true,
                        mouseButton: button
                    )
                }
            }
            itemsStack.addArrangedSubview(tile)
        }
    }

    private func preferredSize(for items: [MenuBarItem], on screen: NSScreen) -> NSSize {
        let cache = MenuBarItemImageCache.shared
        let itemWidth = items.reduce(CGFloat.zero) { result, item in
            if let nsImg = cache.nsImage(for: item) {
                return result + min(max(22, nsImg.size.width), 120) + 8
            }
            return result + 30
        }
        let idealWidth = items.isEmpty ? 280 : max(itemWidth + 18, 76)
        let maximumWidth = max(76, screen.frame.width - 16)
        let menuBarHeight = screen.menuBarHeight
        return NSSize(
            width: min(idealWidth, maximumWidth),
            height: max(36, menuBarHeight + 10)
        )
    }

    private func updateOrigin(for screen: NSScreen) {
        guard frame.width > 0, frame.height > 0 else { return }
        let margin: CGFloat = 6
        let lowerX = screen.frame.minX + margin
        let upperX = max(lowerX, screen.frame.maxX - frame.width - margin)
        let controller = MenuBarController.shared
        let mouseLoc = NSEvent.mouseLocation

        // 通过 layoutModel 中解析出的真实紧凑主控图标定位（若 AX 坐标位于另一块屏幕，则按距屏幕右缘等距映射到当前屏幕）
        let controlAnchorX: CGFloat? = {
            guard let visControl = controller.layoutModel.controlItem(for: .visible),
                  !visControl.isOccluded,
                  visControl.frame.width <= 120
            else { return nil }
            let appKitFrame = MenuBarGeometry.appKitRect(fromCG: visControl.frame)
            if screen.frame.intersects(appKitFrame) {
                return appKitFrame.midX - frame.width / 2
            }
            if let sourceScreen = NSScreen.screens.first(where: { $0.frame.intersects(appKitFrame) }) {
                let offsetFromRight = sourceScreen.frame.maxX - appKitFrame.midX
                return (screen.frame.maxX - offsetFromRight) - frame.width / 2
            }
            return nil
        }()

        let idealX: CGFloat
        if controller.isMouseInsideEmptyMenuBarSpace, screen.frame.contains(mouseLoc) {
            idealX = mouseLoc.x - frame.width / 2
        } else if let anchor = controlAnchorX {
            idealX = anchor
        } else if screen.frame.contains(mouseLoc) {
            idealX = mouseLoc.x - frame.width / 2
        } else {
            idealX = upperX
        }

        let originY = (screen.frame.maxY - 3 - screen.menuBarHeight) - frame.height
        setFrameOrigin(CGPoint(x: min(max(idealX, lowerX), upperX), y: originY))
    }

    @objc private func openMenuBarManagerSettings() {
        close()
        SettingsWindowController.shared.showMenuBarSettings()
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = UniversalEventMonitor(mask: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isVisible else { return event }
            let pt = NSEvent.mouseLocation
            if !self.frame.contains(pt) {
                self.lastOutsideClickDismissDate = Date()
                self.close()
            }
            return event
        }
        outsideClickMonitor?.start()
    }

    private func removeOutsideClickMonitor() {
        outsideClickMonitor?.stop()
        outsideClickMonitor = nil
    }
}

private final class IceBarContainerView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class IceBarItemTileView: NSView {
    private let item: MenuBarItem
    private let onClick: (CGMouseButton) -> Void
    private let imageView = NSImageView()
    private var leftDown: (Date, CGPoint)?
    private var rightDown: (Date, CGPoint)?
    private var trackingArea: NSTrackingArea?

    init(item: MenuBarItem, image: NSImage?, size: NSSize, onClick: @escaping (CGMouseButton) -> Void) {
        self.item = item
        self.onClick = onClick
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = 6
        toolTip = item.displayName
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size.width).isActive = true
        heightAnchor.constraint(equalToConstant: size.height).isActive = true

        imageView.image = image
        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -4),
            imageView.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, constant: -4)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func mouseDown(with event: NSEvent) {
        leftDown = (Date(), NSEvent.mouseLocation)
    }

    override func rightMouseDown(with event: NSEvent) {
        rightDown = (Date(), NSEvent.mouseLocation)
    }

    override func mouseUp(with event: NSEvent) {
        if let start = leftDown, Date().timeIntervalSince(start.0) < 0.5,
           hypot(start.1.x - NSEvent.mouseLocation.x, start.1.y - NSEvent.mouseLocation.y) < 5 {
            onClick(.left)
        }
        leftDown = nil
    }

    override func rightMouseUp(with event: NSEvent) {
        if let start = rightDown, Date().timeIntervalSince(start.0) < 0.5,
           hypot(start.1.x - NSEvent.mouseLocation.x, start.1.y - NSEvent.mouseLocation.y) < 5 {
            onClick(.right)
        }
        rightDown = nil
    }
}
