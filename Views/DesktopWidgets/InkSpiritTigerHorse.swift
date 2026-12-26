import AppKit
import CoreGraphics
import Foundation

// 寅虎、午马 · 设色写意
// Animal-first silhouettes, hand-shaped ink accents and transparent mineral
// washes. No per-frame noise images or bitmaps: gradients are cached and all
// paper/flying-white texture is made of a few clipped, deterministic strokes.
private extension CGMutablePath {
    func thM(_ x: CGFloat, _ y: CGFloat) { move(to: CGPoint(x: x, y: y)) }
    func thL(_ x: CGFloat, _ y: CGFloat) { addLine(to: CGPoint(x: x, y: y)) }
    func thQ(_ x: CGFloat, _ y: CGFloat, _ cx: CGFloat, _ cy: CGFloat) {
        addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
    }
    func thC(_ x: CGFloat, _ y: CGFloat, _ c1x: CGFloat, _ c1y: CGFloat, _ c2x: CGFloat, _ c2y: CGFloat) {
        addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: c1x, y: c1y), control2: CGPoint(x: c2x, y: c2y))
    }
}

private enum InkTH {
    static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    static func path(_ build: (CGMutablePath) -> Void) -> CGPath {
        let shape = CGMutablePath()
        build(shape)
        return shape
    }
    static func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        StorybookPetRenderer.hex(rgb, alpha)
    }
    static let ink = color(0x231F1E)
    static let inkSoft = color(0x4D3B2C, 0.72)
    static let paper = color(0xF6E9D0)
    static let tigerCream = color(0xF5E4BD)
    static let gold = color(0xB77A29)
    static let Vermilion = color(0xAE342C)
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func gradient(_ palette: [UInt32]) -> CGGradient {
        let colors = palette.map { color($0) }
        return CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
    }
    // Warm 藤黄 and ochre earth washed into darker ink shadows.
    static let tigerWash = gradient([0xE9C283, 0xD7A051, 0xB66A32, 0x8C4F26])
    static let tigerLighter = gradient([0xF1D39B, 0xDCAA60, 0xA86A36])
    static let tigerFar = gradient([0xBB8653, 0x8D5637, 0x693B2A])
    static let tigerLegWash = gradient([0xB7773E, 0xCE9953, 0xAD6B38, 0xC49356])
    static let tigerWhite = gradient([0xFFF2DA, 0xE9D9B7, 0xC8A782])
    // Cinnabar, vermilion earth and warm brown are a traditional palette for horses.
    static let horseWash = gradient([0xE1AA81, 0xBD6E49, 0x99503B, 0x68382D])
    static let horseLight = gradient([0xF0BB8F, 0xC67952, 0x8E4935])
    static let horseFar = gradient([0xA77560, 0x74483D, 0x4A3330])
    static let horseLegWash = gradient([0xA95B41, 0xBE7752, 0x8B4C37])
    static let maneWash = gradient([0x766250, 0x3B302C, 0x252324])
    static let hoofWash = gradient([0x6E5543, 0x3E3029, 0x211F1E])
    // Pigment gathers where the wet brush rested, leaving soft-edged color
    // pools instead of a flat digital fill. The transparent gradients are
    // shared immutable CGGradients (not per-frame image textures).
    static let pool = CGGradient(colorsSpace: space, colors: [color(0x85422A,0.20),color(0x85422A,0.0)] as CFArray, locations: nil)!
    static let bloom = CGGradient(colorsSpace: space, colors: [color(0xFFDDA1,0.19),color(0xFFDDA1,0.0)] as CFArray, locations:nil)!

    static func fill(_ ctx: CGContext, _ shape: CGPath, _ pigment: CGColor) {
        ctx.addPath(shape); ctx.setFillColor(pigment); ctx.fillPath()
    }
    static func stroke(_ ctx: CGContext, _ shape: CGPath, _ pigment: CGColor, _ width: CGFloat) {
        ctx.saveGState()
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.addPath(shape); ctx.setStrokeColor(pigment); ctx.setLineWidth(width); ctx.strokePath()
        ctx.restoreGState()
    }
    static func oval(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ pigment: CGColor) {
        ctx.setFillColor(pigment)
        ctx.fillEllipse(in: CGRect(x: x-rx, y: y-ry, width: rx*2, height: ry*2))
    }
    static func wash(_ ctx: CGContext, _ shape: CGPath, _ pigment: CGGradient,
                     outline: CGColor? = nil, width: CGFloat = 0.78,
                     diagonal: Bool = false) {
        let b = shape.boundingBoxOfPath
        guard b.width > 0, b.height > 0 else { return }
        ctx.saveGState()
        ctx.addPath(shape); ctx.clip()
        let start = diagonal ? p(b.maxX, b.minY) : p(b.midX, b.minY)
        let end = diagonal ? p(b.minX, b.maxY) : p(b.midX, b.maxY)
        ctx.drawLinearGradient(pigment, start: start, end: end,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        // Broad off-center radial washes on substantial organic surfaces;
        // skip the tiny hooves and ears to keep frame cost bounded.
        if b.width > 33 && b.height > 25 {
            let radius=max(10.0,b.width*0.37)
            let low=p(b.minX+b.width*0.27,b.minY+b.height*0.77)
            let high=p(b.minX+b.width*0.65,b.minY+b.height*0.26)
            ctx.drawRadialGradient(pool,startCenter:low,startRadius:0,endCenter:low,endRadius:radius,options:[])
            ctx.drawRadialGradient(bloom,startCenter:high,startRadius:0,endCenter:high,endRadius:radius*0.75,options:[])
        }
        ctx.restoreGState()
        if let outline { stroke(ctx, shape, outline, width) }
    }
    // Sparse fixed marks give the wash a mineral / Xuan-paper grain. Avoid
    // RNG, texture caches, or bitmap allocation while the animal animates.
    static func grain(_ ctx: CGContext, _ shape: CGPath, light: CGColor, dark: CGColor, seed: Int) {
        let b = shape.boundingBoxOfPath
        guard b.width > 0, b.height > 0 else { return }
        ctx.saveGState(); ctx.addPath(shape); ctx.clip()
        for i in 0..<25 {
            let u = CGFloat((i * 73 + seed * 17) % 101) / 101
            let v = CGFloat((i * 47 + seed * 29) % 103) / 103
            let x = b.minX + b.width * u, y = b.minY + b.height * v
            let len = 1.1 + CGFloat(i % 4) * 0.66
            let accent = i % 3 == 0 ? dark : light
            stroke(ctx, path { $0.thM(x, y); $0.thQ(x+len, y-0.35, x+len*0.44, y-0.62) }, accent,
                   i % 4 == 0 ? 0.64 : 0.40)
        }
        ctx.restoreGState()
    }

    // A broad brush stripe with tapered ends instead of a mechanical line or
    // repeating dash. The top of the curve swells and the tip falls to a point.
    static func tigerStripe(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ depth: CGFloat,
                            _ width: CGFloat, reverse: Bool = false) -> CGPath {
        let dir: CGFloat = reverse ? -1 : 1
        return path { s in
            s.thM(x-width/2, y)
            s.thC(x+dx, y+depth, x+dir*2, y+depth*0.23, x+dx-dir*4, y+depth*0.66)
            s.thC(x+width/2,y+0.2,x+dx+dir*5,y+depth*0.57,x+width+dir*2,y+depth*0.17)
            s.closeSubpath()
        }
    }
    static func legPath(_ joints: [CGPoint], widths: [CGFloat], toe: CGFloat, hoof: Bool) -> CGPath {
        // Joint-attached anatomical profile. Rounded transitions taper into
        // feline paws or the narrow equine cannon and angular hoof.
        let n = min(joints.count, widths.count)
        guard n >= 3 else { return CGMutablePath() }
        var left = [CGPoint](), right = [CGPoint]()
        left.reserveCapacity(n); right.reserveCapacity(n)
        for i in 0..<n {
            let i0 = max(0, i-1), i1 = min(n-1, i+1)
            let v = CGPoint(x: joints[i1].x-joints[i0].x, y: joints[i1].y-joints[i0].y)
            let len = max(0.1, hypot(v.x,v.y)), nx = -v.y/len, ny = v.x/len
            left.append(p(joints[i].x+nx*widths[i], joints[i].y+ny*widths[i]))
            right.append(p(joints[i].x-nx*widths[i], joints[i].y-ny*widths[i]))
        }
        let foot = joints[n-1], r = widths[n-1]
        func smooth(_ points: [CGPoint], into s: CGMutablePath) {
            for i in 1..<points.count {
                let a=points[i-1], z=points[i]
                let previous=points[max(0,i-2)], next=points[min(points.count-1,i+1)]
                let c1=p(a.x+(z.x-previous.x)*0.15,a.y+(z.y-previous.y)*0.15)
                let c2=p(z.x-(next.x-a.x)*0.15,z.y-(next.y-a.y)*0.15)
                s.addCurve(to:z,control1:c1,control2:c2)
            }
        }
        return path { s in
            s.move(to: left[0]);smooth(left,into:s)
            if hoof {
                s.thL(foot.x-r-0.5,foot.y+2.2)
                s.thL(foot.x+toe,foot.y+2.1)
                s.thQ(right[n-1].x,right[n-1].y,foot.x+toe+1,foot.y-1)
            } else {
                s.thQ(foot.x-r-0.5,foot.y+2,foot.x-r-1.3,foot.y+1.3)
                s.thC(foot.x+toe,foot.y+1,foot.x-r,foot.y+3.7,foot.x+toe+1.7,foot.y+3.3)
                s.thQ(right[n-1].x,right[n-1].y,foot.x+toe+2.4,foot.y-1.5)
            }
            smooth(Array(right.reversed()),into:s)
            // The upper muscle is rounded, partly buried in the torso. A
            // straight cap would read as a glued-on paper trapezoid.
            s.thQ(left[0].x,left[0].y,joints[0].x,joints[0].y-5.0)
            s.closeSubpath()
        }
    }
    static func lowerContour(_ ctx:CGContext,_ shape:CGPath,hip:CGPoint,ink:CGColor,width:CGFloat) {
        let b=shape.boundingBoxOfPath
        ctx.saveGState()
        ctx.clip(to:CGRect(x:b.minX-2,y:hip.y+5,width:b.width+4,height:max(1,b.maxY-hip.y)))
        stroke(ctx,shape,ink,width)
        ctx.restoreGState()
    }
    static func tigerLeg(_ ctx: CGContext, joints: [CGPoint], widths: [CGFloat], near: Bool) {
        let shape = legPath(joints, widths: widths, toe: 6.5, hoof: false)
        wash(ctx, shape, near ? tigerLegWash : tigerFar, outline: near ? nil : color(0x4D3023,0.35))
        if near {lowerContour(ctx,shape,hip:joints[0],ink:color(0x4D3023,0.50),width:0.76)}
        let foot = joints[joints.count-1]
        ctx.saveGState(); ctx.addPath(shape); ctx.clip()
        // Paws are lighter than the leg; two broken stripes follow the bent
        // joint rather than crossing empty space in a swinging stride.
        oval(ctx, foot.x+1.3,foot.y+0.8,8.6,5.1,color(0xEBD19D,near ? 0.93 : 0.65))
        for (i,t) in [0.40,0.70].enumerated() {
            let top = joints[0]
            let y = top.y+(foot.y-top.y)*CGFloat(t)
            let x = top.x+(foot.x-top.x)*CGFloat(t)+2
            fill(ctx, path {
                $0.thM(x-17,y-1);$0.thQ(x+11,y-0.4,x-4,y+5)
                $0.thQ(x-17,y-4,x-4,y+0.2);$0.closeSubpath()
            }, color(0x332522, near ? (i == 0 ? 0.86 : 0.72) : 0.55))
        }
        ctx.restoreGState()
        if near {
            for i in 0..<2 {
                let xx = foot.x+1+CGFloat(i)*2.8
                stroke(ctx,path{$0.thM(xx,foot.y-0.5);$0.thQ(xx-0.4,foot.y+2.0,xx-0.8,foot.y+0.6)},color(0x5D3C2B,0.62),0.65)
            }
        }
    }

    static func horseLeg(_ ctx: CGContext, joints: [CGPoint], widths: [CGFloat], near: Bool) {
        let shape = legPath(joints,widths:widths,toe:5.5,hoof:true)
        wash(ctx,shape,near ? horseLegWash : horseFar,outline:near ? nil:color(0x5D352C,0.45),width:0.82)
        if near {lowerContour(ctx,shape,hip:joints[0],ink:color(0x5D352C,0.55),width:0.80)}
        let foot=joints[joints.count-1], r=widths[widths.count-1]
        let hoof = path { s in
            s.thM(foot.x-r-0.3,foot.y-3.4)
            s.thQ(foot.x+r+0.7,foot.y-3.0,foot.x+0.1,foot.y-4.4)
            s.thL(foot.x+5.5,foot.y+2.1);s.thL(foot.x-r-0.5,foot.y+2.1);s.closeSubpath()
        }
        wash(ctx,hoof,hoofWash,outline:color(0x2A2220,0.7),width:0.68)
        stroke(ctx,path{$0.thM(foot.x-r,foot.y+0.7);$0.thL(foot.x+4.0,foot.y+0.7)},color(0xB29B7B,0.36),0.55)
        if near, joints.count >= 3 {
            let joint=joints[joints.count-2]
            stroke(ctx,path{$0.thM(joint.x-1.7,joint.y-2.2);$0.thQ(foot.x-0.7,foot.y-4.8,joint.x+0.9,joint.y+1.9)},color(0xF7C6A2,0.57),0.95)
        }
    }
}

extension StorybookPetRenderer {
    // MARK: 寅虎 · 斑斓山君 (four-beat stalking gait)
    static func drawInkTiger(_ ctx: CGContext, _ args: ZodiacRenderArgs) {
        if args.sleeping { drawInkTigerResting(ctx,args);return }
        let phase=CGFloat(args.phase)
        let breathe=sin(phase*1.2)*1.35
        let crouch=args.posture == .signatureA
        let roar=args.posture == .signatureB
        let stretch=args.posture == .signatureC
        let patrol=args.posture == .signatureD
        let proud=args.posture == .signatureE
        let motion=args.walking || patrol || args.lifted
        let crouchY: CGFloat=crouch ? 10 : 0
        let shoulderY: CGFloat=crouch ? 10 : (stretch ? 15 : 0)
        let tailWave=sin(phase*1.45)*5.3
        // Tail is an organic tapered S-curve. Rings are broad pigment
        // marks clipped into its silhouette, rather than dashes.
        let tail=InkTH.path { s in
            s.thM(53,109+crouchY*0.3)
            s.thC(20,100+tailWave,36,111,23,113)
            s.thC(17,74+tailWave-(proud ? 8:0),11,89+tailWave,9,79+tailWave)
            s.thC(30,64+tailWave-(proud ? 8:0),23,66+tailWave-(proud ? 8:0),32,60+tailWave-(proud ? 8:0))
            s.thC(25,78+tailWave-(proud ? 8:0),36,69+tailWave-(proud ? 8:0),29,73+tailWave-(proud ? 8:0))
            s.thC(30,100+tailWave,20,86+tailWave,23,97+tailWave)
            s.thC(55,114+crouchY*0.3,37,107+tailWave,46,107)
            s.closeSubpath()
        }
        InkTH.wash(ctx,tail,InkTH.tigerLighter,outline:InkTH.color(0x4D3022,0.52),width:0.85,diagonal:true)
        ctx.saveGState();ctx.addPath(tail);ctx.clip()
        let tips: [(CGFloat,CGFloat,CGFloat,CGFloat)] = [(27,67+tailWave-(proud ? 8:0),12,5),(16,79+tailWave-(proud ? 5:0),13,4.3),(18,91+tailWave,14,4.5),(29,103+tailWave,10,4),(42,111,4.5,8)]
        for (x,y,w,h) in tips {
            InkTH.fill(ctx,InkTH.path{s in s.thM(x-w,y-h);s.thQ(x+w,y-h+1,x,y+h*0.4);s.thL(x+w,y+h);s.thQ(x-w,y+h,x,y+h*0.2);s.closeSubpath()},InkTH.color(0x2C2220,0.91))
        }
        ctx.restoreGState()

        func foot(_ x: CGFloat,_ offset: CGFloat,_ amp: CGFloat = 11) -> CGPoint {
            let wave=phase*2.15+offset
            let swing=motion ? sin(wave)*amp : 0
            let lift=motion ? max(0,cos(wave))*7.0 : 0
            let raised=args.lifted ? 10+max(0,sin(wave))*8 : 0
            return InkTH.p(x+swing,161.5-lift-raised)
        }
        let hindFar=foot(65,CGFloat.pi), frontFar=foot(130,CGFloat.pi*1.5)
        let hindNear=foot(53,0), frontNormal=foot(119,CGFloat.pi*0.5)
        let frontNear=InkTH.p(frontNormal.x+(stretch ? 22 : (crouch ? 6 : 0)),
                             frontNormal.y-(args.typing && args.rightPaw ? 10 : (roar ? 3 : 0)))
        let frontFarPose=InkTH.p(frontFar.x+(stretch ? 12 : 0),frontFar.y-(args.typing && !args.rightPaw ? 9 : 0))
        // Far limbs first. Four different gait phases preserve a planted,
        // stalking cadence rather than swinging both hind legs together.
        InkTH.tigerLeg(ctx,joints:[InkTH.p(65,114+crouchY),InkTH.p(72+(hindFar.x-65)*0.4,133+crouchY*0.4),
                                    InkTH.p(hindFar.x-8,148),hindFar],widths:[10,7.2,3.8,4.3],near:false)
        InkTH.tigerLeg(ctx,joints:[InkTH.p(124,115+shoulderY),InkTH.p(121+(frontFarPose.x-130)*0.45,138+shoulderY*0.35),
                                    InkTH.p(frontFarPose.x-1.8,149),frontFarPose],widths:[8.0,4.9,3.5,4.2],near:false)

        // Low-slung real tiger anatomy: thick high shoulders, narrow waist,
        // muscular rounded quarters; fur silhouette breaks remain subtle.
        let body=InkTH.path { s in
            s.thM(47,104+crouchY*0.5+breathe)
            s.thC(81,99+crouchY*0.55,54,92+crouchY*0.5,69,94+crouchY*0.6)
            s.thC(111,86+shoulderY+breathe,95,100+crouchY*0.7,97,88+shoulderY)
            s.thC(130,92+shoulderY,121,83+shoulderY,128,86+shoulderY)
            s.thQ(145,108+shoulderY,138,101+shoulderY)
            s.thC(130,131+shoulderY*0.5,141,124+shoulderY,136,129+shoulderY)
            s.thC(90,132+crouchY*0.5,118,135+shoulderY*0.2,108,136+crouchY*0.45)
            s.thC(59,133+crouchY*0.5,79,129+crouchY*0.6,69,136+crouchY*0.5)
            s.thC(47,104+crouchY*0.5+breathe,42,125+crouchY*0.5,42,115+crouchY*0.5)
            s.closeSubpath()
        }
        InkTH.wash(ctx,body,InkTH.tigerWash,outline:InkTH.color(0x543723,0.55),width:0.9)
        ctx.saveGState();ctx.addPath(body);ctx.clip()
        // Reserve the white belly as a curved negative-space brush wash rather
        // than a mechanical oval. Longer tapered stripes follow the ribs.
        let belly=InkTH.path { s in
            s.thM(53,127+crouchY*0.5)
            s.thC(96,124+crouchY*0.5,65,127+crouchY*0.4,82,127+crouchY)
            s.thC(132,117+shoulderY*0.5,114,127+shoulderY*0.2,122,122+shoulderY)
            s.thL(139,142+shoulderY);s.thL(52,145+crouchY);s.closeSubpath()
        }
        InkTH.fill(ctx,belly,InkTH.color(0xF3DFB9,0.90))
        InkTH.fill(ctx,InkTH.path{s in s.thM(48,103+crouchY);s.thC(84,98+crouchY,61,97+crouchY,72,102+crouchY);s.thQ(51,112+crouchY,64,111+crouchY);s.closeSubpath()},InkTH.color(0xF1CA7F,0.33))
        let stripes:[(CGFloat,CGFloat,CGFloat,CGFloat,CGFloat)] = [
            (52,97+crouchY*0.5,13,27,8),(65,94+crouchY*0.5,-4,32,7),
            (79,97+crouchY*0.55,7,22,7),(91,94+shoulderY*0.2,-5,36,7.8),
            (105,90+shoulderY,-7,39,8.4),(121,88+shoulderY,-5,31,8.0),(133,96+shoulderY,-5,23,7.8)
        ]
        for (i,mark) in stripes.enumerated() {
            InkTH.fill(ctx,InkTH.tigerStripe(mark.0,mark.1,mark.2,mark.3,mark.4,reverse:i%3==1),InkTH.color(0x2C2523,i%2==0 ? 0.93:0.86))
        }
        // One transverse flank stripe tapering forward, offset from the ribs.
        InkTH.fill(ctx,InkTH.path{s in s.thM(48,120+crouchY);s.thC(68,123+crouchY,54,114+crouchY,58,120+crouchY);s.thQ(48,126+crouchY,53,123+crouchY);s.closeSubpath()},InkTH.color(0x342824,0.87))
        ctx.restoreGState()
        InkTH.grain(ctx,body,light:InkTH.color(0xFFF1BE,0.17),dark:InkTH.color(0x694221,0.21),seed:3)

        // Near legs have separate anatomical mass, a little white paw and
        // claws rendered only as fine ochre creases.
        InkTH.tigerLeg(ctx,joints:[InkTH.p(57,118+crouchY*0.45),InkTH.p(65+(hindNear.x-53)*0.45,135+crouchY*0.35),
                                    InkTH.p(hindNear.x-7.5,149),hindNear],widths:[12.5,7.4,4.2,4.8],near:true)
        InkTH.tigerLeg(ctx,joints:[InkTH.p(116,115+shoulderY),InkTH.p(113+(frontNear.x-119)*0.55,137+shoulderY*0.35),
                                    InkTH.p(frontNear.x-1.4,149-(args.typing && args.rightPaw ? 5:0)),frontNear],widths:[10,5.1,3.7,4.6],near:true)

        // Scapula crease, never a heavy all-around outline.
        InkTH.stroke(ctx,InkTH.path{s in s.thM(105,111+shoulderY);s.thC(121,129+shoulderY*0.5,110,122+shoulderY,119,130+shoulderY*0.5)},InkTH.color(0x68432F,0.48),0.85)

        ctx.saveGState()
        let lookX:CGFloat = args.peekLook == .right ? 2 : (args.peekLook == .left ? -2 : 0)
        let lookY:CGFloat = args.peekLook == .down ? 2 : (args.peekLook == .up ? -2 : 0)
        ctx.translateBy(x:143+lookX+(stretch ? 5:0),y:95+shoulderY*0.74+breathe+lookY-(roar ? 8:(proud ? 5:0)))
        ctx.scaleBy(x:0.85,y:0.83)
        ctx.rotate(by:roar ? -0.13 : (stretch ? 0.10 : sin(phase*0.9)*0.025))
        drawInkTigerFace(ctx,args,roaring:roar)
        ctx.restoreGState()
    }

    /// Distinct tiger face: small round ears, a broad white cheek ruff,
    /// shortened muzzle, black tear marks and a lifted upper lid. The
    /// forehead stripes are brush shapes that suggest 王 without looking
    /// like a sticker or a written glyph pasted onto a cat.
    private static func drawInkTigerFace(_ ctx: CGContext,_ args:ZodiacRenderArgs,roaring:Bool) {
        let farEar=InkTH.path{s in s.thM(4,-20);s.thC(10,-32,3,-28,7,-32);s.thC(19,-22,19,-35,22,-27);s.thQ(12,-15,18,-17);s.closeSubpath()}
        let ear=InkTH.path{s in s.thM(-18,-17);s.thC(-23,-30,-27,-19,-28,-27);s.thC(-10,-27,-16,-35,-9,-32);s.thQ(-10,-16,-8,-21);s.closeSubpath()}
        InkTH.wash(ctx,farEar,InkTH.tigerFar,outline:InkTH.inkSoft,width:0.85)
        InkTH.wash(ctx,ear,InkTH.tigerLighter,outline:InkTH.inkSoft,width:0.85)
        InkTH.oval(ctx,-18,-26,5,5,InkTH.color(0x432B22,0.91));InkTH.oval(ctx,-18,-27,2.2,3,InkTH.color(0xE8BD8C,0.82))
        InkTH.oval(ctx,12,-27,3.6,4,InkTH.color(0x49342A))
        let face=InkTH.path { s in
            s.thM(-21,-12)
            s.thC(-2,-24,-20,-21,-13,-26)
            s.thC(18,-17,7,-25,17,-23)
            s.thQ(23,-5,22,-13)
            s.thQ(31,3,29,-4)
            s.thQ(30,13,34,8)
            s.thC(16,20,29,19,22,20)
            s.thC(-7,24,7,24,0,26)
            s.thL(-15,20);s.thL(-22,23);s.thL(-21,17);s.thL(-29,14);s.thL(-24,9)
            s.thL(-30,4);s.thL(-23,1);s.thQ(-21,-12,-26,-8)
            s.closeSubpath()
        }
        InkTH.wash(ctx,face,InkTH.tigerLighter,outline:InkTH.color(0x543927,0.64),width:0.92)
        // Pigment concentrations at forehead, cheek and jaw.
        ctx.saveGState();ctx.addPath(face);ctx.clip()
        let cheeks=InkTH.path{s in
            s.thM(-24,2);s.thC(8,9,-19,-1,-5,1)
            s.thQ(20,4,14,8);s.thQ(28,13,25,5)
            s.thC(10,21,33,19,20,24)
            s.thC(-13,24,0,25,-9,28)
            s.thL(-29,15);s.closeSubpath()
        }
        InkTH.wash(ctx,cheeks,InkTH.tigerWhite)
        for mark in [(-22 as CGFloat,-9 as CGFloat,11 as CGFloat,6 as CGFloat,3 as CGFloat),
                     (-21,0,10,6,3.4),(-17,10,9,6,3.1),(-11,17,9,4,2.8)] {
            let x=mark.0,y=mark.1,dx=mark.2,dy=mark.3,w=mark.4
            InkTH.fill(ctx,InkTH.path{s in s.thM(x-2,y-w);s.thQ(x+dx,y+dy,x+6,y+dy*0.15);s.thQ(x,y+w,x+5,y+dy+1);s.closeSubpath()},InkTH.color(0x2C2522,0.9))
        }
        // Forehead bands vary in length and brush pressure.
        let bands:[(CGFloat,CGFloat,CGFloat)] = [(-18,13,3.6),(-13,10,2.6),(-8,8,2.7)]
        for (y,span,w) in bands {
            InkTH.fill(ctx,InkTH.path{s in
                s.thM(-3-span*0.56,y);s.thQ(10+span*0.2,y+1,4,y-w)
                s.thQ(4,y+w,11,y+w*0.7);s.thQ(-3-span*0.56,y,-5,y+w);s.closeSubpath()
            },InkTH.color(0x312623,0.90))
        }
        InkTH.fill(ctx,InkTH.path{s in s.thM(3,-23);s.thQ(4,-4,7,-14);s.thQ(0,-21,1,-14);s.closeSubpath()},InkTH.color(0x302725,0.87))
        ctx.restoreGState()

        let leftEye=InkTH.p(-2,-3.5),rightEye=InkTH.p(17,-3.0)
        let closed=args.sleeping || args.blink
        let fierce=roaring || args.expression == .fierce
        let playful=args.expression == .playful || args.happy
        for (i,eye) in [leftEye,rightEye].enumerated() {
            let scale:CGFloat=i==0 ? 0.83:1.0
            ctx.saveGState();ctx.translateBy(x:eye.x,y:eye.y);ctx.scaleBy(x:scale,y:scale)
            if closed {
                InkTH.stroke(ctx,InkTH.path{s in s.thM(-5,0);s.thQ(5,-0.5,0,2.7)},InkTH.ink,1.25)
            } else {
                let opening=InkTH.path { s in
                    s.thM(-6.0,fierce ? -1.6:0)
                    s.thQ(6.0,-1.3,0,playful ? -3.5:-2.9)
                    s.thQ(4.5,1.4,6.0,0.5)
                    s.thQ(-6.0,fierce ? -1.6:0,-0.1,2.9)
                    s.closeSubpath()
                }
                InkTH.fill(ctx,opening,InkTH.color(0xD9BD80))
                ctx.saveGState();ctx.addPath(opening);ctx.clip()
                let gaze:CGFloat=args.peekLook == .left ? -1.4 : 1.1
                InkTH.oval(ctx,gaze,0.2,3.2,2.45,InkTH.color(0xAE712F))
                InkTH.oval(ctx,gaze+0.3,0.6,1.45,2.6,InkTH.ink)
                InkTH.oval(ctx,gaze+1,-0.7,0.75,0.75,InkTH.color(0xFFF7DD))
                ctx.restoreGState()
                InkTH.stroke(ctx,opening,InkTH.ink,0.92)
                InkTH.stroke(ctx,InkTH.path{s in s.thM(-6,-2.7);s.thQ(6,-3.7,0,fierce ? -2.0:-4.3)},InkTH.color(0x3F2A24,0.94),1.24)
            }
            ctx.restoreGState()
        }
        // White whisker pad, dark triangular nose, and short feline jaw.
        let pad=InkTH.path{s in s.thM(8,5);s.thQ(23,5,15,1);s.thQ(31,10,31,5);s.thQ(19,17,27,17);s.thQ(6,13,10,18);s.thQ(8,5,5,8);s.closeSubpath()}
        InkTH.wash(ctx,pad,InkTH.tigerWhite)
        InkTH.fill(ctx,InkTH.path{s in s.thM(19,4);s.thQ(29,4.4,24,2.6);s.thQ(23,10,28,7.5);s.thQ(19,4,20,7.6);s.closeSubpath()},InkTH.color(0x493033))
        InkTH.stroke(ctx,InkTH.path{s in s.thM(21,4.2);s.thQ(27,4.5,25,3.5)},InkTH.color(0xD28B71,0.75),0.7)
        if roaring {
            let jaw=InkTH.path{s in s.thM(15,13);s.thQ(30,10,26,15);s.thC(31,23,34,15,36,20);s.thQ(12,21,21,26);s.thQ(15,13,10,15);s.closeSubpath()}
            InkTH.fill(ctx,jaw,InkTH.color(0x432422))
            InkTH.fill(ctx,InkTH.path{s in s.thM(19,21);s.thQ(29,21,26,18);s.thQ(19,23,26,25);s.closeSubpath()},InkTH.color(0xB95F55,0.88))
            for x in [19.0,27.0] as [CGFloat] {InkTH.fill(ctx,InkTH.path{s in s.thM(x-1.6,12);s.thL(x+1.8,12.2);s.thQ(x+0.1,17.8,x+0.8,15);s.closeSubpath()},InkTH.paper)}
        } else {
            InkTH.stroke(ctx,InkTH.path{s in s.thM(23,10);s.thQ(23,13,23,12);s.thQ(14,14,18,16);s.thM(23,13);s.thQ(28,14,26,15.5)},InkTH.inkSoft,1)
        }
        for i in 0..<3 {
            let y=10+CGFloat(i)*2
            InkTH.oval(ctx,14+CGFloat(i%2)*2,y,0.63,0.65,InkTH.color(0x5A4132,0.72))
            InkTH.stroke(ctx,InkTH.path{s in s.thM(14,y);s.thQ(-3,y+CGFloat(i-1)*4,3,y-1.5)},InkTH.color(0xF6E8C8,0.9),0.82)
            InkTH.stroke(ctx,InkTH.path{s in s.thM(27,y);s.thQ(34,y+CGFloat(i-1)*3,32,y)},InkTH.color(0xFAEED3,0.84),0.76)
        }
        // A restrained cinnabar seal in the divine posture evokes a guardian
        // spirit; real forehead stripes remain visible.
        if args.expression == .divine {
            InkTH.fill(ctx,InkTH.path{s in s.thM(10,-20);s.thQ(13,-15,15,-18);s.thQ(10,-20,8,-17);s.closeSubpath()},InkTH.Vermilion)
        }
    }

    private static func drawInkTigerResting(_ ctx: CGContext,_ args:ZodiacRenderArgs) {
        let breathing=CGFloat(sin(args.phase*0.76))*1.1
        let resting=InkTH.path{s in
            s.thM(37,145);s.thC(46,118-breathing,30,130,35,120)
            s.thC(88,111-breathing,57,109-breathing,73,108-breathing)
            s.thC(128,136,109,111,123,119)
            s.thQ(120,160,139,153);s.thC(44,160,96,166,64,166)
            s.thQ(37,145,35,155);s.closeSubpath()
        }
        InkTH.wash(ctx,resting,InkTH.tigerWash,outline:InkTH.color(0x51372A,0.55),width:0.92)
        ctx.saveGState();ctx.addPath(resting);ctx.clip()
        InkTH.oval(ctx,85,156,33,9,InkTH.color(0xE9CCA1,0.82))
        for (i,x) in [43,57,72,85,100,116].enumerated(){
            InkTH.fill(ctx,InkTH.tigerStripe(CGFloat(x),113,CGFloat(i%2==0 ? 15:-8),CGFloat(i%2==0 ? 30:38),7.4,reverse:i%2==0),InkTH.color(0x302421,0.91))
        }
        ctx.restoreGState()
        // Curled tail circles the haunch in front, with pigment rings.
        let curl=InkTH.path{s in
            s.thM(42,138);s.thC(42,163,19,143,22,160)
            s.thC(94,164,53,170,77,168);s.thC(111,149,107,163,116,154)
            s.thQ(99,147,107,143);s.thC(82,157,97,151,91,155)
            s.thC(41,155,68,163,47,159);s.thQ(42,138,35,148);s.closeSubpath()
        }
        InkTH.wash(ctx,curl,InkTH.tigerLighter,outline:InkTH.color(0x5D3929,0.59),width:0.7)
        ctx.saveGState();ctx.addPath(curl);ctx.clip()
        for x in [34,50,66,82,100] as [CGFloat]{InkTH.fill(ctx,InkTH.tigerStripe(x,145,3,26,6),InkTH.color(0x2C2423,0.88))}
        ctx.restoreGState()
        InkTH.tigerLeg(ctx,joints:[InkTH.p(104,148),InkTH.p(116,155),InkTH.p(130,161)],widths:[9,5,4.3],near:true)
        ctx.saveGState();ctx.translateBy(x:136,y:143);ctx.scaleBy(x:0.85,y:0.83);ctx.rotate(by:0.12);drawInkTigerFace(ctx,args,roaring:false);ctx.restoreGState()
    }

    // MARK: 午马 · 丹青奔驹 (real long-legged gait and calligraphic mane)
    static func drawInkHorse(_ ctx: CGContext,_ args: ZodiacRenderArgs) {
        if args.sleeping {drawInkHorseResting(ctx,args);return}
        let phase=CGFloat(args.phase), breathe=sin(phase*1.1)*1.25
        let rear=args.posture == .signatureA
        let graze=args.posture == .signatureB
        let gallop=args.posture == .signatureC
        let prance=args.posture == .signatureD
        let proud=args.posture == .signatureE
        let stride=args.walking || gallop || prance || args.lifted
        let shoulderRaise:CGFloat=rear ? -17 : (gallop ? -2:0)
        let tailSway=sin(phase*1.8)*(gallop ? 7.5:4.5)
        let headCenter=InkTH.p(graze ? 149 : 136, graze ? 136 : 65+shoulderRaise+breathe-(proud ? 4:0))
        let backY:CGFloat=91+shoulderRaise*0.30+breathe
        let hipY:CGFloat=111+(rear ? 1:0)
        let shoulderY:CGFloat=108+shoulderRaise

        // A real horse tail drops from the croup, spreading into dry-brush
        // ribbons. On a gallop its end streams behind the body rather than
        // waving like a tiger's thin S-tail.
        let tail=InkTH.path{s in
            s.thM(46,98+breathe)
            s.thC(15,123+tailSway-(gallop ? 9:0),29,94,24,112)
            s.thC(13,156+tailSway-(gallop ? 16:0),7,137+tailSway,4,153+tailSway-(gallop ? 14:0))
            s.thQ(20,149+tailSway-(gallop ? 16:0),18,155+tailSway-(gallop ? 16:0))
            s.thL(17,157+tailSway-(gallop ? 18:0))
            s.thQ(37,137+tailSway-(gallop ? 8:0),30,149+tailSway-(gallop ? 10:0))
            s.thL(32,148+tailSway-(gallop ? 12:0))
            s.thC(50,109,42,135+tailSway-(gallop ? 8:0),45,119)
            s.thQ(46,98+breathe,53,102);s.closeSubpath()
        }
        InkTH.wash(ctx,tail,InkTH.maneWash,outline:InkTH.color(0x47372C,0.65),width:0.85,diagonal:true)
        ctx.saveGState();ctx.addPath(tail);ctx.clip()
        for i in 0..<6 {
            let n=CGFloat(i)
            InkTH.stroke(ctx,InkTH.path{s in
                s.thM(46-n*1.3,101+n*1.3)
                s.thC(15+n*3,155+tailSway-n*2-(gallop ? 16:0),32+n*1.3,112+n*2,17+n*2,132+tailSway-(gallop ? 10:0))
            },InkTH.color(0xF1D8B1,i%3==0 ? 0.36:0.18),i%2==0 ? 0.94:0.55)
        }
        ctx.restoreGState()

        func horseFoot(_ base:CGFloat,_ offset:CGFloat,front:Bool) -> CGPoint {
            let f=phase*(gallop ? 3.0:2.1)+offset
            let amp:CGFloat=gallop ? 20:(prance ? 12:10)
            let swing=stride ? sin(f)*amp:0
            let lift=stride ? max(0,cos(f))*(gallop ? 16:(prance ? 12:8)):0
            if rear && front {
                return InkTH.p(base+12+sin(phase*1.55+offset)*5,123+sin(phase*2+offset)*6)
            }
            let typingLift:CGFloat=front && args.typing && ((offset==0 && args.rightPaw) || (offset != 0 && !args.rightPaw)) ? 9:0
            return InkTH.p(base+swing-((args.lifted && !front) ? 3:0),162.5-lift-typingLift-(args.lifted ? 10:0))
        }
        let hf=horseFoot(64,CGFloat.pi*1.5,front:false)
        let ff=horseFoot(124,CGFloat.pi,front:true)
        let hn=horseFoot(51,CGFloat.pi*0.5,front:false)
        let fn=horseFoot(113,0,front:true)
        func hind(_ foot:CGPoint,hipX:CGFloat,near:Bool) {
            InkTH.horseLeg(ctx,joints:[InkTH.p(hipX,hipY),InkTH.p(hipX+13+(foot.x-hipX)*0.34,134+(foot.y-162)*0.32),
                                        InkTH.p(foot.x-6,146+(foot.y-162)*0.32),InkTH.p(foot.x+1,foot.y-3.0),foot],
                            widths:near ? [11,6,3.9,2.7,2.6]:[8.8,5,3.4,2.3,2.4],near:near)
        }
        func fore(_ foot:CGPoint,shoulderX:CGFloat,near:Bool) {
            let carpusY:CGFloat=rear ? 108+shoulderRaise*0.2 : 137+(foot.y-162)*0.45
            let kx=rear ? foot.x+11 : shoulderX+(foot.x-shoulderX)*0.42
            InkTH.horseLeg(ctx,joints:[InkTH.p(shoulderX,shoulderY),InkTH.p(kx,carpusY),InkTH.p(foot.x-1.1,foot.y-6),foot],
                            widths:near ? [7.5,3.5,2.6,2.5]:[6.2,3,2.4,2.3],near:near)
        }
        hind(hf,hipX:65,near:false);fore(ff,shoulderX:124,near:false)

        // Full-size horse shoulder and haunch, a tucked belly, narrow
        // withers and arched neck. No saddle/collar obscures the anatomy.
        ctx.saveGState()
        ctx.translateBy(x:0,y:-8)
        let body=InkTH.path{s in
            s.thM(43,109)
            s.thC(64,95+breathe,45,99,53,95)
            s.thC(90,98+shoulderRaise*0.26,73,96,82,100+shoulderRaise*0.20)
            s.thC(117,90+shoulderRaise,99,99+shoulderRaise*0.45,108,91+shoulderRaise)
            s.thC(133,105+shoulderRaise,129,93+shoulderRaise,136,99+shoulderRaise)
            s.thC(125,127+shoulderRaise*0.55,136,118+shoulderRaise,132,123+shoulderRaise)
            s.thC(93,132+shoulderRaise*0.2,115,134+shoulderRaise*0.5,106,134+shoulderRaise*0.4)
            s.thC(60,131,86,127+shoulderRaise*0.15,74,130)
            s.thC(43,109,44,131,40,120);s.closeSubpath()
        }
        InkTH.wash(ctx,body,InkTH.horseWash,outline:InkTH.color(0x5D362D,0.47),width:0.85)
        // A pale mineral wash on the upper croup and ribs (not an artificial
        // round gloss); charcoal contours describe real muscle attachments.
        ctx.saveGState();ctx.addPath(body);ctx.clip()
        InkTH.fill(ctx,InkTH.path{s in
            s.thM(47,99);s.thC(82,102,55,93,67,95);s.thC(106,97+shoulderRaise*0.7,92,104+shoulderRaise*0.4,99,99+shoulderRaise*0.8)
            s.thQ(85,112+shoulderRaise*0.2,105,109+shoulderRaise*0.15);s.thC(51,114,72,109+shoulderRaise*0.2,56,111);s.closeSubpath()
        },InkTH.color(0xF6CBA2,0.25))
        InkTH.fill(ctx,InkTH.path{s in s.thM(69,129);s.thQ(122,123+shoulderRaise*0.7,103,128+shoulderRaise*0.4);s.thL(128,143);s.thL(68,144);s.closeSubpath()},InkTH.color(0x714837,0.21))
        ctx.restoreGState()
        InkTH.grain(ctx,body,light:InkTH.color(0xF8D9B5,0.18),dark:InkTH.color(0x683F31,0.20),seed:7)
        InkTH.stroke(ctx,InkTH.path{s in
            s.thM(57,104);s.thC(59,125,69,108,70,119)
        },InkTH.color(0x824A38,0.60),1.18)
        InkTH.stroke(ctx,InkTH.path{s in s.thM(74,116);s.thQ(94,119+shoulderRaise*0.25,86,114)},InkTH.color(0xF5CB9F,0.26),1.0)
        ctx.restoreGState()
        hind(hn,hipX:56,near:true);fore(fn,shoulderX:115,near:true)

        // Neck attaches to the withers, extending to the poll. Two entirely
        // different profiles for grazing and proud/rearing postures ensure
        // the animation changes the animal's anatomy, not just its color.
        let neck:CGPath
        if graze {
            neck=InkTH.path{s in
                s.thM(103,87);s.thC(133,96,120,85,128,88)
                s.thC(154,127,144,104,151,116);s.thL(143,138)
                s.thC(122,116,137,135,127,120);s.thQ(113,111,118,111);s.thQ(103,87,119,99);s.closeSubpath()
            }
        } else {
            neck=InkTH.path{s in
                s.thM(104,backY-8);s.thC(headCenter.x-7,headCenter.y-8,115,backY-20,115,headCenter.y-12)
                s.thQ(headCenter.x+12,headCenter.y+8,headCenter.x+2,headCenter.y-12)
                s.thC(132,113+shoulderRaise,headCenter.x+9,headCenter.y+20,134,99+shoulderRaise)
                s.thC(115,117+shoulderRaise*0.6,128,116+shoulderRaise,120,121+shoulderRaise)
                s.thC(104,backY-8,115,103+shoulderRaise,110,96+shoulderRaise);s.closeSubpath()
            }
        }
        InkTH.wash(ctx,neck,InkTH.horseLight,outline:InkTH.color(0x683D2E,0.48),width:0.64,diagonal:true)
        InkTH.stroke(ctx,InkTH.path{s in
            if graze {s.thM(117,103);s.thC(139,130,130,102,136,119)}
            else{s.thM(headCenter.x+4,headCenter.y+13);s.thC(126,107+shoulderRaise,headCenter.x+3,headCenter.y+22,127,93+shoulderRaise)}
        },InkTH.color(0x7D4533,0.53),1.18)

        // The waving mane clings to the crest in a single flowing calligraphic
        // ink mass; broad broken ribbons and fly-white follow the actual wind.
        let mane:CGPath
        if graze {
            mane=InkTH.path{s in
                s.thM(145,123);s.thC(121,96,138,108,130,95)
                s.thQ(102,95,111,93);s.thL(111,103);s.thL(105,106);s.thQ(128,108,117,105)
                s.thL(124,116);s.thL(139,119);s.thL(136,128);s.thQ(145,123,142,129);s.closeSubpath()
            }
        } else {
            mane=InkTH.path{s in
                s.thM(headCenter.x-6,headCenter.y-13)
                s.thC(105-(gallop ? 7:0),backY-4,headCenter.x-22,headCenter.y-17+tailSway*0.20,113,backY-20)
                s.thL(93-(gallop ? 8:0),backY+5+tailSway*0.32)
                s.thQ(112,backY+3,102,backY+11);s.thL(103,backY+15+tailSway*0.18)
                s.thQ(120,backY+8,117,backY+15)
                s.thC(headCenter.x+1,headCenter.y+3,122,backY-17,headCenter.x-3,headCenter.y+16)
                s.thQ(headCenter.x-6,headCenter.y-13,headCenter.x+5,headCenter.y-11);s.closeSubpath()
            }
        }
        InkTH.wash(ctx,mane,InkTH.maneWash,outline:InkTH.color(0x342829,0.7),width:0.8,diagonal:true)
        ctx.saveGState();ctx.addPath(mane);ctx.clip()
        for i in 0..<5 {
            let n=CGFloat(i)
            InkTH.stroke(ctx,InkTH.path{s in
                if graze{s.thM(145-n*2,125);s.thC(105+n*2,101+n,136-n*2,108,124-n*2,98+n)}
                else{s.thM(headCenter.x-3-n*2,headCenter.y-11+n*1.2);s.thC(98+n*3-(gallop ? 7:0),backY+9+n,headCenter.x-21-n*2,headCenter.y-12+n,115+n,backY-5+n)}
            },InkTH.color(0xE3C7A4,i%3==0 ? 0.31:0.19),i%2==0 ? 0.95:0.58)
        }
        ctx.restoreGState()

        ctx.saveGState();ctx.translateBy(x:headCenter.x,y:headCenter.y)
        let nod:CGFloat=graze ? 0.84:(rear ? -0.18:(proud ? -0.13:sin(phase*0.98)*0.035))
        ctx.rotate(by:nod)
        drawInkHorseFace(ctx,args,neigh:rear)
        ctx.restoreGState()
    }

    private static func drawInkHorseFace(_ ctx: CGContext,_ args:ZodiacRenderArgs,neigh:Bool) {
        let farEar=InkTH.path{s in s.thM(0,-9);s.thQ(8,-23,6,-18);s.thQ(11,-11,14,-20);s.thL(7,-6);s.closeSubpath()}
        let nearEar=InkTH.path{s in s.thM(-12,-8);s.thQ(-14,-24,-18,-20);s.thQ(-3,-12,-8,-23);s.thL(-6,-7);s.closeSubpath()}
        InkTH.wash(ctx,farEar,InkTH.horseFar,outline:InkTH.color(0x493429,0.88))
        InkTH.wash(ctx,nearEar,InkTH.horseLight,outline:InkTH.color(0x55372A,0.77))
        InkTH.fill(ctx,InkTH.path{s in s.thM(-13,-11);s.thQ(-14,-20,-17,-21);s.thL(-7,-12);s.closeSubpath()},InkTH.color(0x5A3430,0.78))
        let head=InkTH.path { s in
            s.thM(-14,-9)
            s.thC(8,-15,-9,-17,1,-18)
            s.thC(14,-4,12,-12,11,-7)
            s.thC(30,10,17,-1,27,5)
            s.thQ(31,18,34,14)
            s.thQ(22,21,28,22)
            s.thC(4,10,14,18,8,15)
            s.thQ(-8,8,-4,13)
            s.thC(-14,-9,-15,4,-16,-2)
            s.closeSubpath()
        }
        InkTH.wash(ctx,head,InkTH.horseLight,outline:InkTH.color(0x5D392B,0.73),width:0.86,diagonal:true)
        // Bony face plane and jaw with an ochre-cream highlight; distal
        // muzzle is dark and flat-fronted, distinctly equine not canine.
        ctx.saveGState();ctx.addPath(head);ctx.clip()
        InkTH.fill(ctx,InkTH.path{s in s.thM(-8,-12);s.thQ(11,-10,3,-17);s.thC(27,10,15,-2,22,5);s.thQ(13,7,20,12);s.thQ(-8,-12,1,-2);s.closeSubpath()},InkTH.color(0xF4D4A8,0.32))
        let muzzle=InkTH.path{s in s.thM(22,6);s.thQ(32,11,28,5);s.thQ(27,22,36,17);s.thQ(17,18,21,21);s.thQ(22,6,18,12);s.closeSubpath()}
        InkTH.fill(ctx,muzzle,InkTH.color(0x805047,0.84))
        ctx.restoreGState()
        // Small elongated nostril and mouth, no oversized sticker eye.
        InkTH.oval(ctx,26,11.9,2.1,1.4,InkTH.color(0x352729,0.95))
        InkTH.stroke(ctx,InkTH.path{s in s.thM(23,17.3);s.thQ(30,16.9,27,18.6)},InkTH.color(0x4C302A,0.86),0.85)
        if neigh {
            InkTH.fill(ctx,InkTH.path{s in s.thM(18,16);s.thQ(30,17.4,26,15);s.thQ(25,22,32,20);s.thQ(18,16,22,21);s.closeSubpath()},InkTH.color(0x442629))
            InkTH.stroke(ctx,InkTH.path{s in s.thM(21,17.3);s.thL(28,17.6)},InkTH.color(0xEEE0C4),1.15)
        }
        let eyeX: CGFloat = 7.2, eyeY: CGFloat = -6.1
        if args.sleeping || args.blink {
            InkTH.stroke(ctx,InkTH.path{s in s.thM(eyeX-4,eyeY);s.thQ(eyeX+4,eyeY-0.2,eyeX,eyeY+3)},InkTH.ink,1.35)
        } else {
            let eye=InkTH.path{s in
                s.thM(eyeX-4.9,eyeY)
                s.thQ(eyeX+4.6,eyeY+0.6,eyeX,eyeY-4.7)
                s.thQ(eyeX+1.6,eyeY+2.6,eyeX+3.7,eyeY+2.8)
                s.thQ(eyeX-4.9,eyeY,eyeX-2.8,eyeY+3);s.closeSubpath()
            }
            InkTH.fill(ctx,eye,InkTH.color(0xE6C99B))
            ctx.saveGState();ctx.addPath(eye);ctx.clip()
            InkTH.oval(ctx,eyeX+0.7,eyeY+0.25,2.6,2.5,InkTH.color(0x754C37))
            InkTH.oval(ctx,eyeX+1.1,eyeY+0.15,1.9,1.55,InkTH.ink)
            InkTH.oval(ctx,eyeX+1.8,eyeY-0.75,0.72,0.72,InkTH.paper)
            ctx.restoreGState()
            InkTH.stroke(ctx,eye,InkTH.ink,0.97)
            InkTH.stroke(ctx,InkTH.path{s in s.thM(eyeX-5,eyeY-3);s.thQ(eyeX+4,eyeY-1.4,eyeX+0.2,eyeY-5)},InkTH.color(0x51352B,0.75),1.18)
        }
        InkTH.stroke(ctx,InkTH.path{s in s.thM(-5,0);s.thQ(12,10,2,9)},InkTH.color(0x86523C,0.56),0.9)
        // Ink forelock sweeps back over poll and ends in wispy dry brush marks.
        let forelock=InkTH.path{s in
            s.thM(-13,-11);s.thC(8,-15,-7,-19,0,-18)
            s.thQ(16,-6,14,-12);s.thL(8,-10);s.thL(10,-4)
            s.thQ(-2,-10,2,-7);s.thL(-7,-6);s.thL(-6,-13);s.thQ(-13,-11,-11,-13);s.closeSubpath()
        }
        InkTH.wash(ctx,forelock,InkTH.maneWash)
        InkTH.stroke(ctx,InkTH.path{s in s.thM(-9,-14);s.thQ(9,-9,2,-15)},InkTH.color(0xDAC3A0,0.31),0.8)
        // Horse forehead star, a small natural coat marking in paper white.
        InkTH.fill(ctx,InkTH.path{s in s.thM(13,-9);s.thQ(15,-3,16,-7);s.thQ(14,1,16,-1);s.thQ(11,-6,11,-3);s.closeSubpath()},InkTH.color(0xF2DEC1,0.87))
    }

    private static func drawInkHorseResting(_ ctx: CGContext, _ args:ZodiacRenderArgs) {
        let dy=CGFloat(sin(args.phase*0.82))*1.05
        let tail=InkTH.path{s in
            s.thM(50,127);s.thC(25,145,35,125,20,135)
            s.thQ(15,163,15,154);s.thL(27,158);s.thL(22,165);s.thC(54,143,42,156,51,147);s.closeSubpath()
        }
        InkTH.wash(ctx,tail,InkTH.maneWash,outline:InkTH.color(0x47372C,0.54),width:0.6)
        // Folded far legs in the sternum resting pose.
        InkTH.horseLeg(ctx,joints:[InkTH.p(68,145),InkTH.p(85,151),InkTH.p(69,159),InkTH.p(66,161)],
                        widths:[8,4,3,2.6],near:false)
        InkTH.horseLeg(ctx,joints:[InkTH.p(113,143),InkTH.p(130,153),InkTH.p(119,159),InkTH.p(112,161)],
                        widths:[6,4,2.5,2.4],near:false)
        let body=InkTH.path{s in
            s.thM(43,139);s.thC(68,119+dy,47,123,56,119+dy)
            s.thC(100,122+dy,81,120+dy,89,124+dy)
            s.thC(127,137,113,120,124,129)
            s.thC(114,160,136,153,124,161)
            s.thC(57,160,96,166,74,164)
            s.thQ(43,139,41,155);s.closeSubpath()
        }
        InkTH.wash(ctx,body,InkTH.horseWash,outline:InkTH.color(0x5D362D,0.6))
        InkTH.grain(ctx,body,light:InkTH.color(0xF9D3AA,0.18),dark:InkTH.color(0x724834,0.17),seed:13)
        InkTH.horseLeg(ctx,joints:[InkTH.p(57,143),InkTH.p(73,151),InkTH.p(61,159),InkTH.p(54,161)],
                        widths:[10,5,3.2,2.7],near:true)
        InkTH.horseLeg(ctx,joints:[InkTH.p(115,144),InkTH.p(136,151),InkTH.p(129,158),InkTH.p(116,162)],
                        widths:[7,3.8,2.8,2.5],near:true)
        let neck=InkTH.path{s in
            s.thM(105,125);s.thC(123,104+dy,116,123,111,106)
            s.thQ(137,120,139,105);s.thL(144,135)
            s.thQ(136,146,145,142);s.thC(112,149,130,148,121,150)
            s.thQ(105,125,119,136);s.closeSubpath()
        }
        InkTH.wash(ctx,neck,InkTH.horseLight,outline:InkTH.color(0x6B402D,0.49))
        let mane=InkTH.path{s in
            s.thM(125,104+dy);s.thC(104,119,111,101,109,109)
            s.thL(97,127);s.thL(111,126);s.thL(107,134);s.thQ(124,130,120,133)
            s.thQ(137,115,133,124);s.closeSubpath()
        }
        InkTH.wash(ctx,mane,InkTH.maneWash,outline:InkTH.color(0x392D2A,0.44),width:0.65)
        ctx.saveGState();ctx.translateBy(x:135,y:124+dy);ctx.rotate(by:0.56)
        drawInkHorseFace(ctx,args,neigh:false)
        ctx.restoreGState()
    }
}
