import AppKit
import QuartzCore

// MARK: - FinderMotion: Spring Physics, Stagger & Semantic Symbol Micro-Animations

enum FinderMotion {
    enum SpringPreset {
        /// Fast, crisp UI control response (panels, switches, pills).
        case snappy
        /// Tab/segment active indicator FLIP glide.
        case indicator
        /// Micro tactile press / icon pop.
        case micro
        /// Soft drawer/sheet entrance.
        case gentle
        /// Expressive badge / confirmation bounce.
        case bouncy

        var stiffness: CGFloat {
            switch self {
            case .snappy: return 420
            case .indicator: return 380
            case .micro: return 540
            case .gentle: return 260
            case .bouncy: return 340
            }
        }

        var damping: CGFloat {
            switch self {
            case .snappy: return 32
            case .indicator: return 30
            case .micro: return 28
            case .gentle: return 28
            case .bouncy: return 19
            }
        }

        var mass: CGFloat {
            switch self {
            case .snappy: return 1.0
            case .indicator: return 0.95
            case .micro: return 0.8
            case .gentle: return 1.05
            case .bouncy: return 0.95
            }
        }
    }

    enum SymbolFeedback {
        case bounce
        case pulse
        case pop
        case wiggle
    }

    static var shouldReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func makeSpring(
        keyPath: String,
        preset: SpringPreset = .snappy,
        from: Any? = nil,
        to: Any? = nil,
        initialVelocity: CGFloat = 0
    ) -> CASpringAnimation {
        let anim = CASpringAnimation(keyPath: keyPath)
        anim.stiffness = preset.stiffness
        anim.damping = preset.damping
        anim.mass = preset.mass
        anim.initialVelocity = initialVelocity
        anim.fromValue = from
        anim.toValue = to
        anim.duration = anim.settlingDuration
        anim.isRemovedOnCompletion = true
        return anim
    }

    /// Subtle tactile press-down scale (1.0 -> 0.965) anchored around layer center.
    static func animatePressDown(_ view: NSView, scale: CGFloat = 0.965) {
        guard !shouldReduceMotion else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let target = centeredScaleTransform(for: layer.bounds, scale: scale)
        let anim = makeSpring(
            keyPath: "transform",
            preset: .micro,
            from: layer.presentation()?.transform ?? layer.transform,
            to: target
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = target
        CATransaction.commit()
        layer.add(anim, forKey: "finderMotion.press")
    }

    /// Releases tactile press back to identity with spring bounce.
    static func animatePressUp(_ view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        if shouldReduceMotion {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
            return
        }
        let anim = makeSpring(
            keyPath: "transform",
            preset: .micro,
            from: layer.presentation()?.transform ?? layer.transform,
            to: CATransform3DIdentity
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
        layer.add(anim, forKey: "finderMotion.press")
    }

    /// Quick tactile pulse (scale down slightly then spring back) for click feedback.
    static func animateTapPop(_ view: NSView, scale: CGFloat = 0.92) {
        guard !shouldReduceMotion else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let start = centeredScaleTransform(for: layer.bounds, scale: scale)
        let anim = makeSpring(
            keyPath: "transform",
            preset: .bouncy,
            from: start,
            to: CATransform3DIdentity
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
        layer.add(anim, forKey: "finderMotion.tapPop")
    }

    /// Smooth spring FLIP transition for an indicator view moving from `oldFrame` to `newFrame`.
    static func animateIndicatorFrame(
        _ view: NSView,
        from oldFrame: NSRect,
        to newFrame: NSRect,
        preset: SpringPreset = .indicator,
        onLayout: (() -> Void)? = nil
    ) {
        view.wantsLayer = true
        guard let layer = view.layer, !shouldReduceMotion, oldFrame.width > 1, newFrame.width > 1 else {
            view.frame = newFrame
            onLayout?()
            return
        }

        let anchor = layer.anchorPoint
        let oldPos = CGPoint(x: oldFrame.origin.x + oldFrame.width * anchor.x, y: oldFrame.origin.y + oldFrame.height * anchor.y)
        let newPos = CGPoint(x: newFrame.origin.x + newFrame.width * anchor.x, y: newFrame.origin.y + newFrame.height * anchor.y)
        let oldBounds = CGRect(origin: .zero, size: oldFrame.size)
        let newBounds = CGRect(origin: .zero, size: newFrame.size)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.frame = newFrame
        onLayout?()
        CATransaction.commit()

        let posAnim = makeSpring(
            keyPath: "position",
            preset: preset,
            from: NSValue(point: oldPos),
            to: NSValue(point: newPos)
        )
        let boundsAnim = makeSpring(
            keyPath: "bounds",
            preset: preset,
            from: NSValue(rect: oldBounds),
            to: NSValue(rect: newBounds)
        )
        layer.add(posAnim, forKey: "finderMotion.indicatorPos")
        layer.add(boundsAnim, forKey: "finderMotion.indicatorBounds")
    }

    /// Capped staggered entrance (total stagger delay capped at `maxTotalDelay` <= 0.18s).
    static func staggerEntrance(
        _ views: [NSView],
        stepDelay: CFTimeInterval = 0.024,
        maxTotalDelay: CFTimeInterval = 0.18,
        yOffset: CGFloat = 6,
        preset: SpringPreset = .snappy
    ) {
        guard !views.isEmpty else { return }
        if shouldReduceMotion {
            for view in views {
                view.wantsLayer = true
                view.layer?.opacity = 1
                view.layer?.transform = CATransform3DIdentity
            }
            return
        }

        let now = CACurrentMediaTime()
        let count = views.count
        let effectiveStep: CFTimeInterval
        if count > 1 {
            effectiveStep = min(stepDelay, maxTotalDelay / Double(count - 1))
        } else {
            effectiveStep = 0
        }

        for (index, view) in views.enumerated() {
            view.wantsLayer = true
            guard let layer = view.layer else { continue }
            let delay = effectiveStep * Double(index)

            let startTransform = CATransform3DMakeTranslation(0, -yOffset, 0)
            let moveAnim = makeSpring(
                keyPath: "transform",
                preset: preset,
                from: startTransform,
                to: CATransform3DIdentity
            )
            moveAnim.beginTime = now + delay
            moveAnim.fillMode = .backwards

            let fadeAnim = CABasicAnimation(keyPath: "opacity")
            fadeAnim.fromValue = 0.0
            fadeAnim.toValue = 1.0
            fadeAnim.duration = 0.18
            fadeAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fadeAnim.beginTime = now + delay
            fadeAnim.fillMode = .backwards

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 1.0
            layer.transform = CATransform3DIdentity
            CATransaction.commit()

            layer.add(moveAnim, forKey: "finderMotion.staggerMove")
            layer.add(fadeAnim, forKey: "finderMotion.staggerFade")
        }
    }

    /// Snappy spring pop-in for floating panels (Spotlight, FileShelf, etc.).
    static func presentPanelSpring(
        _ contentView: NSView?,
        scaleFrom: CGFloat = 0.97,
        yOffset: CGFloat = 6,
        preset: SpringPreset = .snappy
    ) {
        guard let contentView, !shouldReduceMotion else { return }
        contentView.wantsLayer = true
        guard let layer = contentView.layer else { return }

        let bounds = layer.bounds
        var start = centeredScaleTransform(for: bounds, scale: scaleFrom)
        start = CATransform3DTranslate(start, 0, yOffset, 0)

        let transformAnim = makeSpring(
            keyPath: "transform",
            preset: preset,
            from: start,
            to: CATransform3DIdentity
        )
        let opacityAnim = CABasicAnimation(keyPath: "opacity")
        opacityAnim.fromValue = 0.0
        opacityAnim.toValue = 1.0
        opacityAnim.duration = 0.14
        opacityAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.opacity = 1.0
        CATransaction.commit()

        layer.add(transformAnim, forKey: "finderMotion.panelPop")
        layer.add(opacityAnim, forKey: "finderMotion.panelFade")
    }

    /// Triggers native macOS 14+ SF Symbol effects when an `NSImageView` is available,
    /// falling back gracefully to a crisp spring tap-pop on macOS 13 or `NSButton` controls.
    static func triggerSymbolFeedback(on view: NSView, kind: SymbolFeedback = .bounce) {
        guard !shouldReduceMotion else { return }
        if #available(macOS 14.0, *), let imageView = view as? NSImageView {
            switch kind {
            case .bounce:
                imageView.addSymbolEffect(.bounce, options: .nonRepeating)
            case .pulse:
                imageView.addSymbolEffect(.pulse, options: .nonRepeating)
            case .pop:
                imageView.addSymbolEffect(.bounce.up, options: .nonRepeating)
            case .wiggle:
                imageView.addSymbolEffect(.bounce.byLayer, options: .nonRepeating)
            }
            return
        }
        // Fallback for NSButton or macOS 13
        switch kind {
        case .bounce, .pop:
            animateTapPop(view, scale: 0.90)
        case .pulse:
            animateTapPop(view, scale: 0.94)
        case .wiggle:
            animateMicroWiggle(view)
        }
    }

    /// Replaces an NSImageView's symbol with native macOS 14+ `.replace.downUp` transition or spring pop.
    static func replaceSymbol(
        on imageView: NSImageView,
        systemSymbolName: String,
        accessibilityDescription: String? = nil,
        symbolConfiguration: NSImage.SymbolConfiguration? = nil
    ) {
        guard let base = NSImage(systemSymbolName: systemSymbolName, accessibilityDescription: accessibilityDescription) else {
            return
        }
        let img = symbolConfiguration.map { base.withSymbolConfiguration($0) ?? base } ?? base
        if #available(macOS 14.0, *), !shouldReduceMotion {
            imageView.setSymbolImage(img, contentTransition: .replace.downUp)
        } else {
            imageView.image = img
            animateTapPop(imageView, scale: 0.88)
        }
    }

    private static func animateMicroWiggle(_ view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let anim = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        anim.values = [0, -0.10, 0.09, -0.05, 0.03, 0]
        anim.keyTimes = [0, 0.18, 0.42, 0.65, 0.84, 1.0]
        anim.duration = 0.28
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(anim, forKey: "finderMotion.wiggle")
    }

    private static func centeredScaleTransform(for bounds: CGRect, scale: CGFloat) -> CATransform3D {
        let cx = bounds.midX
        let cy = bounds.midY
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }
}

// MARK: - SemanticAuraView: Lightweight Bottom Feathered Task State Aura

final class SemanticAuraView: NSView {
    enum State: Equatable {
        case idle
        case running
        case completed
        case error
    }

    private let glowLayer = CAGradientLayer()
    private let edgeBloomLayer = CAGradientLayer()
    private var state: State = .idle
    private var transientWorkItem: DispatchWorkItem?
    private var windowObservers: [NSObjectProtocol] = []
    private var isPausedForWindow = false
    private var runningStartedAt: CFTimeInterval?
    private var isHoldingCompletion = false

    /// Tasks running longer than this duration hold their completion glow while unfocused
    /// until the user returns, then fade smoothly (inspired by obsidian-prism conv-aura).
    var longTaskThreshold: TimeInterval = 15.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    deinit {
        transientWorkItem?.cancel()
        detachWindowObservers()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func setupLayers() {
        wantsLayer = true
        guard let root = layer else { return }
        root.masksToBounds = true

        glowLayer.type = .radial
        glowLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        glowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        glowLayer.locations = [0.0, 0.45, 1.0]
        glowLayer.opacity = 0

        edgeBloomLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        edgeBloomLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        edgeBloomLayer.locations = [0.0, 0.22, 0.5, 0.78, 1.0]
        edgeBloomLayer.opacity = 0

        root.addSublayer(glowLayer)
        root.addSublayer(edgeBloomLayer)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glowLayer.frame = bounds
        edgeBloomLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 2.0)
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        detachWindowObservers()
        guard let win = window else {
            isPausedForWindow = true
            pauseBreathing()
            return
        }
        let nc = NotificationCenter.default
        windowObservers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: win, queue: .main) { [weak self, weak win] _ in
            guard let self, let win else { return }
            let visible = win.occlusionState.contains(.visible)
            self.isPausedForWindow = !visible
            if visible {
                self.applyStateVisuals(animated: true)
            } else {
                self.pauseBreathing()
            }
        })
        windowObservers.append(nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: win, queue: .main) { [weak self] _ in
            self?.releaseCompletionHoldIfNeeded()
        })
        windowObservers.append(nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.releaseCompletionHoldIfNeeded()
        })
        windowObservers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
            self?.isPausedForWindow = true
            self?.isHoldingCompletion = false
            self?.pauseBreathing()
        })
        isPausedForWindow = !win.occlusionState.contains(.visible)
        applyStateVisuals(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyStateVisuals(animated: false)
    }

    func setState(_ newState: State, autoFadeAfter: TimeInterval? = nil) {
        transientWorkItem?.cancel()
        transientWorkItem = nil

        let previousElapsed: TimeInterval
        if newState == .running {
            if runningStartedAt == nil {
                runningStartedAt = CACurrentMediaTime()
            }
            previousElapsed = 0
            isHoldingCompletion = false
        } else {
            previousElapsed = runningStartedAt.map { CACurrentMediaTime() - $0 } ?? 0
            runningStartedAt = nil
            isHoldingCompletion = false
        }

        state = newState

        let isUnfocused = !NSApp.isActive || !(window?.isKeyWindow == true)
        if newState == .completed && previousElapsed >= longTaskThreshold && isUnfocused {
            isHoldingCompletion = true
            applyStateVisuals(animated: true)
            return
        }

        applyStateVisuals(animated: true)

        let defaultFade: TimeInterval?
        switch newState {
        case .completed: defaultFade = autoFadeAfter ?? 2.2
        case .error: defaultFade = autoFadeAfter ?? 2.8
        case .idle, .running: defaultFade = nil
        }

        if let delay = defaultFade {
            scheduleFadeToIdle(after: delay, expectedState: newState)
        }
    }

    private func releaseCompletionHoldIfNeeded() {
        guard isHoldingCompletion, state == .completed else { return }
        isHoldingCompletion = false
        scheduleFadeToIdle(after: 0.6, expectedState: .completed)
    }

    private func scheduleFadeToIdle(after delay: TimeInterval, expectedState: State) {
        transientWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.state == expectedState else { return }
            self.state = .idle
            self.isHoldingCompletion = false
            self.applyStateVisuals(animated: true)
        }
        transientWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func applyStateVisuals(animated: Bool) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let reduceMotion = FinderMotion.shouldReduceMotion

        let primaryColor: NSColor
        let targetOpacity: Float
        let edgeOpacity: Float

        switch state {
        case .idle:
            primaryColor = .clear
            targetOpacity = 0.0
            edgeOpacity = 0.0
        case .running:
            primaryColor = isDark
                ? NSColor(calibratedRed: 0.34, green: 0.62, blue: 1.0, alpha: 1.0)
                : NSColor(calibratedRed: 0.14, green: 0.48, blue: 0.96, alpha: 1.0)
            targetOpacity = isDark ? 0.32 : 0.22
            edgeOpacity = isDark ? 0.65 : 0.50
        case .completed:
            primaryColor = isDark
                ? NSColor(calibratedRed: 0.20, green: 0.84, blue: 0.56, alpha: 1.0)
                : NSColor(calibratedRed: 0.10, green: 0.68, blue: 0.42, alpha: 1.0)
            let holdScale: Float = isHoldingCompletion ? 0.78 : 1.0
            targetOpacity = (isDark ? 0.34 : 0.24) * holdScale
            edgeOpacity = (isDark ? 0.72 : 0.55) * holdScale
        case .error:
            primaryColor = isDark
                ? NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.34, alpha: 1.0)
                : NSColor(calibratedRed: 0.88, green: 0.22, blue: 0.22, alpha: 1.0)
            targetOpacity = isDark ? 0.34 : 0.24
            edgeOpacity = isDark ? 0.72 : 0.55
        }

        let clear = primaryColor.withAlphaComponent(0).cgColor
        let mid = primaryColor.withAlphaComponent(0.38).cgColor
        let strong = primaryColor.withAlphaComponent(0.82).cgColor

        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.32)
        glowLayer.colors = [strong, mid, clear]
        edgeBloomLayer.colors = [clear, mid, strong, mid, clear]
        glowLayer.opacity = targetOpacity
        edgeBloomLayer.opacity = edgeOpacity
        CATransaction.commit()

        if state == .running && !reduceMotion && !isPausedForWindow {
            startBreathing(baseOpacity: targetOpacity)
        } else {
            pauseBreathing()
        }
    }

    private func startBreathing(baseOpacity: Float) {
        guard glowLayer.animation(forKey: "finderMotion.auraBreathe") == nil else { return }
        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = baseOpacity * 0.62
        breathe.toValue = min(1.0, baseOpacity * 1.18)
        breathe.duration = 1.65
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glowLayer.add(breathe, forKey: "finderMotion.auraBreathe")
    }

    private func pauseBreathing() {
        glowLayer.removeAnimation(forKey: "finderMotion.auraBreathe")
    }

    private func detachWindowObservers() {
        let nc = NotificationCenter.default
        for obs in windowObservers {
            nc.removeObserver(obs)
        }
        windowObservers.removeAll()
    }
}

// MARK: - CrystalProgressBarView: Optical Glass Progress Bar with Specular Sweep

final class CrystalProgressBarView: NSView {
    var fraction: Double = 0 {
        didSet {
            let clamped = max(0, min(1, fraction))
            let delta = abs(clamped - oldValue)
            if fraction != clamped { fraction = clamped }
            if !isIndeterminate {
                layoutLayers(animated: true)
                if delta >= 0.14 || (clamped >= 0.999 && oldValue < 0.999) {
                    wake()
                }
            }
        }
    }

    var isIndeterminate: Bool = false {
        didSet {
            guard isIndeterminate != oldValue else { return }
            updateIndeterminateAnimation()
            layoutLayers(animated: false)
        }
    }

    var tintColor: NSColor? {
        didSet { updateColors() }
    }

    private let trackLayer = CALayer()
    private let trackSpecular = CAGradientLayer()
    private let fillLayer = CAGradientLayer()
    private let fillTopSpecular = CAGradientLayer()
    private let sweepLayer = CAGradientLayer()
    private let indeterminateBand = CAGradientLayer()
    private var windowObservers: [NSObjectProtocol] = []
    private var isPausedForWindow = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    deinit {
        detachWindowObservers()
    }

    private func setupLayers() {
        wantsLayer = true
        guard let root = layer else { return }
        root.masksToBounds = false

        trackLayer.masksToBounds = true
        trackLayer.cornerCurve = .continuous

        trackSpecular.startPoint = CGPoint(x: 0.5, y: 1.0)
        trackSpecular.endPoint = CGPoint(x: 0.5, y: 0.0)

        fillLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        fillLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        fillLayer.cornerCurve = .continuous
        fillLayer.masksToBounds = true

        fillTopSpecular.startPoint = CGPoint(x: 0.5, y: 1.0)
        fillTopSpecular.endPoint = CGPoint(x: 0.5, y: 0.0)

        sweepLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        sweepLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        sweepLayer.locations = [0.0, 0.35, 0.5, 0.65, 1.0]
        sweepLayer.opacity = 0

        indeterminateBand.startPoint = CGPoint(x: 0.0, y: 0.5)
        indeterminateBand.endPoint = CGPoint(x: 1.0, y: 0.5)
        indeterminateBand.locations = [0.0, 0.25, 0.5, 0.75, 1.0]
        indeterminateBand.isHidden = true

        trackLayer.addSublayer(trackSpecular)
        trackLayer.addSublayer(fillLayer)
        fillLayer.addSublayer(fillTopSpecular)
        fillLayer.addSublayer(sweepLayer)
        trackLayer.addSublayer(indeterminateBand)
        root.addSublayer(trackLayer)

        updateColors()
    }

    override func layout() {
        super.layout()
        layoutLayers(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override var isHidden: Bool {
        didSet {
            guard isHidden != oldValue else { return }
            updateIndeterminateAnimation()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        detachWindowObservers()
        guard let win = window else {
            isPausedForWindow = true
            updateIndeterminateAnimation()
            return
        }
        let nc = NotificationCenter.default
        windowObservers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: win, queue: .main) { [weak self, weak win] _ in
            guard let self, let win else { return }
            let paused = !win.occlusionState.contains(.visible)
            guard self.isPausedForWindow != paused else { return }
            self.isPausedForWindow = paused
            self.updateIndeterminateAnimation()
        })
        windowObservers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
            self?.isPausedForWindow = true
            self?.updateIndeterminateAnimation()
        })
        isPausedForWindow = !win.occlusionState.contains(.visible)
        updateIndeterminateAnimation()
    }

    private func detachWindowObservers() {
        let nc = NotificationCenter.default
        for obs in windowObservers {
            nc.removeObserver(obs)
        }
        windowObservers.removeAll()
    }

    /// Triggers a one-shot optical specular light sweep across the filled bar, then sleeps at 0% CPU/GPU.
    func wake() {
        guard !FinderMotion.shouldReduceMotion, !isIndeterminate, !isPausedForWindow, bounds.width > 12 else { return }
        let fillWidth = max(12, bounds.width * CGFloat(fraction))
        let sweepWidth = max(28, fillWidth * 0.45)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweepLayer.frame = CGRect(x: -sweepWidth, y: 0, width: sweepWidth, height: bounds.height)
        sweepLayer.opacity = 1.0
        CATransaction.commit()

        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = -sweepWidth * 0.5
        move.toValue = fillWidth + sweepWidth * 0.5
        move.duration = 0.62
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, 0.9, 0.7, 0.0]
        fade.keyTimes = [0.0, 0.22, 0.72, 1.0]
        fade.duration = 0.62

        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = 0.62
        group.isRemovedOnCompletion = true

        sweepLayer.removeAnimation(forKey: "finderMotion.crystalWake")
        sweepLayer.add(group, forKey: "finderMotion.crystalWake")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweepLayer.opacity = 0
        CATransaction.commit()
    }

    private func updateColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let base = tintColor ?? NSColor.controlAccentColor

        trackLayer.backgroundColor = (isDark
            ? NSColor.white.withAlphaComponent(0.11)
            : NSColor.black.withAlphaComponent(0.08)).cgColor
        trackLayer.borderWidth = 0.5
        trackLayer.borderColor = (isDark
            ? NSColor.white.withAlphaComponent(0.14)
            : NSColor.black.withAlphaComponent(0.09)).cgColor

        trackSpecular.colors = [
            NSColor.white.withAlphaComponent(isDark ? 0.12 : 0.45).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor
        ]

        let lighter = base.blended(withFraction: isDark ? 0.24 : 0.16, of: .white) ?? base
        fillLayer.colors = [
            base.withAlphaComponent(0.92).cgColor,
            lighter.withAlphaComponent(0.98).cgColor
        ]

        fillTopSpecular.colors = [
            NSColor.white.withAlphaComponent(isDark ? 0.42 : 0.55).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor
        ]

        sweepLayer.colors = [
            NSColor.white.withAlphaComponent(0.0).cgColor,
            NSColor.white.withAlphaComponent(0.28).cgColor,
            NSColor.white.withAlphaComponent(0.72).cgColor,
            NSColor.white.withAlphaComponent(0.28).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor
        ]

        indeterminateBand.colors = [
            base.withAlphaComponent(0.0).cgColor,
            base.withAlphaComponent(0.45).cgColor,
            lighter.withAlphaComponent(0.95).cgColor,
            base.withAlphaComponent(0.45).cgColor,
            base.withAlphaComponent(0.0).cgColor
        ]
    }

    private func layoutLayers(animated: Bool) {
        let radius = bounds.height * 0.5
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.22)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0))

        trackLayer.frame = bounds
        trackLayer.cornerRadius = radius
        trackSpecular.frame = CGRect(x: 0, y: bounds.height * 0.5, width: bounds.width, height: bounds.height * 0.5)

        if isIndeterminate {
            fillLayer.isHidden = true
            indeterminateBand.isHidden = false
            let bandW = max(44, bounds.width * 0.38)
            indeterminateBand.frame = CGRect(x: -bandW, y: 0, width: bandW, height: bounds.height)
            indeterminateBand.cornerRadius = radius
        } else {
            indeterminateBand.isHidden = true
            fillLayer.isHidden = fraction <= 0.001
            let fillW = max(bounds.height, bounds.width * CGFloat(fraction))
            let clampedW = min(bounds.width, fillW)
            fillLayer.frame = CGRect(x: 0, y: 0, width: clampedW, height: bounds.height)
            fillLayer.cornerRadius = radius
            fillTopSpecular.frame = CGRect(x: 0, y: bounds.height * 0.45, width: clampedW, height: bounds.height * 0.55)
        }
        CATransaction.commit()

        if isIndeterminate {
            updateIndeterminateAnimation()
        }
    }

    private func updateIndeterminateAnimation() {
        indeterminateBand.removeAnimation(forKey: "finderMotion.indeterminate")
        guard isIndeterminate, !isHidden, !isPausedForWindow, window != nil, bounds.width > 8 else { return }

        let bandW = max(44, bounds.width * 0.38)
        if FinderMotion.shouldReduceMotion {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            indeterminateBand.frame = CGRect(x: (bounds.width - bandW) * 0.5, y: 0, width: bandW, height: bounds.height)
            CATransaction.commit()
            return
        }

        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -bandW * 0.5
        sweep.toValue = bounds.width + bandW * 0.5
        sweep.duration = 1.25
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(controlPoints: 0.42, 0.0, 0.58, 1.0)
        indeterminateBand.add(sweep, forKey: "finderMotion.indeterminate")
    }
}

// MARK: - LiquidVialGaugeView: Damped Settling Liquid Gauge (0% Idle CPU/GPU)

final class LiquidVialGaugeView: NSView {
    var accentColor: NSColor = .systemBlue {
        didSet { updateColors() }
    }

    private var targetLevel: CGFloat = 0.0
    private var displayedLevel: CGFloat = 0.0
    private var velocity: CGFloat = 0.0
    private var waveAmplitude: CGFloat = 0.0
    private var wavePhase: CGFloat = 0.0
    private var animationTimer: Timer?
    private var windowObservers: [NSObjectProtocol] = []

    private let vesselLayer = CALayer()
    private let liquidClipLayer = CALayer()
    private let liquidWaveLayer = CAShapeLayer()
    private let meniscusLayer = CAShapeLayer()
    private let glassHighlightLayer = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    deinit {
        stopAnimationLoop()
        detachWindowObservers()
    }

    private func setupLayers() {
        wantsLayer = true
        guard let root = layer else { return }
        root.masksToBounds = false

        vesselLayer.cornerCurve = .continuous
        vesselLayer.masksToBounds = true
        vesselLayer.borderWidth = 0.75

        liquidClipLayer.masksToBounds = true
        liquidWaveLayer.strokeColor = nil

        meniscusLayer.fillColor = nil
        meniscusLayer.lineWidth = 1.25
        meniscusLayer.lineCap = .round

        glassHighlightLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        glassHighlightLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        glassHighlightLayer.locations = [0.0, 0.28, 0.55, 1.0]

        vesselLayer.addSublayer(liquidClipLayer)
        liquidClipLayer.addSublayer(liquidWaveLayer)
        liquidClipLayer.addSublayer(meniscusLayer)
        vesselLayer.addSublayer(glassHighlightLayer)
        root.addSublayer(vesselLayer)

        updateColors()
        rebuildWavePath()
    }

    func setLevel(_ level: Double, animated: Bool = true) {
        let clamped = CGFloat(max(0.0, min(1.0, level)))
        let delta = abs(clamped - targetLevel)
        targetLevel = clamped

        let isWindowVisible = window?.occlusionState.contains(.visible) == true
        if !animated || FinderMotion.shouldReduceMotion || !isWindowVisible {
            displayedLevel = clamped
            velocity = 0
            waveAmplitude = 0
            stopAnimationLoop()
            rebuildWavePath()
            return
        }

        if delta >= 0.04 {
            waveAmplitude = min(3.2, waveAmplitude + delta * 8.5)
        }
        if abs(targetLevel - displayedLevel) >= 0.004 || waveAmplitude >= 0.06 {
            startAnimationLoopIfNeeded()
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        vesselLayer.frame = bounds
        vesselLayer.cornerRadius = min(bounds.width, bounds.height) * 0.36
        liquidClipLayer.frame = vesselLayer.bounds.insetBy(dx: 1, dy: 1)
        liquidClipLayer.cornerRadius = max(2, vesselLayer.cornerRadius - 1)
        glassHighlightLayer.frame = vesselLayer.bounds
        CATransaction.commit()
        rebuildWavePath()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        detachWindowObservers()
        guard let win = window else {
            stopAnimationLoop()
            return
        }
        let nc = NotificationCenter.default
        windowObservers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: win, queue: .main) { [weak self, weak win] _ in
            guard let self, let win else { return }
            if !win.occlusionState.contains(.visible) {
                self.displayedLevel = self.targetLevel
                self.velocity = 0
                self.waveAmplitude = 0
                self.stopAnimationLoop()
                self.rebuildWavePath()
            }
        })
        windowObservers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
            self?.stopAnimationLoop()
        })
        if !win.occlusionState.contains(.visible) {
            stopAnimationLoop()
        }
    }

    private func detachWindowObservers() {
        let nc = NotificationCenter.default
        for obs in windowObservers {
            nc.removeObserver(obs)
        }
        windowObservers.removeAll()
    }

    private func updateColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        vesselLayer.backgroundColor = (isDark
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.06)).cgColor
        vesselLayer.borderColor = (isDark
            ? NSColor.white.withAlphaComponent(0.18)
            : NSColor.black.withAlphaComponent(0.12)).cgColor

        liquidWaveLayer.fillColor = accentColor.withAlphaComponent(isDark ? 0.78 : 0.72).cgColor
        meniscusLayer.strokeColor = NSColor.white.withAlphaComponent(isDark ? 0.65 : 0.78).cgColor

        glassHighlightLayer.colors = [
            NSColor.white.withAlphaComponent(isDark ? 0.22 : 0.45).cgColor,
            NSColor.white.withAlphaComponent(isDark ? 0.06 : 0.14).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor,
            NSColor.white.withAlphaComponent(isDark ? 0.10 : 0.22).cgColor
        ]
    }

    private func startAnimationLoopIfNeeded() {
        guard animationTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepPhysics(dt: 1.0 / 60.0)
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func stopAnimationLoop() {
        animationTimer?.invalidate()
        animationTimer = nil
    }

    private func isSettled() -> Bool {
        abs(targetLevel - displayedLevel) < 0.002 && abs(velocity) < 0.002 && waveAmplitude < 0.06
    }

    private func stepPhysics(dt: CGFloat) {
        let stiffness: CGFloat = 42.0
        let damping: CGFloat = 9.5
        let force = (targetLevel - displayedLevel) * stiffness
        velocity = (velocity + force * dt) * max(0, 1.0 - damping * dt)
        displayedLevel = max(0, min(1, displayedLevel + velocity * dt))

        wavePhase += dt * 7.2
        waveAmplitude *= pow(0.14, dt)

        rebuildWavePath()

        if isSettled() {
            displayedLevel = targetLevel
            velocity = 0
            waveAmplitude = 0
            rebuildWavePath()
            stopAnimationLoop()
        }
    }

    private func rebuildWavePath() {
        let rect = liquidClipLayer.bounds
        guard rect.width > 2, rect.height > 2 else { return }

        let fillH = rect.height * displayedLevel
        let liquidPath = CGMutablePath()
        let meniscusPath = CGMutablePath()

        if fillH <= 0.5 {
            liquidWaveLayer.path = nil
            meniscusLayer.path = nil
            return
        }

        let steps = max(8, Int(rect.width / 2.5))
        let baseY = min(rect.height - 1, max(1, fillH))

        liquidPath.move(to: CGPoint(x: 0, y: 0))
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let x = t * rect.width
            let waveY = sin(t * .pi * 2.0 + wavePhase) * waveAmplitude
            let y = min(rect.height, max(0, baseY + waveY))
            if i == 0 {
                liquidPath.addLine(to: CGPoint(x: x, y: y))
                meniscusPath.move(to: CGPoint(x: x, y: y))
            } else {
                liquidPath.addLine(to: CGPoint(x: x, y: y))
                meniscusPath.addLine(to: CGPoint(x: x, y: y))
            }
        }
        liquidPath.addLine(to: CGPoint(x: rect.width, y: 0))
        liquidPath.closeSubpath()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        liquidWaveLayer.path = liquidPath
        meniscusLayer.path = meniscusPath
        CATransaction.commit()
    }
}

// MARK: - ScanProgressOverlayView: Reusable Centered Empty-State Scan Indicator

@MainActor
final class ScanProgressOverlayView: NSView {
    private let spinner = NSProgressIndicator()
    let messageLabel = NSTextField(wrappingLabelWithString: "")
    let progressBar = CrystalProgressBarView()
    private let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        messageLabel.font = .systemFont(ofSize: 12, weight: .medium)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.alignment = .center
        messageLabel.maximumNumberOfLines = 3

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.isIndeterminate = true

        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(spinner)
        stack.addArrangedSubview(messageLabel)
        stack.addArrangedSubview(progressBar)
        addSubview(stack)

        NSLayoutConstraint.activate([
            progressBar.widthAnchor.constraint(equalToConstant: 180),
            progressBar.heightAnchor.constraint(equalToConstant: 4),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    func showScanning(message: String, fraction: Double? = nil) {
        isHidden = false
        messageLabel.stringValue = message
        spinner.isHidden = false
        spinner.startAnimation(nil)
        progressBar.isHidden = false
        if let fraction {
            progressBar.isIndeterminate = false
            progressBar.fraction = fraction
        } else {
            progressBar.isIndeterminate = true
        }
    }

    func updateProgress(fraction: Double?, message: String? = nil) {
        if let message {
            messageLabel.stringValue = message
        }
        if let fraction {
            progressBar.isIndeterminate = false
            progressBar.fraction = fraction
        }
    }

    func showStaticMessage(_ message: String) {
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        progressBar.isIndeterminate = false
        progressBar.isHidden = true
        messageLabel.stringValue = message
        isHidden = false
    }

    func hideAndStop() {
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        progressBar.isIndeterminate = false
        progressBar.isHidden = true
        isHidden = true
    }
}

// MARK: - ScanMotionController: Unified Reusable Liquid Glass Scanning Feedback

@MainActor
final class ScanMotionController {
    enum BarEdge {
        case top
        case bottom
    }

    private(set) var progressBar: CrystalProgressBarView?
    private(set) var auraView: SemanticAuraView?
    private weak var spinner: NSProgressIndicator?
    private weak var emptyOverlay: ScanProgressOverlayView?

    private var fadeOutWorkItem: DispatchWorkItem?
    private(set) var isActive: Bool = false

    deinit {
        fadeOutWorkItem?.cancel()
    }

    @discardableResult
    func attachProgressBar(
        to host: NSView,
        edge: BarEdge = .bottom,
        height: CGFloat = 3,
        horizontalInset: CGFloat = 0,
        tintColor: NSColor? = nil
    ) -> CrystalProgressBarView {
        let bar = CrystalProgressBarView()
        bar.tintColor = tintColor
        bar.isHidden = true
        bar.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(bar)

        var constraints: [NSLayoutConstraint] = [
            bar.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: horizontalInset),
            bar.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -horizontalInset),
            bar.heightAnchor.constraint(equalToConstant: height),
        ]
        switch edge {
        case .top:
            constraints.append(bar.topAnchor.constraint(equalTo: host.topAnchor))
        case .bottom:
            constraints.append(bar.bottomAnchor.constraint(equalTo: host.bottomAnchor))
        }
        NSLayoutConstraint.activate(constraints)
        self.progressBar = bar
        return bar
    }

    @discardableResult
    func attachAura(
        to host: NSView,
        height: CGFloat = 44,
        positioned place: NSWindow.OrderingMode? = nil,
        relativeTo otherView: NSView? = nil
    ) -> SemanticAuraView {
        let aura = SemanticAuraView()
        aura.translatesAutoresizingMaskIntoConstraints = false
        if let place, let otherView {
            host.addSubview(aura, positioned: place, relativeTo: otherView)
        } else {
            host.addSubview(aura)
        }
        NSLayoutConstraint.activate([
            aura.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            aura.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            aura.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            aura.heightAnchor.constraint(equalToConstant: height),
        ])
        self.auraView = aura
        return aura
    }

    func bindSpinner(_ spinner: NSProgressIndicator) {
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        self.spinner = spinner
    }

    func bindEmptyOverlay(_ overlay: ScanProgressOverlayView) {
        self.emptyOverlay = overlay
    }

    func beginScan(
        indeterminate: Bool = true,
        initialFraction: Double = 0.0,
        emptyMessage: String? = nil,
        showEmptyOverlay: Bool = false
    ) {
        fadeOutWorkItem?.cancel()
        fadeOutWorkItem = nil
        isActive = true

        if let spinner {
            spinner.isHidden = false
            spinner.startAnimation(nil)
        }

        if let bar = progressBar {
            bar.alphaValue = 1.0
            bar.isHidden = false
            bar.isIndeterminate = indeterminate
            if !indeterminate {
                bar.fraction = initialFraction
            }
        }

        auraView?.setState(.running)

        if showEmptyOverlay, let overlay = emptyOverlay, let msg = emptyMessage {
            overlay.showScanning(message: msg, fraction: indeterminate ? nil : initialFraction)
        }
    }

    func updateProgress(fraction: Double?, emptyMessage: String? = nil) {
        guard isActive else { return }
        if let bar = progressBar {
            bar.alphaValue = 1.0
            bar.isHidden = false
            if let fraction {
                bar.isIndeterminate = false
                bar.fraction = fraction
            } else {
                bar.isIndeterminate = true
            }
        }
        if let overlay = emptyOverlay, !overlay.isHidden {
            overlay.updateProgress(fraction: fraction, message: emptyMessage)
        }
    }

    func hideEmptyOverlay() {
        emptyOverlay?.hideAndStop()
    }

    func finishScan(isError: Bool = false) {
        fadeOutWorkItem?.cancel()
        fadeOutWorkItem = nil
        isActive = false

        spinner?.stopAnimation(nil)
        spinner?.isHidden = true
        emptyOverlay?.hideAndStop()
        auraView?.setState(isError ? .error : .completed)

        guard let bar = progressBar, !bar.isHidden else { return }
        if FinderMotion.shouldReduceMotion {
            bar.isIndeterminate = false
            bar.isHidden = true
            return
        }

        bar.isIndeterminate = false
        bar.fraction = 1.0
        bar.wake()

        let work = DispatchWorkItem { [weak self, weak bar] in
            guard let self, let bar, !self.isActive else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                bar.animator().alphaValue = 0.0
            }, completionHandler: { [weak self, weak bar] in
                Task { @MainActor in
                    guard let self, let bar, !self.isActive else { return }
                    bar.isHidden = true
                    bar.alphaValue = 1.0
                }
            })
        }
        fadeOutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    func cancelScan() {
        fadeOutWorkItem?.cancel()
        fadeOutWorkItem = nil
        isActive = false

        spinner?.stopAnimation(nil)
        spinner?.isHidden = true
        emptyOverlay?.hideAndStop()
        if let bar = progressBar {
            bar.isIndeterminate = false
            bar.isHidden = true
            bar.alphaValue = 1.0
        }
        auraView?.setState(.idle)
    }
}

// MARK: - AppearanceTransitionAnimator: Day/Night Celestial Arc & Circular Ripple Reveal

@MainActor
enum AppearanceTransitionAnimator {
    private static var pendingOriginScreenPoint: NSPoint?
    private static var activeOverlays: [AppearanceTransitionOverlayView] = []
    private static var cleanupWorkItem: DispatchWorkItem?

    /// Records the screen-space origin (e.g., toolbar sun/moon button click location) for the next theme transition.
    static func setNextOrigin(_ screenPoint: NSPoint?) {
        pendingOriginScreenPoint = screenPoint
    }

    static func clearPendingOrigin() {
        pendingOriginScreenPoint = nil
    }

    /// Runs a circular ripple reveal + dawn/dusk wavefront glow + Sun↔Moon orbital arc (日升月降 / 月落日升)
    /// across visible Finder X windows when switching between Light and Dark mode.
    static func transition(toDark: Bool, applyChanges: () -> Void) {
        let originScreen = pendingOriginScreenPoint
        pendingOriginScreenPoint = nil

        cancelActiveTransitions()

        guard !FinderMotion.shouldReduceMotion else {
            applyChanges()
            return
        }

        let eligibleWindows = NSApp.windows.filter { win in
            win.isVisible
                && !win.isMiniaturized
                && win.alphaValue > 0.05
                && win.styleMask.contains(.titled)
                && win.contentView != nil
                && win.frame.width >= 260
                && win.frame.height >= 180
        }

        guard !eligibleWindows.isEmpty else {
            applyChanges()
            return
        }

        // Choose the primary window for the upper-sky celestial Sun↔Moon arc so multi-window setups stay clean.
        let celestialHostWindow: NSWindow? =
            eligibleWindows.first(where: { $0.isKeyWindow })
            ?? eligibleWindows.first(where: { $0.isMainWindow })
            ?? eligibleWindows.max(by: { ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height) })

        // 1. Freeze old-theme snapshots BEFORE flipping NSApp.appearance.
        struct PreparedWindow {
            let window: NSWindow
            let contentView: NSView
            let snapshot: CGImage
            let localOrigin: CGPoint
            let showCelestial: Bool
        }

        var prepared: [PreparedWindow] = []
        for win in eligibleWindows {
            guard let contentView = win.contentView else { continue }
            let bounds = contentView.bounds
            guard bounds.width > 1, bounds.height > 1 else { continue }
            guard let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else { continue }
            contentView.cacheDisplay(in: bounds, to: rep)
            guard let cgImage = rep.cgImage else { continue }

            let fallbackOrigin = CGPoint(x: bounds.midX, y: max(bounds.midY, bounds.maxY - 36))
            let localOrigin: CGPoint
            if let screenPt = originScreen {
                let winPt = win.convertPoint(fromScreen: screenPt)
                let viewPt = contentView.convert(winPt, from: nil)
                if bounds.insetBy(dx: -80, dy: -80).contains(viewPt) {
                    localOrigin = CGPoint(
                        x: max(0, min(bounds.width, viewPt.x)),
                        y: max(0, min(bounds.height, viewPt.y))
                    )
                } else {
                    localOrigin = fallbackOrigin
                }
            } else {
                localOrigin = fallbackOrigin
            }

            prepared.append(PreparedWindow(
                window: win,
                contentView: contentView,
                snapshot: cgImage,
                localOrigin: localOrigin,
                showCelestial: (win === celestialHostWindow)
            ))
        }

        guard !prepared.isEmpty else {
            applyChanges()
            return
        }

        // 2. Mount frozen old-theme overlays immediately on top of each window.
        var createdOverlays: [AppearanceTransitionOverlayView] = []
        for item in prepared {
            let overlay = AppearanceTransitionOverlayView(
                frame: item.contentView.bounds,
                snapshot: item.snapshot,
                toDark: toDark,
                origin: item.localOrigin,
                showCelestial: item.showCelestial,
                backingScale: item.window.backingScaleFactor
            )
            overlay.autoresizingMask = [.width, .height]
            item.contentView.addSubview(overlay, positioned: .above, relativeTo: nil)
            createdOverlays.append(overlay)
        }
        activeOverlays = createdOverlays

        // 3. Apply the actual Light/Dark appearance underneath while the old snapshot masks it.
        applyChanges()

        // 4. Kick off the circular ripple expansion + celestial arc animation.
        for overlay in createdOverlays {
            overlay.startAnimation()
        }

        // 5. Tear down overlays cleanly after completion so idle CPU/GPU returns to 0%.
        let work = DispatchWorkItem {
            cancelActiveTransitions()
        }
        cleanupWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + AppearanceTransitionOverlayView.totalDuration + 0.08, execute: work)
    }

    private static func cancelActiveTransitions() {
        cleanupWorkItem?.cancel()
        cleanupWorkItem = nil
        for overlay in activeOverlays {
            overlay.removeFromSuperview()
        }
        activeOverlays.removeAll()
    }
}

private final class AppearanceTransitionOverlayView: NSView {
    static let rippleDuration: CFTimeInterval = 1.15
    static let totalDuration: CFTimeInterval = 1.62

    private let snapshot: CGImage
    private let toDark: Bool
    private let rippleOrigin: CGPoint
    private let showCelestial: Bool
    private let backingScale: CGFloat

    private let revealContainerLayer = CALayer()
    private let oldBackdropLayer = CALayer()
    private let snapshotLayer = CALayer()
    private let holeMaskLayer = CAShapeLayer()
    private let waveRingLayer = CAShapeLayer()
    private let echoRingLayer = CAShapeLayer()

    private var celestialStageLayer: CALayer?

    init(
        frame: NSRect,
        snapshot: CGImage,
        toDark: Bool,
        origin: CGPoint,
        showCelestial: Bool,
        backingScale: CGFloat
    ) {
        self.snapshot = snapshot
        self.toDark = toDark
        self.rippleOrigin = origin
        self.showCelestial = showCelestial
        self.backingScale = max(1.0, backingScale)
        super.init(frame: frame)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func setupLayers() {
        wantsLayer = true
        guard let root = layer else { return }
        root.masksToBounds = true

        let wasDark = !toDark
        oldBackdropLayer.frame = bounds
        oldBackdropLayer.backgroundColor = (wasDark
            ? NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 0.96)
            : NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.97, alpha: 0.96)).cgColor

        snapshotLayer.frame = bounds
        snapshotLayer.contents = snapshot
        snapshotLayer.contentsGravity = .resize
        snapshotLayer.contentsScale = backingScale

        revealContainerLayer.frame = bounds
        revealContainerLayer.addSublayer(oldBackdropLayer)
        revealContainerLayer.addSublayer(snapshotLayer)

        holeMaskLayer.frame = bounds
        holeMaskLayer.fillRule = .evenOdd
        holeMaskLayer.fillColor = NSColor.black.cgColor
        holeMaskLayer.path = makeHolePath(radius: 2.0)
        revealContainerLayer.mask = holeMaskLayer

        root.addSublayer(revealContainerLayer)

        // Dawn (warm golden-amber) vs Dusk (cool twilight indigo-violet) wavefront rings.
        let primaryColor: NSColor = toDark
            ? NSColor(calibratedRed: 0.50, green: 0.60, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.26, alpha: 1.0)
        let glowColor: NSColor = toDark
            ? NSColor(calibratedRed: 0.68, green: 0.56, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 1.0, green: 0.89, blue: 0.52, alpha: 1.0)

        waveRingLayer.frame = bounds
        waveRingLayer.fillColor = nil
        waveRingLayer.strokeColor = primaryColor.withAlphaComponent(0.92).cgColor
        waveRingLayer.lineWidth = 6.5
        waveRingLayer.shadowColor = glowColor.cgColor
        waveRingLayer.shadowRadius = 20
        waveRingLayer.shadowOpacity = 0.92
        waveRingLayer.shadowOffset = .zero
        waveRingLayer.opacity = 0
        waveRingLayer.path = makeCirclePath(radius: 2.0)
        root.addSublayer(waveRingLayer)

        echoRingLayer.frame = bounds
        echoRingLayer.fillColor = nil
        echoRingLayer.strokeColor = glowColor.withAlphaComponent(0.68).cgColor
        echoRingLayer.lineWidth = 3.0
        echoRingLayer.shadowColor = glowColor.cgColor
        echoRingLayer.shadowRadius = 10
        echoRingLayer.shadowOpacity = 0.65
        echoRingLayer.shadowOffset = .zero
        echoRingLayer.opacity = 0
        echoRingLayer.path = makeCirclePath(radius: 2.0)
        root.addSublayer(echoRingLayer)

        if showCelestial {
            setupCelestialStage(in: root)
        }
    }

    func startAnimation() {
        let now = CACurrentMediaTime()
        let maxRadius = farthestCornerDistance(from: rippleOrigin, in: bounds) + 56.0
        // Smooth, unhurried liquid expansion curve so the ripple visibly sweeps across the workspace.
        let rippleCurve = CAMediaTimingFunction(controlPoints: 0.26, 0.84, 0.34, 1.0)

        // 1. Expanding circular hole mask revealing the new theme underneath.
        let startHole = makeHolePath(radius: 2.0)
        let endHole = makeHolePath(radius: maxRadius)

        let holeAnim = CABasicAnimation(keyPath: "path")
        holeAnim.fromValue = startHole
        holeAnim.toValue = endHole
        holeAnim.duration = Self.rippleDuration
        holeAnim.timingFunction = rippleCurve
        holeAnim.fillMode = .forwards
        holeAnim.isRemovedOnCompletion = false
        holeMaskLayer.add(holeAnim, forKey: "appearance.rippleHole")

        // 2. Primary glowing wavefront ring expanding in lockstep.
        let startCircle = makeCirclePath(radius: 2.0)
        let endCircle = makeCirclePath(radius: maxRadius)

        let ringPath = CABasicAnimation(keyPath: "path")
        ringPath.fromValue = startCircle
        ringPath.toValue = endCircle

        let ringWidth = CABasicAnimation(keyPath: "lineWidth")
        ringWidth.fromValue = 8.5
        ringWidth.toValue = 1.8

        let ringOpacity = CAKeyframeAnimation(keyPath: "opacity")
        ringOpacity.values = [0.0, 0.96, 0.82, 0.0]
        ringOpacity.keyTimes = [0.0, 0.14, 0.72, 1.0]

        let ringGroup = CAAnimationGroup()
        ringGroup.animations = [ringPath, ringWidth, ringOpacity]
        ringGroup.duration = Self.rippleDuration
        ringGroup.timingFunction = rippleCurve
        ringGroup.fillMode = .forwards
        ringGroup.isRemovedOnCompletion = false
        waveRingLayer.add(ringGroup, forKey: "appearance.waveRing")

        // 3. Soft trailing echo ripple ring.
        let echoPath = CABasicAnimation(keyPath: "path")
        echoPath.fromValue = startCircle
        echoPath.toValue = endCircle

        let echoWidth = CABasicAnimation(keyPath: "lineWidth")
        echoWidth.fromValue = 3.4
        echoWidth.toValue = 0.8

        let echoOpacity = CAKeyframeAnimation(keyPath: "opacity")
        echoOpacity.values = [0.0, 0.58, 0.32, 0.0]
        echoOpacity.keyTimes = [0.0, 0.18, 0.68, 1.0]

        let echoGroup = CAAnimationGroup()
        echoGroup.animations = [echoPath, echoWidth, echoOpacity]
        echoGroup.beginTime = now + 0.10
        echoGroup.duration = Self.rippleDuration * 0.96
        echoGroup.timingFunction = rippleCurve
        echoGroup.fillMode = .backwards
        echoGroup.isRemovedOnCompletion = true
        echoRingLayer.add(echoGroup, forKey: "appearance.echoRing")

        // 4. Prominent Sun↔Moon celestial orbital animation (日升月降 / 月落日升).
        if showCelestial {
            animateCelestialStage(startTime: now)
        }
    }

    // MARK: - Celestial Stage (日升月降 / 月落日升)

    private func setupCelestialStage(in root: CALayer) {
        // Logical 400×184 sky stage scaled responsively for smaller windows and placed in the focal upper-center.
        let logicalSize = CGSize(width: 400, height: 184)
        let scaleFactor = min(1.0, max(0.65, min(bounds.width * 0.76 / logicalSize.width, bounds.height * 0.42 / logicalSize.height)))

        let stage = CALayer()
        stage.bounds = CGRect(origin: .zero, size: logicalSize)
        stage.position = CGPoint(x: bounds.midX, y: bounds.height * 0.58)
        stage.transform = CATransform3DMakeScale(scaleFactor, scaleFactor, 1.0)
        stage.masksToBounds = false
        root.addSublayer(stage)
        celestialStageLayer = stage

        // Deeply feathered atmospheric sky aura (high contrast behind Sun/Moon, zero hard card edges).
        let skyAura = CAGradientLayer()
        skyAura.type = .radial
        skyAura.frame = CGRect(x: -44, y: -34, width: logicalSize.width + 88, height: logicalSize.height + 68)
        skyAura.startPoint = CGPoint(x: 0.5, y: 0.52)
        skyAura.endPoint = CGPoint(x: 1.0, y: 1.0)
        skyAura.locations = [0.0, 0.42, 0.74, 1.0]
        if toDark {
            skyAura.colors = [
                NSColor(calibratedRed: 0.07, green: 0.10, blue: 0.28, alpha: 0.80).cgColor,
                NSColor(calibratedRed: 0.16, green: 0.21, blue: 0.48, alpha: 0.52).cgColor,
                NSColor(calibratedRed: 0.26, green: 0.24, blue: 0.58, alpha: 0.18).cgColor,
                NSColor.clear.cgColor
            ]
        } else {
            skyAura.colors = [
                NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.24, alpha: 0.68).cgColor,
                NSColor(calibratedRed: 1.0, green: 0.58, blue: 0.20, alpha: 0.36).cgColor,
                NSColor(calibratedRed: 1.0, green: 0.82, blue: 0.46, alpha: 0.12).cgColor,
                NSColor.clear.cgColor
            ]
        }
        skyAura.opacity = 0
        skyAura.name = "celestialGlow"
        stage.addSublayer(skyAura)

        // Soft glowing horizon line beneath the orbital arc.
        let horizonLine = CAGradientLayer()
        horizonLine.frame = CGRect(x: 34, y: 31, width: 332, height: 1.5)
        horizonLine.startPoint = CGPoint(x: 0.0, y: 0.5)
        horizonLine.endPoint = CGPoint(x: 1.0, y: 0.5)
        horizonLine.locations = [0.0, 0.22, 0.5, 0.78, 1.0]
        let horizonColor: NSColor = toDark
            ? NSColor(calibratedRed: 0.66, green: 0.76, blue: 1.0, alpha: 0.55)
            : NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.56, alpha: 0.65)
        horizonLine.colors = [
            NSColor.clear.cgColor,
            horizonColor.withAlphaComponent(0.35).cgColor,
            horizonColor.cgColor,
            horizonColor.withAlphaComponent(0.35).cgColor,
            NSColor.clear.cgColor
        ]
        horizonLine.opacity = 0
        horizonLine.name = "celestialHorizon"
        stage.addSublayer(horizonLine)

        // Luminous curved orbital track across the sky.
        let arcTrack = CAShapeLayer()
        let arcPath = CGMutablePath()
        arcPath.move(to: CGPoint(x: 56, y: 32))
        arcPath.addQuadCurve(to: CGPoint(x: 344, y: 32), control: CGPoint(x: 200, y: 178))
        arcTrack.path = arcPath
        arcTrack.fillColor = nil
        arcTrack.strokeColor = (toDark
            ? NSColor(calibratedRed: 0.74, green: 0.82, blue: 1.0, alpha: 0.48)
            : NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.55, alpha: 0.58)).cgColor
        arcTrack.lineWidth = 1.8
        arcTrack.lineDashPattern = [4, 5]
        arcTrack.shadowColor = (toDark
            ? NSColor(calibratedRed: 0.55, green: 0.70, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.26, alpha: 1.0)).cgColor
        arcTrack.shadowRadius = 6
        arcTrack.shadowOpacity = 0.75
        arcTrack.shadowOffset = .zero
        arcTrack.opacity = 0
        arcTrack.name = "celestialArcTrack"
        stage.addSublayer(arcTrack)

        // Outgoing celestial icon (Sun when switching to Dark; Moon when switching to Light).
        let outgoingColor = toDark
            ? NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.24, alpha: 1.0)
            : NSColor(calibratedRed: 0.86, green: 0.91, blue: 1.0, alpha: 1.0)
        let outgoingGlow = toDark
            ? NSColor(calibratedRed: 1.0, green: 0.64, blue: 0.14, alpha: 1.0)
            : NSColor(calibratedRed: 0.58, green: 0.72, blue: 1.0, alpha: 1.0)
        let outgoingSymbol = toDark ? "sun.max.fill" : "moon.stars.fill"
        let outgoingLayer = makeCelestialIconLayer(
            symbolName: outgoingSymbol,
            tint: outgoingColor,
            glowColor: outgoingGlow,
            size: 64
        )
        outgoingLayer.position = CGPoint(x: 200, y: 112)
        outgoingLayer.name = "celestialOutgoing"
        stage.addSublayer(outgoingLayer)

        // Incoming celestial icon (Moon when switching to Dark; Sun when switching to Light).
        let incomingColor = toDark
            ? NSColor(calibratedRed: 0.92, green: 0.95, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.30, alpha: 1.0)
        let incomingGlow = toDark
            ? NSColor(calibratedRed: 0.54, green: 0.68, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.16, alpha: 1.0)
        let incomingSymbol = toDark ? "moon.stars.fill" : "sun.max.fill"
        let incomingLayer = makeCelestialIconLayer(
            symbolName: incomingSymbol,
            tint: incomingColor,
            glowColor: incomingGlow,
            size: 76
        )
        incomingLayer.position = CGPoint(x: 344, y: 32)
        incomingLayer.opacity = 0
        incomingLayer.name = "celestialIncoming"
        stage.addSublayer(incomingLayer)

        if toDark {
            // Lunar halo ring pulsing around the moon at zenith.
            let lunarHalo = CAShapeLayer()
            lunarHalo.bounds = CGRect(x: 0, y: 0, width: 140, height: 140)
            lunarHalo.position = CGPoint(x: 200, y: 112)
            lunarHalo.fillColor = nil
            lunarHalo.strokeColor = NSColor(calibratedRed: 0.72, green: 0.82, blue: 1.0, alpha: 0.82).cgColor
            lunarHalo.lineWidth = 2.4
            lunarHalo.shadowColor = NSColor(calibratedRed: 0.52, green: 0.68, blue: 1.0, alpha: 1.0).cgColor
            lunarHalo.shadowRadius = 14
            lunarHalo.shadowOpacity = 0.9
            lunarHalo.shadowOffset = .zero
            lunarHalo.path = CGPath(ellipseIn: CGRect(x: 42, y: 42, width: 56, height: 56), transform: nil)
            lunarHalo.opacity = 0
            lunarHalo.name = "celestialLunarHalo"
            stage.addSublayer(lunarHalo)

            // 9 twinkling stars scattered across the upper night sky.
            let starPoints: [(CGPoint, CGFloat, Bool)] = [
                (CGPoint(x: 86, y: 118), 5.0, true),
                (CGPoint(x: 118, y: 148), 3.6, false),
                (CGPoint(x: 146, y: 128), 6.2, true),
                (CGPoint(x: 172, y: 164), 3.2, false),
                (CGPoint(x: 238, y: 162), 5.6, true),
                (CGPoint(x: 266, y: 138), 3.8, false),
                (CGPoint(x: 294, y: 152), 6.0, true),
                (CGPoint(x: 318, y: 116), 3.6, false),
                (CGPoint(x: 102, y: 88), 3.2, false),
            ]
            for (idx, (pt, sz, isSparkle)) in starPoints.enumerated() {
                let star: CALayer
                if isSparkle {
                    let s = CAShapeLayer()
                    s.bounds = CGRect(x: 0, y: 0, width: sz * 2.2, height: sz * 2.2)
                    s.path = makeSparklePath(radius: sz * 1.1)
                    s.fillColor = NSColor(calibratedRed: 0.94, green: 0.97, blue: 1.0, alpha: 1.0).cgColor
                    star = s
                } else {
                    let dot = CALayer()
                    dot.bounds = CGRect(x: 0, y: 0, width: sz, height: sz)
                    dot.cornerRadius = sz * 0.5
                    dot.backgroundColor = NSColor(calibratedRed: 0.92, green: 0.96, blue: 1.0, alpha: 1.0).cgColor
                    star = dot
                }
                star.position = pt
                star.shadowColor = NSColor(calibratedRed: 0.62, green: 0.78, blue: 1.0, alpha: 1.0).cgColor
                star.shadowRadius = 6
                star.shadowOpacity = 0.95
                star.shadowOffset = .zero
                star.opacity = 0
                star.name = "celestialStar_\(idx)"
                stage.addSublayer(star)
            }
        } else {
            // Rotating subtle golden sunbeam rays behind the rising sun at zenith.
            let rays = CAShapeLayer()
            rays.bounds = CGRect(x: 0, y: 0, width: 170, height: 170)
            rays.position = CGPoint(x: 200, y: 112)
            let rayPath = CGMutablePath()
            let rayCount = 12
            for i in 0..<rayCount {
                let angle = CGFloat(i) * (.pi * 2.0 / CGFloat(rayCount))
                let innerR: CGFloat = 40
                let outerR: CGFloat = (i % 2 == 0) ? 74 : 58
                rayPath.move(to: CGPoint(x: 85 + cos(angle) * innerR, y: 85 + sin(angle) * innerR))
                rayPath.addLine(to: CGPoint(x: 85 + cos(angle) * outerR, y: 85 + sin(angle) * outerR))
            }
            rays.path = rayPath
            rays.strokeColor = NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.44, alpha: 0.78).cgColor
            rays.lineWidth = 2.4
            rays.lineCap = .round
            rays.shadowColor = NSColor(calibratedRed: 1.0, green: 0.76, blue: 0.22, alpha: 1.0).cgColor
            rays.shadowRadius = 10
            rays.shadowOpacity = 0.85
            rays.shadowOffset = .zero
            rays.opacity = 0
            rays.name = "celestialSunRays"
            stage.insertSublayer(rays, below: incomingLayer)

            // Dual golden sunrise halo rings blooming from zenith.
            for idx in 0..<2 {
                let halo = CAShapeLayer()
                halo.bounds = CGRect(x: 0, y: 0, width: 140, height: 140)
                halo.position = CGPoint(x: 200, y: 112)
                halo.fillColor = nil
                halo.strokeColor = NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.34, alpha: idx == 0 ? 0.90 : 0.65).cgColor
                halo.lineWidth = idx == 0 ? 3.0 : 2.0
                halo.shadowColor = NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.45, alpha: 1.0).cgColor
                halo.shadowRadius = 14
                halo.shadowOpacity = 0.88
                halo.shadowOffset = .zero
                halo.path = CGPath(ellipseIn: CGRect(x: 42, y: 42, width: 56, height: 56), transform: nil)
                halo.opacity = 0
                halo.name = "celestialSunHalo_\(idx)"
                stage.addSublayer(halo)
            }
        }
    }

    private func animateCelestialStage(startTime now: CFTimeInterval) {
        guard let stage = celestialStageLayer else { return }
        let easeOut = CAMediaTimingFunction(controlPoints: 0.24, 0.92, 0.34, 1.0)
        let easeInOut = CAMediaTimingFunction(name: .easeInEaseOut)

        // Atmospheric sky aura + horizon + curved orbital track fade in smoothly, hold, then dissolve.
        if let glow = stage.sublayers?.first(where: { $0.name == "celestialGlow" }) {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 1.0, 0.96, 0.0]
            fade.keyTimes = [0.0, 0.20, 0.72, 1.0]
            fade.duration = Self.totalDuration
            glow.add(fade, forKey: "celestial.glowFade")
        }
        if let horizon = stage.sublayers?.first(where: { $0.name == "celestialHorizon" }) {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 0.92, 0.80, 0.0]
            fade.keyTimes = [0.0, 0.18, 0.68, 1.0]
            fade.duration = Self.totalDuration * 0.95
            horizon.add(fade, forKey: "celestial.horizonFade")
        }
        if let track = stage.sublayers?.first(where: { $0.name == "celestialArcTrack" }) {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 0.90, 0.75, 0.0]
            fade.keyTimes = [0.0, 0.18, 0.66, 1.0]
            fade.duration = Self.totalDuration * 0.94
            track.add(fade, forKey: "celestial.trackFade")
        }

        // Outgoing body sets along the left arc: Zenith (200, 112) -> Left Horizon (56, 32).
        if let outgoing = stage.sublayers?.first(where: { $0.name == "celestialOutgoing" }) {
            let setPath = CGMutablePath()
            setPath.move(to: CGPoint(x: 200, y: 112))
            setPath.addQuadCurve(to: CGPoint(x: 56, y: 32), control: CGPoint(x: 108, y: 108))

            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = setPath

            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 1.0
            scale.toValue = 0.40

            let rotate = CABasicAnimation(keyPath: "transform.rotation.z")
            rotate.fromValue = 0.0
            rotate.toValue = -0.88

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.98, 0.85, 0.0]
            opacity.keyTimes = [0.0, 0.58, 1.0]

            let group = CAAnimationGroup()
            group.animations = [move, scale, rotate, opacity]
            group.duration = 0.82
            group.timingFunction = easeInOut
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            outgoing.add(group, forKey: "celestial.set")
        }

        // Incoming body rises along the right arc: Right Horizon (344, 32) -> Zenith (200, 112).
        if let incoming = stage.sublayers?.first(where: { $0.name == "celestialIncoming" }) {
            let riseDelay: CFTimeInterval = 0.14
            let lifeDuration = Self.totalDuration - riseDelay

            let risePath = CGMutablePath()
            risePath.move(to: CGPoint(x: 344, y: 32))
            risePath.addQuadCurve(to: CGPoint(x: 200, y: 112), control: CGPoint(x: 292, y: 108))

            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = risePath
            move.duration = 0.88
            move.timingFunction = easeOut

            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.40, 1.18, 1.04, 0.96]
            scale.keyTimes = [0.0, 0.58, 0.78, 1.0]
            scale.duration = lifeDuration
            scale.timingFunction = easeOut

            let rotate = CABasicAnimation(keyPath: "transform.rotation.z")
            rotate.fromValue = toDark ? 0.65 : -0.80
            rotate.toValue = 0.0
            rotate.duration = 0.92
            rotate.timingFunction = easeOut

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, 1.0, 0.0]
            opacity.keyTimes = [0.0, 0.20, 0.76, 1.0]
            opacity.duration = lifeDuration

            let group = CAAnimationGroup()
            group.animations = [move, scale, rotate, opacity]
            group.beginTime = now + riseDelay
            group.duration = lifeDuration
            group.fillMode = .backwards
            group.isRemovedOnCompletion = true

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            incoming.position = CGPoint(x: 200, y: 112)
            CATransaction.commit()

            incoming.add(group, forKey: "celestial.rise")
        }

        if toDark {
            // Lunar halo ring blooming as the moon reaches zenith.
            if let lunarHalo = stage.sublayers?.first(where: { $0.name == "celestialLunarHalo" }) {
                let scale = CABasicAnimation(keyPath: "transform.scale")
                scale.fromValue = 0.72
                scale.toValue = 2.15

                let opacity = CAKeyframeAnimation(keyPath: "opacity")
                opacity.values = [0.0, 0.76, 0.0]
                opacity.keyTimes = [0.0, 0.28, 1.0]

                let group = CAAnimationGroup()
                group.animations = [scale, opacity]
                group.beginTime = now + 0.68
                group.duration = 0.82
                group.timingFunction = easeOut
                group.fillMode = .backwards
                group.isRemovedOnCompletion = true
                lunarHalo.add(group, forKey: "celestial.lunarHalo")
            }

            // 9 staggered twinkling stars during moonrise.
            for idx in 0..<9 {
                guard let star = stage.sublayers?.first(where: { $0.name == "celestialStar_\(idx)" }) else { continue }
                let delay = 0.30 + Double(idx) * 0.06
                let dur = max(0.55, Self.totalDuration - delay)

                let twinkleOpacity = CAKeyframeAnimation(keyPath: "opacity")
                twinkleOpacity.values = [0.0, 1.0, 0.40, 1.0, 0.0]
                twinkleOpacity.keyTimes = [0.0, 0.24, 0.50, 0.74, 1.0]

                let twinkleScale = CAKeyframeAnimation(keyPath: "transform.scale")
                twinkleScale.values = [0.2, 1.30, 0.82, 1.15, 0.35]
                twinkleScale.keyTimes = [0.0, 0.24, 0.50, 0.74, 1.0]

                let group = CAAnimationGroup()
                group.animations = [twinkleOpacity, twinkleScale]
                group.beginTime = now + delay
                group.duration = dur
                group.fillMode = .backwards
                group.isRemovedOnCompletion = true
                star.add(group, forKey: "celestial.twinkle")
            }
        } else {
            // Rotating golden sunbeams blooming at zenith.
            if let rays = stage.sublayers?.first(where: { $0.name == "celestialSunRays" }) {
                let scale = CABasicAnimation(keyPath: "transform.scale")
                scale.fromValue = 0.55
                scale.toValue = 1.28

                let rot = CABasicAnimation(keyPath: "transform.rotation.z")
                rot.fromValue = 0.0
                rot.toValue = 0.55

                let opacity = CAKeyframeAnimation(keyPath: "opacity")
                opacity.values = [0.0, 0.90, 0.75, 0.0]
                opacity.keyTimes = [0.0, 0.24, 0.66, 1.0]

                let group = CAAnimationGroup()
                group.animations = [scale, rot, opacity]
                group.beginTime = now + 0.56
                group.duration = 0.98
                group.timingFunction = easeOut
                group.fillMode = .backwards
                group.isRemovedOnCompletion = true
                rays.add(group, forKey: "celestial.sunRays")
            }

            // Dual golden sunburst halo rings blooming when the sun reaches zenith.
            for idx in 0..<2 {
                guard let halo = stage.sublayers?.first(where: { $0.name == "celestialSunHalo_\(idx)" }) else { continue }
                let haloScale = CABasicAnimation(keyPath: "transform.scale")
                haloScale.fromValue = 0.65
                haloScale.toValue = idx == 0 ? 2.45 : 2.95

                let haloOpacity = CAKeyframeAnimation(keyPath: "opacity")
                haloOpacity.values = [0.0, idx == 0 ? 0.84 : 0.62, 0.0]
                haloOpacity.keyTimes = [0.0, 0.26, 1.0]

                let group = CAAnimationGroup()
                group.animations = [haloScale, haloOpacity]
                group.beginTime = now + 0.64 + Double(idx) * 0.14
                group.duration = 0.78
                group.timingFunction = easeOut
                group.fillMode = .backwards
                group.isRemovedOnCompletion = true
                halo.add(group, forKey: "celestial.sunHalo")
            }
        }
    }

    private func makeSparklePath(radius r: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let c = CGPoint(x: r, y: r)
        let inner = r * 0.24
        p.move(to: CGPoint(x: c.x, y: c.y + r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + inner, y: c.y + inner))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x + inner, y: c.y - inner))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - inner, y: c.y - inner))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x - inner, y: c.y + inner))
        p.closeSubpath()
        return p
    }

    private func makeCelestialIconLayer(symbolName: String, tint: NSColor, glowColor: NSColor, size: CGFloat) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        layer.contentsScale = backingScale
        layer.contentsGravity = .resizeAspect
        layer.contents = renderSymbolCGImage(symbolName: symbolName, tint: tint, pointSize: size * 0.82)
        layer.shadowColor = glowColor.cgColor
        layer.shadowRadius = 18
        layer.shadowOpacity = 0.95
        layer.shadowOffset = .zero
        return layer
    }

    private func renderSymbolCGImage(symbolName: String, tint: NSColor, pointSize: CGFloat) -> CGImage? {
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        let configured = base.withSymbolConfiguration(config) ?? base
        let dim = ceil(pointSize * 1.45)
        let pixelDim = Int(ceil(dim * backingScale))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelDim,
            pixelsHigh: pixelDim,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: dim, height: dim)

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            let symSize = configured.size
            let drawRect = NSRect(
                x: (dim - symSize.width) * 0.5,
                y: (dim - symSize.height) * 0.5,
                width: symSize.width,
                height: symSize.height
            )
            configured.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            tint.setFill()
            NSRect(x: 0, y: 0, width: dim, height: dim).fill(using: .sourceAtop)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    // MARK: - Geometry Helpers

    private func makeHolePath(radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addEllipse(in: CGRect(
            x: rippleOrigin.x - radius,
            y: rippleOrigin.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
        return path
    }

    private func makeCirclePath(radius: CGFloat) -> CGPath {
        CGPath(
            ellipseIn: CGRect(
                x: rippleOrigin.x - radius,
                y: rippleOrigin.y - radius,
                width: radius * 2,
                height: radius * 2
            ),
            transform: nil
        )
    }

    private func farthestCornerDistance(from pt: CGPoint, in rect: CGRect) -> CGFloat {
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY),
        ]
        var maxDist: CGFloat = 0
        for c in corners {
            let dx = c.x - pt.x
            let dy = c.y - pt.y
            maxDist = max(maxDist, hypot(dx, dy))
        }
        return maxDist
    }
}

