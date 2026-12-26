import AppKit
import CoreText
import ImageIO
import QuartzCore
import UniformTypeIdentifiers
import XCTest
@testable import FinderX

/// Repeatable art QA from the *actual* production renderer, not concept art.
final class ZodiacVisualAuditTests: XCTestCase {
    @MainActor
    func testExportArtDirectionFrames() throws {
        guard let directory=ProcessInfo.processInfo.environment["FINDERX_ZODIAC_AUDIT_DIR"],!directory.isEmpty else{
            throw XCTSkip("Opt-in frame-by-frame design review")
        }
        let out=URL(fileURLWithPath:directory,isDirectory:true)
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        struct Scene {
            let label:String; let state:PixelPetState; let phase:Double; let posture:PetActionPosture; let dragon:DragonPosture
        }
        var scenes:[Scene]=[.init(label:"idle",state:.idle,phase:0.4,posture:.idle,dragon:.glidingPearl)]
        for i in 0..<8 {
            scenes.append(.init(label:"motion \(i)",state:.walking,phase:Double(i)*(.pi/4),posture:.roaming,dragon:.glidingPearl))
        }
        for (i,posture) in PetActionPosture.showcasePostures.enumerated(){
            let dragon:[DragonPosture]=[.ascendingSlow,.ascendingSwift,.descending,.walkingStride,.cloudVeiled]
            scenes.append(.init(label:"signature \(i+1)",state:.idle,phase:0.7,posture:posture,dragon:dragon[i]))
        }
        scenes += [
            .init(label:"sleep",state:.sleeping,phase:0.5,posture:.idle,dragon:.sleepingWaves),
            .init(label:"drag",state:.dragging(swing:0.35),phase:1.0,posture:.idle,dragon:.coiled),
            .init(label:"scan",state:.scanningSkill,phase:0.7,posture:.idle,dragon:.cloudPeek),
            .init(label:"clean",state:.cleaningSkill,phase:0.9,posture:.idle,dragon:.emergingWaves),
            .init(label:"portal",state:.crossingScreen(progress:0.4),phase:0.9,posture:.roaming,dragon:.ascendingSlow),
            .init(label:"ink 50%",state:.stageEntrance(progress:0.5),phase:0.3,posture:.idle,dragon:.glidingPearl)
        ]
        func context(_ w:Int,_ h:Int)throws->CGContext{
            try XCTUnwrap(CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                     space:StorybookPetRenderer.colorSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        func label(_ text:String,_ x:CGFloat,_ y:CGFloat,_ c:CGContext,_ dark:Bool) {
            let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:12,weight:.regular),.foregroundColor:dark ? NSColor.white : NSColor.darkGray]
            let line=CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:attrs))
            c.textMatrix = .identity;c.textPosition=CGPoint(x:x,y:y);CTLineDraw(line,c)
        }
        func save(_ image:CGImage,_ name:String)throws{
            let d=try XCTUnwrap(CGImageDestinationCreateWithURL(out.appendingPathComponent(name) as CFURL,UTType.png.identifier as CFString,1,nil))
            CGImageDestinationAddImage(d,image,nil);XCTAssertTrue(CGImageDestinationFinalize(d))
        }
        var clippingCandidates:[String]=[]
        var rows:[[String:Any]]=[]
        for (index,theme) in PixelPetTheme.zodiacCases.enumerated(){
            var frames:[CGImage]=[]
            let logical=StorybookPetRenderer.logicalCanvasSize(for:theme)
            let w=Int(logical.width*2), h=Int(logical.height*2)
            for scene in scenes{
                let c=try context(w,h)
                c.translateBy(x:0,y:CGFloat(h));c.scaleBy(x:2,y:-2)
                StorybookPetRenderer.draw(in:c,rect:CGRect(origin:.zero,size:logical),theme:theme,style:.inkStorybook,
                                           state:scene.state,facingLeft:false,phase:scene.phase,
                                           dragonMotion:.init(pitch:-0.18,speed:0.65,posture:scene.dragon),
                                           petMotion:.init(posture:scene.posture,speed:0.6),applyUnifiedGrainPass:true)
                let bytes=try XCTUnwrap(c.data).assumingMemoryBound(to:UInt8.self)
                var minX=w,minY=h,maxX = -1,maxY = -1,opaque=0
                for y in 0..<h {
                    for x in 0..<w where bytes[(y*w+x)*4+3]>30{
                        minX=min(minX,x);minY=min(minY,y);maxX=max(maxX,x);maxY=max(maxY,y);opaque+=1
                    }
                }
                XCTAssertGreaterThan(opaque,0,"\(theme) \(scene.label) empty")
                let touches=minX<=1 || minY<=1 || maxX>=w-2 || maxY>=h-2
                if touches {clippingCandidates.append("\(theme.rawValue) / \(scene.label)")}
                rows.append(["species":theme.rawValue,"scene":scene.label,"alphaBounds":[minX,minY,maxX,maxY],"canvas":[w,h],"visiblePixelCount":opaque,"edgeCandidate":touches])
                frames.append(try XCTUnwrap(c.makeImage()))
            }
            let cellW=226,cellH=184,cols=5,rs=(scenes.count+cols-1)/cols
            let board=try context(cellW*cols,cellH*rs)
            for (i,im) in frames.enumerated(){
                let x=CGFloat(i%cols*cellW),y=CGFloat((rs-1-i/cols)*cellH)
                // Alternating light/dark halves test contrast, not a simulation of actual system glass.
                let dark=(i%2==1)
                board.setFillColor(StorybookPetRenderer.hex(dark ? 0x28313A:0xF4F1EB))
                board.fill(CGRect(x:x,y:y,width:CGFloat(cellW),height:CGFloat(cellH)))
                let k=min(CGFloat(cellW-12)/CGFloat(im.width),CGFloat(cellH-26)/CGFloat(im.height))
                let iw=CGFloat(im.width)*k,ih=CGFloat(im.height)*k
                board.draw(im,in:CGRect(x:x+(CGFloat(cellW)-iw)/2,y:y+16+(CGFloat(cellH-22)-ih)/2,width:iw,height:ih))
                label(scenes[i].label,x+8,y+5,board,dark)
            }
            try save(try XCTUnwrap(board.makeImage()),String(format:"%02d-%@.png",index,theme.rawValue))
        }
        let data=try JSONSerialization.data(withJSONObject:["sceneCount":scenes.count,"speciesCount":PixelPetTheme.zodiacCases.count,"frames":rows,"edgeCandidates":clippingCandidates],options:[.prettyPrinted,.sortedKeys])
        try data.write(to:out.appendingPathComponent("audit.json"))
        print("ZODIAC_VISUAL_AUDIT frames=\(rows.count), edge candidates=\(clippingCandidates.count), \(clippingCandidates.joined(separator:", "))")
    }
}
