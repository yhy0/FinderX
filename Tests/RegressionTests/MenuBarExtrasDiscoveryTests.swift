import XCTest
@testable import FinderX

final class MenuBarExtrasDiscoveryTests: XCTestCase {
    func testCandidatePolicySkipsAppleSelfEmptyAndTerminated() {
        XCTAssertFalse(MenuBarExtrasCandidatePolicy.isEligible(bundleID: nil, selfBundleID: "com.local.FinderX"))
        XCTAssertFalse(MenuBarExtrasCandidatePolicy.isEligible(bundleID: "", selfBundleID: "com.local.FinderX"))
        XCTAssertFalse(MenuBarExtrasCandidatePolicy.isEligible(bundleID: "com.apple.controlcenter", selfBundleID: "com.local.FinderX"))
        XCTAssertFalse(MenuBarExtrasCandidatePolicy.isEligible(bundleID: "com.apple.Safari", selfBundleID: "com.local.FinderX"))
        XCTAssertFalse(MenuBarExtrasCandidatePolicy.isEligible(bundleID: "com.local.FinderX", selfBundleID: "com.local.FinderX"))
        XCTAssertTrue(MenuBarExtrasCandidatePolicy.isEligible(bundleID: "com.example.Stats", selfBundleID: "com.local.FinderX"))
        XCTAssertTrue(MenuBarExtrasCandidatePolicy.isEligible(bundleID: "jp.co.example.Menu", selfBundleID: nil))

        let apps: [(bundleID: String?, pid: pid_t, isTerminated: Bool)] = [
            ("com.apple.Spotlight", 11, false),
            ("com.local.FinderX", 22, false),
            ("com.example.Alive", 33, false),
            ("com.example.Dead", 44, true),
            (nil, 55, false),
            ("", 66, false)
        ]
        let filtered = MenuBarExtrasCandidatePolicy.candidates(from: apps, selfBundleID: "com.local.FinderX")
        XCTAssertEqual(filtered.map { $0.bundleID }, ["com.example.Alive"])
        XCTAssertEqual(filtered.map { $0.pid }, [33])
    }

    func testActivationPolicyPrefersReadableMenuOtherwisePress() {
        XCTAssertEqual(MenuBarExtrasActivationPolicy.decide(readableNonSeparatorItemCount: 0), .pressIcon)
        XCTAssertEqual(MenuBarExtrasActivationPolicy.decide(readableNonSeparatorItemCount: 2), .presentMenu)

        let separatorsOnly = [
            MenuBarExtrasMenuLine(title: "", isEnabled: false, isChecked: false, isSeparator: true, children: [], pressPath: [])
        ]
        XCTAssertEqual(MenuBarExtrasActivationPolicy.decide(menuLines: separatorsOnly), .pressIcon)

        let readable = [
            MenuBarExtrasMenuLine(title: "", isEnabled: false, isChecked: false, isSeparator: true, children: [], pressPath: []),
            MenuBarExtrasMenuLine(title: "Preferences…", isEnabled: true, isChecked: false, isSeparator: false, children: [], pressPath: ["Preferences…"])
        ]
        XCTAssertEqual(MenuBarExtrasActivationPolicy.decide(menuLines: readable), .presentMenu)
    }

    func testDescriptorIdentityAndSubtitleFiltering() {
        let item = MenuBarExtraDescriptor(
            bundleID: "com.example.Stats",
            pid: 99,
            index: 1,
            title: "CPU",
            appName: "Stats"
        )
        XCTAssertEqual(item.id, "com.example.Stats#1")
        XCTAssertEqual(item.displaySubtitle, "CPU")

        let sameName = MenuBarExtraDescriptor(
            bundleID: "com.example.Stats",
            pid: 99,
            index: 0,
            title: "Stats",
            appName: "Stats"
        )
        XCTAssertNil(sameName.displaySubtitle)

        let longTitle = MenuBarExtraDescriptor(
            bundleID: "com.example.Stats",
            pid: 99,
            index: 2,
            title: String(repeating: "x", count: 41),
            appName: "Stats"
        )
        XCTAssertNil(longTitle.displaySubtitle)
    }
}
