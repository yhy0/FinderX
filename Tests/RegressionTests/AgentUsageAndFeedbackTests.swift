import AppKit
import XCTest
@testable import FinderX

@MainActor
final class AgentUsageAndFeedbackTests: XCTestCase {
    func testRealToastTimerInsteadOfForcedExpiry() {
        let hud = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { hud.dismissMotionFixture() }
        hud.presentStatusToastFixture(title: "First", duration: 0.65)
        RunLoop.main.run(until: Date().addingTimeInterval(0.20))
        hud.presentStatusToastFixture(title: "Second", duration: 0.65)
        XCTAssertEqual(hud.motionFixtureToastStackCount, 2)
        XCTAssertEqual(hud.motionFixtureVisibleBackCardCount, 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.72))
        print("FEEDBACK_REGRESSION actual timer after equal-duration second expires: stack=\(hud.motionFixtureToastStackCount) backs=\(hud.motionFixtureVisibleBackCardCount)")
        XCTAssertEqual(hud.motionFixtureToastStackCount, 1)
        XCTAssertEqual(hud.motionFixtureVisibleBackCardCount, 0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.75))
        XCTAssertEqual(hud.motionFixtureToastStackCount, 0)
        hud.presentStatusToastFixture(title: "Same", duration: 1)
        hud.presentStatusToastFixture(title: "Same", duration: 1)
        XCTAssertEqual(hud.motionFixtureToastStackCount, 1)
        hud.presentMeterMotionFixture(level: 0.5, duration: 0.6)
        XCTAssertEqual(hud.motionFixtureToastStackCount, 0)
    }

    func testRollingValueNarrowTruncationAndAccessibility() throws {
        let card = SpaceMetricStatCardView(title: "Capacity", initialValue: "12345.67 GB")
        card.frame = NSRect(x:0,y:0,width:100,height:80)
        card.layoutSubtreeIfNeeded()
        func descend(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descend) }
        let value = try XCTUnwrap(descend(card).compactMap { $0 as? RollingNumberLabel }.first)
        print("FEEDBACK_REGRESSION metric size actual=\(value.bounds.width) desired=\(value.intrinsicContentSize.width) AX=\(value.isAccessibilityElement()) label=\(value.accessibilityLabel() ?? "nil") tooltip=\(value.toolTip ?? "nil")")
        XCTAssertTrue(value.bounds.width >= value.intrinsicContentSize.width || value.toolTip?.contains(value.stringValue) == true, "Compressed value clips raw character layers without full-value tooltip")
        XCTAssertTrue(value.isAccessibilityElement())
        XCTAssertEqual(value.accessibilityValue() as? String, "12345.67 GB")
        XCTAssertTrue(value.usesCompactTextForFixture)
        card.frame = NSRect(x: 0, y: 0, width: 250, height: 80)
        card.layoutSubtreeIfNeeded()
        XCTAssertFalse(value.usesCompactTextForFixture)
        card.update(value: "88.12 GB", subtitle: "updated")
        XCTAssertEqual(value.accessibilityValue() as? String, "88.12 GB")
        XCTAssertEqual(value.toolTip, "88.12 GB")
    }

    func testCodexTimestampedSamplesDoNotDoubleCountCachedOrRepeatedTotals() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let cutoff = now.addingTimeInterval(-7 * 86400)
        let iso = ISO8601DateFormatter()
        func counts(_ input: Int, _ output: Int, _ cached: Int, _ write: Int = 0) -> [String: Int] {
            ["input_tokens": input, "output_tokens": output, "cached_input_tokens": cached,
             "cache_write_input_tokens": write, "total_tokens": input + output]
        }
        func line(_ date: Date, _ cumulative: [String: Int], _ last: [String: Int]) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "timestamp": iso.string(from: date),
                "payload": ["type": "token_count", "info": [
                    "total_token_usage": cumulative, "last_token_usage": last
                ]]
            ])
        }
        let baseline = counts(5000, 400, 4000)
        let a = counts(5100, 411, 4080)
        let b = counts(5300, 431, 4200, 10)
        let lines = [
            try line(cutoff.addingTimeInterval(-60), baseline, counts(500, 40, 400)),
            try line(cutoff.addingTimeInterval(60), baseline, counts(500, 40, 400)), // duplicate crossing cutoff
            try line(cutoff.addingTimeInterval(120), a, counts(100, 11, 80)),
            Data("invalid UTF-8".utf8) + Data([0xff]),
            try line(cutoff.addingTimeInterval(180), a, counts(100, 11, 80)), // same cumulative
            try line(cutoff.addingTimeInterval(240), b, counts(200, 20, 120, 10)),
            try line(now.addingTimeInterval(60), counts(5400, 440, 4250, 10), counts(100, 9, 50))
        ]
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("session.jsonl")
        var data = Data()
        for line in lines { data.append(line); data.append(0x0A) }
        try data.write(to: url)
        var sample = CodexLocalUsageSample()
        var budget = 2_097_152
        sample.scanFile(url: url, tailLines: lines, cutoff: cutoff, now: now, remainingBudget: &budget)
        let result = try XCTUnwrap(sample.summary)
        XCTAssertEqual(sample.sessionCount, 1)
        XCTAssertEqual(result.totalTokens, 331)
        XCTAssertEqual(result.inputTokens, 90)
        XCTAssertEqual(result.outputTokens, 31)
        XCTAssertEqual(result.cacheReadTokens, 200)
        XCTAssertEqual(result.cacheWriteTokens, 10)
    }

    func testCodexAdapterActualFileBoundaryAndTimestampedSample() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let dir = root.appendingPathComponent(".codex/sessions")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let now = Date()
        let iso = ISO8601DateFormatter()
        let url = dir.appendingPathComponent("sample.jsonl")
        let previous: [String: Int] = ["input_tokens": 100, "cached_input_tokens": 90, "output_tokens": 5, "total_tokens": 105]
        let current: [String: Int] = ["input_tokens": 110, "cached_input_tokens": 99, "output_tokens": 6, "total_tokens": 116]
        let last: [String: Int] = ["input_tokens": 10, "cached_input_tokens": 9, "output_tokens": 1, "total_tokens": 11]
        func event(_ total: [String: Int], _ sec: Double) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "timestamp": iso.string(from: now.addingTimeInterval(sec)),
                "payload": ["type": "token_count", "info": ["total_token_usage": total, "last_token_usage": last],
                            "rate_limits": ["primary": ["used_percent": 34.0]]]
            ])
        }
        // A multibyte line crossing the bounded tail must not discard all later events.
        var data = Data(repeating: 0xE4, count: 1_050_000)
        data.append(0x0A)
        data.append(try event(previous, -20))
        data.append(0x0A)
        data.append(try event(current, -10))
        data.append(0x0A)
        try data.write(to: url)
        let bounded = try XCTUnwrap(readFileTail(url: url, maxBytes: 1_048_576))
        XCTAssertEqual(bounded.split(separator: 0x0A).count, 2)
        let adapter = CodexQuotaAdapter(homeURL: root, referenceDate: now)
        let snap = await adapter.fetchSnapshot()
        XCTAssertEqual(snap.provider, .codex)
        XCTAssertEqual(snap.tokenUsage7d?.totalTokens, 11)
        XCTAssertEqual(snap.tokenUsage7d?.cacheReadTokens, 9)
        XCTAssertEqual(snap.windows.first?.usedFraction ?? 0, 0.34, accuracy: 0.001)
    }

    func testCodexLargeSessionUsesWindowBoundaryAndExcludesCopiedFork() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let directory = root.appendingPathComponent(".codex/sessions")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let now = Date()
        let cutoff = now.addingTimeInterval(-7 * 86400)
        let iso = ISO8601DateFormatter()
        func event(_ date: Date, input: Int, output: Int, cached: Int) -> Data {
            // Timestamp first, as in actual Codex JSONL, without reading message contents.
            let t = iso.string(from: date)
            let count = "{\"input_tokens\":\(input),\"output_tokens\":\(output),\"cached_input_tokens\":\(cached),\"total_tokens\":\(input+output)}"
            let line = "{\"timestamp\":\"\(t)\",\"payload\":{\"type\":\"token_count\",\"info\":{\"total_token_usage\":\(count)}}}\n"
            return Data(line.utf8)
        }
        func filler(_ date: Date, count: Int) -> Data {
            let line = "{\"timestamp\":\"\(iso.string(from: date))\",\"type\":\"fixture\",\"padding\":\"" + String(repeating: "x", count: 8192) + "\"}\n"
            return Data(String(repeating: line, count: count).utf8)
        }
        var data = event(cutoff.addingTimeInterval(-86400), input: 1000, output: 100, cached: 800)
        data.append(filler(cutoff.addingTimeInterval(-3600), count: 400))
        data.append(event(cutoff.addingTimeInterval(-10), input: 5000, output: 500, cached: 4000))
        data.append(filler(cutoff.addingTimeInterval(10), count: 350))
        data.append(event(now.addingTimeInterval(-60), input: 5200, output: 530, cached: 4160))
        let file = directory.appendingPathComponent("long.jsonl")
        try data.write(to: file)
        // A copied history must not count again.
        try data.write(to: directory.appendingPathComponent("copy.jsonl"))
        // A lone inherited cumulative counter is not a new billable turn.
        try event(now.addingTimeInterval(-30), input: 5200, output: 530, cached: 4160)
            .write(to: directory.appendingPathComponent("fork.jsonl"))
        let start = ProcessInfo.processInfo.systemUptime
        let result = await CodexQuotaAdapter(homeURL: root, referenceDate: now).fetchSnapshot()
        print(String(format: "FEATURE_PERF quota Codex bounded cumulative scan %.2f MiB including duplicate copy %.3f ms", Double(data.count * 2) / 1_048_576, (ProcessInfo.processInfo.systemUptime - start) * 1000))
        let usage = try XCTUnwrap(result.tokenUsage7d)
        XCTAssertEqual(usage.totalTokens, 230)
        XCTAssertEqual(usage.inputTokens, 40)
        XCTAssertEqual(usage.outputTokens, 30)
        XCTAssertEqual(usage.cacheReadTokens, 160)
    }

    func testSegmentedMeterWithCapacityUsesActualShareAndAccessibleFullValue() {
        let bar = SegmentedMeterBarView(barHeight: 5, showsLegend: true)
        bar.frame = NSRect(x: 0, y: 0, width: 140, height: 28)
        let segs: [SegmentedMeterBarView.Segment] = [
            .init(id: "known", label: "Known", value: 10, formattedValue: "10", color: .systemBlue),
            .init(id: "unknown", label: "Invalid", value: .infinity, formattedValue: "invalid", color: .systemRed)
        ]
        bar.update(segments: segs, totalCapacity: 100, animated: false)
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.segments.count, 1)
        XCTAssertEqual(bar.toolTip, "Known: 10 (10%)")
        XCTAssertTrue(bar.isAccessibilityElement())
        XCTAssertEqual(bar.accessibilityValue() as? String, bar.toolTip)
        bar.update(segments: segs, totalCapacity: 100, animated: false)
        XCTAssertEqual(bar.segments.count, 1)
        bar.update(segments: [], emptyText: "No data", animated: false)
        XCTAssertEqual(bar.toolTip, "No data")
        XCTAssertEqual(bar.accessibilityValue() as? String, "No data")
    }

    func testHealthReportIsReadOnlyAndIndependentConfigurationIsNotAnIssue() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let skills = root.appendingPathComponent(".claude/skills")
        try fm.createDirectory(at: skills, withIntermediateDirectories: true)
        let dead = skills.appendingPathComponent("dead")
        let target = skills.appendingPathComponent("target")
        try fm.createSymbolicLink(at: dead, withDestinationURL: target)
        let broken = AgentHubService.scanBrokenSymlinks(home: root)
        XCTAssertEqual(broken.count, 1)
        XCTAssertEqual(try AgentHubMutation.stamp(broken[0].path), try AgentHubMutation.stamp(dead))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: dead.path), target.path)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        XCTAssertTrue(AgentHubService.scanBrokenSymlinks(home: root).isEmpty)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: dead.path), target.path)
        let item = AgentSkillItem(id: "a", name: "target", product: .claude, description: "",
                                  directoryURL: target, skillFileURL: nil, isSymlink: false,
                                  symlinkDestination: nil, isLinkedToHub: false)
        let report = AgentHubService.computeHealthReport(skills: [item], rules: [], mcp: [])
        XCTAssertEqual(report.totalUnunified, 1)
        XCTAssertEqual(report.totalIssues, 0)
        let strip = AgentHubHealthStripView()
        strip.frame = NSRect(x: 0, y: 0, width: 420, height: 32)
        strip.update(report: report)
        var reviewCount = 0
        strip.onReviewBrokenLinks = { reviewCount += 1 }
        func descend(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descend) }
        let review = try XCTUnwrap(descend(strip).compactMap { $0 as? NSButton }.first { !$0.title.isEmpty })
        XCTAssertTrue(review.isHidden)
        let reportWithBroken = AgentHubService.computeHealthReport(skills: [item], rules: [], mcp: [], brokenSymlinks: broken)
        strip.update(report: reportWithBroken)
        XCTAssertFalse(review.isHidden)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            strip.appearance = NSAppearance(named: appearance)
            for width: CGFloat in [360, 620, 900] {
                strip.frame = NSRect(x: 0, y: 0, width: width, height: 32)
                strip.layoutSubtreeIfNeeded()
                let rect = review.convert(review.bounds, to: strip)
                XCTAssertGreaterThanOrEqual(rect.height, 24)
                XCTAssertTrue(strip.bounds.insetBy(dx: -1, dy: -1).contains(rect))
                XCTAssertNotNil(review.toolTip)
            }
        }
        review.performClick(nil)
        XCTAssertEqual(reviewCount, 1)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: dead.path), target.path)
    }
}
