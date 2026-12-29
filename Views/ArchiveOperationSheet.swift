import AppKit

@MainActor
final class ArchiveOperationSheet: NSObject {
    let panel: NSPanel
    private let nameField = NSTextField(string: "")
    private let suffix = NSTextField(labelWithString: "")
    private let directoryField = NSTextField(string: "")
    private let locationButton = NSButton()
    private let passwordField = NSSecureTextField(string: "")
    private let passwordBookButton = NSButton()
    private let passwordHint = NSTextField(labelWithString: "")
    private let optionsView: ArchiveOptionsView
    private let progressBar = CrystalProgressBarView()
    private let auraView = SemanticAuraView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let cancelButton = NSButton()
    private let actionButton = NSButton()

    private let action: ArchiveAction
    private let items: [FileItem]
    private let suggestedDirectory: URL
    private let selectedEntryPaths: Set<String>?
    private var lastSuggestedName = ""
    private var job: Progress?
    private var completed = false
    private var didSucceed: ((ArchiveRequest, [URL]) -> Void)?
    private var didClose: (() -> Void)?

    init(
        action: ArchiveAction,
        items: [FileItem],
        directory: URL,
        initialPassword: String? = nil,
        selectedEntryPaths: Set<String>? = nil
    ) {
        self.action = action
        self.items = items
        self.suggestedDirectory = directory
        self.selectedEntryPaths = selectedEntryPaths
        optionsView = ArchiveOptionsView(action: action, settings: ArchiveSettings.load(action))
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: action == .compress ? 560 : 425),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        super.init()
        setup()
        if let initialPassword, !initialPassword.isEmpty {
            passwordField.stringValue = initialPassword
        }
        setDirectoryField(directory)
        applyOptionState()
        optionsView.onChange = { [weak self] _ in self?.applyOptionState() }
    }

    func begin(
        in window: NSWindow, immediately: Bool,
        didSucceed: @escaping (ArchiveRequest, [URL]) -> Void, didClose: @escaping () -> Void
    ) {
        self.didSucceed = didSucceed
        self.didClose = didClose
        window.beginSheet(panel)
        if immediately { DispatchQueue.main.async { [weak self] in self?.start() } }
    }

    private func setup() {
        let content = NSView()
        installSheetMaterial(around: content)
        panel.title = action == .compress ? L("创建压缩包", "Create Archive") : L("解压归档", "Extract Archive")
        panel.initialFirstResponder = action == .compress ? nameField : directoryField

        let heading = NSTextField(labelWithString: panel.title)
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        let summary = NSTextField(labelWithString: items.count == 1 ? items[0].name : L("\(items.count) 个项目", "\(items.count) items"))
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingMiddle
        let header = NSStackView(views: [heading, summary])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 3

        let destinationTitle = action == .compress ? L("保存位置", "Save To") : L("解压位置", "Extract To")
        directoryField.setAccessibilityLabel(destinationTitle)
        directoryField.placeholderString = L("输入或粘贴文件夹路径", "Type or paste a folder path")
        directoryField.cell?.usesSingleLineMode = true
        directoryField.lineBreakMode = .byTruncatingMiddle
        directoryField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        locationButton.title = L("浏览…", "Browse…")
        locationButton.bezelStyle = .rounded
        locationButton.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        locationButton.imagePosition = .imageLeading
        locationButton.setContentHuggingPriority(.required, for: .horizontal)
        locationButton.target = self
        locationButton.action = #selector(chooseLocation)
        let locationRow = NSStackView(views: [directoryField, locationButton])
        locationRow.alignment = .centerY
        locationRow.spacing = 8

        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 11
        if action == .compress {
            let nameTitle = L("压缩包名称", "Archive Name")
            nameField.setAccessibilityLabel(nameTitle)
            suffix.textColor = .secondaryLabelColor
            suffix.setContentHuggingPriority(.required, for: .horizontal)
            let nameRow = NSStackView(views: [nameField, suffix])
            nameRow.alignment = .centerY
            addFormRow(nameTitle, control: nameRow, to: form)
        }
        addFormRow(destinationTitle, control: locationRow, to: form)

        let passwordTitle = action == .compress
            ? L("加密密码（可选）", "Encryption Password (Optional)")
            : L("解压密码（可选）", "Password (Optional)")
        passwordField.setAccessibilityLabel(passwordTitle)
        passwordField.placeholderString = action == .compress
            ? L("留空则不加密（仅 ZIP 支持 AES-256 加密）", "Leave blank for no encryption (ZIP AES-256 only)")
            : L("留空将自动尝试钥匙串密码本", "Leave blank to auto-try Keychain password book")
        passwordField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        passwordBookButton.title = L("密码本…", "Book…")
        passwordBookButton.bezelStyle = .rounded
        passwordBookButton.image = NSImage(systemSymbolName: "key", accessibilityDescription: nil)
        passwordBookButton.imagePosition = .imageLeading
        passwordBookButton.setContentHuggingPriority(.required, for: .horizontal)
        passwordBookButton.target = self
        passwordBookButton.action = #selector(chooseFromPasswordBook(_:))
        let passwordRow = NSStackView(views: [passwordField, passwordBookButton])
        passwordRow.alignment = .centerY
        passwordRow.spacing = 8

        passwordHint.font = .systemFont(ofSize: 10)
        passwordHint.textColor = .secondaryLabelColor
        let passwordGroup = NSStackView(views: [passwordRow, passwordHint])
        passwordGroup.orientation = .vertical
        passwordGroup.alignment = .leading
        passwordGroup.spacing = 3
        passwordRow.widthAnchor.constraint(equalTo: passwordGroup.widthAnchor).isActive = true
        addFormRow(passwordTitle, control: passwordGroup, to: form)

        let divider = SoftSeparatorView(axis: .horizontal)

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.heightAnchor.constraint(equalToConstant: 6).isActive = true
        progressBar.isHidden = true
        progressBar.setAccessibilityLabel(L("归档操作进度", "Archive Progress"))
        status.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 2
        status.lineBreakMode = .byTruncatingTail
        let activity = NSStackView(views: [progressBar, status])
        activity.orientation = .vertical
        activity.alignment = .leading
        activity.spacing = 3

        cancelButton.title = L("取消", "Cancel")
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        actionButton.title = action.title
        actionButton.bezelStyle = .rounded
        actionButton.keyEquivalent = "\r"
        actionButton.target = self
        actionButton.action = #selector(start)
        let buttons = NSStackView(views: [cancelButton, actionButton])
        buttons.spacing = 8
        buttons.alignment = .centerY

        auraView.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(auraView)
        for subview in [header, form, divider, optionsView, activity, buttons] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            auraView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            auraView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            auraView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            auraView.heightAnchor.constraint(equalToConstant: 56),

            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),

            form.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 15),
            form.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            form.trailingAnchor.constraint(equalTo: header.trailingAnchor),

            divider.topAnchor.constraint(equalTo: form.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: form.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: form.trailingAnchor),

            optionsView.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 12),
            optionsView.leadingAnchor.constraint(equalTo: form.leadingAnchor),
            optionsView.trailingAnchor.constraint(equalTo: form.trailingAnchor),

            activity.topAnchor.constraint(equalTo: optionsView.bottomAnchor, constant: 9),
            activity.leadingAnchor.constraint(equalTo: form.leadingAnchor),
            activity.trailingAnchor.constraint(equalTo: form.trailingAnchor),
            activity.bottomAnchor.constraint(lessThanOrEqualTo: buttons.topAnchor, constant: -4),
            progressBar.widthAnchor.constraint(equalTo: activity.widthAnchor),
            status.widthAnchor.constraint(equalTo: activity.widthAnchor),

            buttons.trailingAnchor.constraint(equalTo: form.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16)
        ])
    }

    private func installSheetMaterial(around content: NSView) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let radius: CGFloat = 22
        let glass = GlassSurfaceView.makeNativeEffect(
            cornerRadius: radius, content: content, usesClearStyle: true
        )

        // The glass samples inside its own sheet window. The visual effect
        // underneath it brings in the window behind the sheet.
        let visual = GlassSurfaceView.makeFallbackVisualEffect(
            material: glass == nil ? .sheet : .popover,
            blendingMode: .behindWindow,
            cornerRadius: radius,
            continuousCurve: false
        )
        panel.contentView = visual

        let foreground = glass ?? content
        foreground.translatesAutoresizingMaskIntoConstraints = false
        visual.addSubview(foreground)
        NSLayoutConstraint.activate([
            foreground.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
            foreground.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
            foreground.topAnchor.constraint(equalTo: visual.topAnchor),
            foreground.bottomAnchor.constraint(equalTo: visual.bottomAnchor)
        ])
    }

    private func addFormRow(_ title: String, control: NSView, to form: NSStackView) {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        let row = NSStackView(views: [label, control])
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 5
        form.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true
        control.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
    }

    private func applyOptionState() {
        if action == .extract {
            passwordField.isEnabled = true
            passwordBookButton.isEnabled = true
            if let selectedEntryPaths, !selectedEntryPaths.isEmpty {
                passwordHint.stringValue = L(
                    "将仅解压选中的 \(selectedEntryPaths.count) 个归档条目",
                    "Will extract only the \(selectedEntryPaths.count) selected archive entries"
                )
            } else {
                passwordHint.stringValue = ArchivePasswords.autoTryPasswordBook
                    ? L("已开启自动尝试密码本，留空时会自动匹配钥匙串中的常用密码", "Auto-try password book is enabled for encrypted archives")
                    : L("仅使用上方输入的密码（未开启自动尝试密码本）", "Uses only the password entered above")
            }
            return
        }

        let flags = optionsView.settings.flags
        let format = optionsView.settings.format
        let separate = items.count > 1 && flags.includes(.separateItems)
        let singleName = items.count == 1
        let suggestedName = singleName ? ArchiveRequest.baseName(for: items[0].url, isDirectory: items[0].isDirectory, flags: flags)
                                       : L("归档", "Archive")
        if nameField.stringValue == lastSuggestedName { nameField.stringValue = suggestedName }
        lastSuggestedName = suggestedName
        suffix.stringValue = "." + format.rawValue
        nameField.isEnabled = !separate

        let supportsEncryption = (format == .zip)
        passwordField.isEnabled = supportsEncryption
        passwordBookButton.isEnabled = supportsEncryption
        if !supportsEncryption {
            passwordField.stringValue = ""
            passwordHint.stringValue = L(
                "当前格式（\(format.title)）暂不支持加密，切换为 ZIP 可启用 AES-256 加密",
                "\(format.title) does not support encryption here. Switch to ZIP for AES-256."
            )
        } else {
            passwordHint.stringValue = L(
                "ZIP 使用 AES-256 加密，保留 .gitignore 与排除规则过滤",
                "ZIP uses AES-256 encryption while preserving .gitignore and filter rules"
            )
        }

        optionsView.setEnabled(items.count > 1, for: .separateItems)
        optionsView.setEnabled((singleName || separate) && items.contains(where: \.isDirectory), for: .omitRootFolder)
        optionsView.setEnabled((singleName || separate) && items.contains { !$0.isDirectory }, for: .omitOriginalExtension)
    }

    @objc private func chooseFromPasswordBook(_ sender: NSButton) {
        let kind: ArchivePasswords.Kind = action == .compress ? .encryption : .decryption
        let saved = (try? ArchivePasswords.readBook(kind)) ?? []
        let menu = NSMenu()
        if saved.isEmpty {
            let empty = NSMenuItem(title: L("密码本为空", "Password Book Is Empty"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for (index, pw) in saved.enumerated() {
                let masked = String(repeating: "•", count: max(6, min(pw.count, 12)))
                let item = NSMenuItem(title: "#\(index + 1)  \(masked)", action: #selector(pickSavedPassword(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = pw
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        let manage = NSMenuItem(title: L("管理归档密码本…", "Manage Password Book…"), action: #selector(openPasswordBookWindow), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func pickSavedPassword(_ sender: NSMenuItem) {
        guard let pw = sender.representedObject as? String else { return }
        passwordField.stringValue = pw
    }

    @objc private func openPasswordBookWindow() {
        let targetTab: ArchivePasswordBookWindowController.Tab = action == .compress ? .encryption : .decryption
        Task { @MainActor in
            ArchivePasswordBookWindowController.shared.showWindow(tab: targetTab)
        }
    }

    @objc private func chooseLocation() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.directoryURL = destinationFromField() ?? suggestedDirectory
        panel.makeFirstResponder(nil)
        picker.prompt = L("选取", "Choose")
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .OK, let url = picker.url else { return }
            self.setDirectoryField(url)
        }
    }

    private func setDirectoryField(_ url: URL) {
        directoryField.stringValue = (url.path as NSString).abbreviatingWithTildeInPath
        directoryField.toolTip = url.path
    }

    private func destinationFromField() -> URL? {
        let input = directoryField.currentEditor()?.string ?? directoryField.stringValue
        let path = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, !path.contains("\0") else { return nil }

        let destination: URL
        if path.hasPrefix("file://") {
            guard let url = URL(string: path), url.isFileURL,
                  url.host == nil || url.host == "" || url.host == "localhost" else { return nil }
            destination = url
        } else {
            let expanded = (path as NSString).expandingTildeInPath
            if expanded.hasPrefix("/") {
                destination = URL(fileURLWithPath: expanded, isDirectory: true)
            } else {
                destination = suggestedDirectory.appendingPathComponent(expanded, isDirectory: true)
            }
        }

        let normalized = destination.standardizedFileURL
        var existingDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: normalized.path, isDirectory: &existingDirectory),
              existingDirectory.boolValue else { return nil }
        return normalized
    }

    @objc private func start() {
        guard job == nil else { return }
        if completed {
            finish()
            return
        }
        guard let directory = destinationFromField() else {
            showStatusError(L("请选择或输入一个现有文件夹。", "Choose or enter an existing folder."))
            directoryField.selectText(nil)
            return
        }
        let settings = optionsView.settings
        let name = nameField.currentEditor()?.string ?? nameField.stringValue
        let rawPassword = passwordField.currentEditor()?.string ?? passwordField.stringValue
        let effectivePassword = rawPassword.isEmpty ? nil : rawPassword
        let request = ArchiveRequest(
            action: action,
            sources: items.map(\.url),
            directory: directory,
            settings: settings,
            archiveName: name,
            password: effectivePassword,
            selectedEntryPaths: selectedEntryPaths
        )
        if action == .compress && !request.separatesItems {
            do {
                _ = try ArchiveRequest.validatedName(name, format: settings.format)
            } catch {
                showError(error)
                panel.makeFirstResponder(nameField)
                return
            }
        }
        panel.makeFirstResponder(nil)
        setDirectoryField(directory)
        setRunning(true)
        status.textColor = .secondaryLabelColor
        status.toolTip = nil
        status.stringValue = L("正在准备…", "Preparing…")
        job = FileOperations.runArchive(request) { [weak self] activity in
            guard let self, self.job?.isCancelled == false else { return }
            self.updateProgress(activity)
        } completion: { [weak self] result in
            guard let self else { return }
            self.job = nil
            self.setRunning(false)
            switch result {
            case .success(let archives):
                self.didComplete(request, urls: archives)
            case .failure(let error):
                if (error as? CocoaError)?.code == .userCancelled {
                    self.finish()
                } else {
                    self.showError(error)
                    if LibArchiveEngine.isPasswordError(error) {
                        self.panel.makeFirstResponder(self.passwordField)
                        self.passwordField.selectText(nil)
                    }
                }
            }
        }
    }

    private func updateProgress(_ activity: ArchiveActivity) {
        let title = action == .compress ? L("正在压缩", "Compressing") : L("正在解压", "Extracting")
        let count = activity.total > 1 ? " \(activity.index)/\(activity.total)" : ""
        if let bytes = activity.bytesWritten {
            let size = FileItem.formattedSize(bytes)
            status.stringValue = title + count + L("，已写入 \(size)", ", \(size) written")
        } else {
            status.stringValue = title + count + "…"
        }
    }

    private func didComplete(_ request: ArchiveRequest, urls: [URL]) {
        auraView.setState(.completed)
        progressBar.isHidden = false
        progressBar.isIndeterminate = false
        progressBar.fraction = 1.0
        progressBar.wake()
        if action == .compress || request.settings.flags.includes(.closeOnSuccess) {
            actionButton.isEnabled = false
            cancelButton.isEnabled = false
            didSucceed?(request, urls)
            if FinderMotion.shouldReduceMotion {
                finish()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
                    self?.finish()
                }
            }
            return
        } else {
            completed = true
            directoryField.isEnabled = false
            locationButton.isEnabled = false
            passwordField.isEnabled = false
            passwordBookButton.isEnabled = false
            optionsView.setEnabled(false)
            cancelButton.isHidden = true
            actionButton.title = L("完成", "Done")
            status.stringValue = L("已解压 \(urls.count) 个归档。", "Extracted \(urls.count) archives.")
        }
        didSucceed?(request, urls)
    }

    @objc private func cancel() {
        if let job {
            job.cancel()
            cancelButton.isEnabled = false
            status.stringValue = L("正在取消…", "Canceling…")
        } else {
            finish()
        }
    }

    private func setRunning(_ running: Bool) {
        nameField.isEnabled = !running
        directoryField.isEnabled = !running
        locationButton.isEnabled = !running
        passwordField.isEnabled = !running
        passwordBookButton.isEnabled = !running
        optionsView.setEnabled(!running)
        actionButton.isEnabled = !running
        cancelButton.isEnabled = true
        if running {
            progressBar.isHidden = false
            progressBar.isIndeterminate = true
            auraView.setState(.running)
        } else {
            progressBar.isIndeterminate = false
            progressBar.isHidden = true
            applyOptionState()
        }
    }

    #if DEBUG
    func configureLayoutAudit(running: Bool, failure: String? = nil) {
        setRunning(running)
        if let failure { showStatusError(failure) }
    }
    #endif

    private func showError(_ error: Error) {
        showStatusError(error.localizedDescription)
    }

    private func showStatusError(_ detail: String) {
        auraView.setState(.error)
        status.textColor = .systemRed
        status.toolTip = detail
        status.stringValue = detail
    }

    private func finish() {
        panel.sheetParent?.endSheet(panel)
        panel.orderOut(nil)
        didClose?()
    }
}
