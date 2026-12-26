import AppKit
import XCTest
@testable import FinderX

final class LinkedWindowTilingTests: XCTestCase {
    private func tile(_ id:CGWindowID,_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,_ height:CGFloat,
                      minWidth:CGFloat=120,minHeight:CGFloat=80)->LinkedWindowTiling.Tile {
        .init(id:id,frame:CGRect(x:x,y:y,width:width,height:height),minimum:CGSize(width:minWidth,height:minHeight))
    }

    func testDraggingVerticalSeamKeepsBothOuterEdgesAndWidthsComplementary() throws {
        let left=tile(1,0,0,600,800),right=tile(2,600,0,600,800,minWidth:300)
        let session=try XCTUnwrap(LinkedWindowTiling.begin(activeID:1,point:CGPoint(x:600,y:400),tiles:[left,right]))
        let plan=try XCTUnwrap(session.plan(observed:CGRect(x:0,y:0,width:720,height:800)))
        XCTAssertEqual(plan.divider,720)
        XCTAssertEqual(plan.frames[1],CGRect(x:0,y:0,width:720,height:800))
        XCTAssertEqual(plan.frames[2],CGRect(x:720,y:0,width:480,height:800))
        let constrained=try XCTUnwrap(session.plan(observed:CGRect(x:0,y:0,width:1000,height:800)))
        XCTAssertEqual(constrained.divider,900)
        XCTAssertEqual(constrained.frames[2]?.width,300)
        XCTAssertEqual(constrained.frames[2]?.maxX,1200)
    }

    func testDraggingHorizontalSeamFromTopPreservesNativeBottomAndTop() throws {
        let bottom=tile(1,10,20,1000,380,minHeight:250),top=tile(2,10,400,1000,400)
        let session=try XCTUnwrap(LinkedWindowTiling.begin(activeID:2,point:CGPoint(x:500,y:400),tiles:[bottom,top]))
        let plan=try XCTUnwrap(session.plan(observed:CGRect(x:10,y:300,width:1000,height:500)))
        XCTAssertEqual(plan.divider,300)
        XCTAssertEqual(plan.frames[1],CGRect(x:10,y:20,width:1000,height:280))
        XCTAssertEqual(plan.frames[2],CGRect(x:10,y:300,width:1000,height:500))
        let limited=try XCTUnwrap(session.plan(observed:CGRect(x:10,y:150,width:1000,height:650)))
        XCTAssertEqual(limited.divider,270)
    }

    func testHalfAdjoiningTwoQuartersMovesEntireConnectedSeam() throws {
        let left=tile(1,0,0,500,800),bottomRight=tile(2,500,0,500,400),topRight=tile(3,500,400,500,400)
        let session=try XCTUnwrap(LinkedWindowTiling.begin(activeID:1,point:CGPoint(x:500,y:400),tiles:[left,bottomRight,topRight]))
        let plan=try XCTUnwrap(session.plan(observed:CGRect(x:0,y:0,width:580,height:800)))
        XCTAssertEqual(Set(plan.frames.keys),Set([1,2,3]))
        XCTAssertEqual(plan.frames[2],CGRect(x:580,y:0,width:420,height:400))
        XCTAssertEqual(plan.frames[3],CGRect(x:580,y:400,width:420,height:400))
    }

    func testSeparateRowsAndUnrelatedWindowsDoNotJoinSeam() throws {
        let topLeft=tile(1,0,400,500,400),topRight=tile(2,500,400,500,400)
        let bottomLeft=tile(3,0,0,500,400),bottomRight=tile(4,500,0,500,400)
        let unrelated=tile(5,520,800,200,200)
        let session=try XCTUnwrap(LinkedWindowTiling.begin(activeID:1,point:CGPoint(x:500,y:600),
                                                         tiles:[topLeft,topRight,bottomLeft,bottomRight,unrelated]))
        XCTAssertEqual(Set(session.tiles.map(\.id)),Set([1,2]))
        XCTAssertNil(LinkedWindowTiling.begin(activeID:1,point:CGPoint(x:500,y:400),tiles:[topLeft,topRight]),
                     "Corner resize has no single divider axis")
        XCTAssertNil(LinkedWindowTiling.begin(activeID:1,point:CGPoint(x:0,y:600),tiles:[topLeft,topRight]),
                     "The outer edge is not shared")
    }

    func testTranslationCornerResizeAndUnknownSiblingAreNotReinterpretedAsDividerDrag() throws {
        let left=tile(1,0,0,500,600),right=tile(2,500,0,500,600)
        let session=try XCTUnwrap(LinkedWindowTiling.begin(activeID:1,point:CGPoint(x:500,y:300),tiles:[left,right]))
        XCTAssertNil(session.plan(observed:CGRect(x:30,y:0,width:500,height:600)))
        XCTAssertNil(session.plan(observed:CGRect(x:0,y:0,width:540,height:640)))
        XCTAssertNil(LinkedWindowTiling.begin(activeID:1,point:CGPoint(x:500,y:300),tiles:[left]))
        XCTAssertNil(LinkedWindowTiling.begin(activeID:1,point:CGPoint(x:500,y:300),
                                              tiles:[left,tile(2,510,0,490,600)]))
    }
}
