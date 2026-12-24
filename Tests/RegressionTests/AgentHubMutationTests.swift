import Foundation
import XCTest
@testable import FinderX

final class AgentHubMutationTests: XCTestCase {
    private func fixture(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-AgentHub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }
    private func write(_ value: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(value.utf8).write(to: url)
    }
    private func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
    private func isLink(_ url: URL) -> Bool { (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil }

    func testExistingAndDanglingBackupsNeverOverwritten() throws {
        try fixture { root in
            let source = root.appendingPathComponent("source")
            let hub = root.appendingPathComponent("hub")
            let old = source.appendingPathExtension("bak")
            let dangling = source.appendingPathExtension("bak.1")
            try write("old backup", old); try write("original", source); try write("hub", hub)
            try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: root.appendingPathComponent("missing").path)
            let tx = AgentHubMutation(root: root)
            try tx.installLink(at: source, target: hub, expected: AgentHubMutation.stamp(source))
            XCTAssertEqual(try text(old), "old backup")
            XCTAssertTrue(isLink(dangling))
            XCTAssertEqual(try text(source.appendingPathExtension("bak.2")), "original")
            XCTAssertTrue(AgentHubMutation.sameLink(source, target: hub))
            XCTAssertEqual(try text(source), "hub")
            XCTAssertEqual(tx.backups, [source.appendingPathExtension("bak.2")])
        }
    }

    func testPublicationFailureRestoresOriginalAndRemovesOwnedStage() throws {
        try fixture { root in
            let source = root.appendingPathComponent("source"), target = root.appendingPathComponent("target")
            try write("original", source); try write("target", target)
            try write("old backup", source.appendingPathExtension("bak"))
            let tx = AgentHubMutation(root: root, publish: { _, _ in throw AgentHubMutationError(message: "synthetic failure") })
            XCTAssertThrowsError(try tx.installLink(at: source, target: target, expected: AgentHubMutation.stamp(source)))
            XCTAssertEqual(try text(source), "original")
            XCTAssertFalse(isLink(source))
            XCTAssertEqual(try text(source.appendingPathExtension("bak")), "old backup")
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".finderx-stage-") })
        }
    }

    func testCompetingDestinationDuringPublicationRetainsBothObjects() throws {
        try fixture { root in
            let source = root.appendingPathComponent("source"), target = root.appendingPathComponent("target")
            try write("original", source); try write("target", target)
            let tx = AgentHubMutation(root: root, publish: { _, destination in
                try Data("competing writer".utf8).write(to: destination, options: .withoutOverwriting)
                throw AgentHubMutationError(message: "synthetic race")
            })
            XCTAssertThrowsError(try tx.installLink(at: source, target: target, expected: AgentHubMutation.stamp(source)))
            XCTAssertEqual(try text(source), "competing writer")
            XCTAssertEqual(try text(source.appendingPathExtension("bak")), "original")
        }
    }

    func testStalePreflightAndSymlinkAncestorRejectWithoutWritingOutsideRoot() throws {
        try fixture { root in
            let allowed = root.appendingPathComponent("allowed"), outsider = root.appendingPathComponent("outside")
            let source = allowed.appendingPathComponent("source"), target = allowed.appendingPathComponent("target")
            try write("before", source); try write("target", target)
            let stamp = try AgentHubMutation.stamp(source)
            try write("changed after inspection", source)
            let tx = AgentHubMutation(root: allowed)
            XCTAssertThrowsError(try tx.installLink(at: source, target: target, expected: stamp))
            XCTAssertEqual(try text(source), "changed after inspection")
            XCTAssertNil(try AgentHubMutation.stamp(source.appendingPathExtension("bak")))
            try write("external", outsider.appendingPathComponent("config"))
            let alias = allowed.appendingPathComponent("alias")
            try FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: outsider.path)
            let foreign = alias.appendingPathComponent("config")
            XCTAssertThrowsError(try tx.installData(Data("invalid write".utf8), at: foreign, expected: AgentHubMutation.stamp(foreign)))
            XCTAssertEqual(try text(outsider.appendingPathComponent("config")), "external")
        }
    }

    func testBatchSkillPreflightsEveryInstalledAgentBeforeCreatingHub() throws {
        try fixture { home in
            let selected = home.appendingPathComponent(".claude/skills/demo")
            let other = home.appendingPathComponent(".codex/skills/demo")
            let hub = home.appendingPathComponent(".agents/skills/demo")
            try write("original A", selected.appendingPathComponent("SKILL.md"))
            try write("original B", other.appendingPathComponent("SKILL.md"))
            XCTAssertThrowsError(try AgentHubService.synchronizeSkill(skillName: "demo", selectedSource: selected, allAgents: true, home: home))
            XCTAssertEqual(try text(selected.appendingPathComponent("SKILL.md")), "original A")
            XCTAssertEqual(try text(other.appendingPathComponent("SKILL.md")), "original B")
            XCTAssertNil(try AgentHubMutation.stamp(hub))
            XCTAssertFalse(isLink(selected)); XCTAssertFalse(isLink(other))
        }
    }

    func testEquivalentSkillSyncCreatesHubAndRetainsBothOriginals() throws {
        try fixture { home in
            let selected = home.appendingPathComponent(".claude/skills/demo")
            let other = home.appendingPathComponent(".codex/skills/demo")
            let hub = home.appendingPathComponent(".agents/skills/demo")
            for dir in [selected, other] { try write("same", dir.appendingPathComponent("SKILL.md")) }
            _ = try AgentHubService.synchronizeSkill(skillName: "demo", selectedSource: selected, allAgents: true, home: home)
            XCTAssertTrue(AgentHubMutation.sameLink(selected, target: hub))
            XCTAssertTrue(AgentHubMutation.sameLink(other, target: hub))
            XCTAssertEqual(try text(hub.appendingPathComponent("SKILL.md")), "same")
            XCTAssertEqual(try text(selected.appendingPathExtension("bak").appendingPathComponent("SKILL.md")), "same")
            XCTAssertEqual(try text(other.appendingPathExtension("bak").appendingPathComponent("SKILL.md")), "same")
        }
    }

    func testMCPMergePreservesUnknownHubAndStandaloneFieldsAndOldBackup() throws {
        try fixture { home in
            let hub = home.appendingPathComponent(".agents/mcp.json")
            let cursor = home.appendingPathComponent(".cursor/mcp.json")
            try write(#"{"hubFlag":{"checked":true},"mcpServers":{"a":{"command":"a"}}}"#, hub)
            try write(#"{"cursorOption":true,"mcpServers":{"a":{"command":"a"},"b":{"command":"b"}}}"#, cursor)
            try write("older hub backup", hub.appendingPathExtension("bak"))
            _ = try AgentHubService.synchronizeMCP(linkStandalone: true, home: home)
            let merged = try AgentHubMCPMergePlan.parse(Data(contentsOf: hub), at: hub)
            XCTAssertNotNil(merged["hubFlag"])
            XCTAssertEqual(merged["cursorOption"] as? Bool, true)
            XCTAssertEqual((merged["mcpServers"] as? [String: Any])?.count, 2)
            XCTAssertEqual(try text(hub.appendingPathExtension("bak")), "older hub backup")
            XCTAssertNotNil(try AgentHubMutation.stamp(hub.appendingPathExtension("bak.1")))
            XCTAssertTrue(isLink(cursor)); XCTAssertNotNil(try AgentHubMutation.stamp(cursor.appendingPathExtension("bak")))
        }
    }

    func testMCPConflictsAndMalformedJSONNeverChangeFiles() throws {
        try fixture { home in
            let hub = home.appendingPathComponent(".agents/mcp.json"), cursor = home.appendingPathComponent(".cursor/mcp.json")
            let hubText = #"{"other":1,"mcpServers":{"a":{"command":"hub"}}}"#
            let conflicting = #"{"mcpServers":{"a":{"command":"other"}}}"#
            try write(hubText, hub); try write(conflicting, cursor)
            XCTAssertThrowsError(try AgentHubService.synchronizeMCP(linkStandalone: true, home: home))
            XCTAssertEqual(try text(hub), hubText); XCTAssertEqual(try text(cursor), conflicting)
            try write("{ broken", cursor)
            XCTAssertThrowsError(try AgentHubService.synchronizeMCP(linkStandalone: true, home: home))
            XCTAssertEqual(try text(hub), hubText); XCTAssertEqual(try text(cursor), "{ broken")
            try write("bad hub", hub); try write(#"{"mcpServers":{}}"#, cursor)
            XCTAssertThrowsError(try AgentHubService.synchronizeMCP(linkStandalone: false, home: home))
            XCTAssertEqual(try text(hub), "bad hub")
            XCTAssertFalse(isLink(cursor))
            XCTAssertNil(try AgentHubMutation.stamp(hub.appendingPathExtension("bak")))
        }
    }

    func testMCPStandaloneUnknownFieldsConflictDoesNotSilentlyDropThem() throws {
        try fixture { home in
            let hub = home.appendingPathComponent(".agents/mcp.json"), cursor = home.appendingPathComponent(".cursor/mcp.json")
            let first = #"{"mode":"hub","mcpServers":{}}"#, second = #"{"mode":"cursor","mcpServers":{}}"#
            try write(first, hub); try write(second, cursor)
            XCTAssertThrowsError(try AgentHubService.synchronizeMCP(linkStandalone: true, home: home))
            XCTAssertEqual(try text(hub), first); XCTAssertEqual(try text(cursor), second)
            XCTAssertFalse(isLink(cursor))
        }
    }
    func testExplicitEditorSaveBacksUpAndRejectsStaleOrInvalidEdits() throws {
        try fixture { home in
            let file = home.appendingPathComponent(".agents/mcp.json")
            let original = #"{"mcpServers":{},"flag":1}"#
            let new = #"{"mcpServers":{},"flag":2}"#
            try write(original, file)
            let (_, stamp) = try AgentHubService.editableTarget(file, home: home)
            XCTAssertThrowsError(try AgentHubService.saveEditableText(at: file, text: "broken", renderedText: original, expected: stamp, validateMCP: true, home: home))
            XCTAssertEqual(try text(file), original)
            XCTAssertNil(try AgentHubMutation.stamp(file.appendingPathExtension("bak")))
            _ = try AgentHubService.saveEditableText(at: file, text: new, renderedText: original, expected: stamp, validateMCP: true, home: home)
            XCTAssertEqual(try text(file), new)
            XCTAssertEqual(try text(file.appendingPathExtension("bak")), original)
            XCTAssertThrowsError(try AgentHubService.saveEditableText(at: file, text: original, renderedText: original, expected: stamp, validateMCP: true, home: home))
            XCTAssertEqual(try text(file), new)
        }
    }
    func testHubSymlinkBackToSelectedSourceCannotCreateCycle() throws {
        try fixture { home in
            let selected = home.appendingPathComponent(".claude/skills/demo")
            let hub = home.appendingPathComponent(".agents/skills/demo")
            try write("source", selected.appendingPathComponent("SKILL.md"))
            try FileManager.default.createDirectory(at: hub.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(atPath: hub.path, withDestinationPath: selected.path)
            XCTAssertThrowsError(try AgentHubService.synchronizeSkill(skillName: "demo", selectedSource: selected, allAgents: false, home: home))
            XCTAssertFalse(isLink(selected)); XCTAssertTrue(isLink(hub))
            XCTAssertEqual(try text(selected.appendingPathComponent("SKILL.md")), "source")
            XCTAssertNil(try AgentHubMutation.stamp(selected.appendingPathExtension("bak")))
        }
    }
}
