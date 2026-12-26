import AppKit
import CoreText
import ImageIO
import QuartzCore
import UniformTypeIdentifiers
import XCTest
@testable import FinderX

final class InkSpiritDesignTests: XCTestCase {
    func testInkStageEndpointsAndReversal() throws {
        let initial = try XCTUnwrap(InkSpiritStage(state: .stageEntrance(progress: 0)))
        let resolved = try XCTUnwrap(InkSpiritStage(state: .stageEntrance(progress: 1)))
        XCTAssertEqual(initial.reveal, 0)
        XCTAssertEqual(initial.bodyScale, 0.11, accuracy: 0.000001)
        XCTAssertEqual(resolved.reveal, 1)
        XCTAssertEqual(resolved.bodyScale, 1, accuracy: 0.000001)
        var previous: CGFloat = 0
        for i in 0...100 {
            let t = Double(i) / 100
            let entry = try XCTUnwrap(InkSpiritStage(state: .stageEntrance(progress: t)))
            let exit = try XCTUnwrap(InkSpiritStage(state: .stageExit(progress: 1-t)))
            XCTAssertGreaterThanOrEqual(entry.reveal, previous)
            XCTAssertEqual(entry.reveal, exit.reveal, accuracy: 0.000001)
            XCTAssertEqual(entry.bodyScale, exit.bodyScale, accuracy: 0.000001)
            XCTAssertEqual(entry.bloom, exit.bloom, accuracy: 0.000001)
            previous = entry.reveal
        }
        XCTAssertNil(InkSpiritStage(state: .walking))
        XCTAssertEqual(try XCTUnwrap(InkSpiritStage(state: .stageEntrance(progress: .nan))).reveal, 0)
    }

    /// Actual renderer proof, not rendered advertising or imagined art. The
    /// sheet intentionally uses two neutral backdrops, not a fake native glass.
    @MainActor
    func testExportInkSpiritContactSheet() throws {
        guard let directory = ProcessInfo.processInfo.environment["FINDERX_INK_PROOF_DIR"], !directory.isEmpty else {
            throw XCTSkip("Opt-in actual renderer design proof")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        func image(theme: PixelPetTheme, state: PixelPetState, phase: Double) throws -> CGImage {
            let logical = StorybookPetRenderer.logicalCanvasSize(for: theme)
            let w = Int(logical.width * 2), h = Int(logical.height * 2)
            let c = try XCTUnwrap(CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                            space:StorybookPetRenderer.colorSpace,bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.translateBy(x: 0, y: CGFloat(h))
            c.scaleBy(x: 2, y: -2)
            StorybookPetRenderer.draw(in: c, rect: CGRect(origin: .zero,size:logical),
                                       theme:theme,style:.inkStorybook,state:state,facingLeft:false,phase:phase,
                                       dragonMotion:.init(),petMotion:.init(posture: .idle),applyUnifiedGrainPass:true)
            let bytes = try XCTUnwrap(c.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertTrue((0..<(w*h)).contains { bytes[$0*4+3] > 30 })
            return try XCTUnwrap(c.makeImage())
        }
        func save(_ image: CGImage, _ name: String) throws {
            let d = try XCTUnwrap(CGImageDestinationCreateWithURL(out.appendingPathComponent(name) as CFURL,UTType.png.identifier as CFString,1,nil))
            CGImageDestinationAddImage(d,image,nil)
            XCTAssertTrue(CGImageDestinationFinalize(d))
        }
        func sheetContext(cols: Int, rows: Int, cellW: Int, cellH: Int) throws -> CGContext {
            try XCTUnwrap(CGContext(data:nil,width:cols*cellW,height:rows*cellH,bitsPerComponent:8,bytesPerRow:cols*cellW*4,
                                     space:StorybookPetRenderer.colorSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ c: CGContext, dark: Bool) {
            let attrs: [NSAttributedString.Key: Any] = [.font:NSFont.systemFont(ofSize:19,weight:.medium),
                                                        .foregroundColor:dark ? NSColor.white : NSColor(calibratedWhite:0.24,alpha:1)]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:attrs))
            c.textMatrix = .identity
            c.textPosition = CGPoint(x:x,y:y)
            CTLineDraw(line,c)
        }
        let names = ["子鼠 · Rat","丑牛 · Ox","寅虎 · Tiger","卯兔 · Rabbit","辰龙 · Dragon","巳蛇 · Snake","午马 · Horse","未羊 · Goat","申猴 · Monkey","酉鸡 · Rooster","戌狗 · Dog","亥猪 · Pig"]
        for dark in [false,true] {
            let c = try sheetContext(cols:4,rows:3,cellW:280,cellH:250)
            c.setFillColor(StorybookPetRenderer.hex(dark ? 0x252F35 : 0xF0EEE8)); c.fill(CGRect(x:0,y:0,width:1120,height:750))
            for (i, theme) in PixelPetTheme.zodiacCases.enumerated() {
                let x=CGFloat(i%4*280),y=CGFloat((2-i/4)*250)
                c.setFillColor(StorybookPetRenderer.hex(dark ? 0x2E3C43 : 0xFAF8F1))
                c.fill(CGRect(x:x+5,y:y+5,width:270,height:240))
                let im=try image(theme:theme,state:.idle,phase:0.65)
                let s=min(255/CGFloat(im.width),205/CGFloat(im.height))
                let w=CGFloat(im.width)*s,h=CGFloat(im.height)*s
                c.draw(im,in:CGRect(x:x+(280-w)/2,y:y+38+(205-h)/2,width:w,height:h))
                label(names[i],x+16,y+17,c,dark:dark)
            }
            try save(try XCTUnwrap(c.makeImage()),dark ? "ink-zodiac-dark.png" : "ink-zodiac-light.png")
        }
        let stages: [Double] = [0,0.25,0.5,0.75,1]
        let representative: [PixelPetTheme] = [.zodiacDragon,.zodiacTiger,.zodiacHorse]
        let c = try sheetContext(cols:5,rows:3,cellW:210,cellH:200)
        c.setFillColor(StorybookPetRenderer.hex(0xF0EEE8)); c.fill(CGRect(x:0,y:0,width:1050,height:600))
        for (i, theme) in representative.enumerated() {
            for (j, fraction) in stages.enumerated() {
                let x=CGFloat(j*210),y=CGFloat((2-i)*200)
                let im=try image(theme:theme,state:.stageEntrance(progress:fraction),phase:0.65)
                let s=min(200/CGFloat(im.width),160/CGFloat(im.height))
                let w=CGFloat(im.width)*s,h=CGFloat(im.height)*s
                c.draw(im,in:CGRect(x:x+(210-w)/2,y:y+30+(160-h)/2,width:w,height:h))
                label(String(format:"%3.0f%%",fraction*100),x+12,y+12,c,dark:false)
            }
        }
        try save(try XCTUnwrap(c.makeImage()),"ink-stage-proof.png")
    }
}
