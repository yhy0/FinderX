import AppKit
import CoreGraphics
import Foundation

// MARK: - Pixel Pet World Controller (Full-Screen Autonomous Multi-Pet Sandbox & Idle Screensaver)

#if !PET_WORLD_SCREENSAVER
@MainActor
final class PixelPetWorldController {
    static let shared = PixelPetWorldController()

    private var windows: [PixelPetWorldWindow] = []
    private var idleCheckTimer: Timer?
    private var localKeyMonitor: Any?
    private var localMouseMonitor: Any?
    private var isScreenHardLocked = false
    private var isShowing = false
    private var isAutoTriggeredMode = false
    private var openedAt: TimeInterval = 0
    private var initialMouseLocation: NSPoint = .zero
    private var lastAutoDismissedAt: TimeInterval = 0

    private init() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(handleScreenLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(handleScreenUnlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(self, selector: #selector(handleScreenLocked), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(handleScreenLocked), name: NSWorkspace.willSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(handleScreenUnlocked), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wnc.addObserver(self, selector: #selector(handleScreenUnlocked), name: NSWorkspace.didWakeNotification, object: nil)
    }

    func syncIdleWatcher() {
        let s = AppSettings.shared
        let shouldWatch = s.showPixelPet && s.pixelPetWorldAutoTrigger
        if shouldWatch {
            if idleCheckTimer == nil {
                let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.checkSystemIdleForAutoWorld()
                    }
                }
                timer.tolerance = 0.5
                idleCheckTimer = timer
            }
        } else {
            idleCheckTimer?.invalidate()
            idleCheckTimer = nil
        }
    }

    private func checkSystemIdleForAutoWorld() {
        let s = AppSettings.shared
        guard s.showPixelPet, s.pixelPetWorldAutoTrigger, !isShowing, !isScreenHardLocked else { return }
        let now = Date().timeIntervalSince1970
        // Cooldown after user just dismissed so it doesn't immediately pop back up
        guard now - lastAutoDismissedAt > 15.0 else { return }
        let thresholdSeconds = Double(max(1, s.pixelPetWorldIdleMinutes)) * 60.0
        let idle = Self.systemIdleSeconds()
        if idle >= thresholdSeconds {
            show(autoTriggered: true)
        }
    }

    private static func systemIdleSeconds() -> Double {
        let anyEvent = CGEventType(rawValue: UInt32.max)!
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent)
    }

    func show(autoTriggered: Bool = false) {
        if isShowing { return }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        isShowing = true
        isAutoTriggeredMode = autoTriggered
        openedAt = Date().timeIntervalSince1970
        initialMouseLocation = NSEvent.mouseLocation

        let primary = NSScreen.main ?? screens[0]
        for screen in screens {
            let isPrimary = (screen == primary)
            let themes: [PixelPetTheme] = isPrimary
                ? PixelPetTheme.allCases
                : Array(PixelPetTheme.allCases.shuffled().prefix(8))
            let win = PixelPetWorldWindow(
                screen: screen,
                themes: themes,
                isPrimary: isPrimary,
                autoTriggered: autoTriggered,
                onRequestClose: { [weak self] in
                    self?.dismiss()
                }
            )
            win.alphaValue = 0.0
            win.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                win.animator().alphaValue = 1.0
            }
            windows.append(win)
        }

        if !autoTriggered {
            windows.first?.makeKey()
        }
        installDismissMonitors()
        DebugLog.info("PetWorld", "Opened Pixel Pet World (auto=\(autoTriggered), screens=\(screens.count))")
    }

    func dismiss() {
        guard isShowing else { return }
        isShowing = false
        lastAutoDismissedAt = Date().timeIntervalSince1970
        removeDismissMonitors()
        let toClose = windows
        windows.removeAll()
        for win in toClose {
            win.stopWorld()
            win.orderOut(nil)
            win.close()
        }
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.isShowing else { return event }
            if self.isAutoTriggeredMode || event.keyCode == 53 /* ESC */ || event.keyCode == 49 /* Space */ {
                self.dismiss()
                return nil
            }
            return event
        }
        if isAutoTriggeredMode {
            localMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                let eventType = event.type
                Task { @MainActor [weak self] in
                    guard let self, self.isShowing else { return }
                    let now = Date().timeIntervalSince1970
                    guard now - self.openedAt >= 0.8 else { return }
                    if eventType == .mouseMoved {
                        let loc = NSEvent.mouseLocation
                        if hypot(loc.x - self.initialMouseLocation.x, loc.y - self.initialMouseLocation.y) > 32 {
                            self.dismiss()
                        }
                    } else {
                        self.dismiss()
                    }
                }
            }
        }
    }

    private func removeDismissMonitors() {
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
    }

    @objc private func handleScreenLocked() {
        isScreenHardLocked = true
        if isShowing {
            dismiss()
        }
    }

    @objc private func handleScreenUnlocked() {
        isScreenHardLocked = false
        lastAutoDismissedAt = Date().timeIntervalSince1970
    }

    /// Installs the bundled native macOS `.saver` module (`FinderXPetWorld.saver`) into `~/Library/Screen Savers/`
    /// and opens System Settings → Screen Saver so the user can select 「桌宠世界」 as their system screensaver.
    func installSystemScreenSaver() {
        let fm = FileManager.default
        let saverName = "FinderXPetWorld.saver"
        var sourceURL: URL? = Bundle.main.resourceURL?.appendingPathComponent(saverName)
        if sourceURL == nil || !fm.fileExists(atPath: sourceURL!.path) {
            let cwdCandidate = URL(fileURLWithPath: fm.currentDirectoryPath)
                .appendingPathComponent("Finder X.app/Contents/Resources/\(saverName)")
            if fm.fileExists(atPath: cwdCandidate.path) {
                sourceURL = cwdCandidate
            }
        }

        guard let src = sourceURL, fm.fileExists(atPath: src.path) else {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L("未找到系统屏保模块", "Screen Saver Module Not Found")
            alert.informativeText = L(
                "请先运行 ./build_app.sh 构建 Finder X.app（会自动打包 FinderXPetWorld.saver），再点击安装为系统屏保。",
                "Please run ./build_app.sh to build Finder X.app (which bundles FinderXPetWorld.saver) before installing."
            )
            alert.runModal()
            return
        }

        let destDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Screen Savers", isDirectory: true)
        let destURL = destDir.appendingPathComponent(saverName)
        do {
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            try fm.copyItem(at: src, to: destURL)
            DebugLog.info("PetWorld", "Installed system screen saver at \(destURL.path)")
            if let settingsURL = URL(string: "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension") {
                NSWorkspace.shared.open(settingsURL)
            }
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L("已安装「桌宠世界」系统屏保", "Installed Pet World Screen Saver")
            alert.informativeText = L(
                "已安装到 ~/Library/Screen Savers/FinderXPetWorld.saver，并已为你打开“系统设置 → 屏幕保护程序”，下滑选择「Finder X 桌宠世界」即可生效。",
                "Installed to ~/Library/Screen Savers/FinderXPetWorld.saver and opened System Settings → Screen Saver. Select 'Finder X 桌宠世界' to activate."
            )
            alert.runModal()
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("安装系统屏保失败", "Failed to Install Screen Saver")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

// MARK: - Full-Screen Borderless World Window

@MainActor
private final class PixelPetWorldWindow: NSWindow {
    private let worldView: PixelPetWorldCanvasView

    init(
        screen: NSScreen,
        themes: [PixelPetTheme],
        isPrimary: Bool,
        autoTriggered: Bool,
        onRequestClose: @escaping () -> Void
    ) {
        self.worldView = PixelPetWorldCanvasView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            themes: themes,
            isPrimary: isPrimary,
            autoTriggered: autoTriggered,
            onRequestClose: onRequestClose
        )
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = true
        backgroundColor = NSColor(calibratedRed: 0.020, green: 0.028, blue: 0.095, alpha: 1.0)
        hasShadow = false
        ignoresMouseEvents = false
        isReleasedWhenClosed = false
        contentView = worldView
        worldView.startWorld()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func stopWorld() {
        worldView.stopWorld()
    }
}
#endif

// MARK: - Autonomous Multi-Pet Simulation & Cosmic 28-Mansion Starfield Renderer

@MainActor
final class PixelPetWorldCanvasView: NSView {
    private enum ActorActivity {
        case roaming(target: CGPoint, pauseUntil: TimeInterval, celestialGlide: Bool)
        case showcasing(until: TimeInterval)
        case playing(partnerID: Int, until: TimeInterval, orbitSign: Double)
        case befriending(partnerID: Int, until: TimeInterval)
        case dueling(opponentID: Int, until: TimeInterval, nextClashAt: TimeInterval, isWinner: Bool)
        case victory(until: TimeInterval)
        case dizzy(until: TimeInterval)
        case resting(until: TimeInterval)
    }

    private struct WorldPetActor {
        let id: Int
        let theme: PixelPetTheme
        var pos: CGPoint
        var vx: CGFloat = 0
        var vy: CGFloat = 0
        var facingLeft: Bool = false
        var hopOffset: CGFloat = 0
        var hp: Int = 100
        var maxHP: Int = 100
        var animFrame: Int = 0
        var animPhase: Double = 0
        var dragonMotion = DragonMotionState()
        var petMotion = PetMotionState()
        var postureIndex: Int = 0
        var activity: ActorActivity
        var bubbleText: String?
        var bubbleUntil: TimeInterval = 0
        var cooldownUntil: TimeInterval = 0
        var friends: Set<Int> = []
    }

    private enum ParticleKind {
        case heart
        case spark
        case star
        case text(String, NSColor)
    }

    private struct WorldParticle {
        var pos: CGPoint
        var vx: CGFloat
        var vy: CGFloat
        var life: Double
        var maxLife: Double
        var kind: ParticleKind
    }

    private struct StarDot {
        let xFrac: CGFloat
        let yFrac: CGFloat
        let size: CGFloat
        let phase: Double
        let speed: Double
        let tint: NSColor
        let isCross: Bool
    }

    private struct NebulaPuff {
        let xFrac: CGFloat
        let yFrac: CGFloat
        let rxFrac: CGFloat
        let ryFrac: CGFloat
        let color: NSColor
        let phase: Double
    }

    private struct ShootingStar {
        var x: CGFloat
        var y: CGFloat
        var vx: CGFloat
        var vy: CGFloat
        var life: Double
        var maxLife: Double
    }

    private struct FireflyMote {
        var xFrac: CGFloat
        var yFrac: CGFloat
        var vx: CGFloat
        var vy: CGFloat
        let radius: CGFloat
        let phase: Double
        let tint: NSColor
    }

    private struct BaguaRipple {
        let center: CGPoint
        var radius: CGFloat
        let maxRadius: CGFloat
        var life: Double
        let maxLife: Double
        let color: NSColor
        let trigram: BaguaTrigram
    }

    private struct ActorSpriteCacheKey: Hashable {
        let theme: PixelPetTheme
        let facingLeft: Bool
        let stateRaw: Int
        let postureTag: String
        let phaseBucket: Int
        let lookBack: Bool
        let pitchBucket: Int
    }

    private static let dragonShowcasePostures: [DragonPosture] = [
        .glidingPearl,
        .ascendingSlow,
        .cloudVeiled,
        .cloudPeek,
        .coiled,
        .emergingWaves,
        .walkingStride
    ]

    private let themes: [PixelPetTheme]
    private let isPrimary: Bool
    private let autoTriggered: Bool
    private let isScreenSaverMode: Bool
    private let isPreview: Bool
    private let onRequestClose: () -> Void

    private var actors: [WorldPetActor] = []
    private var particles: [WorldParticle] = []
    private var stars: [StarDot] = []
    private var nebulae: [NebulaPuff] = []
    private var shootingStars: [ShootingStar] = []
    private var fireflies: [FireflyMote] = []
    private var baguaRipples: [BaguaRipple] = []
    private var timer: Timer?
    private var tickCount: Int = 0
    private var lastTickTimestamp: TimeInterval = 0
    private var worldTime: Double = 0
    private var lastEncounterCheckTime: Double = 0
    private var lastShootingStarTime: Double = 0
    private var friendshipEventsCount: Int = 0
    private var duelEventsCount: Int = 0
    private var playEventsCount: Int = 0
    private var exitButtonRect: CGRect = .zero
    private var cachedBackdropImage: CGImage?
    private var cachedBackdropSize: CGSize = .zero
    private var isGeneratingBackdrop: Bool = false
    private var actorSpriteCache: [ActorSpriteCacheKey: CGImage] = [:]
    private var cachedMansionNormalLabels: [PixelPetTheme: (NSAttributedString, CGSize)] = [:]
    private var cachedMansionResonantLabels: [PixelPetTheme: (NSAttributedString, CGSize)] = [:]
    private var cachedBaguaNormalLabels: [BaguaTrigram: (NSAttributedString, CGSize)] = [:]
    private var cachedBaguaActiveLabels: [BaguaTrigram: (NSAttributedString, CGSize)] = [:]
    private var cachedHUDKey: (Int, Int, Int, Int)?
    private var cachedHUDTitle: (NSAttributedString, CGSize)?
    private var cachedHUDHint: (NSAttributedString, CGSize)?
    private var cachedHUDExit: (NSAttributedString, CGSize)?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    init(
        frame: NSRect,
        themes: [PixelPetTheme],
        isPrimary: Bool,
        autoTriggered: Bool,
        isScreenSaverMode: Bool = false,
        isPreview: Bool = false,
        onRequestClose: @escaping () -> Void
    ) {
        self.themes = themes
        self.isPrimary = isPrimary
        self.autoTriggered = autoTriggered
        self.isScreenSaverMode = isScreenSaverMode
        self.isPreview = isPreview
        self.onRequestClose = onRequestClose
        super.init(frame: frame)
        setupSceneryAndActors()
    }

    required init?(coder: NSCoder) { nil }

    func startWorld() {
        guard timer == nil else { return }
        pregenerateBackdropIfNeeded(width: bounds.width, height: bounds.height)
        lastTickTimestamp = CACurrentMediaTime()
        // ~36 Hz fluid dt-normalized animation cadence using direct @objc selector
        let t = Timer.scheduledTimer(timeInterval: 0.028, target: self, selector: #selector(handleWorldTimerTick), userInfo: nil, repeats: true)
        t.tolerance = 0.006
        timer = t
    }

    @objc private func handleWorldTimerTick() {
        stepWorld()
    }

    func stopWorld() {
        timer?.invalidate()
        timer = nil
        cachedBackdropImage = nil
        cachedBackdropSize = .zero
        isGeneratingBackdrop = false
        actorSpriteCache.removeAll(keepingCapacity: false)
        particles.removeAll(keepingCapacity: false)
        shootingStars.removeAll(keepingCapacity: false)
        baguaRipples.removeAll(keepingCapacity: false)
        cachedMansionNormalLabels.removeAll(keepingCapacity: false)
        cachedMansionResonantLabels.removeAll(keepingCapacity: false)
        cachedBaguaNormalLabels.removeAll(keepingCapacity: false)
        cachedBaguaActiveLabels.removeAll(keepingCapacity: false)
        cachedHUDKey = nil
        cachedHUDTitle = nil
        cachedHUDHint = nil
        cachedHUDExit = nil
    }

    private func setupSceneryAndActors() {
        let w = max(bounds.width, 800)
        let h = max(bounds.height, 600)

        let starTints: [NSColor] = [
            NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.00, alpha: 1.0),
            NSColor(calibratedRed: 0.78, green: 0.88, blue: 1.00, alpha: 1.0),
            NSColor(calibratedRed: 1.00, green: 0.91, blue: 0.72, alpha: 1.0),
            NSColor(calibratedRed: 0.86, green: 0.78, blue: 1.00, alpha: 1.0),
            NSColor(calibratedRed: 0.70, green: 0.96, blue: 0.98, alpha: 1.0)
        ]

        stars = (0..<148).map { i in
            let isBright = (i % 13 == 0)
            return StarDot(
                xFrac: CGFloat.random(in: 0.01...0.99),
                yFrac: CGFloat.random(in: 0.02...0.98),
                size: isBright ? 3.0 : (i % 3 == 0 ? 2.0 : 1.5),
                phase: Double.random(in: 0...(Double.pi * 2)),
                speed: Double.random(in: 0.04...0.11),
                tint: starTints[i % starTints.count],
                isCross: isBright
            )
        }

        // Translucent Milky Way & cosmic nebula clouds curving diagonally across the universe
        nebulae = [
            NebulaPuff(xFrac: 0.22, yFrac: 0.26, rxFrac: 0.28, ryFrac: 0.16, color: NSColor(calibratedRed: 0.24, green: 0.16, blue: 0.56, alpha: 0.16), phase: 0.2),
            NebulaPuff(xFrac: 0.50, yFrac: 0.46, rxFrac: 0.34, ryFrac: 0.20, color: NSColor(calibratedRed: 0.12, green: 0.26, blue: 0.58, alpha: 0.17), phase: 1.5),
            NebulaPuff(xFrac: 0.78, yFrac: 0.68, rxFrac: 0.30, ryFrac: 0.18, color: NSColor(calibratedRed: 0.32, green: 0.16, blue: 0.50, alpha: 0.15), phase: 2.8),
            NebulaPuff(xFrac: 0.68, yFrac: 0.22, rxFrac: 0.24, ryFrac: 0.15, color: NSColor(calibratedRed: 0.10, green: 0.38, blue: 0.48, alpha: 0.13), phase: 4.1),
            NebulaPuff(xFrac: 0.28, yFrac: 0.74, rxFrac: 0.26, ryFrac: 0.16, color: NSColor(calibratedRed: 0.18, green: 0.22, blue: 0.52, alpha: 0.14), phase: 5.0)
        ]

        // Luminous drifting stardust fireflies (星尘流萤)
        let fireflyTints: [NSColor] = [
            NSColor(calibratedRed: 1.00, green: 0.88, blue: 0.50, alpha: 1.0),
            NSColor(calibratedRed: 0.46, green: 0.92, blue: 0.96, alpha: 1.0),
            NSColor(calibratedRed: 0.78, green: 0.68, blue: 1.00, alpha: 1.0),
            NSColor(calibratedRed: 1.00, green: 0.70, blue: 0.76, alpha: 1.0)
        ]
        fireflies = (0..<26).map { i in
            FireflyMote(
                xFrac: CGFloat.random(in: 0.02...0.98),
                yFrac: CGFloat.random(in: 0.05...0.95),
                vx: CGFloat.random(in: -0.008...0.008),
                vy: CGFloat.random(in: -0.006...0.006),
                radius: CGFloat.random(in: 1.6...3.0),
                phase: Double.random(in: 0...(Double.pi * 2.0)),
                tint: fireflyTints[i % fireflyTints.count]
            )
        }

        let now = Date().timeIntervalSince1970
        let cx = w * 0.5
        let cy = h * 0.52
        let ringRx = min(w * 0.36, 460)
        let ringRy = min(h * 0.34, 300)

        actors = themes.enumerated().map { idx, theme in
            // Place each zodiac near its corresponding 12-branch celestial sector initially
            let sectorAngle = (Double(idx) / Double(max(1, themes.count))) * (.pi * 2.0) - .pi * 0.5
            let jitterX = CGFloat.random(in: -44...44)
            let jitterY = CGFloat.random(in: -36...36)
            let px = min(max(cx + CGFloat(cos(sectorAngle)) * ringRx + jitterX, 90), w - 90)
            let py = min(max(cy + CGFloat(sin(sectorAngle)) * ringRy + jitterY, 120), h - 84)
            let target = randomTarget(for: theme, in: CGSize(width: w, height: h))
            let startCelestial = (theme != .zodiacDragon) && (idx % 4 == 0)

            var actor = WorldPetActor(
                id: idx,
                theme: theme,
                pos: CGPoint(x: px, y: py),
                facingLeft: Bool.random(),
                animPhase: Double.random(in: 0...6.28),
                dragonMotion: DragonMotionState(
                    pitch: -0.15,
                    speed: 0.7,
                    posture: Self.dragonShowcasePostures[idx % Self.dragonShowcasePostures.count],
                    bodyScale: 1.0,
                    lookBack: false,
                    cloudVeil: 0.45
                ),
                petMotion: PetMotionState(
                    posture: startCelestial ? .signatureD : .roaming,
                    speed: 0.7,
                    breathScale: 1.0
                ),
                postureIndex: idx % PetActionPosture.showcasePostures.count,
                activity: .roaming(target: target, pauseUntil: now + Double.random(in: 0...1.2), celestialGlide: startCelestial)
            )
            actor.cooldownUntil = now + Double.random(in: 2.0...5.0)
            return actor
        }
    }

    private func randomTarget(for theme: PixelPetTheme, in size: CGSize) -> CGPoint {
        let w = max(size.width, 600)
        let h = max(size.height, 500)
        let marginX: CGFloat = (theme == .zodiacDragon) ? 120 : 88
        let topY: CGFloat = (isPrimary && !isScreenSaverMode && !isPreview) ? 118 : 88
        let bottomY: CGFloat = h - 74
        return CGPoint(
            x: CGFloat.random(in: marginX...max(marginX + 20, w - marginX)),
            y: CGFloat.random(in: topY...max(topY + 40, bottomY))
        )
    }

    // MARK: - Simulation Step (20 Hz)

    func stepWorld() {
        tickCount &+= 1
        let nowMedia = CACurrentMediaTime()
        let rawDt = lastTickTimestamp > 0 ? (nowMedia - lastTickTimestamp) : 0.028
        lastTickTimestamp = nowMedia
        let dt = min(0.06, max(0.008, rawDt))
        let stepFactor = dt / 0.08
        worldTime += dt

        let now = Date().timeIntervalSince1970
        let size = bounds.size
        guard size.width > 100, size.height > 100 else { return }

        // Periodically spawn a delicate shooting star across the cosmic backdrop (~every 4.2s)
        if worldTime - lastShootingStarTime >= 4.2 {
            lastShootingStarTime = worldTime
            if shootingStars.count < 2 && Double.random(in: 0..<1) < 0.70 {
                let startX = CGFloat.random(in: (size.width * 0.15)...(size.width * 0.92))
                let startY = CGFloat.random(in: (size.height * 0.04)...(size.height * 0.36))
                let speed = CGFloat.random(in: 10...15)
                let angle = CGFloat.random(in: 2.25...2.65)
                shootingStars.append(ShootingStar(
                    x: startX,
                    y: startY,
                    vx: cos(angle) * speed,
                    vy: sin(angle) * speed,
                    life: 1.0,
                    maxLife: 1.0
                ))
            }
        }
        for idx in shootingStars.indices.reversed() {
            shootingStars[idx].x += shootingStars[idx].vx * CGFloat(stepFactor)
            shootingStars[idx].y += shootingStars[idx].vy * CGFloat(stepFactor)
            shootingStars[idx].life -= 0.045 * stepFactor
            if shootingStars[idx].life <= 0 {
                shootingStars.remove(at: idx)
            }
        }

        // Drift stardust fireflies smoothly
        for idx in fireflies.indices {
            let wobbleX = CGFloat(sin(worldTime * 0.7 + fireflies[idx].phase) * 0.0035)
            let wobbleY = CGFloat(cos(worldTime * 0.55 + fireflies[idx].phase) * 0.0028)
            var nx = fireflies[idx].xFrac + (fireflies[idx].vx + wobbleX) * CGFloat(dt)
            var ny = fireflies[idx].yFrac + (fireflies[idx].vy + wobbleY) * CGFloat(dt)
            if nx < 0.01 { nx = 0.99 } else if nx > 0.99 { nx = 0.01 }
            if ny < 0.02 { ny = 0.98 } else if ny > 0.98 { ny = 0.02 }
            fireflies[idx].xFrac = nx
            fireflies[idx].yFrac = ny
        }

        // Expand & fade Bagua ripples
        for idx in baguaRipples.indices.reversed() {
            baguaRipples[idx].radius += (baguaRipples[idx].maxRadius - baguaRipples[idx].radius) * CGFloat(min(1.0, 0.085 * stepFactor)) + 1.2 * CGFloat(stepFactor)
            baguaRipples[idx].life -= 0.024 * stepFactor
            if baguaRipples[idx].life <= 0 {
                baguaRipples.remove(at: idx)
            }
        }

        // Pairwise social encounter matchmaking (~every 0.75s)
        if worldTime - lastEncounterCheckTime >= 0.75 {
            lastEncounterCheckTime = worldTime
            tryTriggerEncounter(now: now)
        }

        let animStepCount = max(0, Int(round(worldTime * 6.25)) - Int(round((worldTime - dt) * 6.25)))

        // Update each zodiac spirit actor (dt-normalized for fluid ~36 Hz motion)
        for i in actors.indices {
            if animStepCount > 0 {
                actors[i].animFrame &+= animStepCount
            }

            // Advance animPhase continuously for ALL 12 zodiacs so legs, tails, ears & clouds animate smoothly!
            let phaseStep: Double
            switch actors[i].activity {
            case .resting, .dizzy:
                phaseStep = 0.09
            case .dueling:
                phaseStep = 0.25
            case .playing, .victory:
                phaseStep = 0.22
            case .showcasing, .befriending:
                phaseStep = (actors[i].theme == .zodiacDragon) ? 0.14 : 0.19
            case .roaming(_, let pauseUntil, _):
                if now < pauseUntil {
                    phaseStep = 0.135
                } else {
                    phaseStep = (actors[i].theme == .zodiacDragon) ? 0.14 : 0.215
                }
            }
            actors[i].animPhase += phaseStep * stepFactor

            if now >= actors[i].bubbleUntil {
                actors[i].bubbleText = nil
            }
            actors[i].hopOffset *= CGFloat(pow(0.72, stepFactor))
            if abs(actors[i].hopOffset) < 0.3 { actors[i].hopOffset = 0 }

            switch actors[i].activity {
            case .roaming(let target, let pauseUntil, let celestialGlide):
                if now < pauseUntil {
                    let damp = CGFloat(pow(0.82, stepFactor))
                    actors[i].vx *= damp
                    actors[i].vy *= damp
                } else {
                    let dx = target.x - actors[i].pos.x
                    let dy = target.y - actors[i].pos.y
                    let dist = hypot(dx, dy)
                    if dist < 20 {
                        let roll = Double.random(in: 0..<1)
                        if roll < 0.12 {
                            // Peaceful cosmic slumber
                            actors[i].activity = .resting(until: now + Double.random(in: 3.5...5.8))
                            if actors[i].theme == .zodiacDragon {
                                actors[i].dragonMotion.posture = .sleepingWaves
                            }
                            actors[i].bubbleText = "Zzz"
                            actors[i].bubbleUntil = now + 3.0
                        } else if roll < 0.62 {
                            // Showcase one of this zodiac's rich standalone signature postures!
                            beginShowcase(for: i, now: now, showBubble: Double.random(in: 0..<1) < 0.55)
                        } else {
                            // Pick a new cosmic waypoint (with chance of celestial cloud/star gliding!)
                            let nextTarget = randomTarget(for: actors[i].theme, in: size)
                            let nextGlide = (actors[i].theme != .zodiacDragon) && (Double.random(in: 0..<1) < 0.30)
                            if actors[i].theme == .zodiacDragon {
                                actors[i].dragonMotion.posture = [.glidingPearl, .ascendingSlow, .cloudVeiled, .walkingStride].randomElement()!
                                actors[i].dragonMotion.lookBack = false
                            } else {
                                actors[i].petMotion.posture = nextGlide ? .signatureD : .roaming
                            }
                            actors[i].activity = .roaming(target: nextTarget, pauseUntil: now + Double.random(in: 0.4...1.6), celestialGlide: nextGlide)
                        }
                    } else {
                        let baseSpeed: CGFloat = (actors[i].theme == .zodiacDragon) ? 2.45 : (celestialGlide ? 2.15 : 1.85)
                        let tx = (dx / dist) * baseSpeed
                        let ty = (dy / dist) * baseSpeed
                        let velLerp = CGFloat(min(1.0, 0.15 * stepFactor))
                        actors[i].vx += (tx - actors[i].vx) * velLerp
                        actors[i].vy += (ty - actors[i].vy) * velLerp
                        actors[i].pos.x += actors[i].vx * CGFloat(stepFactor)
                        actors[i].pos.y += actors[i].vy * CGFloat(stepFactor)
                        if actors[i].vx < -0.2 { actors[i].facingLeft = true }
                        else if actors[i].vx > 0.2 { actors[i].facingLeft = false }

                        if actors[i].theme == .zodiacDragon {
                            // Align Celestial Dragon pitch & flight posture dynamically to its 2D trajectory
                            let signedVx = actors[i].facingLeft ? -actors[i].vx : actors[i].vx
                            let rawPitch = atan2(Double(actors[i].vy), max(0.35, Double(abs(signedVx))))
                            actors[i].dragonMotion.pitch += (max(-0.85, min(0.75, rawPitch)) - actors[i].dragonMotion.pitch) * min(1.0, 0.16 * stepFactor)
                            actors[i].dragonMotion.speed = min(1.0, Double(hypot(actors[i].vx, actors[i].vy)) / 2.5)
                            if rawPitch < -0.45 {
                                actors[i].dragonMotion.posture = .ascendingSwift
                            } else if rawPitch < -0.16 {
                                actors[i].dragonMotion.posture = .ascendingSlow
                            } else if rawPitch > 0.28 {
                                actors[i].dragonMotion.posture = .descending
                            } else if actors[i].dragonMotion.posture != .cloudVeiled && actors[i].dragonMotion.posture != .walkingStride {
                                actors[i].dragonMotion.posture = .glidingPearl
                            }
                        } else {
                            actors[i].petMotion.posture = celestialGlide ? .signatureD : .roaming
                            actors[i].petMotion.speed = min(1.0, Double(hypot(actors[i].vx, actors[i].vy)) / 2.0)
                        }
                    }
                }

            case .showcasing(let until):
                let damp = CGFloat(pow(0.80, stepFactor))
                actors[i].vx *= damp
                actors[i].vy *= damp
                if tickCount % 44 == 0 && (actors[i].petMotion.posture == .signatureE || actors[i].petMotion.posture == .signatureD) {
                    spawnParticle(
                        at: CGPoint(x: actors[i].pos.x + CGFloat.random(in: -22...22), y: actors[i].pos.y - CGFloat.random(in: 24...56)),
                        kind: .star
                    )
                }
                if now >= until {
                    let nextTarget = randomTarget(for: actors[i].theme, in: size)
                    let nextGlide = (actors[i].theme != .zodiacDragon) && (Double.random(in: 0..<1) < 0.28)
                    if actors[i].theme == .zodiacDragon {
                        actors[i].dragonMotion.posture = .glidingPearl
                        actors[i].dragonMotion.lookBack = false
                    } else {
                        actors[i].petMotion.posture = nextGlide ? .signatureD : .roaming
                    }
                    actors[i].activity = .roaming(target: nextTarget, pauseUntil: now + 0.3, celestialGlide: nextGlide)
                }

            case .playing(let partnerID, let until, let orbitSign):
                if now >= until {
                    actors[i].activity = .roaming(target: randomTarget(for: actors[i].theme, in: size), pauseUntil: now + 0.5, celestialGlide: false)
                    actors[i].cooldownUntil = now + Double.random(in: 4.5...8.0)
                } else if let pIdx = actors.firstIndex(where: { $0.id == partnerID }) {
                    let partner = actors[pIdx]
                    let angle = worldTime * 1.62 * orbitSign
                    let desiredX = partner.pos.x + CGFloat(cos(angle) * 64.0)
                    let desiredY = partner.pos.y + CGFloat(sin(angle) * 26.0)
                    let posLerp = CGFloat(min(1.0, 0.10 * stepFactor))
                    actors[i].pos.x += (desiredX - actors[i].pos.x) * posLerp
                    actors[i].pos.y += (desiredY - actors[i].pos.y) * posLerp
                    actors[i].facingLeft = (partner.pos.x < actors[i].pos.x)
                    if actors[i].theme == .zodiacDragon {
                        actors[i].dragonMotion.posture = .glidingPearl
                    } else {
                        actors[i].petMotion.posture = .signatureD
                    }
                    if tickCount % 25 == 0 {
                        actors[i].hopOffset = 10
                        spawnParticle(at: CGPoint(x: actors[i].pos.x, y: actors[i].pos.y - 44), kind: .star)
                    }
                }

            case .befriending(let partnerID, let until):
                if now >= until {
                    actors[i].friends.insert(partnerID)
                    actors[i].activity = .roaming(target: randomTarget(for: actors[i].theme, in: size), pauseUntil: now + 0.6, celestialGlide: false)
                    actors[i].cooldownUntil = now + Double.random(in: 5.0...9.0)
                } else if let pIdx = actors.firstIndex(where: { $0.id == partnerID }) {
                    let partner = actors[pIdx]
                    actors[i].facingLeft = (partner.pos.x < actors[i].pos.x)
                    if actors[i].theme == .zodiacDragon {
                        actors[i].dragonMotion.posture = .cloudPeek
                    } else {
                        actors[i].petMotion.posture = .signatureE
                    }
                    if tickCount % 10 == 0 {
                        actors[i].hopOffset = 7
                        spawnParticle(
                            at: CGPoint(x: (actors[i].pos.x + partner.pos.x) * 0.5 + CGFloat.random(in: -14...14),
                                        y: min(actors[i].pos.y, partner.pos.y) - 42),
                            kind: .heart
                        )
                    }
                }

            case .dueling(let opponentID, let until, let nextClashAt, let isWinner):
                if now >= until {
                    actors[i].hp = 100
                    if isWinner {
                        actors[i].activity = .victory(until: now + 2.5)
                        if actors[i].theme == .zodiacDragon {
                            actors[i].dragonMotion.posture = .ascendingSwift
                        } else {
                            actors[i].petMotion.posture = .signatureE
                        }
                        actors[i].bubbleText = L("胜出！★", "Victory! ★")
                        actors[i].bubbleUntil = now + 2.3
                        actors[i].hopOffset = 14
                        spawnParticle(at: CGPoint(x: actors[i].pos.x, y: actors[i].pos.y - 50), kind: .star)
                    } else {
                        actors[i].activity = .dizzy(until: now + 2.4)
                        actors[i].bubbleText = L("服了服了~", "GG~")
                        actors[i].bubbleUntil = now + 2.2
                    }
                    actors[i].cooldownUntil = now + Double.random(in: 6.0...10.0)
                } else if let oIdx = actors.firstIndex(where: { $0.id == opponentID }) {
                    let opp = actors[oIdx]
                    actors[i].facingLeft = (opp.pos.x < actors[i].pos.x)
                    let dir: CGFloat = (opp.pos.x >= actors[i].pos.x) ? 1 : -1

                    if actors[i].theme == .zodiacDragon {
                        actors[i].dragonMotion.posture = .emergingWaves
                    }

                    if now >= nextClashAt {
                        actors[i].pos.x += dir * 16
                        actors[i].hopOffset = 11
                        let dmg = Int.random(in: 12...24)
                        let isCrit = dmg >= 21
                        let minRemaining = isWinner ? 28 : 6
                        actors[oIdx].hp = max(minRemaining, actors[oIdx].hp - dmg)
                        let mid = CGPoint(x: (actors[i].pos.x + opp.pos.x) * 0.5, y: (actors[i].pos.y + opp.pos.y) * 0.5 - 28)
                        for _ in 0..<4 {
                            spawnParticle(at: mid, kind: .spark)
                        }
                        spawnParticle(
                            at: CGPoint(x: opp.pos.x, y: opp.pos.y - 50),
                            kind: .text(isCrit ? "-\(dmg)!" : "-\(dmg)", isCrit ? .systemYellow : .systemPink)
                        )
                        actors[i].activity = .dueling(
                            opponentID: opponentID,
                            until: until,
                            nextClashAt: now + Double.random(in: 0.65...1.05),
                            isWinner: isWinner
                        )
                    } else {
                        let desiredDist: CGFloat = 82
                        let curDist = abs(opp.pos.x - actors[i].pos.x)
                        if curDist < desiredDist - 8 {
                            actors[i].pos.x -= dir * 2.2 * CGFloat(stepFactor)
                        } else if curDist > desiredDist + 14 {
                            actors[i].pos.x += dir * 2.0 * CGFloat(stepFactor)
                        }
                    }
                }

            case .victory(let until):
                if tickCount % 20 == 0 {
                    actors[i].hopOffset = 10
                    spawnParticle(at: CGPoint(x: actors[i].pos.x + CGFloat.random(in: -14...14), y: actors[i].pos.y - 46), kind: .star)
                }
                if now >= until {
                    actors[i].activity = .roaming(target: randomTarget(for: actors[i].theme, in: size), pauseUntil: now + 0.4, celestialGlide: false)
                }

            case .dizzy(let until):
                if now >= until {
                    actors[i].activity = .roaming(target: randomTarget(for: actors[i].theme, in: size), pauseUntil: now + 0.6, celestialGlide: false)
                }

            case .resting(let until):
                if now >= until {
                    if actors[i].theme == .zodiacDragon {
                        actors[i].dragonMotion.posture = .glidingPearl
                    }
                    actors[i].activity = .roaming(target: randomTarget(for: actors[i].theme, in: size), pauseUntil: now + 0.3, celestialGlide: false)
                }
            }

            // Keep inside cosmic viewport
            actors[i].pos.x = min(max(actors[i].pos.x, 64), size.width - 64)
            actors[i].pos.y = min(max(actors[i].pos.y, 92), size.height - 54)
        }

        // Update particles
        for idx in particles.indices.reversed() {
            particles[idx].pos.x += particles[idx].vx * CGFloat(stepFactor)
            particles[idx].pos.y += particles[idx].vy * CGFloat(stepFactor)
            particles[idx].life -= 0.05 * stepFactor
            if particles[idx].life <= 0 {
                particles.remove(at: idx)
            }
        }

        needsDisplay = true
    }

    private func beginShowcase(for index: Int, now: TimeInterval, showBubble: Bool) {
        let theme = actors[index].theme
        let dur = Double.random(in: 3.4...5.2)
        if theme == .zodiacDragon {
            let list = Self.dragonShowcasePostures
            let posture = list[actors[index].postureIndex % list.count]
            actors[index].postureIndex &+= 1
            actors[index].dragonMotion.posture = posture
            actors[index].dragonMotion.lookBack = (posture == .cloudPeek || posture == .coiled)
            actors[index].dragonMotion.pitch = (posture == .ascendingSlow) ? -0.35 : 0.0
            if showBubble {
                actors[index].bubbleText = posture.poeticBubble
                actors[index].bubbleUntil = now + 3.0
            }
        } else {
            let list = PetActionPosture.showcasePostures
            let posture = list[actors[index].postureIndex % list.count]
            actors[index].postureIndex &+= 1
            actors[index].petMotion.posture = posture
            actors[index].petMotion.speed = 0.0
            if showBubble {
                actors[index].bubbleText = posture.poeticBubble(for: theme)
                actors[index].bubbleUntil = now + 3.0
            }
        }
        actors[index].activity = .showcasing(until: now + dur)
    }

    private func tryTriggerEncounter(now: TimeInterval) {
        let freeIndices = actors.indices.filter { idx in
            guard now >= actors[idx].cooldownUntil else { return false }
            if case .roaming = actors[idx].activity { return true }
            return false
        }
        guard freeIndices.count >= 2 else { return }

        for i in 0..<freeIndices.count {
            let a = freeIndices[i]
            for j in (i + 1)..<freeIndices.count {
                let b = freeIndices[j]
                let dist = hypot(actors[a].pos.x - actors[b].pos.x, actors[a].pos.y - actors[b].pos.y)
                if dist < 138 {
                    startEncounter(a: a, b: b, now: now)
                    return
                }
            }
        }
    }

    private static func zodiacHarmony(between a: PixelPetTheme, and b: PixelPetTheme) -> (label: String, color: NSColor, isSixHarmony: Bool)? {
        guard a != b else { return nil }
        let pair: Set<PixelPetTheme> = [a, b]
        let sixHarmonies: [(Set<PixelPetTheme>, String)] = [
            ([.zodiacRat, .zodiacOx], L("子丑六合", "Rat·Ox Harmony")),
            ([.zodiacTiger, .zodiacPig], L("寅亥六合", "Tiger·Pig Harmony")),
            ([.zodiacRabbit, .zodiacDog], L("卯戌六合", "Rabbit·Dog Harmony")),
            ([.zodiacDragon, .zodiacRooster], L("辰酉六合", "Dragon·Rooster Harmony")),
            ([.zodiacSnake, .zodiacMonkey], L("巳申六合", "Snake·Monkey Harmony")),
            ([.zodiacHorse, .zodiacGoat], L("午未六合", "Horse·Goat Harmony"))
        ]
        for (set, label) in sixHarmonies where pair == set {
            return (label, NSColor(calibratedRed: 1.0, green: 0.85, blue: 0.40, alpha: 1.0), true)
        }
        let threeHarmonies: [(Set<PixelPetTheme>, String, NSColor)] = [
            ([.zodiacMonkey, .zodiacRat, .zodiacDragon], L("申子辰 · 三合水局", "Water Trine"), NSColor(calibratedRed: 0.36, green: 0.86, blue: 1.0, alpha: 1.0)),
            ([.zodiacTiger, .zodiacHorse, .zodiacDog], L("寅午戌 · 三合火局", "Fire Trine"), NSColor(calibratedRed: 1.0, green: 0.56, blue: 0.34, alpha: 1.0)),
            ([.zodiacSnake, .zodiacRooster, .zodiacOx], L("巳酉丑 · 三合金局", "Metal Trine"), NSColor(calibratedRed: 0.98, green: 0.94, blue: 0.72, alpha: 1.0)),
            ([.zodiacPig, .zodiacRabbit, .zodiacGoat], L("亥卯未 · 三合木局", "Wood Trine"), NSColor(calibratedRed: 0.42, green: 0.92, blue: 0.68, alpha: 1.0))
        ]
        for (set, label, color) in threeHarmonies where set.contains(a) && set.contains(b) {
            return (label, color, false)
        }
        return nil
    }

    private func startEncounter(a: Int, b: Int, now: TimeInterval) {
        let roll = Double.random(in: 0..<1)
        let idA = actors[a].id
        let idB = actors[b].id
        let harmony = Self.zodiacHarmony(between: actors[a].theme, and: actors[b].theme)

        let midY = (actors[a].pos.y + actors[b].pos.y) * 0.5
        actors[a].pos.y = midY
        actors[b].pos.y = midY

        if let harmony, roll < 0.76 {
            // 三合 / 六合星宿合鸣 (Celestial Zodiac Harmony Resonance!)
            let dur = 4.2
            actors[a].activity = .befriending(partnerID: idB, until: now + dur)
            actors[b].activity = .befriending(partnerID: idA, until: now + dur)
            actors[a].bubbleText = "✦ \(harmony.label)"
            actors[a].bubbleUntil = now + 3.4
            actors[b].bubbleText = harmony.isSixHarmony
                ? L("六合星辉相映 ♥", "Six-Harmony Glow ♥")
                : L("三合星阵共鸣 ★", "Trine Resonance ★")
            actors[b].bubbleUntil = now + 3.4
            let midPt = CGPoint(x: (actors[a].pos.x + actors[b].pos.x) * 0.5, y: midY - 40)
            for _ in 0..<4 {
                spawnParticle(at: midPt, kind: .star)
            }
            baguaRipples.append(BaguaRipple(
                center: CGPoint(x: midPt.x, y: midY - 22),
                radius: 18,
                maxRadius: 120,
                life: 1.0,
                maxLife: 1.0,
                color: harmony.color,
                trigram: actors[a].theme.baguaTrigram
            ))
            friendshipEventsCount += 1
        } else if roll < 0.35 {
            // 星宿结缘 (Make Friends!)
            let dur = 3.4
            actors[a].activity = .befriending(partnerID: idB, until: now + dur)
            actors[b].activity = .befriending(partnerID: idA, until: now + dur)
            let greetings = [
                (L("同游星海！", "Roam the stars!"), L("星缘相映 ♥", "Starbound ♥")),
                (L("交个朋友！", "Be friends!"), L("好呀 ♥", "Sure! ♥")),
                (L("一起观星 ~", "Stargaze together ~"), L("好朋友 +1 ♥", "Friend +1 ♥"))
            ]
            let pair = greetings.randomElement()!
            actors[a].bubbleText = pair.0
            actors[a].bubbleUntil = now + 2.8
            actors[b].bubbleText = pair.1
            actors[b].bubbleUntil = now + 2.8
            friendshipEventsCount += 1
        } else if roll < 0.70 {
            // 踏星逐月 (Play!)
            let dur = 4.2
            actors[a].activity = .playing(partnerID: idB, until: now + dur, orbitSign: 1)
            actors[b].activity = .playing(partnerID: idA, until: now + dur, orbitSign: -1)
            let playLines = [
                (L("御星同游！", "Fly together!"), L("追不到我 ~", "Catch me ~")),
                (L("星河转圈圈 ~", "Starlight spin ~"), L("哈哈哈哈", "Haha!"))
            ]
            let pair = playLines.randomElement()!
            actors[a].bubbleText = pair.0
            actors[a].bubbleUntil = now + 2.8
            actors[b].bubbleText = pair.1
            actors[b].bubbleUntil = now + 2.8
            playEventsCount += 1
        } else {
            // 星宿切磋 (Playful RPG Duel!)
            let dur = 4.4
            let aWins = Bool.random()
            actors[a].hp = 100
            actors[b].hp = 100
            actors[a].activity = .dueling(opponentID: idB, until: now + dur, nextClashAt: now + 0.45, isWinner: aWins)
            actors[b].activity = .dueling(opponentID: idA, until: now + dur, nextClashAt: now + 0.78, isWinner: !aWins)
            let duelLines = [
                (L("星宿切磋！⚔", "Star duel! ⚔"), L("放马过来！", "Bring it on!")),
                (L("看我神通！", "Special move!"), L("接招！", "Take this!")),
                (L("谁主星穹？", "Star champion?"), L("当然是我！", "It's me!"))
            ]
            let pair = duelLines.randomElement()!
            actors[a].bubbleText = pair.0
            actors[a].bubbleUntil = now + 2.2
            actors[b].bubbleText = pair.1
            actors[b].bubbleUntil = now + 2.2
            duelEventsCount += 1
        }
    }

    private func spawnParticle(at pos: CGPoint, kind: ParticleKind) {
        let vx: CGFloat
        let vy: CGFloat
        switch kind {
        case .spark:
            vx = CGFloat.random(in: -2.4...2.4)
            vy = CGFloat.random(in: -2.8...(-0.6))
        case .text:
            vx = CGFloat.random(in: -0.4...0.4)
            vy = -1.3
        default:
            vx = CGFloat.random(in: -0.6...0.6)
            vy = -1.1
        }
        particles.append(WorldParticle(pos: pos, vx: vx, vy: vy, life: 1.0, maxLife: 1.0, kind: kind))
    }

    // MARK: - Mouse Click Interaction

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if autoTriggered || exitButtonRect.contains(pt) {
            onRequestClose()
            return
        }
        // In manual mode, clicking a zodiac spirit makes it cycle to its next signature posture!
        let now = Date().timeIntervalSince1970
        if let idx = actors.firstIndex(where: { hypot($0.pos.x - pt.x, $0.pos.y - pt.y) < 52 }) {
            actors[idx].hopOffset = 14
            beginShowcase(for: idx, now: now, showBubble: true)
            spawnParticle(at: CGPoint(x: actors[idx].pos.x, y: actors[idx].pos.y - 46), kind: .star)
            let trigram = actors[idx].theme.baguaTrigram
            baguaRipples.append(BaguaRipple(
                center: CGPoint(x: actors[idx].pos.x, y: actors[idx].pos.y - 26),
                radius: 14,
                maxRadius: 108,
                life: 1.0,
                maxLife: 1.0,
                color: trigram.tint,
                trigram: trigram
            ))
            needsDisplay = true
        }
    }

    // MARK: - Cosmic 28-Mansion Universe Renderer

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        #if !PET_WORLD_SCREENSAVER
        let perfStart = DebugLog.isEnabled ? CFAbsoluteTimeGetCurrent() : 0
        defer {
            if perfStart > 0 {
                DebugLog.recordPetWorldFrame(ms: (CFAbsoluteTimeGetCurrent() - perfStart) * 1000.0, actors: actors.count)
            }
        }
        #endif
        autoreleasepool {
            ctx.saveGState()

            let w = bounds.width
            let h = bounds.height

            // 1. Deep Vast Cosmic Space Gradient + Flowing Aurora + Fireflies
            drawCosmicBackdrop(ctx: ctx, width: w, height: h)

            // 2. Rotating Taiji · Later-Heaven Bagua · Four Symbols · 28 Lunar Mansions Star Chart
            drawStarMansionAstrolabe(ctx: ctx, width: w, height: h)

            // 2.3 Expanding Bagua resonance ripples from encounters & clicks
            drawBaguaRipples(ctx: ctx)

            // 2.5 Luminous 三合 / 六合 Celestial Harmony Tethers between nearby compatible zodiacs
            drawZodiacHarmonyLinks(ctx: ctx)

            // 3. Draw All 12 Zodiac Spirits (sorted back-to-front by Y, crisp pixel rendering)
            ctx.setShouldAntialias(false)
            ctx.interpolationQuality = .none
            let sortedActors = actors.sorted { $0.pos.y < $1.pos.y }
            for actor in sortedActors {
                drawActor(actor, ctx: ctx)
            }

            // 4. Draw Particles (hearts, battle sparks, stars, damage numbers)
            for p in particles {
                drawParticle(p, ctx: ctx)
            }

            // 5. Top HUD Bar (Primary Screen, hidden in native macOS Screen Saver / preview)
            if isPrimary && !isScreenSaverMode && !isPreview {
                drawTopHUD(ctx: ctx)
            }

            ctx.restoreGState()
        }
    }

    private struct NebulaSpec: Sendable {
        let xFrac: CGFloat
        let yFrac: CGFloat
        let rxFrac: CGFloat
        let ryFrac: CGFloat
        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
        let a: CGFloat
    }

    private func pregenerateBackdropIfNeeded(width w: CGFloat, height h: CGFloat) {
        let targetSize = CGSize(width: max(1, floor(w)), height: max(1, floor(h)))
        guard targetSize.width > 10, targetSize.height > 10 else { return }
        if cachedBackdropImage != nil && cachedBackdropSize == targetSize { return }
        if isGeneratingBackdrop && cachedBackdropSize == targetSize { return }
        isGeneratingBackdrop = true
        cachedBackdropSize = targetSize
        let specs: [NebulaSpec] = nebulae.map { neb in
            let c = neb.color.usingColorSpace(.deviceRGB) ?? neb.color
            return NebulaSpec(
                xFrac: neb.xFrac, yFrac: neb.yFrac, rxFrac: neb.rxFrac, ryFrac: neb.ryFrac,
                r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: c.alphaComponent
            )
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let img = Self.renderOpaqueBackdropImage(targetSize: targetSize, nebulae: specs)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isGeneratingBackdrop = false
                guard self.timer != nil || self.isScreenSaverMode else { return }
                if self.cachedBackdropSize == targetSize {
                    self.cachedBackdropImage = img
                    self.needsDisplay = true
                }
            }
        }
    }

    private nonisolated static func renderOpaqueBackdropImage(targetSize: CGSize, nebulae: [NebulaSpec]) -> CGImage? {
        // Render a true pixel-art (0.25x scale, 4x4 Bayer ordered dither) deep-space & gravitational lensing backdrop
        let bw = max(120, Int(ceil(targetSize.width * 0.25)))
        let bh = max(80, Int(ceil(targetSize.height * 0.25)))
        var pixels = [UInt32](repeating: 0xFF140604, count: bw * bh)

        // 4x4 Bayer matrix normalized to [-0.5, +0.5]
        let bayer4: [Double] = [
            -0.46875,  0.03125, -0.34375,  0.15625,
             0.28125, -0.21875,  0.40625, -0.09375,
            -0.28125,  0.21875, -0.40625,  0.09375,
             0.46875, -0.03125,  0.34375, -0.15625
        ]

        let fw = Double(bw)
        let fh = Double(bh)
        let bhCenterX = fw * 0.5
        let bhCenterY = fh * 0.48 // Matches flipped view cy = 0.52 * h
        let minDim = min(fw, fh)
        let tiltCos = cos(-0.16)
        let tiltSin = sin(-0.16)

        @inline(__always)
        func packABGR(_ r: Int, _ g: Int, _ b: Int) -> UInt32 {
            let rr = UInt32(max(0, min(255, r)))
            let gg = UInt32(max(0, min(255, g)))
            let bb = UInt32(max(0, min(255, b)))
            return 0xFF000000 | (bb << 16) | (gg << 8) | rr
        }

        for py in 0..<bh {
            let fy = Double(py)
            let dy = (fy - bhCenterY) / minDim
            let bayerRow = (py & 3) * 4

            for px in 0..<bw {
                let fx = Double(px)
                let dx = (fx - bhCenterX) / minDim
                let dither = bayer4[bayerRow + (px & 3)]

                // Tilted coordinates for subtle cosmic dust & accretion glow alignment
                let tx = dx * tiltCos - dy * tiltSin
                let ty = dx * tiltSin + dy * tiltCos

                let rDist = hypot(dx, dy)
                let diskDist = hypot(tx * 0.72, ty * 2.8)

                // Procedural multi-octave trigonometric cosmic nebula clouds (no external assets)
                let n1 = sin(fx * 0.038 + cos(fy * 0.032) * 1.8) * cos(fy * 0.044 - sin(fx * 0.025) * 1.4)
                let n2 = sin((fx + fy) * 0.065 + 1.3) * 0.5 + cos((fx - fy) * 0.052) * 0.5
                let cloud = max(0.0, (n1 * 0.6 + n2 * 0.4) * 0.5 + 0.5)

                // Left-lower sapphire/cyan cosmic dust vs. right-upper crimson/amber cosmic dust
                let coolSide = max(0.0, min(1.0, 0.55 - dx * 0.85 - dy * 0.35))
                let warmSide = max(0.0, min(1.0, 0.55 + dx * 0.85 + dy * 0.25))

                // Gravitational lensing outer Einstein glow around black hole
                let haloGlow = exp(-pow(max(0.0, rDist - 0.14) / 0.16, 2.0)) * 0.65
                let diskGlow = exp(-pow(max(0.0, diskDist - 0.12) / 0.14, 2.0)) * 0.85
                let shadowMask = min(1.0, max(0.0, (rDist - 0.072) / 0.055))

                var rVal = 5.0 + cloud * 12.0
                var gVal = 7.0 + cloud * 14.0
                var bVal = 20.0 + cloud * 32.0

                // Cool sapphire-teal nebula wisps
                let coolStr = pow(cloud, 1.8) * coolSide * 0.85
                rVal += coolStr * 14.0
                gVal += coolStr * 46.0
                bVal += coolStr * 92.0

                // Warm crimson-violet nebula wisps
                let warmStr = pow(cloud, 1.7) * warmSide * 0.85
                rVal += warmStr * 74.0
                gVal += warmStr * 20.0
                bVal += warmStr * 52.0

                // Relativistic amber-gold gravitational lensing halo
                let dopplerBoost = 1.0 - max(-0.35, min(0.35, tx * 1.4))
                let relGlow = (haloGlow * 0.55 + diskGlow * 0.75) * shadowMask * dopplerBoost
                rVal += relGlow * 145.0
                gVal += relGlow * 82.0
                bVal += relGlow * 28.0

                // Quantize with 4x4 Bayer dithering into crisp pixel-art color steps (step = 10)
                let step = 10.0
                let qr = Int(floor((rVal + dither * step) / step) * step)
                let qg = Int(floor((gVal + dither * step) / step) * step)
                let qb = Int(floor((bVal + dither * step) / step) * step)

                pixels[py * bw + px] = packABGR(qr, qg, qb)
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        return pixels.withUnsafeMutableBytes { rawBuf in
            guard let ctx = CGContext(
                data: rawBuf.baseAddress,
                width: bw,
                height: bh,
                bitsPerComponent: 8,
                bytesPerRow: bw * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return nil }
            return ctx.makeImage()
        }
    }

    private func drawCosmicBackdrop(ctx: CGContext, width w: CGFloat, height h: CGFloat) {
        let targetSize = CGSize(width: max(1, floor(w)), height: max(1, floor(h)))
        if let backdrop = cachedBackdropImage, cachedBackdropSize == targetSize {
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.draw(backdrop, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
        } else {
            pregenerateBackdropIfNeeded(width: w, height: h)
            ctx.setFillColor(NSColor(calibratedRed: 0.020, green: 0.028, blue: 0.080, alpha: 1.0).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }

        // Dynamic cyclic celestial mood overlay (天象流转：玄夜星河 -> 紫微极光 -> 沧溟碧落 -> 朱雀绯霞)
        let moodPalettes: [(CGFloat, CGFloat, CGFloat)] = [
            (0.06, 0.14, 0.42),
            (0.26, 0.10, 0.46),
            (0.06, 0.30, 0.38),
            (0.34, 0.14, 0.28)
        ]
        let moodPos = (worldTime * 0.065).truncatingRemainder(dividingBy: Double(moodPalettes.count))
        let m0 = Int(floor(moodPos)) % moodPalettes.count
        let m1 = (m0 + 1) % moodPalettes.count
        let mFrac = CGFloat(moodPos - floor(moodPos))
        let mr = moodPalettes[m0].0 + (moodPalettes[m1].0 - moodPalettes[m0].0) * mFrac
        let mg = moodPalettes[m0].1 + (moodPalettes[m1].1 - moodPalettes[m0].1) * mFrac
        let mb = moodPalettes[m0].2 + (moodPalettes[m1].2 - moodPalettes[m0].2) * mFrac
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let moodColors = [
            CGColor(colorSpace: colorSpace, components: [mr, mg, mb, 0.20])!,
            CGColor(colorSpace: colorSpace, components: [mr * 0.5, mg * 0.5, mb * 0.5, 0.0])!
        ] as CFArray
        if let moodGrad = CGGradient(colorsSpace: colorSpace, colors: moodColors, locations: [0.0, 1.0]) {
            let driftX = w * (0.5 + 0.18 * CGFloat(cos(worldTime * 0.18)))
            let driftY = h * (0.48 + 0.14 * CGFloat(sin(worldTime * 0.14)))
            ctx.drawRadialGradient(moodGrad, startCenter: CGPoint(x: driftX, y: driftY), startRadius: 10, endCenter: CGPoint(x: driftX, y: driftY), endRadius: max(w, h) * 0.65, options: [])
        }

        // Flowing Milky Way & Aurora ribbons (星汉极光带)
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setLineCap(.round)
        let ribbonConfigs: [(yBase: CGFloat, amp: CGFloat, freq: CGFloat, speed: Double, r: CGFloat, g: CGFloat, b: CGFloat)] = [
            (0.32, 34, 2.2, 0.35, 0.34, 0.64, 1.00),
            (0.52, 42, 1.8, 0.27, 0.54, 0.42, 0.96),
            (0.70, 28, 2.5, 0.41, 0.24, 0.80, 0.82)
        ]
        for rc in ribbonConfigs {
            let path = CGMutablePath()
            let steps = 18
            for sIdx in 0...steps {
                let t = CGFloat(sIdx) / CGFloat(steps)
                let px = t * w
                let diagY = h * (rc.yBase + (0.5 - t) * 0.22)
                let wave = sin(Double(t) * Double(rc.freq) * .pi * 2.0 + worldTime * rc.speed) * Double(rc.amp)
                let pt = CGPoint(x: px, y: diagY + CGFloat(wave))
                if sIdx == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor(calibratedRed: rc.r, green: rc.g, blue: rc.b, alpha: 0.045).cgColor)
            ctx.setLineWidth(26)
            ctx.strokePath()
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor(calibratedRed: rc.r, green: rc.g, blue: rc.b, alpha: 0.065).cgColor)
            ctx.setLineWidth(8)
            ctx.strokePath()
        }
        ctx.restoreGState()

        // Multi-tier twinkling starfield with gentle parallax drift (crisp pixel stars + 4-point cross stars)
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        for s in stars {
            let twinkle = 0.32 + 0.68 * (0.5 + 0.5 * sin(worldTime * (s.speed * 12.5) + s.phase))
            let rawX = (s.xFrac * w + CGFloat(worldTime * s.speed * 22.0)).truncatingRemainder(dividingBy: max(1, w))
            let sx = floor(rawX < 0 ? rawX + w : rawX)
            let sy = floor(s.yFrac * h)
            ctx.setFillColor(s.tint.withAlphaComponent(CGFloat(twinkle)).cgColor)
            ctx.fill(CGRect(x: sx, y: sy, width: s.size, height: s.size))
            if s.isCross && twinkle > 0.62 {
                ctx.setFillColor(s.tint.withAlphaComponent(CGFloat(twinkle * 0.55)).cgColor)
                ctx.fill(CGRect(x: sx - s.size, y: sy + floor(s.size * 0.33), width: s.size * 3, height: 1))
                ctx.fill(CGRect(x: sx + floor(s.size * 0.33), y: sy - s.size, width: 1, height: s.size * 3))
            }
        }
        ctx.restoreGState()

        // Luminous floating stardust fireflies (星尘流萤)
        if !fireflies.isEmpty {
            ctx.saveGState()
            ctx.setShouldAntialias(true)
            for f in fireflies {
                let pulse = 0.35 + 0.65 * (0.5 + 0.5 * sin(worldTime * 2.1 + f.phase))
                let fx = f.xFrac * w
                let fy = f.yFrac * h
                let glowR = f.radius * 3.0
                ctx.setFillColor(f.tint.withAlphaComponent(CGFloat(pulse * 0.16)).cgColor)
                ctx.fillEllipse(in: CGRect(x: fx - glowR, y: fy - glowR, width: glowR * 2, height: glowR * 2))
                ctx.setFillColor(f.tint.withAlphaComponent(CGFloat(pulse * 0.85)).cgColor)
                ctx.fillEllipse(in: CGRect(x: fx - f.radius * 0.5, y: fy - f.radius * 0.5, width: f.radius, height: f.radius))
            }
            ctx.restoreGState()
        }

        // Shooting stars (流星划空)
        if !shootingStars.isEmpty {
            ctx.saveGState()
            ctx.setShouldAntialias(true)
            for m in shootingStars {
                let alpha = CGFloat(max(0, min(1, m.life / m.maxLife)))
                let tailX = m.x - m.vx * 5.2
                let tailY = m.y - m.vy * 5.2
                ctx.setStrokeColor(NSColor(calibratedRed: 0.85, green: 0.94, blue: 1.0, alpha: alpha * 0.78).cgColor)
                ctx.setLineWidth(2.0)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: tailX, y: tailY))
                ctx.addLine(to: CGPoint(x: m.x, y: m.y))
                ctx.strokePath()
                ctx.setFillColor(NSColor.white.withAlphaComponent(alpha).cgColor)
                ctx.fillEllipse(in: CGRect(x: m.x - 2, y: m.y - 2, width: 4, height: 4))
            }
            ctx.restoreGState()
        }
    }

    private func drawStarMansionAstrolabe(ctx: CGContext, width w: CGFloat, height h: CGFloat) {
        let cx = w * 0.5
        let cy = h * 0.52
        let outerR = min(w, h) * 0.41
        let innerR = outerR * 0.64
        let coreR = outerR * 0.25
        guard outerR > 90 else { return }

        let rotation = worldTime * 0.0056
        let zodiacOrder = PixelPetTheme.allCases

        // Determine which zodiac sectors are currently resonating (in signatureE, befriending, or 三合/六合 link)
        var activeResonance = Set<PixelPetTheme>()
        for a in actors {
            if a.petMotion.posture == .signatureE {
                activeResonance.insert(a.theme)
            } else if case .befriending = a.activity {
                activeResonance.insert(a.theme)
            } else if a.theme == .zodiacDragon, a.dragonMotion.posture == .coiled || a.dragonMotion.posture == .cloudVeiled {
                activeResonance.insert(.zodiacDragon)
            }
        }
        for i in 0..<actors.count {
            for j in (i + 1)..<actors.count {
                if hypot(actors[i].pos.x - actors[j].pos.x, actors[i].pos.y - actors[j].pos.y) < 235,
                   Self.zodiacHarmony(between: actors[i].theme, and: actors[j].theme) != nil {
                    activeResonance.insert(actors[i].theme)
                    activeResonance.insert(actors[j].theme)
                }
            }
        }
        let currentHour = Calendar.current.component(.hour, from: Date())
        let shichenIdx = ((currentHour + 1) / 2) % 12
        let currentShichenTrigram = zodiacOrder[shichenIdx].baguaTrigram
        var activeBagua = Set(activeResonance.map(\.baguaTrigram))
        activeBagua.insert(currentShichenTrigram)

        ctx.saveGState()
        ctx.setShouldAntialias(true)

        // Concentric celestial ecliptic & equatorial rings (黄道圈 / 赤道圈)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.74, green: 0.82, blue: 1.0, alpha: 0.12).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: CGRect(x: cx - outerR, y: cy - outerR, width: outerR * 2, height: outerR * 2))
        ctx.strokeEllipse(in: CGRect(x: cx - innerR, y: cy - innerR, width: innerR * 2, height: innerR * 2))

        // Four Symbols outer quadrant arcs (四象星域：玄武/青龙/朱雀/白虎)
        let fourSymbols: [(start: Double, end: Double, color: NSColor)] = [
            (-.pi * 0.75, -.pi * 0.25, NSColor(calibratedRed: 0.36, green: 0.70, blue: 1.00, alpha: 0.22)),
            (-.pi * 0.25,  .pi * 0.25, NSColor(calibratedRed: 0.36, green: 0.92, blue: 0.68, alpha: 0.22)),
            ( .pi * 0.25,  .pi * 0.75, NSColor(calibratedRed: 1.00, green: 0.56, blue: 0.40, alpha: 0.22)),
            ( .pi * 0.75,  .pi * 1.25, NSColor(calibratedRed: 0.90, green: 0.94, blue: 1.00, alpha: 0.22))
        ]
        let quadR = outerR * 1.028
        for q in fourSymbols {
            ctx.setStrokeColor(q.color.cgColor)
            ctx.setLineWidth(1.8)
            ctx.beginPath()
            ctx.addArc(center: CGPoint(x: cx, y: cy), radius: quadR, startAngle: CGFloat(rotation + q.start + 0.04), endAngle: CGFloat(rotation + q.end - 0.04), clockwise: false)
            ctx.strokePath()
        }

        ctx.saveGState()
        ctx.setLineDash(phase: CGFloat(worldTime * 2.5), lengths: [4, 6])
        ctx.setStrokeColor(NSColor(calibratedRed: 0.98, green: 0.84, blue: 0.48, alpha: 0.14).cgColor)
        ctx.strokeEllipse(in: CGRect(x: cx - coreR, y: cy - coreR, width: coreR * 2, height: coreR * 2))
        let midR = (outerR + innerR) * 0.5
        ctx.strokeEllipse(in: CGRect(x: cx - midR, y: cy - midR, width: midR * 2, height: midR * 2))
        ctx.restoreGState()

        // --- 1. Central Black Hole Singularity · Taiji Event Horizon · Pixel Accretion Disk ---
        let hasRipplePulse = !baguaRipples.isEmpty ? 1.0 : 0.0
        drawBlackHoleSingularity(
            ctx: ctx,
            cx: cx,
            cy: cy,
            coreR: coreR,
            tilt: -0.16,
            pulse: hasRipplePulse
        )

        // --- 2. Later-Heaven Bagua Octagonal Compass (后天八卦阵盘) ---
        let octR = innerR * 0.95
        ctx.setStrokeColor(NSColor(calibratedRed: 0.86, green: 0.78, blue: 0.56, alpha: 0.16).cgColor)
        ctx.setLineWidth(0.95)
        ctx.beginPath()
        for v in 0..<8 {
            let va = rotation + (Double(v) / 8.0) * (.pi * 2.0) - .pi * 0.5 + (.pi / 8.0)
            let pt = CGPoint(x: cx + CGFloat(cos(va)) * octR, y: cy + CGFloat(sin(va)) * octR)
            if v == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
        }
        ctx.closePath()
        ctx.strokePath()

        let yaoCenterR = (coreR * 1.15 + innerR * 0.86) * 0.5
        let yaoSpacing = max(3.6, (innerR - coreR) * 0.11)
        let yaoHalfW = max(7.0, outerR * 0.044)
        let yaoThick = max(1.6, outerR * 0.0085)
        for trigram in BaguaTrigram.allCases {
            let trigramAngle = rotation + (trigram.branchSectorCenter / 12.0) * (.pi * 2.0) - .pi * 0.5
            let isActive = activeBagua.contains(trigram)
            let isCurrentShichen = (trigram == currentShichenTrigram)
            let nx = CGFloat(cos(trigramAngle))
            let ny = CGFloat(sin(trigramAngle))
            let tx = -ny
            let ty = nx

            if isActive {
                let rayAlpha: CGFloat = isCurrentShichen ? 0.16 : 0.24
                ctx.setStrokeColor(trigram.tint.withAlphaComponent(rayAlpha).cgColor)
                ctx.setLineWidth(isCurrentShichen ? 1.4 : 2.0)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: cx + nx * (coreR * 1.05), y: cy + ny * (coreR * 1.05)))
                ctx.addLine(to: CGPoint(x: cx + nx * (outerR * 0.90), y: cy + ny * (outerR * 0.90)))
                ctx.strokePath()
            }

            let barColor = isActive
                ? trigram.tint.withAlphaComponent(0.75)
                : NSColor(calibratedRed: 0.76, green: 0.84, blue: 1.0, alpha: 0.26)
            ctx.setStrokeColor(barColor.cgColor)
            ctx.setLineWidth(yaoThick)
            ctx.setLineCap(.round)
            for (yaoIdx, isYang) in trigram.yaoLines.enumerated() {
                let rr = yaoCenterR + CGFloat(yaoIdx - 1) * yaoSpacing
                let bx = cx + nx * rr
                let by = cy + ny * rr
                ctx.beginPath()
                if isYang {
                    ctx.move(to: CGPoint(x: bx - tx * yaoHalfW, y: by - ty * yaoHalfW))
                    ctx.addLine(to: CGPoint(x: bx + tx * yaoHalfW, y: by + ty * yaoHalfW))
                } else {
                    let gap = yaoHalfW * 0.24
                    ctx.move(to: CGPoint(x: bx - tx * yaoHalfW, y: by - ty * yaoHalfW))
                    ctx.addLine(to: CGPoint(x: bx - tx * gap, y: by - ty * gap))
                    ctx.move(to: CGPoint(x: bx + tx * gap, y: by + ty * gap))
                    ctx.addLine(to: CGPoint(x: bx + tx * yaoHalfW, y: by + ty * yaoHalfW))
                }
                ctx.strokePath()
            }

            if !isPreview && outerR >= 165 {
                let (bAttr, bSz) = cachedBaguaLabel(for: trigram, active: isActive)
                let labelR = innerR * 0.87
                let lx = cx + nx * labelR - bSz.width * 0.5
                let ly = cy + ny * labelR - bSz.height * 0.5
                bAttr.draw(at: NSPoint(x: lx, y: ly))
            }
        }

        // --- 3. 12 Earthly Branches sectors + mini 28-Mansion constellation asterisms ---
        for (idx, theme) in zodiacOrder.enumerated() {
            let baseAngle = rotation + (Double(idx) / 12.0) * (.pi * 2.0) - .pi * 0.5
            let boundaryAngle = baseAngle - (.pi / 12.0)

            // Radial sector divider line
            ctx.setStrokeColor(NSColor(calibratedRed: 0.72, green: 0.80, blue: 1.0, alpha: 0.08).cgColor)
            ctx.setLineWidth(0.8)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx + CGFloat(cos(boundaryAngle)) * innerR, y: cy + CGFloat(sin(boundaryAngle)) * innerR))
            ctx.addLine(to: CGPoint(x: cx + CGFloat(cos(boundaryAngle)) * outerR, y: cy + CGFloat(sin(boundaryAngle)) * outerR))
            ctx.strokePath()

            let isResonating = activeResonance.contains(theme)
            let starLineColor = isResonating
                ? NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.42, alpha: 0.60)
                : NSColor(calibratedRed: 0.66, green: 0.82, blue: 1.0, alpha: 0.24)
            let starDotColor = isResonating
                ? NSColor(calibratedRed: 1.0, green: 0.94, blue: 0.68, alpha: 0.92)
                : NSColor(calibratedRed: 0.84, green: 0.92, blue: 1.0, alpha: 0.52)

            // Draw each zodiac's own distinct 28-Mansion constellation asterism (星官星图)
            let asterism = Self.mansionAsterism(for: theme)
            let starPts: [CGPoint] = asterism.stars.map { (dAng, rFactor) in
                let a = baseAngle + dAng
                let rr = outerR * rFactor
                return CGPoint(x: cx + CGFloat(cos(a)) * rr, y: cy + CGFloat(sin(a)) * rr)
            }
            ctx.setStrokeColor(starLineColor.cgColor)
            ctx.setLineWidth(isResonating ? 1.25 : 0.80)
            ctx.beginPath()
            for (s0, s1) in asterism.edges {
                guard starPts.indices.contains(s0), starPts.indices.contains(s1) else { continue }
                ctx.move(to: starPts[s0])
                ctx.addLine(to: starPts[s1])
            }
            ctx.strokePath()
            ctx.setFillColor(starDotColor.cgColor)
            for (starIdx, p) in starPts.enumerated() {
                let isPrimaryStar = (starIdx == 0)
                let dotR: CGFloat = isResonating ? (isPrimaryStar ? 2.6 : 2.0) : (isPrimaryStar ? 2.0 : 1.4)
                ctx.fillEllipse(in: CGRect(x: p.x - dotR, y: p.y - dotR, width: dotR * 2, height: dotR * 2))
            }

            // Classical label: e.g. "子 · 虚日鼠" along the outer ecliptic rim (cached to avoid per-frame CoreText allocations)
            if !isPreview && outerR >= 180 {
                let (attr, sz) = cachedMansionLabel(for: theme, resonating: isResonating)
                let lr = outerR + 18
                let lx = cx + CGFloat(cos(baseAngle)) * lr - sz.width * 0.5
                let ly = cy + CGFloat(sin(baseAngle)) * lr - sz.height * 0.5
                attr.draw(at: NSPoint(x: lx, y: ly))
            }
        }

        ctx.restoreGState()
    }

    /// Renders a pixel-art relativistic Black Hole Singularity with a Shadow Taiji event horizon,
    /// blazing photon ring, upper/lower gravitationally lensed Einstein halos, and a tilted Keplerian accretion disk.
    private func drawBlackHoleSingularity(
        ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        coreR: CGFloat,
        tilt: Double,
        pulse: Double
    ) {
        let previewScale: CGFloat = isPreview ? max(0.35, min(1.0, bounds.width / 1280.0)) : 1.0
        let px: CGFloat = max(1.5, floor(3.0 * previewScale))
        let bhR = coreR * 0.72
        let cosT = CGFloat(cos(tilt))
        let sinT = CGFloat(sin(tilt))
        let diskYScale: CGFloat = 0.22

        @inline(__always)
        func snap(_ v: CGFloat) -> CGFloat { floor(v / px) * px }

        @inline(__always)
        func plasmaColor(heat: Double, doppler: Double, alpha: Double) -> CGColor {
            // heat in [0, 1] (1 = inner blazing white-gold, 0 = outer crimson-violet)
            let h = max(0.0, min(1.0, heat + doppler * 0.18))
            let r: CGFloat
            let g: CGFloat
            let b: CGFloat
            if h > 0.80 {
                r = 1.00; g = 0.96; b = 0.84
            } else if h > 0.58 {
                r = 1.00; g = 0.82; b = 0.40
            } else if h > 0.36 {
                r = 0.98; g = 0.52; b = 0.14
            } else if h > 0.18 {
                r = 0.82; g = 0.20; b = 0.18
            } else {
                r = 0.48; g = 0.12; b = 0.34
            }
            return NSColor(calibratedRed: r, green: g, blue: b, alpha: CGFloat(max(0.0, min(1.0, alpha)))).cgColor
        }

        ctx.saveGState()
        ctx.setShouldAntialias(false)

        // 1. Upper & Lower Gravitationally Lensed Einstein Halos (dense, continuous pixel-art plasma arches)
        let lensedBands: [(rMul: CGFloat, heat: Double, speed: Double, freq: Double, alpha: Double)] = [
            (1.56, 0.20, 0.9, 5.0, 0.34),
            (1.40, 0.38, 1.3, 4.0, 0.52),
            (1.26, 0.58, 1.8, 3.0, 0.72),
            (1.14, 0.80, 2.4, 4.0, 0.88),
            (1.04, 0.96, 3.0, 2.0, 0.96)
        ]
        for band in lensedBands {
            let rr = bhR * band.rMul
            let steps = 132
            for s in 0..<steps {
                let a = (Double(s) / Double(steps)) * (.pi * 2.0)
                let verticalWeight = abs(sin(a))
                guard verticalWeight > 0.12 else { continue }
                let swirl = 0.68 + 0.32 * sin(a * band.freq - worldTime * band.speed + Double(band.rMul) * 4.0)
                let doppler = -cos(a) * 0.72 // Left side approaching -> hotter & brighter
                let lx = CGFloat(cos(a)) * rr
                let ly = CGFloat(sin(a)) * rr * (sin(a) < 0 ? 0.96 : 0.88)
                let rx = cx + lx * cosT - ly * sinT
                let ry = cy + lx * sinT + ly * cosT
                let blockAlpha = band.alpha * (0.50 + 0.50 * verticalWeight) * swirl
                ctx.setFillColor(plasmaColor(heat: band.heat, doppler: doppler, alpha: blockAlpha))
                ctx.fill(CGRect(x: snap(rx), y: snap(ry), width: px, height: px))
            }
        }

        // 2. Tilted Keplerian Accretion Disk — Back Half (behind event horizon)
        let diskRings: [(rMul: CGFloat, heat: Double, speed: Double, freq: Double, alpha: Double)] = [
            (3.10, 0.10, 0.45, 6.0, 0.28),
            (2.76, 0.20, 0.60, 5.0, 0.42),
            (2.44, 0.32, 0.78, 5.0, 0.56),
            (2.14, 0.46, 1.00, 4.0, 0.70),
            (1.86, 0.60, 1.30, 4.0, 0.82),
            (1.60, 0.74, 1.70, 3.0, 0.90),
            (1.36, 0.86, 2.20, 3.0, 0.96),
            (1.16, 0.97, 2.85, 2.0, 1.00)
        ]

        for ring in diskRings {
            let rr = bhR * ring.rMul
            let steps = 160
            for s in 0..<steps {
                let a = (Double(s) / Double(steps)) * (.pi * 2.0)
                guard sin(a) < 0.0 else { continue } // Back half only
                let swirl = 0.66 + 0.34 * sin(a * ring.freq - worldTime * ring.speed + Double(ring.rMul) * 5.0)
                let doppler = -cos(a)
                let lx = CGFloat(cos(a)) * rr
                let ly = CGFloat(sin(a)) * rr * diskYScale
                let rx = cx + lx * cosT - ly * sinT
                let ry = cy + lx * sinT + ly * cosT
                ctx.setFillColor(plasmaColor(heat: ring.heat, doppler: doppler, alpha: ring.alpha * swirl))
                ctx.fill(CGRect(x: snap(rx), y: snap(ry), width: px, height: px))
            }
        }

        // 3. Event Horizon Shadow + Shadow Taiji Singularity Core (黑洞视界 × 归墟太极)
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setFillColor(NSColor(calibratedRed: 0.010, green: 0.012, blue: 0.032, alpha: 0.99).cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - bhR, y: cy - bhR, width: bhR * 2, height: bhR * 2))

        // Subtle Shadow Taiji rotating inside the Event Horizon
        let taijiR = bhR * 0.86
        let taijiRot = -worldTime * 0.14
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.rotate(by: CGFloat(taijiRot))
        ctx.setFillColor(NSColor(calibratedRed: 0.11, green: 0.15, blue: 0.34, alpha: 0.56).cgColor)
        ctx.beginPath()
        ctx.addArc(center: .zero, radius: taijiR, startAngle: -.pi * 0.5, endAngle: .pi * 0.5, clockwise: false)
        ctx.addArc(center: CGPoint(x: 0, y: taijiR * 0.5), radius: taijiR * 0.5, startAngle: .pi * 0.5, endAngle: -.pi * 0.5, clockwise: true)
        ctx.addArc(center: CGPoint(x: 0, y: -taijiR * 0.5), radius: taijiR * 0.5, startAngle: .pi * 0.5, endAngle: -.pi * 0.5, clockwise: false)
        ctx.closePath()
        ctx.fillPath()
        let eyeR = max(1.8, taijiR * 0.13)
        ctx.setFillColor(NSColor(calibratedRed: 1.00, green: 0.86, blue: 0.50, alpha: 0.45).cgColor)
        ctx.fillEllipse(in: CGRect(x: -eyeR, y: taijiR * 0.5 - eyeR, width: eyeR * 2, height: eyeR * 2))
        ctx.setFillColor(NSColor(calibratedRed: 0.32, green: 0.64, blue: 0.98, alpha: 0.48).cgColor)
        ctx.fillEllipse(in: CGRect(x: -eyeR, y: -taijiR * 0.5 - eyeR, width: eyeR * 2, height: eyeR * 2))
        ctx.restoreGState()

        // Razor-sharp Photon Ring (光子环)
        let ringBreath = 0.76 + 0.14 * sin(worldTime * 2.2) + pulse * 0.15
        ctx.setStrokeColor(NSColor(calibratedRed: 1.00, green: 0.96, blue: 0.82, alpha: CGFloat(min(1.0, ringBreath))).cgColor)
        ctx.setLineWidth(max(1.5, px * 0.68))
        ctx.strokeEllipse(in: CGRect(x: cx - bhR, y: cy - bhR, width: bhR * 2, height: bhR * 2))
        ctx.restoreGState()

        // 4. Tilted Keplerian Accretion Disk — Front Half (crosses IN FRONT of the Event Horizon!)
        for ring in diskRings {
            let rr = bhR * ring.rMul
            let steps = 160
            for s in 0..<steps {
                let a = (Double(s) / Double(steps)) * (.pi * 2.0)
                guard sin(a) >= 0.0 else { continue } // Front half only
                let swirl = 0.68 + 0.32 * sin(a * ring.freq - worldTime * ring.speed + Double(ring.rMul) * 5.0)
                let doppler = -cos(a)
                let lx = CGFloat(cos(a)) * rr
                let ly = CGFloat(sin(a)) * rr * diskYScale
                let rx = cx + lx * cosT - ly * sinT
                let ry = cy + lx * sinT + ly * cosT
                ctx.setFillColor(plasmaColor(heat: ring.heat, doppler: doppler, alpha: ring.alpha * swirl))
                ctx.fill(CGRect(x: snap(rx), y: snap(ry), width: px, height: px))
            }
        }

        // 5. Blazing Equatorial Photon Bridge across the Event Horizon front
        let bridgeSteps = 72
        for s in 0...bridgeSteps {
            let u = (Double(s) / Double(bridgeSteps)) * 2.0 - 1.0 // -1 .. +1
            let lx = CGFloat(u) * bhR * 1.03
            let ly = bhR * diskYScale * 0.48 * CGFloat(sqrt(max(0.0, 1.0 - u * u)))
            let rx = cx + lx * cosT - ly * sinT
            let ry = cy + lx * sinT + ly * cosT
            let doppler = -u * 0.7
            ctx.setFillColor(plasmaColor(heat: 0.92, doppler: doppler, alpha: 0.94))
            ctx.fill(CGRect(x: snap(rx), y: snap(ry), width: px, height: px))
        }

        ctx.restoreGState()
    }

    private func drawBaguaRipples(ctx: CGContext) {
        guard !baguaRipples.isEmpty else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        for r in baguaRipples {
            let alpha = CGFloat(max(0, min(1, r.life / r.maxLife)))
            ctx.setStrokeColor(r.color.withAlphaComponent(alpha * 0.55).cgColor)
            ctx.setLineWidth(1.6)
            ctx.beginPath()
            for v in 0..<8 {
                let a = (Double(v) / 8.0) * (.pi * 2.0) + worldTime * 0.5
                let pt = CGPoint(x: r.center.x + CGFloat(cos(a)) * r.radius, y: r.center.y + CGFloat(sin(a)) * r.radius)
                if v == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
            }
            ctx.closePath()
            ctx.strokePath()
            let innerR = r.radius * 0.72
            ctx.setStrokeColor(r.color.withAlphaComponent(alpha * 0.35).cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokeEllipse(in: CGRect(x: r.center.x - innerR, y: r.center.y - innerR, width: innerR * 2, height: innerR * 2))
        }
        ctx.restoreGState()
    }

    /// Distinct historically-inspired 28-Mansion constellation asterisms (星官连线) for each of the 12 zodiac sectors.
    /// Coordinates are `(dAngle, radiusFactor)` relative to the sector center angle & `outerR` (`innerR = 0.64 * outerR`).
    private static func mansionAsterism(for theme: PixelPetTheme) -> (stars: [(Double, CGFloat)], edges: [(Int, Int)]) {
        switch theme {
        case .zodiacRat:
            // 虚日鼠 (虚宿)：南北双星主柱 + 两侧星点
            return (
                stars: [(0.00, 0.89), (0.00, 0.74), (-0.12, 0.82), (0.12, 0.80)],
                edges: [(0, 1), (0, 2), (1, 3)]
            )
        case .zodiacOx:
            // 牛金牛 (牛宿 / 牵牛)：经典六星牛首双角 Y 形星阵
            return (
                stars: [(0.00, 0.82), (-0.07, 0.74), (0.07, 0.74), (-0.14, 0.90), (0.14, 0.90), (0.00, 0.93)],
                edges: [(0, 1), (0, 2), (1, 2), (0, 3), (0, 4), (0, 5)]
            )
        case .zodiacTiger:
            // 尾火虎 (尾宿)：标志性 7 星弯曲长尾钩（如天蝎尾钩）
            return (
                stars: [(-0.14, 0.89), (-0.08, 0.81), (-0.01, 0.74), (0.06, 0.73), (0.13, 0.77), (0.15, 0.85), (0.09, 0.90)],
                edges: [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6)]
            )
        case .zodiacRabbit:
            // 房日兔 (房宿 / 天驷)：四星微弧并列成拱
            return (
                stars: [(-0.14, 0.77), (-0.05, 0.85), (0.05, 0.86), (0.14, 0.79)],
                edges: [(0, 1), (1, 2), (2, 3)]
            )
        case .zodiacDragon:
            // 亢金龙 (亢宿)：四星舒展龙颈弓弧 + 中央亢星
            return (
                stars: [(0.00, 0.82), (-0.13, 0.90), (-0.06, 0.74), (0.07, 0.75), (0.14, 0.89)],
                edges: [(1, 2), (2, 0), (0, 3), (3, 4)]
            )
        case .zodiacSnake:
            // 翼火蛇 (翼宿)：六星展翼人字双翅星阵
            return (
                stars: [(0.00, 0.76), (-0.09, 0.82), (-0.16, 0.91), (0.09, 0.82), (0.16, 0.91), (0.00, 0.89)],
                edges: [(0, 1), (1, 2), (0, 3), (3, 4), (0, 5), (1, 5), (3, 5)]
            )
        case .zodiacHorse:
            // 星日马 (星宿 / 七星)：星宿一主星领衔环首长颈钩
            return (
                stars: [(0.00, 0.82), (-0.11, 0.87), (-0.15, 0.78), (-0.06, 0.73), (0.08, 0.76), (0.15, 0.86)],
                edges: [(0, 1), (1, 2), (2, 3), (3, 0), (0, 4), (4, 5)]
            )
        case .zodiacGoat:
            // 鬼金羊 (鬼宿 / 舆鬼)：经典四星菱形方舆 + 中央积尸气星团
            return (
                stars: [(0.00, 0.82), (0.00, 0.92), (0.11, 0.82), (0.00, 0.72), (-0.11, 0.82)],
                edges: [(1, 2), (2, 3), (3, 4), (4, 1)]
            )
        case .zodiacMonkey:
            // 觜火猴 (觜宿 / 觜觿)：紧凑锐利的三星等腰三角（猎户座头部）
            return (
                stars: [(0.00, 0.90), (-0.09, 0.75), (0.09, 0.75)],
                edges: [(0, 1), (1, 2), (2, 0)]
            )
        case .zodiacRooster:
            // 昴日鸡 (昴宿 / 七姐妹星团)：标志性七星迷你小斗星团
            return (
                stars: [(0.02, 0.83), (-0.13, 0.88), (-0.06, 0.86), (0.06, 0.90), (0.13, 0.86), (0.11, 0.77), (0.03, 0.76)],
                edges: [(1, 2), (2, 0), (0, 3), (3, 4), (4, 5), (5, 6), (6, 0)]
            )
        case .zodiacDog:
            // 娄金狗 (娄宿)：白羊座经典三星钝角折线
            return (
                stars: [(0.02, 0.87), (-0.13, 0.78), (0.14, 0.76)],
                edges: [(1, 0), (0, 2)]
            )
        case .zodiacPig:
            // 室火猪 (室宿 / 营室)：飞马座四边形大宫室 + 离宫侧星
            return (
                stars: [(-0.08, 0.89), (0.08, 0.89), (0.08, 0.74), (-0.08, 0.74), (0.15, 0.82)],
                edges: [(0, 1), (1, 2), (2, 3), (3, 0), (1, 4)]
            )
        }
    }

    private func drawZodiacHarmonyLinks(ctx: CGContext) {
        guard actors.count >= 2 else { return }
        let maxDist: CGFloat = 235
        ctx.saveGState()
        ctx.setShouldAntialias(true)

        for i in 0..<actors.count {
            for j in (i + 1)..<actors.count {
                let a = actors[i]
                let b = actors[j]
                let dist = hypot(a.pos.x - b.pos.x, a.pos.y - b.pos.y)
                guard dist < maxDist, let harmony = Self.zodiacHarmony(between: a.theme, and: b.theme) else { continue }

                let fade = max(0.0, min(1.0, (maxDist - dist) / (maxDist * 0.55)))
                let p0 = CGPoint(x: a.pos.x, y: a.pos.y - 34)
                let p1 = CGPoint(x: b.pos.x, y: b.pos.y - 34)

                // Soft outer astral glow tether
                ctx.setStrokeColor(harmony.color.withAlphaComponent(fade * 0.20).cgColor)
                ctx.setLineWidth(harmony.isSixHarmony ? 5.0 : 4.0)
                ctx.beginPath()
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.strokePath()

                // Crisp inner dashed starlight line
                ctx.saveGState()
                ctx.setLineDash(phase: -CGFloat(worldTime * 8.75), lengths: [5, 5])
                ctx.setStrokeColor(harmony.color.withAlphaComponent(fade * 0.65).cgColor)
                ctx.setLineWidth(harmony.isSixHarmony ? 1.6 : 1.25)
                ctx.beginPath()
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.strokePath()
                ctx.restoreGState()

                // Traveling stardust beads along the constellation tether
                for k in 0..<2 {
                    let u = CGFloat((worldTime * 0.275 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1.0))
                    let bx = p0.x + (p1.x - p0.x) * u
                    let by = p0.y + (p1.y - p0.y) * u
                    ctx.setFillColor(NSColor.white.withAlphaComponent(fade * 0.90).cgColor)
                    ctx.fillEllipse(in: CGRect(x: bx - 2.0, y: by - 2.0, width: 4.0, height: 4.0))
                }

                // Subtle midpoint harmony tag when close (hidden in tiny screensaver preview)
                if !isPreview && dist < 185 && fade > 0.35 {
                    let mid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5 - 10)
                    let attr = NSAttributedString(string: harmony.label, attributes: [
                        .font: NSFont.systemFont(ofSize: 9.5, weight: .semibold),
                        .foregroundColor: harmony.color.withAlphaComponent(fade * 0.88)
                    ])
                    let sz = attr.size()
                    attr.draw(at: NSPoint(x: mid.x - sz.width * 0.5, y: mid.y - sz.height * 0.5))
                }
            }
        }
        ctx.restoreGState()
    }

    private func drawActor(_ actor: WorldPetActor, ctx: CGContext) {
        let state: PixelPetState
        switch actor.activity {
        case .roaming(_, let pauseUntil, let celestialGlide):
            if Date().timeIntervalSince1970 < pauseUntil {
                state = .idle
            } else {
                state = (actor.theme != .zodiacDragon && celestialGlide) ? .idle : .walking
            }
        case .showcasing:
            state = .idle
        case .playing:
            state = (actor.theme == .zodiacDragon) ? .happy : .idle
        case .befriending:
            state = (actor.theme == .zodiacDragon) ? .happy : .idle
        case .victory:
            state = .happy
        case .dueling:
            state = .cleaningSkill
        case .resting, .dizzy:
            state = .sleeping
        }

        let stateRaw: Int
        switch state {
        case .idle: stateRaw = 0
        case .walking: stateRaw = 1
        case .happy: stateRaw = 2
        case .cleaningSkill: stateRaw = 3
        case .sleeping: stateRaw = 4
        default: stateRaw = 0
        }
        let wrappedPhase = actor.animPhase.truncatingRemainder(dividingBy: .pi * 2.0)
        let positivePhase = wrappedPhase < 0 ? wrappedPhase + (.pi * 2.0) : wrappedPhase
        let phaseBucket = Int(positivePhase / 0.06)
        let postureTag = (actor.theme == .zodiacDragon) ? actor.dragonMotion.posture.rawValue : actor.petMotion.posture.rawValue
        let pitchBucket = (actor.theme == .zodiacDragon) ? Int(round(actor.dragonMotion.pitch * 12.0)) : 0
        let lookBack = (actor.theme == .zodiacDragon) ? actor.dragonMotion.lookBack : false
        let cacheKey = ActorSpriteCacheKey(
            theme: actor.theme,
            facingLeft: actor.facingLeft,
            stateRaw: stateRaw,
            postureTag: postureTag,
            phaseBucket: phaseBucket,
            lookBack: lookBack,
            pitchBucket: pitchBucket
        )

        let cols = 64
        let rows = 64
        let previewScale: CGFloat = isPreview ? max(0.32, min(1.0, bounds.width / 1280.0)) : 1.0
        let basePixel: CGFloat = 2.5
        let pixelSize: CGFloat = max(1.0, floor(basePixel * previewScale))
        let drawW = CGFloat(cols) * pixelSize
        let drawH = CGFloat(rows) * pixelSize
        let ox = floor(actor.pos.x - drawW * 0.5)
        let oy = floor(actor.pos.y - drawH - actor.hopOffset)

        // Luminous astral stardust halo beneath each zodiac spirit
        let isResonating = (actor.petMotion.posture == .signatureE || actor.petMotion.posture == .signatureD || actor.theme == .zodiacDragon)
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        let haloColor = isResonating
            ? NSColor(calibratedRed: 0.48, green: 0.76, blue: 1.0, alpha: 0.16)
            : NSColor(calibratedRed: 0.60, green: 0.72, blue: 1.0, alpha: 0.10)
        ctx.setFillColor(haloColor.cgColor)
        ctx.fillEllipse(in: CGRect(x: ox + drawW * 0.18, y: actor.pos.y - 10, width: drawW * 0.64, height: 14))
        ctx.restoreGState()

        // Sprite pixels (cached per-actor CGImage blit for effortless ~36 Hz rendering)
        let spriteImage: CGImage?
        if let cached = actorSpriteCache[cacheKey] {
            spriteImage = cached
        } else {
            let grid = PixelPetSpriteComposer.grid(
                for: actor.theme,
                state: state,
                frame: actor.animFrame,
                phase: Double(phaseBucket) * 0.06,
                dragonMotion: (actor.theme == .zodiacDragon) ? actor.dragonMotion : nil,
                petMotion: (actor.theme != .zodiacDragon) ? actor.petMotion : nil
            )
            let built = PixelPetSpriteComposer.makeCGImage(from: grid, theme: actor.theme, facingLeft: actor.facingLeft, flipVertically: true)
            if actorSpriteCache.count > 720 {
                actorSpriteCache.removeAll(keepingCapacity: true)
            }
            if let built { actorSpriteCache[cacheKey] = built }
            spriteImage = built
        }
        if let spriteImage {
            ctx.draw(spriteImage, in: CGRect(x: ox, y: oy, width: drawW, height: drawH))
        }

        // Mini Pixel HP Bar during Duels
        if case .dueling = actor.activity {
            let barW: CGFloat = 46
            let barH: CGFloat = 6
            let bx = floor(actor.pos.x - barW * 0.5)
            let by = oy - 12
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.75).cgColor)
            ctx.fill(CGRect(x: bx - 1, y: by - 1, width: barW + 2, height: barH + 2))
            let ratio = CGFloat(actor.hp) / CGFloat(max(actor.maxHP, 1))
            let hpColor: NSColor = ratio > 0.5 ? .systemGreen : (ratio > 0.25 ? .systemYellow : .systemRed)
            ctx.setFillColor(hpColor.cgColor)
            ctx.fill(CGRect(x: bx, y: by, width: floor(barW * ratio), height: barH))
        }

        // Speech Bubble
        if let text = actor.bubbleText, !text.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let ts = attrStr.size()
            let bw = ceil(ts.width + 14)
            let bh = ceil(ts.height + 6)
            let bx = floor(actor.pos.x - bw * 0.5)
            let by = oy - bh - 14
            ctx.saveGState()
            ctx.setShouldAntialias(true)
            let path = NSBezierPath(roundedRect: CGRect(x: bx, y: by, width: bw, height: bh), xRadius: 7, yRadius: 7)
            NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.20, alpha: 0.86).setFill()
            path.fill()
            NSColor(calibratedRed: 0.76, green: 0.86, blue: 1.0, alpha: 0.30).setStroke()
            path.lineWidth = 1
            path.stroke()
            attrStr.draw(at: NSPoint(x: bx + 7, y: by + 3))
            ctx.restoreGState()
        }
    }

    private func drawParticle(_ p: WorldParticle, ctx: CGContext) {
        let alpha = CGFloat(max(0, min(1, p.life / p.maxLife)))
        switch p.kind {
        case .heart:
            let bmp = [".X.X.", "XXXXX", "XXXXX", ".XXX.", "..X.."]
            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.32, blue: 0.54, alpha: alpha).cgColor)
            for (r, row) in bmp.enumerated() {
                for (c, ch) in row.enumerated() where ch == "X" {
                    ctx.fill(CGRect(x: floor(p.pos.x) + CGFloat(c) * 2, y: floor(p.pos.y) + CGFloat(r) * 2, width: 2, height: 2))
                }
            }
        case .star:
            let bmp = ["..X..", "XXXXX", ".XXX.", "X...X"]
            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.34, alpha: alpha).cgColor)
            for (r, row) in bmp.enumerated() {
                for (c, ch) in row.enumerated() where ch == "X" {
                    ctx.fill(CGRect(x: floor(p.pos.x) + CGFloat(c) * 2, y: floor(p.pos.y) + CGFloat(r) * 2, width: 2, height: 2))
                }
            }
        case .spark:
            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.24, alpha: alpha).cgColor)
            ctx.fill(CGRect(x: floor(p.pos.x), y: floor(p.pos.y), width: 4, height: 4))
        case .text(let s, let color):
            ctx.saveGState()
            ctx.setShouldAntialias(true)
            let str = NSAttributedString(string: s, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .black),
                .foregroundColor: color.withAlphaComponent(alpha)
            ])
            str.draw(at: NSPoint(x: floor(p.pos.x - 10), y: floor(p.pos.y)))
            ctx.restoreGState()
        }
    }

    private func cachedMansionLabel(for theme: PixelPetTheme, resonating: Bool) -> (NSAttributedString, CGSize) {
        if resonating, let cached = cachedMansionResonantLabels[theme] { return cached }
        if !resonating, let cached = cachedMansionNormalLabels[theme] { return cached }
        let label = "\(theme.earthlyBranch) · \(theme.starMansionTitle)"
        let labelColor = resonating
            ? NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.48, alpha: 0.72)
            : NSColor(calibratedRed: 0.78, green: 0.86, blue: 1.0, alpha: 0.28)
        let attr = NSAttributedString(string: label, attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: resonating ? .semibold : .medium),
            .foregroundColor: labelColor
        ])
        let entry = (attr, attr.size())
        if resonating {
            cachedMansionResonantLabels[theme] = entry
        } else {
            cachedMansionNormalLabels[theme] = entry
        }
        return entry
    }

    private func cachedBaguaLabel(for trigram: BaguaTrigram, active: Bool) -> (NSAttributedString, CGSize) {
        if active, let cached = cachedBaguaActiveLabels[trigram] { return cached }
        if !active, let cached = cachedBaguaNormalLabels[trigram] { return cached }
        let color = active ? trigram.tint.withAlphaComponent(0.88) : NSColor(calibratedRed: 0.78, green: 0.86, blue: 1.0, alpha: 0.34)
        let attr = NSAttributedString(string: trigram.name, attributes: [
            .font: NSFont.systemFont(ofSize: 9.5, weight: active ? .bold : .medium),
            .foregroundColor: color
        ])
        let entry = (attr, attr.size())
        if active {
            cachedBaguaActiveLabels[trigram] = entry
        } else {
            cachedBaguaNormalLabels[trigram] = entry
        }
        return entry
    }

    private func drawTopHUD(ctx: CGContext) {
        let hudKey = (actors.count, friendshipEventsCount, playEventsCount, duelEventsCount)
        if cachedHUDKey == nil || cachedHUDKey! != hudKey || cachedHUDTitle == nil {
            cachedHUDKey = hudKey
            let infoText = L(
                "太极八卦 · 二十八星宿 · \(actors.count) 位生肖星灵漫游中 · 结缘 \(friendshipEventsCount) · 同游 \(playEventsCount) · 切磋 \(duelEventsCount)",
                "Taiji Bagua · 28 Mansions · \(actors.count) Spirits Active · Friends \(friendshipEventsCount) · Play \(playEventsCount) · Duels \(duelEventsCount)"
            )
            let attr = NSAttributedString(string: infoText, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.94)
            ])
            cachedHUDTitle = (attr, attr.size())
        }
        if cachedHUDHint == nil {
            let hintText = autoTriggered
                ? L("移动鼠标或按 ESC 退出", "Move mouse or press ESC to exit")
                : L("点击生肖可切换星宿仪态 · 按 ESC 退出", "Click any zodiac to showcase postures · Press ESC to exit")
            let attr = NSAttributedString(string: hintText, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor(calibratedRed: 0.78, green: 0.86, blue: 1.0, alpha: 0.72)
            ])
            cachedHUDHint = (attr, attr.size())
        }
        if cachedHUDExit == nil {
            let attr = NSAttributedString(string: L("退出", "Exit"), attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor.white
            ])
            cachedHUDExit = (attr, attr.size())
        }

        guard let (titleAttr, titleSize) = cachedHUDTitle,
              let (hintAttr, hintSize) = cachedHUDHint,
              let (exitStr, es) = cachedHUDExit else { return }

        let pillW = max(titleSize.width, hintSize.width) + 124
        let pillH: CGFloat = 46
        let px = floor((bounds.width - pillW) * 0.5)
        let py: CGFloat = 22

        ctx.saveGState()
        ctx.setShouldAntialias(true)
        let pill = NSBezierPath(roundedRect: CGRect(x: px, y: py, width: pillW, height: pillH), xRadius: 14, yRadius: 14)
        NSColor(calibratedRed: 0.05, green: 0.07, blue: 0.16, alpha: 0.78).setFill()
        pill.fill()
        NSColor(calibratedRed: 0.74, green: 0.84, blue: 1.0, alpha: 0.24).setStroke()
        pill.lineWidth = 1
        pill.stroke()

        titleAttr.draw(at: NSPoint(x: px + 16, y: py + 7))
        hintAttr.draw(at: NSPoint(x: px + 16, y: py + 25))

        // Exit button pill inside HUD
        let btnW: CGFloat = 68
        let btnH: CGFloat = 26
        let bx = px + pillW - btnW - 12
        let by = py + floor((pillH - btnH) * 0.5)
        exitButtonRect = CGRect(x: bx, y: by, width: btnW, height: btnH)
        let btnPath = NSBezierPath(roundedRect: exitButtonRect, xRadius: 8, yRadius: 8)
        NSColor.white.withAlphaComponent(0.16).setFill()
        btnPath.fill()
        exitStr.draw(at: NSPoint(x: bx + (btnW - es.width) * 0.5, y: by + (btnH - es.height) * 0.5))
        ctx.restoreGState()
    }
}
