import XCTest
@testable import FinderX

final class FileDialogCompanionTests: XCTestCase {
    func testNormalizeDialogPathHandlesQuotesTildeAndFileURL() {
        let home = NSHomeDirectory()
        XCTAssertEqual(
            FileDialogCompanionService.normalizeDialogPath("  \"~/Downloads\"  "),
            URL(fileURLWithPath: home).appendingPathComponent("Downloads").standardizedFileURL.path
        )
        XCTAssertEqual(
            FileDialogCompanionService.normalizeDialogPath("file:///Users/yhy/Downloads"),
            "/Users/yhy/Downloads"
        )
        XCTAssertEqual(
            FileDialogCompanionService.normalizeDialogPath("   "),
            ""
        )
    }

    func testSaveAsFieldDetectionPreventsOverwritingFilename() {
        XCTAssertTrue(
            FileDialogCompanionService.isLikelySaveAsField(
                identifier: "saveAsNameTextField",
                title: "",
                description: "",
                placeholder: ""
            )
        )
        XCTAssertTrue(
            FileDialogCompanionService.isLikelySaveAsField(
                identifier: "",
                title: "存储为：",
                description: "",
                placeholder: ""
            )
        )
        XCTAssertFalse(
            FileDialogCompanionService.isLikelySaveAsField(
                identifier: "GoToPathField",
                title: "",
                description: "前往文件夹",
                placeholder: "输入路径"
            )
        )
    }

    func testGoToFolderFieldDetectionMatchesEnglishAndChinese() {
        XCTAssertTrue(
            FileDialogCompanionService.isLikelyGoToFolderField(
                identifier: "",
                title: "",
                description: "前往文件夹",
                placeholder: ""
            )
        )
        XCTAssertTrue(
            FileDialogCompanionService.isLikelyGoToFolderField(
                identifier: "GoToField",
                title: "",
                description: "",
                placeholder: "Go to the folder"
            )
        )
        XCTAssertFalse(
            FileDialogCompanionService.isLikelyGoToFolderField(
                identifier: "SearchField",
                title: "Search",
                description: "Search",
                placeholder: "Search"
            )
        )
    }
}
