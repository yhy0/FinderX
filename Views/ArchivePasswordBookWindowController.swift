import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class ArchivePasswordBookWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    enum Tab: Int {
        case decryption = 0
        case encryption = 1

        var kind: ArchivePasswords.Kind {
            self == .decryption ? .decryption : .encryption
        }
    }

    private static var activeInstance: ArchivePasswordBookWindowController?
    static var shared: ArchivePasswordBookWindowController {
        if let existing = activeInstance { return existing }
        let created = ArchivePasswordBookWindowController()
        activeInstance = created
        return created
    }

    private var currentTab: Tab = .decryption
    private var entries: [String] = []
    private var showPlaintext = false

    private let tabControl = NSSegmentedControl(labels: ["", ""], trackingMode: .selectOne, target: nil, action: nil)
    private let tableView = NSTableView()
    private let scrollView = GlassScrollView()
    private let addButton = NSButton()
    private let removeButton = NSButton()
    private let showPlaintextCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let importButton = NSButton()
    private let exportButton = NSButton()
    private let hintLabel = NSTextField(wrappingLabelWithString: "")

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 440, height: 340)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.contentView = GlassSurfaceView()
        super.init(window: window)
        window.delegate = self
        setupUI()
        applyLocalization()
    }

    func windowWillClose(_ notification: Notification) {
        entries.removeAll(keepingCapacity: false)
        DispatchQueue.main.async {
            if Self.activeInstance === self {
                Self.activeInstance = nil
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showWindow(tab: Tab = .decryption) {
        currentTab = tab
        tabControl.selectedSegment = tab.rawValue
        tableView.rowHeight = AppSettings.shared.listRowHeight
        applyLocalization()
        reloadEntries()
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupUI() {
        guard let content = window?.contentView else { return }

        tabControl.segmentStyle = .rounded
        tabControl.target = self
        tabControl.action = #selector(tabChanged)

        hintLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        hintLabel.textColor = .secondaryLabelColor

        let indexCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("index"))
        indexCol.width = 44
        indexCol.minWidth = 36
        indexCol.maxWidth = 60
        let passCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("password"))
        passCol.resizingMask = [.autoresizingMask, .userResizingMask]
        tableView.addTableColumn(indexCol)
        tableView.addTableColumn(passCol)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = AppSettings.shared.listRowHeight
        tableView.backgroundColor = .clear
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.allowsMultipleSelection = true

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        addButton.bezelStyle = .rounded
        addButton.target = self
        addButton.action = #selector(addPasswordClicked)

        removeButton.bezelStyle = .rounded
        removeButton.target = self
        removeButton.action = #selector(removeSelectedClicked)

        showPlaintextCheck.target = self
        showPlaintextCheck.action = #selector(togglePlaintext)

        importButton.bezelStyle = .rounded
        importButton.target = self
        importButton.action = #selector(importClicked)

        exportButton.bezelStyle = .rounded
        exportButton.target = self
        exportButton.action = #selector(exportClicked)

        let displayRow = NSStackView(views: [NSView(), showPlaintextCheck])
        displayRow.alignment = .centerY
        displayRow.spacing = 8
        let bottomBar = NSStackView(views: [addButton, removeButton, NSView(), importButton, exportButton])
        bottomBar.orientation = .horizontal
        bottomBar.alignment = .centerY
        bottomBar.spacing = 8

        let stack = NSStackView(views: [tabControl, hintLabel, displayRow, scrollView, bottomBar])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(4, after: displayRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            displayRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            hintLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bottomBar.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func applyLocalization() {
        window?.title = L("归档密码本", "Archive Password Book")
        tabControl.setLabel(L("解压密码本", "Decryption Passwords"), forSegment: 0)
        tabControl.setLabel(L("压缩密码本", "Encryption Passwords"), forSegment: 1)
        hintLabel.stringValue = currentTab == .decryption
            ? L("密码仅保存在 macOS 登录钥匙串中。解压或预览加密归档时可按顺序自动尝试。",
                "Passwords are stored only in your macOS login Keychain and tried automatically when opening encrypted archives.")
            : L("密码仅保存在 macOS 登录钥匙串中。创建加密 ZIP 时可直接从密码本选择。",
                "Passwords are stored only in your macOS login Keychain for quick selection when creating encrypted ZIP archives.")
        tableView.tableColumns.first?.title = "#"
        tableView.tableColumns.last?.title = L("密码", "Password")
        addButton.title = L("添加…", "Add…")
        removeButton.title = L("删除选中", "Remove")
        showPlaintextCheck.title = L("显示明文", "Show Plaintext")
        importButton.title = L("导入…", "Import…")
        exportButton.title = L("导出…", "Export…")
    }

    #if DEBUG
    func configureLayoutAudit(tab: Tab) {
        currentTab = tab
        tabControl.selectedSegment = tab.rawValue
        entries = ["synthetic-long-password-placeholder"]
        applyLocalization()
        tableView.reloadData()
        updateButtons()
    }
    #endif

    private func reloadEntries() {
        do {
            entries = try ArchivePasswords.readBook(currentTab.kind)
        } catch {
            entries = []
            showError(error)
        }
        tableView.reloadData()
        updateButtons()
    }

    private func persistEntries() {
        do {
            try ArchivePasswords.saveBook(entries, for: currentTab.kind)
            entries = try ArchivePasswords.readBook(currentTab.kind)
            tableView.reloadData()
            updateButtons()
        } catch {
            showError(error)
        }
    }

    private func updateButtons() {
        removeButton.isEnabled = !tableView.selectedRowIndexes.isEmpty
        exportButton.isEnabled = !entries.isEmpty
    }

    private func showError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("密码本操作失败", "Password Book Error")
        alert.informativeText = error.localizedDescription
        if let window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

    // MARK: - Actions

    @objc private func tabChanged() {
        currentTab = Tab(rawValue: tabControl.selectedSegment) ?? .decryption
        applyLocalization()
        reloadEntries()
    }

    @objc private func togglePlaintext() {
        showPlaintext = (showPlaintextCheck.state == .on)
        tableView.reloadData()
    }

    @objc private func addPasswordClicked() {
        let alert = NSAlert()
        alert.messageText = L("添加密码", "Add Password")
        alert.informativeText = L("支持每行输入一个密码，空行与重复项会自动忽略。", "Enter one password per line. Blank and duplicate lines are ignored.")
        alert.addButton(withTitle: L("保存", "Save"))
        alert.addButton(withTitle: L("取消", "Cancel"))

        let scroll = GlassScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 84))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 84))
        textView.isRichText = false
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        scroll.documentView = textView
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = textView

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            let added = ArchivePasswords.parsePasswordList(from: textView.string)
            guard !added.isEmpty else { return }
            self.entries = ArchivePasswords.deduplicatedNonEmpty(self.entries + added)
            self.persistEntries()
        }

        if let window {
            alert.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            handleResponse(alert.runModal())
        }
    }

    @objc private func removeSelectedClicked() {
        let selected = tableView.selectedRowIndexes
        guard !selected.isEmpty else { return }
        for index in selected.reversed() where entries.indices.contains(index) {
            entries.remove(at: index)
        }
        persistEntries()
    }

    @objc private func importClicked() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let imported = ArchivePasswords.parsePasswordList(from: text)
            entries = ArchivePasswords.deduplicatedNonEmpty(entries + imported)
            persistEntries()
        } catch {
            showError(error)
        }
    }

    @objc private func exportClicked() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = currentTab == .decryption ? "decryption-passwords.txt" : "encryption-passwords.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ArchivePasswords.exportPasswordList(entries).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            showError(error)
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        entries.count
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier, entries.indices.contains(row) else { return nil }
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(tf)
            v.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v
        }()

        if id.rawValue == "index" {
            cell.textField?.stringValue = "\(row + 1)"
            cell.textField?.textColor = .secondaryLabelColor
            cell.textField?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        } else {
            let raw = entries[row]
            cell.textField?.stringValue = showPlaintext ? raw : String(repeating: "•", count: max(6, min(raw.count, 16)))
            cell.textField?.textColor = .labelColor
            cell.textField?.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        }
        return cell
    }
}
