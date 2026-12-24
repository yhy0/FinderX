import XCTest
@testable import FinderX

/// Pure command-palette and server-address checks. No clipboard, global hotkeys,
/// mount, DNS, defaults, credentials or application launches are performed.
final class AdditionalFunctionalCoverageTests: XCTestCase {
    func testCalculatorArithmeticAndRejectedInput() {
        XCTAssertEqual(InlineCalculator.evaluate("2+3*4")?.copyValue, "14")
        XCTAssertEqual(InlineCalculator.evaluate("(2+3)*4")?.copyValue, "20")
        XCTAssertEqual(InlineCalculator.evaluate("2^3^2")?.copyValue, "512")
        XCTAssertEqual(InlineCalculator.evaluate("sqrt(81)")?.copyValue, "9")
        XCTAssertNil(InlineCalculator.evaluate("1/0"))
        XCTAssertNil(InlineCalculator.evaluate("sqrt(-1)"))
        XCTAssertNil(InlineCalculator.evaluate("sample.txt"))
        XCTAssertNil(InlineCalculator.evaluate(String(repeating: "1", count: 129)))
    }

    func testCalculatorConversionsAndGenerators() throws {
        XCTAssertEqual(InlineCalculator.evaluate("0xFF")?.copyValue, "255")
        XCTAssertEqual(InlineCalculator.evaluate("255 to bin")?.copyValue, "0b11111111")
        XCTAssertEqual(InlineCalculator.evaluate("256GB in MB")?.copyValue, "262144")
        XCTAssertEqual(InlineCalculator.evaluate("32C in F")?.copyValue, "89.6")
        XCTAssertNil(InlineCalculator.evaluate("1 kg to km"))
        XCTAssertNotNil(InlineCalculator.evaluate("1700000000"))
        XCTAssertNotNil(InlineCalculator.evaluate("1700000000000"))
        XCTAssertNotNil(UUID(uuidString: try XCTUnwrap(InlineCalculator.evaluate("uuid")?.copyValue)))
        XCTAssertEqual(InlineCalculator.evaluate("password")?.copyValue.count, 16)
    }

    @MainActor func testServerAddressParsingWithoutMounting() throws {
        let bare = try NetworkServerService.validateAndNormalize(" example.invalid/share ").get()
        XCTAssertEqual(bare.scheme, "smb")
        XCTAssertEqual(bare.host, "example.invalid")
        XCTAssertEqual(bare.path, "/share")
        for scheme in ["smb", "afp", "nfs", "http", "https", "ftp"] {
            XCTAssertEqual(try NetworkServerService.validateAndNormalize("\(scheme)://example.invalid/share").get().scheme, scheme)
        }
        for bad in ["", "https://", "sftp://example.invalid", "file:///tmp/test"] {
            if case .success = NetworkServerService.validateAndNormalize(bad) { XCTFail("Unexpected valid server address: \(bad)") }
        }
    }
}
