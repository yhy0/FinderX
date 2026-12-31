import AppKit
import Foundation
import QuartzCore

// MARK: - Pixel Pet Settings Models

enum PixelPetScale: Int, CaseIterable {
    case small = 0
    case medium = 1
    case large = 2

    var title: String {
        switch self {
        case .small: return L("小 (64 pt)", "Small (64 pt)")
        case .medium: return L("中 (84 pt)", "Medium (84 pt)")
        case .large: return L("大 (108 pt)", "Large (108 pt)")
        }
    }

    var spriteSize: CGFloat {
        switch self {
        case .small: return 64
        case .medium: return 84
        case .large: return 108
        }
    }
}

extension Notification.Name {
    static let finderXPetSkillScanningStarted = Notification.Name("FinderXPetSkillScanningStarted")
    static let finderXPetSkillScanningFinished = Notification.Name("FinderXPetSkillScanningFinished")
    static let finderXPetSkillCleaningExecuted = Notification.Name("FinderXPetSkillCleaningExecuted")
    static let finderXPetPreviewStageTransition = Notification.Name("FinderXPetPreviewStageTransition")
}

// MARK: - Floating Pixel Desktop Pet Panel

/// Lightweight, pure-AppKit procedural pixel desktop companion (12 Chinese Zodiac + 4 Classic Cats)
/// sharing `GlobalInputStatsService` (reacting live to keystrokes & clicks) and
/// `LLMQuotaService` (showing subtle status bubbles when quotas run low).
@MainActor
final class PixelPetPanel: NSPanel {
    private struct ScreenPortal {
        let edge: PetScreenEdge
        let targetScreen: NSScreen
        let portalOrigin: NSPoint
        let landingOrigin: NSPoint
        let targetEdge: PetScreenEdge
    }

    private enum EdgeExplorePhase {
        case none
        case approachingPortal(portal: ScreenPortal, waypoint: NSPoint)
        case peeking(edge: PetScreenEdge, startedAt: TimeInterval, until: TimeInterval, nextPortal: ScreenPortal?)
        case crossing(portal: ScreenPortal, startOrigin: NSPoint, startedAt: TimeInterval, duration: TimeInterval)
    }

    private enum StageTransition {
        case none
        case exiting(from: PixelPetTheme, to: PixelPetTheme, startedAt: TimeInterval, duration: TimeInterval, forShichen: Bool)
        case entering(theme: PixelPetTheme, startedAt: TimeInterval, duration: TimeInterval, forShichen: Bool)
    }

    private let canvasView = PixelPetCanvasView()
    private let bubbleLabel = NSTextField(labelWithString: "")
    private let bubbleContainer = AppearanceAwareView()

    private var pulseToken: UUID?
    private var quotaToken: UUID?
    private var audioBeatToken: UUID?
    private var animationTimer: Timer?

    // Live system-audio rhythm state (Core Audio Process Tap, macOS 14.2+)
    private var latestAudioBeat: AudioBeatSnapshot = .silent
    private var audioPermissionNotified: Bool = false
    private var lastAudioBeatCount: UInt64 = 0
    private var lastMusicPhraseCount: UInt64 = 0
    private var lastMusicMood: AudioMusicMood = .calm
    private var musicPostureSwitchAt: TimeInterval = 0
    private var musicBubbleAt: TimeInterval = 0
    private var wasAudioDancing: Bool = false
    private var musicPostureCursor: Int = 0

    private var petState: PixelPetState = .idle
    private var frameIndex: Int = 0
    private var flightPhase: Double = 0.0
    private var activeTimerInterval: TimeInterval = 0
    private var isSystemAsleep: Bool = false
    private var isScreenAsleep: Bool = false
    private var isSessionLocked: Bool = false
    private var isDisplayAsleep: Bool {
        isSystemAsleep || isScreenAsleep || isSessionLocked
    }
    private var facingLeft: Bool = false

    // Perimeter-hugging & multi-screen exploration state (shared across all 16 pets)
    private var currentEdge: PetScreenEdge = .bottom
    private var explorePhase: EdgeExplorePhase = .none
    private var lastCrossScreenTime: TimeInterval = 0
    /// True only when the user manually dragged the pet into the screen interior; prevents autonomous wandering across the middle.
    private var userPinnedInterior: Bool = false

    // Smart cursor avoidance state (perimeter glide + gentle translucency)
    private var cursorEvadeFinalOrigin: NSPoint?
    private var cursorEvadeFinalEdge: PetScreenEdge?
    private var cursorEvadeWaypoint: NSPoint?
    private var cursorEvadeUntil: TimeInterval = 0
    private var targetPanelAlpha: CGFloat = 1.0

    // General perimeter roaming & signature posture state (all 15 non-dragon pets)
    private var walkVx: CGFloat = 0.9
    private var walkVy: CGFloat = 0.0
    private var roamTarget: NSPoint?
    private var roamPauseUntil: TimeInterval = 0
    private var petMotion = PetMotionState()
    private var petPostureUntil: TimeInterval = 0
    private var petPostureIndex: Int = 0

    // Celestial Dragon perimeter flight & posture choreography
    private var dragonVx: CGFloat = 0.95
    private var dragonVy: CGFloat = 0.0
    private var dragonTarget: NSPoint?
    private var dragonMotion = DragonMotionState()
    private var dragonPhaseUntil: TimeInterval = 0
    private var dragonHoverMode: Bool = false
    private var dragonWalkMode: Bool = false
    private var dragonWalkDir: CGFloat = 1.0
    private var dragonLookBackUntil: TimeInterval = 0
    private var dragonTargetScale: Double = 1.0
    private var dragonIdlePostureIndex: Int = 0

    private var lastInteractionTime: TimeInterval = Date().timeIntervalSince1970
    private var happyUntil: TimeInterval = 0
    private var typingUntil: TimeInterval = 0
    private var lastTypingBeatTime: TimeInterval = 0
    private var typingPawToggle: Bool = false
    private var typingOverheated: Bool = false
    private var bubbleUntil: TimeInterval = 0
    private var isScanningSkillActive: Bool = false
    private var cleaningSkillUntil: TimeInterval = 0
    private var lastAlertedProvider: String?

    // Active displayed theme (lags AppSettings.pixelPetTheme during stage exit -> entrance transition)
    private var activeDisplayTheme: PixelPetTheme = AppSettings.shared.pixelPetTheme
    private var stageTransition: StageTransition = .none
    private var inkStageGlass: InkStageGlassHost?
    private var lastShichenCheckTime: TimeInterval = 0

    // Dragging & pendulum swing physics
    static var isDraggingAnyPet: Bool = false

    static func releaseOffscreenRenderCache() {
        PixelPetCanvasView.releaseReusableContext()
    }
    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?
    private var lastDragMouseX: CGFloat = 0
    private var dragSwing: Double = 0
    private var dragSwingVelocity: Double = 0
    private var didDrag = false

    private static let bubbleTopPadding: CGFloat = 28

    init() {
        if AppSettings.shared.pixelPetZodiacShichenAutoSwitch {
            let currentZodiac = ChineseShichen.current().theme
            if AppSettings.shared.pixelPetTheme != currentZodiac {
                AppSettings.shared.pixelPetTheme = currentZodiac
            }
        }
        let initialTheme = AppSettings.shared.pixelPetTheme
        let size = Self.panelSize(for: AppSettings.shared.pixelPetScale, theme: initialTheme, style: AppSettings.shared.pixelPetVisualStyle)
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false

        XuanPaperTexture.prewarmAsync()
        setupUI()
        ensureVisibleOnCurrentScreens()
        applySettings()
        startSubscriptions()
        startAnimationLoop()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private static func panelSize(for scale: PixelPetScale, theme: PixelPetTheme, style: PetVisualStyle) -> NSSize {
        // Aspect-matched panoramic Storybook canvas sizing across all 12 Chinese Zodiacs so tails, manes & plumes never clip.
        let canvasSide: CGFloat
        switch scale {
        case .small:  canvasSide = 136
        case .medium: canvasSide = 200
        case .large:  canvasSide = 264
        }
        let (wRatio, hRatio): (CGFloat, CGFloat)
        switch theme {
        case .zodiacDragon:
            (wRatio, hRatio) = (1.42, 1.08)
        case .zodiacSnake, .zodiacHorse, .zodiacTiger, .zodiacRooster:
            (wRatio, hRatio) = (1.26, 1.08)
        default:
            (wRatio, hRatio) = (1.18, 1.08)
        }
        let canvasWidth: CGFloat = round(canvasSide * wRatio)
        let canvasHeight: CGFloat = round(canvasSide * hRatio)
        return NSSize(width: canvasWidth, height: canvasHeight + bubbleTopPadding + 8)
    }

    private func setupUI() {
        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        contentView = root

        bubbleContainer.wantsLayer = true
        bubbleContainer.layer?.cornerRadius = 9
        bubbleContainer.layer?.cornerCurve = .continuous
        bubbleContainer.layer?.borderWidth = 0.75
        bubbleContainer.isHidden = true
        bubbleContainer.translatesAutoresizingMaskIntoConstraints = false
        bubbleContainer.onAppearanceChanged = { [weak self] in
            self?.updateBubbleAppearance()
        }

        bubbleLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        bubbleLabel.textColor = .labelColor
        bubbleLabel.alignment = .center
        bubbleLabel.lineBreakMode = .byTruncatingTail
        bubbleLabel.translatesAutoresizingMaskIntoConstraints = false
        bubbleContainer.addSubview(bubbleLabel)
        updateBubbleAppearance()

        canvasView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bubbleContainer)
        root.addSubview(canvasView)

        NSLayoutConstraint.activate([
            bubbleContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: 2),
            bubbleContainer.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            bubbleContainer.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -4),

            bubbleLabel.topAnchor.constraint(equalTo: bubbleContainer.topAnchor, constant: 3),
            bubbleLabel.bottomAnchor.constraint(equalTo: bubbleContainer.bottomAnchor, constant: -3),
            bubbleLabel.leadingAnchor.constraint(equalTo: bubbleContainer.leadingAnchor, constant: 7),
            bubbleLabel.trailingAnchor.constraint(equalTo: bubbleContainer.trailingAnchor, constant: -7),

            canvasView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -4),
            canvasView.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            canvasView.widthAnchor.constraint(equalTo: root.widthAnchor),
            canvasView.topAnchor.constraint(equalTo: root.topAnchor, constant: Self.bubbleTopPadding)
        ])
    }

    func applySettings() {
        let s = AppSettings.shared
        var desiredTheme = s.pixelPetTheme
        if s.pixelPetZodiacShichenAutoSwitch {
            let shichenTheme = ChineseShichen.current().theme
            if desiredTheme != shichenTheme {
                desiredTheme = shichenTheme
                s.pixelPetTheme = shichenTheme
                return
            }
        }

        if desiredTheme != activeDisplayTheme && !isTransitioning(to: desiredTheme) {
            beginStageTransition(to: desiredTheme, forShichen: s.pixelPetZodiacShichenAutoSwitch)
        } else {
            canvasView.theme = activeDisplayTheme
            resizePanelPreservingAnchor(for: s.pixelPetScale, theme: activeDisplayTheme, style: s.pixelPetVisualStyle)
        }
        canvasView.visualStyle = s.pixelPetVisualStyle
        canvasView.dragonExpressionMode = s.dragonExpressionMode
        syncAudioRhythmSubscription()
        startAnimationLoopIfNeeded()
        canvasView.requestRedraw()
    }

    private func resizePanelPreservingAnchor(for scale: PixelPetScale, theme: PixelPetTheme, style: PetVisualStyle) {
        let targetSize = Self.panelSize(for: scale, theme: theme, style: style)
        guard frame.size != targetSize else { return }
        let oldCenterX = frame.midX
        let oldBottomY = frame.minY
        let newOrigin = NSPoint(x: round(oldCenterX - targetSize.width * 0.5), y: oldBottomY)
        setFrame(NSRect(origin: newOrigin, size: targetSize), display: true, animate: false)
        if let cur = currentDisplayScreen() {
            let b = perimeterBounds(for: cur.visibleFrame)
            let clamped = NSPoint(
                x: min(max(frame.origin.x, b.minX), b.maxX),
                y: min(max(frame.origin.y, b.minY), b.maxY)
            )
            setFrameOrigin(clamped)
        }
    }

    private func isTransitioning(to theme: PixelPetTheme) -> Bool {
        switch stageTransition {
        case .exiting(_, let to, _, _, _): return to == theme
        case .entering(let target, _, _, _): return target == theme
        case .none: return false
        }
    }

    private func beginStageTransition(to newTheme: PixelPetTheme, forShichen: Bool) {
        let now = Date().timeIntervalSince1970
        lastInteractionTime = now
        explorePhase = .none
        clearCursorEvasion()
        targetPanelAlpha = 1.0
        alphaValue = 1.0
        roamTarget = nil
        dragonTarget = nil
        dragonWalkMode = false
        dragonHoverMode = false
        petMotion = PetMotionState()
        petPostureUntil = 0
        petPostureIndex = 0

        if FinderMotion.shouldReduceMotion {
            stageTransition = .none
            activeDisplayTheme = newTheme
            canvasView.theme = newTheme
            petState = .idle
            resizePanelPreservingAnchor(for: AppSettings.shared.pixelPetScale, theme: newTheme, style: AppSettings.shared.pixelPetVisualStyle)
            return
        }
        let fromTheme = activeDisplayTheme
        canvasView.theme = fromTheme
        stageTransition = .exiting(from: fromTheme, to: newTheme, startedAt: now, duration: 0.95, forShichen: forShichen)
        showBubble(fromTheme.stageExitBubble, duration: 1.15)
    }

    /// A transient real glass vessel below the raster canvas. It exists only
    /// during the ink stage and never intercepts the panel's mouse events.
    private func updateInkStageGlass(for state: PixelPetState) {
        guard let stage = InkSpiritStage(state: state), stage.reveal < 0.998,
              canvasView.visualStyle.effectiveStorybookStyle == .inkStorybook,
              !FinderMotion.shouldReduceMotion,
              let root = contentView, canvasView.bounds.width > 2 else {
            inkStageGlass?.removeFromSuperview()
            inkStageGlass = nil
            return
        }
        let theme = activeDisplayTheme
        let logical = StorybookPetRenderer.logicalCanvasSize(for: theme)
        let scale = min(canvasView.bounds.width / logical.width, canvasView.bounds.height / logical.height)
        let center = CGPoint(x: canvasView.bounds.midX,
                             y: canvasView.bounds.midY + (153 - (theme == .zodiacDragon ? 103 : 104)) * scale)
        let local = CGRect(x: center.x - 60 * scale, y: center.y - 17 * scale,
                           width: 120 * scale, height: 34 * scale)
        let rect = canvasView.convert(local, to: root)
        let host: InkStageGlassHost
        if let existing = inkStageGlass {
            host = existing
        } else {
            host = InkStageGlassHost(frame: rect)
            root.addSubview(host, positioned: .below, relativeTo: canvasView)
            inkStageGlass = host
        }
        if host.frame != rect { host.frame = rect }
        host.alphaValue = max(0, min(1, 0.82 * (1 - stage.reveal)))
    }

    private func stepStageTransitionIfActive(now: TimeInterval) -> Bool {
        switch stageTransition {
        case .none:
            return false

        case .exiting(let fromTheme, let toTheme, let startedAt, let duration, let forShichen):
            let p = min(1.0, max(0.0, (now - startedAt) / max(duration, 0.1)))
            activeDisplayTheme = fromTheme
            canvasView.theme = fromTheme
            petState = .stageExit(progress: p)
            flightPhase += 0.14 * max(0.1, activeTimerInterval / Self.activeCadence)
            if p >= 1.0 {
                activeDisplayTheme = toTheme
                canvasView.theme = toTheme
                resizePanelPreservingAnchor(for: AppSettings.shared.pixelPetScale, theme: toTheme, style: AppSettings.shared.pixelPetVisualStyle)
                stageTransition = .entering(theme: toTheme, startedAt: now, duration: 1.15, forShichen: forShichen)
                showBubble(toTheme.stageEntranceBubble(forShichen: forShichen), duration: 3.4)
                petState = .stageEntrance(progress: 0.0)
            }
            return true

        case .entering(let theme, let startedAt, let duration, _):
            let p = min(1.0, max(0.0, (now - startedAt) / max(duration, 0.1)))
            activeDisplayTheme = theme
            canvasView.theme = theme
            petState = .stageEntrance(progress: p)
            flightPhase += 0.14 * max(0.1, activeTimerInterval / Self.activeCadence)
            if p >= 1.0 {
                stageTransition = .none
                petState = .idle
                happyUntil = now + 0.9
            }
            return true
        }
    }

    func stopAndClose() {
        if dragStartMouse != nil {
            Self.isDraggingAnyPet = false
        }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        animationTimer?.invalidate()
        animationTimer = nil
        activeTimerInterval = 0
        inkStageGlass?.removeFromSuperview()
        inkStageGlass = nil
        canvasView.stopRendering()
        if let token = pulseToken {
            GlobalInputStatsService.shared.unsubscribeLivePulse(token)
            pulseToken = nil
        }
        if let token = quotaToken {
            LLMQuotaService.shared.unsubscribe(token)
            quotaToken = nil
        }
        if let token = audioBeatToken {
            SystemAudioBeatService.shared.unsubscribe(token)
            audioBeatToken = nil
        }
        orderOut(nil)
    }

    // MARK: - Positioning

    private func defaultOrigin() -> NSPoint {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: visible.maxX - frame.width - 36, y: visible.minY + 24)
    }

    func resetToDefaultPosition() {
        explorePhase = .none
        clearCursorEvasion()
        targetPanelAlpha = 1.0
        alphaValue = 1.0
        userPinnedInterior = false
        currentEdge = .bottom
        setFrameOrigin(defaultOrigin())
        roamTarget = nil
        dragonTarget = nil
        AppSettings.shared.pixelPetOrigin = frame.origin
    }

    func ensureVisibleOnCurrentScreens() {
        let screens = NSScreen.screens
        if let saved = AppSettings.shared.pixelPetOrigin, !screens.isEmpty {
            let center = NSPoint(x: saved.x + frame.width * 0.5, y: saved.y + frame.height * 0.5)
            let host = screens.first(where: { $0.frame.contains(center) }) ?? nearestScreen(to: center, in: screens) ?? screens[0]
            let visible = host.visibleFrame
            let b = perimeterBounds(for: visible)
            let clamped = NSPoint(
                x: min(max(saved.x, b.minX), b.maxX),
                y: min(max(saved.y, b.minY), b.maxY)
            )
            currentEdge = nearestEdge(for: clamped, in: visible)
            if distanceToPerimeter(for: clamped, in: visible) > 48 {
                userPinnedInterior = true
                setFrameOrigin(clamped)
            } else {
                userPinnedInterior = false
                setFrameOrigin(clampOriginToEdge(clamped, edge: currentEdge, bounds: b, maxOffset: 0))
            }
        } else {
            userPinnedInterior = false
            setFrameOrigin(defaultOrigin())
            currentEdge = .bottom
        }
    }

    private func currentDisplayScreen() -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return NSScreen.main }
        let center = NSPoint(x: frame.midX, y: frame.midY)
        if let exact = screens.first(where: { $0.frame.contains(center) }) {
            return exact
        }
        return nearestScreen(to: center, in: screens) ?? screen ?? NSScreen.main ?? screens.first
    }

    private func nearestScreen(to point: NSPoint, in screens: [NSScreen]) -> NSScreen? {
        screens.min { a, b in
            distanceSquared(from: point, to: a.frame) < distanceSquared(from: point, to: b.frame)
        }
    }

    private func distanceSquared(from p: NSPoint, to rect: NSRect) -> CGFloat {
        let cx = min(max(p.x, rect.minX), rect.maxX)
        let cy = min(max(p.y, rect.minY), rect.maxY)
        let dx = p.x - cx
        let dy = p.y - cy
        return dx * dx + dy * dy
    }

    private func perimeterBounds(for visible: NSRect, inset: CGFloat = 6) -> (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
        let minX = visible.minX + inset
        let maxX = max(minX + 10, visible.maxX - frame.width - inset)
        let minY = visible.minY + 4
        let maxY = max(minY + 10, visible.maxY - frame.height - inset)
        return (minX, maxX, minY, maxY)
    }

    private func nearestEdge(for origin: NSPoint, in visible: NSRect) -> PetScreenEdge {
        let b = perimeterBounds(for: visible)
        let dBottom = abs(origin.y - b.minY)
        let dTop = abs(origin.y - b.maxY)
        let dLeft = abs(origin.x - b.minX)
        let dRight = abs(origin.x - b.maxX)
        let best = min(min(dBottom, dTop), min(dLeft, dRight))
        if best == dBottom { return .bottom }
        if best == dRight { return .right }
        if best == dLeft { return .left }
        return .top
    }

    private func distanceToPerimeter(for origin: NSPoint, in visible: NSRect) -> CGFloat {
        let b = perimeterBounds(for: visible)
        return min(
            min(abs(origin.y - b.minY), abs(origin.y - b.maxY)),
            min(abs(origin.x - b.minX), abs(origin.x - b.maxX))
        )
    }

    /// Mathematically locks an origin onto `edge` (allowing at most `maxOffset` pt of subtle bobbing) so autonomous motion can never drift into the screen interior.
    private func clampOriginToEdge(
        _ origin: NSPoint,
        edge: PetScreenEdge,
        bounds b: (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat),
        maxOffset: CGFloat = 0
    ) -> NSPoint {
        var x = min(max(origin.x, b.minX), b.maxX)
        var y = min(max(origin.y, b.minY), b.maxY)
        switch edge {
        case .bottom:
            y = min(max(y, b.minY), min(b.maxY, b.minY + maxOffset))
        case .top:
            y = max(min(y, b.maxY), max(b.minY, b.maxY - maxOffset))
        case .left:
            x = min(max(x, b.minX), min(b.maxX, b.minX + maxOffset))
        case .right:
            x = max(min(x, b.maxX), max(b.minX, b.maxX - maxOffset))
        }
        return NSPoint(x: x, y: y)
    }

    /// Automatically detects adjacent displays sharing a border with `current`.
    private func findScreenPortals(from current: NSScreen) -> [ScreenPortal] {
        let screens = NSScreen.screens
        guard screens.count > 1 else { return [] }
        let curFrame = current.frame
        let curVis = current.visibleFrame
        let curB = perimeterBounds(for: curVis)
        var portals: [ScreenPortal] = []
        let seamTolerance: CGFloat = 32

        for other in screens where other != current {
            let othFrame = other.frame
            let othVis = other.visibleFrame
            let othB = perimeterBounds(for: othVis)

            // Neighbor on the RIGHT
            if abs(othFrame.minX - curFrame.maxX) <= seamTolerance {
                let loY = max(curB.minY, othB.minY)
                let hiY = min(curB.maxY, othB.maxY)
                if hiY >= loY {
                    let preferredY = min(max(frame.origin.y, loY), hiY)
                    let targetEdge: PetScreenEdge = (preferredY - othB.minY < 72) ? .bottom : ((othB.maxY - preferredY < 72) ? .top : .left)
                    portals.append(ScreenPortal(
                        edge: .right,
                        targetScreen: other,
                        portalOrigin: NSPoint(x: curB.maxX, y: preferredY),
                        landingOrigin: NSPoint(x: othB.minX, y: preferredY),
                        targetEdge: targetEdge
                    ))
                }
            }

            // Neighbor on the LEFT
            if abs(othFrame.maxX - curFrame.minX) <= seamTolerance {
                let loY = max(curB.minY, othB.minY)
                let hiY = min(curB.maxY, othB.maxY)
                if hiY >= loY {
                    let preferredY = min(max(frame.origin.y, loY), hiY)
                    let targetEdge: PetScreenEdge = (preferredY - othB.minY < 72) ? .bottom : ((othB.maxY - preferredY < 72) ? .top : .right)
                    portals.append(ScreenPortal(
                        edge: .left,
                        targetScreen: other,
                        portalOrigin: NSPoint(x: curB.minX, y: preferredY),
                        landingOrigin: NSPoint(x: othB.maxX, y: preferredY),
                        targetEdge: targetEdge
                    ))
                }
            }

            // Neighbor on the TOP
            if abs(othFrame.minY - curFrame.maxY) <= seamTolerance {
                let loX = max(curB.minX, othB.minX)
                let hiX = min(curB.maxX, othB.maxX)
                if hiX >= loX {
                    let preferredX = min(max(frame.origin.x, loX), hiX)
                    portals.append(ScreenPortal(
                        edge: .top,
                        targetScreen: other,
                        portalOrigin: NSPoint(x: preferredX, y: curB.maxY),
                        landingOrigin: NSPoint(x: preferredX, y: othB.minY),
                        targetEdge: .bottom
                    ))
                }
            }

            // Neighbor on the BOTTOM
            if abs(othFrame.maxY - curFrame.minY) <= seamTolerance {
                let loX = max(curB.minX, othB.minX)
                let hiX = min(curB.maxX, othB.maxX)
                if hiX >= loX {
                    let preferredX = min(max(frame.origin.x, loX), hiX)
                    portals.append(ScreenPortal(
                        edge: .bottom,
                        targetScreen: other,
                        portalOrigin: NSPoint(x: preferredX, y: curB.minY),
                        landingOrigin: NSPoint(x: preferredX, y: othB.maxY),
                        targetEdge: .top
                    ))
                }
            }
        }
        return portals
    }

    /// Computes the next perimeter waypoint to walk/fly along screen edges toward `portal.portalOrigin` without crossing the middle.
    private func perimeterWaypoint(toward portal: ScreenPortal, in visible: NSRect) -> NSPoint {
        let b = perimeterBounds(for: visible)
        let p = portal.portalOrigin
        if currentEdge == portal.edge {
            return p
        }
        // Route around the nearest shared corner so we never cut through the center
        switch (currentEdge, portal.edge) {
        case (.bottom, .right), (.right, .bottom): return NSPoint(x: b.maxX, y: b.minY)
        case (.bottom, .left), (.left, .bottom):   return NSPoint(x: b.minX, y: b.minY)
        case (.top, .right), (.right, .top):       return NSPoint(x: b.maxX, y: b.maxY)
        case (.top, .left), (.left, .top):         return NSPoint(x: b.minX, y: b.maxY)
        case (.bottom, .top):
            return (frame.origin.x - b.minX < b.maxX - frame.origin.x) ? NSPoint(x: b.minX, y: b.minY) : NSPoint(x: b.maxX, y: b.minY)
        case (.top, .bottom):
            return (frame.origin.x - b.minX < b.maxX - frame.origin.x) ? NSPoint(x: b.minX, y: b.maxY) : NSPoint(x: b.maxX, y: b.maxY)
        case (.left, .right):
            return (frame.origin.y - b.minY < b.maxY - frame.origin.y) ? NSPoint(x: b.minX, y: b.minY) : NSPoint(x: b.minX, y: b.maxY)
        case (.right, .left):
            return (frame.origin.y - b.minY < b.maxY - frame.origin.y) ? NSPoint(x: b.maxX, y: b.minY) : NSPoint(x: b.maxX, y: b.maxY)
        default:
            return p
        }
    }

    @objc private func handleScreensChanged() {
        explorePhase = .none
        clearCursorEvasion()
        roamTarget = nil
        dragonTarget = nil
        ensureVisibleOnCurrentScreens()
    }

    // MARK: - Shared Service Subscriptions

    private func startSubscriptions() {
        pulseToken = GlobalInputStatsService.shared.subscribeLivePulse { [weak self] pulse in
            self?.handleInputPulse(pulse)
        }
        quotaToken = LLMQuotaService.shared.subscribe { [weak self] bundle in
            self?.handleQuotaUpdate(bundle)
        }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleJunkScanStarted), name: .finderXPetSkillScanningStarted, object: nil)
        nc.addObserver(self, selector: #selector(handleJunkScanFinished), name: .finderXPetSkillScanningFinished, object: nil)
        nc.addObserver(self, selector: #selector(handleJunkCleanExecuted(_:)), name: .finderXPetSkillCleaningExecuted, object: nil)
        nc.addObserver(self, selector: #selector(handlePreviewStageTransition), name: .finderXPetPreviewStageTransition, object: nil)
        nc.addObserver(self, selector: #selector(handleScreensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        nc.addObserver(self, selector: #selector(handlePowerStateChanged), name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(self, selector: #selector(handleScreenSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(handleSystemSleep), name: NSWorkspace.willSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(handleSessionLock), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        wnc.addObserver(self, selector: #selector(handleScreenWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wnc.addObserver(self, selector: #selector(handleSystemWake), name: NSWorkspace.didWakeNotification, object: nil)
        wnc.addObserver(self, selector: #selector(handleSessionUnlock), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    }

    private func syncSleepPauseState() {
        if isDisplayAsleep {
            updateInkStageGlass(for: .idle)
            animationTimer?.invalidate()
            animationTimer = nil
            activeTimerInterval = 0
        } else {
            startAnimationLoopIfNeeded()
        }
    }

    @objc private func handleSystemSleep() {
        isSystemAsleep = true
        syncSleepPauseState()
    }

    @objc private func handleSystemWake() {
        isSystemAsleep = false
        syncSleepPauseState()
    }

    @objc private func handleScreenSleep() {
        isScreenAsleep = true
        syncSleepPauseState()
    }

    @objc private func handleScreenWake() {
        isScreenAsleep = false
        syncSleepPauseState()
    }

    @objc private func handleSessionLock() {
        isSessionLocked = true
        syncSleepPauseState()
    }

    @objc private func handleSessionUnlock() {
        isSystemAsleep = false
        isScreenAsleep = false
        isSessionLocked = false
        syncSleepPauseState()
    }

    @objc private func handlePreviewStageTransition() {
        let currentShichen = activeDisplayTheme.shichen ?? ChineseShichen.current()
        let nextTheme = currentShichen.next.theme
        beginStageTransition(to: nextTheme, forShichen: true)
        if !AppSettings.shared.pixelPetZodiacShichenAutoSwitch {
            AppSettings.shared.pixelPetTheme = nextTheme
        }
    }

    @objc private func handleJunkScanStarted() {
        let now = Date().timeIntervalSince1970
        lastInteractionTime = now
        isScanningSkillActive = true
        petState = .scanningSkill
        showBubble(L("扫描垃圾中…", "Scanning junk…"), duration: 15.0)
        canvasView.renderState(.scanningSkill, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
    }

    @objc private func handleJunkScanFinished() {
        isScanningSkillActive = false
        if Date().timeIntervalSince1970 >= cleaningSkillUntil {
            showBubble(L("扫描完成", "Scan complete"), duration: 2.2)
        }
    }

    @objc private func handleJunkCleanExecuted(_ notification: Notification) {
        let now = Date().timeIntervalSince1970
        lastInteractionTime = now
        isScanningSkillActive = false
        cleaningSkillUntil = now + 4.5
        petState = .cleaningSkill

        let freedBytes = (notification.userInfo?["freedBytes"] as? Int64) ?? 0
        let skillName = AppSettings.shared.pixelPetTheme.skillTitle
        if freedBytes > 0 {
            let sizeStr = DisplayFormatters.fileSize(freedBytes)
            showBubble(L("\(skillName) · 释放 \(sizeStr)", "\(skillName) · Freed \(sizeStr)"), duration: 4.5)
        } else {
            showBubble(skillName, duration: 3.5)
        }
        canvasView.renderState(.cleaningSkill, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
    }

    private func handleInputPulse(_ pulse: InputPulseEvent) {
        let now = Date().timeIntervalSince1970
        lastInteractionTime = now
        switch pulse.kind {
        case .keyDown:
            typingUntil = now + 0.60
            typingOverheated = pulse.recentKeysPerMinute >= 220
            // Throttle typing beat to a calm rhythm (~3.5 Hz) instead of snapping on every keystroke
            if now - lastTypingBeatTime >= 0.28 {
                lastTypingBeatTime = now
                typingPawToggle.toggle()
            }
            petState = .typing(rightPaw: typingPawToggle, overheated: typingOverheated)
        case .mouseClick:
            typingUntil = now + 0.35
            if now - lastTypingBeatTime >= 0.28 {
                lastTypingBeatTime = now
                typingPawToggle.toggle()
            }
            petState = .typing(rightPaw: typingPawToggle, overheated: false)
        case .scroll:
            break
        }
    }

    private func handleQuotaUpdate(_ bundle: LLMQuotaBundle) {
        if let risk = bundle.highestRiskProvider {
            let key = "\(risk.provider.rawValue)_\(Int(risk.highestUsedFraction * 10))"
            if key != lastAlertedProvider {
                lastAlertedProvider = key
                let pct = Int(round(risk.highestUsedFraction * 100))
                showBubble("\(risk.provider.shortName) \(pct)%", duration: 5.0)
            }
        }
    }

    private func syncAudioRhythmSubscription() {
        let enabled = AppSettings.shared.pixelPetAudioRhythm
        if enabled {
            if audioBeatToken == nil {
                audioPermissionNotified = false
                audioBeatToken = SystemAudioBeatService.shared.subscribe { [weak self] snap in
                    self?.handleAudioBeat(snap)
                }
            }
        } else {
            if let token = audioBeatToken {
                SystemAudioBeatService.shared.unsubscribe(token)
                audioBeatToken = nil
            }
            latestAudioBeat = .silent
            audioPermissionNotified = false
            wasAudioDancing = false
            lastMusicPhraseCount = 0
            lastMusicMood = .calm
            canvasView.updateAudioRhythm(active: false, snapshot: .silent)
        }
    }

    private func handleAudioBeat(_ snap: AudioBeatSnapshot) {
        latestAudioBeat = snap
        switch snap.status {
        case .permissionRequired:
            if !audioPermissionNotified {
                audioPermissionNotified = true
                showBubble(L("需允许系统音频捕获权限", "Allow System Audio Capture"), duration: 4.5)
            }
        case .unsupportedOS:
            if !audioPermissionNotified {
                audioPermissionNotified = true
                showBubble(L("音乐律动需 macOS 14.2+", "Audio rhythm needs macOS 14.2+"), duration: 4.0)
            }
        case .running:
            audioPermissionNotified = false
            if snap.isActive {
                lastInteractionTime = Date().timeIntervalSince1970
                if snap.beatCount != lastAudioBeatCount {
                    lastAudioBeatCount = snap.beatCount
                }
            }
        default:
            break
        }
        startAnimationLoopIfNeeded()
    }

    private func updateBubbleAppearance() {
        bubbleContainer.effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = bubbleContainer.isDarkAppearance
            bubbleContainer.layer?.cornerRadius = 10
            bubbleContainer.layer?.borderWidth = 1.0
            bubbleContainer.layer?.backgroundColor = isDark
                ? NSColor(calibratedRed: 0.11, green: 0.17, blue: 0.18, alpha: 0.94).cgColor
                : NSColor(calibratedRed: 0.98, green: 0.96, blue: 0.90, alpha: 0.96).cgColor
            bubbleContainer.layer?.borderColor = NSColor(calibratedRed: 0.78, green: 0.63, blue: 0.34, alpha: isDark ? 0.68 : 0.78).cgColor
            bubbleLabel.textColor = isDark
                ? NSColor(calibratedRed: 0.96, green: 0.93, blue: 0.84, alpha: 1.0)
                : NSColor(calibratedRed: 0.14, green: 0.21, blue: 0.22, alpha: 1.0)
        }
    }

    private func showBubble(_ text: String, duration: TimeInterval = 3.0) {
        updateBubbleAppearance()
        bubbleLabel.stringValue = text
        bubbleContainer.isHidden = false
        bubbleUntil = Date().timeIntervalSince1970 + duration
    }

    // MARK: - Low-Power Adaptive Animation Loop

    private nonisolated static let activeCadence: TimeInterval = 0.125    // 8 fps for active roaming / flying / dancing
    private nonisolated static let inkStageCadence: TimeInterval = 1.0 / 24.0 // only for the short ink reveal
    private nonisolated static let calmCadence: TimeInterval = 0.20       // 5 fps for hovering / stationary / paused
    private nonisolated static let sleepingCadence: TimeInterval = 0.60   // ~1.67 fps while sleeping
    private nonisolated static let occludedCadence: TimeInterval = 0.75   // ~1.33 fps while hidden/covered

    private var lastRequestedCadence: TimeInterval = PixelPetPanel.activeCadence

    private func startAnimationLoop() {
        startAnimationLoopIfNeeded()
    }

    @objc private func handlePowerStateChanged() {
        guard !isDisplayAsleep, animationTimer != nil else { return }
        startAnimationLoopIfNeeded(desiredInterval: lastRequestedCadence)
    }

    private func startAnimationLoopIfNeeded(desiredInterval: TimeInterval = PixelPetPanel.activeCadence) {
        guard !isDisplayAsleep else { return }
        lastRequestedCadence = desiredInterval
        // 低电量模式下适度放宽桌面宠物渲染帧间隔，降低唤醒频率。
        let effectiveInterval = ProcessInfo.processInfo.isLowPowerModeEnabled
            ? min(Self.occludedCadence, desiredInterval * 2.0)
            : desiredInterval
        if animationTimer != nil && abs(activeTimerInterval - effectiveInterval) < 0.002 {
            return
        }
        animationTimer?.invalidate()
        activeTimerInterval = effectiveInterval
        let timer = Timer.scheduledTimer(withTimeInterval: effectiveInterval, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                self.tick()
            }
        }
        timer.tolerance = effectiveInterval * 0.25
        animationTimer = timer
    }

    private func updateAdaptiveCadence(for interval: TimeInterval) {
        if abs(activeTimerInterval - interval) > 0.002 {
            startAnimationLoopIfNeeded(desiredInterval: interval)
        }
    }

    private func tick() {
        guard !isDisplayAsleep else {
            updateInkStageGlass(for: .idle)
            return
        }
        // Pause rendering completely when hidden, transparent, or fully covered by another window (e.g. fullscreen app)
        if !isVisible || !occlusionState.contains(.visible) || alphaValue <= 0.01 {
            updateInkStageGlass(for: .idle)
            updateAdaptiveCadence(for: Self.occludedCadence)
            return
        }
        let now = Date().timeIntervalSince1970
        let dtScale = max(1.0, activeTimerInterval / 0.05)
        let motionScale = CGFloat(min(2.4, max(0.8, activeTimerInterval / 0.0833)))
        frameIndex &+= 1

        // Periodic 12-Shichen check (every 2 seconds) when auto-switch is enabled
        if AppSettings.shared.pixelPetZodiacShichenAutoSwitch && now - lastShichenCheckTime >= 2.0 {
            lastShichenCheckTime = now
            let shichenTheme = ChineseShichen.current().theme
            if AppSettings.shared.pixelPetTheme != shichenTheme {
                AppSettings.shared.pixelPetTheme = shichenTheme
            } else if activeDisplayTheme != shichenTheme, case .none = stageTransition {
                beginStageTransition(to: shichenTheme, forShichen: true)
            }
        }

        let isDragon = (activeDisplayTheme == .zodiacDragon)
        let audioDancing = AppSettings.shared.pixelPetAudioRhythm && latestAudioBeat.isActive
        canvasView.updateAudioRhythm(active: audioDancing, snapshot: audioDancing ? latestAudioBeat : .silent)
        if audioDancing {
            let bpmFactor = latestAudioBeat.bpm > 0 ? min(1.55, max(0.75, latestAudioBeat.bpm / 112.0)) : 1.0
            let pulseBoost = latestAudioBeat.beatPulse * (isDragon ? 0.070 : 0.082)
            let melodyBoost = latestAudioBeat.melodyLift * 0.028
            flightPhase += (pulseBoost + melodyBoost) * bpmFactor * Double(motionScale)
        } else {
            wasAudioDancing = false
        }

        if !bubbleContainer.isHidden && now >= bubbleUntil {
            bubbleContainer.isHidden = true
        }

        // State machine priority: dragging -> stageTransition -> cleaningSkill -> scanningSkill -> happy -> typing -> sleeping -> walking/idle
        if dragStartMouse != nil {
            updateInkStageGlass(for: .idle)
            updateAdaptiveCadence(for: Self.activeCadence)
            flightPhase += 0.11 * Double(motionScale)
            // Damped pendulum spring physics for lifted dangle
            let springK = 0.24
            let damping = 0.78
            dragSwingVelocity = (dragSwingVelocity - dragSwing * springK) * damping
            dragSwing = max(-1.0, min(1.0, dragSwing + dragSwingVelocity))
            petState = .dragging(swing: dragSwing)
            canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            return
        }

        if stepStageTransitionIfActive(now: now) {
            updateInkStageGlass(for: petState)
            let isInk = canvasView.visualStyle.effectiveStorybookStyle == .inkStorybook
            updateAdaptiveCadence(for: isInk && !FinderMotion.shouldReduceMotion ? Self.inkStageCadence : Self.activeCadence)
            canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            return
        }
        updateInkStageGlass(for: .idle)

        if now < cleaningSkillUntil {
            updateAdaptiveCadence(for: Self.activeCadence)
            petState = .cleaningSkill
            flightPhase += 0.12 * Double(motionScale)
            if isDragon {
                dragonMotion.posture = .ascendingSwift
                dragonMotion.bodyScale = smoothLerp(dragonMotion.bodyScale, 1.06, t: 0.12)
                dragonMotion.lookBack = false
            }
            canvasView.renderState(.cleaningSkill, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            return
        }

        if isScanningSkillActive {
            updateAdaptiveCadence(for: Self.activeCadence)
            petState = .scanningSkill
            flightPhase += 0.09 * Double(motionScale)
            if isDragon {
                dragonMotion.posture = .cloudVeiled
                dragonMotion.bodyScale = smoothLerp(dragonMotion.bodyScale, 1.02, t: 0.08)
            }
            canvasView.renderState(.scanningSkill, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            return
        }

        if now < happyUntil {
            updateAdaptiveCadence(for: Self.activeCadence)
            petState = .happy
            flightPhase += 0.085 * Double(motionScale)
            if isDragon {
                dragonMotion.posture = .glidingPearl
                dragonMotion.bodyScale = smoothLerp(dragonMotion.bodyScale, 1.03, t: 0.10)
            }
            canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            return
        }

        if now < typingUntil {
            updateAdaptiveCadence(for: Self.activeCadence)
            petState = .typing(rightPaw: typingPawToggle, overheated: typingOverheated)
            flightPhase += 0.08 * Double(motionScale)
            if isDragon {
                dragonMotion.bodyScale = smoothLerp(dragonMotion.bodyScale, 1.02, t: 0.06)
                dragonMotion.lookBack = false
            }
            canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            return
        }

        let idleSeconds = now - lastInteractionTime
        if idleSeconds > 90 {
            if alphaValue < 0.999 { alphaValue = 1.0 }
            targetPanelAlpha = 1.0
            updateAdaptiveCadence(for: Self.sleepingCadence)
            petState = .sleeping
            flightPhase += 0.045 * dtScale
            if isDragon {
                dragonMotion.posture = .sleepingWaves
                dragonMotion.bodyScale = smoothLerp(dragonMotion.bodyScale, 0.94, t: 0.06)
            }
            canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            return
        }

        if stepCursorAvoidanceIfNeeded(now: now, isDragon: isDragon, dtScale: dtScale) {
            updateAdaptiveCadence(for: Self.activeCadence)
            canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            return
        }

        let effectiveAutoRoam = AppSettings.shared.pixelPetAutoRoam && !userPinnedInterior

        // Unified Edge-Exploration & Multi-Screen Crossing State Machine (ALL 12 zodiacs)
        if effectiveAutoRoam, stepEdgeExplorationIfActive(now: now, isDragon: isDragon, motionScale: motionScale) {
            updateAdaptiveCadence(for: Self.activeCadence)
            canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            return
        }

        // Celestial Dragon: perimeter-hugging 2D flight & classical posture choreography
        if isDragon {
            stepDragonChoreography(now: now, autoRoam: effectiveAutoRoam, motionScale: motionScale)
            let dragonCadence: TimeInterval = (audioDancing || (effectiveAutoRoam && !dragonHoverMode)) ? Self.activeCadence : Self.calmCadence
            updateAdaptiveCadence(for: dragonCadence)
            if audioDancing {
                stepAudioChoreography(now: now, isDragon: true, isStationary: !effectiveAutoRoam || dragonHoverMode)
            }
            canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            return
        }

        // All other 11 procedural zodiacs: species choreography + perimeter patrol + multi-screen exploration
        if effectiveAutoRoam {
            if now < roamPauseUntil {
                updateAdaptiveCadence(for: audioDancing ? Self.activeCadence : Self.calmCadence)
                petState = .idle
                flightPhase += 0.075 * Double(motionScale)
                petMotion.speed = smoothLerp(petMotion.speed, 0.0, t: 0.12)
                if audioDancing {
                    stepAudioChoreography(now: now, isDragon: false, isStationary: true)
                } else {
                    stepSpeciesPostureCycle(now: now)
                }
                canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            } else {
                updateAdaptiveCadence(for: Self.activeCadence)
                petState = .walking
                petMotion.posture = .roaming
                petMotion.speed = smoothLerp(petMotion.speed, 0.75, t: 0.12)
                flightPhase += 0.105 * Double(motionScale)
                stepPerimeterRoam(now: now, motionScale: motionScale)
                if audioDancing {
                    stepAudioChoreography(now: now, isDragon: false, isStationary: false)
                }
                canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
            }
        } else {
            updateAdaptiveCadence(for: audioDancing ? Self.activeCadence : Self.calmCadence)
            petState = .idle
            flightPhase += 0.075 * Double(motionScale)
            petMotion.speed = 0.0
            if audioDancing {
                stepAudioChoreography(now: now, isDragon: false, isStationary: true)
            } else {
                stepSpeciesPostureCycle(now: now)
            }
            canvasView.renderState(petState, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
        }
    }

    // MARK: - Live Music Mood & Phrase Posture Choreography

    private func stepAudioChoreography(now: TimeInterval, isDragon: Bool, isStationary: Bool) {
        let snap = latestAudioBeat
        let mood = snap.mood
        let justStarted = !wasAudioDancing
        let moodChanged = (mood != lastMusicMood)
        let phraseChanged = (snap.phraseCount != lastMusicPhraseCount)

        wasAudioDancing = true
        lastMusicPhraseCount = snap.phraseCount

        // Respect minimum posture hold time except on first onset or sudden intense drop
        let minHold: TimeInterval = (mood == .intense && moodChanged) ? 0.6 : 1.8
        let shouldSwitchPosture = justStarted || ((moodChanged || phraseChanged) && (now - musicPostureSwitchAt >= minHold))

        if shouldSwitchPosture {
            musicPostureSwitchAt = now
            musicPostureCursor &+= 1

            if isDragon {
                let pool: [DragonPosture]
                switch mood {
                case .intense:  pool = [.ascendingSwift, .emergingWaves]
                case .ethereal: pool = [.cloudVeiled, .coiled]
                case .bright:   pool = [.glidingPearl, .cloudPeek]
                case .groove:   pool = [.walkingStride, .glidingPearl]
                case .calm:     pool = [.coiled, .ascendingSlow]
                }
                let nextPosture = pool[musicPostureCursor % pool.count]
                dragonMotion.posture = nextPosture
                dragonMotion.lookBack = (nextPosture == .cloudPeek)
                dragonTargetScale = (mood == .intense) ? 1.05 : ((nextPosture == .coiled) ? 0.90 : 1.02)
                dragonPhaseUntil = max(dragonPhaseUntil, now + 4.5)
            } else if isStationary {
                let pool: [PetActionPosture]
                switch mood {
                case .intense:  pool = [.signatureD, .signatureC]
                case .ethereal: pool = [.signatureE, .signatureB]
                case .bright:   pool = [.signatureB, .signatureC]
                case .groove:   pool = [.signatureA, .signatureC]
                case .calm:     pool = [.idle, .signatureA]
                }
                petMotion.posture = pool[musicPostureCursor % pool.count]
                petPostureUntil = max(petPostureUntil, now + 4.5)
            }

            // Rhythmic turn-around on musical phrase boundaries when stationary during energetic sections
            if isStationary && phraseChanged && (mood == .groove || mood == .bright || mood == .intense) {
                if musicPostureCursor % 2 == 0 {
                    facingLeft.toggle()
                }
            }
        }

        // Subtle, rate-limited mood & tempo bubble on notable mood transitions
        if (justStarted || moodChanged) && (now - musicBubbleAt >= 9.0) {
            musicBubbleAt = now
            if snap.bpm >= 60 {
                showBubble("\(mood.bubbleTitle) · \(Int(round(snap.bpm))) BPM", duration: 2.6)
            } else {
                showBubble(mood.bubbleTitle, duration: 2.4)
            }
        }
        lastMusicMood = mood
    }

    // MARK: - Unified Multi-Screen Exploration & Edge-Peeking Choreography (All 16 Pets)

    private func stepEdgeExplorationIfActive(now: TimeInterval, isDragon: Bool, motionScale: CGFloat = 1.0) -> Bool {
        switch explorePhase {
        case .none:
            return false

        case .approachingPortal(let portal, let waypoint):
            guard let curScreen = currentDisplayScreen() else {
                explorePhase = .none
                return false
            }
            let dx = waypoint.x - frame.origin.x
            let dy = waypoint.y - frame.origin.y
            let dist = hypot(dx, dy)
            if dist < (isDragon ? 18 : 12) {
                setFrameOrigin(waypoint)
                let portalDist = hypot(portal.portalOrigin.x - waypoint.x, portal.portalOrigin.y - waypoint.y)
                if portalDist < 22 {
                    // Arrived at the shared screen border -> cling to the edge and look around!
                    currentEdge = portal.edge
                    let duration: TimeInterval = 2.8
                    explorePhase = .peeking(edge: portal.edge, startedAt: now, until: now + duration, nextPortal: portal)
                    if isDragon {
                        showBubble(L("望气巡屏 ~", "Scouting next screen ~"), duration: 2.5)
                    } else {
                        showBubble(L("探头看看隔壁屏 ~", "Peeking next screen ~"), duration: 2.5)
                    }
                } else {
                    // Reached intermediate corner -> advance onto the portal's edge
                    currentEdge = nearestEdge(for: waypoint, in: curScreen.visibleFrame)
                    if currentEdge != portal.edge {
                        currentEdge = portal.edge
                    }
                    let nextWp = perimeterWaypoint(toward: portal, in: curScreen.visibleFrame)
                    explorePhase = .approachingPortal(portal: portal, waypoint: nextWp)
                }
                petState = .walking
                return true
            }

            let stepSpeed: CGFloat = (isDragon ? 1.35 : 1.15) * motionScale
            let vx = (dx / max(dist, 1)) * stepSpeed
            let vy = (dy / max(dist, 1)) * stepSpeed
            let b = perimeterBounds(for: curScreen.visibleFrame)
            let nextOrigin = clampOriginToEdge(
                NSPoint(x: frame.origin.x + vx, y: frame.origin.y + vy),
                edge: currentEdge,
                bounds: b,
                maxOffset: isDragon ? 4 : 2
            )
            setFrameOrigin(nextOrigin)
            if vx < -0.18 { facingLeft = true } else if vx > 0.18 { facingLeft = false }
            petState = .walking
            if isDragon {
                let absVx = max(abs(Double(vx)), 0.35)
                let rawPitch = atan2(-Double(vy), absVx)
                dragonMotion.pitch = smoothLerp(dragonMotion.pitch, rawPitch, t: 0.12)
                dragonMotion.speed = 0.65
                dragonMotion.posture = (rawPitch < -0.3) ? .ascendingSlow : ((rawPitch > 0.3) ? .descending : .glidingPearl)
                dragonMotion.lookBack = false
                flightPhase += 0.085
            } else {
                petMotion.posture = .roaming
                flightPhase += 0.10
            }
            return true

        case .peeking(let edge, let startedAt, let until, let nextPortal):
            let elapsed = now - startedAt
            let look: PetPeekDirection
            if edge == .left || edge == .right {
                // Gripping vertical border -> face outward and look UP & DOWN
                facingLeft = (edge == .left)
                if elapsed < 0.65 {
                    look = .up
                } else if elapsed < 1.15 {
                    look = .center
                } else if elapsed < 1.85 {
                    look = .down
                } else if elapsed < 2.35 {
                    look = .up
                } else {
                    look = .center
                }
            } else {
                // Gripping horizontal border -> look LEFT & RIGHT
                if elapsed < 0.72 {
                    look = .left
                    facingLeft = true
                } else if elapsed < 1.12 {
                    look = .center
                } else if elapsed < 1.92 {
                    look = .right
                    facingLeft = false
                } else if elapsed < 2.42 {
                    look = .left
                    facingLeft = true
                } else {
                    look = .center
                }
            }

            petState = .peeking(edge: edge, look: look)
            flightPhase += 0.075
            if isDragon {
                dragonMotion.bodyScale = smoothLerp(dragonMotion.bodyScale, 0.98, t: 0.08)
            }

            if now >= until {
                if let portal = nextPortal {
                    explorePhase = .crossing(portal: portal, startOrigin: frame.origin, startedAt: now, duration: isDragon ? 1.35 : 1.25)
                    showBubble(activeDisplayTheme.screenCrossingBubble, duration: 2.2)
                } else {
                    explorePhase = .none
                    roamPauseUntil = now + 0.6
                }
            }
            return true

        case .crossing(let portal, let startOrigin, let startedAt, let duration):
            let t = min(1.0, max(0.0, (now - startedAt) / max(duration, 0.1)))
            let ease = CGFloat(t * t * (3.0 - 2.0 * t))
            let nx = startOrigin.x + (portal.landingOrigin.x - startOrigin.x) * ease
            let ny = startOrigin.y + (portal.landingOrigin.y - startOrigin.y) * ease
            setFrameOrigin(NSPoint(x: nx, y: ny))

            let dx = portal.landingOrigin.x - startOrigin.x
            let dy = portal.landingOrigin.y - startOrigin.y
            if dx < -1 { facingLeft = true } else if dx > 1 { facingLeft = false }
            petState = .crossingScreen(progress: t)
            flightPhase += 0.12
            if isDragon {
                let absVx = max(abs(Double(dx)), 10.0)
                let rawPitch = atan2(-Double(dy), absVx)
                dragonMotion.pitch = smoothLerp(dragonMotion.pitch, rawPitch, t: 0.15)
                dragonMotion.posture = (rawPitch < -0.25) ? .ascendingSwift : ((rawPitch > 0.25) ? .descending : .glidingPearl)
                dragonMotion.lookBack = false
            } else {
                petMotion.posture = .signatureD
            }

            if t >= 1.0 {
                setFrameOrigin(portal.landingOrigin)
                currentEdge = portal.targetEdge
                explorePhase = .none
                lastCrossScreenTime = now
                roamTarget = nil
                dragonTarget = nil
                dragonWalkMode = false
                dragonHoverMode = false
                dragonPhaseUntil = now + 0.2
                AppSettings.shared.pixelPetOrigin = frame.origin
            }
            return true
        }
    }

    private func tryBeginCrossScreenExploration(now: TimeInterval, from screen: NSScreen, chance: Double) -> Bool {
        guard NSScreen.screens.count > 1, now - lastCrossScreenTime >= 15.0 else { return false }
        let portals = findScreenPortals(from: screen)
        guard !portals.isEmpty, Double.random(in: 0..<1) < chance else { return false }
        // Prefer a portal on the current edge if available, otherwise pick randomly
        let chosen = portals.first(where: { $0.edge == currentEdge }) ?? portals.randomElement()!
        let wp = perimeterWaypoint(toward: chosen, in: screen.visibleFrame)
        explorePhase = .approachingPortal(portal: chosen, waypoint: wp)
        roamTarget = nil
        dragonTarget = nil
        dragonWalkMode = false
        dragonHoverMode = false
        return true
    }

    // MARK: - Celestial Dragon Perimeter-Hugging Flight & Posture Choreography

    private func stepDragonChoreography(now: TimeInterval, autoRoam: Bool, motionScale: CGFloat = 1.0) {
        guard let curScreen = currentDisplayScreen() else { return }
        let visible = curScreen.visibleFrame
        let b = perimeterBounds(for: visible, inset: 10)

        // Stationary mode: gracefully cycles classical dragon postures including grounded 4-legged stride
        if !autoRoam {
            petState = .idle
            flightPhase += 0.075 * Double(motionScale)
            if now >= dragonPhaseUntil {
                let cycle: [DragonPosture] = [.glidingPearl, .walkingStride, .cloudVeiled, .cloudPeek, .coiled, .ascendingSlow, .emergingWaves]
                dragonIdlePostureIndex = (dragonIdlePostureIndex + 1) % cycle.count
                let nextPosture = cycle[dragonIdlePostureIndex]
                dragonMotion.posture = nextPosture
                dragonTargetScale = (nextPosture == .coiled || nextPosture == .cloudPeek) ? 0.86 : 1.02
                dragonPhaseUntil = now + Double.random(in: 7.5...11.5)
            }
            if dragonMotion.posture == .walkingStride {
                dragonMotion.pitch = smoothLerp(dragonMotion.pitch, 0.0, t: 0.10)
            }
            dragonMotion.bodyScale = smoothLerp(dragonMotion.bodyScale, dragonTargetScale, t: 0.05)
            dragonMotion.lookBack = (dragonMotion.posture == .cloudPeek) || (now < dragonLookBackUntil)
            return
        }

        // Autonomous perimeter roaming: stays around screen borders & traverses multi-monitor seams
        if now >= dragonPhaseUntil || (!dragonWalkMode && !dragonHoverMode && dragonTarget == nil) {
            chooseNextDragonPerimeterPhase(now: now, screen: curScreen)
            if case .none = explorePhase {} else { return }
        }

        // Occasional brief "回首" glance during gliding or cloud weaving
        if !dragonWalkMode && now >= dragonLookBackUntil && frameIndex % 100 == 0 && (dragonMotion.posture == .glidingPearl || dragonMotion.posture == .cloudVeiled) {
            dragonLookBackUntil = now + 2.4
        }
        dragonMotion.lookBack = (dragonMotion.posture == .cloudPeek) || (now < dragonLookBackUntil)

        // Grounded 4-legged majestic stride along the bottom screen edge (落地行龙 · 踏云漫步)
        if dragonWalkMode {
            petState = .walking
            currentEdge = .bottom
            dragonMotion.posture = .walkingStride
            dragonMotion.lookBack = false
            flightPhase += 0.095 * Double(motionScale)

            let strideSpeed: CGFloat = 0.85 * motionScale
            let groundY = b.minY
            var nx = frame.origin.x + dragonWalkDir * strideSpeed
            if nx <= b.minX + 4 {
                nx = b.minX + 4
                dragonWalkDir = 1.0
            } else if nx >= b.maxX - 4 {
                nx = b.maxX - 4
                dragonWalkDir = -1.0
            }
            let ny = frame.origin.y + (groundY - frame.origin.y) * 0.08
            setFrameOrigin(NSPoint(x: nx, y: ny))

            facingLeft = (dragonWalkDir < 0)
            dragonVx = dragonWalkDir * strideSpeed
            dragonVy = 0.0
            dragonMotion.pitch = smoothLerp(dragonMotion.pitch, 0.0, t: 0.14)
            dragonMotion.speed = smoothLerp(dragonMotion.speed, 0.45, t: 0.08)
            dragonMotion.bodyScale = smoothLerp(dragonMotion.bodyScale, 1.0, t: 0.06)
            return
        }

        if dragonHoverMode {
            // Poetic corner/edge hover (回首探身 / 盘曲护珠 / 潜渊出水), strictly locked to currentEdge
            petState = .idle
            flightPhase += 0.075 * Double(motionScale)
            let driftY = CGFloat(sin(flightPhase * 0.42) * 0.18)
            let driftX = CGFloat(cos(flightPhase * 0.30) * 0.10)
            let locked = clampOriginToEdge(
                NSPoint(x: frame.origin.x + driftX, y: frame.origin.y + driftY),
                edge: currentEdge,
                bounds: b,
                maxOffset: 6
            )
            setFrameOrigin(locked)
            dragonMotion.speed = smoothLerp(dragonMotion.speed, 0.18, t: 0.08)
            dragonMotion.bodyScale = smoothLerp(dragonMotion.bodyScale, dragonTargetScale, t: 0.06)
            return
        }

        // Active perimeter flight strictly locked to screen edges (never cutting across screen center!)
        petState = .walking
        guard let target = dragonTarget else { return }
        let dx = target.x - frame.origin.x
        let dy = target.y - frame.origin.y
        let dist = hypot(dx, dy)

        if dist < 16 {
            setFrameOrigin(clampOriginToEdge(target, edge: currentEdge, bounds: b, maxOffset: 0))
            dragonVx = 0
            dragonVy = 0
            chooseNextDragonPerimeterPhase(now: now, screen: curScreen)
            return
        }

        let desiredSpeed: CGFloat
        if dragonMotion.posture == .ascendingSwift {
            desiredSpeed = 1.65 * motionScale
        } else if dragonMotion.posture == .descending {
            desiredSpeed = 1.50 * motionScale
        } else if dragonMotion.posture == .cloudVeiled {
            desiredSpeed = 1.05 * motionScale
        } else {
            desiredSpeed = 1.25 * motionScale
        }

        let dirX = dx / max(dist, 1)
        let dirY = dy / max(dist, 1)
        let targetVx = dirX * desiredSpeed
        let targetVy = dirY * desiredSpeed

        dragonVx += (targetVx - dragonVx) * 0.14
        dragonVy += (targetVy - dragonVy) * 0.14
        // Damp cross-axis inertia so corner turns never arc into the screen interior
        if currentEdge.isHorizontal {
            dragonVy *= 0.25
        } else {
            dragonVx *= 0.25
        }

        let bob = CGFloat(sin(flightPhase * 0.28) * 0.22)
        let rawNext = NSPoint(
            x: frame.origin.x + dragonVx + (currentEdge.isHorizontal ? 0 : bob),
            y: frame.origin.y + dragonVy + (currentEdge.isHorizontal ? bob : 0)
        )
        let locked = clampOriginToEdge(rawNext, edge: currentEdge, bounds: b, maxOffset: 6)
        setFrameOrigin(locked)

        if dragonVx < -0.22 {
            facingLeft = true
        } else if dragonVx > 0.22 {
            facingLeft = false
        }

        let absVx = max(abs(Double(dragonVx)), 0.35)
        let rawPitch = atan2(-Double(dragonVy), absVx)
        dragonMotion.pitch = smoothLerp(dragonMotion.pitch, rawPitch, t: 0.10)

        let speedMag = Double(hypot(dragonVx, dragonVy)) / Double(max(motionScale, 0.5))
        dragonMotion.speed = min(max(speedMag / 1.8, 0.25), 1.0)
        flightPhase += (0.065 + dragonMotion.speed * 0.045) * Double(motionScale)

        if dragonMotion.posture != .cloudVeiled {
            if rawPitch < -0.68 && speedMag > 1.20 {
                dragonMotion.posture = .ascendingSwift
                dragonTargetScale = 1.06
            } else if rawPitch < -0.26 {
                dragonMotion.posture = .ascendingSlow
                dragonTargetScale = 1.02
            } else if rawPitch > 0.32 {
                dragonMotion.posture = .descending
                dragonTargetScale = 1.02
            } else {
                dragonMotion.posture = .glidingPearl
                dragonTargetScale = 1.0
            }
        }
        dragonMotion.bodyScale = smoothLerp(dragonMotion.bodyScale, dragonTargetScale, t: 0.05)
    }

    private func chooseNextDragonPerimeterPhase(now: TimeInterval, screen: NSScreen) {
        let visible = screen.visibleFrame
        let b = perimeterBounds(for: visible, inset: 10)
        currentEdge = nearestEdge(for: frame.origin, in: visible)
        setFrameOrigin(clampOriginToEdge(frame.origin, edge: currentEdge, bounds: b, maxOffset: 6))

        // 1. Automatically cross to an adjacent display when multi-screen is detected
        if tryBeginCrossScreenExploration(now: now, from: screen, chance: 0.44) {
            return
        }

        // 2. If finishing a grounded bottom walk, glide along .bottom to the nearest corner first (never cut diagonally!)
        if dragonWalkMode {
            dragonWalkMode = false
            dragonHoverMode = false
            let goRightCorner = (frame.origin.x - b.minX) > (b.maxX - frame.origin.x)
            currentEdge = .bottom
            dragonTarget = NSPoint(x: goRightCorner ? b.maxX : b.minX, y: b.minY)
            dragonMotion.posture = .glidingPearl
            dragonTargetScale = 1.0
            dragonPhaseUntil = now + Double.random(in: 6.5...10.5)
            return
        }

        let roll = Double.random(in: 0..<1)

        // 3. Occasional single-screen curious edge-peek (~14%)
        if !dragonHoverMode && roll < 0.14 {
            explorePhase = .peeking(edge: currentEdge, startedAt: now, until: now + 2.3, nextPortal: nil)
            dragonTarget = nil
            return
        }

        // 4. Touch down along the bottom edge for 4-legged walking stride
        if !dragonHoverMode && currentEdge == .bottom && roll < 0.44 {
            dragonWalkMode = true
            dragonHoverMode = false
            dragonWalkDir = (frame.origin.x - b.minX < (b.maxX - b.minX) * 0.35) ? 1.0 : ((frame.origin.x - b.minX > (b.maxX - b.minX) * 0.65) ? -1.0 : (Bool.random() ? 1.0 : -1.0))
            dragonMotion.posture = .walkingStride
            dragonTargetScale = 1.0
            dragonPhaseUntil = now + Double.random(in: 5.5...8.5)
            return
        }

        // 5. Poetic corner/edge hover (盘曲护珠 / 回首探身 / 潜渊出水)
        if !dragonHoverMode && roll < 0.58 {
            dragonHoverMode = true
            dragonWalkMode = false
            if currentEdge == .bottom {
                dragonMotion.posture = .emergingWaves
                dragonTargetScale = 1.02
            } else if roll < 0.51 {
                dragonMotion.posture = .cloudPeek
                dragonTargetScale = 0.94
            } else {
                dragonMotion.posture = .coiled
                dragonTargetScale = 0.84
            }
            dragonPhaseUntil = now + Double.random(in: 4.2...6.8)
            return
        }

        // 6. Pick next waypoint strictly along the current edge or an adjacent edge (clockwise / counter-clockwise)
        dragonHoverMode = false
        dragonWalkMode = false
        let nextTarget = pickPerimeterWaypoint(from: frame.origin, currentEdge: &currentEdge, bounds: b, preferBottom: false)
        dragonTarget = nextTarget

        if Double.random(in: 0..<1) < 0.28 {
            dragonMotion.posture = .cloudVeiled
            dragonTargetScale = 1.04
        } else {
            dragonMotion.posture = .glidingPearl
            dragonTargetScale = 1.0
        }
        dragonPhaseUntil = now + Double.random(in: 7.5...12.5)
    }

    // MARK: - Species Signature Posture & Perimeter-Hugging Patrol (All Other 15 Pets)

    private func stepSpeciesPostureCycle(now: TimeInterval) {
        if petMotion.posture == .roaming || now >= petPostureUntil {
            let cycle: [PetActionPosture] = [.idle, .signatureA, .signatureB, .signatureC, .signatureD, .signatureE]
            petPostureIndex = (petPostureIndex + 1) % cycle.count
            petMotion.posture = cycle[petPostureIndex]
            petPostureUntil = now + Double.random(in: 5.0...8.0)
        }
    }

    private func stepPerimeterRoam(now: TimeInterval, motionScale: CGFloat = 1.0) {
        guard let curScreen = currentDisplayScreen() else { return }
        let visible = curScreen.visibleFrame
        let b = perimeterBounds(for: visible, inset: 8)

        if roamTarget == nil {
            currentEdge = nearestEdge(for: frame.origin, in: visible)
            // Check multi-screen traversal first
            if tryBeginCrossScreenExploration(now: now, from: curScreen, chance: 0.42) {
                return
            }
            roamTarget = pickPerimeterWaypoint(from: frame.origin, currentEdge: &currentEdge, bounds: b, preferBottom: true)
        }
        guard let target = roamTarget else { return }

        let dx = target.x - frame.origin.x
        let dy = target.y - frame.origin.y
        let dist = hypot(dx, dy)

        if dist < 12 {
            setFrameOrigin(target)
            roamTarget = nil
            currentEdge = nearestEdge(for: target, in: visible)
            // Occasional curious edge-peek pause even on single-screen setups (~16%)
            if Double.random(in: 0..<1) < 0.16 {
                explorePhase = .peeking(edge: currentEdge, startedAt: now, until: now + 2.2, nextPortal: nil)
            } else {
                let pauseDuration = Double.random(in: 4.2...7.2)
                roamPauseUntil = now + pauseDuration
                // Perform a species-specific signature behavior whenever pausing at a waypoint
                let signatures: [PetActionPosture] = [.signatureA, .signatureB, .signatureC, .signatureD, .signatureE, .idle]
                petMotion.posture = signatures.randomElement() ?? .signatureA
                petPostureUntil = roamPauseUntil
            }
            return
        }

        let theme = AppSettings.shared.pixelPetTheme
        let baseSpeed: CGFloat
        switch theme {
        case .zodiacHorse, .zodiacTiger, .zodiacRabbit: baseSpeed = 1.25 * motionScale
        case .zodiacSnake, .zodiacMonkey, .zodiacRat:   baseSpeed = 1.05 * motionScale
        case .zodiacOx, .zodiacPig, .zodiacGoat:        baseSpeed = 0.72 * motionScale
        default:                                        baseSpeed = 0.90 * motionScale
        }

        let targetVx = (dx / max(dist, 1)) * baseSpeed
        let targetVy = (dy / max(dist, 1)) * baseSpeed
        walkVx += (targetVx - walkVx) * 0.14
        walkVy += (targetVy - walkVy) * 0.14

        let locked = clampOriginToEdge(
            NSPoint(x: frame.origin.x + walkVx, y: frame.origin.y + walkVy),
            edge: currentEdge,
            bounds: b,
            maxOffset: 2
        )
        setFrameOrigin(locked)

        if walkVx < -0.15 {
            facingLeft = true
        } else if walkVx > 0.15 {
            facingLeft = false
        }
    }

    /// Picks a waypoint strictly along the screen perimeter (bottom / right / top / left), never cutting across the middle.
    private func pickPerimeterWaypoint(
        from origin: NSPoint,
        currentEdge: inout PetScreenEdge,
        bounds b: (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat),
        preferBottom: Bool
    ) -> NSPoint {
        let spanX = max(b.maxX - b.minX, 40)
        let spanY = max(b.maxY - b.minY, 40)
        let atLeft = (origin.x - b.minX) <= 14
        let atRight = (b.maxX - origin.x) <= 14
        let atBottom = (origin.y - b.minY) <= 14
        let atTop = (b.maxY - origin.y) <= 14

        // Only switch onto an adjacent edge when physically at a corner (<= 14pt) so we never cut diagonally
        if currentEdge == .bottom && (atLeft || atRight) && Double.random(in: 0..<1) < (preferBottom ? 0.42 : 0.68) {
            currentEdge = atRight ? .right : .left
        } else if currentEdge == .top && (atLeft || atRight) && Double.random(in: 0..<1) < 0.68 {
            currentEdge = atRight ? .right : .left
        } else if (currentEdge == .left || currentEdge == .right) && (atBottom || atTop) && Double.random(in: 0..<1) < 0.68 {
            currentEdge = atBottom ? .bottom : .top
        }

        let activeEdge = currentEdge
        let sampleOnce: () -> NSPoint = {
            switch activeEdge {
            case .bottom:
                let dir: CGFloat = atLeft ? 1 : (atRight ? -1 : (Bool.random() ? 1 : -1))
                let step = CGFloat.random(in: 180...min(560, spanX * 0.78)) * dir
                let tx = min(max(origin.x + step, b.minX), b.maxX)
                return NSPoint(x: tx, y: b.minY)
            case .top:
                let dir: CGFloat = atLeft ? 1 : (atRight ? -1 : (Bool.random() ? 1 : -1))
                let step = CGFloat.random(in: 180...min(560, spanX * 0.78)) * dir
                let tx = min(max(origin.x + step, b.minX), b.maxX)
                return NSPoint(x: tx, y: b.maxY)
            case .left:
                let goDownBias = preferBottom ? 0.65 : 0.50
                let dir: CGFloat = atBottom ? 1 : (atTop ? -1 : (Double.random(in: 0..<1) < goDownBias ? -1 : 1))
                let step = CGFloat.random(in: 160...min(460, spanY * 0.78)) * dir
                let ty = min(max(origin.y + step, b.minY), b.maxY)
                return NSPoint(x: b.minX, y: ty)
            case .right:
                let goDownBias = preferBottom ? 0.65 : 0.50
                let dir: CGFloat = atBottom ? 1 : (atTop ? -1 : (Double.random(in: 0..<1) < goDownBias ? -1 : 1))
                let step = CGFloat.random(in: 160...min(460, spanY * 0.78)) * dir
                let ty = min(max(origin.y + step, b.minY), b.maxY)
                return NSPoint(x: b.maxX, y: ty)
            }
        }

        // When smart cursor avoidance is enabled, score 5 perimeter candidates against the cursor heatmap & position.
        if AppSettings.shared.pixelPetAvoidCursor, let curScreen = currentDisplayScreen() {
            let now = Date().timeIntervalSince1970
            var bestPoint = sampleOnce()
            var bestScore = PetCursorAvoidanceEngine.shared.scorePerimeterCandidate(
                origin: bestPoint,
                petSize: frame.size,
                screenFrame: curScreen.frame,
                now: now
            )
            for _ in 0..<4 {
                let candidate = sampleOnce()
                let score = PetCursorAvoidanceEngine.shared.scorePerimeterCandidate(
                    origin: candidate,
                    petSize: frame.size,
                    screenFrame: curScreen.frame,
                    now: now
                )
                if score < bestScore {
                    bestScore = score
                    bestPoint = candidate
                }
            }
            return bestPoint
        }

        return sampleOnce()
    }

    // MARK: - Smart Cursor Avoidance & Perimeter Glide

    private func clearCursorEvasion() {
        cursorEvadeFinalOrigin = nil
        cursorEvadeFinalEdge = nil
        cursorEvadeWaypoint = nil
        cursorEvadeUntil = 0
    }

    private func perimeterEscapeWaypoint(
        from origin: NSPoint,
        to target: NSPoint,
        targetEdge: PetScreenEdge,
        in visible: NSRect
    ) -> NSPoint {
        let b = perimeterBounds(for: visible)
        if currentEdge == targetEdge {
            return target
        }
        switch (currentEdge, targetEdge) {
        case (.bottom, .right), (.right, .bottom): return NSPoint(x: b.maxX, y: b.minY)
        case (.bottom, .left), (.left, .bottom):   return NSPoint(x: b.minX, y: b.minY)
        case (.top, .right), (.right, .top):       return NSPoint(x: b.maxX, y: b.maxY)
        case (.top, .left), (.left, .top):         return NSPoint(x: b.minX, y: b.maxY)
        case (.bottom, .top):
            return (origin.x - b.minX < b.maxX - origin.x) ? NSPoint(x: b.minX, y: b.minY) : NSPoint(x: b.maxX, y: b.minY)
        case (.top, .bottom):
            return (origin.x - b.minX < b.maxX - origin.x) ? NSPoint(x: b.minX, y: b.maxY) : NSPoint(x: b.maxX, y: b.maxY)
        case (.left, .right):
            return (origin.y - b.minY < b.maxY - origin.y) ? NSPoint(x: b.minX, y: b.minY) : NSPoint(x: b.minX, y: b.maxY)
        case (.right, .left):
            return (origin.y - b.minY < b.maxY - origin.y) ? NSPoint(x: b.maxX, y: b.minY) : NSPoint(x: b.maxX, y: b.maxY)
        default:
            return target
        }
    }

    private func stepCursorAvoidanceIfNeeded(now: TimeInterval, isDragon: Bool, dtScale: Double) -> Bool {
        guard AppSettings.shared.pixelPetAvoidCursor else {
            clearCursorEvasion()
            targetPanelAlpha = 1.0
            if alphaValue < 0.999 {
                alphaValue = min(1.0, alphaValue + 0.18 * CGFloat(dtScale))
            }
            return false
        }

        guard let curScreen = currentDisplayScreen() ?? NSScreen.main ?? NSScreen.screens.first else {
            return false
        }

        let isActivelyEvading = (cursorEvadeFinalOrigin != nil && now < cursorEvadeUntil)
        if !isActivelyEvading {
            let eval = PetCursorAvoidanceEngine.shared.evaluateAvoidance(
                petFrame: frame,
                currentEdge: currentEdge,
                visibleFrame: curScreen.visibleFrame,
                screenFrame: curScreen.frame,
                now: now,
                isPinnedInterior: userPinnedInterior
            )

            targetPanelAlpha = eval.suggestedAlpha
            if abs(alphaValue - targetPanelAlpha) > 0.005 {
                let alphaLerp = min(0.32, 0.18 * CGFloat(dtScale))
                alphaValue += (targetPanelAlpha - alphaValue) * alphaLerp
            } else if alphaValue != targetPanelAlpha {
                alphaValue = targetPanelAlpha
            }

            if case .evade(let targetOrigin, let targetEdge, let reason) = eval.action {
                cursorEvadeFinalOrigin = targetOrigin
                cursorEvadeFinalEdge = targetEdge
                cursorEvadeWaypoint = perimeterEscapeWaypoint(
                    from: frame.origin,
                    to: targetOrigin,
                    targetEdge: targetEdge,
                    in: curScreen.visibleFrame
                )
                cursorEvadeUntil = now + 4.2
                explorePhase = .none
                roamTarget = nil
                dragonTarget = nil
                dragonHoverMode = false
                DebugLog.info(
                    "PetAvoid",
                    "evade reason=\(reason) edge=\(currentEdge)->\(targetEdge) target=(\(Int(targetOrigin.x)),\(Int(targetOrigin.y))) alpha=\(String(format: "%.2f", eval.suggestedAlpha))"
                )
            }
        }

        guard let finalOrigin = cursorEvadeFinalOrigin else {
            return false
        }
        if now >= cursorEvadeUntil {
            if let finalEdge = cursorEvadeFinalEdge {
                currentEdge = finalEdge
            }
            PetCursorAvoidanceEngine.shared.markEvadeCompleted(at: now)
            clearCursorEvasion()
            return false
        }

        let waypoint = cursorEvadeWaypoint ?? finalOrigin
        let dx = waypoint.x - frame.origin.x
        let dy = waypoint.y - frame.origin.y
        let dist = hypot(dx, dy)
        let stepSpeed = (isDragon ? 9.5 : 7.8) * CGFloat(dtScale)

        if dist <= max(stepSpeed, 10) {
            setFrameOrigin(waypoint)
            let distToFinal = hypot(finalOrigin.x - waypoint.x, finalOrigin.y - waypoint.y)
            if distToFinal > 12, let finalEdge = cursorEvadeFinalEdge {
                // Reached an intermediate corner; switch onto the next edge toward finalOrigin
                let b = perimeterBounds(for: curScreen.visibleFrame)
                if abs(waypoint.x - b.minX) <= 14 && (finalEdge == .left || currentEdge == .bottom || currentEdge == .top) {
                    currentEdge = .left
                } else if abs(waypoint.x - b.maxX) <= 14 && (finalEdge == .right || currentEdge == .bottom || currentEdge == .top) {
                    currentEdge = .right
                } else if abs(waypoint.y - b.minY) <= 14 {
                    currentEdge = .bottom
                } else if abs(waypoint.y - b.maxY) <= 14 {
                    currentEdge = .top
                } else {
                    currentEdge = finalEdge
                }
                cursorEvadeWaypoint = perimeterEscapeWaypoint(
                    from: frame.origin,
                    to: finalOrigin,
                    targetEdge: finalEdge,
                    in: curScreen.visibleFrame
                )
            } else {
                if let finalEdge = cursorEvadeFinalEdge {
                    currentEdge = finalEdge
                }
                AppSettings.shared.pixelPetOrigin = frame.origin
                roamPauseUntil = now + 2.4
                PetCursorAvoidanceEngine.shared.markEvadeCompleted(at: now)
                clearCursorEvasion()
            }
        } else {
            let nx = frame.origin.x + (dx / dist) * stepSpeed
            let ny = frame.origin.y + (dy / dist) * stepSpeed
            setFrameOrigin(NSPoint(x: nx, y: ny))
            if dx < -0.5 {
                facingLeft = true
            } else if dx > 0.5 {
                facingLeft = false
            }
        }

        petState = .walking
        flightPhase += 0.16 * dtScale
        if isDragon {
            dragonMotion.posture = .ascendingSwift
            dragonMotion.speed = smoothLerp(dragonMotion.speed, 1.0, t: 0.25)
        } else {
            petMotion.posture = .roaming
            petMotion.speed = smoothLerp(petMotion.speed, 1.0, t: 0.25)
        }
        return true
    }

    private func smoothLerp(_ a: Double, _ b: Double, t: Double) -> Double {
        a + (b - a) * t
    }

    // MARK: - Mouse Interaction (Drag, Pet, Context Menu)

    override func mouseDown(with event: NSEvent) {
        clearCursorEvasion()
        targetPanelAlpha = 1.0
        alphaValue = 1.0
        let loc = NSEvent.mouseLocation
        dragStartMouse = loc
        dragStartOrigin = frame.origin
        lastDragMouseX = loc.x
        dragSwing = 0
        dragSwingVelocity = 0
        didDrag = false
        Self.isDraggingAnyPet = true
        canvasView.isDragging = true
        NSCursor.closedHand.set()
        canvasView.renderState(.dragging(swing: 0), frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startMouse = dragStartMouse, let startOrigin = dragStartOrigin else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - startMouse.x
        let dy = now.y - startMouse.y
        let stepDx = now.x - lastDragMouseX
        lastDragMouseX = now.x

        // Horizontal drag inertia swings the pet opposite to movement direction
        let dirSign: Double = facingLeft ? 1.0 : -1.0
        dragSwingVelocity = max(-0.85, min(0.85, dragSwingVelocity + Double(stepDx) * 0.032 * dirSign))

        if !didDrag && hypot(dx, dy) > 3 {
            didDrag = true
            showBubble(activeDisplayTheme.liftedBubble, duration: 2.4)
        }
        setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        let wasDrag = didDrag
        dragStartMouse = nil
        dragStartOrigin = nil
        dragSwing = 0
        dragSwingVelocity = 0
        didDrag = false
        Self.isDraggingAnyPet = false
        canvasView.isDragging = false
        if frame.contains(NSEvent.mouseLocation) {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }

        if wasDrag {
            explorePhase = .none
            roamTarget = nil
            dragonTarget = nil
            dragonWalkMode = false
            dragonHoverMode = false
            if let cur = currentDisplayScreen() {
                let visible = cur.visibleFrame
                let b = perimeterBounds(for: visible)
                currentEdge = nearestEdge(for: frame.origin, in: visible)
                if distanceToPerimeter(for: frame.origin, in: visible) > 48 {
                    // User deliberately placed the pet in the screen interior -> keep it calmly pinned here
                    userPinnedInterior = true
                    showBubble(L("已停靠此处 · 拖回边缘继续巡逻", "Pinned here · drag to edge to roam"), duration: 2.6)
                } else {
                    userPinnedInterior = false
                    setFrameOrigin(clampOriginToEdge(frame.origin, edge: currentEdge, bounds: b, maxOffset: 0))
                }
            }
            AppSettings.shared.pixelPetOrigin = frame.origin
        } else if event.clickCount == 2 && event.modifierFlags.contains(.option) {
            // Require Option + Double-click to toggle the cross-app File Shelf (prevents accidental triggers when petting).
            let now = Date().timeIntervalSince1970
            lastInteractionTime = now
            happyUntil = now + 1.5
            FileShelfController.shared.toggle()
            let opened = FileShelfController.shared.isVisible
            showBubble(
                opened ? L("已打开文件暂存架", "File Shelf opened") : L("已收起文件暂存架", "File Shelf hidden"),
                duration: 2.0
            )
            canvasView.renderState(.happy, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
        } else {
            // Pet the companion!
            let now = Date().timeIntervalSince1970
            lastInteractionTime = now
            happyUntil = now + 1.8
            let keys = GlobalInputStatsService.shared.currentSnapshot().today.keystrokes
            if keys > 0 {
                showBubble(L("今日 \(keys) 键", "\(keys) keys"), duration: 2.6)
            } else if AppSettings.shared.pixelPetTheme == .zodiacDragon {
                showBubble(dragonMotion.posture.poeticBubble, duration: 2.2)
            } else {
                showBubble(petMotion.posture.poeticBubble(for: AppSettings.shared.pixelPetTheme), duration: 2.2)
            }
            canvasView.renderState(.happy, frameIndex: frameIndex, facingLeft: facingLeft, phase: flightPhase, dragonMotion: dragonMotion, petMotion: petMotion)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        let stats = GlobalInputStatsService.shared.currentSnapshot()
        let header = NSMenuItem(
            title: L("今日按键 \(stats.today.keystrokes) · 点击 \(stats.today.totalClicks)", "Keys \(stats.today.keystrokes) · Clicks \(stats.today.totalClicks)"),
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let currentStyle = AppSettings.shared.pixelPetVisualStyle.effectiveStorybookStyle
        let styleItem = NSMenuItem(title: L("画风材质（工笔绘本）", "Visual Style (Storybook)"), action: nil, keyEquivalent: "")
        let styleMenu = NSMenu()
        for style in PetVisualStyle.storybookCases {
            let item = NSMenuItem(title: style.title, action: #selector(selectVisualStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = (currentStyle == style) ? .on : .off
            styleMenu.addItem(item)
        }
        styleItem.submenu = styleMenu
        menu.addItem(styleItem)

        let currentExpr = AppSettings.shared.dragonExpressionMode
        let exprItem = NSMenuItem(title: L("生肖神色（表情与眼神）", "Zodiac Expression"), action: nil, keyEquivalent: "")
        let exprMenu = NSMenu()
        for mode in DragonExpressionMode.allCases {
            let item = NSMenuItem(title: mode.title, action: #selector(selectDragonExpressionMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (currentExpr == mode) ? .on : .off
            exprMenu.addItem(item)
        }
        exprItem.submenu = exprMenu
        menu.addItem(exprItem)

        let zodiacItem = NSMenuItem(title: L("十二生肖形象", "Chinese Zodiac"), action: nil, keyEquivalent: "")
        let zodiacMenu = NSMenu()
        let menuThumbSize = NSSize(width: 28, height: 20)
        for theme in PixelPetTheme.zodiacCases {
            let item = NSMenuItem(title: theme.title, action: #selector(selectTheme(_:)), keyEquivalent: "")
            if let cached = StorybookPetRenderer.cachedThumbnailImage(for: theme, style: currentStyle, size: menuThumbSize) {
                item.image = cached
            } else {
                StorybookPetRenderer.loadThumbnailAsync(for: theme, style: currentStyle, size: menuThumbSize) { [weak item] img in
                    item?.image = img
                }
            }
            item.target = self
            item.representedObject = theme.rawValue
            item.state = (AppSettings.shared.pixelPetTheme == theme) ? .on : .off
            zodiacMenu.addItem(item)
        }
        zodiacItem.submenu = zodiacMenu
        menu.addItem(zodiacItem)

        let shichen = ChineseShichen.current()
        let shichenItem = NSMenuItem(
            title: L("按十二时辰自动轮换（当前 \(shichen.name)）", "Auto-Switch by 12 Shichen (\(shichen.name))"),
            action: #selector(toggleShichenAutoSwitch),
            keyEquivalent: ""
        )
        shichenItem.target = self
        shichenItem.state = AppSettings.shared.pixelPetZodiacShichenAutoSwitch ? .on : .off
        menu.addItem(shichenItem)

        let previewStageItem = NSMenuItem(title: L("演示下一时辰换场特效", "Preview Next Shichen Stage Switch"), action: #selector(previewStageTransitionClicked), keyEquivalent: "")
        previewStageItem.target = self
        menu.addItem(previewStageItem)

        let randomItem = NSMenuItem(title: L("随机换个形象", "Random Pet"), action: #selector(randomThemeClicked), keyEquivalent: "")
        randomItem.target = self
        menu.addItem(randomItem)

        let scaleItem = NSMenuItem(title: L("桌宠大小", "Pet Size"), action: nil, keyEquivalent: "")
        let scaleMenu = NSMenu()
        for scale in PixelPetScale.allCases {
            let item = NSMenuItem(title: scale.title, action: #selector(selectScale(_:)), keyEquivalent: "")
            item.target = self
            item.tag = scale.rawValue
            item.state = (AppSettings.shared.pixelPetScale == scale) ? .on : .off
            scaleMenu.addItem(item)
        }
        scaleItem.submenu = scaleMenu
        menu.addItem(scaleItem)

        let roamItem = NSMenuItem(title: L("自动巡逻漫步", "Auto Roam"), action: #selector(toggleAutoRoam), keyEquivalent: "")
        roamItem.target = self
        roamItem.state = AppSettings.shared.pixelPetAutoRoam ? .on : .off
        menu.addItem(roamItem)

        let avoidItem = NSMenuItem(title: L("智能避让鼠标", "Smart Cursor Avoidance"), action: #selector(toggleAvoidCursor), keyEquivalent: "")
        avoidItem.target = self
        avoidItem.state = AppSettings.shared.pixelPetAvoidCursor ? .on : .off
        menu.addItem(avoidItem)

        let audioItem = NSMenuItem(title: L("音乐律动（随系统音频跳动）", "Audio Rhythm"), action: #selector(toggleAudioRhythm), keyEquivalent: "")
        audioItem.target = self
        audioItem.state = AppSettings.shared.pixelPetAudioRhythm ? .on : .off
        audioItem.isEnabled = SystemAudioBeatService.isSupportedOnCurrentOS
        menu.addItem(audioItem)

        if AppSettings.shared.pixelPetAudioRhythm && latestAudioBeat.status == .permissionRequired {
            let permItem = NSMenuItem(title: L("打开系统音频捕获权限…", "Open Audio Capture Permission…"), action: #selector(openAudioPermissionSettings), keyEquivalent: "")
            permItem.target = self
            menu.addItem(permItem)
        }

        let worldItem = NSMenuItem(title: L("进入桌宠世界（全员互动）", "Enter Pet World (All Pets)"), action: #selector(openPetWorldClicked), keyEquivalent: "")
        worldItem.target = self
        menu.addItem(worldItem)

        let shelfCount = FileShelfService.shared.count
        let shelfTitle = shelfCount > 0
            ? L("打开/收起文件暂存架 (\(shelfCount) 项 · ⌥+双击桌宠)", "Toggle File Shelf (\(shelfCount) · ⌥+Double-Click Pet)")
            : L("打开/收起文件暂存架（⌥+双击桌宠）", "Toggle File Shelf (⌥+Double-Click Pet)")
        let shelfItem = NSMenuItem(title: shelfTitle, action: #selector(toggleFileShelfClicked), keyEquivalent: "")
        shelfItem.target = self
        shelfItem.state = FileShelfController.shared.isVisible ? .on : .off
        menu.addItem(shelfItem)

        let showStatsItem = NSMenuItem(title: L("显示键鼠与 AI 额度卡片", "Show Input & AI Widget"), action: #selector(toggleProductivityWidget), keyEquivalent: "")
        showStatsItem.target = self
        showStatsItem.state = (AppSettings.shared.desktopWidgetsEnabled && AppSettings.shared.showProductivityWidget) ? .on : .off
        menu.addItem(showStatsItem)

        menu.addItem(.separator())
        let hideItem = NSMenuItem(title: L("隐藏国风桌宠", "Hide Desktop Pet"), action: #selector(hidePetClicked), keyEquivalent: "")
        hideItem.target = self
        menu.addItem(hideItem)

        NSMenu.popUpContextMenu(menu, with: event, for: canvasView)
    }

    @objc private func toggleShichenAutoSwitch() {
        let nextVal = !AppSettings.shared.pixelPetZodiacShichenAutoSwitch
        AppSettings.shared.pixelPetZodiacShichenAutoSwitch = nextVal
        if nextVal {
            let shichen = ChineseShichen.current()
            if AppSettings.shared.pixelPetTheme != shichen.theme {
                AppSettings.shared.pixelPetTheme = shichen.theme
            } else {
                showBubble(L("已开启时辰轮换 · 当前 \(shichen.name)", "Shichen Auto-Switch On · \(shichen.name)"), duration: 2.6)
            }
        } else {
            showBubble(L("已暂停时辰轮换", "Shichen Auto-Switch Off"), duration: 2.0)
        }
    }

    @objc private func previewStageTransitionClicked() {
        handlePreviewStageTransition()
    }

    @objc private func selectVisualStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let style = PetVisualStyle(rawValue: raw) else { return }
        AppSettings.shared.pixelPetVisualStyle = style.effectiveStorybookStyle
        showBubble(style.effectiveStorybookStyle.bubbleAnnouncement, duration: 2.4)
    }

    @objc private func selectDragonExpressionMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = DragonExpressionMode(rawValue: raw) else { return }
        AppSettings.shared.dragonExpressionMode = mode
        if AppSettings.shared.pixelPetVisualStyle == .classicPixel {
            AppSettings.shared.pixelPetVisualStyle = .layeredPaper
        }
        showBubble(mode.bubbleAnnouncement, duration: 2.4)
    }

    @objc private func selectTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let theme = PixelPetTheme(rawValue: raw) else { return }
        if AppSettings.shared.pixelPetZodiacShichenAutoSwitch {
            AppSettings.shared.pixelPetZodiacShichenAutoSwitch = false
        }
        AppSettings.shared.pixelPetTheme = theme
    }

    @objc private func randomThemeClicked() {
        let candidates = PixelPetTheme.allCases.filter { $0 != AppSettings.shared.pixelPetTheme }
        if let picked = candidates.randomElement() {
            if AppSettings.shared.pixelPetZodiacShichenAutoSwitch {
                AppSettings.shared.pixelPetZodiacShichenAutoSwitch = false
            }
            AppSettings.shared.pixelPetTheme = picked
        }
    }

    @objc private func selectScale(_ sender: NSMenuItem) {
        guard let scale = PixelPetScale(rawValue: sender.tag) else { return }
        AppSettings.shared.pixelPetScale = scale
    }

    @objc private func toggleAutoRoam() {
        AppSettings.shared.pixelPetAutoRoam.toggle()
    }

    @objc private func toggleAvoidCursor() {
        AppSettings.shared.pixelPetAvoidCursor.toggle()
        if !AppSettings.shared.pixelPetAvoidCursor {
            clearCursorEvasion()
            targetPanelAlpha = 1.0
            alphaValue = 1.0
            showBubble(L("已关闭智能避让", "Cursor Avoidance Off"), duration: 2.0)
        } else {
            showBubble(L("已开启智能避让", "Cursor Avoidance On"), duration: 2.0)
        }
    }

    @objc private func toggleAudioRhythm() {
        AppSettings.shared.pixelPetAudioRhythm.toggle()
        if AppSettings.shared.pixelPetAudioRhythm {
            showBubble(L("♪ 开启音乐律动", "♪ Audio Rhythm On"), duration: 2.2)
        }
    }

    @objc private func openAudioPermissionSettings() {
        SystemAudioBeatService.shared.openAudioCapturePermissionSettings()
    }

    @objc private func openPetWorldClicked() {
        PixelPetWorldController.shared.show()
    }

    @objc private func toggleFileShelfClicked() {
        FileShelfController.shared.toggle()
    }

    @objc private func toggleProductivityWidget() {
        if AppSettings.shared.desktopWidgetsEnabled && AppSettings.shared.showProductivityWidget {
            AppSettings.shared.showProductivityWidget = false
        } else {
            AppSettings.shared.desktopWidgetsEnabled = true
            AppSettings.shared.showProductivityWidget = true
        }
    }

    @objc private func hidePetClicked() {
        AppSettings.shared.showPixelPet = false
    }
}

// MARK: - Offscreen Background-Rendered Desktop Pet Canvas (Zero Main-Thread Rasterization)

private final class InkStageGlassHost: NSView {
    private let glass = GlassSurfaceView(role: .floatingPill, cornerRadius: 17,
                                         systemDockMaterial: true)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
        glass.setCornerRadius(bounds.height * 0.5)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        glass.setCornerRadius(bounds.height * 0.5)
    }
}

private final class PixelPetCanvasView: NSView {
    private struct RenderSnapshot: Equatable, @unchecked Sendable {
        let size: CGSize
        let backingScale: CGFloat
        let theme: PixelPetTheme
        let visualStyle: PetVisualStyle
        let dragonExpressionMode: DragonExpressionMode
        let state: PixelPetState
        let frameIndex: Int
        let facingLeft: Bool
        let phase: Double
        let dragonMotion: DragonMotionState
        let petMotion: PetMotionState
        let audioActive: Bool
        let audioLevel: Double
        let audioPulse: Double
        let audioBeatCount: UInt64
        let audioMood: AudioMusicMood
        let audioBass: Double
        let audioMid: Double
        let audioTreble: Double
        let audioMelodyLift: Double
        let rhythmAnimTick: Int
    }

    private static let renderQueue = DispatchQueue(label: "com.local.FinderX.PetCanvasRender", qos: .utility)
    private nonisolated(unsafe) static var reusableContext: CGContext?
    private nonisolated(unsafe) static var reusableWidth: Int = 0
    private nonisolated(unsafe) static var reusableHeight: Int = 0

    static func releaseReusableContext() {
        renderQueue.async {
            reusableContext = nil
            reusableWidth = 0
            reusableHeight = 0
        }
    }

    var theme: PixelPetTheme = .zodiacDragon
    var visualStyle: PetVisualStyle = AppSettings.shared.pixelPetVisualStyle
    var dragonExpressionMode: DragonExpressionMode = AppSettings.shared.dragonExpressionMode
    var isDragging: Bool = false {
        didSet {
            window?.invalidateCursorRects(for: self)
        }
    }
    private var hoverTrackingArea: NSTrackingArea?
    private var state: PixelPetState = .idle
    private var frameIndex: Int = 0
    private var facingLeft: Bool = false
    private var phase: Double = 0.0
    private var dragonMotion = DragonMotionState()
    private var petMotion = PetMotionState()

    // Live audio rhythm visual modulation
    private var audioActive: Bool = false
    private var audioLevel: Double = 0.0
    private var audioPulse: Double = 0.0
    private var audioBeatCount: UInt64 = 0
    private var audioMood: AudioMusicMood = .calm
    private var audioBass: Double = 0.0
    private var audioMid: Double = 0.0
    private var audioTreble: Double = 0.0
    private var audioMelodyLift: Double = 0.0
    private var rhythmAnimTick: Int = 0

    // Single-flight offscreen render coalescing (never queues backlog or blocks main thread)
    private var isRenderingFrame: Bool = false
    private var pendingSnapshot: RenderSnapshot?
    private var lastRequestedSnapshot: RenderSnapshot?
    private var renderGeneration: UInt64 = 0
    private var renderingStopped = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureLayer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureLayer()
    }

    private func configureLayer() {
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.contentsGravity = .resizeAspect
        layer?.isOpaque = false
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if newSize.width >= 2 && newSize.height >= 2 {
            requestRedraw()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        requestRedraw()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(&hoverTrackingArea, options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect])
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
    }

    override func mouseEntered(with event: NSEvent) {
        (isDragging ? NSCursor.closedHand : NSCursor.openHand).set()
    }

    override func mouseExited(with event: NSEvent) {
        if !isDragging {
            NSCursor.arrow.set()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        (isDragging ? NSCursor.closedHand : NSCursor.openHand).set()
    }

    func updateAudioRhythm(active: Bool, snapshot: AudioBeatSnapshot) {
        audioActive = active
        if active {
            audioLevel = snapshot.level
            audioPulse = snapshot.beatPulse
            audioBeatCount = snapshot.beatCount
            audioMood = snapshot.mood
            audioBass = snapshot.bassLevel
            audioMid = snapshot.midLevel
            audioTreble = snapshot.trebleLevel
            audioMelodyLift = snapshot.melodyLift
            rhythmAnimTick &+= 1
        } else {
            audioLevel = 0
            audioPulse = 0
            audioBeatCount = 0
            audioMood = .calm
            audioBass = 0
            audioMid = 0
            audioTreble = 0
            audioMelodyLift = 0
        }
    }

    func renderState(
        _ newState: PixelPetState,
        frameIndex: Int,
        facingLeft: Bool,
        phase: Double = 0.0,
        dragonMotion: DragonMotionState = DragonMotionState(),
        petMotion: PetMotionState = PetMotionState()
    ) {
        self.state = newState
        self.frameIndex = frameIndex
        self.facingLeft = facingLeft
        self.phase = phase
        self.dragonMotion = dragonMotion
        self.petMotion = petMotion
        requestRedraw()
    }

    func stopRendering() {
        renderingStopped = true
        renderGeneration &+= 1
        pendingSnapshot = nil
        lastRequestedSnapshot = nil
        layer?.contents = nil
        Self.releaseReusableContext()
    }

    func requestRedraw() {
        guard !renderingStopped else { return }
        let size = bounds.size
        guard size.width >= 2, size.height >= 2 else { return }
        let backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let isStorybook = StorybookPetRenderer.shouldUseStorybook(for: theme, style: visualStyle)
        let snap = RenderSnapshot(
            size: size,
            backingScale: backingScale,
            theme: theme,
            visualStyle: visualStyle,
            dragonExpressionMode: dragonExpressionMode,
            state: state,
            frameIndex: isStorybook ? 0 : frameIndex,
            facingLeft: facingLeft,
            phase: phase,
            dragonMotion: dragonMotion,
            petMotion: petMotion,
            audioActive: audioActive,
            audioLevel: audioLevel,
            audioPulse: audioPulse,
            audioBeatCount: audioBeatCount,
            audioMood: audioMood,
            audioBass: audioBass,
            audioMid: audioMid,
            audioTreble: audioTreble,
            audioMelodyLift: audioMelodyLift,
            rhythmAnimTick: isStorybook ? 0 : rhythmAnimTick
        )
        // Identical visual state need not allocate another bitmap. Phase remains part
        // of the key so breathing, walking and every signature animation still render.
        guard lastRequestedSnapshot != snap else { return }
        lastRequestedSnapshot = snap
        if isRenderingFrame {
            // Drop intermediate frame under heavy load; always render the freshest state next
            pendingSnapshot = snap
            return
        }
        dispatchOffscreenRender(snap)
    }

    private func dispatchOffscreenRender(_ snap: RenderSnapshot) {
        isRenderingFrame = true
        pendingSnapshot = nil
        let generation = renderGeneration
        Self.renderQueue.async { [weak self] in
            let (image, scale) = Self.renderOffscreenImage(for: snap)
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.renderingStopped, self.renderGeneration == generation else { return }
                if let image {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.layer?.contentsScale = scale
                    self.layer?.contents = image
                    CATransaction.commit()
                }
                self.isRenderingFrame = false
                if image == nil { self.lastRequestedSnapshot = nil }
                if let next = self.pendingSnapshot {
                    self.pendingSnapshot = nil
                    self.dispatchOffscreenRender(next)
                }
            }
        }
    }

    private nonisolated static func renderOffscreenImage(for snap: RenderSnapshot) -> (CGImage?, CGFloat) {
        let perfStart = DebugLog.isEnabled ? CFAbsoluteTimeGetCurrent() : 0
        let useStorybook = StorybookPetRenderer.shouldUseStorybook(for: snap.theme, style: snap.visualStyle)
        let baseScale = max(1.0, snap.backingScale)
        // Cap medium/large vector canvases at 1.5x (cuts pixel fill area by ~44% on Retina while remaining crisp)
        let renderScale: CGFloat = (useStorybook && max(snap.size.width, snap.size.height) >= 220)
            ? min(baseScale, 1.5)
            : min(baseScale, 2.0)
        let pxW = max(1, Int(ceil(snap.size.width * renderScale)))
        let pxH = max(1, Int(ceil(snap.size.height * renderScale)))

        let ctx: CGContext
        if let existing = Self.reusableContext, Self.reusableWidth == pxW, Self.reusableHeight == pxH {
            ctx = existing
        } else {
            guard let created = CGContext(
                data: nil,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: pxW * 4,
                space: StorybookPetRenderer.colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return (nil, renderScale)
            }
            Self.reusableContext = created
            Self.reusableWidth = pxW
            Self.reusableHeight = pxH
            ctx = created
        }

        let image: CGImage? = autoreleasepool {
            ctx.clear(CGRect(x: 0, y: 0, width: pxW, height: pxH))
            ctx.saveGState()
            defer { ctx.restoreGState() }
            // Match NSView flipped top-left coordinate space
            ctx.translateBy(x: 0, y: CGFloat(pxH))
            ctx.scaleBy(x: renderScale, y: -renderScale)
            let drawRect = CGRect(origin: .zero, size: snap.size)

            if useStorybook {
                // Skip the expensive full-canvas tiled .sourceAtop grain pass for layeredPaper/shadowPlay during live animation
                let needsLiveGrain = (snap.visualStyle.effectiveStorybookStyle == .inkStorybook)
                StorybookPetRenderer.draw(
                    in: ctx,
                    rect: drawRect,
                    theme: snap.theme,
                    style: snap.visualStyle,
                    state: snap.state,
                    facingLeft: snap.facingLeft,
                    phase: snap.phase,
                    dragonMotion: snap.dragonMotion,
                    petMotion: snap.petMotion,
                    dragonExpressionMode: snap.dragonExpressionMode,
                    audioActive: snap.audioActive,
                    audioLevel: snap.audioLevel,
                    audioPulse: snap.audioPulse,
                    audioBeatCount: snap.audioBeatCount,
                    audioMood: snap.audioMood,
                    audioBass: snap.audioBass,
                    audioMid: snap.audioMid,
                    audioTreble: snap.audioTreble,
                    audioMelodyLift: snap.audioMelodyLift,
                    applyUnifiedGrainPass: needsLiveGrain
                )
            } else {
                drawPixelArt(in: ctx, bounds: drawRect, snap: snap)
            }
            return ctx.makeImage()
        }

        if perfStart > 0 {
            let ms = (CFAbsoluteTimeGetCurrent() - perfStart) * 1000.0
            DispatchQueue.main.async {
                DebugLog.recordPetFrame(ms: ms)
            }
        }
        return (image, renderScale)
    }

    private nonisolated static func drawPixelArt(in ctx: CGContext, bounds: CGRect, snap: RenderSnapshot) {
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none

        let grid = PixelPetSpriteComposer.grid(
            for: snap.theme,
            state: snap.state,
            frame: snap.frameIndex,
            phase: snap.phase,
            dragonMotion: (snap.theme == .zodiacDragon) ? snap.dragonMotion : nil,
            petMotion: (snap.theme == .zodiacDragon) ? nil : snap.petMotion
        )
        let rows = grid.count
        let cols = grid.first?.count ?? 16
        let pixelSize = floor(min(bounds.width / CGFloat(cols), bounds.height / CGFloat(rows)))
        guard pixelSize >= 1 else {
            ctx.restoreGState()
            return
        }

        let drawW = pixelSize * CGFloat(cols)
        let drawH = pixelSize * CGFloat(rows)
        let originX = floor((bounds.width - drawW) / 2)
        let baseOriginY = floor((bounds.height - drawH) / 2)

        let energy = snap.audioActive ? min(1.0, max(snap.audioPulse, snap.audioLevel * 0.72)) : 0.0
        let hopPx: CGFloat = snap.audioActive ? floor(CGFloat(energy) * min(10.0, pixelSize * (snap.theme == .zodiacDragon ? 2.2 : 2.4))) : 0
        let swayPx: CGFloat = snap.audioActive ? floor(CGFloat(sin(Double(snap.rhythmAnimTick) * 0.32) * energy * (snap.theme == .zodiacDragon ? 2.0 : 2.2))) : 0
        let scaleX: CGFloat = snap.audioActive ? (1.0 + CGFloat(snap.audioPulse * 0.06)) : 1.0
        let scaleY: CGFloat = snap.audioActive ? (1.0 - CGFloat(snap.audioPulse * 0.045) + CGFloat(snap.audioLevel * 0.03)) : 1.0
        let originY = max(2, baseOriginY - hopPx)

        let isAirborneState: Bool
        switch snap.state {
        case .dragging, .stageExit, .stageEntrance, .crossingScreen: isAirborneState = true
        default: isAirborneState = false
        }
        if snap.theme != .zodiacDragon && !isAirborneState {
            ctx.saveGState()
            ctx.setShouldAntialias(true)
            let shadowScale: CGFloat = max(0.74, 1.0 - CGFloat(energy) * 0.22)
            let sw = drawW * 0.56 * shadowScale
            let sx = originX + swayPx + (drawW - sw) * 0.5
            let shadowY = baseOriginY + pixelSize * 55.8
            let shadowRect = CGRect(x: sx, y: shadowY, width: sw, height: pixelSize * 2.6)
            ctx.setFillColor(CGColor(gray: 0.0, alpha: 0.18 * Double(shadowScale)))
            ctx.fillEllipse(in: shadowRect)
            ctx.restoreGState()
        }

        ctx.saveGState()
        if snap.audioActive {
            let anchorX = originX + swayPx + drawW * 0.5
            let anchorY = (snap.theme == .zodiacDragon) ? (originY + drawH * 0.5) : (originY + drawH)
            ctx.translateBy(x: anchorX, y: anchorY)
            ctx.scaleBy(x: scaleX, y: scaleY)
            ctx.translateBy(x: -anchorX + swayPx, y: -anchorY)
        }

        if let spriteImage = PixelPetSpriteComposer.makeCGImage(from: grid, theme: snap.theme, facingLeft: snap.facingLeft, flipVertically: true) {
            ctx.draw(spriteImage, in: CGRect(x: originX, y: originY, width: drawW, height: drawH))
        }
        ctx.restoreGState()

        if snap.audioActive && (snap.audioPulse > 0.14 || snap.audioLevel > 0.18) {
            drawPixelMusicNotes(ctx: ctx, bounds: bounds, originX: originX, originY: originY, drawW: drawW, energy: energy, snap: snap)
        }
        ctx.restoreGState()
    }

    private nonisolated static let singleNoteBitmap: [String] = [
        "..XX.",
        "..XXX",
        "..X.X",
        "..X..",
        "XXX..",
        "XXX.."
    ]

    private nonisolated static let doubleNoteBitmap: [String] = [
        "..XXXXX",
        "..X...X",
        "..X...X",
        "XXX.XXX",
        "XXX.XXX"
    ]

    private nonisolated static func drawPixelMusicNotes(ctx: CGContext, bounds: CGRect, originX: CGFloat, originY: CGFloat, drawW: CGFloat, energy: Double, snap: RenderSnapshot) {
        let notePx: CGFloat = 2
        let cycle = Double(snap.rhythmAnimTick % 24) / 24.0
        let floatY = CGFloat(cycle * 14.0)
        let alpha = CGFloat(min(1.0, max(0.35, (1.0 - cycle * 0.72) * (0.55 + energy * 0.55))))

        let isAlt = (snap.audioBeatCount % 2 == 0)
        let colorA = isAlt
            ? CGColor(srgbRed: 0.24, green: 0.90, blue: 1.00, alpha: alpha)
            : CGColor(srgbRed: 1.00, green: 0.80, blue: 0.24, alpha: alpha)
        let colorB = isAlt
            ? CGColor(srgbRed: 1.00, green: 0.42, blue: 0.68, alpha: alpha * 0.92)
            : CGColor(srgbRed: 0.36, green: 0.96, blue: 0.66, alpha: alpha * 0.92)

        let rightNoteX = floor(min(bounds.width - 16, originX + drawW - 10 + CGFloat(sin(cycle * .pi * 2) * 3.0)))
        let rightNoteY = floor(max(2, originY + 2 - floatY))
        drawNoteBitmap(Self.singleNoteBitmap, at: CGPoint(x: rightNoteX, y: rightNoteY), px: notePx, color: colorA, ctx: ctx)

        if snap.audioPulse > 0.34 || snap.audioLevel > 0.42 {
            let leftCycle = Double((snap.rhythmAnimTick + 12) % 24) / 24.0
            let leftX = floor(max(4, originX - 4 - CGFloat(cos(leftCycle * .pi * 2) * 3.0)))
            let leftY = floor(max(2, originY + 8 - CGFloat(leftCycle * 12.0)))
            drawNoteBitmap(Self.doubleNoteBitmap, at: CGPoint(x: leftX, y: leftY), px: notePx, color: colorB, ctx: ctx)
        }
    }

    private nonisolated static func drawNoteBitmap(_ bitmap: [String], at origin: CGPoint, px: CGFloat, color: CGColor, ctx: CGContext) {
        ctx.setFillColor(color)
        for (r, row) in bitmap.enumerated() {
            for (c, ch) in row.enumerated() where ch == "X" {
                ctx.fill(CGRect(x: origin.x + CGFloat(c) * px, y: origin.y + CGFloat(r) * px, width: px, height: px))
            }
        }
    }
}

#if DEBUG
/// Exercises the real canvas and its single-flight background renderer without starting
/// a pet panel, global input tracking, audio taps, AI quota services or settings writes.
@MainActor
final class PixelPetMotionFixture {
    private let canvas: PixelPetCanvasView
    var view: NSView { canvas }

    init(theme: PixelPetTheme, style: PetVisualStyle, size: CGSize) {
        canvas = PixelPetCanvasView(frame: CGRect(origin: .zero, size: size))
        canvas.theme = theme
        canvas.visualStyle = style
        canvas.dragonExpressionMode = .auto
        canvas.updateAudioRhythm(active: false, snapshot: .silent)
    }

    func step(_ index: Int, sleeping: Bool = false) {
        canvas.renderState(sleeping ? .sleeping : .walking, frameIndex: index,
                           facingLeft: false, phase: Double(index) * 0.08)
    }

    func step(_ index: Int, theme: PixelPetTheme, state: PixelPetState,
              posture: PetActionPosture = .roaming) {
        canvas.theme = theme
        canvas.renderState(state, frameIndex: index, facingLeft: false, phase: Double(index) * 0.08,
                           petMotion: .init(posture: posture, speed: 0.6))
    }

    func stop() { canvas.stopRendering() }

    func makeInkGlassFixture(frame: NSRect) -> NSView {
        InkStageGlassHost(frame: frame)
    }

    func releaseContext() {
        PixelPetCanvasView.releaseReusableContext()
    }
}
#endif
