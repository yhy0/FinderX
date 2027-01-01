import AppKit
import QuartzCore

/// Non-activating, click-through GPU Liquid Glass ghost preview overlay shown during
/// magnetic drag-to-split and drop-into-existing-group interactions.
///
/// Sized once to the active display so target transitions only mutate GPU `CAShapeLayer.path`
/// with silky 0.15s ease-out morphing and zero WindowServer resize IPC.
@MainActor
final class LinkedWindowDragSnapPreviewPanel: NSPanel {
    private let previewView = LinkedWindowDragSnapPreviewView()
    private var currentDisplayFrame: CGRect = .zero
    private var isFadingOut = false
    private var currentZone: LinkedWindowDragSnapEngine.ZoneIdentity?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        level = .floating
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenNone]
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        contentView = previewView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func showPreview(plan: LinkedWindowDragSnapEngine.SnapPlan, on displayFrame: CGRect) {
        let wasVisible = isVisible && !isFadingOut
        isFadingOut = false

        let targetPanelFrame = displayFrame.integral
        if !LinkedWindowTiling.near(currentDisplayFrame, targetPanelFrame, tolerance: 1) {
            currentDisplayFrame = targetPanelFrame
            setFrame(targetPanelFrame, display: false)
        }

        // For swap plans, preview the resulting group silhouette (excluding the swapped-out floating window).
        let previewEntries: [(CGWindowID, CGRect)]
        if case let .groupTileSwap(_, swappedOutID) = plan.zone {
            previewEntries = plan.targetFrames.filter { $0.key != swappedOutID }.map { ($0.key, $0.value) }
        } else {
            previewEntries = plan.targetFrames.map { ($0.key, $0.value) }
        }

        let animateMorph = wasVisible && currentZone != plan.zone
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        currentZone = plan.zone

        previewView.update(
            entries: previewEntries,
            draggedID: plan.draggedWindowID,
            badgeTitle: plan.actionKind.badgeTitle,
            origin: currentDisplayFrame.origin,
            maxTopY: plan.displayWorkArea.maxY - 1,
            animated: animateMorph
        )

        if !wasVisible {
            alphaValue = 0
            orderFrontRegardless()
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                alphaValue = 1
            } else {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    animator().alphaValue = 1
                }
            }
        } else {
            alphaValue = 1
        }
    }

    func fadeOutAndHide() {
        currentZone = nil
        guard isVisible else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            hideImmediately()
            return
        }
        guard !isFadingOut else { return }
        isFadingOut = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isFadingOut else { return }
                self.isFadingOut = false
                self.orderOut(nil)
            }
        })
    }

    func hideImmediately() {
        currentZone = nil
        isFadingOut = false
        alphaValue = 0
        orderOut(nil)
    }
}

// MARK: - GPU Ghost Preview View

@MainActor
private final class LinkedWindowDragSnapPreviewView: NSView {
    private let outerShadowLayer = CAShapeLayer()
    private let outerFillLayer = CAShapeLayer()
    private let outerRimLayer = CAShapeLayer()
    private var slotLayers: [CAShapeLayer] = []
    private let badgeEffect = NSVisualEffectView()
    private let badgeLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupLayers()
        setupBadge()
        refreshAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearanceColors()
    }

    private func setupLayers() {
        guard let root = layer else { return }

        outerShadowLayer.fillColor = NSColor.clear.cgColor
        outerShadowLayer.strokeColor = nil
        outerShadowLayer.shadowOffset = CGSize(width: 0, height: -6)
        outerShadowLayer.shadowRadius = 18
        outerShadowLayer.shadowOpacity = 0.22
        root.addSublayer(outerShadowLayer)

        outerFillLayer.strokeColor = nil
        root.addSublayer(outerFillLayer)

        outerRimLayer.fillColor = nil
        outerRimLayer.lineWidth = 1.25
        root.addSublayer(outerRimLayer)

        // Pool 4 slot layers (max group size = 4) for zero-allocation updates.
        for _ in 0..<4 {
            let slot = CAShapeLayer()
            slot.isHidden = true
            root.addSublayer(slot)
            slotLayers.append(slot)
        }
    }

    private func setupBadge() {
        badgeEffect.material = .hudWindow
        badgeEffect.blendingMode = .withinWindow
        badgeEffect.state = .active
        badgeEffect.wantsLayer = true
        badgeEffect.layer?.cornerRadius = 11
        badgeEffect.layer?.masksToBounds = true
        badgeEffect.layer?.borderWidth = 0.75
        badgeEffect.isHidden = true

        badgeLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        badgeLabel.alignment = .center
        badgeLabel.lineBreakMode = .byClipping
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeEffect.addSubview(badgeLabel)

        NSLayoutConstraint.activate([
            badgeLabel.leadingAnchor.constraint(equalTo: badgeEffect.leadingAnchor, constant: 10),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeEffect.trailingAnchor, constant: -10),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeEffect.centerYAnchor),
        ])
        addSubview(badgeEffect)
    }

    private func isDarkAppearance() -> Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func refreshAppearanceColors() {
        let dark = isDarkAppearance()
        let accent = NSColor.controlAccentColor

        outerShadowLayer.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.55 : 0.28).cgColor
        outerFillLayer.fillColor = (dark
            ? NSColor(calibratedWhite: 0.16, alpha: 0.24)
            : NSColor(calibratedWhite: 0.98, alpha: 0.30)
        ).cgColor
        outerRimLayer.strokeColor = (dark
            ? NSColor.white.withAlphaComponent(0.38)
            : NSColor.white.withAlphaComponent(0.78)
        ).cgColor

        badgeEffect.layer?.borderColor = (dark
            ? NSColor.white.withAlphaComponent(0.24)
            : NSColor.white.withAlphaComponent(0.65)
        ).cgColor
        badgeLabel.textColor = dark ? NSColor.white.withAlphaComponent(0.92) : NSColor.labelColor
        _ = accent
    }

    func update(
        entries: [(CGWindowID, CGRect)],
        draggedID: CGWindowID,
        badgeTitle: String,
        origin: CGPoint,
        maxTopY: CGFloat,
        animated: Bool
    ) {
        let rects = entries.map(\.1)
        guard !rects.isEmpty else { return }

        let contour = LinkedWindowSplitShellShape.contour(
            windowRects: rects,
            inOrigin: origin,
            maxTopY: maxTopY
        )

        let dark = isDarkAppearance()
        let accent = NSColor.controlAccentColor

        applyPath(contour.path, to: outerShadowLayer, animated: animated)
        outerShadowLayer.shadowPath = contour.path
        applyPath(contour.path, to: outerFillLayer, animated: animated)
        applyPath(contour.path, to: outerRimLayer, animated: animated)

        let sortedEntries = entries.sorted { $0.0 < $1.0 }
        var draggedLocalRect: CGRect?

        for idx in 0..<slotLayers.count {
            let slot = slotLayers[idx]
            if idx < sortedEntries.count {
                let (wid, rect) = sortedEntries[idx]
                let local = rect.offsetBy(dx: -origin.x, dy: -origin.y)
                let radius = min(LinkedWindowSplitShellMetrics.windowCornerRadius, min(local.width, local.height) * 0.25)
                let path = CGPath(roundedRect: local, cornerWidth: radius, cornerHeight: radius, transform: nil)
                let isDragged = (wid == draggedID)
                if isDragged { draggedLocalRect = local }

                slot.isHidden = false
                slot.fillColor = isDragged
                    ? accent.withAlphaComponent(dark ? 0.22 : 0.16).cgColor
                    : (dark ? NSColor.white.withAlphaComponent(0.06) : NSColor.white.withAlphaComponent(0.18)).cgColor
                slot.strokeColor = isDragged
                    ? accent.withAlphaComponent(dark ? 0.85 : 0.72).cgColor
                    : (dark ? NSColor.white.withAlphaComponent(0.28) : NSColor.black.withAlphaComponent(0.16)).cgColor
                slot.lineWidth = isDragged ? 1.5 : 1.0
                slot.lineDashPattern = isDragged ? nil : [5, 4]
                applyPath(path, to: slot, animated: animated)
            } else {
                slot.isHidden = true
            }
        }

        // Position minimal frosted pill badge inside the dragged destination slot (or top center).
        badgeLabel.stringValue = badgeTitle
        badgeLabel.sizeToFit()
        let badgeW = max(68, badgeLabel.fittingSize.width + 20)
        let badgeH: CGFloat = 22
        let anchorRect = draggedLocalRect ?? contour.boundingBox
        let targetBadgeFrame = CGRect(
            x: (anchorRect.midX - badgeW * 0.5).rounded(),
            y: (anchorRect.midY - badgeH * 0.5).rounded(),
            width: badgeW.rounded(),
            height: badgeH
        )
        badgeEffect.isHidden = false
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                badgeEffect.animator().frame = targetBadgeFrame
            }
        } else {
            badgeEffect.frame = targetBadgeFrame
        }
    }

    private func applyPath(_ newPath: CGPath, to layer: CAShapeLayer, animated: Bool) {
        if animated, let oldPath = layer.presentation()?.path ?? layer.path {
            let anim = CABasicAnimation(keyPath: "path")
            anim.fromValue = oldPath
            anim.toValue = newPath
            anim.duration = 0.15
            anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(anim, forKey: "pathMorph")
        } else {
            layer.removeAnimation(forKey: "pathMorph")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.path = newPath
        CATransaction.commit()
    }
}
