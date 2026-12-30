import AppKit
import CoreGraphics
import Foundation

/// Cost-aware LRU for decoded world sprites. Avoids a full-cache flush and the
/// ensuing main-thread raster burst when actors change poses simultaneously.
struct WorldSpriteLRU<Key: Hashable> {
    private struct Entry {
        let image: CGImage
        let cost: Int
        var stamp: UInt64
    }
    let byteLimit: Int
    private var entries: [Key: Entry] = [:]
    private var stamp: UInt64 = 0
    private(set) var bytes = 0
    var count: Int { entries.count }

    init(byteLimit: Int) { self.byteLimit = max(0, byteLimit) }

    mutating func image(for key: Key) -> CGImage? {
        guard var entry = entries[key] else { return nil }
        stamp &+= 1
        entry.stamp = stamp
        entries[key] = entry
        return entry.image
    }

    mutating func insert(_ image: CGImage, for key: Key) {
        let cost = image.bytesPerRow * image.height
        if let old = entries.removeValue(forKey: key) { bytes -= old.cost }
        guard cost <= byteLimit else { return }
        while bytes + cost > byteLimit, let oldest = entries.min(by: { $0.value.stamp < $1.value.stamp }) {
            bytes -= oldest.value.cost
            entries.removeValue(forKey: oldest.key)
        }
        stamp &+= 1
        entries[key] = Entry(image: image, cost: cost, stamp: stamp)
        bytes += cost
    }

    mutating func removeAll(keepingCapacity: Bool) {
        entries.removeAll(keepingCapacity: keepingCapacity)
        bytes = 0
    }
}

// MARK: - Pixel Pet World Controller (Full-Screen Autonomous Multi-Pet Sandbox & Idle Screensaver)

#if !PET_WORLD_SCREENSAVER
@MainActor
final class PixelPetWorldController {
    static let shared = PixelPetWorldController()

    private var windows: [PixelPetWorldWindow] = []
    private var localKeyMonitor: Any?
    private var isShowing = false

    private init() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(handleScreenLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(self, selector: #selector(handleScreenLocked), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(handleScreenLocked), name: NSWorkspace.willSleepNotification, object: nil)
    }

    func show() {
        if isShowing { return }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        isShowing = true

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

        windows.first?.makeKey()
        installDismissMonitors()
        DebugLog.info("PetWorld", "Opened Pixel Pet World showcase (screens=\(screens.count))")
    }

    func dismiss() {
        guard isShowing else { return }
        isShowing = false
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
            if event.keyCode == 53 /* ESC */ || event.keyCode == 49 /* Space */ {
                self.dismiss()
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
    }

    @objc private func handleScreenLocked() {
        if isShowing {
            dismiss()
        }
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
                "已安装到 ~/Library/Screen Savers/FinderXPetWorld.saver，并已为你打开“系统设置 → 屏幕保护程序”，下滑选择「Finder X 桌宠世界」即可生效。空闲触发与锁屏密码均由 macOS 系统原生接管，确保离席安全。",
                "Installed to ~/Library/Screen Savers/FinderXPetWorld.saver and opened System Settings → Screen Saver. Select 'Finder X 桌宠世界' to activate. Idle timing and lock-screen password protection are managed natively by macOS."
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
        onRequestClose: @escaping () -> Void
    ) {
        self.worldView = PixelPetWorldCanvasView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            themes: themes,
            isPrimary: isPrimary,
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
        backgroundColor = NSColor(calibratedRed: 0.949, green: 0.918, blue: 0.827, alpha: 1.0)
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
    private enum CosmicCyclePhase: Int {
        case calm
        case expanding
        case singularityPull
        case convergence
        case bigBang
        case rebirth
    }

    private struct CosmicBeam {
        let start: CGPoint
        let end: CGPoint
        var progress: Double
        var life: Double
        let maxLife: Double
        let color: NSColor
        let isRebirth: Bool
    }

    private struct BigBangShockwave {
        var radius: CGFloat
        let maxRadius: CGFloat
        let thickness: CGFloat
        var life: Double
        let maxLife: Double
        let color: NSColor
    }

    private enum ActorActivity {
        case roaming(target: CGPoint, pauseUntil: TimeInterval, celestialGlide: Bool)
        case showcasing(until: TimeInterval)
        case playing(partnerID: Int, until: TimeInterval, orbitSign: Double)
        case befriending(partnerID: Int, until: TimeInterval)
        case dueling(opponentID: Int, until: TimeInterval, nextClashAt: TimeInterval, isWinner: Bool)
        case victory(until: TimeInterval)
        case dizzy(until: TimeInterval)
        case resting(until: TimeInterval)
        case fleeing(resistFactor: Double, lastBubbleAt: TimeInterval)
        case constellation(absorbedAt: TimeInterval)
        case reborn(startedAt: TimeInterval, fromPos: CGPoint, toPos: CGPoint, duration: TimeInterval)
    }

    private struct WorldPetActor {
        let id: Int
        let theme: PixelPetTheme
        var pos: CGPoint
        var vx: CGFloat = 0
        var vy: CGFloat = 0
        var facingLeft: Bool = false
        var hopOffset: CGFloat = 0
        var visualScale: CGFloat = 1.0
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
    private static let heavenlyStems: [String] = ["甲", "乙", "丙", "丁", "戊", "己", "庚", "辛", "壬", "癸"]
    private static func stemBranchName(forIndex idx: Int) -> String {
        let stem = heavenlyStems[idx % heavenlyStems.count]
        let branch = PixelPetTheme.allCases[idx % PixelPetTheme.allCases.count].earthlyBranch
        return "\(stem)\(branch)"
    }

    private var cosmicPhase: CosmicCyclePhase = .calm
    private var cosmicPhaseStartTime: Double = 0
    private var cosmicEpoch: Int = 1
    private var blackHoleScale: CGFloat = 1.0
    private var blackHoleSpinAngle: Double = -0.16
    private var convergenceStartScale: CGFloat = 5.4
    private var rebirthOrderCursor: Int = 0
    private var gravityStrength: Double = 0.0
    private var blackHoleAbsorptionPulse: Double = 0.0
    private var bigBangFlashAlpha: CGFloat = 0.0
    private var absorbedThemes: Set<PixelPetTheme> = []
    private var cosmicBeams: [CosmicBeam] = []
    private var bigBangShockwaves: [BigBangShockwave] = []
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
    private var cachedBackdropStyle: PetVisualStyle?
    private var isGeneratingBackdrop: Bool = false
    private var backdropGeneration: UInt64 = 0
    private var actorSpriteCache = WorldSpriteLRU<ActorSpriteCacheKey>(byteLimit: 32 * 1024 * 1024)
    private var sealedCardSpriteCache = WorldSpriteLRU<PixelPetTheme>(byteLimit: 8 * 1024 * 1024)
    private var cachedMansionNormalLabels: [PixelPetTheme: (NSAttributedString, CGSize)] = [:]
    private var cachedMansionResonantLabels: [PixelPetTheme: (NSAttributedString, CGSize)] = [:]
    private var cachedBaguaNormalLabels: [BaguaTrigram: (NSAttributedString, CGSize)] = [:]
    private var cachedBaguaActiveLabels: [BaguaTrigram: (NSAttributedString, CGSize)] = [:]
    private var cachedSpriteStyle: PetVisualStyle?
    private var cachedSpriteExpressionMode: DragonExpressionMode?
    private var cachedCloudSprite: CGImage?
    private var cachedCloudSpriteStyle: PetVisualStyle?
    private var cachedHUDKey: (Int, Int, Int, Int, Int, Int)?
    private var cachedHUDTitle: (NSAttributedString, CGSize)?
    private var cachedHUDHint: (NSAttributedString, CGSize)?
    private var cachedHUDExit: (NSAttributedString, CGSize)?

    #if DEBUG && !PET_WORLD_SCREENSAVER
    // Test-only sampling: no instrumentation or overrides in release code.
    var motionFixtureStyle: PetVisualStyle?
    private(set) var motionFixtureDrawCosts: [Double] = []
    private var motionFixtureCounting = false
    var motionFixtureCacheBytes: Int { actorSpriteCache.bytes + sealedCardSpriteCache.bytes }
    var motionFixtureIsRunning: Bool { timer != nil }
    var motionFixtureActorCount: Int { actors.count }
    var motionFixtureActorPositions: [CGPoint] { actors.map(\.pos) }
    var motionFixtureExitRect: CGRect { exitButtonRect }
    func startMotionFixtureCounting() {
        motionFixtureDrawCosts.removeAll(keepingCapacity: true)
        motionFixtureCounting = true
    }
    func stopMotionFixtureCounting() { motionFixtureCounting = false }
    #endif

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    init(
        frame: NSRect,
        themes: [PixelPetTheme],
        isPrimary: Bool,
        isScreenSaverMode: Bool = false,
        isPreview: Bool = false,
        onRequestClose: @escaping () -> Void
    ) {
        self.themes = themes
        self.isPrimary = isPrimary
        self.isScreenSaverMode = isScreenSaverMode
        self.isPreview = isPreview
        self.onRequestClose = onRequestClose
        super.init(frame: frame)
        setupSceneryAndActors()
    }

    private var powerStateObserver: NSObjectProtocol?

    required init?(coder: NSCoder) { nil }

    deinit {
        timer?.invalidate()
        if let powerStateObserver {
            NotificationCenter.default.removeObserver(powerStateObserver)
        }
    }

    func startWorld() {
        guard timer == nil else { return }
        pregenerateBackdropIfNeeded(width: bounds.width, height: bounds.height)
        lastTickTimestamp = CACurrentMediaTime()
        if powerStateObserver == nil {
            powerStateObserver = NotificationCenter.default.addObserver(
                forName: Notification.Name.NSProcessInfoPowerStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleWorldTimer()
                }
            }
        }
        scheduleWorldTimer()
    }

    private func scheduleWorldTimer() {
        guard powerStateObserver != nil else { return }
        timer?.invalidate()
        // 正常模式约 20Hz，低电量模式下自动降频至 10Hz 以降低主线程唤醒。
        let interval: TimeInterval = ProcessInfo.processInfo.isLowPowerModeEnabled ? 0.10 : 0.05
        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] current in
            MainActor.assumeIsolated {
                guard let self else { current.invalidate(); return }
                self.stepWorld()
            }
        }
        t.tolerance = interval * 0.25
        timer = t
    }

    func stopWorld() {
        timer?.invalidate()
        timer = nil
        if let powerStateObserver {
            NotificationCenter.default.removeObserver(powerStateObserver)
            self.powerStateObserver = nil
        }
        cachedBackdropImage = nil
        cachedBackdropSize = .zero
        isGeneratingBackdrop = false
        backdropGeneration &+= 1
        actorSpriteCache.removeAll(keepingCapacity: false)
        sealedCardSpriteCache.removeAll(keepingCapacity: false)
        cachedSpriteStyle = nil
        cachedSpriteExpressionMode = nil
        cachedCloudSprite = nil
        cachedCloudSpriteStyle = nil
        particles.removeAll(keepingCapacity: false)
        shootingStars.removeAll(keepingCapacity: false)
        baguaRipples.removeAll(keepingCapacity: false)
        cosmicBeams.removeAll(keepingCapacity: false)
        bigBangShockwaves.removeAll(keepingCapacity: false)
        absorbedThemes.removeAll(keepingCapacity: false)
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
        // 窗口隐藏或被完全遮挡时暂停推进动画帧，仅重置时间戳防止恢复时步长跳变。
        if let win = window, !isScreenSaverMode, !isPreview,
           (!win.isVisible || !win.occlusionState.contains(.visible)) {
            lastTickTimestamp = CACurrentMediaTime()
            return
        }
        tickCount &+= 1
        let nowMedia = CACurrentMediaTime()
        let rawDt = lastTickTimestamp > 0 ? (nowMedia - lastTickTimestamp) : 0.05
        lastTickTimestamp = nowMedia
        let dt = min(0.08, max(0.01, rawDt))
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

        // Advance Taiji Black Hole -> Star Mansion -> Big Bang -> Resurrection cosmic cycle
        stepCosmicCycle(dt: dt, stepFactor: stepFactor, now: now, size: size)

        // Pairwise social encounter matchmaking (~every 0.75s, paused during gravitational collapse)
        if cosmicPhase == .calm, worldTime - lastEncounterCheckTime >= 0.75 {
            lastEncounterCheckTime = worldTime
            tryTriggerEncounter(now: now)
        }

        let animStepCount = max(0, Int(round(worldTime * 6.25)) - Int(round((worldTime - dt) * 6.25)))
        let bhCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.535)
        let outerR = min(size.width, size.height) * 0.39
        let bhEventR = min(outerR * 0.68, max(28.0, outerR * 0.25 * 0.72 * blackHoleScale * 0.62))

        // Update each zodiac spirit actor (dt-normalized for fluid ~36 Hz motion)
        for i in actors.indices {
            if animStepCount > 0 {
                actors[i].animFrame &+= animStepCount
            }

            // Advance animPhase continuously for ALL 12 zodiacs so legs, tails, ears & clouds animate smoothly!
            let phaseStep: Double
            switch actors[i].activity {
            case .resting, .dizzy, .constellation:
                phaseStep = 0.09
            case .dueling, .fleeing:
                phaseStep = 0.28
            case .playing, .victory, .reborn:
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

            case .fleeing(let resistFactor, let lastBubbleAt):
                let dxToBH = bhCenter.x - actors[i].pos.x
                let dyToBH = bhCenter.y - actors[i].pos.y
                let dist = max(1.0, hypot(dxToBH, dyToBH))
                let invDist = 1.0 / dist
                let inX = dxToBH * invDist
                let inY = dyToBH * invDist
                let tanX = -inY
                let tanY = inX

                let proximityBoost = max(0.35, min(2.4, Double(outerR / max(dist, 40))))
                let hpDrain = (4.2 + gravityStrength * 10.5) * proximityBoost * dt / max(0.7, resistFactor)
                let nextHP = max(0, actors[i].hp - Int(ceil(hpDrain * 0.55)))
                if tickCount % 4 == 0 { actors[i].hp = nextHP }

                let staminaRatio = max(0.08, Double(actors[i].hp) / Double(max(actors[i].maxHP, 1))) * resistFactor
                let fleeSpeed = CGFloat(3.4 * staminaRatio)
                let pullElapsed = max(0.0, worldTime - cosmicPhaseStartTime)
                let pullSpeed = CGFloat((1.8 + gravityStrength * 5.6 + pullElapsed * 0.24) * (0.65 + 0.75 * Double(outerR / max(dist, 55))))
                let swirlSpeed = CGFloat(min(3.8, (1.1 + gravityStrength * 2.4) * Double(outerR / max(dist, 70))))

                let targetVx = -inX * fleeSpeed + inX * pullSpeed + tanX * swirlSpeed
                let targetVy = -inY * fleeSpeed + inY * pullSpeed + tanY * swirlSpeed
                let velLerp = CGFloat(min(1.0, 0.22 * stepFactor))
                actors[i].vx += (targetVx - actors[i].vx) * velLerp
                actors[i].vy += (targetVy - actors[i].vy) * velLerp
                actors[i].pos.x += actors[i].vx * CGFloat(stepFactor)
                actors[i].pos.y += actors[i].vy * CGFloat(stepFactor)
                actors[i].facingLeft = (inX > 0)
                if actors[i].theme == .zodiacDragon {
                    actors[i].dragonMotion.posture = .ascendingSwift
                    actors[i].dragonMotion.speed = 1.0
                } else {
                    actors[i].petMotion.posture = .roaming
                    actors[i].petMotion.speed = 1.0
                }
                if tickCount % 9 == 0 {
                    actors[i].hopOffset = 8
                }
                if now - lastBubbleAt >= 2.8 && Double.random(in: 0..<1) < 0.08 {
                    let panicLines = [
                        L("快逃呀！", "Run!"),
                        L("引力太强啦！", "Too strong!"),
                        L("要被吸进去啦！", "Getting pulled in!"),
                        L("太极发威了！", "Taiji pull!"),
                        L("顶不住啦！", "Can't hold on!")
                    ]
                    actors[i].bubbleText = panicLines.randomElement()
                    actors[i].bubbleUntil = now + 1.8
                    actors[i].activity = .fleeing(resistFactor: resistFactor, lastBubbleAt: now)
                }

                let shrinkZone = max(bhEventR * 2.6, outerR * 0.44)
                if dist < shrinkZone {
                    let t = max(0.0, min(1.0, (dist - bhEventR) / max(1.0, shrinkZone - bhEventR)))
                    actors[i].visualScale = CGFloat(0.18 + 0.82 * t)
                    if tickCount % 4 == 0 {
                        spawnParticle(at: CGPoint(x: actors[i].pos.x, y: actors[i].pos.y - 24), kind: .star)
                    }
                } else {
                    actors[i].visualScale = 1.0
                }

                if dist <= bhEventR {
                    actors[i].hp = 0
                    actors[i].visualScale = 0.0
                    actors[i].bubbleText = nil
                    actors[i].activity = .constellation(absorbedAt: now)
                    absorbedThemes.insert(actors[i].theme)
                    blackHoleAbsorptionPulse = 1.0
                    let mansionPt = mansionAnchorPoint(for: actors[i].theme, width: size.width, height: size.height)
                    let beamColor = actors[i].theme.baguaTrigram.tint
                    cosmicBeams.append(CosmicBeam(
                        start: bhCenter,
                        end: mansionPt,
                        progress: 0.0,
                        life: 1.35,
                        maxLife: 1.35,
                        color: beamColor,
                        isRebirth: false
                    ))
                    baguaRipples.append(BaguaRipple(
                        center: bhCenter,
                        radius: bhEventR * 0.8,
                        maxRadius: outerR * 0.85,
                        life: 1.0,
                        maxLife: 1.0,
                        color: beamColor,
                        trigram: actors[i].theme.baguaTrigram
                    ))
                    for _ in 0..<6 {
                        spawnParticle(at: mansionPt, kind: .star)
                    }
                }

            case .constellation:
                actors[i].visualScale = 0.0
                actors[i].pos = mansionAnchorPoint(for: actors[i].theme, width: size.width, height: size.height)

            case .reborn(let startedAt, let fromPos, let toPos, let duration):
                let rawT = max(0.0, min(1.0, (now - startedAt) / max(0.1, duration)))
                let ease = 1.0 - pow(1.0 - rawT, 3.0)
                actors[i].pos.x = fromPos.x + (toPos.x - fromPos.x) * CGFloat(ease)
                actors[i].pos.y = fromPos.y + (toPos.y - fromPos.y) * CGFloat(ease)
                actors[i].visualScale = CGFloat(0.18 + 0.82 * ease)
                actors[i].hp = min(actors[i].maxHP, max(10, Int(round(rawT * 100.0))))
                if actors[i].theme == .zodiacDragon {
                    actors[i].dragonMotion.posture = .ascendingSlow
                } else {
                    actors[i].petMotion.posture = .signatureD
                }
                if tickCount % 6 == 0 {
                    spawnParticle(at: CGPoint(x: actors[i].pos.x, y: actors[i].pos.y - 26), kind: .star)
                }
                if rawT >= 1.0 {
                    actors[i].visualScale = 1.0
                    actors[i].hp = actors[i].maxHP
                    actors[i].hopOffset = 14
                    actors[i].cooldownUntil = now + Double.random(in: 3.0...6.0)
                    let rebirthLines = [
                        L("鸿蒙重开，归来！", "Reborn in a new cosmos!"),
                        L("星宿化形，复活！", "Resurrected from stars!"),
                        L("新纪元开启 ~", "New epoch begins ~"),
                        L("又活过来啦！", "Back alive!")
                    ]
                    actors[i].bubbleText = rebirthLines.randomElement()
                    actors[i].bubbleUntil = now + 2.8
                    for _ in 0..<4 {
                        spawnParticle(at: CGPoint(x: actors[i].pos.x, y: actors[i].pos.y - 40), kind: .star)
                    }
                    actors[i].activity = .roaming(target: randomTarget(for: actors[i].theme, in: size), pauseUntil: now + 1.0, celestialGlide: false)
                }
            }

            if case .constellation = actors[i].activity {} else if case .reborn = actors[i].activity {} else {
                actors[i].pos.x = min(max(actors[i].pos.x, 64), size.width - 64)
                actors[i].pos.y = min(max(actors[i].pos.y, 92), size.height - 54)
            }
        }

        for idx in particles.indices.reversed() {
            particles[idx].pos.x += particles[idx].vx * CGFloat(stepFactor)
            particles[idx].pos.y += particles[idx].vy * CGFloat(stepFactor)
            particles[idx].life -= 0.042 * stepFactor
            if particles[idx].life <= 0 {
                particles.remove(at: idx)
            }
        }

        for idx in cosmicBeams.indices.reversed() {
            cosmicBeams[idx].progress = min(1.0, cosmicBeams[idx].progress + dt * 2.4)
            cosmicBeams[idx].life -= dt
            if cosmicBeams[idx].life <= 0 {
                cosmicBeams.remove(at: idx)
            }
        }

        for idx in bigBangShockwaves.indices.reversed() {
            bigBangShockwaves[idx].radius += (bigBangShockwaves[idx].maxRadius - bigBangShockwaves[idx].radius) * CGFloat(min(1.0, dt * 2.6)) + CGFloat(dt * 120.0)
            bigBangShockwaves[idx].life -= dt
            if bigBangShockwaves[idx].life <= 0 {
                bigBangShockwaves.remove(at: idx)
            }
        }

        needsDisplay = true
    }

    private func mansionAnchorPoint(for theme: PixelPetTheme, width w: CGFloat, height h: CGFloat) -> CGPoint {
        let cx = w * 0.5
        let cy = h * 0.535
        let outerR = min(w, h) * 0.39
        let rotation = worldTime * 0.0056
        let idx = PixelPetTheme.allCases.firstIndex(of: theme) ?? 0
        let angle = rotation + (Double(idx) / 12.0) * (.pi * 2.0) - .pi * 0.5
        let r = outerR * 0.82
        return CGPoint(x: cx + CGFloat(cos(angle)) * r, y: cy + CGFloat(sin(angle)) * r)
    }

    private func stepCosmicCycle(dt: Double, stepFactor: Double, now: TimeInterval, size: CGSize) {
        let elapsed = worldTime - cosmicPhaseStartTime
        blackHoleAbsorptionPulse = max(0.0, blackHoleAbsorptionPulse - dt * 1.8)
        bigBangFlashAlpha = max(0.0, bigBangFlashAlpha - CGFloat(dt * 0.85))
        let bhCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.535)
        let maxDiag = hypot(size.width, size.height) * 0.65

        switch cosmicPhase {
        case .calm:
            blackHoleScale += (1.0 - blackHoleScale) * CGFloat(min(1.0, dt * 3.0))
            blackHoleSpinAngle += (-0.16 - blackHoleSpinAngle) * min(1.0, dt * 2.0)
            gravityStrength = 0.0
            if elapsed >= 22.0 {
                cosmicPhase = .expanding
                cosmicPhaseStartTime = worldTime
            }

        case .expanding:
            let t = max(0.0, min(1.0, elapsed / 8.5))
            let smooth = t * t * (3.0 - 2.0 * t)
            blackHoleScale = CGFloat(1.0 + 1.85 * smooth)
            gravityStrength = 0.35 * smooth
            blackHoleSpinAngle += dt * (0.26 + 0.55 * smooth)
            if tickCount % 90 == 0, let idx = actors.indices.randomElement() {
                if actors[idx].bubbleText == nil {
                    actors[idx].bubbleText = [L("归墟在旋转扩大！", "Void is spinning & growing!"), L("黑洞要吞没天地了！", "Black hole is engulfing all!")].randomElement()
                    actors[idx].bubbleUntil = now + 2.2
                }
            }
            if elapsed >= 8.5 {
                cosmicPhase = .singularityPull
                cosmicPhaseStartTime = worldTime
                for i in actors.indices {
                    actors[i].hp = actors[i].maxHP
                    let resist = Double.random(in: 0.78...1.22)
                    actors[i].activity = .fleeing(resistFactor: resist, lastBubbleAt: now - Double.random(in: 0.5...2.2))
                    actors[i].bubbleText = [L("太极吞天，快跑！", "Run from Taiji!"), L("引力爆发啦！", "Gravity surge!"), L("快逃呀！", "Flee!")].randomElement()
                    actors[i].bubbleUntil = now + 2.0
                }
            }

        case .singularityPull:
            let t = max(0.0, min(1.0, elapsed / 9.5))
            let absorbedFrac = Double(absorbedThemes.count) / Double(max(1, actors.count))
            let expansionT = max(t, absorbedFrac)
            blackHoleScale = CGFloat(2.85 + 2.95 * expansionT + blackHoleAbsorptionPulse * 0.18)
            gravityStrength = 0.35 + 0.65 * expansionT
            blackHoleSpinAngle += dt * (0.65 + 0.95 * expansionT)
            var remaining = 0
            for i in actors.indices {
                if case .constellation = actors[i].activity { continue }
                remaining += 1
                if case .fleeing = actors[i].activity {} else {
                    actors[i].activity = .fleeing(resistFactor: Double.random(in: 0.85...1.15), lastBubbleAt: now)
                }
            }
            if remaining == 0 {
                convergenceStartScale = max(5.6, blackHoleScale)
                cosmicPhase = .convergence
                cosmicPhaseStartTime = worldTime
                for theme in PixelPetTheme.allCases {
                    let mPt = mansionAnchorPoint(for: theme, width: size.width, height: size.height)
                    cosmicBeams.append(CosmicBeam(
                        start: mPt,
                        end: bhCenter,
                        progress: 0.0,
                        life: 3.2,
                        maxLife: 3.2,
                        color: theme.baguaTrigram.tint,
                        isRebirth: false
                    ))
                }
            }

        case .convergence:
            let totalDur = 3.6
            let holdDur = 1.2
            if elapsed < holdDur {
                let ht = elapsed / holdDur
                blackHoleScale = convergenceStartScale + CGFloat(0.25 * sin(ht * .pi))
                blackHoleSpinAngle += dt * (1.4 + 0.8 * ht)
            } else {
                let ct = max(0.0, min(1.0, (elapsed - holdDur) / (totalDur - holdDur)))
                let ease = ct * ct
                blackHoleScale = convergenceStartScale + (0.36 - convergenceStartScale) * CGFloat(ease)
                blackHoleSpinAngle += dt * (2.2 + 1.8 * ct)
            }
            gravityStrength = 1.0
            if elapsed >= totalDur {
                cosmicPhase = .bigBang
                cosmicPhaseStartTime = worldTime
                bigBangFlashAlpha = 0.92
                let ringColors: [NSColor] = [
                    NSColor(calibratedRed: 1.00, green: 0.98, blue: 0.88, alpha: 1.0),
                    NSColor(calibratedRed: 1.00, green: 0.78, blue: 0.28, alpha: 1.0),
                    NSColor(calibratedRed: 0.36, green: 0.88, blue: 1.00, alpha: 1.0),
                    NSColor(calibratedRed: 1.00, green: 0.42, blue: 0.32, alpha: 1.0),
                    NSColor(calibratedRed: 0.44, green: 0.96, blue: 0.72, alpha: 1.0)
                ]
                for (idx, col) in ringColors.enumerated() {
                    bigBangShockwaves.append(BigBangShockwave(
                        radius: CGFloat(14 + idx * 14),
                        maxRadius: maxDiag * CGFloat(1.05 - Double(idx) * 0.06),
                        thickness: CGFloat(10 - idx),
                        life: 2.4 + Double(idx) * 0.22,
                        maxLife: 2.4 + Double(idx) * 0.22,
                        color: col
                    ))
                }
                for _ in 0..<72 {
                    let ang = Double.random(in: 0..<(.pi * 2.0))
                    let spd = CGFloat.random(in: 4.5...16.0)
                    particles.append(WorldParticle(
                        pos: bhCenter,
                        vx: CGFloat(cos(ang)) * spd,
                        vy: CGFloat(sin(ang)) * spd,
                        life: Double.random(in: 1.2...2.2),
                        maxLife: 2.2,
                        kind: Bool.random() ? .star : .spark
                    ))
                }
                baguaRipples.append(BaguaRipple(
                    center: bhCenter,
                    radius: 24,
                    maxRadius: maxDiag * 0.78,
                    life: 1.8,
                    maxLife: 1.8,
                    color: NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.54, alpha: 1.0),
                    trigram: .qian
                ))
            }

        case .bigBang:
            let t = max(0.0, min(1.0, elapsed / 2.2))
            blackHoleScale = CGFloat(0.36 + 0.64 * (1.0 - pow(1.0 - t, 3.0)))
            blackHoleSpinAngle += (-0.16 - blackHoleSpinAngle) * min(1.0, dt * 2.5)
            gravityStrength = 0.0
            if elapsed >= 2.2 {
                cosmicPhase = .rebirth
                cosmicPhaseStartTime = worldTime
                rebirthOrderCursor = 0
            }

        case .rebirth:
            blackHoleScale = 1.0
            blackHoleSpinAngle += (-0.16 - blackHoleSpinAngle) * min(1.0, dt * 2.5)
            gravityStrength = 0.0
            let order = PixelPetTheme.allCases
            let stepInterval: Double = 0.45
            while rebirthOrderCursor < order.count && elapsed >= Double(rebirthOrderCursor) * stepInterval {
                let idx = rebirthOrderCursor
                let theme = order[idx]
                let sb = Self.stemBranchName(forIndex: idx)
                let fromPt = mansionAnchorPoint(for: theme, width: size.width, height: size.height)
                absorbedThemes.remove(theme)
                baguaRipples.append(BaguaRipple(
                    center: fromPt,
                    radius: 14,
                    maxRadius: 110,
                    life: 0.95,
                    maxLife: 0.95,
                    color: theme.baguaTrigram.tint,
                    trigram: theme.baguaTrigram
                ))
                for _ in 0..<8 {
                    spawnParticle(at: fromPt, kind: .star)
                }
                if let actorIdx = actors.firstIndex(where: { $0.theme == theme }) {
                    let toPt = randomTarget(for: theme, in: size)
                    let dur: Double = 1.35
                    actors[actorIdx].pos = fromPt
                    actors[actorIdx].visualScale = 0.18
                    actors[actorIdx].hp = 10
                    actors[actorIdx].bubbleText = L("「\(sb)·\(theme.starMansionTitle)」解封！", "\(sb) Unsealed!")
                    actors[actorIdx].bubbleUntil = now + 2.6
                    actors[actorIdx].activity = .reborn(startedAt: now, fromPos: fromPt, toPos: toPt, duration: dur)
                    cosmicBeams.append(CosmicBeam(
                        start: fromPt,
                        end: toPt,
                        progress: 0.0,
                        life: dur + 0.35,
                        maxLife: dur + 0.35,
                        color: theme.baguaTrigram.tint,
                        isRebirth: true
                    ))
                }
                rebirthOrderCursor += 1
            }
            if rebirthOrderCursor >= order.count && elapsed >= Double(order.count) * stepInterval + 1.8 {
                absorbedThemes.removeAll(keepingCapacity: true)
                cosmicEpoch += 1
                cosmicPhase = .calm
                cosmicPhaseStartTime = worldTime
            }
        }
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
            return (label, NSColor(calibratedRed: 0.72, green: 0.51, blue: 0.16, alpha: 1.0), true)
        }
        let threeHarmonies: [(Set<PixelPetTheme>, String, NSColor)] = [
            ([.zodiacMonkey, .zodiacRat, .zodiacDragon], L("申子辰 · 三合水局", "Water Trine"), NSColor(calibratedRed: 0.16, green: 0.44, blue: 0.50, alpha: 1.0)),
            ([.zodiacTiger, .zodiacHorse, .zodiacDog], L("寅午戌 · 三合火局", "Fire Trine"), NSColor(calibratedRed: 0.76, green: 0.27, blue: 0.19, alpha: 1.0)),
            ([.zodiacSnake, .zodiacRooster, .zodiacOx], L("巳酉丑 · 三合金局", "Metal Trine"), NSColor(calibratedRed: 0.66, green: 0.49, blue: 0.20, alpha: 1.0)),
            ([.zodiacPig, .zodiacRabbit, .zodiacGoat], L("亥卯未 · 三合木局", "Wood Trine"), NSColor(calibratedRed: 0.18, green: 0.48, blue: 0.35, alpha: 1.0))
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
        if exitButtonRect.contains(pt) {
            onRequestClose()
            return
        }
        let now = Date().timeIntervalSince1970
        let bhCenter = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.535)
        let bhClickR = max(56.0, min(bounds.width, bounds.height) * 0.11 * blackHoleScale)
        if hypot(pt.x - bhCenter.x, pt.y - bhCenter.y) <= bhClickR {
            if cosmicPhase == .calm {
                cosmicPhase = .expanding
                cosmicPhaseStartTime = worldTime
                baguaRipples.append(BaguaRipple(
                    center: bhCenter,
                    radius: 20,
                    maxRadius: 180,
                    life: 1.1,
                    maxLife: 1.1,
                    color: NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.42, alpha: 1.0),
                    trigram: .qian
                ))
                needsDisplay = true
                return
            }
        }
        if let idx = actors.firstIndex(where: {
            if case .constellation = $0.activity { return false }
            return hypot($0.pos.x - pt.x, $0.pos.y - pt.y) < 52
        }) {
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

    // MARK: - Gongbi Xuan-Paper Blue-Green Landscape Scroll & 12-Shichen Celestial Astrolabe Renderer

    private var activeStorybookStyle: PetVisualStyle {
        #if DEBUG && !PET_WORLD_SCREENSAVER
        if let motionFixtureStyle { return motionFixtureStyle }
        #endif
        #if !PET_WORLD_SCREENSAVER
        return AppSettings.shared.pixelPetVisualStyle.effectiveStorybookStyle
        #else
        return .inkStorybook
        #endif
    }

    private var activeExpressionMode: DragonExpressionMode {
        #if !PET_WORLD_SCREENSAVER
        return AppSettings.shared.dragonExpressionMode
        #else
        return .auto
        #endif
    }

    private func isDarkShadowScroll(_ style: PetVisualStyle) -> Bool {
        style == .shadowPlay
    }

    private func mineralTint(_ base: NSColor, darkScroll: Bool, alpha: CGFloat = 1.0) -> NSColor {
        let c = base.usingColorSpace(.deviceRGB) ?? base
        if darkScroll {
            let r = min(1.0, c.redComponent * 0.85 + 0.18)
            let g = min(1.0, c.greenComponent * 0.82 + 0.14)
            let b = min(1.0, c.blueComponent * 0.75 + 0.08)
            return NSColor(calibratedRed: r, green: g, blue: b, alpha: alpha)
        } else {
            // Deepen pastel/neon tints toward pine-ink so they read crisply on warm Xuan paper
            let r = c.redComponent * 0.62 + 0.08
            let g = c.greenComponent * 0.60 + 0.11
            let b = c.blueComponent * 0.58 + 0.11
            return NSColor(calibratedRed: r, green: g, blue: b, alpha: alpha)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        #if DEBUG && !PET_WORLD_SCREENSAVER
        let benchmarkStart = motionFixtureCounting ? CACurrentMediaTime() : 0
        defer {
            if benchmarkStart > 0, motionFixtureDrawCosts.count < 50_000 {
                motionFixtureDrawCosts.append((CACurrentMediaTime() - benchmarkStart) * 1000)
            }
        }
        #endif
        #if !PET_WORLD_SCREENSAVER
        let perfStart = DebugLog.isEnabled ? CFAbsoluteTimeGetCurrent() : 0
        defer {
            if perfStart > 0 {
                DebugLog.recordPetWorldFrame(ms: (CFAbsoluteTimeGetCurrent() - perfStart) * 1000.0, actors: actors.count)
            }
        }
        #endif
        autoreleasepool {
            invalidateRenderCachesIfNeeded(style: activeStorybookStyle, expressionMode: activeExpressionMode)
            ctx.saveGState()
            ctx.setShouldAntialias(true)
            ctx.setAllowsAntialiasing(true)
            ctx.interpolationQuality = .high

            let w = bounds.width
            let h = bounds.height

            // 1. Xuan-Paper Gongbi Blue-Green Landscape Scroll + Drifting Auspicious Clouds & Gold-Leaf Motes
            drawCosmicBackdrop(ctx: ctx, width: w, height: h)

            // 2. Rotating Antique-Gold & Pine-Ink Taiji · Later-Heaven Bagua · Four Symbols · 28 Lunar Mansions Astrolabe
            drawStarMansionAstrolabe(ctx: ctx, width: w, height: h)

            // 2.3 Expanding Bagua ink-gold resonance ripples from encounters & clicks
            drawBaguaRipples(ctx: ctx)

            // 2.4 Golden-Cinnabar Ascension & Rebirth Brush Beams
            drawCosmicBeams(ctx: ctx)

            // 2.45 Xuan-Paper & Cinnabar Sealed Zodiac Talisman Cards (宣纸朱砂星宿封印签)
            drawSealedZodiacCards(ctx: ctx, width: w, height: h)

            // 2.5 Mineral-Pigment 三合 / 六合 Celestial Harmony Tethers
            drawZodiacHarmonyLinks(ctx: ctx)

            // 3. Draw All 12 Gongbi Storybook Zodiac Spirits (sorted back-to-front by Y, razor-sharp vector art)
            let sortedActors = actors.sorted { $0.pos.y < $1.pos.y }
            for actor in sortedActors {
                drawActor(actor, ctx: ctx)
            }

            // 4. Draw Smooth Vector Particles (cinnabar hearts, gold-leaf stars, sparks, floating calligraphy numbers)
            for p in particles {
                drawParticle(p, ctx: ctx)
            }

            // 4.5 Golden Lotus & Ink-Wash Rebirth Shockwaves
            drawBigBangEffects(ctx: ctx, width: w, height: h)

            // 5. Floating Xuan-Paper Top Scroll HUD (Primary Screen, hidden in native macOS Screen Saver / preview)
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
        let style = activeStorybookStyle
        if cachedBackdropImage != nil && cachedBackdropSize == targetSize && cachedBackdropStyle == style { return }
        if isGeneratingBackdrop && cachedBackdropSize == targetSize && cachedBackdropStyle == style { return }
        isGeneratingBackdrop = true
        backdropGeneration &+= 1
        let generation = backdropGeneration
        cachedBackdropSize = targetSize
        cachedBackdropStyle = style
        let isDark = isDarkShadowScroll(style)
        let isInk = (style == .inkStorybook)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let img = Self.renderOpaqueBackdropImage(targetSize: targetSize, isDarkShadow: isDark, isInkWash: isInk)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.backdropGeneration == generation else { return }
                self.isGeneratingBackdrop = false
                guard self.timer != nil || self.isScreenSaverMode else { return }
                if self.cachedBackdropSize == targetSize && self.cachedBackdropStyle == style {
                    self.cachedBackdropImage = img
                    self.needsDisplay = true
                }
            }
        }
    }

    /// Renders a high-DPI Xuan-paper Gongbi Blue-Green Landscape Scroll (宣纸青绿山水长卷) with layered mineral peaks,
    /// warm auspicious sun/moon disc, delicate golden scroll frame, and authentic fibrous Xuan-paper grain.
    private nonisolated static func renderOpaqueBackdropImage(
        targetSize: CGSize,
        isDarkShadow: Bool,
        isInkWash: Bool
    ) -> CGImage? {
        let maxW: CGFloat = 1600
        let scale = min(1.0, maxW / max(1, targetSize.width))
        let bw = max(320, Int(ceil(targetSize.width * scale)))
        let bh = max(200, Int(ceil(targetSize.height * scale)))
        let w = CGFloat(bw)
        let h = CGFloat(bh)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: bw,
            height: bh,
            bitsPerComponent: 8,
            bytesPerRow: bw * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // Flip to match top-left origin coordinate space (y=0 at top, y=h at bottom)
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high

        func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
            CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
        }

        // 1. Base Xuan-Paper Sky & Parchment Wash
        let skyColors: [CGColor]
        if isDarkShadow {
            skyColors = [
                rgba(0.11, 0.08, 0.06, 1.0),
                rgba(0.18, 0.12, 0.08, 1.0),
                rgba(0.24, 0.16, 0.10, 1.0),
                rgba(0.14, 0.10, 0.07, 1.0)
            ]
        } else if isInkWash {
            skyColors = [
                rgba(0.86, 0.87, 0.84, 1.0),
                rgba(0.95, 0.93, 0.87, 1.0),
                rgba(0.93, 0.90, 0.82, 1.0),
                rgba(0.87, 0.83, 0.73, 1.0)
            ]
        } else {
            // Signature 弋书大世界 celadon-mist top -> warm Xuan-paper ivory center -> aged parchment ochre base
            skyColors = [
                rgba(0.76, 0.85, 0.81, 1.0),
                rgba(0.94, 0.92, 0.83, 1.0),
                rgba(0.96, 0.93, 0.84, 1.0),
                rgba(0.88, 0.83, 0.69, 1.0)
            ]
        }
        if let grad = CGGradient(colorsSpace: colorSpace, colors: skyColors as CFArray, locations: [0.0, 0.34, 0.72, 1.0]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: w * 0.5, y: 0), end: CGPoint(x: w * 0.5, y: h), options: [])
        }

        // Soft warm center radial radiance behind the astrolabe
        let radialColors: [CGColor] = isDarkShadow
            ? [rgba(0.88, 0.60, 0.25, 0.20), rgba(0.24, 0.14, 0.06, 0.0)]
            : [rgba(0.99, 0.96, 0.88, 0.48), rgba(0.94, 0.89, 0.76, 0.0)]
        if let rGrad = CGGradient(colorsSpace: colorSpace, colors: radialColors as CFArray, locations: [0.0, 1.0]) {
            let c = CGPoint(x: w * 0.5, y: h * 0.50)
            ctx.drawRadialGradient(rGrad, startCenter: c, startRadius: 10, endCenter: c, endRadius: min(w, h) * 0.58, options: [])
        }

        // 2. Auspicious Vermilion-Ochre Sun / Lantern Moon Disc (echoing the reference composition)
        let sunX = w * 0.81
        let sunY = h * 0.21
        let sunR = min(w, h) * 0.082
        let sunHaloColors: [CGColor] = isDarkShadow
            ? [rgba(0.94, 0.64, 0.26, 0.30), rgba(0.94, 0.64, 0.26, 0.0)]
            : [rgba(0.90, 0.56, 0.30, 0.26), rgba(0.90, 0.56, 0.30, 0.0)]
        if let halo = CGGradient(colorsSpace: colorSpace, colors: sunHaloColors as CFArray, locations: [0.0, 1.0]) {
            ctx.drawRadialGradient(halo, startCenter: CGPoint(x: sunX, y: sunY), startRadius: sunR * 0.6, endCenter: CGPoint(x: sunX, y: sunY), endRadius: sunR * 2.5, options: [])
        }
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: sunX - sunR, y: sunY - sunR, width: sunR * 2, height: sunR * 2))
        ctx.clip()
        let sunFill: [CGColor] = isDarkShadow
            ? [rgba(0.96, 0.74, 0.34, 0.88), rgba(0.78, 0.42, 0.16, 0.84)]
            : [rgba(0.92, 0.64, 0.38, 0.72), rgba(0.84, 0.48, 0.28, 0.62)]
        if let sGrad = CGGradient(colorsSpace: colorSpace, colors: sunFill as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(sGrad, start: CGPoint(x: sunX, y: sunY - sunR), end: CGPoint(x: sunX, y: sunY + sunR), options: [])
        }
        ctx.restoreGState()

        // 3. Three Layered Gongbi Blue-Green Landscape Mountain Ranges (青绿远山 / 中峰 / 近岫)
        func drawMountainRange(
            baseYFrac: CGFloat,
            ampFrac: CGFloat,
            freq1: Double,
            freq2: Double,
            phase: Double,
            topColor: CGColor,
            bottomColor: CGColor,
            rimColor: CGColor?
        ) {
            let path = CGMutablePath()
            let steps = 96
            path.move(to: CGPoint(x: 0, y: h))
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let x = CGFloat(t) * w
                // Compose organic gongbi mountain peaks with gentle central valley dip for astrolabe breathing room
                let valleyDip = 0.55 + 0.45 * pow(abs(t - 0.5) * 2.0, 1.35)
                let ridge = (
                    0.50 * sin(t * .pi * freq1 + phase) +
                    0.30 * sin(t * .pi * freq2 + phase * 1.7 + 0.8) +
                    0.20 * cos(t * .pi * (freq1 + freq2) * 0.75 - phase)
                ) * 0.5 + 0.5
                let y = h * baseYFrac - h * ampFrac * CGFloat(ridge * valleyDip)
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.addLine(to: CGPoint(x: w, y: h))
            path.closeSubpath()

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            if let mGrad = CGGradient(colorsSpace: colorSpace, colors: [topColor, bottomColor] as CFArray, locations: [0.0, 1.0]) {
                ctx.drawLinearGradient(
                    mGrad,
                    start: CGPoint(x: 0, y: h * (baseYFrac - ampFrac)),
                    end: CGPoint(x: 0, y: h),
                    options: []
                )
            }
            ctx.restoreGState()

            if let rimColor {
                let rimPath = CGMutablePath()
                for i in 0...steps {
                    let t = Double(i) / Double(steps)
                    let x = CGFloat(t) * w
                    let valleyDip = 0.55 + 0.45 * pow(abs(t - 0.5) * 2.0, 1.35)
                    let ridge = (
                        0.50 * sin(t * .pi * freq1 + phase) +
                        0.30 * sin(t * .pi * freq2 + phase * 1.7 + 0.8) +
                        0.20 * cos(t * .pi * (freq1 + freq2) * 0.75 - phase)
                    ) * 0.5 + 0.5
                    let y = h * baseYFrac - h * ampFrac * CGFloat(ridge * valleyDip)
                    if i == 0 { rimPath.move(to: CGPoint(x: x, y: y)) } else { rimPath.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.saveGState()
                ctx.addPath(rimPath)
                ctx.setStrokeColor(rimColor)
                ctx.setLineWidth(max(1.2, w * 0.0014))
                ctx.strokePath()
                ctx.restoreGState()
            }
        }

        if isDarkShadow {
            drawMountainRange(
                baseYFrac: 0.74, ampFrac: 0.22, freq1: 2.6, freq2: 5.4, phase: 0.5,
                topColor: rgba(0.32, 0.22, 0.14, 0.45), bottomColor: rgba(0.16, 0.11, 0.07, 0.15), rimColor: rgba(0.86, 0.64, 0.30, 0.28)
            )
            drawMountainRange(
                baseYFrac: 0.83, ampFrac: 0.20, freq1: 3.2, freq2: 6.8, phase: 2.1,
                topColor: rgba(0.24, 0.16, 0.10, 0.65), bottomColor: rgba(0.12, 0.08, 0.05, 0.30), rimColor: rgba(0.92, 0.68, 0.32, 0.36)
            )
            drawMountainRange(
                baseYFrac: 0.91, ampFrac: 0.16, freq1: 2.4, freq2: 5.1, phase: 4.0,
                topColor: rgba(0.15, 0.10, 0.07, 0.82), bottomColor: rgba(0.09, 0.06, 0.04, 0.88), rimColor: rgba(0.88, 0.62, 0.26, 0.30)
            )
        } else if isInkWash {
            drawMountainRange(
                baseYFrac: 0.74, ampFrac: 0.22, freq1: 2.6, freq2: 5.4, phase: 0.5,
                topColor: rgba(0.56, 0.62, 0.61, 0.34), bottomColor: rgba(0.91, 0.88, 0.80, 0.08), rimColor: rgba(0.42, 0.48, 0.47, 0.22)
            )
            drawMountainRange(
                baseYFrac: 0.83, ampFrac: 0.20, freq1: 3.2, freq2: 6.8, phase: 2.1,
                topColor: rgba(0.38, 0.45, 0.45, 0.44), bottomColor: rgba(0.86, 0.82, 0.72, 0.14), rimColor: rgba(0.76, 0.62, 0.34, 0.30)
            )
            drawMountainRange(
                baseYFrac: 0.92, ampFrac: 0.15, freq1: 2.4, freq2: 5.1, phase: 4.0,
                topColor: rgba(0.24, 0.31, 0.32, 0.54), bottomColor: rgba(0.84, 0.79, 0.67, 0.25), rimColor: rgba(0.78, 0.64, 0.36, 0.28)
            )
        } else {
            // Far celadon mist peaks
            drawMountainRange(
                baseYFrac: 0.74, ampFrac: 0.22, freq1: 2.6, freq2: 5.4, phase: 0.5,
                topColor: rgba(0.49, 0.68, 0.64, 0.36), bottomColor: rgba(0.93, 0.90, 0.80, 0.08), rimColor: rgba(0.76, 0.63, 0.34, 0.26)
            )
            // Mid malachite-teal mineral ridges
            drawMountainRange(
                baseYFrac: 0.83, ampFrac: 0.20, freq1: 3.2, freq2: 6.8, phase: 2.1,
                topColor: rgba(0.27, 0.49, 0.49, 0.52), bottomColor: rgba(0.86, 0.83, 0.71, 0.16), rimColor: rgba(0.82, 0.66, 0.32, 0.38)
            )
            // Near pine-jade foothills
            drawMountainRange(
                baseYFrac: 0.92, ampFrac: 0.15, freq1: 2.4, freq2: 5.1, phase: 4.0,
                topColor: rgba(0.17, 0.36, 0.38, 0.62), bottomColor: rgba(0.84, 0.79, 0.65, 0.24), rimColor: rgba(0.84, 0.67, 0.34, 0.32)
            )
        }

        // 4. Soft Golden Valley Mist Wash across lower horizon
        let mistColors: [CGColor] = isDarkShadow
            ? [rgba(0.28, 0.18, 0.10, 0.0), rgba(0.28, 0.18, 0.10, 0.28), rgba(0.14, 0.09, 0.06, 0.0)]
            : [rgba(0.96, 0.93, 0.84, 0.0), rgba(0.96, 0.93, 0.84, 0.58), rgba(0.92, 0.87, 0.74, 0.18)]
        if let mistGrad = CGGradient(colorsSpace: colorSpace, colors: mistColors as CFArray, locations: [0.0, 0.52, 1.0]) {
            ctx.drawLinearGradient(mistGrad, start: CGPoint(x: 0, y: h * 0.68), end: CGPoint(x: 0, y: h), options: [])
        }

        // 5. Delicate Antique-Gold Scroll Framing Border (画卷金边)
        let inset = max(12, min(w, h) * 0.018)
        let outerFrame = CGRect(x: inset, y: inset, width: w - inset * 2, height: h - inset * 2)
        let innerFrame = outerFrame.insetBy(dx: 5, dy: 5)
        let frameCol = isDarkShadow ? rgba(0.86, 0.66, 0.30, 0.30) : rgba(0.72, 0.55, 0.26, 0.34)
        ctx.setStrokeColor(frameCol)
        ctx.setLineWidth(1.2)
        ctx.stroke(outerFrame)
        ctx.setStrokeColor(isDarkShadow ? rgba(0.86, 0.66, 0.30, 0.18) : rgba(0.72, 0.55, 0.26, 0.18))
        ctx.setLineWidth(0.75)
        ctx.stroke(innerFrame)

        // 6. Fibrous Xuan-Paper Grain Overlay across entire scroll
        if let grain = XuanPaperTexture.sharedGrainImage {
            ctx.saveGState()
            ctx.setAlpha(isDarkShadow ? 0.26 : 0.42)
            ctx.setBlendMode(isDarkShadow ? .softLight : .multiply)
            let tileSide: CGFloat = 256
            var ty: CGFloat = 0
            while ty < h {
                var tx: CGFloat = 0
                while tx < w {
                    ctx.draw(grain, in: CGRect(x: tx, y: ty, width: tileSide, height: tileSide))
                    tx += tileSide
                }
                ty += tileSide
            }
            ctx.restoreGState()
        }

        return ctx.makeImage()
    }

    private func drawCosmicBackdrop(ctx: CGContext, width w: CGFloat, height h: CGFloat) {
        let style = activeStorybookStyle
        let darkScroll = isDarkShadowScroll(style)
        let targetSize = CGSize(width: max(1, floor(w)), height: max(1, floor(h)))
        if let backdrop = cachedBackdropImage, cachedBackdropSize == targetSize, cachedBackdropStyle == style {
            ctx.saveGState()
            ctx.interpolationQuality = .high
            // Flip CTM back to bottom-up for CGImage drawing inside isFlipped NSView
            ctx.translateBy(x: 0, y: h)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(backdrop, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
        } else {
            pregenerateBackdropIfNeeded(width: w, height: h)
            let fallback = darkScroll
                ? NSColor(calibratedRed: 0.15, green: 0.10, blue: 0.07, alpha: 1.0)
                : NSColor(calibratedRed: 0.94, green: 0.91, blue: 0.82, alpha: 1.0)
            ctx.setFillColor(fallback.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }

        // Gentle drifting ink-gold atmospheric wash (四时气韵流转)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let tintCol: [CGFloat] = darkScroll
            ? [0.88, 0.62, 0.24, 0.08]
            : [0.30, 0.56, 0.52, 0.055]
        let washColors = [
            CGColor(colorSpace: colorSpace, components: tintCol)!,
            CGColor(colorSpace: colorSpace, components: [tintCol[0], tintCol[1], tintCol[2], 0.0])!
        ] as CFArray
        if let washGrad = CGGradient(colorsSpace: colorSpace, colors: washColors, locations: [0.0, 1.0]) {
            let driftX = w * (0.5 + 0.16 * CGFloat(cos(worldTime * 0.14)))
            let driftY = h * (0.44 + 0.10 * CGFloat(sin(worldTime * 0.11)))
            ctx.drawRadialGradient(washGrad, startCenter: CGPoint(x: driftX, y: driftY), startRadius: 10, endCenter: CGPoint(x: driftX, y: driftY), endRadius: max(w, h) * 0.55, options: [])
        }

        // Drifting Xuan-Paper Auspicious Clouds (流动宣纸祥云 — cached CGImage sprite)
        ctx.saveGState()
        let cloudScaleBase = max(0.55, min(1.35, min(w, h) / 760.0))
        let cloudDefs: [(x0: CGFloat, yFrac: CGFloat, speed: Double, scale: CGFloat, alpha: CGFloat)] = [
            (0.14, 0.16, 4.8, 1.15, 0.72),
            (0.46, 0.12, 3.2, 0.88, 0.58),
            (0.80, 0.23, 4.1, 1.22, 0.76),
            (0.24, 0.76, 5.4, 1.05, 0.64),
            (0.74, 0.81, 3.9, 1.18, 0.68),
            (0.52, 0.88, 4.6, 0.92, 0.54)
        ]
        let cloudImg = cachedCloudSprite(for: style)
        for c in cloudDefs {
            let span = w + 260
            let rawX = (c.x0 * w + CGFloat(worldTime * c.speed)).truncatingRemainder(dividingBy: span)
            let cx = rawX < -130 ? rawX + span : (rawX > w + 130 ? rawX - span : rawX)
            let cy = c.yFrac * h + CGFloat(sin(worldTime * 0.35 + Double(c.x0) * 6.0)) * 5.0
            let s = c.scale * cloudScaleBase
            let alpha = darkScroll ? c.alpha * 0.55 : c.alpha
            if let cloudImg {
                let rect = CGRect(x: cx - 70.0 * s, y: cy - 38.0 * s, width: 140.0 * s, height: 64.0 * s)
                ctx.saveGState()
                ctx.setAlpha(alpha)
                ctx.translateBy(x: rect.minX, y: rect.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(cloudImg, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
                ctx.restoreGState()
            } else {
                StorybookPetRenderer.drawXuanCloud(ctx, cx: cx, cy: cy, scale: s, style: style, alpha: alpha)
            }
        }
        ctx.restoreGState()

        // Delicate horizontal golden scroll cloud-lines (工笔金线云丝)
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setLineCap(.round)
        let ribbonColor = darkScroll
            ? NSColor(calibratedRed: 0.92, green: 0.70, blue: 0.32, alpha: 0.09)
            : NSColor(calibratedRed: 0.74, green: 0.57, blue: 0.26, alpha: 0.11)
        ctx.setStrokeColor(ribbonColor.cgColor)
        ctx.setLineWidth(1.4)
        for idx in 0..<3 {
            let yBase = h * (0.24 + CGFloat(idx) * 0.27)
            let path = CGMutablePath()
            let steps = 20
            for sIdx in 0...steps {
                let t = CGFloat(sIdx) / CGFloat(steps)
                let px = t * w
                let wave = sin(Double(t) * .pi * 2.4 + worldTime * (0.24 + Double(idx) * 0.06) + Double(idx)) * 12.0
                let pt = CGPoint(x: px, y: yBase + CGFloat(wave))
                if sIdx == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.addPath(path)
            ctx.strokePath()
        }
        ctx.restoreGState()

        // Floating Gold-Leaf Dust Motes (浮金微尘 — replaces pixel stars & fireflies)
        if !fireflies.isEmpty {
            ctx.saveGState()
            ctx.setShouldAntialias(true)
            let goldCore = darkScroll
                ? NSColor(calibratedRed: 1.00, green: 0.84, blue: 0.44, alpha: 1.0)
                : NSColor(calibratedRed: 0.80, green: 0.60, blue: 0.22, alpha: 1.0)
            for f in fireflies {
                let pulse = 0.28 + 0.72 * (0.5 + 0.5 * sin(worldTime * 1.9 + f.phase))
                let fx = f.xFrac * w
                let fy = f.yFrac * h
                let glowR = f.radius * 2.6
                ctx.setFillColor(goldCore.withAlphaComponent(CGFloat(pulse * (darkScroll ? 0.22 : 0.16))).cgColor)
                ctx.fillEllipse(in: CGRect(x: fx - glowR, y: fy - glowR, width: glowR * 2, height: glowR * 2))
                ctx.setFillColor(goldCore.withAlphaComponent(CGFloat(pulse * (darkScroll ? 0.82 : 0.62))).cgColor)
                ctx.fillEllipse(in: CGRect(x: fx - f.radius * 0.5, y: fy - f.radius * 0.5, width: f.radius, height: f.radius))
            }
            ctx.restoreGState()
        }

        // Graceful Golden Brush Comets (流金星迹)
        if !shootingStars.isEmpty {
            ctx.saveGState()
            ctx.setShouldAntialias(true)
            ctx.setLineCap(.round)
            let cometCol = darkScroll
                ? NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.48, alpha: 1.0)
                : NSColor(calibratedRed: 0.78, green: 0.56, blue: 0.20, alpha: 1.0)
            for m in shootingStars {
                let alpha = CGFloat(max(0, min(1, m.life / m.maxLife)))
                let tailX = m.x - m.vx * 5.2
                let tailY = m.y - m.vy * 5.2
                ctx.setStrokeColor(cometCol.withAlphaComponent(alpha * 0.70).cgColor)
                ctx.setLineWidth(1.8)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: tailX, y: tailY))
                ctx.addLine(to: CGPoint(x: m.x, y: m.y))
                ctx.strokePath()
                ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.95, blue: 0.78, alpha: alpha).cgColor)
                ctx.fillEllipse(in: CGRect(x: m.x - 2.2, y: m.y - 2.2, width: 4.4, height: 4.4))
            }
            ctx.restoreGState()
        }
    }

    private func drawStarMansionAstrolabe(ctx: CGContext, width w: CGFloat, height h: CGFloat) {
        let cx = w * 0.5
        let cy = h * 0.535
        let outerR = min(w, h) * 0.39
        let innerR = outerR * 0.64
        let coreR = outerR * 0.25
        guard outerR > 90 else { return }

        let style = activeStorybookStyle
        let darkScroll = isDarkShadowScroll(style)
        let rotation = worldTime * 0.0056
        let zodiacOrder = PixelPetTheme.allCases

        let inkLine = darkScroll
            ? NSColor(calibratedRed: 0.90, green: 0.74, blue: 0.42, alpha: 0.24)
            : NSColor(calibratedRed: 0.16, green: 0.30, blue: 0.32, alpha: 0.20)
        let goldDash = darkScroll
            ? NSColor(calibratedRed: 0.96, green: 0.78, blue: 0.38, alpha: 0.32)
            : NSColor(calibratedRed: 0.72, green: 0.54, blue: 0.22, alpha: 0.34)
        let octLine = darkScroll
            ? NSColor(calibratedRed: 0.92, green: 0.76, blue: 0.40, alpha: 0.28)
            : NSColor(calibratedRed: 0.68, green: 0.50, blue: 0.20, alpha: 0.30)

        // Determine which zodiac sectors are currently resonating
        var activeResonance = absorbedThemes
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

        // Subtle parchment medallion wash inside astrolabe
        let discFill = darkScroll
            ? NSColor(calibratedRed: 0.16, green: 0.11, blue: 0.07, alpha: 0.24)
            : NSColor(calibratedRed: 0.98, green: 0.95, blue: 0.87, alpha: 0.32)
        ctx.setFillColor(discFill.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - outerR, y: cy - outerR, width: outerR * 2, height: outerR * 2))

        // Concentric celestial ecliptic & equatorial rings (黄道圈 / 赤道圈)
        ctx.setStrokeColor(inkLine.cgColor)
        ctx.setLineWidth(1.15)
        ctx.strokeEllipse(in: CGRect(x: cx - outerR, y: cy - outerR, width: outerR * 2, height: outerR * 2))
        ctx.strokeEllipse(in: CGRect(x: cx - innerR, y: cy - innerR, width: innerR * 2, height: innerR * 2))

        // Four Symbols outer quadrant mineral arcs (四象星域：玄武/青龙/朱雀/白虎)
        let fourSymbols: [(start: Double, end: Double, color: NSColor)] = [
            (-.pi * 0.75, -.pi * 0.25, NSColor(calibratedRed: 0.18, green: 0.42, blue: 0.56, alpha: 0.42)),
            (-.pi * 0.25,  .pi * 0.25, NSColor(calibratedRed: 0.18, green: 0.50, blue: 0.42, alpha: 0.42)),
            ( .pi * 0.25,  .pi * 0.75, NSColor(calibratedRed: 0.76, green: 0.30, blue: 0.22, alpha: 0.42)),
            ( .pi * 0.75,  .pi * 1.25, NSColor(calibratedRed: 0.68, green: 0.52, blue: 0.24, alpha: 0.42))
        ]
        let quadR = outerR * 1.028
        for q in fourSymbols {
            ctx.setStrokeColor(q.color.cgColor)
            ctx.setLineWidth(2.0)
            ctx.beginPath()
            ctx.addArc(center: CGPoint(x: cx, y: cy), radius: quadR, startAngle: CGFloat(rotation + q.start + 0.04), endAngle: CGFloat(rotation + q.end - 0.04), clockwise: false)
            ctx.strokePath()
        }

        ctx.saveGState()
        ctx.setLineDash(phase: CGFloat(worldTime * 2.5), lengths: [5, 6])
        ctx.setStrokeColor(goldDash.cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: CGRect(x: cx - coreR, y: cy - coreR, width: coreR * 2, height: coreR * 2))
        let midR = (outerR + innerR) * 0.5
        ctx.strokeEllipse(in: CGRect(x: cx - midR, y: cy - midR, width: midR * 2, height: midR * 2))
        ctx.restoreGState()

        // --- 1. Central Gongbi Ink-Gold Taiji Astrolabe Core (水墨太极归墟星核) ---
        let hasRipplePulse = (!baguaRipples.isEmpty ? 0.8 : 0.0) + blackHoleAbsorptionPulse
        drawBlackHoleSingularity(
            ctx: ctx,
            cx: cx,
            cy: cy,
            coreR: coreR,
            tilt: blackHoleSpinAngle,
            pulse: hasRipplePulse,
            scaleFactor: blackHoleScale,
            gravity: gravityStrength,
            isConverging: cosmicPhase == .convergence
        )

        // --- 2. Later-Heaven Bagua Octagonal Compass (后天八卦阵盘) ---
        let octR = innerR * 0.95
        ctx.setStrokeColor(octLine.cgColor)
        ctx.setLineWidth(1.05)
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
        let yaoThick = max(1.8, outerR * 0.0085)
        for trigram in BaguaTrigram.allCases {
            let trigramAngle = rotation + (trigram.branchSectorCenter / 12.0) * (.pi * 2.0) - .pi * 0.5
            let isActive = activeBagua.contains(trigram)
            let isCurrentShichen = (trigram == currentShichenTrigram)
            let nx = CGFloat(cos(trigramAngle))
            let ny = CGFloat(sin(trigramAngle))
            let tx = -ny
            let ty = nx
            let mTint = mineralTint(trigram.tint, darkScroll: darkScroll)

            if isActive {
                let rayAlpha: CGFloat = isCurrentShichen ? 0.16 : 0.24
                ctx.setStrokeColor(mTint.withAlphaComponent(rayAlpha).cgColor)
                ctx.setLineWidth(isCurrentShichen ? 1.4 : 2.0)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: cx + nx * (coreR * 1.05), y: cy + ny * (coreR * 1.05)))
                ctx.addLine(to: CGPoint(x: cx + nx * (outerR * 0.90), y: cy + ny * (outerR * 0.90)))
                ctx.strokePath()
            }

            let barColor = isActive
                ? mTint.withAlphaComponent(0.82)
                : (darkScroll
                    ? NSColor(calibratedRed: 0.88, green: 0.74, blue: 0.44, alpha: 0.34)
                    : NSColor(calibratedRed: 0.18, green: 0.32, blue: 0.34, alpha: 0.34))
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

        // --- 3. 12 Earthly Branches sectors + 28-Mansion constellation asterisms ---
        for (idx, theme) in zodiacOrder.enumerated() {
            let baseAngle = rotation + (Double(idx) / 12.0) * (.pi * 2.0) - .pi * 0.5
            let boundaryAngle = baseAngle - (.pi / 12.0)

            // Radial sector divider line
            ctx.setStrokeColor(inkLine.withAlphaComponent(0.14).cgColor)
            ctx.setLineWidth(0.85)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx + CGFloat(cos(boundaryAngle)) * innerR, y: cy + CGFloat(sin(boundaryAngle)) * innerR))
            ctx.addLine(to: CGPoint(x: cx + CGFloat(cos(boundaryAngle)) * outerR, y: cy + CGFloat(sin(boundaryAngle)) * outerR))
            ctx.strokePath()

            let isAbsorbed = absorbedThemes.contains(theme)
            let isResonating = activeResonance.contains(theme)
            let mTint = mineralTint(theme.baguaTrigram.tint, darkScroll: darkScroll)
            let starLineColor: NSColor
            let starDotColor: NSColor
            if isAbsorbed {
                starLineColor = NSColor(calibratedRed: 0.76, green: 0.28, blue: 0.20, alpha: 0.88)
                starDotColor = NSColor(calibratedRed: 0.84, green: 0.62, blue: 0.22, alpha: 1.0)
            } else if isResonating {
                starLineColor = darkScroll
                    ? NSColor(calibratedRed: 0.98, green: 0.82, blue: 0.40, alpha: 0.72)
                    : NSColor(calibratedRed: 0.72, green: 0.50, blue: 0.16, alpha: 0.65)
                starDotColor = NSColor(calibratedRed: 0.76, green: 0.28, blue: 0.20, alpha: 0.90)
            } else {
                starLineColor = darkScroll
                    ? NSColor(calibratedRed: 0.88, green: 0.74, blue: 0.44, alpha: 0.28)
                    : NSColor(calibratedRed: 0.18, green: 0.34, blue: 0.36, alpha: 0.26)
                starDotColor = darkScroll
                    ? NSColor(calibratedRed: 0.96, green: 0.84, blue: 0.54, alpha: 0.58)
                    : NSColor(calibratedRed: 0.66, green: 0.48, blue: 0.20, alpha: 0.58)
            }

            let asterism = Self.mansionAsterism(for: theme)
            let starPts: [CGPoint] = asterism.stars.map { (dAng, rFactor) in
                let a = baseAngle + dAng
                let rr = outerR * rFactor
                return CGPoint(x: cx + CGFloat(cos(a)) * rr, y: cy + CGFloat(sin(a)) * rr)
            }

            if isAbsorbed {
                let mCenter = CGPoint(x: cx + CGFloat(cos(baseAngle)) * (outerR * 0.82), y: cy + CGFloat(sin(baseAngle)) * (outerR * 0.82))
                let pulseGlow = CGFloat(0.18 + 0.08 * sin(worldTime * 4.5 + Double(idx)))
                ctx.setFillColor(mTint.withAlphaComponent(pulseGlow).cgColor)
                ctx.fillEllipse(in: CGRect(x: mCenter.x - 32, y: mCenter.y - 32, width: 64, height: 64))
            }

            ctx.setStrokeColor(starLineColor.cgColor)
            ctx.setLineWidth(isAbsorbed ? 1.8 : (isResonating ? 1.3 : 0.85))
            ctx.beginPath()
            for (s0, s1) in asterism.edges {
                guard starPts.indices.contains(s0), starPts.indices.contains(s1) else { continue }
                ctx.move(to: starPts[s0])
                ctx.addLine(to: starPts[s1])
            }
            ctx.strokePath()

            for (starIdx, p) in starPts.enumerated() {
                let isPrimaryStar = (starIdx == 0)
                let dotR: CGFloat = isAbsorbed ? (isPrimaryStar ? 3.4 : 2.5) : (isResonating ? (isPrimaryStar ? 2.8 : 2.1) : (isPrimaryStar ? 2.1 : 1.5))
                ctx.setFillColor(starDotColor.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - dotR, y: p.y - dotR, width: dotR * 2, height: dotR * 2))
                if isAbsorbed && isPrimaryStar {
                    ctx.setStrokeColor(starDotColor.withAlphaComponent(0.65).cgColor)
                    ctx.setLineWidth(1.0)
                    ctx.strokeEllipse(in: CGRect(x: p.x - dotR * 2.0, y: p.y - dotR * 2.0, width: dotR * 4.0, height: dotR * 4.0))
                }
            }

            if !isPreview && outerR >= 180 && !isAbsorbed {
                let (attr, sz) = cachedMansionLabel(for: theme, resonating: isResonating)
                let lr = outerR + 18
                let lx = floor(cx + CGFloat(cos(baseAngle)) * lr - sz.width * 0.5)
                let ly = floor(cy + CGFloat(sin(baseAngle)) * lr - sz.height * 0.5)
                attr.draw(at: NSPoint(x: lx, y: ly))
            }
        }

        ctx.restoreGState()
    }

    /// Renders a smooth Gongbi Ink-Wash & Antique-Gold Taiji Celestial Core (水墨太极归墟星核),
    /// expanding into swirling golden ink-wash vortex ribbons during cosmic singularity phases.
    private func drawBlackHoleSingularity(
        ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        coreR: CGFloat,
        tilt: Double,
        pulse: Double,
        scaleFactor: CGFloat = 1.0,
        gravity: Double = 0.0,
        isConverging: Bool = false
    ) {
        let darkScroll = isDarkShadowScroll(activeStorybookStyle)
        let r = coreR * 0.66 * scaleFactor
        guard r > 4 else { return }
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        ctx.saveGState()
        ctx.setShouldAntialias(true)

        // 1. Outer soft ink-gold aura halo
        let haloR = r * (1.85 + CGFloat(min(0.6, pulse * 0.2 + gravity * 0.35)))
        let haloColors: [CGColor] = darkScroll
            ? [
                CGColor(colorSpace: colorSpace, components: [0.94, 0.72, 0.30, 0.28])!,
                CGColor(colorSpace: colorSpace, components: [0.76, 0.36, 0.16, 0.10])!,
                CGColor(colorSpace: colorSpace, components: [0.76, 0.36, 0.16, 0.0])!
            ]
            : [
                CGColor(colorSpace: colorSpace, components: [0.78, 0.60, 0.26, 0.24])!,
                CGColor(colorSpace: colorSpace, components: [0.18, 0.36, 0.38, 0.10])!,
                CGColor(colorSpace: colorSpace, components: [0.18, 0.36, 0.38, 0.0])!
            ]
        if let hGrad = CGGradient(colorsSpace: colorSpace, colors: haloColors as CFArray, locations: [0.0, 0.52, 1.0]) {
            ctx.drawRadialGradient(hGrad, startCenter: CGPoint(x: cx, y: cy), startRadius: r * 0.5, endCenter: CGPoint(x: cx, y: cy), endRadius: haloR, options: [])
        }

        // 2. Rotating Antique-Gold & Pine-Ink Taiji Medallion (工笔太极阴阳鱼)
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.rotate(by: CGFloat(tilt + worldTime * (0.28 + gravity * 1.4)))

        let yangFill = darkScroll
            ? NSColor(calibratedRed: 0.94, green: 0.86, blue: 0.68, alpha: 0.92).cgColor
            : NSColor(calibratedRed: 0.97, green: 0.94, blue: 0.85, alpha: 0.94).cgColor
        let yinFill = darkScroll
            ? NSColor(calibratedRed: 0.14, green: 0.22, blue: 0.24, alpha: 0.94).cgColor
            : NSColor(calibratedRed: 0.16, green: 0.31, blue: 0.33, alpha: 0.88).cgColor
        let goldRim = NSColor(calibratedRed: 0.78, green: 0.58, blue: 0.24, alpha: 0.92).cgColor

        // Outer circle base (Yang half)
        ctx.setFillColor(yangFill)
        ctx.fillEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))

        // Yin S-curve half
        let yinPath = CGMutablePath()
        yinPath.addArc(center: .zero, radius: r, startAngle: -.pi * 0.5, endAngle: .pi * 0.5, clockwise: false)
        yinPath.addArc(center: CGPoint(x: 0, y: r * 0.5), radius: r * 0.5, startAngle: .pi * 0.5, endAngle: -.pi * 0.5, clockwise: true)
        yinPath.addArc(center: CGPoint(x: 0, y: -r * 0.5), radius: r * 0.5, startAngle: .pi * 0.5, endAngle: -.pi * 0.5, clockwise: false)
        yinPath.closeSubpath()
        ctx.addPath(yinPath)
        ctx.setFillColor(yinFill)
        ctx.fillPath()

        // Yin & Yang eyes
        let eyeR = r * 0.15
        ctx.setFillColor(yangFill)
        ctx.fillEllipse(in: CGRect(x: -eyeR, y: -r * 0.5 - eyeR, width: eyeR * 2, height: eyeR * 2))
        ctx.setFillColor(yinFill)
        ctx.fillEllipse(in: CGRect(x: -eyeR, y: r * 0.5 - eyeR, width: eyeR * 2, height: eyeR * 2))

        // Double antique-gold astrolabe rim
        ctx.setStrokeColor(goldRim)
        ctx.setLineWidth(max(1.5, r * 0.045))
        ctx.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))

        let outerRingR = r * 1.14
        ctx.setStrokeColor(NSColor(calibratedRed: 0.78, green: 0.58, blue: 0.24, alpha: 0.55).cgColor)
        ctx.setLineWidth(1.1)
        ctx.strokeEllipse(in: CGRect(x: -outerRingR, y: -outerRingR, width: outerRingR * 2, height: outerRingR * 2))

        // 12 compass tick marks around outer ring
        for t in 0..<12 {
            let a = (Double(t) / 12.0) * (.pi * 2.0)
            let p0 = CGPoint(x: CGFloat(cos(a)) * (r * 1.06), y: CGFloat(sin(a)) * (r * 1.06))
            let p1 = CGPoint(x: CGFloat(cos(a)) * (r * 1.22), y: CGFloat(sin(a)) * (r * 1.22))
            ctx.beginPath()
            ctx.move(to: p0)
            ctx.addLine(to: p1)
            ctx.strokePath()
        }

        ctx.restoreGState()
        ctx.restoreGState()
    }

    private func drawCosmicBeams(ctx: CGContext) {
        guard !cosmicBeams.isEmpty else { return }
        let darkScroll = isDarkShadowScroll(activeStorybookStyle)
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setLineCap(.round)
        for beam in cosmicBeams {
            let alpha = CGFloat(max(0.0, min(1.0, beam.life / beam.maxLife)))
            let curEnd = CGPoint(
                x: beam.start.x + (beam.end.x - beam.start.x) * CGFloat(beam.progress),
                y: beam.start.y + (beam.end.y - beam.start.y) * CGFloat(beam.progress)
            )
            let bCol = mineralTint(beam.color, darkScroll: darkScroll)
            ctx.setStrokeColor(bCol.withAlphaComponent(alpha * 0.30).cgColor)
            ctx.setLineWidth(7.0)
            ctx.beginPath()
            ctx.move(to: beam.start)
            ctx.addLine(to: curEnd)
            ctx.strokePath()

            ctx.setStrokeColor(NSColor(calibratedRed: 0.86, green: 0.64, blue: 0.24, alpha: alpha * 0.90).cgColor)
            ctx.setLineWidth(2.2)
            ctx.beginPath()
            ctx.move(to: beam.start)
            ctx.addLine(to: curEnd)
            ctx.strokePath()

            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.96, blue: 0.82, alpha: alpha).cgColor)
            ctx.fillEllipse(in: CGRect(x: curEnd.x - 4.5, y: curEnd.y - 4.5, width: 9, height: 9))
        }
        ctx.restoreGState()
    }

    private func drawBigBangEffects(ctx: CGContext, width w: CGFloat, height h: CGFloat) {
        let cx = w * 0.5
        let cy = h * 0.535
        let darkScroll = isDarkShadowScroll(activeStorybookStyle)
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        for wave in bigBangShockwaves {
            let alpha = CGFloat(max(0.0, min(1.0, wave.life / wave.maxLife)))
            let col = mineralTint(wave.color, darkScroll: darkScroll)
            ctx.setStrokeColor(col.withAlphaComponent(alpha * 0.55).cgColor)
            ctx.setLineWidth(max(2.5, wave.thickness * 0.7))
            ctx.strokeEllipse(in: CGRect(x: cx - wave.radius, y: cy - wave.radius, width: wave.radius * 2, height: wave.radius * 2))

            let innerR = max(0, wave.radius - 7)
            ctx.setStrokeColor(NSColor(calibratedRed: 0.88, green: 0.68, blue: 0.28, alpha: alpha * 0.85).cgColor)
            ctx.setLineWidth(1.6)
            ctx.strokeEllipse(in: CGRect(x: cx - innerR, y: cy - innerR, width: innerR * 2, height: innerR * 2))
        }
        if bigBangFlashAlpha > 0.01 {
            ctx.setFillColor(NSColor(calibratedRed: 0.99, green: 0.96, blue: 0.86, alpha: bigBangFlashAlpha).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        ctx.restoreGState()
    }

    private func drawSealedZodiacCards(ctx: CGContext, width w: CGFloat, height h: CGFloat) {
        guard !absorbedThemes.isEmpty, !isPreview else { return }
        let cx = w * 0.5
        let cy = h * 0.535
        let outerR = min(w, h) * 0.39
        guard outerR >= 140 else { return }

        let style = activeStorybookStyle
        let darkScroll = isDarkShadowScroll(style)
        let rotation = worldTime * 0.0056
        let zodiacOrder = PixelPetTheme.allCases
        let cardW: CGFloat = 76
        let cardH: CGFloat = 96
        let topClearance: CGFloat = (isPrimary && !isScreenSaverMode) ? 72 : 12

        ctx.saveGState()
        ctx.setShouldAntialias(true)
        for (idx, theme) in zodiacOrder.enumerated() {
            guard absorbedThemes.contains(theme) else { continue }
            let baseAngle = rotation + (Double(idx) / 12.0) * (.pi * 2.0) - .pi * 0.5
            let cardR = outerR * 0.98
            let rawX = cx + CGFloat(cos(baseAngle)) * cardR
            let rawY = cy + CGFloat(sin(baseAngle)) * cardR
            let cardX = floor(min(max(rawX - cardW * 0.5, 10), w - cardW - 10))
            let cardY = floor(min(max(rawY - cardH * 0.5, topClearance), h - cardH - 10))
            let cardRect = CGRect(x: cardX, y: cardY, width: cardW, height: cardH)

            let isNextUnseal = (cosmicPhase == .rebirth && idx == rebirthOrderCursor)
            let pulse = 0.76 + 0.24 * sin(worldTime * (isNextUnseal ? 9.0 : 3.8) + Double(idx))

            // Xuan-paper talisman card body with lightweight two-pass elevation halo (avoids per-frame CPU Gaussian blur)
            ctx.saveGState()
            let shadowRect = cardRect.offsetBy(dx: 0, dy: 2).insetBy(dx: -1.5, dy: -1.5)
            NSColor(calibratedRed: 0.14, green: 0.18, blue: 0.16, alpha: 0.14).setFill()
            NSBezierPath(roundedRect: shadowRect, xRadius: 9.5, yRadius: 9.5).fill()
            let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 8, yRadius: 8)
            let fillCol = darkScroll
                ? NSColor(calibratedRed: 0.20, green: 0.14, blue: 0.09, alpha: 0.96)
                : NSColor(calibratedRed: 0.98, green: 0.95, blue: 0.88, alpha: 0.97)
            fillCol.setFill()
            cardPath.fill()
            ctx.restoreGState()

            let borderCol = isNextUnseal
                ? NSColor(calibratedRed: 0.82, green: 0.30, blue: 0.22, alpha: 1.0)
                : NSColor(calibratedRed: 0.76, green: 0.58, blue: 0.26, alpha: CGFloat(pulse))
            let outerBorder = NSBezierPath(roundedRect: cardRect.insetBy(dx: 0.75, dy: 0.75), xRadius: 8, yRadius: 8)
            borderCol.setStroke()
            outerBorder.lineWidth = isNextUnseal ? 2.0 : 1.3
            outerBorder.stroke()

            let innerBorder = NSBezierPath(roundedRect: cardRect.insetBy(dx: 3.5, dy: 3.5), xRadius: 5, yRadius: 5)
            NSColor(calibratedRed: 0.76, green: 0.58, blue: 0.26, alpha: 0.34).setStroke()
            innerBorder.lineWidth = 0.75
            innerBorder.stroke()

            // Portrait recess & native Gongbi zodiac portrait
            let portRect = CGRect(x: cardX + 7, y: cardY + 21, width: cardW - 14, height: 52)
            let portBg = NSBezierPath(roundedRect: portRect, xRadius: 5, yRadius: 5)
            (darkScroll
                ? NSColor(calibratedRed: 0.14, green: 0.10, blue: 0.07, alpha: 0.85)
                : NSColor(calibratedRed: 0.93, green: 0.89, blue: 0.79, alpha: 0.80)).setFill()
            portBg.fill()

            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: portRect, cornerWidth: 5, cornerHeight: 5, transform: nil))
            ctx.clip()
            let drawRect = portRect.insetBy(dx: -2, dy: -1)
            if let sprite = cachedSealedCardSprite(for: theme, style: style, size: drawRect.size) {
                ctx.saveGState()
                ctx.translateBy(x: drawRect.minX, y: drawRect.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(sprite, in: CGRect(x: 0, y: 0, width: drawRect.width, height: drawRect.height))
                ctx.restoreGState()
            } else {
                StorybookPetRenderer.draw(
                    in: ctx,
                    rect: drawRect,
                    theme: theme,
                    style: style,
                    state: .idle,
                    facingLeft: false,
                    phase: 0.0,
                    dragonMotion: DragonMotionState(pitch: 0, speed: 0.1, posture: .coiled, bodyScale: 1.0, lookBack: false, cloudVeil: 0.2),
                    petMotion: PetMotionState(posture: .roaming, speed: 0.0, breathScale: 1.0),
                    dragonExpressionMode: activeExpressionMode
                )
            }
            ctx.restoreGState()

            // Top cinnabar Stem-Branch header (天干地支·封) & Bottom pine-ink Star Mansion footer
            let sbText = "\(Self.stemBranchName(forIndex: idx))·封"
            let sbAttr = NSAttributedString(string: sbText, attributes: [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .bold),
                .foregroundColor: NSColor(calibratedRed: 0.74, green: 0.25, blue: 0.18, alpha: 0.96)
            ])
            let sbSz = sbAttr.size()
            sbAttr.draw(at: NSPoint(x: floor(cardX + (cardW - sbSz.width) * 0.5), y: cardY + 5))

            let mAttr = NSAttributedString(string: theme.starMansionTitle, attributes: [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .semibold),
                .foregroundColor: darkScroll
                    ? NSColor(calibratedRed: 0.95, green: 0.88, blue: 0.72, alpha: 0.95)
                    : NSColor(calibratedRed: 0.14, green: 0.25, blue: 0.26, alpha: 0.95)
            ])
            let mSz = mAttr.size()
            mAttr.draw(at: NSPoint(x: floor(cardX + (cardW - mSz.width) * 0.5), y: cardY + cardH - mSz.height - 5))
        }
        ctx.restoreGState()
    }

    private func drawBaguaRipples(ctx: CGContext) {
        guard !baguaRipples.isEmpty else { return }
        let darkScroll = isDarkShadowScroll(activeStorybookStyle)
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        for r in baguaRipples {
            let alpha = CGFloat(max(0, min(1, r.life / r.maxLife)))
            let col = mineralTint(r.color, darkScroll: darkScroll)
            ctx.setStrokeColor(col.withAlphaComponent(alpha * 0.55).cgColor)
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
            ctx.setStrokeColor(NSColor(calibratedRed: 0.78, green: 0.58, blue: 0.24, alpha: alpha * 0.42).cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokeEllipse(in: CGRect(x: r.center.x - innerR, y: r.center.y - innerR, width: innerR * 2, height: innerR * 2))
        }
        ctx.restoreGState()
    }

    /// Distinct historically-inspired 28-Mansion constellation asterisms (星官连线) for each of the 12 zodiac sectors.
    private static func mansionAsterism(for theme: PixelPetTheme) -> (stars: [(Double, CGFloat)], edges: [(Int, Int)]) {
        switch theme {
        case .zodiacRat:
            return (stars: [(0.00, 0.89), (0.00, 0.74), (-0.12, 0.82), (0.12, 0.80)], edges: [(0, 1), (0, 2), (1, 3)])
        case .zodiacOx:
            return (stars: [(0.00, 0.82), (-0.07, 0.74), (0.07, 0.74), (-0.14, 0.90), (0.14, 0.90), (0.00, 0.93)], edges: [(0, 1), (0, 2), (1, 2), (0, 3), (0, 4), (0, 5)])
        case .zodiacTiger:
            return (stars: [(-0.14, 0.89), (-0.08, 0.81), (-0.01, 0.74), (0.06, 0.73), (0.13, 0.77), (0.15, 0.85), (0.09, 0.90)], edges: [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6)])
        case .zodiacRabbit:
            return (stars: [(-0.14, 0.77), (-0.05, 0.85), (0.05, 0.86), (0.14, 0.79)], edges: [(0, 1), (1, 2), (2, 3)])
        case .zodiacDragon:
            return (stars: [(0.00, 0.82), (-0.13, 0.90), (-0.06, 0.74), (0.07, 0.75), (0.14, 0.89)], edges: [(1, 2), (2, 0), (0, 3), (3, 4)])
        case .zodiacSnake:
            return (stars: [(0.00, 0.76), (-0.09, 0.82), (-0.16, 0.91), (0.09, 0.82), (0.16, 0.91), (0.00, 0.89)], edges: [(0, 1), (1, 2), (0, 3), (3, 4), (0, 5), (1, 5), (3, 5)])
        case .zodiacHorse:
            return (stars: [(0.00, 0.82), (-0.11, 0.87), (-0.15, 0.78), (-0.06, 0.73), (0.08, 0.76), (0.15, 0.86)], edges: [(0, 1), (1, 2), (2, 3), (3, 0), (0, 4), (4, 5)])
        case .zodiacGoat:
            return (stars: [(0.00, 0.82), (0.00, 0.92), (0.11, 0.82), (0.00, 0.72), (-0.11, 0.82)], edges: [(1, 2), (2, 3), (3, 4), (4, 1)])
        case .zodiacMonkey:
            return (stars: [(0.00, 0.90), (-0.09, 0.75), (0.09, 0.75)], edges: [(0, 1), (1, 2), (2, 0)])
        case .zodiacRooster:
            return (stars: [(0.02, 0.83), (-0.13, 0.88), (-0.06, 0.86), (0.06, 0.90), (0.13, 0.86), (0.11, 0.77), (0.03, 0.76)], edges: [(1, 2), (2, 0), (0, 3), (3, 4), (4, 5), (5, 6), (6, 0)])
        case .zodiacDog:
            return (stars: [(0.02, 0.87), (-0.13, 0.78), (0.14, 0.76)], edges: [(1, 0), (0, 2)])
        case .zodiacPig:
            return (stars: [(-0.08, 0.89), (0.08, 0.89), (0.08, 0.74), (-0.08, 0.74), (0.15, 0.82)], edges: [(0, 1), (1, 2), (2, 3), (3, 0), (1, 4)])
        }
    }

    private func drawZodiacHarmonyLinks(ctx: CGContext) {
        guard actors.count >= 2 else { return }
        let maxDist: CGFloat = 235
        let darkScroll = isDarkShadowScroll(activeStorybookStyle)
        ctx.saveGState()
        ctx.setShouldAntialias(true)

        for i in 0..<actors.count {
            if case .constellation = actors[i].activity { continue }
            if case .fleeing = actors[i].activity { continue }
            for j in (i + 1)..<actors.count {
                if case .constellation = actors[j].activity { continue }
                if case .fleeing = actors[j].activity { continue }
                let a = actors[i]
                let b = actors[j]
                let dist = hypot(a.pos.x - b.pos.x, a.pos.y - b.pos.y)
                guard dist < maxDist, let harmony = Self.zodiacHarmony(between: a.theme, and: b.theme) else { continue }

                let fade = max(0.0, min(1.0, (maxDist - dist) / (maxDist * 0.55)))
                let p0 = CGPoint(x: a.pos.x, y: a.pos.y - 42)
                let p1 = CGPoint(x: b.pos.x, y: b.pos.y - 42)
                let lineCol = darkScroll
                    ? harmony.color.blended(withFraction: 0.35, of: .white) ?? harmony.color
                    : harmony.color

                // Soft mineral ink aura
                ctx.setStrokeColor(lineCol.withAlphaComponent(fade * 0.22).cgColor)
                ctx.setLineWidth(harmony.isSixHarmony ? 5.0 : 4.0)
                ctx.beginPath()
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.strokePath()

                // Crisp dashed gold-silk tether
                ctx.saveGState()
                ctx.setLineDash(phase: -CGFloat(worldTime * 8.75), lengths: [5, 5])
                ctx.setStrokeColor(lineCol.withAlphaComponent(fade * 0.72).cgColor)
                ctx.setLineWidth(harmony.isSixHarmony ? 1.7 : 1.3)
                ctx.beginPath()
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.strokePath()
                ctx.restoreGState()

                // Traveling gold-leaf beads
                for k in 0..<2 {
                    let u = CGFloat((worldTime * 0.275 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1.0))
                    let bx = p0.x + (p1.x - p0.x) * u
                    let by = p0.y + (p1.y - p0.y) * u
                    ctx.setFillColor(NSColor(calibratedRed: 0.92, green: 0.72, blue: 0.28, alpha: fade * 0.92).cgColor)
                    ctx.fillEllipse(in: CGRect(x: bx - 2.3, y: by - 2.3, width: 4.6, height: 4.6))
                }

                // Xuan-paper midpoint pill badge for 三合 / 六合
                if !isPreview && dist < 195 && fade > 0.35 {
                    let mid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5 - 12)
                    let attr = NSAttributedString(string: harmony.label, attributes: [
                        .font: NSFont.systemFont(ofSize: 9.5, weight: .semibold),
                        .foregroundColor: lineCol.withAlphaComponent(fade * 0.95)
                    ])
                    let sz = attr.size()
                    let tagRect = CGRect(x: mid.x - sz.width * 0.5 - 6, y: mid.y - sz.height * 0.5 - 2, width: sz.width + 12, height: sz.height + 4)
                    let pill = NSBezierPath(roundedRect: tagRect, xRadius: tagRect.height * 0.5, yRadius: tagRect.height * 0.5)
                    (darkScroll
                        ? NSColor(calibratedRed: 0.18, green: 0.12, blue: 0.08, alpha: fade * 0.88)
                        : NSColor(calibratedRed: 0.98, green: 0.95, blue: 0.88, alpha: fade * 0.90)).setFill()
                    pill.fill()
                    lineCol.withAlphaComponent(fade * 0.45).setStroke()
                    pill.lineWidth = 0.8
                    pill.stroke()
                    attr.draw(at: NSPoint(x: mid.x - sz.width * 0.5, y: mid.y - sz.height * 0.5))
                }
            }
        }
        ctx.restoreGState()
    }

    private func drawActor(_ actor: WorldPetActor, ctx: CGContext) {
        if case .constellation = actor.activity { return }
        guard actor.visualScale > 0.05 else { return }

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
        case .playing, .befriending:
            state = .happy
        case .victory, .reborn:
            state = .happy
        case .dueling:
            state = .cleaningSkill
        case .fleeing:
            state = .walking
        case .resting, .dizzy, .constellation:
            state = .sleeping
        }

        let style = activeStorybookStyle
        let darkScroll = isDarkShadowScroll(style)
        let previewScale: CGFloat = isPreview ? max(0.32, min(1.0, bounds.width / 1280.0)) : 1.0

        // Aspect-matched logical bounding box so full bodies, dragon tails, antlers & rooster plumes never clip
        let baseW: CGFloat
        let baseH: CGFloat
        switch actor.theme {
        case .zodiacDragon:
            baseW = 212; baseH = 172
        case .zodiacSnake, .zodiacHorse, .zodiacTiger, .zodiacRooster:
            baseW = 186; baseH = 166
        default:
            baseW = 176; baseH = 166
        }
        let drawW = floor(baseW * previewScale * actor.visualScale)
        let drawH = floor(baseH * previewScale * actor.visualScale)
        let ox = floor(actor.pos.x - drawW * 0.5)
        let oy = floor(actor.pos.y - drawH - actor.hopOffset)

        // Golden-cinnabar rebirth pillar
        if case .reborn = actor.activity {
            ctx.saveGState()
            ctx.setShouldAntialias(true)
            let pW = max(18.0, drawW * 0.36)
            ctx.setFillColor(NSColor(calibratedRed: 0.86, green: 0.64, blue: 0.24, alpha: 0.22).cgColor)
            ctx.fill(CGRect(x: actor.pos.x - pW * 0.5, y: oy - 36, width: pW, height: drawH + 40))
            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.95, blue: 0.80, alpha: 0.38).cgColor)
            ctx.fill(CGRect(x: actor.pos.x - 4, y: oy - 40, width: 8, height: drawH + 44))
            ctx.restoreGState()
        }

        // Soft ink-wash contact shadow (warm antique-gold glow when resonating)
        let isResonating = (actor.petMotion.posture == .signatureE || actor.petMotion.posture == .signatureD || actor.theme == .zodiacDragon)
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        let shadowCol = isResonating
            ? NSColor(calibratedRed: 0.78, green: 0.58, blue: 0.22, alpha: darkScroll ? 0.24 : 0.18)
            : (darkScroll
                ? NSColor(calibratedRed: 0.04, green: 0.02, blue: 0.01, alpha: 0.32)
                : NSColor(calibratedRed: 0.16, green: 0.27, blue: 0.28, alpha: 0.14))
        ctx.setFillColor(shadowCol.cgColor)
        ctx.fillEllipse(in: CGRect(x: ox + drawW * 0.22, y: actor.pos.y - 12, width: drawW * 0.56, height: 13))
        ctx.restoreGState()

        // Render full-body Gongbi vector zodiac via quantized CGImage sprite cache
        let targetRect = CGRect(x: ox, y: oy, width: drawW, height: drawH)
        if let sprite = cachedActorSprite(for: actor, state: state, style: style, baseSize: CGSize(width: baseW, height: baseH)) {
            ctx.saveGState()
            ctx.translateBy(x: targetRect.minX, y: targetRect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(sprite, in: CGRect(x: 0, y: 0, width: targetRect.width, height: targetRect.height))
            ctx.restoreGState()
        } else {
            StorybookPetRenderer.draw(
                in: ctx,
                rect: targetRect,
                theme: actor.theme,
                style: style,
                state: state,
                facingLeft: actor.facingLeft,
                phase: actor.animPhase,
                dragonMotion: actor.dragonMotion,
                petMotion: actor.petMotion,
                dragonExpressionMode: activeExpressionMode
            )
        }

        // Refined Xuan-paper stamina / HP capsule bar (during dueling / fleeing / reborn)
        let showHPBar: Bool
        let isFleeingBar: Bool
        switch actor.activity {
        case .dueling: showHPBar = true; isFleeingBar = false
        case .fleeing: showHPBar = true; isFleeingBar = true
        case .reborn:  showHPBar = true; isFleeingBar = false
        default:       showHPBar = false; isFleeingBar = false
        }
        if showHPBar && actor.visualScale > 0.45 {
            let barW: CGFloat = 58
            let barH: CGFloat = 7
            let bx = floor(actor.pos.x - barW * 0.5)
            let by = oy - 12
            let outerRect = CGRect(x: bx - 2, y: by - 2, width: barW + 4, height: barH + 4)
            let ratio = max(0.0, min(1.0, CGFloat(actor.hp) / CGFloat(max(actor.maxHP, 1))))
            let fillCol: NSColor = ratio > 0.5
                ? NSColor(calibratedRed: 0.20, green: 0.54, blue: 0.44, alpha: 1.0)
                : (ratio > 0.25
                    ? NSColor(calibratedRed: 0.82, green: 0.58, blue: 0.20, alpha: 1.0)
                    : NSColor(calibratedRed: 0.76, green: 0.25, blue: 0.20, alpha: 1.0))

            ctx.saveGState()
            ctx.setShouldAntialias(true)
            let capsule = NSBezierPath(roundedRect: outerRect, xRadius: outerRect.height * 0.5, yRadius: outerRect.height * 0.5)
            (darkScroll
                ? NSColor(calibratedRed: 0.18, green: 0.12, blue: 0.08, alpha: 0.92)
                : NSColor(calibratedRed: 0.98, green: 0.95, blue: 0.87, alpha: 0.94)).setFill()
            capsule.fill()
            (isFleeingBar
                ? NSColor(calibratedRed: 0.78, green: 0.28, blue: 0.20, alpha: 0.90)
                : NSColor(calibratedRed: 0.76, green: 0.58, blue: 0.26, alpha: 0.88)).setStroke()
            capsule.lineWidth = 1.0
            capsule.stroke()

            if ratio > 0.01 {
                let innerRect = CGRect(x: bx, y: by, width: max(4, barW * ratio), height: barH)
                let fillPath = NSBezierPath(roundedRect: innerRect, xRadius: barH * 0.5, yRadius: barH * 0.5)
                fillCol.setFill()
                fillPath.fill()
            }
            ctx.restoreGState()
        }

        // Warm Xuan-Paper Speech Bubble (宣纸描金气泡)
        if let text = actor.bubbleText, !text.isEmpty, actor.visualScale > 0.55 {
            let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            let textColor: NSColor
            if isFleeingBar {
                textColor = darkScroll
                    ? NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.48, alpha: 1.0)
                    : NSColor(calibratedRed: 0.72, green: 0.22, blue: 0.16, alpha: 1.0)
            } else {
                textColor = darkScroll
                    ? NSColor(calibratedRed: 0.96, green: 0.91, blue: 0.78, alpha: 1.0)
                    : NSColor(calibratedRed: 0.13, green: 0.22, blue: 0.24, alpha: 1.0)
            }
            let attr = NSAttributedString(string: text, attributes: [
                .font: font,
                .foregroundColor: textColor
            ])
            let ts = attr.size()
            let bw = ceil(ts.width + 20)
            let bh = ceil(ts.height + 10)
            let bx = floor(actor.pos.x - bw * 0.5)
            let by = floor(oy - bh - (showHPBar ? 22 : 10))
            let rect = CGRect(x: bx, y: by, width: bw, height: bh)
            let fillCol = darkScroll
                ? NSColor(calibratedRed: 0.18, green: 0.12, blue: 0.08, alpha: 0.94)
                : NSColor(calibratedRed: 0.99, green: 0.96, blue: 0.90, alpha: 0.96)
            let borderCol = isFleeingBar
                ? NSColor(calibratedRed: 0.78, green: 0.28, blue: 0.20, alpha: 0.92)
                : NSColor(calibratedRed: 0.78, green: 0.62, blue: 0.30, alpha: 0.92)

            ctx.saveGState()
            ctx.setShouldAntialias(true)
            NSColor(calibratedRed: 0.14, green: 0.18, blue: 0.16, alpha: 0.11).setFill()
            NSBezierPath(roundedRect: rect.offsetBy(dx: 0, dy: 2).insetBy(dx: -1, dy: -1), xRadius: bh * 0.48, yRadius: bh * 0.48).fill()
            let pill = NSBezierPath(roundedRect: rect, xRadius: bh * 0.46, yRadius: bh * 0.46)
            fillCol.setFill()
            pill.fill()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.setShouldAntialias(true)
            borderCol.setStroke()
            pill.lineWidth = 1.15
            pill.stroke()

            // Subtle pointer tail
            let tx = floor(actor.pos.x)
            let tail = NSBezierPath()
            tail.move(to: CGPoint(x: tx - 4.5, y: by + bh - 0.5))
            tail.line(to: CGPoint(x: tx, y: by + bh + 5.0))
            tail.line(to: CGPoint(x: tx + 4.5, y: by + bh - 0.5))
            fillCol.setFill()
            tail.fill()
            borderCol.setStroke()
            tail.lineWidth = 1.0
            tail.stroke()

            attr.draw(at: NSPoint(x: bx + 10, y: by + 5))
            ctx.restoreGState()
        }
    }

    private func drawParticle(_ p: WorldParticle, ctx: CGContext) {
        let alpha = CGFloat(max(0, min(1, p.life / p.maxLife)))
        let darkScroll = isDarkShadowScroll(activeStorybookStyle)
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        switch p.kind {
        case .heart:
            let cx = p.pos.x
            let cy = p.pos.y
            let s: CGFloat = 5.5
            let heart = CGMutablePath()
            heart.move(to: CGPoint(x: cx, y: cy + s * 0.85))
            heart.addCurve(to: CGPoint(x: cx - s, y: cy - s * 0.15), control1: CGPoint(x: cx - s * 0.95, y: cy + s * 0.35), control2: CGPoint(x: cx - s, y: cy + s * 0.05))
            heart.addArc(center: CGPoint(x: cx - s * 0.5, y: cy - s * 0.25), radius: s * 0.5, startAngle: .pi, endAngle: 0, clockwise: false)
            heart.addArc(center: CGPoint(x: cx + s * 0.5, y: cy - s * 0.25), radius: s * 0.5, startAngle: .pi, endAngle: 0, clockwise: false)
            heart.addCurve(to: CGPoint(x: cx, y: cy + s * 0.85), control1: CGPoint(x: cx + s, y: cy + s * 0.05), control2: CGPoint(x: cx + s * 0.95, y: cy + s * 0.35))
            heart.closeSubpath()
            ctx.addPath(heart)
            ctx.setFillColor(NSColor(calibratedRed: 0.82, green: 0.26, blue: 0.24, alpha: alpha).cgColor)
            ctx.fillPath()
        case .star:
            let cx = p.pos.x
            let cy = p.pos.y
            let rOut: CGFloat = 5.5
            let rIn: CGFloat = 2.0
            let star = CGMutablePath()
            for i in 0..<8 {
                let a = (Double(i) / 8.0) * (.pi * 2.0) - .pi * 0.5
                let rr = (i % 2 == 0) ? rOut : rIn
                let pt = CGPoint(x: cx + CGFloat(cos(a)) * rr, y: cy + CGFloat(sin(a)) * rr)
                if i == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
            }
            star.closeSubpath()
            ctx.addPath(star)
            ctx.setFillColor(NSColor(calibratedRed: 0.84, green: 0.62, blue: 0.20, alpha: alpha).cgColor)
            ctx.fillPath()
        case .spark:
            ctx.setFillColor(NSColor(calibratedRed: 0.86, green: 0.52, blue: 0.20, alpha: alpha).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.pos.x - 2.5, y: p.pos.y - 2.5, width: 5, height: 5))
        case .text(let s, let color):
            let font = NSFont.systemFont(ofSize: 12, weight: .bold)
            let inkCol = mineralTint(color, darkScroll: darkScroll, alpha: alpha)
            let haloCol = darkScroll
                ? NSColor.black.withAlphaComponent(alpha * 0.80)
                : NSColor(calibratedRed: 0.99, green: 0.96, blue: 0.88, alpha: alpha * 0.92)
            let shadow = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: haloCol])
            let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: inkCol])
            let px = floor(p.pos.x - 10)
            let py = floor(p.pos.y)
            shadow.draw(at: NSPoint(x: px + 1, y: py + 1))
            str.draw(at: NSPoint(x: px, y: py))
        }
        ctx.restoreGState()
    }

    private func invalidateRenderCachesIfNeeded(style: PetVisualStyle, expressionMode: DragonExpressionMode) {
        if cachedSpriteStyle != style {
            cachedSpriteStyle = style
            cachedSpriteExpressionMode = expressionMode
            actorSpriteCache.removeAll(keepingCapacity: true)
            sealedCardSpriteCache.removeAll(keepingCapacity: true)
            cachedMansionNormalLabels.removeAll(keepingCapacity: true)
            cachedMansionResonantLabels.removeAll(keepingCapacity: true)
            cachedBaguaNormalLabels.removeAll(keepingCapacity: true)
            cachedBaguaActiveLabels.removeAll(keepingCapacity: true)
            cachedCloudSprite = nil
            cachedCloudSpriteStyle = nil
        } else if cachedSpriteExpressionMode != expressionMode {
            cachedSpriteExpressionMode = expressionMode
            actorSpriteCache.removeAll(keepingCapacity: true)
            sealedCardSpriteCache.removeAll(keepingCapacity: true)
        }
    }

    private func makeFlippedOffscreenContext(logicalSize: CGSize, scale: CGFloat) -> CGContext? {
        let pxW = max(1, Int((logicalSize.width * scale).rounded(.up)))
        let pxH = max(1, Int((logicalSize.height * scale).rounded(.up)))
        guard let bctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        bctx.setShouldAntialias(true)
        bctx.setAllowsAntialiasing(true)
        bctx.interpolationQuality = .high
        bctx.translateBy(x: 0, y: CGFloat(pxH))
        bctx.scaleBy(x: scale, y: -scale)
        return bctx
    }

    private func cachedCloudSprite(for style: PetVisualStyle) -> CGImage? {
        if cachedCloudSpriteStyle == style, let img = cachedCloudSprite {
            return img
        }
        guard let bctx = makeFlippedOffscreenContext(logicalSize: CGSize(width: 140, height: 64), scale: 2.0) else {
            return nil
        }
        StorybookPetRenderer.drawXuanCloud(bctx, cx: 70, cy: 38, scale: 1.0, style: style, alpha: 1.0)
        guard let img = bctx.makeImage() else { return nil }
        cachedCloudSprite = img
        cachedCloudSpriteStyle = style
        return img
    }

    private func cachedSealedCardSprite(for theme: PixelPetTheme, style: PetVisualStyle, size: CGSize) -> CGImage? {
        if let existing = sealedCardSpriteCache.image(for: theme) {
            return existing
        }
        guard let bctx = makeFlippedOffscreenContext(logicalSize: size, scale: 2.0) else {
            return nil
        }
        StorybookPetRenderer.draw(
            in: bctx,
            rect: CGRect(origin: .zero, size: size),
            theme: theme,
            style: style,
            state: .idle,
            facingLeft: false,
            phase: 0.0,
            dragonMotion: DragonMotionState(pitch: 0, speed: 0.1, posture: .coiled, bodyScale: 1.0, lookBack: false, cloudVeil: 0.2),
            petMotion: PetMotionState(posture: .roaming, speed: 0.0, breathScale: 1.0),
            dragonExpressionMode: activeExpressionMode
        )
        guard let img = bctx.makeImage() else { return nil }
        sealedCardSpriteCache.insert(img, for: theme)
        return img
    }

    private func cachedActorSprite(
        for actor: WorldPetActor,
        state: PixelPetState,
        style: PetVisualStyle,
        baseSize: CGSize
    ) -> CGImage? {
        let stateRaw: Int
        switch state {
        case .idle:          stateRaw = 0
        case .walking:       stateRaw = 1
        case .happy:         stateRaw = 2
        case .cleaningSkill: stateRaw = 3
        case .sleeping:      stateRaw = 4
        default:             stateRaw = 5
        }
        let isDragon = (actor.theme == .zodiacDragon)
        let postureTag = isDragon
            ? String(describing: actor.dragonMotion.posture)
            : String(describing: actor.petMotion.posture)
        let twoPi = Double.pi * 2.0
        var normPhase = actor.animPhase.truncatingRemainder(dividingBy: twoPi)
        if normPhase < 0 { normPhase += twoPi }
        let bucketCount = 10
        let phaseBucket = Int((normPhase / twoPi) * Double(bucketCount)) % bucketCount
        let bucketPhase = (Double(phaseBucket) / Double(bucketCount)) * twoPi
        let lookBack = isDragon ? actor.dragonMotion.lookBack : false
        let pitchBucket = isDragon ? Int((actor.dragonMotion.pitch * 4.0).rounded()) : 0

        let key = ActorSpriteCacheKey(
            theme: actor.theme,
            facingLeft: actor.facingLeft,
            stateRaw: stateRaw,
            postureTag: postureTag,
            phaseBucket: phaseBucket,
            lookBack: lookBack,
            pitchBucket: pitchBucket
        )
        if let cached = actorSpriteCache.image(for: key) {
            return cached
        }

        guard let bctx = makeFlippedOffscreenContext(logicalSize: baseSize, scale: 1.5) else {
            return nil
        }
        var quantizedDragon = actor.dragonMotion
        if isDragon {
            quantizedDragon.pitch = Double(pitchBucket) / 4.0
        }
        StorybookPetRenderer.draw(
            in: bctx,
            rect: CGRect(origin: .zero, size: baseSize),
            theme: actor.theme,
            style: style,
            state: state,
            facingLeft: actor.facingLeft,
            phase: bucketPhase,
            dragonMotion: quantizedDragon,
            petMotion: actor.petMotion,
            dragonExpressionMode: activeExpressionMode
        )
        guard let img = bctx.makeImage() else { return nil }
        actorSpriteCache.insert(img, for: key)
        return img
    }

    private func cachedMansionLabel(for theme: PixelPetTheme, resonating: Bool) -> (NSAttributedString, CGSize) {
        if resonating, let cached = cachedMansionResonantLabels[theme] {
            return cached
        }
        if !resonating, let cached = cachedMansionNormalLabels[theme] {
            return cached
        }
        let darkScroll = isDarkShadowScroll(activeStorybookStyle)
        let label = "\(theme.earthlyBranch) · \(theme.starMansionTitle)"
        let labelColor: NSColor
        if resonating {
            labelColor = darkScroll
                ? NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.44, alpha: 0.92)
                : NSColor(calibratedRed: 0.74, green: 0.26, blue: 0.18, alpha: 0.90)
        } else {
            labelColor = darkScroll
                ? NSColor(calibratedRed: 0.92, green: 0.84, blue: 0.66, alpha: 0.58)
                : NSColor(calibratedRed: 0.16, green: 0.30, blue: 0.32, alpha: 0.62)
        }
        let attr = NSAttributedString(string: label, attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: resonating ? .bold : .medium),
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
        if active, let cached = cachedBaguaActiveLabels[trigram] {
            return cached
        }
        if !active, let cached = cachedBaguaNormalLabels[trigram] {
            return cached
        }
        let darkScroll = isDarkShadowScroll(activeStorybookStyle)
        let color = active
            ? mineralTint(trigram.tint, darkScroll: darkScroll, alpha: 0.92)
            : (darkScroll
                ? NSColor(calibratedRed: 0.90, green: 0.80, blue: 0.58, alpha: 0.52)
                : NSColor(calibratedRed: 0.22, green: 0.36, blue: 0.38, alpha: 0.54))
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
        let darkScroll = isDarkShadowScroll(activeStorybookStyle)
        let hudStepSlot = (cosmicPhase == .rebirth) ? rebirthOrderCursor : actors.count
        let styleRaw = activeStorybookStyle.rawValue.hashValue
        let hudKey = (hudStepSlot, friendshipEventsCount, playEventsCount, duelEventsCount, cosmicPhase.rawValue, cosmicEpoch ^ styleRaw)
        if cachedHUDKey == nil || cachedHUDKey! != hudKey || cachedHUDTitle == nil {
            cachedHUDKey = hudKey
            let phaseName: String
            switch cosmicPhase {
            case .calm:            phaseName = L("青绿巡游", "Calm Orbit")
            case .expanding:       phaseName = L("归墟旋涨", "Horizon Expanding")
            case .singularityPull: phaseName = L("太极归元", "Singularity Pull")
            case .convergence:     phaseName = L("十二星宿封印", "Mansions Sealed")
            case .bigBang:         phaseName = L("鸿蒙初开", "Big Bang")
            case .rebirth:
                let curIdx = max(0, min(PixelPetTheme.allCases.count - 1, rebirthOrderCursor - 1))
                let curTheme = PixelPetTheme.allCases[curIdx]
                let sb = Self.stemBranchName(forIndex: curIdx)
                phaseName = L("万象复苏 · \(sb) \(curTheme.starMansionTitle) (\(min(rebirthOrderCursor, 12))/12)", "Rebirth · \(sb) (\(min(rebirthOrderCursor, 12))/12)")
            }
            let infoText = L(
                "第 \(cosmicEpoch) 纪元 · \(phaseName) · 结缘 \(friendshipEventsCount) · 同游 \(playEventsCount) · 切磋 \(duelEventsCount)",
                "Epoch \(cosmicEpoch) · \(phaseName) · Friends \(friendshipEventsCount) · Play \(playEventsCount) · Duels \(duelEventsCount)"
            )
            let titleCol = darkScroll
                ? NSColor(calibratedRed: 0.96, green: 0.90, blue: 0.76, alpha: 0.96)
                : NSColor(calibratedRed: 0.13, green: 0.23, blue: 0.25, alpha: 0.96)
            let attr = NSAttributedString(string: infoText, attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .bold),
                .foregroundColor: titleCol
            ])
            cachedHUDTitle = (attr, attr.size())

            let hintText = L(
                "宣纸青绿画卷（未锁屏）· 点击太极触发归墟轮回 · 点击生肖切换仪态 · ESC 退出",
                "Gongbi Scroll (Unlocked) · Click Taiji for cycle · Click zodiac to pose · ESC to exit"
            )
            let hintCol = darkScroll
                ? NSColor(calibratedRed: 0.86, green: 0.76, blue: 0.56, alpha: 0.78)
                : NSColor(calibratedRed: 0.34, green: 0.42, blue: 0.40, alpha: 0.82)
            let hAttr = NSAttributedString(string: hintText, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: hintCol
            ])
            cachedHUDHint = (hAttr, hAttr.size())

            let eAttr = NSAttributedString(string: L("退出", "Exit"), attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor(calibratedRed: 0.99, green: 0.96, blue: 0.90, alpha: 1.0)
            ])
            cachedHUDExit = (eAttr, eAttr.size())
        }

        guard let (titleAttr, titleSize) = cachedHUDTitle,
              let (hintAttr, hintSize) = cachedHUDHint,
              let (exitStr, es) = cachedHUDExit else { return }

        let pillW = max(titleSize.width, hintSize.width) + 124
        let pillH: CGFloat = 48
        let px = floor((bounds.width - pillW) * 0.5)
        let py: CGFloat = 14
        let pillRect = CGRect(x: px, y: py, width: pillW, height: pillH)

        ctx.saveGState()
        ctx.setShouldAntialias(true)
        NSColor(calibratedRed: 0.14, green: 0.18, blue: 0.16, alpha: 0.10).setFill()
        NSBezierPath(roundedRect: pillRect.offsetBy(dx: 0, dy: 2).insetBy(dx: -1.5, dy: -1.5), xRadius: 15.5, yRadius: 15.5).fill()
        let pill = NSBezierPath(roundedRect: pillRect, xRadius: 14, yRadius: 14)
        let fillCol = darkScroll
            ? NSColor(calibratedRed: 0.18, green: 0.12, blue: 0.08, alpha: 0.90)
            : NSColor(calibratedRed: 0.985, green: 0.960, blue: 0.895, alpha: 0.92)
        fillCol.setFill()
        pill.fill()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setShouldAntialias(true)
        NSColor(calibratedRed: 0.77, green: 0.62, blue: 0.32, alpha: 0.72).setStroke()
        pill.lineWidth = 1.15
        pill.stroke()

        titleAttr.draw(at: NSPoint(x: px + 18, y: py + 7))
        hintAttr.draw(at: NSPoint(x: px + 18, y: py + 26))

        // Cinnabar-seal Exit button pill inside HUD
        let btnW: CGFloat = 66
        let btnH: CGFloat = 26
        let bx = px + pillW - btnW - 14
        let by = py + floor((pillH - btnH) * 0.5)
        exitButtonRect = CGRect(x: bx, y: by, width: btnW, height: btnH)
        let btnPath = NSBezierPath(roundedRect: exitButtonRect, xRadius: 8, yRadius: 8)
        NSColor(calibratedRed: 0.73, green: 0.27, blue: 0.21, alpha: 0.92).setFill()
        btnPath.fill()
        exitStr.draw(at: NSPoint(x: bx + (btnW - es.width) * 0.5, y: by + (btnH - es.height) * 0.5))
        ctx.restoreGState()
    }
}
