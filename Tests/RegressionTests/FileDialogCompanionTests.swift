import AppKit
import ApplicationServices
import XCTest
@testable import FinderX

@MainActor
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

    // MARK: - Fix 1: Common-Mode RunLoop Scheduling

    func testObserverAndTimerRunLoopModesUseCommonModes() {
        XCTAssertEqual(FileDialogCompanionService.observerRunLoopMode, .commonModes)
        XCTAssertEqual(FileDialogCompanionService.timerRunLoopMode, .common)
    }

    func testCommonModeTimerFiresDuringModalPanelRunLoopMode() {
        var fired = false
        let timer = FileDialogCompanionService.scheduleCommonModeTimer(
            interval: 0.02,
            tolerance: 0,
            repeats: false
        ) {
            fired = true
        }
        defer { timer.invalidate() }

        let deadline = Date(timeIntervalSinceNow: 0.4)
        while !fired && Date() < deadline {
            RunLoop.main.run(mode: .modalPanel, before: Date(timeIntervalSinceNow: 0.02))
        }
        XCTAssertTrue(fired, "Common-mode timer must fire while RunLoop is in .modalPanel mode (runModal())")
    }

    // MARK: - Fix 2: Companion Panel worksWhenModal & In-Process Fast Path

    func testCompanionPanelWorksWhenModalAndFloatsAboveModalPanels() {
        let companion = FileDialogCompanionPanel()
        XCTAssertTrue(companion.worksWhenModal, "Companion panel must allow typing/clicking during runModal()")
        XCTAssertTrue(companion.canBecomeKey)
        XCTAssertFalse(companion.canBecomeMain)
        XCTAssertGreaterThan(companion.level.rawValue, NSWindow.Level.modalPanel.rawValue)

        let cocoaDialog = NSRect(x: 200, y: 200, width: 620, height: 420)
        companion.update(cocoaDialogFrame: cocoaDialog, openDirectories: [])
        XCTAssertGreaterThanOrEqual(companion.frame.width, 440)
        XCTAssertEqual(companion.frame.height, 74)
        companion.orderOut(nil)
    }

    func testActiveInProcessSavePanelDetectionAndPriority() {
        let openPanel = NSOpenPanel()
        let savePanel = NSSavePanel()
        let normalWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )

        // Inactive app never attaches to in-process panel
        XCTAssertNil(
            FileDialogCompanionService.activeInProcessSavePanel(
                modalWindow: openPanel,
                keyWindow: openPanel,
                windows: [normalWindow, openPanel],
                isAppActive: false,
                requireVisible: false
            )
        )

        // Hidden panel is ignored when requireVisible is true
        XCTAssertNil(
            FileDialogCompanionService.activeInProcessSavePanel(
                modalWindow: openPanel,
                keyWindow: nil,
                windows: [openPanel],
                isAppActive: true,
                requireVisible: true
            )
        )

        // Modal NSSavePanel / NSOpenPanel takes top priority
        let detectedModal = FileDialogCompanionService.activeInProcessSavePanel(
            modalWindow: openPanel,
            keyWindow: savePanel,
            windows: [normalWindow, savePanel, openPanel],
            isAppActive: true,
            requireVisible: false
        )
        XCTAssertTrue(detectedModal === openPanel)

        // Falls back to keyWindow NSSavePanel and then windows list
        let detectedKey = FileDialogCompanionService.activeInProcessSavePanel(
            modalWindow: nil,
            keyWindow: savePanel,
            windows: [normalWindow, openPanel, savePanel],
            isAppActive: true,
            requireVisible: false
        )
        XCTAssertTrue(detectedKey === savePanel)

        let detectedFromList = FileDialogCompanionService.activeInProcessSavePanel(
            modalWindow: nil,
            keyWindow: normalWindow,
            windows: [normalWindow, openPanel],
            isAppActive: true,
            requireVisible: false
        )
        XCTAssertTrue(detectedFromList === openPanel)
    }

    func testApplyPathDirectlyUpdatesInProcessOpenAndSavePanels() {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).standardizedFileURL
        let sampleFile = tmpDir.appendingPathComponent("example-report.txt")

        let openPanel = NSOpenPanel()
        FileDialogCompanionService.applyPath(tmpDir, isDirectory: true, to: openPanel)
        XCTAssertEqual(openPanel.directoryURL?.standardizedFileURL.path, tmpDir.path)

        FileDialogCompanionService.applyPath(sampleFile, isDirectory: false, to: openPanel)
        XCTAssertEqual(openPanel.directoryURL?.standardizedFileURL.path, tmpDir.path)

        let savePanel = NSSavePanel()
        FileDialogCompanionService.applyPath(sampleFile, isDirectory: false, to: savePanel)
        XCTAssertEqual(savePanel.directoryURL?.standardizedFileURL.path, tmpDir.path)
        XCTAssertEqual(savePanel.nameFieldStringValue, "example-report.txt")
    }

    // MARK: - Fix 3: Pending Re-evaluation Coalescing & Appearance Retries

    func testEvaluationCoalescerNeverDropsConcurrentRequestsAndUpgradesToEventDriven() {
        var coalescer = FileDialogCompanionService.EvaluationCoalescer()

        XCTAssertTrue(coalescer.beginOrQueue(isPeriodicFallback: true))
        XCTAssertFalse(coalescer.beginOrQueue(isPeriodicFallback: true))
        XCTAssertTrue(coalescer.hasPending)
        XCTAssertFalse(coalescer.pendingEventDriven)

        // An event-driven request arriving while busy upgrades the queued rerun
        XCTAssertFalse(coalescer.beginOrQueue(isPeriodicFallback: false))
        XCTAssertTrue(coalescer.pendingEventDriven)

        let firstFinish = coalescer.finish()
        XCTAssertTrue(firstFinish.shouldRerun)
        XCTAssertFalse(firstFinish.isPeriodicFallback)

        // Next evaluation runs cleanly and finishes with no pending rerun
        XCTAssertTrue(coalescer.beginOrQueue(isPeriodicFallback: false))
        let secondFinish = coalescer.finish()
        XCTAssertFalse(secondFinish.shouldRerun)
    }

    func testDialogAppearanceRetryDelaysAreBoundedAndIncreasing() {
        let delays = FileDialogCompanionService.dialogAppearanceRetryDelays
        XCTAssertGreaterThanOrEqual(delays.count, 3)
        for i in 1..<delays.count {
            XCTAssertGreaterThan(delays[i], delays[i - 1])
        }
        XCTAssertLessThanOrEqual(delays.last ?? 99, 1.0)
    }

    // MARK: - Fix 4: Structural Dialog Classification & File-List Roles

    func testFileListRolesCoverOutlineBrowserTableListAndCollection() {
        XCTAssertTrue(FileDialogCompanionService.isFileListRole(kAXOutlineRole as String))
        XCTAssertTrue(FileDialogCompanionService.isFileListRole(kAXBrowserRole as String))
        XCTAssertTrue(FileDialogCompanionService.isFileListRole(kAXTableRole as String))
        XCTAssertTrue(FileDialogCompanionService.isFileListRole(kAXListRole as String))
        XCTAssertTrue(FileDialogCompanionService.isFileListRole("AXCollection"))

        XCTAssertFalse(FileDialogCompanionService.isFileListRole(kAXButtonRole as String))
        XCTAssertFalse(FileDialogCompanionService.isFileListRole(kAXTextFieldRole as String))
        XCTAssertFalse(FileDialogCompanionService.isFileListRole(kAXGroupRole as String))
    }

    func testStructuralDefaultButtonRecognizesCustomPromptsOnStandardWindow() {
        // Custom prompts like "预览" / "下一步" won't match title whitelist,
        // but kAXDefaultButtonAttribute sets hasStructuralDefaultButton = true.
        let customPromptStandardWindow = FileDialogCompanionService.DialogStructureSignals(
            isExplicitDialog: false,
            isStandardWindow: true,
            hasFileList: true,
            hasCancelButton: true,
            hasPrimaryActionButton: false,
            hasStructuralDefaultButton: true
        )
        XCTAssertTrue(FileDialogCompanionService.matchesFileDialogStructure(customPromptStandardWindow))

        // Ordinary app window with sidebar outline + default button but no Cancel button must NOT match
        let ordinaryAppWindow = FileDialogCompanionService.DialogStructureSignals(
            isExplicitDialog: false,
            isStandardWindow: true,
            hasFileList: true,
            hasCancelButton: false,
            hasPrimaryActionButton: false,
            hasStructuralDefaultButton: true
        )
        XCTAssertFalse(FileDialogCompanionService.matchesFileDialogStructure(ordinaryAppWindow))

        // Explicit AXDialog / AXSheet with icon view (AXCollection) + structural default button matches
        let explicitSheet = FileDialogCompanionService.DialogStructureSignals(
            isExplicitDialog: true,
            isStandardWindow: false,
            hasFileList: true,
            hasCancelButton: false,
            hasPrimaryActionButton: false,
            hasStructuralDefaultButton: true
        )
        XCTAssertTrue(FileDialogCompanionService.matchesFileDialogStructure(explicitSheet))

        // Any dialog lacking a file list is rejected
        let noFileList = FileDialogCompanionService.DialogStructureSignals(
            isExplicitDialog: true,
            isStandardWindow: false,
            hasFileList: false,
            hasCancelButton: true,
            hasPrimaryActionButton: true,
            hasStructuralDefaultButton: true
        )
        XCTAssertFalse(FileDialogCompanionService.matchesFileDialogStructure(noFileList))
    }

    // MARK: - Fix 5: Target-Switch Hysteresis (Anti-Thrash)

    func testTargetSwitchHysteresisPreventsRapidXPCFlapping() {
        var hysteresis = FileDialogCompanionService.TargetSwitchHysteresis(debounceInterval: 0.45)
        let chromeInProcess = FileDialogCompanionService.TargetIdentity(pid: 100, hostPID: 100, isXPC: false)
        let chromeXPC = FileDialogCompanionService.TargetIdentity(pid: 200, hostPID: 100, isXPC: true)

        // Initial attachment accepts immediately
        XCTAssertEqual(
            hysteresis.evaluate(current: nil, currentStillValid: false, candidate: chromeInProcess, now: 10.0),
            .accept
        )

        // Transient flip to XPC while in-process dialog is still valid is deferred
        XCTAssertEqual(
            hysteresis.evaluate(current: chromeInProcess, currentStillValid: true, candidate: chromeXPC, now: 10.1),
            .deferSwitch(retryAfter: 0.45)
        )

        // Bouncing back to original target cancels pending switch with zero thrash
        XCTAssertEqual(
            hysteresis.evaluate(current: chromeInProcess, currentStillValid: true, candidate: chromeInProcess, now: 10.2),
            .accept
        )
        XCTAssertNil(hysteresis.pendingTarget)

        // Genuine persistent switch to XPC is accepted after debounceInterval
        XCTAssertEqual(
            hysteresis.evaluate(current: chromeInProcess, currentStillValid: true, candidate: chromeXPC, now: 11.0),
            .deferSwitch(retryAfter: 0.45)
        )
        XCTAssertEqual(
            hysteresis.evaluate(current: chromeInProcess, currentStillValid: true, candidate: chromeXPC, now: 11.5),
            .accept
        )

        // Switching when current target is no longer valid happens immediately
        XCTAssertEqual(
            hysteresis.evaluate(current: chromeXPC, currentStillValid: false, candidate: chromeInProcess, now: 12.0),
            .accept
        )
    }
}
