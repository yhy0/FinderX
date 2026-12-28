import AppKit
import Foundation
import QuartzCore
import XCTest
@testable import FinderX

final class SettingsSearchIndexPerformanceTests: XCTestCase {
    /// Compare the same 342 immutable preference rows and queries against
    /// the previous per-row query normalization/ranking algorithm. Timings
    /// are diagnostic, not brittle assertions on arbitrary host hardware.
    func testPreparedSearchRankingMatchesLegacyAcrossLocalesAndInputs() {
        let entries = (0..<342).map { index -> SettingsSearchText in
            let titles = ["Hover Window List", "显示全部桌面", "Énergie", "İstanbul", "ＡＩ Agent", "Battery Guard", "设置搜索", "Archive files"]
            let details = ["Choose Dock windows", "空间感知", "Écran", "INPUT", "配置", "Charging 80%", "快捷键", "ZIP 7z"]
            return SettingsSearchText(title: titles[index % titles.count] + " \(index)",
                detail: details[index % details.count], aliases: "Dock hover 悬停 能耗 前端 ZIP \(index)")
        }
        let queries = ["hover", "HOVER window", "ÉNERGIE", "energie", "İSTANBUL", "ＩＮＰＵＴ", "ＡＩ", "ai agent", "显示 全部", "充电", "选择 Dock", "ZIP 7z", "不存在", "", " "]
        func legacy(_ entry: SettingsSearchText, _ query: String, locale: Locale) -> Int? {
            func fold(_ s: String) -> String { s.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive], locale:locale) }
            let q = fold(query).trimmingCharacters(in:.whitespacesAndNewlines)
            let terms = q.split(whereSeparator:\.isWhitespace).map(String.init)
            guard !terms.isEmpty else { return nil }
            let t=fold(entry.title), d=fold(entry.detail), a=fold(entry.aliases)
            guard terms.allSatisfy({t.contains($0)||a.contains($0)||d.contains($0)}) else{return nil}
            if t==q{return 100}
            if t.hasPrefix(q){return 85}
            if t.contains(q){return 75}
            if terms.allSatisfy({t.contains($0)}){return 65}
            if terms.allSatisfy({a.contains($0)}){return 50}
            return 30
        }
        for locale in [Locale.current,Locale(identifier:"en_US"),Locale(identifier:"tr_TR"),Locale(identifier:"zh_CN")] {
            for query in queries {
                let prepared=SettingsSearchText.prepareQuery(query,locale:locale)
                XCTAssertEqual(entries.map{$0.score(for:prepared)},entries.map{legacy($0,query,locale:locale)}, "\(locale.identifier) / \(query)")
            }
        }
        var old:[Double]=[],new:[Double]=[]
        for _ in 0..<4 {
            for query in queries where !query.trimmingCharacters(in:.whitespaces).isEmpty {
                var time=CACurrentMediaTime()
                let reference=entries.map{legacy($0,query,locale:.current)}
                old.append((CACurrentMediaTime()-time)*1000)
                time=CACurrentMediaTime()
                let prepared=SettingsSearchText.prepareQuery(query)
                let actual=entries.map{$0.score(for:prepared)}
                new.append((CACurrentMediaTime()-time)*1000)
                XCTAssertEqual(actual,reference)
            }
        }
        func p95(_ v:[Double])->Double {let sorted=v.sorted();return sorted[min(sorted.count-1,Int(ceil(Double(sorted.count)*0.95))-1)]}
        print(String(format:"SETTINGS_SEARCH_INDEX 342 rows, %d queries: old normalization/rank P95 %.3fms, cached P95 %.3fms",old.count,p95(old),p95(new)))
    }

    @MainActor
    func testRepeatedNativeEmptySearchReusesHostAndReopensMatchingRoute() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController()
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil);window.close() }
        let navigation = controller.navigation
        window.setContentSize(NSSize(width: 780,height: 680))
        func descendants(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(descendants) }
        func emptyHost() throws -> NSView {
            window.contentView?.layoutSubtreeIfNeeded()
            let message = L("没有找到匹配的设置。试试功能名称或更短的关键词。", "No matching settings. Try a feature name or a shorter keyword.")
            let label=try XCTUnwrap(descendants(navigation.view).compactMap{$0 as? NSTextField}.first{$0.stringValue == message})
            return try XCTUnwrap(label.superview)
        }
        navigation.search("finderx-no-setting-fixture-A")
        XCTAssertTrue(navigation.searchResultTitles.isEmpty)
        let original=try emptyHost()
        navigation.search("finderx-no-setting-fixture-B")
        XCTAssertTrue(navigation.searchResultTitles.isEmpty)
        XCTAssertTrue(try emptyHost() === original)
        navigation.search("clipboard")
        XCTAssertFalse(navigation.searchResultRoutes.isEmpty)
        let expected=try XCTUnwrap(navigation.searchResultRoutes.first)
        navigation.selectSearchResult(at:0)
        XCTAssertEqual(navigation.selectedRoute,expected)
        XCTAssertFalse(navigation.isSearching)
        navigation.search("finderx-no-setting-fixture-C")
        XCTAssertTrue(try emptyHost() === original)
    }
}
