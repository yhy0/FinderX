import AppKit
import QuartzCore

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
        let isDark = isDarkAppearance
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
        breathe.timingFunction = FinderMotion.Timing.easeInEaseOut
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
        move.timingFunction = FinderMotion.Timing.easeOutExpo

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
        let isDark = isDarkAppearance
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
        CATransaction.setAnimationDuration(FinderMotion.Duration.exit)
        CATransaction.setAnimationTimingFunction(FinderMotion.Timing.easeOutExpo)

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
        sweep.timingFunction = FinderMotion.Timing.gentleSweep
        indeterminateBand.add(sweep, forKey: "finderMotion.indeterminate")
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
