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
}
