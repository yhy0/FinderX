import XCTest
@testable import FinderX

final class SpotlightSearchTests: XCTestCase {
    @MainActor
    func testSpotlightUsesAnUnwrappedPredicateForEitherFieldAlone() throws {
        let name = try XCTUnwrap(SpotlightSearchPanel.textPredicate(
            keyword: "sample", searchName: true, searchContents: false
        ))
        let contents = try XCTUnwrap(SpotlightSearchPanel.textPredicate(
            keyword: "sample", searchName: false, searchContents: true
        ))
        XCTAssertFalse(name is NSCompoundPredicate)
        XCTAssertTrue(name.predicateFormat.contains("kMDItemFSName"))
        XCTAssertFalse(contents is NSCompoundPredicate)
        XCTAssertTrue(contents.predicateFormat.contains("kMDItemTextContent"))

        let both = SpotlightSearchPanel.textPredicate(keyword: "sample", searchName: true, searchContents: true) as? NSCompoundPredicate
        XCTAssertEqual(both?.compoundPredicateType, .or)
        XCTAssertEqual(both?.subpredicates.count, 2)
        XCTAssertNil(SpotlightSearchPanel.textPredicate(keyword: "sample", searchName: false, searchContents: false))
    }
}
