import CoreGraphics
import Foundation

// MARK: - Zodiac-Specific Stage Transition, Screen-Crossing & Cleaning VFX (Gongbi / Layered-Papercut Craft)

extension StorybookPetRenderer {

    static func drawZodiacTransitionBackVFX(
        _ ctx: CGContext,
        theme: PixelPetTheme,
        isEntrance: Bool,
        progress: Double,
        phase: Double,
        style: PetVisualStyle
    ) {
        let p = max(0.0, min(1.0, progress))
        let env = CGFloat(sin(p * .pi))
        guard env > 0.01 else { return }

        ctx.saveGState()
        switch theme {
        case .zodiacRat:
            let open = isEntrance
                ? CGFloat(min(1.0, p * 2.2) * (1.0 - max(0.0, p - 0.65) / 0.35))
                : CGFloat(min(1.0, p * 2.4) * (1.0 - max(0.0, p - 0.72) / 0.28))
            drawBurrowPortal(ctx, cx: 100, cy: 164, openAmount: max(0.25, open), backHalf: true, style: style)
        case .zodiacOx:
            drawSeismicRings(ctx, cx: 100, cy: 164, progress: p, alpha: env, style: style)
            drawDustPuffs(ctx, cx: 100, cy: 162, spread: 42, progress: p, alpha: env * 0.85, style: style)
        case .zodiacTiger:
            drawWindEddies(ctx, cx: 100, cy: 112, progress: p, phase: phase, alpha: env, style: style)
        case .zodiacRabbit:
            drawMoonGateRing(ctx, cx: 100, cy: 106, radius: 52 + CGFloat(sin(p * .pi)) * 8, alpha: env, phase: phase, style: style)
        case .zodiacDragon:
            let spread = CGFloat(isEntrance ? (1.0 - p) * 34.0 : p * 34.0)
            drawXuanCloud(ctx, cx: 56 - spread * 0.5, cy: 118, scale: 0.72, style: style, alpha: env * 0.90)
            drawXuanCloud(ctx, cx: 144 + spread * 0.5, cy: 96, scale: 0.66, style: style, alpha: env * 0.86)
            drawForkedLightning(ctx, start: CGPoint(x: 42, y: 38), end: CGPoint(x: 158, y: 138), phase: phase, alpha: env * 0.65, style: style)
        case .zodiacSnake:
            drawCeladonMistRibbons(ctx, progress: p, phase: phase, alpha: env, style: style)
        case .zodiacHorse:
            drawFlameRibbons(ctx, cx: 100, cy: 124, progress: p, phase: phase, alpha: env, style: style)
        case .zodiacGoat:
            let drift = CGFloat(sin(phase * 1.4) * 6.0)
            drawXuanCloud(ctx, cx: 64 - drift, cy: 132, scale: 0.68, style: style, alpha: env * 0.88)
            drawXuanCloud(ctx, cx: 138 + drift, cy: 126, scale: 0.62, style: style, alpha: env * 0.85)
        case .zodiacMonkey:
            drawSomersaultCloud(ctx, cx: 100, cy: 148, scale: 0.88, phase: phase, alpha: env * 0.95, style: style, trailLeft: false)
        case .zodiacRooster:
            drawDawnSunburst(ctx, cx: 100, cy: 104, radius: 58, phase: phase, alpha: env * 0.85, style: style)
        case .zodiacDog:
            drawCloudSealHalo(ctx, cx: 100, cy: 112, radius: 52, phase: phase, alpha: env * 0.72, style: style, warmAccent: true)
            drawLanternPawTrail(ctx, progress: p, alpha: env, style: style)
        case .zodiacPig:
            drawCloudSealHalo(ctx, cx: 100, cy: 114, radius: 54, phase: phase, alpha: env * 0.78, style: style, warmAccent: true)
        }
        ctx.restoreGState()
    }

    static func drawZodiacTransitionFrontVFX(
        _ ctx: CGContext,
        theme: PixelPetTheme,
        isEntrance: Bool,
        progress: Double,
        phase: Double,
        style: PetVisualStyle
    ) {
        let p = max(0.0, min(1.0, progress))
        let env = CGFloat(sin(p * .pi))
        guard env > 0.01 else { return }

        ctx.saveGState()
        switch theme {
        case .zodiacRat:
            let open = isEntrance
                ? CGFloat(min(1.0, p * 2.2) * (1.0 - max(0.0, p - 0.65) / 0.35))
                : CGFloat(min(1.0, p * 2.4) * (1.0 - max(0.0, p - 0.72) / 0.28))
            drawBurrowPortal(ctx, cx: 100, cy: 164, openAmount: max(0.25, open), backHalf: false, style: style)
            drawDustPuffs(ctx, cx: 100, cy: 160, spread: 30, progress: p, alpha: env * 0.80, style: style)
        case .zodiacOx:
            drawAuspiciousSparkles(ctx, cx: 100, cy: 118, radius: 54, count: 6, phase: phase, alpha: env * 0.85, style: style)
        case .zodiacTiger:
            drawTaperedClawSlashes(ctx, progress: p, alpha: env * 0.92, style: style)
        case .zodiacRabbit:
            drawOsmanthusPetals(ctx, progress: p, phase: phase, alpha: env * 0.95, style: style)
            drawAuspiciousSparkles(ctx, cx: 100, cy: 104, radius: 56, count: 5, phase: phase + 0.6, alpha: env * 0.78, style: style)
        case .zodiacDragon:
            drawForkedLightning(ctx, start: CGPoint(x: 152, y: 42), end: CGPoint(x: 54, y: 146), phase: phase + 1.3, alpha: env * 0.78, style: style)
            drawAuspiciousSparkles(ctx, cx: 100, cy: 102, radius: 62, count: 7, phase: phase, alpha: env * 0.90, style: style)
        case .zodiacSnake:
            drawBambooLeaves(ctx, progress: p, phase: phase, alpha: env * 0.92, style: style)
        case .zodiacHorse:
            drawEmberSparks(ctx, progress: p, phase: phase, alpha: env * 0.95, style: style)
        case .zodiacGoat:
            drawCloverPetals(ctx, progress: p, phase: phase, alpha: env * 0.90, style: style)
            drawAuspiciousSparkles(ctx, cx: 100, cy: 108, radius: 50, count: 5, phase: phase, alpha: env * 0.75, style: style)
        case .zodiacMonkey:
            drawSpeedWisps(ctx, cx: 100, cy: 132, count: 4, phase: phase, alpha: env * 0.82, style: style)
            drawAuspiciousSparkles(ctx, cx: 100, cy: 104, radius: 56, count: 7, phase: phase * 1.3, alpha: env * 0.95, style: style)
        case .zodiacRooster:
            drawPhoenixFeathers(ctx, progress: p, phase: phase, alpha: env * 0.92, style: style)
        case .zodiacDog:
            drawAuspiciousSparkles(ctx, cx: 100, cy: 106, radius: 52, count: 6, phase: phase, alpha: env * 0.88, style: style)
        case .zodiacPig:
            drawGoldIngots(ctx, progress: p, phase: phase, alpha: env * 0.92, style: style)
            drawAuspiciousSparkles(ctx, cx: 100, cy: 106, radius: 50, count: 5, phase: phase, alpha: env * 0.78, style: style)
        }
        ctx.restoreGState()
    }

    static func drawZodiacCrossingBackVFX(
        _ ctx: CGContext,
        theme: PixelPetTheme,
        progress: Double,
        phase: Double,
        style: PetVisualStyle
    ) {
        let p = max(0.0, min(1.0, progress))
        let env = CGFloat(sin(p * .pi))
        let strongEnv = min(1.0, env * 1.35)
        guard strongEnv > 0.01 else { return }

        ctx.saveGState()
        switch theme {
        case .zodiacRat:
            // Burrow entrance (0..0.44), subterranean moving soil mound (0.28..0.74), burrow exit (0.56..1.0)
            if p < 0.44 {
                let open = CGFloat(sin(min(1.0, p / 0.44) * .pi))
                drawBurrowPortal(ctx, cx: 100, cy: 164, openAmount: max(0.25, open), backHalf: true, style: style)
            } else if p > 0.56 {
                let open = CGFloat(sin(min(1.0, (p - 0.56) / 0.44) * .pi))
                drawBurrowPortal(ctx, cx: 100, cy: 164, openAmount: max(0.25, open), backHalf: true, style: style)
            }
            if p > 0.28 && p < 0.74 {
                let mEnv = CGFloat(sin(((p - 0.28) / 0.46) * .pi))
                drawEarthMound(ctx, cx: 100, cy: 164, phase: phase, alpha: mEnv, style: style)
            }
        case .zodiacOx:
            drawSeismicRings(ctx, cx: 92, cy: 164, progress: (phase * 0.6).truncatingRemainder(dividingBy: 1.0), alpha: strongEnv, style: style)
            drawSpeedWisps(ctx, cx: 68, cy: 122, count: 4, phase: phase * 1.4, alpha: strongEnv * 0.85, style: style)
        case .zodiacTiger:
            drawWindEddies(ctx, cx: 88, cy: 112, progress: p, phase: phase * 1.3, alpha: strongEnv, style: style)
            drawSpeedWisps(ctx, cx: 64, cy: 108, count: 5, phase: phase * 1.6, alpha: strongEnv * 0.90, style: style)
        case .zodiacRabbit:
            drawMoonGateRing(ctx, cx: 92, cy: 102, radius: 50, alpha: strongEnv * 0.85, phase: phase, style: style)
            drawSpeedWisps(ctx, cx: 64, cy: 116, count: 3, phase: phase * 1.3, alpha: strongEnv * 0.72, style: style)
        case .zodiacDragon:
            drawXuanCloud(ctx, cx: 62, cy: 122, scale: 0.72, style: style, alpha: strongEnv * 0.88)
            drawXuanCloud(ctx, cx: 136, cy: 84, scale: 0.56, style: style, alpha: strongEnv * 0.78)
            drawForkedLightning(ctx, start: CGPoint(x: 32, y: 58), end: CGPoint(x: 158, y: 126), phase: phase * 1.5, alpha: strongEnv * 0.80, style: style)
            drawSpeedWisps(ctx, cx: 62, cy: 106, count: 4, phase: phase * 1.5, alpha: strongEnv * 0.82, style: style)
        case .zodiacSnake:
            drawCeladonMistRibbons(ctx, progress: p, phase: phase * 1.4, alpha: strongEnv, style: style)
            drawSpeedWisps(ctx, cx: 62, cy: 126, count: 3, phase: phase * 1.3, alpha: strongEnv * 0.72, style: style)
        case .zodiacHorse:
            drawFlameRibbons(ctx, cx: 78, cy: 124, progress: p, phase: phase * 1.6, alpha: strongEnv, style: style)
            drawSpeedWisps(ctx, cx: 56, cy: 118, count: 5, phase: phase * 1.8, alpha: strongEnv * 0.90, style: style)
        case .zodiacGoat:
            drawXuanCloud(ctx, cx: 98, cy: 156, scale: 0.86, style: style, alpha: strongEnv * 0.94)
            drawXuanCloud(ctx, cx: 54, cy: 148, scale: 0.48, style: style, alpha: strongEnv * 0.72)
        case .zodiacMonkey:
            // Classic golden-rimmed Somersault Cloud (筋斗云) carrying the Monkey across displays
            drawSomersaultCloud(ctx, cx: 98, cy: 150, scale: 0.96, phase: phase * 1.5, alpha: strongEnv, style: style, trailLeft: true)
            drawSpeedWisps(ctx, cx: 52, cy: 118, count: 5, phase: phase * 1.8, alpha: strongEnv * 0.92, style: style)
        case .zodiacRooster:
            drawDawnSunburst(ctx, cx: 92, cy: 102, radius: 54, phase: phase * 1.3, alpha: strongEnv * 0.82, style: style)
            drawSpeedWisps(ctx, cx: 60, cy: 108, count: 4, phase: phase * 1.5, alpha: strongEnv * 0.82, style: style)
        case .zodiacDog:
            drawLanternPawTrail(ctx, progress: p, alpha: strongEnv, style: style)
            drawSpeedWisps(ctx, cx: 64, cy: 126, count: 3, phase: phase * 1.4, alpha: strongEnv * 0.75, style: style)
        case .zodiacPig:
            drawCloudSealHalo(ctx, cx: 96, cy: 128, radius: 46, phase: phase * 1.4, alpha: strongEnv * 0.75, style: style, warmAccent: true)
            drawDustPuffs(ctx, cx: 72, cy: 158, spread: 36, progress: (phase * 0.7).truncatingRemainder(dividingBy: 1.0), alpha: strongEnv * 0.82, style: style)
        }
        ctx.restoreGState()
    }

    static func drawZodiacCrossingFrontVFX(
        _ ctx: CGContext,
        theme: PixelPetTheme,
        progress: Double,
        phase: Double,
        style: PetVisualStyle
    ) {
        let p = max(0.0, min(1.0, progress))
        let env = CGFloat(sin(p * .pi))
        let strongEnv = min(1.0, env * 1.35)
        guard strongEnv > 0.01 else { return }

        ctx.saveGState()
        switch theme {
        case .zodiacRat:
            if p < 0.44 {
                let open = CGFloat(sin(min(1.0, p / 0.44) * .pi))
                drawBurrowPortal(ctx, cx: 100, cy: 164, openAmount: max(0.25, open), backHalf: false, style: style)
            } else if p > 0.56 {
                let open = CGFloat(sin(min(1.0, (p - 0.56) / 0.44) * .pi))
                drawBurrowPortal(ctx, cx: 100, cy: 164, openAmount: max(0.25, open), backHalf: false, style: style)
            }
            drawDustPuffs(ctx, cx: 100, cy: 160, spread: 32, progress: (phase * 0.85).truncatingRemainder(dividingBy: 1.0), alpha: strongEnv * 0.90, style: style)
        case .zodiacOx:
            drawDustPuffs(ctx, cx: 80, cy: 162, spread: 38, progress: (phase * 0.8).truncatingRemainder(dividingBy: 1.0), alpha: strongEnv * 0.88, style: style)
        case .zodiacTiger:
            drawTaperedClawSlashes(ctx, progress: p, alpha: strongEnv * 0.95, style: style)
        case .zodiacRabbit:
            drawOsmanthusPetals(ctx, progress: p, phase: phase * 1.4, alpha: strongEnv * 0.95, style: style)
        case .zodiacDragon:
            drawForkedLightning(ctx, start: CGPoint(x: 146, y: 48), end: CGPoint(x: 64, y: 142), phase: phase * 1.7 + 0.9, alpha: strongEnv * 0.85, style: style)
            drawAuspiciousSparkles(ctx, cx: 104, cy: 104, radius: 58, count: 6, phase: phase * 1.4, alpha: strongEnv * 0.92, style: style)
        case .zodiacSnake:
            drawBambooLeaves(ctx, progress: p, phase: phase * 1.3, alpha: strongEnv * 0.92, style: style)
        case .zodiacHorse:
            drawEmberSparks(ctx, progress: p, phase: phase * 1.6, alpha: strongEnv * 0.96, style: style)
        case .zodiacGoat:
            drawCloverPetals(ctx, progress: p, phase: phase * 1.2, alpha: strongEnv * 0.90, style: style)
        case .zodiacMonkey:
            drawAuspiciousSparkles(ctx, cx: 96, cy: 122, radius: 58, count: 7, phase: phase * 1.7, alpha: strongEnv * 0.95, style: style)
        case .zodiacRooster:
            drawPhoenixFeathers(ctx, progress: p, phase: phase * 1.4, alpha: strongEnv * 0.94, style: style)
        case .zodiacDog:
            drawAuspiciousSparkles(ctx, cx: 100, cy: 112, radius: 52, count: 6, phase: phase * 1.4, alpha: strongEnv * 0.88, style: style)
        case .zodiacPig:
            drawGoldIngots(ctx, progress: p, phase: phase * 1.5, alpha: strongEnv * 0.95, style: style)
        }
        ctx.restoreGState()
    }

    static func drawAuspiciousCleaningVFX(
        _ ctx: CGContext,
        theme: PixelPetTheme,
        phase: Double,
        style: PetVisualStyle
    ) {
        let cycle = (phase * 0.35).truncatingRemainder(dividingBy: 1.0)
        ctx.saveGState()
        drawCloudSealHalo(ctx, cx: 100, cy: 110, radius: 56, phase: phase * 1.2, alpha: 0.72, style: style, warmAccent: theme == .zodiacHorse || theme == .zodiacRooster || theme == .zodiacPig)
        drawAuspiciousSparkles(ctx, cx: 100, cy: 108, radius: 60, count: 7, phase: phase * 1.4, alpha: 0.90, style: style)
        switch theme {
        case .zodiacRabbit:
            drawOsmanthusPetals(ctx, progress: cycle, phase: phase, alpha: 0.85, style: style)
        case .zodiacSnake:
            drawBambooLeaves(ctx, progress: cycle, phase: phase, alpha: 0.85, style: style)
        case .zodiacHorse:
            drawEmberSparks(ctx, progress: cycle, phase: phase, alpha: 0.85, style: style)
        case .zodiacRooster:
            drawPhoenixFeathers(ctx, progress: cycle, phase: phase, alpha: 0.85, style: style)
        case .zodiacPig:
            drawGoldIngots(ctx, progress: cycle, phase: phase, alpha: 0.85, style: style)
        default:
            drawWindEddies(ctx, cx: 100, cy: 114, progress: cycle, phase: phase, alpha: 0.62, style: style)
        }
        ctx.restoreGState()
    }

    // MARK: - Elemental Gongbi VFX Primitives

    /// Split-layer burrow portal at `y = 164` so the Rat can dive INTO and emerge OUT OF the earth hole.
    private static func drawBurrowPortal(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        openAmount: CGFloat,
        backHalf: Bool,
        style: PetVisualStyle
    ) {
        let rx = max(10.0, 34.0 * openAmount)
        let ry = max(4.5, 11.5 * openAmount)
        let isShadow = (style == .shadowPlay)
        let soilDark = isShadow ? hex(0x2B1116, 0.94) : hex(0x3E2A1E, 0.92)
        let soilMid  = isShadow ? hex(0x7B3522, 0.92) : hex(0x8E6B47, 0.92)
        let rimGold  = isShadow ? hex(0xF5C264, 0.88) : hex(0xD8B064, 0.82)

        ctx.saveGState()
        if backHalf {
            let backRim = CGMutablePath()
            backRim.addEllipse(in: CGRect(x: cx - rx - 5, y: cy - ry - 3, width: (rx + 5) * 2, height: (ry + 3) * 2))
            paintCut(ctx, path: backRim, style: style, colors: [soilMid, soilDark], start: CGPoint(x: cx, y: cy - ry - 3), end: CGPoint(x: cx, y: cy + ry + 3), strokeColor: rimGold, strokeWidth: 1.0, shadowDepth: 0.45)

            fillOval(ctx, cx: cx, cy: cy + 0.5, rx: rx * 0.88, ry: ry * 0.78, color: hex(0x160E0B, 0.92))
        } else {
            let lip = CGMutablePath()
            lip.move(to: CGPoint(x: cx - rx - 7, y: cy))
            lip.addQuadCurve(to: CGPoint(x: cx + rx + 7, y: cy), control: CGPoint(x: cx, y: cy + ry * 1.9))
            lip.addQuadCurve(to: CGPoint(x: cx + rx + 3, y: cy + ry * 1.15), control: CGPoint(x: cx + rx + 8, y: cy + ry * 0.65))
            lip.addQuadCurve(to: CGPoint(x: cx - rx - 3, y: cy + ry * 1.15), control: CGPoint(x: cx, y: cy + ry * 2.45))
            lip.addQuadCurve(to: CGPoint(x: cx - rx - 7, y: cy), control: CGPoint(x: cx - rx - 8, y: cy + ry * 0.65))
            lip.closeSubpath()
            paintCut(ctx, path: lip, style: style, colors: [soilMid, soilDark], start: CGPoint(x: cx, y: cy), end: CGPoint(x: cx, y: cy + ry * 2.2), strokeColor: rimGold, strokeWidth: 0.9, shadowDepth: 0.5)

            for i in 0..<4 {
                let offX = (CGFloat(i) - 1.5) * (rx * 0.52)
                let offY = ry * 1.1 + CGFloat(i % 2) * 2.5
                fillOval(ctx, cx: cx + offX, cy: cy + offY, rx: 2.8, ry: 1.8, color: soilMid)
            }
        }
        ctx.restoreGState()
    }

    /// Moving subterranean dirt mound for Rat's underground tunnel phase.
    private static func drawEarthMound(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let isShadow = (style == .shadowPlay)
        let soilHi = isShadow ? hex(0xA6522C) : hex(0xA98358)
        let soilLo = isShadow ? hex(0x4E1F1A) : hex(0x5E422C)
        let bob = CGFloat(abs(sin(phase * 4.5)) * 3.5)

        ctx.saveGState()
        ctx.setAlpha(alpha)
        let mound = CGMutablePath()
        mound.move(to: CGPoint(x: cx - 32, y: cy + 4))
        mound.addCurve(to: CGPoint(x: cx, y: cy - 15 - bob), control1: CGPoint(x: cx - 22, y: cy - 10), control2: CGPoint(x: cx - 10, y: cy - 16 - bob))
        mound.addCurve(to: CGPoint(x: cx + 32, y: cy + 4), control1: CGPoint(x: cx + 10, y: cy - 16 - bob), control2: CGPoint(x: cx + 22, y: cy - 10))
        mound.addQuadCurve(to: CGPoint(x: cx - 32, y: cy + 4), control: CGPoint(x: cx, y: cy + 9))
        mound.closeSubpath()
        paintCut(ctx, path: mound, style: style, colors: [soilHi, soilLo], start: CGPoint(x: cx, y: cy - 16), end: CGPoint(x: cx, y: cy + 8), strokeColor: hex(0xD8B064, 0.55), strokeWidth: 0.9, shadowDepth: 0.55)
        ctx.restoreGState()
    }

    /// Golden-rimmed Somersault Cloud (筋斗云) with ochre spiral scrolls and trailing cloud curls.
    private static func drawSomersaultCloud(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        scale: CGFloat,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle,
        trailLeft: Bool
    ) {
        let bob = CGFloat(sin(phase * 2.2) * 3.0)
        let isShadow = (style == .shadowPlay)

        ctx.saveGState()
        ctx.setAlpha(alpha)

        fillOval(ctx, cx: cx, cy: cy + bob + 2, rx: 52 * scale, ry: 18 * scale, color: hex(0xF5C65A, isShadow ? 0.34 : 0.24))

        if trailLeft {
            let drift = CGFloat(sin(phase * 3.0) * 4.0)
            drawXuanCloud(ctx, cx: cx - 44 * scale + drift, cy: cy + bob + 5, scale: 0.44 * scale, style: style, alpha: 0.80)
            drawXuanCloud(ctx, cx: cx - 68 * scale - drift * 0.6, cy: cy + bob + 8, scale: 0.28 * scale, style: style, alpha: 0.58)
        }

        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy + bob)
        ctx.scaleBy(x: scale, y: scale)

        let p = CGMutablePath()
        p.move(to: CGPoint(x: -56, y: 10))
        p.addCurve(to: CGPoint(x: -36, y: -4), control1: CGPoint(x: -50, y: 0), control2: CGPoint(x: -44, y: -4))
        p.addCurve(to: CGPoint(x: -16, y: -14), control1: CGPoint(x: -34, y: -16), control2: CGPoint(x: -24, y: -18))
        p.addCurve(to: CGPoint(x: 12, y: -22), control1: CGPoint(x: -10, y: -26), control2: CGPoint(x: 4, y: -28))
        p.addCurve(to: CGPoint(x: 34, y: -6), control1: CGPoint(x: 24, y: -22), control2: CGPoint(x: 32, y: -14))
        p.addCurve(to: CGPoint(x: 58, y: 8), control1: CGPoint(x: 46, y: -8), control2: CGPoint(x: 56, y: 0))
        p.addQuadCurve(to: CGPoint(x: -56, y: 10), control: CGPoint(x: 0, y: 16))
        p.closeSubpath()

        let colors = isShadow
            ? [hex(0xFFE78C), hex(0xE89B35), hex(0xB8591E)]
            : [hex(0xFFF9E2), hex(0xF8E3A6), hex(0xE0B45A)]
        paintCut(ctx, path: p, style: style, colors: colors, start: CGPoint(x: 0, y: -26), end: CGPoint(x: 0, y: 14), strokeColor: hex(0xD49B38, 0.85), strokeWidth: 1.3, shadowDepth: 0.8)

        let swirlCol = isShadow ? hex(0xFFF6C2, 0.80) : hex(0xC88A2E, 0.72)
        for (sx, sy, sr, flip) in [(2.0, -7.0, 7.5, 1.0), (-25.0, 2.0, 5.2, -1.0), (28.0, 1.0, 5.0, 1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            ctx.saveGState()
            ctx.translateBy(x: sx, y: sy)
            ctx.scaleBy(x: flip, y: 1.0)
            let sp = CGMutablePath()
            sp.move(to: CGPoint(x: -sr, y: sr * 0.4))
            sp.addCurve(to: CGPoint(x: sr * 0.1, y: -sr * 0.85), control1: CGPoint(x: -sr * 1.1, y: -sr * 0.45), control2: CGPoint(x: -sr * 0.5, y: -sr * 0.9))
            sp.addCurve(to: CGPoint(x: sr * 0.78, y: sr * 0.15), control1: CGPoint(x: sr * 0.72, y: -sr * 0.75), control2: CGPoint(x: sr * 0.95, y: -sr * 0.25))
            sp.addCurve(to: CGPoint(x: -sr * 0.12, y: sr * 0.35), control1: CGPoint(x: sr * 0.55, y: sr * 0.58), control2: CGPoint(x: 0, y: sr * 0.62))
            ctx.addPath(sp)
            ctx.setStrokeColor(swirlCol)
            ctx.setLineWidth(1.3)
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.restoreGState()
        ctx.restoreGState()
    }

    /// Soft luminous Moon-Gate Halo (满月蟾宫光轮) for Rabbit.
    private static func drawMoonGateRing(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        radius: CGFloat,
        alpha: CGFloat,
        phase: Double,
        style: PetVisualStyle
    ) {
        let isShadow = (style == .shadowPlay)
        ctx.saveGState()
        ctx.setAlpha(alpha)

        let c0 = isShadow ? hex(0xFFE799, 0.34) : hex(0xFFF9E4, 0.52)
        let c1 = isShadow ? hex(0xE8983E, 0.14) : hex(0xF3E2B3, 0.20)
        let c2 = hex(0xFFF9E4, 0.0)
        if let grad = CGGradient(colorsSpace: colorSpace, colors: [c0, c1, c2] as CFArray, locations: [0.0, 0.68, 1.0]) {
            ctx.drawRadialGradient(grad, startCenter: CGPoint(x: cx, y: cy), startRadius: 4, endCenter: CGPoint(x: cx, y: cy), endRadius: radius * 1.18, options: [])
        }

        ctx.setStrokeColor(hex(0xDFB154, 0.78))
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2))

        ctx.setStrokeColor(hex(0xFFF6D2, 0.65))
        ctx.setLineWidth(0.9)
        ctx.strokeEllipse(in: CGRect(x: cx - radius * 0.88, y: cy - radius * 0.88, width: radius * 1.76, height: radius * 1.76))

        let orbAng = CGFloat(phase * 0.7)
        fillOval(ctx, cx: cx + cos(orbAng) * radius, cy: cy + sin(orbAng) * radius, rx: 3.0, ry: 3.0, color: hex(0xFFF6CC, 0.92))
        ctx.restoreGState()
    }

    /// Drifting golden osmanthus petals (金桂落英) for Rabbit.
    private static func drawOsmanthusPetals(
        _ ctx: CGContext,
        progress: Double,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        let petalCol = (style == .shadowPlay) ? hex(0xFFE680) : hex(0xE8B43C)
        let coreCol  = hex(0xFFF9D8)
        for i in 0..<8 {
            let fi = Double(i)
            let ang = fi * (.pi * 2.0 / 8.0) + phase * 0.75 + progress * 1.8
            let rad = CGFloat(34.0 + sin(fi * 2.1 + progress * 4.0) * 18.0 + progress * 14.0)
            let px = 100.0 + cos(CGFloat(ang)) * rad
            let py = 104.0 + sin(CGFloat(ang)) * rad * 0.80
            ctx.saveGState()
            ctx.translateBy(x: px, y: py)
            ctx.rotate(by: CGFloat(ang * 0.9 + fi))
            for k in 0..<4 {
                ctx.saveGState()
                ctx.rotate(by: CGFloat(k) * (.pi * 0.5))
                fillOval(ctx, cx: 2.5, cy: 0, rx: 2.2, ry: 1.3, color: petalCol)
                ctx.restoreGState()
            }
            fillOval(ctx, cx: 0, cy: 0, rx: 1.2, ry: 1.2, color: coreCol)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// 3 sharp filled tapered calligraphic vermilion-gold claw blades (zero blunt stroke caps!) for Tiger.
    private static func drawTaperedClawSlashes(
        _ ctx: CGContext,
        progress: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let p = CGFloat(max(0.0, min(1.0, progress)))
        let isShadow = (style == .shadowPlay)
        let outerCol = isShadow ? hex(0xF5B44A) : hex(0xC8462C)
        let innerCol = hex(0xFFF6D2)

        ctx.saveGState()
        ctx.setAlpha(alpha)
        for k in 0..<3 {
            let off = CGFloat(k - 1) * 14.0
            let shift = (p - 0.5) * 24.0
            let x0: CGFloat = 124 + off * 0.78 + shift
            let y0: CGFloat = 60 - off * 0.48 - shift * 0.25
            let x1: CGFloat = 176 + off * 0.58 + shift
            let y1: CGFloat = 132 - off * 0.36 - shift * 0.15

            let mx = (x0 + x1) * 0.5 + 14.0
            let my = (y0 + y1) * 0.5 - 10.0

            let blade = CGMutablePath()
            blade.move(to: CGPoint(x: x0, y: y0))
            blade.addQuadCurve(to: CGPoint(x: x1, y: y1), control: CGPoint(x: mx + 4.0, y: my - 2.5))
            blade.addQuadCurve(to: CGPoint(x: x0, y: y0), control: CGPoint(x: mx - 2.8, y: my + 2.2))
            blade.closeSubpath()

            ctx.addPath(blade)
            ctx.setFillColor(outerCol)
            ctx.fillPath()

            let core = CGMutablePath()
            core.move(to: CGPoint(x: x0 + (x1 - x0) * 0.12, y: y0 + (y1 - y0) * 0.12))
            core.addQuadCurve(to: CGPoint(x: x1 - (x1 - x0) * 0.12, y: y1 - (y1 - y0) * 0.12), control: CGPoint(x: mx + 1.5, y: my - 0.8))
            core.addQuadCurve(to: CGPoint(x: x0 + (x1 - x0) * 0.12, y: y0 + (y1 - y0) * 0.12), control: CGPoint(x: mx - 0.8, y: my + 0.8))
            core.closeSubpath()
            ctx.addPath(core)
            ctx.setFillColor(innerCol)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    /// Swirling mineral-cyan & antique-gold wind eddies for Tiger / general wind.
    private static func drawWindEddies(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        progress: Double,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let colA = (style == .shadowPlay) ? hex(0xFFE08C, 0.72) : hex(0x4E7F79, 0.55)
        let colB = hex(0xDFB154, 0.65)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for i in 0..<3 {
            let fi = CGFloat(i)
            let yOff = (fi - 1.0) * 26.0
            let drift = CGFloat(sin(phase * 2.0 + Double(i) * 1.4) * 10.0)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: cx - 64 + drift, y: cy + yOff + 8))
            p.addCurve(to: CGPoint(x: cx + 52 + drift, y: cy + yOff - 6), control1: CGPoint(x: cx - 22 + drift, y: cy + yOff - 14), control2: CGPoint(x: cx + 18 + drift, y: cy + yOff + 14))
            p.addCurve(to: CGPoint(x: cx + 38 + drift, y: cy + yOff - 16), control1: CGPoint(x: cx + 62 + drift, y: cy + yOff - 12), control2: CGPoint(x: cx + 50 + drift, y: cy + yOff - 22))
            ctx.addPath(p)
            ctx.setStrokeColor(i == 1 ? colB : colA)
            ctx.setLineWidth(i == 1 ? 1.8 : 1.4)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// Expanding ground seismic rings (踏地生雷) for Ox.
    private static func drawSeismicRings(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        progress: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let col = (style == .shadowPlay) ? hex(0xF5B84A) : hex(0xC6933E)
        ctx.saveGState()
        for k in 0..<2 {
            let t = CGFloat((progress + Double(k) * 0.45).truncatingRemainder(dividingBy: 1.0))
            let rx = 20.0 + t * 56.0
            let ry = 6.0 + t * 14.0
            ctx.setAlpha(alpha * (1.0 - t) * 0.88)
            ctx.setStrokeColor(col)
            ctx.setLineWidth(2.2 - t * 1.2)
            ctx.strokeEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
        }
        ctx.restoreGState()
    }

    /// Layered Xuan-paper / ochre dust puffs.
    private static func drawDustPuffs(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        spread: CGFloat,
        progress: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let c0 = (style == .shadowPlay) ? hex(0xE8A84C, 0.72) : hex(0xE5D8B8, 0.85)
        let c1 = (style == .shadowPlay) ? hex(0x9E4A24, 0.60) : hex(0xC7B48E, 0.72)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for i in 0..<5 {
            let fi = CGFloat(i)
            let side: CGFloat = (i % 2 == 0) ? -1.0 : 1.0
            let t = CGFloat((progress + Double(i) * 0.18).truncatingRemainder(dividingBy: 1.0))
            let px = cx + side * (10.0 + t * spread + fi * 3.0)
            let py = cy - t * 18.0 + sin(t * .pi) * -4.0
            let r = (4.5 + fi * 0.9) * (1.0 - t * 0.45)
            fillOval(ctx, cx: px, cy: py, rx: r * 1.2, ry: r * 0.85, color: (i % 2 == 0) ? c0 : c1)
        }
        ctx.restoreGState()
    }

    /// Forked antique-gold & celadon lightning arc (破云掣电) for Dragon.
    private static func drawForkedLightning(
        _ ctx: CGContext,
        start: CGPoint,
        end: CGPoint,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let jitter = CGFloat(sin(phase * 7.5) * 7.0)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let p1 = CGPoint(x: start.x + dx * 0.25 + jitter, y: start.y + dy * 0.25 - 11)
        let p2 = CGPoint(x: start.x + dx * 0.52 - jitter * 0.9, y: start.y + dy * 0.52 + 9)
        let p3 = CGPoint(x: start.x + dx * 0.78 + jitter * 0.7, y: start.y + dy * 0.78 - 8)
        let p = CGMutablePath()
        p.move(to: start)
        p.addLine(to: p1)
        p.addLine(to: p2)
        p.addLine(to: p3)
        p.addLine(to: end)
        p.move(to: p1)
        p.addLine(to: CGPoint(x: p1.x + 16, y: p1.y - 14))
        p.move(to: p2)
        p.addLine(to: CGPoint(x: p2.x - 14, y: p2.y + 15))

        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.addPath(p)
        ctx.setStrokeColor(hex(0xE8B448, 0.52))
        ctx.setLineWidth(2.8)
        ctx.strokePath()

        ctx.addPath(p)
        ctx.setStrokeColor(hex(0xFFFBE2, 0.96))
        ctx.setLineWidth(1.1)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Translucent celadon & ivory mist ribbons (青霭游丝) for Snake.
    private static func drawCeladonMistRibbons(
        _ ctx: CGContext,
        progress: Double,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let col1 = (style == .shadowPlay) ? hex(0xE8AE4E, 0.55) : hex(0x52887E, 0.48)
        let col2 = (style == .shadowPlay) ? hex(0xFFE699, 0.48) : hex(0xF2ECD4, 0.65)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for k in 0..<2 {
            let yBase: CGFloat = (k == 0) ? 104 : 134
            let shift = CGFloat(sin(phase * 1.6 + Double(k) * 1.8) * 10.0)
            let rib = CGMutablePath()
            rib.move(to: CGPoint(x: 24, y: yBase + shift))
            rib.addCurve(to: CGPoint(x: 176, y: yBase - shift * 0.6), control1: CGPoint(x: 72, y: yBase - 22 - shift), control2: CGPoint(x: 128, y: yBase + 22 + shift))
            rib.addCurve(to: CGPoint(x: 24, y: yBase + shift), control1: CGPoint(x: 128, y: yBase + 28 + shift), control2: CGPoint(x: 72, y: yBase - 14 - shift))
            rib.closeSubpath()
            ctx.addPath(rib)
            ctx.setFillColor(k == 0 ? col1 : col2)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    /// Drifting ink-jade bamboo leaves (翠竹清风) for Snake.
    private static func drawBambooLeaves(
        _ ctx: CGContext,
        progress: Double,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let leafCol = (style == .shadowPlay) ? hex(0xE8B454) : hex(0x3D6E64)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for i in 0..<6 {
            let fi = Double(i)
            let ang = fi * (.pi * 2.0 / 6.0) + phase * 0.7 + progress * 1.6
            let rad = CGFloat(38.0 + sin(fi * 1.9 + progress * 3.0) * 16.0)
            let px = 100.0 + cos(CGFloat(ang)) * rad
            let py = 108.0 + sin(CGFloat(ang)) * rad * 0.72
            ctx.saveGState()
            ctx.translateBy(x: px, y: py)
            ctx.rotate(by: CGFloat(ang + 0.5))
            let leaf = CGMutablePath()
            leaf.move(to: CGPoint(x: -9, y: 0))
            leaf.addQuadCurve(to: CGPoint(x: 9, y: 0), control: CGPoint(x: 0, y: -4.2))
            leaf.addQuadCurve(to: CGPoint(x: -9, y: 0), control: CGPoint(x: 0, y: 3.4))
            leaf.closeSubpath()
            ctx.addPath(leaf)
            ctx.setFillColor(leafCol)
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// Cinnabar & antique-gold flame ribbons (踏焰追风) for Horse.
    private static func drawFlameRibbons(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        progress: Double,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let cVerm = (style == .shadowPlay) ? hex(0xF5742C, 0.72) : hex(0xD44B2A, 0.68)
        let cGold = hex(0xF3BE50, 0.78)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for k in 0..<3 {
            let fk = CGFloat(k - 1)
            let wave = CGFloat(sin(phase * 3.2 + Double(k) * 1.5) * 8.0)
            let flame = CGMutablePath()
            flame.move(to: CGPoint(x: cx + 22, y: cy + fk * 18))
            flame.addCurve(to: CGPoint(x: cx - 54, y: cy + fk * 14 + wave), control1: CGPoint(x: cx - 8, y: cy + fk * 18 - 14), control2: CGPoint(x: cx - 32, y: cy + fk * 16 + 12))
            flame.addCurve(to: CGPoint(x: cx + 22, y: cy + fk * 18 + 6), control1: CGPoint(x: cx - 26, y: cy + fk * 16 + 18), control2: CGPoint(x: cx - 2, y: cy + fk * 18 + 2))
            flame.closeSubpath()
            ctx.addPath(flame)
            ctx.setFillColor(k == 1 ? cGold : cVerm)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    /// Rising golden-cinnabar ember sparks for Horse.
    private static func drawEmberSparks(
        _ ctx: CGContext,
        progress: Double,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for i in 0..<9 {
            let fi = Double(i)
            let t = CGFloat((progress + fi * 0.13 + phase * 0.12).truncatingRemainder(dividingBy: 1.0))
            let px = 132.0 - t * 92.0 + CGFloat(sin(fi * 2.4 + phase * 3.0) * 10.0)
            let py = 148.0 - t * 68.0 + CGFloat(cos(fi * 1.7) * 14.0)
            let r = (1.6 + CGFloat(i % 3) * 0.7) * (1.0 - t * 0.45)
            fillOval(ctx, cx: px, cy: py, rx: r * 1.4, ry: r, color: (i % 2 == 0) ? hex(0xFFE484) : hex(0xE0562C))
        }
        ctx.restoreGState()
    }

    /// Soft sage & ivory clover/blossom petals for Goat.
    private static func drawCloverPetals(
        _ ctx: CGContext,
        progress: Double,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let colA = (style == .shadowPlay) ? hex(0xF2C264) : hex(0x6E9B7E)
        let colB = hex(0xF6ECD2)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for i in 0..<6 {
            let fi = Double(i)
            let ang = fi * (.pi * 2.0 / 6.0) + phase * 0.65 + progress * 1.4
            let rad = CGFloat(38.0 + sin(fi * 2.2) * 14.0)
            let px = 100.0 + cos(CGFloat(ang)) * rad
            let py = 112.0 + sin(CGFloat(ang)) * rad * 0.75
            ctx.saveGState()
            ctx.translateBy(x: px, y: py)
            ctx.rotate(by: CGFloat(ang))
            fillOval(ctx, cx: -2.2, cy: -1.5, rx: 2.6, ry: 2.0, color: (i % 2 == 0) ? colA : colB)
            fillOval(ctx, cx: 2.2, cy: -1.5, rx: 2.6, ry: 2.0, color: (i % 2 == 0) ? colA : colB)
            fillOval(ctx, cx: 0, cy: 2.0, rx: 2.4, ry: 2.0, color: (i % 2 == 0) ? colA : colB)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// Warm dawn sunburst rays (破晓金芒) for Rooster.
    private static func drawDawnSunburst(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        radius: CGFloat,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        let c0 = hex(0xFFE799, 0.42)
        let c1 = hex(0xE88D38, 0.0)
        if let grad = CGGradient(colorsSpace: colorSpace, colors: [c0, c1] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawRadialGradient(grad, startCenter: CGPoint(x: cx, y: cy), startRadius: 6, endCenter: CGPoint(x: cx, y: cy), endRadius: radius * 1.15, options: [])
        }
        let rayCount = 10
        for i in 0..<rayCount {
            let ang = CGFloat(i) * (.pi * 2.0 / CGFloat(rayCount)) + CGFloat(phase * 0.25)
            let r0 = radius * 0.48
            let r1 = radius * (i % 2 == 0 ? 1.08 : 0.86)
            let ray = CGMutablePath()
            ray.move(to: CGPoint(x: cx + cos(ang - 0.06) * r0, y: cy + sin(ang - 0.06) * r0))
            ray.addLine(to: CGPoint(x: cx + cos(ang) * r1, y: cy + sin(ang) * r1))
            ray.addLine(to: CGPoint(x: cx + cos(ang + 0.06) * r0, y: cy + sin(ang + 0.06) * r0))
            ray.closeSubpath()
            ctx.addPath(ray)
            ctx.setFillColor(i % 2 == 0 ? hex(0xF3BE50, 0.55) : hex(0xD85A32, 0.38))
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    /// Drifting vermilion-gold phoenix feathers (丹羽拂晓) for Rooster.
    private static func drawPhoenixFeathers(
        _ ctx: CGContext,
        progress: Double,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for i in 0..<5 {
            let fi = Double(i)
            let ang = fi * (.pi * 2.0 / 5.0) + phase * 0.8 + progress * 1.5
            let rad = CGFloat(42.0 + sin(fi * 2.0) * 14.0)
            let px = 100.0 + cos(CGFloat(ang)) * rad
            let py = 106.0 + sin(CGFloat(ang)) * rad * 0.72
            ctx.saveGState()
            ctx.translateBy(x: px, y: py)
            ctx.rotate(by: CGFloat(ang + 0.7))
            let f = CGMutablePath()
            f.move(to: CGPoint(x: -10, y: 0))
            f.addQuadCurve(to: CGPoint(x: 10, y: -1), control: CGPoint(x: 0, y: -5.0))
            f.addQuadCurve(to: CGPoint(x: -10, y: 0), control: CGPoint(x: 0, y: 4.0))
            f.closeSubpath()
            ctx.addPath(f)
            ctx.setFillColor((i % 2 == 0) ? hex(0xD44B2A) : hex(0xE8B044))
            ctx.fillPath()
            fillOval(ctx, cx: 4.5, cy: -0.4, rx: 2.0, ry: 1.3, color: hex(0xFFF6CC))
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// Glowing vermilion-gold paw prints trailing behind Dog.
    private static func drawLanternPawTrail(
        _ ctx: CGContext,
        progress: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let col = (style == .shadowPlay) ? hex(0xFFE088) : hex(0xDF9E3C)
        ctx.saveGState()
        for i in 0..<4 {
            let fi = CGFloat(i)
            let px = 42.0 + fi * 24.0
            let py = 152.0 - CGFloat(i % 2) * 10.0
            let fade = alpha * (0.35 + 0.18 * fi)
            ctx.setAlpha(fade)
            fillOval(ctx, cx: px, cy: py, rx: 3.6, ry: 2.8, color: col)
            for t in -1...1 {
                fillOval(ctx, cx: px + CGFloat(t) * 2.8, cy: py - 3.6 + abs(CGFloat(t)) * 0.8, rx: 1.3, ry: 1.5, color: col)
            }
        }
        ctx.restoreGState()
    }

    /// Miniature auspicious Yuanbao gold ingots & square-hole coins (福运元宝) for Pig.
    private static func drawGoldIngots(
        _ ctx: CGContext,
        progress: Double,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for i in 0..<6 {
            let fi = Double(i)
            let ang = fi * (.pi * 2.0 / 6.0) + phase * 0.9 + progress * 1.8
            let rad = CGFloat(40.0 + sin(fi * 2.1) * 14.0)
            let px = 100.0 + cos(CGFloat(ang)) * rad
            let py = 112.0 + sin(CGFloat(ang)) * rad * 0.72
            ctx.saveGState()
            ctx.translateBy(x: px, y: py)
            ctx.rotate(by: CGFloat(sin(phase * 2.0 + fi) * 0.35))
            if i % 2 == 0 {
                let boat = CGMutablePath()
                boat.move(to: CGPoint(x: -7, y: -1))
                boat.addQuadCurve(to: CGPoint(x: 7, y: -1), control: CGPoint(x: 0, y: 2.5))
                boat.addQuadCurve(to: CGPoint(x: 4.5, y: 4.5), control: CGPoint(x: 6.5, y: 3.5))
                boat.addLine(to: CGPoint(x: -4.5, y: 4.5))
                boat.addQuadCurve(to: CGPoint(x: -7, y: -1), control: CGPoint(x: -6.5, y: 3.5))
                boat.closeSubpath()
                ctx.addPath(boat)
                ctx.setFillColor(hex(0xE8B442))
                ctx.fillPath()
                fillOval(ctx, cx: 0, cy: -1.5, rx: 3.4, ry: 2.4, color: hex(0xFFE78C))
            } else {
                fillOval(ctx, cx: 0, cy: 0, rx: 4.8, ry: 4.8, color: hex(0xE0A83C))
                ctx.setFillColor(hex(0x6D461C))
                ctx.fill(CGRect(x: -1.6, y: -1.6, width: 3.2, height: 3.2))
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// Rotating auspicious double-ring cloud seal halo (祥云金轮).
    private static func drawCloudSealHalo(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        radius: CGFloat,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle,
        warmAccent: Bool
    ) {
        let isShadow = (style == .shadowPlay)
        let ringCol = (isShadow || warmAccent) ? hex(0xE5AD44) : hex(0x4E827A)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.translateBy(x: cx, y: cy)
        ctx.rotate(by: CGFloat(phase * 0.35))

        ctx.setStrokeColor(ringCol.copy(alpha: 0.65) ?? ringCol)
        ctx.setLineWidth(1.4)
        ctx.strokeEllipse(in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))

        ctx.setLineDash(phase: 0, lengths: [6.0, 5.0])
        ctx.setStrokeColor(hex(0xFFF3C4, 0.72))
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: CGRect(x: -radius * 0.86, y: -radius * 0.86, width: radius * 1.72, height: radius * 1.72))
        ctx.restoreGState()
    }

    /// Four-point antique-gold starlight sparkles (星辉金屑).
    private static func drawAuspiciousSparkles(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        radius: CGFloat,
        count: Int,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        ctx.saveGState()
        for i in 0..<count {
            let fi = Double(i)
            let ang = fi * (.pi * 2.0 / Double(max(1, count))) + phase * 0.55
            let twinkle = CGFloat(0.45 + 0.55 * abs(sin(phase * 2.4 + fi * 1.3)))
            let r = radius * CGFloat(0.62 + 0.38 * sin(fi * 2.1 + phase * 0.8))
            let sx = cx + cos(CGFloat(ang)) * r
            let sy = cy + sin(CGFloat(ang)) * r * 0.78
            let sz: CGFloat = (3.5 + CGFloat(i % 3) * 1.4) * twinkle

            ctx.saveGState()
            ctx.setAlpha(alpha * twinkle)
            ctx.translateBy(x: sx, y: sy)
            let star = CGMutablePath()
            star.move(to: CGPoint(x: 0, y: -sz))
            star.addQuadCurve(to: CGPoint(x: sz, y: 0), control: CGPoint(x: sz * 0.22, y: -sz * 0.22))
            star.addQuadCurve(to: CGPoint(x: 0, y: sz), control: CGPoint(x: sz * 0.22, y: sz * 0.22))
            star.addQuadCurve(to: CGPoint(x: -sz, y: 0), control: CGPoint(x: -sz * 0.22, y: sz * 0.22))
            star.addQuadCurve(to: CGPoint(x: 0, y: -sz), control: CGPoint(x: -sz * 0.22, y: -sz * 0.22))
            star.closeSubpath()
            ctx.addPath(star)
            ctx.setFillColor((i % 2 == 0) ? hex(0xFFF6C8) : hex(0xE8B448))
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// Tapered calligraphic motion wisps trailing to the left during screen-crossing dashes.
    private static func drawSpeedWisps(
        _ ctx: CGContext,
        cx: CGFloat,
        cy: CGFloat,
        count: Int,
        phase: Double,
        alpha: CGFloat,
        style: PetVisualStyle
    ) {
        let col = (style == .shadowPlay) ? hex(0xFFE28C, 0.78) : hex(0xF6EBD0, 0.85)
        let accent = hex(0xDFB154, 0.65)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for i in 0..<count {
            let fi = CGFloat(i)
            let prog = CGFloat((phase * 1.4 + Double(i) * 0.37).truncatingRemainder(dividingBy: 1.0))
            let y = cy + (fi - CGFloat(count - 1) * 0.5) * 14.0
            let xStart = cx + 22.0 - prog * 36.0
            let len: CGFloat = 24.0 + CGFloat(i % 2) * 14.0

            let wisp = CGMutablePath()
            wisp.move(to: CGPoint(x: xStart, y: y - 1.4))
            wisp.addQuadCurve(to: CGPoint(x: xStart - len, y: y), control: CGPoint(x: xStart - len * 0.5, y: y - 1.2))
            wisp.addQuadCurve(to: CGPoint(x: xStart, y: y + 1.4), control: CGPoint(x: xStart - len * 0.5, y: y + 1.2))
            wisp.closeSubpath()
            ctx.addPath(wisp)
            ctx.setFillColor((i % 2 == 0) ? col : accent)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    // MARK: - Live Music Reactivity VFX (3-Band Gongbi Soundwaves, Mood Auras & Calligraphic Notes)

    static func drawAudioMusicBackVFX(
        _ ctx: CGContext,
        style: PetVisualStyle,
        mood: AudioMusicMood,
        phase: Double,
        level: Double,
        bass: Double,
        mid: Double,
        treble: Double,
        melodyLift: Double,
        pulse: Double,
        beatCount: UInt64
    ) {
        let energy = min(1.0, max(pulse, level * 0.78))
        guard energy > 0.05 || level > 0.06 else { return }

        let isShadow = (style == .shadowPlay)
        let cx: CGFloat = 100.0
        let cy: CGFloat = 114.0

        ctx.saveGState()

        // 1. Mood-specific gongbi atmospheric backdrop
        switch mood {
        case .intense:
            let haloR = CGFloat(56.0 + bass * 22.0 + pulse * 14.0)
            let c0 = hex(isShadow ? 0xFF8C3A : 0xD84C2C, CGFloat(0.24 + energy * 0.22))
            let c1 = hex(0xF3BE50, CGFloat(0.08 + pulse * 0.12))
            let c2 = hex(0xD84C2C, 0.0)
            if let grad = CGGradient(colorsSpace: colorSpace, colors: [c0, c1, c2] as CFArray, locations: [0.0, 0.58, 1.0]) {
                ctx.drawRadialGradient(grad, startCenter: CGPoint(x: cx, y: cy), startRadius: 6, endCenter: CGPoint(x: cx, y: cy), endRadius: haloR, options: [])
            }
            if pulse > 0.42 {
                drawForkedLightning(ctx, start: CGPoint(x: 42, y: 54), end: CGPoint(x: 158, y: 132), phase: phase * 1.6, alpha: CGFloat(pulse * 0.48), style: style)
            }
        case .ethereal:
            let haloR = CGFloat(52.0 + melodyLift * 14.0)
            let c0 = hex(isShadow ? 0xFFE595 : 0xF8E8B8, CGFloat(0.26 + melodyLift * 0.18))
            let c1 = hex(0x52887E, CGFloat(0.08 + mid * 0.10))
            let c2 = hex(0xF8E8B8, 0.0)
            if let grad = CGGradient(colorsSpace: colorSpace, colors: [c0, c1, c2] as CFArray, locations: [0.0, 0.65, 1.0]) {
                ctx.drawRadialGradient(grad, startCenter: CGPoint(x: cx, y: cy - 6), startRadius: 4, endCenter: CGPoint(x: cx, y: cy - 6), endRadius: haloR * 1.15, options: [])
            }
            drawCloudSealHalo(ctx, cx: cx, cy: cy - 6, radius: haloR, phase: phase * 0.6, alpha: CGFloat(0.42 + melodyLift * 0.34), style: style, warmAccent: isShadow)
        case .bright:
            drawDawnSunburst(ctx, cx: cx, cy: cy - 8, radius: CGFloat(48.0 + treble * 18.0 + pulse * 8.0), phase: phase * 0.9, alpha: CGFloat(0.32 + melodyLift * 0.32), style: style)
        case .groove:
            drawCloudSealHalo(ctx, cx: cx, cy: cy, radius: CGFloat(48.0 + bass * 12.0 + pulse * 8.0), phase: phase * 0.95, alpha: CGFloat(0.28 + energy * 0.28), style: style, warmAccent: beatCount % 2 == 1)
        case .calm:
            break
        }

        // 2. Three-band concentric ink-gold soundwave rings (Bass / Mid / Treble)
        let bassCycle = (phase * 0.52).truncatingRemainder(dividingBy: 1.0)
        let bassR = CGFloat(30.0 + bassCycle * (56.0 + bass * 18.0))
        let bassAlpha = CGFloat((1.0 - bassCycle) * (0.20 + max(bass, pulse) * 0.44))
        let bassColor: CGColor = (mood == .intense)
            ? hex(isShadow ? 0xFF9242 : 0xCC4B2E, bassAlpha)
            : hex(isShadow ? 0xF0B84C : 0xD4A246, bassAlpha)
        ctx.setStrokeColor(bassColor)
        ctx.setLineWidth(CGFloat(1.4 + pulse * 1.6))
        ctx.strokeEllipse(in: CGRect(x: cx - bassR, y: cy + 8 - bassR * 0.56, width: bassR * 2, height: bassR * 1.12))

        if mid > 0.14 || level > 0.18 {
            let midCycle = (phase * 0.52 + 0.36).truncatingRemainder(dividingBy: 1.0)
            let midR = CGFloat(24.0 + midCycle * (46.0 + mid * 16.0))
            let midAlpha = CGFloat((1.0 - midCycle) * (0.16 + mid * 0.38))
            let midColor = isShadow ? hex(0xFFE595, midAlpha) : hex(0x467E76, midAlpha)
            ctx.setStrokeColor(midColor)
            ctx.setLineWidth(1.3)
            ctx.strokeEllipse(in: CGRect(x: cx - midR, y: cy + 6 - midR * 0.56, width: midR * 2, height: midR * 1.12))
        }

        if treble > 0.18 || melodyLift > 0.28 {
            let trebR = CGFloat(34.0 + treble * 20.0 + sin(phase * 2.4) * 3.0)
            let trebAlpha = CGFloat(0.18 + max(treble, melodyLift) * 0.32)
            ctx.setLineDash(phase: CGFloat(phase * 10.0), lengths: [4.0, 5.0])
            ctx.setStrokeColor(hex(0xFFF3C4, trebAlpha))
            ctx.setLineWidth(1.0)
            ctx.strokeEllipse(in: CGRect(x: cx - trebR, y: cy - 4 - trebR * 0.62, width: trebR * 2, height: trebR * 1.24))
            ctx.setLineDash(phase: 0, lengths: [])
        }

        ctx.restoreGState()
    }

    static func drawAudioMusicFrontVFX(
        _ ctx: CGContext,
        style: PetVisualStyle,
        mood: AudioMusicMood,
        phase: Double,
        level: Double,
        bass: Double,
        treble: Double,
        melodyLift: Double,
        pulse: Double,
        beatCount: UInt64
    ) {
        let energy = min(1.0, max(pulse, level * 0.78))
        guard energy > 0.08 || melodyLift > 0.14 else { return }

        let isShadow = (style == .shadowPlay)
        ctx.saveGState()

        // 1. Calligraphic ink-gold floating music notes rising with melodyLift
        let noteCount = (mood == .intense || mood == .bright) ? 3 : 2
        for i in 0..<noteCount {
            let fi = Double(i)
            let cycle = (phase * (0.28 + melodyLift * 0.14) + fi * (1.0 / Double(noteCount))).truncatingRemainder(dividingBy: 1.0)
            let env = CGFloat(sin(cycle * .pi))
            guard env > 0.05 else { continue }

            let side: CGFloat = (i % 2 == 0) ? 1.0 : -1.0
            let baseOffsetX: CGFloat = side * (46.0 + CGFloat(i) * 8.0)
            let swayX = CGFloat(sin(cycle * .pi * 2.0 + fi * 1.7) * 9.0)
            let nx = 100.0 + baseOffsetX + swayX
            let ny = CGFloat(132.0 - cycle * (76.0 + melodyLift * 22.0))
            let noteScale = CGFloat(0.76 + energy * 0.28 + (i == 0 ? 0.08 : 0.0))
            let alpha = env * CGFloat(0.55 + energy * 0.42)

            let noteColor: CGColor
            switch mood {
            case .intense:
                noteColor = (i % 2 == 0) ? hex(isShadow ? 0xFFE58F : 0xCC4428, alpha) : hex(0xE8B044, alpha)
            case .ethereal:
                noteColor = (i % 2 == 0) ? hex(0xFFF3BE, alpha) : hex(isShadow ? 0xF5B84A : 0x4E887E, alpha)
            case .bright:
                noteColor = (i % 2 == 0) ? hex(0xE8AD3C, alpha) : hex(isShadow ? 0xFF9C54 : 0xD45232, alpha)
            case .groove:
                noteColor = ((beatCount + UInt64(i)) % 2 == 0) ? hex(0xDFAA44, alpha) : hex(isShadow ? 0xFF8A4A : 0x3D6E66, alpha)
            case .calm:
                noteColor = hex(isShadow ? 0xFFE294 : 0x4E827A, alpha * 0.85)
            }

            drawCalligraphicMusicNote(
                ctx,
                at: CGPoint(x: nx, y: ny),
                scale: noteScale,
                beamed: (i % 2 == 1),
                tilt: CGFloat(sin(phase * 1.8 + fi) * 0.14),
                color: noteColor,
                highlight: hex(0xFFFBE6, alpha * 0.85)
            )
        }

        // 2. Mood-specific gongbi foreground accents
        switch mood {
        case .intense:
            drawEmberSparks(ctx, progress: (phase * 0.45).truncatingRemainder(dividingBy: 1.0), phase: phase * 1.3, alpha: CGFloat(0.45 + max(bass, pulse) * 0.50), style: style)
        case .ethereal:
            drawAuspiciousSparkles(ctx, cx: 100, cy: 102, radius: 58, count: 6, phase: phase * 0.85, alpha: CGFloat(0.48 + melodyLift * 0.46), style: style)
        case .bright:
            drawOsmanthusPetals(ctx, progress: (phase * 0.32).truncatingRemainder(dividingBy: 1.0), phase: phase, alpha: CGFloat(0.42 + treble * 0.48), style: style)
        case .groove:
            drawAuspiciousSparkles(ctx, cx: 100, cy: 108, radius: 54, count: 4, phase: phase * 1.15, alpha: CGFloat(0.35 + pulse * 0.48), style: style)
        case .calm:
            drawCloverPetals(ctx, progress: (phase * 0.22).truncatingRemainder(dividingBy: 1.0), phase: phase * 0.7, alpha: CGFloat(0.32 + level * 0.32), style: style)
        }

        ctx.restoreGState()
    }

    private static func drawCalligraphicMusicNote(
        _ ctx: CGContext,
        at origin: CGPoint,
        scale: CGFloat,
        beamed: Bool,
        tilt: CGFloat,
        color: CGColor,
        highlight: CGColor
    ) {
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.rotate(by: tilt)
        ctx.scaleBy(x: scale, y: scale)

        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if beamed {
            // Double beamed eighth note (♫)
            fillOval(ctx, cx: -5.2, cy: 4.4, rx: 3.1, ry: 2.3, color: color, tilt: -0.35)
            fillOval(ctx, cx: 4.8, cy: 2.6, rx: 3.1, ry: 2.3, color: color, tilt: -0.35)
            let stem = CGMutablePath()
            stem.move(to: CGPoint(x: -2.6, y: 3.8))
            stem.addLine(to: CGPoint(x: -2.6, y: -7.5))
            stem.addLine(to: CGPoint(x: 7.4, y: -9.5))
            stem.addLine(to: CGPoint(x: 7.4, y: 2.0))
            ctx.addPath(stem)
            ctx.setLineWidth(1.65)
            ctx.strokePath()

            let beam = CGMutablePath()
            beam.move(to: CGPoint(x: -2.6, y: -7.5))
            beam.addLine(to: CGPoint(x: 7.4, y: -9.5))
            beam.addLine(to: CGPoint(x: 7.4, y: -6.8))
            beam.addLine(to: CGPoint(x: -2.6, y: -4.8))
            beam.closeSubpath()
            ctx.addPath(beam)
            ctx.setFillColor(color)
            ctx.fillPath()
            fillOval(ctx, cx: -6.0, cy: 3.8, rx: 0.9, ry: 0.65, color: highlight, tilt: -0.35)
        } else {
            // Single eighth note with curved brush flag (♪)
            fillOval(ctx, cx: -1.8, cy: 4.5, rx: 3.4, ry: 2.5, color: color, tilt: -0.35)
            let stem = CGMutablePath()
            stem.move(to: CGPoint(x: 1.0, y: 3.8))
            stem.addLine(to: CGPoint(x: 1.0, y: -8.8))
            stem.addCurve(to: CGPoint(x: 7.2, y: -2.2), control1: CGPoint(x: 4.6, y: -8.0), control2: CGPoint(x: 8.2, y: -5.4))
            ctx.addPath(stem)
            ctx.setLineWidth(1.85)
            ctx.strokePath()
            fillOval(ctx, cx: -2.6, cy: 3.9, rx: 1.0, ry: 0.7, color: highlight, tilt: -0.35)
        }

        ctx.restoreGState()
    }
}
