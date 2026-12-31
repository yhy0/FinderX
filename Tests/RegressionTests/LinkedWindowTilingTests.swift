import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class LinkedWindowTilingTests: XCTestCase {
    private func tile(_ id: CGWindowID, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                      minWidth: CGFloat = 120, minHeight: CGFloat = 80) -> LinkedWindowTiling.Tile {
        .init(id: id, frame: CGRect(x: x, y: y, width: w, height: h), minimum: CGSize(width: minWidth, height: minHeight))
    }

    private func detected(_ id: CGWindowID, pid: pid_t = 200, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                          zOrder: Int = 0, resizable: Bool = true,
                          minWidth: CGFloat = 120, minHeight: CGFloat = 80) -> LinkedWindowTiling.DetectedWindow {
        .init(id: id, pid: pid, frame: CGRect(x: x, y: y, width: w, height: h),
              minimum: CGSize(width: minWidth, height: minHeight), zOrder: zOrder, isResizable: resizable)
    }

    func testLeftRightSeamResizeAdjustsOppositeWindowAndClampsMinimum() throws {
        let left = tile(1, 0, 0, 600, 800, minWidth: 220)
        let right = tile(2, 600, 0, 600, 800, minWidth: 260)
        let session = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 600, y: 400), tiles: [left, right]))
        XCTAssertEqual(session.axis, .horizontal)
        XCTAssertEqual(session.gap, 0)
        let moved = try XCTUnwrap(session.plan(observed: CGRect(x: 0, y: 0, width: 760, height: 800)))
        XCTAssertEqual(moved.frames[1], CGRect(x: 0, y: 0, width: 760, height: 800))
        XCTAssertEqual(moved.frames[2], CGRect(x: 760, y: 0, width: 440, height: 800))
        let clamped = try XCTUnwrap(session.plan(observed: CGRect(x: 0, y: 0, width: 1080, height: 800)))
        XCTAssertEqual(clamped.divider, 940)
        XCTAssertEqual(clamped.frames[2], CGRect(x: 940, y: 0, width: 260, height: 800))
    }

    func testTopBottomSeamResizeUsesCocoaVerticalCoordinates() throws {
        let bottom = tile(1, 0, 0, 1000, 400, minHeight: 150)
        let top = tile(2, 0, 400, 1000, 400, minHeight: 150)
        let session = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 2, point: CGPoint(x: 500, y: 400), tiles: [bottom, top]))
        XCTAssertEqual(session.axis, .vertical)
        let moved = try XCTUnwrap(session.plan(observed: CGRect(x: 0, y: 310, width: 1000, height: 490)))
        XCTAssertEqual(moved.frames[1], CGRect(x: 0, y: 0, width: 1000, height: 310))
        XCTAssertEqual(moved.frames[2], CGRect(x: 0, y: 310, width: 1000, height: 490))
    }

    func testHalfAdjoiningTwoQuartersMovesEntireConnectedSeam() throws {
        let left = tile(1, 0, 0, 500, 800)
        let bottomRight = tile(2, 500, 0, 500, 400, minWidth: 200)
        let topRight = tile(3, 500, 400, 500, 400, minWidth: 240)
        let session = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 500, y: 400), tiles: [left, bottomRight, topRight]))
        let moved = try XCTUnwrap(session.plan(observed: CGRect(x: 0, y: 0, width: 620, height: 800)))
        XCTAssertEqual(moved.frames[2], CGRect(x: 620, y: 0, width: 380, height: 400))
        XCTAssertEqual(moved.frames[3], CGRect(x: 620, y: 400, width: 380, height: 400))
        XCTAssertEqual(session.maximumDivider, 760)
    }

    func testCornerTouchOuterEdgeMoveAndDiagonalResizeDoNotLink() throws {
        let topLeft = tile(1, 0, 400, 500, 400)
        let topRight = tile(2, 500, 400, 500, 400)
        let bottomRight = tile(3, 500, 0, 500, 400)
        let session = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 500, y: 600),
                                                             tiles: [topLeft, topRight, bottomRight]))
        XCTAssertEqual(Set(session.sides.keys), [1, 2])
        XCTAssertNil(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 500, y: 400), tiles: [topLeft, topRight]),
                     "Corner press is ambiguous and must stay native")
        XCTAssertNil(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 0, y: 600), tiles: [topLeft, topRight]),
                     "Outer edge press must not link")
        XCTAssertNil(session.plan(observed: CGRect(x: 20, y: 400, width: 500, height: 400)), "Moving window must abort")
        XCTAssertNil(session.plan(observed: CGRect(x: 0, y: 400, width: 540, height: 360)), "Diagonal resize must abort")
    }

    func testWindowSmallerThanMinimumAndNonAdjacentWindowsStaySafe() throws {
        let left = tile(1, 0, 0, 500, 600, minWidth: 640)
        let right = tile(2, 500, 0, 500, 600, minWidth: 200)
        let session = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 500, y: 300), tiles: [left, right]))
        XCTAssertEqual(session.frames(at: 500)[1]?.width, 500)
        XCTAssertNil(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 500, y: 300), tiles: [left]))
        XCTAssertNil(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 500, y: 300),
                                              tiles: [left, tile(2, 620, 0, 400, 600)]))
    }

    func testTwelvePointAndSixtyFourPointGapsPreserveGapDuringDrag() throws {
        // 12 pt breathing gap (left/right)
        let l12 = tile(1, 0, 0, 594, 800, minWidth: 200)
        let r12 = tile(2, 606, 0, 594, 800, minWidth: 200)
        let s12 = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 594, y: 400), tiles: [l12, r12]))
        XCTAssertEqual(s12.gap, 12)
        XCTAssertEqual(s12.seam, 600)
        let f12 = s12.frames(at: 700)
        XCTAssertEqual(f12[1], CGRect(x: 0, y: 0, width: 694, height: 800))
        XCTAssertEqual(f12[2], CGRect(x: 706, y: 0, width: 494, height: 800))
        XCTAssertEqual((f12[2]!.minX) - (f12[1]!.maxX), 12)

        // 64 pt manual side-by-side gap (matches user's Finder X + Finder screenshot)
        let l64 = tile(10, 0, 0, 668, 800, minWidth: 220)
        let r64 = tile(11, 732, 0, 668, 800, minWidth: 240)
        let s64 = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 10, point: CGPoint(x: 668, y: 400), tiles: [l64, r64]))
        XCTAssertEqual(s64.gap, 64)
        XCTAssertEqual(s64.seam, 700)
        let f64 = s64.frames(at: 820)
        XCTAssertEqual(f64[10], CGRect(x: 0, y: 0, width: 788, height: 800))
        XCTAssertEqual(f64[11], CGRect(x: 852, y: 0, width: 548, height: 800))
        XCTAssertEqual((f64[11]!.minX) - (f64[10]!.maxX), 64)

        // Native edge drag on a gapped pair also preserves the 64 pt gap
        let nativePlan = try XCTUnwrap(s64.plan(observed: CGRect(x: 0, y: 0, width: 720, height: 800)))
        XCTAssertEqual(nativePlan.divider, 752)
        XCTAssertEqual(nativePlan.frames[11]?.minX, 784)
    }

    func testTopBottomSplitWithGapAndEqualize() throws {
        let bottom = tile(1, 0, 0, 1200, 320, minHeight: 160)
        let top = tile(2, 0, 360, 1200, 540, minHeight: 160) // 40 pt gap
        let session = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 600, y: 320), tiles: [bottom, top]))
        XCTAssertEqual(session.axis, .vertical)
        XCTAssertEqual(session.gap, 40)
        let eq = session.equalize(targetGap: LinkedWindowTiling.defaultSplitGap)
        XCTAssertEqual(eq.gap, 12)
        XCTAssertEqual(eq.center, 450)
        XCTAssertEqual(eq.frames[1], CGRect(x: 0, y: 0, width: 1200, height: 444))
        XCTAssertEqual(eq.frames[2], CGRect(x: 0, y: 456, width: 1200, height: 444))
    }

    func testEqualizeShrinksGapGracefullyWhenMinSizesDoNotFit() throws {
        let left = tile(1, 0, 0, 200, 600, minWidth: 200)
        let right = tile(2, 204, 0, 200, 600, minWidth: 200)
        let session = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 200, y: 300), tiles: [left, right]))
        let eq = session.equalize(targetGap: 12)
        XCTAssertEqual(eq.gap, 4)
        XCTAssertEqual(eq.frames[1]?.width, 200)
        XCTAssertEqual(eq.frames[2]?.width, 200)
    }

    func testFiftyFiftyMagneticSnapReleaseAndOptionBypass() {
        var snap = LinkedWindowTiling.SnapState()
        let far = LinkedWindowTiling.applySnap(rawCenter: 580, equalCenter: 600, state: &snap, optionPressed: false)
        XCTAssertEqual(far.center, 580)
        XCTAssertFalse(far.didEnterSnap)
        XCTAssertFalse(snap.snapped)

        // Enter snap within 8 pt
        let enter = LinkedWindowTiling.applySnap(rawCenter: 593, equalCenter: 600, state: &snap, optionPressed: false)
        XCTAssertEqual(enter.center, 600)
        XCTAssertTrue(enter.didEnterSnap)
        XCTAssertTrue(snap.snapped)

        // Stay snapped within 12 pt release threshold without re-firing haptic
        let hold = LinkedWindowTiling.applySnap(rawCenter: 610, equalCenter: 600, state: &snap, optionPressed: false)
        XCTAssertEqual(hold.center, 600)
        XCTAssertFalse(hold.didEnterSnap)
        XCTAssertTrue(snap.snapped)

        // Release beyond 12 pt
        let release = LinkedWindowTiling.applySnap(rawCenter: 615, equalCenter: 600, state: &snap, optionPressed: false)
        XCTAssertEqual(release.center, 615)
        XCTAssertFalse(snap.snapped)

        // Option bypass disables snap even at 1 pt away
        let bypass = LinkedWindowTiling.applySnap(rawCenter: 599, equalCenter: 600, state: &snap, optionPressed: true)
        XCTAssertEqual(bypass.center, 599)
        XCTAssertFalse(bypass.didEnterSnap)
        XCTAssertFalse(snap.snapped)
    }

    func testShrinkBeforeExpandOrderingAndDynamicMinSizeClamping() throws {
        let left = tile(1, 0, 0, 600, 800, minWidth: 200)
        let right = tile(2, 612, 0, 588, 800, minWidth: 200)
        let session = try XCTUnwrap(LinkedWindowTiling.begin(activeID: 1, point: CGPoint(x: 600, y: 400), tiles: [left, right]))
        let current: [CGWindowID: CGRect] = [1: left.frame, 2: right.frame]
        // Dragging right shrinks tile 2 and expands tile 1 -> tile 2 must be written first
        let rightTargets = session.frames(at: 720)
        XCTAssertEqual(session.orderedForWrite(targetFrames: rightTargets, currentFrames: current), [2, 1])
        // Dragging left shrinks tile 1 and expands tile 2 -> tile 1 must be written first
        let leftTargets = session.frames(at: 480)
        XCTAssertEqual(session.orderedForWrite(targetFrames: leftTargets, currentFrames: current), [1, 2])

        // External app on right refuses to shrink below 420 pt width (stays at x=780)
        let tightened = try XCTUnwrap(session.clampedSession(blockingTileID: 2, actualFrame: CGRect(x: 780, y: 0, width: 420, height: 800)))
        XCTAssertEqual(tightened.maximumDivider, 774)
        XCTAssertTrue(tightened.isClamped(rawCenter: 820))
    }

    func testAutoDetectAdjacentSeamsFiltersOccludedOverlappingAndWideGaps() {
        // 1. Clean 64 pt gap side-by-side pair
        let a = detected(1, pid: 101, 0, 0, 668, 800, zOrder: 0)
        let b = detected(2, pid: 102, 732, 0, 668, 800, zOrder: 1)
        let seams = LinkedWindowTiling.detectSeams(windows: [a, b])
        XCTAssertEqual(seams.count, 1)
        XCTAssertEqual(seams.first?.gap, 64)
        XCTAssertEqual(seams.first?.center, 700)
        XCTAssertEqual(seams.first?.orientation, .verticalSeam)

        // 2. Occluded by frontmost third-party window covering the seam midpoint
        let occluder = detected(3, pid: 103, 500, 200, 400, 400, zOrder: 0)
        let occludedSeams = LinkedWindowTiling.detectSeams(windows: [
            occluder,
            detected(1, pid: 101, 0, 0, 668, 800, zOrder: 1),
            detected(2, pid: 102, 732, 0, 668, 800, zOrder: 2)
        ])
        XCTAssertTrue(occludedSeams.isEmpty, "Third-party window over seam must hide bridge")

        // 3. Gap wider than 80 pt is ignored
        let wideGap = LinkedWindowTiling.detectSeams(windows: [
            detected(1, 0, 0, 500, 800, zOrder: 0),
            detected(2, 595, 0, 500, 800, zOrder: 1)
        ])
        XCTAssertTrue(wideGap.isEmpty)

        // 4. Significantly overlapping windows are ignored
        let overlapping = LinkedWindowTiling.detectSeams(windows: [
            detected(1, 0, 0, 600, 800, zOrder: 0),
            detected(2, 560, 0, 600, 800, zOrder: 1)
        ])
        XCTAssertTrue(overlapping.isEmpty)

        // 5. Non-resizable window is ignored
        let nonResizable = LinkedWindowTiling.detectSeams(windows: [
            detected(1, 0, 0, 500, 800, zOrder: 0, resizable: false),
            detected(2, 512, 0, 500, 800, zOrder: 1, resizable: true)
        ])
        XCTAssertTrue(nonResizable.isEmpty)

        // 6. Top/bottom split detected as horizontalSeam
        let tb = LinkedWindowTiling.detectSeams(windows: [
            detected(10, 0, 0, 1000, 394, zOrder: 0),
            detected(11, 0, 406, 1000, 394, zOrder: 1)
        ])
        XCTAssertEqual(tb.count, 1)
        XCTAssertEqual(tb.first?.orientation, .horizontalSeam)
        XCTAssertEqual(tb.first?.gap, 12)
    }

    @MainActor
    func testSelfPIDFinderXOnLeftAndRightRoutesToNativeNSWindowNeverBackgroundAX() throws {
        let ownPID = getpid()
        let finderPID = ownPID + 500

        // FinderX on left, Finder on right
        let fxLeft = detected(100, pid: ownPID, 0, 0, 694, 800, zOrder: 0, minWidth: 320, minHeight: 240)
        let finderRight = detected(101, pid: finderPID, 706, 0, 694, 800, zOrder: 1, minWidth: 240, minHeight: 200)
        let seamsLR = LinkedWindowTiling.detectSeams(windows: [fxLeft, finderRight])
        XCTAssertEqual(seamsLR.count, 1)
        XCTAssertEqual(seamsLR.first?.lowIDs, [100])
        XCTAssertEqual(seamsLR.first?.highIDs, [101])

        // Finder on left, FinderX on right
        let finderLeft = detected(200, pid: finderPID, 0, 0, 694, 800, zOrder: 0, minWidth: 240, minHeight: 200)
        let fxRight = detected(201, pid: ownPID, 706, 0, 694, 800, zOrder: 1, minWidth: 320, minHeight: 240)
        let seamsRL = LinkedWindowTiling.detectSeams(windows: [finderLeft, fxRight])
        XCTAssertEqual(seamsRL.count, 1)
        XCTAssertEqual(seamsRL.first?.lowIDs, [200])
        XCTAssertEqual(seamsRL.first?.highIDs, [201])

        // Verify nativeMinimumSize respects max(window.minSize, contentMinSize)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.minSize = NSSize(width: 280, height: 200)
        window.contentMinSize = NSSize(width: 360, height: 240)
        let minSz = LinkedWindowTiling.nativeMinimumSize(for: window)
        XCTAssertGreaterThanOrEqual(minSz.width, 360)
        XCTAssertGreaterThanOrEqual(minSz.height, 240)

        // Verify LinkedWindowDividerPanel is non-activating & focus-safe
        let panel = LinkedWindowDividerPanel()
        defer { panel.hideDivider() }
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(panel.hasShadow)
    }

    func testThreeWindowLeftHalfPlusRightQuartersDetectsTwoSeams() throws {
        // Left half + top-right + bottom-right, 12 pt gaps.
        let left = detected(1, 0, 0, 594, 800, zOrder: 0)
        let topRight = detected(2, 606, 406, 594, 394, zOrder: 1)
        let bottomRight = detected(3, 606, 0, 594, 394, zOrder: 2)
        let seams = LinkedWindowTiling.detectSeams(windows: [left, topRight, bottomRight])
        XCTAssertEqual(seams.count, 2)
        let vertical = try XCTUnwrap(seams.first { $0.axis == .horizontal })
        let horizontal = try XCTUnwrap(seams.first { $0.axis == .vertical })
        XCTAssertEqual(Set(vertical.lowIDs), [1])
        XCTAssertEqual(Set(vertical.highIDs), [2, 3])
        XCTAssertEqual(Set(horizontal.lowIDs), [3])
        XCTAssertEqual(Set(horizontal.highIDs), [2])

        let vFrames = vertical.session.frames(at: vertical.center + 80)
        XCTAssertEqual(vFrames[2]?.minX, vFrames[3]?.minX)
        XCTAssertNotNil(vFrames[1])
        let hFrames = horizontal.session.frames(at: horizontal.center + 40)
        XCTAssertNil(hFrames[1], "Horizontal right seam must not move the left half")
        XCTAssertNotNil(hFrames[2])
        XCTAssertNotNil(hFrames[3])
    }

    func testThreeColumnLayoutDetectsTwoVerticalSeams() {
        let left = detected(1, 0, 0, 392, 800, zOrder: 0)
        let center = detected(2, 404, 0, 392, 800, zOrder: 1)
        let right = detected(3, 808, 0, 392, 800, zOrder: 2)
        let seams = LinkedWindowTiling.detectSeams(windows: [left, center, right])
        XCTAssertEqual(seams.count, 2)
        XCTAssertTrue(seams.allSatisfy { $0.axis == .horizontal })
        let centers = seams.map(\.center).sorted()
        XCTAssertEqual(centers, [398, 802])
    }

    func testTwoByTwoQuadDetectsCrossSeamsAndOffsetsBridgeAnchors() throws {
        let topLeft = detected(1, 0, 406, 594, 394, zOrder: 0)
        let topRight = detected(2, 606, 406, 594, 394, zOrder: 1)
        let bottomLeft = detected(3, 0, 0, 594, 394, zOrder: 2)
        let bottomRight = detected(4, 606, 0, 594, 394, zOrder: 3)
        let seams = LinkedWindowTiling.detectSeams(windows: [topLeft, topRight, bottomLeft, bottomRight])
        XCTAssertEqual(seams.count, 2)
        let vertical = try XCTUnwrap(seams.first { $0.axis == .horizontal })
        let horizontal = try XCTUnwrap(seams.first { $0.axis == .vertical })
        XCTAssertEqual(Set(vertical.lowIDs), [1, 3])
        XCTAssertEqual(Set(vertical.highIDs), [2, 4])
        XCTAssertEqual(Set(horizontal.lowIDs), [3, 4])
        XCTAssertEqual(Set(horizontal.highIDs), [1, 2])

        let anchors = LinkedWindowTiling.bridgeAnchors(for: seams)
        let vAnchor = try XCTUnwrap(anchors[LinkedWindowTiling.seamIdentity(vertical)])
        let hAnchor = try XCTUnwrap(anchors[LinkedWindowTiling.seamIdentity(horizontal)])
        let intersection = CGPoint(x: vertical.center, y: horizontal.center)
        XCTAssertGreaterThan(hypot(vAnchor.x - intersection.x, vAnchor.y - intersection.y), 40)
        XCTAssertGreaterThan(hypot(hAnchor.x - intersection.x, hAnchor.y - intersection.y), 40)
        XCTAssertGreaterThan(hypot(vAnchor.x - hAnchor.x, vAnchor.y - hAnchor.y), 64)
    }

    @MainActor
    func testQuarterSplitUsesTwelvePointGapBetweenRowsAndColumns() {
        let area = CGRect(x: 0, y: 0, width: 1200, height: 800)
        func frame(_ action: WindowSnapAction) -> CGRect {
            let window = NSWindow(contentRect: area, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            WindowManagementService.snapFixture(window, action: action, workArea: area, gap: 12)
            let result = window.frame
            window.close()
            return result
        }
        let tl = frame(.topLeftQuarter)
        let tr = frame(.topRightQuarter)
        let bl = frame(.bottomLeftQuarter)
        let br = frame(.bottomRightQuarter)
        XCTAssertEqual(tr.minX - tl.maxX, 12, accuracy: 0.5)
        XCTAssertEqual(br.minX - bl.maxX, 12, accuracy: 0.5)
        XCTAssertEqual(tl.minY - bl.maxY, 12, accuracy: 0.5)
        XCTAssertEqual(tr.minY - br.maxY, 12, accuracy: 0.5)
        XCTAssertEqual(frame(.leftHalf).maxX + 12, tr.minX, accuracy: 0.5)
    }

    // MARK: - Stage Manager (台前调度) filtering

    private func surface(_ id: CGWindowID, owner: String, bundle: String?, name: String = "",
                         layer: Int = 0, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                         sharing: Int = 1, onscreen: Bool = true) -> LinkedWindowTiling.SurfaceDescriptor {
        .init(id: id, ownerName: owner, bundleIdentifier: bundle, windowName: name, layer: layer,
              quartzFrame: CGRect(x: x, y: y, width: w, height: h), sharingState: sharing, isOnscreen: onscreen)
    }

    /// Live layout observed on the user's Mac with Stage Manager enabled:
    /// Finder X active-stage window at quartz (144, 68, 1467×972); left strip
    /// thumbnails owned by the real apps at x≈15, each covered by a
    /// WindowManager "Gesture Blocking Overlay" with identical bounds.
    private func liveStageManagerSurfaces() -> [LinkedWindowTiling.SurfaceDescriptor] {
        [
            surface(177252, owner: "Finder X", bundle: "com.local.FinderX", name: "Finder X", 144, 68, 1467, 972),
            surface(177018, owner: "WindowManager", bundle: "com.apple.WindowManager", name: "App Icon Window", -7, 279, 66, 82),
            surface(437, owner: "WindowManager", bundle: "com.apple.WindowManager", name: "Gesture Blocking Overlay", 15, 188, 120, 157, sharing: 0),
            surface(328, owner: "微信", bundle: "com.tencent.xinWeChat", name: "微信", 15, 188, 120, 157),
            surface(76546, owner: "WindowManager", bundle: "com.apple.WindowManager", name: "Gesture Blocking Overlay", 15, 353, 118, 134, sharing: 0),
            surface(32112, owner: "Warp", bundle: "dev.warp.Warp-Stable", 15, 353, 118, 134),
            surface(6506, owner: "WindowManager", bundle: "com.apple.WindowManager", name: "Gesture Blocking Overlay", 15, 509, 129, 133, sharing: 0),
            surface(113566, owner: "ChatGPT", bundle: "com.openai.codex", 15, 509, 129, 133),
            surface(181, owner: "WindowManager", bundle: "com.apple.WindowManager", name: "Gesture Blocking Overlay", 15, 660, 124, 137, sharing: 0),
            surface(138871, owner: "Cockpit Tools", bundle: "com.jlcodes.cockpit-tools", 15, 660, 124, 137),
            surface(203, owner: "WindowManager", bundle: "com.apple.WindowManager", name: "Gesture Blocking Overlay", 15, 803, 115, 159, sharing: 0),
            surface(177261, owner: "访达", bundle: "com.apple.finder", name: "FinderX", 15, 803, 115, 159),
            // Off-screen full-size overlay must not be treated as a strip proxy.
            surface(76734, owner: "WindowManager", bundle: "com.apple.WindowManager", name: "Gesture Blocking Overlay", 238, 110, 1405, 870, sharing: 0, onscreen: false)
        ]
    }

    private func survivors(_ surfaces: [LinkedWindowTiling.SurfaceDescriptor], stageManager: Bool) -> [LinkedWindowTiling.SurfaceDescriptor] {
        let overlays = LinkedWindowTiling.stageManagerStripOverlayFrames(surfaces: surfaces, stageManagerEnabled: stageManager)
        return surfaces.filter {
            !LinkedWindowTiling.isExcludedFromDividerDetection($0, stageManagerOverlayFrames: overlays, stageManagerEnabled: stageManager)
        }
    }

    func testStageManagerStripThumbnailsAreExcludedFromDividerDetection() {
        let surfaces = liveStageManagerSurfaces()
        let overlays = LinkedWindowTiling.stageManagerStripOverlayFrames(surfaces: surfaces, stageManagerEnabled: true)
        XCTAssertEqual(overlays.count, 5, "Only on-screen thumbnail-sized WindowManager overlays count")

        let kept = survivors(surfaces, stageManager: true)
        XCTAssertEqual(kept.map(\.id), [177252], "Only the active-stage Finder X window survives")

        // Reproduce the bug geometry: ChatGPT strip thumbnail (right edge 144)
        // touches Finder X's left edge (144) with >80 pt vertical overlap.
        let top: CGFloat = 1117
        func cocoa(_ s: LinkedWindowTiling.SurfaceDescriptor) -> CGRect {
            CGRect(x: s.quartzFrame.minX, y: top - s.quartzFrame.maxY, width: s.quartzFrame.width, height: s.quartzFrame.height)
        }
        let unfiltered = surfaces.filter { $0.layer == 0 && $0.isOnscreen && $0.quartzFrame.width >= 120 && $0.quartzFrame.height >= 80 }
        let buggy = LinkedWindowTiling.detectSeams(windows: unfiltered.enumerated().map { index, s in
            let f = cocoa(s)
            return detected(s.id, pid: pid_t(300 + index), f.minX, f.minY, f.width, f.height, zOrder: index)
        })
        XCTAssertFalse(buggy.isEmpty, "Without filtering the strip thumbnail forms a false seam")

        let fixed = LinkedWindowTiling.detectSeams(windows: kept.enumerated().map { index, s in
            let f = cocoa(s)
            return detected(s.id, pid: pid_t(300 + index), f.minX, f.minY, f.width, f.height, zOrder: index)
        })
        XCTAssertTrue(fixed.isEmpty, "Stage Manager strip thumbnails must not spawn a divider bridge")
    }

    func testStageManagerFilteringKeepsRealActiveStageTiledPairs() {
        // Two real windows tiled on the active stage while Stage Manager is on,
        // plus strip thumbnails on the left.
        var surfaces = liveStageManagerSurfaces()
        surfaces[0] = surface(177252, owner: "Finder X", bundle: "com.local.FinderX", 160, 40, 780, 1040)
        surfaces.append(surface(900, owner: "访达", bundle: "com.apple.finder", 952, 40, 770, 1040))
        let kept = survivors(surfaces, stageManager: true)
        XCTAssertEqual(Set(kept.map(\.id)), [177252, 900])
        let seams = LinkedWindowTiling.detectSeams(windows: kept.enumerated().map { index, s in
            detected(s.id, pid: pid_t(400 + index), s.quartzFrame.minX, s.quartzFrame.minY,
                     s.quartzFrame.width, s.quartzFrame.height, zOrder: index)
        })
        XCTAssertEqual(seams.count, 1)
        XCTAssertEqual(seams.first?.gap, 12)

        // A left-half tiled window that starts at the screen edge is not a thumbnail.
        let leftHalf = surface(901, owner: "Safari", bundle: "com.apple.Safari", 0, 33, 858, 1050)
        XCTAssertEqual(survivors([leftHalf] + liveStageManagerSurfaces(), stageManager: true).map(\.id), [901, 177252])
    }

    func testStageManagerDisabledDoesNotExcludeSmallEdgeWindowsByOverlayCoincidence() {
        let surfaces = liveStageManagerSurfaces()
        XCTAssertTrue(LinkedWindowTiling.stageManagerStripOverlayFrames(surfaces: surfaces, stageManagerEnabled: false).isEmpty)
        let kept = survivors(surfaces, stageManager: false)
        // App windows remain; WindowManager chrome is always excluded.
        XCTAssertEqual(Set(kept.map(\.id)), [177252, 328, 32112, 113566, 138871, 177261])
    }

    func testSystemChromeAndNonZeroLayersAreExcluded() {
        let overlays: [CGRect] = []
        let chrome: [LinkedWindowTiling.SurfaceDescriptor] = [
            surface(1, owner: "WindowManager", bundle: "com.apple.WindowManager", 0, 0, 600, 600),
            surface(2, owner: "程序坞", bundle: "com.apple.dock", 0, 0, 600, 600),
            surface(3, owner: "Dock", bundle: nil, 0, 0, 600, 600),
            surface(4, owner: "控制中心", bundle: "com.apple.controlcenter", 0, 0, 600, 600),
            surface(5, owner: "通知中心", bundle: nil, 0, 0, 600, 600),
            surface(6, owner: "Finder X", bundle: "com.local.FinderX", layer: 3, 0, 0, 600, 600),
            surface(7, owner: "Finder X", bundle: "com.local.FinderX", layer: -2147483603, 0, 0, 600, 600)
        ]
        for s in chrome {
            XCTAssertTrue(LinkedWindowTiling.isExcludedFromDividerDetection(s, stageManagerOverlayFrames: overlays, stageManagerEnabled: false),
                          "\(s.ownerName) layer \(s.layer) must be excluded")
        }
        let app = surface(8, owner: "Finder X", bundle: "com.local.FinderX", 144, 68, 1467, 972)
        XCTAssertFalse(LinkedWindowTiling.isExcludedFromDividerDetection(app, stageManagerOverlayFrames: overlays, stageManagerEnabled: true))
    }
}
