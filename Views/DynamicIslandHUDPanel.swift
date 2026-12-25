import AppKit
import QuartzCore

// MARK: - Crystal-Clear Native Liquid Glass Capsule Surface (macOS 26 Tahoe Clear Style)

@MainActor
private final class ClearLiquidGlassCapsuleView: NSView {
    let contentContainer = NSView()

    private var nativeGlassView: NSView?
    private var fallbackVisualView: NSVisualEffectView?
    private let hostedRoot = NSView()
    private let fallbackRimLayer = CAShapeLayer()
    private var cornerRadius: CGFloat = 22

    init(cornerRadius: CGFloat = 22) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false

        hostedRoot.wantsLayer = true
        hostedRoot.autoresizingMask = [.width, .height]
        hostedRoot.translatesAutoresizingMaskIntoConstraints = true

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        hostedRoot.addSubview(contentContainer)
        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: hostedRoot.topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: hostedRoot.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: hostedRoot.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: hostedRoot.trailingAnchor)
        ])

        installBackdrop()
    }

    required init?(coder: NSCoder) { nil }

    var isUsingNativeClearGlass: Bool { nativeGlassView != nil }

    func setCornerRadius(_ radius: CGFloat) {
        cornerRadius = max(0, radius)
        if let glass = nativeGlassView, glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
            glass.setValue(NSNumber(value: Double(cornerRadius)), forKey: "cornerRadius")
        }
        if let visual = fallbackVisualView {
            visual.layer?.cornerRadius = cornerRadius
            visual.layer?.cornerCurve = .continuous
        }
        updateFallbackRim()
    }

    func refreshAppearance() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if let glass = nativeGlassView {
            if glass.responds(to: NSSelectorFromString("setStyle:")) {
                glass.setValue(NSNumber(value: reduceTransparency ? 0 : 1), forKey: "style")
            }
            if glass.responds(to: NSSelectorFromString("setTintColor:")) {
                if reduceTransparency {
                    let isDark = isDarkAppearance
                    glass.setValue((isDark ? NSColor.windowBackgroundColor : NSColor.white).withAlphaComponent(0.92), forKey: "tintColor")
                } else {
                    // 纯净通透折射液态玻璃：不叠任何发灰/发蓝底色，呈现原生 macOS 26 透镜折射质感
                    glass.setValue(nil, forKey: "tintColor")
                }
            }
            if glass.responds(to: NSSelectorFromString("set_subduedState:")) {
                glass.setValue(NSNumber(value: 0), forKey: "_subduedState")
            }
        } else if let visual = fallbackVisualView {
            visual.material = .hudWindow
            visual.blendingMode = .behindWindow
            visual.state = .active
            updateFallbackRim()
        }
    }

    override func layout() {
        super.layout()
        if hostedRoot.superview === self {
            hostedRoot.frame = bounds
        }
        updateFallbackRim()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.keepActiveGlassAppearance()
        refreshAppearance()
    }

    private func installBackdrop() {
        if let nativeGlass = GlassSurfaceView.makeNativeEffect(
            cornerRadius: cornerRadius,
            content: hostedRoot,
            usesClearStyle: true
        ) {
            nativeGlass.translatesAutoresizingMaskIntoConstraints = false
            addSubview(nativeGlass)
            NSLayoutConstraint.activate([
                nativeGlass.topAnchor.constraint(equalTo: topAnchor),
                nativeGlass.bottomAnchor.constraint(equalTo: bottomAnchor),
                nativeGlass.leadingAnchor.constraint(equalTo: leadingAnchor),
                nativeGlass.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            nativeGlassView = nativeGlass
            refreshAppearance()
            return
        }

        // macOS 13–15 优雅回退：高通透 HUD 毛玻璃 + 精致光学高光描边
        let visual = GlassSurfaceView.makeFallbackVisualEffect(cornerRadius: cornerRadius)
        visual.translatesAutoresizingMaskIntoConstraints = false
        addSubview(visual)
        NSLayoutConstraint.activate([
            visual.topAnchor.constraint(equalTo: topAnchor),
            visual.bottomAnchor.constraint(equalTo: bottomAnchor),
            visual.leadingAnchor.constraint(equalTo: leadingAnchor),
            visual.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        fallbackVisualView = visual

        hostedRoot.frame = bounds
        addSubview(hostedRoot)

        fallbackRimLayer.fillColor = nil
        fallbackRimLayer.lineWidth = 1.0
        layer?.addSublayer(fallbackRimLayer)
        refreshAppearance()
    }

    private func updateFallbackRim() {
        guard fallbackVisualView != nil else { return }
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        guard rect.width > 2, rect.height > 2 else {
            fallbackRimLayer.path = nil
            return
        }
        let r = min(cornerRadius, min(rect.width, rect.height) * 0.5)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fallbackRimLayer.frame = bounds
            fallbackRimLayer.path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
            fallbackRimLayer.strokeColor = (isDark
                ? NSColor.white.withAlphaComponent(0.24)
                : NSColor.white.withAlphaComponent(0.68)).cgColor
            CATransaction.commit()
        }
    }
}

// MARK: - 16-Segment Native macOS Liquid Glass Meter Bar

@MainActor
private final class SegmentedLiquidMeterView: NSView {
    private let segmentCount: Int
    private var segmentLayers: [CALayer] = []
    private var currentLevel: Double = 0
    private var currentIsMuted: Bool = false

    init(segmentCount: Int = 16) {
        self.segmentCount = max(4, segmentCount)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        for _ in 0..<self.segmentCount {
            let seg = CALayer()
            seg.cornerRadius = 2.5
            seg.cornerCurve = .continuous
            layer?.addSublayer(seg)
            segmentLayers.append(seg)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        layoutSegments()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors(animated: false)
    }

    func update(level: Double, isMuted: Bool, animated: Bool) {
        currentLevel = max(0.0, min(1.0, level))
        currentIsMuted = isMuted
        applyColors(animated: animated)
    }

    private func layoutSegments() {
        let totalW = bounds.width
        let h = bounds.height
        guard totalW > 0, h > 0 else { return }
        let spacing: CGFloat = 3.0
        let segW = max(2, (totalW - spacing * CGFloat(segmentCount - 1)) / CGFloat(segmentCount))
        let radius = min(2.5, h * 0.5)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, seg) in segmentLayers.enumerated() {
            let x = CGFloat(i) * (segW + spacing)
            seg.frame = CGRect(x: x, y: 0, width: segW, height: h)
            seg.cornerRadius = radius
        }
        CATransaction.commit()
    }

    private func applyColors(animated: Bool) {
        let effectiveLevel = currentIsMuted ? 0.0 : currentLevel
        let exactFilled = effectiveLevel * Double(segmentCount)

        CATransaction.begin()
        if animated && !FinderMotion.shouldReduceMotion {
            CATransaction.setAnimationDuration(0.11)
            CATransaction.setAnimationTimingFunction(FinderMotion.Timing.easeOut)
        } else {
            CATransaction.setDisableActions(true)
        }

        for (i, seg) in segmentLayers.enumerated() {
            let segIndex = Double(i)
            let fillFraction = max(0.0, min(1.0, exactFilled - segIndex))
            if fillFraction >= 0.85 {
                seg.backgroundColor = NSColor.white.withAlphaComponent(0.96).cgColor
                seg.shadowColor = NSColor.black.cgColor
                seg.shadowOpacity = 0.22
                seg.shadowRadius = 2.0
                seg.shadowOffset = CGSize(width: 0, height: -0.5)
            } else if fillFraction > 0.15 {
                let alpha = CGFloat(0.38 + fillFraction * 0.56)
                seg.backgroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
                seg.shadowOpacity = 0.14
                seg.shadowRadius = 1.5
                seg.shadowOffset = CGSize(width: 0, height: -0.5)
            } else {
                seg.backgroundColor = NSColor.white.withAlphaComponent(currentIsMuted ? 0.20 : 0.30).cgColor
                seg.shadowOpacity = 0.0
            }
        }
        CATransaction.commit()
    }
}

// MARK: - Dynamic Island & System HUD Controller

/// macOS 26 Tahoe 原生通透折射液态玻璃胶囊灵动岛与系统 HUD。
/// 紧贴屏幕顶部（刘海屏自然避让刘海，非刘海屏贴顶居中悬浮），
/// 使用高响应弹簧物理曲线展开/形变/收起。
@MainActor
final class DynamicIslandHUD {
    static let shared = DynamicIslandHUD()
    static let didBecomeIdle = Notification.Name("FinderX.DynamicIslandHUD.didBecomeIdle")

    /// Passive discovery must never replace any current HUD content, including
    /// a fading capsule or a transfer whose progress was temporarily covered.
    static func permitsPassivePresentation(enabled: Bool, isPresenting: Bool,
                                           isPanelVisible: Bool, hasProgress: Bool) -> Bool {
        enabled && !isPresenting && !isPanelVisible && !hasProgress
    }

    private enum Mode {
        case status(symbol: String, title: String, detail: String?, accent: NSColor)
        case meter(symbol: String, label: String, level: Double, accent: NSColor, isMuted: Bool)
        case media(title: String, artist: String, isPlaying: Bool, appName: String)
        case progress(id: String, symbol: String, title: String, detail: String, fraction: Double?, accent: NSColor)
    }

    private var panel: NSPanel?
    private var glassView: ClearLiquidGlassCapsuleView?
    private var contentHost: NSView?

    // Meter subviews (kept alive for smooth live scrubbing without rebuilding)
    private var meterIconView: NSImageView?
    private var meterSegmentedBar: SegmentedLiquidMeterView?

    // Live Activity progress subviews (kept alive for 10Hz transfer updates)
    private var activeProgressID: String?
    private var progressIconView: NSImageView?
    private var progressTitleLabel: NSTextField?
    private var progressDetailLabel: NSTextField?
    private var progressTrackView: NSView?
    private var progressFillView: NSView?
    private var progressFillWidthConstraint: NSLayoutConstraint?

    private var currentModeKind: String = ""

    private var dismissWorkItem: DispatchWorkItem?
    private var presentationGeneration = 0
    private var isVisible = false
    private var equalizerBars: [NSView] = []

    private init() {}

    // MARK: - Public API

    /// 显示轻量级状态提示（风扇切档、撤销/重做文件移动、复制成功、隐藏文件切换等）
    func showStatus(
        symbol: String,
        title: String,
        detail: String? = nil,
        accentColor: NSColor = .controlAccentColor,
        duration: TimeInterval = 2.0
    ) {
        guard AppSettings.shared.dynamicIslandHUDEnabled else { return }
        present(
            mode: .status(symbol: symbol, title: title, detail: detail, accent: accentColor),
            duration: duration
        )
    }

    /// Only start an informational capsule when the HUD is completely idle.
    /// Existing APIs/priority/animations remain unchanged; normal status, meter,
    /// media and progress can still immediately preempt this passive status.
    @discardableResult
    func tryShowPassiveStatus(symbol: String, title: String, detail: String? = nil,
                              accentColor: NSColor = .controlAccentColor, duration: TimeInterval = 2.0) -> Bool {
        guard Self.permitsPassivePresentation(
            enabled: AppSettings.shared.dynamicIslandHUDEnabled, isPresenting: isVisible,
            isPanelVisible: panel?.isVisible == true, hasProgress: activeProgressID != nil
        ) else { return false }
        showStatus(symbol: symbol, title: title, detail: detail, accentColor: accentColor, duration: duration)
        return isVisible
    }

    /// 显示原生液态玻璃分段刻度音量 / 亮度悬浮胶囊
    func showMeter(
        symbol: String,
        label: String,
        level: Double,
        accentColor: NSColor = .controlAccentColor,
        isMuted: Bool = false,
        duration: TimeInterval = 1.55
    ) {
        guard AppSettings.shared.dynamicIslandHUDEnabled,
              AppSettings.shared.systemMediaVolumeHUDEnabled else { return }
        let clamped = max(0.0, min(1.0, level))
        present(
            mode: .meter(symbol: symbol, label: label, level: clamped, accent: accentColor, isMuted: isMuted),
            duration: duration
        )
    }

    /// 显示顶部正在播放媒体胶囊（Apple Music / Spotify）
    func showMedia(
        title: String,
        artist: String,
        isPlaying: Bool,
        appName: String,
        duration: TimeInterval = 3.2
    ) {
        guard AppSettings.shared.dynamicIslandHUDEnabled,
              AppSettings.shared.systemMediaVolumeHUDEnabled else { return }
        present(
            mode: .media(title: title, artist: artist, isPlaying: isPlaying, appName: appName),
            duration: duration
        )
    }

    /// 显示持续的实时进度 Live Activity（文件传输、批量压缩等）
    func showProgress(
        id: String,
        symbol: String,
        title: String,
        detail: String,
        fraction: Double?,
        accentColor: NSColor = .controlAccentColor
    ) {
        guard AppSettings.shared.dynamicIslandHUDEnabled else { return }
        activeProgressID = id
        present(
            mode: .progress(id: id, symbol: symbol, title: title, detail: detail, fraction: fraction, accent: accentColor),
            duration: nil
        )
    }

    static func canFinishProgress(activeID: String?, requestedID: String, allTransfersFinished: Bool) -> Bool {
        allTransfersFinished || activeID == requestedID || activeID == nil
    }

    /// 将进行中的 Live Activity 胶囊平滑形变为完成/错误状态并在短暂展示后收起
    func finishProgress(
        id: String,
        symbol: String,
        title: String,
        detail: String? = nil,
        accentColor: NSColor = .systemGreen,
        duration: TimeInterval = 2.2,
        allTransfersFinished: Bool = false
    ) {
        // Concurrent rows may finish in an order different from their last HUD
        // update. The final transfer must release stale progress ownership.
        guard Self.canFinishProgress(activeID: activeProgressID, requestedID: id,
                                     allTransfersFinished: allTransfersFinished) else { return }
        activeProgressID = nil
        guard AppSettings.shared.dynamicIslandHUDEnabled else {
            if currentModeKind == "progress" { dismissImmediately() }
            return
        }
        FinderHaptics.alignment()
        present(
            mode: .status(symbol: symbol, title: title, detail: detail, accent: accentColor),
            duration: duration
        )
    }

    func dismissImmediately() {
        presentationGeneration += 1
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        activeProgressID = nil
        stopEqualizerAnimation()
        isVisible = false
        panel?.orderOut(nil)
        // Explicit dismissal is not an idle invitation to present another HUD.
    }

    private func notifyIdle() {
        NotificationCenter.default.post(name: Self.didBecomeIdle, object: self)
    }

    // MARK: - Core Presentation & Morph

    private func present(mode: Mode, duration: TimeInterval?) {
        ensurePanel()
        guard let panel, let glassView, let contentHost else { return }
        presentationGeneration += 1

        dismissWorkItem?.cancel()
        dismissWorkItem = nil

        let targetSize = buildOrUpdateContent(for: mode, in: contentHost)
        let targetFrame = computeTopDockedFrame(for: targetSize)

        glassView.refreshAppearance()

        // 打断任何进行中的退场/入场动画，避免新旧 transform 动画叠加打架
        if let layer = glassView.layer {
            layer.removeAnimation(forKey: "finderx.hud.exit")
            layer.removeAnimation(forKey: "finderx.hud.enter")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
        }

        if !isVisible {
            isVisible = true
            panel.setFrame(targetFrame, display: true)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.orderFrontRegardless()

            if FinderMotion.shouldReduceMotion {
                panel.alphaValue = 1
            } else {
                animateSpringEntrance(panel: panel, glassView: glassView, targetFrame: targetFrame)
            }
        } else {
            if FinderMotion.shouldReduceMotion {
                panel.setFrame(targetFrame, display: true)
                panel.alphaValue = 1
            } else {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.24
                    ctx.timingFunction = FinderMotion.Timing.easeOutExpo
                    panel.animator().setFrame(targetFrame, display: true)
                    panel.animator().alphaValue = 1
                }
            }
        }

        if let duration {
            let generation = presentationGeneration
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.presentationGeneration == generation else { return }
                self.dismissAnimated()
            }
            dismissWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }

    private func ensurePanel() {
        if panel != nil { return }

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 272, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 272, height: 44))
        root.wantsLayer = true
        p.contentView = root

        let glass = ClearLiquidGlassCapsuleView(cornerRadius: 22)
        glass.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(glass)

        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        glass.contentContainer.addSubview(host)

        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            glass.topAnchor.constraint(equalTo: root.topAnchor),
            glass.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            host.leadingAnchor.constraint(equalTo: glass.contentContainer.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: glass.contentContainer.trailingAnchor),
            host.topAnchor.constraint(equalTo: glass.contentContainer.topAnchor),
            host.bottomAnchor.constraint(equalTo: glass.contentContainer.bottomAnchor)
        ])

        self.panel = p
        self.glassView = glass
        self.contentHost = host
    }

    // MARK: - Top-Docked Geometry (Notch-Aware)

    private func computeTopDockedFrame(for size: NSSize) -> NSRect {
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen else {
            return NSRect(x: 400, y: 800, width: size.width, height: size.height)
        }

        let hasNotch: Bool
        var minNotchWidth: CGFloat = 0
        if #available(macOS 12.0, *),
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea,
           left.width > 0, right.width > 0 {
            hasNotch = true
            let gap = screen.frame.width - left.width - right.width
            if gap > 60 {
                minNotchWidth = gap + 24
            }
        } else {
            hasNotch = false
        }

        let width = max(size.width, minNotchWidth)
        let height = size.height
        let x = round(screen.frame.midX - width / 2)

        var topBoundary = screen.visibleFrame.maxY
        if #available(macOS 12.0, *), screen.safeAreaInsets.top > 0 {
            topBoundary = min(topBoundary, screen.frame.maxY - screen.safeAreaInsets.top)
        }
        let y = round(topBoundary - height - (hasNotch ? 6 : 8))

        return NSRect(x: x, y: y, width: width, height: height)
    }

    // MARK: - Legibility Shadow Helper (for Clear Refractive Glass)

    private func applySoftLegibilityShadow(to view: NSView, opacity: Float = 0.28, radius: CGFloat = 3.0) {
        view.wantsLayer = true
        view.layer?.shadowColor = NSColor.black.cgColor
        view.layer?.shadowOpacity = opacity
        view.layer?.shadowRadius = radius
        view.layer?.shadowOffset = CGSize(width: 0, height: -0.5)
    }

    // MARK: - Content Builders

    private func buildOrUpdateContent(for mode: Mode, in host: NSView) -> NSSize {
        switch mode {
        case .status(let symbol, let title, let detail, let accent):
            stopEqualizerAnimation()
            clearMeterRefs()
            clearProgressRefs()
            currentModeKind = "status"
            host.subviews.forEach { $0.removeFromSuperview() }

            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(row)

            let iconCfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            let iconView = NSImageView()
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(iconCfg)
            iconView.contentTintColor = accent
            applySoftLegibilityShadow(to: iconView, opacity: 0.22, radius: 2.5)
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 20),
                iconView.heightAnchor.constraint(equalToConstant: 20)
            ])
            row.addArrangedSubview(iconView)

            let titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            titleLabel.textColor = .labelColor
            titleLabel.lineBreakMode = .byTruncatingTail
            row.addArrangedSubview(titleLabel)

            var extraWidth: CGFloat = 0
            if let detail, !detail.isEmpty {
                let dot = NSTextField(labelWithString: "·")
                dot.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
                dot.textColor = .tertiaryLabelColor
                row.addArrangedSubview(dot)

                let detailLabel = NSTextField(labelWithString: detail)
                detailLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                detailLabel.textColor = .secondaryLabelColor
                detailLabel.lineBreakMode = .byTruncatingTail
                row.addArrangedSubview(detailLabel)

                extraWidth = detailLabel.intrinsicContentSize.width + 22
            }

            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16),
                row.trailingAnchor.constraint(lessThanOrEqualTo: host.trailingAnchor, constant: -16),
                row.centerYAnchor.constraint(equalTo: host.centerYAnchor)
            ])

            let titleWidth = titleLabel.intrinsicContentSize.width
            let totalWidth = max(156, min(368, ceil(titleWidth + extraWidth + 64)))
            glassView?.setCornerRadius(20)
            return NSSize(width: totalWidth, height: 40)

        case .meter(let symbol, let label, let level, _, let isMuted):
            stopEqualizerAnimation()
            clearProgressRefs()
            let pillWidth: CGFloat = 272
            let pillHeight: CGFloat = 44
            let iconTint: NSColor = isMuted ? .systemRed : .white

            if currentModeKind == "meter",
               let iconView = meterIconView,
               let segBar = meterSegmentedBar {
                let iconCfg = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
                iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                    .withSymbolConfiguration(iconCfg)
                iconView.contentTintColor = iconTint
                segBar.update(level: level, isMuted: isMuted, animated: true)
                glassView?.setCornerRadius(pillHeight * 0.5)
                return NSSize(width: pillWidth, height: pillHeight)
            }

            currentModeKind = "meter"
            host.subviews.forEach { $0.removeFromSuperview() }

            let iconCfg = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
            let iconView = NSImageView()
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                .withSymbolConfiguration(iconCfg)
            iconView.contentTintColor = iconTint
            applySoftLegibilityShadow(to: iconView, opacity: 0.32, radius: 3.5)
            iconView.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(iconView)

            let segBar = SegmentedLiquidMeterView(segmentCount: 16)
            segBar.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(segBar)

            NSLayoutConstraint.activate([
                iconView.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16),
                iconView.centerYAnchor.constraint(equalTo: host.centerYAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 26),
                iconView.heightAnchor.constraint(equalToConstant: 24),

                segBar.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
                segBar.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),
                segBar.centerYAnchor.constraint(equalTo: host.centerYAnchor),
                segBar.heightAnchor.constraint(equalToConstant: 5)
            ])

            segBar.update(level: level, isMuted: isMuted, animated: false)
            meterIconView = iconView
            meterSegmentedBar = segBar

            glassView?.setCornerRadius(pillHeight * 0.5)
            return NSSize(width: pillWidth, height: pillHeight)

        case .media(let title, let artist, let isPlaying, let appName):
            clearMeterRefs()
            clearProgressRefs()
            stopEqualizerAnimation()
            currentModeKind = "media"
            host.subviews.forEach { $0.removeFromSuperview() }

            let eqContainer = NSView()
            eqContainer.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(eqContainer)

            var bars: [NSView] = []
            let barHeights: [CGFloat] = isPlaying ? [8, 14, 10] : [5, 5, 5]
            for idx in 0..<3 {
                let bar = NSView()
                bar.wantsLayer = true
                bar.layer?.cornerRadius = 1.5
                bar.layer?.backgroundColor = (isPlaying ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor).cgColor
                bar.translatesAutoresizingMaskIntoConstraints = false
                eqContainer.addSubview(bar)
                NSLayoutConstraint.activate([
                    bar.leadingAnchor.constraint(equalTo: eqContainer.leadingAnchor, constant: CGFloat(idx) * 5.5),
                    bar.bottomAnchor.constraint(equalTo: eqContainer.bottomAnchor),
                    bar.widthAnchor.constraint(equalToConstant: 3),
                    bar.heightAnchor.constraint(equalToConstant: barHeights[idx])
                ])
                bars.append(bar)
            }
            equalizerBars = bars

            let titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            titleLabel.textColor = .labelColor
            titleLabel.lineBreakMode = .byTruncatingTail

            let subText = artist.isEmpty ? appName : "\(artist) · \(appName)"
            let artistLabel = NSTextField(labelWithString: subText)
            artistLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
            artistLabel.textColor = .secondaryLabelColor
            artistLabel.lineBreakMode = .byTruncatingTail

            let textStack = NSStackView(views: [titleLabel, artistLabel])
            textStack.orientation = .vertical
            textStack.alignment = .leading
            textStack.spacing = 1
            textStack.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(textStack)

            let stateIcon = NSImageView()
            let stateCfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
            stateIcon.image = NSImage(
                systemSymbolName: isPlaying ? "waveform" : "pause.fill",
                accessibilityDescription: nil
            )?.withSymbolConfiguration(stateCfg)
            stateIcon.contentTintColor = isPlaying ? .controlAccentColor : .secondaryLabelColor
            stateIcon.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(stateIcon)

            NSLayoutConstraint.activate([
                eqContainer.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16),
                eqContainer.centerYAnchor.constraint(equalTo: host.centerYAnchor),
                eqContainer.widthAnchor.constraint(equalToConstant: 16),
                eqContainer.heightAnchor.constraint(equalToConstant: 16),

                textStack.leadingAnchor.constraint(equalTo: eqContainer.trailingAnchor, constant: 10),
                textStack.trailingAnchor.constraint(lessThanOrEqualTo: stateIcon.leadingAnchor, constant: -10),
                textStack.centerYAnchor.constraint(equalTo: host.centerYAnchor),

                stateIcon.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),
                stateIcon.centerYAnchor.constraint(equalTo: host.centerYAnchor),
                stateIcon.widthAnchor.constraint(equalToConstant: 16),
                stateIcon.heightAnchor.constraint(equalToConstant: 16)
            ])

            if isPlaying && !FinderMotion.shouldReduceMotion {
                startEqualizerAnimation()
            }

            let textWidth = max(titleLabel.intrinsicContentSize.width, artistLabel.intrinsicContentSize.width)
            let pillWidth = max(236, min(344, ceil(textWidth + 84)))
            glassView?.setCornerRadius(23)
            return NSSize(width: pillWidth, height: 46)

        case .progress(_, let symbol, let title, let detail, let fraction, let accent):
            stopEqualizerAnimation()
            clearMeterRefs()
            let pillWidth: CGFloat = 316
            let pillHeight: CGFloat = 46
            let trackWidth: CGFloat = 258
            let clamped = fraction.map { max(0.0, min(1.0, $0)) }
            let targetFillWidth: CGFloat = clamped.map { max(6, CGFloat($0) * trackWidth) } ?? (trackWidth * 0.32)

            if currentModeKind == "progress",
               let iconView = progressIconView,
               let titleLabel = progressTitleLabel,
               let detailLabel = progressDetailLabel,
               let fillView = progressFillView,
               let fillW = progressFillWidthConstraint {
                let iconCfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
                iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                    .withSymbolConfiguration(iconCfg)
                iconView.contentTintColor = accent
                titleLabel.stringValue = title
                detailLabel.stringValue = detail
                host.effectiveAppearance.performAsCurrentDrawingAppearance {
                    fillView.layer?.backgroundColor = accent.cgColor
                }
                if FinderMotion.shouldReduceMotion {
                    fillW.constant = targetFillWidth
                } else {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.16
                        ctx.timingFunction = FinderMotion.Timing.easeOutExpo
                        fillW.animator().constant = targetFillWidth
                    }
                }
                glassView?.setCornerRadius(23)
                return NSSize(width: pillWidth, height: pillHeight)
            }

            currentModeKind = "progress"
            host.subviews.forEach { $0.removeFromSuperview() }

            let iconCfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            let iconView = NSImageView()
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(iconCfg)
            iconView.contentTintColor = accent
            iconView.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(iconView)

            let titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            titleLabel.textColor = .labelColor
            titleLabel.lineBreakMode = .byTruncatingTail
            titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            titleLabel.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(titleLabel)

            let detailLabel = NSTextField(labelWithString: detail)
            detailLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            detailLabel.textColor = .secondaryLabelColor
            detailLabel.alignment = .right
            detailLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            detailLabel.setContentHuggingPriority(.required, for: .horizontal)
            detailLabel.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(detailLabel)

            let track = NSView()
            track.wantsLayer = true
            track.layer?.cornerRadius = 2.25
            track.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(track)

            let fill = NSView()
            fill.wantsLayer = true
            fill.layer?.cornerRadius = 2.25
            fill.translatesAutoresizingMaskIntoConstraints = false
            track.addSubview(fill)

            host.effectiveAppearance.performAsCurrentDrawingAppearance {
                track.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.28).cgColor
                fill.layer?.backgroundColor = accent.cgColor
            }

            let fillW = fill.widthAnchor.constraint(equalToConstant: targetFillWidth)

            NSLayoutConstraint.activate([
                iconView.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 15),
                iconView.centerYAnchor.constraint(equalTo: host.centerYAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 18),
                iconView.heightAnchor.constraint(equalToConstant: 18),

                titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
                titleLabel.topAnchor.constraint(equalTo: host.topAnchor, constant: 9),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: detailLabel.leadingAnchor, constant: -8),

                detailLabel.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -15),
                detailLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

                track.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
                track.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -15),
                track.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -10),
                track.heightAnchor.constraint(equalToConstant: 4.5),

                fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
                fill.topAnchor.constraint(equalTo: track.topAnchor),
                fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
                fillW
            ])

            progressIconView = iconView
            progressTitleLabel = titleLabel
            progressDetailLabel = detailLabel
            progressTrackView = track
            progressFillView = fill
            progressFillWidthConstraint = fillW

            glassView?.setCornerRadius(23)
            return NSSize(width: pillWidth, height: pillHeight)
        }
    }

    private func clearMeterRefs() {
        meterIconView = nil
        meterSegmentedBar = nil
    }

    private func clearProgressRefs() {
        progressIconView = nil
        progressTitleLabel = nil
        progressDetailLabel = nil
        progressTrackView = nil
        progressFillView = nil
        progressFillWidthConstraint = nil
    }

    private func startEqualizerAnimation() {
        let durations: [CFTimeInterval] = [0.46, 0.34, 0.52]
        let minScales: [CGFloat] = [0.35, 0.28, 0.40]
        for (idx, bar) in equalizerBars.enumerated() {
            guard let layer = bar.layer else { continue }
            let anim = CABasicAnimation(keyPath: "transform.scale.y")
            anim.fromValue = minScales[idx % minScales.count]
            anim.toValue = 1.0
            anim.duration = durations[idx % durations.count]
            anim.autoreverses = true
            anim.repeatCount = .infinity
            anim.timingFunction = FinderMotion.Timing.easeInEaseOut
            layer.add(anim, forKey: "finderx.hud.eq")
        }
    }

    private func stopEqualizerAnimation() {
        for bar in equalizerBars {
            bar.layer?.removeAnimation(forKey: "finderx.hud.eq")
        }
        equalizerBars.removeAll()
    }

    // MARK: - Spring Physics Entrance & Dismiss

    /// 绕顶部中心点 (midX, maxY) 缩放，避免默认 (0,0) 锚点左偏和顶部窗口裁切。
    private func topAnchoredTransform(scaleX: CGFloat, scaleY: CGFloat, bounds: CGRect) -> CATransform3D {
        var t = CATransform3DMakeTranslation(bounds.midX, bounds.maxY, 0)
        t = CATransform3DScale(t, scaleX, scaleY, 1.0)
        t = CATransform3DTranslate(t, -bounds.midX, -bounds.maxY, 0)
        return t
    }

    private func animateSpringEntrance(panel: NSPanel, glassView: ClearLiquidGlassCapsuleView, targetFrame: NSRect) {
        panel.alphaValue = 0
        guard let layer = glassView.layer else {
            panel.alphaValue = 1
            return
        }

        let startTransform = topAnchoredTransform(scaleX: 0.84, scaleY: 0.72, bounds: layer.bounds)
        FinderMotion.presentTransformSpring(
            layer: layer,
            from: startTransform,
            key: "finderx.hud.enter",
            stiffness: 440,
            damping: 29,
            mass: 0.85,
            initialVelocity: 3.0
        )
        FinderMotion.fadeWindow(panel, to: 1, duration: FinderMotion.Duration.quick, timing: FinderMotion.Timing.easeOut)
    }

    private func dismissAnimated() {
        guard isVisible, let panel, let glassView else { return }
        isVisible = false
        stopEqualizerAnimation()
        let generation = presentationGeneration

        if FinderMotion.shouldReduceMotion {
            panel.orderOut(nil)
            notifyIdle()
            return
        }

        if let layer = glassView.layer {
            let endTransform = topAnchoredTransform(scaleX: 0.88, scaleY: 0.76, bounds: layer.bounds)
            FinderMotion.dismissTransform(
                layer: layer,
                to: endTransform,
                key: "finderx.hud.exit",
                removeKey: "finderx.hud.enter",
                duration: FinderMotion.Duration.medium
            )
        }

        FinderMotion.fadeWindow(panel, to: 0, duration: FinderMotion.Duration.medium, timing: FinderMotion.Timing.easeIn) { [weak self] in
            Task { @MainActor in
                guard let self, !self.isVisible, self.presentationGeneration == generation else { return }
                self.panel?.orderOut(nil)
                self.glassView?.layer?.removeAllAnimations()
                self.glassView?.layer?.transform = CATransform3DIdentity
                self.notifyIdle()
            }
        }
    }
}
