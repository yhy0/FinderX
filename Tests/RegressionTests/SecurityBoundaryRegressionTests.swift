import AppKit
import XCTest
@testable import FinderX

final class SecurityBoundaryRegressionTests: XCTestCase {
    @MainActor
    func testPublicTerminalURLAndCommonDispatchRejectFilesPackagesAndMalformedPaths() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-Terminal-Security-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("目录 & literal %", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("not-executable.command")
        try Data("inert fixture, not a script".utf8).write(to: file)
        let package = root.appendingPathComponent("Fixture.app", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let fileLink = root.appendingPathComponent("file-link")
        let directoryLink = root.appendingPathComponent("directory-link")
        let packageLink = root.appendingPathComponent("package-link")
        try FileManager.default.createSymbolicLink(at: fileLink, withDestinationURL: file)
        try FileManager.default.createSymbolicLink(at: directoryLink, withDestinationURL: folder)
        try FileManager.default.createSymbolicLink(at: packageLink, withDestinationURL: package)
        let configuredTerminal = root.appendingPathComponent("Configured.app", isDirectory: true)
        try FileManager.default.createDirectory(at: configuredTerminal, withIntermediateDirectories: true)
        func route(_ paths: [String?]) throws -> URL {
            var components = URLComponents()
            components.scheme = "finderx"
            components.host = "terminal"
            components.queryItems = paths.map { URLQueryItem(name: "path", value: $0) }
            return try XCTUnwrap(components.url)
        }
        var opened: [(URL, URL)] = []
        let open: (URL, URL) -> Void = { opened.append(($0, $1)) }
        for target in [file, fileLink, package, packageLink, root.appendingPathComponent("missing")] {
            XCTAssertNil(FileOperations.terminalDirectory(fromExternalURL: try route([target.path])))
            XCTAssertFalse(FileOperations.openInTerminal(directory: target, configuredApplicationPath: configuredTerminal.path, opener: open))
        }
        for paths: [String?] in [["relative/fixture"], ["/invalid\0file"], [folder.path, file.path], [nil], []] {
            XCTAssertNil(FileOperations.terminalDirectory(fromExternalURL: try route(paths)))
        }
        XCTAssertFalse(FileOperations.openInTerminal(directory: URL(string: "https://fixture.invalid")!,
                                                       configuredApplicationPath: configuredTerminal.path, opener: open))
        XCTAssertTrue(opened.isEmpty, "Rejected documents never reach NSWorkspace")
        for accepted in [folder, directoryLink] {
            let validated = try XCTUnwrap(FileOperations.terminalDirectory(fromExternalURL: try route([accepted.path])))
            XCTAssertTrue(FileOperations.openInTerminal(directory: validated, configuredApplicationPath: configuredTerminal.path, opener: open))
        }
        XCTAssertEqual(opened.map { $0.0.path }, [folder.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path])
        XCTAssertEqual(opened.map { $0.1.path }, [configuredTerminal.path, configuredTerminal.path])
        // No NSWorkspace open or terminal process was invoked.
    }

    private final class FakeSecret: OpenRouterSecretStorage {
        enum Failure: Error { case intentional }
        var stored: String?
        var denyRead = false
        var denyWrite = false
        var mismatchedWrite = false
        var mismatchNextWrite = false
        func read() throws -> String? {
            if denyRead { throw Failure.intentional }
            return stored
        }
        func write(_ value: String?) throws {
            if denyWrite { throw Failure.intentional }
            stored = (mismatchedWrite || mismatchNextWrite) ? "fixture-mismatch" : value
            mismatchNextWrite = false
        }
    }

    func testOpenRouterKeychainMigrationAndReplacementWithoutPlaintextPersistence() throws {
        let name = "FinderX.SecretFixture." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = AppSettingsKey.openRouterAPIKey.storageKey
        defaults.set("legacy-fixture", forKey: key)
        let fake = FakeSecret()
        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter(), openRouterSecretStorage: fake)
        XCTAssertEqual(settings.openRouterAPIKey, "legacy-fixture")
        XCTAssertEqual(fake.stored, "legacy-fixture")
        XCTAssertNil(defaults.persistentDomain(forName: name)?[key])
        XCTAssertTrue(settings.saveOpenRouterAPIKey("replacement-fixture"))
        XCTAssertEqual(settings.openRouterAPIKey, "replacement-fixture")
        XCTAssertEqual(fake.stored, "replacement-fixture")
        XCTAssertNil(defaults.persistentDomain(forName: name)?[key])
        fake.denyWrite = true
        XCTAssertFalse(settings.saveOpenRouterAPIKey("failed-new-fixture"))
        XCTAssertFalse(settings.saveOpenRouterAPIKey(""))
        XCTAssertEqual(fake.stored, "replacement-fixture")
        XCTAssertNil(defaults.persistentDomain(forName: name)?[key])
        fake.denyWrite = false
        fake.denyRead = true
        XCTAssertFalse(settings.saveOpenRouterAPIKey("unreadable-previous-fixture"))
        XCTAssertEqual(fake.stored, "replacement-fixture", "Unreadable previous value must prevent mutation")
        fake.denyRead = false
        fake.mismatchNextWrite = true
        XCTAssertFalse(settings.saveOpenRouterAPIKey("unverified-replacement-fixture"))
        XCTAssertEqual(fake.stored, "replacement-fixture", "Failed read-back must attempt rollback")
        XCTAssertTrue(settings.saveOpenRouterAPIKey(""))
        XCTAssertNil(fake.stored)
        XCTAssertEqual(settings.openRouterAPIKey, "")
    }

    func testOpenRouterMigrationRetainsOnlyLegacyValueOnDeniedOrMismatchedKeychain() throws {
        let name = "FinderX.SecretFailureFixture." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = AppSettingsKey.openRouterAPIKey.storageKey
        defaults.set("legacy-fixture", forKey: key)
        let fake = FakeSecret()
        let store = OpenRouterCredentialStore(defaults: defaults, key: key, storage: fake)
        fake.denyRead = true
        XCTAssertEqual(store.read(), "legacy-fixture")
        XCTAssertEqual(defaults.string(forKey: key), "legacy-fixture")
        fake.denyRead = false
        fake.denyWrite = true
        XCTAssertEqual(store.read(), "legacy-fixture")
        XCTAssertFalse(store.write("new-fixture"))
        XCTAssertEqual(defaults.string(forKey: key), "legacy-fixture")
        fake.denyWrite = false
        fake.mismatchedWrite = true
        XCTAssertEqual(store.read(), "legacy-fixture")
        XCTAssertEqual(defaults.string(forKey: key), "legacy-fixture")
        XCTAssertFalse(store.write("new-fixture"))
        XCTAssertEqual(defaults.string(forKey: key), "legacy-fixture")
        fake.mismatchedWrite = false
        fake.stored = nil
        XCTAssertEqual(store.read(), "legacy-fixture")
        XCTAssertEqual(fake.stored, "legacy-fixture")
        XCTAssertNil(defaults.persistentDomain(forName: name)?[key])
    }

    func testAntigravityVerifiedProcessBundleAndOwnedIPv4ListenerOnly() {
        let executable = URL(fileURLWithPath: "/fixture/Antigravity.app/Contents/Resources/bin/language_server")
        let matchingBundle: (URL) -> String? = { $0.lastPathComponent == "Antigravity.app" ? "com.google.antigravity" : nil }
        XCTAssertTrue(AntigravityEndpointPolicy.matchesExecutable(executable, bundleIdentifier: matchingBundle))
        XCTAssertFalse(AntigravityEndpointPolicy.matchesExecutable(URL(fileURLWithPath: "/tmp/language_server"), bundleIdentifier: matchingBundle))
        XCTAssertFalse(AntigravityEndpointPolicy.matchesExecutable(executable, bundleIdentifier: { _ in "invalid.fixture" }))
        XCTAssertFalse(AntigravityEndpointPolicy.matchesExecutable(executable.deletingLastPathComponent().appendingPathComponent("different_binary"), bundleIdentifier: matchingBundle))
        let fields = "p123\nn127.0.0.1:3000\nn*:4000\nn192.0.2.1:5000\nn[::1]:6000\np124\nn127.0.0.1:7000\np123\nn0.0.0.0:8000\nn127.0.0.1:65536\nn127.0.0.1:3000\n"
        XCTAssertEqual(AntigravityEndpointPolicy.ownedIPv4Ports(fields, pid: 123, preferred: 7000), [3000, 4000, 8000])
        XCTAssertEqual(AntigravityEndpointPolicy.ownedIPv4Ports(fields, pid: 123, preferred: 8000), [8000, 3000, 4000])
        XCTAssertEqual(AntigravityEndpointPolicy.ownedIPv4Ports("", pid: 123, preferred: 7000), [])
        XCTAssertEqual(AntigravityEndpointPolicy.ownedIPv4Ports(fields, pid: 999, preferred: 7000), [])
    }

    func testAntigravityCredentialSessionRejectsAnyRedirectWithoutResumingNetworkTask() throws {
        let delegate = AntigravityCredentialSessionDelegate(port: 4000)
        let session = URLSession(configuration: AntigravityCredentialSessionDelegate.configuration(),
                                 delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let original = URL(string: "http://127.0.0.1:4000/fixture")!
        let task = session.dataTask(with: original)
        for target in ["http://127.0.0.1:4000/other", "http://127.0.0.1:4001/fixture", "https://fixture.invalid/"] {
            let url = try XCTUnwrap(URL(string: target))
            let response = try XCTUnwrap(HTTPURLResponse(url: original, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": target]))
            var outbound = URLRequest(url: url)
            outbound.setValue("synthetic-not-a-key", forHTTPHeaderField: "X-Codeium-Csrf-Token")
            var wasCalled = false
            delegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: outbound) { request in
                wasCalled = true
                XCTAssertNil(request)
            }
            XCTAssertTrue(wasCalled)
        }
        XCTAssertEqual(task.state, .suspended)
        // No network task is ever resumed.
    }
}
