import AppKit
import Foundation
import ImageIO
import QuartzCore
import QuickLookUI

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
        let origin = window?.convertPoint(toScreen: sender.draggingLocation) ?? NSEvent.mouseLocation
        return ShelfCaptureOverlayController.shared.flyToShelf(urls: urls, from: origin)
    }

    private func extractDroppedURLs(from pb: NSPasteboard) -> [URL] {
        let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: [NSURL.self], options: opts) as? [URL]) ?? []
    }
}

// MARK: - Top-Right Lifecycle Countdown Pill Button

@MainActor
private final class ShelfCountdownPillButton: NSButton {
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

    private func updateStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            switch visualState {
            case .counting(let urgent):
                let accent: NSColor = urgent ? .systemOrange : .controlAccentColor
                contentTintColor = accent
                layer?.backgroundColor = accent.withAlphaComponent(isHovered ? 0.22 : 0.13).cgColor
                layer?.borderColor = accent.withAlphaComponent(isHovered ? 0.50 : 0.32).cgColor
            case .paused:
                let tint = NSColor.systemOrange
                contentTintColor = tint
                layer?.backgroundColor = tint.withAlphaComponent(isHovered ? 0.22 : 0.14).cgColor
                layer?.borderColor = tint.withAlphaComponent(0.45).cgColor
            case .idle, .never:
                contentTintColor = .secondaryLabelColor
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isHovered ? 0.10 : 0.05).cgColor
                layer?.borderColor = NSColor.labelColor.withAlphaComponent(isHovered ? 0.22 : 0.12).cgColor
            }
        }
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
        let session = beginDraggingSession(with: items, event: event, source: self)
        FileObjectMotion.configureDrag(session, count: urls.count)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link] : [.copy]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragSessionStateChanged?(false)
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
        p.level = .floating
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

    private var lastSamplePoint: NSPoint?
    private var lastHorizontalDir: Int = 0
    private var reversalTimestamps: [TimeInterval] = []
    private var lastTriggerTime: TimeInterval = 0
    private var lastApproachUpdate: TimeInterval = 0
    private var approachVisible = false

    func start() {
        guard globalDragMonitor == nil else { return }
        dragBaselineChangeCount = NSPasteboard(name: .drag).changeCount
        globalDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMouseDown() }
        }
        localDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            self?.handleMouseDown()
            return event
        }
        globalDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            // AppKit global monitor callbacks run on the main thread. Keep the latest pointer
            // there, rather than creating an unbounded Task queue for high-rate drag events.
            MainActor.assumeIsolated { self?.handleMouseDragged() }
        }
        localDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] event in
            self?.handleMouseDragged()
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
        if approachVisible { onEdgeApproach?(nil, .zero, nil, 0) }
        approachVisible = false
        lastApproachUpdate = 0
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

        // 1. Screen left/right edge & top-center notch drag trigger
        let edgeMargin: CGFloat = 4
        let leftDistance = max(0, mouse.x - screen.frame.minX)
        let rightDistance = max(0, screen.frame.maxX - mouse.x)
        let approachingLeft = leftDistance <= rightDistance
        let distance = min(leftDistance, rightDistance)
        let strength = FileObjectMotion.magneticStrength(distance: distance, radius: 54, inner: edgeMargin)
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
        let topCenterHalfWidth: CGFloat = 160
        if mouse.y >= screen.frame.maxY - 22,
           abs(mouse.x - screen.frame.midX) <= topCenterHalfWidth {
            lastTriggerTime = now
            resetTracking()
            onTopNotchTrigger?(screen)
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
        let origin = window?.convertPoint(toScreen: sender.draggingLocation) ?? NSEvent.mouseLocation
        return onFilesDropped?(urls, origin) ?? false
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
    private var isDropTargeted = false
    private var isPointerInsidePanel = false
    private var isHidingAnimated = false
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
    private var countdownDisplayTimer: Timer?
    private var lastCountdownSymbol: String?
    private var lastCountdownText: String?
    private var expandedPinConstraints: [NSLayoutConstraint] = []
    private var expandedFrozenWidthConstraint: NSLayoutConstraint?
    private var expandedFrozenHeightConstraint: NSLayoutConstraint?

    private let frameStorageKey = "FinderX.FileShelfPanelFrame.v1"
    private var panel: FileShelfKeyPanel?
    private weak var rootDropView: ShelfDropContainerView?
    private let glassBackdrop = GlassSurfaceView(
        role: .floatingPanel,
        cornerRadius: 16,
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

    private let scrollView = NSScrollView()
    private let tableView = ShelfListTableView()
    private let emptyZone = NSView()
    private let emptyIcon = NSImageView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptySubtitle = NSTextField(wrappingLabelWithString: "")

    private let dragAllGrip = ShelfDragAllGripView()
    private let copyAllButton = SpacePillButton(title: L("复制全部", "Copy All"), symbol: "doc.on.doc", tone: .subtle)
    private let clearButton = SpacePillButton(title: L("清空", "Clear"), symbol: "trash", tone: .subtle)

    // Collapsed countdown-only pill container
    private let collapsedPillContainer = NSView()
    private let collapsedIconView = NSImageView()
    private let collapsedTimeLabel = NSTextField(labelWithString: "")

    // FileIconCache already has a shared rasterized 8MiB budget. Avoid a duplicate shelf
    // icon cache. Image thumbnails have an independent decoded-byte budget and bounded workers.
    private static let thumbnailCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 64
        c.totalCostLimit = 3 * 1024 * 1024
        return c
    }()
    private static let thumbnailQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "FinderX.ShelfThumbnailDecode"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility
        return queue
    }()
    private static var thumbnailWaiters: [String: [@MainActor (NSImage?) -> Void]] = [:]
    private static var thumbnailGeneration: UInt64 = 0

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "gif", "tiff", "tif", "bmp"
    ]

    static func clearIconCache() {
        if !shared.isVisible { cancelThumbnailRequests() }
        thumbnailCache.removeAllObjects()
    }

    private static func cancelThumbnailRequests() {
        thumbnailGeneration &+= 1
        thumbnailQueue.cancelAllOperations()
        thumbnailWaiters.removeAll()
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
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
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
            self?.show(nearLeftEdge: edge == .left, cursorY: cursorY, on: screen)
        }
        globalTriggerMonitor.onTopNotchTrigger = { [weak self] screen in
            FinderHaptics.alignment()
            let anchor = NSPoint(x: screen.frame.midX, y: screen.visibleFrame.maxY - 170)
            self?.show(nearPoint: anchor)
        }
        globalTriggerMonitor.onShakeTrigger = { [weak self] point in
            FinderHaptics.alignment()
            self?.show(nearPoint: point)
        }
        globalTriggerMonitor.start()
    }

    func stopGlobalTriggers() {
        globalTriggerMonitor.stop()
        edgeMagnetPreview.hide()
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

    func show() {
        let wasVisible = isVisible
        let interruptedHide = isHidingAnimated && isMorphingCollapse && shelfMorphToken == nil
        isHidingAnimated = false
        ensurePanel()
        if interruptedHide { restoreExpandedStateImmediately() }
        FileShelfService.shared.pruneMissingFiles()
        applyLocalizedLabels()
        reloadData()
        glassBackdrop.applyCurrentSettings()

        if wasVisible && isCollapsedToPill {
            expandFromCountdownPill(animated: true)
            syncCountdownDisplayClock()
            return
        }

        if isCollapsedToPill {
            restoreExpandedStateImmediately()
        }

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
        isHidingAnimated = false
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

        FileShelfService.shared.pruneMissingFiles()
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

    func hide() {
        cancelInactivityTimer()
        countdownDisplayTimer?.invalidate()
        countdownDisplayTimer = nil
        guard let p = panel, p.isVisible, !isHidingAnimated else { return }
        isPointerInsidePanel = false
        let interruptedMorph = isMorphingCollapse
        cancelShelfMorph()
        tableView.deselectAll(nil)

        let finishHide: () -> Void = { [weak self] in
            guard let self else { return }
            self.isHidingAnimated = false
            p.orderOut(nil)
            Self.cancelThumbnailRequests()
            p.alphaValue = 1
            self.glassBackdrop.layer?.removeAnimation(forKey: "finderx.shelf.shrink")
            if self.isCollapsedToPill || interruptedMorph {
                self.restoreExpandedStateImmediately()
            }
        }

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
                guard let self, self.isHidingAnimated else { return }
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
        if isPointerInsidePanel || isInternalDragActive || isDropTargeted || GlassMorphMenu.isActive {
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
        guard let p = panel, p.isVisible, !isCollapsedToPill, !isHidingAnimated else { return }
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
        collapsedTimeLabel.sizeToFit()
        let textW = ceil(collapsedTimeLabel.fittingSize.width)
        let width = max(84, min(124, textW + 38))
        return NSSize(width: width, height: 34)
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
    private func cancelShelfMorph() {
        shelfMorphGeneration &+= 1
        if let shelfMorphToken { FileObjectFrameClock.shared.stop(shelfMorphToken) }
        shelfMorphToken = nil
        rootDropView?.isMorphingPresentation = false
    }

    private func animateShelfMorph(to destination: NSRect, expanded: Bool, animated: Bool) {
        guard let p = panel else { return }
        cancelShelfMorph()
        let generation = shelfMorphGeneration
        let startFrame = p.frame
        let fromExpanded = expandedContainer.alphaValue
        let fromPill = collapsedPillContainer.alphaValue
        let targetExpanded: CGFloat = expanded ? 1 : 0
        let targetPill: CGFloat = expanded ? 0 : 1
        isMorphingCollapse = true
        rootDropView?.isMorphingPresentation = true
        expandedContainer.isHidden = false
        collapsedPillContainer.isHidden = false

        let finish: () -> Void = { [weak self, weak p] in
            guard let self, let p, self.shelfMorphGeneration == generation else { return }
            if let token = self.shelfMorphToken { FileObjectFrameClock.shared.stop(token) }
            self.shelfMorphToken = nil
            p.setFrame(destination, display: true)
            self.expandedContainer.alphaValue = targetExpanded
            self.collapsedPillContainer.alphaValue = targetPill
            self.expandedContainer.isHidden = !expanded
            self.collapsedPillContainer.isHidden = expanded
            if expanded {
                self.unfreezeExpandedLayout()
                p.minSize = NSSize(width: 286, height: 220)
            }
            self.isMorphingCollapse = false
            self.rootDropView?.isMorphingPresentation = false
            if expanded { self.refreshPointerStateAndScheduleInactivity() }
        }
        guard animated, !FinderMotion.shouldReduceMotion else { finish(); return }
        let started = CACurrentMediaTime()
        // Shorten a partial reversal instead of spending a full 260ms on a small remainder.
        let fullDistance = max(expandedFrame.width - collapsedPillTargetSize().width, 1)
        let remaining = min(1, abs(destination.width - startFrame.width) / fullDistance)
        let duration = max(0.10, 0.26 * Double(remaining))
        shelfMorphToken = FileObjectFrameClock.shared.begin(screen: p.screen ?? NSScreen.main, duration: duration) { [weak self, weak p] now in
            guard let self, let p, self.shelfMorphGeneration == generation else { return false }
            if FinderMotion.shouldReduceMotion { finish(); return false }
            let progress = min(1, (now - started) / duration)
            let t = CGFloat(1 - pow(1 - progress, 3))
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
            // WindowServer receives pixel-aligned changed frames only. display:false avoids
            // synchronous full repaint per tick; the final frame displays exactly once.
            let frame = NSRect(x: round(mix(startFrame.minX, destination.minX)), y: round(mix(startFrame.minY, destination.minY)),
                               width: round(mix(startFrame.width, destination.width)), height: round(mix(startFrame.height, destination.height)))
            if p.frame != frame { p.setFrame(frame, display: false) }
            self.expandedContainer.alphaValue = mix(fromExpanded, targetExpanded)
            self.collapsedPillContainer.alphaValue = mix(fromPill, targetPill)
            if progress >= 1 { finish(); return false }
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
        let pillFrame = collapsedPillFrame(anchoredTo: expandedFrame)
        isCollapsedToPill = true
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
        let targetFrame = isMorphingCollapse ? expandedFrame : expandedFrameFromCurrentPill(p.frame)
        expandedFrame = targetFrame
        isCollapsedToPill = false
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
        expandedContainer.isHidden = false
        expandedContainer.alphaValue = 1
        p.minSize = NSSize(width: 286, height: 220)
        p.setFrame(target, display: true)
        unfreezeExpandedLayout()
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
        guard panel == nil else { return }

        let initialRect = restoredOrDefaultFrame()
        expandedFrame = initialRect
        let p = FileShelfKeyPanel(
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
        p.minSize = NSSize(width: 286, height: 220)
        p.maxSize = NSSize(width: 520, height: 760)
        p.delegate = self

        let root = ShelfDropContainerView(frame: NSRect(origin: .zero, size: initialRect.size))
        root.wantsLayer = true
        root.onFilesDropped = { [weak self] urls, origin in
            let accepted = ShelfCaptureOverlayController.shared.flyToShelf(urls: urls, from: origin)
            self?.refreshPointerStateAndScheduleInactivity()
            return accepted
        }
        root.onDragStateChanged = { [weak self] targeted in
            guard let self else { return }
            self.isDropTargeted = targeted
            if targeted && self.isCollapsedToPill {
                self.expandFromCountdownPill(animated: true)
            }
            self.updateDropHighlight(targeted)
            if targeted {
                self.cancelInactivityTimer()
            } else {
                self.refreshPointerStateAndScheduleInactivity()
            }
        }
        root.onDragLocationChanged = { [weak self] pt in
            guard let self else { return }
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
                if self.isCollapsedToPill {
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

        glassBackdrop.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(glassBackdrop)

        expandedContainer.translatesAutoresizingMaskIntoConstraints = false
        collapsedPillContainer.translatesAutoresizingMaskIntoConstraints = false
        collapsedPillContainer.isHidden = true
        collapsedPillContainer.alphaValue = 0

        // Collapsed Countdown-Only Pill Content
        collapsedIconView.translatesAutoresizingMaskIntoConstraints = false
        collapsedTimeLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        collapsedTimeLabel.textColor = .controlAccentColor
        collapsedTimeLabel.alignment = .center
        collapsedTimeLabel.translatesAutoresizingMaskIntoConstraints = false

        let collapsedStack = NSStackView(views: [collapsedIconView, collapsedTimeLabel])
        collapsedStack.orientation = .horizontal
        collapsedStack.alignment = .centerY
        collapsedStack.spacing = 5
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

        emptySubtitle.stringValue = L("跨应用常驻悬浮 · 拖文件碰屏边 / 拖拽晃动 / ⌥⇧S / 截图与复制文件自动收束", "Floating across apps · Edge-drag, shake, ⌥⇧S, or auto-capture screenshots & copied files")
        emptySubtitle.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        emptySubtitle.textColor = .tertiaryLabelColor
        emptySubtitle.alignment = .center
        emptySubtitle.preferredMaxLayoutWidth = 236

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
            if active {
                self?.cancelInactivityTimer()
            } else {
                self?.refreshPointerStateAndScheduleInactivity()
            }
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
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        content.addSubview(expandedContainer)
        content.addSubview(collapsedPillContainer)

        expandedContainer.addSubview(headerRow)
        expandedContainer.addSubview(topSep)
        expandedContainer.addSubview(scrollView)
        expandedContainer.addSubview(emptyZone)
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

            collapsedPillContainer.topAnchor.constraint(equalTo: content.topAnchor),
            collapsedPillContainer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            collapsedPillContainer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            collapsedPillContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor),

            collapsedStack.centerXAnchor.constraint(equalTo: collapsedPillContainer.centerXAnchor),
            collapsedStack.centerYAnchor.constraint(equalTo: collapsedPillContainer.centerYAnchor),

            headerRow.topAnchor.constraint(equalTo: expandedContainer.topAnchor, constant: 10),
            headerRow.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor, constant: 12),
            headerRow.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor, constant: -10),

            topSep.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 8),
            topSep.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            topSep.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomSep.topAnchor),

            emptyZone.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            emptyZone.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            emptyZone.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            emptyZone.bottomAnchor.constraint(equalTo: bottomSep.topAnchor),

            emptyStack.centerXAnchor.constraint(equalTo: emptyZone.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: emptyZone.centerYAnchor),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: emptyZone.leadingAnchor, constant: 16),
            emptyStack.trailingAnchor.constraint(lessThanOrEqualTo: emptyZone.trailingAnchor, constant: -16),

            bottomSep.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            bottomSep.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            bottomSep.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -8),
            bottomSep.heightAnchor.constraint(equalToConstant: 1),

            footerRow.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor, constant: 10),
            footerRow.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor, constant: -10),
            footerRow.bottomAnchor.constraint(equalTo: expandedContainer.bottomAnchor, constant: -10)
        ])

        self.panel = p
        updateCountdownDisplay()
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
        let width: CGFloat = 324
        let height: CGFloat = 392
        let x = visible.maxX - width - 22
        let y = visible.maxY - height - 64
        return NSRect(x: round(x), y: round(y), width: width, height: height)
    }

    func windowDidMove(_ notification: Notification) {
        guard !isCollapsedToPill, !isMorphingCollapse, let frame = panel?.frame else { return }
        expandedFrame = frame
        savePanelFrame(frame)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isCollapsedToPill, !isMorphingCollapse, let frame = panel?.frame else { return }
        expandedFrame = frame
        savePanelFrame(frame)
    }

    func windowDidResignKey(_ notification: Notification) {
        scheduleInactivityTimerIfNeeded()
    }

    private func savePanelFrame(_ frame: NSRect) {
        guard frame.width >= 260 && frame.height >= 200 else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: frameStorageKey)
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

    private func syncCountdownDisplayClock() {
        let service = FileShelfService.shared
        let active = isVisible && !isHidingAnimated && service.configuredTTLSeconds > 0
            && service.hasUnpinnedItems && !service.isCountdownPaused
        guard active else {
            countdownDisplayTimer?.invalidate(); countdownDisplayTimer = nil
            return
        }
        guard countdownDisplayTimer == nil else { return }
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(displayCountdownTick(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 0.15
        countdownDisplayTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func displayCountdownTick(_ timer: Timer) {
        guard isVisible && !isHidingAnimated else { timer.invalidate(); countdownDisplayTimer = nil; return }
        updateCountdownDisplay()
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        guard isVisible, notification.affectsSettingsDomain(.shelf, .appearance, .language, .typography) else { return }
        glassBackdrop.applyCurrentSettings()
        applyLocalizedLabels()
        reloadData()
        syncCountdownDisplayClock()
    }

    private func applyLocalizedLabels() {
        titleLabel.stringValue = L("文件暂存架", "File Shelf")
        emptyTitle.stringValue = L("拖入任意文件或文件夹", "Drop Files or Folders Here")
        emptySubtitle.stringValue = L("跨应用常驻悬浮 · 拖文件碰屏边 / 拖拽晃动 / ⌥⇧S / 截图与复制文件自动收束", "Floating across apps · Edge-drag, shake, ⌥⇧S, or auto-capture screenshots & copied files")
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
        clearButton.isEnabled = !items.isEmpty
        tableView.reloadData()
        updateCountdownDisplay()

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
        let service = FileShelfService.shared
        let ttl = service.configuredTTLSeconds
        let symCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        let collapsedSymCfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)

        let symbolName: String
        let text: String
        let tint: NSColor

        if ttl == 0 {
            symbolName = "infinity"
            text = L("长期", "Keep")
            tint = .secondaryLabelColor
            countdownPillButton.visualState = .never
            countdownPillButton.toolTip = L("当前为永不自动清理 · 点击配置暂存生命周期", "Auto-clear disabled · Click to configure shelf lifecycle")
        } else if service.isCountdownPaused {
            symbolName = "pause.fill"
            if let remaining = service.remainingSecondsForNextExpiration() {
                text = formatDuration(remaining)
            } else {
                text = L("已暂停", "Paused")
            }
            tint = .systemOrange
            countdownPillButton.visualState = .paused
            countdownPillButton.toolTip = L("暂存生命周期倒计时已暂停 · 点击恢复或修改时长", "Shelf auto-clear countdown paused · Click to resume or configure")
        } else if let remaining = service.remainingSecondsForNextExpiration() {
            symbolName = "timer"
            text = formatDuration(remaining)
            tint = remaining <= 60 ? .systemOrange : .controlAccentColor
            countdownPillButton.visualState = .counting(urgent: remaining <= 60)
            countdownPillButton.toolTip = L("距离最早未固定条目自动清空剩余 \(text)（仅清空暂存架，不删原文件）· 点击暂停或修改时长", "Next unpinned item clears from shelf in \(text) (original files untouched) · Click to pause or configure")
        } else {
            symbolName = "timer"
            text = shortTTLBadge(ttl)
            tint = .secondaryLabelColor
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
            collapsedTimeLabel.stringValue = text
        }
        collapsedIconView.contentTintColor = tint
        collapsedTimeLabel.textColor = tint

        // 折叠胶囊文案变宽（如 1:00:00 / 已暂停）时同步更新胶囊宽度
        if isCollapsedToPill, !isMorphingCollapse, let p = panel, p.isVisible {
            let targetSize = collapsedPillTargetSize()
            if abs(targetSize.width - p.frame.width) > 1.5 {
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

    private func formatDuration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private func shortTTLBadge(_ seconds: Int) -> String {
        if seconds >= 3600 { return "\(seconds / 3600)h" }
        return "\(max(1, seconds / 60))m"
    }

    @objc private func countdownPillClicked(_ sender: NSButton) {
        cancelInactivityTimer()
        let service = FileShelfService.shared
        var menuItems: [GlassMorphMenuItem] = []

        let pauseTitle = service.isCountdownPaused
            ? L("恢复倒计时", "Resume Countdown")
            : L("暂停倒计时", "Pause Countdown")
        menuItems.append(.action(
            title: pauseTitle,
            symbol: service.isCountdownPaused ? "play.fill" : "pause.fill",
            tint: service.isCountdownPaused ? .systemGreen : .systemOrange,
            isEnabled: service.configuredTTLSeconds > 0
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
            isEnabled: service.configuredTTLSeconds > 0 && service.hasUnpinnedItems
        ) {
            FileShelfService.shared.resetAllUnpinnedTimers()
            DynamicIslandHUD.shared.showStatus(
                symbol: "timer",
                title: L("已重置暂存倒计时", "Shelf Countdown Reset"),
                accentColor: .controlAccentColor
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

    private static func loadImageThumbnailAsync(for item: FileShelfItem, completion: @escaping @MainActor (NSImage?) -> Void) {
        let identity = item.cachedPreviewIdentity
        let path = item.path
        let stableKey = identity?.cacheKey
        if let stableKey, let cached = thumbnailCache.object(forKey: stableKey as NSString) {
            completion(cached)
            return
        }
        let requestKey = stableKey ?? UUID().uuidString
        if thumbnailWaiters[requestKey] != nil {
            thumbnailWaiters[requestKey]?.append(completion)
            return
        }
        let generation = thumbnailGeneration
        thumbnailWaiters[requestKey] = [completion]
        thumbnailQueue.addOperation {
            let cg: CGImage? = autoreleasepool {
                // Verify identity before/after decode so a same-path replacement never enters
                // the old key. This I/O runs on at most two background workers.
                if let identity, ShelfPreviewIdentity.read(path) != identity { return nil }
                let url = URL(fileURLWithPath: path)
                let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
                guard let src = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 96,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                let decoded = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                if let identity, ShelfPreviewIdentity.read(path) != identity { return nil }
                return decoded
            }
            DispatchQueue.main.async {
                guard generation == thumbnailGeneration,
                      let completions = thumbnailWaiters.removeValue(forKey: requestKey) else { return }
                let thumb = cg.map { NSImage(cgImage: $0, size: NSSize(width: 30, height: 30)) }
                if let thumb, let cg, let stableKey {
                    thumbnailCache.setObject(thumb, forKey: stableKey as NSString, cost: cg.bytesPerRow * cg.height)
                }
                completions.forEach { $0(thumb) }
            }
        }
    }

    // MARK: - Actions

    @objc private func closeClicked() {
        hide()
    }

    @objc private func copyAllClicked() {
        copySelectedOrAllItems()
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
        copyAllButton.title = count > 0
            ? L("复制 (\(count))", "Copy (\(count))")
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
        return items[row].url as NSURL
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        FileObjectMotion.configureDrag(session, count: rowIndexes.count)
        isInternalDragActive = true
        cancelInactivityTimer()
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isInternalDragActive = false
        refreshPointerStateAndScheduleInactivity()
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

        cell.representedPath = item.path
        let requestID = UUID()
        cell.previewRequestID = requestID
        cell.setImageStyle(false)
        cell.iconView.image = Self.cachedIcon(for: item)
        if !item.isDirectory && Self.isImagePath(item.path) {
            Self.loadImageThumbnailAsync(for: item) { [weak cell] thumb in
                guard let cell, cell.previewRequestID == requestID, let thumb else { return }
                cell.iconView.image = thumb
                cell.setImageStyle(true)
            }
        }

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
    var representedPath: String = ""
    var previewRequestID = UUID()

    let iconView = NSImageView()
    let nameLabel = NSTextField(labelWithString: "")
    let metaLabel = NSTextField(labelWithString: "")
    let pinButton = NSButton()
    let removeButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        iconView.wantsLayer = true
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 30).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 30).isActive = true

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

    func setImageStyle(_ isThumbnail: Bool) {
        if isThumbnail {
            iconView.layer?.cornerRadius = 6
            iconView.layer?.cornerCurve = .continuous
            iconView.layer?.masksToBounds = true
            iconView.layer?.borderWidth = 0.6
            iconView.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
        } else {
            iconView.layer?.cornerRadius = 0
            iconView.layer?.masksToBounds = false
            iconView.layer?.borderWidth = 0
            iconView.layer?.borderColor = nil
        }
    }
}
