import AppKit
import Foundation

enum WorkspaceLayout: Int, CaseIterable {
    case one = 1
    case two = 2
    case twoVertical = 5
    case three = 3
    case four = 4

    var paneCount: Int {
        switch self {
        case .one: return 1
        case .two, .twoVertical: return 2
        case .three: return 3
        case .four: return 4
        }
    }

    var hasBottomRow: Bool {
        self == .twoVertical || self == .three || self == .four
    }

    var hasTopRowSplit: Bool {
        self == .two || self == .three || self == .four
    }

    var hasBottomRowSplit: Bool {
        self == .four
    }

    var title: String {
        switch self {
        case .one: return L("一分区", "One Pane")
        case .two: return L("二分区", "Two Panes")
        case .twoVertical: return L("上下二分区", "Two Panes (Vertical)")
        case .three: return L("三分区", "Three Panes")
        case .four: return L("四分区", "Four Panes")
        }
    }

    func image() -> NSImage? {
        switch self {
        case .one:
            return NSImage(systemSymbolName: "rectangle", accessibilityDescription: title)
        case .two:
            return NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: title)
        case .twoVertical:
            return NSImage(systemSymbolName: "rectangle.split.1x2", accessibilityDescription: title)
        case .three:
            // Match the canvas and optical proportions of the SF Symbol layout icons.
            let stroke: CGFloat = 1.2
            let image = NSImage(size: NSSize(width: 18, height: 14), flipped: false) { rect in
                let outerWidth: CGFloat = 14.45
                let outerHeight: CGFloat = 11.4
                let border = NSRect(
                    x: rect.midX - (outerWidth - stroke) / 2,
                    y: rect.midY - (outerHeight - stroke) / 2,
                    width: outerWidth - stroke,
                    height: outerHeight - stroke
                )
                let lines = NSBezierPath(roundedRect: border, xRadius: 1.6, yRadius: 1.6)
                lines.move(to: NSPoint(x: border.minX, y: border.midY))
                lines.line(to: NSPoint(x: border.maxX, y: border.midY))
                lines.move(to: NSPoint(x: border.midX, y: border.midY))
                lines.line(to: NSPoint(x: border.midX, y: border.maxY))
                lines.lineWidth = stroke
                lines.lineJoinStyle = .round
                NSColor.black.setStroke()
                lines.stroke()
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = title
            return image
        case .four:
            return NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: title)
        }
    }

    var paneTitles: [String] {
        if self == .one { return [L("主分区", "Main Pane")] }
        if self == .two { return [L("左分区", "Left Pane"), L("右分区", "Right Pane")] }
        if self == .twoVertical { return [L("上分区", "Top Pane"), L("下分区", "Bottom Pane")] }
        return [L("左上分区", "Top Left"), L("右上分区", "Top Right")]
            + (self == .three ? [L("下分区", "Bottom Pane")] : [L("左下分区", "Bottom Left"), L("右下分区", "Bottom Right")])
    }
}

/// 多分区工作区容器：按当前布局数量懒实例化 `FilePaneViewController`（二分区仅创建 2 个面板而非固定 4 个，立省一半面板视图树内存）。
final class QuadGridViewController: NSViewController, NSSplitViewDelegate {
    private(set) var layout: WorkspaceLayout
    private var savedPaneURLs: [URL] = []
    private let initialPanePaths: [String]?
    private let initialActivePaneIndex: Int
    private let fallbackHomeDirectory: URL
    private let syncToGlobalStorage: Bool
    private var isTabActive = true
    private var windowPresentationActive = true

    private final class WorkspaceRoot: NSView {
        var didLayout: (() -> Void)?
        var appearanceChanged: (() -> Void)?
        override func layout() { super.layout(); didLayout?() }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            appearanceChanged?()
        }
    }

    // Native split views own divider geometry only. Pane views live permanently in a
    // sibling canvas: no reparenting, screenshot, or per-frame Auto Layout pass.
    private final class PaneCanvas: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return hit === self ? nil : hit // pass divider gaps through to NSSplitView
        }
    }
    /// Rounded 14pt continuous glass card. The fill is a translucent tint over
    /// the shared window glass (no nested live blur); content is clipped by the card.
    final class PaneClip: NSView {
        override var isFlipped: Bool { true }
        private let specularLayer = CALayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.cornerCurve = .continuous
            layer?.cornerRadius = LiquidGlassTokens.SplitPane.cornerRadius
            specularLayer.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull()]
            layer?.addSublayer(specularLayer)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layout() {
            super.layout()
            updateCardChrome()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateCardChrome()
        }


        func updateCardChrome() {
            guard let layer else { return }
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            let pixel = 1 / max(1, scale)
            effectiveAppearance.performAsCurrentDrawingAppearance {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.cornerRadius = LiquidGlassTokens.SplitPane.cornerRadius
                layer.cornerCurve = .continuous
                layer.backgroundColor = LiquidGlassTokens.SplitPane.cardFill.cgColor
                layer.borderColor = LiquidGlassTokens.SplitPane.cardOutline.cgColor
                layer.borderWidth = LiquidGlassTokens.SplitPane.cardOutlineWidth(pixelScale: scale)
                let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                let inset = LiquidGlassTokens.SplitPane.cornerRadius
                // Flipped view: layer coordinates may still be bottom-up.
                let topY = layer.isGeometryFlipped ? bounds.minY : bounds.maxY - pixel
                specularLayer.frame = CGRect(x: inset, y: topY, width: max(0, bounds.width - inset * 2), height: pixel)
                specularLayer.backgroundColor = reduceTransparency ? nil : LiquidGlassTokens.SplitPane.cardTopSpecular.cgColor
                specularLayer.isHidden = reduceTransparency
                CATransaction.commit()
            }
            // Keep the hairline above pane content.
            if specularLayer.superlayer === layer, layer.sublayers?.last !== specularLayer {
                specularLayer.removeFromSuperlayer()
                layer.addSublayer(specularLayer)
            }
        }
    }
    /// Reserve a real gutter in the split geometry instead of expanding the
    /// invisible hit area over live file rows. Native NSSplitView still owns
    /// mouse tracking, resize cursors, constraints and divider positions.
    /// The 8pt channel stays clean glass; only a centered pill grab handle is drawn.
    private final class WorkspaceSplitView: NSSplitView {
        override var dividerThickness: CGFloat { LiquidGlassTokens.SplitPane.channel }

        private var trackingAreaRef: NSTrackingArea?
        private var hoveredDivider: Int?
        private var draggingDivider: Int?
        private var handlesHidden = false
        var onResetDivider: ((NSSplitView) -> Void)?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        /// Draw the grab pill from the live divider rect AppKit passes in.
        /// NSSplitView calls this synchronously for every drag position, so the
        /// pill stays pixel-locked to the channel. A cached CALayer does not:
        /// live divider drags resize arranged subviews without laying out the
        /// split view, so a layer placed in layout() stays at the old position.
        override func drawDivider(in rect: NSRect) {
            // The channel itself stays clean shared glass; only the pill is drawn.
            guard !handlesHidden, rect.width > 0.5, rect.height > 0.5 else { return }
            let index = dividerIndex(matching: rect)
            let dragging = draggingDivider != nil && index == draggingDivider
            let hovered = !dragging && index != nil && hoveredDivider == index
            let thickness = LiquidGlassTokens.SplitPane.handleThickness
            let length = dragging ? LiquidGlassTokens.SplitPane.handleDragLength : LiquidGlassTokens.SplitPane.handleLength
            let pill: NSRect
            if isVertical {
                pill = NSRect(x: rect.midX - thickness / 2, y: rect.midY - length / 2, width: thickness, height: length)
            } else {
                pill = NSRect(x: rect.midX - length / 2, y: rect.midY - thickness / 2, width: length, height: thickness)
            }
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let color: NSColor = dragging ? .controlAccentColor
                    : (hovered ? LiquidGlassTokens.SplitPane.handleHover : LiquidGlassTokens.SplitPane.handleResting)
                color.setFill()
                NSBezierPath(roundedRect: pill, xRadius: thickness / 2, yRadius: thickness / 2).fill()
            }
        }

        private func dividerRects() -> [NSRect] {
            let visible = arrangedSubviews.filter { !$0.isHidden }
            guard visible.count >= 2 else { return [] }
            var rects: [NSRect] = []
            for i in 0..<(visible.count - 1) {
                let a = visible[i].frame
                let b = visible[i + 1].frame
                if isVertical {
                    let x0 = min(a.maxX, b.maxX), x1 = max(a.minX, b.minX)
                    rects.append(NSRect(x: x0, y: bounds.minY, width: max(0, x1 - x0), height: bounds.height))
                } else {
                    let y0 = min(a.maxY, b.maxY), y1 = max(a.minY, b.minY)
                    rects.append(NSRect(x: bounds.minX, y: y0, width: bounds.width, height: max(0, y1 - y0)))
                }
            }
            return rects
        }

        private func dividerIndex(matching rect: NSRect) -> Int? {
            let rects = dividerRects()
            if let exact = rects.firstIndex(where: { $0.intersects(rect) || $0.insetBy(dx: -1, dy: -1).contains(NSPoint(x: rect.midX, y: rect.midY)) }) {
                return exact
            }
            return rects.indices.min { a, b in
                let da = isVertical ? abs(rects[a].midX - rect.midX) : abs(rects[a].midY - rect.midY)
                let db = isVertical ? abs(rects[b].midX - rect.midX) : abs(rects[b].midY - rect.midY)
                return da < db
            }
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        func setHandlesHidden(_ hidden: Bool) {
            guard handlesHidden != hidden else { return }
            handlesHidden = hidden
            needsDisplay = true
        }

        private func refreshHandles() {
            needsDisplay = true
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            refreshTrackingArea(&trackingAreaRef, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect])
        }

        private func dividerIndex(at point: NSPoint) -> Int? {
            dividerRects().firstIndex { $0.insetBy(dx: -1, dy: -1).contains(point) }
        }

        override func mouseMoved(with event: NSEvent) {
            let idx = dividerIndex(at: convert(event.locationInWindow, from: nil))
            if idx != hoveredDivider { hoveredDivider = idx; refreshHandles() }
            super.mouseMoved(with: event)
        }

        override func mouseExited(with event: NSEvent) {
            if hoveredDivider != nil { hoveredDivider = nil; refreshHandles() }
            super.mouseExited(with: event)
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard let idx = dividerIndex(at: point) else { super.mouseDown(with: event); return }
            if event.clickCount == 2 {
                onResetDivider?(self)
                return
            }
            draggingDivider = idx
            refreshHandles()
            super.mouseDown(with: event) // native tracking loop owns the drag
            draggingDivider = nil
            hoveredDivider = dividerIndex(at: convert(window?.mouseLocationOutsideOfEventStream ?? point, from: nil))
            refreshHandles()
        }
    }

    private let rootContainer = WorkspaceRoot()
    private let paneCanvas = PaneCanvas()
    private var paneSlots: [NSView] = []
    private var paneClips: [PaneClip] = []
    private var updatingGeometry = false
    private var isMorphing = false
    private var morphInitialGeometry: [Int: PaneGeometry] = [:]
    private var morphCommittedAt: CFTimeInterval = 0
    private let verticalSplit = WorkspaceSplitView()
    private let topRowSplit = WorkspaceSplitView()
    private let bottomRowSplit = WorkspaceSplitView()

    private(set) var panes: [FilePaneViewController] = []
    private(set) var activePaneIndex: Int = 0
    private(set) var focusedPaneIndex: Int?
    private var savedSplitRatios: (vertical: CGFloat?, top: CGFloat?, bottom: CGFloat?) = (nil, nil, nil)
    private var snappedDividers: Set<ObjectIdentifier> = []
    private var morphTransitionGeneration = 0
    private var activeMorphShieldView: MotionTransitionShieldView?
    private var activeMorphKeyMonitor: Any?

    var activePane: FilePaneViewController {
        if panes.isEmpty { _ = self.view }
        let safeIdx = min(max(0, activePaneIndex), max(0, panes.count - 1))
        return panes[safeIdx]
    }

    /// Lazy grids have not created their panes yet. Retain restored paths and
    /// selected pane rather than overwriting them with an empty, default state.
    var sessionActivePaneIndex: Int {
        panes.isEmpty ? min(max(0, initialActivePaneIndex), layout.paneCount - 1) : activePaneIndex
    }

    var currentPanePaths: [String] {
        if panes.isEmpty { return defaultInitialURLs().map(\.path) }
        var result: [String] = []
        for idx in 0..<4 {
            if idx < panes.count {
                result.append(panes[idx].currentDirectory.path)
            } else if idx < savedPaneURLs.count {
                result.append(savedPaneURLs[idx].path)
            }
        }
        return result
    }

    var visiblePanes: ArraySlice<FilePaneViewController> {
        panes.prefix(min(layout.paneCount, panes.count))
    }

    var onLayoutChanged: ((WorkspaceLayout) -> Void)?
    var onInspectionChanged: ((FilePaneViewController) -> Void)?
    var onActivePaneChanged: ((FilePaneViewController) -> Void)?
    var onOpenSpaceTab: ((URL) -> Void)?
    var onUninstallApp: ((URL) -> Void)?
    var onStateChanged: (() -> Void)?
    var onFocusZoomChanged: ((Bool) -> Void)?

    init(
        initialLayout: WorkspaceLayout? = nil,
        initialPanePaths: [String]? = nil,
        initialActivePaneIndex: Int = 0,
        syncToGlobalStorage: Bool = false,
        fallbackHomeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.layout = initialLayout ?? WorkspaceLayout(rawValue: AppStorage.workspaceLayoutRaw) ?? .four
        self.initialPanePaths = initialPanePaths
        self.initialActivePaneIndex = initialActivePaneIndex
        self.fallbackHomeDirectory = fallbackHomeDirectory
        self.syncToGlobalStorage = syncToGlobalStorage
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        self.view = rootContainer
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        savedPaneURLs = defaultInitialURLs()
        setupSplitsContainer()
        ensurePanesLoaded(upTo: layout.paneCount)
        updateVisiblePanes()
        syncPaneCanvas()
        let clampedActive = min(max(0, initialActivePaneIndex), layout.paneCount - 1)
        setActivePane(index: clampedActive, focus: true)
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
        if let monitor = activeMorphKeyMonitor { NSEvent.removeMonitor(monitor) }
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsDidChange() {
        // Backdrop is owned by the enclosing WorkspaceTabHostViewController to avoid double-layering.
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        DispatchQueue.main.async { [weak self] in
            self?.resetEqualSplits(animated: false)
        }
    }

    private func defaultInitialURLs() -> [URL] {
        let home = fallbackHomeDirectory
        let defaults = [
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Desktop"),
            home,
            home.appendingPathComponent("Downloads")
        ]

        let candidatePaths = initialPanePaths ?? (syncToGlobalStorage ? AppStorage.savedPanePaths : nil)
        if let saved = candidatePaths, !saved.isEmpty {
            return (0..<4).map { idx in
                if idx < saved.count {
                    let url = URL(fileURLWithPath: saved[idx])
                    // Do not block window creation with synchronous stat() on SMB/external volumes.
                    if url.path.hasPrefix("/Volumes/") || NetworkServerService.isRemoteVolume(url) {
                        return url
                    }
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                        return url
                    }
                }
                return defaults[idx]
            }
        }
        return defaults
    }

    private func savePanePaths() {
        for (idx, pane) in panes.enumerated() where idx < savedPaneURLs.count {
            savedPaneURLs[idx] = pane.currentDirectory
        }
        if syncToGlobalStorage {
            AppStorage.savedPanePaths = currentPanePaths
        }
        onStateChanged?()
    }

    private func updateSharedBed() {
        rootContainer.effectiveAppearance.performAsCurrentDrawingAppearance {
            rootContainer.layer?.backgroundColor = LiquidGlassTokens.SplitPane.bedTint.cgColor
        }
    }


    private func resetDividerToEqual(_ split: NSSplitView) {
        guard focusedPaneIndex == nil else { return }
        let total = split.isVertical ? split.bounds.width : split.bounds.height
        guard total > 0 else { return }
        split.setPosition(round((total - split.dividerThickness) / 2.0), ofDividerAt: 0)
        split.layoutSubtreeIfNeeded()
        syncPaneCanvas()
        FinderHaptics.alignment()
    }

    private func setupSplitsContainer() {
        topRowSplit.isVertical = true
        topRowSplit.dividerStyle = .paneSplitter
        topRowSplit.delegate = self

        bottomRowSplit.isVertical = true
        bottomRowSplit.dividerStyle = .paneSplitter
        bottomRowSplit.delegate = self

        verticalSplit.isVertical = false
        verticalSplit.dividerStyle = .paneSplitter
        verticalSplit.delegate = self
        for split in [topRowSplit, bottomRowSplit, verticalSplit] {
            split.onResetDivider = { [weak self] target in self?.resetDividerToEqual(target) }
        }
        verticalSplit.addArrangedSubview(topRowSplit)
        verticalSplit.addArrangedSubview(bottomRowSplit)
        verticalSplit.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(verticalSplit)
        rootContainer.wantsLayer = true
        updateSharedBed()
        paneCanvas.wantsLayer = true
        paneCanvas.layer?.masksToBounds = true
        view.addSubview(paneCanvas, positioned: .above, relativeTo: verticalSplit)
        rootContainer.didLayout = { [weak self] in self?.syncPaneCanvas() }
        rootContainer.appearanceChanged = { [weak self] in self?.updateSharedBed() }
        NSLayoutConstraint.activate([
            verticalSplit.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: LiquidGlassTokens.SplitPane.outerMargin),
            verticalSplit.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -LiquidGlassTokens.SplitPane.outerMargin),
            verticalSplit.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: LiquidGlassTokens.SplitPane.outerMargin),
            verticalSplit.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -LiquidGlassTokens.SplitPane.outerMargin)
        ])
    }

    /// 仅按需实例化当前布局所需的面板数量（1 / 2 / 3 / 4），避免创建从未显示的隐藏面板。
    private func ensurePanesLoaded(upTo requiredCount: Int) {
        let target = min(4, max(1, requiredCount))
        while panes.count < target {
            let idx = panes.count
            let initialURL = idx < savedPaneURLs.count
                ? savedPaneURLs[idx]
                : fallbackHomeDirectory
            let pane = FilePaneViewController(paneIndex: idx, initialURL: initialURL)
            pane.setUpdatesPaused(!isTabActive || idx >= layout.paneCount)
            pane.onActivate = { [weak self] activated in
                self?.setActivePane(index: activated.paneIndex, focus: false)
            }
            pane.onInspectionChanged = { [weak self] changedPane in
                guard let self, changedPane.paneIndex == self.activePaneIndex else { return }
                self.onInspectionChanged?(changedPane)
            }
            pane.onOpenSpaceTab = { [weak self] url in
                self?.onOpenSpaceTab?(url)
            }
            pane.onUninstallApp = { [weak self] url in
                self?.onUninstallApp?(url)
            }
            pane.onDirectoryChanged = { [weak self] changedPane, _ in
                self?.savePanePaths()
                if changedPane.paneIndex == self?.activePaneIndex {
                    self?.onActivePaneChanged?(changedPane)
                }
            }
            pane.onCycleNextPane = { [weak self] current in
                guard let self = self else { return }
                if self.focusedPaneIndex != nil {
                    self.toggleFocusMaximize(paneIndex: current.paneIndex)
                }
                let next = (current.paneIndex + 1) % self.layout.paneCount
                self.setActivePane(index: next, focus: true)
            }
            pane.onToggleFocusZoom = { [weak self] targetPane in
                self?.toggleFocusMaximize(paneIndex: targetPane.paneIndex)
            }
            addChild(pane)
            panes.append(pane)
            let slot = NSView()
            paneSlots.append(slot)
            if idx == 0 {
                topRowSplit.addArrangedSubview(slot)
            } else if idx == 1 {
                if layout == .twoVertical {
                    bottomRowSplit.insertArrangedSubview(slot, at: 0)
                } else {
                    topRowSplit.addArrangedSubview(slot)
                }
            } else {
                bottomRowSplit.addArrangedSubview(slot)
            }
            let clip = PaneClip()
            clip.isHidden = true
            paneClips.append(clip)
            paneCanvas.addSubview(clip)
            pane.view.translatesAutoresizingMaskIntoConstraints = true
            pane.view.autoresizingMask = []
            clip.addSubview(pane.view)
        }
    }

    func setFullScreenBackdrop(_ fullScreen: Bool) {
    }

    func setBackdropHidden(_ hidden: Bool) {
    }

    func setLayout(_ layout: WorkspaceLayout) {
        guard self.layout != layout else { return }
        let previousFocus = focusedPaneIndex
        let shouldAnimate = isViewLoaded && isTabActive && windowPresentationActive && view.window?.isVisible == true && !FinderMotion.shouldReduceMotion
            && verticalSplit.bounds.width > 100 && verticalSplit.bounds.height > 100
        let before = shouldAnimate ? currentPaneGeometry() : [:]
        if isViewLoaded { beginGeometryChange() }
        self.layout = layout
        focusedPaneIndex = nil
        savedSplitRatios = (nil, nil, nil)
        if syncToGlobalStorage { AppStorage.workspaceLayoutRaw = layout.rawValue }
        if isViewLoaded {
            ensurePanesLoaded(upTo: layout.paneCount)
            updateVisiblePanes(deferPause: shouldAnimate)
            setActivePane(index: min(activePaneIndex, layout.paneCount - 1), focus: false)
            resetEqualSplits(animated: false)
            finishGeometryChange(from: before, focusAnchor: previousFocus)
            activePane.focusTable()
            FinderHaptics.levelChange()
        }
        if previousFocus != nil {
            onFocusZoomChanged?(false)
        }
        onLayoutChanged?(layout)
        onStateChanged?()
    }

    func setTabActive(_ active: Bool) {
        guard isTabActive != active else { return }
        isTabActive = active
        if isViewLoaded {
            clearMorphOverlay()
            updateVisiblePanes()
            syncPaneCanvas()
        }
    }

    func setPresentationActive(_ active: Bool) {
        guard windowPresentationActive != active else { return }
        windowPresentationActive = active
        guard isViewLoaded else { return }
        if !active { clearMorphOverlay() }
        syncPaneCanvas()
    }

    func toggleFocusMaximize(paneIndex: Int) {
        guard layout.paneCount > 1, paneIndex >= 0, paneIndex < min(layout.paneCount, panes.count) else { return }
        let wasFocused = focusedPaneIndex != nil
        let canAnimate = isTabActive && windowPresentationActive && view.window?.isVisible == true && !FinderMotion.shouldReduceMotion
            && verticalSplit.bounds.height > 100 && verticalSplit.bounds.width > 100
        let before = canAnimate ? currentPaneGeometry() : [:]
        beginGeometryChange()
        if focusedPaneIndex == paneIndex {
            focusedPaneIndex = nil
            updateVisiblePanes(deferPause: canAnimate)
            applySavedSplitPositions()
        } else {
            if focusedPaneIndex == nil { captureCurrentSplitRatios() }
            focusedPaneIndex = paneIndex
            setActivePane(index: paneIndex, focus: false)
            updateVisiblePanes(deferPause: canAnimate)
        }
        finishGeometryChange(from: before, focusAnchor: paneIndex)
        activePane.focusTable()
        FinderHaptics.tap()
        let isFocused = focusedPaneIndex != nil
        if isFocused != wasFocused {
            onFocusZoomChanged?(isFocused)
        }
    }

    // MARK: - Persistent live pane geometry

    private struct PaneGeometry {
        var rect: CGRect
        var opacity: Float
    }

    private func targetPaneFrames() -> [Int: CGRect] {
        var frames: [Int: CGRect] = [:]
        for (idx, slot) in paneSlots.enumerated() {
            guard !slot.isHidden, slot.superview?.isHidden != true else { continue }
            let rect = paneCanvas.convert(slot.bounds, from: slot)
            guard rect.width > 1, rect.height > 1 else { continue }
            frames[idx] = rect
        }
        return frames
    }

    private func currentPaneGeometry() -> [Int: PaneGeometry] {
        // Presentation geometry and opacity are cheap scalar reads; never rasterize.
        var result: [Int: PaneGeometry] = [:]
        for (idx, clip) in paneClips.enumerated() where !clip.isHidden {
            let layer = clip.layer
            let presented = isMorphing ? layer?.presentation() : nil
            // An immediate reverse can arrive before the previous transaction has reached
            // the render server. Retain just its initial scalars, not a texture.
            if isMorphing, let initial = morphInitialGeometry[idx],
               presented == nil || CACurrentMediaTime() - morphCommittedAt < 1.0 / 120.0 {
                result[idx] = initial
                continue
            }
            let rect: CGRect
            if let presented, let layer {
                // Match AppKit coordinates even when its backing layer uses a different Y orientation.
                let dy = presented.frame.midY - layer.frame.midY
                let sameY = layer.superlayer?.isGeometryFlipped == paneCanvas.isFlipped
                rect = CGRect(x: clip.frame.midX + presented.frame.midX - layer.frame.midX - presented.frame.width / 2,
                              y: clip.frame.midY + (sameY ? dy : -dy) - presented.frame.height / 2,
                              width: presented.frame.width, height: presented.frame.height)
            } else { rect = clip.frame }
            result[idx] = PaneGeometry(rect: rect, opacity: presented?.opacity ?? layer?.opacity ?? 1)
        }
        return result
    }

    private func beginGeometryChange() {
        updatingGeometry = true
        // The caller has already retained presentation values for reversals. Don't snap
        // views to the previous target or pause outgoing data between successive gestures.
        removeMorphAnimations()
    }

    private func finishGeometryChange(from before: [Int: PaneGeometry], focusAnchor: Int?) {
        view.layoutSubtreeIfNeeded()
        paneCanvas.frame = verticalSplit.frame
        updatingGeometry = false
        let target = targetPaneFrames()
        if !before.isEmpty, !target.isEmpty {
            runLiveMorph(from: before, to: target, focusAnchor: focusAnchor)
        } else {
            clearMorphOverlay()
        }
    }

    private func removeMorphAnimations(clearSpringTracks: Bool = false) {
        morphTransitionGeneration &+= 1
        for clip in paneClips {
            guard let layer = clip.layer else { continue }
            layer.removeAnimation(forKey: "fx.panePos")
            layer.removeAnimation(forKey: "fx.panePos.x")
            layer.removeAnimation(forKey: "fx.panePos.y")
            layer.removeAnimation(forKey: "fx.paneBounds")
            layer.removeAnimation(forKey: "fx.paneBounds.w")
            layer.removeAnimation(forKey: "fx.paneBounds.h")
            layer.removeAnimation(forKey: "fx.paneOpacity")
            if clearSpringTracks {
                FinderMotion.clearSpringTracks(for: layer)
            }
        }
        if let monitor = activeMorphKeyMonitor {
            NSEvent.removeMonitor(monitor)
            activeMorphKeyMonitor = nil
        }
        activeMorphShieldView?.onInterrupt = nil
        activeMorphShieldView?.removeFromSuperview()
        activeMorphShieldView = nil
        isMorphing = false
        morphInitialGeometry.removeAll(keepingCapacity: true)
        verticalSplit.alphaValue = shouldShowSplitDividers ? 1 : 0
        setDividerHandlesHidden(false)
    }

    private func setDividerHandlesHidden(_ hidden: Bool) {
        topRowSplit.setHandlesHidden(hidden)
        bottomRowSplit.setHandlesHidden(hidden)
        verticalSplit.setHandlesHidden(hidden)
    }

    private var shouldShowSplitDividers: Bool {
        focusedPaneIndex == nil && layout.paneCount > 1
    }

    private func clearMorphOverlay() {
        removeMorphAnimations(clearSpringTracks: true)
        syncPaneCanvas()
        syncPaneUpdates()
    }

    private func syncPaneUpdates(deferPause: Bool = false) {
        for (idx, pane) in panes.enumerated() {
            let pause = !isTabActive || idx >= layout.paneCount
            if deferPause && pause && !paneClips[idx].isHidden && isTabActive { continue }
            pane.setUpdatesPaused(pause)
        }
    }

    private func syncPaneCanvas() {
        guard !updatingGeometry, !isMorphing else { return }
        updatingGeometry = true
        defer { updatingGeometry = false }
        verticalSplit.alphaValue = shouldShowSplitDividers ? 1 : 0
        if paneCanvas.frame != verticalSplit.frame { paneCanvas.frame = verticalSplit.frame }
        let target = targetPaneFrames()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (idx, clip) in paneClips.enumerated() {
            if let layer = clip.layer {
                if layer.opacity != 1 { layer.opacity = 1 }
                if layer.zPosition != 0 { layer.zPosition = 0 }
                if layer.cornerRadius != LiquidGlassTokens.SplitPane.cornerRadius {
                    layer.cornerRadius = LiquidGlassTokens.SplitPane.cornerRadius
                }
                layer.cornerCurve = .continuous
            }
            guard let rect = target[idx] else {
                clip.isHidden = true
                panes[idx].setPresentationActive(false)
                continue
            }
            clip.isHidden = false
            if clip.frame != rect { clip.frame = rect }
            let content = CGRect(origin: .zero, size: rect.size)
            if panes[idx].view.frame != content { panes[idx].view.frame = content }
            panes[idx].setPresentationActive(isTabActive && windowPresentationActive)
        }
        CATransaction.commit()
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        if isMorphing && !updatingGeometry { clearMorphOverlay() }
        else { syncPaneCanvas() }
    }

    private func isInBottomRow(_ paneIndex: Int) -> Bool {
        layout == .twoVertical ? paneIndex == 1 : paneIndex >= 2
    }

    private func syncSlotPlacement() {
        guard paneSlots.count > 1 else { return }
        let slot1 = paneSlots[1]
        if layout == .twoVertical {
            if slot1.superview !== bottomRowSplit {
                if slot1.superview === topRowSplit {
                    topRowSplit.removeArrangedSubview(slot1)
                    slot1.removeFromSuperview()
                }
                bottomRowSplit.insertArrangedSubview(slot1, at: 0)
            }
        } else {
            if slot1.superview !== topRowSplit {
                if slot1.superview === bottomRowSplit {
                    bottomRowSplit.removeArrangedSubview(slot1)
                    slot1.removeFromSuperview()
                }
                topRowSplit.addArrangedSubview(slot1)
            }
        }
    }

    private func collapsedEdgeRect(for paneIndex: Int, baseRect: CGRect, containerBounds: CGRect, focusAnchor: Int?) -> CGRect {
        // In flipped pane-canvas coordinates: y=0 is top row, y=maxY is bottom row.
        if let anchor = focusAnchor, anchor != paneIndex {
            let sameRow = isInBottomRow(paneIndex) == isInBottomRow(anchor)
            if sameRow {
                if paneIndex < anchor {
                    return CGRect(x: containerBounds.minX, y: baseRect.minY, width: 0, height: baseRect.height)
                } else {
                    return CGRect(x: containerBounds.maxX, y: baseRect.minY, width: 0, height: baseRect.height)
                }
            } else if !isInBottomRow(paneIndex) {
                return CGRect(x: baseRect.minX, y: containerBounds.minY, width: baseRect.width, height: 0)
            } else {
                return CGRect(x: baseRect.minX, y: containerBounds.maxY, width: baseRect.width, height: 0)
            }
        }

        // Layout switching: collapse bottom-row panes downward, right panes rightward.
        if isInBottomRow(paneIndex) {
            if paneIndex == 3, layout == .three {
                return CGRect(x: containerBounds.maxX, y: baseRect.minY, width: 0, height: baseRect.height)
            }
            return CGRect(x: baseRect.minX, y: containerBounds.maxY, width: baseRect.width, height: 0)
        }
        if paneIndex == 1 {
            return CGRect(x: containerBounds.maxX, y: baseRect.minY, width: 0, height: baseRect.height)
        }
        return CGRect(x: containerBounds.minX, y: baseRect.minY, width: 0, height: baseRect.height)
    }

    private func runLiveMorph(from before: [Int: PaneGeometry], to after: [Int: CGRect], focusAnchor: Int?) {
        let containerBounds = paneCanvas.bounds
        guard containerBounds.width > 10, containerBounds.height > 10 else { clearMorphOverlay(); return }
        isMorphing = true
        // Keep the split view (and the clean glass channel) visible; only the pill
        // handles hide during the morph so destination handles never sit in moving gaps.
        setDividerHandlesHidden(true)
        morphTransitionGeneration &+= 1
        let gen = morphTransitionGeneration
        let shield = MotionTransitionShieldView(frame: paneCanvas.frame)
        shield.autoresizingMask = [.width, .height]
        rootContainer.addSubview(shield, positioned: .above, relativeTo: paneCanvas)
        activeMorphShieldView = shield
        shield.onInterrupt = { [weak self] in
            guard let self, self.morphTransitionGeneration == gen else { return }
            self.clearMorphOverlay()
        }
        activeMorphKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.view.window, self.morphTransitionGeneration == gen else { return event }
            self.clearMorphOverlay()
            return event
        }
        let duration: CFTimeInterval = 0.28
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.morphTransitionGeneration == gen else { return }
            self.clearMorphOverlay()
        }
        for idx in Set(before.keys).union(after.keys).sorted() {
            let previous = before[idx]
            let destination = after[idx]
            guard let base = previous?.rect ?? destination else { continue }
            let collapsed = collapsedEdgeRect(for: idx, baseRect: base, containerBounds: containerBounds, focusAnchor: focusAnchor)
            let start = previous?.rect ?? collapsed
            let finish = destination ?? collapsed
            let clip = paneClips[idx]
            clip.isHidden = false
            // Incoming focus-hidden panes may have one deferred directory revision.
            if destination != nil { panes[idx].setPresentationActive(isTabActive && windowPresentationActive) }
            // Keep a real unscaled pane at a stable size for the duration. Only its
            // clipping bounds and position animate, so text and native glass never stretch.
            let size = CGSize(width: max(start.width, finish.width, 1), height: max(start.height, finish.height, 1))
            let content = CGRect(origin: .zero, size: size)
            if panes[idx].view.frame != content { panes[idx].view.frame = content }
            // A disappearing view retains at least a one-point model frame while animating to zero.
            let model = CGRect(x: finish.minX, y: finish.minY, width: max(1, finish.width), height: max(1, finish.height))
            clip.frame = model
            guard let layer = clip.layer else { continue }
            layer.cornerRadius = LiquidGlassTokens.SplitPane.cornerRadius
            layer.cornerCurve = .continuous
            layer.zPosition = idx == focusAnchor ? 20 : (destination == nil ? 5 : previous == nil ? 8 : 10)
            let endOpacity: Float = destination == nil ? 0 : 1
            layer.opacity = endOpacity
            let startOpacity = previous?.opacity ?? 0
            morphInitialGeometry[idx] = PaneGeometry(rect: start, opacity: startOpacity)
            let sameY = layer.superlayer?.isGeometryFlipped == paneCanvas.isFlipped
            func position(_ rect: CGRect) -> CGPoint {
                CGPoint(x: layer.position.x + rect.midX - model.midX,
                        y: layer.position.y + (sameY ? 1 : -1) * (rect.midY - model.midY))
            }
            FinderMotion.animateSpringPoint(
                layer: layer,
                fallbackFrom: position(start),
                to: position(finish),
                preset: .snappy,
                animationKeyPrefix: "fx.panePos",
                durationLimit: duration, preferFallbackFrom: true
            )
            FinderMotion.animateSpringSize(
                layer: layer,
                fallbackFrom: start.size,
                to: finish.size,
                preset: .snappy,
                animationKeyPrefix: "fx.paneBounds",
                durationLimit: duration, preferFallbackFrom: true
            )
            if startOpacity != endOpacity {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = startOpacity
                fade.toValue = endOpacity
                fade.duration = duration
                fade.timingFunction = FinderMotion.Timing.easeOut
                layer.add(fade, forKey: "fx.paneOpacity")
            }
        }
        morphCommittedAt = CACurrentMediaTime()
        CATransaction.commit()
    }

    private func captureCurrentSplitRatios() {
        let vSpan = max(1, verticalSplit.bounds.height - verticalSplit.dividerThickness)
        let tSpan = max(1, topRowSplit.bounds.width - topRowSplit.dividerThickness)
        let bSpan = max(1, bottomRowSplit.bounds.width - bottomRowSplit.dividerThickness)
        let vRatio: CGFloat? = (verticalSplit.bounds.height > 100 && layout.hasBottomRow && !bottomRowSplit.isHidden)
            ? min(max(topRowSplit.frame.height / vSpan, 0), 1) : nil
        let tRatio: CGFloat? = (topRowSplit.bounds.width > 100 && layout.hasTopRowSplit && panes.count > 1 && !paneSlots[1].isHidden)
            ? min(max(paneSlots[0].frame.width / tSpan, 0), 1) : nil
        let bRatio: CGFloat? = (bottomRowSplit.bounds.width > 100 && layout.hasBottomRowSplit && panes.count > 3 && !paneSlots[3].isHidden)
            ? min(max(paneSlots[2].frame.width / bSpan, 0), 1) : nil
        savedSplitRatios = (vRatio, tRatio, bRatio)
    }

    private func applySavedSplitPositions() {
        if layout.hasBottomRow {
            let vSpan = max(0, verticalSplit.bounds.height - verticalSplit.dividerThickness)
            let ratio = savedSplitRatios.vertical ?? 0.5
            verticalSplit.setPosition(min(max(round(vSpan * ratio), 0), vSpan), ofDividerAt: 0)
        }
        if layout.hasTopRowSplit && panes.count > 1 {
            let tSpan = max(0, topRowSplit.bounds.width - topRowSplit.dividerThickness)
            let ratio = savedSplitRatios.top ?? 0.5
            topRowSplit.setPosition(min(max(round(tSpan * ratio), 0), tSpan), ofDividerAt: 0)
        }
        if layout.hasBottomRowSplit && panes.count > 3 {
            let bSpan = max(0, bottomRowSplit.bounds.width - bottomRowSplit.dividerThickness)
            let ratio = savedSplitRatios.bottom ?? 0.5
            bottomRowSplit.setPosition(min(max(round(bSpan * ratio), 0), bSpan), ofDividerAt: 0)
        }
    }

    private func updateVisiblePanes(deferPause: Bool = false) {
        let wasUpdating = updatingGeometry
        updatingGeometry = true
        syncSlotPlacement()
        if let focused = focusedPaneIndex, layout.paneCount > 1, focused < min(layout.paneCount, panes.count) {
            let inBottom = isInBottomRow(focused)
            topRowSplit.isHidden = inBottom
            bottomRowSplit.isHidden = !inBottom
            for (idx, slot) in paneSlots.enumerated() { slot.isHidden = idx != focused }
        } else {
            focusedPaneIndex = nil
            topRowSplit.isHidden = false
            bottomRowSplit.isHidden = !layout.hasBottomRow
            for (idx, slot) in paneSlots.enumerated() { slot.isHidden = idx >= layout.paneCount }
        }
        topRowSplit.adjustSubviews()
        bottomRowSplit.adjustSubviews()
        verticalSplit.adjustSubviews()
        if !isMorphing {
            verticalSplit.alphaValue = shouldShowSplitDividers ? 1 : 0
        }
        topRowSplit.needsDisplay = true
        bottomRowSplit.needsDisplay = true
        verticalSplit.needsDisplay = true
        syncFocusZoomStates()
        syncPaneFocusRecession()
        syncPaneUpdates(deferPause: deferPause)
        updatingGeometry = wasUpdating
        syncPaneCanvas()
    }

    private func syncFocusZoomStates() {
        let canZoom = layout.paneCount > 1
        for (idx, pane) in panes.enumerated() {
            pane.setFocusZoomState(visible: canZoom, maximized: focusedPaneIndex == idx)
        }
    }

    private func syncPaneFocusRecession() {
        let shouldRecedeInactive = layout.paneCount > 1 && focusedPaneIndex == nil
        for (idx, pane) in panes.enumerated() {
            pane.isInactiveReceded = shouldRecedeInactive && (idx != activePaneIndex)
        }
    }

    func setActivePane(index: Int, focus: Bool) {
        guard index >= 0 && index < min(layout.paneCount, panes.count) else { return }
        let changed = (activePaneIndex != index)
        activePaneIndex = index
        for (i, pane) in panes.enumerated() {
            pane.isActivePane = (i == index)
        }
        syncPaneFocusRecession()
        if focus {
            panes[index].focusTable()
        }
        onActivePaneChanged?(panes[index])
        if changed {
            onStateChanged?()
        }
    }

    func resetEqualSplits(animated: Bool = false) {
        guard focusedPaneIndex == nil else { return }
        let totalHeight = verticalSplit.bounds.height
        let totalWidth = verticalSplit.bounds.width
        guard totalHeight > 100, totalWidth > 100 else { return }

        let applyPositions = {
            if self.layout.hasBottomRow { self.verticalSplit.setPosition(totalHeight / 2, ofDividerAt: 0) }
            if self.layout.hasTopRowSplit && self.panes.count > 1 { self.topRowSplit.setPosition(totalWidth / 2, ofDividerAt: 0) }
            if self.layout.hasBottomRowSplit && self.panes.count > 3 { self.bottomRowSplit.setPosition(totalWidth / 2, ofDividerAt: 0) }
        }

        if animated && !FinderMotion.shouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = FinderMotion.Duration.standard
                ctx.timingFunction = FinderMotion.Timing.easeOutExpo
                ctx.allowsImplicitAnimation = true
                applyPositions()
            }
        } else {
            applyPositions()
        }
    }

    // MARK: - NSSplitViewDelegate (Divider Visibility + 50% Magnetic Snap + Tactile Haptic)

    func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        guard focusedPaneIndex == nil else { return true }
        return splitView.arrangedSubviews.filter { !$0.isHidden }.count < 2
    }

    func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {
        if self.splitView(splitView, shouldHideDividerAt: dividerIndex) {
            return .zero
        }
        // Keep divider gestures within the real reserved gutter.
        return drawnRect
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let total = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        guard total > 400 else { return proposedMinimumPosition }
        return max(proposedMinimumPosition, 180)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let total = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        guard total > 400 else { return proposedMaximumPosition }
        return min(proposedMaximumPosition, total - 180)
    }

    func splitView(_ splitView: NSSplitView, constrainSplitPosition proposedPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        guard focusedPaneIndex == nil, dividerIndex == 0, splitView.arrangedSubviews.count >= 2 else {
            return proposedPosition
        }
        guard !splitView.arrangedSubviews[0].isHidden && !splitView.arrangedSubviews[1].isHidden else {
            return proposedPosition
        }
        let total = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        guard total > 240 else { return proposedPosition }

        let midpoint = round((total - splitView.dividerThickness) / 2.0)
        let snapThreshold: CGFloat = 10.0
        let key = ObjectIdentifier(splitView)

        if abs(proposedPosition - midpoint) <= snapThreshold {
            if !snappedDividers.contains(key) {
                snappedDividers.insert(key)
                FinderHaptics.alignment()
            }
            return midpoint
        } else {
            snappedDividers.remove(key)
            return proposedPosition
        }
    }

    func refreshAllPanes() {
        visiblePanes.forEach { $0.refreshDirectory() }
    }

    func setAllPanesShowHiddenFiles(_ show: Bool) {
        panes.forEach { $0.setShowHiddenFiles(show) }
    }
}
