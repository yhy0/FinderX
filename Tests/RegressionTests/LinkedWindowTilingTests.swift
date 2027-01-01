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
    func testSplitShellGroupsConnectedSeamsIntoOneTray() {
        let left = CGRect(x: 0, y: 0, width: 500, height: 800)
        let topRight = CGRect(x: 512, y: 406, width: 500, height: 394)
        let bottomRight = CGRect(x: 512, y: 0, width: 500, height: 394)
        let separateA = CGRect(x: 1400, y: 0, width: 300, height: 400)
        let separateB = CGRect(x: 1712, y: 0, width: 300, height: 400)
        let groups = LinkedWindowSplitShellGrouping.groups(from: [
            .init(display: 1, tiles: [1: left, 2: topRight]),
            .init(display: 1, tiles: [2: topRight, 3: bottomRight]),
            .init(display: 1, tiles: [8: separateA, 9: separateB])
        ])
        XCTAssertEqual(groups.count, 2)
        let three = groups.first { $0.windowIDs.count == 3 }
        XCTAssertEqual(three?.windowIDs, [1, 2, 3])
        XCTAssertEqual(three?.union, left.union(topRight).union(bottomRight))
        let pair = groups.first { $0.windowIDs.count == 2 }
        XCTAssertEqual(pair?.windowIDs, [8, 9])
    }

    func testSplitShellOuterRadiusIsConcentricWithWindowCorner() {
        XCTAssertEqual(
            LinkedWindowSplitShellMetrics.outerCornerRadius,
            LinkedWindowSplitShellMetrics.windowCornerRadius + LinkedWindowSplitShellMetrics.inset
        )
        let union = CGRect(x: 100, y: 80, width: 900, height: 600)
        let panel = LinkedWindowSplitShellMetrics.panelFrame(around: union)
        let body = LinkedWindowSplitShellMetrics.bodyRect(inPanelSize: panel.size)
        XCTAssertEqual(body.width, union.width + LinkedWindowSplitShellMetrics.inset * 2, accuracy: 0.01)
        XCTAssertEqual(body.height, union.height + LinkedWindowSplitShellMetrics.inset * 2, accuracy: 0.01)
        let path = LinkedWindowSplitShellShape.path(body: body)
        XCTAssertFalse(path.isEmpty)
        XCTAssertGreaterThan(path.boundingBox.maxY, body.maxY + 4)
    }

    func testLiveShellEvaluationTracksAttachedAndDetachesWhenPulledApart() {
        let left = CGRect(x: 100, y: 100, width: 600, height: 500)
        let right = CGRect(x: 712, y: 100, width: 600, height: 500)
        let attached = LinkedWindowSplitShellGrouping.liveEvaluation(frames: [1: left, 2: right])
        XCTAssertEqual(attached, .attached(union: left.union(right)))

        // Pulling right window far away detaches cleanly so shell does not stretch.
        let farRight = CGRect(x: 1100, y: 100, width: 600, height: 500)
        let detached = LinkedWindowSplitShellGrouping.liveEvaluation(frames: [1: left, 2: farRight])
        XCTAssertEqual(detached, .detached)
    }

    @MainActor
    func testTopTabAnchorClampsInsideWorkAreaWhenEdgeFlushed() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let edgeUnion = workArea
        let contentSize = CGSize(width: 66, height: 18)
        let anchor = LinkedWindowSplitTabPanel.anchorFrame(for: edgeUnion, workArea: workArea, contentSize: contentSize)
        // Content top (anchor.maxY - 14 padding) must remain inside visible workArea below menu bar.
        let contentTop = anchor.maxY - 14
        XCTAssertLessThanOrEqual(contentTop, workArea.maxY)
        XCTAssertGreaterThan(contentTop, workArea.maxY - 24)
        XCTAssertEqual(anchor.midX, workArea.midX, accuracy: 1.0)
    }

    func testLayoutPresetsComputeNonOverlappingFramesFor2And3And4Windows() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let twoCurrent: [CGWindowID: CGRect] = [
            1: CGRect(x: 400, y: 550, width: 800, height: 380),
            2: CGRect(x: 400, y: 158, width: 800, height: 380)
        ]
        XCTAssertEqual(LinkedWindowSplitLayoutPreset.inferredPreset(for: twoCurrent), .rows2)
        let cols2 = LinkedWindowSplitLayoutPreset.columns2.targetFrames(
            for: [1, 2], currentFrames: twoCurrent, workArea: workArea, gap: 12,
            minimums: [1: CGSize(width: 600, height: 300), 2: CGSize(width: 600, height: 300)]
        )
        XCTAssertEqual(cols2.count, 2)
        XCTAssertTrue(cols2[1]!.intersection(cols2[2]!).isNull)
        XCTAssertEqual(cols2[2]!.minX - cols2[1]!.maxX, 12, accuracy: 1)

        let threeCurrent: [CGWindowID: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 858, height: 1084),
            2: CGRect(x: 870, y: 548, width: 858, height: 536),
            3: CGRect(x: 870, y: 0, width: 858, height: 536)
        ]
        XCTAssertEqual(LinkedWindowSplitLayoutPreset.inferredPreset(for: threeCurrent), .mainAndStack3)
        let bento = LinkedWindowSplitLayoutPreset.bento3.targetFrames(
            for: [1, 2, 3], currentFrames: threeCurrent, workArea: workArea, gap: 12
        )
        XCTAssertEqual(bento.count, 3)
        XCTAssertEqual(LinkedWindowSplitLayoutPreset.inferredPreset(for: bento), .bento3)

        let fourCurrent: [CGWindowID: CGRect] = [
            1: CGRect(x: 0, y: 548, width: 858, height: 536),
            2: CGRect(x: 870, y: 548, width: 858, height: 536),
            3: CGRect(x: 0, y: 0, width: 858, height: 536),
            4: CGRect(x: 870, y: 0, width: 858, height: 536)
        ]
        let cols4 = LinkedWindowSplitLayoutPreset.columns4.targetFrames(
            for: [1, 2, 3, 4], currentFrames: fourCurrent, workArea: workArea, gap: 12
        )
        XCTAssertEqual(cols4.count, 4)
        XCTAssertEqual(LinkedWindowSplitLayoutPreset.inferredPreset(for: cols4), .columns4)
    }

    func testUnevenHeightLShapeContourHasNoEmptyVoid() {
        // Left window tall (y: 120..980), right window shorter (y: 420..980) -> L-shape!
        let left = CGRect(x: 100, y: 120, width: 720, height: 860)
        let right = CGRect(x: 832, y: 420, width: 720, height: 560)
        let contour = LinkedWindowSplitShellShape.contour(windowRects: [left, right])

        // L-shape orthogonal outer boundary has 6 vertices (5 convex + 1 concave inner fillet)
        XCTAssertEqual(contour.vertexCount, 6)
        // Point inside left lower leg IS inside the glass contour
        XCTAssertTrue(contour.path.contains(CGPoint(x: 400, y: 240)))
        // Point inside right window IS inside the glass contour
        XCTAssertTrue(contour.path.contains(CGPoint(x: 1100, y: 650)))
        // Point in the empty void below the shorter right window MUST NOT be inside the glass!
        XCTAssertFalse(contour.path.contains(CGPoint(x: 1150, y: 240)))
        // Top tab sits along the shared top edge (maxY + inset)
        XCTAssertEqual(contour.topTabAnchor.topY, 980 + LinkedWindowSplitShellMetrics.inset, accuracy: 2.5)
        XCTAssertEqual(contour.topTabAnchor.midX, (100 - 8 + 1552 + 8) * 0.5, accuracy: 3.0)
    }

    func testStaggeredSplitPlacesTopTabOnTopMostWindowAndHugsBoth() {
        // Left window higher (y: 300..960), right window lower (y: 120..760)
        let left = CGRect(x: 100, y: 300, width: 640, height: 660)
        let right = CGRect(x: 752, y: 120, width: 640, height: 640)
        let contour = LinkedWindowSplitShellShape.contour(windowRects: [left, right])

        XCTAssertEqual(contour.vertexCount, 8)
        // Void below left window is excluded
        XCTAssertFalse(contour.path.contains(CGPoint(x: 350, y: 180)))
        // Void above right window is excluded
        XCTAssertFalse(contour.path.contains(CGPoint(x: 1100, y: 880)))
        // Top tab sits centered on the higher left window's top edge
        XCTAssertEqual(contour.topTabAnchor.topY, 960 + LinkedWindowSplitShellMetrics.inset, accuracy: 2.5)
        XCTAssertEqual(contour.topTabAnchor.midX, left.midX, accuracy: 3.0)
    }

    func testContourComputationIsFastEnoughFor60HzDragTracking() {
        let left = CGRect(x: 100, y: 120, width: 720, height: 860)
        let right = CGRect(x: 832, y: 420, width: 720, height: 560)
        let start = CFAbsoluteTimeGetCurrent()
        for i in 0..<100 {
            let shiftedRight = right.offsetBy(dx: 0, dy: CGFloat(i % 10))
            _ = LinkedWindowSplitShellShape.contour(windowRects: [left, shiftedRight])
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        // 100 contour calculations must take well under 100ms (< 1ms per frame)
        XCTAssertLessThan(elapsedMs, 100.0, "100 contours took \(elapsedMs)ms")
    }

    func testHorizontalPresetWidensContainerFromNarrowVerticalStack() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let stacked: [CGWindowID: CGRect] = [
            1: CGRect(x: 480, y: 514, width: 800, height: 380),
            2: CGRect(x: 480, y: 122, width: 800, height: 380),
        ]
        let cols = LinkedWindowSplitLayoutPreset.columns2.targetFrames(
            for: [1, 2],
            currentFrames: stacked,
            workArea: workArea,
            gap: 12
        )
        let f1 = try! XCTUnwrap(cols[1])
        let f2 = try! XCTUnwrap(cols[2])
        XCTAssertGreaterThanOrEqual(f1.width, 790)
        XCTAssertGreaterThanOrEqual(f2.width, 790)
        XCTAssertEqual(f2.minX - f1.maxX, 12, accuracy: 2.0)
        XCTAssertFalse(f1.intersects(f2))
        XCTAssertGreaterThanOrEqual(f1.minX, workArea.minX)
        XCTAssertLessThanOrEqual(f2.maxX, workArea.maxX)
    }

    // MARK: - v4 Tab Alignment, Preset Margins, & Top-Tab Group Drag Tests

    @MainActor
    func testCollapsedTabPillIsCenteredInsideGlassEarAndRetractsInLockstepNearMenuBar() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)

        // 1. Comfortable breathing room below menu bar: full ear (12pt) + pill dead-centered in ear.
        let comfortable = [
            CGRect(x: 100, y: 120, width: 720, height: 860),
            CGRect(x: 832, y: 120, width: 720, height: 860),
        ]
        let contourNormal = LinkedWindowSplitShellShape.contour(
            windowRects: comfortable,
            inOrigin: .zero,
            maxTopY: workArea.maxY - 1
        )
        XCTAssertTrue(contourNormal.topTabAnchor.isVisible)
        XCTAssertEqual(contourNormal.topTabAnchor.earHeight, LinkedWindowSplitShellMetrics.tabHeight, accuracy: 0.5)
        let panelFrame = LinkedWindowSplitTabPanel.anchorFrame(
            for: contourNormal.topTabAnchor,
            workArea: workArea,
            contentSize: CGSize(width: 66, height: 14),
            expanded: false
        )
        // Panel midY MUST match earCenterY exactly (zero downward drift into window content).
        XCTAssertEqual(panelFrame.midY, contourNormal.topTabAnchor.earCenterY, accuracy: 1.0)
        XCTAssertEqual(panelFrame.midX, contourNormal.topTabAnchor.midX, accuracy: 1.0)
        XCTAssertLessThanOrEqual(contourNormal.topTabAnchor.earTopY, workArea.maxY)

        // 2. Window pushed flush against menu bar: ear + tab retract together in lockstep.
        let flushTop = [
            CGRect(x: 100, y: 120, width: 720, height: 964), // maxY == 1084 == workArea.maxY
            CGRect(x: 832, y: 120, width: 720, height: 964),
        ]
        let contourFlush = LinkedWindowSplitShellShape.contour(
            windowRects: flushTop,
            inOrigin: .zero,
            maxTopY: workArea.maxY - 1
        )
        XCTAssertFalse(contourFlush.topTabAnchor.isVisible)
        XCTAssertEqual(contourFlush.topTabAnchor.earHeight, 0, accuracy: 0.01)
    }

    func testVerticalAndHorizontalPresetsReserveLiquidGlassOuterRimAndTopEarMargins() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        // Start from full edge-to-edge windows (worst case from user screenshot).
        let fullScreenPair: [CGWindowID: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 860, height: 1084),
            2: CGRect(x: 868, y: 0, width: 860, height: 1084),
        ]

        // Vertical (上下) preset
        let rows = LinkedWindowSplitLayoutPreset.rows2.targetFrames(
            for: [1, 2],
            currentFrames: fullScreenPair,
            workArea: workArea,
            gap: LinkedWindowSplitShellMetrics.defaultPresetGap
        )
        let top = try! XCTUnwrap(rows[1])
        let bot = try! XCTUnwrap(rows[2])
        XCTAssertGreaterThanOrEqual(top.minX, workArea.minX + LinkedWindowSplitShellMetrics.inset)
        XCTAssertLessThanOrEqual(top.maxX, workArea.maxX - LinkedWindowSplitShellMetrics.inset)
        XCTAssertGreaterThanOrEqual(bot.minY, workArea.minY + LinkedWindowSplitShellMetrics.inset)
        // Top margin leaves full room for outer glass rim + 12pt ear below menu bar.
        XCTAssertLessThanOrEqual(
            top.maxY,
            workArea.maxY - LinkedWindowSplitShellMetrics.inset - LinkedWindowSplitShellMetrics.tabHeight
        )
        XCTAssertEqual(top.minY - bot.maxY, 12, accuracy: 1.0)
        let vertContour = LinkedWindowSplitShellShape.contour(
            windowRects: [top, bot],
            inOrigin: .zero,
            maxTopY: workArea.maxY - 1
        )
        XCTAssertTrue(vertContour.topTabAnchor.isVisible)
        XCTAssertEqual(vertContour.topTabAnchor.earHeight, LinkedWindowSplitShellMetrics.tabHeight, accuracy: 0.5)

        // Horizontal (左右) preset
        let cols = LinkedWindowSplitLayoutPreset.columns2.targetFrames(
            for: [1, 2],
            currentFrames: fullScreenPair,
            workArea: workArea,
            gap: LinkedWindowSplitShellMetrics.defaultPresetGap
        )
        let left = try! XCTUnwrap(cols[1])
        let right = try! XCTUnwrap(cols[2])
        XCTAssertGreaterThanOrEqual(left.minX, workArea.minX + LinkedWindowSplitShellMetrics.inset)
        XCTAssertLessThanOrEqual(right.maxX, workArea.maxX - LinkedWindowSplitShellMetrics.inset)
        XCTAssertGreaterThanOrEqual(left.minY, workArea.minY + LinkedWindowSplitShellMetrics.inset)
        XCTAssertLessThanOrEqual(
            left.maxY,
            workArea.maxY - LinkedWindowSplitShellMetrics.inset - LinkedWindowSplitShellMetrics.tabHeight
        )
        XCTAssertEqual(right.minX - left.maxX, 12, accuracy: 1.0)
    }

    func testTopTabClickVsDragThresholdAndClampedGroupTranslation() {
        let start = CGPoint(x: 500, y: 900)
        XCTAssertFalse(LinkedWindowSplitTabDragMath.isDrag(start: start, current: CGPoint(x: 502, y: 901)))
        XCTAssertTrue(LinkedWindowSplitTabDragMath.isDrag(start: start, current: CGPoint(x: 504, y: 900)))
        XCTAssertTrue(LinkedWindowSplitTabDragMath.isDrag(start: start, current: CGPoint(x: 500, y: 896)))

        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let group: [CGWindowID: CGRect] = [
            1: CGRect(x: 200, y: 200, width: 600, height: 700),
            2: CGRect(x: 812, y: 200, width: 600, height: 700),
        ]
        // Dragging way above the menu bar must clamp so the top glass ear stays below workArea.maxY.
        let clampedUp = LinkedWindowSplitTabDragMath.clampedTranslation(
            rawDelta: CGPoint(x: 40, y: 500),
            groupFrames: group,
            workArea: workArea
        )
        let movedUp = LinkedWindowSplitTabDragMath.translatedFrames(group, by: clampedUp)
        let maxTop = movedUp.values.map(\.maxY).max() ?? 0
        XCTAssertLessThanOrEqual(
            maxTop + LinkedWindowSplitShellMetrics.inset + LinkedWindowSplitShellMetrics.tabHeight,
            workArea.maxY
        )
        // Sizes must never change during group translation.
        XCTAssertEqual(movedUp[1]?.size, group[1]?.size)
        XCTAssertEqual(movedUp[2]?.size, group[2]?.size)
        XCTAssertEqual((movedUp[2]!.minX - movedUp[1]!.maxX), 12, accuracy: 0.01)
    }

    func testGroupDragTranslationSnapsFractionalDeltasToExactIntegers() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let group: [CGWindowID: CGRect] = [
            1: CGRect(x: 200, y: 200, width: 600, height: 700),
            2: CGRect(x: 812, y: 200, width: 600, height: 700),
        ]
        // Fractional pointer delta must snap to exact integer points so visual shell and AX writes agree 100%.
        let clamped = LinkedWindowSplitTabDragMath.clampedTranslation(
            rawDelta: CGPoint(x: 37.6, y: -24.4),
            groupFrames: group,
            workArea: workArea
        )
        XCTAssertEqual(clamped.x, 38)
        XCTAssertEqual(clamped.y, -24)

        // Fallback with empty workArea also snaps to exact integers.
        let fallback = LinkedWindowSplitTabDragMath.clampedTranslation(
            rawDelta: CGPoint(x: -11.7, y: 8.3),
            groupFrames: group,
            workArea: .zero
        )
        XCTAssertEqual(fallback.x, -12)
        XCTAssertEqual(fallback.y, 8)

        // translatedFrames snaps non-integer deltas directly and round-trips with zero drift.
        let moved = LinkedWindowSplitTabDragMath.translatedFrames(group, by: CGPoint(x: 15.6, y: -9.4))
        XCTAssertEqual(moved[1]?.origin, CGPoint(x: 216, y: 191))
        XCTAssertEqual(moved[2]?.origin, CGPoint(x: 828, y: 191))
        let roundTripped = LinkedWindowSplitTabDragMath.translatedFrames(moved, by: CGPoint(x: -15.6, y: 9.4))
        XCTAssertEqual(roundTripped[1], group[1])
        XCTAssertEqual(roundTripped[2], group[2])
    }

    func testExposedTopRimRectsCoverOnlyExposedGlassRimAndPreserveResizeClearance() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)

        // 1. Side-by-side split: merges into one continuous top rim strip with 2pt clearance above windows.
        let sideBySide = [
            CGRect(x: 200, y: 200, width: 600, height: 700),
            CGRect(x: 812, y: 200, width: 600, height: 700),
        ]
        let sideStrips = LinkedWindowSplitTabDragMath.exposedTopRimRects(for: sideBySide, workArea: workArea)
        XCTAssertEqual(sideStrips.count, 1)
        XCTAssertEqual(sideStrips[0].minX, 200, accuracy: 0.5)
        XCTAssertEqual(sideStrips[0].maxX, 1412, accuracy: 0.5)
        XCTAssertEqual(sideStrips[0].minY, 902, accuracy: 0.5)
        XCTAssertEqual(sideStrips[0].maxY, 908, accuracy: 0.5)

        // 2. Top-bottom split: bottom window's top edge is occluded by top window -> only top window gets a rim strip.
        let topBottom = [
            CGRect(x: 300, y: 550, width: 900, height: 350),
            CGRect(x: 300, y: 188, width: 900, height: 350),
        ]
        let tbStrips = LinkedWindowSplitTabDragMath.exposedTopRimRects(for: topBottom, workArea: workArea)
        XCTAssertEqual(tbStrips.count, 1)
        XCTAssertEqual(tbStrips[0].minY, 902, accuracy: 0.5)
        XCTAssertEqual(tbStrips[0].maxY, 908, accuracy: 0.5)

        // 3. Uneven L-shaped split: both exposed top rims get separate tight strips.
        let uneven = [
            CGRect(x: 200, y: 200, width: 600, height: 700),
            CGRect(x: 812, y: 200, width: 600, height: 500),
        ]
        let unevenStrips = LinkedWindowSplitTabDragMath.exposedTopRimRects(for: uneven, workArea: workArea)
        XCTAssertEqual(unevenStrips.count, 2)
        XCTAssertEqual(unevenStrips[0].minY, 902, accuracy: 0.5)
        XCTAssertEqual(unevenStrips[1].minY, 702, accuracy: 0.5)

        // 4. Window flush against menu bar (< 3pt clearance): returns empty so nothing protrudes into menu bar.
        let flush = [CGRect(x: 200, y: 100, width: 900, height: 984)]
        XCTAssertTrue(LinkedWindowSplitTabDragMath.exposedTopRimRects(for: flush, workArea: workArea).isEmpty)
    }

    @MainActor
    func testCollapsedTopTabFitsCleanlyInsideGlassEarWithoutOvershoot() {
        XCTAssertLessThanOrEqual(
            LinkedWindowSplitTabPanel.collapsedSize.height,
            LinkedWindowSplitShellMetrics.tabHeight
        )
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let anchor = LinkedWindowSplitShellShape.TopTabAnchor(midX: 800, topY: 900, earHeight: 12, spanWidth: 1200)
        let frame = LinkedWindowSplitTabPanel.anchorFrame(
            for: anchor,
            workArea: workArea,
            contentSize: LinkedWindowSplitTabPanel.collapsedSize,
            expanded: false
        )
        let contentMinY = frame.minY + 14
        let contentMaxY = frame.maxY - 14
        XCTAssertGreaterThanOrEqual(contentMinY, anchor.topY)
        XCTAssertLessThanOrEqual(contentMaxY, anchor.earTopY)
    }

    // MARK: - Magnetic Drag-to-Split & Drop-Into-Group Tests

    func testDragSnapClassificationDistinguishesMoveFromResizeAndClick() {
        let initial = CGRect(x: 100, y: 200, width: 500, height: 600)
        // Small click jitter < 4pt -> idle
        XCTAssertEqual(
            LinkedWindowDragSnapEngine.classifyDrag(
                startPointer: CGPoint(x: 200, y: 780),
                currentPointer: CGPoint(x: 202, y: 781),
                initialWindowFrame: initial,
                currentWindowFrame: initial.offsetBy(dx: 2, dy: 1)
            ),
            .idle
        )
        // Genuine move (origin shifts, size unchanged) -> moving
        XCTAssertEqual(
            LinkedWindowDragSnapEngine.classifyDrag(
                startPointer: CGPoint(x: 200, y: 780),
                currentPointer: CGPoint(x: 260, y: 780),
                initialWindowFrame: initial,
                currentWindowFrame: initial.offsetBy(dx: 60, dy: 0)
            ),
            .moving
        )
        // Edge resize (width changed by > 2pt) -> resizing (rejected)
        XCTAssertEqual(
            LinkedWindowDragSnapEngine.classifyDrag(
                startPointer: CGPoint(x: 600, y: 500),
                currentPointer: CGPoint(x: 640, y: 500),
                initialWindowFrame: initial,
                currentWindowFrame: CGRect(x: 100, y: 200, width: 540, height: 600)
            ),
            .resizing
        )
    }

    func testDragSnapProximityEnterExitHysteresisAndFloatingUnionClamping() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let target = LinkedWindowDragSnapEngine.CandidateWindow(
            id: 10,
            frame: CGRect(x: 700, y: 220, width: 520, height: 600),
            zOrder: 1
        )

        // 1. Enter horizontally (16pt gap, 100% overlap, 0% intersection) -> left of target
        let nearLeft = CGRect(x: 164, y: 220, width: 520, height: 600)
        let plan = LinkedWindowDragSnapEngine.evaluateProximity(
            draggedID: 20,
            draggedFrame: nearLeft,
            candidates: [target],
            workArea: workArea
        )
        XCTAssertNotNil(plan)
        XCTAssertEqual(plan?.zone, .proximity(targetID: 10, direction: .left))
        XCTAssertEqual(plan?.actionKind, .joinHorizontal)
        XCTAssertEqual(plan?.resultingPreset, .columns2)

        // Floating union container must stay floating (NOT forcibly stretched to full workArea) with 12pt gap!
        let fLeft = try! XCTUnwrap(plan?.targetFrames[20])
        let fRight = try! XCTUnwrap(plan?.targetFrames[10])
        XCTAssertLessThan(fLeft.minX, fRight.minX)
        XCTAssertEqual(fRight.minX - fLeft.maxX, 12, accuracy: 1.0)
        XCTAssertLessThan(fRight.maxX - fLeft.minX, workArea.width - 200, "Must stay floating, not full-screen")
        let canvas = LinkedWindowSplitShellMetrics.presetCanvas(in: workArea)
        XCTAssertTrue(canvas.contains(fLeft))
        XCTAssertTrue(canvas.contains(fRight))

        // 2. Reject when overlap < 50%
        let lowOverlap = CGRect(x: 164, y: 650, width: 520, height: 600) // overlap = 820 - 650 = 170 (< 300)
        XCTAssertNil(
            LinkedWindowDragSnapEngine.evaluateProximity(
                draggedID: 20,
                draggedFrame: lowOverlap,
                candidates: [target],
                workArea: workArea
            )
        )

        // 3. Reject when area intersection >= 15% (dragging straight over the middle of target)
        let overlappingMiddle = CGRect(x: 560, y: 220, width: 520, height: 600)
        XCTAssertNil(
            LinkedWindowDragSnapEngine.evaluateProximity(
                draggedID: 20,
                draggedFrame: overlappingMiddle,
                candidates: [target],
                workArea: workArea
            )
        )

        // 4. Hysteresis exit: at gap = 34pt (> 24pt enter, <= 40pt exit), stays armed if previously armed, but won't enter fresh!
        let hysteresisFrame = CGRect(x: 146, y: 220, width: 520, height: 600) // gap = 700 - 666 = 34
        XCTAssertNil(
            LinkedWindowDragSnapEngine.evaluateProximity(
                draggedID: 20,
                draggedFrame: hysteresisFrame,
                candidates: [target],
                workArea: workArea,
                currentlyArmedZone: nil
            )
        )
        let retained = LinkedWindowDragSnapEngine.evaluateProximity(
            draggedID: 20,
            draggedFrame: hysteresisFrame,
            candidates: [target],
            workArea: workArea,
            currentlyArmedZone: .proximity(targetID: 10, direction: .left)
        )
        XCTAssertEqual(retained?.zone, .proximity(targetID: 10, direction: .left))

        // 5. Beyond 40pt exit gap -> disarms cleanly
        let farFrame = CGRect(x: 130, y: 220, width: 520, height: 600) // gap = 50
        XCTAssertNil(
            LinkedWindowDragSnapEngine.evaluateProximity(
                draggedID: 20,
                draggedFrame: farFrame,
                candidates: [target],
                workArea: workArea,
                currentlyArmedZone: .proximity(targetID: 10, direction: .left)
            )
        )

        // 6. Top / bottom ordering (AppKit Y increases upward)
        let aboveTarget = CGRect(x: 700, y: 832, width: 520, height: 220) // gap = 832 - 820 = 12
        let topPlan = LinkedWindowDragSnapEngine.evaluateProximity(
            draggedID: 20,
            draggedFrame: aboveTarget,
            candidates: [target],
            workArea: workArea
        )
        XCTAssertEqual(topPlan?.zone, .proximity(targetID: 10, direction: .top))
        XCTAssertEqual(topPlan?.actionKind, .joinVertical)
        XCTAssertEqual(topPlan?.resultingPreset, .rows2)
        XCTAssertGreaterThan(topPlan!.targetFrames[20]!.minY, topPlan!.targetFrames[10]!.maxY)
    }

    func testDragSnapSpeedRejectionAndDwellArming() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let target = LinkedWindowDragSnapEngine.CandidateWindow(
            id: 10,
            frame: CGRect(x: 700, y: 220, width: 500, height: 600),
            zOrder: 1
        )
        let initial = CGRect(x: 50, y: 220, width: 500, height: 600)
        var session = LinkedWindowDragSnapEngine.Session(
            draggedID: 20,
            startPointer: CGPoint(x: 150, y: 800),
            initialWindowFrame: initial,
            startTimestamp: 10.0
        )

        // Fast pass-through (> 600pt/s): moves 140pt in 0.05s = 2800pt/s -> must NOT arm or pend!
        let nearFrame = CGRect(x: 190, y: 220, width: 500, height: 600) // gap = 10pt
        let fastResult = session.update(
            pointer: CGPoint(x: 290, y: 800),
            draggedFrame: nearFrame,
            timestamp: 10.05,
            candidates: [target],
            existingGroups: [],
            workArea: workArea
        )
        XCTAssertEqual(fastResult, .inactive)
        XCTAssertNil(session.armedPlan)

        // Slow down and dwell for 0.18s -> enters pending, then arms!
        _ = session.update(
            pointer: CGPoint(x: 291, y: 800),
            draggedFrame: nearFrame,
            timestamp: 10.22,
            candidates: [target],
            existingGroups: [],
            workArea: workArea
        )
        XCTAssertNil(session.armedPlan, "Must still dwell before arming")

        let armedResult = session.update(
            pointer: CGPoint(x: 291, y: 800),
            draggedFrame: nearFrame,
            timestamp: 10.42,
            candidates: [target],
            existingGroups: [],
            workArea: workArea
        )
        if case let .armed(plan) = armedResult {
            XCTAssertEqual(plan.zone, .proximity(targetID: 10, direction: .left))
        } else {
            XCTFail("Expected .armed after dwell, got \(armedResult)")
        }
    }

    func testDragSnapDropIntoExistingGroupThreeLevelPrioritiesAndFullGroupSwap() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let twoColGroup = LinkedWindowDragSnapEngine.ExistingGroup(
            key: "g2",
            display: 1,
            workArea: workArea,
            windowIDs: [1, 2],
            frames: [
                1: CGRect(x: 100, y: 140, width: 700, height: 800),
                2: CGRect(x: 812, y: 140, width: 700, height: 800),
            ],
            pids: [1: 100, 2: 100],
            gap: 12
        )
        let initialDragged = CGRect(x: 20, y: 20, width: 450, height: 500)

        // Priority 1: Outer 24pt edge band (right edge at x = 1512) -> .columns3 with dragged on right
        let outerRight = LinkedWindowDragSnapEngine.evaluateExistingGroups(
            draggedID: 3,
            initialDraggedFrame: initialDragged,
            pointer: CGPoint(x: 1516, y: 540),
            existingGroups: [twoColGroup]
        )
        XCTAssertEqual(outerRight?.zone, .groupOuterEdge(groupKey: "g2", direction: .right))
        XCTAssertEqual(outerRight?.resultingPreset, .columns3)
        XCTAssertEqual(outerRight?.targetFrames.count, 3)
        XCTAssertGreaterThan(outerRight!.targetFrames[3]!.minX, outerRight!.targetFrames[2]!.maxX)

        // Priority 1: Outer top edge band -> .bento3 with dragged on top
        let outerTop = LinkedWindowDragSnapEngine.evaluateExistingGroups(
            draggedID: 3,
            initialDraggedFrame: initialDragged,
            pointer: CGPoint(x: 800, y: 942),
            existingGroups: [twoColGroup]
        )
        XCTAssertEqual(outerTop?.zone, .groupOuterEdge(groupKey: "g2", direction: .top))
        XCTAssertEqual(outerTop?.resultingPreset, .bento3)
        XCTAssertGreaterThan(outerTop!.targetFrames[3]!.minY, outerTop!.targetFrames[1]!.maxY)

        // Priority 2: 12pt seam insertion band between tile 1 (maxX=800) and tile 2 (minX=812), center x=806
        let seamInsert = LinkedWindowDragSnapEngine.evaluateExistingGroups(
            draggedID: 3,
            initialDraggedFrame: initialDragged,
            pointer: CGPoint(x: 806, y: 540),
            existingGroups: [twoColGroup]
        )
        XCTAssertEqual(seamInsert?.zone, .groupSeam(groupKey: "g2", axis: .horizontal, beforeID: 1, afterID: 2))
        XCTAssertEqual(seamInsert?.resultingPreset, .columns3)
        XCTAssertGreaterThan(seamInsert!.targetFrames[3]!.minX, seamInsert!.targetFrames[1]!.maxX)
        XCTAssertLessThan(seamInsert!.targetFrames[3]!.maxX, seamInsert!.targetFrames[2]!.minX)

        // Priority 3a: Tile interior center 40% x 40% -> Swap!
        let centerSwap = LinkedWindowDragSnapEngine.evaluateExistingGroups(
            draggedID: 3,
            initialDraggedFrame: initialDragged,
            pointer: CGPoint(x: 1162, y: 540), // exact center of tile 2
            existingGroups: [twoColGroup]
        )
        XCTAssertEqual(centerSwap?.zone, .groupTileSwap(groupKey: "g2", targetID: 2))
        XCTAssertEqual(centerSwap?.actionKind, .swapInGroup)
        XCTAssertEqual(centerSwap?.targetFrames[3], twoColGroup.frames[2])

        // Priority 3b: Tile interior bottom sector -> splits tile 2 vertically into .mainAndStack3 while preserving tile 1
        let tileSplitBottom = LinkedWindowDragSnapEngine.evaluateExistingGroups(
            draggedID: 3,
            initialDraggedFrame: initialDragged,
            pointer: CGPoint(x: 1162, y: 220), // lower sector of tile 2
            existingGroups: [twoColGroup]
        )
        XCTAssertEqual(tileSplitBottom?.zone, .groupTileSplit(groupKey: "g2", targetID: 2, direction: .bottom))
        XCTAssertEqual(tileSplitBottom?.targetFrames[1], twoColGroup.frames[1])
        XCTAssertLessThan(tileSplitBottom!.targetFrames[3]!.maxY, tileSplitBottom!.targetFrames[2]!.minY)

        // Full 4-window group: outer edge & tile-split rejected, but center 40% Swap STILL works!
        let fullGroup = LinkedWindowDragSnapEngine.ExistingGroup(
            key: "g4",
            display: 1,
            workArea: workArea,
            windowIDs: [1, 2, 3, 4],
            frames: [
                1: CGRect(x: 100, y: 546, width: 700, height: 394),
                2: CGRect(x: 812, y: 546, width: 700, height: 394),
                3: CGRect(x: 100, y: 140, width: 700, height: 394),
                4: CGRect(x: 812, y: 140, width: 700, height: 394),
            ],
            pids: [1: 100, 2: 100, 3: 100, 4: 100],
            gap: 12
        )
        // Outer edge rejected on 4-window group
        XCTAssertNil(
            LinkedWindowDragSnapEngine.evaluateExistingGroups(
                draggedID: 5,
                initialDraggedFrame: initialDragged,
                pointer: CGPoint(x: 1516, y: 740),
                existingGroups: [fullGroup]
            )
        )
        // Tile outer sector rejected on 4-window group
        XCTAssertNil(
            LinkedWindowDragSnapEngine.evaluateExistingGroups(
                draggedID: 5,
                initialDraggedFrame: initialDragged,
                pointer: CGPoint(x: 1162, y: 570), // bottom edge of tile 2
                existingGroups: [fullGroup]
            )
        )
        // Center 40% Swap STILL works on 4-window group!
        let fullSwap = LinkedWindowDragSnapEngine.evaluateExistingGroups(
            draggedID: 5,
            initialDraggedFrame: initialDragged,
            pointer: CGPoint(x: 1162, y: 743), // center of tile 2
            existingGroups: [fullGroup]
        )
        XCTAssertEqual(fullSwap?.zone, .groupTileSwap(groupKey: "g4", targetID: 2))
        XCTAssertEqual(fullSwap?.actionKind, .swapInGroup)
        XCTAssertEqual(fullSwap?.targetFrames[5], fullGroup.frames[2])
    }

    func testDragSnapZoneStickinessPreventsDiagonalJitter() {
        let workArea = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        let group = LinkedWindowDragSnapEngine.ExistingGroup(
            key: "g2",
            display: 1,
            workArea: workArea,
            windowIDs: [1, 2],
            frames: [
                1: CGRect(x: 100, y: 140, width: 600, height: 600),
                2: CGRect(x: 712, y: 140, width: 600, height: 600),
            ],
            pids: [1: 100, 2: 100],
            gap: 12
        )
        // Tile 2 center is (1012, 440), half-width=300, half-height=300.
        // At (1012 + 200, 440 + 202), ny is barely > nx by 2pt (< 4pt margin), so if already armed on .right,
        // stickiness keeps .right without jittering to .top!
        let sticky = LinkedWindowDragSnapEngine.evaluateExistingGroups(
            draggedID: 3,
            initialDraggedFrame: CGRect(x: 20, y: 20, width: 400, height: 400),
            pointer: CGPoint(x: 1212, y: 642),
            existingGroups: [group],
            currentlyArmedZone: .groupTileSplit(groupKey: "g2", targetID: 2, direction: .right)
        )
        XCTAssertEqual(sticky?.zone, .groupTileSplit(groupKey: "g2", targetID: 2, direction: .right))
    }
}
