import AppKit
import CoreGraphics
import Foundation

// MARK: - Visual Material Style (Inspired by little-world-studio: 弋书大世界)

enum PetVisualStyle: String, CaseIterable {
    case layeredPaper  // 层叠彩纸（纸雕）
    case inkStorybook  // 水墨绘本（矿物色）
    case shadowPlay    // 宣纸影戏（皮影）
    case classicPixel  // 兼容旧配置（自动映射为层叠彩纸）

    static var storybookCases: [PetVisualStyle] {
        [.layeredPaper, .inkStorybook, .shadowPlay]
    }

    var effectiveStorybookStyle: PetVisualStyle {
        self == .classicPixel ? .layeredPaper : self
    }

    var title: String {
        switch self {
        case .layeredPaper: return L("层叠彩纸（纸雕）", "Layered Papercut")
        case .inkStorybook: return L("彩墨灵兽", "Mineral Ink Spirits")
        case .shadowPlay:   return L("宣纸影戏（皮影）", "Xuan-Paper Shadow")
        case .classicPixel: return L("经典像素", "Classic Pixel")
        }
    }

    var shortTitle: String {
        switch self {
        case .layeredPaper: return L("纸雕", "Paper")
        case .inkStorybook: return L("水墨", "Ink")
        case .shadowPlay:   return L("影戏", "Shadow")
        case .classicPixel: return L("像素", "Pixel")
        }
    }

    var bubbleAnnouncement: String {
        switch self {
        case .layeredPaper: return L("画风 · 层叠彩纸", "Style · Papercut")
        case .inkStorybook: return L("画风 · 彩墨灵兽", "Style · Mineral Ink Spirits")
        case .shadowPlay:   return L("画风 · 宣纸影戏", "Style · Shadow Play")
        case .classicPixel: return L("画风 · 经典像素", "Style · Classic Pixel")
        }
    }
}

// MARK: - Dragon Facial Expression & Posture-Linked Mood System

enum DragonExpression: String, CaseIterable {
    case majestic  // 威严（帝王行龙 · 凛然凤目）
    case fierce    // 愤怒（破浪怒啸 · 竖眉赤瞳）
    case divine    // 神性（隐介藏形 · 垂眸金瞳 + 额间神印）
    case playful   // 顽皮（云隙回首 · 挑眉灵动扬唇）
    case cute      // 可爱（欢喜亲人 · 星眸腮红弯笑）

    var title: String {
        switch self {
        case .majestic: return L("威严", "Majestic")
        case .fierce:   return L("愤怒", "Fierce")
        case .divine:   return L("神性", "Divine")
        case .playful:  return L("顽皮", "Playful")
        case .cute:     return L("可爱", "Cute")
        }
    }
}

enum DragonExpressionMode: String, CaseIterable {
    case auto
    case majestic
    case fierce
    case divine
    case playful
    case cute

    var title: String {
        switch self {
        case .auto:     return L("跟随姿态（自动切换神色）", "Auto (Match Posture)")
        case .majestic: return L("威严 · 凛然凤目", "Majestic · Regal Gaze")
        case .fierce:   return L("愤怒 · 竖眉赤瞳", "Fierce · Blazing Glare")
        case .divine:   return L("神性 · 垂眸金印", "Divine · Celestial Calm")
        case .playful:  return L("顽皮 · 挑眉戏珠", "Playful · Cheeky Grin")
        case .cute:     return L("可爱 · 星眸腮红", "Cute · Starry Blush")
        }
    }

    var shortTitle: String {
        switch self {
        case .auto:     return L("随姿", "Auto")
        case .majestic: return L("威严", "Regal")
        case .fierce:   return L("愤怒", "Fierce")
        case .divine:   return L("神性", "Divine")
        case .playful:  return L("顽皮", "Playful")
        case .cute:     return L("可爱", "Cute")
        }
    }

    var bubbleAnnouncement: String {
        switch self {
        case .auto:     return L("神色 · 跟随姿态流转", "Mood · Auto by Posture")
        case .majestic: return L("神色 · 威严", "Mood · Majestic")
        case .fierce:   return L("神色 · 愤怒", "Mood · Fierce")
        case .divine:   return L("神色 · 神性", "Mood · Divine")
        case .playful:  return L("神色 · 顽皮", "Mood · Playful")
        case .cute:     return L("神色 · 可爱", "Mood · Cute")
        }
    }
}

enum AudioMusicMood: String, Sendable, Equatable, CaseIterable {
    case calm      // 舒缓悠然（慢节奏 / 低能量 / 轻柔纯音）
    case groove    // 踏节律动（稳定鼓点 / 流行 / R&B）
    case bright    // 轻快灵动（明快旋律 / 高频清亮）
    case intense   // 激昂高燃（强低频 / 高能副歌 / 快节拍）
    case ethereal  // 空灵缥缈（人声弦乐主导 / 低频克制）

    var bubbleTitle: String {
        switch self {
        case .calm:     return L("舒缓悠然", "Calm")
        case .groove:   return L("踏节律动", "Groove")
        case .bright:   return L("轻快灵动", "Bright")
        case .intense:  return L("激昂高燃", "Intense")
        case .ethereal: return L("空灵缥缈", "Ethereal")
        }
    }
}

// MARK: - Procedural Xuan-Paper Texture Cache (256x256 Deterministic Wash)

enum XuanPaperTexture {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cachedImage: CGImage?
    private nonisolated(unsafe) static var isBuilding = false

    /// Prewarms the procedural Xuan-paper grain texture on a background queue so the first pet frame never stalls the main thread.
    static func prewarmAsync() {
        lock.lock()
        if cachedImage != nil || isBuilding {
            lock.unlock()
            return
        }
        isBuilding = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).async {
            let built = autoreleasepool { buildGrainImage() }
            lock.lock()
            cachedImage = built
            isBuilding = false
            lock.unlock()
        }
    }

    /// Returns the cached grain texture immediately if ready. On background threads builds synchronously;
    /// on the main thread triggers async prewarm and returns `nil` for the first frame instead of blocking UI.
    static var sharedGrainImage: CGImage? {
        lock.lock()
        if let img = cachedImage {
            lock.unlock()
            return img
        }
        lock.unlock()
        if Thread.isMainThread {
            prewarmAsync()
            return nil
        }
        let built = autoreleasepool { buildGrainImage() }
        lock.lock()
        if cachedImage == nil {
            cachedImage = built
        }
        let result = cachedImage
        lock.unlock()
        return result
    }

    private static func buildGrainImage() -> CGImage? {
        let side = 256
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        var seed: UInt32 = 1627
        func rnd() -> Double {
            seed = seed &* 1664525 &+ 1013904223
            return Double(seed) / 4294967296.0
        }

        if let raw = ctx.data {
            let ptr = raw.bindMemory(to: UInt8.self, capacity: side * side * 4)
            for i in 0..<(side * side) {
                let isDark = rnd() < 0.48
                let alpha = UInt8(rnd() * 38.0)
                let a = Double(alpha) / 255.0
                let r: Double = isDark ? 92.0 : 252.0
                let g: Double = isDark ? 56.0 : 244.0
                let b: Double = isDark ? 34.0 : 212.0
                let idx = i * 4
                ptr[idx]     = UInt8(r * a)
                ptr[idx + 1] = UInt8(g * a)
                ptr[idx + 2] = UInt8(b * a)
                ptr[idx + 3] = alpha
            }
        }

        for _ in 0..<260 {
            let x = CGFloat(rnd() * Double(side))
            let y = CGFloat(rnd() * Double(side))
            let radius = CGFloat(4.0 + pow(rnd(), 2.8) * 44.0)
            let isUmber = rnd() < 0.45
            let c0 = isUmber
                ? CGColor(srgbRed: 96.0 / 255.0, green: 58.0 / 255.0, blue: 32.0 / 255.0, alpha: 0.075)
                : CGColor(srgbRed: 255.0 / 255.0, green: 248.0 / 255.0, blue: 220.0 / 255.0, alpha: 0.09)
            let c1 = c0.copy(alpha: 0.0) ?? c0
            if let grad = CGGradient(colorsSpace: colorSpace, colors: [c0, c1] as CFArray, locations: [0.0, 1.0]) {
                for ox in -1...1 {
                    for oy in -1...1 {
                        let cx = x + CGFloat(ox * side)
                        let cy = y + CGFloat(oy * side)
                        if cx + radius < 0 || cx - radius > CGFloat(side) || cy + radius < 0 || cy - radius > CGFloat(side) {
                            continue
                        }
                        ctx.drawRadialGradient(
                            grad,
                            startCenter: CGPoint(x: cx, y: cy),
                            startRadius: 0,
                            endCenter: CGPoint(x: cx, y: cy),
                            endRadius: radius,
                            options: []
                        )
                    }
                }
            }
        }
        guard let tile = ctx.makeImage() else { return nil }
        let tiledSize = 512
        guard let tiledCtx = CGContext(
            data: nil,
            width: tiledSize,
            height: tiledSize,
            bitsPerComponent: 8,
            bytesPerRow: tiledSize * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return tile
        }
        for x in 0..<4 {
            for y in 0..<4 {
                tiledCtx.draw(tile, in: CGRect(x: x * 128, y: y * 128, width: 128, height: 128))
            }
        }
        return tiledCtx.makeImage() ?? tile
    }
}

// MARK: - CoreGraphics Storybook & Papercut Vector Renderer (Authentic 弋书大世界 Craft)

enum StorybookPetRenderer {
    static let colorSpace = CGColorSpaceCreateDeviceRGB()
    private static let thumbnailCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 96
        c.totalCostLimit = 10 * 1024 * 1024
        return c
    }()
    private static let thumbnailRenderQueue = DispatchQueue(label: "com.local.FinderX.StorybookPetThumbnail", qos: .userInitiated, attributes: .concurrent)

    static func clearThumbnailCache() {
        thumbnailCache.removeAllObjects()
    }

    static func supports(_ theme: PixelPetTheme) -> Bool {
        true
    }

    static func shouldUseStorybook(for theme: PixelPetTheme, style: PetVisualStyle) -> Bool {
        supports(theme)
    }

    static func logicalCanvasSize(for theme: PixelPetTheme) -> CGSize {
        switch theme {
        case .zodiacDragon:
            return CGSize(width: 268.0, height: 222.0)
        case .zodiacSnake, .zodiacHorse, .zodiacTiger, .zodiacRooster:
            return CGSize(width: 240.0, height: 218.0)
        default:
            return CGSize(width: 226.0, height: 216.0)
        }
    }

    static func draw(
        in ctx: CGContext,
        rect: CGRect,
        theme: PixelPetTheme,
        style: PetVisualStyle,
        state: PixelPetState,
        facingLeft: Bool,
        phase: Double,
        dragonMotion: DragonMotionState,
        petMotion: PetMotionState,
        dragonExpressionMode: DragonExpressionMode = .auto,
        audioActive: Bool = false,
        audioLevel: Double = 0.0,
        audioPulse: Double = 0.0,
        audioBeatCount: UInt64 = 0,
        audioMood: AudioMusicMood = .calm,
        audioBass: Double = 0.0,
        audioMid: Double = 0.0,
        audioTreble: Double = 0.0,
        audioMelodyLift: Double = 0.0,
        applyUnifiedGrainPass: Bool = false
    ) {
        guard supports(theme) else { return }
        let effStyle = style.effectiveStorybookStyle
        let inkStage = effStyle == .inkStorybook ? InkSpiritStage(state: state) : nil
        let rhythmActive = audioActive && inkStage == nil

        let logical = logicalCanvasSize(for: theme)
        let s = min(rect.width / logical.width, rect.height / logical.height)
        guard s >= 0.04 else { return }
        let side = min(rect.width, rect.height)
        let ox = rect.midX - 100.0 * s
        let oy = rect.midY - (theme == .zodiacDragon ? 103.0 : 104.0) * s

        let bassDrive = rhythmActive ? min(1.0, max(audioPulse, audioBass * 0.78)) : 0.0
        let energy = rhythmActive ? min(1.0, max(bassDrive, audioLevel * 0.72)) : 0.0
        let moodHopAmp: CGFloat
        switch audioMood {
        case .intense:  moodHopAmp = 0.068
        case .bright:   moodHopAmp = 0.058
        case .groove:   moodHopAmp = 0.052
        case .ethereal: moodHopAmp = 0.036
        case .calm:     moodHopAmp = 0.026
        }
        let floatLift = (audioMood == .ethereal) ? CGFloat(audioMelodyLift * 0.024) * side : 0.0
        let hopPt = rhythmActive ? (CGFloat(bassDrive) * side * moodHopAmp + floatLift) : 0.0
        let swayAmp = 0.015 + audioMelodyLift * 0.016
        let swayPt = rhythmActive ? CGFloat(sin(phase * 1.75) * max(energy, audioMelodyLift * 0.65) * swayAmp) * side : 0.0
        let beatTilt: CGFloat = rhythmActive ? CGFloat(sin(phase * 1.75) * (0.025 + audioMelodyLift * 0.045 + audioPulse * 0.032)) : 0.0
        let scaleX: CGFloat = rhythmActive ? (1.0 + CGFloat(audioPulse * 0.058 + audioBass * 0.018)) : 1.0
        let scaleY: CGFloat = rhythmActive ? (1.0 - CGFloat(audioPulse * 0.048) + CGFloat(audioMelodyLift * 0.032)) : 1.0

        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.interpolationQuality = .medium
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        ctx.translateBy(x: ox + swayPt, y: oy - hopPt)
        ctx.scaleBy(x: s, y: s)

        if rhythmActive && (energy > 0.06 || audioMelodyLift > 0.10) {
            drawAudioMusicBackVFX(
                ctx,
                style: effStyle,
                mood: audioMood,
                phase: phase,
                level: audioLevel,
                bass: audioBass,
                mid: audioMid,
                treble: audioTreble,
                melodyLift: audioMelodyLift,
                pulse: audioPulse,
                beatCount: audioBeatCount
            )
        }

        if rhythmActive {
            let anchorY: CGFloat = (theme == .zodiacDragon) ? 105 : 168
            ctx.translateBy(x: 100, y: anchorY)
            ctx.rotate(by: beatTilt)
            ctx.scaleBy(x: scaleX, y: scaleY)
            ctx.translateBy(x: -100, y: -anchorY)
        }

        if facingLeft {
            ctx.translateBy(x: 200, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }

        // Coloured ink stage is one continuous transformation for every zodiac.
        // Existing posture state and all non-stage effects remain independent.
        if let inkStage { inkStage.drawBack(ctx, theme: theme) }
        let shouldDrawBody = inkStage.map { $0.reveal > 0.001 } ?? true
        if shouldDrawBody {
            if let inkStage { inkStage.beginBody(ctx) }
            let bodyState: PixelPetState = inkStage == nil ? state : .idle
            switch theme {
            case .zodiacDragon:
                drawMineralDragon(
                    ctx: ctx,
                    style: effStyle,
                    state: bodyState,
                    phase: phase,
                    motion: dragonMotion,
                    expressionMode: dragonExpressionMode,
                    audioActive: rhythmActive,
                    audioMood: audioMood
                )
            default:
                drawStorybookZodiac(
                    ctx: ctx,
                    theme: theme,
                    style: effStyle,
                    state: bodyState,
                    phase: phase,
                    motion: petMotion,
                    expressionMode: dragonExpressionMode,
                    audioActive: rhythmActive,
                    audioMood: audioMood
                )
            }

            if inkStage != nil {
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }
        }

        if rhythmActive && (energy > 0.08 || audioMelodyLift > 0.14) {
            drawAudioMusicFrontVFX(
                ctx,
                style: effStyle,
                mood: audioMood,
                phase: phase,
                level: audioLevel,
                bass: audioBass,
                treble: audioTreble,
                melodyLift: audioMelodyLift,
                pulse: audioPulse,
                beatCount: audioBeatCount
            )
        }

        ctx.restoreGState()

        // Single-pass Xuan-paper grain over painted pet pixels (replaces 20+ per-part tiled draws per frame).
        if applyUnifiedGrainPass, let grain = XuanPaperTexture.sharedGrainImage {
            let isInk = (effStyle == .inkStorybook)
            let isFold = (effStyle == .layeredPaper || effStyle == .classicPixel)
            ctx.saveGState()
            ctx.setBlendMode(.sourceAtop)
            ctx.setAlpha(isInk ? 0.48 : (isFold ? 0.16 : 0.20))
            ctx.draw(grain, in: CGRect(x: 0, y: 0, width: 512, height: 512), byTiling: false)
            ctx.restoreGState()
        }
    }

    private static func thumbnailCacheKey(for theme: PixelPetTheme, style: PetVisualStyle, size: NSSize) -> NSString {
        let effStyle = style.effectiveStorybookStyle
        return "v5_\(theme.rawValue)_\(effStyle.rawValue)_\(Int(size.width))x\(Int(size.height))" as NSString
    }

    static func cachedThumbnailImage(
        for theme: PixelPetTheme,
        style: PetVisualStyle,
        size: NSSize = NSSize(width: 60, height: 42)
    ) -> NSImage? {
        thumbnailCache.object(forKey: thumbnailCacheKey(for: theme, style: style, size: size))
    }

    /// Thread-safe pure CoreGraphics thumbnail renderer (safe to call off the main thread).
    static func thumbnailImage(
        for theme: PixelPetTheme,
        style: PetVisualStyle,
        size: NSSize = NSSize(width: 60, height: 42)
    ) -> NSImage {
        let effStyle = style.effectiveStorybookStyle
        let key = thumbnailCacheKey(for: theme, style: effStyle, size: size)
        if let cached = thumbnailCache.object(forKey: key) {
            return cached
        }
        let scale: CGFloat = 2.0
        let pxW = max(1, Int(ceil(size.width * scale)))
        let pxH = max(1, Int(ceil(size.height * scale)))

        guard let cg = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(size: size)
        }

        autoreleasepool {
            cg.clear(CGRect(x: 0, y: 0, width: pxW, height: pxH))
            cg.scaleBy(x: scale, y: scale)
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            let drawRect = CGRect(origin: .zero, size: size)
            draw(
                in: cg,
                rect: drawRect,
                theme: theme,
                style: effStyle,
                state: .idle,
                facingLeft: false,
                phase: 0.9,
                dragonMotion: DragonMotionState(pitch: -0.10, speed: 0.6, posture: .glidingPearl, bodyScale: 1.0, lookBack: false, cloudVeil: 0.4),
                petMotion: PetMotionState(posture: .idle, speed: 0.0, breathScale: 1.0),
                applyUnifiedGrainPass: true
            )
        }

        guard let cgImage = cg.makeImage() else {
            return NSImage(size: size)
        }
        let img = NSImage(cgImage: cgImage, size: size)
        thumbnailCache.setObject(img, forKey: key, cost: cgImage.bytesPerRow * cgImage.height)
        return img
    }

    /// Renders a thumbnail asynchronously on a background queue and delivers it on the main thread.
    static func loadThumbnailAsync(
        for theme: PixelPetTheme,
        style: PetVisualStyle,
        size: NSSize = NSSize(width: 60, height: 42),
        completion: @escaping @MainActor (NSImage) -> Void
    ) {
        let effStyle = style.effectiveStorybookStyle
        if let cached = cachedThumbnailImage(for: theme, style: effStyle, size: size) {
            Task { @MainActor in completion(cached) }
            return
        }
        thumbnailRenderQueue.async {
            let rendered = thumbnailImage(for: theme, style: effStyle, size: size)
            Task { @MainActor in completion(rendered) }
        }
    }

    // MARK: - Low-Level Drawing Primitives

    static func hex(_ rgb: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    static func fillOval(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat, color: CGColor, tilt: CGFloat = 0) {
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        if tilt != 0 { ctx.rotate(by: tilt) }
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
        ctx.restoreGState()
    }

    /// Authentic `little-world-studio` papercut / ink-wash / shadow-play layer renderer.
    /// Notice: soft natural cast shadow + matte mineral gradient + fine Xuan-paper grain (NO cartoonish thick white sticker border!).
    static func paintCut(
        _ ctx: CGContext,
        path: CGPath,
        style: PetVisualStyle,
        colors: [CGColor],
        start: CGPoint,
        end: CGPoint,
        strokeColor: CGColor? = nil,
        strokeWidth: CGFloat = 1.2,
        shadowDepth: CGFloat = 1.0
    ) {
        let isFold = (style == .layeredPaper || style == .classicPixel)
        let isInk = (style == .inkStorybook)
        let isShadow = (style == .shadowPlay)

        // 1. Directional paper-relief drop shadow via lightweight vector fill offset (no wide stroked shadow or Gaussian blur)
        if shadowDepth > 0 {
            let offX: CGFloat = isFold ? (2.2 * shadowDepth) : (isShadow ? (1.1 * shadowDepth) : (0.4 * shadowDepth))
            let offY: CGFloat = isFold ? (3.8 * shadowDepth) : (isShadow ? (2.0 * shadowDepth) : (0.9 * shadowDepth))
            let baseAlpha: CGFloat = isShadow ? 0.46 : (isFold ? 0.34 : 0.09)
            let shRgb: UInt32 = isShadow ? 0x160711 : 0x2B2118

            if (isFold || isShadow) && shadowDepth >= 0.75 {
                ctx.saveGState()
                ctx.translateBy(x: offX * 1.15, y: offY * 1.15)
                ctx.addPath(path)
                ctx.setFillColor(hex(shRgb, baseAlpha * 0.34))
                ctx.fillPath(using: .evenOdd)
                ctx.restoreGState()
            }

            ctx.saveGState()
            ctx.translateBy(x: offX * 0.60, y: offY * 0.60)
            ctx.addPath(path)
            ctx.setFillColor(hex(shRgb, baseAlpha * 0.68))
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
        }

        // 2. Ink-wash mineral pigment outer bleed (inkStorybook only)
        if isInk {
            ctx.saveGState()
            ctx.setAlpha(0.16)
            ctx.addPath(path)
            ctx.setStrokeColor(colors.first ?? hex(0x31595D))
            ctx.setLineWidth(5.0)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // 3. Clipped mineral gradient (Xuan-paper grain is composited once at the end of draw())
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip(using: .evenOdd)

        if colors.count >= 2, let grad = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil) {
            ctx.drawLinearGradient(grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        } else if let c0 = colors.first {
            ctx.setFillColor(c0)
            ctx.fill(path.boundingBoxOfPath.insetBy(dx: -8, dy: -8))
        }

        // Crisp cut-paper top bevel highlight for Layered Papercut (distinct papercut relief)
        if isFold {
            ctx.saveGState()
            ctx.translateBy(x: -0.6, y: 1.4)
            ctx.addPath(path)
            ctx.setStrokeColor(hex(0xFFFBE2, 0.58))
            ctx.setLineWidth(2.0)
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.restoreGState()

        // 4. Contour stroke
        if let sc = strokeColor, strokeWidth > 0 {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setStrokeColor(isShadow ? hex(0xE8B458, 0.85) : sc)
            ctx.setLineWidth(isShadow ? max(strokeWidth, 1.35) : strokeWidth)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    // MARK: - Xuan-Paper Auspicious Cloud with Spiral Ochre Scrolls (Exact Reference Style!)

    static func drawXuanCloud(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        scale: CGFloat,
        style: PetVisualStyle,
        alpha: CGFloat = 1.0
    ) {
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.scaleBy(x: scale, y: scale)
        ctx.setAlpha(alpha)

        let p = CGMutablePath()
        p.move(to: CGPoint(x: -54, y: 10))
        p.addCurve(to: CGPoint(x: -36, y: -2), control1: CGPoint(x: -48, y: 3), control2: CGPoint(x: -44, y: -2))
        p.addCurve(to: CGPoint(x: -20, y: -10), control1: CGPoint(x: -33, y: -11), control2: CGPoint(x: -25, y: -14))
        p.addCurve(to: CGPoint(x: 6, y: -22), control1: CGPoint(x: -16, y: -24), control2: CGPoint(x: -2, y: -28))
        p.addCurve(to: CGPoint(x: 24, y: -8), control1: CGPoint(x: 16, y: -22), control2: CGPoint(x: 22, y: -15))
        p.addCurve(to: CGPoint(x: 42, y: -1), control1: CGPoint(x: 32, y: -12), control2: CGPoint(x: 39, y: -7))
        p.addCurve(to: CGPoint(x: 56, y: 10), control1: CGPoint(x: 50, y: 0), control2: CGPoint(x: 54, y: 5))
        p.addQuadCurve(to: CGPoint(x: -54, y: 10), control: CGPoint(x: 0, y: 13))
        p.closeSubpath()

        let colors: [CGColor]
        let swirlCol: CGColor
        switch style {
        case .shadowPlay:
            colors = [hex(0xE8B45A, 0.90), hex(0xB3682B, 0.88)]
            swirlCol = hex(0xFFF0B2, 0.55)
        case .inkStorybook:
            colors = [hex(0xF6F0D8, 0.94), hex(0xE3D9B9, 0.90)]
            swirlCol = hex(0xC2A476, 0.58)
        case .layeredPaper, .classicPixel:
            colors = [hex(0xF8F2DC, 0.96), hex(0xE6DCBC, 0.94)]
            swirlCol = hex(0xC5A675, 0.62)
        }

        paintCut(ctx, path: p, style: style, colors: colors, start: CGPoint(x: 0, y: -24), end: CGPoint(x: 0, y: 12), strokeColor: hex(0xB89F72, 0.30), strokeWidth: 0.7, shadowDepth: 0.75)

        // Delicate spiral ochre cloud curls (exact motif from the user's screenshot!)
        func drawSpiral(x: CGFloat, y: CGFloat, r: CGFloat, flip: CGFloat = 1.0) {
            ctx.saveGState()
            ctx.translateBy(x: x, y: y)
            ctx.scaleBy(x: flip, y: 1.0)
            let sp = CGMutablePath()
            sp.move(to: CGPoint(x: -r * 1.1, y: r * 0.45))
            sp.addCurve(to: CGPoint(x: r * 0.1, y: -r * 0.85), control1: CGPoint(x: -r * 1.15, y: -r * 0.45), control2: CGPoint(x: -r * 0.55, y: -r * 0.92))
            sp.addCurve(to: CGPoint(x: r * 0.82, y: r * 0.15), control1: CGPoint(x: r * 0.75, y: -r * 0.78), control2: CGPoint(x: r * 0.98, y: -r * 0.25))
            sp.addCurve(to: CGPoint(x: -r * 0.15, y: r * 0.42), control1: CGPoint(x: r * 0.62, y: r * 0.62), control2: CGPoint(x: 0, y: r * 0.68))
            sp.addCurve(to: CGPoint(x: r * 0.12, y: -r * 0.15), control1: CGPoint(x: -r * 0.38, y: r * 0.15), control2: CGPoint(x: -r * 0.18, y: -r * 0.22))
            ctx.addPath(sp)
            ctx.setStrokeColor(swirlCol)
            ctx.setLineWidth(1.15)
            ctx.strokePath()
            ctx.restoreGState()
        }

        drawSpiral(x: 2, y: -8, r: 7.2, flip: 1.0)
        drawSpiral(x: -24, y: 2, r: 5.0, flip: -1.0)
        drawSpiral(x: 26, y: 2, r: 4.8, flip: 1.0)

        ctx.restoreGState()
    }

    // =========================================================================
    // MARK: - 1. 青玉辰龙 (Original Full-Body Multi-Posture Mineral-Pigment Dragon)
    //    Absorbs the gongbi stone-cyan / matte-gold / Xuan-paper craft while
    //    realizing FinderX's full-body anatomy (spine, 4 claws, flame tail, pearl)
    //    and all 10 classical DragonPosture choreographies!
    // =========================================================================

    private struct DragonPalette {
        let dark: CGColor
        let mid: CGColor
        let fringe: CGColor
        let bright: CGColor
        let sun: CGColor
        let ink: CGColor
        let vermilion: CGColor
        let waveDark: CGColor
        let waveMid: CGColor
        let waveFoam: CGColor
    }

    private struct DragonSpineNode {
        var pt: CGPoint
        var ang: CGFloat
        var r: CGFloat
        var z: CGFloat
        var t: CGFloat
    }

    private static func dragonPalette(for style: PetVisualStyle) -> DragonPalette {
        let isShadow = (style == .shadowPlay)
        let isFold = (style == .layeredPaper || style == .classicPixel)
        return DragonPalette(
            dark:      isShadow ? hex(0x50232A) : (isFold ? hex(0x254C4E) : hex(0x245350)),
            mid:       isShadow ? hex(0x8A3826) : (isFold ? hex(0x40716A) : hex(0x78AB97)),
            fringe:    isShadow ? hex(0x943421) : (isFold ? hex(0x33605B) : hex(0x3F8179)),
            bright:    isShadow ? hex(0xE8983E) : (isFold ? hex(0xDFAD4D) : hex(0xC9A46A)),
            sun:       isShadow ? hex(0xFFE595) : (isFold ? hex(0xF8F3E0) : hex(0xE9E4CB)),
            ink:       isShadow ? hex(0x2A141C) : hex(0x1C3135),
            vermilion: isShadow ? hex(0xE8582A) : hex(0xCC4B2E),
            waveDark:  isShadow ? hex(0x4A1E24) : hex(0x264C59),
            waveMid:   isShadow ? hex(0x7A3224) : hex(0x709D9C),
            waveFoam:  isShadow ? hex(0xFFE294) : hex(0xF5EED8)
        )
    }

    /// Classical Eastern dragon anatomical taper along spine `t` (0 = whip-tail tip -> 1 = slender serpent neck).
    private static func fullDragonRadius(at t: CGFloat, scale s: CGFloat) -> CGFloat {
        let r: CGFloat
        if t < 0.32 {
            let u = t / 0.32
            r = 2.0 + u * u * 5.2
        } else if t < 0.46 {
            let u = (t - 0.32) / 0.14
            r = 7.2 + sin(u * .pi) * 1.6
        } else if t < 0.64 {
            let u = (t - 0.46) / 0.18
            r = 7.0 + u * 1.1
        } else if t < 0.78 {
            let u = (t - 0.64) / 0.14
            r = 8.1 + sin(u * .pi) * 1.5
        } else {
            let u = (t - 0.78) / 0.22
            r = 8.1 - u * 2.9
        }
        return r * s
    }

    private static func computeDragonTangents(_ nodes: inout [DragonSpineNode]) {
        guard nodes.count >= 2 else { return }
        for i in 0..<nodes.count {
            let prev = nodes[max(0, i - 1)].pt
            let next = nodes[min(nodes.count - 1, i + 1)].pt
            nodes[i].ang = atan2(next.y - prev.y, next.x - prev.x)
        }
    }

    /// Resolves the dragon's active facial expression from explicit user override or current posture & runtime state.
    private static func resolveDragonExpression(
        mode: DragonExpressionMode,
        state: PixelPetState,
        motion: DragonMotionState,
        audioActive: Bool,
        audioMood: AudioMusicMood = .calm
    ) -> DragonExpression {
        switch mode {
        case .majestic: return .majestic
        case .fierce:   return .fierce
        case .divine:   return .divine
        case .playful:  return .playful
        case .cute:     return .cute
        case .auto:     break
        }
        switch state {
        case .cleaningSkill: return .fierce
        case .typing(_, let hot): return hot ? .fierce : .cute
        case .happy: return .cute
        case .dragging, .peeking: return .playful
        case .scanningSkill: return .divine
        default: break
        }
        if audioActive {
            switch audioMood {
            case .intense:  return .fierce
            case .ethereal: return .divine
            case .bright:   return .playful
            case .groove:   return .cute
            case .calm:     return .majestic
            }
        }
        switch motion.posture {
        case .glidingPearl, .walkingStride, .ascendingSlow: return .majestic
        case .ascendingSwift, .emergingWaves:               return .fierce
        case .coiled, .cloudVeiled, .sleepingWaves:         return .divine
        case .cloudPeek, .descending:                       return .playful
        }
    }

    private static func drawMineralDragon(
        ctx: CGContext,
        style: PetVisualStyle,
        state: PixelPetState,
        phase: Double,
        motion: DragonMotionState,
        expressionMode: DragonExpressionMode,
        audioActive: Bool,
        audioMood: AudioMusicMood = .calm
    ) {
        let pal = dragonPalette(for: style)
        let bodyScale = CGFloat(max(0.80, min(1.08, motion.bodyScale)))
        let expression = resolveDragonExpression(mode: expressionMode, state: state, motion: motion, audioActive: audioActive, audioMood: audioMood)

        var happy = false
        var sleeping = false
        var typing = false
        var overheated = false
        var scanning = false
        var cleaning = false
        var liftedSwing: Double?
        var stageProgress: (isEntrance: Bool, p: Double)?
        var crossingProgress: Double?
        var peekState: (edge: PetScreenEdge, look: PetPeekDirection)?

        switch state {
        case .happy: happy = true
        case .sleeping: sleeping = true
        case .typing(_, let hot): typing = true; overheated = hot
        case .scanningSkill: scanning = true
        case .cleaningSkill: cleaning = true
        case .dragging(let sw): liftedSwing = sw
        case .stageExit(let p): stageProgress = (false, p)
        case .stageEntrance(let p): stageProgress = (true, p)
        case .crossingScreen(let p): crossingProgress = p
        case .peeking(let edge, let look): peekState = (edge, look)
        default: break
        }

        if let st = stageProgress {
            drawZodiacTransitionBackVFX(ctx, theme: .zodiacDragon, isEntrance: st.isEntrance, progress: st.p, phase: phase, style: style)
            let vis = st.isEntrance ? pow(st.p, 0.7) : pow(1.0 - st.p, 0.8)
            let liftY = st.isEntrance ? CGFloat((1.0 - st.p) * -22.0) : CGFloat(-st.p * 26.0)
            ctx.saveGState()
            ctx.setAlpha(CGFloat(max(0.0, min(1.0, vis))))
            ctx.translateBy(x: 100, y: 100 + liftY)
            let sc = CGFloat(0.62 + 0.38 * vis)
            ctx.scaleBy(x: sc, y: sc)
            ctx.translateBy(x: -100, y: -100)
        }

        if let cp = crossingProgress {
            drawZodiacCrossingBackVFX(ctx, theme: .zodiacDragon, progress: cp, phase: phase, style: style)
        }

        // Priority state overrides (dragging / sleeping / peeking) -> otherwise full 10-posture dispatch!
        if let swing = liftedSwing {
            drawLiftedFullDragon(ctx, style: style, pal: pal, swing: swing, phase: phase, expression: expression)
        } else if sleeping || motion.posture == .sleepingWaves {
            drawSleepingWavesDragon(ctx, style: style, pal: pal, phase: phase, expression: expression)
        } else if let peek = peekState {
            drawEdgePeekFullDragon(ctx, style: style, pal: pal, edge: peek.edge, look: peek.look, phase: phase, scale: bodyScale, expression: expression)
        } else {
            switch motion.posture {
            case .walkingStride:
                drawWalkingFullDragon(ctx, style: style, pal: pal, phase: phase, scale: bodyScale, lookBack: motion.lookBack, expression: expression, happy: happy, roaring: cleaning, typing: typing, overheated: overheated, scanning: scanning, audioActive: audioActive)
            case .coiled:
                drawCoiledFullDragon(ctx, style: style, pal: pal, phase: phase, scale: bodyScale, expression: expression, happy: happy, roaring: cleaning, typing: typing, scanning: scanning, audioActive: audioActive)
            case .cloudVeiled:
                drawCloudVeiledFullDragon(ctx, style: style, pal: pal, phase: phase, motion: motion, scale: bodyScale, expression: expression, happy: happy, roaring: cleaning, typing: typing, scanning: scanning, audioActive: audioActive)
            case .cloudPeek:
                drawCloudPeekFullDragon(ctx, style: style, pal: pal, phase: phase, scale: bodyScale, expression: expression, happy: happy, roaring: cleaning, typing: typing, scanning: scanning, audioActive: audioActive)
            case .emergingWaves:
                drawEmergingWavesFullDragon(ctx, style: style, pal: pal, phase: phase, scale: bodyScale, expression: expression, happy: happy, typing: typing, scanning: scanning, audioActive: audioActive)
            case .ascendingSlow, .ascendingSwift, .descending, .glidingPearl, .sleepingWaves:
                drawFlightFullDragon(ctx, style: style, pal: pal, phase: phase, motion: motion, scale: bodyScale, expression: expression, happy: happy, roaring: cleaning || motion.posture == .ascendingSwift, typing: typing, overheated: overheated, scanning: scanning, audioActive: audioActive)
            }
        }

        if cleaning {
            drawAuspiciousCleaningVFX(ctx, theme: .zodiacDragon, phase: phase, style: style)
        }

        if let cp = crossingProgress {
            drawZodiacCrossingFrontVFX(ctx, theme: .zodiacDragon, progress: cp, phase: phase, style: style)
        }

        if stageProgress != nil { ctx.restoreGState() }

        if let st = stageProgress {
            drawZodiacTransitionFrontVFX(ctx, theme: .zodiacDragon, isEntrance: st.isEntrance, progress: st.p, phase: phase, style: style)
        }
    }

    // MARK: 1A. Dynamic Full-Body Flight (行龙戏珠 · 缓升龙 · 急升龙 · 回降龙)

    private static func drawFlightFullDragon(
        _ ctx: CGContext,
        style: PetVisualStyle,
        pal: DragonPalette,
        phase: Double,
        motion: DragonMotionState,
        scale s: CGFloat,
        expression: DragonExpression,
        happy: Bool,
        roaring: Bool,
        typing: Bool,
        overheated: Bool,
        scanning: Bool,
        audioActive: Bool
    ) {
        let isSwift = (motion.posture == .ascendingSwift)
        let isAsc = (motion.posture == .ascendingSlow || isSwift)
        let isDesc = (motion.posture == .descending)

        let axisAngle: CGFloat
        if isSwift {
            axisAngle = CGFloat(max(-0.82, min(-0.56, min(motion.pitch, -0.62))))
        } else if isAsc {
            axisAngle = CGFloat(max(-0.54, min(-0.26, min(motion.pitch, -0.32))))
        } else if isDesc {
            axisAngle = CGFloat(max(0.28, min(0.68, max(motion.pitch, 0.36))))
        } else {
            axisAngle = CGFloat(max(-0.18, min(0.18, motion.pitch)))
        }

        let fx = cos(axisAngle), fy = sin(axisAngle)
        let nx = -fy, ny = fx // downward perpendicular normal in Y-down space

        // Clean silhouette over any desktop wallpaper + delicate drifting Xuan-paper mist clouds
        let drift = CGFloat(sin(phase * 0.55) * 4.0)
        drawXuanCloud(ctx, cx: 46 - drift, cy: 138, scale: 0.48, style: style, alpha: 0.74)
        drawXuanCloud(ctx, cx: 142 + drift * 0.7, cy: 60, scale: 0.40, style: style, alpha: 0.65)

        // Full-body 44-node lithe imperial double-S spine (三折九弯: whip-tail -> haunch -> waist -> chest -> slender arched neck)
        let spineLen: CGFloat = (isSwift ? 142.0 : 140.0) * s
        let centerX: CGFloat = 90.0 - fx * 4.0
        let centerY: CGFloat = 104.0 - fy * 4.0 + CGFloat(sin(phase * 0.75) * 2.5)

        let count = 34
        var nodes: [DragonSpineNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(count - 1)
            let along = (t - 0.5) * spineLen

            let baseArch: CGFloat
            if isSwift {
                baseArch = (-sin(t * .pi * 2.15) * 16.5 + (t > 0.72 ? -10.0 * ((t - 0.72) / 0.28) : 0.0)) * s
            } else if isDesc {
                baseArch = (-sin(t * .pi * 2.10 + 0.30) * 19.5) * s
            } else {
                // Lithe classical double-S imperial dragon flight profile (三折九弯)
                let arch = -sin((t - 0.08) * .pi * 2.40) * 20.0
                let proudNeck = (t > 0.74) ? -pow((t - 0.74) / 0.26, 1.25) * 14.5 : 0.0
                baseArch = (arch + proudNeck) * s
            }

            let tailWeight = pow(1.0 - t, 1.5)
            let ribbonWave = CGFloat(sin(phase * 1.05 - Double(1.0 - t) * 3.1)) * (2.0 + 9.5 * tailWeight) * s
            let lateral = baseArch + ribbonWave

            let pt = CGPoint(x: centerX + fx * along + nx * lateral, y: centerY + fy * along + ny * lateral)
            let r = fullDragonRadius(at: t, scale: s)
            let z = 0.25 + 0.55 * sin((t - 0.22) * .pi * 1.5)
            nodes.append(DragonSpineNode(pt: pt, ang: axisAngle, r: r, z: z, t: t))
        }
        computeDragonTangents(&nodes)

        let hindIdx = 12
        let frontIdx = 23
        let gaitA = CGFloat(sin(phase * 1.05))
        let gaitB = CGFloat(sin(phase * 1.05 + .pi))

        // 1. Far-side articulated dragon limbs (behind torso for 3D depth)
        drawDragonLimb(ctx, hip: nodes[hindIdx], isFront: false, isFar: true, stride: gaitB, groundedY: nil, style: style, pal: pal, scale: s)
        drawDragonLimb(ctx, hip: nodes[frontIdx], isFront: true, isFar: true, stride: gaitA, groundedY: nil, style: style, pal: pal, scale: s)

        // 2. Flowing slender willow-leaf dragon tail plume
        drawDragonTailPlume(ctx, tail: nodes[0], phase: phase, style: style, pal: pal, scale: s)

        // 3. Full serpentine body with dorsal spines, gold carp scales & clam-ribbed ventral belly
        drawDragonBodyRibbon(ctx, nodes: nodes, style: style, pal: pal, veiledShadow: false)

        // 4. Mid-layer small Xuan-paper cloud cushion tucked lightly under the waist ("踏云")
        let waistPt = nodes[17].pt
        drawXuanCloud(ctx, cx: waistPt.x + drift * 0.5, cy: waistPt.y + 18.0 * s, scale: 0.44 * s, style: style, alpha: 0.88)

        // 5. Near-side articulated dragon limbs (虎掌鹰爪 + 泥金肘毛)
        drawDragonLimb(ctx, hip: nodes[hindIdx], isFront: false, isFar: false, stride: gaitA, groundedY: nil, style: style, pal: pal, scale: s)
        drawDragonLimb(ctx, hip: nodes[frontIdx], isFront: true, isFar: false, stride: gaitB, groundedY: nil, style: style, pal: pal, scale: s)

        // 6. Proportional Noble Gongbi Dragon Head (~1:5.5 head-to-body ratio)
        let headNode = nodes[count - 1]
        let headAng: CGFloat = motion.lookBack
            ? max(-0.25, min(0.20, axisAngle * 0.35 - 0.08))
            : max(-0.55, min(0.48, axisAngle * 0.65 + CGFloat(sin(phase * 0.7) * 0.045)))
        let blink = !happy && !typing && !roaring && (sin(phase * 0.42) > 0.96)
        drawFullBodyDragonHead(
            ctx,
            at: headNode.pt,
            angle: headAng,
            scale: 0.098 * s,
            style: style,
            pal: pal,
            phase: phase,
            expression: expression,
            sleeping: false,
            happy: happy,
            blink: blink,
            roaring: roaring,
            lookBack: motion.lookBack,
            peekLook: nil
        )

        // 7. Luminous Antique-Gold Fire Pearl poised cleanly ahead of the snout with breathing room
        let pAng = motion.lookBack ? (headAng + .pi * 0.88) : headAng
        let pDist: CGFloat = 47.0 * s
        let bob = CGFloat(sin(phase * 0.95 + 0.4) * 4.5)
        let pearlPt = CGPoint(
            x: max(16, min(186, headNode.pt.x + cos(pAng) * pDist - sin(pAng) * bob)),
            y: max(16, min(184, headNode.pt.y + sin(pAng) * pDist + cos(pAng) * bob))
        )
        drawDragonPearl(ctx, at: pearlPt, phase: phase, style: style, pal: pal, radiant: happy || typing || roaring || motion.posture == .glidingPearl)

        // 8. Swift ascent calligraphic wind streaks
        if isSwift {
            ctx.saveGState()
            ctx.setStrokeColor(pal.sun.copy(alpha: 0.55) ?? pal.sun)
            ctx.setLineWidth(1.4)
            for k in 0..<3 {
                let prog = CGFloat((phase * 1.8 + Double(k) * 0.42).truncatingRemainder(dividingBy: 1.0))
                let sx = centerX + nx * CGFloat(k - 1) * 28.0 - fx * (prog * 60.0 - 20.0)
                let sy = centerY + ny * CGFloat(k - 1) * 28.0 - fy * (prog * 60.0 - 20.0)
                ctx.move(to: CGPoint(x: sx, y: sy))
                ctx.addLine(to: CGPoint(x: sx - fx * 22.0, y: sy - fy * 22.0))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }

        if typing || happy || audioActive || scanning {
            let bx = max(20, min(180, pearlPt.x + CGFloat(cos(phase * 2.0) * 10.0)))
            let by = max(20, min(170, pearlPt.y - 18.0 + CGFloat(sin(phase * 2.2) * 7.0)))
            drawVermilionButterfly(ctx, x: bx, y: by, scale: overheated ? 0.78 : 0.62, phase: phase, style: style)
        }
    }

    // MARK: 1B. Grounded Quadruped Stride (落地行龙 · 四足踏步漫行)

    private static func drawWalkingFullDragon(
        _ ctx: CGContext,
        style: PetVisualStyle,
        pal: DragonPalette,
        phase: Double,
        scale s: CGFloat,
        lookBack: Bool,
        expression: DragonExpression,
        happy: Bool,
        roaring: Bool,
        typing: Bool,
        overheated: Bool,
        scanning: Bool,
        audioActive: Bool
    ) {
        let groundY: CGFloat = 162.0
        let stepCycle = phase * 1.7
        let bodyBob = CGFloat(abs(sin(stepCycle)) * 2.5)

        // Ground mist wisps beneath stepping paws
        let puff = CGFloat(sin(stepCycle) * 4.5)
        drawXuanCloud(ctx, cx: 66 - puff, cy: groundY + 4, scale: 0.38, style: style, alpha: 0.62)
        drawXuanCloud(ctx, cx: 126 + puff, cy: groundY + 4, scale: 0.38, style: style, alpha: 0.62)

        // Lithe sinuous strolling spine: high sweeping whip-tail -> hind hip -> soft waist dip -> proud swan-neck!
        let count = 34
        var nodes: [DragonSpineNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(count - 1)
            let px: CGFloat
            let py: CGFloat
            if t < 0.34 {
                let u = t / 0.34
                px = 14.0 + u * 44.0
                let tailSway = CGFloat(sin(stepCycle * 0.55 - Double(1.0 - u) * 2.2)) * 6.5 * (1.0 - u)
                py = 138.0 - bodyBob * u - (1.0 - u) * 28.0 + sin(u * .pi) * 11.0 + tailSway
            } else if t < 0.72 {
                let u = (t - 0.34) / 0.38
                px = 58.0 + u * 62.0
                py = 138.0 + sin(u * .pi) * 11.0 - u * 5.0 - bodyBob
            } else {
                let u = (t - 0.72) / 0.28
                px = 120.0 + sin(u * .pi * 0.72) * 18.0
                py = 133.0 - u * 52.0 - bodyBob * 0.6
            }
            let r = fullDragonRadius(at: t, scale: s)
            nodes.append(DragonSpineNode(pt: CGPoint(x: px, y: py), ang: 0, r: r, z: 0.5, t: t))
        }
        computeDragonTangents(&nodes)

        let hindIdx = 12
        let frontIdx = 23
        let diagA = CGFloat(sin(stepCycle))
        let diagB = CGFloat(sin(stepCycle + .pi))

        // Far legs stepping in diagonal quadruped gait
        drawDragonLimb(ctx, hip: nodes[hindIdx], isFront: false, isFar: true, stride: diagA, groundedY: groundY - 3.0, style: style, pal: pal, scale: s)
        drawDragonLimb(ctx, hip: nodes[frontIdx], isFront: true, isFar: true, stride: diagB, groundedY: groundY - 3.0, style: style, pal: pal, scale: s)

        // Tail plume & full body ribbon
        drawDragonTailPlume(ctx, tail: nodes[0], phase: phase, style: style, pal: pal, scale: s)
        drawDragonBodyRibbon(ctx, nodes: nodes, style: style, pal: pal, veiledShadow: false)

        // Near legs planted cleanly on desktop ground plane
        drawDragonLimb(ctx, hip: nodes[hindIdx], isFront: false, isFar: false, stride: diagB, groundedY: groundY, style: style, pal: pal, scale: s)
        drawDragonLimb(ctx, hip: nodes[frontIdx], isFront: true, isFar: false, stride: diagA, groundedY: groundY, style: style, pal: pal, scale: s)

        // Noble head held proudly upright while striding
        let headNode = nodes[count - 1]
        let headAng = lookBack ? 0.08 : CGFloat(-0.06 + sin(stepCycle) * 0.035)
        let blink = !happy && !typing && !roaring && (sin(phase * 0.42) > 0.96)
        drawFullBodyDragonHead(
            ctx,
            at: headNode.pt,
            angle: headAng,
            scale: 0.098 * s,
            style: style,
            pal: pal,
            phase: phase,
            expression: expression,
            sleeping: false,
            happy: happy,
            blink: blink,
            roaring: roaring,
            lookBack: lookBack,
            peekLook: nil
        )

        let pearlPt = CGPoint(
            x: max(16, min(188, headNode.pt.x + (lookBack ? -45.0 : 44.0))),
            y: headNode.pt.y + 3.0 + CGFloat(sin(phase * 1.1) * 4.5)
        )
        drawDragonPearl(ctx, at: pearlPt, phase: phase, style: style, pal: pal, radiant: happy || typing || roaring)
    }

    // MARK: 1C. Coiled Dragon (盘曲护珠 · 古朴 C 形环抱火珠)

    private static func drawCoiledFullDragon(
        _ ctx: CGContext,
        style: PetVisualStyle,
        pal: DragonPalette,
        phase: Double,
        scale s: CGFloat,
        expression: DragonExpression,
        happy: Bool,
        roaring: Bool,
        typing: Bool,
        scanning: Bool,
        audioActive: Bool
    ) {
        let breathe = CGFloat(sin(phase * 0.75) * 2.2)
        let cx: CGFloat = 100.0
        let cy: CGFloat = 102.0 + breathe * 0.5
        let rx: CGFloat = 52.0 * s
        let ry: CGFloat = 46.0 * s

        drawXuanCloud(ctx, cx: 64, cy: 146, scale: 0.50, style: style, alpha: 0.72)
        drawXuanCloud(ctx, cx: 136, cy: 146, scale: 0.46, style: style, alpha: 0.70)

        // Clockwise elongated C-coil starting bottom-left -> sweeping over top -> slender neck curving inward on right!
        // Because it goes clockwise, dorsal normal (sin(ang), -cos(ang)) points OUTWARD everywhere!
        let count = 34
        var nodes: [DragonSpineNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(count - 1)
            let ang = CGFloat(0.74 * .pi) + t * CGFloat(1.48 * .pi)
            let ripple = CGFloat(sin(Double(t) * .pi * 2.0 - phase * 0.7)) * 2.2 * s
            let pt = CGPoint(x: cx + cos(ang) * (rx + ripple), y: cy + sin(ang) * (ry + ripple))
            let r = fullDragonRadius(at: t, scale: s * 0.96)
            nodes.append(DragonSpineNode(pt: pt, ang: ang + .pi * 0.5, r: r, z: 0.5, t: t))
        }
        computeDragonTangents(&nodes)

        drawDragonTailPlume(ctx, tail: nodes[0], phase: phase, style: style, pal: pal, scale: s * 0.96)
        drawDragonBodyRibbon(ctx, nodes: nodes, style: style, pal: pal, veiledShadow: false)

        // Two sleek claws gently gripping toward the center pearl
        drawDragonLimb(ctx, hip: nodes[12], isFront: false, isFar: false, stride: 0.1, groundedY: nil, style: style, pal: pal, scale: s * 0.88)
        drawDragonLimb(ctx, hip: nodes[23], isFront: true, isFar: false, stride: 0.3, groundedY: nil, style: style, pal: pal, scale: s * 0.88)

        // Head perched proudly on the right-upper coil gazing inward at the central pearl
        let headNode = nodes[count - 1]
        let blink = !happy && !typing && !roaring && (sin(phase * 0.42) > 0.96)
        drawFullBodyDragonHead(
            ctx,
            at: CGPoint(x: headNode.pt.x - 2.0, y: headNode.pt.y + 2.0),
            angle: -0.22,
            scale: 0.098 * s,
            style: style,
            pal: pal,
            phase: phase,
            expression: expression,
            sleeping: false,
            happy: happy,
            blink: blink,
            roaring: roaring,
            lookBack: true,
            peekLook: nil
        )

        // Luminous Dragon Pearl cradled right in the heart of the coil
        let pearlPt = CGPoint(x: cx + CGFloat(sin(phase * 0.8) * 3.0), y: cy + CGFloat(cos(phase * 0.9) * 3.5))
        drawDragonPearl(ctx, at: pearlPt, phase: phase, style: style, pal: pal, radiant: true)
        drawXuanCloud(ctx, cx: 96, cy: 158, scale: 0.58, style: style, alpha: 0.90)
    }

    // MARK: 1D. Cloud-Veiled Dragon (穿云见首不见尾 · 虚实相生)

    private static func drawCloudVeiledFullDragon(
        _ ctx: CGContext,
        style: PetVisualStyle,
        pal: DragonPalette,
        phase: Double,
        motion: DragonMotionState,
        scale s: CGFloat,
        expression: DragonExpression,
        happy: Bool,
        roaring: Bool,
        typing: Bool,
        scanning: Bool,
        audioActive: Bool
    ) {
        let axisAngle = CGFloat(max(-0.42, min(0.42, motion.pitch)))
        let fx = cos(axisAngle), fy = sin(axisAngle)
        let nx = -fy, ny = fx
        let drift = CGFloat(sin(phase * 0.5) * 4.0)

        let count = 38
        var nodes: [DragonSpineNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(count - 1)
            let along = (t - 0.5) * 142.0 * s
            let curve = -sin(t * .pi * 2.15 - 0.35) * 26.0 * s
            let wave = CGFloat(sin(phase * 0.75 - Double(1.0 - t) * 2.4)) * (2.0 + 6.5 * (1.0 - t)) * s
            let pt = CGPoint(x: 91.0 + fx * along + nx * (curve + wave), y: 102.0 + fy * along + ny * (curve + wave))
            let r = fullDragonRadius(at: t, scale: s * 1.04)
            let z = sin(t * .pi * 2.15 + 0.35)
            nodes.append(DragonSpineNode(pt: pt, ang: axisAngle, r: r, z: z, t: t))
        }
        computeDragonTangents(&nodes)

        // 1. Background cloud sea + warm sun disc
        fillOval(ctx, cx: 68, cy: 52, rx: 16, ry: 16, color: (style == .shadowPlay) ? hex(0xF5B153, 0.45) : hex(0xE29258, 0.62))
        drawXuanCloud(ctx, cx: 56 - drift, cy: 108, scale: 0.72, style: style, alpha: 0.78)
        drawXuanCloud(ctx, cx: 122 + drift, cy: 96, scale: 0.68, style: style, alpha: 0.76)

        // 2. Full veiled body behind mid-clouds
        drawDragonTailPlume(ctx, tail: nodes[0], phase: phase, style: style, pal: pal, scale: s)
        drawDragonBodyRibbon(ctx, nodes: nodes, style: style, pal: pal, veiledShadow: false)

        // 3. Billowing mid-layer Xuan-paper clouds veiling mid-trunk ("虚实相生")
        let veil1 = nodes[10].pt
        let veil2 = nodes[25].pt
        drawXuanCloud(ctx, cx: veil1.x - drift * 0.5, cy: veil1.y + 8.0, scale: 0.72 * s, style: style, alpha: 0.94)
        drawXuanCloud(ctx, cx: veil2.x + drift * 0.4, cy: veil2.y + 12.0, scale: 0.74 * s, style: style, alpha: 0.94)

        // 4. One dramatic tiger-eagle claw reaching out of the cloud rift!
        drawDragonLimb(ctx, hip: nodes[21], isFront: true, isFar: false, stride: CGFloat(sin(phase * 0.8)), groundedY: nil, style: style, pal: pal, scale: s * 1.04)

        // 5. Emerging proud head
        let headNode = nodes[count - 2]
        let headAng = max(-0.5, min(0.45, axisAngle * 0.55 + CGFloat(sin(phase * 0.5) * 0.05)))
        let blink = !happy && !typing && !roaring && (sin(phase * 0.42) > 0.96)
        drawFullBodyDragonHead(
            ctx,
            at: headNode.pt,
            angle: headAng,
            scale: 0.106 * s,
            style: style,
            pal: pal,
            phase: phase,
            expression: expression,
            sleeping: false,
            happy: happy,
            blink: blink,
            roaring: roaring,
            lookBack: motion.lookBack,
            peekLook: nil
        )

        // 6. Foreground cloud curl & pearl
        drawXuanCloud(ctx, cx: headNode.pt.x - fx * 18.0, cy: headNode.pt.y + 20.0, scale: 0.60 * s, style: style, alpha: 0.96)
        let pearlPt = CGPoint(x: max(16, min(188, headNode.pt.x + cos(headAng) * 46.0)), y: max(16, min(184, headNode.pt.y + sin(headAng) * 46.0 + CGFloat(sin(phase) * 4.0))))
        drawDragonPearl(ctx, at: pearlPt, phase: phase, style: style, pal: pal, radiant: true)
    }

    // MARK: 1E. Cloud Peek & Look-Back (云隙回首 · 探首回望)

    private static func drawCloudPeekFullDragon(
        _ ctx: CGContext,
        style: PetVisualStyle,
        pal: DragonPalette,
        phase: Double,
        scale s: CGFloat,
        expression: DragonExpression,
        happy: Bool,
        roaring: Bool,
        typing: Bool,
        scanning: Bool,
        audioActive: Bool
    ) {
        let sway = CGFloat(sin(phase * 0.65) * 4.0)

        fillOval(ctx, cx: 74, cy: 56, rx: 15, ry: 15, color: (style == .shadowPlay) ? hex(0xF5B153, 0.44) : hex(0xE29258, 0.62))
        drawXuanCloud(ctx, cx: 88, cy: 126, scale: 0.82, style: style, alpha: 0.80)

        // Graceful arched neck & upper torso emerging from clouds
        let count = 24
        var nodes: [DragonSpineNode] = []
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(count - 1)
            let px = 66.0 + t * 58.0 + sin(t * .pi * 1.1) * 10.0 * s
            let py = 136.0 - sin(t * .pi * 0.72) * 64.0 * s + sway * t
            let r = fullDragonRadius(at: 0.45 + t * 0.55, scale: s * 1.05)
            nodes.append(DragonSpineNode(pt: CGPoint(x: px, y: py), ang: -0.6, r: r, z: 0.7, t: 0.45 + t * 0.55))
        }
        computeDragonTangents(&nodes)
        drawDragonBodyRibbon(ctx, nodes: nodes, style: style, pal: pal, veiledShadow: false)

        // Front claw gripping the cloud bank
        drawDragonLimb(ctx, hip: nodes[12], isFront: true, isFar: false, stride: 0.2, groundedY: nil, style: style, pal: pal, scale: s * 0.96)

        // Head looking BACK gracefully toward the pearl
        let headNode = nodes[count - 1]
        let blink = !happy && !typing && !roaring && (sin(phase * 0.4) > 0.96)
        drawFullBodyDragonHead(
            ctx,
            at: headNode.pt,
            angle: 0.12 + CGFloat(sin(phase * 0.55) * 0.05),
            scale: 0.110 * s,
            style: style,
            pal: pal,
            phase: phase,
            expression: expression,
            sleeping: false,
            happy: happy,
            blink: blink,
            roaring: roaring,
            lookBack: true,
            peekLook: nil
        )

        drawXuanCloud(ctx, cx: 108, cy: 136, scale: 0.82, style: style, alpha: 0.96)
        drawXuanCloud(ctx, cx: 60, cy: 146, scale: 0.62, style: style, alpha: 0.94)
        let pearlPt = CGPoint(x: 62.0 + CGFloat(sin(phase * 0.8) * 4.5), y: 74.0 + CGFloat(cos(phase * 0.7) * 5.0))
        drawDragonPearl(ctx, at: pearlPt, phase: phase, style: style, pal: pal, radiant: true)
    }

    // MARK: 1F. Emerging from Waves (潜渊出水 · 破浪腾空)

    private static func drawEmergingWavesFullDragon(
        _ ctx: CGContext,
        style: PetVisualStyle,
        pal: DragonPalette,
        phase: Double,
        scale s: CGFloat,
        expression: DragonExpression,
        happy: Bool,
        typing: Bool,
        scanning: Bool,
        audioActive: Bool
    ) {
        drawXuanCloud(ctx, cx: 54, cy: 52, scale: 0.44, style: style, alpha: 0.72)
        drawInkWaves(ctx, baseY: 140, phase: phase * 0.9, style: style, pal: pal, backLayer: true)

        let count = 34
        var nodes: [DragonSpineNode] = []
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(count - 1)
            let px: CGFloat
            let py: CGFloat
            if t < 0.46 {
                let u = t / 0.46
                px = 34.0 + u * 62.0
                py = 148.0 - sin(u * .pi) * 42.0 * s + CGFloat(sin(phase * 0.9 + Double(u) * 2.5) * 2.8)
            } else {
                let u = (t - 0.46) / 0.54
                px = 96.0 + u * 36.0 * s + CGFloat(sin(Double(u) * .pi * 1.1 - phase * 0.6)) * 7.5 * s
                py = 146.0 - u * 82.0 * s
            }
            let r = fullDragonRadius(at: t, scale: s * 1.02)
            nodes.append(DragonSpineNode(pt: CGPoint(x: px, y: py), ang: -0.9, r: r, z: 0.6, t: t))
        }
        computeDragonTangents(&nodes)

        drawDragonBodyRibbon(ctx, nodes: nodes, style: style, pal: pal, veiledShadow: false)
        drawDragonLimb(ctx, hip: nodes[24], isFront: true, isFar: false, stride: 0.5, groundedY: nil, style: style, pal: pal, scale: s * 0.98)

        let headNode = nodes[count - 1]
        drawFullBodyDragonHead(
            ctx,
            at: headNode.pt,
            angle: -0.34 + CGFloat(sin(phase * 0.65) * 0.06),
            scale: 0.104 * s,
            style: style,
            pal: pal,
            phase: phase,
            expression: expression,
            sleeping: false,
            happy: happy,
            blink: false,
            roaring: true,
            lookBack: false,
            peekLook: nil
        )

        drawInkWaves(ctx, baseY: 152, phase: phase * 1.15, style: style, pal: pal, backLayer: false)

        // Delicate ivory sea-spray droplets arching out of the wave break
        for k in 0..<6 {
            let p = CGFloat((phase * 1.4 + Double(k) * 0.55).truncatingRemainder(dividingBy: 1.0))
            let side: CGFloat = (k % 2 == 0) ? 1.0 : -1.0
            let sx = 98.0 + side * (8.0 + p * 32.0)
            let sy = 146.0 - p * 38.0 + p * p * 30.0
            fillOval(ctx, cx: sx, cy: sy, rx: 2.2 * (1.0 - p * 0.5), ry: 2.2 * (1.0 - p * 0.5), color: pal.waveFoam.copy(alpha: 0.85 * (1.0 - p)) ?? pal.waveFoam)
        }

        let pearlPt = CGPoint(x: min(188, headNode.pt.x + 44.0), y: max(20, headNode.pt.y - 14.0 + CGFloat(sin(phase) * 4.0)))
        drawDragonPearl(ctx, at: pearlPt, phase: phase, style: style, pal: pal, radiant: true)
    }

    // MARK: 1G. Sleeping in Waves (潜龙勿用 · 静卧碧波)

    private static func drawSleepingWavesDragon(
        _ ctx: CGContext,
        style: PetVisualStyle,
        pal: DragonPalette,
        phase: Double,
        expression: DragonExpression
    ) {
        let breathe = CGFloat(sin(phase * 0.65) * 2.5)
        drawXuanCloud(ctx, cx: 58, cy: 76, scale: 0.44, style: style, alpha: 0.62)
        drawInkWaves(ctx, baseY: 136, phase: phase * 0.5, style: style, pal: pal, backLayer: true)

        let count = 32
        var nodes: [DragonSpineNode] = []
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(count - 1)
            let ang = CGFloat(.pi * 1.04) - t * CGFloat(.pi * 1.08)
            let pt = CGPoint(x: 92.0 + cos(ang) * 48.0, y: 130.0 + breathe - sin(ang) * 26.0)
            let r = fullDragonRadius(at: t, scale: 0.96)
            nodes.append(DragonSpineNode(pt: pt, ang: 0, r: r, z: 0.5, t: t))
        }
        computeDragonTangents(&nodes)

        drawDragonTailPlume(ctx, tail: nodes[0], phase: phase * 0.5, style: style, pal: pal, scale: 0.90)
        drawDragonBodyRibbon(ctx, nodes: nodes, style: style, pal: pal, veiledShadow: false)

        let headNode = nodes[count - 1]
        drawFullBodyDragonHead(
            ctx,
            at: CGPoint(x: headNode.pt.x - 4.0, y: headNode.pt.y - 6.0),
            angle: 0.14,
            scale: 0.102,
            style: style,
            pal: pal,
            phase: phase * 0.35,
            expression: expression,
            sleeping: true,
            happy: false,
            blink: false,
            roaring: false,
            lookBack: false,
            peekLook: nil
        )

        drawDragonPearl(ctx, at: CGPoint(x: 168, y: 124 + CGFloat(sin(phase * 0.65 + 1.0) * 2.5)), phase: phase * 0.45, style: style, pal: pal, radiant: false)
        drawInkWaves(ctx, baseY: 148, phase: phase * 0.65, style: style, pal: pal, backLayer: false)
        drawSleepWisps(ctx, x: 144, y: 78, phase: phase, style: style)
    }

    // MARK: 1H. Picked-Up / Lifted Dragon (提拎龙颈 · 龙尾晃荡)

    private static func drawLiftedFullDragon(
        _ ctx: CGContext,
        style: PetVisualStyle,
        pal: DragonPalette,
        swing: Double,
        phase: Double,
        expression: DragonExpression
    ) {
        let clamped = CGFloat(max(-1.0, min(1.0, swing)))
        let pivotX: CGFloat = 100.0
        let pivotY: CGFloat = 46.0
        let s: CGFloat = 0.94

        // Dangling vertical S-spine swinging like a pendulum from nape down to tail
        let count = 42
        var nodes: [DragonSpineNode] = []
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(count - 1)
            let hang = 1.0 - t
            let pend = clamped * pow(hang, 1.15) * 50.0
            let wiggle = CGFloat(sin(phase * 3.4 - Double(hang) * 4.2)) * (3.5 + hang * 11.0)
            let sCurl = sin(hang * .pi * 2.05) * 17.0
            let pt = CGPoint(x: pivotX + pend + sCurl + wiggle * 0.5, y: pivotY + hang * 124.0)
            let r = fullDragonRadius(at: t, scale: s)
            nodes.append(DragonSpineNode(pt: pt, ang: -.pi * 0.5, r: r, z: 0.5, t: t))
        }
        computeDragonTangents(&nodes)

        let flailA = CGFloat(sin(phase * 5.0) * 1.2)
        let flailB = CGFloat(sin(phase * 5.0 + .pi) * 1.2)
        drawDragonLimb(ctx, hip: nodes[15], isFront: false, isFar: true, stride: flailB, groundedY: nil, style: style, pal: pal, scale: s)
        drawDragonLimb(ctx, hip: nodes[28], isFront: true, isFar: true, stride: flailA, groundedY: nil, style: style, pal: pal, scale: s)

        drawDragonTailPlume(ctx, tail: nodes[0], phase: phase * 1.6, style: style, pal: pal, scale: s)
        drawDragonBodyRibbon(ctx, nodes: nodes, style: style, pal: pal, veiledShadow: false)

        drawDragonLimb(ctx, hip: nodes[15], isFront: false, isFar: false, stride: flailA, groundedY: nil, style: style, pal: pal, scale: s)
        drawDragonLimb(ctx, hip: nodes[28], isFront: true, isFar: false, stride: flailB, groundedY: nil, style: style, pal: pal, scale: s)

        let headNode = nodes[count - 1]
        drawFullBodyDragonHead(
            ctx,
            at: CGPoint(x: headNode.pt.x + 2.0, y: headNode.pt.y + 2.0),
            angle: max(-0.42, min(0.42, clamped * 0.34 + CGFloat(sin(phase * 2.5) * 0.08))),
            scale: 0.100 * s,
            style: style,
            pal: pal,
            phase: phase * 1.6,
            expression: expression,
            sleeping: false,
            happy: false,
            blink: false,
            roaring: abs(clamped) > 0.35,
            lookBack: false,
            peekLook: nil
        )
    }

    // MARK: 1I. Screen-Edge Peek (扒缘望气 · 探首巡屏)

    private static func drawEdgePeekFullDragon(
        _ ctx: CGContext,
        style: PetVisualStyle,
        pal: DragonPalette,
        edge: PetScreenEdge,
        look: PetPeekDirection,
        phase: Double,
        scale s: CGFloat,
        expression: DragonExpression
    ) {
        let isVert = (edge == .left || edge == .right)
        let isTop = (edge == .top)
        let sway = CGFloat(sin(phase * 0.85) * 3.5)

        var nodes: [DragonSpineNode] = []
        let count = 34
        if isVert {
            let headTiltY: CGFloat = (look == .up) ? -14.0 : ((look == .down) ? 14.0 : 0.0)
            for i in 0..<count {
                let t = CGFloat(i) / CGFloat(count - 1)
                let px: CGFloat
                let py: CGFloat
                if t < 0.36 {
                    let u = t / 0.36
                    px = 52.0 + u * 66.0
                    py = 160.0 - sin(u * .pi * 0.8) * 18.0 + sway * (1.0 - u)
                } else if t < 0.78 {
                    let u = (t - 0.36) / 0.42
                    px = 118.0 + sin(u * .pi) * 18.0 + u * 14.0
                    py = 148.0 - u * 62.0
                } else {
                    let u = (t - 0.78) / 0.22
                    px = 132.0 + u * 18.0
                    py = 86.0 - u * 6.0 + u * headTiltY
                }
                nodes.append(DragonSpineNode(pt: CGPoint(x: px, y: py), ang: 0, r: fullDragonRadius(at: t, scale: s), z: 0.5, t: t))
            }
        } else {
            let baseY: CGFloat = isTop ? 68.0 : 142.0
            for i in 0..<count {
                let t = CGFloat(i) / CGFloat(count - 1)
                let px = 30.0 + t * 112.0
                let arch = sin(t * .pi * 1.4) * (isTop ? 10.0 : -10.0)
                let neckLift = (t > 0.74) ? pow((t - 0.74) / 0.26, 1.2) * (isTop ? 24.0 : -28.0) : 0.0
                let py = baseY + arch + neckLift + sway * (1.0 - t) * 0.7
                nodes.append(DragonSpineNode(pt: CGPoint(x: px, y: py), ang: 0, r: fullDragonRadius(at: t, scale: s), z: 0.5, t: t))
            }
        }
        computeDragonTangents(&nodes)

        drawDragonTailPlume(ctx, tail: nodes[0], phase: phase, style: style, pal: pal, scale: s)
        drawDragonBodyRibbon(ctx, nodes: nodes, style: style, pal: pal, veiledShadow: false)
        drawDragonLimb(ctx, hip: nodes[13], isFront: false, isFar: false, stride: 0.1, groundedY: nil, style: style, pal: pal, scale: s * 0.92)
        drawDragonLimb(ctx, hip: nodes[25], isFront: true, isFar: false, stride: 0.3, groundedY: nil, style: style, pal: pal, scale: s * 0.94)

        let headNode = nodes[count - 1]
        let headAng: CGFloat = isVert ? ((look == .up) ? -0.45 : ((look == .down) ? 0.45 : 0.0)) : (isTop ? 0.24 : -0.10)
        drawFullBodyDragonHead(
            ctx,
            at: headNode.pt,
            angle: headAng,
            scale: 0.100 * s,
            style: style,
            pal: pal,
            phase: phase,
            expression: expression,
            sleeping: false,
            happy: false,
            blink: false,
            roaring: false,
            lookBack: false,
            peekLook: look
        )
    }

    // MARK: - Full-Body Dragon Sub-Composers (Body Ribbon, Scales, Spines, 4 Limbs, Flame Tail, Gongbi Head, Pearl, Ink Waves)

    private static func drawDragonBodyRibbon(
        _ ctx: CGContext,
        nodes: [DragonSpineNode],
        style: PetVisualStyle,
        pal: DragonPalette,
        veiledShadow: Bool
    ) {
        guard nodes.count >= 4 else { return }

        // 1. Serrated Mineral-Teal & Matte-Gold Dorsal Spines along the DORSAL edge (-y in local tangent space!)
        let spinesFill = CGMutablePath()
        let spinesRib = CGMutablePath()
        for idx in stride(from: 2, to: nodes.count - 4, by: 2) {
            let s = nodes[idx]
            let finH = max(3.8, s.r * 0.78)
            let t = CGAffineTransform(translationX: s.pt.x, y: s.pt.y).rotated(by: s.ang)
            spinesFill.move(to: CGPoint(x: 3.2, y: -s.r + 1.0), transform: t)
            spinesFill.addQuadCurve(to: CGPoint(x: -7.0, y: -s.r - finH), control: CGPoint(x: 0.8, y: -s.r - finH * 0.85), transform: t)
            spinesFill.addQuadCurve(to: CGPoint(x: -4.2, y: -s.r + 1.0), control: CGPoint(x: -3.2, y: -s.r - finH * 0.45), transform: t)
            spinesFill.closeSubpath()

            spinesRib.move(to: CGPoint(x: 0.8, y: -s.r + 0.2), transform: t)
            spinesRib.addQuadCurve(to: CGPoint(x: -4.5, y: -s.r - finH * 0.78), control: CGPoint(x: -0.6, y: -s.r - finH * 0.5), transform: t)
        }
        ctx.addPath(spinesFill)
        ctx.setFillColor(pal.fringe)
        ctx.fillPath()
        ctx.addPath(spinesRib)
        ctx.setStrokeColor(pal.bright)
        ctx.setLineWidth(1.0)
        ctx.strokePath()

        // 2. Smooth Tapered Body Ribbon
        var dorsalRail: [CGPoint] = []
        var ventralRail: [CGPoint] = []
        for s in nodes {
            // Forward = (cos, sin), Dorsal/Up = (sin, -cos) in Y-down space
            let ux = sin(s.ang), uy = -cos(s.ang)
            dorsalRail.append(CGPoint(x: s.pt.x + ux * s.r, y: s.pt.y + uy * s.r))
            ventralRail.append(CGPoint(x: s.pt.x - ux * s.r, y: s.pt.y - uy * s.r))
        }

        let bodyPath = CGMutablePath()
        bodyPath.move(to: dorsalRail[0])
        for i in 1..<dorsalRail.count { bodyPath.addLine(to: dorsalRail[i]) }
        for i in stride(from: ventralRail.count - 1, through: 0, by: -1) { bodyPath.addLine(to: ventralRail[i]) }
        bodyPath.closeSubpath()

        let startPt = nodes.last?.pt ?? CGPoint(x: 150, y: 60)
        let endPt = nodes.first?.pt ?? CGPoint(x: 40, y: 140)
        paintCut(
            ctx,
            path: bodyPath,
            style: style,
            colors: veiledShadow ? [pal.dark.copy(alpha: 0.55) ?? pal.dark, pal.mid.copy(alpha: 0.45) ?? pal.mid] : (style == .inkStorybook ? [pal.dark, pal.mid, hex(0x93B5A0), pal.dark] : [pal.dark, pal.mid, pal.dark, pal.mid]),
            start: startPt,
            end: endPt,
            strokeColor: pal.dark,
            strokeWidth: 1.25,
            shadowDepth: veiledShadow ? 0.3 : 0.95
        )

        // 3. Clipped Ventral Ivory-Gold Belly Band (腹似蜃) + Overlapping Matte-Gold Carp Scales (鳞似鱼)
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()

        // Soft warm-ivory ventral belly band along the inner/lower 30% of torso
        let bellyPath = CGMutablePath()
        for i in 0..<nodes.count {
            let s = nodes[i]
            let ux = sin(s.ang), uy = -cos(s.ang)
            let p = CGPoint(x: s.pt.x - ux * (s.r * 0.48), y: s.pt.y - uy * (s.r * 0.48))
            if i == 0 { bellyPath.move(to: p) } else { bellyPath.addLine(to: p) }
        }
        for i in stride(from: ventralRail.count - 1, through: 0, by: -1) { bellyPath.addLine(to: ventralRail[i]) }
        bellyPath.closeSubpath()
        ctx.addPath(bellyPath)
        ctx.setFillColor(pal.sun.copy(alpha: style == .shadowPlay ? 0.28 : 0.42) ?? pal.sun)
        ctx.fillPath()

        let isInk = style == .inkStorybook
        // Celadon wash: reserve a light strip of the curved spine and leave
        // intervals between the scale clusters. The articulated geometry is
        // unchanged, but the finish reads like a brush, not a gilded stencil.
        if isInk {
            let reflectedWash = CGMutablePath()
            let dryBrush = CGMutablePath()
            for (i, n) in nodes.enumerated() {
                let u = CGFloat(i) / CGFloat(max(1, nodes.count - 1))
                let pt = CGPoint(x: n.pt.x + sin(n.ang) * n.r * 0.58,
                                 y: n.pt.y - cos(n.ang) * n.r * 0.58)
                if i == 0 { reflectedWash.move(to: pt) } else { reflectedWash.addLine(to: pt) }
                if i % 7 == 1 { dryBrush.move(to: pt) }
                if i % 7 == 2 || i % 7 == 3 {
                    let lift = sin(.pi * u) * n.r * 0.12
                    dryBrush.addLine(to: CGPoint(x: pt.x + sin(n.ang) * lift, y: pt.y - cos(n.ang) * lift))
                }
            }
            ctx.addPath(reflectedWash)
            ctx.setStrokeColor(hex(0xC4D7B8, 0.25))
            ctx.setLineWidth(2.3)
            ctx.strokePath()
            ctx.addPath(dryBrush)
            ctx.setStrokeColor(hex(0xF3EBD0, 0.64))
            ctx.setLineWidth(0.84)
            ctx.strokePath()
        }

        let ribsPath = CGMutablePath()
        let scalesPath = CGMutablePath()
        for idx in stride(from: 2, to: nodes.count - 1, by: isInk ? 4 : 3) {
            let s = nodes[idx]
            let t = CGAffineTransform(translationX: s.pt.x, y: s.pt.y).rotated(by: s.ang)

            // Clam-plate ventral rib stroke
            ribsPath.move(to: CGPoint(x: 0, y: s.r * 0.46), transform: t)
            ribsPath.addQuadCurve(to: CGPoint(x: -3.2, y: s.r * 1.05), control: CGPoint(x: -1.0, y: s.r * 0.80), transform: t)

            // 2-3 staggered rows of delicate antique-gold fish scales
            let rows = isInk ? (idx % 8 == 2 ? [-1, 0] : [0, 1]) : ((s.r > 7.5) ? [-1, 0, 1] : [-1, 0])
            for row in rows {
                let yOff = CGFloat(row) * (s.r * 0.34) - s.r * 0.14
                let xOff: CGFloat = (row % 2 != 0) ? -2.2 : 0.0
                scalesPath.move(to: CGPoint(x: xOff + 0.5, y: yOff - 2.4), transform: t)
                scalesPath.addQuadCurve(to: CGPoint(x: xOff + 0.5, y: yOff + 2.4), control: CGPoint(x: xOff - 4.2, y: yOff), transform: t)
            }
        }
        ctx.addPath(ribsPath)
        ctx.setStrokeColor(pal.bright.copy(alpha: isInk ? 0.55 : 0.85) ?? pal.bright)
        ctx.setLineWidth(0.9)
        ctx.strokePath()
        ctx.addPath(scalesPath)
        ctx.setStrokeColor(pal.bright.copy(alpha: isInk ? 0.54 : 0.90) ?? pal.bright)
        ctx.setLineWidth(0.95)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Articulated 2-Joint Dragon Limb: Muscular Shoulder/Thigh -> Elbow Flame Tuft (肘毛) -> Forearm -> Tiger Palm & 4 Eagle Talons!
    private static func drawDragonLimb(
        _ ctx: CGContext,
        hip: DragonSpineNode,
        isFront: Bool,
        isFar: Bool,
        stride: CGFloat,
        groundedY: CGFloat?,
        style: PetVisualStyle,
        pal: DragonPalette,
        scale s: CGFloat
    ) {
        let fx = cos(hip.ang), fy = sin(hip.ang)
        let downX = -sin(hip.ang), downY = cos(hip.ang)

        let hipPt: CGPoint
        let kneePt: CGPoint
        let pawPt: CGPoint

        if let gY = groundedY {
            let farShift: CGFloat = isFar ? 6.0 : 0.0
            hipPt = CGPoint(x: hip.pt.x + farShift, y: hip.pt.y + hip.r * 0.35)
            let reach = stride * 8.5 * s
            let lift = max(0, stride) * 5.0 * s
            pawPt = CGPoint(x: hipPt.x + (isFront ? 5.5 : -3.0) * s + reach, y: min(gY, gY - lift))
            kneePt = CGPoint(
                x: (hipPt.x + pawPt.x) * 0.5 + (isFront ? -5.5 : -7.5) * s,
                y: (hipPt.y + pawPt.y) * 0.5 + 1.0 * s
            )
        } else {
            let farShift: CGFloat = isFar ? 6.0 : 0.0
            hipPt = CGPoint(x: hip.pt.x + fx * farShift + downX * (hip.r * 0.42), y: hip.pt.y + fy * farShift + downY * (hip.r * 0.42))
            if isFront {
                let sw = stride * 4.5
                kneePt = CGPoint(x: hipPt.x + (-fx * 6.5 + downX * 11.0) * s, y: hipPt.y + (-fy * 6.5 + downY * 11.0) * s)
                pawPt = CGPoint(x: kneePt.x + (fx * (12.5 + sw) + downX * 4.5) * s, y: kneePt.y + (fy * (12.5 + sw) + downY * 4.5) * s)
            } else {
                let sw = stride * 5.0
                kneePt = CGPoint(x: hipPt.x + (-fx * 8.0 + downX * 10.5) * s, y: hipPt.y + (-fy * 8.0 + downY * 10.5) * s)
                pawPt = CGPoint(x: kneePt.x + (fx * (6.5 + sw) + downX * 8.5) * s, y: kneePt.y + (fy * (6.5 + sw) + downY * 8.5) * s)
            }
        }

        // Sleek Z-fold organic Bézier limb (hip -> crisp elbow/knee -> slender ankle -> paw)
        let ang1 = atan2(kneePt.y - hipPt.y, kneePt.x - hipPt.x)
        let ang2 = atan2(pawPt.y - kneePt.y, pawPt.x - kneePt.x)
        let n1x = -sin(ang1), n1y = cos(ang1)
        let n2x = -sin(ang2), n2y = cos(ang2)
        let nMidX = (n1x + n2x) * 0.55, nMidY = (n1y + n2y) * 0.55
        let rHip: CGFloat = 3.4 * s
        let rKnee: CGFloat = 2.3 * s
        let rPaw: CGFloat = 1.55 * s

        let limbPath = CGMutablePath()
        limbPath.move(to: CGPoint(x: hipPt.x + n1x * rHip, y: hipPt.y + n1y * rHip))
        limbPath.addQuadCurve(
            to: CGPoint(x: pawPt.x + n2x * rPaw, y: pawPt.y + n2y * rPaw),
            control: CGPoint(x: kneePt.x + nMidX * rKnee * 1.20, y: kneePt.y + nMidY * rKnee * 1.20)
        )
        limbPath.addLine(to: CGPoint(x: pawPt.x - n2x * rPaw, y: pawPt.y - n2y * rPaw))
        limbPath.addQuadCurve(
            to: CGPoint(x: hipPt.x - n1x * rHip, y: hipPt.y - n1y * rHip),
            control: CGPoint(x: kneePt.x - nMidX * rKnee * 1.10, y: kneePt.y - nMidY * rKnee * 1.10)
        )
        limbPath.closeSubpath()

        let limbColors = isFar ? [pal.dark, pal.dark] : [pal.mid, pal.dark]
        paintCut(ctx, path: limbPath, style: style, colors: limbColors, start: hipPt, end: pawPt, strokeColor: pal.dark, strokeWidth: 0.85, shadowDepth: isFar ? 0.25 : 0.65)

        // Airy Matte-Gold Elbow Flame Wisp (飘逸肘毛) anchored directly on the true quadratic Bézier elbow midpoint
        if !isFar {
            let elbowPt = CGPoint(
                x: 0.25 * hipPt.x + 0.5 * kneePt.x + 0.25 * pawPt.x,
                y: 0.25 * hipPt.y + 0.5 * kneePt.y + 0.25 * pawPt.y
            )
            let tuft = CGMutablePath()
            tuft.move(to: elbowPt)
            tuft.addQuadCurve(to: CGPoint(x: elbowPt.x - 11.5 * s, y: elbowPt.y - 3.2 * s), control: CGPoint(x: elbowPt.x - 5.5 * s, y: elbowPt.y - 4.4 * s))
            tuft.addQuadCurve(to: CGPoint(x: elbowPt.x - 8.5 * s, y: elbowPt.y + 2.2 * s), control: CGPoint(x: elbowPt.x - 6.2 * s, y: elbowPt.y + 0.2 * s))
            tuft.addQuadCurve(to: elbowPt, control: CGPoint(x: elbowPt.x - 3.6 * s, y: elbowPt.y + 2.2 * s))
            tuft.closeSubpath()
            ctx.addPath(tuft)
            ctx.setFillColor(pal.bright)
            ctx.fillPath()
        }

        // Compact Tiger Palm (掌似虎) + 5 Delicate Ivory-Gold Imperial Eagle Talons (五爪金龙 · 爪似鹰)
        fillOval(ctx, cx: pawPt.x, cy: pawPt.y, rx: 2.7 * s, ry: 2.3 * s, color: isFar ? pal.dark : pal.mid)
        let clawAngles: [CGFloat] = (groundedY != nil)
            ? [-0.55, -0.20, 0.14, 0.48, 2.72]
            : [-0.95, -0.45, 0.05, 0.55, 1.85]
        let clawColor = pal.bright
        for ca in clawAngles {
            let isRearClaw = ca > 1.2
            let len: CGFloat = (isRearClaw ? 5.8 : 6.6) * s
            let curveBias: CGFloat = isRearClaw ? 0.25 : -0.22
            let tip = CGPoint(x: pawPt.x + cos(ca) * len, y: pawPt.y + sin(ca) * len)
            let ctrl = CGPoint(x: pawPt.x + cos(ca + curveBias) * (len * 0.62), y: pawPt.y + sin(ca + curveBias) * (len * 0.62))
            let claw = CGMutablePath()
            claw.move(to: pawPt)
            claw.addQuadCurve(to: tip, control: ctrl)
            ctx.addPath(claw)
            ctx.setStrokeColor(pal.ink)
            ctx.setLineWidth(1.55 * s)
            ctx.strokePath()
            ctx.addPath(claw)
            ctx.setStrokeColor(clawColor)
            ctx.setLineWidth(0.92 * s)
            ctx.strokePath()
        }
    }

    /// Slender Calligraphic Willow-Leaf Stone-Cyan & Matte-Gold Dragon Tail Plume (修长柳叶龙尾焰羽)
    private static func drawDragonTailPlume(
        _ ctx: CGContext,
        tail: DragonSpineNode,
        phase: Double,
        style: PetVisualStyle,
        pal: DragonPalette,
        scale s: CGFloat
    ) {
        let sway = CGFloat(sin(phase * 1.25) * 0.16)
        ctx.saveGState()
        ctx.translateBy(x: tail.pt.x, y: tail.pt.y)
        ctx.rotate(by: tail.ang + .pi + sway)
        ctx.scaleBy(x: s, y: s)

        let plume = CGMutablePath()
        plume.move(to: CGPoint(x: -1, y: 0))
        plume.addCurve(to: CGPoint(x: 24, y: -7.5), control1: CGPoint(x: 7, y: -6.2), control2: CGPoint(x: 16, y: -8.0))
        plume.addQuadCurve(to: CGPoint(x: 15, y: -1.5), control: CGPoint(x: 18, y: -3.0))
        plume.addQuadCurve(to: CGPoint(x: 34, y: 0.5), control: CGPoint(x: 25, y: -2.2))
        plume.addQuadCurve(to: CGPoint(x: 15, y: 3.5), control: CGPoint(x: 23, y: 4.5))
        plume.addQuadCurve(to: CGPoint(x: 22, y: 7.5), control: CGPoint(x: 18, y: 7.0))
        plume.addCurve(to: CGPoint(x: -1, y: 0), control1: CGPoint(x: 12, y: 7.2), control2: CGPoint(x: 5, y: 4.5))
        plume.closeSubpath()
        paintCut(ctx, path: plume, style: style, colors: [pal.fringe, pal.dark], start: CGPoint(x: 0, y: -7), end: CGPoint(x: 32, y: 7), strokeColor: pal.dark, strokeWidth: 0.9, shadowDepth: 0.65)

        // Slender matte-gold inner flame tongue echoing the mane
        let goldTongue = CGMutablePath()
        goldTongue.move(to: CGPoint(x: 2, y: 0))
        goldTongue.addQuadCurve(to: CGPoint(x: 27, y: 0.4), control: CGPoint(x: 14, y: -2.6))
        goldTongue.addQuadCurve(to: CGPoint(x: 2, y: 0), control: CGPoint(x: 13, y: 2.3))
        ctx.addPath(goldTongue)
        ctx.setFillColor(pal.bright)
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// Proportional Sculpted Gongbi Dragon Head with 5 Expressive Moods (威严 / 愤怒 / 神性 / 顽皮 / 可爱)
    private static func drawFullBodyDragonHead(
        _ ctx: CGContext,
        at origin: CGPoint,
        angle: CGFloat,
        scale: CGFloat,
        style: PetVisualStyle,
        pal: DragonPalette,
        phase: Double,
        expression: DragonExpression = .majestic,
        sleeping: Bool,
        happy: Bool,
        blink: Bool,
        roaring: Bool,
        lookBack: Bool,
        peekLook: PetPeekDirection?
    ) {
        let whiskerSwing = CGFloat(sin(phase * 1.55) * 20.0)
        let isFierce = (expression == .fierce)
        let isDivine = (expression == .divine)
        let isPlayful = (expression == .playful)
        let isCute = (expression == .cute)
        let mouthRoaring = isFierce || (roaring && !isDivine && !isCute && !isPlayful)

        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.rotate(by: angle)
        // Nudge head forward along facing axis so the slender serpent neck (项似蛇) reads cleanly behind the mane
        ctx.translateBy(x: lookBack ? -5.0 : 5.5, y: -1.5)
        // Base head paths face LEFT (-X); flip X by -1 to face RIGHT, or +1 when looking back!
        ctx.scaleBy(x: lookBack ? scale : -scale, y: scale)

        // 0. Celestial Antique-Gold Halo behind the head for Divine (神性) mood
        if isDivine {
            ctx.saveGState()
            let pulse = CGFloat(0.95 + 0.05 * sin(phase * 1.1))
            ctx.translateBy(x: -10, y: -30)
            ctx.scaleBy(x: pulse, y: pulse)
            fillOval(ctx, cx: 0, cy: 0, rx: 225, ry: 225, color: pal.sun.copy(alpha: 0.14) ?? pal.sun)
            ctx.setStrokeColor(pal.bright.copy(alpha: 0.58) ?? pal.bright)
            ctx.setLineWidth(6.5)
            ctx.strokeEllipse(in: CGRect(x: -202, y: -202, width: 404, height: 404))
            ctx.setStrokeColor(pal.sun.copy(alpha: 0.45) ?? pal.sun)
            ctx.setLineWidth(2.8)
            ctx.strokeEllipse(in: CGRect(x: -182, y: -182, width: 364, height: 364))
            ctx.restoreGState()
        }

        // 1. Branched Deer Antlers (角似鹿)
        let hornPath = Self.cachedDragonHornPath
        ctx.saveGState()
        ctx.translateBy(x: -72, y: 8)
        ctx.rotate(by: -0.16)
        ctx.scaleBy(x: 0.85, y: 0.85)
        ctx.addPath(hornPath)
        ctx.setFillColor(pal.dark)
        ctx.fillPath()
        ctx.restoreGState()

        paintCut(ctx, path: hornPath, style: style, colors: [pal.dark, pal.mid, pal.dark], start: CGPoint(x: 30, y: -125), end: CGPoint(x: 235, y: -245), strokeColor: pal.dark, strokeWidth: 5.0, shadowDepth: 1.1)

        let hornGold = CGMutablePath()
        hornGold.move(to: CGPoint(x: 23, y: -121))
        hornGold.addQuadCurve(to: CGPoint(x: 117, y: -195), control: CGPoint(x: 47, y: -182))
        hornGold.move(to: CGPoint(x: 64, y: -156))
        hornGold.addQuadCurve(to: CGPoint(x: 136, y: -160), control: CGPoint(x: 87, y: -167))
        ctx.addPath(hornGold)
        ctx.setStrokeColor(pal.bright)
        ctx.setLineWidth(6.5)
        ctx.strokePath()

        // 2. Sweeping Mane + 5 Matte-Gold Flame Streaks
        let manePath = Self.cachedDragonManePath
        paintCut(ctx, path: manePath, style: style, colors: [pal.fringe, pal.dark, pal.fringe], start: CGPoint(x: 88, y: -128), end: CGPoint(x: 179, y: 191), strokeColor: pal.dark, strokeWidth: 5.0, shadowDepth: 1.2)

        let flamePath = Self.cachedDragonFlameStreakPath
        let flamePlacements: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (91, -64, -0.03, 0.93),
            (136, -21, 0.11, 1.02),
            (111, 24, 0.37, 0.90),
            (72, 91, 0.56, 0.81),
            (18, 113, 0.81, 0.60)
        ]
        for (fx, fy, fa, fs) in flamePlacements {
            ctx.saveGState()
            ctx.translateBy(x: fx, y: fy)
            ctx.rotate(by: fa)
            ctx.scaleBy(x: fs, y: fs)
            ctx.addPath(flamePath)
            ctx.setFillColor(pal.bright)
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 3. Sculpted 3-Lobed Face + Expression-Specific Brow Ridge
        let facePath = Self.cachedDragonFacePath
        paintCut(ctx, path: facePath, style: style, colors: [pal.mid, pal.dark, pal.dark, pal.mid], start: CGPoint(x: -221, y: -81), end: CGPoint(x: 103, y: 143), strokeColor: pal.dark, strokeWidth: 5.0, shadowDepth: 1.4)

        let browGold = CGMutablePath()
        switch expression {
        case .majestic:
            browGold.move(to: CGPoint(x: -158, y: -35))
            browGold.addQuadCurve(to: CGPoint(x: -44, y: -64), control: CGPoint(x: -110, y: -86))
            browGold.addQuadCurve(to: CGPoint(x: -158, y: -35), control: CGPoint(x: -112, y: -65))
        case .fierce:
            // Steeply furrowed downward-slanted flame brow (竖眉怒目)
            browGold.move(to: CGPoint(x: -162, y: -14))
            browGold.addQuadCurve(to: CGPoint(x: -26, y: -96), control: CGPoint(x: -102, y: -56))
            browGold.addQuadCurve(to: CGPoint(x: -14, y: -74), control: CGPoint(x: -16, y: -88))
            browGold.addQuadCurve(to: CGPoint(x: -162, y: -14), control: CGPoint(x: -94, y: -34))
        case .divine:
            // Serene elevated slender celestial brow
            browGold.move(to: CGPoint(x: -156, y: -46))
            browGold.addQuadCurve(to: CGPoint(x: -38, y: -78), control: CGPoint(x: -102, y: -104))
            browGold.addQuadCurve(to: CGPoint(x: -156, y: -46), control: CGPoint(x: -102, y: -86))
        case .playful:
            // Jauntily cocked / raised eyebrow with cheeky curled tip (挑眉)
            browGold.move(to: CGPoint(x: -152, y: -42))
            browGold.addCurve(to: CGPoint(x: -32, y: -96), control1: CGPoint(x: -112, y: -106), control2: CGPoint(x: -66, y: -112))
            browGold.addQuadCurve(to: CGPoint(x: -152, y: -42), control: CGPoint(x: -88, y: -84))
        case .cute:
            // Soft short rounded innocent high-arched brow
            browGold.move(to: CGPoint(x: -136, y: -54))
            browGold.addQuadCurve(to: CGPoint(x: -56, y: -72), control: CGPoint(x: -98, y: -98))
            browGold.addQuadCurve(to: CGPoint(x: -136, y: -54), control: CGPoint(x: -98, y: -80))
        }
        ctx.addPath(browGold)
        ctx.setFillColor(pal.bright)
        ctx.fillPath()

        // Sacred vermilion-gold forehead flame seal (额间朱砂神印) for Divine mood
        if isDivine {
            let seal = CGMutablePath()
            seal.move(to: CGPoint(x: -120, y: -52))
            seal.addQuadCurve(to: CGPoint(x: -98, y: -96), control: CGPoint(x: -126, y: -80))
            seal.addQuadCurve(to: CGPoint(x: -120, y: -52), control: CGPoint(x: -96, y: -72))
            seal.closeSubpath()
            ctx.addPath(seal)
            ctx.setFillColor(pal.vermilion)
            ctx.fillPath()
            fillOval(ctx, cx: -110, cy: -74, rx: 5.5, ry: 8.5, color: pal.sun, tilt: 0.35)
        } else if isFierce {
            // Subtle vermilion fury brow-accent above the furrowed brow
            let fury = CGMutablePath()
            fury.move(to: CGPoint(x: -132, y: -58))
            fury.addQuadCurve(to: CGPoint(x: -74, y: -96), control: CGPoint(x: -108, y: -86))
            ctx.addPath(fury)
            ctx.setStrokeColor(pal.vermilion)
            ctx.setLineWidth(7.5)
            ctx.strokePath()
        }

        // 4. Leaf Ear with Gold Inner Petal
        let earPath = CGMutablePath()
        earPath.move(to: CGPoint(x: 58, y: -62))
        earPath.addCurve(to: CGPoint(x: 248, y: -89), control1: CGPoint(x: 142, y: -129), control2: CGPoint(x: 161, y: -65))
        earPath.addCurve(to: CGPoint(x: 109, y: -12), control1: CGPoint(x: 199, y: -63), control2: CGPoint(x: 169, y: -13))
        earPath.addQuadCurve(to: CGPoint(x: 58, y: -62), control: CGPoint(x: 81, y: -17))
        earPath.closeSubpath()
        paintCut(ctx, path: earPath, style: style, colors: [pal.mid, pal.dark], start: CGPoint(x: 58, y: -90), end: CGPoint(x: 220, y: -20), strokeColor: pal.dark, strokeWidth: 4.0, shadowDepth: 0.8)

        let earGold = CGMutablePath()
        earGold.move(to: CGPoint(x: 77, y: -54))
        earGold.addQuadCurve(to: CGPoint(x: 182, y: -68), control: CGPoint(x: 113, y: -78))
        earGold.addQuadCurve(to: CGPoint(x: 77, y: -54), control: CGPoint(x: 112, y: -20))
        ctx.addPath(earGold)
        ctx.setFillColor(pal.bright)
        ctx.fillPath()

        // 5. Expression-Driven Gongbi Eye (威严凤目 / 愤怒赤竖瞳 / 神性垂眸金瞳 / 顽皮狡黠眼 / 可爱星眸)
        ctx.saveGState()
        ctx.translateBy(x: -69, y: -9)
        ctx.rotate(by: isFierce ? 0.04 : 0.13)

        let gazeX: CGFloat = (peekLook == .left) ? 8 : ((peekLook == .right) ? -8 : CGFloat(sin(phase * 0.7) * 4.5))
        let gazeY: CGFloat = (peekLook == .up) ? -8 : ((peekLook == .down) ? 8 : 0)

        if sleeping || blink {
            let arc = CGMutablePath()
            arc.move(to: CGPoint(x: -36, y: 6))
            arc.addQuadCurve(to: CGPoint(x: 34, y: -6), control: CGPoint(x: 0, y: 28))
            ctx.addPath(arc)
            ctx.setStrokeColor(pal.sun)
            ctx.setLineWidth(10.5)
            ctx.strokePath()
        } else {
            switch expression {
            case .majestic:
                // Classic regal phoenix-almond eye with subtle dignified upper eyelid
                let sclera = CGMutablePath()
                sclera.move(to: CGPoint(x: -44, y: 10))
                sclera.addQuadCurve(to: CGPoint(x: 64, y: -37), control: CGPoint(x: -17, y: -68))
                sclera.addQuadCurve(to: CGPoint(x: 36, y: -7), control: CGPoint(x: 41, y: -34))
                sclera.addCurve(to: CGPoint(x: -44, y: 10), control1: CGPoint(x: 32, y: 38), control2: CGPoint(x: -10, y: 55))
                ctx.addPath(sclera)
                ctx.setFillColor(pal.sun)
                ctx.fillPath()

                ctx.saveGState()
                ctx.addPath(sclera)
                ctx.clip()
                fillOval(ctx, cx: 4 + gazeX, cy: 4 + gazeY, rx: 30, ry: 30, color: pal.dark)
                fillOval(ctx, cx: -3 + gazeX, cy: 1 + gazeY, rx: 18, ry: 18, color: pal.ink)
                fillOval(ctx, cx: -13 + gazeX, cy: -8 + gazeY, rx: 8.5, ry: 8.5, color: pal.sun)
                fillOval(ctx, cx: 11 + gazeX, cy: 15 + gazeY, rx: 4.5, ry: 4.5, color: pal.sun)
                // Crisp dignified upper lid shadow
                let lid = CGMutablePath()
                lid.move(to: CGPoint(x: -54, y: -8))
                lid.addQuadCurve(to: CGPoint(x: 68, y: -42), control: CGPoint(x: 4, y: -24))
                lid.addLine(to: CGPoint(x: 68, y: -80))
                lid.addLine(to: CGPoint(x: -54, y: -80))
                lid.closeSubpath()
                ctx.addPath(lid)
                ctx.setFillColor(pal.dark.copy(alpha: 0.82) ?? pal.dark)
                ctx.fillPath()
                ctx.restoreGState()

            case .fierce:
                // Slanted predatory glare: blazing vermilion-gold iris + vertical dragon-slit pupil!
                let sclera = CGMutablePath()
                sclera.move(to: CGPoint(x: -46, y: 12))
                sclera.addLine(to: CGPoint(x: 62, y: -46))
                sclera.addQuadCurve(to: CGPoint(x: 36, y: -4), control: CGPoint(x: 44, y: -28))
                sclera.addCurve(to: CGPoint(x: -46, y: 12), control1: CGPoint(x: 28, y: 38), control2: CGPoint(x: -14, y: 48))
                ctx.addPath(sclera)
                ctx.setFillColor(pal.sun)
                ctx.fillPath()

                ctx.saveGState()
                ctx.addPath(sclera)
                ctx.clip()
                fillOval(ctx, cx: 2 + gazeX * 0.6, cy: 4 + gazeY * 0.5, rx: 31, ry: 31, color: pal.vermilion)
                fillOval(ctx, cx: 0 + gazeX * 0.6, cy: 3 + gazeY * 0.5, rx: 22, ry: 22, color: pal.bright)
                // Sharp vertical mythic dragon slit pupil (竖瞳)
                fillOval(ctx, cx: -2 + gazeX * 0.6, cy: 3 + gazeY * 0.5, rx: 7.5, ry: 24.5, color: pal.ink, tilt: -0.08)
                fillOval(ctx, cx: -11 + gazeX * 0.6, cy: -5 + gazeY * 0.5, rx: 6.0, ry: 6.0, color: pal.sun)
                // Heavy slanted angry upper brow-lid
                let angryLid = CGMutablePath()
                angryLid.move(to: CGPoint(x: -54, y: 14))
                angryLid.addLine(to: CGPoint(x: 68, y: -48))
                angryLid.addLine(to: CGPoint(x: 68, y: -88))
                angryLid.addLine(to: CGPoint(x: -54, y: -88))
                angryLid.closeSubpath()
                ctx.addPath(angryLid)
                ctx.setFillColor(pal.ink)
                ctx.fillPath()
                ctx.restoreGState()

            case .divine:
                // Half-lidded serene transcendent gaze (半阖神目 · 金光神瞳)
                let sclera = CGMutablePath()
                sclera.move(to: CGPoint(x: -44, y: 8))
                sclera.addQuadCurve(to: CGPoint(x: 62, y: -32), control: CGPoint(x: -12, y: -56))
                sclera.addQuadCurve(to: CGPoint(x: 34, y: -4), control: CGPoint(x: 40, y: -26))
                sclera.addCurve(to: CGPoint(x: -44, y: 8), control1: CGPoint(x: 30, y: 38), control2: CGPoint(x: -10, y: 48))
                ctx.addPath(sclera)
                ctx.setFillColor(pal.sun)
                ctx.fillPath()

                ctx.saveGState()
                ctx.addPath(sclera)
                ctx.clip()
                // Luminous celestial antique-gold iris with radiant ivory core (no harsh black pupil)
                fillOval(ctx, cx: 2, cy: 10, rx: 30, ry: 30, color: pal.bright)
                fillOval(ctx, cx: 2, cy: 10, rx: 19, ry: 19, color: pal.sun)
                ctx.setStrokeColor(pal.vermilion.copy(alpha: 0.45) ?? pal.vermilion)
                ctx.setLineWidth(3.0)
                ctx.strokeEllipse(in: CGRect(x: -20, y: -12, width: 44, height: 44))
                // Graceful half-closed upper eyelid veiling top 42%
                let divineLid = CGMutablePath()
                divineLid.move(to: CGPoint(x: -52, y: 2))
                divineLid.addQuadCurve(to: CGPoint(x: 66, y: -12), control: CGPoint(x: 6, y: 12))
                divineLid.addLine(to: CGPoint(x: 66, y: -84))
                divineLid.addLine(to: CGPoint(x: -52, y: -84))
                divineLid.closeSubpath()
                ctx.addPath(divineLid)
                ctx.setFillColor(pal.dark)
                ctx.fillPath()
                ctx.restoreGState()

                // Delicate antique-gold upper lash rim
                let lash = CGMutablePath()
                lash.move(to: CGPoint(x: -45, y: 4))
                lash.addQuadCurve(to: CGPoint(x: 56, y: -14), control: CGPoint(x: 4, y: 12))
                ctx.addPath(lash)
                ctx.setStrokeColor(pal.bright)
                ctx.setLineWidth(6.5)
                ctx.strokePath()

            case .playful:
                // Mischievous cheeky smirk eye: lower eyelid curves upward with lively glancing sparkle!
                let sclera = CGMutablePath()
                sclera.move(to: CGPoint(x: -44, y: 12))
                sclera.addQuadCurve(to: CGPoint(x: 60, y: -38), control: CGPoint(x: -16, y: -74))
                sclera.addQuadCurve(to: CGPoint(x: 34, y: -4), control: CGPoint(x: 42, y: -30))
                sclera.addQuadCurve(to: CGPoint(x: -44, y: 12), control: CGPoint(x: -2, y: -2))
                ctx.addPath(sclera)
                ctx.setFillColor(pal.sun)
                ctx.fillPath()

                ctx.saveGState()
                ctx.addPath(sclera)
                ctx.clip()
                fillOval(ctx, cx: -6 + gazeX, cy: -8 + gazeY, rx: 28, ry: 28, color: pal.dark)
                fillOval(ctx, cx: -11 + gazeX, cy: -10 + gazeY, rx: 17, ry: 17, color: pal.ink)
                fillOval(ctx, cx: -20 + gazeX, cy: -18 + gazeY, rx: 9.5, ry: 9.5, color: pal.sun)
                fillOval(ctx, cx: 4 + gazeX, cy: -14 + gazeY, rx: 4.8, ry: 4.8, color: pal.sun)
                ctx.restoreGState()

                // Cheeky upturned lower-lid smile stroke
                let lowerSmirk = CGMutablePath()
                lowerSmirk.move(to: CGPoint(x: -42, y: 14))
                lowerSmirk.addQuadCurve(to: CGPoint(x: 36, y: -2), control: CGPoint(x: -2, y: -4))
                ctx.addPath(lowerSmirk)
                ctx.setStrokeColor(pal.bright)
                ctx.setLineWidth(5.5)
                ctx.strokePath()

            case .cute:
                // Large glossy starry eyes (水汪汪星眸) with oversized twin catchlights!
                let sclera = CGMutablePath()
                sclera.move(to: CGPoint(x: -46, y: 14))
                sclera.addQuadCurve(to: CGPoint(x: 56, y: -34), control: CGPoint(x: -18, y: -82))
                sclera.addQuadCurve(to: CGPoint(x: 38, y: 6), control: CGPoint(x: 52, y: -18))
                sclera.addCurve(to: CGPoint(x: -46, y: 14), control1: CGPoint(x: 32, y: 52), control2: CGPoint(x: -16, y: 62))
                ctx.addPath(sclera)
                ctx.setFillColor(pal.sun)
                ctx.fillPath()

                ctx.saveGState()
                ctx.addPath(sclera)
                ctx.clip()
                fillOval(ctx, cx: 2 + gazeX * 0.7, cy: 4 + gazeY * 0.7, rx: 36, ry: 36, color: pal.mid)
                fillOval(ctx, cx: -2 + gazeX * 0.7, cy: 2 + gazeY * 0.7, rx: 24, ry: 24, color: pal.ink)
                // Oversized luminous starry catchlights
                fillOval(ctx, cx: -14 + gazeX * 0.7, cy: -10 + gazeY * 0.7, rx: 13.5, ry: 13.5, color: pal.sun)
                fillOval(ctx, cx: 14 + gazeX * 0.7, cy: 14 + gazeY * 0.7, rx: 6.5, ry: 6.5, color: pal.sun)
                fillOval(ctx, cx: -18 + gazeX * 0.7, cy: 14 + gazeY * 0.7, rx: 4.0, ry: 4.0, color: pal.bright)
                ctx.restoreGState()
            }
        }
        ctx.restoreGState()

        // Warm rosy cinnabar blush for Cute (可爱) & subtle dot for Playful (顽皮)
        if isCute {
            let blushCol = (style == .shadowPlay) ? hex(0xFF7B4A, 0.52) : hex(0xE87668, 0.56)
            fillOval(ctx, cx: -92, cy: 54, rx: 34, ry: 17, color: blushCol, tilt: -0.08)
            for i in 0..<3 {
                fillOval(ctx, cx: -106 + CGFloat(i) * 14.0, cy: 53 + CGFloat(i) * 1.4, rx: 3.2, ry: 7.2, color: pal.sun.copy(alpha: 0.85) ?? pal.sun, tilt: 0.32)
            }
        } else if isPlayful {
            let blushCol = (style == .shadowPlay) ? hex(0xFF7B4A, 0.36) : hex(0xE87668, 0.38)
            fillOval(ctx, cx: -88, cy: 54, rx: 22, ry: 11, color: blushCol, tilt: -0.06)
        }

        let cheekScroll = CGMutablePath()
        cheekScroll.move(to: CGPoint(x: -109, y: 34))
        cheekScroll.addCurve(to: CGPoint(x: -15, y: 10), control1: CGPoint(x: -66, y: 72), control2: CGPoint(x: -23, y: 33))
        cheekScroll.addCurve(to: CGPoint(x: 38, y: 2), control1: CGPoint(x: -3, y: -21), control2: CGPoint(x: 32, y: -19))
        cheekScroll.addCurve(to: CGPoint(x: 14, y: 10), control1: CGPoint(x: 47, y: 39), control2: CGPoint(x: 1, y: 30))
        ctx.addPath(cheekScroll)
        ctx.setStrokeColor(pal.bright)
        ctx.setLineWidth(7.5)
        ctx.strokePath()

        // 6. Expression-Driven Jaw, Fangs & Nostril Accents
        if isDivine {
            // Calm, serene closed mouth line (神性微抿)
            let calmMouth = CGMutablePath()
            calmMouth.move(to: CGPoint(x: -232, y: 98))
            calmMouth.addQuadCurve(to: CGPoint(x: -116, y: 76), control: CGPoint(x: -172, y: 106))
            ctx.addPath(calmMouth)
            ctx.setStrokeColor(pal.bright)
            ctx.setLineWidth(8.5)
            ctx.strokePath()
        } else if isCute {
            // Sweet gentle upward smiling mouth curve (可爱弯笑)
            let cuteMouth = CGMutablePath()
            cuteMouth.move(to: CGPoint(x: -226, y: 96))
            cuteMouth.addQuadCurve(to: CGPoint(x: -112, y: 64), control: CGPoint(x: -162, y: 112))
            cuteMouth.addQuadCurve(to: CGPoint(x: -178, y: 118), control: CGPoint(x: -132, y: 120))
            cuteMouth.addQuadCurve(to: CGPoint(x: -226, y: 96), control: CGPoint(x: -198, y: 116))
            ctx.addPath(cuteMouth)
            ctx.setFillColor(pal.vermilion.copy(alpha: 0.78) ?? pal.vermilion)
            ctx.fillPath()
            let lip = CGMutablePath()
            lip.move(to: CGPoint(x: -232, y: 94))
            lip.addQuadCurve(to: CGPoint(x: -108, y: 60), control: CGPoint(x: -164, y: 108))
            ctx.addPath(lip)
            ctx.setStrokeColor(pal.ink)
            ctx.setLineWidth(7.5)
            ctx.strokePath()
        } else if isPlayful {
            // Cheeky upturned grin with a cute little side fang peeking out (顽皮扬唇露虎牙)
            let grin = CGMutablePath()
            grin.move(to: CGPoint(x: -232, y: 98))
            grin.addQuadCurve(to: CGPoint(x: -102, y: 56), control: CGPoint(x: -158, y: 106))
            grin.addQuadCurve(to: CGPoint(x: -176, y: 124), control: CGPoint(x: -118, y: 124))
            grin.addQuadCurve(to: CGPoint(x: -232, y: 98), control: CGPoint(x: -202, y: 120))
            ctx.addPath(grin)
            ctx.setFillColor(pal.vermilion.copy(alpha: 0.82) ?? pal.vermilion)
            ctx.fillPath()

            let cuteFang = CGMutablePath()
            cuteFang.move(to: CGPoint(x: -176, y: 84))
            cuteFang.addLine(to: CGPoint(x: -165, y: 108))
            cuteFang.addLine(to: CGPoint(x: -154, y: 78))
            cuteFang.closeSubpath()
            ctx.addPath(cuteFang)
            ctx.setFillColor(pal.sun)
            ctx.fillPath()
        } else {
            // Majestic (composed jaw) or Fierce (wide roaring vermilion maw + upper & lower fangs!)
            let mouthArea = CGMutablePath()
            mouthArea.move(to: CGPoint(x: -231, y: 103))
            mouthArea.addQuadCurve(to: CGPoint(x: -105, y: 66), control: CGPoint(x: -161, y: 97))
            mouthArea.addQuadCurve(to: CGPoint(x: -184, y: mouthRoaring ? 148 : 126), control: CGPoint(x: -117, y: mouthRoaring ? 150 : 128))
            mouthArea.addQuadCurve(to: CGPoint(x: -231, y: 103), control: CGPoint(x: -202, y: mouthRoaring ? 146 : 126))
            ctx.addPath(mouthArea)
            ctx.setFillColor(mouthRoaring ? pal.vermilion : pal.sun)
            ctx.fillPath()

            let fangs = CGMutablePath()
            fangs.move(to: CGPoint(x: -184, y: 85))
            fangs.addLine(to: CGPoint(x: -172, y: mouthRoaring ? 116 : 109))
            fangs.addLine(to: CGPoint(x: -158, y: 79))
            if mouthRoaring {
                // Additional fierce lower fang
                fangs.move(to: CGPoint(x: -194, y: 138))
                fangs.addLine(to: CGPoint(x: -182, y: 114))
                fangs.addLine(to: CGPoint(x: -170, y: 140))
            }
            ctx.addPath(fangs)
            ctx.setFillColor(mouthRoaring ? pal.sun : pal.dark)
            ctx.fillPath()
        }

        let nostrilRing = CGMutablePath()
        nostrilRing.move(to: CGPoint(x: -261, y: 25))
        nostrilRing.addQuadCurve(to: CGPoint(x: -221, y: 15), control: CGPoint(x: -252, y: -1))
        nostrilRing.addCurve(to: CGPoint(x: -261, y: 25), control1: CGPoint(x: -197, y: 37), control2: CGPoint(x: -240, y: 65))
        ctx.addPath(nostrilRing)
        ctx.setFillColor(pal.bright)
        ctx.fillPath()
        fillOval(ctx, cx: -235, cy: 26, rx: 13, ry: 8, color: pal.dark, tilt: 0.32)

        // Subtle fiery breath puff from nostrils for Fierce (愤怒) mood
        if isFierce {
            let puff = CGMutablePath()
            puff.move(to: CGPoint(x: -242, y: 24))
            puff.addCurve(to: CGPoint(x: -328, y: -10 + whiskerSwing * 0.25), control1: CGPoint(x: -278, y: 26), control2: CGPoint(x: -302, y: 4))
            ctx.addPath(puff)
            ctx.setStrokeColor(pal.vermilion.copy(alpha: 0.78) ?? pal.vermilion)
            ctx.setLineWidth(10.0)
            ctx.strokePath()
            ctx.addPath(puff)
            ctx.setStrokeColor(pal.bright.copy(alpha: 0.90) ?? pal.bright)
            ctx.setLineWidth(4.5)
            ctx.strokePath()
        }

        // 7. Twin Calligraphic S-Curled Whiskers
        let wUpper = CGMutablePath()
        wUpper.move(to: CGPoint(x: -213, y: 50))
        wUpper.addCurve(to: CGPoint(x: -265, y: -103 + whiskerSwing * 0.4), control1: CGPoint(x: -365, y: 6), control2: CGPoint(x: -342, y: -118))
        wUpper.addCurve(to: CGPoint(x: -230, y: -158 + whiskerSwing * 0.5), control1: CGPoint(x: -200, y: -86), control2: CGPoint(x: -182, y: -165))
        wUpper.addCurve(to: CGPoint(x: -192, y: -116 + whiskerSwing * 0.4), control1: CGPoint(x: -196, y: -168), control2: CGPoint(x: -180, y: -136))
        wUpper.addCurve(to: CGPoint(x: -302, y: -78 + whiskerSwing * 0.3), control1: CGPoint(x: -220, y: -64), control2: CGPoint(x: -264, y: -112))
        wUpper.addCurve(to: CGPoint(x: -209, y: 38), control1: CGPoint(x: -350, y: -22), control2: CGPoint(x: -275, y: 16))
        wUpper.closeSubpath()
        ctx.addPath(wUpper)
        ctx.setFillColor(pal.dark)
        ctx.fillPath()

        let wLower = CGMutablePath()
        wLower.move(to: CGPoint(x: -208, y: 44))
        wLower.addCurve(to: CGPoint(x: -315, y: 175 + whiskerSwing * 0.5), control1: CGPoint(x: -320, y: 52), control2: CGPoint(x: -395, y: 112))
        wLower.addCurve(to: CGPoint(x: -145, y: 210 + whiskerSwing * 0.6), control1: CGPoint(x: -245, y: 240), control2: CGPoint(x: -175, y: 180))
        wLower.addCurve(to: CGPoint(x: -165, y: 268 + whiskerSwing), control1: CGPoint(x: -112, y: 245), control2: CGPoint(x: -140, y: 292 + whiskerSwing))
        wLower.addCurve(to: CGPoint(x: -135, y: 198 + whiskerSwing * 0.6), control1: CGPoint(x: -125, y: 285 + whiskerSwing), control2: CGPoint(x: -100, y: 228))
        wLower.addCurve(to: CGPoint(x: -305, y: 166 + whiskerSwing * 0.5), control1: CGPoint(x: -182, y: 166), control2: CGPoint(x: -248, y: 230))
        wLower.addQuadCurve(to: CGPoint(x: -201, y: 57), control: CGPoint(x: -385, y: 84))
        wLower.closeSubpath()
        ctx.addPath(wLower)
        ctx.setFillColor(pal.dark)
        ctx.fillPath()

        ctx.restoreGState()
    }

    /// Luminous Antique-Gold & Vermilion Fire Pearl (火珠 / 龙珠)
    private static func drawDragonPearl(
        _ ctx: CGContext,
        at pt: CGPoint,
        phase: Double,
        style: PetVisualStyle,
        pal: DragonPalette,
        radiant: Bool
    ) {
        let pulse = CGFloat(0.92 + 0.08 * sin(phase * 2.2))
        ctx.saveGState()
        ctx.translateBy(x: pt.x, y: pt.y)
        ctx.scaleBy(x: pulse, y: pulse)

        if radiant {
            fillOval(ctx, cx: 0, cy: 0, rx: 12.5, ry: 12.5, color: pal.bright.copy(alpha: 0.24) ?? pal.bright)
            // Delicate swirling golden flame wisps embracing the pearl
            let wisp = CGMutablePath()
            wisp.move(to: CGPoint(x: -7, y: 5))
            wisp.addCurve(to: CGPoint(x: 2, y: -12), control1: CGPoint(x: -11, y: -4), control2: CGPoint(x: -6, y: -11))
            wisp.move(to: CGPoint(x: 7, y: 4))
            wisp.addCurve(to: CGPoint(x: -1, y: -10), control1: CGPoint(x: 10, y: -3), control2: CGPoint(x: 5, y: -9))
            ctx.addPath(wisp)
            ctx.setStrokeColor(pal.vermilion.copy(alpha: 0.72) ?? pal.vermilion)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
        }

        let orb = CGPath(ellipseIn: CGRect(x: -6.2, y: -6.2, width: 12.4, height: 12.4), transform: nil)
        paintCut(ctx, path: orb, style: style, colors: [pal.sun, pal.bright, pal.vermilion], start: CGPoint(x: -4, y: -5), end: CGPoint(x: 5, y: 6), strokeColor: pal.bright, strokeWidth: 0.9, shadowDepth: 0.5)
        fillOval(ctx, cx: -2.0, cy: -2.2, rx: 2.0, ry: 1.5, color: hex(0xFFFDF0, 0.92), tilt: -0.4)
        ctx.restoreGState()
    }

    /// Layered Mineral-Cyan / Xuan-Paper Sea Waves (水墨沧浪) for `.emergingWaves` & `.sleepingWaves`
    private static func drawInkWaves(
        _ ctx: CGContext,
        baseY: CGFloat,
        phase: Double,
        style: PetVisualStyle,
        pal: DragonPalette,
        backLayer: Bool
    ) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 14, y: baseY + 26))
        p.addLine(to: CGPoint(x: 14, y: baseY + 6))
        let steps = 6
        let span: CGFloat = 172.0 / CGFloat(steps)
        for i in 0..<steps {
            let x0 = 14.0 + CGFloat(i) * span
            let x1 = x0 + span
            let lift = CGFloat(sin(phase + Double(i) * 1.15) * (backLayer ? 3.5 : 4.5))
            p.addQuadCurve(to: CGPoint(x: x1, y: baseY + 4 + lift), control: CGPoint(x: x0 + span * 0.5, y: baseY - 12 + lift))
        }
        p.addLine(to: CGPoint(x: 186, y: baseY + 26))
        p.addQuadCurve(to: CGPoint(x: 14, y: baseY + 26), control: CGPoint(x: 100, y: baseY + 32))
        p.closeSubpath()

        let colors = backLayer ? [pal.waveMid, pal.waveDark] : [pal.waveDark, pal.waveMid]
        paintCut(ctx, path: p, style: style, colors: colors, start: CGPoint(x: 100, y: baseY - 10), end: CGPoint(x: 100, y: baseY + 28), strokeColor: pal.waveFoam.copy(alpha: 0.72), strokeWidth: 1.35, shadowDepth: backLayer ? 0.4 : 0.75)
    }

    // Sculpted Gongbi Dragon Head Geometry Helpers

    private static let cachedDragonHornPath: CGPath = makeDragonHornPath()
    private static let cachedDragonManePath: CGPath = makeDragonManePath()
    private static let cachedDragonFlameStreakPath: CGPath = makeDragonFlameStreakPath()
    private static let cachedDragonFacePath: CGPath = makeDragonFacePath()

    private static func makeDragonHornPath() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -20, y: -70))
        p.addCurve(to: CGPoint(x: 171, y: -265), control1: CGPoint(x: 5, y: -227), control2: CGPoint(x: 122, y: -178))
        p.addCurve(to: CGPoint(x: 165, y: -224), control1: CGPoint(x: 187, y: -273), control2: CGPoint(x: 193, y: -256))
        p.addCurve(to: CGPoint(x: 252, y: -240), control1: CGPoint(x: 192, y: -225), control2: CGPoint(x: 227, y: -222))
        p.addQuadCurve(to: CGPoint(x: 260, y: -222), control: CGPoint(x: 274, y: -242))
        p.addCurve(to: CGPoint(x: 94, y: -164), control1: CGPoint(x: 217, y: -177), control2: CGPoint(x: 154, y: -211))
        p.addCurve(to: CGPoint(x: 214, y: -172), control1: CGPoint(x: 144, y: -164), control2: CGPoint(x: 193, y: -151))
        p.addQuadCurve(to: CGPoint(x: 223, y: -154), control: CGPoint(x: 231, y: -174))
        p.addCurve(to: CGPoint(x: 42, y: -64), control1: CGPoint(x: 167, y: -102), control2: CGPoint(x: 82, y: -191))
        p.closeSubpath()
        return p
    }

    private static func makeDragonManePath() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 28, y: -76))
        p.addCurve(to: CGPoint(x: 213, y: -113), control1: CGPoint(x: 111, y: -49), control2: CGPoint(x: 102, y: -153))
        p.addQuadCurve(to: CGPoint(x: 289, y: -133), control: CGPoint(x: 267, y: -101))
        p.addCurve(to: CGPoint(x: 214, y: -70), control1: CGPoint(x: 292, y: -85), control2: CGPoint(x: 238, y: -73))
        p.addQuadCurve(to: CGPoint(x: 345, y: -14), control: CGPoint(x: 318, y: -69))
        p.addCurve(to: CGPoint(x: 195, y: 14), control1: CGPoint(x: 283, y: -43), control2: CGPoint(x: 277, y: 14))
        p.addQuadCurve(to: CGPoint(x: 294, y: 85), control: CGPoint(x: 269, y: 11))
        p.addCurve(to: CGPoint(x: 143, y: 77), control1: CGPoint(x: 216, y: 49), control2: CGPoint(x: 212, y: 127))
        p.addQuadCurve(to: CGPoint(x: 220, y: 130), control: CGPoint(x: 175, y: 128))
        p.addCurve(to: CGPoint(x: 86, y: 131), control1: CGPoint(x: 178, y: 167), control2: CGPoint(x: 133, y: 167))
        p.addQuadCurve(to: CGPoint(x: 150, y: 190), control: CGPoint(x: 97, y: 175))
        p.addQuadCurve(to: CGPoint(x: 28, y: 155), control: CGPoint(x: 64, y: 213))
        p.addQuadCurve(to: CGPoint(x: -87, y: 200), control: CGPoint(x: -2, y: 212))
        p.addQuadCurve(to: CGPoint(x: -61, y: 138), control: CGPoint(x: -52, y: 182))
        p.addLine(to: CGPoint(x: -45, y: -32))
        p.closeSubpath()
        return p
    }

    private static func makeDragonFlameStreakPath() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: 2))
        p.addCurve(to: CGPoint(x: 115, y: -23), control1: CGPoint(x: 50, y: 7), control2: CGPoint(x: 58, y: -43))
        p.addQuadCurve(to: CGPoint(x: 168, y: -31), control: CGPoint(x: 138, y: -16))
        p.addCurve(to: CGPoint(x: 75, y: 4), control1: CGPoint(x: 136, y: 10), control2: CGPoint(x: 93, y: -13))
        p.addCurve(to: CGPoint(x: 0, y: 2), control1: CGPoint(x: 43, y: 27), control2: CGPoint(x: 25, y: 15))
        p.closeSubpath()
        return p
    }

    private static func makeDragonFacePath() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -256, y: 3))
        p.addCurve(to: CGPoint(x: -191, y: -17), control1: CGPoint(x: -254, y: -32), control2: CGPoint(x: -217, y: -37))
        p.addCurve(to: CGPoint(x: -103, y: -67), control1: CGPoint(x: -143, y: 12), control2: CGPoint(x: -129, y: -45))
        p.addQuadCurve(to: CGPoint(x: -33, y: -102), control: CGPoint(x: -73, y: -110))
        p.addCurve(to: CGPoint(x: 91, y: -55), control1: CGPoint(x: 28, y: -145), control2: CGPoint(x: 84, y: -88))
        p.addCurve(to: CGPoint(x: 148, y: 4), control1: CGPoint(x: 155, y: -82), control2: CGPoint(x: 157, y: -38))
        p.addCurve(to: CGPoint(x: 106, y: 62), control1: CGPoint(x: 142, y: 33), control2: CGPoint(x: 120, y: 55))
        p.addCurve(to: CGPoint(x: 16, y: 121), control1: CGPoint(x: 110, y: 117), control2: CGPoint(x: 56, y: 134))
        p.addCurve(to: CGPoint(x: -104, y: 153), control1: CGPoint(x: -32, y: 132), control2: CGPoint(x: -54, y: 165))
        p.addQuadCurve(to: CGPoint(x: -170, y: 169), control: CGPoint(x: -111, y: 181))
        p.addQuadCurve(to: CGPoint(x: -208, y: 200), control: CGPoint(x: -194, y: 173))
        p.addQuadCurve(to: CGPoint(x: -187, y: 150), control: CGPoint(x: -210, y: 165))
        p.addCurve(to: CGPoint(x: -226, y: 94), control1: CGPoint(x: -223, y: 147), control2: CGPoint(x: -243, y: 125))
        p.addLine(to: CGPoint(x: -151, y: 50))
        p.addQuadCurve(to: CGPoint(x: -274, y: 65), control: CGPoint(x: -245, y: 94))
        p.addCurve(to: CGPoint(x: -256, y: 3), control1: CGPoint(x: -293, y: 44), control2: CGPoint(x: -291, y: 13))
        p.closeSubpath()
        return p
    }

    // =========================================================================
    // MARK: - 2. 剪纸卯兔 (Refined Antique-Xuan Papercut Moon Rabbit — Unified 弋书大世界 Aesthetic)
    // =========================================================================

    private static func drawPapercutRabbit(
        ctx: CGContext,
        style: PetVisualStyle,
        state: PixelPetState,
        phase: Double,
        motion: PetMotionState,
        audioActive: Bool
    ) {
        let isShadow = (style == .shadowPlay)
        let isFold = (style == .layeredPaper || style == .classicPixel)

        // Harmonized muted mineral palette (antique Xuan ivory + celadon shadow + matte ochre-gold + cinnabar ribbon)
        let furHi    = isShadow ? hex(0xFFE799) : (isFold ? hex(0xF8F3E3) : hex(0xF6F0DC))
        let furMid   = isShadow ? hex(0xE08F38) : (isFold ? hex(0xEAE0C7) : hex(0xE4D9BD))
        let furShade = isShadow ? hex(0x8D381C) : (isFold ? hex(0xCBBFA2) : hex(0xC4B89B))
        let earInner = isShadow ? hex(0xB84222) : hex(0xDFA291)
        let tealCol  = isShadow ? hex(0x6D2520) : hex(0x3B6B65)
        let cinnabar = isShadow ? hex(0xD84824) : hex(0xC8462C)
        let gold     = isShadow ? hex(0xFFE58F) : hex(0xCFA047)
        let ink      = isShadow ? hex(0x2B131A) : hex(0x2C3836)

        var happy = false
        var sleeping = false
        var walking = false
        var typing = false
        var rightPaw = false
        var overheated = false
        var scanning = false
        var cleaning = false
        var liftedSwing: Double?
        var stageProgress: (isEntrance: Bool, p: Double)?
        var peekLook: PetPeekDirection?

        switch state {
        case .happy: happy = true
        case .sleeping: sleeping = true
        case .walking: walking = true
        case .typing(let rp, let hot): typing = true; rightPaw = rp; overheated = hot
        case .scanningSkill: scanning = true
        case .cleaningSkill: cleaning = true
        case .dragging(let sw): liftedSwing = sw
        case .stageExit(let p): stageProgress = (false, p)
        case .stageEntrance(let p): stageProgress = (true, p)
        case .peeking(_, let look): peekLook = look
        default: break
        }

        if let st = stageProgress {
            drawZodiacTransitionBackVFX(ctx, theme: .zodiacRabbit, isEntrance: st.isEntrance, progress: st.p, phase: phase, style: style)
            let vis = st.isEntrance ? pow(st.p, 0.7) : pow(1.0 - st.p, 0.8)
            let hop = st.isEntrance ? CGFloat((1.0 - st.p) * -24.0) : CGFloat(-st.p * 26.0)
            ctx.saveGState()
            ctx.setAlpha(CGFloat(max(0.0, min(1.0, vis))))
            ctx.translateBy(x: 100, y: 112 + hop)
            let sc = CGFloat(0.66 + 0.34 * vis)
            ctx.scaleBy(x: sc, y: sc)
            ctx.translateBy(x: -100, y: -112)
        }

        if let swing = liftedSwing {
            ctx.saveGState()
            ctx.translateBy(x: 100, y: 38)
            ctx.rotate(by: CGFloat(swing * 0.42))
            ctx.translateBy(x: -100, y: -38)
        }

        let breathe = CGFloat(sin(phase * (sleeping ? 0.65 : 1.3)) * (sleeping ? 1.6 : 2.2))
        let hopLift: CGFloat = walking ? CGFloat(abs(sin(phase * 2.1)) * 10.0) : (happy ? CGFloat(abs(sin(phase * 2.5)) * 7.0) : 0.0)
        let bodyLean: CGFloat = walking ? CGFloat(sin(phase * 2.1) * 0.07) : (happy ? -0.04 : 0.0)

        // Clean silhouette over any desktop wallpaper (no stray backdrop circle)

        // Soft Xuan-paper cloud cushion beneath feet when idle/sleeping
        if liftedSwing == nil && stageProgress == nil {
            drawXuanCloud(ctx, cx: 96, cy: 170, scale: 0.72, style: style, alpha: 0.88)
        }

        ctx.saveGState()
        ctx.translateBy(x: 100, y: 164 - hopLift)
        ctx.rotate(by: bodyLean)
        ctx.translateBy(x: -100, y: -164)

        // 1. Sculpted Fluffy Tail
        let tailWag = CGFloat(sin(phase * (happy ? 3.0 : 1.2)) * 0.14)
        ctx.saveGState()
        ctx.translateBy(x: 58, y: 142)
        ctx.rotate(by: tailWag)
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 4, y: -8))
        tail.addCurve(to: CGPoint(x: -20, y: -8), control1: CGPoint(x: -6, y: -20), control2: CGPoint(x: -19, y: -17))
        tail.addCurve(to: CGPoint(x: -15, y: 12), control1: CGPoint(x: -26, y: 0), control2: CGPoint(x: -22, y: 9))
        tail.addCurve(to: CGPoint(x: 6, y: 8), control1: CGPoint(x: -7, y: 16), control2: CGPoint(x: 2, y: 14))
        tail.closeSubpath()
        paintCut(ctx, path: tail, style: style, colors: [furHi, furMid, furShade], start: CGPoint(x: -18, y: -14), end: CGPoint(x: 4, y: 14), strokeColor: ink.copy(alpha: 0.45), strokeWidth: 1.0, shadowDepth: 0.8)
        ctx.restoreGState()

        // 2. Far hind foot & far front paw
        let footStep = walking ? CGFloat(sin(phase * 2.1) * 7.0) : 0.0
        let farFoot = CGMutablePath()
        farFoot.addRoundedRect(in: CGRect(x: 98 + footStep * 0.5, y: 152, width: 24, height: 11), cornerWidth: 5.5, cornerHeight: 5.5)
        paintCut(ctx, path: farFoot, style: style, colors: [furMid, furShade], start: CGPoint(x: 110, y: 152), end: CGPoint(x: 110, y: 164), strokeColor: ink.copy(alpha: 0.4), strokeWidth: 0.9, shadowDepth: 0.5)

        let pawLeftLift: CGFloat = typing ? (rightPaw ? 0.0 : -10.0) : (happy ? -8.0 : 0.0)
        ctx.saveGState()
        ctx.translateBy(x: 121, y: 126 + breathe * 0.5 + pawLeftLift)
        ctx.rotate(by: CGFloat(-0.32 + (typing && !rightPaw ? -0.32 : 0.0)))
        let farPaw = CGMutablePath()
        farPaw.addRoundedRect(in: CGRect(x: -4, y: -5, width: 21, height: 10), cornerWidth: 5, cornerHeight: 5)
        paintCut(ctx, path: farPaw, style: style, colors: [furMid, furShade], start: CGPoint(x: 6, y: -5), end: CGPoint(x: 6, y: 6), strokeColor: ink.copy(alpha: 0.4), strokeWidth: 0.9, shadowDepth: 0.45)
        ctx.restoreGState()

        // 3. Sculpted Pear-Shaped Body with Subtle Gold Cloud Filigree
        ctx.saveGState()
        let bodyYShift: CGFloat = sleeping ? 10.0 : 0.0
        ctx.translateBy(x: 94, y: 160 + bodyYShift)
        ctx.scaleBy(x: sleeping ? 1.10 : 1.0, y: sleeping ? 0.84 : (1.0 - breathe * 0.007))
        ctx.translateBy(x: -94, y: -160)

        let torso = CGMutablePath()
        torso.move(to: CGPoint(x: 68, y: 106))
        torso.addCurve(to: CGPoint(x: 120, y: 106), control1: CGPoint(x: 82, y: 96), control2: CGPoint(x: 108, y: 96))
        torso.addCurve(to: CGPoint(x: 132, y: 142), control1: CGPoint(x: 132, y: 116), control2: CGPoint(x: 137, y: 130))
        torso.addCurve(to: CGPoint(x: 94, y: 164), control1: CGPoint(x: 127, y: 158), control2: CGPoint(x: 112, y: 164))
        torso.addCurve(to: CGPoint(x: 56, y: 140), control1: CGPoint(x: 72, y: 164), control2: CGPoint(x: 55, y: 154))
        torso.addCurve(to: CGPoint(x: 68, y: 106), control1: CGPoint(x: 56, y: 126), control2: CGPoint(x: 60, y: 114))
        torso.closeSubpath()
        paintCut(ctx, path: torso, style: style, colors: [furHi, furMid, furShade], start: CGPoint(x: 98, y: 98), end: CGPoint(x: 76, y: 164), strokeColor: ink.copy(alpha: 0.48), strokeWidth: 1.1, shadowDepth: 1.0)

        // Delicate antique-gold cloud-scroll emblem on the haunch (matching dragon's matte gold filigree!)
        let haunchScroll = CGMutablePath()
        haunchScroll.move(to: CGPoint(x: 66, y: 144))
        haunchScroll.addCurve(to: CGPoint(x: 86, y: 134), control1: CGPoint(x: 72, y: 132), control2: CGPoint(x: 82, y: 130))
        haunchScroll.addCurve(to: CGPoint(x: 80, y: 146), control1: CGPoint(x: 92, y: 140), control2: CGPoint(x: 86, y: 148))
        haunchScroll.addCurve(to: CGPoint(x: 82, y: 139), control1: CGPoint(x: 76, y: 144), control2: CGPoint(x: 78, y: 139))
        ctx.addPath(haunchScroll)
        ctx.setStrokeColor(gold.copy(alpha: isShadow ? 0.90 : 0.65) ?? gold)
        ctx.setLineWidth(1.4)
        ctx.strokePath()
        ctx.restoreGState()

        // 4. Near hind foot
        let nearFoot = CGMutablePath()
        nearFoot.move(to: CGPoint(x: 70, y: 152))
        nearFoot.addCurve(to: CGPoint(x: 106 - footStep * 0.4, y: 160), control1: CGPoint(x: 86, y: 150), control2: CGPoint(x: 104, y: 152))
        nearFoot.addQuadCurve(to: CGPoint(x: 98 - footStep * 0.4, y: 166), control: CGPoint(x: 107, y: 166))
        nearFoot.addLine(to: CGPoint(x: 72, y: 166))
        nearFoot.addQuadCurve(to: CGPoint(x: 70, y: 152), control: CGPoint(x: 63, y: 160))
        nearFoot.closeSubpath()
        paintCut(ctx, path: nearFoot, style: style, colors: [furHi, furMid, furShade], start: CGPoint(x: 84, y: 150), end: CGPoint(x: 84, y: 168), strokeColor: ink.copy(alpha: 0.45), strokeWidth: 1.0, shadowDepth: 0.7)

        // 5. Mineral-Teal & Cinnabar Silk Scarf with Matte-Gold Trim
        let scarfWave = CGFloat(sin(phase * 1.45) * 4.0)
        let ribbon = CGMutablePath()
        ribbon.move(to: CGPoint(x: 76, y: 106))
        ribbon.addCurve(to: CGPoint(x: 38, y: 118 + scarfWave), control1: CGPoint(x: 60, y: 108), control2: CGPoint(x: 48, y: 111 + scarfWave * 0.5))
        ribbon.addQuadCurve(to: CGPoint(x: 46, y: 129 + scarfWave), control: CGPoint(x: 40, y: 124 + scarfWave))
        ribbon.addCurve(to: CGPoint(x: 80, y: 114), control1: CGPoint(x: 58, y: 122 + scarfWave * 0.5), control2: CGPoint(x: 70, y: 116))
        ribbon.closeSubpath()
        paintCut(ctx, path: ribbon, style: style, colors: [cinnabar, hex(0x8E2719)], start: CGPoint(x: 76, y: 106), end: CGPoint(x: 40, y: 128), strokeColor: ink.copy(alpha: 0.55), strokeWidth: 1.0, shadowDepth: 0.65)

        let collar = CGMutablePath()
        collar.move(to: CGPoint(x: 70, y: 102))
        collar.addQuadCurve(to: CGPoint(x: 121, y: 102), control: CGPoint(x: 96, y: 112))
        collar.addQuadCurve(to: CGPoint(x: 120, y: 112), control: CGPoint(x: 124, y: 107))
        collar.addQuadCurve(to: CGPoint(x: 72, y: 112), control: CGPoint(x: 96, y: 122))
        collar.closeSubpath()
        paintCut(ctx, path: collar, style: style, colors: [cinnabar, hex(0x8E2719)], start: CGPoint(x: 96, y: 102), end: CGPoint(x: 96, y: 118), strokeColor: ink.copy(alpha: 0.55), strokeWidth: 1.0, shadowDepth: 0.65)

        // Antique gold pendant with tiny vermilion dot (朱砂点)
        let bellPath = CGPath(ellipseIn: CGRect(x: 105, y: 110, width: 9, height: 9), transform: nil)
        paintCut(ctx, path: bellPath, style: style, colors: [hex(0xFCEAA8), gold], start: CGPoint(x: 106, y: 110), end: CGPoint(x: 114, y: 119), strokeColor: ink.copy(alpha: 0.5), strokeWidth: 0.8, shadowDepth: 0.4)
        fillOval(ctx, cx: 109.5, cy: 114.5, rx: 1.7, ry: 1.7, color: cinnabar)

        // 6. Near front paw
        let pawRightLift: CGFloat = typing ? (rightPaw ? -10.0 : 0.0) : (happy ? -7.0 : 0.0)
        ctx.saveGState()
        ctx.translateBy(x: 104, y: 130 + breathe * 0.5 + pawRightLift)
        ctx.rotate(by: CGFloat(-0.20 + (typing && rightPaw ? -0.32 : 0.0)))
        let nearPaw = CGMutablePath()
        nearPaw.addRoundedRect(in: CGRect(x: -5, y: -5, width: 22, height: 11), cornerWidth: 5.5, cornerHeight: 5.5)
        paintCut(ctx, path: nearPaw, style: style, colors: [furHi, furMid], start: CGPoint(x: 6, y: -5), end: CGPoint(x: 6, y: 7), strokeColor: ink.copy(alpha: 0.45), strokeWidth: 0.9, shadowDepth: 0.55)
        ctx.restoreGState()

        // 7. Sculpted Storybook Rabbit Head & Sweeping Leaf-Curved Ears
        let headTilt: CGFloat
        if let look = peekLook {
            headTilt = (look == .up) ? -0.18 : ((look == .down) ? 0.16 : 0.0)
        } else {
            headTilt = CGFloat(sin(phase * 1.05) * 0.04) + (happy ? -0.06 : (sleeping ? 0.10 : 0.0))
        }
        let headY = 80.0 + breathe * 0.6 + (sleeping ? 12.0 : 0.0)

        ctx.saveGState()
        ctx.translateBy(x: 98, y: headY)
        ctx.rotate(by: headTilt)

        // Far ear
        let earSwayFar = CGFloat(sin(phase * 1.45 + 0.6) * 0.08) + (sleeping ? 0.36 : (typing ? -0.09 : 0.0))
        ctx.saveGState()
        ctx.translateBy(x: 8, y: -22)
        ctx.rotate(by: 0.18 + earSwayFar)
        let earFar = CGMutablePath()
        earFar.move(to: CGPoint(x: -7, y: 4))
        earFar.addCurve(to: CGPoint(x: -2, y: -54), control1: CGPoint(x: -14, y: -18), control2: CGPoint(x: -14, y: -44))
        earFar.addCurve(to: CGPoint(x: 11, y: -44), control1: CGPoint(x: 4, y: -58), control2: CGPoint(x: 12, y: -52))
        earFar.addCurve(to: CGPoint(x: 8, y: 4), control1: CGPoint(x: 14, y: -24), control2: CGPoint(x: 12, y: -8))
        earFar.closeSubpath()
        paintCut(ctx, path: earFar, style: style, colors: [furMid, furShade], start: CGPoint(x: 0, y: -54), end: CGPoint(x: 0, y: 4), strokeColor: ink.copy(alpha: 0.45), strokeWidth: 1.0, shadowDepth: 0.7)
        let earFarIn = CGMutablePath()
        earFarIn.move(to: CGPoint(x: -2, y: -4))
        earFarIn.addCurve(to: CGPoint(x: 1, y: -42), control1: CGPoint(x: -6, y: -18), control2: CGPoint(x: -5, y: -38))
        earFarIn.addCurve(to: CGPoint(x: 5, y: -4), control1: CGPoint(x: 7, y: -36), control2: CGPoint(x: 8, y: -16))
        ctx.addPath(earFarIn)
        ctx.setFillColor(earInner)
        ctx.fillPath()
        ctx.restoreGState()

        // Head with sculpted organic cheek tufts
        let head = CGMutablePath()
        head.move(to: CGPoint(x: -28, y: -8))
        head.addCurve(to: CGPoint(x: 2, y: -30), control1: CGPoint(x: -24, y: -25), control2: CGPoint(x: -12, y: -31))
        head.addCurve(to: CGPoint(x: 32, y: -8), control1: CGPoint(x: 18, y: -30), control2: CGPoint(x: 29, y: -22))
        head.addCurve(to: CGPoint(x: 37, y: 7), control1: CGPoint(x: 38, y: -2), control2: CGPoint(x: 40, y: 3))
        head.addCurve(to: CGPoint(x: 16, y: 27), control1: CGPoint(x: 35, y: 18), control2: CGPoint(x: 27, y: 25))
        head.addCurve(to: CGPoint(x: -24, y: 21), control1: CGPoint(x: 0, y: 30), control2: CGPoint(x: -16, y: 28))
        head.addLine(to: CGPoint(x: -32, y: 16))
        head.addLine(to: CGPoint(x: -26, y: 10))
        head.addLine(to: CGPoint(x: -34, y: 3))
        head.addQuadCurve(to: CGPoint(x: -28, y: -8), control: CGPoint(x: -27, y: -2))
        head.closeSubpath()
        paintCut(ctx, path: head, style: style, colors: [furHi, furHi, furMid, furShade], start: CGPoint(x: 4, y: -30), end: CGPoint(x: -4, y: 28), strokeColor: ink.copy(alpha: 0.48), strokeWidth: 1.1, shadowDepth: 1.0)

        // Near ear with subtle gold vein line
        let earSwayNear = CGFloat(sin(phase * 1.45) * 0.10) + (sleeping ? 0.50 : (happy ? -0.12 : 0.0))
        ctx.saveGState()
        ctx.translateBy(x: -14, y: -18)
        ctx.rotate(by: -0.32 + earSwayNear)
        let earNear = CGMutablePath()
        earNear.move(to: CGPoint(x: -8, y: 6))
        earNear.addCurve(to: CGPoint(x: -5, y: -56), control1: CGPoint(x: -16, y: -16), control2: CGPoint(x: -16, y: -46))
        earNear.addCurve(to: CGPoint(x: 10, y: -46), control1: CGPoint(x: 2, y: -60), control2: CGPoint(x: 11, y: -54))
        earNear.addCurve(to: CGPoint(x: 10, y: 6), control1: CGPoint(x: 14, y: -24), control2: CGPoint(x: 14, y: -8))
        earNear.closeSubpath()
        paintCut(ctx, path: earNear, style: style, colors: [furHi, furMid, furShade], start: CGPoint(x: -2, y: -56), end: CGPoint(x: 4, y: 6), strokeColor: ink.copy(alpha: 0.48), strokeWidth: 1.0, shadowDepth: 0.85)
        let earNearIn = CGMutablePath()
        earNearIn.move(to: CGPoint(x: -2, y: -4))
        earNearIn.addCurve(to: CGPoint(x: 0, y: -44), control1: CGPoint(x: -8, y: -18), control2: CGPoint(x: -7, y: -39))
        earNearIn.addCurve(to: CGPoint(x: 6, y: -4), control1: CGPoint(x: 7, y: -37), control2: CGPoint(x: 8, y: -16))
        ctx.addPath(earNearIn)
        ctx.setFillColor(earInner)
        ctx.fillPath()
        ctx.restoreGState()

        // Expressive Almond-Leaf Storybook Eye (matching dragon's sophisticated eye language!)
        let blink = !happy && !sleeping && !typing && !cleaning && (sin(phase * 0.45) > 0.95)
        if sleeping || happy || blink {
            let arc = CGMutablePath()
            if sleeping {
                arc.move(to: CGPoint(x: 6.5, y: -3.5))
                arc.addQuadCurve(to: CGPoint(x: 20.5, y: -3.5), control: CGPoint(x: 13.5, y: 2.0))
            } else {
                arc.move(to: CGPoint(x: 6.5, y: -2.0))
                arc.addQuadCurve(to: CGPoint(x: 20.5, y: -2.0), control: CGPoint(x: 13.5, y: -9.5))
            }
            ctx.addPath(arc)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(2.2)
            ctx.strokePath()
        } else {
            let gazeX: CGFloat = (peekLook == .left) ? -1.6 : ((peekLook == .right) ? 1.8 : CGFloat(sin(phase * 0.8) * 0.9))
            let gazeY: CGFloat = (peekLook == .up) ? -1.4 : ((peekLook == .down) ? 1.4 : 0.0)
            let sclera = CGMutablePath()
            sclera.move(to: CGPoint(x: 5, y: -2))
            sclera.addQuadCurve(to: CGPoint(x: 23, y: -9), control: CGPoint(x: 12, y: -15))
            sclera.addQuadCurve(to: CGPoint(x: 21, y: 1), control: CGPoint(x: 23, y: -3))
            sclera.addCurve(to: CGPoint(x: 5, y: -2), control1: CGPoint(x: 18, y: 8), control2: CGPoint(x: 9, y: 7))
            ctx.addPath(sclera)
            ctx.setFillColor(hex(0xFFFDF2))
            ctx.fillPath()
            ctx.addPath(sclera)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(1.3)
            ctx.strokePath()

            fillOval(ctx, cx: 14.5 + gazeX, cy: -2.5 + gazeY, rx: 5.2, ry: 5.6, color: tealCol)
            fillOval(ctx, cx: 15.0 + gazeX, cy: -2.8 + gazeY, rx: 3.5, ry: 3.9, color: ink)
            fillOval(ctx, cx: 16.8 + gazeX, cy: -5.0 + gazeY, rx: 1.6, ry: 1.7, color: hex(0xFFFFEE))
            fillOval(ctx, cx: 12.8 + gazeX, cy: -0.3 + gazeY, rx: 0.85, ry: 0.9, color: hex(0xFFF6CB))
        }

        // Subtle matte-gold cheek curl & warm blush
        fillOval(ctx, cx: 4, cy: 11, rx: 6.8, ry: 3.4, color: earInner.copy(alpha: 0.45) ?? earInner, tilt: 0.08)
        for i in 0..<3 {
            fillOval(ctx, cx: 1.0 + CGFloat(i) * 3.0, cy: 10.6 + CGFloat(i) * 0.25, rx: 0.7, ry: 1.4, color: hex(0xFFF9E6, 0.85), tilt: 0.35)
        }

        // Nose & gentle mouth
        let nose = CGMutablePath()
        nose.move(to: CGPoint(x: 31, y: 2))
        nose.addQuadCurve(to: CGPoint(x: 36.5, y: 2), control: CGPoint(x: 34, y: 0))
        nose.addQuadCurve(to: CGPoint(x: 33.8, y: 5.8), control: CGPoint(x: 36.5, y: 4.5))
        nose.addQuadCurve(to: CGPoint(x: 31, y: 2), control: CGPoint(x: 31, y: 4.5))
        ctx.addPath(nose)
        ctx.setFillColor(earInner)
        ctx.fillPath()

        let mouth = CGMutablePath()
        mouth.move(to: CGPoint(x: 33.5, y: 5.6))
        mouth.addQuadCurve(to: CGPoint(x: 27, y: 10.2), control: CGPoint(x: 32, y: 10.2))
        mouth.move(to: CGPoint(x: 33.5, y: 5.6))
        mouth.addQuadCurve(to: CGPoint(x: 37, y: 9.2), control: CGPoint(x: 35, y: 10.0))
        ctx.addPath(mouth)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(1.4)
        ctx.strokePath()

        ctx.restoreGState() // end head

        // Hovering Vermilion Butterfly / Sealing Dot
        let showButterfly = typing || happy || audioActive || scanning || (!sleeping && motion.posture != .idle)
        if showButterfly {
            let bx = 148 + CGFloat(sin(phase * 1.9) * 10.0)
            let by = 56 + CGFloat(cos(phase * 2.2) * 8.0)
            drawVermilionButterfly(ctx, x: bx, y: by, scale: overheated ? 0.96 : 0.82, phase: phase, style: style)
        } else if !sleeping {
            let dx = 144 + CGFloat(sin(phase * 1.1) * 4.0)
            let dy = 60 + CGFloat(cos(phase * 1.3) * 4.0)
            fillOval(ctx, cx: dx, cy: dy, rx: 2.8, ry: 2.8, color: cinnabar)
            fillOval(ctx, cx: dx - 0.8, cy: dy - 0.8, rx: 0.9, ry: 0.9, color: hex(0xFFF6D2, 0.95))
        }

        if cleaning {
            drawAuspiciousCleaningVFX(ctx, theme: .zodiacRabbit, phase: phase, style: style)
        }
        if sleeping {
            drawSleepWisps(ctx, x: 138, y: 66, phase: phase, style: style)
        }

        ctx.restoreGState()
        if liftedSwing != nil { ctx.restoreGState() }
        if stageProgress != nil { ctx.restoreGState() }
        if let st = stageProgress {
            drawZodiacTransitionFrontVFX(ctx, theme: .zodiacRabbit, isEntrance: st.isEntrance, progress: st.p, phase: phase, style: style)
        }
    }

    // MARK: - Shared Motifs (Vermilion Butterfly, Book Pages, Brush Sweep, Audio VFX)

    static func drawVermilionButterfly(
        _ ctx: CGContext,
        x: CGFloat,
        y: CGFloat,
        scale: CGFloat,
        phase: Double,
        style: PetVisualStyle
    ) {
        let flap = CGFloat(0.45 + 0.55 * abs(sin(phase * 3.8)))
        let tilt = CGFloat(sin(phase * 1.4) * 0.22 - 0.18)

        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.rotate(by: tilt)
        ctx.scaleBy(x: scale, y: scale)

        let wingColors = (style == .shadowPlay)
            ? [hex(0xFFCC5C), hex(0xD84824), hex(0x8F1C14)]
            : [hex(0xEA6438), hex(0xC83A22), hex(0x941E16)]

        for side in [-1.0, 1.0] as [CGFloat] {
            ctx.saveGState()
            ctx.scaleBy(x: side * flap, y: 1.0)
            let up = CGMutablePath()
            up.move(to: .zero)
            up.addCurve(to: CGPoint(x: 13, y: -11), control1: CGPoint(x: 4, y: -10), control2: CGPoint(x: 12, y: -14))
            up.addCurve(to: CGPoint(x: 2, y: 2), control1: CGPoint(x: 14, y: -4), control2: CGPoint(x: 8, y: 2))
            up.closeSubpath()
            paintCut(ctx, path: up, style: style, colors: wingColors, start: CGPoint(x: 0, y: -12), end: CGPoint(x: 12, y: 2), strokeColor: hex(0x3A1E1A, 0.5), strokeWidth: 0.8, shadowDepth: 0.4)

            let low = CGMutablePath()
            low.move(to: CGPoint(x: 0, y: 1))
            low.addCurve(to: CGPoint(x: 9, y: 9), control1: CGPoint(x: 7, y: 1), control2: CGPoint(x: 11, y: 6))
            low.addCurve(to: CGPoint(x: 0, y: 5), control1: CGPoint(x: 6, y: 11), control2: CGPoint(x: 2, y: 8))
            low.closeSubpath()
            paintCut(ctx, path: low, style: style, colors: wingColors, start: CGPoint(x: 0, y: 1), end: CGPoint(x: 8, y: 10), strokeColor: hex(0x3A1E1A, 0.45), strokeWidth: 0.7, shadowDepth: 0.35)

            fillOval(ctx, cx: 7.5, cy: -5.5, rx: 1.5, ry: 1.1, color: hex(0xFFF6C4, 0.9))
            ctx.restoreGState()
        }
        fillOval(ctx, cx: 0, cy: 1.5, rx: 1.3, ry: 4.8, color: hex(0x3A1E1A, 0.95))
        ctx.restoreGState()
    }

    static func drawFlutteringPages(_ ctx: CGContext, progress: Double, phase: Double, style: PetVisualStyle, count: Int = 7) {
        for i in 0..<count {
            let fi = Double(i)
            let ang = fi * (.pi * 2.0 / Double(count)) + phase * 0.9 + progress * 2.6
            let radius = CGFloat(24.0 + (1.0 - abs(progress - 0.5) * 1.4) * 52.0 + sin(fi * 2.3) * 14.0)
            let px = 100.0 + cos(CGFloat(ang)) * radius
            let py = 100.0 + sin(CGFloat(ang)) * radius * 0.72
            let rot = CGFloat(ang * 0.6 + sin(phase * 2.0 + fi) * 0.45)
            let scale = CGFloat(0.65 + 0.35 * sin(fi * 1.7 + phase))

            ctx.saveGState()
            ctx.translateBy(x: px, y: py)
            ctx.rotate(by: rot)
            ctx.scaleBy(x: scale, y: scale * CGFloat(0.6 + 0.4 * abs(cos(phase * 1.8 + fi))))

            let page = CGMutablePath()
            page.move(to: CGPoint(x: -11, y: -8))
            page.addQuadCurve(to: CGPoint(x: 11, y: -10), control: CGPoint(x: 0, y: -13))
            page.addQuadCurve(to: CGPoint(x: 10, y: 9), control: CGPoint(x: 13, y: 0))
            page.addQuadCurve(to: CGPoint(x: -10, y: 10), control: CGPoint(x: 0, y: 6))
            page.closeSubpath()

            let colors = (style == .shadowPlay)
                ? [hex(0xFFE799), hex(0xD98B36)]
                : [hex(0xF8F2DC), hex(0xE6DAB8)]
            paintCut(ctx, path: page, style: style, colors: colors, start: CGPoint(x: -10, y: -10), end: CGPoint(x: 10, y: 10), strokeColor: hex(0xB09668, 0.45), strokeWidth: 0.7, shadowDepth: 0.45)

            let hill = CGMutablePath()
            hill.move(to: CGPoint(x: -8, y: 6))
            hill.addQuadCurve(to: CGPoint(x: 0, y: 1), control: CGPoint(x: -4, y: 0))
            hill.addQuadCurve(to: CGPoint(x: 8, y: 6), control: CGPoint(x: 4, y: 3))
            hill.closeSubpath()
            ctx.addPath(hill)
            ctx.setFillColor(style == .shadowPlay ? hex(0x8C3B1A, 0.55) : hex(0x3B6B65, 0.45))
            ctx.fillPath()
            fillOval(ctx, cx: 5.5, cy: -4.5, rx: 1.4, ry: 1.4, color: hex(0xC8462C, 0.9))
            ctx.restoreGState()
        }
    }

    // Note: Zodiac-specific transition, screen-crossing, and cleaning VFX are implemented in StorybookZodiacVFX.swift.

    private static func drawAudioRipples(ctx: CGContext, style: PetVisualStyle, phase: Double, energy: Double, beatCount: UInt64) {
        let cycle = (phase * 0.55).truncatingRemainder(dividingBy: 1.0)
        let r = CGFloat(28.0 + cycle * 64.0)
        let alpha = CGFloat((1.0 - cycle) * (0.26 + energy * 0.32))
        let color = (style == .shadowPlay || beatCount % 2 == 1) ? hex(0xD8A74A, alpha) : hex(0x4A7C74, alpha)
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(1.6)
        ctx.strokeEllipse(in: CGRect(x: 100 - r, y: 112 - r * 0.58, width: r * 2, height: r * 1.16))
        ctx.restoreGState()
    }

    private static func drawAudioPetals(ctx: CGContext, style: PetVisualStyle, phase: Double, energy: Double) {
        for i in 0..<4 {
            let fi = Double(i)
            let cycle = (phase * 0.35 + fi * 0.25).truncatingRemainder(dividingBy: 1.0)
            let px = CGFloat(42.0 + fi * 38.0 + sin(cycle * .pi * 2.0 + fi) * 14.0)
            let py = CGFloat(130.0 - cycle * 96.0)
            let alpha = CGFloat(sin(cycle * .pi) * (0.52 + energy * 0.45))
            let color = (i % 2 == 0)
                ? (style == .shadowPlay ? hex(0xFFE787, alpha) : hex(0xC8462C, alpha))
                : hex(0xD8A74A, alpha)
            ctx.saveGState()
            ctx.translateBy(x: px, y: py)
            ctx.rotate(by: CGFloat(cycle * 3.2 + fi))
            let petal = CGMutablePath()
            petal.move(to: CGPoint(x: 0, y: -4.0))
            petal.addQuadCurve(to: CGPoint(x: 0, y: 4.0), control: CGPoint(x: 4.2, y: 0))
            petal.addQuadCurve(to: CGPoint(x: 0, y: -4.0), control: CGPoint(x: -4.2, y: 0))
            ctx.addPath(petal)
            ctx.setFillColor(color)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    static func drawSleepWisps(_ ctx: CGContext, x: CGFloat, y: CGFloat, phase: Double, style: PetVisualStyle) {
        let lift = CGFloat(sin(phase * 0.9) * 5.0)
        let color = (style == .shadowPlay) ? hex(0xFFE595, 0.82) : hex(0x4A7C74, 0.78)
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(1.9)
        let z1 = CGMutablePath()
        z1.move(to: CGPoint(x: x - 5, y: y - 4 + lift))
        z1.addLine(to: CGPoint(x: x + 4, y: y - 4 + lift))
        z1.addLine(to: CGPoint(x: x - 5, y: y + 5 + lift))
        z1.addLine(to: CGPoint(x: x + 4, y: y + 5 + lift))
        ctx.addPath(z1)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
