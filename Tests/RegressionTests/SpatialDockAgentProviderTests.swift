import XCTest
@testable import FinderX

final class SpatialDockAgentProviderTests: XCTestCase {
    func testOnlyKnownBundleIDsCountAndDuplicateInstancesDoNotInflateCount() {
        XCTAssertEqual(SpatialDockAgentProvider.runningProducts(bundleIDs: [
            "com.openai.codex", "com.openai.codex", "com.anthropic.claudefordesktop",
            "com.todesktop.230313mzl4w4u92", "com.google.antigravity",
            "com.openai.chat", "com.openai.codex.helper", "com.apple.Terminal", "com.microsoft.VSCode", "Codex"
        ]), [.codex, .claude, .cursor, .antigravity])
    }

    func testUnknownAppsDoNotProduceAgentIndicator() {
        XCTAssertTrue(SpatialDockAgentProvider.runningProducts(bundleIDs: [
            "com.apple.Terminal", "com.google.Chrome", "", "com.openai.codex.helper"
        ]).isEmpty)
    }
}
