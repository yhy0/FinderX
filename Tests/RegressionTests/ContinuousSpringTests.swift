import AppKit
import QuartzCore
import XCTest
@testable import FinderX

final class ContinuousSpringTests: XCTestCase {
    func testSmallScaleDistancesRetainSignedVelocity() {
        XCTAssertEqual(SpringTrack.normalizedInitialVelocity(unitsPerSecond: 0.4, from: 1, to: 0.9), -4, accuracy: 0.001)
        XCTAssertEqual(SpringTrack.normalizedInitialVelocity(unitsPerSecond: 100, from: 0, to: 1), 28)
        XCTAssertEqual(SpringTrack.normalizedInitialVelocity(unitsPerSecond: 2, from: 1, to: 1), 0)
    }

    @MainActor
    func testTrackUsesRenderedClampedVelocityAndClearsPerAxis() throws {
        let layer = CALayer()
        let engine = ContinuousSpringEngine.shared
        defer { engine.clearTracks(for: layer) }
        let start = CACurrentMediaTime()
        engine.animateScalar(layer: layer, keyPath: "transform.scale.x", fallbackFrom: 1, to: 1.1,
                             preset: .snappy, animationKey: "scale", extraInitialVelocity: 100)
        let spring = try XCTUnwrap(layer.animation(forKey: "scale") as? CASpringAnimation)
        let state = try XCTUnwrap(engine.currentScalarState(for: layer, keyPath: "transform.scale.x", at: start))
        XCTAssertEqual(state.velocity, Double(spring.initialVelocity) * 0.1, accuracy: 0.001)
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 60, height: 30))
        view.wantsLayer = true
        let geometryLayer = try XCTUnwrap(view.layer)
        engine.animateScalar(layer: geometryLayer, keyPath: "position.x", fallbackFrom: 10, to: 30,
                             preset: .indicator, animationKey: "finderMotion.indicatorPos.x")
        FinderMotion.cancelIndicatorFrameAnimation(on: view)
        XCTAssertNil(geometryLayer.animation(forKey: "finderMotion.indicatorPos.x"))
        XCTAssertNil(engine.currentScalarState(for: geometryLayer, keyPath: "position.x"))
    }
}
