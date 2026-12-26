import CoreGraphics
import Foundation

// Three independently drawn mineral-ink animals. Gradients are cached, and
// each pigment wash is a handful of Bézier paths: no raster filters, shadows,
// random per-frame speckling or additional render passes.
private enum InkSGM {
    static let space = CGColorSpaceCreateDeviceRGB()
    static func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }
    static let ink = color(0x263A3B)
    static let deepInk = color(0x192C30)
    static let brownInk = color(0x432E2B)
    static let cream = color(0xF6ECD7)
    static let gold = color(0xD7B46C)
    static let cinnabar = color(0xA94937)
    static let jade = color(0x3F7B72)
    static let paleJade = color(0xCEE0CC)
    static let indigo = color(0x334D58)

    static func gradient(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> CGGradient {
        CGGradient(colorsSpace: space, colors: [color(a), color(b), color(c)] as CFArray,
                   locations: [0, 0.52, 1])!
    }
    static let snake = gradient(0xC1D7BC, 0x579487, 0x294F53)
    static let snakeDeep = gradient(0x67978A, 0x3C746C, 0x27484B)
    static let snakeBelly = gradient(0xF6ECD0, 0xD7D9B4, 0x8FAA96)
    static let wool = gradient(0xFFF4DB, 0xE5D1AE, 0x9FABA0)
    static let fleeceShade = gradient(0xE2DFCB, 0xB8C3AF, 0x667B77)
    static let goatFace = gradient(0xF5E2BD, 0xC9B99A, 0x889B93)
    static let horn = gradient(0xF1DDA0, 0xC09B56, 0x77684D)
    static let monkey = gradient(0xE6BE80, 0xB87C4F, 0x765042)
    static let monkeyDeep = gradient(0xB97D50, 0x805344, 0x503B39)
    static let face = gradient(0xF9E4BA, 0xE4C195, 0xB98972)
    static let fruit = gradient(0xF8E5AC, 0xE7BD69, 0x9E873E)

    static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// Compact cubic path notation. Initial xy, then pairs of two controls +
    /// destination. Every shape is individually drawn; no generic animal mesh.
    static func path(_ a: [CGFloat], closed: Bool = true) -> CGPath {
        let result = CGMutablePath()
        guard a.count >= 2 else { return result }
        result.move(to: p(a[0], a[1]))
        var i = 2
        while i + 5 < a.count {
            result.addCurve(to: p(a[i+4], a[i+5]), control1: p(a[i], a[i+1]), control2: p(a[i+2], a[i+3]))
            i += 6
        }
        if closed { result.closeSubpath() }
        return result
    }

    static func wash(_ ctx: CGContext, _ shape: CGPath, _ gradient: CGGradient,
                     _ from: CGPoint, _ to: CGPoint, edge: CGColor? = nil, width: CGFloat = 0.85) {
        ctx.saveGState()
        ctx.addPath(shape); ctx.clip()
        ctx.drawLinearGradient(gradient, start: from, end: to,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
        if let edge {
            ctx.addPath(shape); ctx.setStrokeColor(edge); ctx.setLineWidth(width); ctx.strokePath()
        }
    }

    static func fill(_ ctx: CGContext, _ shape: CGPath, _ color: CGColor) {
        ctx.setFillColor(color); ctx.addPath(shape); ctx.fillPath()
    }

    static func brush(_ ctx: CGContext, _ a: [CGFloat], _ pigment: CGColor, _ width: CGFloat) {
        ctx.addPath(path(a, closed: false))
        ctx.setStrokeColor(pigment); ctx.setLineWidth(width); ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.strokePath()
    }

    static func oval(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ pigment: CGColor) {
        ctx.setFillColor(pigment); ctx.fillEllipse(in: CGRect(x: x-rx, y: y-ry, width: 2*rx, height: 2*ry))
    }

    /// Variable-width, tangent-following brush ribbon. Smooth cubic edges
    /// give limbs, tails, and serpentine movement an organic tapered contour.
    static func ribbon(_ points: [CGPoint], _ radii: [CGFloat]) -> CGPath {
        guard points.count >= 2, points.count == radii.count else { return CGMutablePath() }
        var near: [CGPoint] = [], far: [CGPoint] = []
        near.reserveCapacity(points.count); far.reserveCapacity(points.count)
        for i in points.indices {
            let before = points[max(0, i-1)], after = points[min(points.count-1, i+1)]
            let dx = after.x - before.x, dy = after.y - before.y
            let length = max(0.001, hypot(dx, dy))
            let n = p(-dy/length*radii[i], dx/length*radii[i])
            near.append(p(points[i].x+n.x, points[i].y+n.y))
            far.append(p(points[i].x-n.x, points[i].y-n.y))
        }
        let contour = near + far.reversed()
        let result = CGMutablePath()
        result.move(to: contour[0])
        for i in contour.indices {
            let count = contour.count
            let a = contour[(i+count-1)%count], b = contour[i]
            let c = contour[(i+1)%count], d = contour[(i+2)%count]
            result.addCurve(to: c, control1: p(b.x+(c.x-a.x)*0.135,b.y+(c.y-a.y)*0.135),
                            control2: p(c.x-(d.x-b.x)*0.135,c.y-(d.y-b.y)*0.135))
        }
        result.closeSubpath()
        return result
    }

    static func limb(_ ctx: CGContext, _ points: [CGPoint], _ radii: [CGFloat],
                     _ gradient: CGGradient, edge: CGColor, width: CGFloat = 0.75) {
        guard let first = points.first, let last = points.last else { return }
        wash(ctx, ribbon(points, radii), gradient, first, last, edge: edge, width: width)
    }

    static func animalEye(_ ctx: CGContext, x: CGFloat, y: CGFloat, closed: Bool, fierce: Bool,
                          pigment: CGColor = deepInk, warm: Bool = false, reptile: Bool = false) {
        if closed {
            brush(ctx, [x-4,y, x-1,y+3,x+3,y+3,x+6,y-0.7], pigment, 1.6)
            return
        }
        let eyelid: CGFloat = fierce ? 2.0 : -0.9
        let shape = path([x-4.8,y, x-2.8,y-3.7+eyelid,x+2.7,y-4.1,x+6,y-1.0,
                          x+3.4,y+3.4,x-2.0,y+4.1,x-4.8,y])
        fill(ctx, shape, warm ? color(0xF3DA9A) : cream)
        ctx.saveGState(); ctx.addPath(shape); ctx.clip()
        oval(ctx,x+0.9,y, reptile ? 2.0 : 2.5,3.2, warm ? color(0xB18B44) : color(0x5A6B61))
        oval(ctx,x+1.2,y, reptile ? 0.8 : 1.8,2.8,pigment)
        oval(ctx,x+0.3,y-1.2,0.8,0.9,cream)
        ctx.restoreGState()
        brush(ctx,[x-4.8,y, x-2.8,y-3.7+eyelid,x+2.7,y-4.1,x+6,y-1.0],pigment,1.4)
    }
}

extension StorybookPetRenderer {
    // MARK: 巳蛇 · 碧游 — celadon wash, gilt eyes, quiet serpentine rhythm

    static func drawInkSnake(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        typealias I = InkSGM
        let p = I.p
        let breath = CGFloat(sin(args.phase * 1.15)) * 1.9
        let swim = CGFloat(sin(args.phase * (args.walking ? 3.0 : 1.55))) * (args.walking ? 8 : 3)
        let lift = args.lifted ? CGFloat(sin(args.phase * 4)) * 6 : 0
        let stretching = args.walking || args.posture == .signatureC
        let sleeping = args.sleeping
        let poised = args.posture == .signatureA || args.posture == .signatureE
        let side = stretching ? CGFloat(8) : 0

        ctx.saveGState()
        defer { ctx.restoreGState() }
        // Rear taper curls into the first, broad turn. The open negative
        // center and overlapping coils make the anatomy readable from afar.
        let tail = I.path([30-side,125+swim*0.45,
                           15,130+swim*0.5,15,145+swim,35,151,
                           58,160,97,157,121,149,
                           141,142,151,128,142,120,
                           131,112,108,116,91,125+swim*0.15,
                           72,137,46,143,34,137,
                           27,133,28,128,30-side,125+swim*0.45])
        I.wash(ctx,tail,I.snakeDeep,p(41,120),p(95,158),edge:I.color(0x264F51,0.72),width:0.9)
        I.brush(ctx,[26,140,37,147,61,149,82,147],I.color(0xC2D7B7,0.67),1.9)

        let head: CGPoint
        let neck: [CGPoint]
        if sleeping {
            head = p(142,131+breath*0.35)
            neck = [p(110,140),p(122,134),p(132,126),p(142,125),p(144,129),head]
        } else if stretching {
            head = p((args.typing || args.happy || args.posture == .signatureB) ? 144 : 153,95+swim*0.45+lift)
            neck = [p(111,137),p(133,126),p(126,110+swim*0.4),p(110,98+swim*0.5),p(129,89+swim*0.3),head]
        } else {
            let y: CGFloat = (poised ? 55 : 72) + breath + lift
            head = p(138 + swim*0.45,y)
            neck = [p(116,137),p(137,122),p(129,105),p(111+swim*0.4,88),p(117+swim*0.5,y+8),head]
        }
        // One long sculpted brush follows every bend, instead of stretching
        // circular segments or bouncing the whole snake as a rigid sprite.
        I.limb(ctx,neck,[12,12.4,11,9.6,8.2,7.5],I.snake,
               edge:I.color(0x294B4D,0.78),width:1.0)
        if !sleeping {
            let n = neck
            let belly = I.ribbon([p(n[1].x+5,n[1].y-1),p(n[2].x+6,n[2].y-1),
                                  p(n[3].x+5,n[3].y+1),p(n[4].x+6,n[4].y+4),
                                  p(head.x-5,head.y+5)], [1.4,4.6,4.9,4.1,1.5])
            I.wash(ctx,belly,I.snakeBelly,p(head.x,head.y),p(n[1].x,n[1].y))
            // Sparse transverse ink accents on the pale ventral scales.
            let short = [n[2],n[3],n[4]]
            for (index,q) in short.enumerated() {
                let taper = CGFloat(5-index)
                I.brush(ctx,[q.x+2,q.y-1, q.x+4,q.y+taper*0.1,
                             q.x+7,q.y+taper*0.6,q.x+9,q.y+taper*0.5],I.color(0x47675E,0.58),0.9)
            }
        }
        // Front coil overlaps the neck base, with pale-edge pigment pooling.
        let front = I.path([138,126, 152,130,145,144,126,150,
                            105,158,63,158,47-side*0.6,147,
                            34-side*0.3,136,48-side*0.3,122,72,121+swim*0.15,
                            91,119+swim*0.2,111,127,111,134,
                            109,138,102,136,96,134,
                            83,129,66,130,59,137,
                            57,142,70,145,91,143,
                            112,142,132,132,138,126])
        I.wash(ctx,front,I.snake,p(79,121),p(83,159),edge:I.color(0x2F5452,0.79),width:0.95)
        I.brush(ctx,[47-side*0.4,134,58,124,84,123,94,129],I.color(0xE4E2BE,0.85),2.1)
        I.brush(ctx,[48,145,65,151,93,151,114,146],I.color(0x2C625E,0.72),2.05)
        // Wet pigment pools toward the lower belly while the upper crest
        // remains a broken, pale dry-brush stroke.
        I.fill(ctx,I.path([61,147,75,151,100,150,118,144, 105,153,81,155,66,151, 63,150,61,149,61,147]),I.color(0x244F4B,0.21))
        // Scale marks are a few deliberate broken strokes rather than a
        // repeating fishnet; the silhouette does most of the visual work.
        for k in 0..<4 {
            let x = 69 + CGFloat(k)*10, y = 139 + CGFloat((k+1)%2)*2
            I.brush(ctx,[x-3,y, x-1,y-2,x+1,y-2,x+3,y],I.color(0xDAE6C9,0.64),0.9)
        }

        ctx.saveGState()
        ctx.translateBy(x: head.x, y: head.y)
        let angle: CGFloat = sleeping ? 0.11 : (args.scanning ? -0.14 : CGFloat(sin(args.phase*1.25))*0.055)
        ctx.rotate(by: angle)
        // Wedge-shaped reptilian head, broad temple and tapering rounded jaw.
        let skull = I.path([-14,-7, -11,-17,5,-19,17,-14,
                            26,-12,33,-6,34,1,
                            35,7,25,12,11,12,
                            1,12,-9,9,-14,5,
                            -18,1,-18,-4,-14,-7])
        I.wash(ctx,skull,I.snake,p(3,-16),p(10,13),edge:I.color(0x25494A,0.83),width:1.1)
        let jaw = I.path([-3,4, 8,5,21,0,31,2, 32,6,26,10,16,10, 9,11,2,9,-3,4])
        I.wash(ctx,jaw,I.snakeBelly,p(15,2),p(15,12))
        I.brush(ctx,[3,6, 12,8,23,5,31,5],I.color(0x2C5552,0.9),1.25)
        I.brush(ctx,[-8,-9, -4,-13,3,-15,8,-14],I.color(0xE4E3C4,0.89),2.0)
        I.animalEye(ctx,x:12,y:-6,closed:sleeping || args.blink,
                    fierce:args.expression == .fierce,warm:true,reptile:true)
        I.oval(ctx,27,-1.8,1.15,0.8,I.deepInk)
        I.fill(ctx,I.path([3,-13, 7,-17,9,-17,11,-13, 9,-9,7,-9,3,-13]),I.gold)
        if args.posture == .signatureB || args.typing || args.happy {
            let flick = 6 + CGFloat(max(0,sin(args.phase*5.6)))*8
            if !sleeping {
                I.brush(ctx,[32,6, 35,6,36+flick*0.5,7,33+flick,7],I.cinnabar,1.55)
                I.brush(ctx,[33+flick,7, 35+flick,7,36+flick,5,37+flick,4],I.cinnabar,1.0)
                I.brush(ctx,[33+flick,7, 35+flick,7,36+flick,9,37+flick,10],I.cinnabar,1.0)
            }
        }
        ctx.restoreGState()
    }

    // MARK: 未羊 · 云岫 — ivory fleece, mineral-blue shade, gold ibex horns

    private static func inkGoatHoof(_ ctx: CGContext, _ ankle: CGPoint, _ foot: CGPoint, far: Bool) {
        typealias I = InkSGM
        let x = foot.x, y = foot.y
        let hoof = I.path([ankle.x-3,ankle.y-1, ankle.x-3,ankle.y+4,x-5,y-5,x-4,y-1,
                           x-3,y+2,x+3,y+2,x+5,y,
                           x+5,y-4,ankle.x+3,ankle.y+2,ankle.x+3,ankle.y-1,
                           ankle.x+1,ankle.y-2,ankle.x-2,ankle.y-2,ankle.x-3,ankle.y-1])
        I.fill(ctx,hoof,far ? I.color(0x65756D) : I.color(0x394C4D))
        I.brush(ctx,[x+0.5,y-2,x+0.5,y-1,x+0.6,y,x+0.7,y+0.5],I.color(0xD7C69C,0.68),0.9)
    }

    private static func inkGoatLeg(_ ctx: CGContext, hip: CGPoint, knee: CGPoint, ankle: CGPoint,
                                   foot: CGPoint, far: Bool) {
        typealias I = InkSGM
        I.limb(ctx,[hip,knee,ankle],[7.2,4.1,2.7],far ? I.fleeceShade : I.goatFace,
               edge:I.color(0x61746D,0.54),width:0.8)
        inkGoatHoof(ctx,ankle,foot,far:far)
    }

    private static func inkGoatHead(_ ctx: CGContext, _ args: ZodiacRenderArgs, grazing: Bool) {
        typealias I = InkSGM
        let p = I.p
        // Far horn and ear. Horns grow backwards from the skull — curved,
        // tapered mineral-gold silhouettes, not detached spirals.
        let farHorn = I.path([7,-10, 15,-16,17,-27,11,-35,
                              18,-35,24,-26,22,-19,
                              22,-10,17,-3,11,-2,
                              8,-4,6,-7,7,-10])
        I.wash(ctx,farHorn,I.horn,p(11,-36),p(17,-5),edge:I.color(0x75664D,0.76))
        let farEar = I.path([6,-2, 18,-7,21,-3,24,3,
                             21,9,13,8,7,4, 4,2,4,0,6,-2])
        I.wash(ctx,farEar,I.fleeceShade,p(19,-5),p(11,7))
        // Narrow bridge, small tapering muzzle and distinct cheek — a
        // mountain goat rather than the old oversized round plush head.
        let head = I.path([-10,-15, -1,-17,9,-13,15,-6,
                           20,0,20,7,27,13,
                           29,19,25,23,20,24,
                           7,28,1,22,-3,13,
                           -9,7,-15,-3,-10,-15])
        I.wash(ctx,head,I.goatFace,p(1,-15),p(19,25),edge:I.color(0x5C7069,0.86),width:0.95)
        let ear = I.path([-5,-3, -19,-12,-24,-4,-27,1,
                          -21,9,-11,9,-3,4,
                          -1,1,-3,-1,-5,-3])
        I.wash(ctx,ear,I.wool,p(-20,-5),p(-6,7),edge:I.color(0x61766E,0.70))
        I.fill(ctx,I.path([-7,2,-15,-5,-21,-3,-23,1,-17,5,-11,5,-7,2]),I.color(0xA97767,0.60))
        let nearHorn = I.path([-7,-10, -18,-16,-27,-31,-18,-40,
                               -12,-47,1,-47,4,-40,
                               -7,-43,-15,-35,-12,-28,
                               -10,-22,-1,-18,1,-14,
                               2,-8,-2,-5,-7,-10])
        I.wash(ctx,nearHorn,I.horn,p(-17,-42),p(-3,-10),edge:I.color(0x746348,0.88),width:0.95)
        I.brush(ctx,[-15,-29,-13,-30,-10,-29,-9,-27],I.color(0x776546,0.60),1.1)
        I.brush(ctx,[-12,-21,-9,-23,-6,-21,-5,-19],I.color(0x776546,0.62),1.0)
        I.brush(ctx,[-7,-13,-5,-15,-2,-14,-1,-13],I.color(0xF9E8B4,0.84),1.3)
        // Chin tuft is narrow and softly brushed.
        let beard = I.path([4,18, 9,22,13,24,15,25,
                            10,29,9,35,4,36,
                            5,30,2,26,4,18])
        I.wash(ctx,beard,I.fleeceShade,p(7,19),p(8,37))
        I.animalEye(ctx,x:9,y:2,closed:args.sleeping || args.blink || grazing,
                    fierce:args.expression == .fierce,pigment:I.deepInk,warm:true)
        I.oval(ctx,22,15,1.6,1.0,I.deepInk)
        I.brush(ctx,[15,19,19,21,24,20,26,18],I.color(0x53645D,0.81),1.15)
        I.brush(ctx,[-2,-11,1,-13,5,-12,7,-9],I.color(0xFAEACD,0.92),1.8)
    }

    static func drawInkGoat(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        typealias I = InkSGM
        let p = I.p
        let breath = CGFloat(sin(args.phase*1.25))*1.7
        let gait = args.walking ? CGFloat(sin(args.phase*3.0))*8 :
            (args.lifted ? CGFloat(sin(args.phase*4.6))*4 : 0)
        let grazing = args.posture == .signatureA || args.cleaning
        let spring = args.posture == .signatureB || args.posture == .signatureD || args.lifted
        let shaking = args.posture == .signatureC
        let resting = args.sleeping
        let bodyY: CGFloat = resting ? 20 : (spring ? -3.5 : 0)
        let bounce: CGFloat = shaking ? CGFloat(sin(args.phase*7))*1.3 : breath
        let dy = bodyY + bounce*0.4
        ctx.saveGState(); defer { ctx.restoreGState() }

        // The raised, tapered goat tail flicks separately from the shoulders.
        let tail = I.path([49,105+dy, 36,96+dy,28,89+dy+gait*0.35,35,85+dy,
                           45,88+dy,52,93+dy,55,103+dy,
                           54,106+dy,51,107+dy,49,105+dy])
        I.wash(ctx,tail,I.fleeceShade,p(36,84+dy),p(53,110+dy),edge:I.color(0x74877B,0.6))
        if resting {
            // Folded legs, hooves just beyond the sheep's haunch.
            inkGoatLeg(ctx,hip:p(71,141),knee:p(50,149),ankle:p(70,157),foot:p(77,161),far:true)
            inkGoatLeg(ctx,hip:p(116,140),knee:p(129,149),ankle:p(116,157),foot:p(110,161),far:true)
        } else {
            let air: CGFloat = spring ? 8 : 0
            inkGoatLeg(ctx,hip:p(66,126+dy),knee:p(59-gait*0.4,143-air*0.4),
                       ankle:p(61-gait*0.7,158-air-abs(gait)*0.25),foot:p(62-gait*0.7,163-air-abs(gait)*0.25),far:true)
            inkGoatLeg(ctx,hip:p(118,124+dy),knee:p(125+gait*0.5,142-air*0.6),
                       ankle:p(121+gait*0.9,158-air-abs(gait)*0.18),foot:p(123+gait*0.9,163-air-abs(gait)*0.18),far:true)
        }
        // Weight-bearing haunch, long chest, scalloped brush breaks rather than
        // dozens of mechanical circles. Mineral gray-green pools underneath.
        let body = I.path([40,117+dy, 36,108+dy,40,99+dy,48,96+dy,
                           47,88+dy,58,83+dy,69,88+dy,
                           80,80+dy,94,82+dy,104,87+dy,
                           114,83+dy,125,91+dy,130,101+dy,
                           140,105+dy,140,115+dy,132,122+dy,
                           135,132+dy,124,142+dy,113,140+dy,
                           104,148+dy,89,144+dy,84,143+dy,
                           73,148+dy,57,142+dy,54,137+dy,
                           43,136+dy,37,128+dy,40,117+dy])
        I.wash(ctx,body,I.wool,p(83,85+dy),p(88,149+dy),edge:I.color(0x5E7770,0.67),width:0.95)
        let lowWash = I.path([45,122+dy, 60,132+dy,76,127+dy,90,132+dy,
                              106,137+dy,117,126+dy,133,121+dy,
                              130,134+dy,119,141+dy,111,139+dy,
                              95,149+dy,62,144+dy,53,137+dy,
                              48,133+dy,44,129+dy,45,122+dy])
        I.fill(ctx,lowWash,I.color(0x587971,0.19))
        // Three carefully spaced dry-brush curls define fleece volume.
        for (x,y,k) in [(59.0,107.0,0.8),(83.0,100.0,1.0),(106.0,108.0,0.86)] as [(CGFloat,CGFloat,CGFloat)] {
            I.brush(ctx,[x-6*k,y+dy+1,x-7*k,y+dy-7*k,x+5*k,y+dy-9*k,x+7*k,y+dy-2*k,
                         x+8*k,y+dy+4*k,x+1*k,y+dy+6*k,x-1*k,y+dy+1*k],
                    I.color(0x84998B,0.68),1.35)
        }
        I.brush(ctx,[48,100+dy,55,93+dy,65,94+dy,72,95+dy],I.color(0xFFF5DC,0.9),2.4)
        I.brush(ctx,[91,90+dy,101,89+dy,110,93+dy,116,96+dy],I.color(0xFFF5DC,0.88),2.15)
        I.brush(ctx,[55,134+dy,62,140+dy,74,141+dy,79,139+dy],I.color(0x607D72,0.40),1.7)
        I.brush(ctx,[95,135+dy,101,140+dy,110,140+dy,116,136+dy],I.color(0x607D72,0.45),1.4)

        if resting {
            inkGoatLeg(ctx,hip:p(61,144),knee:p(48,152),ankle:p(75,157),foot:p(83,161),far:false)
            inkGoatLeg(ctx,hip:p(113,142),knee:p(134,151),ankle:p(126,158),foot:p(116,161),far:false)
        } else {
            let frontAir: CGFloat = spring ? 15 : abs(gait)*0.45
            inkGoatLeg(ctx,hip:p(57,127+dy),knee:p(57+gait*0.5,143),
                       ankle:p(60+gait,158-abs(gait)*0.3),foot:p(62+gait,163-abs(gait)*0.3),far:false)
            inkGoatLeg(ctx,hip:p(116,127+dy),knee:p(111-gait*0.55+(spring ? 11:0),143-frontAir*0.45),
                       ankle:p(116-gait,158-frontAir),foot:p(119-gait,163-frontAir),far:false)
        }

        // Elegant neck rises from the shoulder and turns into the muzzle.
        let head = resting ? p(128,130+breath*0.3) :
            p(129+(grazing ? 5:0),grazing ? 107+bounce :
                (args.posture == .signatureD ? 96+bounce : (args.posture == .signatureE ? 85+bounce : 88+bounce)))
        let neck = I.path([111,111+dy, 107,98+dy,113,head.y+9,head.x-9,head.y-5,
                           head.x+7,head.y-10,head.x+13,head.y+7,head.x+5,head.y+19,
                           132,head.y+27,129,125+dy,119,127+dy,
                           112,128+dy,105,123+dy,111,111+dy])
        I.wash(ctx,neck,I.wool,p(head.x-7,head.y),p(120,129+dy),edge:I.color(0x617A71,0.58),width:0.8)
        // A narrow celadon collar and one cinnabar/gold pendant: deliberate
        // jewelry accent, not an outfit that obscures the animal.
        if !resting {
            let y = head.y + 19
            I.brush(ctx,[head.x-12,y,head.x-5,y+5,head.x+3,y+7,head.x+8,y+2],I.jade,4.0)
            I.oval(ctx,head.x-1,y+6,2.8,3.0,I.gold)
            I.oval(ctx,head.x-1,y+8,1.1,1.4,I.cinnabar)
        }
        ctx.saveGState()
        ctx.translateBy(x: head.x,y: head.y)
        ctx.rotate(by: resting ? 0.17 : (grazing ? 0.28 : CGFloat(sin(args.phase*1.0))*0.035))
        inkGoatHead(ctx,args,grazing:grazing)
        if grazing && !resting {
            I.brush(ctx,[24,21,28,24,33,24,36,22],I.jade,1.4)
            I.fill(ctx,I.path([31,24,31,19,35,18,36,22,39,18,42,23,39,25,36,27,33,27,31,24]),I.color(0x629C77))
        }
        ctx.restoreGState()
    }

    // MARK: 申猴 · 丹栗 — mineral ochre macaque, curled brush tail, lively reach

    private static func inkMonkeyHead(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        typealias I = InkSGM
        let p = I.p
        // Small rounded ears, cheek whisker break and distinctive macaque
        // cap. The pale face mask tapers into a true muzzle, not a bear face.
        I.oval(ctx,-21,2,9,10,I.color(0xA2684E))
        I.oval(ctx,-21,2,5.5,6.4,I.color(0xD5A681))
        I.oval(ctx,24,1,6.7,8.8,I.color(0x93614B))
        let fur = I.path([-23,4,-26,-7,-22,-17,-15,-20,
                          -15,-24,-9,-27,-5,-26,
                          -4,-31,0,-29,4,-24,
                          11,-26,18,-22,22,-16,
                          28,-12,30,-4,26,4,
                          31,8,24,14,19,19,
                          11,27,-4,28,-13,21,
                          -20,16,-25,10,-23,4])
        I.wash(ctx,fur,I.monkey,p(-4,-26),p(12,26),edge:I.color(0x68463D,0.81),width:0.95)
        let mask = I.path([-17,-3,-19,-12,-10,-18,-1,-12,
                           3,-17,12,-19,19,-13,
                           26,-8,23,2,19,5,
                           24,11,21,19,15,21,
                           6,26,-6,21,-9,15,
                           -16,12,-21,4,-17,-3])
        I.wash(ctx,mask,I.face,p(0,-14),p(10,22),edge:I.color(0xA97863,0.48),width:0.65)
        let muzzle = I.path([-2,5,5,0,16,1,20,9,
                             25,15,19,21,12,22,
                             3,23,-8,17,-2,5])
        I.fill(ctx,muzzle,I.color(0xC89575,0.62))
        let sleep = args.sleeping || args.blink
        let fierce = args.expression == .fierce
        I.animalEye(ctx,x:-6,y:-3,closed:sleep,fierce:fierce,pigment:I.brownInk,warm:true)
        I.animalEye(ctx,x:12,y:-3,closed:sleep,fierce:fierce,pigment:I.brownInk,warm:true)
        I.brush(ctx,[-11,-9,-8,-12,-4,-11,-1,-9],I.color(0x764D3B,0.78),1.5)
        I.brush(ctx,[6,-9,10,-11,15,-11,18,-8],I.color(0x764D3B,0.78),1.5)
        I.oval(ctx,6.2,7,3.1,1.8,I.brownInk)
        I.oval(ctx,12.7,7,2.2,1.65,I.brownInk)
        let smile: CGFloat = args.happy || args.expression == .playful ? 3.3 : 1.2
        I.brush(ctx,[2,14,6,15+smile,13,15+smile,17,13],I.brownInk,1.35)
        I.brush(ctx,[-15,9,-17,11,-16,14,-13,16],I.color(0xA96855,0.70),1.0)
        I.brush(ctx,[-17,-15,-12,-20,-7,-21,-2,-20],I.color(0xF1D5A0,0.89),2.4)
        I.fill(ctx,I.path([0,-16,3,-19,6,-19,9,-16,6,-12,3,-12,0,-16]),I.cinnabar)
    }

    private static func inkMonkeyHand(_ ctx: CGContext, _ point: CGPoint, _ angle: CGFloat, far: Bool = false) {
        typealias I = InkSGM
        ctx.saveGState(); ctx.translateBy(x: point.x,y: point.y);ctx.rotate(by:angle)
        let shape = I.path([-4,-3,-8,-7,-9,-4,-7,-1,
                            -9,0,-8,3,-5,3,
                            -5,7,-1,8,0,5,
                            3,7,5,5,5,2,
                            8,2,8,-3,4,-4,
                            2,-6,-2,-6,-4,-3])
        I.fill(ctx,shape,far ? I.color(0xAD8060) : I.color(0xE2BE91))
        ctx.addPath(shape);ctx.setStrokeColor(I.color(0x785340,0.68));ctx.setLineWidth(0.7);ctx.strokePath()
        I.brush(ctx,[-4,1,-4,2,-3,3,-2,4],I.color(0x775442,0.64),0.8)
        ctx.restoreGState()
    }

    private static func inkMonkeyBanana(_ ctx: CGContext, _ point: CGPoint, _ angle: CGFloat) {
        typealias I = InkSGM
        let p = I.p
        ctx.saveGState();ctx.translateBy(x:point.x,y:point.y);ctx.rotate(by:angle)
        let peel = I.path([-5,6,2,7,9,2,11,-8,
                            14,-9,17,-7,16,-3,
                            12,10,3,14,-6,11,
                            -9,9,-8,7,-5,6])
        I.wash(ctx,peel,I.fruit,p(6,-9),p(4,13),edge:I.color(0x826B44,0.72),width:0.8)
        I.brush(ctx,[12,-8,13,-10,14,-11,15,-12],I.brownInk,1.7)
        I.brush(ctx,[-5,8,2,10,11,4,12,-2],I.color(0xFFF0C2,0.93),1.4)
        ctx.restoreGState()
    }

    static func drawInkMonkey(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        typealias I = InkSGM
        let p = I.p
        let breath = CGFloat(sin(args.phase*1.18))*1.8
        let gait = args.walking ? CGFloat(sin(args.phase*3.0))*10 :
            (args.lifted ? CGFloat(sin(args.phase*4.8))*5 : 0)
        let tailWave = CGFloat(sin(args.phase*1.4))*5 + gait*0.25
        let sleep = args.sleeping
        let tumble = args.posture == .signatureC
        let leap = args.posture == .signatureD || args.lifted
        let salute = args.posture == .signatureB || args.scanning
        let sky = args.posture == .signatureE
        let eating = args.posture == .signatureA
        ctx.saveGState(); defer { ctx.restoreGState() }

        // Long prehensile tail is an expressive calligraphic counterweight.
        // Its tip follows a small independent sway, preserving the curl.
        let tailShape: CGPath
        if sleep {
            tailShape = I.path([84,134, 68,120,45,122,35,136,
                                21,157,55,166,84,160,
                                106,156,123,151,130,143,
                                111,148,94,152,73,152,
                                48,154,41,147,47,139,
                                53,132,69,136,81,143,
                                84,142,86,138,84,134])
        } else {
            tailShape = I.path([84,132, 65,131,48,123,42,107+tailWave*0.65,
                                35,91+tailWave,39,79+tailWave,51,78+tailWave,
                                60,76+tailWave,65,88+tailWave,60,97+tailWave,
                                76,89+tailWave,73,68+tailWave,58,66+tailWave,
                                36,61+tailWave,23,82+tailWave,30,108+tailWave*0.65,
                                37,132,59,150,81,143,
                                87,141,88,136,84,132])
        }
        I.wash(ctx,tailShape,I.monkeyDeep,p(34,73+tailWave),p(81,151),
               edge:I.color(0x5E4239,0.72),width:0.85)
        if !sleep {
            I.brush(ctx,[34,94+tailWave,34,84+tailWave,44,75+tailWave,52,75+tailWave],
                    I.color(0xE8B77D,0.86),1.9)
        }

        // Independent limb choreography around a bent primate torso.
        let torsoY: CGFloat = sleep ? 19 : (leap ? -7 : (tumble ? 3 : 0))
        let head = sleep ? p(118,126+breath*0.35) :
            p(109+(args.walking ? 5:0), (salute ? 69 : (sky ? 62 : 77))+breath+torsoY)
        let shoulders = p(100,104+torsoY)
        let hip = p(88,134+torsoY)
        let backKnee = sleep ? p(67,151) : p(66-gait*0.5,143-(leap ? 8:0))
        let backFoot = sleep ? p(84,158) : p(66-gait,158-(leap ? 11:0)-abs(gait)*0.22)
        I.limb(ctx,[p(hip.x-1,hip.y-1),backKnee,backFoot],[10,5.9,4.8],
               I.monkeyDeep,edge:I.color(0x5E453B,0.68))
        inkMonkeyHand(ctx,p(backFoot.x+4,backFoot.y),-1.1,far:true)
        let farElbow = sleep ? p(93,144) : p(79-gait*0.5,111+(tumble ? -15:0))
        let farHand = sleep ? p(107,145) : p(73-gait*0.6,128+(leap ? -13:0)-(tumble ? 24:0))
        I.limb(ctx,[p(shoulders.x-9,shoulders.y),farElbow,farHand],[8.6,5.4,3.2],
               I.monkeyDeep,edge:I.color(0x65483D,0.66))
        inkMonkeyHand(ctx,farHand,tumble ? -0.8:0.7,far:true)

        let torso = sleep ?
          I.path([72,135,65,125,74,115,87,116,102,111,119,123,123,137,
                  126,149,111,156,99,155,87,159,70,151,72,135]) :
          I.path([87,94+torsoY,100,88+torsoY,112,92+torsoY,119,101+torsoY,
                  124,111+torsoY,119,124+torsoY,112,133+torsoY,
                  107,145+torsoY,83,148+torsoY,76,138+torsoY,
                  71,129+torsoY,75,111+torsoY,79,104+torsoY,
                  80,100+torsoY,82,96+torsoY,87,94+torsoY])
        I.wash(ctx,torso,I.monkey,p(91,90+torsoY),p(103,154),edge:I.color(0x66483C,0.79),width:1.0)
        let chest = I.path([96,101+torsoY,108,97+torsoY,116,106+torsoY,113,118+torsoY,
                            109,133+torsoY,97,140+torsoY,89,132+torsoY,
                            84,125+torsoY,86,108+torsoY,96,101+torsoY])
        if !sleep {
            I.wash(ctx,chest,I.face,p(101,100+torsoY),p(96,140+torsoY))
            I.brush(ctx,[84,109+torsoY,81,118+torsoY,80,129+torsoY,85,135+torsoY],
                    I.color(0xF3CD91,0.68),2.2)
            I.brush(ctx,[84,97+torsoY,90,94+torsoY,96,94+torsoY,99,96+torsoY],
                    I.color(0xF2CD99,0.84),1.9)
            I.brush(ctx,[81,126+torsoY,83,132+torsoY,88,135+torsoY,93,135+torsoY],
                    I.color(0x744B3D,0.54),1.6)
            I.brush(ctx,[105,130+torsoY,108,128+torsoY,111,125+torsoY,113,121+torsoY],
                    I.color(0xF3D19C,0.82),1.4)
        } else {
            I.brush(ctx,[77,125,83,119,93,119,101,122],I.color(0xF3CD91,0.68),2.5)
        }
        let frontKnee = sleep ? p(115,148) : p(118+gait*0.65,139-(leap ? 10:0))
        let frontFoot = sleep ? p(108,158) :
            p(112+gait,158-(leap ? 15:0)-abs(gait)*0.3+(tumble ? -6:0))
        I.limb(ctx,[p(hip.x+13,hip.y),frontKnee,frontFoot],[10.4,6.5,4.5],
               I.monkey,edge:I.color(0x67483E,0.68))
        inkMonkeyHand(ctx,p(frontFoot.x+3,frontFoot.y),-1.35)

        // Compact indigo neck cord and antique-gold clasp supply a tiny
        // complementary mineral accent, avoiding armor or costume clutter.
        if !sleep {
            I.brush(ctx,[91,101+torsoY,98,105+torsoY,105,109+torsoY,110,101+torsoY],I.indigo,3.0)
            I.oval(ctx,103,106+torsoY,2.8,3.1,I.gold)
        }

        ctx.saveGState();ctx.translateBy(x:head.x,y:head.y)
        ctx.rotate(by: sleep ? 0.25 : (tumble ? -0.11 : CGFloat(sin(args.phase*1.1))*0.035))
        inkMonkeyHead(ctx,args)
        ctx.restoreGState()

        let arm: [CGPoint]
        if sleep {
            arm = [p(115,139),p(140,147),p(137,133)]
        } else if salute {
            arm = [p(113,104+torsoY),p(145,89+torsoY),p(head.x+16,head.y-14)]
        } else if sky {
            arm = [p(113,104+torsoY),p(137,91+torsoY),p(149,66+breath)]
        } else if eating {
            arm = [p(115,107+torsoY),p(136,111+torsoY),p(head.x+17,head.y+17)]
        } else if args.typing || args.cleaning {
            let tap = CGFloat(max(0,sin(args.phase*(args.overheated ? 9:5.2))))*7
            arm = [p(115,108+torsoY),p(134,121),p(143,139-tap)]
        } else if tumble || leap {
            arm = [p(114,104+torsoY),p(139,91+torsoY),p(146,78+torsoY+gait*0.5)]
        } else {
            arm = [p(114,106+torsoY),p(128+gait*0.5,121+torsoY),p(131+gait,138)]
        }
        I.limb(ctx,arm,[8.0,5.7,3.3],I.monkey,edge:I.color(0x65463C,0.75))
        if let hand = arm.last {
            inkMonkeyHand(ctx,hand,salute ? 0.8 : (sky ? -0.7 : 0.35))
            if eating && !sleep { inkMonkeyBanana(ctx,p(hand.x+5,hand.y-2),-0.45+CGFloat(sin(args.phase*2))*0.08) }
        }
    }
}
