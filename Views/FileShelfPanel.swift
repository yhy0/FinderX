import AppKit
import Foundation

// MARK: - Top-Right Workspace Badge Button (Click to Toggle + Direct Drop Target)

@MainActor
final class FileShelfBadgeButton: NSButton {
    var onToggle: (() -> Void)?

    private var isDragTargeted = false { didSet { updateTint() } }
    private var previousCount: Int = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        if #available(macOS 26, *) {
            isBordered = false
        } else {
            bezelStyle = .texturedRounded
        }
        imagePosition = .imageOnly
        imageHugsTitle = true
        font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        target = self
        action = #selector(buttonClicked)
        registerForDraggedTypes([.fileURL])

        NotificationCenter.default.addObserver(
            self, selector: #selector(shelfDidChange), name: .fileShelfDidChange, object: nil
        )
        refreshState()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func shelfDidChange() {
        refreshState()
    }

    @objc private func buttonClicked() {
        FinderMotion.triggerSymbolFeedback(on: self, kind: .bounce)
        onToggle?()
    }

    func refreshState() {
        let count = FileShelfService.shared.count
        let grew = previousCount >= 0 && count > previousCount
        previousCount = count
        let symbol = count > 0 ? "tray.full.fill" : "tray.and.arrow.down"
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: L("文件暂存架", "File Shelf"))
        if count > 0 {
            title = "\(count)"
            imagePosition = .imageLeading
        } else {
            title = ""
            imagePosition = .imageOnly
        }
        toolTip = count > 0
            ? L("文件暂存架（\(count) 项 · ⌥⇧S）· 点击展开或直接拖入文件", "File Shelf (\(count) items · ⌥⇧S) · Click to toggle or drop files here")
            : L("文件暂存架 (⌥⇧S) · 点击打开或直接拖入文件跨应用暂存", "File Shelf (⌥⇧S) · Click to open or drop files here")
        updateTint()
        invalidateIntrinsicContentSize()
        if grew {
            FinderMotion.triggerSymbolFeedback(on: self, kind: .pop)
        }
    }

    private func updateTint() {
        let hasItems = FileShelfService.shared.count > 0
        contentTintColor = (isDragTargeted || hasItems) ? .controlAccentColor : nil
        isHighlighted = isDragTargeted
    }

    // MARK: - NSDraggingDestination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard extractDroppedURLs(from: sender.draggingPasteboard).isEmpty == false else { return [] }
        isDragTargeted = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDragTargeted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDragTargeted = false
        let urls = extractDroppedURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        FileShelfService.shared.add(urls: urls)
        FileShelfController.shared.show()
        return true
    }

    private func extractDroppedURLs(from pb: NSPasteboard) -> [URL] {
        let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: [NSURL.self], options: opts) as? [URL]) ?? []
    }
}

// MARK: - Draggable "Drag All" Grip View

@MainActor
private final class ShelfDragAllGripView: NSView, NSDraggingSource {
    var urlsProvider: (() -> [URL])?
    var onDragSessionStateChanged: ((Bool) -> Void)?

    // Prevent NSPanel.isMovableByWindowBackground from hijacking drag-all mouse drags.
    override var mouseDownCanMoveWindow: Bool { false }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: L("拖出全部", "Drag All"))
    private var isHovered = false { didSet { updateStyle() } }
    private var trackingRef: NSTrackingArea?
    private var mouseDownPoint: NSPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.8
        translatesAutoresizingMaskIntoConstraints = false

        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: "hand.draw", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        iconView.contentTintColor = .controlAccentColor

        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        titleLabel.textColor = .controlAccentColor

        let row = NSStackView(views: [iconView, titleLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        toolTip = L("按住此处即可将暂存架内所有文件一次性拖入其他应用", "Drag from here to drop all staged files into another app")
        updateStyle()
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&trackingRef, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect])
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStyle()
    }

    private func updateStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isHovered ? 0.22 : 0.13).cgColor
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.45).cgColor
        }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        if let start = mouseDownPoint {
            let current = convert(event.locationInWindow, from: nil)
            if hypot(current.x - start.x, current.y - start.y) < 3 { return }
        }
        guard let urls = urlsProvider?(), !urls.isEmpty else { return }
        mouseDownPoint = nil
        let items: [NSDraggingItem] = urls.enumerated().map { idx, url in
            let dragItem = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = FileIconCache.shared.icon(forPath: url.path, pointSize: 36)
            let offset = CGFloat(min(idx, 5) * 4)
            dragItem.setDraggingFrame(NSRect(x: offset, y: offset, width: 36, height: 36), contents: icon)
            return dragItem
        }
        onDragSessionStateChanged?(true)
        beginDraggingSession(with: items, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link] : [.copy]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragSessionStateChanged?(false)
    }
}

// MARK: - Global Edge-Drag & Shake Trigger Monitor (No Accessibility Permission Needed)

@MainActor
private final class FileShelfGlobalTriggerMonitor {
    enum ScreenEdge { case left, right }

    var onEdgeTrigger: ((ScreenEdge, CGFloat, NSScreen) -> Void)?
    var onShakeTrigger: ((NSPoint) -> Void)?
    var isSuppressed: (() -> Bool)?

    private var globalDownMonitor: Any?
    private var localDownMonitor: Any?
    private var globalDragMonitor: Any?
    private var localDragMonitor: Any?
    private var globalUpMonitor: Any?
    private var localUpMonitor: Any?

    private var dragBaselineChangeCount: Int = -1
    private var cachedPasteboardChangeCount: Int = -1
    private var cachedDragHasFileURLs: Bool = false

    private var lastSamplePoint: NSPoint?
    private var lastHorizontalDir: Int = 0
    private var reversalTimestamps: [TimeInterval] = []
    private var lastTriggerTime: TimeInterval = 0

    func start() {
        guard globalDragMonitor == nil else { return }
        dragBaselineChangeCount = NSPasteboard(name: .drag).changeCount
        globalDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleMouseDown() }
        }
        localDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            self?.handleMouseDown()
            return event
        }
        globalDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleMouseDragged() }
        }
        localDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] event in
            self?.handleMouseDragged()
            return event
        }
        globalUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleMouseUp() }
        }
        localUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            self?.handleMouseUp()
            return event
        }
    }

    func stop() {
        if let m = globalDownMonitor { NSEvent.removeMonitor(m); globalDownMonitor = nil }
        if let m = localDownMonitor { NSEvent.removeMonitor(m); localDownMonitor = nil }
        if let m = globalDragMonitor { NSEvent.removeMonitor(m); globalDragMonitor = nil }
        if let m = localDragMonitor { NSEvent.removeMonitor(m); localDragMonitor = nil }
        if let m = globalUpMonitor { NSEvent.removeMonitor(m); globalUpMonitor = nil }
        if let m = localUpMonitor { NSEvent.removeMonitor(m); localUpMonitor = nil }
        resetTracking()
    }

    private func handleMouseDown() {
        dragBaselineChangeCount = NSPasteboard(name: .drag).changeCount
        resetTracking()
    }

    private func handleMouseUp() {
        dragBaselineChangeCount = NSPasteboard(name: .drag).changeCount
        resetTracking()
    }

    private func resetTracking() {
        lastSamplePoint = nil
        lastHorizontalDir = 0
        reversalTimestamps.removeAll()
    }

    /// Returns true only when the *current* mouse drag actually populated `NSPasteboard.drag` with file URLs,
    /// ignoring stale file URLs left over from an earlier drag session (e.g. when dragging the desktop pet or windows).
    private func currentDragHasFileURLs() -> Bool {
        let pb = NSPasteboard(name: .drag)
        let count = pb.changeCount
        guard count != dragBaselineChangeCount else { return false }
        if count != cachedPasteboardChangeCount {
            cachedPasteboardChangeCount = count
            let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
            cachedDragHasFileURLs = pb.canReadObject(forClasses: [NSURL.self], options: opts)
        }
        return cachedDragHasFileURLs
    }

    private func handleMouseDragged() {
        if isSuppressed?() == true {
            resetTracking()
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastTriggerTime >= 0.85 else { return }
        guard currentDragHasFileURLs() else {
            resetTracking()
            return
        }

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }

        // 1. Screen left/right edge drag trigger
        let edgeMargin: CGFloat = 4
        if mouse.x <= screen.frame.minX + edgeMargin {
            lastTriggerTime = now
            resetTracking()
            onEdgeTrigger?(.left, mouse.y, screen)
            return
        }
        if mouse.x >= screen.frame.maxX - edgeMargin {
            lastTriggerTime = now
            resetTracking()
            onEdgeTrigger?(.right, mouse.y, screen)
            return
        }

        // 2. Rapid horizontal shake trigger while dragging files
        if let prev = lastSamplePoint {
            let dx = mouse.x - prev.x
            let dy = abs(mouse.y - prev.y)
            if abs(dx) >= 22 && dy < abs(dx) * 1.25 {
                let dir = dx > 0 ? 1 : -1
                if lastHorizontalDir != 0 && dir != lastHorizontalDir {
                    reversalTimestamps.append(now)
                    reversalTimestamps.removeAll { now - $0 > 0.60 }
                    if reversalTimestamps.count >= 4 {
                        lastTriggerTime = now
                        resetTracking()
                        onShakeTrigger?(mouse)
                        return
                    }
                }
                lastHorizontalDir = dir
                lastSamplePoint = mouse
            }
        } else {
            lastSamplePoint = mouse
        }
    }
}

// MARK: - Drop Container View for Floating Panel

@MainActor
private final class ShelfDropContainerView: NSView {
    var onFilesDropped: (([URL]) -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?
    var onDragLocationChanged: ((NSPoint) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !extractURLs(from: sender.draggingPasteboard).isEmpty else { return [] }
        onDragStateChanged?(true)
        onDragLocationChanged?(convert(sender.draggingLocation, from: nil))
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !extractURLs(from: sender.draggingPasteboard).isEmpty else { return [] }
        onDragLocationChanged?(convert(sender.draggingLocation, from: nil))
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragStateChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDragStateChanged?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragStateChanged?(false)
        let urls = extractURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }

    private func extractURLs(from pb: NSPasteboard) -> [URL] {
        let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: [NSURL.self], options: opts) as? [URL]) ?? []
    }
}

// MARK: - Floating Cross-App File Shelf Controller

@MainActor
final class FileShelfController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = FileShelfController()

    var onRevealInFinderX: ((URL, [URL]) -> Void)?
    private var isInternalDragActive = false
    private let globalTriggerMonitor = FileShelfGlobalTriggerMonitor()

    private let frameStorageKey = "FinderX.FileShelfPanelFrame.v1"
    private var panel: NSPanel?
    private let glassBackdrop = GlassSurfaceView(
        role: .floatingPanel,
        cornerRadius: 16,
        enablesRimGlint: true,
        allowsNonKeyGlint: true
    )
    private let headerIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: L("文件暂存架", "File Shelf"))
    private let countBadge = NSTextField(labelWithString: "")
    private let closeButton = NSButton()

    private let scrollView = NSScrollView()
    private let tableView = ContextMenuTableView()
    private let emptyZone = NSView()
    private let emptyIcon = NSImageView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptySubtitle = NSTextField(wrappingLabelWithString: "")

    private let dragAllGrip = ShelfDragAllGripView()
    private let copyAllButton = SpacePillButton(title: L("复制全部", "Copy All"), symbol: "doc.on.doc", tone: .subtle)
    private let clearButton = SpacePillButton(title: L("清空", "Clear"), symbol: "trash", tone: .subtle)

    private static let iconCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 80
        return c
    }()

    static func clearIconCache() {
        iconCache.removeAllObjects()
    }

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(shelfDidChange), name: .fileShelfDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func startGlobalTriggers() {
        globalTriggerMonitor.isSuppressed = { [weak self] in
            guard let self else { return true }
            if self.isInternalDragActive || PixelPetPanel.isDraggingAnyPet { return true }
            if let p = self.panel, p.isVisible, p.frame.insetBy(dx: -12, dy: -12).contains(NSEvent.mouseLocation) {
                return true
            }
            return false
        }
        globalTriggerMonitor.onEdgeTrigger = { [weak self] edge, cursorY, screen in
            self?.show(nearLeftEdge: edge == .left, cursorY: cursorY, on: screen)
        }
        globalTriggerMonitor.onShakeTrigger = { [weak self] point in
            self?.show(nearPoint: point)
        }
        globalTriggerMonitor.start()
    }

    func stopGlobalTriggers() {
        globalTriggerMonitor.stop()
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let wasVisible = isVisible
        ensurePanel()
        FileShelfService.shared.pruneMissingFiles()
        reloadData()
        glassBackdrop.applyCurrentSettings()
        panel?.orderFrontRegardless()
        if !wasVisible {
            FinderMotion.presentPanelSpring(glassBackdrop, scaleFrom: 0.96, yOffset: 4)
        }
    }

    func show(nearLeftEdge: Bool, cursorY: CGFloat, on screen: NSScreen) {
        ensurePanel()
        guard let p = panel else { return }
        let visible = screen.visibleFrame
        let size = p.frame.size
        let x: CGFloat = nearLeftEdge ? (visible.minX + 10) : (visible.maxX - size.width - 10)
        let rawY = cursorY - size.height * 0.5
        let y = min(max(rawY, visible.minY + 12), visible.maxY - size.height - 12)
        p.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
        show()
    }

    func show(nearPoint point: NSPoint) {
        ensurePanel()
        guard let p = panel else { return }
        let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = p.frame.size
        let preferredX = (point.x + 28 + size.width <= visible.maxX - 10)
            ? (point.x + 28)
            : (point.x - size.width - 28)
        let x = min(max(preferredX, visible.minX + 12), visible.maxX - size.width - 12)
        let y = min(max(point.y - size.height * 0.5, visible.minY + 12), visible.maxY - size.height - 12)
        p.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
        show()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func addAndShow(urls: [URL]) {
        FileShelfService.shared.add(urls: urls)
        show()
    }

    // MARK: - Panel Setup

    private func ensurePanel() {
        guard panel == nil else { return }

        let initialRect = restoredOrDefaultFrame()
        let p = NSPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.minSize = NSSize(width: 280, height: 220)
        p.maxSize = NSSize(width: 520, height: 760)
        p.delegate = self

        let root = ShelfDropContainerView(frame: NSRect(origin: .zero, size: initialRect.size))
        root.wantsLayer = true
        root.onFilesDropped = { [weak self] urls in
            FileShelfService.shared.add(urls: urls)
            self?.reloadData()
        }
        root.onDragStateChanged = { [weak self] targeted in
            self?.updateDropHighlight(targeted)
        }
        root.onDragLocationChanged = { [weak self] pt in
            guard let self else { return }
            let local = self.glassBackdrop.convert(pt, from: root)
            self.glassBackdrop.updateRimGlint(at: local, accent: true)
        }
        p.contentView = root

        glassBackdrop.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(glassBackdrop)

        // Header
        let iconCfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        headerIcon.image = NSImage(systemSymbolName: "tray.full.fill", accessibilityDescription: nil)?.withSymbolConfiguration(iconCfg)
        headerIcon.contentTintColor = .controlAccentColor

        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        titleLabel.textColor = .labelColor

        countBadge.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        countBadge.textColor = .secondaryLabelColor

        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("关闭", "Close"))
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeClicked)

        let hSpacer = NSView()
        hSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let headerRow = NSStackView(views: [headerIcon, titleLabel, countBadge, hSpacer, closeButton])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 6
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let topSep = SoftSeparatorView(axis: .horizontal)
        topSep.translatesAutoresizingMaskIntoConstraints = false

        // Table View (Supports Drag-Out of single or multiple selected files)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shelfItem"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 42
        tableView.backgroundColor = .clear
        tableView.allowsMultipleSelection = true
        tableView.setDraggingSourceOperationMask([.copy, .link], forLocal: false)
        tableView.setDraggingSourceOperationMask([.copy], forLocal: true)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.doubleAction = #selector(tableDoubleClicked)
        tableView.target = self
        tableView.menuProvider = { [weak self] row in
            self?.buildContextMenu(forRow: row)
        }

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // Empty drop zone
        emptyZone.translatesAutoresizingMaskIntoConstraints = false
        let emptyCfg = NSImage.SymbolConfiguration(pointSize: 28, weight: .light)
        emptyIcon.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: nil)?.withSymbolConfiguration(emptyCfg)
        emptyIcon.contentTintColor = .tertiaryLabelColor

        emptyTitle.stringValue = L("拖入任意文件或文件夹", "Drop Files or Folders Here")
        emptyTitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
        emptyTitle.textColor = .secondaryLabelColor
        emptyTitle.alignment = .center

        emptySubtitle.stringValue = L("跨应用常驻悬浮 · 拖文件碰屏边 / 拖拽晃动 / ⌥⇧S / ⌥+双击桌宠均可呼出", "Floating across apps · Edge-drag, shake while dragging, ⌥⇧S, or ⌥+double-click Pixel Pet")
        emptySubtitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        emptySubtitle.textColor = .tertiaryLabelColor
        emptySubtitle.alignment = .center
        emptySubtitle.preferredMaxLayoutWidth = 230

        let emptyStack = NSStackView(views: [emptyIcon, emptyTitle, emptySubtitle])
        emptyStack.orientation = .vertical
        emptyStack.alignment = .centerX
        emptyStack.spacing = 6
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyZone.addSubview(emptyStack)

        // Bottom Bar
        let bottomSep = SoftSeparatorView(axis: .horizontal)
        bottomSep.translatesAutoresizingMaskIntoConstraints = false

        dragAllGrip.urlsProvider = {
            FileShelfService.shared.items.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        dragAllGrip.onDragSessionStateChanged = { [weak self] active in
            self?.isInternalDragActive = active
        }
        copyAllButton.target = self
        copyAllButton.action = #selector(copyAllClicked)
        clearButton.target = self
        clearButton.action = #selector(clearClicked)

        let bSpacer = NSView()
        bSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footerRow = NSStackView(views: [dragAllGrip, bSpacer, copyAllButton, clearButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 6
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        let content = glassBackdrop.contentContainer
        content.addSubview(headerRow)
        content.addSubview(topSep)
        content.addSubview(scrollView)
        content.addSubview(emptyZone)
        content.addSubview(bottomSep)
        content.addSubview(footerRow)

        NSLayoutConstraint.activate([
            glassBackdrop.topAnchor.constraint(equalTo: root.topAnchor),
            glassBackdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            glassBackdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            glassBackdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            headerRow.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            headerRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            headerRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),

            topSep.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 8),
            topSep.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            topSep.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomSep.topAnchor),

            emptyZone.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            emptyZone.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            emptyZone.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            emptyZone.bottomAnchor.constraint(equalTo: bottomSep.topAnchor),

            emptyStack.centerXAnchor.constraint(equalTo: emptyZone.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: emptyZone.centerYAnchor),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: emptyZone.leadingAnchor, constant: 16),
            emptyStack.trailingAnchor.constraint(lessThanOrEqualTo: emptyZone.trailingAnchor, constant: -16),

            bottomSep.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottomSep.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottomSep.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -8),
            bottomSep.heightAnchor.constraint(equalToConstant: 1),

            footerRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            footerRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            footerRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10)
        ])

        self.panel = p
    }

    private func restoredOrDefaultFrame() -> NSRect {
        if let str = UserDefaults.standard.string(forKey: frameStorageKey) {
            let rect = NSRectFromString(str)
            let isVisibleOnAnyScreen = NSScreen.screens.contains { screen in
                let overlap = screen.visibleFrame.intersection(rect)
                return !overlap.isNull && overlap.width >= 60 && overlap.height >= 40
            }
            if rect.width >= 260 && rect.height >= 200 && isVisibleOnAnyScreen {
                return rect
            }
        }
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = 316
        let height: CGFloat = 380
        let x = visible.maxX - width - 22
        let y = visible.maxY - height - 64
        return NSRect(x: round(x), y: round(y), width: width, height: height)
    }

    func windowDidMove(_ notification: Notification) {
        savePanelFrame()
    }

    func windowDidResize(_ notification: Notification) {
        savePanelFrame()
    }

    private func savePanelFrame() {
        guard let frame = panel?.frame else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: frameStorageKey)
    }

    private func updateDropHighlight(_ targeted: Bool) {
        glassBackdrop.setAccentHighlight(targeted)
    }

    // MARK: - Reload & State

    @objc private func shelfDidChange() {
        reloadData()
    }

    @objc private func settingsDidChange() {
        glassBackdrop.applyCurrentSettings()
        titleLabel.stringValue = L("文件暂存架", "File Shelf")
        emptyTitle.stringValue = L("拖入任意文件或文件夹", "Drop Files or Folders Here")
        emptySubtitle.stringValue = L("跨应用常驻悬浮 · 拖文件碰屏边 / 拖拽晃动 / ⌥⇧S / ⌥+双击桌宠均可呼出", "Floating across apps · Edge-drag, shake while dragging, ⌥⇧S, or ⌥+double-click Pixel Pet")
        reloadData()
    }

    private func reloadData() {
        let items = FileShelfService.shared.items
        countBadge.stringValue = items.isEmpty ? "" : "(\(items.count))"
        emptyZone.isHidden = !items.isEmpty
        scrollView.isHidden = items.isEmpty
        dragAllGrip.isHidden = items.isEmpty
        copyAllButton.isEnabled = !items.isEmpty
        clearButton.isEnabled = !items.isEmpty
        tableView.reloadData()
    }

    private static func cachedIcon(for path: String) -> NSImage {
        let key = path as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        let raw = FileIconCache.shared.icon(forPath: path, pointSize: 24)
        let img = NSImage(size: NSSize(width: 24, height: 24))
        img.lockFocus()
        raw.draw(in: NSRect(x: 0, y: 0, width: 24, height: 24), from: .zero, operation: .copy, fraction: 1.0)
        img.unlockFocus()
        iconCache.setObject(img, forKey: key)
        return img
    }

    // MARK: - Actions

    @objc private func closeClicked() {
        hide()
    }

    @objc private func copyAllClicked() {
        FileShelfService.shared.copyAllToPasteboard()
    }

    @objc private func clearClicked() {
        let hasPinned = FileShelfService.shared.items.contains(where: \.isPinned)
        let hasUnpinned = FileShelfService.shared.items.contains { !$0.isPinned }
        if hasPinned && hasUnpinned {
            FileShelfService.shared.clearUnpinned()
        } else {
            FileShelfService.shared.clearAll()
        }
    }

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        let items = FileShelfService.shared.items
        guard items.indices.contains(row) else { return }
        let url = items[row].url
        if let onRevealInFinderX {
            onRevealInFinderX(url.deletingLastPathComponent(), [url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    @objc private func inlinePinClicked(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        let items = FileShelfService.shared.items
        guard items.indices.contains(row) else { return }
        FileShelfService.shared.togglePin(id: items[row].id)
    }

    @objc private func inlineRemoveClicked(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        let items = FileShelfService.shared.items
        guard items.indices.contains(row) else { return }
        FileShelfService.shared.remove(id: items[row].id)
    }

    private func buildContextMenu(forRow row: Int) -> NSMenu? {
        let items = FileShelfService.shared.items
        guard items.indices.contains(row) else { return nil }
        let item = items[row]
        let menu = NSMenu()
        menu.autoenablesItems = false

        let reveal = NSMenuItem(title: L("在 Finder X 中定位", "Reveal in Finder X"), action: #selector(ctxReveal(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = item
        menu.addItem(reveal)

        let openItem = NSMenuItem(title: L("打开", "Open"), action: #selector(ctxOpen(_:)), keyEquivalent: "")
        openItem.target = self
        openItem.representedObject = item
        menu.addItem(openItem)

        menu.addItem(.separator())

        let copyFile = NSMenuItem(title: L("复制文件", "Copy File"), action: #selector(ctxCopyFile(_:)), keyEquivalent: "")
        copyFile.target = self
        copyFile.representedObject = item
        menu.addItem(copyFile)

        let copyPath = NSMenuItem(title: L("复制路径", "Copy Path"), action: #selector(ctxCopyPath(_:)), keyEquivalent: "")
        copyPath.target = self
        copyPath.representedObject = item
        menu.addItem(copyPath)

        menu.addItem(.separator())

        let pin = NSMenuItem(title: item.isPinned ? L("取消固定", "Unpin") : L("固定（清空时保留）", "Pin (Keep on Clear)"), action: #selector(ctxTogglePin(_:)), keyEquivalent: "")
        pin.target = self
        pin.representedObject = item
        menu.addItem(pin)

        let remove = NSMenuItem(title: L("从暂存架移除", "Remove from Shelf"), action: #selector(ctxRemove(_:)), keyEquivalent: "")
        remove.target = self
        remove.representedObject = item
        menu.addItem(remove)

        return menu
    }

    @objc private func ctxReveal(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? FileShelfItem else { return }
        if let onRevealInFinderX {
            onRevealInFinderX(item.url.deletingLastPathComponent(), [item.url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        }
    }

    @objc private func ctxOpen(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? FileShelfItem else { return }
        NSWorkspace.shared.open(item.url)
    }

    @objc private func ctxCopyFile(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? FileShelfItem else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([item.url as NSURL])
    }

    @objc private func ctxCopyPath(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? FileShelfItem else { return }
        FileOperations.copyPathsToPasteboard([item.url], namesOnly: false)
    }

    @objc private func ctxTogglePin(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? FileShelfItem else { return }
        FileShelfService.shared.togglePin(id: item.id)
    }

    @objc private func ctxRemove(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? FileShelfItem else { return }
        FileShelfService.shared.remove(id: item.id)
    }

    // MARK: - NSTableViewDataSource & Delegate (including Drag-Out)

    func numberOfRows(in tableView: NSTableView) -> Int {
        FileShelfService.shared.items.count
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let items = FileShelfService.shared.items
        guard items.indices.contains(row) else { return nil }
        return items[row].url as NSURL
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        isInternalDragActive = true
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isInternalDragActive = false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let items = FileShelfService.shared.items
        guard items.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let item = items[row]

        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? ShelfItemCellView) ?? {
            let v = ShelfItemCellView()
            v.identifier = id
            v.pinButton.target = self
            v.pinButton.action = #selector(inlinePinClicked(_:))
            v.removeButton.target = self
            v.removeButton.action = #selector(inlineRemoveClicked(_:))
            return v
        }()

        cell.iconView.image = Self.cachedIcon(for: item.path)
        cell.nameLabel.stringValue = item.fileName
        cell.metaLabel.stringValue = "\(item.parentDisplayName) · \(item.fileSizeText)"
        cell.pinButton.image = NSImage(
            systemSymbolName: item.isPinned ? "pin.fill" : "pin",
            accessibilityDescription: L("固定", "Pin")
        )
        cell.pinButton.contentTintColor = item.isPinned ? .controlAccentColor : .tertiaryLabelColor
        cell.toolTip = item.path
        return cell
    }
}

@MainActor
private final class ShelfItemCellView: NSTableCellView {
    let iconView = NSImageView()
    let nameLabel = NSTextField(labelWithString: "")
    let metaLabel = NSTextField(labelWithString: "")
    let pinButton = NSButton()
    let removeButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 24).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 24).isActive = true

        nameLabel.font = .systemFont(ofSize: 12, weight: .medium)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingMiddle

        metaLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView(views: [nameLabel, metaLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let btnCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        pinButton.bezelStyle = .inline
        pinButton.isBordered = false
        pinButton.symbolConfiguration = btnCfg
        pinButton.toolTip = L("固定/取消固定", "Pin / Unpin")
        pinButton.translatesAutoresizingMaskIntoConstraints = false
        pinButton.widthAnchor.constraint(equalToConstant: 20).isActive = true
        pinButton.heightAnchor.constraint(equalToConstant: 20).isActive = true

        removeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("移除", "Remove"))?.withSymbolConfiguration(btnCfg)
        removeButton.bezelStyle = .inline
        removeButton.isBordered = false
        removeButton.contentTintColor = .tertiaryLabelColor
        removeButton.toolTip = L("从暂存架移除", "Remove")
        removeButton.translatesAutoresizingMaskIntoConstraints = false
        removeButton.widthAnchor.constraint(equalToConstant: 20).isActive = true
        removeButton.heightAnchor.constraint(equalToConstant: 20).isActive = true

        let row = NSStackView(views: [iconView, textStack, pinButton, removeButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }
}
