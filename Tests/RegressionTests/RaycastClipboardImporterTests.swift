import AppKit
import XCTest
@testable import FinderX

final class RaycastClipboardImporterTests: XCTestCase {
    private var root: URL!
    private var database: ClipboardDatabase!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RaycastClipboardImporterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        database = ClipboardDatabase(storageDirectory: root.appendingPathComponent("FinderX", isDirectory: true))
    }

    override func tearDownWithError() throws {
        database = nil
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    private func makeTinyPNG() throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.setColor(.systemGreen, atX: 0, y: 0)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func testScryptRFC7914Vectors() throws {
        // RFC 7914 Section 12 Vector 1: P="", S="", N=16, r=1, p=1, dkLen=64
        let dk1 = try RaycastScrypt.deriveKey(
            passphrase: Data(),
            salt: Data(),
            n: 16, r: 1, p: 1, dkLen: 64
        )
        XCTAssertEqual(
            RaycastDecoder.encodeHex(dk1),
            "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906"
        )

        // RFC 7914 Section 12 Vector 3 (same N=16384, r=8, p=1 as Raycast):
        // P="pleaseletmein", S="SodiumChloride", N=16384, r=8, p=1, dkLen=64
        let dk3 = try RaycastScrypt.deriveKey(
            passphrase: Data("pleaseletmein".utf8),
            salt: Data("SodiumChloride".utf8),
            n: 16_384, r: 8, p: 1, dkLen: 64
        )
        XCTAssertEqual(
            RaycastDecoder.encodeHex(dk3),
            "7023bdcb3afd7348461c06cd81fd38ebfda8fbba904f8e3ea9b543f6545da1f2d5432955613f0fcf62d49705242a9af9e61e85dc0d651e40dfcf017b45575887"
        )
    }

    func testContainerRoundTripWrongPassphraseAndMalformedHeaders() throws {
        let payload = Data("{\"clipboardHistory\":[]}".utf8)
        let iv = Data((0..<16).map { UInt8($0 + 1) })
        let salt = Data((0..<16).map { UInt8($0 + 17) })

        let sealed = try RaycastDecoder.seal(payload: payload, passphrase: "correct-horse-battery", iv: iv, salt: salt)
        XCTAssertTrue(RaycastDecoder.isExport(sealed))
        XCTAssertFalse(RaycastDecoder.isExport(Data("NOT_RAYCAST".utf8)))

        let container = try RaycastDecoder.parseContainer(sealed)
        XCTAssertEqual(container.schemaVersion, 3)
        XCTAssertEqual(container.iv, iv)
        XCTAssertEqual(container.salt, salt)

        let decrypted = try RaycastDecoder.decrypt(sealed, passphrase: "correct-horse-battery")
        XCTAssertEqual(decrypted, payload)

        // Wrong passphrase must throw .wrongPassphrase
        XCTAssertThrowsError(try RaycastDecoder.decrypt(sealed, passphrase: "wrong-password")) { err in
            XCTAssertEqual(err as? RaycastImportError, .wrongPassphrase)
        }

        // Unsupported schemaVersion must throw .unsupportedSchemaVersion(2)
        let badVersion = try RaycastDecoder.seal(payload: payload, passphrase: "correct-horse-battery", iv: iv, salt: salt, schemaVersion: 2)
        XCTAssertThrowsError(try RaycastDecoder.parseContainer(badVersion)) { err in
            XCTAssertEqual(err as? RaycastImportError, .unsupportedSchemaVersion(2))
        }

        // Truncated container must throw .corruptContainer
        let truncated = Data("RAYCFG3\n\u{01}\u{00}".utf8)
        XCTAssertThrowsError(try RaycastDecoder.parseContainer(truncated)) { err in
            guard case .corruptContainer = err as? RaycastImportError else {
                XCTFail("Expected corruptContainer, got \(err)")
                return
            }
        }
    }

    func testImportsClipboardHistoryDryRunAndIdempotentDedup() throws {
        let pngURL = root.appendingPathComponent("clip.png")
        try makeTinyPNG().write(to: pngURL)
        let sampleFile = root.appendingPathComponent("doc.md")
        try Data("# doc".utf8).write(to: sampleFile)

        let jsonObj: [String: Any] = [
            "clipboardHistory": [
                "items": [
                    [
                        "createdAt": "2026-12-01T10:15:30.125Z",
                        "pinned": true,
                        "title": "Pinned Raycast Note",
                        "applicationPath": "/System/Applications/Notes.app",
                        "text": "Hello from Raycast v2"
                    ],
                    [
                        "createdAt": "2026-12-01T10:16:00.500Z",
                        "application": "com.apple.Safari",
                        "representations": [
                            ["type": "text/plain", "value": "https://www.fireline.fun/"]
                        ]
                    ],
                    [
                        "createdAt": "2026-12-01T10:17:00Z",
                        "applicationPath": "/System/Applications/Preview.app",
                        "representations": [
                            ["type": "image/png", "filePath": pngURL.path]
                        ]
                    ],
                    [
                        "createdAt": "2026-12-01T10:18:00Z",
                        "category": "image",
                        "filePath": root.appendingPathComponent("gone.png").path
                    ],
                    [
                        "createdAt": "2026-12-01T10:19:00Z",
                        "category": "file",
                        "filePath": sampleFile.path
                    ],
                    [
                        "createdAt": "2026-12-01T10:20:00Z",
                        "concealed": true,
                        "text": "top-secret-password"
                    ],
                    [
                        "createdAt": "2026-12-01T10:21:00Z",
                        "application": "com.1password.1password",
                        "text": "1p-secret"
                    ],
                    [
                        "createdAt": "2026-12-01T10:22:00Z",
                        "application": "com.test.ignored",
                        "text": "ignored-app-text"
                    ]
                ]
            ]
        ]

        let payload = try JSONSerialization.data(withJSONObject: jsonObj, options: [])
        let iv = Data((0..<16).map { UInt8(0xa0 + $0) })
        let salt = Data((0..<16).map { UInt8(0xb0 + $0) })
        let rayconfigURL = root.appendingPathComponent("Export.rayconfig")
        let sealed = try RaycastDecoder.seal(payload: payload, passphrase: "my-raycast-pass", iv: iv, salt: salt)
        try sealed.write(to: rayconfigURL)
        XCTAssertTrue(RaycastDecoder.isExport(at: rayconfigURL))

        let options = PasteImportOptions(
            ignoredApps: [ClipboardIgnoredApp(name: "Ignored", bundleIdentifier: "com.test.ignored", path: "/Applications/Ignored.app")],
            ignoreSensitive: true,
            ignoreEphemeral: true
        )
        let importer = RaycastClipboardImporter(
            sourceURL: rayconfigURL,
            passphrase: "my-raycast-pass",
            database: database,
            options: options
        )

        // Dry run writes nothing
        let preview = try importer.run(dryRun: true)
        XCTAssertEqual(preview.total, 8)
        XCTAssertEqual(preview.imported, 4)
        XCTAssertEqual(preview.pinned, 1)
        XCTAssertEqual(preview.missingFiles, 1)
        XCTAssertEqual(preview.skippedSecret, 2)
        XCTAssertEqual(preview.skippedIgnoredApp, 1)
        XCTAssertEqual(database.countItems(), 0)

        // Live import writes all 4 valid items
        let live = try importer.run(dryRun: false)
        XCTAssertEqual(live.imported, 4)
        XCTAssertEqual(live.pinned, 1)
        XCTAssertEqual(live.kinds[ClipboardContentKind.text.rawValue], 1)
        XCTAssertEqual(live.kinds[ClipboardContentKind.link.rawValue], 1)
        XCTAssertEqual(live.kinds[ClipboardContentKind.image.rawValue], 1)
        XCTAssertEqual(live.kinds[ClipboardContentKind.file.rawValue], 1)
        XCTAssertEqual(database.countItems(), 4)

        let pinnedText = try XCTUnwrap(database.fetchItems(search: "Hello from Raycast v2").first)
        XCTAssertTrue(pinnedText.isPinned)
        XCTAssertEqual(pinnedText.customTitle, "Pinned Raycast Note")
        XCTAssertEqual(pinnedText.sourceAppName, "Notes")

        // Second import is idempotent
        let second = try importer.run(dryRun: false)
        XCTAssertEqual(second.imported, 0)
        XCTAssertEqual(second.alreadyPresent, 4)
        XCTAssertEqual(database.countItems(), 4)
    }
}
