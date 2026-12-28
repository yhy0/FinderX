import AppKit
import XCTest
@testable import FinderX

#if DEBUG

/// Uses the production native window/controller constructors. All files are
/// disposable; no window is ordered front, mount requested, or password book read.
final class IndependentWindowSpacingTests: XCTestCase {
    @MainActor
    private func inspect(_ window: NSWindow, name: String, widths: [CGFloat], height: CGFloat, language: String) throws -> Int {
        let root = try XCTUnwrap(window.contentView)
        var count = 0
        func controls(_ view: NSView) -> [NSView] {
            guard !view.isHiddenOrHasHiddenAncestor else { return [] }
            if view is NSScrollView { return [view] }
            return (view is NSControl ? [view] : []) + view.subviews.flatMap(controls)
        }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            for width in widths {
                window.setContentSize(NSSize(width: width, height: height))
                for _ in 0..<3 { root.layoutSubtreeIfNeeded() }
                let label = "\(name) \(language) \(appearance.rawValue) width=\(width)"
                let visible = controls(root)
                let buttons = visible.compactMap { $0 as? NSButton }
                if name.hasPrefix("compress") || name.hasPrefix("extract") || name.hasPrefix("connectServer") {
                    let cancel = try XCTUnwrap(buttons.first { $0.keyEquivalent == "\u{1b}" },label)
                    let primary = try XCTUnwrap(buttons.first { $0.keyEquivalent == "\r" },label)
                    XCTAssertTrue(cancel.isEnabled,label)
                    if name.hasSuffix("Running") || name.hasSuffix("Busy") {
                        XCTAssertFalse(primary.isEnabled,label)
                    } else {
                        XCTAssertTrue(primary.isEnabled,label)
                    }
                }
                var overflow = 0, clipped = 0
                for control in visible {
                    let rect = control.convert(control.bounds, to: root)
                    if !root.bounds.insetBy(dx: -3, dy: -3).contains(rect) {
                        overflow += 1
                        print("MODAL_OVERFLOW \(label) \(type(of:control)) \(rect) root=\(root.bounds)")
                    }
                    if let button = control as? NSButton, !button.title.isEmpty, button.imagePosition != .imageOnly,
                       button.intrinsicContentSize.width > button.bounds.width + 5 {
                        clipped += 1
                        print("MODAL_CLIPPED_ACTION \(label) \(button.title) width=\(button.bounds.width) intrinsic=\(button.intrinsicContentSize.width)")
                    }
                }
                for field in visible.compactMap({$0 as? NSTextField}) where !field.isEditable && !field.stringValue.isEmpty && field.cell?.wraps != true {
                    if field.intrinsicContentSize.width > field.bounds.width + 6 {
                        print("MODAL_LABEL_TRUNCATED \(label) \(field.stringValue.prefix(120)) width=\(field.bounds.width) intrinsic=\(field.intrinsicContentSize.width)")
                    }
                }
                if width == widths.first, let directory = ProcessInfo.processInfo.environment["FINDERX_MODAL_CAPTURE_DIR"] {
                    let file = URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(language)-\(appearance.rawValue).png")
                    if let image = root.bitmapImageRepForCachingDisplay(in:root.bounds) {
                        root.cacheDisplay(in:root.bounds,to:image)
                        try image.representation(using:.png,properties:[:])?.write(to:file)
                    }
                }
                XCTAssertEqual(root.bounds.width, width, accuracy: 2, label)
                if window.styleMask.contains(.resizable) {
                    XCTAssertEqual(root.bounds.height, height, accuracy: 2, label)
                } else {
                    // Fixed sheets may auto-fit their natural form contents
                    // (e.g. archive progress adds 9pt). They intentionally
                    // have no user resize handle; all controls must fit.
                    XCTAssertGreaterThanOrEqual(root.bounds.height, height - 2, label)
                    print("FIXED_SHEET_HEIGHT \(label) actual=\(root.bounds.height)")
                }
                XCTAssertGreaterThan(visible.count, 0, label)
                XCTAssertEqual(overflow, 0, label)
                XCTAssertEqual(clipped, 0, label)
                DesignSystemComplianceAudit.record(root,context:"modal-\(label)")
                print("MODAL_SPACING \(label) controls=\(visible.count) overflow=\(overflow) clippedActions=\(clipped)")
                count += 1
                if window.styleMask.contains(.resizable) {
                    let minimum = window.contentMinSize.height
                    let short = minimum > 0 && minimum <= height ? minimum : height
                    for proposed in [height + 140, short, height] {
                        window.setContentSize(NSSize(width: width, height: proposed))
                        for _ in 0..<3 { root.layoutSubtreeIfNeeded() }
                        XCTAssertEqual(root.bounds.height, proposed, accuracy: 2, "\(label) resize to \(proposed)")
                        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).height, proposed, accuracy: 2, "\(label) native frame to \(proposed)")
                        for button in controls(root).compactMap({ $0 as? NSButton }) {
                            let rect = button.convert(button.bounds, to: root)
                            XCTAssertGreaterThanOrEqual(rect.minY, -3, "\(label) \(button.title) short height \(proposed)")
                            XCTAssertLessThanOrEqual(rect.maxY, root.bounds.height + 3, "\(label) \(button.title) short height \(proposed)")
                        }
                    }
                    print("MODAL_HEIGHT_RECOVERY \(label) minimum=\(short) restored=\(root.bounds.height)")
                }
            }
        }
        return count
    }

    @MainActor
    func testIndependentWindowGeometryMatrix() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-IndependentLayout-"+UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appendingPathComponent("中文测试 archive preview long synthetic document.txt")
        let second = dir.appendingPathComponent("另一个文件 long synthetic English filename.txt")
        try Data("first line\nsecond line".utf8).write(to: first)
        try Data("first line\nchanged line".utf8).write(to: second)
        let items = try [first,second].map { try XCTUnwrap(FileItem(url: $0)) }
        var total = 0
        for language in AppLanguage.allCases {
            var overrides = original
            overrides[AppSettingsKey.language.storageKey] = language.rawValue
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(overrides, forName: domain)
            let l = language.rawValue
            for action in [ArchiveAction.compress,.extract] {
                let controller = ArchiveOperationSheet(action: action, items: [items[0]], directory: dir)
                let name = action == .compress ? "compress":"extract"
                let height: CGFloat = action == .compress ? 560:425
                total += try inspect(controller.panel, name: name, widths: [480,540,700], height: height, language: l)
                controller.configureLayoutAudit(running:true)
                total += try inspect(controller.panel,name:name+"Running",widths:[480,540,700],height:height,language:l)
                controller.configureLayoutAudit(running:false,failure:L("无法写入目标位置，请选择另一个位置重试", "Could not write to the destination; choose another folder and try again"))
                total += try inspect(controller.panel,name:name+"Recovery",widths:[480,540,700],height:height,language:l)
            }
            let rename = BatchRenameSheet(items: items)
            let renameWindow = try XCTUnwrap(rename.window)
            func findPopup(_ view:NSView) -> NSPopUpButton? {
                if let popup=view as? NSPopUpButton {return popup}
                return view.subviews.lazy.compactMap(findPopup).first
            }
            let popup = try XCTUnwrap(findPopup(XCTUnwrap(renameWindow.contentView)))
            for index in 0..<popup.numberOfItems {
                popup.selectItem(at:index)
                _ = popup.sendAction(popup.action,to:popup.target)
                total += try inspect(renameWindow,name:"batchRenameMode\(index)",widths:[560,650,850],height:390,language:l)
            }
            // Drive the actual number-mode form, not a duplicated model.
            // A malformed value must disable Return; correcting it must restore
            // a valid asynchronous preview without changing either source file.
            func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
            let renameViews = descendants(try XCTUnwrap(renameWindow.contentView))
            let startField = try XCTUnwrap(renameViews.compactMap { $0 as? NSTextField }.first {
                $0.accessibilityLabel() == L("起始编号", "Start At")
            })
            let renameAction = try XCTUnwrap(renameViews.compactMap { $0 as? NSButton }.first { $0.keyEquivalent == "\r" })
            startField.stringValue = "-1"
            rename.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:startField))
            XCTAssertFalse(renameAction.isEnabled)
            total += try inspect(renameWindow,name:"batchRenameInvalid",widths:[560,650,850],height:390,language:l)
            startField.stringValue = "1"
            rename.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:startField))
            let deadline = Date().addingTimeInterval(2)
            while !renameAction.isEnabled && Date() < deadline {
                RunLoop.current.run(until:Date().addingTimeInterval(0.02))
            }
            XCTAssertTrue(renameAction.isEnabled)
            total += try inspect(renameWindow,name:"batchRenameRecovered",widths:[560,650,850],height:390,language:l)
            let book = ArchivePasswordBookWindowController()
            for tab in [ArchivePasswordBookWindowController.Tab.decryption,.encryption] {
                book.configureLayoutAudit(tab:tab)
                total += try inspect(XCTUnwrap(book.window),name:"passwordBook\(tab.rawValue)",widths:[440,520,720],height:420,language:l)
            }
            let preview = ArchivePreviewPanel()
            for encrypted in [false,true] {
                preview.configureLayoutAudit(title:first.lastPathComponent,encrypted:encrypted)
                total += try inspect(preview,name:encrypted ? "archiveLocked":"archivePreview",widths:[520,680,880],height:500,language:l)
            }
            let connect = ConnectServerWindowController()
            connect.configureLayoutAudit(connecting:true)
            total += try inspect(XCTUnwrap(connect.window),name:"connectServerBusy",widths:[400,470,650],height:340,language:l)
            connect.configureLayoutAudit(connecting:false,error:L("连接失败，请检查服务器地址并重试", "Connection failed; check the server address and try again"))
            total += try inspect(XCTUnwrap(connect.window),name:"connectServerRecovery",widths:[400,470,650],height:340,language:l)
            let code = CodePreviewPanel()
            code.showLoading(language:.swift)
            code.render(CodeDocument(language:.swift,text:"let fixture = 1",isTruncated:true),tokens:[])
            total += try inspect(code,name:"sourcePreview",widths:[330,770,950],height:550,language:l)
            code.showSourceReloadRequired()
            total += try inspect(code,name:"sourcePreviewReload",widths:[330,770,950],height:550,language:l)
            let diff = FileDiffWindowController(leftURL:first,rightURL:second,onCopied:nil)
            let diffWindow = try XCTUnwrap(diff.window)
            let diffViews = descendants(try XCTUnwrap(diffWindow.contentView))
            let stats = try XCTUnwrap(diffViews.compactMap { $0 as? NSTextField }.first {
                $0.stringValue == L("正在对比…", "Comparing…")
            })
            let diffDeadline = Date().addingTimeInterval(2)
            while stats.stringValue == L("正在对比…", "Comparing…") && Date() < diffDeadline {
                RunLoop.current.run(until:Date().addingTimeInterval(0.02))
            }
            XCTAssertNotEqual(stats.stringValue,L("正在对比…", "Comparing…"))
            total += try inspect(diffWindow,name:"fileDiff",widths:[780,1100,1280],height:700,language:l)
            diff.selectSideBySideLayoutFixture()
            for width:CGFloat in [780,1100,1280,780] {
                diffWindow.setContentSize(NSSize(width:width,height:700))
                for _ in 0..<3{diffWindow.contentView?.layoutSubtreeIfNeeded()}
                TableLayoutAudit.record(try XCTUnwrap(diffWindow.contentView),context:"loaded-sideBySide-\(l)-\(width)")
            }
            diff.window?.close()
        }
        XCTAssertEqual(try String(contentsOf:first,encoding:.utf8),"first line\nsecond line")
        XCTAssertEqual(try String(contentsOf:second,encoding:.utf8),"first line\nchanged line")
        XCTAssertEqual(total,252)
        print("MODAL_SPACING_TOTAL cases=\(total)")
    }
}
#endif
