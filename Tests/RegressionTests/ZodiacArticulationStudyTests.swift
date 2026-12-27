import AppKit
import CoreGraphics
import ImageIO
import QuartzCore
import UniformTypeIdentifiers
import XCTest
@testable import FinderX

/// Native textured-mesh feasibility study. It is deliberately not the production
/// renderer: one beautiful pose, surface flow, and a functioning articulated
/// gait are three different problems. The proof uses a reviewed rabbit art
/// asset, fixed bone lengths, local joints and an explicitly looped hop.
final class ZodiacArticulationStudyTests: XCTestCase {
    struct V: Equatable {
        var x:Double;var y:Double
        static func +(l:Self,r:Self)->Self{.init(x:l.x+r.x,y:l.y+r.y)}
        static func -(l:Self,r:Self)->Self{.init(x:l.x-r.x,y:l.y-r.y)}
        static func *(l:Self,r:Double)->Self{.init(x:l.x*r,y:l.y*r)}
        var length:Double{hypot(x,y)}
        func rotated(_ a:Double)->Self{.init(x:x*cos(a)-y*sin(a),y:x*sin(a)+y*cos(a))}
    }
    struct Bone {
        let a:Int;let b:Int
    }
    struct Influence {
        let bone:Int
        let weight:Double
    }
    struct Vertex {
        let p:V
        let influences:[Influence]
    }
    private let n=256
    private let grid=32
    // Art-directed joint locations in the normalized 224pt transparent image.
    // Left is rump, right is head, screen coordinate y increases down.
    private var rest:[V]{
        let authored: [V] = [.init(x:86,y:145),.init(x:142,y:145),.init(x:175,y:133),.init(x:190,y:120),
         .init(x:175,y:108),.init(x:87,y:23),.init(x:32,y:57),
         .init(x:154,y:162),.init(x:176,y:187),.init(x:192,y:200),
         .init(x:142,y:160),.init(x:154,y:186),.init(x:173,y:201),
         .init(x:69,y:150),.init(x:91,y:171),.init(x:61,y:191),.init(x:103,y:200),
         .init(x:57,y:150),.init(x:72,y:172),.init(x:53,y:190),
         .init(x:31,y:150)]
        return authored.map { $0 + V(x:16,y:16) }
    }
    private var bones:[Bone] {
        [(0,1),(1,2),(2,3),(3,4),(4,5),(4,6),
         (1,7),(7,8),(8,9),(1,10),(10,11),(11,12),
         (0,13),(13,14),(14,15),(15,16),(0,17),(17,18),(18,19),(0,20)]
            .map{Bone(a:$0.0,b:$0.1)}
    }
    private func distance(_ p:V,_ a:V,_ b:V)->Double{
        let d=b-a
        let t=max(0,min(1,((p.x-a.x)*d.x+(p.y-a.y)*d.y)/max(0.001,d.x*d.x+d.y*d.y)))
        return (p-(a+d*t)).length
    }
    private func vertices()->[Vertex]{
        let joints=rest
        let bs=bones
        return (0...grid).flatMap{y in (0...grid).map{x in
            let p=V(x:Double(x)*Double(n-1)/Double(grid),y:Double(y)*Double(n-1)/Double(grid))
            let candidates=bs.enumerated().map{(i,b) in
                let d=distance(p,joints[b.a],joints[b.b])
                return (i,1/pow(d+9,3.0))
            }.sorted{$0.1>$1.1}.prefix(4)
            let sum=candidates.reduce(0){$0+$1.1}
            return Vertex(p:p,influences:candidates.map{Influence(bone:$0.0,weight:$0.1/sum)})
        }}
    }
    /// Authored joint rotations; every bone except the shared body root is
    /// rotated around its parent, retaining exact rest length.
    private func pose(_ t:Double)->[V]{
        let r=rest
        if t<=0 || t>=1{return r}
        let a=2*Double.pi*t
        let flight=pow(max(0,sin(Double.pi*t)),1.6)
        let advance=6*sin(a)
        // Anticipation/landing: lower slightly before and after the apex.
        let down=2.5*sin(2*a)
        let tilt=0.055*sin(a)
        let root=V(x:r[0].x+advance,y:r[0].y-26*flight+down)
        var p=Array(repeating:V(x:0,y:0),count:r.count)
        p[0]=root
        func child(_ parent:Int,_ node:Int,_ rot:Double){
            p[node]=p[parent]+(r[node]-r[parent]).rotated(rot)
        }
        child(0,1,tilt)
        child(1,2,tilt-0.025*sin(a))
        child(2,3,tilt-0.045*sin(a))
        child(3,4,tilt)
        child(4,5,tilt-0.12*sin(a-0.45))
        child(4,6,tilt-0.091*sin(a-0.7))
        // forelegs extend into the air then fold on touchdown
        let fore=0.13*sin(a)+0.42*flight
        child(1,7,tilt);child(7,8,tilt-fore);child(8,9,tilt-fore*0.78)
        child(1,10,tilt);child(10,11,tilt-fore*0.88);child(11,12,tilt-fore*0.68)
        // hock & ankle articulate separately from the hip, not as one rubber leg.
        let hind=0.36*flight
        child(0,13,tilt);child(13,14,tilt+hind)
        child(14,15,tilt-hind*0.75);child(15,16,tilt-hind*0.65)
        child(0,17,tilt);child(17,18,tilt+hind*0.82);child(18,19,tilt-hind*0.8)
        child(0,20,tilt+0.07*sin(a-0.6))
        return p
    }
    private func skin(_ vertices:[Vertex],_ pose:[V])->[V]{
        let r=rest,bs=bones
        return vertices.map{v in
            v.influences.reduce(V(x:0,y:0)){result,i in
                let b=bs[i.bone],dr=r[b.b]-r[b.a],dp=pose[b.b]-pose[b.a]
                let delta=atan2(dp.y,dp.x)-atan2(dr.y,dr.x)
                let transformed=pose[b.a]+(v.p-r[b.a]).rotated(delta)
                return result+transformed*i.weight
            }
        }
    }
    private func cross(_ a:V,_ b:V)->Double{a.x*b.y-a.y*b.x}
    private func makeContext(_ w:Int,_ h:Int)throws->CGContext{
        try XCTUnwrap(CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                               space:StorybookPetRenderer.colorSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
    }
    private func render(_ source:[UInt8],vertices:[Vertex],destination:[V])throws->(CGImage,Int){
        let c=try makeContext(n,n)
        let pixels=try XCTUnwrap(c.data).assumingMemoryBound(to:UInt8.self)
        var folds=0
        func triangle(_ a:Int,_ b:Int,_ z:Int){
            let s0=vertices[a].p,s1=vertices[b].p,s2=vertices[z].p
            let d0=destination[a],d1=destination[b],d2=destination[z]
            let v1=d1-d0,v2=d2-d0,det=cross(v1,v2)
            let center=(s0+s1+s2)*(1.0/3)
            let cx=max(0,min(n-1,Int(center.x))),cy=max(0,min(n-1,Int(center.y)))
            if det<=0{if source[(cy*n+cx)*4+3]>32{folds+=1};return}
            let xmin=max(0,Int(floor(min(d0.x,d1.x,d2.x)))),xmax=min(n-1,Int(ceil(max(d0.x,d1.x,d2.x))))
            let ymin=max(0,Int(floor(min(d0.y,d1.y,d2.y)))),ymax=min(n-1,Int(ceil(max(d0.y,d1.y,d2.y))))
            guard xmin<=xmax,ymin<=ymax else{return}
            for y in ymin...ymax{for x in xmin...xmax{
                let p=V(x:Double(x),y:Double(y))-d0
                let u=cross(p,v2)/det,v=cross(v1,p)/det
                guard u>=(-0.000001),v>=(-0.000001),u+v<=1.000001 else{continue}
                let sample=s0+(s1-s0)*u+(s2-s0)*v
                let sx=max(0,min(Double(n-1),sample.x)),sy=max(0,min(Double(n-1),sample.y))
                let x0=min(n-2,Int(sx)),y0=min(n-2,Int(sy)),fx=sx-Double(x0),fy=sy-Double(y0)
                let k00=(y0*n+x0)*4,k10=k00+4,k01=k00+n*4,k11=k01+4,k=(y*n+x)*4
                for ch in 0..<4{
                    let top=Double(source[k00+ch])*(1-fx)+Double(source[k10+ch])*fx
                    let bottom=Double(source[k01+ch])*(1-fx)+Double(source[k11+ch])*fx
                    pixels[k+ch]=UInt8(max(0,min(255,(top*(1-fy)+bottom*fy).rounded())))
                }
            }}
        }
        for y in 0..<grid{for x in 0..<grid{
            let a=y*(grid+1)+x,b=a+1,d=a+grid+1,e=d+1
            triangle(a,b,d);triangle(b,e,d)
        }}
        // Fixed viewport guard for the actual alpha-bearing pixels.
        var edges: [Int] = []
        let bottomStart = n * (n - 1)
        for i in 0..<n {
            let left = i * n
            let right = left + n - 1
            edges.append(i)
            edges.append(bottomStart + i)
            edges.append(left)
            edges.append(right)
        }
        XCTAssertFalse(edges.contains { pixels[$0 * 4 + 3] > 30 }, "Frame clipped at the viewport boundary")
        return (try XCTUnwrap(c.makeImage()),folds)
    }
    @MainActor
    func testRabbitArticulatedMotionStudy() throws {
        guard let root=ProcessInfo.processInfo.environment["FINDERX_ZODIAC_RIG_PROOF"],!root.isEmpty else{
            throw XCTSkip("Opt-in native textured-mesh art study")
        }
        let repository=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let path=repository.appendingPathComponent("docs/images/zodiac-review/asset-03.png")
        let src=try XCTUnwrap(CGImageSourceCreateWithURL(path as CFURL,nil))
        let image=try XCTUnwrap(CGImageSourceCreateImageAtIndex(src,0,nil))
        let c=try makeContext(n,n);c.draw(image,in:CGRect(x:16,y:16,width:224,height:224))
        let source=Array(UnsafeBufferPointer(start:try XCTUnwrap(c.data).assumingMemoryBound(to:UInt8.self),count:n*n*4))
        let vs=vertices()
        let out=URL(fileURLWithPath:root,isDirectory:true)
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        var frames:[CGImage]=[];var totalFolds=0;var maxBoneError=0.0
        for f in 0...16{
            let p=pose(Double(f)/16)
            for b in bones {maxBoneError=max(maxBoneError,abs((p[b.b]-p[b.a]).length-(rest[b.b]-rest[b.a]).length))}
            let r=try render(source,vertices:vs,destination:skin(vs,p))
            totalFolds+=r.1;frames.append(r.0)
            let destination=try XCTUnwrap(CGImageDestinationCreateWithURL(out.appendingPathComponent(String(format:"%02d.png",f)) as CFURL,UTType.png.identifier as CFString,1,nil))
            CGImageDestinationAddImage(destination,r.0,nil);XCTAssertTrue(CGImageDestinationFinalize(destination))
        }
        XCTAssertLessThan(maxBoneError,0.00001,"Rigid bone length must be invariant")
        XCTAssertEqual(pose(0),pose(1),"Loop endpoint")
        XCTAssertEqual(totalFolds,0,"Visible triangles must not fold")
        let board=try makeContext(6*156,3*156)
        board.setFillColor(StorybookPetRenderer.hex(0x26313B));board.fill(CGRect(x:0,y:0,width:936,height:468))
        for i in frames.indices {
            let x=CGFloat(i%6*156),y=CGFloat((2-i/6)*156)
            board.draw(frames[i],in:CGRect(x:x+4,y:y+4,width:148,height:148))
        }
        let dest=try XCTUnwrap(CGImageDestinationCreateWithURL(out.appendingPathComponent("rabbit-rig-review.png") as CFURL,UTType.png.identifier as CFString,1,nil))
        CGImageDestinationAddImage(dest,try XCTUnwrap(board.makeImage()),nil);XCTAssertTrue(CGImageDestinationFinalize(dest))
        print("RABBIT_ARTICULATION_STUDY frames=\(frames.count) joints=\(rest.count) maximumBoneDrift=\(maxBoneError) visibleTriangleFolds=\(totalFolds)")
    }
}
