import Foundation
import XCTest
@testable import FinderX

final class AgentHubEditingIntentTests: XCTestCase {
    func testSelectionTracksObjectAcrossReorderFilterAndSections() {
        var selection = AgentHubSelectionIntent()
        XCTAssertEqual(selection.row(in: ["a", "b"], section: 1), 0)
        selection.select("b", in: 1)
        XCTAssertEqual(selection.row(in: ["b", "a"], section: 1), 0)
        XCTAssertNil(selection.row(in: ["a"], section: 1))
        XCTAssertEqual(selection.row(in: ["x"], section: 2), 0)
        XCTAssertEqual(selection.row(in: ["a", "b"], section: 1), 1)
        XCTAssertEqual(selection.row(in: ["y", "x"], section: 2), 1)
    }

    func testDirtyEditorsCannotBeReclaimedAndRequireExplicitDecision() {
        let clean = AgentHubEditorLifecycle(dirty: false, scanning: false, resolving: false)
        XCTAssertTrue(clean.canReclaim)
        XCTAssertEqual(clean.closeDisposition, .allow)
        let scanning = AgentHubEditorLifecycle(dirty: false, scanning: true, resolving: false)
        XCTAssertFalse(scanning.canReclaim)
        XCTAssertEqual(scanning.closeDisposition, .allow)
        let draft = AgentHubEditorLifecycle(dirty: true, scanning: false, resolving: false)
        XCTAssertFalse(draft.canReclaim)
        XCTAssertEqual(draft.closeDisposition, .resolveDraft)
        let resolving = AgentHubEditorLifecycle(dirty: true, scanning: false, resolving: true)
        XCTAssertFalse(resolving.canReclaim)
        XCTAssertEqual(resolving.closeDisposition, .blocked)
    }

    func testSourcePathAndProductQualifyModelIdentity() {
        let a = URL(fileURLWithPath: "/tmp/fixture-a/SKILL.md")
        let b = URL(fileURLWithPath: "/tmp/fixture-b/SKILL.md")
        XCTAssertNotEqual(AgentHubSelectionIntent.identity("same", product: .claude, source: a),
                          AgentHubSelectionIntent.identity("same", product: .claude, source: b))
        XCTAssertNotEqual(AgentHubSelectionIntent.identity("same", product: .claude, source: a),
                          AgentHubSelectionIntent.identity("same", product: .codex, source: a))
    }

    func testDraftSaveRejectsExternalChangeAndRetargetedLink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AgentEditIntent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.md"), b = root.appendingPathComponent("b.md")
        let link = root.appendingPathComponent("logical.md")
        try Data("initial".utf8).write(to: a)
        try Data("untouched".utf8).write(to: b)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: a)
        let (resolved, stamp) = try AgentHubService.editableTarget(link, home: root)
        let baseline = AgentHubEditBaseline(logicalURL: link, resolvedURL: resolved, stamp: stamp, text: "initial")
        XCTAssertFalse(baseline.isDirty("initial"))
        XCTAssertTrue(baseline.isDirty("draft"))
        try Data("external edit".utf8).write(to: a)
        XCTAssertThrowsError(try baseline.save("draft", validateMCP: false, home: root))
        XCTAssertEqual(try String(contentsOf: a, encoding: .utf8), "external edit")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: b)
        XCTAssertThrowsError(try baseline.save("draft", validateMCP: false, home: root))
        XCTAssertEqual(try String(contentsOf: b, encoding: .utf8), "untouched")
        XCTAssertTrue(baseline.isDirty("draft"))
    }

    func testExplicitSaveUsesExistingTransactionalService() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AgentEditIntent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("rule.md")
        try Data("original".utf8).write(to: file)
        let (resolved, stamp) = try AgentHubService.editableTarget(file, home: root)
        let baseline = AgentHubEditBaseline(logicalURL: file, resolvedURL: resolved, stamp: stamp, text: "original")
        _ = try baseline.save("explicit draft", validateMCP: false, home: root)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "explicit draft")
        XCTAssertEqual(try String(contentsOf: file.appendingPathExtension("bak"), encoding: .utf8), "original")
    }
}
