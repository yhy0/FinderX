import AppKit
import Foundation

enum WorkspaceLayout: Int, CaseIterable {
    case one = 1
    case two = 2
    case three
    case four

    var title: String {
        switch self {
        case .one: return L("一分区", "One Pane")
        case .two: return L("二分区", "Two Panes")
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
        case .three:
            let image = NSImage(size: NSSize(width: 17, height: 15), flipped: false) { rect in
                let border = rect.insetBy(dx: 1.2, dy: 1.8)
                let lines = NSBezierPath(roundedRect: border, xRadius: 2, yRadius: 2)
                lines.move(to: NSPoint(x: border.minX, y: border.midY))
                lines.line(to: NSPoint(x: border.maxX, y: border.midY))
                lines.move(to: NSPoint(x: border.midX, y: border.midY))
                lines.line(to: NSPoint(x: border.midX, y: border.maxY))
                lines.lineWidth = 1.3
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
    private let syncToGlobalStorage: Bool
    private var isTabActive = true

    private let rootContainer = NSView()
    private let verticalSplit = NSSplitView()
    private let topRowSplit = NSSplitView()
    private let bottomRowSplit = NSSplitView()

    private(set) var panes: [FilePaneViewController] = []
    private(set) var activePaneIndex: Int = 0
    private(set) var focusedPaneIndex: Int?
    private var savedSplitRatios: (vertical: CGFloat?, top: CGFloat?, bottom: CGFloat?) = (nil, nil, nil)
    private var snappedDividers: Set<ObjectIdentifier> = []
    private var morphTransitionGeneration = 0
    private var activeMorphShieldView: MorphTransitionShieldView?
    private weak var activeMorphHostLayer: CALayer?
    private var activeMorphPaneLayers: [Int: CALayer] = [:]

    /// Intercepts mouse/scroll hit-testing above `verticalSplit` during snapshot morphs so
    /// clicks cannot leak into the invisible post-transition layout.
    private final class MorphTransitionShieldView: NSView {
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { false }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let localPoint = convert(point, from: superview)
            return bounds.contains(localPoint) ? self : nil
        }

        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {}
        override func rightMouseDown(with event: NSEvent) {}
        override func rightMouseUp(with event: NSEvent) {}
        override func otherMouseDown(with event: NSEvent) {}
        override func otherMouseUp(with event: NSEvent) {}
        override func scrollWheel(with event: NSEvent) {}
    }

    var activePane: FilePaneViewController {
        if panes.isEmpty { _ = self.view }
        let safeIdx = min(max(0, activePaneIndex), max(0, panes.count - 1))
        return panes[safeIdx]
    }

    var currentPanePaths: [String] {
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
        panes.prefix(min(layout.rawValue, panes.count))
    }

    var onLayoutChanged: ((WorkspaceLayout) -> Void)?
    var onInspectionChanged: ((FilePaneViewController) -> Void)?
    var onActivePaneChanged: ((FilePaneViewController) -> Void)?
    var onOpenSpaceTab: ((URL) -> Void)?
    var onUninstallApp: ((URL) -> Void)?
    var onStateChanged: (() -> Void)?

    init(
        initialLayout: WorkspaceLayout? = nil,
        initialPanePaths: [String]? = nil,
        initialActivePaneIndex: Int = 0,
        syncToGlobalStorage: Bool = false
    ) {
        self.layout = initialLayout ?? WorkspaceLayout(rawValue: AppStorage.workspaceLayoutRaw) ?? .four
        self.initialPanePaths = initialPanePaths
        self.initialActivePaneIndex = initialActivePaneIndex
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
        ensurePanesLoaded(upTo: layout.rawValue)
        updateVisiblePanes()
        let clampedActive = min(max(0, initialActivePaneIndex), layout.rawValue - 1)
        setActivePane(index: clampedActive, focus: true)
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange), name: .appSettingsDidChange, object: nil
        )
    }

    deinit {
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
        let home = FileManager.default.homeDirectoryForCurrentUser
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

    private func setupSplitsContainer() {
        topRowSplit.isVertical = true
        topRowSplit.dividerStyle = .thin
        topRowSplit.delegate = self

        bottomRowSplit.isVertical = true
        bottomRowSplit.dividerStyle = .thin
        bottomRowSplit.delegate = self

        verticalSplit.isVertical = false
        verticalSplit.dividerStyle = .thin
        verticalSplit.delegate = self
        verticalSplit.addArrangedSubview(topRowSplit)
        verticalSplit.addArrangedSubview(bottomRowSplit)
        verticalSplit.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(verticalSplit)
        NSLayoutConstraint.activate([
            verticalSplit.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            verticalSplit.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            verticalSplit.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            verticalSplit.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    /// 仅按需实例化当前布局所需的面板数量（1 / 2 / 3 / 4），避免创建从未显示的隐藏面板。
    private func ensurePanesLoaded(upTo requiredCount: Int) {
        let target = min(4, max(1, requiredCount))
        while panes.count < target {
            let idx = panes.count
            let initialURL = idx < savedPaneURLs.count
                ? savedPaneURLs[idx]
                : FileManager.default.homeDirectoryForCurrentUser
            let pane = FilePaneViewController(paneIndex: idx, initialURL: initialURL)
            pane.setUpdatesPaused(!isTabActive || idx >= layout.rawValue)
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
                let next = (current.paneIndex + 1) % self.layout.rawValue
                self.setActivePane(index: next, focus: true)
            }
            pane.onToggleFocusZoom = { [weak self] targetPane in
                self?.toggleFocusMaximize(paneIndex: targetPane.paneIndex)
            }
            addChild(pane)
            panes.append(pane)
            if idx < 2 {
                topRowSplit.addArrangedSubview(pane.view)
            } else {
                bottomRowSplit.addArrangedSubview(pane.view)
            }
        }
    }

    func setFullScreenBackdrop(_ fullScreen: Bool) {
    }

    func setBackdropHidden(_ hidden: Bool) {
    }

    func setLayout(_ layout: WorkspaceLayout) {
        guard self.layout != layout else { return }
        let previousFocus = focusedPaneIndex
        let shouldAnimate = isViewLoaded && !FinderMotion.shouldReduceMotion
            && verticalSplit.bounds.width > 100 && verticalSplit.bounds.height > 100

        let beforeState = shouldAnimate ? captureMorphState() : nil
        clearMorphOverlay()

        self.layout = layout
        focusedPaneIndex = nil
        savedSplitRatios = (nil, nil, nil)
        if syncToGlobalStorage {
            AppStorage.workspaceLayoutRaw = layout.rawValue
        }
        if isViewLoaded {
            ensurePanesLoaded(upTo: layout.rawValue)
            updateVisiblePanes()
            setActivePane(index: min(activePaneIndex, layout.rawValue - 1), focus: true)
            resetEqualSplits(animated: false)
            view.layoutSubtreeIfNeeded()
            if let beforeState {
                runSnapshotMorph(from: beforeState, focusAnchor: previousFocus)
            }
            FinderHaptics.levelChange()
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
        }
    }

    func toggleFocusMaximize(paneIndex: Int) {
        guard layout.rawValue > 1, paneIndex >= 0, paneIndex < min(layout.rawValue, panes.count) else { return }
        let canAnimate = !FinderMotion.shouldReduceMotion
            && verticalSplit.bounds.height > 100 && verticalSplit.bounds.width > 100

        let beforeState = canAnimate ? captureMorphState() : nil
        let wasAnimating = activeMorphHostLayer != nil
        clearMorphOverlay()

        if focusedPaneIndex == paneIndex {
            // Restore from focused pane back to exact saved multi-pane split ratios
            focusedPaneIndex = nil
            updateVisiblePanes()
            applySavedSplitPositions()
            view.layoutSubtreeIfNeeded()
            if let beforeState {
                runSnapshotMorph(from: beforeState, focusAnchor: paneIndex)
            }
            FinderHaptics.tap()
        } else {
            // Maximize paneIndex without pausing or tearing down sibling pane state
            if focusedPaneIndex == nil && !wasAnimating {
                captureCurrentSplitRatios()
            }
            focusedPaneIndex = paneIndex
            setActivePane(index: paneIndex, focus: true)
            updateVisiblePanes()
            view.layoutSubtreeIfNeeded()
            if let beforeState {
                runSnapshotMorph(from: beforeState, focusAnchor: paneIndex)
            }
            FinderHaptics.tap()
        }
    }

    // MARK: - Unified Snapshot Shared-Element Morph (Focus Zoom & 1/2/3/4 Layout Switching)

    private struct PaneMorphState {
        var frames: [Int: CGRect]
        var snapshots: [Int: CGImage]
    }

    private func captureMorphState() -> PaneMorphState {
        var frames: [Int: CGRect] = [:]
        var snapshots: [Int: CGImage] = [:]

        // If a morph is already mid-flight, continue seamlessly from its current presentation frames.
        if activeMorphHostLayer != nil, !activeMorphPaneLayers.isEmpty {
            for (idx, layer) in activeMorphPaneLayers {
                let rect = (layer.presentation() ?? layer).frame
                guard rect.width > 1 || rect.height > 1 else { continue }
                frames[idx] = rect
                if let img = captureLayerSnapshot(layer) {
                    snapshots[idx] = img
                }
            }
            if !frames.isEmpty {
                return PaneMorphState(frames: frames, snapshots: snapshots)
            }
        }

        for (idx, pane) in panes.enumerated() {
            guard !pane.view.isHidden, pane.view.superview?.isHidden != true else { continue }
            let rect = verticalSplit.convert(pane.view.bounds, from: pane.view)
            guard rect.width > 4, rect.height > 4 else { continue }
            frames[idx] = rect
            if let img = captureViewSnapshot(pane.view) {
                snapshots[idx] = img
            }
        }
        return PaneMorphState(frames: frames, snapshots: snapshots)
    }

    private func captureViewSnapshot(_ target: NSView) -> CGImage? {
        let bounds = target.bounds
        guard bounds.width > 2, bounds.height > 2 else { return nil }
        guard let rep = target.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        target.cacheDisplay(in: bounds, to: rep)
        return rep.cgImage
    }

    private func captureLayerSnapshot(_ target: CALayer) -> CGImage? {
        let pres = target.presentation() ?? target
        let size = pres.bounds.size
        guard size.width > 2, size.height > 2 else { return nil }
        let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let w = max(1, Int(ceil(size.width * scale)))
        let h = max(1, Int(ceil(size.height * scale)))
        guard let ctx = CGContext(
            data: nil, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        if pres.isGeometryFlipped {
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: scale, y: -scale)
        } else {
            ctx.scaleBy(x: scale, y: scale)
        }
        pres.render(in: ctx)
        return ctx.makeImage()
    }

    private func clearMorphOverlay() {
        morphTransitionGeneration &+= 1
        activeMorphHostLayer?.removeAllAnimations()
        activeMorphPaneLayers.values.forEach { $0.removeAllAnimations() }
        activeMorphPaneLayers.removeAll()
        activeMorphShieldView?.removeFromSuperview()
        activeMorphShieldView = nil
        activeMorphHostLayer = nil
        verticalSplit.alphaValue = 1.0
    }

    private func collapsedEdgeRect(for paneIndex: Int, baseRect: CGRect, containerBounds: CGRect, focusAnchor: Int?) -> CGRect {
        // In flipped verticalSplit coordinates: y=0 is top row, y=maxY is bottom row.
        if let anchor = focusAnchor, anchor != paneIndex {
            let sameRow = (paneIndex < 2) == (anchor < 2)
            if sameRow {
                if paneIndex < anchor {
                    return CGRect(x: containerBounds.minX, y: baseRect.minY, width: 0, height: baseRect.height)
                } else {
                    return CGRect(x: containerBounds.maxX, y: baseRect.minY, width: 0, height: baseRect.height)
                }
            } else if paneIndex < 2 {
                return CGRect(x: baseRect.minX, y: containerBounds.minY, width: baseRect.width, height: 0)
            } else {
                return CGRect(x: baseRect.minX, y: containerBounds.maxY, width: baseRect.width, height: 0)
            }
        }

        // Layout switching (1 <-> 2 <-> 3 <-> 4): collapse bottom row downward, right panes rightward.
        if paneIndex >= 2 {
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

    private func runSnapshotMorph(from before: PaneMorphState, focusAnchor: Int?) {
        let after = captureMorphState()
        // If any visible pane failed snapshot capture, fall back immediately to the live layout
        // without hiding `verticalSplit` or playing a blank transition.
        guard !before.frames.isEmpty,
              !after.frames.isEmpty,
              before.frames.keys.allSatisfy({ before.snapshots[$0] != nil }),
              after.frames.keys.allSatisfy({ after.snapshots[$0] != nil }) else {
            return
        }

        let containerBounds = verticalSplit.bounds
        guard containerBounds.width > 10, containerBounds.height > 10 else { return }

        let shieldView = MorphTransitionShieldView(frame: verticalSplit.frame)
        shieldView.autoresizingMask = [.width, .height]
        shieldView.wantsLayer = true
        guard let host = shieldView.layer else { return }
        host.isGeometryFlipped = verticalSplit.isFlipped
        host.masksToBounds = true
        host.zPosition = 40

        morphTransitionGeneration &+= 1
        let gen = morphTransitionGeneration

        rootContainer.addSubview(shieldView, positioned: .above, relativeTo: verticalSplit)
        activeMorphShieldView = shieldView
        activeMorphHostLayer = host
        activeMorphPaneLayers.removeAll()

        // Hide live splitView during the 0.28s morph while `shieldView` intercepts pointer/scroll
        // events above it so clipped snapshots glide cleanly without hit-testing leaks.
        verticalSplit.alphaValue = 0.0

        let allIndices = Set(before.frames.keys).union(after.frames.keys).sorted()
        let duration: CFTimeInterval = 0.28
        let timing = FinderMotion.Timing.easeOutExpo

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.morphTransitionGeneration == gen else { return }
            self.verticalSplit.alphaValue = 1.0
            self.activeMorphPaneLayers.removeAll()
            self.activeMorphShieldView?.removeFromSuperview()
            self.activeMorphShieldView = nil
            self.activeMorphHostLayer = nil
        }

        for idx in allIndices {
            let fromRect = before.frames[idx]
            let toRect = after.frames[idx]
            let fromImg = before.snapshots[idx]
            let toImg = after.snapshots[idx]

            let startRect: CGRect
            let endRect: CGRect
            let startOpacity: Float
            let endOpacity: Float
            let zPos: CGFloat

            if let f = fromRect, let t = toRect {
                startRect = f
                endRect = t
                startOpacity = 1.0
                endOpacity = 1.0
                zPos = (idx == focusAnchor) ? 20 : 10
            } else if let f = fromRect {
                startRect = f
                endRect = collapsedEdgeRect(for: idx, baseRect: f, containerBounds: containerBounds, focusAnchor: focusAnchor)
                startOpacity = 1.0
                endOpacity = 0.0
                zPos = 5
            } else if let t = toRect {
                startRect = collapsedEdgeRect(for: idx, baseRect: t, containerBounds: containerBounds, focusAnchor: focusAnchor)
                endRect = t
                startOpacity = 0.0
                endOpacity = 1.0
                zPos = 8
            } else {
                continue
            }

            let clipLayer = CALayer()
            clipLayer.isGeometryFlipped = host.isGeometryFlipped
            clipLayer.masksToBounds = true
            clipLayer.cornerRadius = 9
            clipLayer.cornerCurve = .continuous
            clipLayer.zPosition = zPos
            clipLayer.frame = endRect
            clipLayer.opacity = endOpacity

            // Pin full-size snapshot inside the clipping container so shrinking/expanding clips
            // smoothly instead of stretching text or triggering Auto Layout reflow.
            if let fromImg {
                let outLayer = CALayer()
                let baseSize = fromRect?.size ?? endRect.size
                outLayer.frame = CGRect(origin: .zero, size: baseSize)
                outLayer.contents = fromImg
                outLayer.contentsGravity = .resize
                outLayer.opacity = (toImg != nil) ? 0.0 : 1.0
                clipLayer.addSublayer(outLayer)
                if toImg != nil {
                    let fadeOut = CABasicAnimation(keyPath: "opacity")
                    fadeOut.fromValue = 1.0
                    fadeOut.toValue = 0.0
                    fadeOut.duration = duration * 0.72
                    fadeOut.timingFunction = FinderMotion.Timing.easeOut
                    outLayer.add(fadeOut, forKey: "fx.paneOutFade")
                }
            }
            if let toImg {
                let inLayer = CALayer()
                let targetSize = toRect?.size ?? startRect.size
                inLayer.frame = CGRect(origin: .zero, size: targetSize)
                inLayer.contents = toImg
                inLayer.contentsGravity = .resize
                inLayer.opacity = 1.0
                clipLayer.addSublayer(inLayer)
                if fromImg != nil {
                    let fadeIn = CABasicAnimation(keyPath: "opacity")
                    fadeIn.fromValue = 0.0
                    fadeIn.toValue = 1.0
                    fadeIn.duration = duration * 0.78
                    fadeIn.timingFunction = FinderMotion.Timing.easeOut
                    inLayer.add(fadeIn, forKey: "fx.paneInFade")
                }
            }

            host.addSublayer(clipLayer)
            activeMorphPaneLayers[idx] = clipLayer

            let startBounds = CGRect(origin: .zero, size: startRect.size)
            let endBounds = CGRect(origin: .zero, size: endRect.size)
            let startPos = CGPoint(x: startRect.midX, y: startRect.midY)
            let endPos = CGPoint(x: endRect.midX, y: endRect.midY)

            let posAnim = CABasicAnimation(keyPath: "position")
            posAnim.fromValue = NSValue(point: startPos)
            posAnim.toValue = NSValue(point: endPos)
            posAnim.duration = duration
            posAnim.timingFunction = timing

            let boundsAnim = CABasicAnimation(keyPath: "bounds")
            boundsAnim.fromValue = NSValue(rect: startBounds)
            boundsAnim.toValue = NSValue(rect: endBounds)
            boundsAnim.duration = duration
            boundsAnim.timingFunction = timing

            clipLayer.add(posAnim, forKey: "fx.panePos")
            clipLayer.add(boundsAnim, forKey: "fx.paneBounds")

            if startOpacity != endOpacity {
                let opAnim = CABasicAnimation(keyPath: "opacity")
                opAnim.fromValue = startOpacity
                opAnim.toValue = endOpacity
                opAnim.duration = duration * 0.85
                opAnim.timingFunction = FinderMotion.Timing.easeOut
                clipLayer.add(opAnim, forKey: "fx.paneOpacity")
            }
        }

        CATransaction.commit()
    }

    private func captureCurrentSplitRatios() {
        let vSpan = max(1, verticalSplit.bounds.height - verticalSplit.dividerThickness)
        let tSpan = max(1, topRowSplit.bounds.width - topRowSplit.dividerThickness)
        let bSpan = max(1, bottomRowSplit.bounds.width - bottomRowSplit.dividerThickness)
        let vRatio: CGFloat? = (verticalSplit.bounds.height > 100 && layout.rawValue >= 3 && !bottomRowSplit.isHidden)
            ? min(max(topRowSplit.frame.height / vSpan, 0), 1) : nil
        let tRatio: CGFloat? = (topRowSplit.bounds.width > 100 && layout.rawValue >= 2 && panes.count > 1 && !panes[1].view.isHidden)
            ? min(max(panes[0].view.frame.width / tSpan, 0), 1) : nil
        let bRatio: CGFloat? = (bottomRowSplit.bounds.width > 100 && layout == .four && panes.count > 3 && !panes[3].view.isHidden)
            ? min(max(panes[2].view.frame.width / bSpan, 0), 1) : nil
        savedSplitRatios = (vRatio, tRatio, bRatio)
    }

    private func applySavedSplitPositions() {
        if layout.rawValue >= 3 {
            let vSpan = max(0, verticalSplit.bounds.height - verticalSplit.dividerThickness)
            let ratio = savedSplitRatios.vertical ?? 0.5
            verticalSplit.setPosition(min(max(round(vSpan * ratio), 0), vSpan), ofDividerAt: 0)
        }
        if layout.rawValue >= 2 && panes.count > 1 {
            let tSpan = max(0, topRowSplit.bounds.width - topRowSplit.dividerThickness)
            let ratio = savedSplitRatios.top ?? 0.5
            topRowSplit.setPosition(min(max(round(tSpan * ratio), 0), tSpan), ofDividerAt: 0)
        }
        if layout == .four && panes.count > 3 {
            let bSpan = max(0, bottomRowSplit.bounds.width - bottomRowSplit.dividerThickness)
            let ratio = savedSplitRatios.bottom ?? 0.5
            bottomRowSplit.setPosition(min(max(round(bSpan * ratio), 0), bSpan), ofDividerAt: 0)
        }
    }

    private func updateVisiblePanes() {
        if let focused = focusedPaneIndex, layout.rawValue > 1, focused < min(layout.rawValue, panes.count) {
            topRowSplit.isHidden = focused >= 2
            bottomRowSplit.isHidden = focused < 2
            for (idx, pane) in panes.enumerated() {
                pane.view.isHidden = (idx != focused)
                // Focus-hiding must keep sibling pane state intact (files, selection, scroll, space scan);
                // only pause/release panes outside the active layout or when the workspace tab itself is inactive.
                pane.setUpdatesPaused(!isTabActive || idx >= layout.rawValue)
            }
        } else {
            focusedPaneIndex = nil
            topRowSplit.isHidden = false
            if !panes.isEmpty {
                panes[0].view.isHidden = false
            }
            if panes.count > 1 {
                panes[1].view.isHidden = layout == .one
            }
            if panes.count > 2 {
                panes[2].view.isHidden = false
            }
            if panes.count > 3 {
                panes[3].view.isHidden = layout != .four
            }
            bottomRowSplit.isHidden = layout.rawValue <= 2
            for pane in panes {
                pane.setUpdatesPaused(!isTabActive || pane.paneIndex >= layout.rawValue)
            }
        }
        topRowSplit.adjustSubviews()
        bottomRowSplit.adjustSubviews()
        verticalSplit.adjustSubviews()
        syncFocusZoomStates()
    }

    private func syncFocusZoomStates() {
        let canZoom = layout.rawValue > 1
        for (idx, pane) in panes.enumerated() {
            pane.setFocusZoomState(visible: canZoom, maximized: focusedPaneIndex == idx)
        }
    }

    func setActivePane(index: Int, focus: Bool) {
        guard index >= 0 && index < min(layout.rawValue, panes.count) else { return }
        let changed = (activePaneIndex != index)
        activePaneIndex = index
        for (i, pane) in panes.enumerated() {
            pane.isActivePane = (i == index)
        }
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
            if self.layout.rawValue >= 3 { self.verticalSplit.setPosition(totalHeight / 2, ofDividerAt: 0) }
            if self.layout.rawValue >= 2 && self.panes.count > 1 { self.topRowSplit.setPosition(totalWidth / 2, ofDividerAt: 0) }
            if self.layout == .four && self.panes.count > 3 { self.bottomRowSplit.setPosition(totalWidth / 2, ofDividerAt: 0) }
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

    // MARK: - NSSplitViewDelegate (50% Magnetic Snap + Tactile Haptic)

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
