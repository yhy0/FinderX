import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// Offscreen baseline for every zodiac and current visual material. This exercises
/// the actual renderer at the large desktop pet's capped Retina scale, not the
/// live panel scheduler, WindowServer or presented FPS. No system/user interaction.
final class ZodiacRendererBenchmarkTests: XCTestCase {
    @MainActor
    func testAllZodiacMaterialRasterCosts() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_PET_RASTER_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt-in all-zodiac offscreen raster benchmark")
        }
        let size = CGSize(width: 264, height: 264)
        let scale: CGFloat = 1.5
        let pixels = Int(size.width * scale)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                            bytesPerRow: pixels * 4, space: StorybookPetRenderer.colorSpace,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Warm the shared texture outside the timing loop; separately account for
        // initial allocation and entire fixture's physical footprint.
        let initial = try XCTUnwrap(MotionLabResourceSample.read())
        let grainReady = expectation(description: "Warm paper texture")
        DispatchQueue.global(qos: .utility).async {
            _ = XuanPaperTexture.sharedGrainImage
            grainReady.fulfill()
        }
        wait(for: [grainReady], timeout: 5)
        XCTAssertNotNil(XuanPaperTexture.sharedGrainImage)
        var peak = initial.footprintMiB
        let scenes: [(String, (Double) -> PixelPetState)] = [
            ("walking", { _ in .walking }),
            ("sleeping", { _ in .sleeping }),
            ("cleaning", { _ in .cleaningSkill }),
            ("entrance", { .stageEntrance(progress: $0) })
        ]
        for style in PetVisualStyle.storybookCases {
            for theme in PixelPetTheme.zodiacCases {
                for (name, state) in scenes {
                    var costs: [Double] = []
                    for frame in 0..<8 {
                        let fraction = Double(frame + 1) / 9.0
                        let start = CACurrentMediaTime()
                        let image: CGImage? = autoreleasepool {
                            ctx.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
                            ctx.saveGState()
                            defer { ctx.restoreGState() }
                            ctx.translateBy(x: 0, y: CGFloat(pixels))
                            ctx.scaleBy(x: scale, y: -scale)
                            StorybookPetRenderer.draw(in: ctx, rect: CGRect(origin: .zero, size: size),
                                                        theme: theme, style: style, state: state(fraction),
                                                        facingLeft: false, phase: fraction * .pi * 2,
                                                        dragonMotion: .init(), petMotion: .init(posture: .roaming, speed: 0.7),
                                                        applyUnifiedGrainPass: style == .inkStorybook)
                            return ctx.makeImage()
                        }
                        costs.append((CACurrentMediaTime() - start) * 1000)
                        XCTAssertEqual(image?.width, pixels)
                        XCTAssertEqual(image?.height, pixels)
                        if frame == 7 {
                            let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
                            XCTAssertTrue((0..<(pixels * pixels)).contains { bytes[$0 * 4 + 3] != 0 },
                                          "Empty renderer: \(theme.rawValue) \(style.rawValue) \(name)")
                        }
                    }
                    let sorted = costs.sorted()
                    let mean = costs.reduce(0, +) / Double(costs.count)
                    print(String(format: "ZODIAC_RASTER %@ %@ %@ mean=%.3fms max=%.3fms n=%d",
                                 theme.rawValue, style.rawValue, name, mean, sorted.last ?? 0, costs.count))
                }
                if let sample = MotionLabResourceSample.read() { peak = max(peak, sample.footprintMiB) }
            }
        }
        let final = try XCTUnwrap(MotionLabResourceSample.read())
        let resources = try XCTUnwrap(MotionLabResourceReport.calculate(start: initial, end: final, sampledPeak: peak))
        print(String(format: "ZODIAC_RASTER_RESOURCES CPU %.1f%% footprint %.1f->%.1f MiB peak %.1f MiB",
                     resources.cpuPercent, resources.initialFootprintMiB, resources.finalFootprintMiB, resources.peakFootprintMiB))
    }
}
