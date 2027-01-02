import AppKit
import ApplicationServices
import XCTest
@testable import FinderX

final class SpatialDockContextMenuTests: XCTestCase {
    func testWindowSelectionPrefersUniqueFocusThenMainWithoutGuessing() {
        let rows = [SpatialDockWindowChoice(window: SpatialDockWindow(id: 11, pid: 123, bounds: .zero), title: "Same title"),
                    SpatialDockWindowChoice(window: SpatialDockWindow(id: 12, pid: 123, bounds: .zero), title: "Same title"),
                    SpatialDockWindowChoice(window: SpatialDockWindow(id: 13, pid: 123, bounds: .zero, minimized: true), title: "Minimized")]
        func marked(_ focused: [Int], _ main: [Int]) -> [CGWindowID] {
            SpatialDockWindowMenuSelection.applying(to: rows, focused: focused, main: main).filter(\.isFocused).map { $0.window.id }
        }
        XCTAssertEqual(marked([0], [1]), [11])
        XCTAssertEqual(marked([], [1]), [12])
        XCTAssertEqual(marked([1], [1]), [12])
        XCTAssertTrue(marked([], []).isEmpty)
        XCTAssertTrue(marked([0, 1], [1]).isEmpty)
        XCTAssertTrue(marked([], [0, 1]).isEmpty)
        XCTAssertTrue(marked([2], [0]).isEmpty)
        XCTAssertTrue(marked([], [2]).isEmpty)
        XCTAssertTrue(marked([3], []).isEmpty)
        // The mark follows window identity, not duplicate document titles.
        XCTAssertEqual(SpatialDockWindowMenuSelection.applying(to: rows, focused: [], main: [1]).map(\.menuDisplayTitle),
                       ["Same title", "Same title", "◆ Minimized"])
    }

    func testIncompleteAXWindowListOnlyAddsActualFocusAndMainReferences() {
        func candidates(_ listed: [Int], _ focused: Int?, _ main: Int?) -> [Int] {
            SpatialDockWindowMenuSelection.supplementaryCandidates(listed, focused: focused, main: main, equal: ==)
        }
        XCTAssertEqual(candidates([], nil, nil), [])
        XCTAssertEqual(candidates([], 1, 2), [1, 2])
        XCTAssertEqual(candidates([], 1, 1), [1])
        XCTAssertEqual(candidates([2, 3, 1], 1, 2), [2, 3, 1])
        XCTAssertEqual(candidates([2, 3], 1, 2), [1, 2, 3])
        XCTAssertEqual(candidates(Array(1...100), 100, 200).count, 66)
    }

    func testNativeWindowMenuUsesUniqueExactIdentityNotTitleOrderOrAuxiliarySurface() {
        func record(_ id: CGWindowID, _ title: String) -> SpatialDockNativeWindowMenu.Record {
            .init(window: .init(id: id, pid: 123, bounds: .zero), title: title)
        }
        let records = [record(1, "First profile"), record(2, "Second profile"),
                       record(3, "Same"), record(4, "Same"), record(5, "Unlisted overlay"),
                       record(6, "Duplicate menu"), record(7, "Change title"), record(0, "Invalid ID")]
        XCTAssertEqual(SpatialDockNativeWindowMenu.uniqueMatches(records: records,
            menuTitles: ["Second profile", "Same", "First profile", "Duplicate menu", "Duplicate menu", "Changed title", "Invalid ID"]),
            [1: 2, 2: 0])
        XCTAssertEqual(SpatialDockNativeWindowMenu.uniqueMatches(records: records,
            menuTitles: ["First profile", "Second profile"]), [1: 0, 2: 1])
        XCTAssertTrue(SpatialDockNativeWindowMenu.uniqueMatches(records: records, menuTitles: []).isEmpty)
    }

    func testChromeProfileNamesRequireExactUniqueNativeTitleAndNeverReturnAccountIdentifiers() {
        let menu = ["Dashboard", "Inbox", "Document", "Duplicate", "Duplicate", "Site - Google Chrome - Spoof"]
        let ax = ["Dashboard - Google Chrome - Work", "Inbox - Google Chrome - person@example.com",
                  "Document - Google Chrome - 个人", "Duplicate - Google Chrome - Private",
                  "Site - Google Chrome - Spoof - Google Chrome - Research"]
        let matches = SpatialDockChromeProfile.matches(axTitles: ax, menuTitles: menu)
        XCTAssertEqual(matches[0]?.title, "Dashboard")
        XCTAssertEqual(matches[0]?.label, "Work")
        XCTAssertNil(matches[1]?.label)
        XCTAssertEqual(matches[2]?.label, "个人")
        XCTAssertNil(matches[3])
        XCTAssertEqual(matches[4]?.label, "Research")
        XCTAssertTrue(SpatialDockChromeProfile.matches(axTitles:["Document - Google Chrome - One","Document - Google Chrome - Two"],
            menuTitles:["Document"]).isEmpty)
        XCTAssertTrue(SpatialDockChromeProfile.matches(axTitles:["Other - Google Chrome - Work"],menuTitles:["Document"]).isEmpty)
        XCTAssertNil(SpatialDockChromeProfile.safeLabel("https://example.com"))
        XCTAssertNil(SpatialDockChromeProfile.safeLabel("a＠example.com"))
        XCTAssertNil(SpatialDockChromeProfile.safeLabel("work/email"))
        XCTAssertNil(SpatialDockChromeProfile.safeLabel("A\nB"))
        XCTAssertNil(SpatialDockChromeProfile.safeLabel(String(repeating:"A",count:49)))
        XCTAssertEqual(SpatialDockChromeProfile.privacyTitle("Inbox - Google Chrome - person@example.com"),"Inbox")
        let disabled = SpatialDockChromeProfile.matches(axTitles:ax,menuTitles:menu,includeLabel:false)
        XCTAssertTrue(disabled.values.allSatisfy { $0.label == nil })
    }

    func testChromeProfileMemoryRequiresSameNativeReferenceAndCohortAndClearsOnOptOut() throws {
        let pid = getpid()
        let identity = SpatialDockProcessIdentity.kernelStart(seconds:10,microseconds:1)
        let different = SpatialDockProcessIdentity.kernelStart(seconds:11,microseconds:1)
        let proof = SpatialDockNativeWindowMenu.profileEvidenceFixture(pid:pid,title:"Fixture",ids:[1,2,3])
        let fresh = SpatialDockNativeWindowMenu.profileEvidenceFixture(pid:pid,title:"Fixture",ids:[1,2,3])
        let changedTitle = SpatialDockNativeWindowMenu.profileEvidenceFixture(pid:pid,title:"Renamed",ids:[1,2,3])
        let changedCohort = SpatialDockNativeWindowMenu.profileEvidenceFixture(pid:pid,title:"Fixture",ids:[1,2,4])
        func row(_ reference: SpatialDockNativeWindowMenu.Reference?, _ label:String? = nil, native:Bool=true) -> SpatialDockWindowChoice {
            .init(window:.init(id:0,pid:pid,bounds:.zero),title:"Fixture",nativeMenuOnly:native,
                  profileName:label,profileReference:reference)
        }
        var memory = SpatialDockChromeProfileMemory()
        XCTAssertEqual(memory.labels(for:[row(proof,"Work")],identity:identity,now:10,enabled:true),["Work"])
        XCTAssertEqual(memory.labels(for:[row(fresh)],identity:identity,now:20,enabled:true),["Work"])
        XCTAssertEqual(memory.labels(for:[row(fresh)],identity:identity,now:21,enabled:false),[nil])
        XCTAssertEqual(memory.labels(for:[row(fresh)],identity:identity,now:22,enabled:true),[nil])
        _ = memory.labels(for:[row(proof,"Work")],identity:identity,now:30,enabled:true)
        XCTAssertEqual(memory.labels(for:[row(changedTitle)],identity:identity,now:31,enabled:true),[nil])
        _ = memory.labels(for:[row(proof,"Work")],identity:identity,now:32,enabled:true)
        XCTAssertEqual(memory.labels(for:[row(changedCohort)],identity:identity,now:33,enabled:true),[nil])
        _ = memory.labels(for:[row(proof,"Work")],identity:identity,now:34,enabled:true)
        XCTAssertEqual(memory.labels(for:[row(fresh)],identity:different,now:35,enabled:true),[nil])
        _ = memory.labels(for:[row(proof,"Work")],identity:identity,now:40,enabled:true)
        XCTAssertEqual(memory.labels(for:[row(fresh)],identity:identity,now:341,enabled:true),[nil])
        _ = memory.labels(for:[row(proof,"Work")],identity:identity,now:350,enabled:true)
        XCTAssertEqual(memory.labels(for:[row(fresh,nil,native:false)],identity:identity,now:351,enabled:true),[nil])
    }

    func testRedactedNativeWindowTitlesSupplementOnlyDistinctUnrepresentedActions() {
        let titles = ["Current", "Remote profile", "Same", "Same", "Ambiguous CG", "Mapped", ""]
        XCTAssertEqual(SpatialDockNativeWindowMenu.unmappedIndices(menuTitles: titles,
            axTitles: ["Current"], knownCGTitles: ["Ambiguous CG", "Mapped"], matchedMenuIndices: [5]), [1])
        XCTAssertEqual(SpatialDockNativeWindowMenu.unmappedIndices(menuTitles: ["One", "Two"],
            axTitles: [], knownCGTitles: [], matchedMenuIndices: []), [0, 1])
        XCTAssertTrue(SpatialDockNativeWindowMenu.unmappedIndices(menuTitles: ["Same", "Same"],
            axTitles: [], knownCGTitles: [], matchedMenuIndices: []).isEmpty)
        XCTAssertEqual(SpatialDockNativeWindowMenu.retainedAXIndices(menuTitles: ["Profile One", "Profile Two", "Profile Three"],
            axTitles: ["Profile One", "Different AX title"], namedCGCount: 0, exactMappedAXIndices: []), [0])
        XCTAssertEqual(SpatialDockNativeWindowMenu.retainedAXIndices(menuTitles: ["Profile One", "Profile Two"],
            axTitles: ["Different AX title"], namedCGCount: 0, exactMappedAXIndices: []), [])
        XCTAssertNil(SpatialDockNativeWindowMenu.retainedAXIndices(menuTitles: ["Same", "Same"],
            axTitles: ["Same"], namedCGCount: 0, exactMappedAXIndices: []))
        XCTAssertNil(SpatialDockNativeWindowMenu.retainedAXIndices(menuTitles: ["One"], axTitles: ["One","Two"],
            namedCGCount: 0, exactMappedAXIndices: []))
    }

    func testHoverPartialWindowQueryRetriesOnlyOnceAndNeverRetriesCompleteResult() {
        XCTAssertTrue(DockHoverLayout.shouldRetryPartial(rows: 0, partial: true, retried: false))
        XCTAssertTrue(DockHoverLayout.shouldRetryPartial(rows: 1, partial: true, retried: false))
        XCTAssertFalse(DockHoverLayout.shouldRetryPartial(rows: 0, partial: true, retried: true))
        XCTAssertFalse(DockHoverLayout.shouldRetryPartial(rows: 1, partial: false, retried: false))
        XCTAssertFalse(DockHoverLayout.shouldRetryPartial(rows: 4, partial: true, retried: false))
    }

    /// Read-only actual Chrome across desktops/profiles. No page titles or
    /// account names are printed, and no Chrome window is activated.
    @MainActor
    func testLiveChromeWindowMenuCompletesMultiSpaceInventoryAndHover() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_WINDOW_MENU_LIVE"] == "1",
              AXIsProcessTrusted() else { throw XCTSkip("Opt-in real Chrome menu read; Accessibility required") }
        guard let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first,
              let identity = SpatialDockProcessIdentity.read(chrome) else { throw XCTSkip("Chrome not running") }
        let pid = chrome.processIdentifier
        let records = try XCTUnwrap(SpatialDockNativeWindowMenu.inventory(pid: pid))
        let entries = try XCTUnwrap(SpatialDockNativeWindowMenu.entries(pid: pid, titles: Set(records.map(\.title)),
            deadline: ProcessInfo.processInfo.systemUptime + 1.5, shouldProceed: { true }))
        let expected = Set(SpatialDockNativeWindowMenu.uniqueMatches(records: records, menuTitles: entries.map(\.title)).keys.filter {
            !(SpatialDockSpaceScope.spaces(for: [$0]) ?? []).isEmpty
        })
        print("CHROME_PROBE nativeNamedCG=\(records.count) entries=\(entries.count) matched=\(expected.count) capturePermission=\(CGPreflightScreenCaptureAccess())")
        guard expected.count >= 2 else { throw XCTSkip("Need two distinct native Chrome windows with accessible WindowServer metadata") }
        let spaces = Set(expected.flatMap { SpatialDockSpaceScope.spaces(for: [$0]) ?? [] })
        _ = NSApplication.shared
        let displays = NSScreen.screens.compactMap { SpatialDockController.displayGeometry($0) }
        let index = SpatialDockWindowIndex()
        defer { index.invalidate() }
        var times: [Double] = []
        var observed: [SpatialDockWindowChoice] = []
        for _ in 0..<6 {
            let token = index.beginInteraction()
            let start = ProcessInfo.processInfo.systemUptime
            observed = await withCheckedContinuation { continuation in
                index.allWindowChoices(pid: pid, displays: displays, expectedLaunch: identity, token: token) { continuation.resume(returning: $0) }
            }
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            let actual = Set(observed.map(\.window.id))
            XCTAssertTrue(expected.isSubset(of: actual), "Native remote window IDs must not be dropped")
            XCTAssertEqual(actual.count, observed.count)
        }
        // Actual native Window menu, with CG names deliberately discarded:
        // this is the permission-free branch used by the signed app.
        let expectedTitles = Set(entries.map(\.title))
        let redacted = SpatialDockWindowIndex.readMenuWindowCandidates(pid: pid, deadline: ProcessInfo.processInfo.systemUptime + 0.7,
            shouldProceed: { true }, redactTitles: true)
        XCTAssertEqual(expectedTitles, Set(redacted.rows.map(\.displayTitle)))
        XCTAssertEqual(redacted.rows.count, expectedTitles.count)
        XCTAssertLessThanOrEqual(redacted.rows.filter(\.isFocused).count, 1)
        XCTAssertTrue(redacted.rows.filter { $0.nativeMenuReference != nil }.allSatisfy { $0.window.id == 0 })
        XCTAssertEqual(redacted.rows.filter { $0.nativeMenuReference != nil }.count + redacted.handles.compactMap { $0 }.count,
                       redacted.rows.count)
        print("CHROME_REDACTED_LIVE expected=\(expectedTitles.count) actual=\(redacted.rows.count) unmapped=\(redacted.rows.filter { $0.nativeMenuReference != nil }.count)")
        XCTAssertTrue(redacted.rows.allSatisfy { $0.profileName == nil && $0.profileReference == nil })
        let withProfiles = SpatialDockWindowIndex.readMenuWindowCandidates(pid:pid,deadline:ProcessInfo.processInfo.systemUptime+0.7,
            shouldProceed:{ true },redactTitles:true,chromeProfilesEnabled:true)
        XCTAssertEqual(withProfiles.rows.count,expectedTitles.count)
        XCTAssertTrue(Set(withProfiles.rows.map(\.displayTitle)) == expectedTitles, "Native titles must stay independent of profile labels")
        let directProfileCount = withProfiles.rows.compactMap(\.profileName).count
        XCTAssertTrue(withProfiles.rows.compactMap(\.profileName).allSatisfy { SpatialDockChromeProfile.safeLabel($0) != nil })
        // Counts only; never print the user’s actual profile names.
        print("CHROME_PROFILE_AX_LIVE rows=\(withProfiles.rows.count) verifiedLabels=\(directProfileCount)")
        let start = ProcessInfo.processInfo.systemUptime
        let cancelled = SpatialDockWindowIndex.readMenuWindowCandidates(pid: pid, deadline: start + 0.5, shouldProceed: { false })
        XCTAssertTrue(cancelled.rows.isEmpty)
        XCTAssertTrue(cancelled.partial)
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let display = try XCTUnwrap(SpatialDockController.displayID(screen))
        let point = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 80)
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var override = original
        override[AppSettingsKey.dockHoverWindowListEnabled.storageKey] = true
        defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(override, forName: domain)
        let service = DockHoverWindowListService(pointerLocation: { point }, installEventMonitors: false, redactWindowTitlesForTesting: true)
        defer {
            service.stop()
            defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain)
        }
        var entry = SpatialDockRailItem.dynamic(.init(pid: pid, windows: []), name: "Chrome")
        entry.group = nil; entry.isUnifiedApplication = true; entry.unifiedPIDs = [pid]; entry.unifiedIdentity = identity
        service.configure(enabled: true, excluded: [], showChromeProfiles: true)
        let anchor = CGRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48)
        let owner = NSObject()
        var fallback = false
        var hoverTimes: [Int] = []
        for _ in 0..<4 {
            fallback = false
            let hoverStart = ProcessInfo.processInfo.systemUptime
            XCTAssertTrue(service.offerSpatialHover(owner: owner, entry: entry, displayID: display, anchor: { anchor }, fallbackName: { fallback = true }))
            let until = hoverStart + 2
            while service.spatialHoverPanelFrame == nil && !fallback && ProcessInfo.processInfo.systemUptime < until {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            XCTAssertFalse(fallback)
            let panel = try XCTUnwrap(service.spatialHoverPanelForTesting)
            XCTAssertFalse(panel.isKeyWindow)
            func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
            let buttons = descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSButton }
            XCTAssertEqual(buttons.count, expectedTitles.count)
            XCTAssertEqual(Set(buttons.map(\.title)), expectedTitles)
            let labels = descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSTextField }
                .filter { $0.identifier?.rawValue == "dockHover.profileName" }
            XCTAssertTrue(labels.allSatisfy { SpatialDockChromeProfile.safeLabel($0.stringValue) != nil })
            if directProfileCount > 0 { XCTAssertFalse(labels.isEmpty, "A confirmed accessible profile must appear on the card") }
            hoverTimes.append(Int((ProcessInfo.processInfo.systemUptime - hoverStart) * 1000))
            if hoverTimes.count == 4 {
                service.configure(enabled:true,excluded:[],showChromeProfiles:false)
                XCTAssertFalse(panel.isVisible, "Opting out must immediately hide the existing labels")
            } else { service.endSpatialHover(owner: owner, immediately: true) }
            XCTAssertFalse(panel.isVisible)
        }
        let axCount = DockWindowActionExecutor.windows(of: DockWindowActionExecutor.makeAXApp(pid))?.count ?? 0
        print("CHROME_MULTI_SPACE_LIVE expected=\(expected.count) spaces=\(spaces.count) AX=\(axCount) actual=\(observed.count) nativeSupplement=\(observed.filter(\.nativeMenuOnly).count) menuMs=\(times.map(Int.init)) redactedHoverMs=\(hoverTimes)")
    }

    /// Real Chrome, but exclusively an owned disposable two-profile instance
    /// with synthetic local pages. No real user account, profile directory
    /// access, screen capture, automation or app activation.
    @MainActor
    func testLiveDisposableChromeProfileLabelsWithoutWindowServerTitles() async throws {
        guard let value = ProcessInfo.processInfo.environment["FINDERX_CHROME_PROFILE_FIXTURE_PID"],
              let pid = pid_t(value), AXIsProcessTrusted(),
              let app = NSRunningApplication(processIdentifier:pid),
              app.bundleIdentifier == SpatialDockChromeProfile.bundleID,
              let identity = SpatialDockProcessIdentity.read(app) else { throw XCTSkip("Opt-in disposable Chrome profile fixture") }
        let titles = Set(["FinderX Fixture Work","FinderX Fixture Personal"])
        // Browser launch has asynchronous NSWindow menu registration.
        // Fixture readiness is not a production retry or a fake success.
        var native: [SpatialDockNativeWindowMenu.Entry] = []
        let readyUntil = ProcessInfo.processInfo.systemUptime + 5
        repeat {
            native = SpatialDockNativeWindowMenu.entries(pid:pid,deadline:ProcessInfo.processInfo.systemUptime+0.8,shouldProceed:{ true }) ?? []
            if Set(native.map(\.title)) == titles { break }
            try await Task.sleep(nanoseconds:150_000_000)
        } while ProcessInfo.processInfo.systemUptime < readyUntil
        guard Set(native.map(\.title)) == titles else { throw XCTSkip("Need two exact synthetic Chrome fixture windows") }
        let off = SpatialDockWindowIndex.readMenuWindowCandidates(pid:pid,deadline:ProcessInfo.processInfo.systemUptime+0.7,
            shouldProceed:{ true },redactTitles:true,chromeProfilesEnabled:false)
        XCTAssertEqual(off.rows.count,2)
        XCTAssertTrue(off.rows.allSatisfy{ $0.profileName == nil && $0.profileReference == nil })
        let on = SpatialDockWindowIndex.readMenuWindowCandidates(pid:pid,deadline:ProcessInfo.processInfo.systemUptime+0.7,
            shouldProceed:{ true },redactTitles:true,chromeProfilesEnabled:true)
        XCTAssertEqual(on.rows.count,2)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues:on.rows.compactMap{ row in
            row.profileName.map{(row.displayTitle,$0)} }),["FinderX Fixture Work":"Work Fixture","FinderX Fixture Personal":"Personal Fixture"])
        let screen=try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let display=try XCTUnwrap(SpatialDockController.displayID(screen))
        let point=CGPoint(x:screen.visibleFrame.midX,y:screen.visibleFrame.minY+80)
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        var override=original;override[AppSettingsKey.dockHoverWindowListEnabled.storageKey]=true
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(override,forName:domain)
        let service=DockHoverWindowListService(pointerLocation:{point},installEventMonitors:false,redactWindowTitlesForTesting:true)
        defer{service.stop();defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        var entry=SpatialDockRailItem.dynamic(.init(pid:pid,windows:[]),name:"Google Chrome")
        entry.group=nil;entry.isUnifiedApplication=true;entry.unifiedPIDs=[pid];entry.unifiedIdentity=identity
        service.configure(enabled:true,excluded:[],showChromeProfiles:true)
        let owner=NSObject(),anchor=CGRect(x:point.x-24,y:point.y-24,width:48,height:48)
        var fallback=false
        XCTAssertTrue(service.offerSpatialHover(owner:owner,entry:entry,displayID:display,anchor:{anchor},fallbackName:{fallback=true}))
        let end=ProcessInfo.processInfo.systemUptime+2
        while service.spatialHoverPanelFrame == nil && !fallback && ProcessInfo.processInfo.systemUptime<end {
            try await Task.sleep(nanoseconds:10_000_000)
        }
        XCTAssertFalse(fallback)
        let panel=try XCTUnwrap(service.spatialHoverPanelForTesting)
        func descendants(_ root:NSView)->[NSView]{[root]+root.subviews.flatMap(descendants)}
        let labels=descendants(try XCTUnwrap(panel.contentView)).compactMap{$0 as? NSTextField}.filter{$0.identifier?.rawValue=="dockHover.profileName"}
        XCTAssertEqual(Set(labels.map(\.stringValue)),["Work Fixture","Personal Fixture"])
        service.configure(enabled:true,excluded:[],showChromeProfiles:false)
        XCTAssertFalse(panel.isVisible)
        print("CHROME_SYNTHETIC_PROFILES cards=2 verifiedLabels=2 optOutDismissed=true captureNamesRedacted=true")
    }

    @MainActor
    func testLiveSingleWindowAppShowsTitleInsteadOfRunningFallback() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_WINDOW_MENU_LIVE"] == "1",
              AXIsProcessTrusted() else { throw XCTSkip("Opt-in real single-window hover read") }
        _ = NSApplication.shared
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.tencent.codebuddycn" }),
              let identity = SpatialDockProcessIdentity.read(app) else { throw XCTSkip("WorkBuddy not running") }
        let pid = app.processIdentifier
        let list = SpatialDockWindowIndex.readMenuWindowCandidates(pid:pid,deadline:ProcessInfo.processInfo.systemUptime+0.7,
            shouldProceed:{ true },redactTitles:true)
        guard list.rows.count == 1 else { throw XCTSkip("Need actual single-window WorkBuddy state") }
        let title = list.rows[0].displayTitle
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let display = try XCTUnwrap(SpatialDockController.displayID(screen))
        let point = CGPoint(x:screen.visibleFrame.midX,y:screen.visibleFrame.minY+80)
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName:domain)
        var override = original; override[AppSettingsKey.dockHoverWindowListEnabled.storageKey] = true
        defaults.removeVolatileDomain(forName:domain); defaults.setVolatileDomain(override,forName:domain)
        let service = DockHoverWindowListService(pointerLocation:{ point },installEventMonitors:false,redactWindowTitlesForTesting:true)
        defer { service.stop(); defaults.removeVolatileDomain(forName:domain); defaults.setVolatileDomain(original,forName:domain) }
        service.configure(enabled:true,excluded:[])
        var entry = SpatialDockRailItem.dynamic(.init(pid:pid,windows:[]),name:"WorkBuddy")
        entry.group=nil; entry.isUnifiedApplication=true; entry.unifiedPIDs=[pid]; entry.unifiedIdentity=identity
        let owner=NSObject(), anchor=CGRect(x:point.x-24,y:point.y-24,width:48,height:48)
        var fallback=false
        XCTAssertTrue(service.offerSpatialHover(owner:owner,entry:entry,displayID:display,anchor:{ anchor },fallbackName:{ fallback=true }))
        let end=ProcessInfo.processInfo.systemUptime+2
        while service.spatialHoverPanelFrame == nil && !fallback && ProcessInfo.processInfo.systemUptime<end {
            try await Task.sleep(nanoseconds:10_000_000)
        }
        XCTAssertFalse(fallback)
        let panel=try XCTUnwrap(service.spatialHoverPanelForTesting)
        func descendants(_ root:NSView)->[NSView]{[root]+root.subviews.flatMap(descendants)}
        let buttons=descendants(try XCTUnwrap(panel.contentView)).compactMap{$0 as? NSButton}
        XCTAssertEqual(buttons.count,1)
        XCTAssertTrue(buttons.first?.title == String(title.prefix(240)))
        service.endSpatialHover(owner:owner,immediately:true)
        XCTAssertFalse(panel.isVisible)
        print("SINGLE_WINDOW_LIVE cards=1 fallback=false")
    }

    /// An owned disposable native application only. Test the exact underlying
    /// window-menu action, not a global reopen or a real user app.
    @MainActor
    func testLiveNativeMenuSelectsExactOwnedWindowAndRejectsStaleTarget() async throws {
        guard let raw = ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_ACTION_FIXTURE_PID"],
              let pid = pid_t(raw), AXIsProcessTrusted(),
              let app = NSRunningApplication(processIdentifier: pid),
              app.bundleIdentifier?.hasPrefix("local.finderx.dockfixture.") == true,
              let identity = SpatialDockProcessIdentity.read(app) else { throw XCTSkip("Opt-in owned external fixture") }
        let records = try XCTUnwrap(SpatialDockNativeWindowMenu.inventory(pid: pid))
        let menuEntries = SpatialDockNativeWindowMenu.entries(pid: pid, titles: Set(records.map(\.title)), deadline: ProcessInfo.processInfo.systemUptime + 1.5, shouldProceed: { true })
        print("NATIVE_MENU_FIXTURE_PROBE records=\(records.count) menu=\(menuEntries?.count ?? -1)")
        let supplement = SpatialDockNativeWindowMenu.supplement(pid: pid, existing: [], deadline: ProcessInfo.processInfo.systemUptime + 1.5,
            shouldProceed: { true })
        XCTAssertEqual(supplement.rows.count, 2)
        let target = try XCTUnwrap(supplement.rows.last)
        let index = SpatialDockWindowIndex()
        defer { index.invalidate() }
        func select(_ window: SpatialDockWindow, title: String) async -> Bool {
            let token = index.beginInteraction()
            return await withCheckedContinuation { continuation in
                index.activateAnyWindow(window, expectedTitle: title, nativeMenuOnly: true, expectedLaunch: identity, token: token) {
                    continuation.resume(returning: $0)
                }
            }
        }
        let invalid = await select(target.window, title: "Stale fixture title")
        XCTAssertFalse(invalid)
        XCTAssertNotEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, pid,
                          "The redacted path must exercise selecting a background app")
        let ax = DockWindowActionExecutor.makeAXApp(pid)
        XCTAssertEqual(Set(records.map(\.window.id)), Set(supplement.rows.map(\.window.id)))
        // Equivalent of an actual app without Screen Recording permission.
        let redacted = SpatialDockNativeWindowMenu.supplement(pid: pid, existing: [], deadline: ProcessInfo.processInfo.systemUptime + 1.5,
            shouldProceed: { true }, redactTitles: true)
        XCTAssertEqual(redacted.rows.count, 2)
        XCTAssertTrue(redacted.rows.allSatisfy { $0.window.id == 0 && $0.nativeMenuReference != nil })
        let other = try XCTUnwrap(redacted.rows.first(where: { $0.title != target.title }))
        func selectRedacted(_ choice: SpatialDockWindowChoice, title: String) async -> Bool {
            let token = index.beginInteraction()
            return await withCheckedContinuation { continuation in
                index.activateAnyWindow(choice.window, expectedTitle: title, nativeMenuOnly: true,
                    nativeMenuReference: choice.nativeMenuReference, expectedLaunch: identity, token: token) {
                    continuation.resume(returning: $0)
                }
            }
        }
        let cancelled = SpatialDockNativeWindowMenu.activate(window: other.window, title: other.title,
            expected: identity, reference: other.nativeMenuReference, shouldProceed: { false })
        XCTAssertFalse(cancelled)
        let wrongTitle = await selectRedacted(other, title: "Changed title")
        XCTAssertFalse(wrongTitle)
        let redactedSelected = await selectRedacted(other, title: other.title)
        XCTAssertTrue(redactedSelected)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, pid)
        let otherID = try XCTUnwrap(records.first(where: { $0.title == other.title })?.window.id)
        var current: CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(ax,kAXFocusedWindowAttribute as CFString,&current), .success)
        let focusedHandle = try XCTUnwrap(current) as! AXUIElement
        XCTAssertEqual(SpatialDockAXWindowID.read(focusedHandle), otherID)
        // The selected native action must fail when its exact window closes,
        // even though another window remains open in the same process.
        var close: CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(focusedHandle,kAXCloseButtonAttribute as CFString,&close), .success)
        let closeButton = try XCTUnwrap(close) as! AXUIElement
        XCTAssertEqual(AXUIElementPerformAction(closeButton,kAXPressAction as CFString), .success)
        try await Task.sleep(nanoseconds: 150_000_000)
        let stale = await selectRedacted(other, title: other.title)
        XCTAssertFalse(stale)
        let accepted = await select(target.window, title: target.title)
        XCTAssertTrue(accepted)
        var focused: CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &focused), .success)
        if let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
            XCTAssertEqual(SpatialDockAXWindowID.read(focused as! AXUIElement), target.window.id)
        } else { XCTFail("No exact focused window") }
        print("NATIVE_MENU_OWNED rows=\(supplement.rows.count) exactSelection=\(accepted) staleRejected=\(!invalid) redactedSelection=\(redactedSelected) closedRejected=\(!stale)")
    }

    /// Read-only real application enumeration. Never activate an app or inspect
    /// document contents. Compare stable, positive window IDs from AX before
    /// and after the context-menu entry point so user focus changes don't
    /// turn this into a false assertion.
    @MainActor
    func testLiveWindowChoicesForRunningAppsWithoutActivatingThem() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_WINDOW_MENU_LIVE"] == "1" else {
            throw XCTSkip("Opt-in real application AX window list; read-only")
        }
        guard AXIsProcessTrusted() else { throw XCTSkip("Accessibility permission unavailable") }
        _ = NSApplication.shared
        let displays = NSScreen.screens.compactMap { SpatialDockController.displayGeometry($0) }
        let apps = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.activationPolicy == .regular && $0.processIdentifier != getpid()
        }.prefix(30)
        let index = SpatialDockWindowIndex()
        defer { index.invalidate() }
        func selectedID(pid: pid_t) -> CGWindowID? {
            let ax = DockWindowActionExecutor.makeAXApp(pid)
            AXUIElementSetMessagingTimeout(ax, 0.08)
            for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(ax, attr as CFString, &value) == .success,
                      let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { continue }
                let handle = value as! AXUIElement
                AXUIElementSetMessagingTimeout(handle, 0.08)
                if DockWindowActionExecutor.isStandard(handle),
                   DockWindowActionExecutor.minimizedState(handle) != .minimized,
                   let id = SpatialDockAXWindowID.read(handle) { return id }
            }
            return nil
        }
        var verifiedApps = 0
        for app in apps {
            guard let identity = SpatialDockProcessIdentity.read(app) else { continue }
            let pid = app.processIdentifier
            let before = selectedID(pid: pid)
            let token = index.beginInteraction()
            let start = ProcessInfo.processInfo.systemUptime
            let rows: [SpatialDockWindowChoice] = await withCheckedContinuation { continuation in
                index.allWindowChoices(pid: pid, displays: displays, expectedLaunch: identity, token: token) { continuation.resume(returning: $0) }
            }
            let milliseconds = (ProcessInfo.processInfo.systemUptime - start)*1000
            let marked = rows.filter(\.isFocused)
            XCTAssertLessThanOrEqual(marked.count, 1)
            XCTAssertTrue(marked.allSatisfy { !$0.window.minimized })
            let after = selectedID(pid: pid)
            if let before, before == after, !app.isTerminated,
               SpatialDockProcessIdentity.read(app) == identity {
                XCTAssertEqual(marked.map { $0.window.id }, [before], "Stable native main/focus window must be represented")
                if marked.first?.window.id == before { verifiedApps += 1 }
            }
            print(String(format: "DOCK_WINDOW_MENU_LIVE %@ rows=%d checked=%d elapsed=%.1fms",
                         app.localizedName ?? "Application", rows.count, marked.count, milliseconds))
        }
        guard verifiedApps >= 2 else { throw XCTSkip("Fewer than two apps exposed stable standard window IDs") }
        print("DOCK_WINDOW_MENU_VERIFIED_APPS \(verifiedApps)")
    }

    @MainActor
    func testNativeRestoreIsExclusiveToDockBackgroundRightClick() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel = SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer { panel.close() }
        let group = SpatialDockAppGroup(pid: 9001, windows: [])
        let entry = SpatialDockRailItem.dynamic(group, name: "Fixture")
        let track = try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Fixture",artist:"Sample",state:"playing",durationMS:1000,positionMS:0,now:ProcessInfo.processInfo.systemUptime))
        panel.renderRail([entry], media:track, on:screen, activities:[.playing(track)], icon:{ _ in nil })
        RunLoop.main.run(until:Date().addingTimeInterval(0.2))
        // Native input is deliberately blocked during panel transitions. Settle
        // the fixture synchronously so wall-clock scheduling and the real
        // pointer cannot make the independent context-menu assertion flaky.
        panel.bar.prepareForScopeChange(animated: false)
        panel.setScopeInteractionEnabled(true)
        panel.showNormally()
        panel.bar.settle(immediate: true)
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        var routed: SpatialDockContextMenuScope?
        panel.bar.selectItem = { _,_,menu in if menu { routed = .item } }
        panel.bar.activityMenu = { kind,_ in routed = kind == nil ? .dockBackground : .item }
        func rightClick(_ point:NSPoint) throws {
            let location = panel.bar.convert(point,to:nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with:.rightMouseDown,location:location,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1))
            panel.bar.rightMouseDown(with:event)
        }
        // AppKit/WindowServer can retain the previous presentation frame
        // after the model settles. Wait for the test's synthetic tile to
        // actually be inside the visible rail, not a fixed delay or a model
        // frame that a real pointer could never hit. Still require real
        // responder routing and report the readiness duration.
        let readyStart = ProcessInfo.processInfo.systemUptime
        let readyDeadline = readyStart + 1.5
        var tile = try XCTUnwrap(panel.bar.membershipFrames[entry.id])
        while !panel.bar.bounds.contains(NSPoint(x:tile.midX,y:tile.midY)),
              ProcessInfo.processInfo.systemUptime < readyDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
            tile = try XCTUnwrap(panel.bar.membershipFrames[entry.id])
        }
        let point = NSPoint(x:tile.midX,y:tile.midY)
        print("DOCK_MENU_FIXTURE_READY_MS \(Int((ProcessInfo.processInfo.systemUptime-readyStart)*1000))")
        XCTAssertTrue(panel.bar.bounds.contains(point), "Presentation tile must be inside the bar before clicking: tile=\(tile) bar=\(panel.bar.bounds)")
        XCTAssertFalse(panel.panel.ignoresMouseEvents, "Input gate changed before right click")
        try rightClick(point)
        XCTAssertEqual(routed,.item)
        XCTAssertFalse(try XCTUnwrap(routed).showsNativeDockRestore(hidesNativeDock:true))
        routed = nil
        let activity = try XCTUnwrap(panel.bar.activityFrames[.music])
        try rightClick(NSPoint(x:activity.midX,y:activity.midY))
        XCTAssertEqual(routed,.item)
        XCTAssertFalse(try XCTUnwrap(routed).showsNativeDockRestore(hidesNativeDock:true))
        routed = nil
        let glass = panel.bar.visibleGlassFrame
        // The live pointer may magnify the first icon into the glass edge.
        // Find genuine visible background, not an assumed fixed 2pt inset.
        let occupied = Array(panel.bar.membershipFrames.values) + Array(panel.bar.activityFrames.values)
        let candidates = [glass.midY, glass.minY + 3, glass.maxY - 3].flatMap { y in
            stride(from: glass.minX + 3, to: glass.maxX - 2, by: 1).map { NSPoint(x: $0, y: y) }
        }
        let empty = try XCTUnwrap(candidates.first { point in
            glass.contains(point) && panel.bar.bounds.contains(point) &&
                !occupied.contains { $0.insetBy(dx: -1, dy: -1).contains(point) }
        }, "The fixture must have one true blank point inside the visible Dock glass")
        XCTAssertTrue(glass.contains(empty))
        XCTAssertFalse(occupied.contains { $0.contains(empty) })
        try rightClick(empty)
        XCTAssertEqual(routed,.dockBackground)
        XCTAssertTrue(try XCTUnwrap(routed).showsNativeDockRestore(hidesNativeDock:true))
        XCTAssertFalse(try XCTUnwrap(routed).showsNativeDockRestore(hidesNativeDock:false))
        XCTAssertFalse(SpatialDockContextMenuScope.item.showsNativeDockRestore(hidesNativeDock:false))
    }

    func testMenuPopUpPositionCentersAboveIconAndClampsToScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let menuSize = CGSize(width: 240, height: 220)

        // Centered icon above dock: bottom edge should sit cleanly 10pt above anchor.y
        let midAnchor = CGPoint(x: 720, y: 76)
        let midOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: midAnchor,
            menuSize: menuSize,
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(midOrigin.x, 720 - 120, accuracy: 0.5)
        XCTAssertEqual(midOrigin.y - menuSize.height, 86, accuracy: 0.5)

        // Near left edge: clamps to minX + margin
        let leftOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: CGPoint(x: 40, y: 76),
            menuSize: menuSize,
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(leftOrigin.x, 8, accuracy: 0.5)

        // Near right edge: clamps so right edge stays inside screen - margin
        let rightOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: CGPoint(x: 1420, y: 76),
            menuSize: menuSize,
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(rightOrigin.x, 1440 - 8 - 240, accuracy: 0.5)

        // Very tall menu: clamps top edge to visibleFrame.maxY - margin
        let tallOrigin = SpatialDockContextMenuPosition.popUpTopLeftInScreen(
            anchorInScreen: CGPoint(x: 720, y: 76),
            menuSize: CGSize(width: 240, height: 860),
            visibleFrame: screen,
            gap: 10,
            margin: 8
        )
        XCTAssertEqual(tallOrigin.y, 900 - 8, accuracy: 0.5)
    }

    @MainActor
    func testMenuPlacementMeasuresVisibleAlternateRowsInsteadOfModelHeight() {
        _ = NSApplication.shared
        func make(_ titles: [String], withAlternates: Bool) -> NSMenu {
            let menu = NSMenu(title: "Fixture")
            menu.autoenablesItems = false
            for (index, title) in titles.enumerated() {
                if index == 1 || index == 2 || index == 4 { menu.addItem(.separator()) }
                menu.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
                if withAlternates && (index == 2 || index == 3) {
                    let alternate = NSMenuItem(title: index == 2 ? "Hide Others" : "Force Quit",
                                               action: nil, keyEquivalent: "")
                    alternate.isAlternate = true
                    alternate.keyEquivalentModifierMask = .option
                    menu.addItem(alternate)
                }
            }
            menu.update()
            return menu
        }
        let ordinary = ["Open", "Options", "Hide", "Quit", "Restore Dock"]
        let withOption = ["Open", "Options", "Hide Others", "Force Quit", "Restore Dock"]
        let menu = make(ordinary, withAlternates: true)
        let visible = SpatialDockContextMenuPosition.visibleMenuSize(menu, modifiers: [])
        XCTAssertEqual(visible.height, make(ordinary, withAlternates: false).size.height, accuracy: 0.5)
        XCTAssertEqual(visible.width, make(ordinary, withAlternates: false).size.width, accuracy: 0.5)
        let option = SpatialDockContextMenuPosition.visibleMenuSize(menu, modifiers: .option)
        XCTAssertEqual(option.height, visible.height, accuracy: 0.5)
        XCTAssertEqual(option.width, make(withOption, withAlternates: false).size.width, accuracy: 0.5)
        XCTAssertEqual(menu.items.filter(\.isAlternate).count, 2, "Measuring should not remove real alternate actions")
        let anchor = CGPoint(x: 400, y: 100)
        let top = SpatialDockContextMenuPosition.popUpTopLeftInScreen(anchorInScreen: anchor, menuSize: visible,
                                                                      visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        XCTAssertEqual(top.y - visible.height - anchor.y, SpatialDockContextMenuPosition.defaultGap, accuracy: 0.5)
    }

    func testRecentDocumentsArchiveParsingPreservesOrderDedupesAndRejectsCorruptData() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SpatialDockRecentTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fileA = root.appendingPathComponent("Alpha.txt")
        let fileB = root.appendingPathComponent("Beta.md")
        try Data("a".utf8).write(to: fileA)
        try Data("b".utf8).write(to: fileB)

        let bookmarkA = try fileA.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let bookmarkB = try fileB.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)

        let rootObj: [String: Any] = [
            "items": [
                ["Bookmark": bookmarkA, "Name": "Alpha.txt"],
                ["Bookmark": bookmarkA, "Name": "Alpha-dup.txt"],
                ["Bookmark": bookmarkB, "Name": "Beta.md"]
            ]
        ]
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.encode(rootObj, forKey: NSKeyedArchiveRootObjectKey)
        archiver.finishEncoding()

        let parsed = SpatialDockRecentDocuments.parseArchiveData(archiver.encodedData, limit: 8)
        XCTAssertEqual(parsed.map(\.lastPathComponent), ["Alpha.txt", "Beta.md"])

        let limited = SpatialDockRecentDocuments.parseArchiveData(archiver.encodedData, limit: 1)
        XCTAssertEqual(limited.map(\.lastPathComponent), ["Alpha.txt"])

        XCTAssertTrue(SpatialDockRecentDocuments.parseArchiveData(Data("not a plist".utf8)).isEmpty)
    }

    func testModernRecentDocumentsTakePrecedenceAndClearedHistoryStaysCleared() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("old.txt")
        let new = root.appendingPathComponent("current-project", isDirectory: true)
        try Data().write(to: old)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: false)
        func archive(_ urls: [URL], format: String) throws {
            let items = try urls.map { ["Bookmark": try $0.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)] }
            let data = try NSKeyedArchiver.archivedData(withRootObject: ["items": items], requiringSecureCoding: true)
            try data.write(to: root.appendingPathComponent("com.fixture.editor." + format))
        }
        try archive([old], format: "sfl3")
        XCTAssertEqual(SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.Fixture.Editor", limit: 10, baseDirectory: root).map(\.lastPathComponent), ["old.txt"])
        try archive([new], format: "sfl4")
        XCTAssertTrue(SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.Fixture.Editor", limit: 0, baseDirectory: root).isEmpty)
        XCTAssertEqual(SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.Fixture.Editor", limit: 10, baseDirectory: root).map(\.lastPathComponent), ["current-project"])
        try archive([], format: "sfl4")
        XCTAssertTrue(SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.Fixture.Editor", limit: 10, baseDirectory: root).isEmpty)
        try Data("corrupt".utf8).write(to: root.appendingPathComponent("com.fixture.editor.sfl4"))
        XCTAssertTrue(SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.Fixture.Editor", limit: 10, baseDirectory: root).isEmpty)
    }

    func testReadOnlyCurrentVSCodeRecentDocumentFormat() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_RECENTS_LIVE"] == "1" else {
            throw XCTSkip("Opt-in read-only current system VS Code recent list")
        }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments")
        let archive = root.appendingPathComponent("com.microsoft.vscode.sfl4")
        guard FileManager.default.fileExists(atPath: archive.path) else { throw XCTSkip("No VS Code .sfl4 on this system") }
        guard SpatialDockRecentDocuments.defaultLimit > 0 else { throw XCTSkip("Recent items disabled by system settings") }
        let start = ProcessInfo.processInfo.systemUptime
        let result = SpatialDockRecentDocuments.recentURLs(bundleIdentifier: "com.microsoft.VSCode", baseDirectory: root)
        XCTAssertFalse(result.isEmpty, "Current .sfl4 recents should be recognized")
        XCTAssertLessThanOrEqual(result.count, SpatialDockRecentDocuments.defaultLimit)
        print(String(format: "Native current-format VS Code recent documents: %d entries, %.2fms (names omitted)", result.count, (ProcessInfo.processInfo.systemUptime - start)*1000))
    }

    func testAutomaticNewWindowOnlyAcceptsExplicitStandardEnabledPressAction() {
        func eligible(_ title: String, role: String? = "AXMenuItem", enabled: Bool? = true,
                      actions: [String] = ["AXPress"]) -> Bool {
            SpatialDockQuickActions.isEligibleNewWindowAction(title: title, role: role,
                                                             enabled: enabled, actionNames: actions)
        }
        for title in ["New Window", " New Finder Window ", "NEW BROWSER WINDOW", "New Terminal Window", "新建窗口", "新建访达窗口", "新建终端窗口"] {
            XCTAssertTrue(eligible(title), title)
        }
        for title in ["New Window…", "New Window...", "New Tab", "New Private Window", "New Incognito Window", "New Document", "New Note", "Close Window", "新建文稿", "新建标签页", "新建无痕窗口", "新建窗口选项", ""] {
            XCTAssertFalse(eligible(title), title)
        }
        XCTAssertFalse(eligible("New Window", enabled: false))
        XCTAssertFalse(eligible("New Window", enabled: nil))
        XCTAssertFalse(eligible("New Window", role: nil))
        XCTAssertFalse(eligible("New Window", role: "AXButton"))
        XCTAssertFalse(eligible("New Window", actions: []))
        XCTAssertFalse(eligible("New Window", actions: ["AXShowMenu"]))
        XCTAssertTrue(eligible("New Window", actions: ["AXShowMenu", "AXPress"]))
    }

    func testExplicitActionRankingKeepsDistinctWindowAndCreationCommands() {
        func a(_ title: String, _ menu: String = "File", _ rank: Int) -> SpatialDockAppAction {
            .init(title: title, menuTitle: menu, itemTitle: title, priority: rank)
        }
        let rows = [a("New Window", "File", 0), a("New Private Window", "File", 1),
                    a("New Tab", "File", 2), a("New Terminal Tab", "Shell", 2),
                    a("New Chat", "File", 4), a("New Chat", "Window", 4),
                    a("New Session", "File", 4)]
        let ranked = SpatialDockQuickActions.rankedUnique(rows, limit: 8)
        XCTAssertEqual(Set(ranked.map(\.title)), ["New Window", "New Private Window", "New Tab",
            "New Terminal Tab", "New Session"])
        XCTAssertEqual(ranked.first?.title, "New Window")
        XCTAssertEqual(SpatialDockQuickActions.rankedUnique(rows, limit: 1).first?.title, "New Window")
        XCTAssertEqual(SpatialDockQuickActions.explicitPriority(title: "Neues Dokument", menuTitle: "Datei", command: "N", modifiers: 0), 6)
        XCTAssertNil(SpatialDockQuickActions.explicitPriority(title: "Jump to Symbol", menuTitle: "Go", command: "T", modifiers: 0))
        XCTAssertNil(SpatialDockQuickActions.explicitPriority(title: "Delete", menuTitle: "Edit", command: "N", modifiers: 0))
        XCTAssertNil(SpatialDockQuickActions.explicitPriority(title: "Delete", menuTitle: "File", command: "N", modifiers: 0))
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "打开新的窗口"), 0)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "打开新的无痕式窗口"), 1)
        XCTAssertNil(SpatialDockQuickActions.explicitPriority(title: "Other", menuTitle: "File", command: "N", modifiers: 1))
        XCTAssertFalse(SpatialDockQuickActions.isCreationCommandContext(menuTitle: "Window", isApplicationMenu: false, command: nil))
        XCTAssertFalse(SpatialDockQuickActions.isCreationCommandContext(menuTitle: "历史记录", isApplicationMenu: false, command: "1"))
        XCTAssertTrue(SpatialDockQuickActions.isCreationCommandContext(menuTitle: "Shell", isApplicationMenu: false, command: nil))
        XCTAssertTrue(SpatialDockQuickActions.isCreationCommandContext(menuTitle: "窗口", isApplicationMenu: false, command: "N"))
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Terminal Tab"), 2)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新聊天"), 4)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Session"), 4)
        // An explicit creation command is not authority for automatic
        // current-Space window creation.
        XCTAssertFalse(SpatialDockQuickActions.isEligibleNewWindowAction(title: "New Session", role: "AXMenuItem", enabled: true, actionNames: ["AXPress"]))
    }

    func testReadOnlyLiveQuickActionDiscoveryForRunningApps() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_QUICK_ACTIONS_LIVE"] == "1",
              AXIsProcessTrusted() else { throw XCTSkip("Opt-in real Dock application command inventory; read-only") }
        let apps = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
        var positive = 0
        for app in apps.prefix(40) {
            let start = ProcessInfo.processInfo.systemUptime
            let actions = SpatialDockQuickActions.discover(pid: app.processIdentifier)
            if !actions.isEmpty { positive += 1 }
            XCTAssertEqual(Set(actions.map { SpatialDockQuickActions.normalizedTitle($0.title) }).count, actions.count)
            XCTAssertTrue(actions.allSatisfy { $0.reference != nil }, "External actions must have an original AX handle")
            print("DOCK_QUICK_ACTIONS_LIVE app=\(app.localizedName ?? "App") count=\(actions.count) ms=\(Int((ProcessInfo.processInfo.systemUptime-start)*1000)) actions=\(actions.map(\.title).joined(separator: "|"))")
        }
        print("DOCK_QUICK_ACTIONS_LIVE apps=\(apps.count) positive=\(positive)")
        guard positive > 0 else { throw XCTSkip("No accessible application quick actions during read-only sampling") }
    }

    /// Explicit right-click command on a disposable external fixture only.
    /// The fixture writes a counter rather than creating/activating a user window.
    func testLiveExactQuickActionExecutesOnceAndRejectsStaleTitle() throws {
        guard let raw = ProcessInfo.processInfo.environment["FINDERX_DOCK_QUICK_ACTION_FIXTURE_PID"],
              let pid = pid_t(raw), AXIsProcessTrusted(),
              let app = NSRunningApplication(processIdentifier: pid),
              app.bundleIdentifier?.hasPrefix("local.finderx.dockfixture.quickactions.") == true,
              let identity = SpatialDockProcessIdentity.read(app),
              let marker = ProcessInfo.processInfo.environment["FINDERX_DOCK_QUICK_ACTION_FIXTURE_MARKER"] else {
            throw XCTSkip("Opt-in owned Dock quick action fixture")
        }
        func count() -> Int { (try? String(contentsOfFile: marker, encoding: .utf8)).flatMap(Int.init) ?? 0 }
        let initial = count()
        let actions = SpatialDockQuickActions.discover(pid: pid)
        let win = try XCTUnwrap(actions.first(where: { $0.title == "New Window" }))
        XCTAssertTrue(actions.contains(where: { $0.title == "New Tab" }))
        XCTAssertFalse(actions.contains(where: { $0.title == "New Private Window" }), "Disabled rows must not be offered")
        var stale = SpatialDockAppAction(title: win.title, menuTitle: win.menuTitle, itemTitle: "Changed title",
            priority: win.priority, reference: win.reference)
        XCTAssertFalse(SpatialDockQuickActions.performNative(stale, pid: pid, expectedIdentity: identity))
        stale = .init(title: win.title, menuTitle: win.menuTitle, itemTitle: win.itemTitle, priority: win.priority)
        XCTAssertFalse(SpatialDockQuickActions.performNative(stale, pid: pid, expectedIdentity: identity))
        XCTAssertEqual(count(), initial)
        XCTAssertTrue(SpatialDockQuickActions.performNative(win, pid: pid, expectedIdentity: identity))
        let deadline = Date().addingTimeInterval(1)
        while count() == initial && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(count(), initial + 1)
    }

    func testQuickActionTitleClassificationAndSelfDiscovery() {
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建窗口"), 0)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Window"), 0)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建无痕式窗口"), 1)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Private Window"), 1)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建标签页"), 2)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New Tab"), 2)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建文稿…"), 3)
        XCTAssertNil(SpatialDockQuickActions.priority(for: "打印…"))
        XCTAssertNil(SpatialDockQuickActions.priority(for: "Close Window"))

        let ownActions = SpatialDockQuickActions.discover(pid: getpid())
        XCTAssertEqual(ownActions.map(\.itemTitle), ["newWindow", "newTab"])
    }

    func testNewWindowStaysFirstBesideCreationCommandsAndMnemonicTitles() {
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "New &&Window"), 0)
        XCTAssertEqual(SpatialDockQuickActions.priority(for: "新建窗口(&W)"), 0)
        XCTAssertEqual(SpatialDockQuickActions.normalizedTitle("New &&Window"), "new window")
        func a(_ title: String, _ menu: String = "File", _ rank: Int) -> SpatialDockAppAction {
            .init(title: title, menuTitle: menu, itemTitle: title, priority: rank)
        }
        let rows = [a("New Agent", "File", 5), a("New Terminal", "File", 5), a("New Browser", "File", 5),
                    a("New Window", "File", 0)]
        let ranked = SpatialDockQuickActions.rankedUnique(rows, limit: 8)
        XCTAssertEqual(ranked.map(\.title), ["New Window", "New Agent", "New Terminal", "New Browser"])
    }

    func testDuplicateNewWindowKeepsFileMenuCopyWhileOtherDuplicateTitlesStayHidden() {
        func a(_ title: String, _ menu: String, _ rank: Int) -> SpatialDockAppAction {
            .init(title: title, menuTitle: menu, itemTitle: title, priority: rank)
        }
        let rows = [a("New Window", "Window", 0), a("New Agent", "File", 5),
                    a("New Window", "File", 0), a("New Chat", "File", 4), a("New Chat", "Window", 4)]
        let ranked = SpatialDockQuickActions.rankedUnique(rows, limit: 8)
        XCTAssertEqual(ranked.filter { $0.title == "New Window" }.count, 1)
        XCTAssertEqual(ranked.first(where: { $0.title == "New Window" })?.menuTitle, "File")
        XCTAssertEqual(ranked.first?.title, "New Window")
        XCTAssertFalse(ranked.contains(where: { $0.title == "New Chat" }))
        XCTAssertTrue(ranked.contains(where: { $0.title == "New Agent" }))
    }

    func testNewWindowFallbackMarkerAndSelfProcessExecutionGuard() {
        let fallback = SpatialDockAppAction(
            title: "New Window",
            menuTitle: SpatialDockQuickActions.newWindowFallbackMenuTitle,
            itemTitle: SpatialDockQuickActions.newWindowFallbackMenuTitle,
            priority: 0
        )
        XCTAssertTrue(SpatialDockQuickActions.isNewWindowFallback(fallback))
        XCTAssertTrue(SpatialDockQuickActions.isNewWindowAction(fallback))
        XCTAssertNil(fallback.reference)
        let identity = SpatialDockProcessIdentity.launch(Date())
        XCTAssertFalse(SpatialDockQuickActions.performNative(fallback, pid: getpid(), expectedIdentity: identity))
        let missingHandle = SpatialDockAppAction(title: "New Agent", menuTitle: "File", itemTitle: "New Agent", priority: 5)
        XCTAssertFalse(SpatialDockQuickActions.performNative(missingHandle, pid: getpid(), expectedIdentity: identity))
        let cursor = URL(fileURLWithPath: "/Applications/Cursor.app")
        if FileManager.default.fileExists(atPath: cursor.path) {
            XCTAssertNotNil(SpatialDockQuickActions.vscodeNewWindowCLI(for: cursor))
        }
        XCTAssertNil(SpatialDockQuickActions.vscodeNewWindowCLI(for: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")))
    }



    func testNativeBackgroundMenuMirrorsDockRecentsOptionsOpenAndStopOrder() {
        XCTAssertEqual(
            SpatialDockNativeBackgroundMenuLayout.rows(recentNames: [], includesOptions: true),
            [.options, .divider, .open, .stop]
        )
        XCTAssertEqual(
            SpatialDockNativeBackgroundMenuLayout.rows(recentNames: ["t_public_unit_config_72_73.sql"], includesOptions: true),
            [.recent("t_public_unit_config_72_73.sql"), .divider, .options, .divider, .open, .stop]
        )
        XCTAssertEqual(
            SpatialDockNativeBackgroundMenuLayout.rows(recentNames: ["a.txt", "b.txt"], includesOptions: false),
            [.recent("a.txt"), .recent("b.txt"), .divider, .open, .stop]
        )
    }

    @MainActor
    func testNativeBackgroundStopTargetsOnlySameInstallationPath() throws {
        // Synthetic NSRunningApplication instances are unavailable; validate the
        // pure path predicate against the installed FinderX / system apps we can read.
        let path = "/Applications/Antigravity.app"
        let key = SpatialDockNativeTileSnapshot.pathKey(path)
        XCTAssertEqual(key, path)

        // A helper packaged inside the .app belongs to the tile.
        let helper = URL(fileURLWithPath: path + "/Contents/Frameworks/Antigravity Helper.app")
        XCTAssertTrue(SpatialDockNativeTileSnapshot.pathKey(helper.path).hasPrefix(key + "/"))

        // A different installation with the same leaf name must not match.
        let other = "/Users/Shared/Apps/Antigravity.app"
        XCTAssertFalse(SpatialDockNativeTileSnapshot.pathKey(other) == key)
        XCTAssertFalse(SpatialDockNativeTileSnapshot.pathKey(other).hasPrefix(key + "/"))

        // Live safety: stopRunningInBackground for a path with no matching
        // processes returns an empty list and does not throw.
        let missingPath = "/Applications/FinderX-Does-Not-Exist-" + UUID().uuidString + ".app"
        let missingBundle = "com.local.FinderX.missing-" + UUID().uuidString
        let stopped = SpatialDockNativeBackgroundPolicy.stopRunningInBackground(
            path: missingPath,
            bundleID: missingBundle
        )
        XCTAssertTrue(stopped.isEmpty)
    }

    @MainActor
    func testNativeBackgroundStopTerminatesNonAppKitHelperInsideAppBundle() throws {
        // Reproduce real macOS background tiles (e.g. ChatGPT / Electron helpers):
        // a non-AppKit process running from inside <App>.app/Contents/ is NOT in
        // NSWorkspace.runningApplications (or has .prohibited policy where
        // NSRunningApplication.terminate() returns false). stopRunningInBackground
        // must discover it by exact bundle path and terminate it cleanly.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderX-BGStop-" + UUID().uuidString, isDirectory: true)
        let appBundle = root.appendingPathComponent("Fixture.app", isDirectory: true)
        let helperDir = appBundle.appendingPathComponent("Contents/Resources/native", isDirectory: true)
        let siblingApp = root.appendingPathComponent("Fixture.app-other", isDirectory: true)
        let siblingDir = siblingApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: helperDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: siblingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let helperExec = helperDir.appendingPathComponent("bg-helper")
        let siblingExec = siblingDir.appendingPathComponent("sibling-helper")
        // A copied /bin/sleep is a platform binary and macOS SIGKILLs it as soon
        // as it runs outside /bin, so both fixture processes would exit on their
        // own and the sibling-isolation assertion would fail. Compile a tiny
        // sleeper instead, which keeps running until we signal it.
        let source = root.appendingPathComponent("sleeper.c")
        try "#include <unistd.h>\nint main(void) { for (;;) { sleep(30); } return 0; }\n".write(to: source, atomically: true, encoding: .utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/cc")
        compiler.arguments = ["-o", helperExec.path, source.path]
        try compiler.run()
        compiler.waitUntilExit()
        XCTAssertEqual(compiler.terminationStatus, 0, "Fixture sleeper must compile")
        try FileManager.default.copyItem(at: helperExec, to: siblingExec)

        let helperProc = Process()
        helperProc.executableURL = helperExec
        helperProc.arguments = ["30"]
        try helperProc.run()
        defer { if helperProc.isRunning { helperProc.terminate() } }

        let siblingProc = Process()
        siblingProc.executableURL = siblingExec
        siblingProc.arguments = ["30"]
        try siblingProc.run()
        defer { if siblingProc.isRunning { siblingProc.terminate() } }

        // Give the kernel a moment to publish exec paths.
        Thread.sleep(forTimeInterval: 0.05)

        let matched = SpatialDockNativeBackgroundPolicy.matchingProcessPIDs(path: appBundle.path)
        XCTAssertTrue(matched.contains(helperProc.processIdentifier), "Helper inside .app must be discovered")
        XCTAssertFalse(matched.contains(siblingProc.processIdentifier), "Sibling prefix path must never match")

        let stopped = SpatialDockNativeBackgroundPolicy.stopRunningInBackground(
            path: appBundle.path,
            bundleID: nil,
            from: [],
            includeBSDProcesses: true,
            escalateAfter: 0.3
        )
        XCTAssertEqual(stopped, [helperProc.processIdentifier])

        let deadline = Date().addingTimeInterval(2.0)
        while helperProc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertFalse(helperProc.isRunning, "Background helper process must exit after stopRunningInBackground")
        XCTAssertTrue(siblingProc.isRunning, "Unrelated sibling process must remain untouched")
    }

    func testAllSystemPIDsEnumeratesFullProcessTableWithoutQuarterTruncation() {
        // proc_listallpids returns PID count, NOT byte count. Dividing by
        // MemoryLayout<pid_t>.size truncated the scan to the newest ~25% of
        // PIDs and silently missed older background helpers (e.g. an app's
        // language_server) that live toward the tail of the table.
        let estimated = Int(proc_listallpids(nil, 0))
        XCTAssertGreaterThan(estimated, 16)
        let allPIDs = SpatialDockNativeBackgroundPolicy.allSystemPIDs()
        XCTAssertGreaterThan(allPIDs.count, estimated / 2,
                             "allSystemPIDs must not truncate proc_listallpids count by sizeof(pid_t)")
        XCTAssertTrue(allPIDs.contains(getpid()), "Current test process must be present")
        XCTAssertTrue(allPIDs.contains(1), "PID 1 (launchd) at tail of proc_listallpids must be reached")
    }

    @MainActor
    func testNativeBackgroundStopAlsoTerminatesExternalChildSpawnedByAppHelper() throws {
        // Background helpers inside <App>.app (such as Antigravity's
        // language_server) often spawn external workers (e.g. node/MCP servers)
        // outside the .app bundle that keep the app's coalition alive in Dock.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderX-BGTree-" + UUID().uuidString, isDirectory: true)
        let appBundle = root.appendingPathComponent("Fixture.app", isDirectory: true)
        let helperDir = appBundle.appendingPathComponent("Contents/Resources/bin", isDirectory: true)
        let externalDir = root.appendingPathComponent("external-worker", isDirectory: true)
        try FileManager.default.createDirectory(at: helperDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let helperExec = helperDir.appendingPathComponent("bg-parent")
        let childExec = externalDir.appendingPathComponent("worker-child")

        let childSource = root.appendingPathComponent("child.c")
        try "#include <unistd.h>\nint main(void) { for (;;) { sleep(30); } return 0; }\n"
            .write(to: childSource, atomically: true, encoding: .utf8)
        let parentSource = root.appendingPathComponent("parent.c")
        let parentC = [
            "#include <stdio.h>",
            "#include <unistd.h>",
            "int main(int argc, char **argv) {",
            "    if (argc < 2) return 2;",
            "    pid_t pid = fork();",
            "    if (pid == 0) { execl(argv[1], argv[1], (char *)0); _exit(127); }",
            "    printf(\"%d\\n\", (int)pid);",
            "    fflush(stdout);",
            "    for (;;) { sleep(30); }",
            "    return 0;",
            "}",
        ].joined(separator: "\n")
        try parentC.write(to: parentSource, atomically: true, encoding: .utf8)

        for (srcFile, outFile) in [(childSource, childExec), (parentSource, helperExec)] {
            let cc = Process()
            cc.executableURL = URL(fileURLWithPath: "/usr/bin/cc")
            cc.arguments = ["-o", outFile.path, srcFile.path]
            try cc.run()
            cc.waitUntilExit()
            XCTAssertEqual(cc.terminationStatus, 0)
        }

        let pipe = Pipe()
        let parentProc = Process()
        parentProc.executableURL = helperExec
        parentProc.arguments = [childExec.path]
        parentProc.standardOutput = pipe
        try parentProc.run()
        defer { if parentProc.isRunning { parentProc.terminate() } }

        // Read just the first line so we don't block waiting for EOF on an
        // inherited pipe fd held open by the sleeping parent/child.
        var lineBytes = Data()
        while true {
            let chunk = pipe.fileHandleForReading.readData(ofLength: 1)
            if chunk.isEmpty { break }
            if chunk[0] == 0x0A { break }
            lineBytes.append(chunk)
        }
        let childPID = try XCTUnwrap(
            Int32(String(decoding: lineBytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
            "Parent helper must report spawned child PID"
        )
        defer { _ = kill(childPID, SIGKILL) }

        Thread.sleep(forTimeInterval: 0.05)

        let matched = SpatialDockNativeBackgroundPolicy.matchingProcessPIDs(path: appBundle.path)
        XCTAssertTrue(matched.contains(parentProc.processIdentifier), "In-bundle parent helper must match")
        XCTAssertTrue(matched.contains(childPID), "External child spawned by in-bundle helper must also match")

        let stopped = SpatialDockNativeBackgroundPolicy.stopRunningInBackground(
            path: appBundle.path,
            bundleID: nil,
            from: [],
            includeBSDProcesses: true,
            escalateAfter: 0.3
        )
        XCTAssertTrue(stopped.contains(parentProc.processIdentifier))
        XCTAssertTrue(stopped.contains(childPID))

        let deadline = Date().addingTimeInterval(2.0)
        while (parentProc.isRunning || kill(childPID, 0) == 0) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertFalse(parentProc.isRunning, "Parent helper must exit")
        XCTAssertNotEqual(kill(childPID, 0), 0, "External child process must also exit")
    }

}
