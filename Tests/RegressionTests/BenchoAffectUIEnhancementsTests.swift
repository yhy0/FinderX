import AppKit
import XCTest
@testable import FinderX

@MainActor
final class BenchoAffectUIEnhancementsTests: XCTestCase {

    // MARK: - 1. Rolling Counter

    func testRollingNumberLabelExtractsCountdownSecondsAndUpdatesValue() {
        XCTAssertEqual(RollingNumberLabel.extractTimeSeconds(from: "09:42"), 582)
        XCTAssertEqual(RollingNumberLabel.extractTimeSeconds(from: "1:02:05"), 3725)
        XCTAssertNil(RollingNumberLabel.extractTimeSeconds(from: "42.5 GB"))

        let label = RollingNumberLabel(initialText: "05:00")
        label.setText("04:59", animated: false, direction: .auto)
        XCTAssertEqual(label.stringValue, "04:59")

        let card = SpaceMetricStatCardView(title: "已扫描", initialValue: "0 MB")
        card.update(value: "1.24 GB", subtitle: "120 项", accentColor: .systemBlue)
        XCTAssertEqual(card.fittingSize.height > 0, true)
    }

    // MARK: - 2. Dynamic Island Toast Stack

    func testDynamicIslandToastStackStacksUpToThreeAndPromotesOnExpiry() {
        let hud = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { hud.dismissMotionFixture() }

        hud.presentStatusToastFixture(title: "已软链 Skill A", detail: "Claude", duration: 6.0)
        XCTAssertEqual(hud.motionFixtureToastStackCount, 1)
        XCTAssertEqual(hud.motionFixtureVisibleBackCardCount, 0)
        XCTAssertTrue(hud.motionFixtureForegroundSeparate)

        hud.presentStatusToastFixture(title: "已软链 Skill B", detail: "Codex", duration: 6.0)
        XCTAssertEqual(hud.motionFixtureToastStackCount, 2)
        XCTAssertEqual(hud.motionFixtureVisibleBackCardCount, 1)
        XCTAssertTrue(hud.motionFixtureForegroundSeparate)

        hud.presentStatusToastFixture(title: "已切换风扇档位", detail: "静音", duration: 6.0)
        XCTAssertEqual(hud.motionFixtureToastStackCount, 3)
        XCTAssertEqual(hud.motionFixtureVisibleBackCardCount, 2)

        // Fourth toast caps stack depth at 3
        hud.presentStatusToastFixture(title: "已复制路径", detail: nil, duration: 6.0)
        XCTAssertEqual(hud.motionFixtureToastStackCount, 3)
        XCTAssertEqual(hud.motionFixtureVisibleBackCardCount, 2)

        // Expiring front toast promotes previous toast instead of dismissing immediately
        hud.motionFixtureTriggerCurrentToastExpiry()
        XCTAssertEqual(hud.motionFixtureToastStackCount, 2)
        XCTAssertEqual(hud.motionFixtureVisibleBackCardCount, 1)

        // Preempting with meter clears toast stack cleanly
        hud.presentMeterMotionFixture(level: 0.5, duration: 1.5)
        XCTAssertEqual(hud.motionFixtureToastStackCount, 0)
        XCTAssertEqual(hud.motionFixtureVisibleBackCardCount, 0)
    }

    // MARK: - 3. Segmented Meter Bar (Context Meter)

    func testSegmentedMeterBarFiltersNonPositiveAndBuildsTooltip() {
        let bar = SegmentedMeterBarView(barHeight: 6, showsLegend: true)
        bar.frame = NSRect(x: 0, y: 0, width: 280, height: 28)
        bar.update(segments: [
            .init(id: "claude", label: "Claude", value: 700, formattedValue: "700K", color: .systemOrange),
            .init(id: "codex", label: "Codex", value: 300, formattedValue: "300K", color: .systemTeal),
            .init(id: "empty", label: "Empty", value: 0, formattedValue: "0", color: .systemGray)
        ], animated: false)
        bar.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.toolTip?.contains("Claude: 700K"), true)
        XCTAssertEqual(bar.toolTip?.contains("Codex: 300K"), true)
        XCTAssertEqual(bar.toolTip?.contains("Empty"), false)
    }

    // MARK: - 4. 7-Day Token Aggregation & Formatting

    func testLLMQuotaBundleAggregatesSevenDayTokensAcrossProviders() {
        let claude = LLMProviderQuotaSnapshot(
            provider: .claude, status: .active, planBadge: "Pro",
            windows: [], detailLine: "", sourceLabel: "fixture", updatedAt: Date(),
            tokenUsage7d: .init(inputTokens: 1_200_000, outputTokens: 300_000, cacheReadTokens: 500_000, cacheWriteTokens: 0, estimatedCostUSD: 4.5)
        )
        let codex = LLMProviderQuotaSnapshot(
            provider: .codex, status: .active, planBadge: "Plus",
            windows: [], detailLine: "", sourceLabel: "fixture", updatedAt: Date(),
            tokenUsage7d: .init(inputTokens: 800_000, outputTokens: 200_000, cacheReadTokens: 0, cacheWriteTokens: 0, estimatedCostUSD: nil)
        )
        let bundle = LLMQuotaBundle(providers: [claude, codex], updatedAt: Date(), isRefreshing: false)

        XCTAssertEqual(bundle.totalTokens7d, 3_000_000)
        XCTAssertEqual(bundle.totalInputTokens7d, 2_000_000)
        XCTAssertEqual(bundle.totalOutputTokens7d, 500_000)
        XCTAssertEqual(bundle.totalCacheTokens7d, 500_000)
        XCTAssertEqual(bundle.totalEstimatedCostUSD7d, 4.5, accuracy: 0.001)
        XCTAssertEqual(bundle.tokenBreakdownByProvider.count, 2)
        XCTAssertEqual(bundle.tokenBreakdownByProvider.first?.provider, .claude)
        XCTAssertEqual(LLMQuotaService.formatTokens(1_500_000_000), "1.50B")
        XCTAssertEqual(LLMQuotaService.formatTokens(3_000_000), "3.0M")
        XCTAssertEqual(LLMQuotaService.formatTokens(12_500), "12.5K")
    }

    // MARK: - 5. Agent Hub Health Audit

    func testAgentHubHealthReportComputesCoverageAndBrokenSymlinks() {
        let base = URL(fileURLWithPath: "/tmp/agent-hub-health-test")
        let skills: [AgentSkillItem] = [
            .init(id: "s1", name: "a", product: .claude, description: "", directoryURL: base, skillFileURL: nil, isSymlink: true, symlinkDestination: "~/.agents/skills/a", isLinkedToHub: true),
            .init(id: "s2", name: "b", product: .claude, description: "", directoryURL: base, skillFileURL: nil, isSymlink: false, symlinkDestination: nil, isLinkedToHub: false),
            .init(id: "s3", name: "c", product: .cursor, description: "", directoryURL: base, skillFileURL: nil, isSymlink: true, symlinkDestination: "~/.agents/skills/c", isLinkedToHub: true)
        ]
        let rules: [AgentRuleFileItem] = [
            .init(id: "r1", product: .claude, fileName: "CLAUDE.md", fileURL: base.appendingPathComponent("CLAUDE.md"), exists: true, isSymlink: true, symlinkDestination: "~/.agents/AGENTS.md", isLinkedToHub: true, byteCount: 100, modifiedAt: Date()),
            .init(id: "r2", product: .gemini, fileName: "GEMINI.md", fileURL: base.appendingPathComponent("GEMINI.md"), exists: true, isSymlink: false, symlinkDestination: nil, isLinkedToHub: false, byteCount: 100, modifiedAt: Date())
        ]
        let mcp: [AgentMCPServerItem] = [
            .init(id: "m1", name: "srv1", product: .cursor, commandOrURL: "npx", argsSummary: "", configFileURL: base.appendingPathComponent("mcp.json"), isConfigSymlinkedToHub: true, rawJSONPreview: "{}"),
            .init(id: "m2", name: "srv2", product: .cursor, commandOrURL: "npx", argsSummary: "", configFileURL: base.appendingPathComponent("mcp.json"), isConfigSymlinkedToHub: true, rawJSONPreview: "{}")
        ]
        let broken = [
            AgentHubBrokenSymlink(id: "b1", product: .codex, category: "Skill", path: base.appendingPathComponent("dead-skill"), destination: "/nonexistent")
        ]

        let report = AgentHubService.computeHealthReport(skills: skills, rules: rules, mcp: mcp, brokenSymlinks: broken)
        XCTAssertEqual(report.products.count, 5)
        XCTAssertEqual(report.totalTracked, 6) // 3 skills + 2 rules + 1 distinct MCP config
        XCTAssertEqual(report.totalLinked, 4)
        XCTAssertEqual(report.totalUnunified, 2)
        XCTAssertEqual(report.brokenSymlinks.count, 1)
        XCTAssertEqual(report.totalIssues, 1)
        XCTAssertEqual(report.overallCoverage, 4.0 / 6.0, accuracy: 0.001)
    }

    // MARK: - 6. Dot-Matrix Scan Orb & Semantic Status Pill

    func testDotMatrixScanOrbAndStatusPillLifecycleIsZeroIdleWhenStopped() {
        let pill = SemanticScanStatusPillView()
        XCTAssertTrue(pill.isHidden)
        XCTAssertFalse(pill.isScanning)
        XCTAssertEqual(pill.orbView.activeAnimationCount, 0)

        let controller = ScanMotionController()
        controller.bindStatusPill(pill)
        controller.beginScan(indeterminate: true, statusText: "正在扫描缓存…")
        XCTAssertFalse(pill.isHidden)
        XCTAssertTrue(pill.isScanning)
        XCTAssertTrue(pill.orbView.isAnimating)
        XCTAssertEqual(pill.statusText, "正在扫描缓存…")

        controller.updateStatus("多核扫描 · 已读 42 项")
        XCTAssertEqual(pill.statusText, "多核扫描 · 已读 42 项")

        controller.finishScan()
        XCTAssertTrue(pill.isHidden)
        XCTAssertFalse(pill.isScanning)
        XCTAssertFalse(pill.orbView.isAnimating)
        XCTAssertEqual(pill.orbView.activeAnimationCount, 0)
    }

    // MARK: - 7. Spatial Dock Open Window Menu Choice Formatting

    func testSpatialDockWindowChoiceMenuDisplayTitleMarksMinimizedWindows() {
        var normalWindow = SpatialDockWindow(id: 101, pid: 1234, bounds: .zero)
        normalWindow.minimized = false
        let focusedChoice = SpatialDockWindowChoice(window: normalWindow, title: "FinderX — Workspace", isFocused: true)
        XCTAssertEqual(focusedChoice.menuDisplayTitle, "FinderX — Workspace")
        XCTAssertTrue(focusedChoice.isFocused)

        var minimizedWindow = SpatialDockWindow(id: 102, pid: 1234, bounds: .zero)
        minimizedWindow.minimized = true
        let minimizedChoice = SpatialDockWindowChoice(window: minimizedWindow, title: "Notes", isFocused: false)
        XCTAssertEqual(minimizedChoice.menuDisplayTitle, "◆ Notes")
        XCTAssertFalse(minimizedChoice.isFocused)
    }
}
