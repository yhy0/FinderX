import CoreGraphics
import Foundation

/// Shared coloured-ink entrance/exit. The optical highlight and ink bloom are
/// drawn only inside the pet canvas; no desktop capture, private glass API,
/// external window, texture readback or per-frame blur. The species is still
/// rendered by its original semantic state machine.
struct InkSpiritStage: Equatable {
    let presence: CGFloat
    let reveal: CGFloat
    let bloom: CGFloat
    let bodyScale: CGFloat
    let lift: CGFloat

    init?(state: PixelPetState) {
        let raw: Double
        switch state {
        case .stageEntrance(let p): raw = p
        case .stageExit(let p): raw = 1 - p
        default: return nil
        }
        let t = CGFloat(raw.isFinite ? max(0, min(1, raw)) : 0)
        presence = t
        let u = max(0, min(1, (t - 0.11) / 0.89))
        reveal = u * u * (3 - 2 * u)
        let envelope = sin(.pi * t)
        bloom = max(0, envelope)
        bodyScale = 0.11 + 0.89 * reveal
        lift = -7 * bloom
    }

    static func pigment(_ theme: PixelPetTheme) -> (UInt32, UInt32) {
        switch theme {
        case .zodiacRat: return (0x325A64, 0x9BC8BB) // indigo / moonstone
        case .zodiacOx: return (0x447D74, 0xC2A778) // earth ochre / antique brass
        case .zodiacTiger: return (0x9D502B, 0xEBC575) // ochre / gamboge
        case .zodiacRabbit: return (0x627D87, 0xE9DBD2) // moon-white / slate jade
        case .zodiacDragon: return (0x255752, 0x9CC6AC) // celadon / stone green
        case .zodiacSnake: return (0x225C52, 0x73A88A) // malachite / jade
        case .zodiacHorse: return (0x8C352D, 0xD89572) // cinnabar / warm clay
        case .zodiacGoat: return (0x7E8671, 0xE4D6B8) // pale jade / cream
        case .zodiacMonkey: return (0x655148, 0xD2A66C) // sepia / gold
        case .zodiacRooster: return (0x324D58, 0xCB5746) // stone blue / cinnabar
        case .zodiacDog: return (0x77513A, 0xE1B47A) // tawny / ochre
        case .zodiacPig: return (0x87595A, 0xD9AF9A) // lotus root / lacquer
        }
    }

    func drawBack(_ ctx: CGContext, theme: PixelPetTheme) {
        let (dark, light) = Self.pigment(theme)
        let puddleOpacity = 1 - reveal
        let cx: CGFloat = 100
        let cy: CGFloat = 153
        // The same anchored ink body changes from a compact bead to an
        // asymmetric horizontal capillary wash as the spirit emerges.
        let spread = 10 + 46 * bloom
        let height = 15 - 7 * bloom
        let path = CGMutablePath()
        path.move(to: CGPoint(x: cx - spread, y: cy))
        path.addCurve(to: CGPoint(x: cx, y: cy-height), control1: CGPoint(x: cx-spread, y: cy-height*0.72), control2: CGPoint(x: cx-spread*0.43, y: cy-height))
        path.addCurve(to: CGPoint(x: cx+spread, y: cy-1), control1: CGPoint(x: cx+spread*0.58, y: cy-height), control2: CGPoint(x: cx+spread*0.98, y: cy-height*0.59))
        path.addCurve(to: CGPoint(x: cx-spread, y: cy), control1: CGPoint(x: cx+spread*0.53, y: cy+height*0.92), control2: CGPoint(x: cx-spread*0.61, y: cy+height*0.90))
        path.closeSubpath()
        if puddleOpacity > 0.002 {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            if let gradient = CGGradient(colorsSpace: StorybookPetRenderer.colorSpace,
                                         colors: [StorybookPetRenderer.hex(light, puddleOpacity * 0.72),
                                                  StorybookPetRenderer.hex(dark, puddleOpacity * 0.96),
                                                  StorybookPetRenderer.hex(dark, puddleOpacity * 0.12)] as CFArray,
                                         locations: [0, 0.43, 1]) {
                ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: cx-spread*0.23, y: cy-height*0.42),
                                       startRadius: 0, endCenter: CGPoint(x: cx, y: cy), endRadius: spread,
                                       options: [.drawsAfterEndLocation])
            }
            ctx.restoreGState()
        }

        // Two soft pigment veins, a thin glass-reflection accent, no particle
        // cloud. Their envelopes are zero at the fully resolved endpoint.
        if bloom > 0.001 {
            for i in 0..<2 {
                let sign: CGFloat = i == 0 ? -1 : 1
                let ribbon = CGMutablePath()
                ribbon.move(to: CGPoint(x: cx, y: cy))
                ribbon.addQuadCurve(to: CGPoint(x: cx + sign*(20+42*bloom), y: cy-11-21*bloom),
                                    control: CGPoint(x: cx + sign*31*bloom, y: cy+9))
                ctx.addPath(ribbon)
                ctx.setStrokeColor(StorybookPetRenderer.hex(i == 0 ? dark : light, 0.30*bloom))
                ctx.setLineWidth(i == 0 ? 2.1 : 1.15)
                ctx.strokePath()
            }
        }
        let rising = max(0, min(1, (presence - 0.20) / 0.65))
        let tetherAlpha = sin(.pi * rising) * 0.44
        if tetherAlpha > 0.001 {
            // Pigment climbs from its pool into the forming silhouette, then
            // tapers away. Filled brush shapes have a pointed wet edge.
            for i in 0..<3 {
                let f = CGFloat(i) - 1
                let height: CGFloat = (42 + f * 10) * rising
                let end = CGPoint(x: cx + (f * 20 + 7) * rising, y: cy-height)
                let stem = CGMutablePath()
                stem.move(to: CGPoint(x: cx + f*6 - 3, y: cy))
                stem.addCurve(to: end, control1: CGPoint(x: cx-f*9, y: cy-height*0.38),
                              control2: CGPoint(x: end.x+f*10, y: end.y+height*0.25))
                stem.addCurve(to: CGPoint(x: cx + f*6 + 3, y: cy), control1: CGPoint(x: end.x+f*13, y: end.y+height*0.31),
                              control2: CGPoint(x: cx-f*6+5, y: cy-height*0.40))
                stem.closeSubpath()
                ctx.addPath(stem)
                ctx.setFillColor(StorybookPetRenderer.hex(i == 1 ? dark : light, tetherAlpha * (i == 1 ? 0.85 : 0.55)))
                ctx.fillPath()
            }
        }
        if puddleOpacity > 0.002 {
            let highlight = CGMutablePath()
            highlight.move(to: CGPoint(x: cx-spread*0.65, y: cy-height*0.36))
            highlight.addQuadCurve(to: CGPoint(x: cx+spread*0.21, y: cy-height*0.63),
                                   control: CGPoint(x: cx-spread*0.18, y: cy-height*0.83))
            ctx.addPath(highlight)
            ctx.setLineWidth(1.2)
            ctx.setStrokeColor(StorybookPetRenderer.hex(0xFFFFFF, puddleOpacity*0.69))
            ctx.strokePath()
        }
    }

    func beginBody(_ ctx: CGContext) {
        ctx.saveGState()
        ctx.setAlpha(pow(reveal, 0.58))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.translateBy(x: 100, y: 151 + lift)
        ctx.scaleBy(x: bodyScale, y: bodyScale)
        ctx.translateBy(x: -100, y: -151)
    }
}


extension StorybookPetRenderer {
    /// Keep a small pictorial ground contact in the same mineral pigment as
    /// the animal, rather than twelve identical opaque cloud pedestals.
    static func drawInkSpiritGround(_ ctx: CGContext, theme: PixelPetTheme, phase: Double, celestial: Bool) {
        let (dark, light) = InkSpiritStage.pigment(theme)
        let alpha: CGFloat = celestial ? 0.26 : 0.17
        let width: CGFloat = celestial ? 58 : 43
        let y: CGFloat = 168
        let wash = CGMutablePath()
        wash.move(to: CGPoint(x: 100-width,y:y))
        wash.addCurve(to: CGPoint(x: 100+width,y:y-1), control1: CGPoint(x: 79,y:y-8), control2: CGPoint(x: 125,y:y-6))
        wash.addCurve(to: CGPoint(x: 100-width,y:y), control1: CGPoint(x: 121,y:y+7), control2: CGPoint(x: 72,y:y+4))
        wash.closeSubpath()
        ctx.saveGState()
        ctx.addPath(wash)
        ctx.clip()
        if let grad = CGGradient(colorsSpace:colorSpace,colors:[hex(dark,alpha),hex(light,alpha*0.22),hex(light,0)] as CFArray,locations:[0,0.60,1]) {
            ctx.drawRadialGradient(grad,startCenter:CGPoint(x:100,y:y-1),startRadius:0,endCenter:CGPoint(x:100,y:y),endRadius:width,options:[.drawsAfterEndLocation])
        }
        ctx.restoreGState()
        let accent = CGMutablePath()
        accent.move(to: CGPoint(x: 100-width*0.57,y:y+0.5))
        accent.addQuadCurve(to: CGPoint(x: 100+width*0.52,y:y-0.7),control:CGPoint(x:96,y:y+2.7))
        ctx.addPath(accent); ctx.setLineWidth(0.68); ctx.setStrokeColor(hex(dark,alpha*0.75)); ctx.strokePath()
    }
}
