import AppKit
import QuartzCore

/// Non-interactive Liquid Glass capsule surface used as a persistent sliding selection
/// indicator across sidebars (`SidebarViewController`, `SettingsNavigationController`)
/// and unified with the workspace tab indicator.
/// Pure Core Animation / native `NSGlassEffectView`: zero timers, zero screenshots, zero per-frame blur.
@MainActor
final class GlassSelectionCapsuleView: NSView {
    private let cornerRadius: CGFloat
    private let prefersUnadornedNativeGlass: Bool
    private var nativeGlass: NSView?
    private let topSpecularLayer = CAGradientLayer()
    private var tintColorOverride: NSColor?

    init(cornerRadius: CGFloat = 8, prefersUnadornedNativeGlass: Bool = false, allowsNativeGlass: Bool = true) {
        self.cornerRadius = cornerRadius
        self.prefersUnadornedNativeGlass = prefersUnadornedNativeGlass
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        if allowsNativeGlass, let glass = GlassSurfaceView.makeNativeEffect(cornerRadius: cornerRadius, usesClearStyle: false) {
            glass.translatesAutoresizingMaskIntoConstraints = false
            addSubview(glass)
            NSLayoutConstraint.activate([
                glass.topAnchor.constraint(equalTo: topAnchor),
                glass.bottomAnchor.constraint(equalTo: bottomAnchor),
                glass.leadingAnchor.constraint(equalTo: leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            nativeGlass = glass
        }

        topSpecularLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        topSpecularLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        topSpecularLayer.locations = [0.0, 0.16, 0.84, 1.0]
        layer?.addSublayer(topSpecularLayer)

        NotificationCenter.default.addObserver(
            self, selector: #selector(appearanceOrSettingsChanged(_:)),
            name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(effectiveAppearanceNotification),
            name: .appEffectiveAppearanceDidChange, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(effectiveAppearanceNotification),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setTintColor(_ color: NSColor?) {
        tintColorOverride = color
        updateAppearance()
    }

    override func layout() {
        super.layout()
        layoutSpecular()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    func layoutSpecular() {
        let inset = min(8, bounds.width * 0.2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topSpecularLayer.frame = CGRect(
            x: inset,
            y: isFlipped ? 0 : max(0, bounds.height - 1),
            width: max(0, bounds.width - inset * 2),
            height: 1
        )
        CATransaction.commit()
    }

    @objc private func appearanceOrSettingsChanged(_ note: Notification) {
        guard note.affectsSettingsDomain(.appearance) else { return }
        updateAppearance()
    }

    @objc private func effectiveAppearanceNotification() {
        updateAppearance()
    }

    func updateAppearance() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let useNative = (AppSettings.shared.backgroundMaterial == .liquidGlass) && !reduceTransparency && (nativeGlass != nil)
        nativeGlass?.isHidden = !useNative

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            let tint = tintColorOverride

            if useNative, let glass = nativeGlass {
                // File sidebar selection already sits on the native sidebar
                // material. Let its glass draw its own refraction and edge;
                // an extra white tint and outline make it look like a card.
                if prefersUnadornedNativeGlass, tint == nil {
                    if glass.responds(to: NSSelectorFromString("setTintColor:")) {
                        glass.setValue(nil, forKey: "tintColor")
                    }
                    layer?.backgroundColor = NSColor.clear.cgColor
                    layer?.borderWidth = 0
                    layer?.borderColor = nil
                    topSpecularLayer.isHidden = true
                } else {
                    if glass.responds(to: NSSelectorFromString("setTintColor:")) {
                        let glassTint: NSColor
                        if let tint {
                            glassTint = tint.withAlphaComponent(isDark ? 0.24 : 0.16)
                        } else {
                            glassTint = isDark
                                ? NSColor.white.withAlphaComponent(0.16)
                                : NSColor.white.withAlphaComponent(0.62)
                        }
                        glass.setValue(glassTint, forKey: "tintColor")
                    }
                    layer?.backgroundColor = NSColor.clear.cgColor
                    layer?.borderWidth = 0.75
                    layer?.borderColor = (isDark
                        ? NSColor.white.withAlphaComponent(0.18)
                        : NSColor.black.withAlphaComponent(0.08)).cgColor
                    topSpecularLayer.isHidden = true
                }
            } else {
                let fill: NSColor
                let border: NSColor
                if let tint {
                    fill = tint.withAlphaComponent(isDark ? 0.22 : 0.14)
                    border = tint.withAlphaComponent(isDark ? 0.42 : 0.28)
                } else if isDark {
                    fill = NSColor.white.withAlphaComponent(reduceTransparency ? 0.16 : 0.13)
                    border = NSColor.white.withAlphaComponent(0.18)
                } else {
                    fill = NSColor.white.withAlphaComponent(reduceTransparency ? 0.92 : 0.72)
                    border = NSColor.black.withAlphaComponent(0.09)
                }
                layer?.backgroundColor = fill.cgColor
                layer?.borderWidth = 0.75
                layer?.borderColor = border.cgColor

                topSpecularLayer.isHidden = reduceTransparency
                let specMid = NSColor.white.withAlphaComponent(isDark ? 0.26 : 0.85).cgColor
                let clear = NSColor.white.withAlphaComponent(0).cgColor
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                topSpecularLayer.colors = [clear, specMid, specMid, clear]
                CATransaction.commit()
            }
        }
        layoutSpecular()
    }
}

/// Custom `NSTableRowView` for sidebars with a sliding glass selection capsule.
/// Suppresses AppKit's discrete selection fill while keeping crisp foreground contrast.
final class GlassSelectionRowView: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        // Rendered by the persistent sliding `GlassSelectionCapsuleView` beneath row views.
    }
}

/// Manages a persistent sliding `GlassSelectionCapsuleView` mounted directly inside an `NSTableView`.
/// Because the capsule is a subview of the table itself (ordered beneath row views), it scrolls
/// natively with `NSClipView` at 120Hz with zero timers and zero scroll-event callbacks.
@MainActor
final class TableSelectionCapsuleController {
    private weak var tableView: NSTableView?
    let capsule: GlassSelectionCapsuleView
    private let insets: NSEdgeInsets
    private var currentRow: Int = -1
    private var isSuppressed = false
    private var visibilityGeneration = 0
    private var frameObserver: NSObjectProtocol?

    init(
        tableView: NSTableView,
        cornerRadius: CGFloat = 8,
        insets: NSEdgeInsets = NSEdgeInsets(top: 1.5, left: 6, bottom: 1.5, right: 6),
        prefersUnadornedNativeGlass: Bool = false
    ) {
        self.tableView = tableView
        self.insets = insets
        self.capsule = GlassSelectionCapsuleView(cornerRadius: cornerRadius,
                                                 prefersUnadornedNativeGlass: prefersUnadornedNativeGlass)

        tableView.wantsLayer = true
        capsule.layer?.zPosition = -0.5
        capsule.isHidden = true
        capsule.alphaValue = 0
        tableView.addSubview(capsule, positioned: .below, relativeTo: nil)

        tableView.postsFrameChangedNotifications = true
        frameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: tableView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.repositionForLayoutChange()
            }
        }
    }

    deinit {
        if let frameObserver {
            NotificationCenter.default.removeObserver(frameObserver)
        }
    }

    /// Ensures the capsule stays ordered beneath all row views (safe to call after reloads).
    private func ensureOrderedBelowRows() {
        guard let tableView else { return }
        if capsule.superview !== tableView {
            tableView.addSubview(capsule, positioned: .below, relativeTo: nil)
        } else if tableView.subviews.first !== capsule {
            tableView.addSubview(capsule, positioned: .below, relativeTo: tableView.subviews.first)
        }
        capsule.layer?.zPosition = -0.5
    }

    private func capsuleRect(forRow row: Int) -> NSRect? {
        guard let tableView, row >= 0, row < tableView.numberOfRows else { return nil }
        let raw = tableView.rect(ofRow: row)
        guard raw.width > insets.left + insets.right + 4,
              raw.height > insets.top + insets.bottom + 4 else { return nil }
        return NSRect(
            x: round(raw.minX + insets.left),
            y: round(raw.minY + insets.top),
            width: round(raw.width - insets.left - insets.right),
            height: round(raw.height - insets.top - insets.bottom)
        )
    }

    func setSuppressed(_ suppressed: Bool) {
        guard isSuppressed != suppressed else { return }
        isSuppressed = suppressed
        guard !capsule.isHidden else { return }
        let targetAlpha: CGFloat = suppressed ? 0.0 : 1.0
        if FinderMotion.shouldReduceMotion || tableView?.window?.isVisible != true {
            capsule.alphaValue = targetAlpha
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = FinderMotion.Duration.fast
                ctx.timingFunction = FinderMotion.Timing.easeOut
                capsule.animator().alphaValue = targetAlpha
            }
        }
    }

    func sync(toRow row: Int, animated: Bool) {
        guard let tableView else { return }
        ensureOrderedBelowRows()

        guard let targetRect = capsuleRect(forRow: row) else {
            currentRow = -1
            hideCapsule(animated: animated && tableView.window?.isVisible == true)
            return
        }

        let wasHidden = capsule.isHidden || capsule.alphaValue < 0.05 || capsule.frame.width < 2
        let previousFrame = capsule.frame
        currentRow = row
        visibilityGeneration &+= 1
        capsule.isHidden = false

        let shouldAnimateMove = animated && !wasHidden && !FinderMotion.shouldReduceMotion && tableView.window?.isVisible == true
        let frameChanged = abs(previousFrame.minX - targetRect.minX) > 0.5
            || abs(previousFrame.minY - targetRect.minY) > 0.5
            || abs(previousFrame.width - targetRect.width) > 0.5
            || abs(previousFrame.height - targetRect.height) > 0.5

        if frameChanged {
            if shouldAnimateMove {
                FinderMotion.animateIndicatorFrame(
                    capsule,
                    from: previousFrame,
                    to: targetRect,
                    preset: .indicator
                ) { [weak capsule] in
                    capsule?.layoutSpecular()
                }
            } else {
                FinderMotion.cancelIndicatorFrameAnimation(on: capsule)
                capsule.frame = targetRect
                capsule.layoutSpecular()
            }
        }

        let targetAlpha: CGFloat = isSuppressed ? 0.0 : 1.0
        if wasHidden && animated && !FinderMotion.shouldReduceMotion && tableView.window?.isVisible == true {
            capsule.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = FinderMotion.Duration.fast
                ctx.timingFunction = FinderMotion.Timing.easeOut
                capsule.animator().alphaValue = targetAlpha
            }
        } else {
            capsule.alphaValue = targetAlpha
        }
    }

    func repositionForLayoutChange() {
        guard let tableView else { return }
        let row = tableView.selectedRow
        sync(toRow: row, animated: false)
    }

    private func hideCapsule(animated: Bool) {
        guard !capsule.isHidden else { return }
        visibilityGeneration &+= 1
        let gen = visibilityGeneration
        if animated && !FinderMotion.shouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = FinderMotion.Duration.fast
                ctx.timingFunction = FinderMotion.Timing.easeOut
                capsule.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.visibilityGeneration == gen, self.currentRow < 0 else { return }
                    self.capsule.isHidden = true
                }
            })
        } else {
            capsule.alphaValue = 0
            capsule.isHidden = true
        }
    }
}
