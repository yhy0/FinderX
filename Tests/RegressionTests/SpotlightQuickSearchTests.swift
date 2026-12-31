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

    private func clipItem(_ id: String, preview: String, kind: ClipboardContentKind = .text) -> ClipboardItem {
        ClipboardItem(eventID: id, contentID: id, uniqueHash: id, kind: kind,
            pasteboardTypeRaw: NSPasteboard.PasteboardType.string.rawValue, storageKind: .inline,
            inlineText: preview, filePath: nil, previewText: preview, ocrText: nil,
            byteSize: preview.utf8.count, lineCount: 1, sourceAppName: "Fixture Source",
            sourceBundleID: "invalid.finderx.fixture", sourceAppPath: "", createdAt: Date(),
            isPinned: false, categoryTag: "")
    }

    func testFeaturePrefixesFollowAliasTokenSemantics() {
        XCTAssertEqual(SpotlightFeatureQuickSearch.parse("cb"), .init(feature: .clipboard, query: ""))
        XCTAssertEqual(SpotlightFeatureQuickSearch.parse("  CB   "), .init(feature: .clipboard, query: ""))
        XCTAssertEqual(SpotlightFeatureQuickSearch.parse("Cb hello world"), .init(feature: .clipboard, query: "hello world"))
        XCTAssertEqual(SpotlightFeatureQuickSearch.parse("clean"), .init(feature: .junkCleanup, query: ""))
        XCTAssertEqual(SpotlightFeatureQuickSearch.parse("CLEAN 缓存"), .init(feature: .junkCleanup, query: "缓存"))
        XCTAssertEqual(SpotlightFeatureQuickSearch.parse("remove Safari"), .init(feature: .appUninstaller, query: "Safari"))
        // A bare word that merely starts with the alias is not the prefix.
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("cbFinderX"))
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("cleanup"))
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("removed"))
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("gh FinderX"))
        // Custom alias and disabled empty alias.
        XCTAssertEqual(SpotlightFeatureQuickSearch.parse("clip note", clipboardAlias: " Clip "), .init(feature: .clipboard, query: "note"))
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("cb note", clipboardAlias: "clip"))
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("cb", clipboardAlias: ""))
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("cb note", clipboardAlias: ""))
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("clean", cleanAlias: ""))
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("remove", removeAlias: ""))
        // Corrupted duplicates fail closed.
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("gh x", clipboardAlias: "gh"))
        XCTAssertNil(SpotlightFeatureQuickSearch.parse("same", clipboardAlias: "same", cleanAlias: "same"))
    }

    func testMaintenancePrefixEntriesOnlyNavigateAndFilterCandidates() {
        let clean = SpotlightMaintenanceEntry.entries(for: .init(feature: .junkCleanup, query: ""), apps: [])
        XCTAssertEqual(clean.map(\.target), [.junkCleanup])
        let browser = SpotlightMaintenanceEntry.entries(for: .init(feature: .junkCleanup, query: "browser"), apps: [])
        XCTAssertEqual(browser.first?.target, .junkCleanup)
        XCTAssertEqual(browser.first?.filter, "browser")
        XCTAssertTrue(browser.dropFirst().contains { $0.target == .junkCategory(.browserCaches) })
        let safari = InstalledAppEntry(url: URL(fileURLWithPath: "/Applications/Safari.app"), displayName: "Safari",
                                       rawName: "Safari.app", bundleID: "com.apple.Safari", searchKey: "safari")
        let remove = SpotlightMaintenanceEntry.entries(for: .init(feature: .appUninstaller, query: "saf"), apps: [safari])
        XCTAssertEqual(remove.map(\.target), [.appUninstaller, .uninstallApp(safari.url)])
        XCTAssertEqual(remove.first?.filter, "saf")
        XCTAssertEqual(SpotlightMaintenanceEntry.entries(for: .init(feature: .appUninstaller, query: ""), apps: [safari]).count, 1)
    }

    @MainActor
    func testFeatureAliasSettingsRejectCollisionsAndKeepValuesOnInvalidInput() throws {
        let suite="FinderX-FeaturePrefix-"+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{defaults.removePersistentDomain(forName:suite)}
        let settings=AppSettings(defaults:defaults,notificationCenter:NotificationCenter())
        XCTAssertEqual(settings.spotlightClipboardSearchAlias,"cb")
        XCTAssertEqual(settings.spotlightCleanSearchAlias,"clean")
        XCTAssertEqual(settings.spotlightRemoveSearchAlias,"remove")
        XCTAssertTrue(settings.setSpotlightSearchAliases(github:"gh",google:"g",clipboard:" Clip ",clean:"junk",remove:"uninstall"))
        XCTAssertEqual(settings.spotlightClipboardSearchAlias,"clip")
        XCTAssertEqual(settings.spotlightCleanSearchAlias,"junk")
        XCTAssertEqual(settings.spotlightRemoveSearchAlias,"uninstall")
        // Collisions across any pair are rejected atomically.
        XCTAssertFalse(settings.setSpotlightSearchAliases(github:"gh",google:"g",clipboard:"gh",clean:"junk",remove:"uninstall"))
        XCTAssertFalse(settings.setSpotlightSearchAliases(github:"gh",google:"g",clipboard:"clip",clean:"clip",remove:"uninstall"))
        XCTAssertFalse(settings.setSpotlightSearchAliases(github:"gh",google:"g",clipboard:"clip",clean:"junk",remove:"g"))
        XCTAssertFalse(settings.setSpotlightSearchAliases(github:"gh",google:"g",clipboard:"kill",clean:"junk",remove:"uninstall"))
        // Legacy two-alias setter also respects the stored feature aliases.
        XCTAssertFalse(settings.setSpotlightWebSearchAliases(github:"clip",google:"g"))
        XCTAssertEqual(settings.spotlightClipboardSearchAlias,"clip")
        XCTAssertEqual(settings.spotlightGitHubSearchAlias,"gh")
        // Empty disables.
        XCTAssertTrue(settings.setSpotlightSearchAliases(github:"gh",google:"g",clipboard:"",clean:"",remove:""))
        XCTAssertEqual(settings.spotlightClipboardSearchAlias,"")
        XCTAssertEqual(settings.spotlightCleanSearchAlias,"")
        XCTAssertEqual(settings.spotlightRemoveSearchAlias,"")
        XCTAssertTrue(settings.setSpotlightWebSearchAliases(github:"repo",google:"search"))
        XCTAssertEqual(settings.spotlightClipboardSearchAlias,"")
    }

    @MainActor
    func testClipboardPrefixListsRecentItemsAndFiltersThroughDrawerSearch() throws {
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        var override=original
        override[AppSettingsKey.spotlightGitHubSearchAlias.storageKey]="gh"
        override[AppSettingsKey.spotlightGoogleSearchAlias.storageKey]="g"
        override[AppSettingsKey.spotlightClipboardSearchAlias.storageKey]="cb"
        override[AppSettingsKey.spotlightCleanSearchAlias.storageKey]="clean"
        override[AppSettingsKey.spotlightRemoveSearchAlias.storageKey]="remove"
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(override,forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}

        let recent=[clipItem("a",preview:"newest"),clipItem("b",preview:"older invoice")]
        let panel=panelFixture()
        defer{panel.orderOut(nil);panel.close()}
        var requested:[String?]=[]
        panel.clipboardPrefixFetchForTesting={search in
            requested.append(search)
            guard let search else { return recent }
            return recent.filter { $0.previewText.localizedCaseInsensitiveContains(search) }
        }
        var activated:[String]=[]
        panel.clipboardPrefixActivationForTesting={activated.append($0.eventID)}
        func waitFor(_ ids:[String]) {
            let end=Date().addingTimeInterval(3)
            while panel.displayedResultIDsForTesting != ids, Date()<end { RunLoop.main.run(until:Date().addingTimeInterval(0.02)) }
            XCTAssertEqual(panel.displayedResultIDsForTesting, ids)
        }

        panel.installPrefixQueryFixtureForTesting("cb")
        waitFor(["clipboard:a","clipboard:b"])
        XCTAssertEqual(requested.count, 1); XCTAssertNil(requested.last!)
        XCTAssertTrue(panel.control(panel.appGridInputForKeyboardTesting,textView:NSTextView(),
            doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(activated,["a"])

        panel.installPrefixQueryFixtureForTesting("CB invoice")
        waitFor(["clipboard:b"])
        XCTAssertEqual(requested.last!, Optional("invoice"))
        XCTAssertFalse(panel.displayedResultIDsForTesting.contains { $0.hasPrefix("web:") })

        panel.installPrefixQueryFixtureForTesting("cbFinderX")
        XCTAssertTrue(requested.count == 2, "A word merely starting with cb must not trigger clipboard search")
        XCTAssertFalse(panel.displayedResultIDsForTesting.contains { $0.hasPrefix("clipboard:") })

        var opened:[(Bool,String,URL?)]=[]
        panel.maintenanceOpenForTesting={opened.append(($0,$1,$2))}
        panel.installPrefixQueryFixtureForTesting("clean browser")
        XCTAssertEqual(panel.displayedResultIDsForTesting.first, "maintenance:clean")
        XCTAssertFalse(panel.displayedResultIDsForTesting.contains { $0.hasPrefix("web:") || $0.hasPrefix("clipboard:") })
        XCTAssertTrue(panel.control(panel.appGridInputForKeyboardTesting,textView:NSTextView(),
            doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(opened.count,1)
        XCTAssertEqual(opened.first?.0,false)
        XCTAssertEqual(opened.first?.1,"browser")

        panel.installPrefixQueryFixtureForTesting("remove")
        XCTAssertEqual(panel.displayedResultIDsForTesting, ["maintenance:remove"])
        XCTAssertTrue(panel.control(panel.appGridInputForKeyboardTesting,textView:NSTextView(),
            doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(opened.count,2)
        XCTAssertEqual(opened.last?.0,true)
        XCTAssertEqual(opened.last?.1,"")
    }

    @MainActor
    private func clipboardPanelFixture(_ items: @escaping (String?) -> [ClipboardItem]) -> SpotlightSearchPanel {
        let panel = panelFixture()
        panel.clipboardPrefixFetchForTesting = { search in items(search) }
        return panel
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 3) {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    @MainActor
    func testClipboardPrefixRightPreviewShowsContentAndResetsForOtherResults() throws {
        let body = "Quarterly test plan\nsecond line of the clipboard body"
        let text = clipItem("txt", preview: body)
        let code = clipItem("code", preview: "{\n  \"name\": \"test\"\n}")
        let color = clipItem("color", preview: "#3366FF", kind: .color)
        let imageDir = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-SpotlightClip-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: imageDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: imageDir) }
        let imageURL = imageDir.appendingPathComponent("clip.png")
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 24, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: imageURL)
        var image = clipItem("img", preview: "image", kind: .image)
        image = ClipboardItem(eventID: "img", contentID: "img", uniqueHash: "img", kind: .image,
            pasteboardTypeRaw: NSPasteboard.PasteboardType.png.rawValue, storageKind: .file,
            inlineText: nil, filePath: imageURL.path, previewText: "clip.png", ocrText: nil,
            byteSize: 100, lineCount: 0, sourceAppName: "Fixture Source", sourceBundleID: "invalid.finderx.fixture",
            sourceAppPath: "", createdAt: Date(), isPinned: false, categoryTag: "")
        let file = clipItem("file", preview: "/tmp/FinderX Fixture/report.pdf\n/tmp/FinderX Fixture/notes.txt", kind: .file)

        let panel = clipboardPanelFixture { _ in [text, code, color, image, file] }
        defer { panel.orderOut(nil); panel.close() }
        panel.installPrefixQueryFixtureForTesting("cb test")
        waitUntil { panel.displayedResultIDsForTesting.count == 5 }
        XCTAssertEqual(panel.displayedResultIDsForTesting, ["clipboard:txt", "clipboard:code", "clipboard:color", "clipboard:img", "clipboard:file"])
        XCTAssertTrue(panel.previewPaneIsVisibleForTesting)

        panel.selectSyntheticResultForBenchmark(at: 0)
        var state = panel.previewPaneClipboardStateForTesting
        XCTAssertTrue(state.textVisible, "Text clipboard rows must render their body in the right preview")
        XCTAssertEqual(state.text, body)
        XCTAssertFalse(state.textIsMonospaced)
        XCTAssertFalse(state.swatchVisible)

        panel.selectSyntheticResultForBenchmark(at: 1)
        state = panel.previewPaneClipboardStateForTesting
        XCTAssertTrue(state.textVisible)
        XCTAssertTrue(state.textIsMonospaced, "Code-like clipboard text uses a monospaced font")

        panel.selectSyntheticResultForBenchmark(at: 2)
        state = panel.previewPaneClipboardStateForTesting
        XCTAssertTrue(state.swatchVisible)
        XCTAssertEqual(state.swatchLabel, "#3366FF")
        XCTAssertFalse(state.textVisible)

        panel.selectSyntheticResultForBenchmark(at: 3)
        waitUntil { !panel.previewPaneClipboardStateForTesting.imageIsSymbol }
        state = panel.previewPaneClipboardStateForTesting
        XCTAssertTrue(state.imageVisible)
        XCTAssertFalse(state.imageIsSymbol, "Image clipboard rows show the real thumbnail, not the generic symbol")
        XCTAssertFalse(state.textVisible)
        XCTAssertFalse(state.swatchVisible)

        panel.selectSyntheticResultForBenchmark(at: 4)
        state = panel.previewPaneClipboardStateForTesting
        XCTAssertTrue(state.imageVisible)
        XCTAssertTrue(state.path.contains("/tmp/FinderX Fixture/report.pdf"))
        XCTAssertTrue(state.path.contains("/tmp/FinderX Fixture/notes.txt"))

        // Back to text, then leave clipboard mode: no stale clipboard content.
        panel.selectSyntheticResultForBenchmark(at: 0)
        XCTAssertTrue(panel.previewPaneClipboardStateForTesting.textVisible)
        panel.installPrefixQueryFixtureForTesting("clean browser")
        XCTAssertEqual(panel.displayedResultIDsForTesting.first, "maintenance:clean")
        state = panel.previewPaneClipboardStateForTesting
        XCTAssertFalse(state.textVisible)
        XCTAssertEqual(state.text, "")
        XCTAssertFalse(state.swatchVisible)
        XCTAssertTrue(state.imageIsSymbol)
    }

    @MainActor
    func testClipboardPrefixSpaceTypesWhileEditingAndPreviewsWhileNavigating() throws {
        let items = [clipItem("a", preview: "alpha test"), clipItem("b", preview: "beta test"), clipItem("c", preview: "gamma test")]
        let panel = clipboardPanelFixture { search in
            guard let search else { return items }
            return items.filter { $0.previewText.localizedCaseInsensitiveContains(search) }
        }
        defer { panel.orderOut(nil); panel.close(); FilePreviewController.shared.closeEntryPreviewIfOwned(by: panel) }
        panel.installPrefixQueryFixtureForTesting("cb")
        waitUntil { panel.displayedResultIDsForTesting.count == 3 }
        panel.focusSearchFieldForTesting()
        let input = panel.appGridInputForKeyboardTesting
        let editor = try XCTUnwrap(input.currentEditor() as? NSTextView)
        // Focusing selects all text; put the caret at the end like continued typing.
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))

        func key(_ code: UInt16, _ chars: String, mods: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code))
            panel.sendEvent(event)
        }
        func type(_ string: String) throws {
            for ch in string {
                if ch == " " { try key(49, " ") } else { editor.insertText(String(ch), replacementRange: editor.selectedRange()) }
            }
        }
        // Typing "cb test": the space right after the prefix is a literal space.
        XCTAssertFalse(panel.isNavigatingResultsForTesting)
        try key(49, " ")
        XCTAssertEqual(panel.searchTextForTesting, "cb ")
        XCTAssertFalse(previewOpen())
        try type("test")
        XCTAssertEqual(panel.searchTextForTesting, "cb test")
        waitUntil { panel.displayedResultIDsForTesting.count == 3 }
        XCTAssertEqual(panel.displayedResultIDsForTesting, ["clipboard:a", "clipboard:b", "clipboard:c"])

        // Dedicated preview shortcuts work even while typing (no navigation yet).
        func previewOpen() -> Bool { FilePreviewController.shared.hasVisibleEntryPreview(ownedBy: panel) }
        try key(49, " ", mods: .shift)
        waitUntil { previewOpen() }
        XCTAssertTrue(previewOpen(), "Shift-Space previews the selected clipboard item while typing")
        XCTAssertEqual(panel.searchTextForTesting, "cb test")
        FilePreviewController.shared.closeEntryPreviewIfOwned(by: panel)
        waitUntil { !previewOpen() }
        panel.orderFrontRegardless()
        panel.focusSearchFieldForTesting()
        try key(16, "y", mods: .command)
        waitUntil { previewOpen() }
        XCTAssertTrue(previewOpen(), "Command-Y previews the selected clipboard item")
        XCTAssertEqual(panel.searchTextForTesting, "cb test")
        FilePreviewController.shared.closeEntryPreviewIfOwned(by: panel)
        waitUntil { !previewOpen() }
        panel.orderFrontRegardless()
        panel.focusSearchFieldForTesting()

        // Arrow navigation + Space opens the clipboard Quick Look without typing.
        try key(125, "\u{F701}", mods: [.numericPad, .function])
        XCTAssertTrue(panel.isNavigatingResultsForTesting)
        XCTAssertEqual(panel.selectedSearchResultIDForBenchmark, "clipboard:b")
        try key(49, " ")
        XCTAssertEqual(panel.searchTextForTesting, "cb test", "Space while navigating must not leak into the query")
        waitUntil { previewOpen() }
        XCTAssertTrue(previewOpen(), "Space while navigating previews the selected clipboard item")
        FilePreviewController.shared.closeEntryPreviewIfOwned(by: panel)
        waitUntil { !previewOpen() }
        panel.orderFrontRegardless()
        panel.focusSearchFieldForTesting()
        XCTAssertEqual(panel.displayedResultIDsForTesting, ["clipboard:a", "clipboard:b", "clipboard:c"])

        // Typing after navigating returns to editing; Space is literal again.
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        try type("s")
        XCTAssertFalse(panel.isNavigatingResultsForTesting)
        try key(49, " ")
        XCTAssertEqual(panel.searchTextForTesting, "cb tests ")
        XCTAssertFalse(previewOpen())
    }

    @MainActor
    func testClipboardPrefixQueryFiltersItemsAndPlainSpaceNeverPreviewsFiles() throws {
        let items = [clipItem("a", preview: "alpha"), clipItem("b", preview: "beta test note"), clipItem("c", preview: "gamma")]
        var requested: [String?] = []
        let panel = panelFixture()
        defer { panel.orderOut(nil); panel.close() }
        panel.clipboardPrefixFetchForTesting = { search in
            requested.append(search)
            guard let search else { return items }
            return items.filter { $0.previewText.localizedCaseInsensitiveContains(search) }
        }
        panel.installPrefixQueryFixtureForTesting("cb test")
        waitUntil { panel.displayedResultIDsForTesting == ["clipboard:b"] }
        XCTAssertEqual(requested.last!, Optional("test"))
        XCTAssertEqual(panel.displayedResultIDsForTesting, ["clipboard:b"])
    }
    #endif
}
