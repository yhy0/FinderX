import AppKit
import Foundation
import QuartzCore
import QuickLookUI
import UniformTypeIdentifiers

// MARK: - Top-Right Workspace Badge Button (Click to Toggle + Direct Drop Target)

@MainActor
final class FileShelfBadgeButton: NSButton {
    var onToggle: (() -> Void)?

    private var isDragTargeted = false { didSet { if oldValue != isDragTargeted { updateTint() } } }
    private var dragValidation: (sequence: Int, changeCount: Int, valid: Bool)?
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
        guard canAcceptDrag(sender) else { return [] }
        isDragTargeted = true
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        isDragTargeted = canAcceptDrag(sender)
        return isDragTargeted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDragTargeted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDragTargeted = false
        let urls = extractDroppedURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        let origin = window?.convertPoint(toScreen: sender.draggingLocation) ?? NSEvent.mouseLocation
        return ShelfCaptureOverlayController.shared.acceptDirectDrop(urls: urls, from: origin)
    }

    private func canAcceptDrag(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        let sequence = sender.draggingSequenceNumber
        if let cached = dragValidation, cached.sequence == sequence, cached.changeCount == pb.changeCount { return cached.valid }
        let valid = pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        dragValidation = (sequence, pb.changeCount, valid)
        return valid
    }

    private func extractDroppedURLs(from pb: NSPasteboard) -> [URL] {
        let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: [NSURL.self], options: opts) as? [URL]) ?? []
    }
}

// MARK: - Top-Right Lifecycle Countdown Pill Button

@MainActor
final class ShelfCountdownPillButton: NSButton {
    enum VisualState: Equatable {
        case counting(urgent: Bool)
        case paused
        case idle
        case never
    }

    var visualState: VisualState = .idle { didSet { if oldValue != visualState { updateStyle() } } }
    private var isHovered = false { didSet { updateStyle() } }
    private var trackingRef: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        isBordered = false
        imagePosition = .imageLeading
        imageHugsTitle = true
        font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.75
        contentTintColor = .secondaryLabelColor
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 20)
        ])
        updateStyle()
        NotificationCenter.default.addObserver(self,selector:#selector(systemColorsChanged),
                                               name:NSColor.systemColorsDidChangeNotification,object:nil)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        let s = super.intrinsicContentSize
        return NSSize(width: max(48, s.width + 14), height: 20)
    }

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

    @objc private func systemColorsChanged() { updateStyle() }

    private func updateStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            switch visualState {
            case .counting(let urgent):
                let tone: FileShelfCountdownTone = urgent ? .warning : .accent
                let accent = ShelfCountdownPalette.nativeTint(for: tone)
                contentTintColor = ShelfCountdownPalette.headerInk(for: tone, in: effectiveAppearance)
                layer?.backgroundColor = accent.withAlphaComponent(isHovered ? 0.22 : 0.13).cgColor
                layer?.borderColor = accent.withAlphaComponent(isHovered ? 0.50 : 0.32).cgColor
            case .paused:
                let tint = ShelfCountdownPalette.nativeTint(for:.warning)
                contentTintColor = ShelfCountdownPalette.headerInk(for: .warning, in: effectiveAppearance)
                layer?.backgroundColor = tint.withAlphaComponent(isHovered ? 0.22 : 0.14).cgColor
                layer?.borderColor = tint.withAlphaComponent(0.45).cgColor
            case .idle, .never:
                contentTintColor = ShelfCountdownPalette.nativeTint(for:.neutral)
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isHovered ? 0.10 : 0.05).cgColor
                layer?.borderColor = NSColor.labelColor.withAlphaComponent(isHovered ? 0.22 : 0.12).cgColor
            }
        }
    }
}

// MARK: - Draggable "Drag All" Grip View

@MainActor
private final class ShelfDragAllGripView: NSView, NSDraggingSource {
    var itemsProvider: (() -> [(id: UUID, url: URL)])?
    var onDragSessionStateChanged: ((Bool) -> Void)?
    var onDragSucceeded: (([UUID]) -> Void)?

    // Prevent NSPanel.isMovableByWindowBackground from hijacking drag-all mouse drags.
    override var mouseDownCanMoveWindow: Bool { false }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: L("拖出全部", "Drag All"))
    private var isHovered = false { didSet { updateStyle() } }
    private var trackingRef: NSTrackingArea?
    private var mouseDownPoint: NSPoint?
    private var draggedItemIDs: [UUID] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = FileShelfController.panelGeometry.innerRadius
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
        guard let staged = itemsProvider?(), !staged.isEmpty else { return }
        mouseDownPoint = nil
        draggedItemIDs = staged.map(\.id)
        let items: [NSDraggingItem] = staged.enumerated().map { idx, entry in
            let dragItem = NSDraggingItem(pasteboardWriter: entry.url as NSURL)
            let icon = FileIconCache.shared.icon(forPath: entry.url.path, pointSize: 36)
            let offset = CGFloat(min(idx, 5) * 4)
            dragItem.setDraggingFrame(NSRect(x: offset, y: offset, width: 36, height: 36), contents: icon)
            return dragItem
        }
        onDragSessionStateChanged?(true)
        let session = beginDraggingSession(with: items, event: event, source: self)
        FileObjectMotion.configureDrag(session, count: staged.count)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link] : [.copy]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let completedIDs = draggedItemIDs
        draggedItemIDs = []
        onDragSessionStateChanged?(false)
        if operation != [], !completedIDs.isEmpty {
            onDragSucceeded?(completedIDs)
        }
    }
}

/// Direct drag-out thumbnail badge embedded inside the collapsed countdown pill.
/// Allows grabbing the most recent screenshot/file straight into WeChat, Mail, or Finder
/// without expanding the shelf, while leaving the rest of the pill free for window dragging.
@MainActor
private final class ShelfCollapsedThumbnailDragView: NSView, NSDraggingSource {
    var itemProvider: (() -> FileShelfItem?)?
    var onMouseDown: (() -> Void)?
    var onClick: (() -> Void)?
    var onDragSessionStateChanged: ((Bool) -> Void)?
    var onDragSucceeded: ((UUID) -> Void)?

    private let imageView = ShelfPreviewImageView(iconMaxSide: 24)
    private var currentImage: NSImage?
    private var currentIsThumbnail = false
    private var mouseDownPoint: NSPoint?
    private var didStartDrag = false
    private var draggedItemID: UUID?
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 24),
            heightAnchor.constraint(equalToConstant: 24),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    func setPreviewImage(_ image: NSImage?, isThumbnail: Bool, fileName: String) {
        currentImage = image
        currentIsThumbnail = isThumbnail
        imageView.image = image
        imageView.isThumbnail = isThumbnail
        toolTip = L("拖拽「\(fileName)」直接发送，或点击展开暂存架", "Drag \"\(fileName)\" directly, or click to expand shelf")
        updateVisualBorder()
    }

    func clearPreview() {
        currentImage = nil
        currentIsThumbnail = false
        imageView.image = nil
        imageView.isThumbnail = false
        isHovered = false
        toolTip = nil
        updateVisualBorder()
    }

    private func updateVisualBorder() {
        if isHovered {
            layer?.borderWidth = 1.25
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor
        } else {
            layer?.borderWidth = 0
            layer?.borderColor = nil
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateVisualBorder()
        FinderMotion.animateHoverLift(self, hovering: true, offsetY: 1.5)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateVisualBorder()
        FinderMotion.animateHoverLift(self, hovering: false)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
        onMouseDown?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        if hypot(current.x - start.x, current.y - start.y) < 4 { return }
        guard let item = itemProvider?(), FileManager.default.fileExists(atPath: item.path) else {
            mouseDownPoint = nil
            return
        }

        didStartDrag = true
        mouseDownPoint = nil
        draggedItemID = item.id
        let dragItem = NSDraggingItem(pasteboardWriter: item.url as NSURL)
        let dragSize: CGFloat = currentIsThumbnail ? 44 : 36
        let dragImage = (currentIsThumbnail ? currentImage : nil)
            ?? FileIconCache.shared.icon(forPath: item.path, pointSize: 36)
        let dragBounds = NSRect(x: current.x - dragSize * 0.5, y: current.y - dragSize * 0.5,
                                width: dragSize, height: dragSize)
        let dragFrame = ShelfThumbnailRaster.fittedRect(size: dragImage.size, in: dragBounds)
        dragItem.setDraggingFrame(dragFrame, contents: dragImage)

        onDragSessionStateChanged?(true)
        FinderHaptics.tap()
        let session = beginDraggingSession(with: [dragItem], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        FileObjectMotion.configureDrag(session, count: 1)
    }

    override func mouseUp(with event: NSEvent) {
        let shouldClick = !didStartDrag && mouseDownPoint != nil
        mouseDownPoint = nil
        didStartDrag = false
        if shouldClick {
            onClick?()
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link] : [.copy]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let completedID = draggedItemID
        draggedItemID = nil
        onDragSessionStateChanged?(false)
        if operation == [] {
            FinderMotion.animateTapPop(self, scale: 0.84)
        } else if let completedID {
            onDragSucceeded?(completedID)
        }
    }
}

/// Quick-action drop target pill inside the File Shelf (e.g. AirDrop / Quick ZIP).
/// Accepts direct file drags (external or from the shelf list) as well as clicks to act on selected/all shelf items.
@MainActor
private final class ShelfQuickActionDropZoneView: NSView {
    var onDropURLs: (([URL]) -> Void)?
    var onClick: (() -> Void)?
    var onDragHoverChanged: ((Bool) -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private let accent: NSColor
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var isPointerHovered = false { didSet { updateStyle() } }
    private var isDragTargeted = false { didSet { updateStyle() } }
    private var trackingRef: NSTrackingArea?

    init(title: String, symbol: String, accent: NSColor, toolTip: String) {
        self.accent = accent
        super.init(frame: .zero)
        self.toolTip = toolTip
        wantsLayer = true
        layer?.cornerRadius = FileShelfController.panelGeometry.innerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.0
        translatesAutoresizingMaskIntoConstraints = false
        registerForDraggedTypes([.fileURL])

        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(cfg)
        iconView.contentTintColor = accent
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [iconView, titleLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8)
        ])

        updateStyle()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStyle()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isPointerHovered = false
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if bounds.contains(local) {
            FinderHaptics.tap()
            FinderMotion.animateTapPop(self, scale: 0.94)
            onClick?()
        }
    }

    private func updateStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            if isDragTargeted {
                layer?.backgroundColor = accent.withAlphaComponent(isDark ? 0.28 : 0.18).cgColor
                layer?.borderColor = accent.withAlphaComponent(0.88).cgColor
                titleLabel.textColor = accent
            } else if isPointerHovered {
                layer?.backgroundColor = accent.withAlphaComponent(isDark ? 0.16 : 0.10).cgColor
                layer?.borderColor = accent.withAlphaComponent(0.42).cgColor
                titleLabel.textColor = .labelColor
            } else {
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.06 : 0.045).cgColor
                layer?.borderColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.09).cgColor
                titleLabel.textColor = .secondaryLabelColor
            }
        }
    }

    private func extractURLs(from sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !extractURLs(from: sender).isEmpty else { return [] }
        isDragTargeted = true
        FinderHaptics.alignment()
        onDragHoverChanged?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        extractURLs(from: sender).isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDragTargeted = false
        onDragHoverChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isDragTargeted = false
        onDragHoverChanged?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDragTargeted = false
        onDragHoverChanged?(false)
        let urls = extractURLs(from: sender)
        guard !urls.isEmpty else { return false }
        FinderHaptics.alignment()
        FinderMotion.animateTapPop(self, scale: 0.92)
        onDropURLs?(urls)
        return true
    }
}

// MARK: - Non-interactive edge preview (never a drop destination)

/// The preview grows only for real file drags. It is separate from the shelf's native drop
/// target and ignores mouse events, so proximity never consumes a drop or moves a file.
@MainActor
private final class ShelfEdgeMagnetPreview {
    private var panel: NSPanel?
    private let glass = GlassSurfaceView(role: .floatingPill, cornerRadius: 22,
                                        enablesRimGlint: true, allowsNonKeyGlint: true)
    private let tray = NSImageView()

    func update(edge: FileShelfGlobalTriggerMonitor.ScreenEdge, mouse: NSPoint, screen: NSScreen, strength: CGFloat) {
        guard !FinderMotion.shouldReduceMotion, strength > 0.015 else { hide(); return }
        let p = ensurePanel()
        let h = 36 + 24 * strength
        let w = 18 + 42 * strength
        let x = edge == .left ? screen.frame.minX + 3 : screen.frame.maxX - w - 3
        let y = min(max(mouse.y - h / 2, screen.visibleFrame.minY + 4), screen.visibleFrame.maxY - h - 4)
        let rect = NSRect(x: round(x), y: round(y), width: round(w), height: round(h))
        if p.frame != rect { p.setFrame(rect, display: false) }
        p.alphaValue = 0.35 + 0.65 * strength
        tray.alphaValue = strength
        glass.updateRimGlint(at: NSPoint(x: edge == .left ? w * 0.75 : w * 0.25, y: h * 0.5), accent: true)
        if !p.isVisible { p.orderFrontRegardless() }
    }

    func hide() { if panel?.isVisible == true { panel?.orderOut(nil) } }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 60, height: 60),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = FinderOverlayLevel.fileShelf
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.ignoresMouseEvents = true; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.contentView = glass
        tray.image = NSImage(systemSymbolName: "tray.and.arrow.down.fill", accessibilityDescription: nil)
        tray.contentTintColor = .controlAccentColor
        tray.translatesAutoresizingMaskIntoConstraints = false
        glass.contentContainer.addSubview(tray)
        NSLayoutConstraint.activate([
            tray.centerXAnchor.constraint(equalTo: glass.contentContainer.centerXAnchor),
            tray.centerYAnchor.constraint(equalTo: glass.contentContainer.centerYAnchor),
            tray.widthAnchor.constraint(equalToConstant: 16), tray.heightAnchor.constraint(equalToConstant: 16)
        ])
        panel = p
        return p
    }
}

// MARK: - Global Edge-Drag & Shake Trigger Monitor (No Accessibility Permission Needed)

@MainActor
private final class FileShelfGlobalTriggerMonitor {
    enum ScreenEdge { case left, right }

    var onEdgeTrigger: ((ScreenEdge, CGFloat, NSScreen) -> Void)?
    var onEdgeApproach: ((ScreenEdge?, NSPoint, NSScreen?, CGFloat) -> Void)?
    var onTopNotchTrigger: ((NSScreen) -> Void)?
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
    private var nativeFileDrag: ObjectIdentifier?

    private var shake = ShelfShakeRecognizer()
    var onDragFinished: (() -> Void)?
    private var lastApproachUpdate: TimeInterval = 0
    private var approachVisible = false

    func start() {
        guard globalDownMonitor == nil else { return }
        dragBaselineChangeCount = NSPasteboard(name: .drag).changeCount
        // 仅常驻轻量的按下/抬起监听；全局鼠标拖拽监听延迟至左键按下后按需挂载，抬起即卸，避免空闲常驻全局拖拽钩子。
        globalDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMouseDown() }
        }
        localDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            self?.handleMouseDown()
            return event
        }
        globalUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMouseUp() }
        }
        localUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            self?.handleMouseUp()
            return event
        }
    }

    private func installDragMonitorsIfNeeded() {
        guard globalDragMonitor == nil, globalDownMonitor != nil else { return }
        globalDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMouseDragged() }
        }
        localDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] event in
            self?.handleMouseDragged()
            return event
        }
    }

    private func removeDragMonitors() {
        if let m = globalDragMonitor { NSEvent.removeMonitor(m); globalDragMonitor = nil }
        if let m = localDragMonitor { NSEvent.removeMonitor(m); localDragMonitor = nil }
    }

    func stop() {
        if let m = globalDownMonitor { NSEvent.removeMonitor(m); globalDownMonitor = nil }
        if let m = localDownMonitor { NSEvent.removeMonitor(m); localDownMonitor = nil }
        removeDragMonitors()
        if let m = globalUpMonitor { NSEvent.removeMonitor(m); globalUpMonitor = nil }
        if let m = localUpMonitor { NSEvent.removeMonitor(m); localUpMonitor = nil }
        nativeFileDrag = nil
        shake.reset()
        resetTracking()
    }

    /// AppKit 的原生拖拽跟踪循环可能先消费本地 mouseDragged 事件，本应用内拖拽会话提供权威状态。
    func beginNativeFileDrag(_ session: NSDraggingSession) {
        guard nativeFileDrag != ObjectIdentifier(session) else { return }
        nativeFileDrag = ObjectIdentifier(session)
        shake.reset()
        resetTracking()
    }

    func nativeFileDragMoved(_ session: NSDraggingSession) {
        guard nativeFileDrag == ObjectIdentifier(session) else { return }
        handleMouseDragged()
    }

    func endNativeFileDrag(_ session: NSDraggingSession) {
        guard nativeFileDrag == ObjectIdentifier(session) else { return }
        handleMouseUp()
    }

    private func handleMouseDown() {
        nativeFileDrag = nil
        onDragFinished?()
        dragBaselineChangeCount = NSPasteboard(name: .drag).changeCount
        shake.reset()
        resetTracking()
        installDragMonitorsIfNeeded()
    }

    private func handleMouseUp() {
        removeDragMonitors()
        nativeFileDrag = nil
        dragBaselineChangeCount = NSPasteboard(name: .drag).changeCount
        shake.reset()
        resetTracking()
        onDragFinished?()
    }

    private func resetTracking() {
        if approachVisible { onEdgeApproach?(nil, .zero, nil, 0) }
        approachVisible = false
        lastApproachUpdate = 0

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
        guard !shake.activated else { return }
        if isSuppressed?() == true {
            shake.reset()
            resetTracking()
            return
        }
        guard nativeFileDrag != nil || currentDragHasFileURLs() else {
            shake.reset()
            resetTracking()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime

        let mouse = NSEvent.mouseLocation
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }

        // 1. Screen left/right edge & top-center notch drag trigger
        let edgeMargin: CGFloat = 4
        let leftDistance = max(0, mouse.x - screen.frame.minX)
        let rightDistance = max(0, screen.frame.maxX - mouse.x)
        let approachingLeft = leftDistance <= rightDistance
        let distance = min(leftDistance, rightDistance)
        let isExposed = distance <= 54 && ShelfInteractionGeometry.exposedEdge(of: screen.frame, at: mouse, left: approachingLeft, otherScreens: screens.map(\.frame))
        let strength = isExposed ? FileObjectMotion.magneticStrength(distance: distance, radius: 54, inner: edgeMargin) : 0
        if strength > 0 {
            // Leave native drop/shake detection event-driven, but rate-limit the cosmetic halo
            // to the display cadence. Intermediate drag events never queue UI work.
            let interval = 1.0 / Double(max(1, screen.maximumFramesPerSecond))
            if !approachVisible || now - lastApproachUpdate >= interval {
                lastApproachUpdate = now
                approachVisible = true
                onEdgeApproach?(approachingLeft ? .left : .right, mouse, screen, strength)
            }
        } else if approachVisible {
            approachVisible = false
            onEdgeApproach?(nil, .zero, nil, 0)
        }
        if isExposed && approachingLeft && mouse.x <= screen.frame.minX + edgeMargin {
            shake.activate()
            resetTracking()
            onEdgeTrigger?(.left, mouse.y, screen)
            return
        }
        if isExposed && !approachingLeft && mouse.x >= screen.frame.maxX - edgeMargin {
            shake.activate()
            resetTracking()
            onEdgeTrigger?(.right, mouse.y, screen)
            return
        }
        // 拖动文件逼近屏幕顶部中央热区：优先展开顶部灵动岛三区拖放靶区（暂存架 / 隔空投送 / 快转压缩），未开启时回退原有逻辑。
        let topHotBand: CGFloat
        let topHotMinX: CGFloat
        let topHotMaxX: CGFloat
        if #available(macOS 12.0, *), screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            topHotBand = max(screen.safeAreaInsets.top + 28, 60)
            topHotMinX = left.maxX - 36
            topHotMaxX = right.minX + 36
        } else {
            topHotBand = 52
            topHotMinX = screen.frame.midX - 150
            topHotMaxX = screen.frame.midX + 150
        }
        if mouse.y >= screen.frame.maxY - topHotBand, mouse.x >= topHotMinX, mouse.x <= topHotMaxX {
            shake.activate()
            resetTracking()
            onTopNotchTrigger?(screen)
            return
        }
        if shake.sample(mouse, at: now) {
            resetTracking()
            onShakeTrigger?(mouse)
        }
    }
}

// MARK: - Key-Capable Borderless Panel for File Shelf

@MainActor
private final class FileShelfKeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Keyboard & Multi-Selection Capable Shelf Table View

@MainActor
private final class ShelfListTableView: NSTableView {
    var onKeyDown: ((NSEvent) -> Bool)?
    var menuProvider: ((Int) -> NSMenu?)?
    var onWillFocus: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onWillFocus?()
        if let win = window {
            if !win.isKeyWindow {
                win.makeKey()
            }
            if win.firstResponder !== self {
                win.makeFirstResponder(self)
            }
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true {
            super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onWillFocus?()
        if let win = window {
            if !win.isKeyWindow {
                win.makeKey()
            }
            win.makeFirstResponder(self)
        }
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return menuProvider?(row)
    }
}

// MARK: - Drop & Hover Container View for Floating Panel

@MainActor
private final class ShelfDropContainerView: NSView {
    var onFilesDropped: (([URL], NSPoint) -> Bool)?
    var onDragStateChanged: ((Bool) -> Void)?
    var onDragLocationChanged: ((NSPoint) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onMouseDownWhenCollapsed: (() -> Void)?
    var onClickedWhenCollapsed: (() -> Void)?
    var isCollapsedMode: Bool = false
    var isMorphingPresentation = false

    // During the live frame morph, only the stable shelf surface receives input; never let a
    // faded/hidden row or button receive a click at its old position.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return isMorphingPresentation ? self : hit
    }

    private var hoverTrackingRef: NSTrackingArea?
    private var mouseDownScreenPoint: NSPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&hoverTrackingRef, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect])
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownScreenPoint = NSEvent.mouseLocation
        if isCollapsedMode {
            onMouseDownWhenCollapsed?()
        }
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if isCollapsedMode, let start = mouseDownScreenPoint {
            let end = NSEvent.mouseLocation
            if hypot(end.x - start.x, end.y - start.y) < 4 {
                onClickedWhenCollapsed?()
            }
        }
        mouseDownScreenPoint = nil
        super.mouseUp(with: event)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAcceptDrag(sender) else { return [] }
        onDragStateChanged?(true)
        onDragLocationChanged?(convert(sender.draggingLocation, from: nil))
        return .copy
    }

    private var dragValidation: (sequence: Int, changeCount: Int, valid: Bool)?

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAcceptDrag(sender) else { return [] }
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
        acceptDrop(from: sender.draggingPasteboard, windowPoint: sender.draggingLocation)
    }

    fileprivate func acceptDrop(from pasteboard: NSPasteboard, windowPoint: CGPoint) -> Bool {
        onDragStateChanged?(false)
        let urls = extractURLs(from: pasteboard)
        guard !urls.isEmpty else { return false }
        let origin = window?.convertPoint(toScreen: windowPoint) ?? NSEvent.mouseLocation
        return onFilesDropped?(urls, origin) ?? false
    }

    private func canAcceptDrag(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        let sequence = sender.draggingSequenceNumber
        if let cached = dragValidation, cached.sequence == sequence, cached.changeCount == pb.changeCount { return cached.valid }
        let valid = pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        dragValidation = (sequence, pb.changeCount, valid)
        return valid
    }

    private func extractURLs(from pb: NSPasteboard) -> [URL] {
        let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: [NSURL.self], options: opts) as? [URL]) ?? []
    }
}

// MARK: - Floating Cross-App File Shelf Controller

@MainActor
final class FileShelfController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    #if DEBUG
    private static let liveShared = FileShelfController()
    private static var performanceShared: FileShelfController?
    static var shared: FileShelfController { performanceShared ?? liveShared }

    static func beginPerformanceFixture(tableLayoutOnly: Bool = false) -> FileShelfController? {
        guard FileShelfService.isPerformanceFixtureActive, performanceShared == nil,
              tableLayoutOnly || ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"] == "1" else { return nil }
        let fixture=FileShelfController()
        fixture.performanceFixture=true
        performanceShared=fixture
        return fixture
    }

    static func endPerformanceFixture(_ fixture: FileShelfController) {
        guard performanceShared === fixture else { return }
        ShelfCaptureOverlayController.shared.finishPerformanceFixture()
        fixture.isArmedDropTarget=false;fixture.armedGeneration &+= 1
        fixture.cancelPendingHide();fixture.performanceHideCompletion=nil;fixture.cancelInactivityTimer();fixture.cancelHoverExpandTimer();fixture.cancelShelfMorph()
        fixture.stopCountdownDisplayClock()
        fixture.globalTriggerMonitor.stop()
        fixture.panel?.delegate=nil;fixture.panel?.orderOut(nil);fixture.panel?.close()
        fixture.panel=nil
        fixture.cancelThumbnailRequests();Self.thumbnailCache.removeAllObjects()
        fixture.collapsedThumbDragView.clearPreview()
        NotificationCenter.default.removeObserver(fixture)
        performanceShared=nil
    }

    func tableLayoutFixtureWindow() -> NSWindow? {
        guard performanceFixture, FileShelfService.isPerformanceFixtureActive else { return nil }
        ensurePanel()
        reloadData()
        return panel
    }

    var performanceMeterView: NSView? { rootDropView }
    var performancePanelFrame: NSRect? { panel?.frame }
    var performanceIsArmed: Bool { isArmedDropTarget }
    var performanceIsCollapsed: Bool { isCollapsedToPill && !isArmedDropTarget }
    var performanceIsMorphing: Bool { isMorphingCollapse }
    var performanceRowCount: Int { tableView.numberOfRows }
    var performanceVisibleImageRows: Int {
        let rows = tableView.rows(in: tableView.visibleRect)
        let items = FileShelfService.shared.items
        guard rows.location != NSNotFound, rows.location < items.count else { return 0 }
        return (rows.location..<min(items.count, rows.location + rows.length)).filter {
            Self.isPreviewImage(items[$0])
        }.count
    }

    var performanceVisibleThumbnailCount: Int {
        let rows = tableView.rows(in:tableView.visibleRect)
        let items = FileShelfService.shared.items
        guard rows.location != NSNotFound, rows.location < items.count else { return 0 }
        return (rows.location..<min(items.count, rows.location + rows.length)).filter { row in
            guard let cell = tableView.view(atColumn:0,row:row,makeIfNecessary:false) as? ShelfItemCellView else { return false }
            return cell.representedPath == items[row].path && cell.previewIdentity == items[row].cachedPreviewIdentity
                && cell.iconView.isThumbnail
        }.count
    }

    var performancePendingThumbnailJobs: Int { thumbnailJobs.count }
    var performanceDemandedThumbnails: Int { thumbnailDemand.count }

    func performanceThumbnailAspect(at row: Int) -> CGFloat? {
        let items = FileShelfService.shared.items
        guard performanceFixture, items.indices.contains(row),
              let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ShelfItemCellView,
              cell.representedPath == items[row].path, cell.previewIdentity == items[row].cachedPreviewIdentity,
              cell.iconView.isThumbnail, let size = cell.iconView.image?.size, size.height > 0 else { return nil }
        return size.width / size.height
    }

    var performanceSelectedIDs: Set<UUID> {
        let items = FileShelfService.shared.items
        return Set(tableView.selectedRowIndexes.compactMap { items.indices.contains($0) ? items[$0].id : nil })
    }

    /// Feed the production recognizer locally. No CG event injection, system
    /// pointer movement, global monitors, or reading another app's drag data.
    func performanceRecognizeShake(_ samples: [(point:CGPoint,time:TimeInterval)]) -> (hits:Int,gestureLatency:TimeInterval?) {
        guard performanceFixture else { return (0,nil) }
        var recognizer=ShelfShakeRecognizer()
        var hits=0;var latency:TimeInterval?
        for sample in samples where recognizer.sample(sample.point,at:sample.time) {
            hits+=1
            if latency==nil {latency=sample.time-(samples.first?.time ?? sample.time)}
            handleRecognizedShake(sample.point)
        }
        return (hits,latency)
    }

    func performanceAcceptDrop(_ pasteboard: NSPasteboard) -> Bool {
        guard performanceFixture,pasteboard.name.rawValue.hasPrefix("FinderX.ShelfPerformance."),let root=rootDropView else {return false}
        guard pasteboard.canReadObject(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) else {return false}
        let point=CGPoint(x:root.bounds.midX,y:root.bounds.midY)
        root.onDragStateChanged?(true);root.onDragLocationChanged?(point)
        return root.acceptDrop(from:pasteboard,windowPoint:root.convert(point,to:nil))
    }

    func performanceScroll(to row:Int) {
        guard performanceFixture,row>=0,row<tableView.numberOfRows else{return}
        tableView.scrollRowToVisible(row);tableView.layoutSubtreeIfNeeded()
    }

    func performanceSelection(_ rows:IndexSet) {
        guard performanceFixture else{return}
        tableView.selectRowIndexes(rows,byExtendingSelection:false)
    }

    func performanceDragOutWriters(_ rows:IndexSet) -> [NSPasteboardWriting] {
        guard performanceFixture else{return []}
        return rows.compactMap{self.tableView(self.tableView,pasteboardWriterForRow:$0)}
    }

    private var performanceHideCompletion: (() -> Void)?
    func captureHideCompletionForTesting() -> (() -> Void)? {
        guard performanceFixture else { return nil }
        return performanceHideCompletion
    }

    func performanceCollapse() { if performanceFixture {collapseToCountdownPill(animated:true)} }
    func performanceExpand() { if performanceFixture {expandFromCountdownPill(animated:true)} }
    #else
    static let shared = FileShelfController()
    #endif

    private var performanceFixture = false
    private var framePreferences: UserDefaults? { performanceFixture ? nil:.standard }

    var onRevealInFinderX: ((URL, [URL]) -> Void)?
    private var isInternalDragActive = false
    private var didDropInsideSelf = false
    private var isArmedDropTarget = false
    private var armedGeneration = 0
    private var renderedItemIDs: [UUID] = []
    private var renderedItems: [FileShelfItem]?
    private var reloadPresentationNeeded = true
    private var applyingAdaptiveFrame = false
    private var manuallySized = false
    private var isDropTargeted = false
    private var lastDropVisualUpdate: CFTimeInterval = 0
    private var isPointerInsidePanel = false
    private var isHidingAnimated = false
    private var hideGeneration: UInt64 = 0
    private var isCollapsedToPill = false
    private var isMorphingCollapse = false
    private var lastKnownItemCount: Int = FileShelfService.shared.items.count
    private var expandedFrame: NSRect = .zero
    private var inactivityTimer: Timer?
    private var hoverExpandTimer: Timer?
    private let autoCollapseDelay: TimeInterval = 3.0
    private let globalTriggerMonitor = FileShelfGlobalTriggerMonitor()
    private let edgeMagnetPreview = ShelfEdgeMagnetPreview()
    private let dropMagnetLayer = CAShapeLayer()
    private var shelfMorphToken: UUID?
    private var shelfMorphGeneration = 0
    private var shelfMorphTracks: (x: SpringTrack, y: SpringTrack, w: SpringTrack, h: SpringTrack)?
    private var countdownDisplaySubscription:(service:FileShelfService,token:UUID)?
    private var lastCountdownSymbol: String?
    private var lastCountdownText: String?
    private var expandedPinConstraints: [NSLayoutConstraint] = []
    private var expandedFrozenWidthConstraint: NSLayoutConstraint?
    private var expandedFrozenHeightConstraint: NSLayoutConstraint?

    private let frameStorageKey = "FinderX.FileShelfPanelFrame.v1"
    private var panel: FileShelfKeyPanel?
    private weak var rootDropView: ShelfDropContainerView?
    private var retainedRootView: ShelfDropContainerView?
    private var backingReleaseWork: DispatchWorkItem?
    nonisolated static let panelGeometry = LiquidGlassTokens.ContainerGeometry(
        outerRadius: LiquidGlassTokens.Radius.popover,
        inset: LiquidGlassTokens.Spacing.related
    )

    private let glassBackdrop = GlassSurfaceView(
        role: .floatingPanel,
        cornerRadius: FileShelfController.panelGeometry.outerRadius,
        enablesRimGlint: true,
        allowsNonKeyGlint: true
    )

    // Expanded layout container
    private let expandedContainer = NSView()
    private let headerIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: L("文件暂存架", "File Shelf"))
    private let countBadge = NSTextField(labelWithString: "")
    private let countdownPillButton = ShelfCountdownPillButton()
    private let closeButton = NSButton()

    private let scrollView = GlassScrollView()
    private let tableView = ShelfListTableView()
    private let emptyZone = NSView()
    private let emptyIcon = NSImageView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptySubtitle = NSTextField(wrappingLabelWithString: "")

    private let airDropQuickDrop = ShelfQuickActionDropZoneView(
        title: L("隔空投送", "AirDrop"),
        symbol: "paperplane.fill",
        accent: .systemBlue,
        toolTip: L("拖入文件或点击：通过隔空投送发送", "Drop files or click to send via AirDrop")
    )
    private let zipQuickDrop = ShelfQuickActionDropZoneView(
        title: L("打包 ZIP", "Zip Files"),
        symbol: "doc.zipper",
        accent: .systemOrange,
        toolTip: L("拖入文件或点击：快速打包为 ZIP 并加入暂存架", "Drop files or click to compress as ZIP and add to shelf")
    )
    private let dragAllGrip = ShelfDragAllGripView()
    private let copyAllButton = SpacePillButton(title: L("复制全部", "Copy All"), symbol: "doc.on.doc", tone: .subtle)
    private let clearButton = SpacePillButton(title: L("清除临时", "Clear Temp"), symbol: "trash", tone: .subtle)
    private var activeTableDraggedIDs: Set<UUID> = []
    private var activeQuickZipTasks: [String: Progress] = [:]

    // Collapsed countdown-only pill container
    private let armedDropContainer = ShelfCompactDropTargetView()
    private let collapsedPillContainer = NSView()
    private let collapsedThumbDragView = ShelfCollapsedThumbnailDragView()
    private let collapsedIconView = NSImageView()
    private let collapsedTimeLabel = RollingNumberLabel(
        initialText: "",
        font: RollingNumberLabel.makeRoundedTabularFont(size: 12.5, weight: .semibold),
        textColor: .controlAccentColor
    )
    private var collapsedThumbRequestID = 0
    private var collapsedThumbItemKey: String?
    private var collapsedThumbnailAttempted = false

    // FileIconCache already has a shared rasterized 8MiB budget. Avoid a duplicate shelf
    // icon cache. Image thumbnails have an independent decoded-byte budget and bounded workers.
    private static let thumbnailCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 64
        c.totalCostLimit = 3 * 1024 * 1024
        return c
    }()
    private let thumbnailQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "FinderX.ShelfThumbnailDecode"
        queue.maxConcurrentOperationCount = 2
        // Only current visible rows and the compact preview demand decoding.
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private struct ThumbnailJob {
        let token: UUID
        let operation: BlockOperation
    }
    private struct ThumbnailDemand {
        let item: FileShelfItem
        let apply: @MainActor (NSImage?) -> Void
    }
    private var thumbnailJobs: [String: ThumbnailJob] = [:]
    private var thumbnailDemand: [String: ThumbnailDemand] = [:]
    private var thumbnailRefreshScheduled = false
    private var thumbnailGeneration: UInt64 = 0

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "gif", "tiff", "tif", "bmp"
    ]

    static func clearIconCache() {
        if !shared.isVisible { shared.cancelThumbnailRequests() }
        thumbnailCache.removeAllObjects()
    }

    private func cancelThumbnailRequests() {
        thumbnailGeneration &+= 1
        thumbnailQueue.cancelAllOperations()
        thumbnailJobs.removeAll()
        thumbnailDemand.removeAll()
        thumbnailRefreshScheduled = false
    }

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(shelfDidChange), name: .fileShelfDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(countdownDidTick), name: .fileShelfCountdownDidTick, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(countdownColorsDidChange), name: NSColor.systemColorsDidChangeNotification, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let subscription=countdownDisplaySubscription {
            Task { @MainActor in subscription.service.endCountdownDisplay(subscription.token) }
        }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// 返回暂存架在屏幕上的目标水滴融入落点（优先瞄准展开后列表顶部首条区域）。
    func shelfTargetScreenPoint() -> NSPoint {
        let targetRect: NSRect
        if let p = panel, p.isVisible {
            targetRect = isMorphingCollapse ? expandedFrame
                : (isCollapsedToPill ? expandedFrameFromCurrentPill(p.frame) : p.frame)
        } else {
            targetRect = (expandedFrame.width >= 260 && expandedFrame.height >= 200)
                ? expandedFrame
                : restoredOrDefaultFrame()
        }
        return NSPoint(
            x: targetRect.midX,
            y: targetRect.maxY - min(96, targetRect.height * 0.28)
        )
    }

    /// The absorption overlay follows the physical glass edge, including an in-flight shelf
    /// expansion. The predicted rect is only used to plan the initial contact.
    func shelfMergeFrame(predicted: Bool = false) -> NSRect? {
        guard let p = panel, p.isVisible, !isHidingAnimated else { return nil }
        if predicted, isMorphingCollapse && !isCollapsedToPill { return expandedFrame }
        // The glass backdrop is pinned to all four sides of this borderless panel. Its actual
        // window frame is the authoritative live edge even between AppKit layout passes.
        return p.frame
    }

    /// Where the existing row icon is actually drawn. Never scroll or otherwise modify the
    /// shelf's selection on behalf of an animation; if offscreen, settle into the shelf surface.
    func shelfMergeIconRect(for url: URL) -> NSRect? {
        guard let p = panel, p.isVisible, !isHidingAnimated else { return nil }
        let path = url.standardizedFileURL.path
        guard !expandedContainer.isHidden, expandedContainer.alphaValue > 0.85,
              let index = FileShelfService.shared.indexForPath(path),
              let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: false) as? ShelfItemCellView,
              cell.representedPath == path else { return nil }
        let rect = cell.iconView.convert(cell.iconView.bounds, to: tableView)
        guard tableView.visibleRect.contains(rect), rect.width > 1, rect.height > 1 else { return nil }
        return p.convertToScreen(tableView.convert(rect, to: nil))
    }

    struct MergeLayoutStamp: Equatable {
        let frame: NSRect
        let scrollBounds: NSRect
        let itemRevision: UInt64
        let expandedReady: Bool
    }

    /// A cheap revision stamp for the contact animation. A flight resolves a reused real row
    /// at most when scroll position, window geometry or data changes (never every display tick).
    func shelfMergeLayoutStamp() -> MergeLayoutStamp? {
        guard let p = panel, p.isVisible, !isHidingAnimated else { return nil }
        return MergeLayoutStamp(frame: p.frame, scrollBounds: scrollView.contentView.bounds,
                                itemRevision: FileShelfService.shared.itemsRevision,
                                expandedReady: !expandedContainer.isHidden && expandedContainer.alphaValue > 0.85)
    }

    func beginNativeFileDrag(_ session: NSDraggingSession) { globalTriggerMonitor.beginNativeFileDrag(session) }
    func nativeFileDragMoved(_ session: NSDraggingSession) { globalTriggerMonitor.nativeFileDragMoved(session) }
    func endNativeFileDrag(_ session: NSDraggingSession) { globalTriggerMonitor.endNativeFileDrag(session) }

    func startGlobalTriggers() {
        globalTriggerMonitor.isSuppressed = { [weak self] in
            guard let self else { return true }
            if self.isInternalDragActive || PixelPetPanel.isDraggingAnyPet { return true }
            if let p = self.panel, p.isVisible, p.frame.insetBy(dx: -12, dy: -12).contains(NSEvent.mouseLocation) {
                return true
            }
            return false
        }
        globalTriggerMonitor.onEdgeApproach = { [weak self] edge, mouse, screen, strength in
            guard let self, let edge, let screen else { self?.edgeMagnetPreview.hide(); return }
            self.edgeMagnetPreview.update(edge: edge, mouse: mouse, screen: screen, strength: strength)
        }
        globalTriggerMonitor.onEdgeTrigger = { [weak self] edge, cursorY, screen in
            FinderHaptics.alignment()
            if FileShelfService.shared.isEmpty {
                self?.armDropTarget(near: NSPoint(x: edge == .left ? screen.frame.minX : screen.frame.maxX, y: cursorY), on: screen, fromLeftEdge: edge == .left)
            } else { self?.show(nearLeftEdge: edge == .left, cursorY: cursorY, on: screen) }
        }
        globalTriggerMonitor.onTopNotchTrigger = { [weak self] screen in
            FinderHaptics.alignment()
            if AppSettings.shared.dynamicIslandHUDEnabled && AppSettings.shared.notchDropZoneEnabled {
                DynamicIslandHUD.shared.beginNotchDropZone(on: screen)
                return
            }
            let anchor = NSPoint(x: screen.frame.midX, y: screen.visibleFrame.maxY - 170)
            if FileShelfService.shared.isEmpty { self?.armDropTarget(near: anchor, on: screen) }
            else { self?.show(nearPoint: anchor) }
        }
        globalTriggerMonitor.onShakeTrigger = { [weak self] point in
            self?.handleRecognizedShake(point)
        }
        globalTriggerMonitor.onDragFinished = { [weak self] in
            DynamicIslandHUD.shared.notifyExternalFileDragEnded()
            guard let self, self.isArmedDropTarget else { return }
            let generation = self.armedGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.isArmedDropTarget, self.armedGeneration == generation else { return }
                self.hide()
            }
        }
        globalTriggerMonitor.start()
    }

    private func handleRecognizedShake(_ point: NSPoint) {
        FinderHaptics.alignment()
        if FileShelfService.shared.isEmpty, let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            armDropTarget(near: point,on: screen)
        } else { show(nearPoint: point) }
    }

    func stopGlobalTriggers() {
        globalTriggerMonitor.stop()
        edgeMagnetPreview.hide()
        if isArmedDropTarget { hide() }
    }

    func toggle() {
        if isVisible {
            if isCollapsedToPill {
                expandFromCountdownPill(animated: true)
            } else {
                hide()
            }
        } else {
            show()
        }
    }

    private func armDropTarget(near point: NSPoint, on screen: NSScreen, fromLeftEdge: Bool? = nil) {
        ensurePanel()
        guard let p = panel else { return }
        cancelPendingHide()
        cancelShelfMorph()
        if isCollapsedToPill { restoreExpandedStateImmediately() }
        expandedFrame = p.frame
        armedGeneration &+= 1
        isArmedDropTarget = true
        isCollapsedToPill = true
        scheduleThumbnailRefresh()
        rootDropView?.isCollapsedMode = true
        freezeExpandedLayoutForCollapse(size: expandedFrame.size)
        p.minSize = NSSize(width: 72, height: 32)
        let target = ShelfInteractionGeometry.compactTarget(near: point, within: screen.visibleFrame)
        expandedContainer.isHidden = true
        expandedContainer.alphaValue = 0
        collapsedPillContainer.isHidden = true
        collapsedPillContainer.alphaValue = 0
        armedDropContainer.setTargeted(false)
        armedDropContainer.isHidden = false
        armedDropContainer.alphaValue = 1
        p.setFrame(target, display: true)
        p.alphaValue = 1
        p.orderFrontRegardless()
        cancelInactivityTimer()
        checkArmedCancellation(after: 1.2)
        if let fromLeftEdge { animateEdgeDropletEmergence(fromLeftEdge: fromLeftEdge) }
        else { FinderMotion.presentPanelSpring(glassBackdrop, scaleFrom: 0.94, yOffset: 6) }
    }

    private func checkArmedCancellation(after delay: TimeInterval) {
        // A simulated drag stays armed until the local fixture drops; it
        // has no physical mouse-button press for the cancellation rule.
        guard !performanceFixture else{return}
        let generation = armedGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.isArmedDropTarget, self.armedGeneration == generation,
                  NSEvent.pressedMouseButtons & 1 == 0 else { return }
            self.hide()
        }
    }

    func show() {
        let wasArmed = isArmedDropTarget
        let wasVisible = isVisible
        let interruptedHide = isHidingAnimated && isMorphingCollapse && shelfMorphToken == nil
        cancelPendingHide()
        ensurePanel()
        if interruptedHide { restoreExpandedStateImmediately() }
        applyLocalizedLabels()
        reloadData()
        glassBackdrop.applyCurrentSettings()

        if wasVisible && isCollapsedToPill {
            // Keep the compact target's real frame through the transition; do
            // not first snap to the countdown capsule's 34pt height.
            expandFromCountdownPill(animated: true)
            if wasArmed { updateCountdownDisplay() }
            syncCountdownDisplayClock()
            return
        }

        isArmedDropTarget = false
        if isCollapsedToPill { restoreExpandedStateImmediately() }
        adaptExpandedHeight()

        panel?.alphaValue = 1
        panel?.orderFrontRegardless()
        syncCountdownDisplayClock()
        if !wasVisible {
            FinderMotion.presentPanelSpring(glassBackdrop, scaleFrom: 0.94, yOffset: 6)
        }
        refreshPointerStateAndScheduleInactivity()
    }

    /// 边缘拖拽触发：模拟水滴从屏幕边缘弹性涌出的液态生长动效。
    func show(nearLeftEdge: Bool, cursorY: CGFloat, on screen: NSScreen) {
        let wasVisible = isVisible
        let interruptedHide = isHidingAnimated && isMorphingCollapse && shelfMorphToken == nil
        cancelPendingHide()
        ensurePanel()
        if interruptedHide { restoreExpandedStateImmediately() }
        guard let p = panel else { return }
        if isCollapsedToPill {
            restoreExpandedStateImmediately()
        }
        let visible = screen.visibleFrame
        let size = p.frame.size
        let x: CGFloat = nearLeftEdge ? (visible.minX + 10) : (visible.maxX - size.width - 10)
        let rawY = cursorY - size.height * 0.5
        let y = min(max(rawY, visible.minY + 12), visible.maxY - size.height - 12)
        p.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
        expandedFrame = p.frame

        applyLocalizedLabels()
        reloadData()
        glassBackdrop.applyCurrentSettings()
        p.alphaValue = 1
        p.orderFrontRegardless()
        syncCountdownDisplayClock()

        if !wasVisible {
            animateEdgeDropletEmergence(fromLeftEdge: nearLeftEdge)
        }
        refreshPointerStateAndScheduleInactivity()
    }

    func show(nearPoint point: NSPoint) {
        ensurePanel()
        guard let p = panel else { return }
        if isCollapsedToPill {
            restoreExpandedStateImmediately()
        }
        let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = p.frame.size
        let preferredX = (point.x + 28 + size.width <= visible.maxX - 10)
            ? (point.x + 28)
            : (point.x - size.width - 28)
        let x = min(max(preferredX, visible.minX + 12), visible.maxX - size.width - 12)
        let y = min(max(point.y - size.height * 0.5, visible.minY + 12), visible.maxY - size.height - 12)
        p.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
        expandedFrame = p.frame
        show()
    }

    private func cancelPendingHide() {
        backingReleaseWork?.cancel()
        backingReleaseWork = nil
        hideGeneration &+= 1
        if isHidingAnimated {
            isHidingAnimated = false
            glassBackdrop.layer?.removeAnimation(forKey: "finderx.shelf.shrink")
        }
    }

    /// 隐藏超过 18 秒后拆掉底层 NSPanel 释放 WindowServer IOSurface 显存，同时完整保留含 GlassSurfaceView 的视图树供下次零重建重挂。
    private func scheduleBackingRelease() {
        backingReleaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isHidingAnimated, let p = self.panel, !p.isVisible else { return }
                self.backingReleaseWork = nil
                self.retainedRootView?.removeFromSuperview()
                p.delegate = nil
                p.contentView = nil
                p.close()
                self.panel = nil
            }
        }
        backingReleaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 18.0, execute: work)
    }

    func hide() {
        isArmedDropTarget = false
        cancelInactivityTimer()
        stopCountdownDisplayClock()
        guard let p = panel, p.isVisible, !isHidingAnimated else { return }
        hideGeneration &+= 1
        let generation = hideGeneration
        isPointerInsidePanel = false
        let interruptedMorph = isMorphingCollapse
        cancelShelfMorph()
        tableView.deselectAll(nil)

        let finishHide: () -> Void = { [weak self, weak p] in
            guard let self, let p, self.panel === p, self.hideGeneration == generation else { return }
            self.isHidingAnimated = false
            p.orderOut(nil)
            self.cancelThumbnailRequests()
            // Reopening must retry the collapsed preview if a pending decode
            // was cancelled while the same top item was still in the shelf.
            self.collapsedThumbItemKey = nil
            self.collapsedThumbnailAttempted = false
            self.reloadPresentationNeeded = true
            let rows = self.tableView.rows(in: self.tableView.visibleRect)
            if rows.location != NSNotFound, rows.location < self.tableView.numberOfRows {
                for row in rows.location..<min(self.tableView.numberOfRows, rows.location + rows.length) {
                    (self.tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ShelfItemCellView)?.previewAttempted = false
                }
            }
            self.collapsedThumbRequestID &+= 1
            self.collapsedThumbDragView.clearPreview()
            p.alphaValue = 1
            self.glassBackdrop.layer?.removeAnimation(forKey: "finderx.shelf.shrink")
            if self.isCollapsedToPill || interruptedMorph {
                self.restoreExpandedStateImmediately()
            }
            self.scheduleBackingRelease()
        }

        #if DEBUG
        if performanceFixture { performanceHideCompletion = finishHide }
        #endif
        if FinderMotion.shouldReduceMotion {
            finishHide()
            return
        }
        isHidingAnimated = true
        glassBackdrop.wantsLayer = true
        if let layer = glassBackdrop.layer {
            let bounds = layer.bounds
            let scale = CABasicAnimation(keyPath: "transform")
            let fromT = CATransform3DIdentity
            var toT = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
            toT = CATransform3DScale(toT, 0.90, 0.90, 1)
            toT = CATransform3DTranslate(toT, -bounds.midX, -bounds.midY, 0)
            scale.fromValue = NSValue(caTransform3D: fromT)
            scale.toValue = NSValue(caTransform3D: toT)
            scale.duration = 0.16
            scale.timingFunction = FinderMotion.Timing.easeIn
            layer.add(scale, forKey: "finderx.shelf.shrink")
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = FinderMotion.Timing.easeIn
            p.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isHidingAnimated, self.hideGeneration == generation else { return }
                finishHide()
            }
        })
    }

    func addAndShow(urls: [URL]) {
        ShelfCaptureOverlayController.shared.flyToShelf(urls: urls, from: NSEvent.mouseLocation)
    }

    /// 外部文件拖入或截图/复制水滴融入暂存架时，触发液态水波涟漪 + 挤压回弹 + 边框高光脉冲。
    func pulseForIncomingItem(from screenPoint: NSPoint? = nil, edgeContact: Bool = false) {
        guard let p = panel, p.isVisible else { return }
        glassBackdrop.setAccentHighlight(true)

        let impactLocal: NSPoint
        if let screenPoint {
            let inWin = p.convertPoint(fromScreen: screenPoint)
            let raw = glassBackdrop.convert(inWin, from: nil)
            let inset: CGFloat = edgeContact ? 4 : 24
            impactLocal = NSPoint(
                x: min(max(raw.x, inset), max(inset, glassBackdrop.bounds.width - inset)),
                y: min(max(raw.y, inset), max(inset, glassBackdrop.bounds.height - inset))
            )
        } else {
            impactLocal = NSPoint(x: glassBackdrop.bounds.midX, y: glassBackdrop.bounds.maxY * 0.72)
        }
        glassBackdrop.updateRimGlint(at: impactLocal, accent: true)

        if !FinderMotion.shouldReduceMotion, let layer = glassBackdrop.layer {
            let bounds = layer.bounds

            // 1. 有机水滴融合挤压回弹（Squash & Stretch）
            let anim = CAKeyframeAnimation(keyPath: "transform")
            let t0 = CATransform3DIdentity
            func centeredScale(_ sx: CGFloat, _ sy: CGFloat) -> CATransform3D {
                var t = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
                t = CATransform3DScale(t, sx, sy, 1)
                t = CATransform3DTranslate(t, -bounds.midX, -bounds.midY, 0)
                return t
            }
            anim.values = [
                NSValue(caTransform3D: t0),
                NSValue(caTransform3D: centeredScale(1.044, 0.966)),
                NSValue(caTransform3D: centeredScale(0.986, 1.022)),
                NSValue(caTransform3D: centeredScale(1.008, 0.996)),
                NSValue(caTransform3D: t0)
            ]
            anim.keyTimes = [0, 0.24, 0.56, 0.80, 1.0]
            anim.duration = 0.44
            anim.timingFunction = FinderMotion.Timing.easeOutExpo
            layer.add(anim, forKey: "finderx.shelf.dropletPulse")

            // 2. 从落点扩散开的液态水波涟漪光环
            let ripple = CAShapeLayer()
            let startRadius: CGFloat = 10
            let endRadius: CGFloat = max(bounds.width, bounds.height) * 0.62
            let startRect = CGRect(
                x: impactLocal.x - startRadius,
                y: impactLocal.y - startRadius,
                width: startRadius * 2,
                height: startRadius * 2
            )
            let endRect = CGRect(
                x: impactLocal.x - endRadius,
                y: impactLocal.y - endRadius,
                width: endRadius * 2,
                height: endRadius * 2
            )
            ripple.path = CGPath(ellipseIn: startRect, transform: nil)
            ripple.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
            ripple.strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor
            ripple.lineWidth = 2.0
            ripple.opacity = 0
            layer.addSublayer(ripple)

            let pathAnim = CABasicAnimation(keyPath: "path")
            pathAnim.fromValue = CGPath(ellipseIn: startRect, transform: nil)
            pathAnim.toValue = CGPath(ellipseIn: endRect, transform: nil)

            let opacityAnim = CAKeyframeAnimation(keyPath: "opacity")
            opacityAnim.values = [0.0, 0.92, 0.0]
            opacityAnim.keyTimes = [0.0, 0.16, 1.0]

            let lineWidthAnim = CABasicAnimation(keyPath: "lineWidth")
            lineWidthAnim.fromValue = 2.6
            lineWidthAnim.toValue = 0.5

            let group = CAAnimationGroup()
            group.animations = [pathAnim, opacityAnim, lineWidthAnim]
            group.duration = 0.48
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.30, 1.0)
            group.isRemovedOnCompletion = true
            ripple.add(group, forKey: "finderx.shelf.ripple")

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.50) { [weak ripple] in
                ripple?.removeFromSuperlayer()
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.46) { [weak self] in
            self?.glassBackdrop.setAccentHighlight(false)
        }
    }

    // MARK: - 3-Second Auto-Collapse to Countdown Pill & Hover Expand

    private func cancelInactivityTimer() {
        inactivityTimer?.invalidate()
        inactivityTimer = nil
    }

    private var shouldDeferAutoCollapse: Bool {
        if isArmedDropTarget || isPointerInsidePanel || isInternalDragActive || isDropTargeted || GlassMorphMenu.isActive {
            return true
        }
        if let p = panel {
            if NSApp.windows.contains(where: { $0.isVisible && FilePreviewController.shared.isPreviewWindow($0, openedFrom: p) }) {
                return true
            }
            if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
                return true
            }
        }
        // 用户主动选中了条目且窗口处于键盘焦点状态时，保持展开方便连续多选或操作
        if !FileShelfService.shared.items.isEmpty,
           panel?.isKeyWindow == true,
           !tableView.selectedRowIndexes.isEmpty {
            return true
        }
        return false
    }

    private func refreshPointerStateAndScheduleInactivity() {
        if let p = panel, p.isVisible {
            isPointerInsidePanel = p.frame.contains(NSEvent.mouseLocation)
        } else {
            isPointerInsidePanel = false
        }
        scheduleInactivityTimerIfNeeded()
    }

    private func scheduleInactivityTimerIfNeeded() {
        cancelInactivityTimer()
        guard !performanceFixture, let p = panel, p.isVisible, !isCollapsedToPill, !isHidingAnimated else { return }
        guard !shouldDeferAutoCollapse else { return }

        let timer = Timer.scheduledTimer(withTimeInterval: autoCollapseDelay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.inactivityTimer = nil
                guard let p = self.panel, p.isVisible, !self.isCollapsedToPill, !self.isHidingAnimated else { return }
                // 再次校验当前鼠标位置与交互状态，避免误收起
                self.isPointerInsidePanel = p.frame.contains(NSEvent.mouseLocation)
                guard !self.shouldDeferAutoCollapse else { return }
                if FileShelfService.shared.items.isEmpty {
                    self.hide()
                } else {
                    self.collapseToCountdownPill(animated: true)
                }
            }
        }
        timer.tolerance = 0.15
        inactivityTimer = timer
    }

    private func collapsedPillTargetSize() -> NSSize {
        let textW = ceil(collapsedTimeLabel.intrinsicContentSize.width)
        let hasThumb = !collapsedThumbDragView.isHidden
        let width = hasThumb
            ? max(136, min(194, textW + 68))
            : max(108, min(160, textW + 38))
        return NSSize(width: width, height: hasThumb ? 36 : 34)
    }

    private func collapsedPillFrame(anchoredTo baseFrame: NSRect) -> NSRect {
        let size = collapsedPillTargetSize()
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(baseFrame) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let anchorRight = baseFrame.midX >= visible.midX
        let rawX = anchorRight ? (baseFrame.maxX - size.width) : baseFrame.minX
        let rawY = baseFrame.maxY - size.height
        let x = min(max(rawX, visible.minX + 8), visible.maxX - size.width - 8)
        let y = min(max(rawY, visible.minY + 8), visible.maxY - size.height - 8)
        return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    private func expandedFrameFromCurrentPill(_ pillFrame: NSRect) -> NSRect {
        let base = (expandedFrame.width >= 260 && expandedFrame.height >= 200)
            ? expandedFrame
            : restoredOrDefaultFrame()
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(pillFrame) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let anchorRight = pillFrame.midX >= visible.midX
        let rawX = anchorRight ? (pillFrame.maxX - base.width) : pillFrame.minX
        let rawY = pillFrame.maxY - base.height
        let x = min(max(rawX, visible.minX + 8), visible.maxX - base.width - 8)
        let y = min(max(rawY, visible.minY + 8), visible.maxY - base.height - 8)
        return NSRect(x: round(x), y: round(y), width: base.width, height: base.height)
    }

    private func cancelHoverExpandTimer() {
        hoverExpandTimer?.invalidate()
        hoverExpandTimer = nil
    }

    /// 折叠/展开过渡期间冻结 expandedContainer 尺寸，避免窗口缩成胶囊时压爆内部 Auto Layout 约束。
    private func freezeExpandedLayoutForCollapse(size: NSSize) {
        NSLayoutConstraint.deactivate(expandedPinConstraints)
        expandedFrozenWidthConstraint?.constant = max(286, size.width)
        expandedFrozenHeightConstraint?.constant = max(220, size.height)
        expandedFrozenWidthConstraint?.isActive = true
        expandedFrozenHeightConstraint?.isActive = true
    }

    private func unfreezeExpandedLayout() {
        expandedFrozenWidthConstraint?.isActive = false
        expandedFrozenHeightConstraint?.isActive = false
        NSLayoutConstraint.activate(expandedPinConstraints)
    }

    /// A single reversible frame/opacity morph. NSWindow's frame is updated with real progress
    /// rather than queuing overlapping animator groups. Reversal begins from what is visible now.
    private func cancelShelfMorph(clearTracks: Bool = true) {
        shelfMorphGeneration &+= 1
        if let shelfMorphToken { FileObjectFrameClock.shared.stop(shelfMorphToken) }
        shelfMorphToken = nil
        if clearTracks { shelfMorphTracks = nil }
        rootDropView?.isMorphingPresentation = false
    }

    private func animateShelfMorph(to destination: NSRect, expanded: Bool, animated: Bool) {
        guard let p = panel else { return }
        let started = CACurrentMediaTime()
        // Sample in-flight analytical spring state before cancelling so mid-flight reversals
        // inherit both position and velocity smoothly instead of stopping and restarting.
        let currentX: SpringTrack.State
        let currentY: SpringTrack.State
        let currentW: SpringTrack.State
        let currentH: SpringTrack.State
        if let tracks = shelfMorphTracks {
            currentX = tracks.x.evaluate(at: started)
            currentY = tracks.y.evaluate(at: started)
            currentW = tracks.w.evaluate(at: started)
            currentH = tracks.h.evaluate(at: started)
        } else {
            let f = p.frame
            currentX = SpringTrack.State(value: Double(f.minX), velocity: 0, settled: true)
            currentY = SpringTrack.State(value: Double(f.minY), velocity: 0, settled: true)
            currentW = SpringTrack.State(value: Double(f.width), velocity: 0, settled: true)
            currentH = SpringTrack.State(value: Double(f.height), velocity: 0, settled: true)
        }
        cancelShelfMorph(clearTracks: false)
        let generation = shelfMorphGeneration
        let fromExpanded = expandedContainer.alphaValue
        let fromPill = collapsedPillContainer.alphaValue
        let fromArmed = armedDropContainer.alphaValue
        let targetExpanded: CGFloat = expanded ? 1 : 0
        let targetPill: CGFloat = expanded ? 0 : 1
        isMorphingCollapse = true
        rootDropView?.isMorphingPresentation = true
        // The clip view reports intermediate sizes as the window morphs.
        // They are not real viewport demand. Running decodes may finish into
        // the identity cache, but don't start or paint new rows mid-transition.
        suspendThumbnailDemandForMorph()
        expandedContainer.isHidden = false
        collapsedPillContainer.isHidden = false

        let finish: () -> Void = { [weak self, weak p] in
            guard let self, let p, self.shelfMorphGeneration == generation else { return }
            if let token = self.shelfMorphToken { FileObjectFrameClock.shared.stop(token) }
            self.shelfMorphToken = nil
            self.shelfMorphTracks = nil
            if p.frame != destination { p.setFrame(destination, display: true) }
            if self.expandedContainer.alphaValue != targetExpanded { self.expandedContainer.alphaValue = targetExpanded }
            if self.collapsedPillContainer.alphaValue != targetPill { self.collapsedPillContainer.alphaValue = targetPill }
            if self.armedDropContainer.alphaValue != 0 { self.armedDropContainer.alphaValue = 0 }
            self.armedDropContainer.isHidden = true
            self.expandedContainer.isHidden = !expanded
            self.collapsedPillContainer.isHidden = expanded
            if expanded {
                self.unfreezeExpandedLayout()
                p.minSize = NSSize(width: 286, height: 220)
            }
            self.isMorphingCollapse = false
            self.rootDropView?.isMorphingPresentation = false
            self.scheduleThumbnailRefresh()
            if expanded { self.refreshPointerStateAndScheduleInactivity() }
        }
        guard animated, !FinderMotion.shouldReduceMotion else {
            shelfMorphTracks = nil
            finish()
            return
        }
        let stiffness: Double = 380
        let damping: Double = 30
        let mass: Double = 0.95
        let settlingDuration: CFTimeInterval = 0.52
        let xTrack = SpringTrack(
            from: currentX.value, to: Double(destination.minX), initialVelocity: currentX.velocity,
            stiffness: stiffness, damping: damping, mass: mass, startTime: started, settlingDuration: settlingDuration
        )
        let yTrack = SpringTrack(
            from: currentY.value, to: Double(destination.minY), initialVelocity: currentY.velocity,
            stiffness: stiffness, damping: damping, mass: mass, startTime: started, settlingDuration: settlingDuration
        )
        let wTrack = SpringTrack(
            from: currentW.value, to: Double(destination.width), initialVelocity: currentW.velocity,
            stiffness: stiffness, damping: damping, mass: mass, startTime: started, settlingDuration: settlingDuration
        )
        let hTrack = SpringTrack(
            from: currentH.value, to: Double(destination.height), initialVelocity: currentH.velocity,
            stiffness: stiffness, damping: damping, mass: mass, startTime: started, settlingDuration: settlingDuration
        )
        shelfMorphTracks = (xTrack, yTrack, wTrack, hTrack)

        let alphaDuration: CFTimeInterval = 0.18
        shelfMorphToken = FileObjectFrameClock.shared.begin(screen: p.screen ?? NSScreen.main, duration: settlingDuration + 0.04) { [weak self, weak p] now in
            guard let self, let p, self.shelfMorphGeneration == generation else { return false }
            if FinderMotion.shouldReduceMotion { finish(); return false }
            let xs = xTrack.evaluate(at: now)
            let ys = yTrack.evaluate(at: now)
            let ws = wTrack.evaluate(at: now)
            let hs = hTrack.evaluate(at: now)
            let frame = NSRect(
                x: round(CGFloat(xs.value)),
                y: round(CGFloat(ys.value)),
                width: max(72, round(CGFloat(ws.value))),
                height: max(32, round(CGFloat(hs.value)))
            )
            if p.frame != frame { p.setFrame(frame, display: false) }
            let elapsed = max(0, now - started)
            let alphaProgress = min(1, elapsed / alphaDuration)
            let alphaT = CGFloat(1 - pow(1 - alphaProgress, 3))
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * alphaT }
            let expandedAlpha = mix(fromExpanded, targetExpanded)
            let pillAlpha = mix(fromPill, targetPill)
            let armedAlpha = mix(fromArmed, 0)
            if self.expandedContainer.alphaValue != expandedAlpha { self.expandedContainer.alphaValue = expandedAlpha }
            if self.collapsedPillContainer.alphaValue != pillAlpha { self.collapsedPillContainer.alphaValue = pillAlpha }
            if self.armedDropContainer.alphaValue != armedAlpha { self.armedDropContainer.alphaValue = armedAlpha }
            let settled = (xs.settled || (abs(xs.value - Double(destination.minX)) < 0.5 && abs(xs.velocity) < 6))
                && (ys.settled || (abs(ys.value - Double(destination.minY)) < 0.5 && abs(ys.velocity) < 6))
                && (ws.settled || (abs(ws.value - Double(destination.width)) < 0.5 && abs(ws.velocity) < 6))
                && (hs.settled || (abs(hs.value - Double(destination.height)) < 0.5 && abs(hs.velocity) < 6))
            if settled && alphaProgress >= 1 { finish(); return false }
            return true
        }
    }

    private func collapseToCountdownPill(animated: Bool) {
        guard let p = panel, p.isVisible, !isCollapsedToPill, !isHidingAnimated else { return }
        guard !FileShelfService.shared.items.isEmpty else { hide(); return }
        cancelInactivityTimer()
        cancelHoverExpandTimer()
        if !isMorphingCollapse {
            expandedFrame = p.frame
            savePanelFrame(expandedFrame)
        }
        if p.isKeyWindow { p.resignKey() }
        tableView.deselectAll(nil)
        updateCollapsedThumbnail()
        let pillFrame = collapsedPillFrame(anchoredTo: expandedFrame)
        isCollapsedToPill = true
        scheduleThumbnailRefresh()
        rootDropView?.isCollapsedMode = true
        freezeExpandedLayoutForCollapse(size: expandedFrame.size)
        p.minSize = NSSize(width: 72, height: 32)
        updateCountdownDisplay()
        animateShelfMorph(to: pillFrame, expanded: false, animated: animated)
    }

    private func expandFromCountdownPill(animated: Bool) {
        guard let p = panel, isCollapsedToPill, !isHidingAnimated else { return }
        cancelInactivityTimer()
        cancelHoverExpandTimer()
        var targetFrame = isMorphingCollapse ? expandedFrame : expandedFrameFromCurrentPill(p.frame)
        if !manuallySized { targetFrame = adaptiveFrame(targetFrame) }
        expandedFrame = targetFrame
        isArmedDropTarget = false
        isCollapsedToPill = false
        scheduleThumbnailRefresh()
        rootDropView?.isCollapsedMode = false
        freezeExpandedLayoutForCollapse(size: targetFrame.size)
        animateShelfMorph(to: targetFrame, expanded: true, animated: animated)
    }

    private func restoreExpandedStateImmediately() {
        guard let p = panel else { return }
        cancelHoverExpandTimer()
        cancelShelfMorph()
        isCollapsedToPill = false
        isMorphingCollapse = false
        rootDropView?.isCollapsedMode = false
        let target = (expandedFrame.width >= 260 && expandedFrame.height >= 200)
            ? expandedFrame
            : restoredOrDefaultFrame()
        collapsedPillContainer.alphaValue = 0
        collapsedPillContainer.isHidden = true
        armedDropContainer.alphaValue = 0
        armedDropContainer.isHidden = true
        expandedContainer.isHidden = false
        expandedContainer.alphaValue = 1
        p.minSize = NSSize(width: 286, height: 220)
        p.setFrame(target, display: true)
        unfreezeExpandedLayout()
        scheduleThumbnailRefresh()
    }

    private func animateEdgeDropletEmergence(fromLeftEdge: Bool) {
        guard !FinderMotion.shouldReduceMotion else { return }
        glassBackdrop.wantsLayer = true
        glassBackdrop.layoutSubtreeIfNeeded()
        guard let layer = glassBackdrop.layer else { return }
        let bounds = layer.bounds
        let anchorX: CGFloat = fromLeftEdge ? 0 : bounds.width
        let anchorY: CGFloat = bounds.midY
        let shiftX: CGFloat = fromLeftEdge ? -26 : 26

        var startT = CATransform3DMakeTranslation(anchorX + shiftX, anchorY, 0)
        startT = CATransform3DScale(startT, 0.72, 0.90, 1)
        startT = CATransform3DTranslate(startT, -anchorX, -anchorY, 0)

        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: startT)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.mass = 0.85
        spring.stiffness = 290
        spring.damping = 22
        spring.duration = min(0.46, spring.settlingDuration)
        layer.add(spring, forKey: "finderx.shelf.edgeDroplet")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 1.0
        fade.duration = 0.16
        layer.add(fade, forKey: "finderx.shelf.edgeFade")
    }

    // MARK: - Panel Setup

    private func ensurePanel() {
        backingReleaseWork?.cancel()
        backingReleaseWork = nil
        guard panel == nil else { return }

        let initialRect = restoredOrDefaultFrame()
        // Internal layout metadata, not a user preference/control. Existing explicitly
        // resized panels retain their dimensions on upgrade.
        manuallySized = framePreferences?.object(forKey: frameStorageKey + ".manualSize") as? Bool
            ?? (initialRect.size != NSSize(width: 324, height: 392))
        expandedFrame = initialRect
        let p = FileShelfKeyPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        p.level = FinderOverlayLevel.fileShelf
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.minSize = NSSize(width: 286, height: 220)
        p.maxSize = NSSize(width: 520, height: 760)
        p.delegate = self

        // 若此前已因隐藏超时卸壳，直接重挂已构建的视图树（含液态玻璃与表格），实现零重建秒开且首帧无闪烁。
        if let existingRoot = retainedRootView {
            existingRoot.frame = NSRect(origin: .zero, size: initialRect.size)
            p.contentView = existingRoot
            self.rootDropView = existingRoot
            self.panel = p
            glassBackdrop.applyCurrentSettings()
            return
        }

        let root = ShelfDropContainerView(frame: NSRect(origin: .zero, size: initialRect.size))
        root.wantsLayer = true
        root.onFilesDropped = { [weak self] urls, origin in
            if self?.isInternalDragActive == true {
                self?.didDropInsideSelf = true
            }
            let accepted = ShelfCaptureOverlayController.shared.acceptDirectDrop(urls: urls, from: origin)
            self?.refreshPointerStateAndScheduleInactivity()
            return accepted
        }
        root.onDragStateChanged = { [weak self] targeted in
            guard let self else { return }
            self.isDropTargeted = targeted
            self.lastDropVisualUpdate = 0
            if self.isArmedDropTarget { self.armedDropContainer.setTargeted(targeted) }
            if targeted && self.isCollapsedToPill && !self.isArmedDropTarget {
                self.expandFromCountdownPill(animated: true)
            }
            self.updateDropHighlight(targeted)
            if targeted {
                self.cancelInactivityTimer()
            } else {
                if self.isArmedDropTarget { self.checkArmedCancellation(after: 0.18) }
                self.refreshPointerStateAndScheduleInactivity()
            }
        }
        root.onDragLocationChanged = { [weak self] pt in
            guard let self else { return }
            let now = CACurrentMediaTime()
            let cadence = 1.0 / Double(max(1, self.panel?.screen?.maximumFramesPerSecond ?? 60))
            // Native drag acceptance remains event driven. Only the cosmetic
            // magnet/glint is bounded by the physical display cadence.
            guard now - self.lastDropVisualUpdate >= cadence else { return }
            self.lastDropVisualUpdate = now
            let local = self.glassBackdrop.convert(pt, from: root)
            self.glassBackdrop.updateRimGlint(at: local, accent: true)
            self.updateDropMagnet(at: local)
        }
        root.onHoverChanged = { [weak self] hovering in
            guard let self else { return }
            self.isPointerInsidePanel = hovering
            if hovering {
                self.cancelInactivityTimer()
                // A hover can reverse the same live transition; keep the dwell to permit deliberate pill dragging.
                if self.isCollapsedToPill && !self.isArmedDropTarget {
                    self.cancelHoverExpandTimer()
                    self.hoverExpandTimer = Timer.scheduledTimer(withTimeInterval: 0.22, repeats: false) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.hoverExpandTimer = nil
                            guard self.isPointerInsidePanel, self.isCollapsedToPill else { return }
                            // 鼠标按键按住时（正在拖拽胶囊）不打断拖动
                            guard NSEvent.pressedMouseButtons == 0 else { return }
                            self.expandFromCountdownPill(animated: true)
                        }
                    }
                }
            } else {
                self.cancelHoverExpandTimer()
                self.scheduleInactivityTimerIfNeeded()
            }
        }
        root.onMouseDownWhenCollapsed = { [weak self] in
            self?.cancelHoverExpandTimer()
        }
        root.onClickedWhenCollapsed = { [weak self] in
            self?.cancelHoverExpandTimer()
            self?.expandFromCountdownPill(animated: true)
        }
        p.contentView = root
        self.rootDropView = root
        self.retainedRootView = root

        glassBackdrop.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(glassBackdrop)

        expandedContainer.translatesAutoresizingMaskIntoConstraints = false
        armedDropContainer.translatesAutoresizingMaskIntoConstraints = false
        armedDropContainer.isHidden = true
        armedDropContainer.alphaValue = 0
        collapsedPillContainer.translatesAutoresizingMaskIntoConstraints = false
        collapsedPillContainer.isHidden = true
        collapsedPillContainer.alphaValue = 0

        // Collapsed Countdown-Only Pill Content
        collapsedIconView.translatesAutoresizingMaskIntoConstraints = false
        collapsedTimeLabel.font = RollingNumberLabel.makeRoundedTabularFont(size: 12.5, weight: .semibold)
        collapsedTimeLabel.textColor = .controlAccentColor
        collapsedTimeLabel.alignment = .center
        collapsedTimeLabel.translatesAutoresizingMaskIntoConstraints = false

        collapsedThumbDragView.itemProvider = { FileShelfService.shared.items.first }
        collapsedThumbDragView.onMouseDown = { [weak self] in
            self?.cancelHoverExpandTimer()
            self?.cancelInactivityTimer()
        }
        collapsedThumbDragView.onClick = { [weak self] in
            self?.expandFromCountdownPill(animated: true)
        }
        collapsedThumbDragView.onDragSessionStateChanged = { [weak self] active in
            self?.isInternalDragActive = active
            if active { self?.didDropInsideSelf = false }
            FileShelfService.shared.setDragSessionActive(active)
            if active {
                self?.cancelHoverExpandTimer()
                self?.cancelInactivityTimer()
            } else {
                self?.refreshPointerStateAndScheduleInactivity()
            }
        }
        collapsedThumbDragView.onDragSucceeded = { [weak self] id in
            self?.removeDraggedItemsIfEnabled(ids: [id])
        }
        let collapsedStack = NSStackView(views: [collapsedThumbDragView, collapsedIconView, collapsedTimeLabel])
        collapsedStack.orientation = .horizontal
        collapsedStack.alignment = .centerY
        collapsedStack.spacing = 4
        collapsedStack.setCustomSpacing(7, after: collapsedThumbDragView)
        collapsedStack.translatesAutoresizingMaskIntoConstraints = false
        collapsedPillContainer.addSubview(collapsedStack)

        // Header
        let iconCfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        headerIcon.image = NSImage(systemSymbolName: "tray.full.fill", accessibilityDescription: nil)?.withSymbolConfiguration(iconCfg)
        headerIcon.contentTintColor = .controlAccentColor

        titleLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
        titleLabel.textColor = .labelColor

        countBadge.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        countBadge.textColor = .secondaryLabelColor

        countdownPillButton.target = self
        countdownPillButton.action = #selector(countdownPillClicked(_:))

        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("关闭", "Close"))
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeClicked)

        let hSpacer = NSView()
        hSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let headerRow = NSStackView(views: [headerIcon, titleLabel, countBadge, hSpacer, countdownPillButton, closeButton])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 6
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let topSep = SoftSeparatorView(axis: .horizontal)
        topSep.translatesAutoresizingMaskIntoConstraints = false

        // Table View (Supports Drag-Out + Keyboard Navigation & Shift Multi-Selection)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shelfItem"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 48
        tableView.backgroundColor = .clear
        tableView.allowsMultipleSelection = true
        tableView.setDraggingSourceOperationMask([.copy, .link], forLocal: false)
        tableView.setDraggingSourceOperationMask([.copy], forLocal: true)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.doubleAction = #selector(tableDoubleClicked)
        tableView.target = self
        tableView.onWillFocus = { [weak self] in
            self?.cancelInactivityTimer()
        }
        tableView.onKeyDown = { [weak self] event in
            self?.handleTableKeyDown(event) ?? false
        }
        tableView.menuProvider = { [weak self] row in
            self?.buildContextMenu(forRow: row)
        }

        scrollView.documentView = tableView
        // A bounds notification follows natural scrolling, keyboard scrolling,
        // and programmatic scrolling. A single coalesced pass decides which
        // actual visible cells are still asking for artwork.
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(thumbnailViewportChanged(_:)),
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(thumbnailViewportChanged(_:)),
            name: NSView.frameDidChangeNotification, object: scrollView.contentView
        )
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

        emptySubtitle.stringValue = L("拖住文件轻晃或转圈，或拖到屏幕边缘即可呼出", "Shake or circle while dragging a file, or drag to a screen edge")
        emptySubtitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        emptySubtitle.textColor = LiquidGlassTokens.readableSecondaryText
        emptySubtitle.alignment = .center
        emptySubtitle.preferredMaxLayoutWidth = 236

        let emptyStack = NSStackView(views: [emptyIcon, emptyTitle, emptySubtitle])
        emptyStack.orientation = .vertical
        emptyStack.alignment = .centerX
        emptyStack.spacing = 6
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyZone.addSubview(emptyStack)

        // Quick Drop Actions Strip (AirDrop / Quick ZIP)
        airDropQuickDrop.onDropURLs = { [weak self] urls in
            if self?.isInternalDragActive == true { self?.didDropInsideSelf = true }
            self?.performAirDrop(urls: urls)
        }
        airDropQuickDrop.onClick = { [weak self] in
            guard let self else { return }
            self.performAirDrop(urls: self.selectedOrAllShelfURLs())
        }
        airDropQuickDrop.onDragHoverChanged = { [weak self] hovering in
            if hovering { self?.cancelInactivityTimer() }
        }

        zipQuickDrop.onDropURLs = { [weak self] urls in
            if self?.isInternalDragActive == true { self?.didDropInsideSelf = true }
            self?.performQuickZip(urls: urls)
        }
        zipQuickDrop.onClick = { [weak self] in
            guard let self else { return }
            self.performQuickZip(urls: self.selectedOrAllShelfURLs())
        }
        zipQuickDrop.onDragHoverChanged = { [weak self] hovering in
            if hovering { self?.cancelInactivityTimer() }
        }

        let quickActionRow = NSStackView(views: [airDropQuickDrop, zipQuickDrop])
        quickActionRow.orientation = .horizontal
        quickActionRow.distribution = .fillEqually
        quickActionRow.alignment = .centerY
        quickActionRow.spacing = 6
        quickActionRow.translatesAutoresizingMaskIntoConstraints = false

        // Bottom Bar
        let bottomSep = SoftSeparatorView(axis: .horizontal)
        bottomSep.translatesAutoresizingMaskIntoConstraints = false

        dragAllGrip.itemsProvider = {
            FileShelfService.shared.items
                .filter { FileManager.default.fileExists(atPath: $0.path) }
                .map { (id: $0.id, url: $0.url) }
        }
        dragAllGrip.onDragSessionStateChanged = { [weak self] active in
            self?.isInternalDragActive = active
            if active { self?.didDropInsideSelf = false }
            FileShelfService.shared.setDragSessionActive(active)
            if active {
                self?.cancelInactivityTimer()
            } else {
                self?.refreshPointerStateAndScheduleInactivity()
            }
        }
        dragAllGrip.onDragSucceeded = { [weak self] ids in
            self?.removeDraggedItemsIfEnabled(ids: Set(ids))
        }
        copyAllButton.target = self
        copyAllButton.action = #selector(copyAllClicked)
        clearButton.toolTip = L("只移除未固定条目，保留固定条目和原文件", "Remove unpinned entries only; keep pinned entries and original files")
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
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        content.addSubview(expandedContainer)
        content.addSubview(collapsedPillContainer)
        content.addSubview(armedDropContainer)

        expandedContainer.addSubview(headerRow)
        expandedContainer.addSubview(topSep)
        expandedContainer.addSubview(scrollView)
        expandedContainer.addSubview(emptyZone)
        expandedContainer.addSubview(quickActionRow)
        expandedContainer.addSubview(bottomSep)
        expandedContainer.addSubview(footerRow)

        expandedPinConstraints = [
            expandedContainer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            expandedContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ]
        expandedFrozenWidthConstraint = expandedContainer.widthAnchor.constraint(equalToConstant: initialRect.width)
        expandedFrozenHeightConstraint = expandedContainer.heightAnchor.constraint(equalToConstant: initialRect.height)

        NSLayoutConstraint.activate([
            glassBackdrop.topAnchor.constraint(equalTo: root.topAnchor),
            glassBackdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            glassBackdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            glassBackdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            expandedContainer.topAnchor.constraint(equalTo: content.topAnchor),
            expandedContainer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            expandedPinConstraints[0],
            expandedPinConstraints[1],

            armedDropContainer.topAnchor.constraint(equalTo: content.topAnchor),
            armedDropContainer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            armedDropContainer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            armedDropContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor),

            collapsedPillContainer.topAnchor.constraint(equalTo: content.topAnchor),
            collapsedPillContainer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            collapsedPillContainer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            collapsedPillContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor),

            collapsedStack.centerXAnchor.constraint(equalTo: collapsedPillContainer.centerXAnchor),
            collapsedStack.centerYAnchor.constraint(equalTo: collapsedPillContainer.centerYAnchor),

            headerRow.topAnchor.constraint(equalTo: expandedContainer.topAnchor, constant: 10),
            headerRow.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor, constant: Self.panelGeometry.inset),
            headerRow.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor, constant: -Self.panelGeometry.inset),

            topSep.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 8),
            topSep.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            topSep.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: quickActionRow.topAnchor, constant: -6),

            emptyZone.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            emptyZone.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            emptyZone.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            emptyZone.bottomAnchor.constraint(equalTo: quickActionRow.topAnchor, constant: -6),

            emptyStack.centerXAnchor.constraint(equalTo: emptyZone.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: emptyZone.centerYAnchor),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: emptyZone.leadingAnchor, constant: 16),
            emptyStack.trailingAnchor.constraint(lessThanOrEqualTo: emptyZone.trailingAnchor, constant: -16),

            quickActionRow.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor, constant: Self.panelGeometry.inset),
            quickActionRow.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor, constant: -Self.panelGeometry.inset),
            quickActionRow.bottomAnchor.constraint(equalTo: bottomSep.topAnchor, constant: -7),

            bottomSep.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            bottomSep.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            bottomSep.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -8),
            bottomSep.heightAnchor.constraint(equalToConstant: 1),

            footerRow.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor, constant: Self.panelGeometry.inset),
            footerRow.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor, constant: -Self.panelGeometry.inset),
            footerRow.bottomAnchor.constraint(equalTo: expandedContainer.bottomAnchor, constant: -Self.panelGeometry.inset)
        ])

        self.panel = p
        updateCountdownDisplay()
    }

    private func restoredOrDefaultFrame() -> NSRect {
        if let str = framePreferences?.string(forKey: frameStorageKey) {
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
        let width: CGFloat = 324
        let height: CGFloat = 392
        let x = visible.maxX - width - 22
        let y = visible.maxY - height - 64
        return NSRect(x: round(x), y: round(y), width: width, height: height)
    }

    func windowDidMove(_ notification: Notification) {
        guard !applyingAdaptiveFrame else { return }
        guard !isCollapsedToPill, !isMorphingCollapse, let frame = panel?.frame else { return }
        expandedFrame = frame
        savePanelFrame(frame)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        if !isCollapsedToPill {
            manuallySized = true
            framePreferences?.set(true, forKey: frameStorageKey + ".manualSize")
        }
    }

    func windowDidResize(_ notification: Notification) {
        guard !applyingAdaptiveFrame else { return }
        guard !isCollapsedToPill, !isMorphingCollapse, let frame = panel?.frame else { return }
        expandedFrame = frame
        savePanelFrame(frame)
    }

    func windowDidResignKey(_ notification: Notification) {
        scheduleInactivityTimerIfNeeded()
    }

    private func savePanelFrame(_ frame: NSRect) {
        guard frame.width >= 260 && frame.height >= 200 else { return }
        framePreferences?.set(manuallySized, forKey: frameStorageKey + ".manualSize")
        framePreferences?.set(NSStringFromRect(frame), forKey: frameStorageKey)
    }

    private func updateDropHighlight(_ targeted: Bool) {
        glassBackdrop.setAccentHighlight(targeted)
        if !targeted { dropMagnetLayer.removeFromSuperlayer() }
        guard let layer = glassBackdrop.layer else { return }
        let bounds = layer.bounds
        let targetScale: CGFloat = targeted && !FinderMotion.shouldReduceMotion ? 1.015 : 1.0
        var t = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
        t = CATransform3DScale(t, targetScale, targetScale, 1)
        t = CATransform3DTranslate(t, -bounds.midX, -bounds.midY, 0)

        let fromTransform = layer.presentation()?.transform ?? layer.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = t
        CATransaction.commit()

        guard !FinderMotion.shouldReduceMotion else { return }
        let anim = CABasicAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: fromTransform)
        anim.toValue = NSValue(caTransform3D: t)
        anim.duration = 0.18
        anim.timingFunction = FinderMotion.Timing.easeOut
        layer.add(anim, forKey: "finderx.shelf.dropScale")
    }

    /// An additional subtle proximity halo, not a replacement for the existing rim flow/glint.
    private func updateDropMagnet(at point: NSPoint) {
        guard !FinderMotion.shouldReduceMotion, isDropTargeted, let layer = glassBackdrop.layer else { return }
        let bounds = layer.bounds
        let anchor = CGPoint(x: bounds.midX, y: bounds.maxY - min(96, bounds.height * 0.28))
        let strength = FileObjectMotion.magneticStrength(distance: hypot(point.x - anchor.x, point.y - anchor.y), radius: max(88, bounds.width * 0.55), inner: 8)
        let radius = 10 + 14 * (1 - strength)
        let center = CGPoint(x: point.x + (anchor.x - point.x) * strength * 0.3,
                             y: point.y + (anchor.y - point.y) * strength * 0.3)
        if dropMagnetLayer.superlayer == nil {
            dropMagnetLayer.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.07).cgColor
            dropMagnetLayer.strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.65).cgColor
            dropMagnetLayer.lineWidth = 1
            layer.addSublayer(dropMagnetLayer)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dropMagnetLayer.frame = bounds
        dropMagnetLayer.path = CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
        dropMagnetLayer.opacity = Float(strength * 0.85)
        CATransaction.commit()
    }

    // MARK: - Keyboard Navigation & Multi-Select

    private func handleTableKeyDown(_ event: NSEvent) -> Bool {
        let items = FileShelfService.shared.items
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape: 有内容时直接缩放为倒计时胶囊，空时隐藏
        if event.keyCode == 53 {
            if items.isEmpty {
                hide()
            } else {
                collapseToCountdownPill(animated: true)
            }
            return true
        }

        guard !items.isEmpty else { return false }

        // ⌘A 全选
        if mods.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "a" {
            tableView.selectAll(nil)
            return true
        }

        // ⌘C 复制选中（无选中则复制全部）
        if mods.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c" {
            copySelectedOrAllItems()
            return true
        }

        // Spacebar 复用 Finder X 内置快速预览（FilePreviewController）
        if event.keyCode == 49 && mods.isEmpty {
            toggleQuickPreview()
            return true
        }

        // Delete / ForwardDelete 从暂存架移除选中条目（不删原文件）
        if event.keyCode == 51 || event.keyCode == 117 {
            let selected = tableView.selectedRowIndexes
            guard !selected.isEmpty else { return false }
            let nextRow = selected.first ?? 0
            let idsToRemove = Set(selected.compactMap { items.indices.contains($0) ? items[$0].id : nil })
            FileShelfService.shared.remove(ids: idsToRemove)
            let remaining = FileShelfService.shared.items.count
            if remaining > 0 {
                let targetRow = min(nextRow, remaining - 1)
                tableView.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)
                tableView.scrollRowToVisible(targetRow)
            }
            return true
        }

        // Return / Enter 在 Finder X 中定位选中条目
        if event.keyCode == 36 || event.keyCode == 76 {
            let selected = tableView.selectedRowIndexes
            let targetURLs = selected.compactMap { items.indices.contains($0) ? items[$0].url : nil }
            guard let first = targetURLs.first else { return false }
            if let onRevealInFinderX {
                onRevealInFinderX(first.deletingLastPathComponent(), targetURLs)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting(targetURLs)
            }
            return true
        }

        // ↑ / ↓ 方向键：若当前未选中任何行，则先选中首行或末行；其余交给 NSTableView 原生处理（含 Shift+↑/↓ 连续多选）
        if event.keyCode == 125 || event.keyCode == 126 {
            if tableView.selectedRowIndexes.isEmpty {
                let row = (event.keyCode == 125) ? 0 : (items.count - 1)
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                tableView.scrollRowToVisible(row)
                return true
            }
            return false
        }

        return false
    }

    private func toggleQuickPreview(for explicitItems: [FileShelfItem]? = nil) {
        let allItems = FileShelfService.shared.items
        guard !allItems.isEmpty else { return }
        let targets: [FileShelfItem]
        if let explicitItems, !explicitItems.isEmpty {
            targets = explicitItems
        } else if !tableView.selectedRowIndexes.isEmpty {
            targets = tableView.selectedRowIndexes.compactMap { allItems.indices.contains($0) ? allItems[$0] : nil }
        } else {
            targets = [allItems[0]]
        }
        let urls = targets.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        cancelInactivityTimer()
        NSApp.activate(ignoringOtherApps: true)
        FilePreviewController.shared.toggle(urls, relativeTo: panel)
    }

    private func copySelectedOrAllItems() {
        let items = FileShelfService.shared.items
        guard !items.isEmpty else { return }
        let selected = tableView.selectedRowIndexes
        let urls: [URL]
        if selected.isEmpty {
            urls = items.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        } else {
            urls = selected.compactMap { items.indices.contains($0) ? items[$0].url : nil }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        FileShelfService.shared.markSelfPasteboardWrite()
        DynamicIslandHUD.shared.showStatus(
            symbol: "doc.on.doc.fill",
            title: L("已复制暂存架文件", "Copied Shelf Files"),
            detail: urls.count == 1 ? urls[0].lastPathComponent : L("共 \(urls.count) 项", "\(urls.count) items"),
            accentColor: .systemGreen
        )
    }

    // MARK: - Reload & Countdown State

    @objc private func shelfDidChange() {
        guard isVisible else { return }
        reloadData()
        syncCountdownDisplayClock()
    }

    @objc private func countdownDidTick() {
        guard isVisible else { return }
        updateCountdownDisplay()
        syncCountdownDisplayClock()
    }

    private func stopCountdownDisplayClock() {
        guard let subscription=countdownDisplaySubscription else { return }
        countdownDisplaySubscription=nil
        subscription.service.endCountdownDisplay(subscription.token)
    }

    private func syncCountdownDisplayClock() {
        let service=FileShelfService.shared
        let active=isVisible && !isHidingAnimated
        guard active else { stopCountdownDisplayClock();return }
        if let subscription=countdownDisplaySubscription,subscription.service===service { return }
        stopCountdownDisplayClock()
        countdownDisplaySubscription=(service,service.beginCountdownDisplay())
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        guard notification.affectsSettingsDomain(.shelf, .appearance, .language, .typography) else { return }
        reloadPresentationNeeded = true
        guard isVisible else { return }
        glassBackdrop.applyCurrentSettings()
        applyLocalizedLabels()
        reloadData()
        syncCountdownDisplayClock()
    }

    @objc private func countdownColorsDidChange() {
        guard isVisible else { return }
        updateCountdownDisplay()
    }

    private func applyLocalizedLabels() {
        titleLabel.stringValue = L("文件暂存架", "File Shelf")
        emptyTitle.stringValue = L("拖入任意文件或文件夹", "Drop Files or Folders Here")
        emptySubtitle.stringValue = L("拖住文件轻晃或转圈，或拖到屏幕边缘即可呼出", "Shake or circle while dragging a file, or drag to a screen edge")
    }

    private func adaptiveFrame(_ frame: NSRect) -> NSRect {
        let count = FileShelfService.shared.count
        guard count > 0 else { return frame }
        let height = min(392, max(220, 100 + CGFloat(count) * 50))
        let visible = (NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main)?.visibleFrame
        let lowerBound = (visible?.minY ?? frame.minY) + 8
        return NSRect(x: frame.minX, y: max(lowerBound, frame.maxY - height), width: frame.width, height: height)
    }

    private func adaptExpandedHeight() {
        guard !manuallySized, !isCollapsedToPill, !isMorphingCollapse, !isInternalDragActive,
              let p = panel else { return }
        let destination = adaptiveFrame(p.frame)
        guard destination != p.frame else { return }
        applyingAdaptiveFrame = true
        p.setFrame(destination, display: true)
        expandedFrame = destination
        applyingAdaptiveFrame = false
    }

    private func reloadData() {
        let items = FileShelfService.shared.items
        let previousCount = lastKnownItemCount
        lastKnownItemCount = items.count

        countBadge.stringValue = items.isEmpty ? "" : "(\(items.count))"
        emptyZone.isHidden = !items.isEmpty
        scrollView.isHidden = items.isEmpty
        dragAllGrip.isHidden = items.isEmpty
        copyAllButton.isEnabled = !items.isEmpty
        clearButton.isEnabled = items.contains { !$0.isPinned }
        // show() and a shelf notification can arrive in the same turn.
        // Don't invalidate cell views, selection or scroll anchor twice for
        // the identical snapshot. Changed metadata/pin state and settings
        // still cause an actual reload.
        if reloadPresentationNeeded || renderedItems != items {
            reloadPresentationNeeded = false
            renderedItems = items
            let oldIDs = renderedItemIDs
            let newIDs = items.map(\.id)
            let selection = ShelfSelectionIdentity.restoredRows(selected: tableView.selectedRowIndexes, previous: oldIDs, current: newIDs)
            let topRow = tableView.row(at: scrollView.contentView.bounds.origin)
            let anchorID = oldIDs.indices.contains(topRow) ? oldIDs[topRow] : nil
            let anchorOffset = topRow >= 0 ? scrollView.contentView.bounds.minY - tableView.rect(ofRow: topRow).minY : 0
            renderedItemIDs = newIDs
            tableView.reloadData()
            tableView.selectRowIndexes(selection, byExtendingSelection: false)
            if let anchorID, let row = newIDs.firstIndex(of: anchorID) {
                let clip = scrollView.contentView
                let bounds = NSRect(x: clip.bounds.minX, y: tableView.rect(ofRow: row).minY + anchorOffset,
                                    width: clip.bounds.width, height: clip.bounds.height)
                clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
                scrollView.reflectScrolledClipView(clip)
            }
        }
        updateCollapsedThumbnail()
        updateCountdownDisplay()
        adaptExpandedHeight()
        scheduleThumbnailRefresh()

        // 当暂存架清空（手动清空、移除最后一项或到期自动清空）时自动隐藏，不长期空置占屏
        if items.isEmpty && isVisible && !isDropTargeted {
            if previousCount > 0 {
                hide()
            } else {
                scheduleInactivityTimerIfNeeded()
            }
        }
    }

    private func updateCountdownDisplay() {
        guard !isArmedDropTarget else { return }
        let service = FileShelfService.shared
        let ttl = service.configuredTTLSeconds
        let symCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        let collapsedSymCfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)

        let symbolName: String
        let text: String
        let tone: FileShelfCountdownTone

        if ttl == 0 {
            symbolName = "infinity"
            text = L("长期", "Keep")
            tone = FileShelfCountdownState.keeping.tone
            countdownPillButton.visualState = .never
            countdownPillButton.toolTip = L("当前为永不自动清理 · 点击配置暂存生命周期", "Auto-clear disabled · Click to configure shelf lifecycle")
        } else if service.count > 0 && !service.hasUnpinnedItems {
            symbolName = "pin.fill"
            text = L("已固定", "Pinned")
            tone = FileShelfCountdownState.pinned.tone
            countdownPillButton.visualState = .never
            countdownPillButton.toolTip = L("全部条目已固定，不会自动清理", "All items are pinned and exempt from auto-clear")
        } else if service.isCountdownPaused {
            symbolName = "pause.fill"
            if let remaining = service.remainingSecondsForNextExpiration() {
                text = formatDuration(remaining)
            } else {
                text = L("已暂停", "Paused")
            }
            tone = FileShelfCountdownState.paused(nil).tone
            countdownPillButton.visualState = .paused
            countdownPillButton.toolTip = L("暂存生命周期倒计时已暂停 · 点击恢复或修改时长", "Shelf auto-clear countdown paused · Click to resume or configure")
        } else if let remaining = service.remainingSecondsForNextExpiration() {
            symbolName = "timer"
            text = formatDuration(remaining)
            tone = FileShelfCountdownState.running(remaining).tone
            countdownPillButton.visualState = .counting(urgent: tone == .warning)
            countdownPillButton.toolTip = L("距离最早未固定条目自动清空剩余 \(text)（仅清空暂存架，不删原文件）· 点击暂停或修改时长", "Next unpinned item clears from shelf in \(text) (original files untouched) · Click to pause or configure")
        } else {
            symbolName = "timer"
            text = shortTTLBadge(ttl)
            tone = .neutral
            countdownPillButton.visualState = .idle
            countdownPillButton.toolTip = L("未固定条目将在 \(text) 后自动清空（不删原文件）· 点击配置时长或暂停", "Unpinned items auto-clear after \(text) (original files untouched) · Click to configure or pause")
        }

        if lastCountdownSymbol != symbolName {
            lastCountdownSymbol = symbolName
            countdownPillButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(symCfg)
            collapsedIconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(collapsedSymCfg)
        }
        if lastCountdownText != text {
            lastCountdownText = text
            countdownPillButton.title = text
            countdownPillButton.invalidateIntrinsicContentSize()
        }
        let tint = ShelfCountdownPalette.collapsedInk(for:tone)
        collapsedIconView.contentTintColor = tint
        collapsedTimeLabel.textColor = tint
        let collapsedDisplayText = "\(service.count) · \(text)"
        collapsedTimeLabel.setText(collapsedDisplayText, animated: isCollapsedToPill && !isMorphingCollapse, direction: .auto)

        // 折叠胶囊文案变宽（如 1:00:00 / 已暂停）或缩略图显隐时同步更新胶囊尺寸
        if isCollapsedToPill, !isMorphingCollapse, let p = panel, p.isVisible {
            let targetSize = collapsedPillTargetSize()
            if abs(targetSize.width - p.frame.width) > 1.5 || abs(targetSize.height - p.frame.height) > 1.5 {
                let screen = NSScreen.screens.first(where: { $0.frame.intersects(p.frame) })
                    ?? NSScreen.main
                    ?? NSScreen.screens.first
                let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
                let anchorRight = p.frame.midX >= visible.midX
                let rawX = anchorRight ? (p.frame.maxX - targetSize.width) : p.frame.minX
                let x = min(max(rawX, visible.minX + 8), visible.maxX - targetSize.width - 8)
                p.setFrame(NSRect(x: round(x), y: p.frame.origin.y, width: targetSize.width, height: targetSize.height), display: true)
            }
        }
    }

    private func updateCollapsedThumbnail() {
        guard let topItem = FileShelfService.shared.items.first else {
            collapsedThumbDragView.isHidden = true
            collapsedThumbDragView.clearPreview()
            collapsedThumbItemKey = nil
            collapsedThumbnailAttempted = false
            collapsedThumbRequestID &+= 1
            return
        }
        collapsedThumbDragView.isHidden = false
        // Missing metadata must not compare equal to the empty shelf sentinel.
        let itemKey = topItem.cachedPreviewIdentity?.cacheKey
        if let itemKey, collapsedThumbItemKey == itemKey {
            // The expanded top row may have filled the shared cache while
            // the compact badge was hidden. Pick it up before morphing.
            if !collapsedThumbnailAttempted, Self.isPreviewImage(topItem),
               let thumb = Self.cachedThumbnail(for: topItem) {
                collapsedThumbnailAttempted = true
                collapsedThumbDragView.setPreviewImage(thumb, isThumbnail: true, fileName: topItem.fileName)
            }
            return
        }
        collapsedThumbItemKey = itemKey
        collapsedThumbRequestID &+= 1
        collapsedThumbnailAttempted = false

        let imageItem = Self.isPreviewImage(topItem)
        if imageItem, let thumb = Self.cachedThumbnail(for: topItem) {
            collapsedThumbnailAttempted = true
            collapsedThumbDragView.setPreviewImage(thumb, isThumbnail: true, fileName: topItem.fileName)
        } else {
            // An image placeholder is the same cheap shared type icon for all
            // files, not a synchronous per-path IconServices thumbnail lookup.
            let fallbackIcon = imageItem ? Self.imagePlaceholder() : Self.cachedIcon(for: topItem)
            collapsedThumbDragView.setPreviewImage(fallbackIcon, isThumbnail: false, fileName: topItem.fileName)
        }
        scheduleThumbnailRefresh()
    }

    private func formatDuration(_ seconds: Int) -> String {
        FileShelfCountdownState.duration(seconds)
    }

    private func shortTTLBadge(_ seconds: Int) -> String {
        if seconds >= 3600 { return "\(seconds / 3600)h" }
        return "\(max(1, seconds / 60))m"
    }

    @objc private func countdownPillClicked(_ sender: NSButton) {
        cancelInactivityTimer()
        let service = FileShelfService.shared
        var menuItems: [GlassMorphMenuItem] = []

        let unpinnedCount = service.items.filter { !$0.isPinned }.count
        let unpinnedHint: String? = unpinnedCount > 0
            ? L("\(unpinnedCount) 项", unpinnedCount == 1 ? "1 item" : "\(unpinnedCount) items")
            : nil
        let pauseTitle = service.isCountdownPaused
            ? L("恢复倒计时", "Resume Countdown")
            : L("暂停倒计时", "Pause Countdown")
        menuItems.append(.action(
            title: pauseTitle,
            symbol: service.isCountdownPaused ? "play.fill" : "pause.fill",
            tint: service.isCountdownPaused ? .systemGreen : .systemOrange,
            isEnabled: service.configuredTTLSeconds > 0,
            trailingHint: unpinnedHint
        ) {
            FileShelfService.shared.toggleCountdownPause()
            let paused = FileShelfService.shared.isCountdownPaused
            DynamicIslandHUD.shared.showStatus(
                symbol: paused ? "pause.circle.fill" : "play.circle.fill",
                title: paused ? L("暂存倒计时已暂停", "Shelf Countdown Paused") : L("暂存倒计时已恢复", "Shelf Countdown Resumed"),
                accentColor: paused ? .systemOrange : .controlAccentColor
            )
        })

        menuItems.append(.action(
            title: L("重置当前倒计时", "Reset Countdown"),
            symbol: "arrow.counterclockwise",
            isEnabled: service.configuredTTLSeconds > 0 && service.hasUnpinnedItems,
            trailingHint: unpinnedHint.flatMap { _ -> String? in
                let ttl = service.configuredTTLSeconds
                let duration: String
                if ttl >= 3600 && ttl % 3600 == 0 { duration = L("\(ttl / 3600) 小时", "\(ttl / 3600)h") }
                else if ttl >= 60 && ttl % 60 == 0 { duration = L("\(ttl / 60) 分钟", "\(ttl / 60)m") }
                else { duration = L("\(ttl) 秒", "\(ttl)s") }
                return "→ " + duration
            }
        ) {
            FileShelfService.shared.resetAllUnpinnedTimers()
            DynamicIslandHUD.shared.showStatus(
                symbol: "timer",
                title: L("已重置暂存倒计时", "Shelf Countdown Reset"),
                accentColor: .controlAccentColor
            )
        })

        let autoRemoveEnabled = AppSettings.shared.fileShelfRemoveAfterDragOut
        menuItems.append(.action(
            title: L("拖出后自动移除条目", "Auto-Remove After Drag-Out"),
            symbol: "arrow.up.right.square",
            isSelected: autoRemoveEnabled
        ) {
            let next = !AppSettings.shared.fileShelfRemoveAfterDragOut
            AppSettings.shared.fileShelfRemoveAfterDragOut = next
            DynamicIslandHUD.shared.showStatus(
                symbol: "arrow.up.right.square",
                title: L("拖出后自动移除", "Auto-Remove After Drag"),
                detail: next ? L("已开启", "On") : L("已关闭", "Off"),
                accentColor: next ? .controlAccentColor : .secondaryLabelColor
            )
        })

        menuItems.append(.separator())
        menuItems.append(.sectionHeader(L("生命周期 · 仅清空暂存架，不删原文件", "Auto-Clear TTL · Original Files Untouched")))

        let currentTTL = AppSettings.shared.fileShelfTTLSeconds
        for opt in AppSettings.fileShelfTTLOptions {
            let label = L(opt.zh, opt.en)
            menuItems.append(.action(
                title: label,
                symbol: opt.seconds == 0 ? "infinity" : "clock",
                isSelected: opt.seconds == currentTTL
            ) {
                AppSettings.shared.fileShelfTTLSeconds = opt.seconds
                DynamicIslandHUD.shared.showStatus(
                    symbol: opt.seconds == 0 ? "infinity" : "timer",
                    title: L("暂存生命周期", "Shelf Lifecycle"),
                    detail: label,
                    accentColor: .controlAccentColor
                )
            })
        }

        GlassMorphMenu.present(items: menuItems, from: sender, preferredWidth: 248, alignment: .trailing) { [weak self] in
            self?.refreshPointerStateAndScheduleInactivity()
        }
    }


    private static func cachedIcon(for item: FileShelfItem) -> NSImage {
        let key = item.cachedPreviewIdentity?.cacheKey ?? "uncached:\(item.path)|\(UUID().uuidString)"
        return FileIconCache.shared.icon(forKey: "shelf:\(key)", pointSize: 30) {
            NSWorkspace.shared.icon(forFile: item.path)
        }
    }

    private static func isImagePath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return imageExtensions.contains(ext)
    }

    private static func isPreviewImage(_ item: FileShelfItem) -> Bool {
        !item.isDirectory && isImagePath(item.path)
    }

    private static func imagePlaceholder() -> NSImage {
        FileIconCache.shared.icon(for: .image, pointSize: 30)
    }

    private static func cachedThumbnail(for item: FileShelfItem) -> NSImage? {
        guard let key = item.cachedPreviewIdentity?.cacheKey else { return nil }
        return thumbnailCache.object(forKey: key as NSString)
    }

    @objc private func thumbnailViewportChanged(_ notification: Notification) {
        scheduleThumbnailRefresh()
    }

    private func suspendThumbnailDemandForMorph() {
        thumbnailDemand.removeAll()
        // Only cancel work that hasn't begun decoding. The bounded in-flight
        // jobs still validate identity and warm the cache for the final view.
        for key in Array(thumbnailJobs.keys) {
            guard let job = thumbnailJobs[key], !job.operation.isExecuting else { continue }
            job.operation.cancel()
            thumbnailJobs.removeValue(forKey: key)
        }
    }

    /// Coalesce the clip-view notifications (up to 120Hz) into one latest
    /// viewport, no more than 60 times a second. Cells are read only after
    /// mounting; a settled morph explicitly requests a new reconciliation.
    private func scheduleThumbnailRefresh() {
        guard !isMorphingCollapse, !thumbnailRefreshScheduled else { return }
        thumbnailRefreshScheduled = true
        let generation = thumbnailGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0/60.0) { [weak self] in
            guard let self, self.thumbnailGeneration == generation else { return }
            self.thumbnailRefreshScheduled = false
            self.reconcileThumbnailDemand()
        }
    }

    private func reconcileThumbnailDemand() {
        guard !isMorphingCollapse else { return }
        var demand: [String: ThumbnailDemand] = [:]
        let items = FileShelfService.shared.items

        if isVisible && !isHidingAnimated && !isArmedDropTarget {
            if isCollapsedToPill {
                if let item = items.first, Self.isPreviewImage(item), !collapsedThumbnailAttempted {
                    let reqID = collapsedThumbRequestID
                    let key = item.cachedPreviewIdentity?.cacheKey ?? "compact:\(reqID)"
                    demand[key] = ThumbnailDemand(item: item) { [weak self] image in
                        guard let self, self.collapsedThumbRequestID == reqID,
                              self.isVisible, !self.isHidingAnimated, !self.isArmedDropTarget,
                              self.isCollapsedToPill,
                              FileShelfService.shared.items.first?.id == item.id,
                              FileShelfService.shared.items.first?.cachedPreviewIdentity == item.cachedPreviewIdentity else { return }
                        self.collapsedThumbnailAttempted = true
                        if let image {
                            self.collapsedThumbDragView.setPreviewImage(image, isThumbnail: true, fileName: item.fileName)
                        }
                    }
                }
            } else {
                let visible = tableView.rows(in: tableView.visibleRect)
                if visible.location != NSNotFound, visible.location < items.count, visible.length > 0 {
                    let end = min(items.count, visible.location + visible.length)
                    for row in visible.location..<end {
                        let item = items[row]
                        guard let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ShelfItemCellView,
                              cell.representedPath == item.path, cell.previewIdentity == item.cachedPreviewIdentity,
                              Self.isPreviewImage(item), !cell.previewAttempted else { continue }
                        let requestID = cell.previewRequestID
                        let key = item.cachedPreviewIdentity?.cacheKey ?? "uncached:\(requestID)"
                        demand[key] = ThumbnailDemand(item: item) { [weak self, weak cell] image in
                            guard let self, self.isVisible, !self.isCollapsedToPill, !self.isHidingAnimated,
                                  let cell, cell.previewRequestID == requestID,
                                  !cell.visibleRect.isEmpty else { return }
                            let current = FileShelfService.shared.items
                            let index = self.tableView.row(for: cell)
                            guard current.indices.contains(index), current[index].id == item.id,
                                  current[index].cachedPreviewIdentity == item.cachedPreviewIdentity else { return }
                            cell.previewAttempted = true
                            if let image {
                                cell.iconView.image = image
                                cell.setImageStyle(true)
                            }
                        }
                    }
                }
            }
        }
        thumbnailDemand = demand
        // Drop obsolete queued requests, allowing the two running ImageIO
        // calls to finish/cache their validated results. A rapid return to
        // those same rows can reuse their in-flight request.
        for key in Array(thumbnailJobs.keys) where demand[key] == nil {
            guard let job = thumbnailJobs[key], !job.operation.isExecuting else { continue }
            job.operation.cancel()
            thumbnailJobs.removeValue(forKey: key)
        }
        for (key, entry) in demand {
            if let cached = Self.cachedThumbnail(for: entry.item) {
                entry.apply(cached)
            } else if thumbnailJobs[key] == nil {
                startThumbnailJob(for: entry.item, key: key)
            }
        }
    }

    private func startThumbnailJob(for item: FileShelfItem, key: String) {
        let identity = item.cachedPreviewIdentity
        let path = item.path
        let token = UUID()
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let cg: CGImage? = DebugLog.withWorkScope("ShelfThumbnail") {
                autoreleasepool {
                    // Verify identity before/after decode so a same-path replacement
                    // never enters the old key. Never use path only as a stable key.
                    if let identity, ShelfPreviewIdentity.read(path) != identity { return nil }
                    let decoded = ShelfThumbnailRaster.decode(url: URL(fileURLWithPath: path))
                    if let identity, ShelfPreviewIdentity.read(path) != identity { return nil }
                    return decoded
                }
            }
            guard !operation.isCancelled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.thumbnailJobs[key]?.token == token else { return }
                self.thumbnailJobs.removeValue(forKey: key)
                let thumb = cg.map(ShelfThumbnailRaster.pointImage)
                if let thumb, let cg, let identity {
                    Self.thumbnailCache.setObject(thumb, forKey: identity.cacheKey as NSString, cost: cg.bytesPerRow * cg.height)
                }
                // Only the latest viewport's consumers can receive work;
                // disappearing/reused cells and stale job tokens are ignored.
                self.thumbnailDemand[key]?.apply(thumb)
                self.scheduleThumbnailRefresh()
            }
        }
        thumbnailJobs[key] = ThumbnailJob(token: token, operation: operation)
        thumbnailQueue.addOperation(operation)
    }

    // MARK: - Actions

    @objc private func closeClicked() {
        hide()
    }

    @objc private func copyAllClicked() {
        copySelectedOrAllItems()
    }

    @objc private func clearClicked() {
        FileShelfService.shared.clearUnpinned()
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
        let selectedIndexes = tableView.selectedRowIndexes.contains(row)
            ? tableView.selectedRowIndexes
            : IndexSet(integer: row)
        let targetItems = selectedIndexes.compactMap { items.indices.contains($0) ? items[$0] : nil }
        guard let primaryItem = targetItems.first else { return nil }
        let isMulti = targetItems.count > 1

        let menu = NSMenu()
        menu.autoenablesItems = false

        let previewItem = NSMenuItem(
            title: L("快速预览 (空格)", "Quick Preview (Space)"),
            action: #selector(ctxPreview(_:)),
            keyEquivalent: ""
        )
        previewItem.target = self
        previewItem.representedObject = targetItems
        menu.addItem(previewItem)
        menu.addItem(.separator())

        let reveal = NSMenuItem(
            title: isMulti ? L("在 Finder X 中定位（\(targetItems.count) 项）", "Reveal in Finder X (\(targetItems.count))") : L("在 Finder X 中定位", "Reveal in Finder X"),
            action: #selector(ctxReveal(_:)),
            keyEquivalent: ""
        )
        reveal.target = self
        reveal.representedObject = targetItems
        menu.addItem(reveal)

        let openItem = NSMenuItem(title: L("打开", "Open"), action: #selector(ctxOpen(_:)), keyEquivalent: "")
        openItem.target = self
        openItem.representedObject = targetItems
        menu.addItem(openItem)

        menu.addItem(.separator())

        let copyFile = NSMenuItem(
            title: isMulti ? L("复制选中的 \(targetItems.count) 项文件", "Copy \(targetItems.count) Files") : L("复制文件", "Copy File"),
            action: #selector(ctxCopyFile(_:)),
            keyEquivalent: ""
        )
        copyFile.target = self
        copyFile.representedObject = targetItems
        menu.addItem(copyFile)

        let copyPath = NSMenuItem(title: L("复制路径", "Copy Path"), action: #selector(ctxCopyPath(_:)), keyEquivalent: "")
        copyPath.target = self
        copyPath.representedObject = targetItems
        menu.addItem(copyPath)

        menu.addItem(.separator())

        let pin = NSMenuItem(
            title: primaryItem.isPinned ? L("取消固定", "Unpin") : L("固定（不参与自动清理）", "Pin (Exempt from Auto-Clear)"),
            action: #selector(ctxTogglePin(_:)),
            keyEquivalent: ""
        )
        pin.target = self
        pin.representedObject = targetItems
        menu.addItem(pin)

        let remove = NSMenuItem(
            title: isMulti ? L("从暂存架移除（\(targetItems.count) 项）", "Remove \(targetItems.count) from Shelf") : L("从暂存架移除", "Remove from Shelf"),
            action: #selector(ctxRemove(_:)),
            keyEquivalent: ""
        )
        remove.target = self
        remove.representedObject = targetItems
        menu.addItem(remove)

        return menu
    }

    @objc private func ctxPreview(_ sender: NSMenuItem) {
        guard let targetItems = sender.representedObject as? [FileShelfItem], !targetItems.isEmpty else { return }
        toggleQuickPreview(for: targetItems)
    }

    @objc private func ctxReveal(_ sender: NSMenuItem) {
        guard let targetItems = sender.representedObject as? [FileShelfItem], let first = targetItems.first else { return }
        let urls = targetItems.map(\.url)
        if let onRevealInFinderX {
            onRevealInFinderX(first.url.deletingLastPathComponent(), urls)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    @objc private func ctxOpen(_ sender: NSMenuItem) {
        guard let targetItems = sender.representedObject as? [FileShelfItem] else { return }
        for item in targetItems {
            NSWorkspace.shared.open(item.url)
        }
    }

    @objc private func ctxCopyFile(_ sender: NSMenuItem) {
        guard let targetItems = sender.representedObject as? [FileShelfItem], !targetItems.isEmpty else { return }
        let urls = targetItems.map(\.url)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        FileShelfService.shared.markSelfPasteboardWrite()
        DynamicIslandHUD.shared.showStatus(
            symbol: "doc.on.doc.fill",
            title: L("已复制文件", "Copied Files"),
            detail: urls.count == 1 ? targetItems[0].fileName : L("共 \(urls.count) 项", "\(urls.count) items"),
            accentColor: .systemGreen
        )
    }

    @objc private func ctxCopyPath(_ sender: NSMenuItem) {
        guard let targetItems = sender.representedObject as? [FileShelfItem], !targetItems.isEmpty else { return }
        FileOperations.copyPathsToPasteboard(targetItems.map(\.url), namesOnly: false)
        DynamicIslandHUD.shared.showStatus(
            symbol: "link",
            title: L("已复制路径", "Copied Path"),
            detail: targetItems.count == 1 ? targetItems[0].fileName : L("共 \(targetItems.count) 项", "\(targetItems.count) items"),
            accentColor: .systemGreen
        )
    }

    @objc private func ctxTogglePin(_ sender: NSMenuItem) {
        guard let targetItems = sender.representedObject as? [FileShelfItem] else { return }
        for item in targetItems {
            FileShelfService.shared.togglePin(id: item.id)
        }
    }

    @objc private func ctxRemove(_ sender: NSMenuItem) {
        guard let targetItems = sender.representedObject as? [FileShelfItem] else { return }
        FileShelfService.shared.remove(ids: Set(targetItems.map(\.id)))
    }

    // MARK: - NSTableViewDataSource & Delegate (including Drag-Out)

    func numberOfRows(in tableView: NSTableView) -> Int {
        FileShelfService.shared.items.count
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let count = tableView.selectedRowIndexes.count
        let visible = tableView.rows(in: tableView.visibleRect)
        if visible.location != NSNotFound {
            for row in visible.location..<(visible.location + visible.length) {
                (tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ShelfItemCellView)?
                    .setSelected(tableView.selectedRowIndexes.contains(row))
            }
        }
        copyAllButton.toolTip = count > 0 ? L("仅复制选中项", "Copy selected files only") : L("复制暂存架全部文件", "Copy all shelf files")
        copyAllButton.title = count > 0
            ? L("复制 \(count) 项", "Copy \(count)")
            : L("复制全部", "Copy All")
        if count > 0 && panel?.isKeyWindow == true {
            cancelInactivityTimer()
        } else {
            scheduleInactivityTimerIfNeeded()
        }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let items = FileShelfService.shared.items
        guard items.indices.contains(row) else { return nil }
        // Unavailable volumes retain their shelf records, but don't advertise
        // a missing file as an actionable drag payload.
        guard FileManager.default.fileExists(atPath: items[row].path) else { return nil }
        return items[row].url as NSURL
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        FileObjectMotion.configureDrag(session, count: rowIndexes.count)
        let items = FileShelfService.shared.items
        activeTableDraggedIDs = Set(rowIndexes.compactMap { items.indices.contains($0) ? items[$0].id : nil })
        didDropInsideSelf = false
        isInternalDragActive = true
        FileShelfService.shared.setDragSessionActive(true)
        cancelInactivityTimer()
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let draggedIDs = activeTableDraggedIDs
        activeTableDraggedIDs.removeAll()
        isInternalDragActive = false
        FileShelfService.shared.setDragSessionActive(false)
        if operation != [], !draggedIDs.isEmpty {
            removeDraggedItemsIfEnabled(ids: draggedIDs)
        }
        refreshPointerStateAndScheduleInactivity()
    }

    // MARK: - Quick Drop Actions (AirDrop / Quick ZIP) & Auto-Remove After Drag-Out

    private func selectedOrAllShelfURLs() -> [URL] {
        let items = FileShelfService.shared.items
        let selectedRows = tableView.selectedRowIndexes
        let chosen: [FileShelfItem]
        if !selectedRows.isEmpty {
            chosen = selectedRows.compactMap { items.indices.contains($0) ? items[$0] : nil }
        } else {
            chosen = items
        }
        return chosen.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func removeDraggedItemsIfEnabled(ids: Set<UUID>) {
        let droppedInsideSelf = didDropInsideSelf
        didDropInsideSelf = false
        guard !droppedInsideSelf, AppSettings.shared.fileShelfRemoveAfterDragOut, !ids.isEmpty else { return }
        let validIDs = Set(FileShelfService.shared.items.map(\.id)).intersection(ids)
        guard !validIDs.isEmpty else { return }
        FileShelfService.shared.remove(ids: validIDs)
    }

    private func performAirDrop(urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else {
            DynamicIslandHUD.shared.showStatus(
                symbol: "paperplane",
                title: L("请先拖入或选择文件", "Drop or Select Files First"),
                accentColor: .secondaryLabelColor
            )
            return
        }
        AirDropCoordinator.shared.send(existing, from: panel)
    }

    private func cancelQuickZip(id: String) {
        activeQuickZipTasks[id]?.cancel()
    }

    private func performQuickZip(urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else {
            DynamicIslandHUD.shared.showStatus(
                symbol: "doc.zipper",
                title: L("请先拖入或选择文件", "Drop or Select Files First"),
                accentColor: .secondaryLabelColor
            )
            return
        }

        let preferredDir = existing[0].deletingLastPathComponent()
        let directory: URL
        if FileManager.default.isWritableFile(atPath: preferredDir.path) {
            directory = preferredDir
        } else {
            directory = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first ?? preferredDir
        }

        let baseName: String
        if existing.count == 1 {
            let raw = existing[0].deletingPathExtension().lastPathComponent
            baseName = raw.isEmpty ? existing[0].lastPathComponent : raw
        } else {
            baseName = L("暂存归档", "Shelf Archive")
        }

        let settings = ArchiveSettings(
            format: .zip,
            level: .balanced,
            flags: [ArchiveFlags(.omitOriginalExtension)]
        )
        let request = ArchiveRequest(
            action: .compress,
            sources: existing,
            directory: directory,
            settings: settings,
            archiveName: baseName
        )

        let opID = "shelf-quick-zip-\(UUID().uuidString)"
        let itemSummary = existing.count == 1
            ? existing[0].lastPathComponent
            : L("\(existing.count) 项", "\(existing.count) items")
        let cancelAction: () -> Void = { [weak self] in
            self?.cancelQuickZip(id: opID)
        }
        DynamicIslandHUD.shared.showProgress(
            id: opID,
            symbol: "doc.zipper",
            title: L("正在打包 ZIP", "Compressing ZIP"),
            detail: itemSummary,
            fraction: nil,
            accentColor: .systemOrange,
            onOpenDetails: { [weak self] in self?.show() },
            onCancel: cancelAction
        )

        let progress = FileOperations.runArchive(request, onActivity: { [weak self] activity in
            guard self?.activeQuickZipTasks[opID] != nil else { return }
            let bytesText = activity.bytesWritten.map {
                ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
            } ?? itemSummary
            DynamicIslandHUD.shared.showProgress(
                id: opID,
                symbol: "doc.zipper",
                title: L("正在打包 ZIP", "Compressing ZIP"),
                detail: bytesText,
                fraction: nil,
                accentColor: .systemOrange,
                onOpenDetails: { [weak self] in self?.show() },
                onCancel: cancelAction
            )
        }, completion: { [weak self] result in
            self?.activeQuickZipTasks.removeValue(forKey: opID)
            switch result {
            case .success(let created):
                if !created.isEmpty {
                    FileShelfService.shared.add(urls: created)
                }
                let zipName = created.first?.lastPathComponent ?? "\(baseName).zip"
                if !created.isEmpty {
                    DynamicIslandHUD.shared.finishProgress(
                        id: opID,
                        symbol: "checkmark.circle.fill",
                        title: L("已打包并加入暂存架", "Zipped & Added to Shelf"),
                        detail: zipName,
                        accentColor: .systemGreen,
                        duration: 0.4
                    )
                    HUDFileResultPresenter.showArchive(extract: false, results: created)
                } else {
                    DynamicIslandHUD.shared.finishProgress(
                        id: opID,
                        symbol: "checkmark.circle.fill",
                        title: L("已打包并加入暂存架", "Zipped & Added to Shelf"),
                        detail: zipName,
                        accentColor: .systemGreen
                    )
                }
            case .failure(let error):
                let nsError = error as NSError
                let isCancelled = (nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError)
                    || error is CancellationError
                DynamicIslandHUD.shared.finishProgress(
                    id: opID,
                    symbol: isCancelled ? "xmark.circle" : "exclamationmark.triangle.fill",
                    title: isCancelled ? L("已取消打包", "Compression Cancelled") : L("打包失败", "Compression Failed"),
                    detail: isCancelled ? nil : error.localizedDescription,
                    accentColor: isCancelled ? .secondaryLabelColor : .systemRed
                )
            }
        })
        activeQuickZipTasks[opID] = progress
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

        let samePreviewIdentity = item.cachedPreviewIdentity != nil
            && cell.representedPath == item.path && cell.previewIdentity == item.cachedPreviewIdentity
        if !samePreviewIdentity {
            cell.representedPath = item.path
            cell.previewIdentity = item.cachedPreviewIdentity
            cell.previewRequestID = UUID()
            cell.previewAttempted = false
        }
        if Self.isPreviewImage(item) {
            if samePreviewIdentity && cell.iconView.isThumbnail {
                // Keep stable artwork across pin changes/reloads; avoid
                // fallback flicker and a redundant layout cycle.
            } else if let thumb = Self.cachedThumbnail(for: item) {
                cell.iconView.image = thumb
                cell.setImageStyle(true)
                cell.previewAttempted = true
            } else {
                cell.setImageStyle(false)
                cell.iconView.image = Self.imagePlaceholder()
            }
            scheduleThumbnailRefresh()
        } else {
            cell.setImageStyle(false)
            if !samePreviewIdentity || cell.iconView.image == nil {
                cell.iconView.image = Self.cachedIcon(for: item)
            }
        }

        cell.nameLabel.stringValue = item.fileName
        let managed = ShelfAutoCaptureService.isManagedCapture(item.url)
        let origin = managed ? L("剪贴板副本", "Clipboard Copy") : item.parentDisplayName
        cell.metaLabel.stringValue = "\(origin) · \(item.fileSizeText)"
        cell.pinButton.image = NSImage(
            systemSymbolName: item.isPinned ? "pin.fill" : "pin",
            accessibilityDescription: L("固定", "Pin")
        )
        cell.pinButton.contentTintColor = item.isPinned ? .controlAccentColor : .tertiaryLabelColor
        cell.setPresentation(pinned: item.isPinned, selected: tableView.selectedRowIndexes.contains(row))
        let explanation = managed
            ? L("Finder X 保存的剪贴板图像副本；不再被暂存架引用且超过 24 小时后，可在下次启动自动清理。原始文件不受影响。", "Finder X clipboard image copy. Once unreferenced and older than 24 hours, it may be cleaned at next launch. Original files are untouched.")
            : ""
        cell.toolTip = [cell.nameLabel.stringValue,cell.metaLabel.stringValue,item.path,explanation].filter{!$0.isEmpty}.joined(separator:"\n")
        return cell
    }
}

@MainActor
final class ShelfItemCellView: NSTableCellView {
    var representedPath: String = ""
    var previewRequestID = UUID()
    var previewIdentity: ShelfPreviewIdentity?
    var previewAttempted = false

    let iconView = ShelfPreviewImageView()
    let nameLabel = NSTextField(labelWithString: "")
    let metaLabel = NSTextField(labelWithString: "")
    let pinButton = NSButton()
    let removeButton = NSButton()
    private var actionTracking: NSTrackingArea?
    private var pointerInside = false
    private var selectionActive = false
    private var pinned = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: ShelfPreviewImageView.rowSize.width).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: ShelfPreviewImageView.rowSize.height).isActive = true

        nameLabel.font = .systemFont(ofSize: 12, weight: .medium)
        nameLabel.textColor = .labelColor
        SettingsUI.configureTruncatingLabel(nameLabel, mode: .byTruncatingMiddle)

        metaLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        metaLabel.textColor = .secondaryLabelColor
        SettingsUI.configureTruncatingLabel(metaLabel)

        let textStack = NSStackView(views: [nameLabel, metaLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let btnCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        pinButton.bezelStyle = .inline
        pinButton.isBordered = false
        pinButton.symbolConfiguration = btnCfg
        pinButton.toolTip = L("固定/取消固定（固定后不受自动清理影响）", "Pin / Unpin (Pinned items are exempt from auto-clear)")
        pinButton.translatesAutoresizingMaskIntoConstraints = false
        pinButton.widthAnchor.constraint(equalToConstant: 20).isActive = true
        pinButton.heightAnchor.constraint(equalToConstant: 20).isActive = true

        removeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("移除", "Remove"))?.withSymbolConfiguration(btnCfg)
        removeButton.bezelStyle = .inline
        removeButton.isBordered = false
        removeButton.contentTintColor = .tertiaryLabelColor
        removeButton.toolTip = L("从暂存架移除（不删除原文件）", "Remove from Shelf (Original file untouched)")
        removeButton.translatesAutoresizingMaskIntoConstraints = false
        removeButton.widthAnchor.constraint(equalToConstant: 20).isActive = true
        removeButton.heightAnchor.constraint(equalToConstant: 20).isActive = true

        func actionSlot(_ button: NSButton) -> NSView {
            let slot = NSView()
            slot.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(button)
            NSLayoutConstraint.activate([
                slot.widthAnchor.constraint(equalToConstant: 20),
                slot.heightAnchor.constraint(equalToConstant: 20),
                button.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                button.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
            ])
            return slot
        }
        // Stable action slots prevent file names shifting as the cursor passes.
        let row = NSStackView(views: [iconView, textStack, actionSlot(pinButton), actionSlot(removeButton)])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: FileShelfController.panelGeometry.inset),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -FileShelfController.panelGeometry.inset),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateActionVisibility()
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&actionTracking, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect])
    }

    override func mouseEntered(with event: NSEvent) { pointerInside = true; updateActionVisibility() }
    override func mouseExited(with event: NSEvent) { pointerInside = false; updateActionVisibility() }

    func setPresentation(pinned: Bool, selected: Bool) {
        self.pinned = pinned
        selectionActive = selected
        if let window {
            pointerInside = bounds.contains(convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil))
        } else { pointerInside = false }
        updateActionVisibility()
    }

    func setSelected(_ selected: Bool) {
        selectionActive = selected
        updateActionVisibility()
    }

    private func updateActionVisibility() {
        let hidePin = !pinned && !pointerInside && !selectionActive
        let hideRemove = !pointerInside && !selectionActive
        if pinButton.isHidden != hidePin { pinButton.isHidden = hidePin }
        if removeButton.isHidden != hideRemove { removeButton.isHidden = hideRemove }
    }

    func setImageStyle(_ isThumbnail: Bool) {
        iconView.isThumbnail = isThumbnail
    }
}
