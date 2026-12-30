import AppKit
import Foundation
import UniformTypeIdentifiers

enum ClipboardImportSource: Sendable {
    case paste
    case maccy
    case raycast

    var displayName: String {
        switch self {
        case .paste: return "Paste"
        case .maccy: return "Maccy"
        case .raycast: return "Raycast"
        }
    }
}

@MainActor
final class PasteImportFlowController: NSObject, NSWindowDelegate {
    static let shared = PasteImportFlowController()

    private var active = false
    private var currentSource: ClipboardImportSource = .paste
    private weak var parentWindow: NSWindow?
    private var progressPanel: NSPanel?
    private var progressLabel: NSTextField?
    private var progressIndicator: NSProgressIndicator?
    private var cancelButton: NSButton?
    private var cancellation: PasteImportCancellation?

    func start(from window: NSWindow?) {
        start(.paste, from: window)
    }

    func startMaccy(from window: NSWindow?) {
        start(.maccy, from: window)
    }

    func startRaycast(from window: NSWindow?) {
        start(.raycast, from: window)
    }

    func start(_ source: ClipboardImportSource, from window: NSWindow?) {
        guard !active else {
            progressPanel?.makeKeyAndOrderFront(nil)
            return
        }
        active = true
        currentSource = source
        parentWindow = window

        switch source {
        case .paste:
            showProgress(L("正在查找 Paste 数据…", "Looking for Paste data…"), token: nil)
            Task { @MainActor in
                let found = await Task.detached(priority: .userInitiated) {
                    PasteClipboardImporter.locate()
                }.value
                hideProgress()
                if let found {
                    await preview(found, passphrase: nil)
                } else {
                    await chooseAndPreview()
                }
            }
        case .maccy:
            showProgress(L("正在查找 Maccy 数据…", "Looking for Maccy data…"), token: nil)
            Task { @MainActor in
                let found = await Task.detached(priority: .userInitiated) {
                    MaccyClipboardImporter.locate()
                }.value
                hideProgress()
                if let found {
                    await preview(found, passphrase: nil)
                } else {
                    await chooseAndPreview()
                }
            }
        case .raycast:
            Task { @MainActor in
                await chooseAndPreview()
            }
        }
    }

    private func finish() {
        hideProgress()
        active = false
        cancellation = nil
    }

    private func chooseAndPreview() async {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        switch currentSource {
        case .paste:
            panel.title = L("选择 Paste 数据", "Choose Paste Data")
            panel.prompt = L("预览", "Preview")
            panel.message = L(
                "请选择包含 db.sqlite 的 Paste 文件夹（推荐，可同时读取图片附件），或直接选择 db.sqlite。\n"
                + "Setapp：~/Library/Application Support/com.wiheads.paste-setapp\n"
                + "App Store：~/Library/Containers/com.wiheads.paste/Data/Library/Application Support/com.wiheads.paste\n"
                + "官网直装版：~/Library/Application Support/com.wiheads.paste\n"
                + "Finder X 只会读取 Paste 数据，不会修改它。按 ⇧⌘G 可输入隐藏路径。",
                "Choose the Paste folder containing db.sqlite (recommended to include image attachments), or choose db.sqlite itself.\n"
                + "Setapp: ~/Library/Application Support/com.wiheads.paste-setapp\n"
                + "App Store: ~/Library/Containers/com.wiheads.paste/Data/Library/Application Support/com.wiheads.paste\n"
                + "Direct download: ~/Library/Application Support/com.wiheads.paste\n"
                + "Finder X only reads Paste data and never modifies it. Press ⇧⌘G to enter a hidden path.")
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
        case .maccy:
            panel.title = L("选择 Maccy 数据", "Choose Maccy Data")
            panel.prompt = L("预览", "Preview")
            panel.message = L(
                "请选择包含 Storage.sqlite 的 Maccy 文件夹，或直接选择 Storage.sqlite。\n"
                + "沙盒版：~/Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy\n"
                + "直装版：~/Library/Application Support/Maccy\n"
                + "Finder X 只会读取 Maccy 数据，不会修改它。按 ⇧⌘G 可输入隐藏路径。",
                "Choose the Maccy folder containing Storage.sqlite, or choose Storage.sqlite itself.\n"
                + "Sandboxed: ~/Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy\n"
                + "Direct: ~/Library/Application Support/Maccy\n"
                + "Finder X only reads Maccy data and never modifies it. Press ⇧⌘G to enter a hidden path.")
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy", isDirectory: true)
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
        case .raycast:
            panel.title = L("选择 Raycast 导出文件 (.rayconfig)", "Choose Raycast Export (.rayconfig)")
            panel.prompt = L("下一步", "Next")
            panel.message = L(
                "请选择由 Raycast「Export Settings & Data」导出的 .rayconfig 文件（支持 Raycast v2.x 的 RAYCFG3 格式）。\n"
                + "Finder X 仅在内存中解密并读取剪贴板历史，不会保存你的密码。",
                "Choose a .rayconfig file created by Raycast's \"Export Settings & Data\" (Raycast v2.x RAYCFG3 format).\n"
                + "Finder X decrypts in memory only and never saves your passphrase.")
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Desktop", isDirectory: true)
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            if let rayType = UTType(filenameExtension: "rayconfig") {
                panel.allowedContentTypes = [rayType]
            }
        }

        guard panel.runModal() == .OK, let url = panel.url else {
            finish()
            return
        }

        if currentSource == .raycast {
            let validMagic = await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return RaycastDecoder.isExport(at: url)
            }.value
            guard validMagic else {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L("不是有效的 Raycast 导出文件", "Not a Valid Raycast Export")
                alert.informativeText = RaycastImportError.notRaycastExport.localizedDescription
                alert.addButton(withTitle: L("选择其他文件…", "Choose Other File…"))
                alert.addButton(withTitle: L("取消", "Cancel"))
                if alert.runModal() == .alertFirstButtonReturn {
                    await chooseAndPreview()
                } else {
                    finish()
                }
                return
            }
            guard let passphrase = promptRaycastPassphrase(fileName: url.lastPathComponent) else {
                finish()
                return
            }
            await preview(url, passphrase: passphrase)
        } else {
            await preview(url, passphrase: nil)
        }
    }

    private func promptRaycastPassphrase(fileName: String, retryHint: String? = nil) -> String? {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("输入 Raycast 导出密码", "Enter Raycast Export Passphrase")
        var info = L(
            "请输入导出 \(fileName) 时设置的密码（Raycast → Settings → Advanced → Export）。密码仅用于本次内存解密，不会被记录或保存。",
            "Enter the passphrase set when exporting \(fileName) (Raycast → Settings → Advanced → Export). It is used only in memory and never saved.")
        if let retryHint {
            info = retryHint + "\n\n" + info
        }
        alert.informativeText = info

        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.placeholderString = L("导出密码", "Export passphrase")
        alert.accessoryView = input
        alert.addButton(withTitle: L("解密并预览", "Decrypt & Preview"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.window.initialFirstResponder = input

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = input.stringValue
        input.stringValue = ""
        return value
    }

    private func preview(_ url: URL, passphrase: String?) async {
        let source = currentSource
        let token = PasteImportCancellation()
        showProgress(
            source == .raycast
                ? L("正在解密并分析 Raycast 数据…", "Decrypting and analyzing Raycast data…")
                : L("正在分析 \(source.displayName) 数据…", "Analyzing \(source.displayName) data…"),
            token: token
        )
        do {
            let options = PasteImportOptions.current()
            let report = try await runImporter(source: source, url: url, passphrase: passphrase, options: options, dryRun: true, token: token)
            hideProgress()
            if report.cancelled || token.isCancelled {
                finish()
                return
            }

            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L("从 \(source.displayName) 导入剪贴板历史？", "Import Clipboard History from \(source.displayName)?")
            alert.informativeText = url.path + "\n\n" + Self.describe(report, preview: true, retentionDays: options.retentionDays, source: source)
            let hasChanges = report.imported > 0 || report.updatedExisting > 0
            if hasChanges {
                alert.addButton(withTitle: L("导入", "Import"))
                alert.addButton(withTitle: L("取消", "Cancel"))
            } else {
                alert.addButton(withTitle: L("关闭", "Close"))
            }
            alert.addButton(withTitle: L("选择其他数据…", "Choose Other Data…"))
            let response = alert.runModal()
            if hasChanges && response == .alertFirstButtonReturn {
                await performImport(url, passphrase: passphrase)
            } else if (hasChanges && response == .alertThirdButtonReturn)
                        || (!hasChanges && response == .alertSecondButtonReturn) {
                await chooseAndPreview()
            } else {
                finish()
            }
        } catch {
            hideProgress()
            if token.isCancelled {
                finish()
                return
            }
            if source == .raycast, let rayErr = error as? RaycastImportError, rayErr == .wrongPassphrase {
                if let retryPass = promptRaycastPassphrase(
                    fileName: url.lastPathComponent,
                    retryHint: L("密码不正确，请重新输入。", "Incorrect passphrase. Please try again.")
                ) {
                    await preview(url, passphrase: retryPass)
                    return
                }
                finish()
                return
            }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("无法预览 \(source.displayName) 数据", "Cannot Preview \(source.displayName) Data")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: L("选择其他数据…", "Choose Other Data…"))
            alert.addButton(withTitle: L("取消", "Cancel"))
            if alert.runModal() == .alertFirstButtonReturn {
                await chooseAndPreview()
            } else {
                finish()
            }
        }
    }

    private func runImporter(
        source: ClipboardImportSource,
        url: URL,
        passphrase: String?,
        options: PasteImportOptions,
        dryRun: Bool,
        token: PasteImportCancellation
    ) async throws -> PasteImportReport {
        let database = await Task.detached(priority: .userInitiated) { ClipboardDatabase.shared }.value
        let progress = progressHandler()
        switch source {
        case .paste:
            let importer = PasteClipboardImporter(source: url, database: database, options: options)
            return try await importer.runAsync(dryRun: dryRun, cancellation: token, progress: progress)
        case .maccy:
            let resolved = try MaccyClipboardImporter.resolve(url)
            let importer = MaccyClipboardImporter(sourceURL: resolved, selectionURL: url, database: database, options: options)
            return try await importer.runAsync(dryRun: dryRun, cancellation: token, progress: progress)
        case .raycast:
            let importer = RaycastClipboardImporter(sourceURL: url, passphrase: passphrase ?? "", database: database, options: options)
            return try await importer.runAsync(dryRun: dryRun, cancellation: token, progress: progress)
        }
    }

    private func performImport(_ url: URL, passphrase: String?) async {
        let source = currentSource
        let token = PasteImportCancellation()
        showProgress(L("正在导入 \(source.displayName) 数据…", "Importing \(source.displayName) data…"), token: token)
        do {
            // Apply the latest privacy settings if the user changed them during the preview.
            let current = PasteImportOptions.current()
            let report = try await runImporter(source: source, url: url, passphrase: passphrase, options: current, dryRun: false, token: token)
            hideProgress()
            NotificationCenter.default.post(name: .clipboardHistoryDidChange, object: nil)
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = report.cancelled
                ? L("已停止导入", "Import Stopped")
                : L("\(source.displayName) 导入完成", "\(source.displayName) Import Complete")
            var text = Self.describe(report, preview: false, retentionDays: current.retentionDays, source: source)
            if report.cancelled {
                text += L("\n\n已导入的条目会保留；再次导入时会自动跳过重复条目。",
                          "\n\nItems already imported are kept; importing again skips duplicates.")
            }
            alert.informativeText = text
            alert.addButton(withTitle: L("好", "OK"))
            alert.runModal()
        } catch {
            hideProgress()
            NotificationCenter.default.post(name: .clipboardHistoryDidChange, object: nil)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("\(source.displayName) 导入未完成", "\(source.displayName) Import Did Not Finish")
            alert.informativeText = error.localizedDescription
                + L("\n\n已完成的条目会保留，可重试导入。", "\n\nCompleted items are kept; you can retry the import.")
            alert.addButton(withTitle: L("好", "OK"))
            alert.runModal()
        }
        finish()
    }

    static func describe(
        _ r: PasteImportReport,
        preview: Bool,
        retentionDays: Int,
        source: ClipboardImportSource = .paste
    ) -> String {
        var lines = [
            L("共 \(r.total) 条", "Total: \(r.total)"),
            preview ? L("可导入：\(r.imported) 条", "Ready to import: \(r.imported)")
                    : L("已导入：\(r.imported) 条", "Imported: \(r.imported)"),
            L("已存在：\(r.alreadyPresent) 条", "Already present: \(r.alreadyPresent)")
        ]
        if r.updatedExisting > 0 {
            lines.append(preview
                ? L("将更新收藏或标题的已有条目：\(r.updatedExisting) 条", "Existing items to update with favorites or titles: \(r.updatedExisting)")
                : L("已更新收藏或标题的已有条目：\(r.updatedExisting) 条", "Existing items updated with favorites or titles: \(r.updatedExisting)"))
        }
        lines.append(L("跳过机密或临时内容：\(r.skippedSecret) 条", "Skipped secret or transient items: \(r.skippedSecret)"))
        lines.append(L("跳过忽略的应用：\(r.skippedIgnoredApp) 条", "Skipped ignored apps: \(r.skippedIgnoredApp)"))
        if source == .paste {
            lines.append(L("新增固定板：\(r.pinboardsCreated) 个；加入收藏：\(r.pinned) 条",
                           "New pinboards: \(r.pinboardsCreated); added to favorites: \(r.pinned)"))
        } else if r.pinned > 0 {
            lines.append(L("加入收藏：\(r.pinned) 条", "Added to favorites: \(r.pinned)"))
        }
        let kinds = ClipboardContentKind.allCases.compactMap { kind -> String? in
            guard let count = r.kinds[kind.rawValue], count > 0 else { return nil }
            return "\(kind.title) \(count)"
        }
        if !kinds.isEmpty {
            lines.append(L("类型：", "Types: ") + kinds.joined(separator: L("、", ", ")))
        }
        if r.missingFiles > 0 || r.recoveredImages > 0 {
            lines.append(L("原文件缺失：\(r.missingFiles) 条；恢复为图片：\(r.recoveredImages) 条",
                           "Missing original files: \(r.missingFiles); recovered as images: \(r.recoveredImages)"))
        }
        if r.unreadable > 0 {
            lines.append(L("无法读取：\(r.unreadable) 条", "Unreadable: \(r.unreadable)"))
        }
        if r.beyondRetention > 0 {
            lines.append(L(
                "注意：\(r.beyondRetention) 条未收藏记录早于当前 \(retentionDays) 天保留期限，下次自动清理时会删除。如需保留，请先将保留时长改为「永久保留」。",
                "Note: \(r.beyondRetention) non-favorite items are older than the current \(retentionDays)-day retention period and will be removed by the next automatic cleanup. Set retention to Forever first to keep them."))
        }
        return lines.joined(separator: "\n")
    }

    private func progressHandler() -> @Sendable (Int, Int) -> Void {
        let throttle = PasteProgressThrottle()
        return { [weak self] done, total in
            guard throttle.shouldReport(done: done, total: total) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.progressPanel != nil, let indicator = self.progressIndicator else { return }
                    if total > 0 {
                        indicator.isIndeterminate = false
                        indicator.minValue = 0
                        indicator.maxValue = Double(total)
                        indicator.doubleValue = Double(done)
                        self.progressLabel?.stringValue = L("已处理 \(done) / \(total) 条", "Processed \(done) of \(total)")
                    }
                }
            }
        }
    }

    private func showProgress(_ message: String, token: PasteImportCancellation?) {
        hideProgress()
        cancellation = token
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 116),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = L("从 \(currentSource.displayName) 导入", "Import from \(currentSource.displayName)")
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        let glass = GlassSurfaceView(role: .popoverCard, cornerRadius: LiquidGlassTokens.Radius.card)
        glass.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = glass

        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail

        let indicator = NSProgressIndicator()
        indicator.style = .bar
        indicator.isIndeterminate = true
        indicator.startAnimation(nil)
        indicator.translatesAutoresizingMaskIntoConstraints = false

        let button = NSButton(title: L("取消", "Cancel"), target: self, action: #selector(cancelClicked))
        button.bezelStyle = .rounded
        button.isEnabled = token != nil

        let stack = NSStackView(views: [label, indicator, button])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentContainer.addSubview(stack)
        let inset = LiquidGlassTokens.Spacing.inset
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: glass.contentContainer.topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: glass.contentContainer.bottomAnchor, constant: -inset),
            stack.leadingAnchor.constraint(equalTo: glass.contentContainer.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: glass.contentContainer.trailingAnchor, constant: -inset),
            label.widthAnchor.constraint(equalTo: stack.widthAnchor),
            indicator.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        progressPanel = panel
        progressLabel = label
        progressIndicator = indicator
        cancelButton = button
        if let parentWindow, parentWindow.isVisible, parentWindow.attachedSheet == nil {
            parentWindow.beginSheet(panel)
        } else {
            panel.center()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func hideProgress() {
        guard let panel = progressPanel else { return }
        progressIndicator?.stopAnimation(nil)
        if let parent = panel.sheetParent {
            parent.endSheet(panel)
        }
        panel.orderOut(nil)
        progressPanel = nil
        progressLabel = nil
        progressIndicator = nil
        cancelButton = nil
    }

    @objc private func cancelClicked() {
        cancellation?.cancel()
        cancelButton?.isEnabled = false
        progressLabel?.stringValue = L("正在取消…", "Cancelling…")
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancelClicked()
        return false
    }
}

private final class PasteProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast

    func shouldReport(done: Int, total: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        if done == 0 || done == total || now.timeIntervalSince(last) >= 0.08 {
            last = now
            return true
        }
        return false
    }
}
