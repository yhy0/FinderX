import XCTest
@testable import FinderX

final class StartupItemsMutationTests: XCTestCase {
    private let loaded = StartupCommandResult(exitCode: 0, stdout: "job = {}", stderr: "")
    private let absent = StartupCommandResult(exitCode: 113, stdout: "", stderr: "Could not find service fixture in domain")
    private let ok = StartupCommandResult(exitCode: 0, stdout: "", stderr: "")

    private func override(_ enabled: Bool) -> StartupCommandResult {
        StartupCommandResult(exitCode: 0, stdout: "\"fixture\" => \(enabled ? "enabled" : "disabled")", stderr: "")
    }

    func testEnableVerifiesLoadedAndOverride() throws {
        let steps: [([String], StartupCommandResult)] = [
            (["print", "gui/501/fixture"], absent),
            (["enable", "gui/501/fixture"], ok),
            (["bootstrap", "gui/501", "/Fixture.plist"], ok),
            (["print-disabled", "gui/501"], override(true)),
            (["print", "gui/501/fixture"], loaded),
        ]
        var index = 0
        try StartupItemsScanner.performToggle(domain: "gui/501", label: "fixture", plist: "/Fixture.plist", enabled: true) { _, args, _ in
            guard steps.indices.contains(index) else { XCTFail("Unexpected command \(args)"); return self.absent }
            let step = steps[index]; index += 1
            XCTAssertEqual(args, step.0)
            return step.1
        }
        XCTAssertEqual(index, steps.count)
    }

    func testBootstrapExitFiveReportsPartialWhenOnlyConfigurationVerified() throws {
        let failed = StartupCommandResult(exitCode: 5, stdout: "", stderr: "Input/output error")
        var commands: [String] = []
        let report = try StartupItemsScanner.performToggle(domain: "gui/501", label: "fixture", plist: "/Fixture.plist", enabled: true) { _, args, _ in
            commands.append(args[0])
            switch args[0] { case "print": return self.absent; case "enable": return self.ok; case "print-disabled": return self.override(true); default: return failed }
        }
        XCTAssertTrue(report.configuredEnabled)
        XCTAssertEqual(report.loadState, .absent)
        XCTAssertTrue(report.warning?.contains("bootstrap") == true)
        XCTAssertEqual(commands, ["print", "enable", "bootstrap", "print", "print-disabled", "print"])
    }

    func testAlreadyLoadedSkipsBootstrapAndUnknownIsNotAbsent() throws {
        var commands: [String] = []
        try StartupItemsScanner.performToggle(domain: "gui/501", label: "fixture", plist: "/Fixture.plist", enabled: true) { _, args, _ in
            commands.append(args[0])
            switch args[0] { case "print": return self.loaded; case "enable": return self.ok; default: return self.override(true) }
        }
        XCTAssertEqual(commands, ["print", "enable", "print-disabled", "print"])
        XCTAssertEqual(StartupItemsScanner.loadState(StartupCommandResult(exitCode: 1, stdout: "", stderr: "Permission denied")), .unknown)
        XCTAssertEqual(StartupItemsScanner.loadState(StartupCommandResult(exitCode: 113, stdout: "", stderr: "Could not find domain")), .unknown)
    }

    func testDisableReportsPartialIfStillLoadedDespiteSuccessfulCommands() throws {
        let report = try StartupItemsScanner.performToggle(domain: "gui/501", label: "fixture", plist: "/Fixture.plist", enabled: false) { _, args, _ in
            switch args[0] { case "print": return self.loaded; case "print-disabled": return self.override(false); default: return self.ok }
        }
        XCTAssertFalse(report.configuredEnabled)
        XCTAssertEqual(report.loadState, .loaded)
        XCTAssertNotNil(report.warning)
    }

    func testReplacementBeforeBootstrapPreventsMutationAndReportsPartial() throws {
        var checks = 0
        var commands: [String] = []
        let report = try StartupItemsScanner.performToggle(domain: "gui/501", label: "fixture", plist: "/Fixture.plist", enabled: true,
                                                            validateBeforeMutation: {
            checks += 1
            if checks == 2 { throw CocoaError(.fileReadUnknown) }
        }) { _, args, _ in
            commands.append(args[0])
            switch args[0] { case "print": return self.absent; case "enable": return self.ok; case "print-disabled": return self.override(true); default: XCTFail("Unexpected mutation"); return self.ok }
        }
        XCTAssertEqual(checks, 2)
        XCTAssertFalse(commands.contains("bootstrap"))
        XCTAssertTrue(report.configuredEnabled)
        XCTAssertNotNil(report.warning)
    }

    func testRejectedOverrideDoesNotClaimSuccess() {
        XCTAssertThrowsError(try StartupItemsScanner.performToggle(domain: "gui/501", label: "fixture", plist: "/Fixture.plist", enabled: true) { _, args, _ in
            switch args[0] { case "print": return self.loaded; case "print-disabled": return self.override(false); default: return self.ok }
        })
    }

    func testIdentityAndConstrainedPathUseSyntheticDirectory() throws {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("FXStartupFixture-\(UUID())", isDirectory: true)
        let dir = home.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = dir.appendingPathComponent("fixture'agent.plist")
        try Data("A".utf8).write(to: file)
        let before = try XCTUnwrap(StartupFileIdentity.read(file))
        XCTAssertTrue(StartupItemsScanner.isAllowedPath(file, scope: .userAgent, home: home))
        XCTAssertFalse(StartupItemsScanner.isAllowedPath(file, scope: .systemDaemon, home: home))
        XCTAssertFalse(StartupItemsScanner.isAllowedPath(home.appendingPathComponent("anything.plist"), scope: .userAgent, home: home))
        try Data("B changed".utf8).write(to: file)
        XCTAssertNotEqual(before, StartupFileIdentity.read(file))
        XCTAssertEqual(StartupItemsScanner.shellQuoted("fixture'agent"), "'fixture'\\''agent'")
    }

    func testCommandRunnerDrainsBothPipesAndTimesOutNoninteractiveChild() {
        // Only harmless synthetic output, never launchctl or administrator prompts.
        let result = StartupItemsScanner.runCommand("/bin/sh", arguments: ["-c", "yes A | head -c 100000; yes B | head -c 100000 >&2"], timeout: 5)
        XCTAssertTrue(result.succeeded)
        XCTAssertGreaterThan(result.stdout.utf8.count, 90_000)
        XCTAssertGreaterThan(result.stderr.utf8.count, 90_000)
        let timed = StartupItemsScanner.runCommand("/bin/sleep", arguments: ["3"], timeout: 0.05)
        XCTAssertTrue(timed.timedOut)
        XCTAssertFalse(timed.succeeded)
    }
}
