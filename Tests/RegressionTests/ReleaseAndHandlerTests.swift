import XCTest
@testable import FinderX

final class ReleaseAndHandlerTests: XCTestCase {
    func testDownloadActionPrefersDMGThenZIPAndFallsBackToReleasePage() throws {
        for (assets, expected) in [
            (["Finder-X-v1.2.3-macOS-universal.zip", "Finder-X-v1.2.3-macOS-universal.dmg"], "Finder-X-v1.2.3-macOS-universal.dmg"),
            (["Finder-X-v1.2.3-macOS-universal.zip"], "Finder-X-v1.2.3-macOS-universal.zip"),
            ([], "v1.2.3")
        ] {
            let release = try JSONDecoder().decode(FinderXRelease.self, from: JSONSerialization.data(withJSONObject: [
                "tag_name": "v1.2.3", "assets": assets.map { ["name": $0] }
            ]))
            XCTAssertEqual(release.downloadURL.lastPathComponent, expected)
            XCTAssertEqual(release.downloadURL.host, "github.com")
        }
    }

    func testRestoreRemovesOnlyFinderXFolderOverridesInRealPreferenceArray() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let domain = root.appendingPathComponent("test.launchservices").path
        let own = "com.local.FinderX"
        let other = "com.example.OtherViewer"
        let original: [[String: String]] = [
            ["LSHandlerContentType": "public.folder", "LSHandlerRoleAll": own],
            ["LSHandlerContentType": "public.folder", "LSHandlerRoleAll": own, "LSHandlerRoleViewer": other],
            ["LSHandlerContentType": "public.folder", "LSHandlerRoleAll": other],
            ["LSHandlerContentType": "public.text", "LSHandlerRoleAll": own],
            ["LSHandlerURLScheme": "finderx", "LSHandlerRoleAll": own]
        ]
        let xml = try PropertyListSerialization.data(fromPropertyList: original, format: .xml, options: 0)
        try LegacyFolderHandlers.write(["write", domain, "LSHandlers", String(decoding: xml, as: UTF8.self)])
        try LegacyFolderHandlers.write(["write", domain, "Sentinel", "-string", "keep"])
        try LegacyFolderHandlers.clean(bundleID: own, domain: domain)
        try LegacyFolderHandlers.clean(bundleID: own, domain: domain)

        let data = try Data(contentsOf: URL(fileURLWithPath: domain + ".plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["Sentinel"] as? String, "keep")
        XCTAssertEqual(plist["LSHandlers"] as? [[String: String]], [
            ["LSHandlerContentType": "public.folder", "LSHandlerRoleViewer": other],
            original[2], original[3], original[4]
        ])
    }

    @MainActor
    func testTakeoverRestoresThePreviousFolderAndRevealAppsAfterRetry() async throws {
        let fixture = ViewerFixture(folder: "com.apple.finder", reveal: "com.example.OtherViewer")
        defer { fixture.removePreferences() }
        fixture.folder.acceptsChanges = false

        try await fixture.viewer.setRevealEnabled(true)
        do {
            try await fixture.viewer.setFolderEnabled(true)
            XCTFail("The folder handler did not change")
        } catch {
            XCTAssertTrue(fixture.viewer.status.isRevealEnabled)
            XCTAssertEqual(fixture.viewer.status.folder, "com.apple.finder")
            XCTAssertEqual(fixture.viewer.status.reveal, fixture.bundleID)
        }

        fixture.folder.acceptsChanges = true
        try await fixture.viewer.setRevealEnabled(true)
        try await fixture.viewer.setFolderEnabled(true)
        XCTAssertTrue(fixture.viewer.status.isRevealEnabled)
        XCTAssertEqual(fixture.viewer.status.folder, fixture.bundleID)

        try await fixture.viewer.restoreDefaults()
        XCTAssertEqual(fixture.viewer.status.folder, "com.apple.finder")
        XCTAssertEqual(fixture.viewer.status.reveal, "com.example.OtherViewer")
    }

    @MainActor
    func testRevealAndFolderControlsChangeOnlyTheirOwnAssociation() async throws {
        let fixture = ViewerFixture(folder: "com.apple.finder", reveal: "com.example.OtherViewer")
        defer { fixture.removePreferences() }
        try await fixture.viewer.setRevealEnabled(true)
        XCTAssertEqual(fixture.viewer.status.folder, "com.apple.finder")
        try await fixture.viewer.setFolderEnabled(true)
        try await fixture.viewer.setRevealEnabled(false)
        XCTAssertTrue(fixture.viewer.status.isFolderEnabled)
        XCTAssertEqual(fixture.viewer.status.reveal, "com.example.OtherViewer")
    }

    @MainActor
    func testMacOSFolderRejectionLeavesFileRevealEnabledAndCanBeRestored() async throws {
        let fixture = ViewerFixture(folder: "com.apple.finder", reveal: "com.example.OtherViewer")
        defer { fixture.removePreferences() }
        fixture.folder.writeError = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -50)
        ])

        try await fixture.viewer.setRevealEnabled(true)
        try await fixture.viewer.setFolderEnabled(true)
        XCTAssertTrue(fixture.viewer.status.isRevealEnabled)
        XCTAssertTrue(fixture.viewer.status.folderChangeRejected)
        XCTAssertEqual(fixture.viewer.status.folder, "com.apple.finder")

        try await fixture.viewer.restoreDefaults()
        XCTAssertFalse(fixture.viewer.status.folderChangeRejected)
        XCTAssertEqual(fixture.viewer.status.reveal, "com.example.OtherViewer")
    }

    @MainActor
    func testFolderCancellationIsReportedAsAnError() async throws {
        let fixture = ViewerFixture(folder: "com.apple.finder", reveal: nil)
        defer { fixture.removePreferences() }
        fixture.folder.writeError = CocoaError(.userCancelled)

        try await fixture.viewer.setRevealEnabled(true)
        do {
            try await fixture.viewer.setFolderEnabled(true)
            XCTFail("A cancelled change should be reported")
        } catch {
            XCTAssertTrue(fixture.viewer.status.isRevealEnabled)
            XCTAssertFalse(fixture.viewer.status.folderChangeRejected)
        }
    }

    @MainActor
    func testRestoreKeepsChangesMadeByAnotherAppAndRemovesFormerlyUnsetRevealOverride() async throws {
        let fixture = ViewerFixture(folder: "com.apple.finder", reveal: nil)
        defer { fixture.removePreferences() }
        try await fixture.viewer.setRevealEnabled(true)
        try await fixture.viewer.setFolderEnabled(true)

        fixture.folder.value = "com.example.NewFolderHandler"
        try await fixture.viewer.restoreDefaults()

        XCTAssertEqual(fixture.viewer.status.folder, "com.example.NewFolderHandler")
        XCTAssertNil(fixture.viewer.status.reveal)
    }

    @MainActor
    func testFailedRestoreKeepsOriginalAssociationForRetry() async throws {
        let fixture = ViewerFixture(folder: "com.example.OriginalFolderHandler", reveal: nil)
        defer { fixture.removePreferences() }
        try await fixture.viewer.setRevealEnabled(true)
        try await fixture.viewer.setFolderEnabled(true)
        fixture.folder.acceptsChanges = false

        do {
            try await fixture.viewer.restoreDefaults()
            XCTFail("The folder handler did not restore")
        } catch {
            XCTAssertEqual(fixture.viewer.status.folder, fixture.bundleID)
            XCTAssertNil(fixture.viewer.status.reveal)
        }

        fixture.folder.acceptsChanges = true
        try await fixture.viewer.restoreDefaults()
        XCTAssertEqual(fixture.viewer.status.folder, "com.example.OriginalFolderHandler")
    }
}

@MainActor
private final class ViewerFixture {
    final class Handler {
        var value: String?
        var acceptsChanges = true
        var writeError: Error?

        init(_ value: String?) { self.value = value }

        func association(key: String) -> DefaultFileViewer.Association {
            DefaultFileViewer.Association(previousKey: key, read: { self.value }, write: { value in
                if let writeError = self.writeError { throw writeError }
                if self.acceptsChanges { self.value = value }
            })
        }
    }

    let bundleID = "com.example.FinderX"
    let folder: Handler
    let viewer: DefaultFileViewer
    private let suiteName = "FinderXTests.Viewer.\(UUID())"
    private let defaults: UserDefaults

    init(folder: String?, reveal: String?) {
        self.folder = Handler(folder)
        defaults = UserDefaults(suiteName: suiteName)!
        viewer = DefaultFileViewer(bundleID: bundleID, defaults: defaults,
                                   folder: self.folder.association(key: "PreviousFolder"),
                                   reveal: Handler(reveal).association(key: "PreviousReveal"))
    }

    func removePreferences() { defaults.removePersistentDomain(forName: suiteName) }
}
