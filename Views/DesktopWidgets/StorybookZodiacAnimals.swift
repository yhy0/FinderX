import AppKit
import CoreGraphics
import Foundation

// MARK: - Storybook 12-Zodiac Gongbi Mineral-Pigment Animals (Aligned with 青玉辰龙 Craft)

extension StorybookPetRenderer {

    struct ZodiacPalette {
        let primary: CGColor
        let light: CGColor
        let shade: CGColor
        let belly: CGColor
        let accent: CGColor
        let gold: CGColor
        let ink: CGColor
        let blush: CGColor
    }

    static func resolveZodiacExpression(
        mode: DragonExpressionMode,
        state: PixelPetState,
        motion: PetMotionState,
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
        case .signatureE: return .divine
        case .signatureD: return .majestic
        case .signatureC: return .playful
        case .signatureB: return .cute
        case .signatureA: return .majestic
        case .roaming, .idle: return .cute
        }
    }

    static func zodiacPalette(for theme: PixelPetTheme, style: PetVisualStyle) -> ZodiacPalette {
        let isShadow = (style == .shadowPlay)
        let isInk = (style == .inkStorybook)
        if isShadow {
            return ZodiacPalette(
                primary: hex(0x9A4224),
                light:   hex(0xE69A3C),
                shade:   hex(0x521E24),
                belly:   hex(0xFFE599),
                accent:  hex(0xE85426),
                gold:    hex(0xFFE28A),
                ink:     hex(0x281218),
                blush:   hex(0xFF7B48, 0.50)
            )
        }
        switch theme {
        case .zodiacRat:
            return ZodiacPalette(
                primary: isInk ? hex(0x6C7A7E) : hex(0x5E6C72),
                light:   isInk ? hex(0x99A5A8) : hex(0x88969B),
                shade:   hex(0x3B474D),
                belly:   hex(0xF6F0DF),
                accent:  hex(0xC8462C),
                gold:    hex(0xD8A74A),
                ink:     hex(0x1E2A2E),
                blush:   hex(0xDFA092, 0.56)
            )
        case .zodiacOx:
            return ZodiacPalette(
                primary: isInk ? hex(0x46726D) : hex(0x365E5A),
                light:   isInk ? hex(0x6D9991) : hex(0x5A867E),
                shade:   hex(0x223E3E),
                belly:   hex(0xEDE4CC),
                accent:  hex(0xC8462C),
                gold:    hex(0xD8A74A),
                ink:     hex(0x1A2C2E),
                blush:   hex(0xD98B7C, 0.45)
            )
        case .zodiacTiger:
            return ZodiacPalette(
                primary: isInk ? hex(0xD99242) : hex(0xD08434),
                light:   isInk ? hex(0xEBB86E) : hex(0xE8AC56),
                shade:   hex(0x995620),
                belly:   hex(0xF8F2DF),
                accent:  hex(0xC8462C),
                gold:    hex(0xE2B252),
                ink:     hex(0x232426),
                blush:   hex(0xE2816D, 0.48)
            )
        case .zodiacRabbit:
            return ZodiacPalette(
                primary: hex(0xEDE4CE),
                light:   hex(0xFAF5E6),
                shade:   hex(0xC7B99B),
                belly:   hex(0xFFFDF5),
                accent:  hex(0xC8462C),
                gold:    hex(0xD4A248),
                ink:     hex(0x283432),
                blush:   hex(0xE2988B, 0.54)
            )
        case .zodiacSnake:
            return ZodiacPalette(
                primary: isInk ? hex(0x4A8B7A) : hex(0x3B7A6B),
                light:   isInk ? hex(0x7AB6A3) : hex(0x64A390),
                shade:   hex(0x244E46),
                belly:   hex(0xF6EFD8),
                accent:  hex(0xD4523A),
                gold:    hex(0xDFAD4D),
                ink:     hex(0x1B302E),
                blush:   hex(0xE48A7C, 0.48)
            )
        case .zodiacHorse:
            return ZodiacPalette(
                primary: hex(0xECE5D4),
                light:   hex(0xFAF6E8),
                shade:   hex(0xC4BBA6),
                belly:   hex(0x315A6A), // Mineral azurite-indigo mane & saddle
                accent:  hex(0xC8462C),
                gold:    hex(0xD8A74A),
                ink:     hex(0x1E2E36),
                blush:   hex(0xDF9688, 0.45)
            )
        case .zodiacGoat:
            return ZodiacPalette(
                primary: hex(0xEFE8D4),
                light:   hex(0xFAF6E8),
                shade:   hex(0xC9BFA4),
                belly:   hex(0x3F726C), // Celadon scarf & clover leaf
                accent:  hex(0xB8824C), // Warm ochre horns
                gold:    hex(0xD8A74A),
                ink:     hex(0x2A3230),
                blush:   hex(0xE49B8E, 0.52)
            )
        case .zodiacMonkey:
            return ZodiacPalette(
                primary: isInk ? hex(0xC66B3B) : hex(0xB85C2E),
                light:   isInk ? hex(0xDF925E) : hex(0xD47F49),
                shade:   hex(0x7D391C),
                belly:   hex(0xF6E5C6),
                accent:  hex(0xC83E26),
                gold:    hex(0xE4B34C),
                ink:     hex(0x2A1D18),
                blush:   hex(0xE47664, 0.52)
            )
        case .zodiacRooster:
            return ZodiacPalette(
                primary: isInk ? hex(0xE8C882) : hex(0xDFB86B),
                light:   hex(0xF8EED2),
                shade:   hex(0xB3833E),
                belly:   hex(0x2E5D66), // Mineral teal tail plume
                accent:  hex(0xCC3E26), // Cinnabar comb & wattle
                gold:    hex(0xE5B44D),
                ink:     hex(0x26282A),
                blush:   hex(0xE57A6B, 0.46)
            )
        case .zodiacDog:
            return ZodiacPalette(
                primary: isInk ? hex(0xD28E48) : hex(0xC6803A),
                light:   isInk ? hex(0xE5B06C) : hex(0xDDA35B),
                shade:   hex(0x8D5322),
                belly:   hex(0xFAF3E0),
                accent:  hex(0xC8442A),
                gold:    hex(0xDFAD4D),
                ink:     hex(0x26221E),
                blush:   hex(0xE48878, 0.50)
            )
        case .zodiacPig:
            return ZodiacPalette(
                primary: isInk ? hex(0xE2B8A6) : hex(0xDBA692),
                light:   hex(0xF6E5D8),
                shade:   hex(0xAE7362),
                belly:   hex(0xFAF3E3),
                accent:  hex(0xC6422C),
                gold:    hex(0xDDA94B),
                ink:     hex(0x2E2220),
                blush:   hex(0xDF7A68, 0.48)
            )
        case .zodiacDragon:
            return ZodiacPalette(
                primary: hex(0x3B6B66),
                light:   hex(0x63948B),
                shade:   hex(0x244A4D),
                belly:   hex(0xF6EED8),
                accent:  hex(0xCC4B2E),
                gold:    hex(0xDFAD4D),
                ink:     hex(0x1C3135),
                blush:   hex(0xE87668, 0.50)
            )
        }
    }

    /// Unified visual footprint calibration so all 11 non-dragon zodiacs share Chen Long's balanced presence & ground anchor (100, 164).
    private static func zodiacNormalization(for theme: PixelPetTheme) -> (cx: CGFloat, groundY: CGFloat, scale: CGFloat) {
        switch theme {
        case .zodiacRat:     return (92.0, 162.0, 1.24)
        case .zodiacOx:      return (98.0, 164.0, 1.12)
        case .zodiacTiger:   return (92.0, 164.0, 1.12)
        case .zodiacRabbit:  return (94.0, 164.0, 0.94)
        case .zodiacSnake:   return (94.0, 156.0, 1.15)
        case .zodiacHorse:   return (94.0, 165.0, 1.10)
        case .zodiacGoat:    return (98.0, 164.0, 1.24)
        case .zodiacMonkey:  return (94.0, 164.0, 1.06)
        case .zodiacRooster: return (88.0, 164.0, 1.14)
        case .zodiacDog:     return (96.0, 165.0, 1.14)
        case .zodiacPig:     return (96.0, 164.0, 1.24)
        case .zodiacDragon:  return (100.0, 164.0, 1.00)
        }
    }

    // MARK: - Unified Entry Point for All 11 Non-Dragon Zodiacs

    static func drawStorybookZodiac(
        ctx: CGContext,
        theme: PixelPetTheme,
        style: PetVisualStyle,
        state: PixelPetState,
        phase: Double,
        motion: PetMotionState,
        expressionMode: DragonExpressionMode,
        audioActive: Bool,
        audioMood: AudioMusicMood = .calm
    ) {
        let pal = zodiacPalette(for: theme, style: style)
        let expr = resolveZodiacExpression(mode: expressionMode, state: state, motion: motion, audioActive: audioActive, audioMood: audioMood)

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
        var crossingProgress: Double?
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
        case .crossingScreen(let p): crossingProgress = p
        case .peeking(_, let look): peekLook = look
        default: break
        }

        if let st = stageProgress {
            drawZodiacTransitionBackVFX(ctx, theme: theme, isEntrance: st.isEntrance, progress: st.p, phase: phase, style: style)
            let p = max(0.0, min(1.0, st.p))
            let vis = st.isEntrance ? pow(p, 0.65) : pow(1.0 - p, 0.78)
            ctx.saveGState()
            switch theme {
            case .zodiacRat:
                // Pop up out of / dive down into burrow clipped cleanly at ground y = 164
                ctx.clip(to: CGRect(x: 0, y: 0, width: 200, height: 164))
                let emerge = st.isEntrance ? CGFloat((1.0 - pow(p, 0.65)) * 78.0) : CGFloat(pow(p, 1.25) * 82.0)
                ctx.setAlpha(CGFloat(max(0.0, min(1.0, vis * 1.25))))
                ctx.translateBy(x: 0, y: emerge)
            case .zodiacSnake:
                // Sinuous vertical rise out of celadon mist clipped at y = 168
                ctx.clip(to: CGRect(x: 0, y: 0, width: 200, height: 168))
                let rise = st.isEntrance ? CGFloat((1.0 - pow(p, 0.7)) * 68.0) : CGFloat(pow(p, 1.2) * 72.0)
                ctx.setAlpha(CGFloat(max(0.0, min(1.0, vis))))
                ctx.translateBy(x: CGFloat(sin(p * .pi * 2.0) * 6.0), y: rise)
            case .zodiacMonkey:
                // Gliding smoothly atop Somersault Cloud (筋斗云)
                let offsetX = st.isEntrance ? CGFloat((1.0 - p) * -28.0) : CGFloat(p * 30.0)
                let liftY = CGFloat(-18.0 - sin(p * .pi) * 10.0)
                ctx.setAlpha(CGFloat(max(0.0, min(1.0, vis))))
                ctx.translateBy(x: 100 + offsetX, y: 112 + liftY)
                let sc = CGFloat(0.76 + 0.24 * vis)
                ctx.scaleBy(x: sc, y: sc)
                ctx.translateBy(x: -100, y: -112)
            case .zodiacOx:
                // Grounded heavy drop with subtle landing squash
                let dropY = st.isEntrance ? CGFloat((1.0 - p) * -22.0) : CGFloat(-p * 18.0)
                let squash = st.isEntrance && p > 0.72 ? CGFloat(sin((p - 0.72) / 0.28 * .pi) * 0.08) : 0.0
                ctx.setAlpha(CGFloat(max(0.0, min(1.0, vis))))
                ctx.translateBy(x: 100, y: 164 + dropY)
                ctx.scaleBy(x: CGFloat(0.74 + 0.26 * vis) + squash, y: CGFloat(0.74 + 0.26 * vis) - squash)
                ctx.translateBy(x: -100, y: -164)
            default:
                let liftY = st.isEntrance ? CGFloat((1.0 - p) * -24.0) : CGFloat(-p * 26.0)
                ctx.setAlpha(CGFloat(max(0.0, min(1.0, vis))))
                ctx.translateBy(x: 100, y: 112 + liftY)
                let sc = CGFloat(0.70 + 0.30 * vis)
                ctx.scaleBy(x: sc, y: sc)
                ctx.translateBy(x: -100, y: -112)
            }
        }

        var hideAnimalBody = false
        if let cp = crossingProgress {
            drawZodiacCrossingBackVFX(ctx, theme: theme, progress: cp, phase: phase, style: style)
            let p = max(0.0, min(1.0, cp))
            ctx.saveGState()
            switch theme {
            case .zodiacRat:
                // Authentic burrowing traversal: dive into exit burrow -> underground tunnel -> burst out of arrival burrow
                ctx.clip(to: CGRect(x: 0, y: 0, width: 200, height: 164))
                if p < 0.44 {
                    let u = p / 0.44
                    ctx.translateBy(x: 100, y: 144 + CGFloat(pow(u, 1.35) * 76.0))
                    ctx.rotate(by: CGFloat(0.32 * u))
                    ctx.translateBy(x: -100, y: -144)
                } else if p <= 0.56 {
                    hideAnimalBody = true
                } else {
                    let u = (p - 0.56) / 0.44
                    ctx.translateBy(x: 100, y: 144 + CGFloat(pow(1.0 - u, 1.35) * 76.0))
                    ctx.rotate(by: CGFloat(-0.26 * (1.0 - u)))
                    ctx.translateBy(x: -100, y: -144)
                }
            case .zodiacMonkey:
                // Riding Somersault Cloud (筋斗云)
                let lift = CGFloat(-18.0 - sin(p * .pi) * 10.0)
                ctx.translateBy(x: 100, y: 112 + lift)
                ctx.rotate(by: 0.08)
                ctx.translateBy(x: -100, y: -112)
            case .zodiacRabbit:
                // Parabolic Moon-Gate Leap (月桂飞跃)
                let arc = CGFloat(-sin(p * .pi) * 32.0)
                let pitch = CGFloat(-0.18 + p * 0.34)
                ctx.translateBy(x: 100, y: 118 + arc)
                ctx.rotate(by: pitch)
                ctx.translateBy(x: -100, y: -118)
            case .zodiacTiger:
                // Fierce Wind-Slash Pounce (啸风纵跃)
                let arc = CGFloat(-sin(p * .pi) * 24.0)
                let lean = CGFloat(-0.10 + p * 0.20)
                ctx.translateBy(x: 100, y: 122 + arc)
                ctx.rotate(by: lean)
                ctx.translateBy(x: -100, y: -122)
            case .zodiacOx:
                // Ground-shaking Charge (踏地奔袭)
                let bounce = CGFloat(abs(sin(p * .pi * 4.0)) * -5.0)
                ctx.translateBy(x: 100, y: 142 + bounce)
                ctx.rotate(by: 0.08)
                ctx.translateBy(x: -100, y: -142)
            case .zodiacSnake:
                // Undulating Celadon Mist-Glide (御风游雾)
                let slither = CGFloat(-10.0 + sin(p * .pi * 3.0) * 7.0)
                ctx.translateBy(x: 0, y: slither)
            case .zodiacHorse:
                // Flame-Cloud Gallop (踏火凌云)
                let arc = CGFloat(-sin(p * .pi) * 26.0)
                ctx.translateBy(x: 100, y: 120 + arc)
                ctx.rotate(by: -0.10)
                ctx.translateBy(x: -100, y: -120)
            case .zodiacGoat:
                // Buoyant Cloud-Float (乘云漫步)
                // The liquid-ink ram has taller horns than the older silhouette.
                // Preserve the crossing float while keeping the crown within the
                // real render viewport rather than silently clipping it.
                let floatY = CGFloat(style == .inkStorybook
                                     ? -5.0 - sin(p * .pi) * 5.0
                                     : -14.0 - sin(p * .pi) * 8.0)
                ctx.translateBy(x: 0, y: floatY)
            case .zodiacRooster:
                // Dawn Soaring Wing-Glide (金鸡振翅)
                let soar = CGFloat(-20.0 - sin(p * .pi) * 10.0)
                ctx.translateBy(x: 100, y: 112 + soar)
                ctx.rotate(by: -0.08)
                ctx.translateBy(x: -100, y: -112)
            case .zodiacDog:
                // Bounding Double-Hop Sprint (瑞犬腾跃)
                let hop = CGFloat(-abs(sin(p * .pi * 2.0)) * 20.0)
                ctx.translateBy(x: 100, y: 132 + hop)
                ctx.rotate(by: 0.06)
                ctx.translateBy(x: -100, y: -132)
            case .zodiacPig:
                // Joyful Lucky Tumbling Roll (福猪滚滚)
                let arc = CGFloat(-sin(p * .pi) * 16.0)
                ctx.translateBy(x: 100, y: 124 + arc)
                ctx.rotate(by: CGFloat(p * .pi * 2.0))
                ctx.translateBy(x: -100, y: -124)
            case .zodiacDragon:
                break
            }
        }

        if let swing = liftedSwing {
            ctx.saveGState()
            ctx.translateBy(x: 100, y: 34)
            ctx.rotate(by: CGFloat(swing * 0.42))
            ctx.translateBy(x: -100, y: -34)
        }

        let isStarLeap = (motion.posture == .signatureD) && !sleeping && liftedSwing == nil && crossingProgress == nil
        let isStarMansion = (motion.posture == .signatureE) && !sleeping && liftedSwing == nil
        let isCelestial = isStarLeap || isStarMansion

        if isStarMansion {
            drawZodiacMansionConstellation(ctx, theme: theme, phase: phase, pal: pal)
            drawStarMansionAura(ctx, cx: 100, cy: 106, radius: 68, phase: phase, pal: pal)
        }
        if expr == .divine && !sleeping {
            drawDivineHalo(ctx, cx: 104, cy: 84, radius: 48, phase: phase, pal: pal)
        }

        let hopLift: CGFloat
        if crossingProgress != nil {
            hopLift = 0.0
        } else if isStarLeap {
            hopLift = CGFloat(13.0 + sin(phase * 1.5) * 5.5)
        } else if isStarMansion {
            hopLift = CGFloat(5.0 + sin(phase * 1.2) * 2.5)
        } else if walking {
            hopLift = CGFloat(abs(sin(phase * 2.2)) * 7.0)
        } else if happy {
            hopLift = CGFloat(abs(sin(phase * 2.6)) * 6.0)
        } else {
            hopLift = 0.0
        }

        if liftedSwing == nil && stageProgress == nil && crossingProgress == nil {
            if style == .inkStorybook {
                drawInkSpiritGround(ctx, theme: theme, phase: phase, celestial: isCelestial)
            } else {
                drawXuanCloud(ctx, cx: 100, cy: 168, scale: isCelestial ? 0.86 : 0.72, style: style, alpha: isCelestial ? 0.94 : 0.80)
            }
            if isStarLeap {
                drawCelestialCloudTrail(ctx, phase: phase, style: style, pal: pal)
            }
        }

        ctx.saveGState()
        ctx.translateBy(x: 0, y: -hopLift)

        // Apply unified per-species scale & ground-anchor normalization
        let norm = zodiacNormalization(for: theme)
        ctx.saveGState()
        ctx.translateBy(x: 100.0, y: 164.0)
        ctx.scaleBy(x: norm.scale, y: norm.scale)
        ctx.translateBy(x: -norm.cx, y: -norm.groundY)

        let args = ZodiacRenderArgs(
            style: style,
            pal: pal,
            phase: phase,
            posture: motion.posture,
            expression: expr,
            sleeping: sleeping,
            walking: walking || crossingProgress != nil,
            happy: happy,
            typing: typing,
            rightPaw: rightPaw,
            overheated: overheated,
            scanning: scanning,
            cleaning: cleaning,
            lifted: liftedSwing != nil,
            liftedSwing: liftedSwing ?? 0.0,
            peekLook: peekLook,
            audioActive: audioActive,
            suppressGroundClouds: crossingProgress != nil || liftedSwing != nil || stageProgress != nil
        )

        if !hideAnimalBody {
            switch theme {
            case .zodiacRat:     if style == .inkStorybook { drawInkRat(ctx, args) } else { drawZodiacRat(ctx, args) }
            case .zodiacOx:      if style == .inkStorybook { drawInkOx(ctx, args) } else { drawZodiacOx(ctx, args) }
            case .zodiacTiger:   if style == .inkStorybook { drawInkTiger(ctx, args) } else { drawZodiacTiger(ctx, args) }
            case .zodiacRabbit:  if style == .inkStorybook { drawInkRabbit(ctx, args) } else { drawZodiacRabbitUpgraded(ctx, args) }
            case .zodiacSnake:   if style == .inkStorybook { drawInkSnake(ctx, args) } else { drawZodiacSnake(ctx, args) }
            case .zodiacHorse:   if style == .inkStorybook { drawInkHorse(ctx, args) } else { drawZodiacHorse(ctx, args) }
            case .zodiacGoat:    if style == .inkStorybook { drawInkGoat(ctx, args) } else { drawZodiacGoat(ctx, args) }
            case .zodiacMonkey:  if style == .inkStorybook { drawInkMonkey(ctx, args) } else { drawZodiacMonkey(ctx, args) }
            case .zodiacRooster: if style == .inkStorybook { drawInkRooster(ctx, args) } else { drawZodiacRooster(ctx, args) }
            case .zodiacDog:     if style == .inkStorybook { drawInkDog(ctx, args) } else { drawZodiacDog(ctx, args) }
            case .zodiacPig:     if style == .inkStorybook { drawInkPig(ctx, args) } else { drawZodiacPig(ctx, args) }
            case .zodiacDragon:  break
            }
        }

        ctx.restoreGState()
        ctx.restoreGState()

        if typing || happy || audioActive || scanning {
            let bx = 158 + CGFloat(sin(phase * 1.9) * 9.0)
            let by = 52 + CGFloat(cos(phase * 2.1) * 7.0)
            drawVermilionButterfly(ctx, x: bx, y: by, scale: overheated ? 0.88 : 0.70, phase: phase, style: style)
        }
        if cleaning {
            drawAuspiciousCleaningVFX(ctx, theme: theme, phase: phase, style: style)
        }
        if sleeping {
            drawSleepWisps(ctx, x: 148, y: 66, phase: phase, style: style)
        }

        if liftedSwing != nil { ctx.restoreGState() }
        if let cp = crossingProgress {
            ctx.restoreGState()
            drawZodiacCrossingFrontVFX(ctx, theme: theme, progress: cp, phase: phase, style: style)
        }
        if let st = stageProgress {
            ctx.restoreGState()
            drawZodiacTransitionFrontVFX(ctx, theme: theme, isEntrance: st.isEntrance, progress: st.p, phase: phase, style: style)
        }
    }

    struct ZodiacRenderArgs {
        let style: PetVisualStyle
        let pal: ZodiacPalette
        let phase: Double
        let posture: PetActionPosture
        let expression: DragonExpression
        let sleeping: Bool
        let walking: Bool
        let happy: Bool
        let typing: Bool
        let rightPaw: Bool
        let overheated: Bool
        let scanning: Bool
        let cleaning: Bool
        let lifted: Bool
        let liftedSwing: Double
        let peekLook: PetPeekDirection?
        let audioActive: Bool
        let suppressGroundClouds: Bool

        var blink: Bool {
            !happy && !sleeping && !typing && !cleaning && (sin(phase * 0.45) > 0.96)
        }
    }

    // MARK: - Shared Gongbi Primitives & Celestial VFX

    static func drawDivineHalo(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, radius: CGFloat, phase: Double, pal: ZodiacPalette) {
        ctx.saveGState()
        let pulse = CGFloat(0.96 + 0.04 * sin(phase * 1.1))
        ctx.translateBy(x: cx, y: cy)
        ctx.scaleBy(x: pulse, y: pulse)
        fillOval(ctx, cx: 0, cy: 0, rx: radius, ry: radius, color: pal.gold.copy(alpha: 0.13) ?? pal.gold)
        ctx.setStrokeColor(pal.gold.copy(alpha: 0.56) ?? pal.gold)
        ctx.setLineWidth(1.6)
        ctx.strokeEllipse(in: CGRect(x: -radius * 0.88, y: -radius * 0.88, width: radius * 1.76, height: radius * 1.76))
        ctx.setStrokeColor(hex(0xFFF6D6, 0.45))
        ctx.setLineWidth(0.8)
        ctx.strokeEllipse(in: CGRect(x: -radius * 0.78, y: -radius * 0.78, width: radius * 1.56, height: radius * 1.56))
        ctx.restoreGState()
    }

    static func drawStarMansionAura(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, radius: CGFloat, phase: Double, pal: ZodiacPalette) {
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.rotate(by: CGFloat(phase * 0.18))
        ctx.setStrokeColor(pal.gold.copy(alpha: 0.36) ?? pal.gold)
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [3.5, 4.5])
        ctx.strokeEllipse(in: CGRect(x: -radius, y: -radius * 0.86, width: radius * 2, height: radius * 1.72))
        ctx.setLineDash(phase: 0, lengths: [])
        for k in 0..<5 {
            let a = CGFloat(k) * (.pi * 2.0 / 5.0)
            let sx = cos(a) * radius
            let sy = sin(a) * radius * 0.86
            fillOval(ctx, cx: sx, cy: sy, rx: 2.2, ry: 2.2, color: pal.gold.copy(alpha: 0.85) ?? pal.gold)
        }
        ctx.restoreGState()
    }

    /// 28-Mansion Starlight Pillar + Ground Star Array + Species Constellation Asterism (`signatureE`)
    static func drawZodiacMansionConstellation(_ ctx: CGContext, theme: PixelPetTheme, phase: Double, pal: ZodiacPalette) {
        ctx.saveGState()
        // Vertical starlight beam descending from constellation overhead
        let beam = CGMutablePath()
        beam.move(to: CGPoint(x: 82, y: 10))
        beam.addLine(to: CGPoint(x: 118, y: 10))
        beam.addLine(to: CGPoint(x: 138, y: 168))
        beam.addLine(to: CGPoint(x: 62, y: 168))
        beam.closeSubpath()
        if let grad = CGGradient(colorsSpace: colorSpace, colors: [pal.gold.copy(alpha: 0.24) ?? pal.gold, pal.gold.copy(alpha: 0.02) ?? pal.gold] as CFArray, locations: [0.0, 1.0]) {
            ctx.saveGState()
            ctx.addPath(beam)
            ctx.clip()
            ctx.drawLinearGradient(grad, start: CGPoint(x: 100, y: 10), end: CGPoint(x: 100, y: 168), options: [])
            ctx.restoreGState()
        }

        // Ground star-array ring
        let pulse = CGFloat(0.95 + 0.05 * sin(phase * 1.8))
        ctx.setStrokeColor(pal.gold.copy(alpha: 0.58) ?? pal.gold)
        ctx.setLineWidth(1.2)
        ctx.strokeEllipse(in: CGRect(x: 100 - 54 * pulse, y: 158, width: 108 * pulse, height: 18))

        // Distinct 28-Mansion star coordinates (in upper 0...200 band: x: 56..144, y: 8..44)
        let stars: [CGPoint]
        let edges: [(Int, Int)]
        switch theme {
        case .zodiacRat: // 虚宿 4星
            stars = [CGPoint(x: 100, y: 12), CGPoint(x: 100, y: 36), CGPoint(x: 78, y: 24), CGPoint(x: 122, y: 22)]
            edges = [(0, 1), (0, 2), (1, 3)]
        case .zodiacOx: // 牛宿 6星
            stars = [CGPoint(x: 100, y: 24), CGPoint(x: 84, y: 14), CGPoint(x: 116, y: 14), CGPoint(x: 74, y: 36), CGPoint(x: 126, y: 36), CGPoint(x: 100, y: 40)]
            edges = [(0, 1), (0, 2), (1, 2), (0, 3), (0, 4), (0, 5)]
        case .zodiacTiger: // 尾宿 7星
            stars = [CGPoint(x: 68, y: 36), CGPoint(x: 80, y: 24), CGPoint(x: 94, y: 14), CGPoint(x: 110, y: 14), CGPoint(x: 124, y: 22), CGPoint(x: 128, y: 34), CGPoint(x: 116, y: 42)]
            edges = [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6)]
        case .zodiacRabbit: // 房宿 4星
            stars = [CGPoint(x: 74, y: 16), CGPoint(x: 92, y: 26), CGPoint(x: 108, y: 28), CGPoint(x: 126, y: 18)]
            edges = [(0, 1), (1, 2), (2, 3)]
        case .zodiacSnake: // 翼宿 6星
            stars = [CGPoint(x: 100, y: 14), CGPoint(x: 82, y: 24), CGPoint(x: 68, y: 38), CGPoint(x: 118, y: 24), CGPoint(x: 132, y: 38), CGPoint(x: 100, y: 36)]
            edges = [(0, 1), (1, 2), (0, 3), (3, 4), (0, 5), (1, 5), (3, 5)]
        case .zodiacHorse: // 星宿 6星
            stars = [CGPoint(x: 94, y: 24), CGPoint(x: 78, y: 32), CGPoint(x: 72, y: 18), CGPoint(x: 88, y: 12), CGPoint(x: 112, y: 16), CGPoint(x: 128, y: 28)]
            edges = [(0, 1), (1, 2), (2, 3), (3, 0), (0, 4), (4, 5)]
        case .zodiacGoat: // 鬼宿 4星菱形
            stars = [CGPoint(x: 100, y: 10), CGPoint(x: 120, y: 24), CGPoint(x: 100, y: 38), CGPoint(x: 80, y: 24)]
            edges = [(0, 1), (1, 2), (2, 3), (3, 0)]
        case .zodiacMonkey: // 觜宿 3星
            stars = [CGPoint(x: 100, y: 12), CGPoint(x: 82, y: 34), CGPoint(x: 118, y: 34)]
            edges = [(0, 1), (1, 2), (2, 0)]
        case .zodiacRooster: // 昴宿 7星
            stars = [CGPoint(x: 98, y: 24), CGPoint(x: 74, y: 32), CGPoint(x: 86, y: 28), CGPoint(x: 110, y: 34), CGPoint(x: 126, y: 28), CGPoint(x: 120, y: 14), CGPoint(x: 104, y: 12)]
            edges = [(1, 2), (2, 0), (0, 3), (3, 4), (4, 5), (5, 6), (6, 0)]
        case .zodiacDog: // 娄宿 3星
            stars = [CGPoint(x: 102, y: 28), CGPoint(x: 76, y: 16), CGPoint(x: 128, y: 14)]
            edges = [(1, 0), (0, 2)]
        case .zodiacPig: // 室宿 4星+1
            stars = [CGPoint(x: 82, y: 34), CGPoint(x: 112, y: 34), CGPoint(x: 112, y: 14), CGPoint(x: 82, y: 14), CGPoint(x: 130, y: 24)]
            edges = [(0, 1), (1, 2), (2, 3), (3, 0), (1, 4)]
        case .zodiacDragon:
            stars = []; edges = []
        }

        ctx.setStrokeColor(pal.gold.copy(alpha: 0.78) ?? pal.gold)
        ctx.setLineWidth(1.25)
        ctx.beginPath()
        for (a, b) in edges where stars.indices.contains(a) && stars.indices.contains(b) {
            ctx.move(to: stars[a])
            ctx.addLine(to: stars[b])
        }
        ctx.strokePath()
        drawSparkleStars(ctx, points: stars, phase: phase, color: pal.gold)
        ctx.restoreGState()
    }

    static func drawCelestialCloudTrail(_ ctx: CGContext, phase: Double, style: PetVisualStyle, pal: ZodiacPalette) {
        ctx.saveGState()
        let drift = CGFloat(sin(phase * 1.4) * 5.0)
        drawXuanCloud(ctx, cx: 48 - drift, cy: 146, scale: 0.42, style: style, alpha: 0.78)
        drawXuanCloud(ctx, cx: 152 + drift, cy: 142, scale: 0.38, style: style, alpha: 0.72)
        drawSparkleStars(ctx, points: [CGPoint(x: 42, y: 66), CGPoint(x: 158, y: 58)], phase: phase, color: pal.gold)
        ctx.restoreGState()
    }

    static func drawSparkleStars(_ ctx: CGContext, points: [CGPoint], phase: Double, color: CGColor) {
        for (i, pt) in points.enumerated() {
            let twinkle = CGFloat(0.70 + 0.30 * sin(phase * 3.0 + Double(i) * 1.3))
            let r: CGFloat = (i == 0 ? 4.2 : 3.0) * twinkle
            fillOval(ctx, cx: pt.x, cy: pt.y, rx: r * 1.3, ry: r * 1.3, color: color.copy(alpha: 0.25) ?? color)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: pt.x, y: pt.y - r))
            p.addQuadCurve(to: CGPoint(x: pt.x + r, y: pt.y), control: CGPoint(x: pt.x + r * 0.22, y: pt.y - r * 0.22))
            p.addQuadCurve(to: CGPoint(x: pt.x, y: pt.y + r), control: CGPoint(x: pt.x + r * 0.22, y: pt.y + r * 0.22))
            p.addQuadCurve(to: CGPoint(x: pt.x - r, y: pt.y), control: CGPoint(x: pt.x - r * 0.22, y: pt.y + r * 0.22))
            p.addQuadCurve(to: CGPoint(x: pt.x, y: pt.y - r), control: CGPoint(x: pt.x - r * 0.22, y: pt.y - r * 0.22))
            p.closeSubpath()
            ctx.addPath(p)
            ctx.setFillColor(hex(0xFFFDF0))
            ctx.fillPath()
        }
    }

    static func drawSoundWaves(_ ctx: CGContext, origin: CGPoint, phase: Double, color: CGColor) {
        ctx.saveGState()
        for k in 0..<3 {
            let prog = CGFloat((phase * 1.2 + Double(k) * 0.33).truncatingRemainder(dividingBy: 1.0))
            let r = 8.0 + prog * 18.0
            ctx.setStrokeColor(color.copy(alpha: (1.0 - prog) * 0.85) ?? color)
            ctx.setLineWidth(1.6)
            ctx.beginPath()
            ctx.addArc(center: origin, radius: r, startAngle: -0.55, endAngle: 0.55, clockwise: false)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    static func drawEyeCornerScroll(_ ctx: CGContext, x: CGFloat, y: CGFloat, scale: CGFloat = 1.0, pal: ZodiacPalette) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.scaleBy(x: scale, y: scale)
        let s = CGMutablePath()
        s.move(to: .zero)
        s.addCurve(to: CGPoint(x: -9, y: -3), control1: CGPoint(x: -4, y: 1.5), control2: CGPoint(x: -9, y: 0))
        s.addQuadCurve(to: CGPoint(x: -6, y: -6), control: CGPoint(x: -9, y: -6))
        ctx.addPath(s)
        ctx.setStrokeColor(pal.gold)
        ctx.setLineWidth(1.3)
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func drawForeheadDivineSeal(_ ctx: CGContext, x: CGFloat, y: CGFloat, scale: CGFloat, pal: ZodiacPalette) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.scaleBy(x: scale, y: scale)
        let flame = CGMutablePath()
        flame.move(to: CGPoint(x: 0, y: 4.5))
        flame.addQuadCurve(to: CGPoint(x: 0, y: -5.5), control: CGPoint(x: -4.2, y: -0.5))
        flame.addQuadCurve(to: CGPoint(x: 0, y: 4.5), control: CGPoint(x: 4.2, y: -0.5))
        flame.closeSubpath()
        ctx.addPath(flame)
        ctx.setFillColor(pal.accent)
        ctx.fillPath()
        fillOval(ctx, cx: 0, cy: 0.5, rx: 1.4, ry: 2.0, color: hex(0xFFF6D6))
        ctx.restoreGState()
    }

    static func drawCloudScrollEmblem(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, scale: CGFloat, pal: ZodiacPalette, alpha: CGFloat = 0.72) {
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.scaleBy(x: scale, y: scale)
        let sp = CGMutablePath()
        sp.move(to: CGPoint(x: -11, y: 4))
        sp.addCurve(to: CGPoint(x: 4, y: -5), control1: CGPoint(x: -8, y: -6), control2: CGPoint(x: 0, y: -8))
        sp.addCurve(to: CGPoint(x: 0, y: 6), control1: CGPoint(x: 10, y: -1), control2: CGPoint(x: 6, y: 8))
        sp.addCurve(to: CGPoint(x: 2, y: 0), control1: CGPoint(x: -4, y: 4), control2: CGPoint(x: -1, y: -1))
        ctx.addPath(sp)
        ctx.setStrokeColor(pal.gold.copy(alpha: alpha) ?? pal.gold)
        ctx.setLineWidth(1.5)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Universal 5-Mood Gongbi Eye (威严 / 愤怒 / 神性 / 顽皮 / 可爱) facing RIGHT (+X)
    static func drawGongbiAnimalEye(
        _ ctx: CGContext,
        x: CGFloat,
        y: CGFloat,
        scale: CGFloat,
        args: ZodiacRenderArgs,
        irisColor: CGColor? = nil
    ) {
        let pal = args.pal
        let iris = irisColor ?? pal.shade
        let gazeX: CGFloat = (args.peekLook == .left) ? -1.4 : ((args.peekLook == .right) ? 1.6 : CGFloat(sin(args.phase * 0.75) * 0.8))
        let gazeY: CGFloat = (args.peekLook == .up) ? -1.2 : ((args.peekLook == .down) ? 1.2 : 0.0)

        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.scaleBy(x: scale, y: scale)

        if args.sleeping || args.blink {
            let arc = CGMutablePath()
            arc.move(to: CGPoint(x: -6.5, y: 0.5))
            arc.addQuadCurve(to: CGPoint(x: 6.5, y: -0.5), control: CGPoint(x: 0, y: 4.5))
            ctx.addPath(arc)
            ctx.setStrokeColor(pal.ink)
            ctx.setLineWidth(2.0)
            ctx.strokePath()
            ctx.restoreGState()
            return
        }

        let brow = CGMutablePath()
        switch args.expression {
        case .majestic:
            brow.move(to: CGPoint(x: -8.5, y: -7.5)); brow.addQuadCurve(to: CGPoint(x: 7.5, y: -6.2), control: CGPoint(x: 0, y: -10.5))
        case .fierce:
            brow.move(to: CGPoint(x: -9.0, y: -10.0)); brow.addQuadCurve(to: CGPoint(x: 8.5, y: -3.2), control: CGPoint(x: 0, y: -6.2))
        case .divine:
            brow.move(to: CGPoint(x: -8.5, y: -9.0)); brow.addQuadCurve(to: CGPoint(x: 8.0, y: -8.2), control: CGPoint(x: 0, y: -12.0))
        case .playful:
            brow.move(to: CGPoint(x: -8.0, y: -9.8)); brow.addQuadCurve(to: CGPoint(x: 7.5, y: -7.2), control: CGPoint(x: -1, y: -13.0))
        case .cute:
            brow.move(to: CGPoint(x: -6.0, y: -8.5)); brow.addQuadCurve(to: CGPoint(x: 5.5, y: -8.2), control: CGPoint(x: 0, y: -11.0))
        }
        ctx.addPath(brow)
        ctx.setStrokeColor(args.expression == .fierce ? pal.accent : pal.gold)
        ctx.setLineWidth(args.expression == .fierce ? 2.1 : 1.5)
        ctx.strokePath()

        switch args.expression {
        case .majestic:
            let scl = CGMutablePath()
            scl.move(to: CGPoint(x: -7.5, y: -1.0))
            scl.addQuadCurve(to: CGPoint(x: 8.0, y: -3.8), control: CGPoint(x: 1.0, y: -8.2))
            scl.addQuadCurve(to: CGPoint(x: 6.5, y: 2.2), control: CGPoint(x: 8.2, y: -0.5))
            scl.addCurve(to: CGPoint(x: -7.5, y: -1.0), control1: CGPoint(x: 3.5, y: 6.2), control2: CGPoint(x: -4.5, y: 5.2))
            ctx.addPath(scl); ctx.setFillColor(hex(0xFFFDF2)); ctx.fillPath()
            ctx.saveGState(); ctx.addPath(scl); ctx.clip()
            fillOval(ctx, cx: 0.8 + gazeX, cy: 0.2 + gazeY, rx: 4.8, ry: 4.8, color: iris)
            fillOval(ctx, cx: 1.2 + gazeX, cy: 0.0 + gazeY, rx: 2.9, ry: 3.0, color: pal.ink)
            fillOval(ctx, cx: 2.6 + gazeX, cy: -1.6 + gazeY, rx: 1.3, ry: 1.3, color: hex(0xFFFFEE))
            ctx.setFillColor(pal.shade.copy(alpha: 0.78) ?? pal.shade)
            ctx.fill(CGRect(x: -9, y: -10, width: 19, height: 6.8))
            ctx.restoreGState()
            ctx.addPath(scl); ctx.setStrokeColor(pal.ink); ctx.setLineWidth(1.2); ctx.strokePath()

        case .fierce:
            let scl = CGMutablePath()
            scl.move(to: CGPoint(x: -8.0, y: -4.2))
            scl.addLine(to: CGPoint(x: 8.2, y: -0.5))
            scl.addQuadCurve(to: CGPoint(x: 6.0, y: 3.5), control: CGPoint(x: 7.5, y: 2.0))
            scl.addCurve(to: CGPoint(x: -8.0, y: -4.2), control1: CGPoint(x: 1.5, y: 6.5), control2: CGPoint(x: -5.5, y: 3.0))
            ctx.addPath(scl); ctx.setFillColor(hex(0xFFFBE6)); ctx.fillPath()
            ctx.saveGState(); ctx.addPath(scl); ctx.clip()
            fillOval(ctx, cx: 0.8 + gazeX * 0.6, cy: 0.4 + gazeY * 0.5, rx: 4.8, ry: 4.8, color: pal.accent)
            fillOval(ctx, cx: 0.8 + gazeX * 0.6, cy: 0.4 + gazeY * 0.5, rx: 3.2, ry: 3.2, color: pal.gold)
            fillOval(ctx, cx: 1.0 + gazeX * 0.6, cy: 0.4 + gazeY * 0.5, rx: 1.2, ry: 3.8, color: pal.ink)
            fillOval(ctx, cx: 2.4 + gazeX * 0.6, cy: -1.0 + gazeY * 0.5, rx: 1.0, ry: 1.0, color: hex(0xFFFFF0))
            ctx.restoreGState()
            ctx.addPath(scl); ctx.setStrokeColor(pal.ink); ctx.setLineWidth(1.5); ctx.strokePath()

        case .divine:
            let scl = CGMutablePath()
            scl.move(to: CGPoint(x: -7.5, y: -0.5))
            scl.addQuadCurve(to: CGPoint(x: 7.8, y: -2.0), control: CGPoint(x: 0.5, y: -6.2))
            scl.addQuadCurve(to: CGPoint(x: 6.0, y: 2.5), control: CGPoint(x: 7.5, y: 0.5))
            scl.addCurve(to: CGPoint(x: -7.5, y: -0.5), control1: CGPoint(x: 3.0, y: 5.5), control2: CGPoint(x: -4.5, y: 4.5))
            ctx.addPath(scl); ctx.setFillColor(hex(0xFFFDF2)); ctx.fillPath()
            ctx.saveGState(); ctx.addPath(scl); ctx.clip()
            fillOval(ctx, cx: 0.5, cy: 1.2, rx: 4.6, ry: 4.6, color: pal.gold)
            fillOval(ctx, cx: 0.5, cy: 1.2, rx: 2.6, ry: 2.6, color: hex(0xFFF8D8))
            ctx.setFillColor(pal.primary)
            ctx.fill(CGRect(x: -9, y: -9, width: 19, height: 8.2))
            ctx.restoreGState()
            let lash = CGMutablePath()
            lash.move(to: CGPoint(x: -7.5, y: -0.5)); lash.addQuadCurve(to: CGPoint(x: 7.8, y: -1.2), control: CGPoint(x: 0.5, y: 1.0))
            ctx.addPath(lash); ctx.setStrokeColor(pal.gold); ctx.setLineWidth(1.5); ctx.strokePath()

        case .playful:
            let scl = CGMutablePath()
            scl.move(to: CGPoint(x: -7.2, y: 0.5))
            scl.addQuadCurve(to: CGPoint(x: 7.5, y: -3.5), control: CGPoint(x: 0.5, y: -8.5))
            scl.addQuadCurve(to: CGPoint(x: 6.2, y: 1.8), control: CGPoint(x: 7.8, y: -0.5))
            scl.addQuadCurve(to: CGPoint(x: -7.2, y: 0.5), control: CGPoint(x: 0.0, y: -1.2))
            ctx.addPath(scl); ctx.setFillColor(hex(0xFFFDF2)); ctx.fillPath()
            ctx.saveGState(); ctx.addPath(scl); ctx.clip()
            fillOval(ctx, cx: 1.6 + gazeX, cy: -1.5 + gazeY, rx: 4.4, ry: 4.4, color: iris)
            fillOval(ctx, cx: 2.0 + gazeX, cy: -1.7 + gazeY, rx: 2.7, ry: 2.7, color: pal.ink)
            fillOval(ctx, cx: 3.4 + gazeX, cy: -3.0 + gazeY, rx: 1.4, ry: 1.4, color: hex(0xFFFFEE))
            ctx.restoreGState()
            ctx.addPath(scl); ctx.setStrokeColor(pal.ink); ctx.setLineWidth(1.2); ctx.strokePath()

        case .cute:
            let scl = CGMutablePath()
            scl.addEllipse(in: CGRect(x: -6.8, y: -6.6, width: 13.6, height: 13.4))
            ctx.addPath(scl); ctx.setFillColor(hex(0xFFFDF2)); ctx.fillPath()
            ctx.saveGState(); ctx.addPath(scl); ctx.clip()
            fillOval(ctx, cx: 0.6 + gazeX * 0.7, cy: 0.2 + gazeY * 0.7, rx: 5.4, ry: 5.6, color: iris)
            fillOval(ctx, cx: 0.8 + gazeX * 0.7, cy: 0.0 + gazeY * 0.7, rx: 3.8, ry: 4.0, color: pal.ink)
            fillOval(ctx, cx: 2.5 + gazeX * 0.7, cy: -2.0 + gazeY * 0.7, rx: 2.1, ry: 2.1, color: hex(0xFFFFF4))
            fillOval(ctx, cx: -1.6 + gazeX * 0.7, cy: 2.2 + gazeY * 0.7, rx: 1.0, ry: 1.0, color: hex(0xFFF6CB))
            ctx.restoreGState()
            ctx.addPath(scl); ctx.setStrokeColor(pal.ink); ctx.setLineWidth(1.15); ctx.strokePath()
        }

        if args.expression == .cute || args.expression == .playful {
            fillOval(ctx, cx: -5.5, cy: 7.5, rx: 4.8, ry: 2.4, color: pal.blush)
        }
        ctx.restoreGState()
    }

    static func drawQuadrupedLimb(
        _ ctx: CGContext,
        hip: CGPoint,
        knee: CGPoint,
        foot: CGPoint,
        rHip: CGFloat,
        rKnee: CGFloat,
        rFoot: CGFloat,
        colors: [CGColor],
        hoofColor: CGColor? = nil,
        style: PetVisualStyle,
        ink: CGColor,
        shadowDepth: CGFloat = 0.6
    ) {
        let a1 = atan2(knee.y - hip.y, knee.x - hip.x)
        let a2 = atan2(foot.y - knee.y, foot.x - knee.x)
        let n1x = -sin(a1), n1y = cos(a1)
        let n2x = -sin(a2), n2y = cos(a2)
        let nmx = (n1x + n2x) * 0.55, nmy = (n1y + n2y) * 0.55

        let p = CGMutablePath()
        p.move(to: CGPoint(x: hip.x + n1x * rHip, y: hip.y + n1y * rHip))
        p.addQuadCurve(to: CGPoint(x: foot.x + n2x * rFoot, y: foot.y + n2y * rFoot), control: CGPoint(x: knee.x + nmx * rKnee, y: knee.y + nmy * rKnee))
        p.addLine(to: CGPoint(x: foot.x - n2x * rFoot, y: foot.y - n2y * rFoot))
        p.addQuadCurve(to: CGPoint(x: hip.x - n1x * rHip, y: hip.y - n1y * rHip), control: CGPoint(x: knee.x - nmx * rKnee, y: knee.y - nmy * rKnee))
        p.closeSubpath()

        paintCut(ctx, path: p, style: style, colors: colors, start: hip, end: foot, strokeColor: ink.copy(alpha: 0.48), strokeWidth: 0.95, shadowDepth: shadowDepth)

        if let hc = hoofColor {
            let hoof = CGMutablePath()
            hoof.addRoundedRect(in: CGRect(x: foot.x - rFoot * 1.15, y: foot.y - rFoot * 0.7, width: rFoot * 2.5, height: rFoot * 1.8), cornerWidth: 2.0, cornerHeight: 2.0)
            paintCut(ctx, path: hoof, style: style, colors: [hc, ink], start: CGPoint(x: foot.x, y: foot.y - 2), end: CGPoint(x: foot.x, y: foot.y + 4), strokeColor: ink.copy(alpha: 0.6), strokeWidth: 0.8, shadowDepth: 0.3)
        }
    }

    // Shared small props
    private static func drawCheeseProp(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, style: PetVisualStyle, pal: ZodiacPalette) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: cx - 10, y: cy + 5))
        p.addLine(to: CGPoint(x: cx + 10, y: cy + 3))
        p.addLine(to: CGPoint(x: cx + 2, y: cy - 8))
        p.closeSubpath()
        paintCut(ctx, path: p, style: style, colors: [hex(0xFCEAA8), pal.gold, hex(0xC28B2C)], start: CGPoint(x: cx, y: cy - 8), end: CGPoint(x: cx, y: cy + 5), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.8, shadowDepth: 0.35)
        fillOval(ctx, cx: cx - 1, cy: cy + 1, rx: 1.8, ry: 1.5, color: hex(0xA67428, 0.7))
        fillOval(ctx, cx: cx + 4, cy: cy - 1, rx: 1.4, ry: 1.2, color: hex(0xA67428, 0.7))
    }

    private static func drawGrassTuft(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, color: CGColor) {
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(1.8)
        for dx in [-6.0, 0.0, 6.0] as [CGFloat] {
            let g = CGMutablePath()
            g.move(to: CGPoint(x: cx + dx * 0.4, y: cy))
            g.addQuadCurve(to: CGPoint(x: cx + dx * 1.4, y: cy - 10), control: CGPoint(x: cx + dx * 0.6, y: cy - 6))
            ctx.addPath(g)
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    // =========================================================================
    // 1. 子鼠 · 虚日灵鼠 (Pine-Teal Brocade Vest + Gold Coin + 6 Postures)
    // =========================================================================
    private static func drawZodiacRat(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let pineTeal = hex(0x2E5D5F)
        let pineDark = hex(0x1E4245)
        let breathe = CGFloat(sin(args.phase * 1.3) * 1.8)
        let gait = args.walking ? CGFloat(sin(args.phase * 2.4)) : (args.lifted ? CGFloat(sin(args.phase * 5.0) * 1.1) : 0.0)
        let isUpright = !args.sleeping && (args.posture == .signatureA || args.posture == .signatureB || args.posture == .signatureC || args.posture == .signatureE)

        if args.sleeping {
            // Curled sleeping ball + tail wrapped + cheese beside it
            let ball = CGPath(ellipseIn: CGRect(x: 62, y: 112, width: 64, height: 48), transform: nil)
            paintCut(ctx, path: ball, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 94, y: 112), end: CGPoint(x: 94, y: 160), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 1.1, shadowDepth: 0.85)
            // Pine-teal blanket sash
            let vest = CGMutablePath()
            vest.addEllipse(in: CGRect(x: 72, y: 116, width: 34, height: 32))
            paintCut(ctx, path: vest, style: st, colors: [hex(0x467E7B), pineTeal], start: CGPoint(x: 88, y: 116), end: CGPoint(x: 88, y: 148), strokeColor: pal.gold.copy(alpha: 0.78), strokeWidth: 1.0, shadowDepth: 0.4)
            drawCloudScrollEmblem(ctx, cx: 88, cy: 132, scale: 0.65, pal: pal, alpha: 0.85)
            let wrapTail = CGMutablePath()
            wrapTail.move(to: CGPoint(x: 64, y: 142))
            wrapTail.addCurve(to: CGPoint(x: 122, y: 156), control1: CGPoint(x: 62, y: 162), control2: CGPoint(x: 100, y: 164))
            ctx.addPath(wrapTail); ctx.setStrokeColor(pal.blush); ctx.setLineWidth(3.2); ctx.strokePath()
            // Resting head
            fillOval(ctx, cx: 112, cy: 130, rx: 18, ry: 15, color: pal.light)
            fillOval(ctx, cx: 102, cy: 114, rx: 11, ry: 11, color: pal.primary)
            fillOval(ctx, cx: 102, cy: 114, rx: 6.5, ry: 6.5, color: pal.blush)
            drawGongbiAnimalEye(ctx, x: 118, y: 129, scale: 0.88, args: args, irisColor: pal.shade)
            fillOval(ctx, cx: 130, cy: 132, rx: 3.0, ry: 2.4, color: pal.accent)
            drawCheeseProp(ctx, cx: 142, cy: 152, style: st, pal: pal)
            return
        }

        // Graceful S-curled whip tail
        let tailWave = CGFloat(sin(args.phase * 1.5) * 6.0)
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 68, y: 146))
        tail.addCurve(to: CGPoint(x: 24, y: 112 + tailWave), control1: CGPoint(x: 42, y: 162), control2: CGPoint(x: 26, y: 138))
        tail.addCurve(to: CGPoint(x: 40, y: 92 + tailWave * 0.7), control1: CGPoint(x: 22, y: 96 + tailWave), control2: CGPoint(x: 34, y: 88 + tailWave * 0.7))
        ctx.addPath(tail); ctx.setStrokeColor(pal.shade); ctx.setLineWidth(4.2); ctx.strokePath()
        ctx.addPath(tail); ctx.setStrokeColor(pal.blush.copy(alpha: 0.72) ?? pal.blush); ctx.setLineWidth(1.6); ctx.strokePath()

        ctx.saveGState()
        if isUpright {
            ctx.translateBy(x: 96, y: 160)
            ctx.rotate(by: -0.22)
            ctx.translateBy(x: -96, y: -160)
        } else if args.posture == .signatureD {
            ctx.translateBy(x: 96, y: 130)
            ctx.rotate(by: -0.14)
            ctx.translateBy(x: -96, y: -130)
        }

        // Far hind paw
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 86, y: 144), knee: CGPoint(x: 92 - gait * 4, y: 154), foot: CGPoint(x: 104 - gait * 6, y: 160), rHip: 5, rKnee: 3.5, rFoot: 3.0, colors: [pal.primary, pal.shade], style: st, ink: pal.ink, shadowDepth: 0.4)

        // Plump agile body
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 64, y: 136))
        body.addCurve(to: CGPoint(x: 112, y: 108 + breathe), control1: CGPoint(x: 66, y: 108), control2: CGPoint(x: 92, y: 100))
        body.addCurve(to: CGPoint(x: 126, y: 146), control1: CGPoint(x: 128, y: 116), control2: CGPoint(x: 132, y: 136))
        body.addCurve(to: CGPoint(x: 64, y: 136), control1: CGPoint(x: 114, y: 162), control2: CGPoint(x: 68, y: 158))
        body.closeSubpath()
        paintCut(ctx, path: body, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 96, y: 102), end: CGPoint(x: 84, y: 162), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 1.1, shadowDepth: 0.95)

        // Pine-teal & antique-gold brocade vest (青玉描金锦袍)
        let vest = CGMutablePath()
        vest.move(to: CGPoint(x: 72, y: 124))
        vest.addCurve(to: CGPoint(x: 106, y: 112 + breathe * 0.5), control1: CGPoint(x: 80, y: 110), control2: CGPoint(x: 94, y: 108))
        vest.addCurve(to: CGPoint(x: 102, y: 144), control1: CGPoint(x: 112, y: 122), control2: CGPoint(x: 110, y: 136))
        vest.addQuadCurve(to: CGPoint(x: 72, y: 124), control: CGPoint(x: 84, y: 146))
        vest.closeSubpath()
        paintCut(ctx, path: vest, style: st, colors: [hex(0x467E7B), pineTeal, pineDark], start: CGPoint(x: 88, y: 110), end: CGPoint(x: 88, y: 146), strokeColor: pal.gold.copy(alpha: 0.85), strokeWidth: 1.0, shadowDepth: 0.45)
        drawCloudScrollEmblem(ctx, cx: 88, cy: 128, scale: 0.72, pal: pal, alpha: 0.90)

        // Xuan-ivory belly patch
        let belly = CGMutablePath()
        belly.addEllipse(in: CGRect(x: 98, y: 124, width: 24, height: 26))
        paintCut(ctx, path: belly, style: st, colors: [pal.belly, hex(0xE6DCC4)], start: CGPoint(x: 110, y: 124), end: CGPoint(x: 110, y: 150), strokeColor: nil, strokeWidth: 0, shadowDepth: 0.25)

        // Near hind foot
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 76, y: 146), knee: CGPoint(x: 82 + gait * 5, y: 156), foot: CGPoint(x: 96 + gait * 6, y: 162), rHip: 5.5, rKnee: 3.8, rFoot: 3.2, colors: [pal.light, pal.primary], style: st, ink: pal.ink, shadowDepth: 0.6)

        // Head & oversized papercut round ears
        let headTilt = CGFloat(sin(args.phase * 1.1) * 0.04) + (args.posture == .signatureB || args.posture == .signatureE ? -0.18 : 0.0)
        ctx.saveGState()
        ctx.translateBy(x: 116, y: 98 + breathe * 0.7)
        ctx.rotate(by: headTilt)

        let earFar = CGPath(ellipseIn: CGRect(x: -6, y: -42, width: 28, height: 28), transform: nil)
        paintCut(ctx, path: earFar, style: st, colors: [pal.primary, pal.shade], start: CGPoint(x: 8, y: -42), end: CGPoint(x: 8, y: -14), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 1.0, shadowDepth: 0.6)
        fillOval(ctx, cx: 8, cy: -28, rx: 9, ry: 9, color: pal.blush)

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -24, y: -6))
        head.addCurve(to: CGPoint(x: 10, y: -22), control1: CGPoint(x: -18, y: -22), control2: CGPoint(x: -4, y: -26))
        head.addCurve(to: CGPoint(x: 38, y: 2), control1: CGPoint(x: 24, y: -18), control2: CGPoint(x: 34, y: -6))
        head.addCurve(to: CGPoint(x: 14, y: 19), control1: CGPoint(x: 36, y: 12), control2: CGPoint(x: 26, y: 18))
        head.addCurve(to: CGPoint(x: -24, y: -6), control1: CGPoint(x: -6, y: 22), control2: CGPoint(x: -26, y: 10))
        head.closeSubpath()
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 4, y: -24), end: CGPoint(x: 6, y: 20), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 1.1, shadowDepth: 0.9)

        let earNear = CGPath(ellipseIn: CGRect(x: -30, y: -38, width: 31, height: 31), transform: nil)
        paintCut(ctx, path: earNear, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: -14, y: -38), end: CGPoint(x: -14, y: -7), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.0, shadowDepth: 0.8)
        fillOval(ctx, cx: -14, cy: -22, rx: 10, ry: 10, color: pal.blush)

        drawEyeCornerScroll(ctx, x: 4, y: 1, scale: 0.85, pal: pal)
        if args.expression == .divine { drawForeheadDivineSeal(ctx, x: 10, y: -12, scale: 0.9, pal: pal) }
        drawGongbiAnimalEye(ctx, x: 12, y: -2, scale: 0.96, args: args, irisColor: pal.shade)

        fillOval(ctx, cx: 37, cy: 1.5, rx: 3.6, ry: 2.8, color: pal.accent)
        if args.posture == .signatureB {
            drawSparkleStars(ctx, points: [CGPoint(x: 42, y: -4)], phase: args.phase, color: pal.gold)
        }
        let wh = CGMutablePath()
        wh.move(to: CGPoint(x: 30, y: 4)); wh.addQuadCurve(to: CGPoint(x: 50, y: 0), control: CGPoint(x: 41, y: 1))
        wh.move(to: CGPoint(x: 29, y: 7)); wh.addQuadCurve(to: CGPoint(x: 48, y: 8), control: CGPoint(x: 39, y: 6))
        ctx.addPath(wh); ctx.setStrokeColor(pal.ink.copy(alpha: 0.65) ?? pal.ink); ctx.setLineWidth(1.0); ctx.strokePath()
        ctx.restoreGState()

        // Posture-specific front paw & props
        let pawLift: CGFloat
        if args.posture == .signatureC {
            pawLift = CGFloat(sin(args.phase * 5.0) * 5.0 - 16.0)
        } else if args.posture == .signatureE {
            pawLift = -14.0
        } else if args.typing {
            pawLift = args.rightPaw ? -7 : 0
        } else {
            pawLift = 0
        }

        if args.posture == .signatureA {
            drawCheeseProp(ctx, cx: 140, cy: 116, style: st, pal: pal)
            drawSparkleStars(ctx, points: [CGPoint(x: 148, y: 108)], phase: args.phase, color: pal.gold)
        } else if args.posture == .signatureD {
            drawSparkleStars(ctx, points: [CGPoint(x: 148, y: 94)], phase: args.phase, color: pal.gold)
        } else if args.posture == .signatureE {
            drawSparkleStars(ctx, points: [CGPoint(x: 138, y: 102)], phase: args.phase, color: pal.gold)
        } else {
            let coinY: CGFloat = (args.posture == .signatureB) ? 116 : 128
            let coinX: CGFloat = 136
            let coin = CGPath(ellipseIn: CGRect(x: coinX - 12, y: coinY - 12, width: 24, height: 24), transform: nil)
            paintCut(ctx, path: coin, style: st, colors: [hex(0xFCEAA8), pal.gold, hex(0xA67428)], start: CGPoint(x: coinX - 10, y: coinY - 10), end: CGPoint(x: coinX + 10, y: coinY + 10), strokeColor: pal.ink.copy(alpha: 0.55), strokeWidth: 0.9, shadowDepth: 0.55)
            ctx.setFillColor(pal.ink.copy(alpha: 0.72) ?? pal.ink)
            ctx.fill(CGRect(x: coinX - 3.5, y: coinY - 3.5, width: 7, height: 7))
        }

        drawQuadrupedLimb(ctx, hip: CGPoint(x: 112, y: 126), knee: CGPoint(x: 122, y: 132 + pawLift * 0.6), foot: CGPoint(x: 130, y: 124 + pawLift), rHip: 4.5, rKnee: 3.2, rFoot: 2.8, colors: [pal.light, pal.primary], style: st, ink: pal.ink, shadowDepth: 0.55)
        ctx.restoreGState()
    }

    // =========================================================================
    // 2. 丑牛 · 青铜耕牛 (Bronze-Verdigris Harness + 6 Postures)
    // =========================================================================
    private static func drawZodiacOx(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let breathe = CGFloat(sin(args.phase * 1.1) * 1.6)
        let gait = args.walking ? CGFloat(sin(args.phase * 1.8)) : (args.lifted ? CGFloat(sin(args.phase * 4.0) * 0.9) : 0.0)
        let isLying = args.sleeping || (args.posture == .signatureB)

        if isLying {
            // Peaceful lying ox on meadow grass
            drawGrassTuft(ctx, cx: 54, cy: 162, color: hex(0x467E66))
            drawGrassTuft(ctx, cx: 136, cy: 162, color: hex(0x467E66))
            let torso = CGMutablePath()
            torso.move(to: CGPoint(x: 50, y: 132))
            torso.addCurve(to: CGPoint(x: 128, y: 120 + breathe), control1: CGPoint(x: 72, y: 112), control2: CGPoint(x: 108, y: 112))
            torso.addCurve(to: CGPoint(x: 134, y: 158), control1: CGPoint(x: 138, y: 130), control2: CGPoint(x: 140, y: 148))
            torso.addCurve(to: CGPoint(x: 54, y: 158), control1: CGPoint(x: 114, y: 164), control2: CGPoint(x: 72, y: 164))
            torso.closeSubpath()
            paintCut(ctx, path: torso, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 92, y: 112), end: CGPoint(x: 92, y: 162), strokeColor: pal.ink.copy(alpha: 0.52), strokeWidth: 1.2, shadowDepth: 0.9)
            let saddle = CGMutablePath()
            saddle.move(to: CGPoint(x: 72, y: 118)); saddle.addQuadCurve(to: CGPoint(x: 112, y: 118), control: CGPoint(x: 92, y: 114))
            saddle.addLine(to: CGPoint(x: 109, y: 144)); saddle.addQuadCurve(to: CGPoint(x: 75, y: 144), control: CGPoint(x: 92, y: 150)); saddle.closeSubpath()
            paintCut(ctx, path: saddle, style: st, colors: [pal.accent, hex(0x8C2618)], start: CGPoint(x: 92, y: 118), end: CGPoint(x: 92, y: 148), strokeColor: pal.gold, strokeWidth: 1.5, shadowDepth: 0.5)
            drawCloudScrollEmblem(ctx, cx: 92, cy: 132, scale: 0.78, pal: pal, alpha: 0.88)

            ctx.saveGState()
            ctx.translateBy(x: 134, y: 122 + breathe * 0.5)
            drawOxHead(ctx, args: args)
            if args.posture == .signatureB {
                // Chewing green grass blade
                let blade = CGMutablePath()
                blade.move(to: CGPoint(x: 28, y: 20)); blade.addQuadCurve(to: CGPoint(x: 42, y: 12), control: CGPoint(x: 36, y: 20))
                ctx.addPath(blade); ctx.setStrokeColor(hex(0x467E66)); ctx.setLineWidth(2.0); ctx.strokePath()
            }
            ctx.restoreGState()
            return
        }

        let swish = CGFloat(sin(args.phase * 1.6) * 8.0)
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 52, y: 118))
        tail.addCurve(to: CGPoint(x: 34, y: 146 + swish * 0.4), control1: CGPoint(x: 36, y: 122), control2: CGPoint(x: 34, y: 136))
        ctx.addPath(tail); ctx.setStrokeColor(pal.shade); ctx.setLineWidth(3.6); ctx.strokePath()
        fillOval(ctx, cx: 33, cy: 149 + swish * 0.4, rx: 4.5, ry: 6.5, color: pal.gold, tilt: 0.25)

        let frontPawLift: CGFloat = (args.posture == .signatureA) ? CGFloat(abs(sin(args.phase * 3.0)) * -14.0) : (args.posture == .signatureD ? -10.0 : 0.0)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 68, y: 132), knee: CGPoint(x: 65 - gait * 5, y: 148), foot: CGPoint(x: 64 - gait * 8, y: 162), rHip: 7.0, rKnee: 5.0, rFoot: 4.0, colors: [pal.primary, pal.shade], hoofColor: pal.gold, style: st, ink: pal.ink, shadowDepth: 0.45)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 118, y: 132), knee: CGPoint(x: 121 + gait * 5, y: 148), foot: CGPoint(x: 122 + gait * 8, y: 162), rHip: 7.0, rKnee: 5.0, rFoot: 4.0, colors: [pal.primary, pal.shade], hoofColor: pal.gold, style: st, ink: pal.ink, shadowDepth: 0.45)

        let torso = CGMutablePath()
        torso.move(to: CGPoint(x: 52, y: 114))
        torso.addCurve(to: CGPoint(x: 126, y: 102 + breathe), control1: CGPoint(x: 72, y: 94), control2: CGPoint(x: 106, y: 94))
        torso.addCurve(to: CGPoint(x: 134, y: 136), control1: CGPoint(x: 138, y: 110), control2: CGPoint(x: 140, y: 126))
        torso.addCurve(to: CGPoint(x: 56, y: 138), control1: CGPoint(x: 116, y: 148), control2: CGPoint(x: 74, y: 148))
        torso.addCurve(to: CGPoint(x: 52, y: 114), control1: CGPoint(x: 46, y: 132), control2: CGPoint(x: 46, y: 120))
        torso.closeSubpath()
        paintCut(ctx, path: torso, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 92, y: 94), end: CGPoint(x: 92, y: 148), strokeColor: pal.ink.copy(alpha: 0.52), strokeWidth: 1.2, shadowDepth: 1.0)

        // Cinnabar brocade saddle cloth + gold harness collar
        let saddle = CGMutablePath()
        saddle.move(to: CGPoint(x: 70, y: 99 + breathe * 0.5))
        saddle.addQuadCurve(to: CGPoint(x: 112, y: 99 + breathe * 0.5), control: CGPoint(x: 91, y: 95))
        saddle.addLine(to: CGPoint(x: 109, y: 126))
        saddle.addQuadCurve(to: CGPoint(x: 73, y: 126), control: CGPoint(x: 91, y: 132))
        saddle.closeSubpath()
        paintCut(ctx, path: saddle, style: st, colors: [pal.accent, hex(0x8C2618)], start: CGPoint(x: 91, y: 98), end: CGPoint(x: 91, y: 130), strokeColor: pal.gold, strokeWidth: 1.6, shadowDepth: 0.55)
        drawCloudScrollEmblem(ctx, cx: 91, cy: 114, scale: 0.78, pal: pal, alpha: 0.88)

        let yoke = CGMutablePath()
        yoke.move(to: CGPoint(x: 116, y: 100))
        yoke.addQuadCurve(to: CGPoint(x: 132, y: 128), control: CGPoint(x: 128, y: 114))
        ctx.addPath(yoke); ctx.setStrokeColor(pal.gold); ctx.setLineWidth(3.2); ctx.strokePath()
        fillOval(ctx, cx: 129, cy: 129, rx: 4.0, ry: 4.0, color: pal.accent)

        drawQuadrupedLimb(ctx, hip: CGPoint(x: 62, y: 132), knee: CGPoint(x: 60 + gait * 6, y: 148), foot: CGPoint(x: 58 + gait * 8, y: 164), rHip: 7.5, rKnee: 5.2, rFoot: 4.2, colors: [pal.light, pal.primary], hoofColor: pal.gold, style: st, ink: pal.ink, shadowDepth: 0.65)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 112, y: 132), knee: CGPoint(x: 114 - gait * 6, y: 148 + frontPawLift * 0.5), foot: CGPoint(x: 116 - gait * 8, y: 164 + frontPawLift), rHip: 7.5, rKnee: 5.2, rFoot: 4.2, colors: [pal.light, pal.primary], hoofColor: pal.gold, style: st, ink: pal.ink, shadowDepth: 0.65)

        let headNod: CGFloat
        if args.posture == .signatureA {
            headNod = 0.24
        } else if args.posture == .signatureC || args.posture == .signatureE {
            headNod = -0.22
        } else {
            headNod = CGFloat(sin(args.phase * 1.1) * 0.04)
        }
        ctx.saveGState()
        ctx.translateBy(x: 134, y: 96 + breathe * 0.6)
        ctx.rotate(by: headNod)
        drawOxHead(ctx, args: args)
        if args.posture == .signatureA {
            // White nostril breath mist
            fillOval(ctx, cx: 40, cy: 18, rx: 6, ry: 3.5, color: hex(0xFAF5E6, 0.72))
        } else if args.posture == .signatureC {
            drawSoundWaves(ctx, origin: CGPoint(x: 38, y: 16), phase: args.phase, color: pal.gold)
        } else if args.posture == .signatureD || args.posture == .signatureE {
            drawSparkleStars(ctx, points: [CGPoint(x: 24, y: -44), CGPoint(x: -14, y: -46)], phase: args.phase, color: pal.gold)
        }
        ctx.restoreGState()
    }

    private static func drawOxHead(_ ctx: CGContext, args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let hornFar = CGMutablePath()
        hornFar.move(to: CGPoint(x: 4, y: -16))
        hornFar.addCurve(to: CGPoint(x: 24, y: -42), control1: CGPoint(x: 18, y: -22), control2: CGPoint(x: 26, y: -32))
        hornFar.addCurve(to: CGPoint(x: -2, y: -20), control1: CGPoint(x: 16, y: -34), control2: CGPoint(x: 8, y: -24))
        hornFar.closeSubpath()
        paintCut(ctx, path: hornFar, style: st, colors: [hex(0xFCEAA8), pal.gold], start: CGPoint(x: 22, y: -42), end: CGPoint(x: 0, y: -16), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 0.9, shadowDepth: 0.5)

        let ear = CGMutablePath()
        ear.move(to: CGPoint(x: -10, y: -10)); ear.addQuadCurve(to: CGPoint(x: -28, y: -2), control: CGPoint(x: -22, y: -14)); ear.addQuadCurve(to: CGPoint(x: -10, y: 2), control: CGPoint(x: -22, y: 6)); ear.closeSubpath()
        paintCut(ctx, path: ear, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: -28, y: -6), end: CGPoint(x: -10, y: 2), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.9, shadowDepth: 0.45)

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -16, y: -16))
        head.addCurve(to: CGPoint(x: 16, y: -14), control1: CGPoint(x: -6, y: -24), control2: CGPoint(x: 10, y: -22))
        head.addCurve(to: CGPoint(x: 34, y: 12), control1: CGPoint(x: 26, y: -6), control2: CGPoint(x: 34, y: 2))
        head.addCurve(to: CGPoint(x: 16, y: 26), control1: CGPoint(x: 34, y: 22), control2: CGPoint(x: 26, y: 26))
        head.addCurve(to: CGPoint(x: -16, y: 12), control1: CGPoint(x: 0, y: 26), control2: CGPoint(x: -14, y: 20))
        head.closeSubpath()
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 6, y: -22), end: CGPoint(x: 8, y: 26), strokeColor: pal.ink.copy(alpha: 0.52), strokeWidth: 1.15, shadowDepth: 0.95)

        let muzzle = CGMutablePath()
        muzzle.addRoundedRect(in: CGRect(x: 14, y: 4, width: 22, height: 20), cornerWidth: 9, cornerHeight: 9)
        paintCut(ctx, path: muzzle, style: st, colors: [pal.belly, hex(0xD8CCB0)], start: CGPoint(x: 25, y: 4), end: CGPoint(x: 25, y: 24), strokeColor: pal.ink.copy(alpha: 0.4), strokeWidth: 0.9, shadowDepth: 0.4)

        ctx.setStrokeColor(pal.gold); ctx.setLineWidth(2.4)
        ctx.strokeEllipse(in: CGRect(x: 24, y: 18, width: 11, height: 11))

        let hornNear = CGMutablePath()
        hornNear.move(to: CGPoint(x: -8, y: -14))
        hornNear.addCurve(to: CGPoint(x: -12, y: -44), control1: CGPoint(x: -20, y: -22), control2: CGPoint(x: -22, y: -36))
        hornNear.addCurve(to: CGPoint(x: 0, y: -18), control1: CGPoint(x: -12, y: -32), control2: CGPoint(x: -4, y: -22))
        hornNear.closeSubpath()
        paintCut(ctx, path: hornNear, style: st, colors: [hex(0xFCEAA8), pal.gold], start: CGPoint(x: -14, y: -44), end: CGPoint(x: 0, y: -16), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 0.95, shadowDepth: 0.65)

        drawEyeCornerScroll(ctx, x: 2, y: 1, scale: 0.85, pal: pal)
        if args.expression == .divine { drawForeheadDivineSeal(ctx, x: 4, y: -12, scale: 0.95, pal: pal) }
        drawGongbiAnimalEye(ctx, x: 10, y: -2, scale: 0.92, args: args, irisColor: pal.shade)
    }

    // =========================================================================
    // 3. 寅虎 · 山君斑虎 (Layered Cheek Ruffs + Pine-Teal Sash + 6 Postures)
    // =========================================================================
    private static func drawZodiacTiger(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let pineTeal = hex(0x2E5D5F)
        let pineDark = hex(0x1E4245)
        let breathe = CGFloat(sin(args.phase * 1.2) * 1.8)
        let gait = args.walking ? CGFloat(sin(args.phase * 2.2)) : (args.lifted ? CGFloat(sin(args.phase * 4.5) * 0.7) : 0.0)
        let crouch: CGFloat = (args.posture == .signatureA) ? 9.0 : 0.0
        let stretchArch: CGFloat = (args.posture == .signatureC) ? -10.0 : 0.0

        if args.sleeping {
            // Curled tiger hugging paws
            let body = CGPath(ellipseIn: CGRect(x: 56, y: 114, width: 72, height: 46), transform: nil)
            paintCut(ctx, path: body, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 92, y: 114), end: CGPoint(x: 92, y: 160), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 1.1, shadowDepth: 0.85)
            ctx.saveGState(); ctx.addPath(body); ctx.clip()
            for sx in [72, 86, 100] as [CGFloat] {
                ctx.setFillColor(pal.ink.copy(alpha: 0.8) ?? pal.ink)
                ctx.fill(CGRect(x: sx, y: 114, width: 4, height: 18))
            }
            ctx.restoreGState()
            ctx.saveGState(); ctx.translateBy(x: 116, y: 132); drawTigerHead(ctx, args: args); ctx.restoreGState()
            return
        }

        let tailSway = CGFloat(sin(args.phase * 1.4) * 8.0)
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 52, y: 122 + crouch))
        tail.addCurve(to: CGPoint(x: 16, y: 84 + tailSway - (args.posture == .signatureE ? 14 : 0)), control1: CGPoint(x: 24, y: 132), control2: CGPoint(x: 10, y: 108))
        tail.addQuadCurve(to: CGPoint(x: 32, y: 68 + tailSway * 0.7 - (args.posture == .signatureE ? 14 : 0)), control: CGPoint(x: 18, y: 72 + tailSway))
        ctx.addPath(tail); ctx.setStrokeColor(pal.primary); ctx.setLineWidth(7.5); ctx.strokePath()
        ctx.addPath(tail); ctx.setStrokeColor(pal.ink); ctx.setLineWidth(6.8); ctx.setLineDash(phase: 2, lengths: [4.5, 6.5]); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])

        let frontLift: CGFloat = (args.posture == .signatureB) ? -14.0 : (args.typing ? (args.rightPaw ? -10 : 0) : 0)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 68, y: 128 + crouch * 0.4), knee: CGPoint(x: 60 - gait * 7, y: 146), foot: CGPoint(x: 66 - gait * 10, y: 162), rHip: 7.2, rKnee: 4.8, rFoot: 4.5, colors: [pal.primary, pal.shade], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.45)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 118, y: 124 + crouch), knee: CGPoint(x: 122 + gait * 7, y: 144), foot: CGPoint(x: 128 + gait * 10, y: 162), rHip: 7.2, rKnee: 4.8, rFoot: 4.5, colors: [pal.primary, pal.shade], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.45)

        let torso = CGMutablePath()
        torso.move(to: CGPoint(x: 50, y: 118 + crouch * 0.3))
        torso.addCurve(to: CGPoint(x: 124, y: 104 + breathe + crouch), control1: CGPoint(x: 72, y: 98 + stretchArch), control2: CGPoint(x: 106, y: 96 + crouch))
        torso.addCurve(to: CGPoint(x: 132, y: 134 + crouch * 0.5), control1: CGPoint(x: 136, y: 112 + crouch), control2: CGPoint(x: 138, y: 126 + crouch))
        torso.addCurve(to: CGPoint(x: 56, y: 136 + crouch * 0.3), control1: CGPoint(x: 112, y: 144 + crouch * 0.5), control2: CGPoint(x: 74, y: 144 + crouch * 0.4))
        torso.closeSubpath()
        paintCut(ctx, path: torso, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 92, y: 98), end: CGPoint(x: 92, y: 144), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 1.15, shadowDepth: 0.95)

        ctx.saveGState(); ctx.addPath(torso); ctx.clip()
        fillOval(ctx, cx: 98, cy: 138 + crouch * 0.5, rx: 38, ry: 12, color: pal.belly)
        for sx in [66, 80, 95, 110] as [CGFloat] {
            let stripe = CGMutablePath()
            stripe.move(to: CGPoint(x: sx, y: 94 + crouch * 0.5))
            stripe.addQuadCurve(to: CGPoint(x: sx - 3, y: 124 + crouch * 0.5), control: CGPoint(x: sx + 5, y: 110))
            stripe.addQuadCurve(to: CGPoint(x: sx + 5, y: 94 + crouch * 0.5), control: CGPoint(x: sx + 7, y: 108))
            stripe.closeSubpath()
            ctx.addPath(stripe); ctx.setFillColor(pal.ink.copy(alpha: 0.85) ?? pal.ink); ctx.fillPath()
        }
        ctx.restoreGState()

        // Pine-teal & antique-gold martial collar sash
        let sash = CGMutablePath()
        sash.move(to: CGPoint(x: 104, y: 104 + crouch * 0.6))
        sash.addQuadCurve(to: CGPoint(x: 122, y: 132 + crouch * 0.6), control: CGPoint(x: 120, y: 116 + crouch * 0.6))
        sash.addLine(to: CGPoint(x: 112, y: 135 + crouch * 0.6))
        sash.addQuadCurve(to: CGPoint(x: 96, y: 106 + crouch * 0.6), control: CGPoint(x: 108, y: 118 + crouch * 0.6))
        sash.closeSubpath()
        paintCut(ctx, path: sash, style: st, colors: [hex(0x467E7B), pineTeal, pineDark], start: CGPoint(x: 100, y: 104), end: CGPoint(x: 120, y: 135), strokeColor: pal.gold.copy(alpha: 0.85), strokeWidth: 1.0, shadowDepth: 0.45)

        drawQuadrupedLimb(ctx, hip: CGPoint(x: 62, y: 128 + crouch * 0.4), knee: CGPoint(x: 54 + gait * 8, y: 146), foot: CGPoint(x: 60 + gait * 10, y: 164), rHip: 7.8, rKnee: 5.2, rFoot: 4.8, colors: [pal.light, pal.primary], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.65)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 112, y: 124 + crouch), knee: CGPoint(x: 116 - gait * 8, y: 144 + frontLift * 0.5), foot: CGPoint(x: 124 - gait * 10, y: 164 + frontLift), rHip: 7.8, rKnee: 5.2, rFoot: 4.8, colors: [pal.light, pal.primary], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.65)

        let headTilt = CGFloat(sin(args.phase * 1.1) * 0.04) + (args.posture == .signatureB ? -0.16 : 0.0)
        ctx.saveGState()
        ctx.translateBy(x: 132, y: 92 + breathe * 0.6 + crouch * 0.7)
        ctx.rotate(by: headTilt)
        drawTigerHead(ctx, args: args)
        if args.posture == .signatureB {
            drawSoundWaves(ctx, origin: CGPoint(x: 34, y: 8), phase: args.phase, color: pal.accent)
        }
        ctx.restoreGState()
    }

    private static func drawTigerHead(_ ctx: CGContext, args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let earFar = CGPath(ellipseIn: CGRect(x: 2, y: -32, width: 16, height: 16), transform: nil)
        paintCut(ctx, path: earFar, style: st, colors: [pal.primary, pal.shade], start: CGPoint(x: 10, y: -32), end: CGPoint(x: 10, y: -16), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 0.9, shadowDepth: 0.45)

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -22, y: -10))
        head.addCurve(to: CGPoint(x: 10, y: -25), control1: CGPoint(x: -16, y: -26), control2: CGPoint(x: -2, y: -27))
        head.addCurve(to: CGPoint(x: 32, y: 2), control1: CGPoint(x: 24, y: -22), control2: CGPoint(x: 32, y: -10))
        head.addCurve(to: CGPoint(x: 14, y: 24), control1: CGPoint(x: 32, y: 16), control2: CGPoint(x: 24, y: 23))
        head.addCurve(to: CGPoint(x: -22, y: 14), control1: CGPoint(x: -4, y: 26), control2: CGPoint(x: -18, y: 22))
        head.addLine(to: CGPoint(x: -30, y: 8)); head.addLine(to: CGPoint(x: -24, y: 2)); head.addLine(to: CGPoint(x: -30, y: -4))
        head.closeSubpath()
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 4, y: -26), end: CGPoint(x: 4, y: 24), strokeColor: pal.ink.copy(alpha: 0.52), strokeWidth: 1.15, shadowDepth: 0.95)

        fillOval(ctx, cx: 14, cy: 13, rx: 14, ry: 10, color: pal.belly)
        let earNear = CGPath(ellipseIn: CGRect(x: -22, y: -30, width: 17, height: 17), transform: nil)
        paintCut(ctx, path: earNear, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: -13, y: -30), end: CGPoint(x: -13, y: -13), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 0.95, shadowDepth: 0.65)
        fillOval(ctx, cx: -13, cy: -22, rx: 4.5, ry: 4.5, color: pal.belly)

        if args.expression == .divine {
            drawForeheadDivineSeal(ctx, x: 4, y: -15, scale: 1.0, pal: pal)
        } else {
            let wang = CGMutablePath()
            wang.move(to: CGPoint(x: -3, y: -20)); wang.addLine(to: CGPoint(x: 11, y: -20))
            wang.move(to: CGPoint(x: -1, y: -16)); wang.addLine(to: CGPoint(x: 9, y: -16))
            wang.move(to: CGPoint(x: -3, y: -12)); wang.addLine(to: CGPoint(x: 11, y: -12))
            wang.move(to: CGPoint(x: 4, y: -20));  wang.addLine(to: CGPoint(x: 4, y: -12))
            ctx.addPath(wang); ctx.setStrokeColor(pal.ink); ctx.setLineWidth(1.6); ctx.strokePath()
        }

        drawEyeCornerScroll(ctx, x: 3, y: 1, scale: 0.88, pal: pal)
        drawGongbiAnimalEye(ctx, x: 11, y: -2, scale: 0.98, args: args, irisColor: hex(0xB87018))
        fillOval(ctx, cx: 28, cy: 8, rx: 3.5, ry: 2.5, color: pal.accent)
    }

    // =========================================================================
    // 4. 卯兔 · 剪纸卯兔 (Pine-Teal Cloud Cape + Moon/Carrot + 6 Postures)
    // =========================================================================
    private static func drawZodiacRabbitUpgraded(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let pineTeal = hex(0x2E5D5F)
        let pineDark = hex(0x1E4245)
        let breathe = CGFloat(sin(args.phase * 1.3) * 2.0)
        let gait = args.walking ? CGFloat(sin(args.phase * 2.2) * 6.0) : (args.lifted ? CGFloat(sin(args.phase * 6.0) * 5.0) : 0.0)

        // Crescent moon glow for signatureB & signatureD
        if args.posture == .signatureB || args.posture == .signatureD {
            ctx.saveGState()
            let mx: CGFloat = 148, my: CGFloat = 56
            fillOval(ctx, cx: mx, cy: my, rx: 14, ry: 14, color: pal.gold.copy(alpha: 0.25) ?? pal.gold)
            let moon = CGMutablePath()
            moon.addArc(center: CGPoint(x: mx, y: my), radius: 10, startAngle: -0.7, endAngle: 1.9, clockwise: false)
            moon.addArc(center: CGPoint(x: mx - 4, y: my - 2), radius: 8.5, startAngle: 1.8, endAngle: -0.6, clockwise: true)
            moon.closeSubpath()
            paintCut(ctx, path: moon, style: st, colors: [hex(0xFFFBE6), pal.gold], start: CGPoint(x: mx - 6, y: my - 10), end: CGPoint(x: mx + 10, y: my + 10), strokeColor: nil, strokeWidth: 0, shadowDepth: 0.3)
            ctx.restoreGState()
        }

        let tailWag = CGFloat(sin(args.phase * 1.4) * 0.14)
        ctx.saveGState()
        ctx.translateBy(x: 62, y: 142)
        ctx.rotate(by: tailWag)
        let tail = CGPath(ellipseIn: CGRect(x: -18, y: -11, width: 22, height: 22), transform: nil)
        paintCut(ctx, path: tail, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: -16, y: -10), end: CGPoint(x: 4, y: 10), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 1.0, shadowDepth: 0.7)
        ctx.restoreGState()

        let farFoot = CGPath(roundedRect: CGRect(x: 100 + gait * 0.4, y: 152, width: 22, height: 10), cornerWidth: 5, cornerHeight: 5, transform: nil)
        paintCut(ctx, path: farFoot, style: st, colors: [pal.primary, pal.shade], start: CGPoint(x: 110, y: 152), end: CGPoint(x: 110, y: 162), strokeColor: pal.ink.copy(alpha: 0.42), strokeWidth: 0.9, shadowDepth: 0.45)

        let torso = CGMutablePath()
        torso.move(to: CGPoint(x: 70, y: 108))
        torso.addCurve(to: CGPoint(x: 118, y: 108), control1: CGPoint(x: 84, y: 98), control2: CGPoint(x: 106, y: 98))
        torso.addCurve(to: CGPoint(x: 130, y: 142), control1: CGPoint(x: 130, y: 118), control2: CGPoint(x: 135, y: 130))
        torso.addCurve(to: CGPoint(x: 94, y: 162), control1: CGPoint(x: 124, y: 156), control2: CGPoint(x: 110, y: 162))
        torso.addCurve(to: CGPoint(x: 70, y: 108), control1: CGPoint(x: 60, y: 160), control2: CGPoint(x: 56, y: 126))
        torso.closeSubpath()
        paintCut(ctx, path: torso, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 96, y: 100), end: CGPoint(x: 80, y: 162), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.1, shadowDepth: 0.95)
        drawCloudScrollEmblem(ctx, cx: 80, cy: 140, scale: 0.85, pal: pal)

        // Pine-teal & antique-gold cloud shoulder cape (青玉云肩)
        let cape = CGMutablePath()
        cape.move(to: CGPoint(x: 70, y: 108))
        cape.addQuadCurve(to: CGPoint(x: 118, y: 108), control: CGPoint(x: 94, y: 102))
        cape.addCurve(to: CGPoint(x: 116, y: 124), control1: CGPoint(x: 122, y: 114), control2: CGPoint(x: 120, y: 120))
        cape.addQuadCurve(to: CGPoint(x: 96, y: 127), control: CGPoint(x: 106, y: 128))
        cape.addQuadCurve(to: CGPoint(x: 72, y: 122), control: CGPoint(x: 84, y: 126))
        cape.closeSubpath()
        paintCut(ctx, path: cape, style: st, colors: [hex(0x467E7B), pineTeal, pineDark], start: CGPoint(x: 94, y: 106), end: CGPoint(x: 94, y: 128), strokeColor: pal.gold.copy(alpha: 0.85), strokeWidth: 0.95, shadowDepth: 0.45)

        let nearFoot = CGPath(roundedRect: CGRect(x: 72 - gait * 0.4, y: 152, width: 32, height: 12), cornerWidth: 6, cornerHeight: 6, transform: nil)
        paintCut(ctx, path: nearFoot, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: 88, y: 152), end: CGPoint(x: 88, y: 164), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.95, shadowDepth: 0.65)

        let scarfWave = CGFloat(sin(args.phase * 1.5) * 4.0)
        let ribbon = CGMutablePath()
        ribbon.move(to: CGPoint(x: 76, y: 106))
        ribbon.addCurve(to: CGPoint(x: 38, y: 118 + scarfWave), control1: CGPoint(x: 60, y: 108), control2: CGPoint(x: 48, y: 111))
        ribbon.addQuadCurve(to: CGPoint(x: 46, y: 128 + scarfWave), control: CGPoint(x: 40, y: 123 + scarfWave))
        ribbon.addCurve(to: CGPoint(x: 80, y: 114), control1: CGPoint(x: 58, y: 121), control2: CGPoint(x: 70, y: 116))
        ribbon.closeSubpath()
        paintCut(ctx, path: ribbon, style: st, colors: [pal.accent, hex(0x8E2719)], start: CGPoint(x: 76, y: 106), end: CGPoint(x: 40, y: 128), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 0.95, shadowDepth: 0.6)

        let collar = CGMutablePath()
        collar.move(to: CGPoint(x: 72, y: 103)); collar.addQuadCurve(to: CGPoint(x: 119, y: 103), control: CGPoint(x: 96, y: 113))
        collar.addLine(to: CGPoint(x: 118, y: 112)); collar.addQuadCurve(to: CGPoint(x: 74, y: 112), control: CGPoint(x: 96, y: 121)); collar.closeSubpath()
        paintCut(ctx, path: collar, style: st, colors: [pal.accent, hex(0x8E2719)], start: CGPoint(x: 96, y: 103), end: CGPoint(x: 96, y: 118), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 0.95, shadowDepth: 0.6)
        let bell = CGPath(ellipseIn: CGRect(x: 105, y: 110, width: 9, height: 9), transform: nil)
        paintCut(ctx, path: bell, style: st, colors: [hex(0xFCEAA8), pal.gold], start: CGPoint(x: 106, y: 110), end: CGPoint(x: 114, y: 119), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 0.8, shadowDepth: 0.35)

        if args.posture == .signatureA || args.sleeping {
            let carrot = CGMutablePath()
            let cx: CGFloat = args.sleeping ? 142 : 132
            let cy: CGFloat = args.sleeping ? 138 : 118
            carrot.move(to: CGPoint(x: cx, y: cy)); carrot.addLine(to: CGPoint(x: cx + 14, y: cy + 6)); carrot.addLine(to: CGPoint(x: cx + 2, y: cy + 26)); carrot.closeSubpath()
            paintCut(ctx, path: carrot, style: st, colors: [hex(0xE87A3C), pal.accent], start: CGPoint(x: cx + 6, y: cy), end: CGPoint(x: cx + 4, y: cy + 26), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.8, shadowDepth: 0.45)
            fillOval(ctx, cx: cx + 9, cy: cy - 2, rx: 4, ry: 6, color: hex(0x467E66), tilt: 0.35)
        }

        let pawLift: CGFloat = (args.posture == .signatureC) ? -22.0 : ((args.posture == .signatureE) ? -14.0 : (args.typing ? (args.rightPaw ? -8 : 0) : 0))
        let paw = CGPath(roundedRect: CGRect(x: 104, y: 124 + breathe * 0.4 + pawLift, width: 22, height: 10), cornerWidth: 5, cornerHeight: 5, transform: nil)
        paintCut(ctx, path: paw, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: 115, y: 124), end: CGPoint(x: 115, y: 134), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.9, shadowDepth: 0.5)

        ctx.saveGState()
        ctx.translateBy(x: 98, y: 82 + breathe * 0.5 + (args.sleeping ? 14 : 0))
        ctx.rotate(by: CGFloat(sin(args.phase * 1.05) * 0.04) + (args.sleeping ? 0.14 : 0))

        let earSway = CGFloat(sin(args.phase * 1.5) * 0.08) + (args.sleeping ? 0.65 : (args.posture == .signatureD ? -0.36 : 0.0))
        let farTilt: CGFloat = (args.posture == .signatureB) ? 0.52 : (0.18 + earSway)
        ctx.saveGState()
        ctx.translateBy(x: 8, y: -22)
        ctx.rotate(by: farTilt)
        let ep = CGMutablePath()
        ep.move(to: CGPoint(x: -7, y: 4)); ep.addCurve(to: CGPoint(x: -2, y: -52), control1: CGPoint(x: -14, y: -18), control2: CGPoint(x: -14, y: -44))
        ep.addCurve(to: CGPoint(x: 10, y: -42), control1: CGPoint(x: 4, y: -56), control2: CGPoint(x: 12, y: -50))
        ep.addCurve(to: CGPoint(x: 8, y: 4), control1: CGPoint(x: 13, y: -22), control2: CGPoint(x: 11, y: -8)); ep.closeSubpath()
        paintCut(ctx, path: ep, style: st, colors: [pal.primary, pal.shade], start: CGPoint(x: 0, y: -52), end: CGPoint(x: 0, y: 4), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 1.0, shadowDepth: 0.65)
        fillOval(ctx, cx: 1, cy: -24, rx: 3.5, ry: 16, color: pal.blush)
        ctx.restoreGState()

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -27, y: -6))
        head.addCurve(to: CGPoint(x: 2, y: -28), control1: CGPoint(x: -22, y: -24), control2: CGPoint(x: -10, y: -29))
        head.addCurve(to: CGPoint(x: 34, y: 6), control1: CGPoint(x: 20, y: -28), control2: CGPoint(x: 36, y: -10))
        head.addCurve(to: CGPoint(x: 14, y: 25), control1: CGPoint(x: 32, y: 18), control2: CGPoint(x: 24, y: 24))
        head.addCurve(to: CGPoint(x: -27, y: -6), control1: CGPoint(x: -12, y: 28), control2: CGPoint(x: -32, y: 12))
        head.closeSubpath()
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 4, y: -28), end: CGPoint(x: 0, y: 26), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.1, shadowDepth: 0.95)

        let nearTilt: CGFloat = (args.posture == .signatureC) ? 0.56 : (-0.32 + earSway)
        ctx.saveGState()
        ctx.translateBy(x: -14, y: -18)
        ctx.rotate(by: nearTilt)
        let en = CGMutablePath()
        en.move(to: CGPoint(x: -8, y: 6)); en.addCurve(to: CGPoint(x: -4, y: -54), control1: CGPoint(x: -16, y: -16), control2: CGPoint(x: -15, y: -44))
        en.addCurve(to: CGPoint(x: 10, y: -44), control1: CGPoint(x: 3, y: -58), control2: CGPoint(x: 11, y: -52))
        en.addCurve(to: CGPoint(x: 10, y: 6), control1: CGPoint(x: 14, y: -22), control2: CGPoint(x: 13, y: -6)); en.closeSubpath()
        paintCut(ctx, path: en, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: -2, y: -54), end: CGPoint(x: 4, y: 6), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.0, shadowDepth: 0.8)
        fillOval(ctx, cx: 1, cy: -24, rx: 3.8, ry: 17, color: pal.blush)
        ctx.restoreGState()

        drawEyeCornerScroll(ctx, x: 6, y: 0, scale: 0.85, pal: pal)
        if args.expression == .divine { drawForeheadDivineSeal(ctx, x: 10, y: -16, scale: 0.9, pal: pal) }
        drawGongbiAnimalEye(ctx, x: 14, y: -2, scale: 0.96, args: args, irisColor: hex(0x3B6B65))
        fillOval(ctx, cx: 32, cy: 4, rx: 3.0, ry: 2.2, color: pal.blush)
        ctx.restoreGState()
    }

    // =========================================================================
    // 5. 巳蛇 · 青碧灵蛇 (Flared Hood + Silk Ribbon + 6 Postures)
    // =========================================================================
    private static func drawZodiacSnake(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let count = 36
        var pts: [CGPoint] = []
        var angs: [CGFloat] = []
        var rads: [CGFloat] = []
        pts.reserveCapacity(count)

        let isCoiled = (args.posture == .signatureA || args.posture == .signatureE || args.sleeping)
        let isSwing = args.lifted
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(count - 1)
            let p: CGPoint
            if isSwing {
                let pend = CGFloat(sin(args.phase * 4.0) * 18.0) * (1.0 - t)
                p = CGPoint(x: 94.0 + pend + sin(t * .pi * 2.5) * 14.0, y: 152.0 - t * 88.0)
            } else if args.sleeping {
                let px = 42.0 + t * 84.0 + sin(t * .pi * 2.4) * 12.0
                let py = 148.0 - pow(t, 1.2) * 32.0 + cos(t * .pi * 2.4) * 6.0
                p = CGPoint(x: px, y: py)
            } else if isCoiled {
                let px = 34.0 + t * 88.0 + sin(t * .pi * 2.0) * 16.0
                let py = 152.0 - pow(t, 1.35) * (args.posture == .signatureE ? 88.0 : 76.0) + sin(t * .pi * 2.5) * 10.0 + CGFloat(sin(args.phase * 1.1) * 2.0 * Double(t))
                p = CGPoint(x: px, y: py)
            } else {
                let amp: CGFloat = (args.posture == .signatureC) ? 22.0 : 16.0
                let px = 22.0 + t * 124.0
                let wave = sin(t * .pi * 2.5 - CGFloat(args.phase * 1.4)) * (amp - t * 4.0)
                let neckLift = (t > 0.72) ? -pow((t - 0.72) / 0.28, 1.3) * (args.posture == .signatureB ? 44.0 : 34.0) : 0.0
                p = CGPoint(x: px, y: 134.0 + wave + neckLift)
            }
            let r: CGFloat = (t < 0.25) ? (1.8 + (t / 0.25) * 6.2) : ((t < 0.82) ? (8.0 + sin(((t - 0.25) / 0.57) * .pi) * 2.2) : (8.0 - ((t - 0.82) / 0.18) * 2.4))
            pts.append(p); rads.append(r)
        }
        for i in 0..<count {
            let prev = pts[max(0, i - 1)]
            let next = pts[min(count - 1, i + 1)]
            angs.append(atan2(next.y - prev.y, next.x - prev.x))
        }

        // Cinnabar silk aura ribbon trailing behind serpent
        let rib = CGMutablePath()
        rib.move(to: pts[14])
        rib.addCurve(to: CGPoint(x: pts[6].x - 16, y: pts[6].y - 22 + CGFloat(sin(args.phase * 1.6) * 5.0)), control1: CGPoint(x: pts[10].x - 10, y: pts[10].y - 18), control2: CGPoint(x: pts[8].x - 14, y: pts[8].y - 26))
        ctx.addPath(rib); ctx.setStrokeColor(pal.accent.copy(alpha: 0.72) ?? pal.accent); ctx.setLineWidth(3.0); ctx.strokePath()

        var dorsal: [CGPoint] = []; var ventral: [CGPoint] = []
        for i in 0..<count {
            let ux = sin(angs[i]), uy = -cos(angs[i])
            dorsal.append(CGPoint(x: pts[i].x + ux * rads[i], y: pts[i].y + uy * rads[i]))
            ventral.append(CGPoint(x: pts[i].x - ux * rads[i], y: pts[i].y - uy * rads[i]))
        }
        let bodyPath = CGMutablePath()
        bodyPath.move(to: dorsal[0])
        for i in 1..<count { bodyPath.addLine(to: dorsal[i]) }
        for i in stride(from: count - 1, through: 0, by: -1) { bodyPath.addLine(to: ventral[i]) }
        bodyPath.closeSubpath()
        paintCut(ctx, path: bodyPath, style: st, colors: [pal.light, pal.primary, pal.shade], start: pts.last!, end: pts.first!, strokeColor: pal.ink.copy(alpha: 0.55), strokeWidth: 1.2, shadowDepth: 0.95)

        ctx.saveGState(); ctx.addPath(bodyPath); ctx.clip()
        for i in stride(from: 3, to: count - 2, by: 2) {
            ctx.saveGState()
            ctx.translateBy(x: pts[i].x, y: pts[i].y); ctx.rotate(by: angs[i])
            let dm = CGMutablePath()
            dm.move(to: CGPoint(x: 4.0, y: -rads[i] * 0.2)); dm.addLine(to: CGPoint(x: 0, y: -rads[i] * 0.65)); dm.addLine(to: CGPoint(x: -4.0, y: -rads[i] * 0.2)); dm.addLine(to: CGPoint(x: 0, y: rads[i] * 0.25)); dm.closeSubpath()
            ctx.addPath(dm); ctx.setStrokeColor(pal.gold.copy(alpha: 0.85) ?? pal.gold); ctx.setLineWidth(1.0); ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.restoreGState()

        let headPt = pts[count - 1]
        ctx.saveGState()
        ctx.translateBy(x: headPt.x + 8, y: headPt.y - 2)
        ctx.rotate(by: CGFloat(sin(args.phase * 1.2) * 0.05))

        // Flared emerald-gold cobra hood on signatureA / signatureE
        if args.posture == .signatureA || args.posture == .signatureE {
            let hood = CGMutablePath()
            hood.move(to: CGPoint(x: -14, y: -14))
            hood.addCurve(to: CGPoint(x: -22, y: 18), control1: CGPoint(x: -28, y: -6), control2: CGPoint(x: -30, y: 12))
            hood.addQuadCurve(to: CGPoint(x: 0, y: 14), control: CGPoint(x: -10, y: 22))
            hood.closeSubpath()
            paintCut(ctx, path: hood, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: -24, y: -10), end: CGPoint(x: -4, y: 18), strokeColor: pal.gold, strokeWidth: 1.1, shadowDepth: 0.5)
        }

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -16, y: -11))
        head.addCurve(to: CGPoint(x: 12, y: -15), control1: CGPoint(x: -6, y: -19), control2: CGPoint(x: 6, y: -19))
        head.addCurve(to: CGPoint(x: 28, y: 2), control1: CGPoint(x: 22, y: -10), control2: CGPoint(x: 28, y: -3))
        head.addCurve(to: CGPoint(x: 8, y: 14), control1: CGPoint(x: 26, y: 11), control2: CGPoint(x: 18, y: 14))
        head.addCurve(to: CGPoint(x: -16, y: -11), control1: CGPoint(x: -8, y: 14), control2: CGPoint(x: -20, y: 2))
        head.closeSubpath()
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 4, y: -18), end: CGPoint(x: 4, y: 14), strokeColor: pal.ink.copy(alpha: 0.55), strokeWidth: 1.1, shadowDepth: 0.85)

        for k in -1...1 {
            fillOval(ctx, cx: CGFloat(k) * 5.0 - 2.0, cy: -16 - (k == 0 ? 3.5 : 0.5), rx: 3.5, ry: 3.5, color: k == 0 ? pal.accent : pal.gold)
        }
        drawEyeCornerScroll(ctx, x: 1, y: 0, scale: 0.8, pal: pal)
        if args.expression == .divine { drawForeheadDivineSeal(ctx, x: 4, y: -10, scale: 0.85, pal: pal) }
        drawGongbiAnimalEye(ctx, x: 8, y: -2, scale: 0.88, args: args, irisColor: pal.gold)

        if !args.sleeping && (args.posture == .signatureB || sin(args.phase * 2.8) > -0.2) {
            let tLen: CGFloat = 10.0 + CGFloat(sin(args.phase * 5.0) * 3.0)
            let tg = CGMutablePath()
            tg.move(to: CGPoint(x: 26, y: 4)); tg.addLine(to: CGPoint(x: 26 + tLen, y: 4))
            tg.addLine(to: CGPoint(x: 30 + tLen, y: 1)); tg.move(to: CGPoint(x: 26 + tLen, y: 4)); tg.addLine(to: CGPoint(x: 30 + tLen, y: 7))
            ctx.addPath(tg); ctx.setStrokeColor(pal.accent); ctx.setLineWidth(1.5); ctx.strokePath()
        }
        if args.posture == .signatureB {
            drawSparkleStars(ctx, points: [CGPoint(x: 38, y: -6), CGPoint(x: 44, y: 10)], phase: args.phase, color: pal.gold)
        }
        ctx.restoreGState()
    }

    // =========================================================================
    // 6. 午马 · 踏云天马 (Flame-Tuft Azurite Mane + Gold Bridle + 6 Postures)
    // =========================================================================
    private static func drawZodiacHorse(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let breathe = CGFloat(sin(args.phase * 1.2) * 1.8)
        let gait = args.walking ? CGFloat(sin(args.phase * 2.5)) : (args.lifted ? CGFloat(sin(args.phase * 5.0) * 1.1) : CGFloat(sin(args.phase * 1.1) * 0.15))
        let rearLift: CGFloat = (args.posture == .signatureA || args.posture == .signatureD) ? -14.0 : (args.posture == .signatureC ? -8.0 : 0.0)

        if args.sleeping {
            drawGrassTuft(ctx, cx: 54, cy: 164, color: hex(0x467E66))
            let body = CGMutablePath()
            body.move(to: CGPoint(x: 52, y: 134)); body.addCurve(to: CGPoint(x: 126, y: 122), control1: CGPoint(x: 72, y: 116), control2: CGPoint(x: 108, y: 116))
            body.addCurve(to: CGPoint(x: 130, y: 158), control1: CGPoint(x: 136, y: 134), control2: CGPoint(x: 136, y: 150))
            body.addCurve(to: CGPoint(x: 56, y: 158), control1: CGPoint(x: 110, y: 164), control2: CGPoint(x: 74, y: 164)); body.closeSubpath()
            paintCut(ctx, path: body, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 92, y: 116), end: CGPoint(x: 92, y: 162), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.1, shadowDepth: 0.9)
            ctx.saveGState(); ctx.translateBy(x: 136, y: 124); drawHorseHead(ctx, args: args); ctx.restoreGState()
            return
        }

        let tailWave = CGFloat(sin(args.phase * 1.8) * 7.0)
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 56, y: 108))
        tail.addCurve(to: CGPoint(x: 16, y: 126 + tailWave), control1: CGPoint(x: 34, y: 98), control2: CGPoint(x: 22, y: 112))
        tail.addCurve(to: CGPoint(x: 28, y: 146 + tailWave * 0.6), control1: CGPoint(x: 12, y: 138 + tailWave), control2: CGPoint(x: 20, y: 146))
        tail.addCurve(to: CGPoint(x: 58, y: 118), control1: CGPoint(x: 38, y: 134), control2: CGPoint(x: 46, y: 122)); tail.closeSubpath()
        paintCut(ctx, path: tail, style: st, colors: [pal.belly, hex(0x1E3A4A)], start: CGPoint(x: 56, y: 108), end: CGPoint(x: 16, y: 146), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.95, shadowDepth: 0.7)

        drawQuadrupedLimb(ctx, hip: CGPoint(x: 68, y: 124), knee: CGPoint(x: 60 - gait * 9, y: 144), foot: CGPoint(x: 64 - gait * 14, y: 164), rHip: 6.2, rKnee: 3.6, rFoot: 3.0, colors: [pal.primary, pal.shade], hoofColor: pal.gold, style: st, ink: pal.ink, shadowDepth: 0.45)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 118, y: 118 + rearLift * 0.4), knee: CGPoint(x: 126 + gait * 9, y: 138 + rearLift * 0.7), foot: CGPoint(x: 124 + gait * 14, y: 162 + rearLift), rHip: 6.0, rKnee: 3.5, rFoot: 3.0, colors: [pal.primary, pal.shade], hoofColor: pal.gold, style: st, ink: pal.ink, shadowDepth: 0.45)

        let grazeDrop: CGFloat = (args.posture == .signatureB) ? 32.0 : 0.0
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 54, y: 112))
        body.addCurve(to: CGPoint(x: 114, y: 102 + breathe + rearLift * 0.3), control1: CGPoint(x: 72, y: 98), control2: CGPoint(x: 98, y: 102))
        body.addCurve(to: CGPoint(x: 128, y: 66 + rearLift * 0.5 + grazeDrop), control1: CGPoint(x: 120, y: 88), control2: CGPoint(x: 122, y: 74 + grazeDrop * 0.5))
        body.addLine(to: CGPoint(x: 142, y: 76 + rearLift * 0.5 + grazeDrop))
        body.addCurve(to: CGPoint(x: 128, y: 126 + rearLift * 0.3), control1: CGPoint(x: 138, y: 98 + grazeDrop * 0.5), control2: CGPoint(x: 136, y: 116))
        body.addCurve(to: CGPoint(x: 58, y: 128), control1: CGPoint(x: 108, y: 136), control2: CGPoint(x: 74, y: 136)); body.closeSubpath()
        paintCut(ctx, path: body, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 102, y: 72), end: CGPoint(x: 84, y: 136), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.1, shadowDepth: 0.95)

        let saddle = CGMutablePath()
        saddle.move(to: CGPoint(x: 74, y: 102)); saddle.addQuadCurve(to: CGPoint(x: 108, y: 102), control: CGPoint(x: 91, y: 107))
        saddle.addLine(to: CGPoint(x: 105, y: 122)); saddle.addQuadCurve(to: CGPoint(x: 77, y: 122), control: CGPoint(x: 91, y: 127)); saddle.closeSubpath()
        paintCut(ctx, path: saddle, style: st, colors: [pal.belly, hex(0x1E3A4A)], start: CGPoint(x: 91, y: 102), end: CGPoint(x: 91, y: 126), strokeColor: pal.gold, strokeWidth: 1.5, shadowDepth: 0.5)
        drawCloudScrollEmblem(ctx, cx: 91, cy: 113, scale: 0.72, pal: pal, alpha: 0.88)

        // Tang flame-tuft flowing mane with gold streaks
        let mane = CGMutablePath()
        mane.move(to: CGPoint(x: 126, y: 66 + rearLift * 0.5 + grazeDrop))
        mane.addCurve(to: CGPoint(x: 102, y: 92 + rearLift * 0.3), control1: CGPoint(x: 112, y: 64 + grazeDrop * 0.5), control2: CGPoint(x: 106, y: 78 + grazeDrop * 0.3))
        mane.addQuadCurve(to: CGPoint(x: 114, y: 104 + rearLift * 0.3), control: CGPoint(x: 104, y: 100))
        mane.addLine(to: CGPoint(x: 128, y: 74 + rearLift * 0.5 + grazeDrop)); mane.closeSubpath()
        paintCut(ctx, path: mane, style: st, colors: [pal.belly, hex(0x1E3A4A)], start: CGPoint(x: 126, y: 66), end: CGPoint(x: 104, y: 104), strokeColor: pal.gold.copy(alpha: 0.72), strokeWidth: 1.0, shadowDepth: 0.55)

        drawQuadrupedLimb(ctx, hip: CGPoint(x: 62, y: 124), knee: CGPoint(x: 56 + gait * 9, y: 144), foot: CGPoint(x: 58 + gait * 14, y: 165), rHip: 6.5, rKnee: 3.8, rFoot: 3.2, colors: [pal.light, pal.primary], hoofColor: pal.gold, style: st, ink: pal.ink, shadowDepth: 0.65)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 112, y: 118 + rearLift * 0.4), knee: CGPoint(x: 122 - gait * 9, y: 138 + rearLift * 0.8), foot: CGPoint(x: 130 - gait * 14, y: 164 + rearLift), rHip: 6.5, rKnee: 3.8, rFoot: 3.2, colors: [pal.light, pal.primary], hoofColor: pal.gold, style: st, ink: pal.ink, shadowDepth: 0.65)

        if args.posture == .signatureB {
            drawGrassTuft(ctx, cx: 156, cy: 164, color: hex(0x467E66))
        }

        ctx.saveGState()
        ctx.translateBy(x: 138, y: 68 + breathe * 0.5 + rearLift * 0.5 + grazeDrop)
        ctx.rotate(by: CGFloat(sin(args.phase * 1.1) * 0.05) + (args.posture == .signatureB ? 0.55 : (args.posture == .signatureA ? -0.18 : 0.0)))
        drawHorseHead(ctx, args: args)
        if args.posture == .signatureA {
            drawSoundWaves(ctx, origin: CGPoint(x: 34, y: 10), phase: args.phase, color: pal.gold)
        }
        ctx.restoreGState()
    }

    private static func drawHorseHead(_ ctx: CGContext, args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let ear = CGMutablePath()
        ear.move(to: CGPoint(x: -10, y: -10)); ear.addLine(to: CGPoint(x: -6, y: -26)); ear.addLine(to: CGPoint(x: 2, y: -12)); ear.closeSubpath()
        paintCut(ctx, path: ear, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: -6, y: -26), end: CGPoint(x: -4, y: -10), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.9, shadowDepth: 0.45)

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -14, y: -12))
        head.addCurve(to: CGPoint(x: 8, y: -12), control1: CGPoint(x: -6, y: -18), control2: CGPoint(x: 2, y: -16))
        head.addLine(to: CGPoint(x: 32, y: 8))
        head.addCurve(to: CGPoint(x: 24, y: 19), control1: CGPoint(x: 34, y: 14), control2: CGPoint(x: 30, y: 19))
        head.addLine(to: CGPoint(x: 0, y: 12))
        head.addCurve(to: CGPoint(x: -14, y: -12), control1: CGPoint(x: -10, y: 12), control2: CGPoint(x: -16, y: 0)); head.closeSubpath()
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 0, y: -16), end: CGPoint(x: 20, y: 20), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 1.1, shadowDepth: 0.9)

        // Gold & cinnabar bridle strap
        let bridle = CGMutablePath()
        bridle.move(to: CGPoint(x: 18, y: 2)); bridle.addLine(to: CGPoint(x: 14, y: 15))
        ctx.addPath(bridle); ctx.setStrokeColor(pal.gold); ctx.setLineWidth(1.8); ctx.strokePath()
        fillOval(ctx, cx: 14, cy: 16, rx: 2.2, ry: 2.2, color: pal.accent)

        drawEyeCornerScroll(ctx, x: 0, y: 0, scale: 0.78, pal: pal)
        if args.expression == .divine { drawForeheadDivineSeal(ctx, x: 4, y: -10, scale: 0.85, pal: pal) }
        drawGongbiAnimalEye(ctx, x: 6, y: -2, scale: 0.86, args: args, irisColor: pal.belly)
    }

    // =========================================================================
    // 7. 未羊 · 暖玉祥羊 (Celadon Shawl + Gold Wool Scrolls + 6 Postures)
    // =========================================================================
    private static func drawZodiacGoat(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let breathe = CGFloat(sin(args.phase * 1.2) * 1.8)
        let gait = args.walking ? CGFloat(sin(args.phase * 2.0)) : (args.lifted ? CGFloat(sin(args.phase * 4.5) * 0.8) : 0.0)
        let shakeOffset: CGFloat = (args.posture == .signatureC) ? CGFloat(sin(args.phase * 9.0) * 2.5) : 0.0

        if args.sleeping {
            let ball = CGPath(ellipseIn: CGRect(x: 56, y: 108, width: 72, height: 52), transform: nil)
            paintCut(ctx, path: ball, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 92, y: 108), end: CGPoint(x: 92, y: 160), strokeColor: pal.ink.copy(alpha: 0.44), strokeWidth: 1.05, shadowDepth: 0.85)
            drawCloudScrollEmblem(ctx, cx: 88, cy: 134, scale: 0.9, pal: pal)
            ctx.saveGState(); ctx.translateBy(x: 122, y: 126); drawGoatHead(ctx, args: args); ctx.restoreGState()
            return
        }

        let hopB: CGFloat = (args.posture == .signatureB) ? CGFloat(abs(sin(args.phase * 2.6)) * -10.0) : 0.0
        ctx.saveGState()
        ctx.translateBy(x: shakeOffset, y: hopB)

        drawQuadrupedLimb(ctx, hip: CGPoint(x: 72, y: 136), knee: CGPoint(x: 70 - gait * 5, y: 150), foot: CGPoint(x: 70 - gait * 7, y: 163), rHip: 5.2, rKnee: 3.6, rFoot: 3.0, colors: [pal.accent, pal.shade], hoofColor: pal.ink, style: st, ink: pal.ink, shadowDepth: 0.4)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 114, y: 136), knee: CGPoint(x: 116 + gait * 5, y: 150), foot: CGPoint(x: 116 + gait * 7, y: 163), rHip: 5.2, rKnee: 3.6, rFoot: 3.0, colors: [pal.accent, pal.shade], hoofColor: pal.ink, style: st, ink: pal.ink, shadowDepth: 0.4)

        let fleece = CGMutablePath()
        let b = breathe * 0.5
        fleece.move(to: CGPoint(x: 54, y: 122))
        fleece.addQuadCurve(to: CGPoint(x: 68, y: 98 + b), control: CGPoint(x: 50, y: 102 + b))
        fleece.addQuadCurve(to: CGPoint(x: 94, y: 92 + b), control: CGPoint(x: 80, y: 86 + b))
        fleece.addQuadCurve(to: CGPoint(x: 120, y: 98 + b), control: CGPoint(x: 108, y: 86 + b))
        fleece.addQuadCurve(to: CGPoint(x: 134, y: 120), control: CGPoint(x: 136, y: 102 + b))
        fleece.addQuadCurve(to: CGPoint(x: 122, y: 142), control: CGPoint(x: 138, y: 136))
        fleece.addQuadCurve(to: CGPoint(x: 96, y: 146), control: CGPoint(x: 110, y: 152))
        fleece.addQuadCurve(to: CGPoint(x: 68, y: 142), control: CGPoint(x: 82, y: 152))
        fleece.addQuadCurve(to: CGPoint(x: 54, y: 122), control: CGPoint(x: 50, y: 138)); fleece.closeSubpath()
        paintCut(ctx, path: fleece, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 94, y: 88), end: CGPoint(x: 94, y: 152), strokeColor: pal.ink.copy(alpha: 0.44), strokeWidth: 1.05, shadowDepth: 0.95)
        drawCloudScrollEmblem(ctx, cx: 88, cy: 124, scale: 0.95, pal: pal)

        drawQuadrupedLimb(ctx, hip: CGPoint(x: 66, y: 136), knee: CGPoint(x: 64 + gait * 5, y: 150), foot: CGPoint(x: 64 + gait * 7, y: 164), rHip: 5.5, rKnee: 3.8, rFoot: 3.2, colors: [pal.accent, pal.shade], hoofColor: pal.ink, style: st, ink: pal.ink, shadowDepth: 0.6)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 108, y: 136), knee: CGPoint(x: 110 - gait * 5, y: 150), foot: CGPoint(x: 110 - gait * 7, y: 164), rHip: 5.5, rKnee: 3.8, rFoot: 3.2, colors: [pal.accent, pal.shade], hoofColor: pal.ink, style: st, ink: pal.ink, shadowDepth: 0.6)

        // Celadon & gold brocade collar + bell
        let collar = CGPath(roundedRect: CGRect(x: 110, y: 104, width: 18, height: 9), cornerWidth: 4, cornerHeight: 4, transform: nil)
        paintCut(ctx, path: collar, style: st, colors: [pal.belly, hex(0x244B46)], start: CGPoint(x: 110, y: 104), end: CGPoint(x: 128, y: 113), strokeColor: pal.gold, strokeWidth: 0.95, shadowDepth: 0.4)
        fillOval(ctx, cx: 122, cy: 116, rx: 4.0, ry: 4.0, color: pal.gold)

        ctx.saveGState()
        ctx.translateBy(x: 128, y: 92 + breathe * 0.5)
        ctx.rotate(by: CGFloat(sin(args.phase * 1.0) * 0.04))
        drawGoatHead(ctx, args: args)
        if args.posture == .signatureA {
            // 3-leaf green clover sprig in mouth
            let stem = CGMutablePath()
            stem.move(to: CGPoint(x: 24, y: 14)); stem.addLine(to: CGPoint(x: 34, y: 18))
            ctx.addPath(stem); ctx.setStrokeColor(pal.belly); ctx.setLineWidth(1.5); ctx.strokePath()
            fillOval(ctx, cx: 35, cy: 15, rx: 2.5, ry: 2.5, color: pal.belly)
            fillOval(ctx, cx: 38, cy: 18, rx: 2.5, ry: 2.5, color: pal.belly)
            fillOval(ctx, cx: 34, cy: 20, rx: 2.5, ry: 2.5, color: pal.belly)
        }
        ctx.restoreGState()

        if args.posture == .signatureC {
            // Drifting wool puffs
            fillOval(ctx, cx: 48, cy: 96, rx: 4.5, ry: 4.0, color: pal.light)
            fillOval(ctx, cx: 138, cy: 118, rx: 4.0, ry: 3.5, color: pal.light)
        }
        ctx.restoreGState()
    }

    private static func drawGoatHead(_ ctx: CGContext, args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let hFar = CGMutablePath()
        hFar.move(to: CGPoint(x: 2, y: -14)); hFar.addCurve(to: CGPoint(x: 14, y: -32), control1: CGPoint(x: 14, y: -20), control2: CGPoint(x: 20, y: -28))
        hFar.addCurve(to: CGPoint(x: 4, y: -22), control1: CGPoint(x: 8, y: -34), control2: CGPoint(x: 2, y: -28))
        ctx.addPath(hFar); ctx.setStrokeColor(pal.accent); ctx.setLineWidth(5.5); ctx.strokePath()

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -14, y: -14))
        head.addCurve(to: CGPoint(x: 14, y: -12), control1: CGPoint(x: -4, y: -22), control2: CGPoint(x: 8, y: -20))
        head.addCurve(to: CGPoint(x: 28, y: 8), control1: CGPoint(x: 24, y: -6), control2: CGPoint(x: 28, y: 2))
        head.addCurve(to: CGPoint(x: 12, y: 20), control1: CGPoint(x: 26, y: 18), control2: CGPoint(x: 20, y: 20))
        head.addCurve(to: CGPoint(x: -14, y: -14), control1: CGPoint(x: -8, y: 20), control2: CGPoint(x: -18, y: 4)); head.closeSubpath()
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 4, y: -20), end: CGPoint(x: 4, y: 20), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.05, shadowDepth: 0.9)

        fillOval(ctx, cx: -2, cy: -16, rx: 10, ry: 7, color: pal.light)
        let hNear = CGMutablePath()
        hNear.move(to: CGPoint(x: -8, y: -12)); hNear.addCurve(to: CGPoint(x: -24, y: -24), control1: CGPoint(x: -16, y: -24), control2: CGPoint(x: -24, y: -30))
        hNear.addCurve(to: CGPoint(x: -12, y: -4), control1: CGPoint(x: -26, y: -12), control2: CGPoint(x: -18, y: -4))
        ctx.addPath(hNear); ctx.setStrokeColor(pal.accent); ctx.setLineWidth(6.2); ctx.strokePath()
        ctx.addPath(hNear); ctx.setStrokeColor(pal.gold.copy(alpha: 0.65) ?? pal.gold); ctx.setLineWidth(1.6); ctx.strokePath()

        drawEyeCornerScroll(ctx, x: 1, y: 1, scale: 0.8, pal: pal)
        if args.expression == .divine { drawForeheadDivineSeal(ctx, x: 4, y: -11, scale: 0.85, pal: pal) }
        drawGongbiAnimalEye(ctx, x: 8, y: -1, scale: 0.90, args: args, irisColor: pal.belly)
    }

    // =========================================================================
    // 8. 申猴 · 丹砂灵猴 (Full Multi-Posture Dasheng Choreography)
    // =========================================================================
    private static func drawZodiacMonkey(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let breathe = CGFloat(sin(args.phase * 1.45) * 1.8)
        let gait = args.walking ? CGFloat(sin(args.phase * 2.5)) : (args.lifted ? CGFloat(sin(args.phase * 5.0) * 1.1) : CGFloat(sin(args.phase * 1.2) * 0.25))
        let ribbonWave = CGFloat(sin(args.phase * 1.8) * 5.0)
        let pineTeal = hex(0x2E5D5F)
        let pineDark = hex(0x1E4245)

        let backRibbon = CGMutablePath()
        backRibbon.move(to: CGPoint(x: 92, y: 102 + breathe * 0.4))
        backRibbon.addCurve(to: CGPoint(x: 34, y: 84 + ribbonWave), control1: CGPoint(x: 72, y: 76), control2: CGPoint(x: 50, y: 66 + ribbonWave * 0.6))
        backRibbon.addCurve(to: CGPoint(x: 18, y: 106 + ribbonWave * 1.1), control1: CGPoint(x: 24, y: 92 + ribbonWave), control2: CGPoint(x: 20, y: 100 + ribbonWave))
        backRibbon.addCurve(to: CGPoint(x: 42, y: 96 + ribbonWave * 0.8), control1: CGPoint(x: 26, y: 106 + ribbonWave), control2: CGPoint(x: 34, y: 100 + ribbonWave))
        backRibbon.addCurve(to: CGPoint(x: 94, y: 112 + breathe * 0.4), control1: CGPoint(x: 56, y: 88 + ribbonWave * 0.4), control2: CGPoint(x: 76, y: 96)); backRibbon.closeSubpath()
        paintCut(ctx, path: backRibbon, style: st, colors: [hex(0xDD5A3C), pal.accent, hex(0x8D2418)], start: CGPoint(x: 24, y: 82), end: CGPoint(x: 94, y: 112), strokeColor: pal.gold.copy(alpha: 0.72), strokeWidth: 0.9, shadowDepth: 0.45)

        let tw = CGFloat(sin(args.phase * 1.7) * 5.5)
        let tailPath = CGMutablePath()
        tailPath.move(to: CGPoint(x: 76, y: 136))
        tailPath.addCurve(to: CGPoint(x: 34, y: 120 + tw * 0.6), control1: CGPoint(x: 54, y: 150), control2: CGPoint(x: 36, y: 140))
        tailPath.addCurve(to: CGPoint(x: 48, y: 94 + tw), control1: CGPoint(x: 30, y: 104 + tw * 0.7), control2: CGPoint(x: 38, y: 92 + tw))
        tailPath.addCurve(to: CGPoint(x: 58, y: 104 + tw * 0.9), control1: CGPoint(x: 56, y: 94 + tw), control2: CGPoint(x: 62, y: 100 + tw))
        tailPath.addCurve(to: CGPoint(x: 44, y: 122 + tw * 0.5), control1: CGPoint(x: 48, y: 102 + tw * 0.8), control2: CGPoint(x: 40, y: 110 + tw * 0.6))
        tailPath.addCurve(to: CGPoint(x: 80, y: 142), control1: CGPoint(x: 48, y: 136), control2: CGPoint(x: 62, y: 144)); tailPath.closeSubpath()
        paintCut(ctx, path: tailPath, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 36, y: 96), end: CGPoint(x: 78, y: 142), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.0, shadowDepth: 0.55)
        fillOval(ctx, cx: 53, cy: 101 + tw * 0.92, rx: 3.4, ry: 2.2, color: pal.gold, tilt: 0.4)

        // Ruyi Jingu Bang (spins dynamically on signatureC / signatureD)
        let staffSpin: CGFloat = (args.posture == .signatureC || args.posture == .signatureD) ? CGFloat(args.phase * 4.5) : 0.0
        ctx.saveGState()
        if staffSpin != 0 {
            ctx.translateBy(x: 100, y: 108)
            ctx.rotate(by: staffSpin)
            ctx.translateBy(x: -100, y: -108)
            ctx.setStrokeColor(pal.gold.copy(alpha: 0.42) ?? pal.gold)
            ctx.setLineWidth(2.0)
            ctx.strokeEllipse(in: CGRect(x: 54, y: 62, width: 92, height: 92))
        }
        let staffStart = CGPoint(x: 40, y: 144)
        let staffEnd = CGPoint(x: 158, y: 74)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(pal.ink.copy(alpha: 0.35) ?? pal.ink); ctx.setLineWidth(6.6)
        ctx.beginPath(); ctx.move(to: CGPoint(x: staffStart.x, y: staffStart.y + 1.5)); ctx.addLine(to: CGPoint(x: staffEnd.x, y: staffEnd.y + 1.5)); ctx.strokePath()
        ctx.setStrokeColor(pal.accent); ctx.setLineWidth(4.8)
        ctx.beginPath(); ctx.move(to: staffStart); ctx.addLine(to: staffEnd); ctx.strokePath()
        let dx = staffEnd.x - staffStart.x, dy = staffEnd.y - staffStart.y
        for (t0, t1, w) in [(0.0, 0.14, 6.2), (0.86, 1.0, 6.2)] as [(CGFloat, CGFloat, CGFloat)] {
            ctx.setStrokeColor(pal.gold); ctx.setLineWidth(w)
            ctx.beginPath(); ctx.move(to: CGPoint(x: staffStart.x + dx * t0, y: staffStart.y + dy * t0)); ctx.addLine(to: CGPoint(x: staffStart.x + dx * t1, y: staffStart.y + dy * t1)); ctx.strokePath()
        }
        ctx.restoreGState()

        if !args.suppressGroundClouds {
            drawXuanCloud(ctx, cx: 78, cy: 158, scale: 0.62, style: st, alpha: 0.90)
        }

        drawQuadrupedLimb(ctx, hip: CGPoint(x: 82, y: 134), knee: CGPoint(x: 68 - gait * 5, y: 146), foot: CGPoint(x: 56 - gait * 7, y: 156), rHip: 6.2, rKnee: 4.5, rFoot: 3.8, colors: [pal.primary, pal.shade], hoofColor: pineTeal, style: st, ink: pal.ink, shadowDepth: 0.45)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 102, y: 134), knee: CGPoint(x: 118 + gait * 4, y: 138), foot: CGPoint(x: 112 + gait * 5, y: 156), rHip: 6.6, rKnee: 4.8, rFoot: 4.0, colors: [pal.light, pal.primary], hoofColor: pineTeal, style: st, ink: pal.ink, shadowDepth: 0.65)
        fillOval(ctx, cx: 61 - gait * 6, cy: 153, rx: 4.2, ry: 2.2, color: pal.gold, tilt: -0.5)
        fillOval(ctx, cx: 113 + gait * 5, cy: 152, rx: 4.4, ry: 2.2, color: pal.gold, tilt: 0.2)

        let torso = CGMutablePath()
        torso.move(to: CGPoint(x: 86, y: 98 + breathe * 0.5))
        torso.addCurve(to: CGPoint(x: 116, y: 104 + breathe * 0.5), control1: CGPoint(x: 98, y: 94), control2: CGPoint(x: 110, y: 96))
        torso.addCurve(to: CGPoint(x: 114, y: 138), control1: CGPoint(x: 122, y: 116), control2: CGPoint(x: 120, y: 130))
        torso.addCurve(to: CGPoint(x: 78, y: 138), control1: CGPoint(x: 104, y: 144), control2: CGPoint(x: 88, y: 144))
        torso.addCurve(to: CGPoint(x: 86, y: 98 + breathe * 0.5), control1: CGPoint(x: 74, y: 126), control2: CGPoint(x: 76, y: 110)); torso.closeSubpath()
        paintCut(ctx, path: torso, style: st, colors: [hex(0x427A78), pineTeal, pineDark], start: CGPoint(x: 98, y: 96), end: CGPoint(x: 98, y: 142), strokeColor: pal.gold.copy(alpha: 0.78), strokeWidth: 1.1, shadowDepth: 0.9)
        drawCloudScrollEmblem(ctx, cx: 101, cy: 114 + breathe * 0.4, scale: 0.72, pal: pal, alpha: 0.88)

        let skirt = CGMutablePath()
        skirt.move(to: CGPoint(x: 77, y: 126)); skirt.addQuadCurve(to: CGPoint(x: 117, y: 126), control: CGPoint(x: 97, y: 130))
        skirt.addCurve(to: CGPoint(x: 122, y: 142), control1: CGPoint(x: 120, y: 132), control2: CGPoint(x: 122, y: 138))
        skirt.addQuadCurve(to: CGPoint(x: 108, y: 144), control: CGPoint(x: 115, y: 145))
        skirt.addQuadCurve(to: CGPoint(x: 96, y: 142), control: CGPoint(x: 102, y: 140))
        skirt.addQuadCurve(to: CGPoint(x: 74, y: 142), control: CGPoint(x: 84, y: 146)); skirt.closeSubpath()
        paintCut(ctx, path: skirt, style: st, colors: [hex(0xE8BA5A), hex(0xCA8E36), hex(0x9E6422)], start: CGPoint(x: 97, y: 126), end: CGPoint(x: 97, y: 144), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 0.95, shadowDepth: 0.55)
        ctx.saveGState(); ctx.setStrokeColor(pal.ink.copy(alpha: 0.58) ?? pal.ink); ctx.setLineWidth(1.5)
        for sx in [84, 96, 108] as [CGFloat] {
            ctx.beginPath(); ctx.move(to: CGPoint(x: sx, y: 130)); ctx.addQuadCurve(to: CGPoint(x: sx + 3, y: 140), control: CGPoint(x: sx - 2, y: 135)); ctx.strokePath()
        }
        ctx.restoreGState()

        let sash = CGPath(roundedRect: CGRect(x: 77, y: 122, width: 41, height: 6.5), cornerWidth: 3.2, cornerHeight: 3.2, transform: nil)
        paintCut(ctx, path: sash, style: st, colors: [hex(0xDD5638), pal.accent], start: CGPoint(x: 77, y: 125), end: CGPoint(x: 118, y: 125), strokeColor: pal.gold.copy(alpha: 0.72), strokeWidth: 0.85, shadowDepth: 0.35)
        fillOval(ctx, cx: 100, cy: 125.2, rx: 4.5, ry: 3.6, color: pal.gold)

        drawQuadrupedLimb(ctx, hip: CGPoint(x: 86, y: 106 + breathe * 0.4), knee: CGPoint(x: 76, y: 116), foot: CGPoint(x: 82, y: 112), rHip: 4.6, rKnee: 3.8, rFoot: 3.6, colors: [pal.primary, pal.shade], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.45)

        // Front arm choreography: signatureB = hand-over-brow salute, signatureE = pointing skyward, else holding longevity peach
        let armLift: CGFloat = args.typing ? (args.rightPaw ? -8 : 0) : CGFloat(sin(args.phase * 1.5) * 2.5)
        if args.posture == .signatureB {
            drawQuadrupedLimb(ctx, hip: CGPoint(x: 112, y: 106), knee: CGPoint(x: 132, y: 92), foot: CGPoint(x: 124, y: 66), rHip: 5.0, rKnee: 4.0, rFoot: 3.6, colors: [pal.light, pal.primary], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.65)
        } else if args.posture == .signatureE {
            drawQuadrupedLimb(ctx, hip: CGPoint(x: 112, y: 106), knee: CGPoint(x: 128, y: 84), foot: CGPoint(x: 136, y: 54), rHip: 5.0, rKnee: 4.0, rFoot: 3.6, colors: [pal.light, pal.primary], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.65)
        } else {
            drawQuadrupedLimb(ctx, hip: CGPoint(x: 112, y: 106 + breathe * 0.4), knee: CGPoint(x: 128, y: 114 + armLift * 0.5), foot: CGPoint(x: 136, y: 102 + armLift), rHip: 5.0, rKnee: 4.0, rFoot: 3.6, colors: [pal.light, pal.primary], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.65)
            let peach = CGMutablePath()
            let px: CGFloat = 139, py: CGFloat = 95 + armLift
            peach.move(to: CGPoint(x: px, y: py - 9))
            peach.addCurve(to: CGPoint(x: px + 8, y: py + 1), control1: CGPoint(x: px + 6, y: py - 7), control2: CGPoint(x: px + 10, y: py - 3))
            peach.addCurve(to: CGPoint(x: px, y: py + 8), control1: CGPoint(x: px + 6, y: py + 6), control2: CGPoint(x: px + 3, y: py + 8))
            peach.addCurve(to: CGPoint(x: px - 8, y: py + 1), control1: CGPoint(x: px - 3, y: py + 8), control2: CGPoint(x: px - 6, y: py + 6))
            peach.addCurve(to: CGPoint(x: px, y: py - 9), control1: CGPoint(x: px - 10, y: py - 3), control2: CGPoint(x: px - 6, y: py - 7)); peach.closeSubpath()
            paintCut(ctx, path: peach, style: st, colors: [hex(0xFCE5D2), hex(0xE88266), pal.accent], start: CGPoint(x: px, y: py - 9), end: CGPoint(x: px, y: py + 8), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.85, shadowDepth: 0.45)
            fillOval(ctx, cx: px - 6, cy: py + 5, rx: 4.8, ry: 2.2, color: pineTeal, tilt: 0.55)
            fillOval(ctx, cx: px + 6, cy: py + 5, rx: 4.5, ry: 2.0, color: hex(0x4E867B), tilt: -0.5)
        }

        ctx.saveGState()
        ctx.translateBy(x: 102, y: 76 + breathe * 0.5 + (args.sleeping ? 10 : 0))
        ctx.rotate(by: CGFloat(sin(args.phase * 1.15) * 0.045) + (args.sleeping ? 0.14 : 0))

        let plumeWave = CGFloat(sin(args.phase * 1.85) * 5.0)
        for (idx, dy) in ([-7.0, 1.0] as [CGFloat]).enumerated() {
            let tipX: CGFloat = idx == 0 ? -68 : -60
            let tipY: CGFloat = -36 + dy + plumeWave
            let pl = CGMutablePath()
            pl.move(to: CGPoint(x: -2, y: -23))
            pl.addCurve(to: CGPoint(x: tipX, y: tipY), control1: CGPoint(x: -24, y: -44 + dy), control2: CGPoint(x: -48, y: -46 + dy + plumeWave * 0.5))
            ctx.addPath(pl); ctx.setStrokeColor(pal.gold); ctx.setLineWidth(3.2); ctx.strokePath()
            ctx.addPath(pl); ctx.setStrokeColor(pal.accent); ctx.setLineWidth(1.4); ctx.setLineDash(phase: 0, lengths: [4.5, 4.5]); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
            fillOval(ctx, cx: tipX, cy: tipY, rx: 3.4, ry: 2.2, color: pal.accent, tilt: -0.3)
            fillOval(ctx, cx: tipX, cy: tipY, rx: 1.6, ry: 1.1, color: pal.gold, tilt: -0.3)
        }

        let cheekMane = CGMutablePath()
        cheekMane.move(to: CGPoint(x: -10, y: -18)); cheekMane.addCurve(to: CGPoint(x: -32, y: -12), control1: CGPoint(x: -22, y: -22), control2: CGPoint(x: -28, y: -18))
        cheekMane.addQuadCurve(to: CGPoint(x: -24, y: -4), control: CGPoint(x: -28, y: -7)); cheekMane.addCurve(to: CGPoint(x: -34, y: 4), control1: CGPoint(x: -30, y: -2), control2: CGPoint(x: -34, y: 1))
        cheekMane.addQuadCurve(to: CGPoint(x: -22, y: 10), control: CGPoint(x: -28, y: 9)); cheekMane.addCurve(to: CGPoint(x: -28, y: 18), control1: CGPoint(x: -26, y: 13), control2: CGPoint(x: -28, y: 16))
        cheekMane.addQuadCurve(to: CGPoint(x: -8, y: 18), control: CGPoint(x: -18, y: 20)); cheekMane.closeSubpath()
        paintCut(ctx, path: cheekMane, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: -32, y: -12), end: CGPoint(x: -8, y: 18), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 0.95, shadowDepth: 0.6)

        let ear = CGMutablePath(); ear.addEllipse(in: CGRect(x: -23, y: -8, width: 13, height: 15))
        paintCut(ctx, path: ear, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: -16, y: -8), end: CGPoint(x: -16, y: 7), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 0.95, shadowDepth: 0.45)
        fillOval(ctx, cx: -16, cy: 0, rx: 3.6, ry: 4.8, color: pal.belly)

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -18, y: -8)); head.addCurve(to: CGPoint(x: 6, y: -23), control1: CGPoint(x: -14, y: -21), control2: CGPoint(x: -4, y: -24))
        head.addCurve(to: CGPoint(x: 24, y: -6), control1: CGPoint(x: 18, y: -21), control2: CGPoint(x: 24, y: -13))
        head.addCurve(to: CGPoint(x: 28, y: 8), control1: CGPoint(x: 29, y: -2), control2: CGPoint(x: 31, y: 4))
        head.addCurve(to: CGPoint(x: 8, y: 20), control1: CGPoint(x: 24, y: 16), control2: CGPoint(x: 17, y: 20))
        head.addCurve(to: CGPoint(x: -18, y: -8), control1: CGPoint(x: -10, y: 21), control2: CGPoint(x: -22, y: 8)); head.closeSubpath()
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 4, y: -23), end: CGPoint(x: 4, y: 20), strokeColor: pal.ink.copy(alpha: 0.52), strokeWidth: 1.1, shadowDepth: 0.95)

        let mask = CGMutablePath()
        mask.move(to: CGPoint(x: 6, y: -11)); mask.addCurve(to: CGPoint(x: 23, y: -6), control1: CGPoint(x: 12, y: -15), control2: CGPoint(x: 21, y: -13))
        mask.addCurve(to: CGPoint(x: 27, y: 7), control1: CGPoint(x: 27, y: -1), control2: CGPoint(x: 29, y: 4))
        mask.addCurve(to: CGPoint(x: 8, y: 18), control1: CGPoint(x: 23, y: 14), control2: CGPoint(x: 16, y: 18))
        mask.addCurve(to: CGPoint(x: -6, y: 4), control1: CGPoint(x: -2, y: 17), control2: CGPoint(x: -8, y: 11))
        mask.addCurve(to: CGPoint(x: 6, y: -11), control1: CGPoint(x: -6, y: -6), control2: CGPoint(x: 0, y: -14)); mask.closeSubpath()
        paintCut(ctx, path: mask, style: st, colors: [pal.belly, hex(0xE9D5B3)], start: CGPoint(x: 10, y: -13), end: CGPoint(x: 10, y: 18), strokeColor: pal.gold.copy(alpha: 0.38), strokeWidth: 0.75, shadowDepth: 0.2)

        fillOval(ctx, cx: 4, cy: 8, rx: 4.8, ry: 2.6, color: pal.blush)
        fillOval(ctx, cx: 23, cy: 4, rx: 1.6, ry: 1.2, color: pal.shade)

        let crown = CGMutablePath()
        crown.move(to: CGPoint(x: -17, y: -11)); crown.addQuadCurve(to: CGPoint(x: 21, y: -11), control: CGPoint(x: 3, y: -21))
        crown.addLine(to: CGPoint(x: 20, y: -15)); crown.addQuadCurve(to: CGPoint(x: 5, y: -27), control: CGPoint(x: 13, y: -21))
        crown.addQuadCurve(to: CGPoint(x: -16, y: -15), control: CGPoint(x: -4, y: -22)); crown.closeSubpath()
        paintCut(ctx, path: crown, style: st, colors: [hex(0xF6D377), pal.gold, hex(0xB47C26)], start: CGPoint(x: 3, y: -27), end: CGPoint(x: 3, y: -11), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.85, shadowDepth: 0.45)
        fillOval(ctx, cx: 5, cy: -19, rx: 2.8, ry: 3.4, color: pal.accent)

        drawEyeCornerScroll(ctx, x: 2, y: 1, scale: 0.85, pal: pal)
        if args.expression == .divine { drawForeheadDivineSeal(ctx, x: 10, y: -14, scale: 0.82, pal: pal) }
        drawGongbiAnimalEye(ctx, x: 12, y: -3, scale: 0.94, args: args, irisColor: pal.accent)
        ctx.restoreGState()

        if !args.suppressGroundClouds {
            drawXuanCloud(ctx, cx: 118, cy: 164, scale: 0.56, style: st, alpha: 0.92)
        }
    }

    // =========================================================================
    // 9. 酉鸡 · 赤金晨鸡 (Phoenix Hackle Collar + Dawn Sun/Grain + 6 Postures)
    // =========================================================================
    private static func drawZodiacRooster(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let breathe = CGFloat(sin(args.phase * 1.2) * 1.8)
        let gait = args.walking ? CGFloat(sin(args.phase * 2.4) * 6.0) : (args.lifted ? CGFloat(sin(args.phase * 6.0) * 5.0) : 0.0)

        // Dawn sun disc for signatureA
        if args.posture == .signatureA {
            fillOval(ctx, cx: 148, cy: 58, rx: 14, ry: 14, color: pal.accent.copy(alpha: 0.28) ?? pal.accent)
            fillOval(ctx, cx: 148, cy: 58, rx: 9, ry: 9, color: pal.gold.copy(alpha: 0.85) ?? pal.gold)
        }

        let plumeSway = CGFloat(sin(args.phase * 1.5) * 0.06)
        ctx.saveGState()
        ctx.translateBy(x: 66, y: 112)
        ctx.rotate(by: plumeSway)
        let plumeColors: [([CGColor], CGFloat, CGFloat)] = [
            ([pal.belly, hex(0x1B3B44)], -0.45, 1.08),
            ([pal.accent, hex(0x8C2214)], -0.18, 0.98),
            ([hex(0xFCEAA8), pal.gold],   0.08, 0.88)
        ]
        for (cols, rot, sc) in plumeColors {
            ctx.saveGState(); ctx.rotate(by: rot); ctx.scaleBy(x: sc, y: sc)
            let f = CGMutablePath()
            f.move(to: .zero); f.addCurve(to: CGPoint(x: -52, y: -24), control1: CGPoint(x: -20, y: -24), control2: CGPoint(x: -44, y: -34))
            f.addCurve(to: CGPoint(x: -42, y: 2), control1: CGPoint(x: -56, y: -14), control2: CGPoint(x: -50, y: -2))
            f.addCurve(to: .zero, control1: CGPoint(x: -26, y: 6), control2: CGPoint(x: -12, y: 6)); f.closeSubpath()
            paintCut(ctx, path: f, style: st, colors: cols, start: CGPoint(x: 0, y: -24), end: CGPoint(x: -52, y: 4), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.9, shadowDepth: 0.65)
            ctx.restoreGState()
        }
        ctx.restoreGState()

        if !args.sleeping {
            for (lx, step) in [(94 as CGFloat, -gait), (108 as CGFloat, gait)] {
                let leg = CGMutablePath()
                leg.move(to: CGPoint(x: lx, y: 140)); leg.addLine(to: CGPoint(x: lx + step * 0.4, y: 162))
                leg.addLine(to: CGPoint(x: lx + 8 + step * 0.4, y: 164)); leg.move(to: CGPoint(x: lx + step * 0.4, y: 162))
                leg.addLine(to: CGPoint(x: lx - 6 + step * 0.4, y: 164))
                ctx.addPath(leg); ctx.setStrokeColor(pal.gold); ctx.setLineWidth(3.0); ctx.strokePath()
            }
        }

        let bodyY: CGFloat = args.sleeping ? 18.0 : 0.0
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 62, y: 112 + bodyY))
        body.addCurve(to: CGPoint(x: 116, y: 92 + breathe + bodyY), control1: CGPoint(x: 76, y: 100 + bodyY), control2: CGPoint(x: 102, y: 96 + bodyY))
        body.addCurve(to: CGPoint(x: 132, y: 126 + bodyY), control1: CGPoint(x: 132, y: 100 + bodyY), control2: CGPoint(x: 138, y: 114 + bodyY))
        body.addCurve(to: CGPoint(x: 84, y: 144 + bodyY), control1: CGPoint(x: 124, y: 144 + bodyY), control2: CGPoint(x: 102, y: 148 + bodyY))
        body.addCurve(to: CGPoint(x: 62, y: 112 + bodyY), control1: CGPoint(x: 68, y: 138 + bodyY), control2: CGPoint(x: 58, y: 124 + bodyY)); body.closeSubpath()
        paintCut(ctx, path: body, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 104, y: 92), end: CGPoint(x: 86, y: 146), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.1, shadowDepth: 0.95)

        // Phoenix neck hackle collar (凤羽颈领)
        let hackle = CGMutablePath()
        hackle.move(to: CGPoint(x: 96, y: 94 + bodyY))
        hackle.addQuadCurve(to: CGPoint(x: 126, y: 96 + bodyY), control: CGPoint(x: 112, y: 90 + bodyY))
        hackle.addLine(to: CGPoint(x: 118, y: 110 + bodyY)); hackle.addQuadCurve(to: CGPoint(x: 108, y: 106 + bodyY), control: CGPoint(x: 112, y: 112 + bodyY))
        hackle.addQuadCurve(to: CGPoint(x: 96, y: 108 + bodyY), control: CGPoint(x: 102, y: 112 + bodyY)); hackle.closeSubpath()
        paintCut(ctx, path: hackle, style: st, colors: [pal.belly, hex(0x1B3B44)], start: CGPoint(x: 110, y: 92), end: CGPoint(x: 110, y: 112), strokeColor: pal.gold, strokeWidth: 0.95, shadowDepth: 0.45)

        // Flapping/spread wing on signatureC / signatureD / signatureE / lifted
        let wingLift: CGFloat = (args.posture == .signatureC || args.lifted) ? CGFloat(sin(args.phase * 6.0) * 14.0 - 12.0) : ((args.posture == .signatureD || args.posture == .signatureE) ? -14.0 : 0.0)
        ctx.saveGState()
        ctx.translateBy(x: 94, y: 114 + bodyY)
        ctx.rotate(by: wingLift * 0.03)
        let wing = CGMutablePath()
        wing.move(to: CGPoint(x: -14, y: -2)); wing.addCurve(to: CGPoint(x: 22, y: 2), control1: CGPoint(x: -2, y: -10), control2: CGPoint(x: 14, y: -8))
        wing.addCurve(to: CGPoint(x: -16, y: 18), control1: CGPoint(x: 18, y: 18), control2: CGPoint(x: -2, y: 22)); wing.closeSubpath()
        paintCut(ctx, path: wing, style: st, colors: [pal.primary, pal.shade], start: CGPoint(x: 2, y: -8), end: CGPoint(x: 2, y: 20), strokeColor: pal.gold, strokeWidth: 1.1, shadowDepth: 0.6)
        ctx.restoreGState()

        if args.posture == .signatureB {
            for gx in [138, 144, 150] as [CGFloat] {
                fillOval(ctx, cx: gx, cy: 162, rx: 2.2, ry: 1.5, color: pal.gold)
            }
        }

        let headRot: CGFloat = (args.posture == .signatureA || args.posture == .signatureE) ? -0.26 : (args.posture == .signatureB ? 0.56 : CGFloat(sin(args.phase * 1.1) * 0.04))
        ctx.saveGState()
        ctx.translateBy(x: 120, y: 80 + breathe * 0.5 + bodyY + (args.posture == .signatureB ? 18 : 0))
        ctx.rotate(by: headRot)

        let comb = CGMutablePath()
        comb.move(to: CGPoint(x: -10, y: -14))
        comb.addCurve(to: CGPoint(x: -2, y: -32), control1: CGPoint(x: -14, y: -26), control2: CGPoint(x: -8, y: -32))
        comb.addCurve(to: CGPoint(x: 8, y: -30), control1: CGPoint(x: 2, y: -24), control2: CGPoint(x: 4, y: -32))
        comb.addCurve(to: CGPoint(x: 18, y: -22), control1: CGPoint(x: 12, y: -22), control2: CGPoint(x: 16, y: -28))
        comb.addLine(to: CGPoint(x: 12, y: -10)); comb.closeSubpath()
        paintCut(ctx, path: comb, style: st, colors: [hex(0xEA5C38), pal.accent], start: CGPoint(x: 4, y: -32), end: CGPoint(x: 4, y: -10), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.85, shadowDepth: 0.55)

        let head = CGPath(ellipseIn: CGRect(x: -16, y: -18, width: 34, height: 34), transform: nil)
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: 0, y: -18), end: CGPoint(x: 0, y: 16), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.05, shadowDepth: 0.85)

        let beak = CGMutablePath()
        beak.move(to: CGPoint(x: 16, y: -4)); beak.addLine(to: CGPoint(x: 31, y: 2)); beak.addLine(to: CGPoint(x: 16, y: 8)); beak.closeSubpath()
        paintCut(ctx, path: beak, style: st, colors: [hex(0xFCEAA8), pal.gold], start: CGPoint(x: 16, y: -4), end: CGPoint(x: 31, y: 8), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 0.85, shadowDepth: 0.4)
        fillOval(ctx, cx: 16, cy: 13, rx: 4.5, ry: 6.5, color: pal.accent)

        drawEyeCornerScroll(ctx, x: -2, y: 0, scale: 0.8, pal: pal)
        if args.expression == .divine { drawForeheadDivineSeal(ctx, x: 2, y: -12, scale: 0.85, pal: pal) }
        drawGongbiAnimalEye(ctx, x: 6, y: -3, scale: 0.88, args: args, irisColor: pal.belly)
        if args.posture == .signatureA {
            drawSoundWaves(ctx, origin: CGPoint(x: 32, y: 2), phase: args.phase, color: pal.gold)
        }
        ctx.restoreGState()
    }

    // =========================================================================
    // 10. 戌狗 · 瑞青忠犬 (Full Multi-Posture: Sit, Play-Bow, Bone, Leap, Curl)
    // =========================================================================
    private static func drawZodiacDog(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let breathe = CGFloat(sin(args.phase * 1.3) * 1.6)
        let gait = args.walking ? CGFloat(sin(args.phase * 2.4)) : (args.lifted ? CGFloat(sin(args.phase * 5.0) * 1.1) : CGFloat(sin(args.phase * 1.1) * 0.2))
        let pineTeal = hex(0x2D5B5D)
        let pineDark = hex(0x1D3F42)

        if args.sleeping {
            // Donut curl sleeping dog
            let ball = CGPath(ellipseIn: CGRect(x: 58, y: 114, width: 70, height: 48), transform: nil)
            paintCut(ctx, path: ball, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 93, y: 114), end: CGPoint(x: 93, y: 162), strokeColor: pal.ink.copy(alpha: 0.5), strokeWidth: 1.1, shadowDepth: 0.85)
            drawCloudScrollEmblem(ctx, cx: 88, cy: 136, scale: 0.72, pal: pal, alpha: 0.82)
            ctx.saveGState(); ctx.translateBy(x: 114, y: 126); drawDogHead(ctx, args: args, pineDark: pineDark); ctx.restoreGState()
            return
        }

        let isPlayBow = (args.posture == .signatureB)
        let isSitting = (args.posture == .signatureA || args.posture == .signatureE)

        let wag = CGFloat(sin(args.phase * (args.happy || isPlayBow ? 4.2 : 1.7)) * 0.16)
        ctx.saveGState()
        ctx.translateBy(x: 60, y: 116)
        ctx.rotate(by: wag)
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 2, y: 6)); tail.addCurve(to: CGPoint(x: -28, y: -10), control1: CGPoint(x: -14, y: 6), control2: CGPoint(x: -26, y: 0))
        tail.addCurve(to: CGPoint(x: -22, y: -34), control1: CGPoint(x: -32, y: -20), control2: CGPoint(x: -29, y: -30))
        tail.addCurve(to: CGPoint(x: -4, y: -26), control1: CGPoint(x: -14, y: -38), control2: CGPoint(x: -4, y: -34))
        tail.addQuadCurve(to: CGPoint(x: -11, y: -20), control: CGPoint(x: -10, y: -25))
        tail.addCurve(to: CGPoint(x: -12, y: -8), control1: CGPoint(x: -18, y: -16), control2: CGPoint(x: -16, y: -10))
        tail.addCurve(to: CGPoint(x: 4, y: 0), control1: CGPoint(x: -6, y: -6), control2: CGPoint(x: 0, y: -3)); tail.closeSubpath()
        paintCut(ctx, path: tail, style: st, colors: [pal.belly, pal.light, pal.primary], start: CGPoint(x: -22, y: -36), end: CGPoint(x: 2, y: 6), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.0, shadowDepth: 0.72)
        ctx.restoreGState()

        ctx.saveGState()
        if isPlayBow {
            ctx.translateBy(x: 96, y: 140); ctx.rotate(by: 0.22); ctx.translateBy(x: -96, y: -140)
        } else if isSitting {
            ctx.translateBy(x: 96, y: 158); ctx.rotate(by: -0.16); ctx.translateBy(x: -96, y: -158)
        }

        if !args.suppressGroundClouds {
            drawXuanCloud(ctx, cx: 74, cy: 162, scale: 0.56, style: st, alpha: 0.85)
        }
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 72, y: 128), knee: CGPoint(x: 64 - gait * 6, y: 146), foot: CGPoint(x: 68 - gait * 9, y: 162), rHip: 6.4, rKnee: 4.0, rFoot: 3.3, colors: [pal.primary, pal.shade], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.45)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 114, y: 124), knee: CGPoint(x: 122 + gait * 6, y: 144), foot: CGPoint(x: 126 + gait * 8, y: 162), rHip: 5.8, rKnee: 3.8, rFoot: 3.3, colors: [pal.primary, pal.shade], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.45)

        let torso = CGMutablePath()
        torso.move(to: CGPoint(x: 56, y: 118))
        torso.addCurve(to: CGPoint(x: 114, y: 100 + breathe * 0.6), control1: CGPoint(x: 72, y: 106), control2: CGPoint(x: 96, y: 102))
        torso.addCurve(to: CGPoint(x: 132, y: 126), control1: CGPoint(x: 128, y: 104), control2: CGPoint(x: 136, y: 116))
        torso.addCurve(to: CGPoint(x: 94, y: 134), control1: CGPoint(x: 124, y: 138), control2: CGPoint(x: 108, y: 138))
        torso.addCurve(to: CGPoint(x: 60, y: 136), control1: CGPoint(x: 82, y: 130), control2: CGPoint(x: 70, y: 138)); torso.closeSubpath()
        paintCut(ctx, path: torso, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 94, y: 100), end: CGPoint(x: 94, y: 138), strokeColor: pal.ink.copy(alpha: 0.50), strokeWidth: 1.1, shadowDepth: 0.95)

        let cloudCape = CGMutablePath()
        cloudCape.move(to: CGPoint(x: 84, y: 108 + breathe * 0.4)); cloudCape.addQuadCurve(to: CGPoint(x: 116, y: 100 + breathe * 0.5), control: CGPoint(x: 102, y: 100))
        cloudCape.addCurve(to: CGPoint(x: 118, y: 118), control1: CGPoint(x: 122, y: 106), control2: CGPoint(x: 122, y: 114))
        cloudCape.addQuadCurve(to: CGPoint(x: 104, y: 122), control: CGPoint(x: 112, y: 124)); cloudCape.addQuadCurve(to: CGPoint(x: 88, y: 120), control: CGPoint(x: 96, y: 118))
        cloudCape.addQuadCurve(to: CGPoint(x: 84, y: 108 + breathe * 0.4), control: CGPoint(x: 80, y: 116)); cloudCape.closeSubpath()
        paintCut(ctx, path: cloudCape, style: st, colors: [hex(0x467E7B), pineTeal, pineDark], start: CGPoint(x: 100, y: 100), end: CGPoint(x: 100, y: 124), strokeColor: pal.gold.copy(alpha: 0.85), strokeWidth: 1.0, shadowDepth: 0.5)
        drawCloudScrollEmblem(ctx, cx: 102, cy: 112 + breathe * 0.3, scale: 0.68, pal: pal, alpha: 0.90)

        let cord = CGMutablePath(); cord.move(to: CGPoint(x: 108, y: 100)); cord.addQuadCurve(to: CGPoint(x: 130, y: 108), control: CGPoint(x: 120, y: 112))
        ctx.addPath(cord); ctx.setStrokeColor(pal.accent); ctx.setLineWidth(3.6); ctx.strokePath()
        fillOval(ctx, cx: 126, cy: 113, rx: 4.6, ry: 4.6, color: pal.gold)

        drawQuadrupedLimb(ctx, hip: CGPoint(x: 66, y: 128), knee: CGPoint(x: 58 + gait * 6, y: 146), foot: CGPoint(x: 62 + gait * 8, y: 164), rHip: 6.8, rKnee: 4.3, rFoot: 3.5, colors: [pal.light, pal.primary], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.65)
        let pawLift: CGFloat = args.typing ? (args.rightPaw ? -12 : -4) : (args.walking ? 0 : -6)
        drawQuadrupedLimb(ctx, hip: CGPoint(x: 108, y: 124), knee: CGPoint(x: 114 - gait * 5, y: 142 + pawLift * 0.5), foot: CGPoint(x: 120 - gait * 8, y: 162 + pawLift), rHip: 6.4, rKnee: 4.1, rFoot: 3.5, colors: [pal.light, pal.primary], hoofColor: pal.belly, style: st, ink: pal.ink, shadowDepth: 0.65)

        ctx.saveGState()
        ctx.translateBy(x: 122, y: 84 + breathe * 0.5)
        ctx.rotate(by: CGFloat(sin(args.phase * 1.1) * 0.04) + (args.posture == .signatureE ? -0.18 : 0.0))
        drawDogHead(ctx, args: args, pineDark: pineDark)
        if args.posture == .signatureC {
            // Crisp white bone held in mouth
            let bone = CGPath(roundedRect: CGRect(x: 24, y: 9, width: 16, height: 5), cornerWidth: 2, cornerHeight: 2, transform: nil)
            paintCut(ctx, path: bone, style: st, colors: [pal.belly, hex(0xE0D4BA)], start: CGPoint(x: 24, y: 9), end: CGPoint(x: 40, y: 14), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.8, shadowDepth: 0.3)
            fillOval(ctx, cx: 40, cy: 9, rx: 2.5, ry: 2.5, color: pal.belly)
            fillOval(ctx, cx: 40, cy: 14, rx: 2.5, ry: 2.5, color: pal.belly)
        }
        ctx.restoreGState()

        if !args.suppressGroundClouds {
            drawXuanCloud(ctx, cx: 118, cy: 166, scale: 0.50, style: st, alpha: 0.90)
        }
        ctx.restoreGState()
    }

    private static func drawDogHead(_ ctx: CGContext, args: ZodiacRenderArgs, pineDark: CGColor) {
        let pal = args.pal
        let st = args.style
        let earFar = CGMutablePath()
        earFar.move(to: CGPoint(x: 2, y: -16)); earFar.addCurve(to: CGPoint(x: 16, y: -36), control1: CGPoint(x: 4, y: -26), control2: CGPoint(x: 11, y: -33))
        earFar.addCurve(to: CGPoint(x: 16, y: -12), control1: CGPoint(x: 20, y: -28), control2: CGPoint(x: 19, y: -18)); earFar.closeSubpath()
        paintCut(ctx, path: earFar, style: st, colors: [pal.primary, pal.shade], start: CGPoint(x: 16, y: -36), end: CGPoint(x: 10, y: -12), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 0.95, shadowDepth: 0.45)

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -18, y: -6)); head.addCurve(to: CGPoint(x: 8, y: -22), control1: CGPoint(x: -14, y: -20), control2: CGPoint(x: -3, y: -23))
        head.addCurve(to: CGPoint(x: 24, y: -6), control1: CGPoint(x: 18, y: -20), control2: CGPoint(x: 22, y: -12))
        head.addCurve(to: CGPoint(x: 40, y: 2), control1: CGPoint(x: 31, y: -5), control2: CGPoint(x: 38, y: -2))
        head.addCurve(to: CGPoint(x: 34, y: 13), control1: CGPoint(x: 41, y: 7), control2: CGPoint(x: 39, y: 12))
        head.addCurve(to: CGPoint(x: 8, y: 19), control1: CGPoint(x: 26, y: 17), control2: CGPoint(x: 18, y: 20))
        head.addCurve(to: CGPoint(x: -18, y: -6), control1: CGPoint(x: -10, y: 19), control2: CGPoint(x: -22, y: 8)); head.closeSubpath()
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 8, y: -22), end: CGPoint(x: 8, y: 20), strokeColor: pal.ink.copy(alpha: 0.52), strokeWidth: 1.1, shadowDepth: 0.92)

        let earNear = CGMutablePath()
        earNear.move(to: CGPoint(x: -16, y: -12)); earNear.addCurve(to: CGPoint(x: -12, y: -38), control1: CGPoint(x: -20, y: -24), control2: CGPoint(x: -18, y: -34))
        earNear.addCurve(to: CGPoint(x: 0, y: -14), control1: CGPoint(x: -4, y: -32), control2: CGPoint(x: 0, y: -22)); earNear.closeSubpath()
        paintCut(ctx, path: earNear, style: st, colors: [pal.light, pal.primary], start: CGPoint(x: -12, y: -38), end: CGPoint(x: -8, y: -12), strokeColor: pal.ink.copy(alpha: 0.50), strokeWidth: 1.0, shadowDepth: 0.65)

        fillOval(ctx, cx: 38, cy: 1.5, rx: 3.0, ry: 2.3, color: pal.ink)
        drawEyeCornerScroll(ctx, x: 2, y: 1, scale: 0.85, pal: pal)
        if args.expression == .divine { drawForeheadDivineSeal(ctx, x: 8, y: -14, scale: 0.85, pal: pal) }
        drawGongbiAnimalEye(ctx, x: 11, y: -4, scale: 0.96, args: args, irisColor: pineDark)
    }

    // =========================================================================
    // 11. 亥猪 · 暖玉福禄瑞猪 (Full Multi-Posture: Sniff, Apple, Belly-Roll, Blessing, Bubble)
    // =========================================================================
    private static func drawZodiacPig(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let pal = args.pal
        let st = args.style
        let breathe = CGFloat(sin(args.phase * 1.25) * 1.8)
        let gait = args.walking ? CGFloat(sin(args.phase * 2.2)) : (args.lifted ? CGFloat(sin(args.phase * 5.0) * 1.1) : CGFloat(sin(args.phase * 1.1) * 0.2))
        let pineTeal = hex(0x2E5D5F)
        let pineDark = hex(0x1E4144)

        let isBellyRoll = (args.posture == .signatureC)
        let isSeated = (args.posture == .signatureE)
        let sleepDrop: CGFloat = args.sleeping ? 14.0 : 0.0

        ctx.saveGState()
        if isBellyRoll {
            ctx.translateBy(x: 96, y: 130); ctx.rotate(by: .pi + CGFloat(sin(args.phase * 2.4) * 0.14)); ctx.translateBy(x: -96, y: -130)
        } else if isSeated {
            ctx.translateBy(x: 96, y: 156); ctx.rotate(by: -0.22); ctx.translateBy(x: -96, y: -156)
        } else if args.sleeping {
            ctx.translateBy(x: 0, y: sleepDrop)
        }

        let tw = CGFloat(sin(args.phase * 2.0) * 3.0)
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 54, y: 120)); tail.addCurve(to: CGPoint(x: 34, y: 108 + tw), control1: CGPoint(x: 40, y: 122), control2: CGPoint(x: 32, y: 116))
        tail.addCurve(to: CGPoint(x: 44, y: 100 + tw), control1: CGPoint(x: 35, y: 101 + tw), control2: CGPoint(x: 42, y: 98 + tw))
        ctx.addPath(tail); ctx.setStrokeColor(pal.shade); ctx.setLineWidth(3.6); ctx.strokePath()
        ctx.addPath(tail); ctx.setStrokeColor(pal.gold.copy(alpha: 0.72) ?? pal.gold); ctx.setLineWidth(1.1); ctx.strokePath()

        if !args.suppressGroundClouds {
            drawXuanCloud(ctx, cx: 74, cy: 162 - sleepDrop, scale: 0.56, style: st, alpha: 0.86)
        }

        if !args.sleeping {
            drawQuadrupedLimb(ctx, hip: CGPoint(x: 72, y: 138), knee: CGPoint(x: 68 - gait * 4, y: 150), foot: CGPoint(x: 68 - gait * 6, y: 162), rHip: 6.4, rKnee: 4.5, rFoot: 3.6, colors: [pal.primary, pal.shade], hoofColor: hex(0x6C4E38), style: st, ink: pal.ink, shadowDepth: 0.45)
            drawQuadrupedLimb(ctx, hip: CGPoint(x: 116, y: 138), knee: CGPoint(x: 120 + gait * 4, y: 150), foot: CGPoint(x: 122 + gait * 6, y: 162), rHip: 6.2, rKnee: 4.4, rFoot: 3.6, colors: [pal.primary, pal.shade], hoofColor: hex(0x6C4E38), style: st, ink: pal.ink, shadowDepth: 0.45)
        }

        let body = CGMutablePath()
        body.move(to: CGPoint(x: 50, y: 124)); body.addCurve(to: CGPoint(x: 92, y: 94 + breathe * 0.6), control1: CGPoint(x: 52, y: 102), control2: CGPoint(x: 72, y: 92))
        body.addCurve(to: CGPoint(x: 134, y: 114 + breathe * 0.4), control1: CGPoint(x: 114, y: 96), control2: CGPoint(x: 130, y: 102))
        body.addCurve(to: CGPoint(x: 128, y: 146), control1: CGPoint(x: 140, y: 126), control2: CGPoint(x: 136, y: 140))
        body.addCurve(to: CGPoint(x: 60, y: 146), control1: CGPoint(x: 108, y: 154), control2: CGPoint(x: 76, y: 154))
        body.addCurve(to: CGPoint(x: 50, y: 124), control1: CGPoint(x: 52, y: 140), control2: CGPoint(x: 49, y: 132)); body.closeSubpath()
        paintCut(ctx, path: body, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 92, y: 94), end: CGPoint(x: 92, y: 152), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.1, shadowDepth: 0.95)

        let cape = CGMutablePath()
        cape.move(to: CGPoint(x: 68, y: 102 + breathe * 0.5)); cape.addCurve(to: CGPoint(x: 114, y: 102 + breathe * 0.5), control1: CGPoint(x: 82, y: 94 + breathe * 0.5), control2: CGPoint(x: 100, y: 94 + breathe * 0.5))
        cape.addCurve(to: CGPoint(x: 116, y: 128), control1: CGPoint(x: 118, y: 112), control2: CGPoint(x: 119, y: 122))
        cape.addQuadCurve(to: CGPoint(x: 102, y: 132), control: CGPoint(x: 110, y: 134)); cape.addQuadCurve(to: CGPoint(x: 88, y: 129), control: CGPoint(x: 95, y: 126))
        cape.addQuadCurve(to: CGPoint(x: 66, y: 128), control: CGPoint(x: 76, y: 134)); cape.addCurve(to: CGPoint(x: 68, y: 102 + breathe * 0.5), control1: CGPoint(x: 62, y: 120), control2: CGPoint(x: 64, y: 110)); cape.closeSubpath()
        paintCut(ctx, path: cape, style: st, colors: [hex(0x467E7A), pineTeal, pineDark], start: CGPoint(x: 92, y: 96), end: CGPoint(x: 92, y: 134), strokeColor: pal.gold.copy(alpha: 0.88), strokeWidth: 1.15, shadowDepth: 0.55)
        drawCloudScrollEmblem(ctx, cx: 91, cy: 115 + breathe * 0.4, scale: 0.86, pal: pal, alpha: 0.92)

        if !args.sleeping {
            drawQuadrupedLimb(ctx, hip: CGPoint(x: 64, y: 138), knee: CGPoint(x: 60 + gait * 4, y: 150), foot: CGPoint(x: 62 + gait * 6, y: 164), rHip: 6.8, rKnee: 4.8, rFoot: 3.8, colors: [pal.light, pal.primary], hoofColor: hex(0x6C4E38), style: st, ink: pal.ink, shadowDepth: 0.65)
            let pawLift: CGFloat = isSeated ? -14.0 : (args.typing ? (args.rightPaw ? -10 : -3) : (args.walking ? 0 : -4))
            drawQuadrupedLimb(ctx, hip: CGPoint(x: 108, y: 138), knee: CGPoint(x: 112 - gait * 4, y: 150 + pawLift * 0.5), foot: CGPoint(x: 116 - gait * 6, y: 164 + pawLift), rHip: 6.8, rKnee: 4.8, rFoot: 3.8, colors: [pal.light, pal.primary], hoofColor: hex(0x6C4E38), style: st, ink: pal.ink, shadowDepth: 0.65)
        }

        let headRot: CGFloat = (args.posture == .signatureA) ? 0.34 : (CGFloat(sin(args.phase * 1.1) * 0.04) + (args.sleeping ? 0.12 : 0))
        ctx.saveGState()
        ctx.translateBy(x: 128, y: 102 + breathe * 0.5 + (args.sleeping ? 10 : (args.posture == .signatureA ? 14 : 0)))
        ctx.rotate(by: headRot)

        let earFar = CGMutablePath()
        earFar.move(to: CGPoint(x: 2, y: -16)); earFar.addCurve(to: CGPoint(x: 20, y: -28), control1: CGPoint(x: 8, y: -26), control2: CGPoint(x: 15, y: -30))
        earFar.addCurve(to: CGPoint(x: 14, y: -10), control1: CGPoint(x: 24, y: -22), control2: CGPoint(x: 21, y: -13)); earFar.closeSubpath()
        paintCut(ctx, path: earFar, style: st, colors: [pal.primary, pal.shade], start: CGPoint(x: 12, y: -28), end: CGPoint(x: 12, y: -10), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.9, shadowDepth: 0.45)

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -20, y: -6)); head.addCurve(to: CGPoint(x: 6, y: -22), control1: CGPoint(x: -16, y: -20), control2: CGPoint(x: -4, y: -23))
        head.addCurve(to: CGPoint(x: 26, y: -4), control1: CGPoint(x: 18, y: -20), control2: CGPoint(x: 25, y: -12))
        head.addCurve(to: CGPoint(x: 22, y: 16), control1: CGPoint(x: 28, y: 6), control2: CGPoint(x: 27, y: 13))
        head.addCurve(to: CGPoint(x: -6, y: 20), control1: CGPoint(x: 12, y: 22), control2: CGPoint(x: 2, y: 22))
        head.addCurve(to: CGPoint(x: -20, y: -6), control1: CGPoint(x: -18, y: 16), control2: CGPoint(x: -23, y: 6)); head.closeSubpath()
        paintCut(ctx, path: head, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: 4, y: -22), end: CGPoint(x: 4, y: 21), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.1, shadowDepth: 0.92)

        let snout = CGMutablePath()
        snout.move(to: CGPoint(x: 20, y: -4)); snout.addCurve(to: CGPoint(x: 34, y: 2), control1: CGPoint(x: 27, y: -6), control2: CGPoint(x: 34, y: -3))
        snout.addCurve(to: CGPoint(x: 22, y: 10), control1: CGPoint(x: 35, y: 8), control2: CGPoint(x: 29, y: 11)); snout.addQuadCurve(to: CGPoint(x: 20, y: -4), control: CGPoint(x: 18, y: 3)); snout.closeSubpath()
        paintCut(ctx, path: snout, style: st, colors: [hex(0xF7DCD0), pal.light, pal.primary], start: CGPoint(x: 26, y: -5), end: CGPoint(x: 26, y: 10), strokeColor: pal.ink.copy(alpha: 0.45), strokeWidth: 0.95, shadowDepth: 0.45)
        fillOval(ctx, cx: 25.5, cy: 2.5, rx: 1.5, ry: 2.4, color: pal.shade, tilt: -0.1)
        fillOval(ctx, cx: 30.2, cy: 2.5, rx: 1.5, ry: 2.4, color: pal.shade, tilt: 0.1)

        let earNear = CGMutablePath()
        earNear.move(to: CGPoint(x: -10, y: -15)); earNear.addCurve(to: CGPoint(x: -30, y: -4), control1: CGPoint(x: -22, y: -23), control2: CGPoint(x: -31, y: -15))
        earNear.addCurve(to: CGPoint(x: -12, y: 4), control1: CGPoint(x: -28, y: 5), control2: CGPoint(x: -19, y: 7)); earNear.addQuadCurve(to: CGPoint(x: -10, y: -15), control: CGPoint(x: -8, y: -6)); earNear.closeSubpath()
        paintCut(ctx, path: earNear, style: st, colors: [pal.light, pal.primary, pal.shade], start: CGPoint(x: -22, y: -20), end: CGPoint(x: -14, y: 5), strokeColor: pal.ink.copy(alpha: 0.48), strokeWidth: 1.0, shadowDepth: 0.65)

        drawEyeCornerScroll(ctx, x: 0, y: -1, scale: 0.85, pal: pal)
        if args.expression == .divine { drawForeheadDivineSeal(ctx, x: 8, y: -14, scale: 0.85, pal: pal) }
        drawGongbiAnimalEye(ctx, x: 9, y: -4, scale: 0.96, args: args, irisColor: pineDark)

        // Sleeping breathing bubble at snout
        if args.sleeping {
            let bR = CGFloat(5.0 + sin(args.phase * 1.4) * 3.0)
            fillOval(ctx, cx: 38, cy: 4, rx: bR, ry: bR, color: hex(0xFFFDF2, 0.72))
            ctx.setStrokeColor(pal.gold.copy(alpha: 0.65) ?? pal.gold); ctx.setLineWidth(0.8)
            ctx.strokeEllipse(in: CGRect(x: 38 - bR, y: 4 - bR, width: bR * 2, height: bR * 2))
        }
        ctx.restoreGState()

        if !args.suppressGroundClouds {
            drawXuanCloud(ctx, cx: 118, cy: 165 - sleepDrop, scale: 0.52, style: st, alpha: 0.90)
        }
        if args.posture == .signatureA {
            // Gold-star green sprout
            drawGrassTuft(ctx, cx: 158, cy: 158, color: pineTeal)
            drawSparkleStars(ctx, points: [CGPoint(x: 158, y: 142)], phase: args.phase, color: pal.gold)
        } else if args.posture == .signatureB {
            let pCx: CGFloat = 152, pCy: CGFloat = 148
            let pers = CGPath(ellipseIn: CGRect(x: pCx - 7.5, y: pCy - 6, width: 15, height: 12), transform: nil)
            paintCut(ctx, path: pers, style: st, colors: [hex(0xF08B4B), pal.accent], start: CGPoint(x: pCx, y: pCy - 6), end: CGPoint(x: pCx, y: pCy + 6), strokeColor: pal.ink.copy(alpha: 0.42), strokeWidth: 0.8, shadowDepth: 0.4)
            fillOval(ctx, cx: pCx - 2.5, cy: pCy - 6, rx: 3.2, ry: 1.4, color: pineTeal, tilt: -0.3)
            fillOval(ctx, cx: pCx + 2.5, cy: pCy - 6, rx: 3.2, ry: 1.4, color: pineTeal, tilt: 0.3)
        }
        ctx.restoreGState()
    }
}
