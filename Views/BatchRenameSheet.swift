import AppKit

@MainActor
final class BatchRenameSheet: NSWindowController, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let items: [BatchRenameItem]
    private var plan: BatchRenamePlan?
    private var validationTask: DispatchWorkItem?
    private let validationQueue = DispatchQueue(label: "com.FinderX.rename-preview", qos: .userInitiated)
    private let mode = NSPopUpButton()
    private let text = NSTextField()
    private let replacement = NSTextField()
    private let start = NSTextField(string: "1")
    private let digits = NSTextField(string: "2")
    private let summary = NSTextField(wrappingLabelWithString: "")
    private let table = NSTableView()
    private let cancelButton = NSButton()
    private let applyButton = NSButton()
    private var formTitle: NSTextField?
    private var replacementRow: NSStackView?
    private var numberRow: NSStackView?
    private var revision = 0
    private var applying = false

    init(items: [FileItem]) {
        var seen = Set<URL>()
        self.items = items.filter { seen.insert($0.url.standardizedFileURL).inserted }
            .map { BatchRenameItem(url: $0.url, isDirectory: $0.isDirectory) }
        super.init(window: NSPanel(contentRect: NSRect(x: 0, y: 0, width: 650, height: 390),
                                   styleMask: [.titled], backing: .buffered, defer: false))
        window?.title = L("批量重命名", "Batch Rename")
        window?.isReleasedWhenClosed = false
        setup()
        modeChanged()
    }

    required init?(coder: NSCoder) { nil }

    func present(for owner: NSWindow, completion: @escaping ([URL]) -> Void) {
        guard let window, owner.attachedSheet == nil else {
            completion([])
            return
        }
        owner.beginSheet(window) { response in
            self.validationTask?.cancel()
            if response != .OK { completion([]) }
        }
        onApply = completion
    }

    private var onApply: (([URL]) -> Void)?

    private func setup() {
        guard let window, let content = window.contentView else { return }

        mode.addItems(withTitles: BatchRenameOptions.Mode.allCases.map(\.title))
        mode.target = self
        mode.action = #selector(modeChanged)
        for field in [text, replacement, start, digits] { field.delegate = self }
        let choice = row(L("方式", "Mode"), control: mode)
        let first = row("", control: text)
        formTitle = first.arrangedSubviews.first as? NSTextField
        let next = row(L("替换为", "Replace With"), control: replacement)
        replacementRow = next
        let numbers = row(L("起始编号", "Start At"), control: start)
        let numberSize = row(L("最少位数", "Minimum Digits"), control: digits)
        let numberControls = NSStackView(views: [numbers, numberSize])
        numberControls.spacing = 16
        numberControls.distribution = .fillEqually
        numberRow = numberControls

        let columns = [
            ("before", L("原名称", "Current Name"), CGFloat(245)),
            ("after", L("新名称", "New Name"), CGFloat(245)),
            ("issue", L("状态", "Status"), CGFloat(150))
        ]
        for (id, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = 95
            table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        table.delegate = self
        table.dataSource = self
        let scroll = GlassScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = table

        summary.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        summary.textColor = .secondaryLabelColor
        summary.maximumNumberOfLines = 3
        cancelButton.title = L("取消", "Cancel")
        cancelButton.bezelStyle = .rounded
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        cancelButton.keyEquivalent = "\u{1b}"
        applyButton.title = L("重命名", "Rename")
        applyButton.bezelStyle = .rounded
        applyButton.target = self
        applyButton.action = #selector(apply)
        applyButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancelButton, applyButton])
        buttons.spacing = 8
        let footer = NSStackView(views: [summary, buttons])
        footer.spacing = 12
        buttons.setContentHuggingPriority(.required, for: .horizontal)

        let controls = NSStackView(views: [choice, first, next, numberControls, scroll, footer])
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 10
        controls.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(controls)
        for view in [first, next, numberControls, scroll, footer] {
            view.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true
        }
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        NSLayoutConstraint.activate([
            controls.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 17),
            controls.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -17),
            controls.topAnchor.constraint(equalTo: content.topAnchor, constant: 15),
            controls.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -15)
        ])
        window.initialFirstResponder = text
    }

    private func row(_ title: String, control: NSControl) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 105).isActive = true
        control.setAccessibilityLabel(title)
        let row = NSStackView(views: [label, control])
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    @objc private func modeChanged() {
        guard let selection = BatchRenameOptions.Mode(rawValue: mode.indexOfSelectedItem) else { return }
        replacementRow?.isHidden = selection != .replace
        numberRow?.isHidden = selection != .number
        let label: String
        switch selection {
        case .replace: label = L("查找文字", "Find Text")
        case .prefix: label = L("前缀", "Prefix")
        case .suffix: label = L("后缀", "Suffix")
        case .number: label = L("编号前缀", "Number Prefix")
        }
        formTitle?.stringValue = label
        text.setAccessibilityLabel(label)
        text.placeholderString = selection == .number ? L("留空则保留原名称", "Leave blank to keep the original name") : nil
        refreshPreview()
    }

    func controlTextDidChange(_ notification: Notification) { refreshPreview() }

    private func refreshPreview() {
        guard !applying, let selection = BatchRenameOptions.Mode(rawValue: mode.indexOfSelectedItem) else { return }
        validationTask?.cancel()
        revision += 1
        let revision = revision
        applyButton.isEnabled = false
        var options = BatchRenameOptions(mode: selection, text: text.stringValue, replacement: replacement.stringValue)
        if selection == .number {
            guard let first = Int(start.stringValue), (0...999_999_999).contains(first),
                  let width = Int(digits.stringValue), (1...12).contains(width) else {
                plan = nil
                table.reloadData()
                summary.stringValue = L("请输入有效的起始编号和位数（1–12）。", "Enter a valid start number and digit count (1–12).")
                return
            }
            options.start = first
            options.digits = width
        }
        summary.stringValue = L("正在检查目标名称…", "Checking destination names…")
        let items = self.items
        let requestedOptions = options
        let work = DispatchWorkItem { [weak self] in
            let preview = BatchRenamePlan(items: items, options: requestedOptions)
            DispatchQueue.main.async {
                guard let self, self.revision == revision, !self.applying else { return }
                self.plan = preview
                self.table.reloadData()
                self.applyButton.isEnabled = preview.canApply
                let changed = preview.rows.filter(\.changed).count
                let conflicts = preview.rows.filter { $0.issue != nil }.count
                self.summary.stringValue = conflicts > 0
                    ? L("\(conflicts) 项需要处理。请查看状态列。", "\(conflicts) items need attention. Review the Status column.")
                    : L("将重命名 \(changed)/\(items.count) 项。", "Rename \(changed) of \(items.count) items.")
            }
        }
        validationTask = work
        validationQueue.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier, items.indices.contains(row) else { return nil }
        let preview = plan?.rows[row]
        let value: String
        switch id.rawValue {
        case "before": value = items[row].url.lastPathComponent
        case "after": value = preview?.name ?? ""
        default: value = preview?.issue ?? ""
        }
        let label = (tableView.makeView(withIdentifier: id, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
        label.identifier = id
        label.stringValue = value
        label.lineBreakMode = .byTruncatingMiddle
        label.textColor = id.rawValue == "issue" ? .systemRed : .labelColor
        label.toolTip = id.rawValue == "before" ? items[row].url.path : value
        return label
    }

    @objc private func cancel() {
        guard !applying, let window else { return }
        window.sheetParent?.endSheet(window, returnCode: .cancel)
    }

    @objc private func apply() {
        guard !applying, let plan, plan.canApply, let window else { return }
        applying = true
        for control in [mode, text, replacement, start, digits, cancelButton, applyButton] { control.isEnabled = false }
        summary.stringValue = L("正在重命名…", "Renaming…")
        FileOperations.performMutation({ try plan.apply() }, completion: { result in
            switch result {
            case .success(let changes):
                FileUndoHistory.shared.record(.rename, changes: changes)
                window.sheetParent?.endSheet(window, returnCode: .OK)
                self.onApply?(changes.map(\.current))
            case .failure(let error):
                self.applying = false
                for control in [self.mode, self.text, self.replacement, self.start, self.digits, self.cancelButton] {
                    control.isEnabled = true
                }
                self.refreshPreview()
                let alert = NSAlert(error: error)
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
        })
    }
}
