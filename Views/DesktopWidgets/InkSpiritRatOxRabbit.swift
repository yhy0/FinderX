import CoreGraphics
import Foundation

// Mineral washes: a handful of broad, transparent pigment pools, a tapered
// calligraphic contour, and deliberate unpainted highlights. No image assets,
// particle simulation, texture generation or per-frame random numbers.
private struct RORBrush {
    let light: CGColor
    let pigment: CGColor
    let deep: CGColor
    let gradient: CGGradient

    init(_ light: UInt32, _ pigment: UInt32, _ deep: UInt32) {
        self.light = StorybookPetRenderer.hex(light)
        self.pigment = StorybookPetRenderer.hex(pigment)
        self.deep = StorybookPetRenderer.hex(deep)
        gradient = CGGradient(colorsSpace: StorybookPetRenderer.colorSpace,
                              colors: [self.light, self.pigment, self.deep] as CFArray,
                              locations: [0, 0.58, 1])!
    }

    func wash(_ c: CGContext, _ path: CGPath) {
        let r = path.boundingBoxOfPath
        c.saveGState()
        c.addPath(path)
        c.clip()
        c.drawLinearGradient(gradient, start: CGPoint(x: r.minX + r.width * 0.25, y: r.minY),
                             end: CGPoint(x: r.maxX, y: r.maxY), options: [])
        c.restoreGState()
    }

    static let rat = RORBrush(0xD0E4DE, 0x729E9A, 0x325A64)
    static let ox = RORBrush(0x99BDB2, 0x447D74, 0x214A49)
    static let rabbit = RORBrush(0xFFF5DE, 0xD9DCCB, 0x839D9A)
    static let ear = RORBrush(0xE9C3B3, 0xB96B68, 0x854F5B)
    static let horn = RORBrush(0xF5E8BC, 0xC49A58, 0x796247)
    static let red = RORBrush(0xF0BC79, 0xCA633E, 0x864747)

    static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    /// M, followed by cubic triples. The silhouette closes only for pigment pools.
    static func shape(_ start: CGPoint, _ curves: [(CGPoint, CGPoint, CGPoint)], closed: Bool = true) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        for (a, b, end) in curves { path.addCurve(to: end, control1: a, control2: b) }
        if closed { path.closeSubpath() }
        return path
    }
    static func stroke(_ c: CGContext, _ path: CGPath, _ rgb: UInt32, _ width: CGFloat, _ alpha: CGFloat = 1) {
        c.saveGState()
        c.setStrokeColor(StorybookPetRenderer.hex(rgb, alpha))
        c.setLineCap(.round); c.setLineJoin(.round)
        c.setLineWidth(width)
        c.addPath(path); c.strokePath()
        c.restoreGState()
    }
    static func flat(_ c: CGContext, _ path: CGPath, _ rgb: UInt32, _ alpha: CGFloat = 1) {
        c.setFillColor(StorybookPetRenderer.hex(rgb, alpha)); c.addPath(path); c.fillPath()
    }
    static func oval(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rgb: UInt32, _ alpha: CGFloat = 1) {
        c.setFillColor(StorybookPetRenderer.hex(rgb, alpha))
        c.fillEllipse(in: CGRect(x: x-w/2, y: y-h/2, width: w, height: h))
    }
    static func eye(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ args: StorybookPetRenderer.ZodiacRenderArgs, size: CGFloat = 1) {
        let k = size
        if args.sleeping || args.blink || args.happy {
            stroke(c, shape(p(x-5*k,y), [(p(x-2*k,y+4*k),p(x+2*k,y+4*k),p(x+5*k,y-1*k))], closed: false), 0x243C3D, 2*k)
        } else if args.expression == .fierce || args.expression == .majestic {
            flat(c, shape(p(x-6*k,y-2*k),[(p(x-1*k,y+1*k),p(x+3*k,y-1*k),p(x+6*k,y-4*k)),(p(x+3*k,y+7*k),p(x-3*k,y+7*k),p(x-6*k,y-2*k))]), 0x233A3C)
            oval(c,x+1*k,y+1*k,2.5*k,4*k,0xDCB65F)
        } else {
            oval(c,x,y,9*k,10*k,0x243437)
            oval(c,x+1.1*k,y-2*k,3.1*k,3.1*k,0xFFF5D9)
            oval(c,x-1*k,y+3*k,3*k,1.6*k,0xC7AB69,0.8)
        }
    }
    static func mark(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat = 1) {
        // Three restrained gold brush dashes, rather than a patterned costume.
        stroke(c, shape(p(x-7*s,y+2*s),[(p(x-2*s,y-4*s),p(x+2*s,y-4*s),p(x+7*s,y+2*s))], closed: false), 0xD9B875, 1.8*s)
        oval(c,x,y+4*s,3*s,3*s,0xBD6A52)
    }
}

extension StorybookPetRenderer {
    /// 子鼠：松烟青、杏朱。写意长尾自成一笔，尖吻、圆耳与拱背轮廓。
    static func drawInkRat(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let b = RORBrush.self
        let p = b.p
        let phase = args.phase
        let sleep = args.sleeping
        let upright = !sleep && (args.posture == .signatureA || args.posture == .signatureB || args.posture == .signatureC || args.posture == .signatureE || args.typing)
        let gait = args.walking || args.posture == .signatureD ? CGFloat(sin(phase*3.7))*9 : 0
        let breath = CGFloat(sin(phase*1.35))*1.4
        let wave = CGFloat(sin(phase*1.9))*5
        let tail = b.shape(p(70,145),[(p(38,156),p(20,144),p(29,124+wave)),
                                       (p(34,107+wave),p(58,111+wave),p(49,91+wave))],closed:false)
        if sleep {
            b.stroke(ctx,b.shape(p(60,143),[(p(36,159),p(91,169),p(138,151)),(p(151,145),p(145,143),p(140,147))],closed:false),0xA36D6F,4)
        } else {
            b.stroke(ctx,tail,0x694E59,4.5)
            b.stroke(ctx,tail,0xD8A5A2,2.1)
        }

        let bottom: CGFloat = 160
        let bodyTop: CGFloat = sleep ? 122 : (upright ? 88 : 108)
        let body = b.shape(p(53,144),[
            (p(51,bodyTop+17),p(68,bodyTop-8+breath),p(96,bodyTop)),
            (p(120,bodyTop+4),p(131,132),p(120,150)),
            (p(110,bottom+1),p(65,bottom+3),p(53,144))])
        b.rat.wash(ctx,body)
        b.stroke(ctx,b.shape(p(56,139),[(p(56,bodyTop+16),p(73,bodyTop-4),p(95,bodyTop))],closed:false),0x446569,1.8,0.72)
        b.flat(ctx,b.shape(p(65,139),[(p(69,119),p(82,113),p(96,119)),(p(113,137),p(93,151),p(80,149)),(p(71,149),p(66,146),p(65,139))]),0xA7C9C3,0.55)
        b.flat(ctx,b.shape(p(75,153),[(p(78,145),p(98,145),p(106+gait,154)),(p(107+gait,161),p(82,164),p(75,153))]),0x5F8888)
        b.oval(ctx,103+gait,159,18,5,0xA36D6F)

        let hx: CGFloat = sleep ? 122 : (upright ? 118 : 122)
        let hy: CGFloat = sleep ? 139 : (upright ? 84 : 107)
        let tilt: CGFloat = args.posture == .signatureE || args.posture == .signatureB ? -0.25 : (args.posture == .signatureA ? 0.10 : 0)
        ctx.saveGState(); ctx.translateBy(x:hx,y:hy+breath); ctx.rotate(by:tilt)
        let farEar = CGPath(ellipseIn:CGRect(x:-8,y:-31,width:24,height:26),transform:nil)
        b.rat.wash(ctx,farEar)
        let head = b.shape(p(-34,-2),[(p(-30,-26),p(-8,-30),p(9,-18)),(p(19,-10),p(27,-4),p(39,3)),
                                      (p(28,17),p(5,22),p(-17,17)),(p(-33,13),p(-37,5),p(-34,-2))])
        b.rat.wash(ctx,head)
        let ear = b.shape(p(-23,-10),[(p(-47,-29),p(-37,-46),p(-17,-43)),(p(4,-41),p(4,-16),p(-12,-8)),(p(-16,-6),p(-20,-7),p(-23,-10))])
        b.rat.wash(ctx,ear)
        b.ear.wash(ctx,b.shape(p(-23,-15),[(p(-36,-30),p(-31,-38),p(-19,-36)),(p(-8,-34),p(-8,-19),p(-17,-15))]))
        b.flat(ctx,b.shape(p(-20,7),[(p(-8,4),p(9,2),p(32,5)),(p(18,17),p(-3,19),p(-13,14))]),0xE8E8CD,0.85)
        b.eye(ctx,10,-4,args,size:0.9)
        b.oval(ctx,36,3,8,6,0x875657)
        for n in 0..<3 {
            let y = CGFloat(n)*3
            b.stroke(ctx,b.shape(p(25,10),[(p(32,8+y),p(41,7+y),p(45,7+y))],closed:false),0x536D6C,0.9,0.78)
        }
        b.mark(ctx,-2,-15,0.67)
        ctx.restoreGState()
        if !sleep {
            let pawY: CGFloat = upright ? 120 : 150
            let reach: CGFloat = args.posture == .signatureC ? -12 + abs(wave)*0.5 : 0
            b.stroke(ctx,b.shape(p(106,bodyTop+27),[(p(117,pawY-5),p(126+reach,pawY),p(133+reach,pawY+4))],closed:false),0x557E80,11)
            b.oval(ctx,134+reach,pawY+4,12,8,0xD3A09A)
            if args.posture == .signatureA {
                b.horn.wash(ctx,b.shape(p(130,112),[(p(140,104),p(149,106),p(154,115)),(p(152,125),p(136,129),p(130,120))]))
                b.oval(ctx,143,115,4,4,0x9B7446,0.75)
            }
        }
    }

    /// 丑牛：青瓷厚重体格、古金弯角和四肢蹄线，低头卧息与昂首不同剪影。
    static func drawInkOx(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let b = RORBrush.self; let p = b.p
        let reclining = args.sleeping || args.posture == .signatureB
        let walking = args.walking || args.posture == .signatureD
        let step = walking ? CGFloat(sin(args.phase*3.1))*10 : 0
        let breath = CGFloat(sin(args.phase*1.2))*1.7
        let bodyY: CGFloat = reclining ? 131 : 111
        let tailY = bodyY + CGFloat(sin(args.phase*1.7))*6
        b.stroke(ctx,b.shape(p(48,bodyY),[(p(35,bodyY-5),p(31,tailY+12),p(27,tailY+16))],closed:false),0x325C57,4.5)
        b.flat(ctx,b.shape(p(31,tailY+10),[(p(17,tailY+9),p(13,tailY+20),p(20,tailY+25)),(p(29,tailY+26),p(31,tailY+18),p(31,tailY+10))]),0x234B4D)
        // Far limbs first. Hoof trajectory offsets with opposed pairs.
        if !reclining {
            for (x,d) in [(CGFloat(67),-step),(CGFloat(117),step)] {
                b.stroke(ctx,b.shape(p(x,127),[(p(x+3,138),p(x+d,148),p(x+d,158))],closed:false),0x38635D,10)
                b.oval(ctx,x+d,160,13,6,0x29484B)
            }
        }
        let back = b.shape(p(42,bodyY+7),[(p(43,bodyY-28),p(73,bodyY-30+breath),p(103,bodyY-19)),
                                              (p(125,bodyY-22),p(144,bodyY-12),p(145,bodyY+13)),
                                              (p(146,bodyY+29),p(90,bodyY+29),p(61,bodyY+22)),
                                              (p(50,bodyY+21),p(44,bodyY+18),p(42,bodyY+7))])
        b.ox.wash(ctx,back)
        b.flat(ctx,b.shape(p(49,bodyY),[(p(55,bodyY-24),p(72,bodyY-23),p(98,bodyY-18)),(p(86,bodyY-2),p(67,bodyY+5),p(49,bodyY))]),0xB1C9B1,0.43)
        b.stroke(ctx,b.shape(p(46,bodyY-1),[(p(53,bodyY-19),p(69,bodyY-25),p(95,bodyY-21))],closed:false),0x36665C,2.3,0.8)
        if reclining {
            b.oval(ctx,80,158,42,9,0x3D6E65)
            b.oval(ctx,126,159,37,8,0x2C5251)
        } else {
            for (x,d) in [(CGFloat(58),step),(CGFloat(129),-step)] {
                let dig = args.posture == .signatureA && x > 100 ? abs(CGFloat(sin(args.phase*4)))*10 : 0
                b.stroke(ctx,b.shape(p(x,126),[(p(x+2,141),p(x+d+dig,143),p(x+d+dig,157-dig*0.8))],closed:false),0x548478,13)
                b.oval(ctx,x+d+dig,159-dig*0.8,17,8,0x264A49)
                b.stroke(ctx,b.shape(p(x+d+dig,158-dig*0.8),[(p(x+d+dig,159),p(x+d+dig,161),p(x+d+dig,162-dig*0.8))],closed:false),0xB0B39A,1,0.55)
            }
        }
        let headX: CGFloat = 132
        let headY: CGFloat = reclining ? 132 : 104
        let lift: CGFloat = args.posture == .signatureC || args.posture == .signatureE ? -0.24 : (args.posture == .signatureA ? 0.22 : 0.0)
        ctx.saveGState(); ctx.translateBy(x:headX,y:headY+breath*0.35); ctx.rotate(by:lift)
        let hornFar = b.shape(p(2,-20),[(p(16,-43),p(13,-53),p(8,-61)),(p(29,-46),p(31,-25),p(16,-14))])
        b.horn.wash(ctx,hornFar)
        b.ox.wash(ctx,b.shape(p(0,-21),[(p(15,-36),p(32,-27),p(23,-13)),(p(15,-8),p(8,-12),p(0,-21))]))
        let head = b.shape(p(-27,-14),[(p(-22,-37),p(6,-36),p(17,-17)),(p(22,-10),p(21,2),p(32,12)),
                                     (p(35,30),p(5,37),p(-12,24)),(p(-25,16),p(-31,1),p(-27,-14))])
        b.ox.wash(ctx,head)
        let hornNear = b.shape(p(-22,-20),[(p(-43,-30),p(-47,-48),p(-39,-60)),(p(-37,-49),p(-31,-41),p(-18,-39)),(p(-6,-35),p(-5,-28),p(-12,-21))])
        b.horn.wash(ctx,hornNear)
        b.ox.wash(ctx,b.shape(p(-19,-13),[(p(-40,-29),p(-47,-14),p(-37,-6)),(p(-27,2),p(-19,-2),p(-19,-13))]))
        b.ear.wash(ctx,b.shape(p(-23,-11),[(p(-34,-20),p(-39,-12),p(-34,-8)),(p(-28,-4),p(-25,-7),p(-23,-11))]))
        b.flat(ctx,b.shape(p(-16,-19),[(p(-13,-25),p(-2,-25),p(3,-16)),(p(7,-6),p(3,0),p(-2,4)),(p(-8,-3),p(-14,-11),p(-16,-19))]),0xD0D9B5,0.87)
        b.eye(ctx,5,-7,args,size:1.1)
        let muzzle = b.shape(p(-6,13),[(p(3,4),p(24,7),p(31,16)),(p(33,27),p(17,32),p(3,28)),(p(-5,26),p(-10,19),p(-6,13))])
        b.rabbit.wash(ctx,muzzle)
        b.oval(ctx,21,15,7,4,0x52726B)
        b.oval(ctx,2,16,5,4,0x52726B)
        let chew = args.posture == .signatureB ? abs(CGFloat(sin(args.phase*3.5)))*4 : (args.posture == .signatureC ? 4 : 0)
        b.stroke(ctx,b.shape(p(7,25),[(p(12,26+chew),p(24,26+chew),p(27,22))],closed:false),0x466862,1.7)
        b.mark(ctx,-6,-18,0.7)
        ctx.restoreGState()
    }

    /// 卯兔：月白、淡青和朱砂。细长耳脉、起伏背线与长后足区别于鼠。
    static func drawInkRabbit(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        let b = RORBrush.self; let p = b.p
        let sleep = args.sleeping
        let poised = !sleep && (args.posture == .signatureA || args.posture == .signatureB || args.posture == .signatureC || args.posture == .signatureE)
        let leap = args.walking || args.posture == .signatureD
        let step = leap ? CGFloat(sin(args.phase*3.2))*12 : 0
        let breath = CGFloat(sin(args.phase*1.25))*1.5
        let bodyY: CGFloat = sleep ? 135 : (poised ? 111 : 127)
        b.rabbit.wash(ctx,CGPath(ellipseIn:CGRect(x:35,y:bodyY-8,width:27,height:28),transform:nil))
        let body = b.shape(p(45,142),[(p(40,bodyY-22),p(57,bodyY-36+breath),p(91,bodyY-30)),
                                      (p(124,bodyY-30),p(140,bodyY-9),p(134,144)),
                                      (p(130,161),p(66,167),p(45,142))])
        b.rabbit.wash(ctx,body)
        b.flat(ctx,b.shape(p(49,137),[(p(45,bodyY-17),p(67,bodyY-34),p(91,bodyY-26)),
                                      (p(89,bodyY-12),p(77,137),p(49,137))]),0xA0B9B3,0.45)
        b.stroke(ctx,b.shape(p(48,139),[(p(43,bodyY-16),p(60,bodyY-30),p(86,bodyY-29))],closed:false),0x748E8B,1.8,0.8)
        b.rabbit.wash(ctx,b.shape(p(67,139),[(p(57,119),p(91,116),p(100,140)),
                                             (p(114+step,146),p(112+step,157),p(98+step,160)),
                                             (p(82+step,166),p(64,161),p(67,139))]))
        b.stroke(ctx,b.shape(p(68,140),[(p(65,128),p(81,119),p(94,134))],closed:false),0x8BA39D,1.7,0.84)

        let hx: CGFloat = sleep ? 134 : (poised ? 131 : 127)
        let hy: CGFloat = sleep ? 143 : (poised ? 92 : 112)
        let earSwing = CGFloat(sin(args.phase*1.65))*0.09 + (leap ? step*0.014 : 0)
        ctx.saveGState(); ctx.translateBy(x:hx,y:hy+breath*0.45)
        ctx.rotate(by:args.posture == .signatureE || args.posture == .signatureB ? -0.2 : 0)
        // Long ears laid back while sleeping; independent angles for a living silhouette.
        func ear(_ offset: CGFloat, _ angle: CGFloat, near: Bool) {
            ctx.saveGState(); ctx.translateBy(x:offset,y:-13); ctx.rotate(by:angle)
            let h: CGFloat = near ? 64 : 58
            b.rabbit.wash(ctx,b.shape(p(-7,7),[(p(-20,-h*0.3),p(-17,-h+8),p(-7,-h)),
                                                 (p(10,-h-5),p(20,-h*0.36),p(9,-9)),
                                                 (p(6,3),p(1,10),p(-7,7))]))
            b.ear.wash(ctx,b.shape(p(-4,-7),[(p(-10,-h*0.44),p(-10,-h+12),p(-5,-h+9)),
                                              (p(5,-h+5),p(10,-h*0.38),p(4,-10)),
                                              (p(2,-4),p(-1,-3),p(-4,-7))]))
            b.stroke(ctx,b.shape(p(-11,-17),[(p(-14,-h*0.45),p(-13,-h+9),p(-7,-h))],closed:false),0x8AA5A0,1.1,0.62)
            ctx.restoreGState()
        }
        ear(5,sleep ? -1.25 : 0.18-earSwing,near:false)
        ear(-15,sleep ? -1.42 : -0.32+earSwing,near:true)
        let head = b.shape(p(-29,-5),[(p(-28,-24),p(-6,-31),p(14,-18)),
                                      (p(24,-12),p(22,-5),p(35,5)),
                                      (p(37,19),p(17,24),p(-2,20)),
                                      (p(-22,18),p(-33,11),p(-29,-5))])
        b.rabbit.wash(ctx,head)
        b.flat(ctx,b.shape(p(4,8),[(p(18,0),p(26,2),p(34,7)),(p(35,18),p(12,22),p(6,17))]),0xFAEDD4,0.8)
        b.eye(ctx,8,-5,args,size:1.0)
        b.oval(ctx,30,5,7,5,0xAD6764)
        b.stroke(ctx,b.shape(p(27,9),[(p(27,15),p(20,15),p(18,12))],closed:false),0x7E8D85,1.3)
        b.mark(ctx,-6,-18,0.7)
        ctx.restoreGState()

        if !sleep {
            let y: CGFloat = poised ? 125 : 154
            let wash = args.posture == .signatureC ? -17 - abs(step)*0.2 : 0
            b.stroke(ctx,b.shape(p(116,bodyY-5),[(p(126,y-9),p(137,y+wash),p(144+step*0.3,y+wash))],closed:false),0xC1D1C5,10.5)
            b.oval(ctx,144+step*0.3,y+wash,16,8,0xE8E0C9)
            if args.posture == .signatureA {
                b.red.wash(ctx,b.shape(p(142,118),[(p(143,105),p(158,105),p(161,115)),(p(157,128),p(145,135),p(142,118))]))
                b.stroke(ctx,b.shape(p(154,110),[(p(152,98),p(163,96),p(165,91))],closed:false),0x65978A,3.4)
                b.stroke(ctx,b.shape(p(156,110),[(p(164,105),p(169,103),p(171,97))],closed:false),0x65978A,2.7)
            }
        }
    }
}
