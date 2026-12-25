import XCTest
import CoreGraphics
@testable import FinderX

final class ShelfInteractionTests: XCTestCase {
    func testModestShakeTriggersOnceAcrossSamplingRates() {
        for hz in [60, 120, 240] {
            var detector = ShelfShakeRecognizer()
            var count = 0
            for i in 0..<hz {
                let t = Double(i) / Double(hz)
                if detector.sample(CGPoint(x: 18 * sin(t * 2 * .pi * 4), y: 0), at: t) { count += 1 }
            }
            XCTAssertEqual(count, 1, "sample rate \(hz)")
        }
    }

    func testMonotonicMotionAndNoiseDoNotTrigger() {
        var detector = ShelfShakeRecognizer()
        for i in 0..<240 {
            XCTAssertFalse(detector.sample(CGPoint(x: Double(i) / 2 + 2 * sin(Double(i)), y: 0), at: Double(i) / 240))
        }
        detector.reset()
        for i in 0..<120 {
            let d = 18 * sin(Double(i) / 120 * 2 * .pi * 4)
            XCTAssertFalse(detector.sample(CGPoint(x: d, y: 2 * d), at: Double(i) / 120))
        }
    }

    func testCircularAndEllipticalShakesTriggerOnceAcrossSamplingRates() {
        for hz in [60, 120, 240] {
            for sign in [-1.0, 1.0] {
                for (rx, ry, hzOfGesture) in [(18.0, 18.0, 4.0), (30, 22, 3), (45, 45, 2), (100, 80, 1.5)] {
                    var detector = ShelfShakeRecognizer()
                    var activations: [TimeInterval] = []
                    for i in 0..<(hz * 2) {
                        let t = Double(i) / Double(hz)
                        let theta = 2 * Double.pi * hzOfGesture * t * sign
                        let point = CGPoint(x: rx * sin(theta) + 8 * t, y: ry * cos(theta))
                        if detector.sample(point, at: t) { activations.append(t) }
                        // A native source and a local monitor may deliver the same point.
                        XCTAssertFalse(detector.sample(point, at: t))
                    }
                    XCTAssertEqual(activations.count, 1, "\(hz)Hz / \(rx)x\(ry) / \(sign)")
                    XCTAssertLessThan(activations.first ?? 10, 0.95)
                }
            }
        }
    }

    func testCircularGestureRejectsNormalArcTinyMotionAndSlowLoop() {
        for hz in [60, 120, 240] {
            for kind in 0..<4 {
                var detector = ShelfShakeRecognizer()
                for i in 0..<(hz * 2) {
                    let t = Double(i) / Double(hz)
                    let point: CGPoint
                    switch kind {
                    case 0: // Ordinary broad curved drag, less than a half-turn.
                        let angle = t * .pi / 3
                        point = CGPoint(x: 90 * cos(angle), y: 90 * sin(angle))
                    case 1: // Small cursor noise.
                        point = CGPoint(x: 5 * sin(t * 2 * .pi * 4), y: 5 * cos(t * 2 * .pi * 4))
                    case 2: // A leisurely loop, not shaking.
                        point = CGPoint(x: 35 * sin(t * 2 * .pi * 0.55), y: 35 * cos(t * 2 * .pi * 0.55))
                    default: // Diagonal backtracking has no enclosed area.
                        let axis = 26 * sin(t * 2 * .pi * 4)
                        point = CGPoint(x: axis, y: axis * 2)
                    }
                    XCTAssertFalse(detector.sample(point, at: t), "\(kind) at \(hz)Hz")
                }
            }
        }
    }

    func testCircularTraceResetsOnPauseAndNewDrag() {
        var detector = ShelfShakeRecognizer()
        for i in 0..<16 {
            let t = Double(i) / 120
            XCTAssertFalse(detector.sample(CGPoint(x: 30 * sin(t * 2 * .pi * 3), y: 30 * cos(t * 2 * .pi * 3)), at: t))
        }
        for i in 16..<33 {
            let t = Double(i) / 120
            XCTAssertFalse(detector.sample(CGPoint(x: 30 * sin(t * 2 * .pi * 3), y: 30 * cos(t * 2 * .pi * 3)), at: t + 0.4))
        }
        for session in 0..<2 {
            detector.reset()
            var hits = 0
            for i in 0..<120 {
                let t = Double(i) / 120
                if detector.sample(CGPoint(x: 30 * sin(t * 2 * .pi * 3), y: 30 * cos(t * 2 * .pi * 3)), at: t) { hits += 1 }
            }
            XCTAssertEqual(hits, 1, "session \(session)")
        }
    }

    func testAdjacentDisplaysSuppressOnlySharedEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let left = CGRect(x: -800, y: 200, width: 800, height: 600)
        XCTAssertFalse(ShelfInteractionGeometry.exposedEdge(of: screen, at: CGPoint(x: 0, y: 400), left: true, otherScreens: [screen, left]))
        XCTAssertTrue(ShelfInteractionGeometry.exposedEdge(of: screen, at: CGPoint(x: 0, y: 100), left: true, otherScreens: [screen, left]))
        let target = ShelfInteractionGeometry.compactTarget(near: CGPoint(x: -5, y: 300), within: left)
        XCTAssertTrue(left.contains(target))
        XCTAssertFalse(target.contains(CGPoint(x: -5, y: 300)))
    }

    func testSelectionRestoresByIdentityNotRow() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        XCTAssertEqual(ShelfSelectionIdentity.restoredRows(selected: IndexSet([0, 2]), previous: [a,b,c], current: [d,c,a]), IndexSet([1,2]))
        XCTAssertEqual(ShelfSelectionIdentity.restoredRows(selected: IndexSet(integer: 1), previous: [a,b,c], current: [d,c,a]), IndexSet())
    }

    func testManagedCaptureNamesExcludeOrdinaryFiles() {
        XCTAssertTrue(ShelfCaptureOwnership.isManagedName("Screenshot_20261225_112233_123.png"))
        XCTAssertTrue(ShelfCaptureOwnership.isManagedName("Screenshot_20261225_112233_123_\(UUID().uuidString).png"))
        XCTAssertFalse(ShelfCaptureOwnership.isManagedName("Screenshot 2026-12-25.png"))
        XCTAssertFalse(ShelfCaptureOwnership.isManagedName("Screenshot_20261225_112233_123.pdf"))
    }
}
