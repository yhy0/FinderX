import XCTest
@testable import FinderX

final class FileObjectMotionTests: XCTestCase {
    @MainActor
    func testMagnetHasBoundedSmoothContinuousStrength() {
        let strength = { (distance: CGFloat) in
            FileObjectMotion.magneticStrength(distance: distance, radius: 54, inner: 4)
        }
        XCTAssertEqual(strength(0), 1)
        XCTAssertEqual(strength(4), 1)
        XCTAssertEqual(strength(29), 0.5, accuracy: 0.001)
        XCTAssertEqual(strength(54), 0)
        XCTAssertEqual(strength(100), 0)
        XCTAssertGreaterThan(strength(8), strength(24))
        XCTAssertGreaterThan(strength(24), strength(45))
        XCTAssertLessThan(strength(4) - strength(5), 0.002)
        XCTAssertLessThan(strength(53), 0.002)
    }

    @MainActor
    func testDegenerateMagneticRangeIsSafe() {
        XCTAssertEqual(FileObjectMotion.magneticStrength(distance: 2, radius: 3, inner: 4), 1)
        XCTAssertEqual(FileObjectMotion.magneticStrength(distance: 5, radius: 3, inner: 4), 0)
    }
}
