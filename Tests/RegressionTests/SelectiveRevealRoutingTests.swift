import AppKit
import XCTest
@testable import FinderX

final class SelectiveRevealRoutingTests: XCTestCase {
    @MainActor
    private final class Fixture {
        let owner = "com.example.FinderX"
        let name = "FinderXTests.RevealRouting.\(UUID())"
        let defaults: UserDefaults
        var values: [String: Any] = [:]
        var forced: Set<String> = []
        var other: Set<String> = []
        var unavailable: Set<String> = []
        var rejected: Set<String> = []
        var writes: [String] = []
        var native = true
        init() { defaults = UserDefaults(suiteName: name)! }
        func router() -> SelectiveRevealRouting {
            .init(ownID: owner, defaults: defaults, store: .init(read: { [unowned self] id in
                guard !unavailable.contains(id) else { return nil }
                return .init(value: values[id], hasOtherOverride: other.contains(id), isForced: forced.contains(id))
            }, write: { [unowned self] id, value in
                writes.append(id)
                guard !rejected.contains(id) else { return false }
                values[id] = value
                return true
            }), globalIsNative: { [unowned self] in native })
        }
        func clean() { defaults.removePersistentDomain(forName: name) }
    }

    func testDuplicateBundleIdentityIsNotEligible() {
        let a = URL(fileURLWithPath: "/tmp/First.app")
        let b = URL(fileURLWithPath: "/tmp/Second.app")
        XCTAssertEqual(SelectiveRevealRouting.Candidate.unambiguousURL([a, a]), a.resolvingSymlinksInPath().standardizedFileURL)
        XCTAssertNil(SelectiveRevealRouting.Candidate.unambiguousURL([a, b]))
        XCTAssertNil(SelectiveRevealRouting.Candidate.unambiguousURL([]))
    }

    func testActualAppSignaturesClassifySandboxAndUnknownConservatively() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-RevealSignatures-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        func makeApp(_ name: String, sandboxed: Bool, signed: Bool) throws -> SelectiveRevealRouting.Candidate {
            let id = "com.finderx.qa.signature.\(name.lowercased())"
            let app = root.appendingPathComponent(name + ".app")
            let contents = app.appendingPathComponent("Contents")
            let macOS = contents.appendingPathComponent("MacOS")
            try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.appendingPathComponent("QA"))
            let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "QA", "CFBundleName": name,
                                       "CFBundlePackageType": "APPL", "CFBundleVersion": "1"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            if signed {
                let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                var args = ["--force", "--sign", "-"]
                if sandboxed {
                    let ent = root.appendingPathComponent(name + ".plist")
                    try PropertyListSerialization.data(fromPropertyList: ["com.apple.security.app-sandbox": true], format: .xml, options: 0).write(to: ent)
                    args += ["--entitlements", ent.path]
                }
                process.arguments = args + [app.path]; process.standardError = FileHandle.nullDevice
                try process.run(); process.waitUntilExit(); XCTAssertEqual(process.terminationStatus, 0)
            }
            return .init(id: id, url: app, regular: true)
        }
        XCTAssertTrue(try makeApp("Normal", sandboxed: false, signed: true).isEligible(ownID: "com.local.FinderX"))
        XCTAssertFalse(try makeApp("Sandbox", sandboxed: true, signed: true).isEligible(ownID: "com.local.FinderX"))
        XCTAssertFalse(try makeApp("Unknown", sandboxed: false, signed: false).isEligible(ownID: "com.local.FinderX"))
    }

    @MainActor
    func testOnlyEligibleAppsWithoutAnyOverrideAreManaged() throws {
        let f = Fixture(); defer { f.clean() }
        let r = f.router(); try r.setEnabled(true)
        f.values["test.user.Override"] = "other.viewer"
        f.values["test.user.ExistingOwn"] = f.owner
        f.values["test.user.InvalidValue"] = 7
        f.other.insert("test.user.HostOverride")
        f.forced.insert("test.user.ManagedPolicy")
        for id in ["test.user.Override", "test.user.ExistingOwn", "test.user.InvalidValue", "test.user.HostOverride", "test.user.ManagedPolicy", "com.apple.finder", f.owner, "../Bad", "*"] {
            _ = r.apply(id: id, eligible: true)
        }
        _ = r.apply(id: "test.user.Sandbox", eligible: false)
        _ = r.apply(id: "test.user.Unknown", eligible: false)
        XCTAssertTrue(f.writes.isEmpty)
        XCTAssertTrue(r.apply(id: "test.user.Normal", eligible: true))
        XCTAssertEqual(r.managed, ["test.user.Normal"])
        XCTAssertEqual(f.values["test.user.Normal"] as? String, f.owner)
        try r.setEnabled(false)
        XCTAssertNil(f.values["test.user.Normal"])
        XCTAssertEqual(f.values["test.user.ExistingOwn"] as? String, f.owner)
        XCTAssertEqual(f.values["test.user.Override"] as? String, "other.viewer")
        XCTAssertEqual(f.writes, ["test.user.Normal", "test.user.Normal"])
    }

    @MainActor
    func testUserOverrideIsNeverReclaimedAndJournalSurvivesRestart() throws {
        let f = Fixture(); defer { f.clean() }
        let r = f.router(); try r.setEnabled(true)
        XCTAssertTrue(r.apply(id: "test.user.Changed", eligible: true))
        XCTAssertTrue(r.apply(id: "test.user.Removed", eligible: true))
        f.values["test.user.Changed"] = "user.viewer"
        f.values.removeValue(forKey: "test.user.Removed")
        let reopened = f.router()
        XCTAssertTrue(reopened.enabled)
        XCTAssertTrue(reopened.apply(id: "test.user.Changed", eligible: true))
        XCTAssertTrue(reopened.apply(id: "test.user.Removed", eligible: true))
        XCTAssertTrue(reopened.managed.isEmpty)
        XCTAssertTrue(reopened.apply(id: "test.user.Removed", eligible: true))
        XCTAssertNil(f.values["test.user.Removed"])
        try reopened.setEnabled(false)
        XCTAssertEqual(f.values["test.user.Changed"] as? String, "user.viewer")
    }

    @MainActor
    func testSandboxUpdateAndGlobalConflictReleaseOwnedPreferences() throws {
        let f = Fixture(); defer { f.clean() }
        let r = f.router(); try r.setEnabled(true)
        XCTAssertTrue(r.apply(id: "test.user.Updated", eligible: true))
        XCTAssertTrue(r.apply(id: "test.user.Updated", eligible: false))
        XCTAssertNil(f.values["test.user.Updated"])
        XCTAssertTrue(r.apply(id: "test.user.Global", eligible: true))
        f.native = false
        XCTAssertTrue(r.apply(id: "test.user.Global", eligible: true))
        XCTAssertNil(f.values["test.user.Global"])
        XCTAssertThrowsError(try r.setEnabled(true))
        f.native = true
        XCTAssertTrue(r.apply(id: "test.user.OtherManaged", eligible: true))
        f.native = false
        r.start()
        XCTAssertFalse(r.enabled)
        XCTAssertTrue(r.managed.isEmpty)
        XCTAssertNil(f.values["test.user.OtherManaged"])
    }

    @MainActor
    func testDisableFailureRetainsOwnershipForRetryAndDoesNotCreateNewWrites() throws {
        let f = Fixture(); defer { f.clean() }
        let r = f.router(); try r.setEnabled(true)
        XCTAssertTrue(r.apply(id: "test.user.Recovery", eligible: true))
        f.rejected.insert("test.user.Recovery")
        XCTAssertThrowsError(try r.setEnabled(false))
        XCTAssertFalse(r.enabled)
        let reopened = f.router()
        XCTAssertEqual(reopened.managed, ["test.user.Recovery"])
        XCTAssertTrue(reopened.apply(id: "test.user.New", eligible: true))
        XCTAssertNil(f.values["test.user.New"])
        f.rejected.removeAll()
        try reopened.setEnabled(false)
        XCTAssertTrue(reopened.managed.isEmpty)
        XCTAssertNil(f.values["test.user.Recovery"])
    }

    @MainActor
    func testRealPreferenceDomainOnlyTouchesItsOwnKey() throws {
        let f = Fixture(); defer { f.clean() }
        let domain = "com.finderx.qa.reveal-\(UUID().uuidString.lowercased())"
        let prefs = UserDefaults(suiteName: domain)!
        defer { prefs.removePersistentDomain(forName: domain) }
        prefs.set("keep", forKey: "Sentinel"); prefs.synchronize()
        let r = SelectiveRevealRouting(ownID: f.owner, defaults: f.defaults, store: .system, globalIsNative: { true })
        try r.setEnabled(true)
        XCTAssertTrue(r.apply(id: domain, eligible: true))
        XCTAssertEqual(SelectiveRevealRouting.DomainStore.system.read(domain)?.value as? String, f.owner)
        try r.setEnabled(false)
        XCTAssertNil(SelectiveRevealRouting.DomainStore.system.read(domain)?.value)
        XCTAssertEqual(prefs.string(forKey: "Sentinel"), "keep")
    }
}
