import AppKit
import Foundation

/// Beyond Compare-style side-by-side file diff window (supports line-level text diff & binary checksum comparison).
@MainActor
final class FileDiffWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static var openControllers: [FileDiffWindowController] = []

    static func present(leftURL: URL, rightURL: URL, onCopied: (() -> Void)? = nil) {
        let controller = FileDiffWindowController(leftURL: leftURL, rightURL: rightURL, onCopied: onCopied)
        openControllers.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private let leftURL: URL
    private let rightURL: URL
    private let onCopied: (() -> Void)?

    private let backdrop = GlassSurfaceView()
    private let leftPathLabel = NSTextField(labelWithString: "")
    private let rightPathLabel = NSTextField(labelWithString: "")
    private let statsLabel = NSTextField(labelWithString: "")
    private let onlyDiffsCheckbox = NSButton(checkboxWithTitle: L("仅显示差异行", "Diffs Only"), target: nil, action: nil)
    private let prevDiffButton = SpacePillButton(title: L("上一处", "Prev"), symbol: "chevron.up", tone: .subtle)
    private let nextDiffButton = SpacePillButton(title: L("下一处", "Next"), symbol: "chevron.down", tone: .subtle)
    private let copyLeftToRightButton = SpacePillButton(title: L("左 → 右覆盖", "Copy L → R"), symbol: "arrow.right", tone: .subtle)
    private let copyRightToLeftButton = SpacePillButton(title: L("右 → 左覆盖", "Copy R → L"), symbol: "arrow.left", tone: .subtle)

    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let binaryCard = SpaceRoundedCardView(cornerRadius: 12, showsBorder: true)
    private let binaryTitleLabel = NSTextField(labelWithString: "")
    private let binaryDetailLabel = NSTextField(wrappingLabelWithString: "")
    private let loadingSpinner = NSProgressIndicator()

    private var allRows: [FileDiffRow] = []
    private var visibleRows: [FileDiffRow] = []
    private var diffRowIndices: [Int] = []
    private var currentDiffCursor: Int = -1

    private enum ColID {
        static let leftLine = NSUserInterfaceItemIdentifier("leftLine")
        static let leftText = NSUserInterfaceItemIdentifier("leftText")
        static let rightLine = NSUserInterfaceItemIdentifier("rightLine")
        static let rightText = NSUserInterfaceItemIdentifier("rightText")
    }

    private init(leftURL: URL, rightURL: URL, onCopied: (() -> Void)?) {
        self.leftURL = leftURL.standardizedFileURL
        self.rightURL = rightURL.standardizedFileURL
        self.onCopied = onCopied

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "\(leftURL.lastPathComponent) ⇄ \(rightURL.lastPathComponent)"
        win.minSize = NSSize(width: 760, height: 420)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.center()
        super.init(window: win)
        win.delegate = self
        setupUI()
        runDiff()
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        Self.openControllers.removeAll { $0 === self }
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        contentView.wantsLayer = true

        backdrop.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(backdrop)

        // Header controls bar
        statsLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        statsLabel.textColor = .secondaryLabelColor
        statsLabel.stringValue = L("正在对比…", "Comparing…")

        onlyDiffsCheckbox.font = .systemFont(ofSize: 11.5)
        onlyDiffsCheckbox.target = self
        onlyDiffsCheckbox.action = #selector(filterToggled)

        prevDiffButton.target = self
        prevDiffButton.action = #selector(jumpToPrevDiff)
        nextDiffButton.target = self
        nextDiffButton.action = #selector(jumpToNextDiff)
        copyLeftToRightButton.target = self
        copyLeftToRightButton.action = #selector(copyLeftToRightAction)
        copyRightToLeftButton.target = self
        copyRightToLeftButton.action = #selector(copyRightToLeftAction)

        let topSpacer = NSView()
        topSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let toolbarRow = NSStackView(views: [
            statsLabel,
            onlyDiffsCheckbox,
            prevDiffButton,
            nextDiffButton,
            topSpacer,
            copyLeftToRightButton,
            copyRightToLeftButton
        ])
        toolbarRow.orientation = .horizontal
        toolbarRow.alignment = .centerY
        toolbarRow.spacing = 8
        toolbarRow.translatesAutoresizingMaskIntoConstraints = false

        // Left / Right file path headers
        leftPathLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        leftPathLabel.textColor = .secondaryLabelColor
        leftPathLabel.lineBreakMode = .byTruncatingMiddle
        leftPathLabel.stringValue = L("左：", "L: ") + leftURL.path
        leftPathLabel.toolTip = leftURL.path
        leftPathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        rightPathLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        rightPathLabel.textColor = .secondaryLabelColor
        rightPathLabel.lineBreakMode = .byTruncatingMiddle
        rightPathLabel.stringValue = L("右：", "R: ") + rightURL.path
        rightPathLabel.toolTip = rightURL.path
        rightPathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let pathBar = NSStackView(views: [leftPathLabel, rightPathLabel])
        pathBar.orientation = .horizontal
        pathBar.distribution = .fillEqually
        pathBar.spacing = 12
        pathBar.translatesAutoresizingMaskIntoConstraints = false

        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false

        // Side-by-side table
        let lNumCol = NSTableColumn(identifier: ColID.leftLine)
        lNumCol.width = 44
        lNumCol.minWidth = 38
        lNumCol.maxWidth = 60
        lNumCol.title = "#"

        let lTextCol = NSTableColumn(identifier: ColID.leftText)
        lTextCol.width = 460
        lTextCol.minWidth = 180
        lTextCol.resizingMask = .autoresizingMask
        lTextCol.title = L("左侧文件", "Left File")

        let rNumCol = NSTableColumn(identifier: ColID.rightLine)
        rNumCol.width = 44
        rNumCol.minWidth = 38
        rNumCol.maxWidth = 60
        rNumCol.title = "#"

        let rTextCol = NSTableColumn(identifier: ColID.rightText)
        rTextCol.width = 460
        rTextCol.minWidth = 180
        rTextCol.resizingMask = .autoresizingMask
        rTextCol.title = L("右侧文件", "Right File")

        tableView.addTableColumn(lNumCol)
        tableView.addTableColumn(lTextCol)
        tableView.addTableColumn(rNumCol)
        tableView.addTableColumn(rTextCol)
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.gridStyleMask = [.solidVerticalGridLineMask]
        tableView.rowHeight = 20
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.backgroundColor = .clear
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // Binary / Too-Large fallback card
        binaryCard.translatesAutoresizingMaskIntoConstraints = false
        binaryCard.isHidden = true

        binaryTitleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        binaryTitleLabel.textColor = .labelColor
        binaryTitleLabel.alignment = .center

        binaryDetailLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        binaryDetailLabel.textColor = .secondaryLabelColor
        binaryDetailLabel.alignment = .left
        binaryDetailLabel.isSelectable = true

        let binStack = NSStackView(views: [binaryTitleLabel, binaryDetailLabel])
        binStack.orientation = .vertical
        binStack.alignment = .centerX
        binStack.spacing = 10
        binStack.translatesAutoresizingMaskIntoConstraints = false
        binaryCard.addSubview(binStack)

        loadingSpinner.style = .spinning
        loadingSpinner.controlSize = .regular
        loadingSpinner.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(toolbarRow)
        contentView.addSubview(pathBar)
        contentView.addSubview(sep)
        contentView.addSubview(scrollView)
        contentView.addSubview(binaryCard)
        contentView.addSubview(loadingSpinner)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: contentView.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            toolbarRow.topAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.topAnchor, constant: 8),
            toolbarRow.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            toolbarRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            pathBar.topAnchor.constraint(equalTo: toolbarRow.bottomAnchor, constant: 8),
            pathBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            pathBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            sep.topAnchor.constraint(equalTo: pathBar.bottomAnchor, constant: 8),
            sep.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            sep.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: sep.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            binaryCard.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            binaryCard.centerYAnchor.constraint(equalTo: contentView.centerYAnchor, constant: 20),
            binaryCard.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            binaryCard.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 32),
            binaryCard.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -32),

            binStack.topAnchor.constraint(equalTo: binaryCard.topAnchor, constant: 22),
            binStack.bottomAnchor.constraint(equalTo: binaryCard.bottomAnchor, constant: -22),
            binStack.leadingAnchor.constraint(equalTo: binaryCard.leadingAnchor, constant: 24),
            binStack.trailingAnchor.constraint(equalTo: binaryCard.trailingAnchor, constant: -24),

            loadingSpinner.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            loadingSpinner.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])
    }

    private func runDiff() {
        loadingSpinner.isHidden = false
        loadingSpinner.startAnimation(nil)
        scrollView.isHidden = true
        binaryCard.isHidden = true

        let l = leftURL
        let r = rightURL
        Task {
            let result = await FileDiffEngine.compareFiles(leftURL: l, rightURL: r)
            loadingSpinner.stopAnimation(nil)
            loadingSpinner.isHidden = true

            switch result {
            case .text(let rows, let added, let removed, let modified):
                allRows = rows
                let totalDiff = added + removed + modified
                if totalDiff == 0 {
                    statsLabel.stringValue = L("文件内容完全一致（\(rows.count) 行）", "Identical (\(rows.count) lines)")
                    statsLabel.textColor = .systemGreen
                } else {
                    statsLabel.stringValue = L(
                        "+\(added) 新增 · -\(removed) 删除 · ~\(modified) 修改",
                        "+\(added) added · -\(removed) removed · ~\(modified) modified"
                    )
                    statsLabel.textColor = .labelColor
                }
                scrollView.isHidden = false
                binaryCard.isHidden = true
                onlyDiffsCheckbox.isEnabled = true
                applyRowFilter()

            case .binary(let lSize, let rSize, let lHash, let rHash, let identical):
                allRows = []
                visibleRows = []
                scrollView.isHidden = true
                binaryCard.isHidden = false
                onlyDiffsCheckbox.isEnabled = false
                prevDiffButton.isEnabled = false
                nextDiffButton.isEnabled = false
                statsLabel.stringValue = identical ? L("二进制内容一致", "Binary Identical") : L("二进制内容不同", "Binary Different")
                statsLabel.textColor = identical ? .systemGreen : .systemOrange
                binaryTitleLabel.stringValue = identical
                    ? L("二进制文件完全一致", "Binary Files Are Identical")
                    : L("二进制文件存在差异", "Binary Files Differ")
                let fmt = ByteCountFormatter()
                fmt.countStyle = .file
                binaryDetailLabel.stringValue = """
                \(L("左侧大小：", "Left Size:   "))\(fmt.string(fromByteCount: lSize))
                \(L("左侧 SHA256：", "Left SHA256: "))\(lHash ?? "-")

                \(L("右侧大小：", "Right Size:  "))\(fmt.string(fromByteCount: rSize))
                \(L("右侧 SHA256：", "Right SHA256:"))\(rHash ?? "-")
                """

            case .tooLarge(let lSize, let rSize):
                allRows = []
                visibleRows = []
                scrollView.isHidden = true
                binaryCard.isHidden = false
                onlyDiffsCheckbox.isEnabled = false
                prevDiffButton.isEnabled = false
                nextDiffButton.isEnabled = false
                statsLabel.stringValue = L("文件超过 2 MB，跳过逐行对比", "File > 2 MB, line diff skipped")
                binaryTitleLabel.stringValue = L("文本文件较大（> 2 MB）", "Large Text File (> 2 MB)")
                let fmt = ByteCountFormatter()
                fmt.countStyle = .file
                binaryDetailLabel.stringValue = L(
                    "左侧：\(fmt.string(fromByteCount: lSize))\n右侧：\(fmt.string(fromByteCount: rSize))\n可直接使用上方按钮单向覆盖同步，或在外部编辑器打开。",
                    "Left: \(fmt.string(fromByteCount: lSize))\nRight: \(fmt.string(fromByteCount: rSize))\nYou can still copy Left ↔ Right using the buttons above."
                )
            }
        }
    }

    @objc private func filterToggled() {
        applyRowFilter()
    }

    private func applyRowFilter() {
        if onlyDiffsCheckbox.state == .on {
            visibleRows = allRows.filter { $0.kind != .equal }
        } else {
            visibleRows = allRows
        }
        diffRowIndices = visibleRows.enumerated().compactMap { idx, row in
            row.kind == .equal ? nil : idx
        }
        currentDiffCursor = -1
        prevDiffButton.isEnabled = !diffRowIndices.isEmpty
        nextDiffButton.isEnabled = !diffRowIndices.isEmpty
        tableView.reloadData()
        if let first = diffRowIndices.first {
            tableView.scrollRowToVisible(max(0, first - 2))
        }
    }

    @objc private func jumpToPrevDiff() {
        guard !diffRowIndices.isEmpty else { return }
        if currentDiffCursor <= 0 {
            currentDiffCursor = diffRowIndices.count - 1
        } else {
            currentDiffCursor -= 1
        }
        let row = diffRowIndices[currentDiffCursor]
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    @objc private func jumpToNextDiff() {
        guard !diffRowIndices.isEmpty else { return }
        currentDiffCursor = (currentDiffCursor + 1) % diffRowIndices.count
        let row = diffRowIndices[currentDiffCursor]
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    @objc private func copyLeftToRightAction() {
        confirmAndCopy(source: leftURL, destination: rightURL, directionLabel: L("左侧 → 右侧", "Left → Right"))
    }

    @objc private func copyRightToLeftAction() {
        confirmAndCopy(source: rightURL, destination: leftURL, directionLabel: L("右侧 → 左侧", "Right → Left"))
    }

    private func confirmAndCopy(source: URL, destination: URL, directionLabel: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("确认覆盖文件（\(directionLabel)）？", "Overwrite File (\(directionLabel))?")
        alert.informativeText = L(
            "将使用「\(source.lastPathComponent)」覆盖：\n\(destination.path)",
            "Replace:\n\(destination.path)\nwith:\n\(source.path)"
        )
        alert.addButton(withTitle: L("确认覆盖", "Overwrite"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        guard let win = window else { return }
        alert.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .alertFirstButtonReturn, let self else { return }
            Task {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        let fm = FileManager.default
                        let tempURL = destination.deletingLastPathComponent().appendingPathComponent(".finderx_diff_\(UUID().uuidString)")
                        try fm.copyItem(at: source, to: tempURL)
                        do {
                            _ = try fm.replaceItemAt(destination, withItemAt: tempURL)
                        } catch {
                            try? fm.removeItem(at: tempURL)
                            throw error
                        }
                    }.value
                    self.onCopied?()
                    self.runDiff()
                } catch {
                    NSSound.beep()
                }
            }
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        visibleRows.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rv = DiffColorRowView()
        if visibleRows.indices.contains(row) {
            rv.diffKind = visibleRows[row].kind
        }
        return rv
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard visibleRows.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let item = visibleRows[row]

        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byClipping
            tf.usesSingleLineMode = true
            tf.translatesAutoresizingMaskIntoConstraints = false
            v.textField = tf
            v.addSubview(tf)
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
                tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v
        }()

        guard let tf = cell.textField else { return cell }
        switch id {
        case ColID.leftLine:
            tf.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            tf.alignment = .right
            tf.textColor = .tertiaryLabelColor
            tf.stringValue = item.leftLineNumber.map(String.init) ?? ""

        case ColID.rightLine:
            tf.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            tf.alignment = .right
            tf.textColor = .tertiaryLabelColor
            tf.stringValue = item.rightLineNumber.map(String.init) ?? ""

        case ColID.leftText:
            tf.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
            tf.alignment = .left
            tf.textColor = item.kind == .removed ? .systemRed : .labelColor
            tf.stringValue = item.leftText

        case ColID.rightText:
            tf.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
            tf.alignment = .left
            tf.textColor = item.kind == .added ? .systemGreen : .labelColor
            tf.stringValue = item.rightText

        default:
            break
        }
        return cell
    }
}

private final class DiffColorRowView: NSTableRowView {
    var diffKind: FileDiffRowKind = .equal

    override func drawBackground(in dirtyRect: NSRect) {
        let color: NSColor?
        switch diffKind {
        case .equal: color = nil
        case .added: color = NSColor.systemGreen.withAlphaComponent(0.14)
        case .removed: color = NSColor.systemRed.withAlphaComponent(0.14)
        case .modified: color = NSColor.systemOrange.withAlphaComponent(0.15)
        }
        if let color {
            color.setFill()
            bounds.fill()
        }
    }
}
