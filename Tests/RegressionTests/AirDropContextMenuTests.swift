import AppKit
import XCTest
@testable import FinderX

@MainActor
private final class AirDropSessionFixture: AirDropSharingSession {
    var supported = true
    var checked: [[URL]] = []
    var shared: [[URL]] = []
    weak var sourceWindow: NSWindow?
    var completion: ((AirDropShareResult) -> Void)?
    var onCapabilityCheck: (() -> Void)?

    func canShare(_ urls: [URL]) -> Bool {
        checked.append(urls)
        onCapabilityCheck?()
        return supported
    }

    func share(_ urls: [URL], from window: NSWindow?, completion: @escaping (AirDropShareResult) -> Void) {
        shared.append(urls)
        sourceWindow = window
        self.completion = completion
    }
}

final class AirDropContextMenuTests: XCTestCase {
    @MainActor
    private func makeFixture() throws -> (root: URL, file: FileItem, folder: FileItem) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderX-AirDrop-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("synthetic.txt")
        let folder = root.appendingPathComponent("Synthetic Folder", isDirectory: true)
        try Data("disposable fixture".utf8).write(to: file)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return (root, try XCTUnwrap(FileItem(url: file)), try XCTUnwrap(FileItem(url: folder)))
    }

    @MainActor
    private func item(in menu: NSMenu) -> NSMenuItem? {
        menu.items.first { $0.title == L("隔空投送…", "AirDrop…") }
    }

    @MainActor
    private func activate(_ item: NSMenuItem, until completed: () -> Bool) throws {
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        let deadline = Date().addingTimeInterval(2)
        while !completed() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(completed(), "Menu action must complete before the next test state changes")
    }

    @MainActor
    func testFinderMenuAirDropSingleFileFolderAndMixedSelectionWithoutOpeningWorkspace() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let session = AirDropSessionFixture()
        var feedback: [AirDropCoordinator.Feedback] = []
        let coordinator = AirDropCoordinator(makeSession: { session }, feedback: { event, _ in feedback.append(event) })
        var openedWorkspace = false
        let handler = FinderContextMenuActions(directory: fixture.root) { _, _ in
            openedWorkspace = true
            return nil
        }
        let background = ContextMenuBuilder.buildMenu(for: [], handler: handler, airDrop: coordinator)
        XCTAssertNil(item(in: background), "Empty space must not offer a share action")
        XCTAssertTrue(session.checked.isEmpty)

        for items in [[fixture.file], [fixture.folder], [fixture.file, fixture.folder]] {
            let urls = items.map(\.url)
            let count = session.shared.count
            let checkCount = session.checked.count
            let menu = ContextMenuBuilder.buildMenu(for: items, handler: handler, airDrop: coordinator)
            let command = try XCTUnwrap(item(in: menu))
            XCTAssertTrue(command.isEnabled)
            XCTAssertNil(command.submenu, "AirDrop must be available directly, without the Share submenu")
            XCTAssertNotNil(command.image)
            XCTAssertTrue(menu.items.contains { $0.title == L("共享…", "Share…") })
            XCTAssertEqual(session.checked.count, checkCount, "No system capability probe during menu construction")
            XCTAssertEqual(session.shared.count, count, "Building a menu must never send items")
            try activate(command, until: { session.shared.count > count })
            XCTAssertEqual(session.shared.count, count + 1)
            XCTAssertEqual(session.shared.last, urls)
            XCTAssertEqual(session.checked.last, urls, "Capability must be rechecked after menu activation")
            XCTAssertNil(session.sourceWindow)
            XCTAssertFalse(openedWorkspace)
            let detail = urls.count == 1 ? urls[0].lastPathComponent : L("共 \(urls.count) 项", "\(urls.count) items")
            XCTAssertEqual(feedback.last, .started(detail))
            let callback = try XCTUnwrap(session.completion)
            callback(.cancelled)
            XCTAssertEqual(feedback.last, .finished(.cancelled, detail: detail))
            let feedbackCount = feedback.count
            callback(.completed)
            XCTAssertEqual(feedback.count, feedbackCount, "Ignore redundant callbacks after cancellation")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.file.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.folder.url.path))
        XCTAssertEqual(try Data(contentsOf: fixture.file.url), Data("disposable fixture".utf8))
    }

    @MainActor
    func testInternalPaneMenuUsesItsOwnWindowAndReportsCompletion() throws {
        _ = NSApplication.shared
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let pane = FilePaneViewController(paneIndex: 0, initialURL: fixture.root, folderSizesEnabled: { false })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = pane
        defer { pane.setUpdatesPaused(true); window.contentViewController = nil; window.close() }
        let session = AirDropSessionFixture()
        var feedback: [AirDropCoordinator.Feedback] = []
        let coordinator = AirDropCoordinator(makeSession: { session }, feedback: { event, _ in feedback.append(event) })
        let menu = ContextMenuBuilder.buildMenu(for: [fixture.file], handler: pane, airDrop: coordinator)
        try activate(try XCTUnwrap(item(in: menu)), until: { !session.shared.isEmpty })
        XCTAssertTrue(session.sourceWindow === window)
        XCTAssertEqual(session.shared, [[fixture.file.url]])
        session.completion?(.completed)
        XCTAssertEqual(feedback.last, .finished(.completed, detail: fixture.file.name))
    }

    @MainActor
    func testUnavailableAndStaleSelectionNeverInvokesSharing() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let session = AirDropSessionFixture()
        var feedback: [AirDropCoordinator.Feedback] = []
        let coordinator = AirDropCoordinator(makeSession: { session }, feedback: { event, _ in feedback.append(event) })
        let handler = FinderContextMenuActions(directory: fixture.root) { _, _ in nil }
        session.supported = false
        let unavailable = ContextMenuBuilder.buildMenu(for: [fixture.file], handler: handler, airDrop: coordinator)
        let unavailableItem = try XCTUnwrap(item(in: unavailable))
        XCTAssertTrue(unavailableItem.isEnabled, "Do not block menu construction with a cold capability lookup")
        XCTAssertTrue(session.checked.isEmpty)
        var feedbackCount = feedback.count
        try activate(unavailableItem, until: { feedback.count > feedbackCount })
        XCTAssertEqual(feedback.last, .unavailable)
        XCTAssertTrue(session.shared.isEmpty)

        let absent = AirDropCoordinator(makeSession: { nil }, feedback: { event, _ in feedback.append(event) })
        let absentMenu = ContextMenuBuilder.buildMenu(for: [fixture.file], handler: handler, airDrop: absent)
        feedbackCount = feedback.count
        try activate(try XCTUnwrap(item(in: absentMenu)), until: { feedback.count > feedbackCount })
        XCTAssertEqual(feedback.last, .unavailable)
        coordinator.send([], from: nil)
        XCTAssertEqual(feedback.last, .noSelection)

        session.supported = true
        let changing = ContextMenuBuilder.buildMenu(for: [fixture.file], handler: handler, airDrop: coordinator)
        let previouslyEnabled = try XCTUnwrap(item(in: changing))
        XCTAssertTrue(previouslyEnabled.isEnabled)
        session.supported = false
        feedbackCount = feedback.count
        try activate(previouslyEnabled, until: { feedback.count > feedbackCount })
        XCTAssertEqual(feedback.last, .unavailable)
        XCTAssertTrue(session.shared.isEmpty)

        session.supported = true
        let stale = ContextMenuBuilder.buildMenu(for: [fixture.file, fixture.folder], handler: handler, airDrop: coordinator)
        let command = try XCTUnwrap(item(in: stale))
        XCTAssertTrue(command.isEnabled)
        try FileManager.default.removeItem(at: fixture.folder.url)
        feedbackCount = feedback.count
        try activate(command, until: { feedback.count > feedbackCount })
        XCTAssertEqual(feedback.last, .missingItems, "Do not silently AirDrop the remaining portion of a stale selection")
        XCTAssertTrue(session.shared.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.file.url.path))

        // An unobservable/missing identity cannot create a valid menu action.
        let missingMenu = ContextMenuBuilder.buildMenu(for: [fixture.folder], handler: handler, airDrop: coordinator)
        XCTAssertFalse(try XCTUnwrap(item(in: missingMenu)).isEnabled)

        // A different file at the exact same path is not the original selection.
        let replaced = ContextMenuBuilder.buildMenu(for: [fixture.file], handler: handler, airDrop: coordinator)
        let old = fixture.root.appendingPathComponent("original.txt")
        try FileManager.default.moveItem(at: fixture.file.url, to: old)
        try Data("replacement".utf8).write(to: fixture.file.url)
        feedbackCount = feedback.count
        try activate(try XCTUnwrap(item(in: replaced)), until: { feedback.count > feedbackCount })
        XCTAssertEqual(feedback.last, .missingItems)
        XCTAssertTrue(session.shared.isEmpty)
        XCTAssertEqual(try Data(contentsOf: old), Data("disposable fixture".utf8))
        XCTAssertEqual(try Data(contentsOf: fixture.file.url), Data("replacement".utf8))

        // Even a replacement during the system capability probe is rejected.
        let replacedDuringProbe = ContextMenuBuilder.buildMenu(for: [fixture.file], handler: handler, airDrop: coordinator)
        var replacementError: Error?
        session.onCapabilityCheck = {
            do {
                try FileManager.default.moveItem(at: fixture.file.url, to: fixture.root.appendingPathComponent("before-probe.txt"))
                try Data("after probe".utf8).write(to: fixture.file.url)
            } catch { replacementError = error }
        }
        feedbackCount = feedback.count
        try activate(try XCTUnwrap(item(in: replacedDuringProbe)), until: { feedback.count > feedbackCount })
        XCTAssertNil(replacementError)
        XCTAssertEqual(feedback.last, .missingItems)
        XCTAssertTrue(session.shared.isEmpty)
        session.onCapabilityCheck = nil

        // Resolved symlink target replacement cannot silently change what is shared.
        let linked = fixture.root.appendingPathComponent("linked.txt")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: fixture.file.url)
        let linkedMenu = ContextMenuBuilder.buildMenu(for: [try XCTUnwrap(FileItem(url: linked))], handler: handler, airDrop: coordinator)
        try FileManager.default.moveItem(at: fixture.file.url, to: fixture.root.appendingPathComponent("old-target.txt"))
        try Data("new target".utf8).write(to: fixture.file.url)
        feedbackCount = feedback.count
        try activate(try XCTUnwrap(item(in: linkedMenu)), until: { feedback.count > feedbackCount })
        XCTAssertEqual(feedback.last, .missingItems)
        XCTAssertTrue(session.shared.isEmpty)
    }

    @MainActor
    func testSystemCancellationAndSheetDismissalFeedback() {
        XCTAssertEqual(AirDropShareResult(error: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)), .cancelled)
        XCTAssertEqual(AirDropShareResult(error: CancellationError()), .cancelled)
        XCTAssertEqual(AirDropShareResult(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)), .cancelled)
        let wrappedCancel = NSError(
            domain: "com.apple.sharing",
            code: 1,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)]
        )
        XCTAssertEqual(AirDropShareResult(error: wrappedCancel), .cancelled)
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
        XCTAssertEqual(AirDropShareResult(error: error), .failed(error.localizedDescription))

        // AppKit invokes `didShareItems` even when the user cancels/closes the
        // AirDrop sheet without sending. Never show a misleading "Sent" banner.
        XCTAssertNil(AirDropCoordinator.hudNotification(for: .finished(.completed, detail: "demo.txt")))
        XCTAssertEqual(
            AirDropCoordinator.hudNotification(for: .started("demo.txt"))?.title,
            L("已打开隔空投送", "AirDrop Opened")
        )
        XCTAssertEqual(
            AirDropCoordinator.hudNotification(for: .finished(.cancelled, detail: "demo.txt"))?.title,
            L("已取消隔空投送", "AirDrop Cancelled")
        )
        XCTAssertEqual(
            AirDropCoordinator.hudNotification(for: .finished(.failed("Offline"), detail: "demo.txt"))?.title,
            L("隔空投送失败", "AirDrop Failed")
        )
    }
}
