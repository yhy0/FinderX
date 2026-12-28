#if DEBUG
import AppKit
import ApplicationServices
import XCTest
@testable import FinderX

/// All mutable inputs are temporary database files, named pasteboards,
/// synthetic process IDs, or windows owned by the test process. No CGEvent
/// is posted to another process and no real process/AX action is performed.
final class MissingSearchClipboardAcceptanceTests: XCTestCase {
    @MainActor
    private func visibleDescendants(_ view: NSView) -> [NSView] {
        guard !view.isHiddenOrHasHiddenAncestor else { return [] }
        return [view] + view.subviews.flatMap { visibleDescendants($0) }
    }

    @MainActor
    private func waitUntil(_ label: String, timeout: TimeInterval = 5, _ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(predicate(), label)
    }

    private func temporaryDirectory(_ prefix: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @MainActor
    private func makeClipboardItem(kind: ClipboardContentKind, preview: String, rawType: NSPasteboard.PasteboardType,
                                   inline: String? = nil, path: URL? = nil, bytes: Int = 10, ocr: String? = nil) -> ClipboardItem {
        let id = UUID().uuidString
        return ClipboardItem(eventID: id, contentID: id, uniqueHash: id, kind: kind,
            pasteboardTypeRaw: rawType.rawValue, storageKind: path == nil ? .inline : .file,
            inlineText: inline, filePath: path?.path, previewText: preview, ocrText: ocr,
            byteSize: bytes, lineCount: 1, sourceAppName: "Fixture Source",
            sourceBundleID: "invalid.finderx.fixture", sourceAppPath: "", createdAt: Date(),
            isPinned: false, categoryTag: "")
    }

    @MainActor
    func testClipboardHistoryCardsRenderMixedMediaLongTextAndSourceAfterReuse() throws {
        _ = NSApplication.shared
        let root = try temporaryDirectory("FinderX-CardAcceptance-")
        defer { try? FileManager.default.removeItem(at: root) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 48,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<48 { for x in 0..<64 {
            bitmap.setColor(x < 32 ? .systemBlue : .systemGreen, atX: x, y: y)
        }}
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let imageURL = root.appendingPathComponent("fixture.png")
        try data.write(to: imageURL)
        let textURL = root.appendingPathComponent("fixture-document.txt")
        try Data("synthetic".utf8).write(to: textURL)
        let long = "Synthetic long line with 中文 " + String(repeating: "abcdefghijklmnopqrstuvwxyz0123456789 ", count: 10)
        let textItem = makeClipboardItem(kind: .text, preview: long, rawType: .string, inline: long, bytes: long.utf8.count)
        let imageItem = makeClipboardItem(kind: .image, preview: "Fixture image", rawType: .png,
                                          path: imageURL, bytes: data.count, ocr: "synthetic OCR")
        let fileItem = makeClipboardItem(kind: .file, preview: textURL.path, rawType: .fileURL, inline: textURL.path)
        let fixture = ClipboardDrawerController.makeCardVisualFixture(item: textItem)

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            fixture.view.appearance = NSAppearance(named: appearance)
            for item in [imageItem, fileItem, textItem] {
                fixture.configure(item)
                fixture.setSelected(true)
                if item.kind == .image {
                    waitUntil("decoded thumbnail must mount on the current card") {
                        let body = fixture.state.bodyFrame
                        return self.visibleDescendants(fixture.view).compactMap { $0 as? NSImageView }
                            .contains { $0.image != nil && body.intersects($0.convert($0.bounds, to: fixture.view)) }
                    }
                }
                let state = fixture.state
                let labels = visibleDescendants(fixture.view).compactMap { $0 as? NSTextField }
                let source = try XCTUnwrap(labels.first { $0.stringValue == item.displayAppName })
                XCTAssertGreaterThan(source.frame.width, 0)
                XCTAssertFalse(source.convert(source.bounds, to: fixture.view).intersects(state.bodyFrame))
                XCTAssertEqual(state.detail, item.footerSummary())
                XCTAssertEqual(state.footerAlpha, 1, accuracy: 0.001)
                XCTAssertFalse(state.footerFrame.intersects(state.actionsFrame))
                XCTAssertFalse(state.bodyFrame.intersects(state.actionsFrame))
                XCTAssertTrue(state.visibleBodyFrames.allSatisfy { state.bodyFrame.insetBy(dx: -3, dy: -2).contains($0) })
                XCTAssertEqual(state.detailColor.alphaComponent, 1, accuracy: 0.001)
                if item.kind == .text {
                    XCTAssertTrue(state.textVisible)
                    XCTAssertEqual(state.text, long)
                    XCTAssertTrue(state.wraps)
                    XCTAssertGreaterThan(state.textCellSize.height, 65)
                } else {
                    XCTAssertFalse(state.textVisible)
                    if item.kind == .file {
                        XCTAssertTrue(labels.contains { $0.stringValue == textURL.lastPathComponent })
                    }
                }
                fixture.setSelected(false)
                XCTAssertFalse(fixture.state.actionsVisible)
                XCTAssertEqual(fixture.state.footerFrame, state.footerFrame)
            }
        }
    }

    @MainActor
    func testClipboardPasteRestoresHistoricalPayloadInNamedBoardAndRejectsChangedTarget() throws {
        _ = NSApplication.shared
        let root = try temporaryDirectory("FinderX-PasteAcceptance-")
        defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard.withUniqueName()
        precondition(board.name != .general)
        defer { board.releaseGlobally() }
        let db = ClipboardDatabase(storageDirectory: root)
        let watcher = PasteboardChangeWatcher(readChangeCount: { board.changeCount }, schedulesTimer: false)
        let monitor = ClipboardMonitorService(pasteboard: board, database: db, watcher: watcher)
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let previous = defaults.volatileDomain(forName: domain)
        var overrides = previous
        overrides[AppSettingsKey.clipboardSoundEnabled.storageKey] = false
        overrides[AppSettingsKey.clipboardPasteAsPlainText.storageKey] = false
        overrides[AppSettingsKey.clipboardRemoveTrailingNewline.storageKey] = false
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(overrides, forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(previous, forName: domain)
        }

        // Exactly reproduce the historical capture's short base64 and
        // longer-than-48KiB fallback forms, through the isolated database.
        for count in [12, 52 * 1024] {
            let plain = String(repeating: "a", count: count)
            let rich = Data(("{\\rtf1\\ansi " + plain + "}").utf8)
            let payload = ClipboardDatabase.CapturePayload(uniqueHash: UUID().uuidString, kind: .richText,
                pasteboardTypeRaw: NSPasteboard.PasteboardType.rtf.rawValue, rawData: rich,
                inlineText: rich.count <= 48 * 1024 ? rich.base64EncodedString() : plain,
                previewText: String(plain.prefix(1200)), lineCount: 1, sourceAppName: "Fixture Source",
                sourceBundleID: "invalid.finderx.fixture", sourceAppPath: "", fileExtension: "rtf")
            let receipt = try XCTUnwrap(db.insertCapture(payload))
            let history = try XCTUnwrap(db.fetchItems(limit: 8).first { $0.eventID == receipt.eventID })
            XCTAssertEqual(history.resolvedData(), rich)
            XCTAssertEqual(history.resolvedPlainText(), plain)
            XCTAssertTrue(monitor.writeToPasteboard([history]))
            let written = monitor.lastSelfWriteChangeCount
            XCTAssertEqual(board.changeCount, written)
            XCTAssertEqual(board.data(forType: .rtf), rich, "Restored RTF must be original bytes, not a base64 string")
            XCTAssertEqual(board.string(forType: .string), plain)

            let intended = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 100),
                                    styleMask: [.titled], backing: .buffered, defer: false)
            let wrong = NSWindow(contentRect: intended.frame, styleMask: [.titled], backing: .buffered, defer: false)
            intended.isReleasedWhenClosed = false
            wrong.isReleasedWhenClosed = false
            defer { intended.close(); wrong.close() }
            // No key event is emitted; the recipient here is a guarded
            // named-board read, selected only by the production policy.
            func decision(_ target: NSWindow, expected: Int, currentGeneration: Bool = true) -> ClipboardDirectPastePolicy.Decision {
                ClipboardDirectPastePolicy.decide(generationMatches: currentGeneration, clipboardMatches: board.changeCount == expected,
                    targetExists: true, intentMatches: true, isFrontmost: true,
                    windowMatches: target === intended, timedOut: false)
            }
            XCTAssertEqual(decision(wrong, expected: written), .cancel)
            board.clearContents()
            XCTAssertTrue(board.setString("independently copied fixture", forType: .string))
            XCTAssertEqual(decision(intended, expected: written), .cancel)
            XCTAssertEqual(board.string(forType: .string), "independently copied fixture", "A cancellation must not overwrite a newer clipboard")
            XCTAssertTrue(monitor.writeToPasteboard([history]))
            let retry = monitor.lastSelfWriteChangeCount
            XCTAssertEqual(decision(intended, expected: retry, currentGeneration: false), .cancel)
            XCTAssertEqual(decision(intended, expected: retry), .deliver)
            XCTAssertEqual(board.data(forType: .rtf), rich)
            XCTAssertEqual(board.string(forType: .string), plain)
        }
        let legacy = makeClipboardItem(kind: .richText, preview: "legacy data",
            rawType: .rtf, inline: "legacy plain fallback")
        XCTAssertNil(legacy.resolvedData())
        XCTAssertTrue(monitor.writeToPasteboard([legacy]))
        XCTAssertEqual(board.string(forType: .string), "legacy plain fallback")
        XCTAssertNil(board.data(forType: .rtf), "Never label a historic plain fallback as RTF")
        // No production contract claims that the previous general clipboard
        // is restored after paste. These assertions cover historical payload
        // restoration, preservation of newer data on cancel and retry gating.
    }

    @MainActor
    func testNamedClipboardCapturePreservesDistinctRichTextFormatsAndDeduplicatesExactBytes() throws {
        _ = NSApplication.shared
        let root = try temporaryDirectory("FinderX-RTFCapture-")
        defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard.withUniqueName()
        precondition(board.name != .general)
        defer { board.releaseGlobally() }
        let db = ClipboardDatabase(storageDirectory: root)
        let watcher = PasteboardChangeWatcher(readChangeCount: { board.changeCount }, schedulesTimer: false)
        let monitor = ClipboardMonitorService(pasteboard: board, database: db, watcher: watcher)
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        overrides[AppSettingsKey.clipboardIgnoredApps.storageKey] = try JSONEncoder().encode([ClipboardIgnoredApp]())
        overrides[AppSettingsKey.clipboardPasteAsPlainText.storageKey] = false
        overrides[AppSettingsKey.clipboardRemoveTrailingNewline.storageKey] = false
        overrides[AppSettingsKey.clipboardSoundEnabled.storageKey] = false
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(overrides, forName: domain)
        defer {
            monitor.stopListening()
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let bold = Data("{\\rtf1\\ansi\\b Synthetic style}".utf8)
        let italic = Data("{\\rtf1\\ansi\\i Synthetic style}".utf8)
        monitor.startListening()
        var received: [ClipboardItem] = []
        for (i, data) in [bold, italic, bold].enumerated() {
            let item = NSPasteboardItem()
            item.setString("Synthetic style", forType: .string)
            item.setData(data, forType: .rtf)
            board.clearContents()
            XCTAssertTrue(board.writeObjects([item]))
            watcher.tick()
            waitUntil("named-board monitor captures event \(i + 1)") { db.countItems() == i + 1 }
            let capture = try XCTUnwrap(db.fetchItems(limit: 4).first)
            XCTAssertEqual(capture.resolvedData(), data)
            received.append(capture)
            // Allow finishRead to retire this generation before ticking the next.
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNotEqual(received[0].contentID, received[1].contentID)
        XCTAssertEqual(received[0].contentID, received[2].contentID, "Byte-identical RTF should reuse its content record")
        monitor.stopListening()
        for (item, expected) in zip(received, [bold, italic, bold]) {
            XCTAssertTrue(monitor.writeToPasteboard([item]))
            XCTAssertEqual(board.data(forType: .rtf), expected)
            XCTAssertEqual(board.string(forType: .string), "Synthetic style")
        }
    }

    @MainActor
    func testClipboardPasteFallbackFeedbackDisplaysCopyOnlyAndChangedClipboard() throws {
        _ = NSApplication.shared
        let unchanged = ClipboardDirectPastePolicy.fallbackFeedback(clipboardMatches: true)
        let changed = ClipboardDirectPastePolicy.fallbackFeedback(clipboardMatches: false)
        XCTAssertEqual(unchanged.title, L("已复制，未自动粘贴", "Copied · not auto-pasted"))
        XCTAssertEqual(unchanged.detail, L("原目标不可确认，请手动粘贴", "Original destination not verified; paste manually"))
        XCTAssertEqual(changed.title, L("剪贴板已变化，取消粘贴", "Clipboard changed · paste cancelled"))
        XCTAssertNil(changed.detail)
        XCTAssertNotEqual(unchanged.symbol, changed.symbol)
        for state in [unchanged, changed] {
            let hud = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
            defer { hud.dismissMotionFixture() }
            hud.presentStatusToastFixture(symbol: state.symbol, title: state.title, detail: state.detail,
                                         accentColor: .systemOrange, duration: 10)
            let panel = try XCTUnwrap(hud.motionFixturePanel)
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                panel.appearance = NSAppearance(named: appearance)
                let host = try XCTUnwrap(hud.motionFixtureView)
                host.layoutSubtreeIfNeeded()
                let labels = visibleDescendants(host).compactMap { $0 as? NSTextField }
                let title = try XCTUnwrap(labels.first { $0.stringValue == state.title })
                XCTAssertGreaterThan(title.frame.width, 0)
                XCTAssertGreaterThan(title.frame.height, 0)
                if let detail = state.detail {
                    let subtitle = try XCTUnwrap(labels.first { $0.stringValue == detail })
                    XCTAssertGreaterThan(subtitle.frame.width, 0)
                    XCTAssertFalse(title.convert(title.bounds, to: host).intersects(subtitle.convert(subtitle.bounds, to: host)))
                } else {
                    XCTAssertFalse(labels.contains { $0.stringValue == unchanged.detail })
                }
            }
        }
    }

    @MainActor
    private func invisibleSearchFixture() -> SpotlightSearchPanel {
        _ = NSApplication.shared
        let panel = SpotlightSearchPanel()
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.sharingType = .none
        panel.orderFrontRegardless()
        return panel
    }

    @MainActor
    func testSpotlightColdAppIconsHydrateOnlyAfterViewportRebindingWithoutStaleDelivery() throws {
        let root = try temporaryDirectory("FinderX-SearchAcceptance-")
        defer { try? FileManager.default.removeItem(at: root) }
        let apps = try (0..<120).map { index -> InstalledAppEntry in
            let label = String(format: "Synthetic tile %03d", index)
            let url = root.appendingPathComponent(label + ".app", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return InstalledAppEntry(url: url, displayName: label, rawName: label,
                                     bundleID: "invalid.finderx.fixture.\(index)", searchKey: label.lowercased())
        }
        let panel = invisibleSearchFixture()
        defer { panel.orderOut(nil); panel.close() }
        panel.installSyntheticAppsForKeyboardTesting(apps, width: 420) { _, _ in XCTFail("No launch in icon fixture") }
        panel.contentView?.layoutSubtreeIfNeeded()
        let oldTiles = panel.mountedSearchTilesForBenchmark
        XCTAssertFalse(oldTiles.isEmpty)
        XCTAssertNil(FileIconCache.shared.cachedIcon(forKey: apps[0].url.path, pointSize: 52),
                     "Cold rendering must not inline NSWorkspace lookup")
        panel.selectSyntheticResultForBenchmark(at: 110)
        panel.contentView?.layoutSubtreeIfNeeded()
        XCTAssertFalse(oldTiles.isDisjoint(with: panel.mountedSearchTilesForBenchmark), "Page jump should recycle tiles")
        XCTAssertEqual(panel.visibleSelectedAppForKeyboardTesting, apps[110].url)
        XCTAssertFalse(panel.selectedAppIconMatchesCacheForTesting)
        waitUntil("selected recycled tile receives its own cached icon", timeout: 8) {
            panel.selectedAppIconMatchesCacheForTesting
        }
        XCTAssertNil(FileIconCache.shared.cachedIcon(forKey: apps[0].url.path, pointSize: 52),
                     "Outgoing viewport request should be cancelled, not hydrated after recycling")
        XCTAssertEqual(panel.visibleSelectedAppForKeyboardTesting, apps[110].url)
        panel.orderOut(nil)
        XCTAssertEqual(panel.mountedSearchResultCountForBenchmark, 0)
    }

    @MainActor
    func testSpotlightCancelsOldDiskQueryAndStaleSyntheticAppActivation() throws {
        let root = try temporaryDirectory("FinderX-SearchAcceptance-")
        defer { try? FileManager.default.removeItem(at: root) }
        for i in 0..<220 {
            try Data("fixture".utf8).write(to: root.appendingPathComponent("old-needle-\(i).txt"))
        }
        let latest = root.appendingPathComponent("new-needle.txt")
        try Data("latest".utf8).write(to: latest)
        let panel = invisibleSearchFixture()
        defer { panel.orderOut(nil); panel.close() }
        panel.startScopedDiskSearchForAcceptanceTesting(root: root, query: "old-needle")
        let old = panel.acceptanceSearchGeneration
        XCTAssertTrue(panel.acceptanceSearchBusy)
        panel.changeSearchTextForAcceptanceTesting("new-needle")
        XCTAssertGreaterThan(panel.acceptanceSearchGeneration, old)
        XCTAssertTrue(panel.acceptanceSearchURLs.isEmpty, "Old file candidates must become unavailable before debounce")
        XCTAssertNil(panel.selectedSearchResultIDForBenchmark)
        waitUntil("new isolated filename query completes without stale results") {
            !panel.acceptanceSearchBusy && panel.acceptanceSearchURLs == [latest.standardizedFileURL]
        }

        let appURL = root.appendingPathComponent("SyntheticOldApplication.app")
        let app = InstalledAppEntry(url: appURL, displayName: "Synthetic Old", rawName: "Synthetic Old",
            bundleID: "invalid.finderx.fixture", searchKey: "synthetic old")
        var launches: [URL] = []
        panel.installSyntheticAppsForKeyboardTesting([app]) { entry, _ in launches.append(entry.url) }
        XCTAssertNotNil(panel.selectedSearchResultIDForBenchmark)
        panel.changeSearchTextForAcceptanceTesting("nomatchingfixture")
        XCTAssertNil(panel.selectedSearchResultIDForBenchmark)
        XCTAssertTrue(panel.control(panel.appGridInputForKeyboardTesting, textView: NSTextView(),
                                    doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertTrue(launches.isEmpty)
        panel.cancelOperation(nil)
        XCTAssertFalse(panel.appGridExpandedForKeyboardTesting)
        panel.orderOut(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        XCTAssertTrue(launches.isEmpty)
        XCTAssertFalse(panel.acceptanceSearchBusy)
        XCTAssertEqual(panel.mountedSearchResultCountForBenchmark, 0)
    }

    @MainActor
    func testSpotlightDismissDuringSearchAndReopenScopedQueryRestoresSelection() throws {
        let root = try temporaryDirectory("FinderX-SearchAcceptance-")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("first-fixture.txt")
        let b = root.appendingPathComponent("second-fixture.txt")
        try Data("first".utf8).write(to: a)
        try Data("second".utf8).write(to: b)
        let panel = invisibleSearchFixture()
        defer { panel.orderOut(nil); panel.close() }
        panel.startScopedDiskSearchForAcceptanceTesting(root: root, query: "first")
        let cancelled = panel.acceptanceSearchGeneration
        panel.orderOut(nil)
        XCTAssertGreaterThan(panel.acceptanceSearchGeneration, cancelled)
        XCTAssertFalse(panel.acceptanceSearchBusy)
        XCTAssertTrue(panel.acceptanceResultIDs.isEmpty)
        XCTAssertEqual(panel.mountedSearchResultCountForBenchmark, 0)
        panel.orderFrontRegardless()
        panel.startScopedDiskSearchForAcceptanceTesting(root: root, query: "second")
        waitUntil("reopened fixture must accept new query and recover selection") {
            !panel.acceptanceSearchBusy && panel.acceptanceSearchURLs == [b.standardizedFileURL]
        }
        XCTAssertEqual(panel.visibleSelectedFileForBenchmark, b.standardizedFileURL)
        XCTAssertEqual(panel.appGridInputForKeyboardTesting.stringValue, "second")
        panel.cancelOperation(nil)
        XCTAssertFalse(panel.appGridExpandedForKeyboardTesting)
        XCTAssertTrue(panel.acceptanceResultIDs.isEmpty)
    }

    @MainActor
    func testSpotlightSearchVisibleLongNamePathShortcutAndIMESelectionOwnership() throws {
        let root = try temporaryDirectory("FinderX-SearchAcceptance-")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Synthetic parent with a long directory name", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("长名称-" + String(repeating: "very-long-name-", count: 10) + "fixture.txt")
        try Data("synthetic".utf8).write(to: file)
        let item = try XCTUnwrap(FileItem(url: file))
        let panel = invisibleSearchFixture()
        defer { panel.orderOut(nil); panel.close() }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            panel.appearance = NSAppearance(named: appearance)
            panel.installSyntheticSearchResultsForBenchmark([item])
            panel.selectSyntheticResultForBenchmark(at: 0)
            let host = try XCTUnwrap(panel.contentView)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(panel.visibleSelectedFileForBenchmark, file.standardizedFileURL)
            let labels = visibleDescendants(host).compactMap { $0 as? NSTextField }
            let names = labels.filter { $0.stringValue == item.name }
            XCTAssertFalse(names.isEmpty)
            XCTAssertTrue(names.contains { $0.lineBreakMode == .byTruncatingMiddle && $0.frame.width > 0 })
            let source = try XCTUnwrap(labels.first { $0.toolTip == file.path })
            XCTAssertGreaterThan(source.frame.width, 0)
            XCTAssertTrue(labels.contains { $0.stringValue == folder.path })
            XCTAssertTrue(panel.acceptanceHintLabel.stringValue.contains("Esc"))
            XCTAssertTrue(panel.acceptanceHintLabel.stringValue.contains("Space"))
        }
        let apps = ["Synthetic Alpha", "Synthetic Beta"].map { name in
            InstalledAppEntry(url: root.appendingPathComponent(name + ".app"), displayName: name, rawName: name,
                              bundleID: "invalid.finderx.fixture", searchKey: name.lowercased())
        }
        var launches = 0
        panel.installSyntheticAppsForKeyboardTesting(apps) { _, _ in launches += 1 }
        let input = panel.appGridInputForKeyboardTesting
        XCTAssertTrue(panel.makeFirstResponder(input))
        let editor = try XCTUnwrap(input.currentEditor() as? NSTextView)
        XCTAssertTrue(panel.firstResponder === editor)
        editor.setMarkedText("Synthetic", selectedRange: NSRange(location: 9, length: 0),
            replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        XCTAssertTrue(editor.hasMarkedText())
        let selected = panel.selectedSearchResultIDForBenchmark
        XCTAssertFalse(panel.control(input, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(panel.selectedSearchResultIDForBenchmark, selected)
        XCTAssertFalse(panel.control(input, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(launches, 0)
        editor.unmarkText()
    }

    @MainActor
    func testSpotlightCommandsRejectPartialFrameAndRecoverVerificationAfterTimeout() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 320, height: 280),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let area = CGRect(x: 0, y: 0, width: 1000, height: 660)
        let left = CGRect(x: 0, y: 0, width: 500, height: 660)
        XCTAssertFalse(WindowManagementService.verifiesAXFrame(sizeResult: .success, positionResult: .success,
            actual: CGRect(x: 0, y: 0, width: 320, height: 660), target: left))
        XCTAssertFalse(WindowManagementService.verifiesAXFrame(sizeResult: .cannotComplete, positionResult: .success,
            actual: left, target: left))
        WindowManagementService.snapFixture(window, action: .leftHalf, workArea: area)
        XCTAssertEqual(window.frame, left)
        XCTAssertTrue(WindowManagementService.verifiesAXFrame(sizeResult: .success, positionResult: .success,
            actual: window.frame, target: left))

        let pid: Int32 = 9_000_001
        let identity = ProcessStartIdentity(seconds: 1, microseconds: 2, uid: getuid())
        let still = await PortManagerService.verifyExit(pid: pid, expected: identity, attempts: 2, interval: 1) { _, _ in .running }
        let unknown = await PortManagerService.verifyExit(pid: pid, expected: identity, attempts: 2, interval: 1) { _, _ in .unknown }
        let retried = await PortManagerService.verifyExit(pid: pid, expected: identity, attempts: 1, interval: 1) { _, _ in .exited }
        XCTAssertEqual(still, .stillRunning)
        XCTAssertEqual(unknown, .unverified)
        XCTAssertEqual(retried, .exited)
        let name = "Synthetic process"
        let proc = QuickProcessEntry(pid: pid, name: name, cpuPercent: 1, memoryBytes: 1024,
                                     executablePath: nil, bundleURL: nil, startIdentity: identity)
        let panel = invisibleSearchFixture()
        defer { panel.orderOut(nil); panel.close() }
        panel.installSyntheticProcessCommandsForAcceptanceTesting([proc])
        let initial = panel.acceptanceResultIDs
        XCTAssertEqual(initial.count, 1)
        panel.showTerminationReceiptForAcceptanceTesting(still, pid: pid, identity: identity, name: name)
        XCTAssertEqual(panel.acceptanceResultIDs, initial)
        panel.showTerminationReceiptForAcceptanceTesting(unknown, pid: pid, identity: identity, name: name)
        XCTAssertEqual(panel.acceptanceResultIDs, initial)
        panel.showTerminationReceiptForAcceptanceTesting(retried, pid: pid, identity: identity, name: name)
        XCTAssertTrue(panel.acceptanceResultIDs.isEmpty)
        XCTAssertEqual(panel.acceptanceStatusLabel.stringValue, L("已确认进程退出：\(name)", "Process exit confirmed: \(name)"))
    }

    @MainActor
    func testSpotlightCommandRowsAndReceiptsDistinguishUnknownRunningAndConfirmedExit() throws {
        let panel = invisibleSearchFixture()
        defer { panel.orderOut(nil); panel.close() }
        let pid: Int32 = 9_000_002
        let name = "Synthetic command"
        let identity = ProcessStartIdentity(seconds: 5, microseconds: 6, uid: getuid())
        let invalid = QuickProcessEntry(pid: pid, name: name, cpuPercent: 1, memoryBytes: 2048,
                                        executablePath: "/synthetic/path", bundleURL: nil)
        let verified = QuickProcessEntry(pid: pid, name: name, cpuPercent: 1, memoryBytes: 2048,
                                         executablePath: "/synthetic/path", bundleURL: nil, startIdentity: identity)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            panel.appearance = NSAppearance(named: appearance)
            panel.installWindowCommandsForAcceptanceTesting()
            panel.selectSyntheticResultForBenchmark(at: 0)
            let host = try XCTUnwrap(panel.contentView)
            host.layoutSubtreeIfNeeded()
            var labels = visibleDescendants(host).compactMap { $0 as? NSTextField }
            XCTAssertTrue(labels.contains { $0.stringValue == WindowSnapAction.leftHalf.title })
            let shortcut = AppSettings.shared.windowManagementShortcut(for: .leftHalf).displayString
            XCTAssertTrue(labels.contains { $0.stringValue == shortcut })
            XCTAssertTrue(panel.acceptanceHintLabel.stringValue.contains("Esc"))
            panel.installSyntheticProcessCommandsForAcceptanceTesting([invalid])
            panel.rejectSelectedUnknownProcessForAcceptanceTesting()
            XCTAssertEqual(panel.acceptanceStatusLabel.stringValue, L("无法安全确认该进程", "Cannot safely identify this process"))
            panel.installSyntheticProcessCommandsForAcceptanceTesting([verified])
            panel.showTerminationReceiptForAcceptanceTesting(.stillRunning, pid: pid, identity: identity, name: name)
            let running = L("\(name) 仍在运行，可能正在等待退出确认。", "\(name) is still running; it may be waiting for confirmation.")
            XCTAssertEqual(panel.acceptanceStatusLabel.stringValue, running)
            XCTAssertEqual(panel.acceptanceStatusLabel.toolTip, running)
            panel.showTerminationReceiptForAcceptanceTesting(.unverified, pid: pid, identity: identity, name: name)
            let failure = L("无法确认 \(name) 已退出，请刷新。", "Could not verify whether \(name) exited. Refresh to check.")
            XCTAssertEqual(panel.acceptanceStatusLabel.stringValue, failure)
            XCTAssertEqual(panel.acceptanceStatusLabel.toolTip, failure)
            panel.showTerminationReceiptForAcceptanceTesting(.cancelled, pid: pid, identity: identity, name: name)
            XCTAssertEqual(panel.acceptanceStatusLabel.stringValue, failure)
            panel.showTerminationReceiptForAcceptanceTesting(.exited, pid: pid, identity: identity, name: name)
            let confirmed = L("已确认进程退出：\(name)", "Process exit confirmed: \(name)")
            XCTAssertEqual(panel.acceptanceStatusLabel.stringValue, confirmed)
            XCTAssertEqual(panel.acceptanceStatusLabel.toolTip, confirmed)
            host.layoutSubtreeIfNeeded()
            labels = visibleDescendants(host).compactMap { $0 as? NSTextField }
            XCTAssertTrue(labels.contains { $0 === panel.acceptanceStatusLabel })
            XCTAssertGreaterThan(panel.acceptanceStatusLabel.frame.width, 0)
            XCTAssertGreaterThan(panel.acceptanceStatusLabel.frame.height, 0)
        }
    }
}
#endif
