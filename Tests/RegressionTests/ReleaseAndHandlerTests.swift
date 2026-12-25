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
    func testNativeRevealRecoveryDoesNotRestoreAnotherThirdPartyViewerOrChangeFolders() async throws {
        let fixture = ViewerFixture(folder: "com.example.FolderHandler", reveal: "com.example.OtherViewer")
        defer { fixture.removePreferences() }
        XCTAssertTrue(fixture.viewer.status.usesNonNativeReveal)

        do {
            try await fixture.viewer.setRevealEnabled(true)
            XCTFail("Another viewer's global configuration must not be overwritten")
        } catch { XCTAssertEqual(fixture.viewer.status.reveal, "com.example.OtherViewer") }
        try await fixture.viewer.restoreNativeReveal()
        try await fixture.viewer.setRevealEnabled(true)
        XCTAssertTrue(fixture.viewer.status.isRevealEnabled)
        try await fixture.viewer.restoreNativeReveal()

        XCTAssertNil(fixture.viewer.status.reveal)
        XCTAssertFalse(fixture.viewer.status.usesNonNativeReveal)
        XCTAssertEqual(fixture.viewer.status.folder, "com.example.FolderHandler")
        try await fixture.viewer.restoreNativeReveal() // idempotent
        XCTAssertNil(fixture.viewer.status.reveal)
    }

    @MainActor
    func testLegacyGlobalMigrationClearsOnlyOwnOverrideWithoutEnablingPerAppWrites() async {
        let legacy = ViewerFixture(folder: "com.example.OtherFolder", reveal: "com.example.FinderX")
        defer { legacy.removePreferences() }
        await legacy.viewer.startCompatibilityRouting()
        XCTAssertNil(legacy.viewer.status.reveal)
        XCTAssertFalse(legacy.viewer.status.isRevealEnabled)
        XCTAssertEqual(legacy.viewer.status.folder, "com.example.OtherFolder")
        let external = ViewerFixture(folder: nil, reveal: "com.example.ExternalViewer")
        defer { external.removePreferences() }
        await external.viewer.startCompatibilityRouting()
        XCTAssertEqual(external.viewer.status.reveal, "com.example.ExternalViewer")
        XCTAssertFalse(external.viewer.status.isRevealEnabled)
    }

    @MainActor
    func testLegacyRecoveryRechecksOwnershipAtWriteBoundary() async {
        let fixture = ViewerFixture(folder: nil, reveal: "com.example.FinderX")
        defer { fixture.removePreferences() }
        var reads = 0
        fixture.reveal.beforeRead = { [weak handler = fixture.reveal] in
            reads += 1
            if reads == 2 { handler?.value = "com.example.NewViewer" }
        }
        await fixture.viewer.startCompatibilityRouting()
        XCTAssertEqual(fixture.viewer.status.reveal, "com.example.NewViewer")
        XCTAssertFalse(fixture.viewer.status.isRevealEnabled)
    }

    @MainActor
    func testNativeRevealRecoveryFromExternalOverrideAndFailure() async throws {
        let fixture = ViewerFixture(folder: "com.apple.finder", reveal: "com.example.ExternalViewer")
        defer { fixture.removePreferences() }
        fixture.reveal.acceptsChanges = false
        do {
            try await fixture.viewer.restoreNativeReveal()
            XCTFail("An unchanged non-native reveal preference must be reported")
        } catch {
            XCTAssertTrue(fixture.viewer.status.usesNonNativeReveal)
            XCTAssertEqual(fixture.viewer.status.reveal, "com.example.ExternalViewer")
        }
        fixture.reveal.acceptsChanges = true
        try await fixture.viewer.restoreNativeReveal()
        XCTAssertNil(fixture.viewer.status.reveal)
        fixture.reveal.value = "com.apple.finder"
        XCTAssertFalse(fixture.viewer.status.usesNonNativeReveal)
        try await fixture.viewer.restoreNativeReveal()
        XCTAssertEqual(fixture.viewer.status.reveal, "com.apple.finder")
    }

    @MainActor
    func testCompatibleRoutingKeepsNativeRevealAndRestoresFolderAfterRetry() async throws {
        let fixture = ViewerFixture(folder: "com.apple.finder", reveal: nil)
        defer { fixture.removePreferences() }
        fixture.folder.acceptsChanges = false

        try await fixture.viewer.setRevealEnabled(true)
        do {
            try await fixture.viewer.setFolderEnabled(true)
            XCTFail("The folder handler did not change")
        } catch {
            XCTAssertTrue(fixture.viewer.status.isRevealEnabled)
            XCTAssertEqual(fixture.viewer.status.folder, "com.apple.finder")
            XCTAssertNil(fixture.viewer.status.reveal)
        }

        fixture.folder.acceptsChanges = true
        try await fixture.viewer.setRevealEnabled(true)
        try await fixture.viewer.setFolderEnabled(true)
        XCTAssertTrue(fixture.viewer.status.isRevealEnabled)
        XCTAssertEqual(fixture.viewer.status.folder, fixture.bundleID)

        try await fixture.viewer.restoreDefaults()
        XCTAssertEqual(fixture.viewer.status.folder, "com.apple.finder")
        XCTAssertNil(fixture.viewer.status.reveal)
    }

    @MainActor
    func testRevealAndFolderControlsChangeOnlyTheirOwnAssociation() async throws {
        let fixture = ViewerFixture(folder: "com.apple.finder", reveal: nil)
        defer { fixture.removePreferences() }
        try await fixture.viewer.setRevealEnabled(true)
        XCTAssertEqual(fixture.viewer.status.folder, "com.apple.finder")
        try await fixture.viewer.setFolderEnabled(true)
        try await fixture.viewer.setRevealEnabled(false)
        XCTAssertTrue(fixture.viewer.status.isFolderEnabled)
        XCTAssertNil(fixture.viewer.status.reveal)
    }

    @MainActor
    func testMacOSFolderRejectionLeavesFileRevealEnabledAndCanBeRestored() async throws {
        let fixture = ViewerFixture(folder: "com.apple.finder", reveal: nil)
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
        XCTAssertNil(fixture.viewer.status.reveal)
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
        var beforeRead: (() -> Void)?

        init(_ value: String?) { self.value = value }

        func association(key: String) -> DefaultFileViewer.Association {
            DefaultFileViewer.Association(previousKey: key, read: { self.beforeRead?(); return self.value }, write: { value in
                if let writeError = self.writeError { throw writeError }
                if self.acceptsChanges { self.value = value }
            })
        }
    }

    let bundleID = "com.example.FinderX"
    let folder: Handler
    let reveal: Handler
    let viewer: DefaultFileViewer
    private let suiteName = "FinderXTests.Viewer.\(UUID())"
    private let defaults: UserDefaults

    init(folder: String?, reveal: String?) {
        self.folder = Handler(folder)
        self.reveal = Handler(reveal)
        defaults = UserDefaults(suiteName: suiteName)!
        viewer = DefaultFileViewer(bundleID: bundleID, defaults: defaults,
                                   folder: self.folder.association(key: "PreviousFolder"),
                                   reveal: self.reveal.association(key: "PreviousReveal"),
                                   routingStore: .init(read: { _ in .init(value: nil, hasOtherOverride: false, isForced: false) }, write: { _, _ in true }))
    }

    func removePreferences() { defaults.removePersistentDomain(forName: suiteName) }
}
