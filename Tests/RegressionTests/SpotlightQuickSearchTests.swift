import AppKit
import XCTest
@testable import FinderX

final class SpotlightQuickSearchTests:XCTestCase {
    func testKeywordAliasesEncodeExactlyAndRejectAmbiguousOrReservedInputs() throws {
        let github=try XCTUnwrap(SpotlightWebQuickSearch.parse("GH FinderX"))
        XCTAssertEqual(github.provider,.github)
        XCTAssertEqual(github.url.host,"github.com")
        XCTAssertEqual(github.url.path,"/search")
        XCTAssertEqual(URLComponents(url:github.url,resolvingAgainstBaseURL:false)?.queryItems,
                       [.init(name:"q",value:"FinderX"),.init(name:"type",value:"repositories")])
        let google=try XCTUnwrap(SpotlightWebQuickSearch.parse("g C++ & SwiftUI 中文 # x?"))
        XCTAssertEqual(google.url.host,"www.google.com")
        XCTAssertEqual(URLComponents(url:google.url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value,"C++ & SwiftUI 中文 # x?")
        XCTAssertTrue(google.url.absoluteString.contains("%2B%2B"))
        XCTAssertTrue(google.url.absoluteString.contains("%26"))
        XCTAssertTrue(google.url.absoluteString.contains("%23"))
        XCTAssertNil(SpotlightWebQuickSearch.parse("gh"))
        XCTAssertNil(SpotlightWebQuickSearch.parse("gh     "))
        XCTAssertNil(SpotlightWebQuickSearch.parse("ghFinderX"))
        XCTAssertNil(SpotlightWebQuickSearch.parse("gh FinderX",githubAlias:"",googleAlias:"g"))
        XCTAssertNil(SpotlightWebQuickSearch.parse("x FinderX",githubAlias:"x",googleAlias:"x"))
        XCTAssertNil(SpotlightWebQuickSearch.normalizedAlias("kill"))
        XCTAssertNil(SpotlightWebQuickSearch.normalizedAlias("two words"))
        XCTAssertNil(SpotlightWebQuickSearch.normalizedAlias("https://example.com"))
        XCTAssertEqual(SpotlightWebQuickSearch.normalizedAlias(" Repo "),"repo")
        XCTAssertEqual(SpotlightWebQuickSearch.parse("repo FinderX",githubAlias:"repo",googleAlias:"g")?.provider,.github)
    }

    @MainActor
    func testWebSearchAliasSettingsAreAtomicAndDoNotOverwriteOnInvalidInput() throws {
        let suite="FinderX-QuickSearch-"+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{defaults.removePersistentDomain(forName:suite)}
        let settings=AppSettings(defaults:defaults,notificationCenter:NotificationCenter())
        XCTAssertEqual(settings.spotlightGitHubSearchAlias,"gh")
        XCTAssertEqual(settings.spotlightGoogleSearchAlias,"g")
        XCTAssertTrue(settings.setSpotlightWebSearchAliases(github:" Repo ",google:"search"))
        XCTAssertEqual(settings.spotlightGitHubSearchAlias,"repo")
        XCTAssertEqual(settings.spotlightGoogleSearchAlias,"search")
        XCTAssertFalse(settings.setSpotlightWebSearchAliases(github:"same",google:"same"))
        XCTAssertFalse(settings.setSpotlightWebSearchAliases(github:"port",google:"g"))
        XCTAssertEqual(settings.spotlightGitHubSearchAlias,"repo")
        XCTAssertEqual(settings.spotlightGoogleSearchAlias,"search")
        XCTAssertTrue(settings.setSpotlightWebSearchAliases(github:"",google:""))
        XCTAssertEqual(settings.spotlightGitHubSearchAlias,"")
        XCTAssertEqual(settings.spotlightGoogleSearchAlias,"")
    }

    #if DEBUG
    @MainActor
    private func panelFixture()->SpotlightSearchPanel {
        _=NSApplication.shared
        let panel=SpotlightSearchPanel()
        panel.alphaValue=0;panel.ignoresMouseEvents=true;panel.sharingType = .none
        panel.orderFrontRegardless()
        return panel
    }

    @MainActor
    func testWebSearchNativePaletteOnlyOpensOnReturnAndFailureRetainsResult() throws {
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        var override=original
        override[AppSettingsKey.spotlightGitHubSearchAlias.storageKey]="gh"
        override[AppSettingsKey.spotlightGoogleSearchAlias.storageKey]="g"
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(override,forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        let panel=panelFixture()
        defer{panel.orderOut(nil);panel.close()}
        var opened:[URL]=[]
        panel.installWebSearchFixtureForTesting("gh FinderX"){url in opened.append(url);return false}
        XCTAssertEqual(opened.count,0,"Editing and result display must not open the browser")
        XCTAssertTrue(panel.selectedSearchResultIDForBenchmark?.hasPrefix("web:")==true)
        XCTAssertTrue(panel.acceptanceSearchURLs.isEmpty)
        XCTAssertTrue(panel.control(panel.appGridInputForKeyboardTesting,textView:NSTextView(),
            doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(opened.count,1)
        XCTAssertTrue(panel.isVisible,"Browser open failure keeps the result usable")
        panel.installWebSearchFixtureForTesting("g SwiftUI & C++"){url in opened.append(url);return true}
        XCTAssertEqual(opened.count,1)
        XCTAssertTrue(panel.control(panel.appGridInputForKeyboardTesting,textView:NSTextView(),
            doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(opened.count,2)
        XCTAssertEqual(opened.last?.host,"www.google.com")
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor
    func testExactFolderArrivesLateAndAutoSelectionImprovesButManualSelectionStays() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-PrioritySearch-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let project=root.appendingPathComponent("TaiE-PI",isDirectory:true)
        let content=root.appendingPathComponent("newer-content.txt")
        let sameNamePrefix=root.appendingPathComponent("TaiE-PI-review.md")
        try FileManager.default.createDirectory(at:project,withIntermediateDirectories:true)
        try Data("fixture".utf8).write(to:content)
        try Data("fixture".utf8).write(to:sameNamePrefix)
        let panel=panelFixture();defer{panel.orderOut(nil);panel.close()}
        let usage=DirectoryUsageSnapshot(entries:[],capturedAt:Date())
        func waitFor(_ url:URL) {
            let end=Date().addingTimeInterval(2.5)
            while panel.selectedSearchResultIDForBenchmark != "file:\(url.standardizedFileURL.path)",Date()<end {
                RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            }
            XCTAssertEqual(panel.selectedSearchResultIDForBenchmark,"file:\(url.standardizedFileURL.path)")
        }
        panel.startRankedCandidatesFixtureForTesting(keyword:"taie-pi",usage:usage)
        panel.deliverRankedCandidatesFixtureForTesting([content,sameNamePrefix])
        waitFor(sameNamePrefix)
        panel.deliverRankedCandidatesFixtureForTesting([content,sameNamePrefix,project])
        waitFor(project)
        // The person explicitly chooses the report, then index refresh must
        // not change the Return target underneath them.
        panel.selectSyntheticResultForBenchmark(at:1)
        XCTAssertEqual(panel.selectedSearchResultIDForBenchmark,"file:\(sameNamePrefix.standardizedFileURL.path)")
        panel.deliverRankedCandidatesFixtureForTesting([project,content,sameNamePrefix])
        let end=Date().addingTimeInterval(1)
        while panel.acceptanceSearchBusy,Date()<end {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
        XCTAssertEqual(panel.selectedSearchResultIDForBenchmark,"file:\(sameNamePrefix.standardizedFileURL.path)")
        var opened:URL?
        panel.onNavigateToURL={url,_ in opened=url}
        panel.activateSelectedWebSearchForTesting()
        XCTAssertEqual(opened,sameNamePrefix.standardizedFileURL)
    }

    @MainActor
    func testLearnedFolderOutsideIndexPageAndReplacedDirectoryDoNotUseStaleHistory() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-LearnedSearch-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let learned=root.appendingPathComponent("TaiE-PI",isDirectory:true)
        let content=root.appendingPathComponent("content.txt")
        try FileManager.default.createDirectory(at:learned,withIntermediateDirectories:true)
        try Data("fixture".utf8).write(to:content)
        let now=Date()
        let usage=DirectoryUsageSnapshot(entries:[.init(path:learned.standardizedFileURL.path,lastVisit:now,score:5)],capturedAt:now)
        let panel=panelFixture();defer{panel.orderOut(nil);panel.close()}
        panel.startRankedCandidatesFixtureForTesting(keyword:"taie-pi",usage:usage)
        func waitFor(_ urls:Set<URL>){
            let end=Date().addingTimeInterval(3)
            while Set(panel.acceptanceSearchURLs) != urls,Date()<end {RunLoop.main.run(until:Date().addingTimeInterval(0.025))}
            XCTAssertEqual(Set(panel.acceptanceSearchURLs),urls)
        }
        panel.deliverRankedCandidatesFixtureForTesting([content])
        waitFor([learned.standardizedFileURL,content.standardizedFileURL])
        XCTAssertEqual(panel.selectedSearchResultIDForBenchmark,"file:\(learned.standardizedFileURL.path)")
        try FileManager.default.removeItem(at:learned)
        try Data("replacement file".utf8).write(to:URL(fileURLWithPath:learned.path))
        panel.deliverRankedCandidatesFixtureForTesting([content])
        waitFor([content.standardizedFileURL])
        XCTAssertEqual(panel.selectedSearchResultIDForBenchmark,"file:\(content.standardizedFileURL.path)")
    }
    @MainActor
    func testRealGlobalIndexExactFolderWinsBeforeContentHits() throws {
        guard let raw=ProcessInfo.processInfo.environment["FINDERX_SPOTLIGHT_REAL_DIRECTORY"],!raw.isEmpty else {
            throw XCTSkip("Opt-in actual local Spotlight directory query")
        }
        let target=URL(fileURLWithPath:raw,isDirectory:true).standardizedFileURL
        guard let file=FileItem(url:target),file.isNavigableFolder,
              (try? target.resourceValues(forKeys:[.volumeIsLocalKey]).volumeIsLocal)==true else {
            throw XCTSkip("Requires an existing indexed local directory")
        }
        let panel=panelFixture();defer{panel.orderOut(nil);panel.close()}
        let start=ProcessInfo.processInfo.systemUptime
        panel.startRealGlobalMetadataSearchForTesting(keyword:target.lastPathComponent.lowercased())
        let expected="file:\(target.path)"
        let end=Date().addingTimeInterval(6)
        while panel.selectedSearchResultIDForBenchmark != expected,Date()<end {
            RunLoop.main.run(until:Date().addingTimeInterval(0.025))
        }
        let latency=(ProcessInfo.processInfo.systemUptime-start)*1000
        XCTAssertEqual(panel.selectedSearchResultIDForBenchmark,expected,
                       "Exact folder must be selected rather than recently edited content")
        var opened:URL?,directory=false
        panel.onNavigateToURL={url,isDir in opened=url;directory=isDir}
        panel.activateSelectedWebSearchForTesting()
        XCTAssertEqual(opened,target)
        XCTAssertTrue(directory)
        print(String(format:"SPOTLIGHT_REAL_PRIORITY selected=true enter=true elapsedMs=%.1f",latency))
    }
    #endif
}
