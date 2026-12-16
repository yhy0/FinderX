import Foundation
import XCTest
@testable import FinderX

final class GeminiTaskBackupScanTests: XCTestCase {
    func testDiscoveryOnlyOffersBackupDirectoriesAndRejectsSymlinks() throws {
        try withFixture { root in
            let tasks = root.appendingPathComponent(".gemini/tasks", isDirectory: true)
            let activeBackup = tasks.appendingPathComponent("c_aaa/backup/Users/yhy/Documents", isDirectory: true)
            let activeWorkspace = tasks.appendingPathComponent("c_aaa/workspace", isDirectory: true)
            try FileManager.default.createDirectory(at: activeBackup, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: activeWorkspace, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 4096).write(to: activeBackup.appendingPathComponent("snapshot.bin"))

            // Task with only a workspace (no snapshot) is ignored.
            let workspaceOnly = tasks.appendingPathComponent("c_bbb/workspace", isDirectory: true)
            try FileManager.default.createDirectory(at: workspaceOnly, withIntermediateDirectories: true)

            // Symlinked backup must be rejected.
            let linkTarget = root.appendingPathComponent("outside", isDirectory: true)
            try FileManager.default.createDirectory(at: linkTarget, withIntermediateDirectories: true)
            let symlinkTask = tasks.appendingPathComponent("c_ccc", isDirectory: true)
            try FileManager.default.createDirectory(at: symlinkTask, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: symlinkTask.appendingPathComponent("backup"), withDestinationURL: linkTarget)

            let candidates = JunkCleanupScanner.discoverGeminiTaskBackups(home: root.path)
            XCTAssertEqual(candidates.map(\.taskID), ["c_aaa"])
            XCTAssertTrue(candidates[0].backupPath.hasSuffix("/.gemini/tasks/c_aaa/backup"))
            XCTAssertFalse(candidates[0].backupPath.hasSuffix("/workspace"))
            XCTAssertEqual(candidates[0].backedUpTargets, ["Documents"])
        }
    }

    func testDiscoveryUsesWorkspaceActivityForIdleDetection() throws {
        try withFixture { root in
            let tasks = root.appendingPathComponent(".gemini/tasks", isDirectory: true)
            let task = tasks.appendingPathComponent("c_old", isDirectory: true)
            let backup = task.appendingPathComponent("backup", isDirectory: true)
            let workspace = task.appendingPathComponent("workspace", isDirectory: true)
            try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)

            let tenDaysAgo = Date(timeIntervalSinceNow: -10 * 86_400)
            for dir in [backup, workspace, task] {
                try FileManager.default.setAttributes([.modificationDate: tenDaysAgo], ofItemAtPath: dir.path)
            }

            let candidates = JunkCleanupScanner.discoverGeminiTaskBackups(home: root.path)
            let candidate = try XCTUnwrap(candidates.first)
            let nowSec = Int(Date().timeIntervalSince1970)
            XCTAssertGreaterThanOrEqual(nowSec - candidate.activitySec, 9 * 86_400)
        }
    }

    func testDiscoveryDetectsNestedWorkspaceFileModification() throws {
        try withFixture { root in
            let tasks = root.appendingPathComponent(".gemini/tasks", isDirectory: true)
            let task = tasks.appendingPathComponent("c_nested", isDirectory: true)
            let backup = task.appendingPathComponent("backup", isDirectory: true)
            let nestedDir = task.appendingPathComponent("workspace/sub", isDirectory: true)
            try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
            let nestedFile = nestedDir.appendingPathComponent("report.md")
            try Data("fresh edit".utf8).write(to: nestedFile)

            // Backdate parent directories to 10 days ago while keeping the nested file fresh.
            let tenDaysAgo = Date(timeIntervalSinceNow: -10 * 86_400)
            for dir in [backup, nestedDir, task.appendingPathComponent("workspace", isDirectory: true), task] {
                try FileManager.default.setAttributes([.modificationDate: tenDaysAgo], ofItemAtPath: dir.path)
            }

            let candidates = JunkCleanupScanner.discoverGeminiTaskBackups(home: root.path)
            let candidate = try XCTUnwrap(candidates.first)
            let nowSec = Int(Date().timeIntervalSince1970)
            XCTAssertLessThan(nowSec - candidate.activitySec, 3600)
        }
    }

    func testPresentationTagsActiveAndIdleBackups() {
        let now = 1_800_000_000
        let recentHours = JunkCleanupScanner.geminiTaskBackupPresentation(
            activitySec: now - 2 * 3600,
            nowSec: now,
            backedUpTargets: ["Documents", "Desktop"]
        )
        XCTAssertEqual(recentHours.tagStyle, .active)
        XCTAssertTrue(recentHours.detail.contains("Documents"))

        let recentTwoDays = JunkCleanupScanner.geminiTaskBackupPresentation(
            activitySec: now - 2 * 86_400,
            nowSec: now
        )
        XCTAssertEqual(recentTwoDays.tagStyle, .active)

        let idle = JunkCleanupScanner.geminiTaskBackupPresentation(
            activitySec: now - 5 * 86_400,
            nowSec: now,
            backedUpTargets: ["Documents"]
        )
        XCTAssertEqual(idle.tagStyle, .idle)
        XCTAssertTrue(idle.detail.contains("5") || idle.detail.contains("Idle 5"))
        XCTAssertTrue(idle.detail.contains("Documents"))
    }

    func testProtectedPathGuardsGeminiConfigAndTaskWorkspaces() {
        XCTAssertTrue(JunkCleanupScanner.isProtectedPath("/Users/yhy/.gemini/skills"))
        XCTAssertTrue(JunkCleanupScanner.isProtectedPath("/Users/yhy/.gemini/settings/config.json"))
        XCTAssertTrue(JunkCleanupScanner.isProtectedPath("/Users/yhy/.gemini/memories"))
        XCTAssertTrue(JunkCleanupScanner.isProtectedPath("/Users/yhy/.gemini/antigravity/brain"))
        XCTAssertTrue(JunkCleanupScanner.isProtectedPath("/Users/yhy/.gemini/tasks/c_aaa/workspace"))
        XCTAssertTrue(JunkCleanupScanner.isProtectedPath("/Users/yhy/.gemini/tasks/c_aaa/workspace/out.txt"))
        XCTAssertFalse(JunkCleanupScanner.isProtectedPath("/Users/yhy/.gemini/tasks/c_aaa/backup"))
    }

    private func withFixture(_ action: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try action(root)
    }
}
