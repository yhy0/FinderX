import AppKit
import CoreGraphics
import Foundation

// Three mineral-colour ink studies. Their silhouettes, articulations and
// resting poses are independent of the paper-cut animals. All geometry is
// authored in the shared 200pt canvas; no raster assets, clocks or I/O.
private enum InkRDP {
    enum Stroke {
        case m(CGFloat, CGFloat), l(CGFloat, CGFloat)
        case q(CGFloat, CGFloat, CGFloat, CGFloat)
        case c(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
        case z
    }

    static func path(_ commands: [Stroke]) -> CGPath {
        let p = CGMutablePath()
        for command in commands {
            switch command {
            case let .m(x,y): p.move(to: CGPoint(x:x,y:y))
            case let .l(x,y): p.addLine(to: CGPoint(x:x,y:y))
            case let .q(x,y,u,v): p.addQuadCurve(to: CGPoint(x:x,y:y), control: CGPoint(x:u,y:v))
            case let .c(x,y,a,b,u,v): p.addCurve(to: CGPoint(x:x,y:y), control1: CGPoint(x:a,y:b), control2: CGPoint(x:u,y:v))
            case .z: p.closeSubpath()
            }
        }
        return p
    }

    static func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }
    static let ink: UInt32 = 0x253D3D
    static let dark: UInt32 = 0x283437
    static let cream: UInt32 = 0xFDF1D6
    static let antiqueGold: UInt32 = 0xC6A05B
    static let jade: UInt32 = 0x426F6C
    static let cinnabar: UInt32 = 0xAB3D35

    static func gradient(_ colors: [UInt32]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map { color($0) } as CFArray,
                   locations: [0,0.53,1])!
    }
    // Cached immutable pigment gradients, never recreated on a frame tick.
    static let bronze = gradient([0xF5DDA6,0xC7864B,0x875037])
    static let ochre = gradient([0xF7E5B9,0xC49A58,0x826349])
    static let ivory = gradient([0xFFF6DB,0xE8D3AD,0xB8986B])
    static let sable = gradient([0x6D6750,0x494D42,0x283D3D])
    static let celadon = gradient([0xA2C4A9,0x4D8279,0x264C51])
    static let blueInk = gradient([0x739495,0x335C67,0x273D48])
    static let red = gradient([0xEFA071,0xBD4C3B,0x782F39])
    static let rose = gradient([0xFBE6C9,0xEAB99F,0xB87371])
    static let roseDeep = gradient([0xF0C2A5,0xC98682,0x854E54])
    static let rosePale = gradient([0xFFF0D5,0xF3D1B5,0xD7A08F])
    static let hoof = gradient([0x9B8172,0x745A59,0x473F47])

    /// Fixed 64px mineral sediment, cached once. The grain is applied inside
    /// the wet shapes only, leaving the surrounding paper fully untouched.
    /// This is a tiny pigment texture, never a per-frame noise generator.
    static let grain: CGImage? = {
        let side = 64
        var bytes = [UInt8](repeating: 255, count: side*side*4)
        var state: UInt64 = 0x8C7E21A9
        for y in 0..<side {
            for x in 0..<side {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                let n = Double(state & 255)/255
                let tide = 0.5 + 0.5*sin(Double(x)*0.29 + sin(Double(y)*0.16)*1.7)
                let v = UInt8(95 + Int((n*0.76+tide*0.24)*159))
                let i = (y*side+x)*4
                bytes[i]=v;bytes[i+1]=v;bytes[i+2]=v
            }
        }
        guard let provider=CGDataProvider(data:Data(bytes) as CFData) else{return nil}
        return CGImage(width:side,height:side,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:side*4,
                       space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
    }()

    static func wash(_ ctx: CGContext, _ p: CGPath, _ pigment: CGGradient,
                     _ start: CGPoint, _ end: CGPoint, rim: UInt32? = nil, alpha: CGFloat = 1) {
        ctx.saveGState()
        ctx.addPath(p); ctx.clip(); ctx.setAlpha(alpha)
        ctx.drawLinearGradient(pigment, start: start, end: end, options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
        let bounds=p.boundingBoxOfPath
        if bounds.width>13,bounds.height>12,let grain {
            ctx.setBlendMode(.softLight);ctx.setAlpha(alpha*0.28)
            ctx.draw(grain,in:bounds)
        }
        ctx.restoreGState()
        if let rim {
            ctx.addPath(p); ctx.setStrokeColor(color(rim,0.36 * alpha))
            ctx.setLineWidth(0.7); ctx.setLineJoin(.round); ctx.strokePath()
        }
    }
    static func fill(_ ctx: CGContext, _ p: CGPath, _ rgb: UInt32, _ alpha: CGFloat = 1) {
        ctx.addPath(p); ctx.setFillColor(color(rgb,alpha)); ctx.fillPath()
    }
    static func brush(_ ctx: CGContext, _ p: CGPath, _ rgb: UInt32, _ width: CGFloat = 1.3, _ alpha: CGFloat = 0.8) {
        ctx.addPath(p); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.setLineWidth(width); ctx.setStrokeColor(color(rgb,alpha)); ctx.strokePath()
    }
    static func dot(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ rgb: UInt32, _ a: CGFloat = 1) {
        ctx.setFillColor(color(rgb,a)); ctx.fillEllipse(in: CGRect(x:x-rx,y:y-ry,width:rx*2,height:ry*2))
    }
    static func at(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ angle: CGFloat = 0, _ scale: CGFloat = 1, _ draw: ()->Void) {
        ctx.saveGState(); ctx.translateBy(x:x,y:y); ctx.rotate(by:angle); ctx.scaleBy(x:scale,y:scale)
        draw(); ctx.restoreGState()
    }

    // Small ink lashes and a pale mineral reflection instead of cartoon
    // whites/eye decorations; gaze and expressions follow the existing pose.
    static func eye(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ args: StorybookPetRenderer.ZodiacRenderArgs,
                    animal: CGFloat = 1, iris: UInt32 = 0x513F33) {
        at(ctx,x,y,0,animal) {
            if args.sleeping || args.blink || args.expression == .divine {
                brush(ctx,path([.m(-4.8,-0.5),.q(4.7,-0.8,0,3.4)]),dark,1.55,0.94)
                return
            }
            let gaze: CGFloat = args.peekLook == .left ? -1.1 : (args.peekLook == .right ? 1.1 : CGFloat(sin(args.phase*0.8))*0.45)
            let gy: CGFloat = args.peekLook == .up ? -0.65 : (args.peekLook == .down ? 0.65 : 0)
            let top: CGFloat = args.expression == .fierce ? -1.5 : (args.expression == .cute ? -4 : -3)
            fill(ctx,path([.m(-5,0),.q(4.7,-1.25,-0.4,top),.q(2.3,3.2,5.4,1.8),.q(-5,0,-1.5,3.5),.z]),cream,0.92)
            dot(ctx,0.6+gaze,0.1+gy,2.85,2.85,iris)
            dot(ctx,1+gaze,0.3+gy,1.75,2.15,dark)
            dot(ctx,1.6+gaze,-1+gy,0.75,0.75,0xFFF8DF)
            brush(ctx,path([.m(-5,0),.q(4.7,-1.25,-0.4,top)]),ink,1.25)
            if args.expression == .fierce {
                brush(ctx,path([.m(-5,-4),.q(4,-2.5,0,-4.7)]),dark,1.6,0.8)
            } else if args.expression == .playful || args.happy {
                brush(ctx,path([.m(-4.2,-4.8),.q(2.7,-4.9,-0.6,-6.4)]),ink,0.85,0.64)
            }
        }
    }

    // A complete tapered brush-mark feather, rather than an outlined leaf.
    static func feather(_ ctx: CGContext, _ p: CGPath, _ g: CGGradient, _ end: CGPoint, _ root: CGPoint, alpha: CGFloat = 1) {
        wash(ctx,p,g,end,root,rim:ink,alpha:alpha)
    }

    // === Rooster: upright golden hackles and long ink-teal sickles. ===
    static func roosterTail(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs, folded: Bool = false) {
        let sway = CGFloat(sin(args.phase*(args.walking ? 2.8:1.6))) * (folded ? 0.018:0.067)
        at(ctx,73,112,sway,folded ? 0.81:1) {
            if folded {ctx.translateBy(x:-1,y:30);ctx.rotate(by:-0.58)}
            // Long sickle feathers arch over the back and taper into
            // hooked brush tips. Their return arcs leave real negative space.
            feather(ctx,path([.m(7,12),.c(-37,-46,-7,-13,-22,-48),.c(-58,-14,-52,-48,-66,-31),
                              .c(-46,-30,-53,-27,-51,-31),.c(-18,-13,-35,-32,-25,-24),
                              .q(0,19,-6,4),.z]),
                    blueInk,CGPoint(x:-44,y:-44),CGPoint(x:7,y:12))
            feather(ctx,path([.m(4,13),.c(-22,-50,-9,-15,-12,-49),.c(-45,-28,-41,-53,-49,-38),
                              .q(-35,-38,-39,-38),.c(-13,-12,-24,-38,-17,-26),.q(1,20,-5,7),.z]),
                    celadon,CGPoint(x:-27,y:-49),CGPoint(x:4,y:14))
            feather(ctx,path([.m(5,14),.c(-25,-28,-7,-12,-15,-27),.c(-51,-1,-46,-35,-55,-18),
                              .q(-41,-12,-48,-9),.c(-22,3,-31,-17,-24,-5),.q(4,20,-10,7),.z]),
                    blueInk,CGPoint(x:-41,y:-27),CGPoint(x:6,y:18))
            feather(ctx,path([.m(9,13),.c(-17,-4,-5,-1,-12,-9),.q(-39,17,-33,-3),
                              .q(-23,8,-29,10),.q(8,20,-7,13),.z]),
                    sable,CGPoint(x:-30,y:10),CGPoint(x:8,y:12))
            brush(ctx,path([.m(-35,-43),.c(-1,4,-24,-42,-14,-20)]),0xCECC96,0.8,0.58)
            brush(ctx,path([.m(-43,-15),.c(-2,11,-20,-19,-10,-1)]),0xB4CCBA,0.9,0.55)
            brush(ctx,path([.m(-23,17),.q(1,13,-12,13)]),0xD5BE83,0.9,0.55)
        }
    }

    static func roosterLeg(_ ctx: CGContext, x: CGFloat, footX: CGFloat, y: CGFloat, front: Bool) {
        let kx = x-4 + (footX-x)*0.37
        let ky = 147 - (164-y)*0.25
        brush(ctx,path([.m(x,133),.q(kx,ky,x+1,143),.q(footX,y,kx+3,ky+7)]),front ? 0x9E733C:0x826146,3.6)
        brush(ctx,path([.m(x+0.3,134),.q(kx+0.5,ky,x,143),.q(footX+0.5,y,kx+3,ky+7)]),0xD9B472,1.4,0.9)
        brush(ctx,path([.m(footX-1,y-1),.q(footX+9,y,footX+4,y-1.6),
                        .m(footX,y-1),.q(footX+6,y+0.5,footX+4,y+0.3),
                        .m(footX-1,y-1),.q(footX-6,y,footX-5,y-2)]),front ? 0x855E3A:0x745C4A,1.85)
        for i in 0..<3 {
            let d = CGFloat(i)*2.5
            brush(ctx,path([.m(kx+1+d*0.46,ky+3+d),.l(kx+3+d*0.46,ky+3.5+d)]),0x7D5B3B,0.8,0.5)
        }
    }

    static func roosterBody(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs, sleeping: Bool = false) {
        let rise = CGFloat(sin(args.phase*1.15))*1.1
        // Belly and breast have a hand-shaped asymmetric contour. The rear
        // feathers disappear into the tail root, not a cutout outline.
        let body = sleeping
          ? path([.m(54,143),.c(99,118,61,125,83,116),.c(133,137,119,119,136,126),.c(113,158,133,151,125,157),
                  .c(59,158,94,163,74,162),.q(54,143,48,154),.z])
          : path([.m(62,110),.c(99,94+rise,73,98,91,93+rise),.c(128,97,111,92,124,88),
                  .c(136,119,139,101,143,112),.c(113,143,131,132,125,139),.c(76,143,99,151,84,148),
                  .c(54,121,63,139,49,128),.q(62,110,56,116),.z])
        wash(ctx,body,bronze,CGPoint(x:92,y:sleeping ? 119:93),CGPoint(x:104,y:sleeping ? 164:146),rim:0x805840)
        let breast = sleeping
          ? path([.m(101,129),.c(132,138,119,126,134,130),.q(113,155,136,150),.q(98,147,104,157),.z])
          : path([.m(120,96),.c(136,117,134,100,141,109),.c(123,135,136,126,130,132),.q(108,133,122,139),
                  .c(110,112,103,124,111,120),.q(120,96,116,103),.z])
        wash(ctx,breast,ivory,CGPoint(x:129,y:sleeping ? 130:98),CGPoint(x:109,y:sleeping ? 155:139),alpha:0.95)
        // Near wing anchored at the real scapula; lifted postures unfurl
        // the long primaries without rotating the whole animal.
        let lift: CGFloat = sleeping ? 0 : ((args.posture == .signatureC || args.lifted)
            ? 0.89 + 0.28*CGFloat(sin(args.phase*4.8)) : (args.posture == .signatureD ? 0.18:0))
        at(ctx,sleeping ? 99:103,sleeping ? 137:110,lift) {
            let wing = path([.m(13,-2),.c(-8,-11,5,-9,-2,-12),.c(-33,6,-20,-9,-28,-1),
                             .c(-26,21,-33,13,-29,21),.l(-17,17),.q(-15,24,-18,23),.l(-7,18),
                             .q(-3,23,-4,24),.c(13,-2,5,18,16,7),.z])
            wash(ctx,wing,ochre,CGPoint(x:2,y:-11),CGPoint(x:-18,y:24),rim:0x725844)
            let lap = path([.m(10,-1),.c(-5,-5,4,-6,0,-7),.c(-26,8,-14,-2,-21,3),
                            .q(-16,10,-25,12),.q(-12,14,-13,13),.q(-5,11,-10,15),.q(-1,14,-3,16),.q(10,-1,10,9),.z])
            wash(ctx,lap,celadon,CGPoint(x:3,y:-6),CGPoint(x:-18,y:15),alpha:0.9)
            brush(ctx,path([.m(-26,12),.q(-10,7,-18,8)]),0xF3DEAA,1.0,0.76)
            brush(ctx,path([.m(-21,18),.q(-6,11,-10,15)]),0x815839,1.25,0.66)
            brush(ctx,path([.m(-12,20),.q(1,10,-5,16)]),0x6A5C43,1.1,0.72)
            brush(ctx,path([.m(-21,0),.q(-7,-4,-13,-6)]),0xF7E9B4,0.8,0.65)
        }
        if !sleeping {
            brush(ctx,path([.m(125,114),.q(121,130,128,123)]),0xAA7950,1.25,0.57)
            brush(ctx,path([.m(117,129),.q(114,137,117,135)]),0x9D6B4D,1.2,0.46)
        }
    }

    static func roosterNeckHead(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs, sleeping: Bool = false) {
        // Neck local origin at lower breast: descends for pecking, rises to
        // crow; this leaves the body and tail stationary.
        let bow: CGFloat = args.cleaning ? 1.12 : (args.posture == .signatureB ? 1.33 : 0)
        let tilt: CGFloat = sleeping ? 1.18 : bow + (args.typing ? 0.24 + 0.19*CGFloat(sin(args.phase*5)) :
             (args.posture == .signatureA || args.happy ? -0.28 : (args.posture == .signatureD ? -0.29 : 0)))
        let breathing = CGFloat(sin(args.phase*1.1))*0.025
        at(ctx,sleeping ? 92:112,sleeping ? 143:104,tilt+breathing,sleeping ? 0.70:1) {
            let neck = path([.m(-10,9),.c(-5,-17,-10,1,-7,-8),.c(-1,-34,-5,-26,-6,-32),
                             .c(11,-42,3,-41,7,-43),.c(25,-29,19,-42,26,-36),.c(14,-15,22,-21,15,-21),
                             .c(16,-4,14,-9,16,-7),.l(11,13),.q(4,7,8,13),.l(0,13),.q(-3,7,-1,8),.l(-7,11),.z])
            wash(ctx,neck,ivory,CGPoint(x:17,y:-40),CGPoint(x:0,y:17),rim:0x8E6746)
            // Copper hackles painted as tapered ink marks rather than
            // decorative collar/high-contrast bands.
            fill(ctx,path([.m(-3,-27),.c(5,-17,0,-22,4,-19),.c(-3,4,7,-12,1,-4),.c(-5,-13,-5,-2,-5,-9),.z]),0xBB7948,0.84)
            fill(ctx,path([.m(6,-24),.c(12,-13,6,-19,14,-16),.q(7,8,13,-1),.q(5,-10,5,1),.z]),0xD39853,0.82)
            fill(ctx,path([.m(13,-23),.q(16,-5,19,-15),.q(11,8,14,4),.q(12,-9,9,-3),.z]),0xC18A4D,0.70)
            brush(ctx,path([.m(-1,-25),.q(-1,-11,2,-15)]),0xFDF1CF,0.85,0.7)
            let comb = path([.m(1,-38),.q(3,-47,1,-44),.q(6,-52,5,-54),.q(10,-45,9,-48),
                             .q(13,-52,11,-51),.q(17,-45,16,-53),.q(22,-49,20,-52),
                             .q(23,-39,25,-46),.q(19,-35,23,-38),.q(1,-38,10,-37),.z])
            wash(ctx,comb,red,CGPoint(x:11,y:-53),CGPoint(x:17,y:-35),rim:cinnabar)
            // Red face skin and earlobe hug the neck skin instead of a
            // floating eye plate; wattle hangs naturally under the beak.
            let face = path([.m(7,-38),.c(25,-30,15,-42,24,-37),.q(23,-22,28,-25),
                             .q(17,-23,21,-21),.q(9,-27,13,-24),.q(7,-38,5,-31),.z])
            wash(ctx,face,red,CGPoint(x:13,y:-39),CGPoint(x:24,y:-23),alpha:0.97)
            let wattle = path([.m(22,-23),.q(26,-14,28,-19),.q(18,-13,23,-10),.q(17,-23,15,-18),.z])
            wash(ctx,wattle,red,CGPoint(x:20,y:-23),CGPoint(x:24,y:-11))
            dot(ctx,11,-26,2.6,3.6,0xF4DEB1,0.94)
            let crow = !sleeping && (args.posture == .signatureA || args.happy || args.audioActive)
            let beak = path([.m(24,-33),.q(36,-27,31,-32),.q(25,-25,30,-27),.q(24,-33,23,-29),.z])
            wash(ctx,beak,ochre,CGPoint(x:25,y:-32),CGPoint(x:33,y:-25),rim:0x916634)
            if crow {
                fill(ctx,path([.m(25,-25),.l(35,-22),.q(25,-20,30,-19),.z]),0x9C7340)
                brush(ctx,path([.m(26,-25),.l(35,-24)]),dark,0.9,0.8)
            } else {
                brush(ctx,path([.m(25,-28),.l(34,-27)]),0x765438,0.95,0.9)
            }
            eye(ctx,18,-32.3,args,animal:0.72,iris:0x7D452A)
            brush(ctx,path([.m(9,-47),.q(12,-44,12,-47)]),0xFFD49C,0.9,0.65)
        }
    }

    // === Dog: village-dog anatomy, sable back, warm undercoat, alert wedge ears. ===
    static func dogTail(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs, x: CGFloat, y: CGFloat, sleeping: Bool = false) {
        let wag = CGFloat(sin(args.phase*(args.happy || args.posture == .signatureB ? 5:1.85))) * (sleeping ? 0.025:0.13)
        at(ctx,x,y,wag) {
            let tail = sleeping
              ? path([.m(5,8),.c(-27,17,-8,23,-25,25),.c(-8,-5,-40,2,-22,-16),
                      .c(9,-4,-3,-12,5,-9),.c(-17,3,-1,-4,-19,-9),.q(8,3,-13,13),.z])
              : path([.m(6,2),.c(-29,-11,-18,5,-32,-3),.c(-28,-38,-35,-20,-34,-32),
                      .c(-6,-35,-23,-47,-9,-44),.c(-15,-18,1,-26,-6,-17),.q(-16,-30,-20,-20),
                      .c(-22,-18,-24,-32,-25,-23),.q(7,-5,-17,-8),.z])
            wash(ctx,tail,bronze,CGPoint(x:sleeping ? -10:-15,y:sleeping ? -10:-43),CGPoint(x:8,y:10),rim:0x705D44)
            let tailTip = sleeping
                ? path([.m(-9,-5),.q(9,-4,2,-12),.q(-17,3,-4,-5),.q(-27,2,-26,-2),.z])
                : path([.m(-29,-37),.c(-6,-35,-22,-47,-9,-45),.c(-15,-18,1,-26,-7,-17),
                        .q(-16,-30,-20,-20),.q(-24,-32,-21,-31),.z])
            wash(ctx,tailTip,sable,CGPoint(x:-18,y:sleeping ? -12:-45),CGPoint(x:-14,y:sleeping ? 4:-16))
            brush(ctx,sleeping ? path([.m(-27,8),.q(-1,14,-20,19)]) : path([.m(-28,-19),.q(0,-1,-29,-7)]),0xE9C78C,1.2,0.6)
        }
    }

    static func dogLeg(_ ctx: CGContext, hip: CGPoint, knee: CGPoint, ankle: CGPoint, far: Bool, hind: Bool) {
        let x = hip.x, y = hip.y, k = knee.x, v = knee.y, a = ankle.x, b = ankle.y
        let limb = path([.m(x-6,y-7),.c(k-4,v+1,x-9,y+3,k-6,v-6),.q(a-4,b-4,k-4,v+8),
                         .q(a-2,b,a-5,b-0.2),.q(a+8,b,a+3,b+1),.q(a+7,b-4,a+11,b-1),
                         .l(a+2,b-5),.q(k+4,v,k+1,v+7),.c(x+5,y-7,k+3,v-8,x+10,y+5),.z])
        wash(ctx,limb,far ? sable:bronze,CGPoint(x:x,y:y-8),CGPoint(x:a,y:b),rim:far ? 0x645846:nil,alpha:far ? 0.92:1)
        if !far {
            let sock = path([.m(k-3,v+2),.q(a-3,b-3,k-3,v+8),.q(a-2,b,a-5,b),
                             .q(a+8,b,a+4,b+1),.q(a+7,b-4,a+11,b-1),.l(a+2,b-5),
                             .q(k+2,v+3,k+1,v+7),.q(k-3,v+2,k,v+5),.z])
            wash(ctx,sock,ivory,CGPoint(x:k,y:v),CGPoint(x:a,y:b))
            brush(ctx,path([.m(a+3,b-3),.l(a+3.5,b-0.2),.m(a+6,b-3),.l(a+6.3,b-0.3)]),0x7E6B53,0.72,0.68)
        }
        if hind {brush(ctx,path([.m(x-3,y+3),.q(k-2,v-2,k-7,v-6)]),0x795744,1.0,0.44)}
    }

    static func dogHead(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs, x: CGFloat, y: CGFloat, tilt: CGFloat, sleeping: Bool = false) {
        at(ctx,x,y,tilt) {
            let twitch = CGFloat(sin(args.phase*1.7))*1.35
            let farEar = path([.m(0,-6),.c(4,-37,1,-21,2,-34),.q(9,-39,7,-40),
                               .q(16,-16,13,-28),.q(8,-6,16,-8),.z])
            wash(ctx,farEar,sable,CGPoint(x:7,y:-39),CGPoint(x:7,y:-7))
            // Wedge muzzle; the stop, forehead and cheek are one continuous
            // actual breed silhouette, not a round head plus nose ellipse.
            let head = path([.m(-19,12),.c(-13,-11,-23,5,-20,-6),.c(7,-21,-9,-20,0,-22),
                             .q(20,-10,16,-21),.q(25,-4,23,-8),.c(39,2,31,-1,36,0),
                             .q(38,8,42,4),.q(29,12,34,13),.c(11,23,29,19,18,24),
                             .q(-15,23,-3,25),.q(-19,12,-16,17),.z])
            wash(ctx,head,bronze,CGPoint(x:4,y:-23),CGPoint(x:4,y:25),rim:0x705D46)
            let lightCheek = path([.m(13,-3),.c(31,-1,19,-8,22,-2),.q(38,4,39,1),
                                    .q(29,12,36,10),.c(10,22,27,19,18,24),.q(-8,22,1,27),
                                    .q(-11,12,-8,17),.q(13,-3,3,15),.z])
            wash(ctx,lightCheek,ivory,CGPoint(x:28,y:1),CGPoint(x:0,y:27))
            let nearEar = sleeping
              ? path([.m(-18,-12),.q(-25,-27,-28,-18),.q(-7,-14,-16,-28),.q(-11,-2,-3,-8),.z])
              : path([.m(-16,-12),.c(-22+twitch,-38,-22,-19,-25,-34),.q(-17+twitch,-40,-20,-43),
                      .q(-1,-15,-8,-29),.q(-9,-8,-1,-7),.z])
            wash(ctx,nearEar,ochre,CGPoint(x:-20,y:-38),CGPoint(x:-9,y:-6),rim:0x6F5C40)
            let inner = sleeping
              ? path([.m(-20,-14),.q(-21,-24,-25,-22),.q(-10,-13,-15,-19),.z])
              : path([.m(-16,-15),.q(-19+twitch,-34,-21,-29),.q(-6,-15,-12,-29),.q(-11,-12,-7,-12),.z])
            wash(ctx,inner,roseDeep,CGPoint(x:-18,y:-32),CGPoint(x:-10,y:-11),alpha:0.85)
            let nose = path([.m(35,0),.q(41,2,39,-0.5),.q(40,7,44,4),.q(34,5,36,7),.z])
            wash(ctx,nose,sable,CGPoint(x:37,y:0),CGPoint(x:39,y:7))
            brush(ctx,path([.m(36,1),.q(40,2,38,0.4)]),0xD6C59A,0.72,0.55)
            eye(ctx,15,-8,args,animal:0.93,iris:0x574330)
            brush(ctx,path([.m(11,-14),.q(18,-14,14,-16)]),0x7C573D,1.0,0.62)
            brush(ctx,path([.m(35,7),.q(22,11,31,10),.q(18,9,20,11)]),dark,1,0.72)
            if args.happy && !sleeping {
                fill(ctx,path([.m(24,10),.q(32,9,29,12),.q(27,17,33,16),.q(24,10,24,17),.z]),0xBA7069)
            }
            dot(ctx,29,7,0.6,0.6,0x98765D,0.68);dot(ctx,26,7.8,0.55,0.55,0x98765D,0.69)
            brush(ctx,path([.m(-11,11),.q(-6,15,-8,11),.m(-9,16),.l(-4,18)]),0xAD7F51,1.1,0.52)
        }
    }

    static func dogSleeping(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs) {
        dogTail(ctx,args,x:67,y:139,sleeping:true)
        let rise = CGFloat(sin(args.phase*1.2))*1.2
        let body = path([.m(48,147),.c(68,119+rise,42,133,58,124+rise),.c(114,121+rise,87,111+rise,100,115+rise),
                         .c(132,143,126,128,136,134),.c(118,161,132,153,126,160),
                         .c(62,163,102,168,77,165),.q(48,147,45,162),.z])
        wash(ctx,body,bronze,CGPoint(x:79,y:119),CGPoint(x:86,y:165),rim:0x7E6245)
        wash(ctx,path([.m(54,145),.c(110,125,71,118,96,123),.q(122,144,122,132),.q(83,145,106,132),.q(54,145,65,137),.z]),
             sable,CGPoint(x:66,y:120),CGPoint(x:95,y:148),alpha:0.83)
        wash(ctx,path([.m(59,151),.c(88,149,69,145,84,143),.q(103,158,102,150),.q(62,163,99,165),.q(59,151,58,159),.z]),
             ivory,CGPoint(x:80,y:146),CGPoint(x:80,y:164),rim:0x937D56)
        dogHead(ctx,args,x:108,y:144,tilt:0.25,sleeping:true)
        brush(ctx,path([.m(69,132),.q(58,144,61,135),.q(63,153,57,150)]),0xA57A4D,1.6,0.42)
        brush(ctx,path([.m(72,160),.l(72,156),.m(76,160),.l(76,156)]),0x8E7659,0.8,0.58)
    }

    static func dogBody(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs) {
        let sit = args.posture == .signatureA || args.posture == .signatureE
        let bow = args.posture == .signatureB
        let scent = args.posture == .signatureD || args.cleaning
        let g = (args.walking || args.audioActive) ? CGFloat(sin(args.phase*2.55)) : (args.lifted ? CGFloat(sin(args.phase*5.4)):0)
        let rise = CGFloat(sin(args.phase*1.2))*1.1
        let shoulderY: CGFloat = bow ? 125 : (sit ? 108 : 105)
        let rearY: CGFloat = sit ? 142 : 118
        let hindHip = CGPoint(x:sit ? 80:62,y:rearY+11)
        let foreHip = CGPoint(x:111,y:shoulderY+19)
        if sit { dogTail(ctx,args,x:69,y:144,sleeping:true) }
        else { dogTail(ctx,args,x:59,y:rearY-8) }

        // Far legs first, then the body mass; hocks and foreleg joints move
        // in opposing phases during a real quadruped gait.
        let hindFarLift = max(0,-g)*7
        let foreFarLift = max(0,g)*7
        if sit {
            wash(ctx,path([.m(69,151),.q(88,154,80,149),.q(91,164,97,157),.q(73,164,82,166),.q(69,151,68,160),.z]),
                 sable,CGPoint(x:76,y:150),CGPoint(x:89,y:164))
        } else {
            dogLeg(ctx,hip:CGPoint(x:hindHip.x+9,y:hindHip.y),knee:CGPoint(x:hindHip.x+g*4,y:146),
                   ankle:CGPoint(x:62+g*8,y:164-hindFarLift),far:true,hind:true)
        }
        dogLeg(ctx,hip:CGPoint(x:foreHip.x+7,y:foreHip.y),knee:CGPoint(x:foreHip.x+5-g*5,y:bow ? 151:143),
               ankle:CGPoint(x:120-g*8+(bow ? 12:0),y:164-foreFarLift),far:true,hind:false)

        let torso = sit
          ? path([.m(53,149),.c(83,118,51,131,70,119),.c(108,101,90,108,99,103),
                  .q(126,119,122,106),.q(112,138,127,132),.q(97,145,104,140),
                  .q(91,160,91,149),.q(70,165,84,168),.q(53,149,51,164),.z])
          : path([.m(48,rearY),.c(85,105+rise,56,rearY-13,75,102+rise),
                          .c(106,shoulderY-6,95,103+rise,96,shoulderY-8),
                          .q(122,shoulderY+11,119,shoulderY-1),
                          .q(119,shoulderY+28,123,shoulderY+23),
                          .c(97,140,113,shoulderY+36,108,141),
                          .q(78,132,83,137),
                          .q(63,sit ? 158:139,69,sit ? 146:136),
                          .c(48,rearY,47,sit ? 165:143,43,rearY+12),.z])
        wash(ctx,torso,bronze,CGPoint(x:86,y:103),CGPoint(x:82,y:sit ? 160:144),rim:0x846446)
        let back = sit
          ? path([.m(54,148),.c(82,117,52,132,70,117),.c(109,103,91,107,101,102),
                  .q(118,115,117,105),.q(101,126,112,122),.q(83,142,88,131),
                  .q(60,159,83,158),.q(54,148,51,157),.z])
          : path([.m(51,rearY-2),.c(83,105+rise,58,rearY-14,75,102+rise),
                         .c(109,shoulderY-6,94,103+rise,101,shoulderY-9),
                         .q(113,shoulderY+8,118,shoulderY-3),
                         .c(85,119+rise,104,shoulderY+12,96,113+rise),
                         .q(58,rearY+15,69,123),.q(51,rearY-2,48,rearY+7),.z])
        wash(ctx,back,sable,CGPoint(x:89,y:104),CGPoint(x:88,y:137),alpha:0.92)
        wash(ctx,path([.m(110,shoulderY),.q(123,shoulderY+13,123,shoulderY+2),
                       .q(116,shoulderY+30,125,shoulderY+27),.q(98,140,110,140),
                       .q(97,127,92,134),.q(110,shoulderY,102,shoulderY+16),.z]),
             ivory,CGPoint(x:117,y:shoulderY),CGPoint(x:103,y:142))
        // Near legs anchored to haunch/chest with lifted forepaw while
        // typing, gesturing or playful posing.
        let nearPawLift: CGFloat = (args.typing || args.posture == .signatureC) ? (args.rightPaw ? 13:8):max(0,-g)*7
        if sit {
            // Sitting hock folds into a single supporting haunch. No
            // suspended second thigh or disjoint forefoot.
            let haunch = path([.m(62,146),.c(82,132,65,136,74,131),.q(96,149,95,137),
                               .q(88,158,96,153),.q(100,160,96,156),.q(100,165,103,163),
                               .q(76,165,88,166),.q(62,154,63,164),.q(62,146,59,149),.z])
            wash(ctx,haunch,bronze,CGPoint(x:77,y:133),CGPoint(x:86,y:164))
            wash(ctx,path([.m(87,159),.q(100,160,95,156),.q(100,165,103,163),.q(76,165,86,166),.q(87,159,80,161),.z]),
                 ivory,CGPoint(x:86,y:157),CGPoint(x:91,y:166))
            brush(ctx,path([.m(83,142),.q(88,155,92,149),.q(80,159,83,161)]),0x85694A,1.05,0.61)
            brush(ctx,path([.m(95,161),.l(95,164),.m(98,161),.l(98,164)]),0x866F53,0.72,0.68)
        } else {
            dogLeg(ctx,hip:hindHip,knee:CGPoint(x:hindHip.x-5-g*5,y:146),
                   ankle:CGPoint(x:62-g*8,y:165-max(0,g)*7),far:false,hind:true)
        }
        dogLeg(ctx,hip:foreHip,knee:CGPoint(x:foreHip.x+g*4+(bow ? 8:0),y:bow ? 151:141-nearPawLift*0.3),
               ankle:CGPoint(x:117+g*8+(bow ? 18:0),y:165-nearPawLift),far:false,hind:false)
        // Slim jade cord, one small aged-gold bell. Deliberately not the old cape.
        let headX: CGFloat = bow ? 115 : (scent ? 116:116)
        let headY: CGFloat = bow ? 126 : (scent ? 120:(sit ? 94:91))
        let tilt: CGFloat = (bow || scent) ? 0.22 : (args.posture == .signatureE ? -0.23 : (args.posture == .signatureC ? -0.10:0))
        brush(ctx,path([.m(106,shoulderY+1),.q(124,shoulderY+9,113,shoulderY+13)]),0x315F5D,3.1,0.96)
        dot(ctx,120,shoulderY+12,2.5,3.1,antiqueGold);dot(ctx,120.5,shoulderY+10.9,0.7,0.65,cream)
        dogHead(ctx,args,x:headX,y:headY+rise*0.35,tilt:tilt+CGFloat(sin(args.phase*1.08))*0.035)
        // A few long dry-brush coat strokes with paper showing between.
        brush(ctx,path([.m(64,rearY+1),.q(73,rearY-1,69,rearY-3)]),0xE0B97E,1.15,0.60)
        brush(ctx,path([.m(58,rearY+6),.q(67,rearY+3,63,rearY+2)]),0xE9C58B,0.85,0.56)
        brush(ctx,path([.m(81,120+rise),.q(90,119+rise,85,116+rise)]),0xB9AE80,0.85,0.48)
    }

    // === Pig: shell-pink ink and clay highlights, round belly and split hooves. ===
    static func pigTail(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs, x: CGFloat, y: CGFloat, asleep: Bool = false) {
        let wag = CGFloat(sin(args.phase*(args.happy ? 4.5:2.2))) * (asleep ? 0.035:0.17)
        at(ctx,x,y,wag) {
            let curl = path([.m(3,1),.c(-12,-5,-4,2,-11,0),.c(-18,-16,-17,-10,-20,-13),
                             .c(-6,-18,-15,-22,-7,-23),.c(-6,-10,-1,-16,-2,-11),
                             .q(-11,-13,-10,-8),.q(-8,-15,-10,-16)])
            brush(ctx,curl,0xA86B66,4.2,0.96)
            brush(ctx,curl,0xF1BC9D,2.0,0.90)
            dot(ctx,-8,-15,0.9,0.9,0xECBE9D)
        }
    }

    static func pigLeg(_ ctx: CGContext, _ hip: CGPoint, _ foot: CGPoint, far: Bool, upward: Bool = false) {
        let sign: CGFloat = upward ? -1:1
        let x = hip.x, y = hip.y, a = foot.x, b = foot.y
        let shin = path([.m(x-7,y-sign*5),.q(x-6,y+sign*7,x-9,y),.q(a-5,b-sign*5,x-3,y+sign*11),
                         .q(a+6,b-sign*5,a,b-sign*2),.q(x+7,y+sign*5,x+5,y+sign*11),
                         .q(x+6,y-sign*5,x+9,y),.z])
        wash(ctx,shin,far ? roseDeep:rose,CGPoint(x:x,y:y-sign*5),CGPoint(x:a,y:b),rim:far ? 0xA16F64:nil)
        let h = path([.m(a-5,b-sign*5),.q(a+6,b-sign*5,a,b-sign*3),.q(a+7,b,a+8,b-sign*2),
                      .q(a+1,b+sign*0.4,a+5,b+sign*0.8),.q(a-5,b,a-3,b+sign*0.8),.q(a-5,b-sign*5,a-7,b-sign*1.5),.z])
        wash(ctx,h,hoof,CGPoint(x:a,y:b-sign*5),CGPoint(x:a,y:b),rim:0x59444B,alpha:far ? 0.91:1)
        brush(ctx,path([.m(a+0.5,b-sign*3),.l(a+0.6,b)]),0xD7A38F,0.9,0.75)
    }

    static func pigHead(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs, x: CGFloat, y: CGFloat, tilt: CGFloat, size: CGFloat = 1, asleep: Bool = false) {
        at(ctx,x,y,tilt,size) {
            let flop = CGFloat(sin(args.phase*1.5))*1.3 + (args.happy ? 1.5:0)
            let farEar = path([.m(3,-15),.c(19,-28,7,-26,15,-33),.q(25,-19,25,-27),
                               .q(14,-9,23,-13),.q(3,-15,12,-16),.z])
            wash(ctx,farEar,roseDeep,CGPoint(x:18,y:-28),CGPoint(x:12,y:-9),rim:0xA06865)
            let head = path([.m(-23,5),.c(-12,-15,-28,-4,-19,-13),.c(11,-18,-3,-21,5,-22),
                             .q(22,-8,17,-17),.c(28,-4,24,-8,27,-6),.q(34,3,33,-3),
                             .q(30,13,34,8),.q(19,13,25,15),.c(6,22,16,18,12,23),
                             .c(-19,18,-5,27,-17,24),.q(-23,5,-24,14),.z])
            wash(ctx,head,rose,CGPoint(x:2,y:-22),CGPoint(x:5,y:24),rim:0xAD786C)
            let cheek = path([.m(-9,10),.c(13,5,-4,6,3,4),.q(21,13,19,7),
                              .q(5,22,16,21),.q(-15,17,-5,24),.q(-9,10,-15,11),.z])
            wash(ctx,cheek,rosePale,CGPoint(x:0,y:8),CGPoint(x:4,y:24),alpha:0.93)
            // Snout protrudes with a natural cylindrical side and two
            // nostrils on an angled, slightly irregular front plane.
            let muzzleSide = path([.m(20,-8),.q(30,-8,25,-9),.q(35,1,36,-5),.q(31,13,37,8),
                                   .q(18,12,24,15),.q(20,-8,16,4),.z])
            wash(ctx,muzzleSide,roseDeep,CGPoint(x:25,y:-8),CGPoint(x:24,y:14))
            let muzzle = path([.m(30,-8),.q(37,-3,37,-9),.q(36,8,39,1),
                               .q(30,14,35,14),.q(24,7,25,14),.q(24,-3,22,2),.q(30,-8,25,-8),.z])
            wash(ctx,muzzle,rosePale,CGPoint(x:30,y:-8),CGPoint(x:32,y:13),rim:0xA36E69)
            dot(ctx,29.0,2.1,1.65,2.8,0x855254)
            dot(ctx,34.0,1.5,1.4,2.5,0x855254)
            brush(ctx,path([.m(25,-4),.q(32,-6,27,-8)]),0xFFF2DA,0.85,0.72)
            let ear = asleep
              ? path([.m(-16,-13),.q(-32,-9,-25,-19),.q(-21,4,-31,5),.q(-10,-4,-18,3),.q(-16,-13,-10,-9),.z])
              : path([.m(-15,-14),.c(-33,-20-flop,-20,-25,-31,-31),.c(-26,0,-34,-14,-31,-1),
                      .q(-17,8,-25,8),.q(-9,-8,-14,5),.q(-15,-14,-9,-12),.z])
            wash(ctx,ear,roseDeep,CGPoint(x:-28,y:-28),CGPoint(x:-18,y:9),rim:0xAD7168)
            let earInner = asleep
              ? path([.m(-22,-12),.q(-29,-8,-31,-15),.q(-21,0,-28,-1),.q(-18,-6,-15,-4),.z])
              : path([.m(-24,-20-flop),.q(-29,-17,-29,-26),.q(-23,3,-29,-3),.q(-15,-6,-17,2),.z])
            fill(ctx,earInner,0xA96566,0.47)
            brush(ctx,path([.m(-28,-14-flop*0.35),.q(-24,-4,-27,-9)]),0xF6D6B5,0.95,0.64)
            eye(ctx,12,-5,args,animal:0.86,iris:0x6C4F43)
            dot(ctx,7,6,3.7,2.0,0xCC7B74,0.26)
            brush(ctx,path([.m(19,14),.q(9,17,16,19)]),0x966561,1.0,0.68)
            // Three short, curved bristles sit only near the forehead.
            brush(ctx,path([.m(0,-17),.q(2,-21,2,-19),.m(4,-17),.q(7,-21,6,-20)]),0xB57968,0.9,0.56)
        }
    }

    static func pigSleeping(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs) {
        let rise = CGFloat(sin(args.phase*1.25))*1.3
        pigTail(ctx,args,x:50,y:145,asleep:true)
        // Rest heavy belly and tucked legs flat on the ground; head lies on
        // the foreleg, not suspended over a compressed standing shape.
        let body = path([.m(43,147),.c(72,118+rise,43,129,59,120+rise),.c(117,120+rise,88,110+rise,106,115+rise),
                         .c(135,144,131,128,137,136),.c(123,161,135,153,132,160),
                         .c(57,163,101,168,71,163),.q(43,147,43,161),.z])
        wash(ctx,body,rose,CGPoint(x:86,y:116+rise),CGPoint(x:75,y:165),rim:0xB07A6C)
        wash(ctx,path([.m(52,150),.c(97,137,59,139,88,136),.q(123,151,118,143),
                       .q(121,162,129,157),.q(58,162,87,166),.q(52,150,49,159),.z]),
             rosePale,CGPoint(x:88,y:137),CGPoint(x:88,y:165),alpha:0.93)
        pigLeg(ctx,CGPoint(x:75,y:144),CGPoint(x:83,y:163),far:false)
        pigHead(ctx,args,x:120,y:143,tilt:0.12,size:0.91,asleep:true)
        brush(ctx,path([.m(48,143),.q(60,132,47,136)]),0xAA7770,1.35,0.45)
        brush(ctx,path([.m(57,128),.q(82,120,67,118)]),0xFFF0D1,1.1,0.68)
    }

    static func pigRoll(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs) {
        // Signature roll: the spine is the contact side on the ground.
        // The pale belly faces upward, all four joints curl toward it.
        let rock = CGFloat(sin(args.phase*2.2))*0.065
        at(ctx,94,162,rock) {
            ctx.translateBy(x:-94,y:-162)
            pigTail(ctx,args,x:53,y:142)
            pigLeg(ctx,CGPoint(x:68,y:127),CGPoint(x:60,y:103),far:true,upward:true)
            pigLeg(ctx,CGPoint(x:115,y:126),CGPoint(x:120,y:103),far:true,upward:true)
            let body = path([.m(45,142),.c(78,116,43,122,62,116),.c(123,120,94,114,110,116),
                             .c(139,142,137,122,143,133),.c(117,160,138,155,128,160),
                             .c(61,163,99,165,78,165),.q(45,142,44,160),.z])
            wash(ctx,body,rose,CGPoint(x:90,y:116),CGPoint(x:90,y:162),rim:0xA9756C)
            let belly = path([.m(54,140),.c(82,118,48,124,67,120),.c(121,120,97,116,109,116),
                              .q(132,139,132,126),.c(96,147,124,147,113,140),.q(54,140,70,149),.z])
            wash(ctx,belly,rosePale,CGPoint(x:85,y:117),CGPoint(x:91,y:148))
            let kick = CGFloat(sin(args.phase*3.35))*5
            pigLeg(ctx,CGPoint(x:70,y:135),CGPoint(x:65-kick,y:101+abs(kick)),far:false,upward:true)
            pigLeg(ctx,CGPoint(x:112,y:134),CGPoint(x:108+kick,y:101+abs(kick)),far:false,upward:true)
            pigHead(ctx,args,x:119,y:141,tilt:-0.61,size:0.90)
            brush(ctx,path([.m(65,156),.q(90,160,77,160)]),0xA7736C,1.0,0.53)
        }
    }

    static func pigStanding(_ ctx: CGContext, _ args: StorybookPetRenderer.ZodiacRenderArgs) {
        let sit = args.posture == .signatureE
        let root = args.posture == .signatureA || args.cleaning
        let g = (args.walking || args.audioActive) ? CGFloat(sin(args.phase*2.3)) : (args.lifted ? CGFloat(sin(args.phase*4.8)):0)
        let breathe = CGFloat(sin(args.phase*1.25))*1.5
        let haunchY: CGFloat = sit ? 132:119
        let shoulderY: CGFloat = root ? 122:113
        pigTail(ctx,args,x:sit ? 61:49,y:haunchY+4)
        pigLeg(ctx,CGPoint(x:72,y:haunchY+15),CGPoint(x:73+g*6,y:164-max(0,-g)*5),far:true)
        pigLeg(ctx,CGPoint(x:119,y:shoulderY+18),CGPoint(x:125-g*6,y:164-max(0,g)*5),far:true)
        let body = path([.m(43,haunchY),.c(82,94+breathe,50,100,65,94+breathe),
                         .c(120,102+breathe,99,91+breathe,113,94+breathe),
                         .c(134,shoulderY+12,132,103+breathe,137,shoulderY+4),
                         .c(115,148,135,140,125,147),
                         .c(78,sit ? 162:149,104,150,92,sit ? 165:151),
                         .c(49,144,59,sit ? 164:150,50,151),
                         .q(43,haunchY,38,134),.z])
        wash(ctx,body,rose,CGPoint(x:83,y:93),CGPoint(x:85,y:154),rim:0xB08070)
        let belly = path([.m(48,132),.c(75,130,59,122,66,126),.c(119,129,95,137,113,128),
                          .q(125,142,131,134),.q(101,151,115,149),.q(73,sit ? 159:149,90,sit ? 164:152),
                          .q(48,144,55,152),.q(48,132,45,141),.z])
        wash(ctx,belly,rosePale,CGPoint(x:85,y:128),CGPoint(x:79,y:154),alpha:0.95)
        // Mineral shadow at haunch with sparse, dry-brush texture and warm
        // translucent cheek colour; no paper-cut cape or ornamental motifs.
        fill(ctx,path([.m(46,117),.c(66,101,50,108,56,101),.q(75,108,71,101),
                       .c(57,127,67,111,54,114),.q(52,142,52,135),.q(46,117,41,128),.z]),0xC18A73,0.33)
        brush(ctx,path([.m(58,111),.q(74,103,66,104)]),0xFFF1CF,1.45,0.72)
        brush(ctx,path([.m(57,126),.q(66,117,63,122)]),0xBA826E,1.15,0.48)
        brush(ctx,path([.m(60,135),.q(66,130,63,132)]),0xAD7567,0.90,0.39)
        let raised: CGFloat = args.typing || args.posture == .signatureB ? (args.rightPaw ? 10:5) : (sit ? 11:0)
        pigLeg(ctx,CGPoint(x:sit ? 71:62,y:haunchY+16),CGPoint(x:sit ? 80:64-g*6,y:165-max(0,g)*5),far:false)
        pigLeg(ctx,CGPoint(x:111,y:shoulderY+20),CGPoint(x:118+g*6+(sit ? 4:0),y:165-max(0,-g)*5-raised),far:false)
        // Rooting and sniffing lower the snout; celebratory pose raises it.
        let headY: CGFloat = root ? 130:(sit ? 118:109)
        let tilt: CGFloat = root ? 0.43:(args.posture == .signatureB || args.happy ? -0.15:(sit ? -0.21:0))
        pigHead(ctx,args,x:125,y:headY+breathe*0.3,tilt:tilt+CGFloat(sin(args.phase))*0.035,size:0.99)
        // Tiny red-and-celadon seal cord accent differentiates the blessing
        // pose without adding costume. Suppressed in ordinary roaming.
        if sit {
            brush(ctx,path([.m(108,shoulderY+1),.q(122,shoulderY+7,117,shoulderY+11)]),jade,2.7,0.90)
            dot(ctx,117,shoulderY+10,2.5,2.4,antiqueGold,0.92)
        }
    }
}

extension StorybookPetRenderer {
    static func drawInkRooster(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        if args.sleeping {
            InkRDP.roosterTail(ctx,args,folded:true)
            InkRDP.roosterBody(ctx,args,sleeping:true)
            InkRDP.roosterNeckHead(ctx,args,sleeping:true)
            return
        }
        let gait = args.walking || args.audioActive ? CGFloat(sin(args.phase*2.65)) : (args.lifted ? CGFloat(sin(args.phase*5.5)):0)
        let liftedFoot: CGFloat = args.posture == .signatureE || args.posture == .signatureD ? 10:0
        InkRDP.roosterTail(ctx,args)
        InkRDP.roosterLeg(ctx,x:94,footX:91-gait*9,y:163-max(0,gait)*9,front:false)
        InkRDP.roosterLeg(ctx,x:111,footX:114+gait*9,y:163-max(0,-gait)*9-liftedFoot,front:true)
        InkRDP.roosterBody(ctx,args)
        InkRDP.roosterNeckHead(ctx,args)
        if args.posture == .signatureA || args.happy {
            // A little calligraphy-like sound-mark for the morning crow,
            // placed clear of the silhouette, not a costume or text.
            let flicker = 0.55 + 0.20 * CGFloat(sin(args.phase*2.1))
            InkRDP.brush(ctx,InkRDP.path([.m(145,48),.q(151,43,147,44),.m(150,54),.q(157,53,154,52)]),InkRDP.antiqueGold,1.25,flicker)
        }
    }

    static func drawInkDog(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        if args.sleeping { InkRDP.dogSleeping(ctx,args) }
        else { InkRDP.dogBody(ctx,args) }
    }

    static func drawInkPig(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        if args.sleeping { InkRDP.pigSleeping(ctx,args) }
        else if args.posture == .signatureC { InkRDP.pigRoll(ctx,args) }
        else { InkRDP.pigStanding(ctx,args) }
    }
}
