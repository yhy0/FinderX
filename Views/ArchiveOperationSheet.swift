import AppKit

final class ArchiveOperationSheet: NSObject {
    private let panel: NSPanel
    private let nameField = NSTextField(string: "")
    private let suffix = NSTextField(labelWithString: "")
    private let directoryField = NSTextField(string: "")
    private let locationButton = NSButton()
    private let optionsView: ArchiveOptionsView
    private let progressBar = NSProgressIndicator()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let cancelButton = NSButton()
    private let actionButton = NSButton()

    private let action: ArchiveAction
    private let items: [FileItem]
    private let suggestedDirectory: URL
    private var lastSuggestedName = ""
    private var job: Progress?
    private var completed = false
    private var didSucceed: ((ArchiveRequest, [URL]) -> Void)?
    private var didClose: (() -> Void)?

    init(action: ArchiveAction, items: [FileItem], directory: URL) {
        self.action = action
        self.items = items
        suggestedDirectory = directory
        optionsView = ArchiveOptionsView(action: action, settings: ArchiveSettings.load(action))
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: action == .compress ? 490 : 355),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        super.init()
        setup()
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

        let divider = NSBox()
        divider.boxType = .separator

        progressBar.style = .bar
        progressBar.isIndeterminate = true
        progressBar.isDisplayedWhenStopped = false
        progressBar.controlSize = .small
        progressBar.setAccessibilityLabel(L("归档操作进度", "Archive Progress"))
        status.font = .systemFont(ofSize: 11)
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

        for subview in [header, form, divider, optionsView, activity, buttons] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(subview)
        }
        NSLayoutConstraint.activate([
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
        let visual = NSVisualEffectView()
        visual.material = glass == nil ? .sheet : .popover
        visual.blendingMode = .behindWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = radius
        visual.layer?.masksToBounds = true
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
        guard action == .compress else { return }
        let flags = optionsView.settings.flags
        let separate = items.count > 1 && flags.includes(.separateItems)
        let singleName = items.count == 1
        let suggestedName = singleName ? ArchiveRequest.baseName(for: items[0].url, isDirectory: items[0].isDirectory, flags: flags)
                                       : L("归档", "Archive")
        if nameField.stringValue == lastSuggestedName { nameField.stringValue = suggestedName }
        lastSuggestedName = suggestedName
        suffix.stringValue = "." + optionsView.settings.format.rawValue
        nameField.isEnabled = !separate
        optionsView.setEnabled(items.count > 1, for: .separateItems)
        optionsView.setEnabled((singleName || separate) && items.contains(where: \.isDirectory), for: .omitRootFolder)
        optionsView.setEnabled((singleName || separate) && items.contains { !$0.isDirectory }, for: .omitOriginalExtension)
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
        let request = ArchiveRequest(action: action, sources: items.map(\.url), directory: directory,
                                     settings: settings, archiveName: name)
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
                if (error as? CocoaError)?.code == .userCancelled { self.finish() }
                else { self.showError(error) }
            }
        }
    }

    private func updateProgress(_ activity: ArchiveActivity) {
        let title = action == .compress ? L("正在压缩", "Compressing") : L("正在解压", "Extracting")
        let count = activity.total > 1 ? " \(activity.index)/\(activity.total)" : ""
        if let bytes = activity.bytesWritten {
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            status.stringValue = title + count + L("，已写入 \(size)", ", \(size) written")
        } else {
            status.stringValue = title + count + "…"
        }
    }

    private func didComplete(_ request: ArchiveRequest, urls: [URL]) {
        if action == .compress || request.settings.flags.includes(.closeOnSuccess) {
            finish()
        } else {
            completed = true
            directoryField.isEnabled = false
            locationButton.isEnabled = false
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
        optionsView.setEnabled(!running)
        actionButton.isEnabled = !running
        cancelButton.isEnabled = true
        if running { progressBar.startAnimation(nil) }
        else {
            progressBar.stopAnimation(nil)
            applyOptionState()
        }
    }

    private func showError(_ error: Error) {
        showStatusError(error.localizedDescription)
    }

    private func showStatusError(_ detail: String) {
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
