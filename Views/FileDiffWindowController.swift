import AppKit
import Foundation

/// Git Diff (Unified) & Side-by-Side file diff window (supports line-level + inline text diff & binary checksum comparison).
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

    private enum DisplayMode: Int {
        case unifiedGit = 0
        case sideBySide = 1
    }

    private enum UnifiedLineKind {
        case hunkHeader
        case context
        case removed
        case added
    }

    private struct UnifiedLine {
        let leftLineNumber: Int?
        let rightLineNumber: Int?
        let prefix: String
        let text: String
        let kind: UnifiedLineKind
        let pairedOtherText: String?
    }

    private let leftURL: URL
    private let rightURL: URL
    private let onCopied: (() -> Void)?

    private let backdrop = GlassSurfaceView()
    private let modeSegmented = NSSegmentedControl()
    private let leftPathLabel = NSTextField(labelWithString: "")
    private let rightPathLabel = NSTextField(labelWithString: "")
    private let statsLabel = NSTextField(labelWithString: "")
    private let onlyDiffsCheckbox = NSButton(checkboxWithTitle: L("仅显示差异块", "Changed Hunks Only"), target: nil, action: nil)
    private let prevDiffButton = SpacePillButton(title: L("上一处", "Prev"), symbol: "chevron.up", tone: .subtle)
    private let nextDiffButton = SpacePillButton(title: L("下一处", "Next"), symbol: "chevron.down", tone: .subtle)
    private let copyLeftToRightButton = SpacePillButton(title: L("左 → 右覆盖", "Copy L → R"), symbol: "arrow.right", tone: .subtle)
    private let copyRightToLeftButton = SpacePillButton(title: L("右 → 左覆盖", "Copy R → L"), symbol: "arrow.left", tone: .subtle)

    private let scrollView = GlassScrollView()
    private let tableView = NSTableView()
    private let binaryCard = SpaceRoundedCardView(cornerRadius: LiquidGlassTokens.Radius.card, showsBorder: true)
    private let binaryTitleLabel = NSTextField(labelWithString: "")
    private let binaryDetailLabel = NSTextField(wrappingLabelWithString: "")
    private let loadingSpinner = NSProgressIndicator()

    private let floatingNavPill = GlassSurfaceView(role: .floatingPill, cornerRadius: 16, enablesRimGlint: true, allowsNonKeyGlint: true)
    private let floatingPrevButton = NSButton()
    private let floatingNextButton = NSButton()
    private let floatingCounterLabel = NSTextField(labelWithString: "")

    private var displayMode: DisplayMode = .unifiedGit
    private var comparisonTask: Task<Void, Never>?
    private var comparisonGeneration = 0
    private var comparedFiles: (ComparedDiffFile, ComparedDiffFile)?
    private var overwriteTask: Task<Void, Never>?
    private var isClosing = false
    private var allRows: [FileDiffRow] = []
    private var visibleSideRows: [FileDiffRow] = []
    private var visibleUnifiedLines: [UnifiedLine] = []
    private var diffRowIndices: [Int] = []
    private var currentDiffCursor: Int = -1

    private enum ColID {
        static let leftLine = NSUserInterfaceItemIdentifier("leftLine")
        static let leftText = NSUserInterfaceItemIdentifier("leftText")
        static let rightLine = NSUserInterfaceItemIdentifier("rightLine")
        static let rightText = NSUserInterfaceItemIdentifier("rightText")
        static let gitOldLine = NSUserInterfaceItemIdentifier("gitOldLine")
        static let gitNewLine = NSUserInterfaceItemIdentifier("gitNewLine")
        static let gitMarker = NSUserInterfaceItemIdentifier("gitMarker")
        static let gitCode = NSUserInterfaceItemIdentifier("gitCode")
    }

    init(leftURL: URL, rightURL: URL, onCopied: (() -> Void)?) {
        self.leftURL = leftURL.standardizedFileURL
        self.rightURL = rightURL.standardizedFileURL
        self.onCopied = onCopied

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "\(leftURL.lastPathComponent) ⇄ \(rightURL.lastPathComponent)"
        win.minSize = NSSize(width: 780, height: 440)
        win.isOpaque = true
        win.backgroundColor = .windowBackgroundColor
        win.center()
        super.init(window: win)
        win.delegate = self
        setupUI()
        rebuildTableColumns()
        runDiff()
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        isClosing = true
        overwriteTask?.cancel()
        comparisonGeneration &+= 1
        comparisonTask?.cancel()
        comparisonTask = nil
        loadingSpinner.stopAnimation(nil)
        allRows = []
        visibleSideRows = []
        visibleUnifiedLines = []
        diffRowIndices = []
        Self.openControllers.removeAll { $0 === self }
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        contentView.wantsLayer = true

        backdrop.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(backdrop)

        // Display mode switcher: Git Diff (Unified) vs Side-by-Side
        modeSegmented.segmentStyle = .rounded
        modeSegmented.controlSize = .small
        modeSegmented.segmentCount = 2
        modeSegmented.setLabel(L("Git Diff", "Git Diff"), forSegment: DisplayMode.unifiedGit.rawValue)
        modeSegmented.setLabel(L("并排对比", "Side-by-Side"), forSegment: DisplayMode.sideBySide.rawValue)
        modeSegmented.selectedSegment = DisplayMode.unifiedGit.rawValue
        modeSegmented.target = self
        modeSegmented.action = #selector(modeChanged)

        // Header controls bar
        statsLabel.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        statsLabel.textColor = .secondaryLabelColor
        statsLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statsLabel.lineBreakMode = .byTruncatingTail
        statsLabel.stringValue = L("正在对比…", "Comparing…")

        onlyDiffsCheckbox.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        onlyDiffsCheckbox.state = .on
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
            modeSegmented,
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
        toolbarRow.spacing = 7
        toolbarRow.translatesAutoresizingMaskIntoConstraints = false

        // Left / Right file path headers (Git --- / +++ style)
        leftPathLabel.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        leftPathLabel.textColor = LiquidGlassTokens.semanticText(.destructive)
        leftPathLabel.lineBreakMode = .byTruncatingMiddle
        leftPathLabel.stringValue = "--- a/" + leftURL.path
        leftPathLabel.toolTip = leftPathLabel.stringValue
        leftPathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        rightPathLabel.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .medium)
        rightPathLabel.textColor = LiquidGlassTokens.semanticText(.success)
        rightPathLabel.lineBreakMode = .byTruncatingMiddle
        rightPathLabel.stringValue = "+++ b/" + rightURL.path
        rightPathLabel.toolTip = rightPathLabel.stringValue
        rightPathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let pathBar = NSStackView(views: [leftPathLabel, rightPathLabel])
        pathBar.orientation = .horizontal
        pathBar.distribution = .fillEqually
        pathBar.spacing = 12
        pathBar.translatesAutoresizingMaskIntoConstraints = false

        let sep = SoftSeparatorView(axis: .horizontal)
        sep.translatesAutoresizingMaskIntoConstraints = false

        tableView.usesAlternatingRowBackgroundColors = false
        tableView.gridStyleMask = [.solidVerticalGridLineMask]
        tableView.gridColor = NSColor.separatorColor.withAlphaComponent(0.22)
        tableView.rowHeight = 20
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.backgroundColor = .clear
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

        binaryDetailLabel.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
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

        floatingNavPill.translatesAutoresizingMaskIntoConstraints = false
        floatingNavPill.isHidden = true
        let chevronCfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        floatingPrevButton.image = NSImage(systemSymbolName: "chevron.up", accessibilityDescription: L("上一处差异", "Previous Diff"))?.withSymbolConfiguration(chevronCfg)
        floatingPrevButton.bezelStyle = .inline
        floatingPrevButton.isBordered = false
        floatingPrevButton.contentTintColor = .labelColor
        floatingPrevButton.target = self
        floatingPrevButton.action = #selector(jumpToPrevDiff)
        floatingPrevButton.toolTip = L("上一处差异", "Previous Diff")

        floatingNextButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: L("下一处差异", "Next Diff"))?.withSymbolConfiguration(chevronCfg)
        floatingNextButton.bezelStyle = .inline
        floatingNextButton.isBordered = false
        floatingNextButton.contentTintColor = .labelColor
        floatingNextButton.target = self
        floatingNextButton.action = #selector(jumpToNextDiff)
        floatingNextButton.toolTip = L("下一处差异", "Next Diff")

        floatingCounterLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        floatingCounterLabel.textColor = .secondaryLabelColor
        floatingCounterLabel.alignment = .center

        let floatingRow = NSStackView(views: [floatingPrevButton, floatingCounterLabel, floatingNextButton])
        floatingRow.orientation = .horizontal
        floatingRow.alignment = .centerY
        floatingRow.spacing = 6
        floatingRow.translatesAutoresizingMaskIntoConstraints = false
        floatingNavPill.contentContainer.addSubview(floatingRow)

        contentView.addSubview(toolbarRow)
        contentView.addSubview(pathBar)
        contentView.addSubview(sep)
        contentView.addSubview(scrollView)
        contentView.addSubview(binaryCard)
        contentView.addSubview(loadingSpinner)
        contentView.addSubview(floatingNavPill)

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
            loadingSpinner.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),

            floatingNavPill.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            floatingNavPill.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
            floatingNavPill.heightAnchor.constraint(equalToConstant: 32),
            floatingPrevButton.widthAnchor.constraint(equalToConstant: 22),
            floatingPrevButton.heightAnchor.constraint(equalToConstant: 22),
            floatingNextButton.widthAnchor.constraint(equalToConstant: 22),
            floatingNextButton.heightAnchor.constraint(equalToConstant: 22),
            floatingRow.leadingAnchor.constraint(equalTo: floatingNavPill.contentContainer.leadingAnchor, constant: 10),
            floatingRow.trailingAnchor.constraint(equalTo: floatingNavPill.contentContainer.trailingAnchor, constant: -10),
            floatingRow.centerYAnchor.constraint(equalTo: floatingNavPill.contentContainer.centerYAnchor)
        ])
    }

    private func rebuildTableColumns() {
        for col in tableView.tableColumns {
            tableView.removeTableColumn(col)
        }
        switch displayMode {
        case .unifiedGit:
            let oldCol = NSTableColumn(identifier: ColID.gitOldLine)
            oldCol.width = 48
            oldCol.minWidth = 42
            oldCol.maxWidth = 64
            oldCol.title = L("左#", "Old")

            let newCol = NSTableColumn(identifier: ColID.gitNewLine)
            newCol.width = 48
            newCol.minWidth = 42
            newCol.maxWidth = 64
            newCol.title = L("右#", "New")

            let markerCol = NSTableColumn(identifier: ColID.gitMarker)
            markerCol.width = 22
            markerCol.minWidth = 20
            markerCol.maxWidth = 26
            markerCol.title = ""

            let codeCol = NSTableColumn(identifier: ColID.gitCode)
            codeCol.width = 940
            codeCol.minWidth = 300
            codeCol.resizingMask = .autoresizingMask
            codeCol.title = L("Git Diff 变更内容", "Git Diff")

            tableView.addTableColumn(oldCol)
            tableView.addTableColumn(newCol)
            tableView.addTableColumn(markerCol)
            tableView.addTableColumn(codeCol)
            tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle

        case .sideBySide:
            let lNumCol = NSTableColumn(identifier: ColID.leftLine)
            lNumCol.width = 44
            lNumCol.minWidth = 38
            lNumCol.maxWidth = 60
            lNumCol.title = "#"

            let lTextCol = NSTableColumn(identifier: ColID.leftText)
            lTextCol.width = 460
            lTextCol.minWidth = 180
            lTextCol.resizingMask = .autoresizingMask
            lTextCol.title = L("左侧文件 (-)", "Left File (-)")

            let rNumCol = NSTableColumn(identifier: ColID.rightLine)
            rNumCol.width = 44
            rNumCol.minWidth = 38
            rNumCol.maxWidth = 60
            rNumCol.title = "#"

            let rTextCol = NSTableColumn(identifier: ColID.rightText)
            rTextCol.width = 460
            rTextCol.minWidth = 180
            rTextCol.resizingMask = .autoresizingMask
            rTextCol.title = L("右侧文件 (+)", "Right File (+)")

            tableView.addTableColumn(lNumCol)
            tableView.addTableColumn(lTextCol)
            tableView.addTableColumn(rNumCol)
            tableView.addTableColumn(rTextCol)
            tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        }
    }

    private func runDiff() {
        loadingSpinner.isHidden = false
        loadingSpinner.startAnimation(nil)
        scrollView.isHidden = true
        binaryCard.isHidden = true

        comparedFiles = nil
        copyLeftToRightButton.isEnabled = false
        copyRightToLeftButton.isEnabled = false
        let l = leftURL
        let r = rightURL
        comparisonTask?.cancel()
        comparisonGeneration &+= 1
        let generation = comparisonGeneration
        comparisonTask = Task { [weak self] in
            let snapshots = await Task.detached(priority: .userInitiated) {
                try? (ComparedDiffFile(l), ComparedDiffFile(r))
            }.value
            let result = await FileDiffEngine.compareFiles(leftURL: l, rightURL: r)
            let verified = await Task.detached(priority: .userInitiated) {
                guard let snapshots else { return false }
                do { try snapshots.0.validate(); try snapshots.1.validate(); return true }
                catch { return false }
            }.value
            guard !Task.isCancelled, let self, self.comparisonGeneration == generation else { return }
            self.comparisonTask = nil
            if verified, let snapshots, snapshots.0.version.identity != snapshots.1.version.identity {
                self.comparedFiles = snapshots
                copyLeftToRightButton.isEnabled = true
                copyRightToLeftButton.isEnabled = true
            }
            loadingSpinner.stopAnimation(nil)
            loadingSpinner.isHidden = true

            switch result {
            case .text(let rows, let added, let removed, let modified):
                allRows = rows
                let totalDiff = added + removed + modified
                if totalDiff == 0 {
                    statsLabel.stringValue = L("文件内容完全一致（\(rows.count) 行）", "Identical (\(rows.count) lines)")
                    statsLabel.textColor = .systemGreen
                    onlyDiffsCheckbox.state = .off
                } else {
                    statsLabel.stringValue = L(
                        "+\(added + modified)  -\(removed + modified)（共 \(rows.count) 行）",
                        "+\(added + modified)  -\(removed + modified) (\(rows.count) lines)"
                    )
                    statsLabel.textColor = .labelColor
                }
                scrollView.isHidden = false
                binaryCard.isHidden = true
                onlyDiffsCheckbox.isEnabled = true
                modeSegmented.isEnabled = true
                applyRowFilter()

            case .binary(let lSize, let rSize, let lHash, let rHash, let identical):
                allRows = []
                visibleSideRows = []
                visibleUnifiedLines = []
                scrollView.isHidden = true
                binaryCard.isHidden = false
                onlyDiffsCheckbox.isEnabled = false
                modeSegmented.isEnabled = false
                prevDiffButton.isEnabled = false
                nextDiffButton.isEnabled = false
                statsLabel.stringValue = identical ? L("二进制内容一致", "Binary Identical") : L("二进制内容不同", "Binary Different")
                statsLabel.textColor = identical ? .systemGreen : .systemOrange
                binaryTitleLabel.stringValue = identical
                    ? L("二进制文件完全一致", "Binary Files Are Identical")
                    : L("二进制文件存在差异", "Binary Files Differ")
                let fmt = DisplayFormatters.fileByteFormatter
                binaryDetailLabel.stringValue = """
                \(L("左侧大小：", "Left Size:   "))\(fmt.string(fromByteCount: lSize))
                \(L("左侧 SHA256：", "Left SHA256: "))\(lHash ?? "-")

                \(L("右侧大小：", "Right Size:  "))\(fmt.string(fromByteCount: rSize))
                \(L("右侧 SHA256：", "Right SHA256:"))\(rHash ?? "-")
                """

            case .cancelled:
                return

            case .tooComplex(let lLines, let rLines):
                allRows = []
                visibleSideRows = []
                visibleUnifiedLines = []
                scrollView.isHidden = true
                binaryCard.isHidden = false
                onlyDiffsCheckbox.isEnabled = false
                modeSegmented.isEnabled = false
                prevDiffButton.isEnabled = false
                nextDiffButton.isEnabled = false
                statsLabel.stringValue = L("差异过于复杂，已跳过逐行对比", "Line diff exceeded the workload budget")
                binaryTitleLabel.stringValue = L("行数或差异范围过大", "Too many lines or changes")
                binaryDetailLabel.stringValue = L("左侧 \(lLines) 行 · 右侧 \(rLines) 行\n可在外部编辑器进一步查看。", "Left \(lLines) lines · Right \(rLines) lines\nOpen in an external editor for more detail.")

            case .tooLarge(let lSize, let rSize):
                allRows = []
                visibleSideRows = []
                visibleUnifiedLines = []
                scrollView.isHidden = true
                binaryCard.isHidden = false
                onlyDiffsCheckbox.isEnabled = false
                modeSegmented.isEnabled = false
                prevDiffButton.isEnabled = false
                nextDiffButton.isEnabled = false
                statsLabel.stringValue = L("文件超过 2 MB，跳过逐行对比", "File > 2 MB, line diff skipped")
                binaryTitleLabel.stringValue = L("文本文件较大（> 2 MB）", "Large Text File (> 2 MB)")
                let fmt = DisplayFormatters.fileByteFormatter
                binaryDetailLabel.stringValue = L(
                    "左侧：\(fmt.string(fromByteCount: lSize))\n右侧：\(fmt.string(fromByteCount: rSize))\n可直接使用上方按钮单向覆盖同步，或在外部编辑器打开。",
                    "Left: \(fmt.string(fromByteCount: lSize))\nRight: \(fmt.string(fromByteCount: rSize))\nYou can still copy Left ↔ Right using the buttons above."
                )
            }
            statsLabel.toolTip = statsLabel.stringValue
        }
    }

    #if DEBUG
    func selectSideBySideLayoutFixture() {
        modeSegmented.selectedSegment = DisplayMode.sideBySide.rawValue
        modeChanged()
    }
    #endif

    @objc private func modeChanged() {
        displayMode = DisplayMode(rawValue: modeSegmented.selectedSegment) ?? .unifiedGit
        rebuildTableColumns()
        applyRowFilter()
    }

    @objc private func filterToggled() {
        applyRowFilter()
    }

    private func applyRowFilter() {
        let onlyDiffs = (onlyDiffsCheckbox.state == .on)

        switch displayMode {
        case .unifiedGit:
            visibleSideRows = []
            visibleUnifiedLines = buildUnifiedGitLines(from: allRows, hunksOnly: onlyDiffs, contextLines: 3)
            diffRowIndices = visibleUnifiedLines.enumerated().compactMap { idx, line in
                (line.kind == .added || line.kind == .removed) ? idx : nil
            }
        case .sideBySide:
            visibleUnifiedLines = []
            if onlyDiffs {
                visibleSideRows = allRows.filter { $0.kind != .equal }
            } else {
                visibleSideRows = allRows
            }
            diffRowIndices = visibleSideRows.enumerated().compactMap { idx, row in
                row.kind == .equal ? nil : idx
            }
        }

        currentDiffCursor = -1
        prevDiffButton.isEnabled = !diffRowIndices.isEmpty
        nextDiffButton.isEnabled = !diffRowIndices.isEmpty
        updateFloatingDiffCapsule()
        tableView.reloadData()
        if let first = diffRowIndices.first {
            tableView.scrollRowToVisible(max(0, first - 2))
        }
    }

    private func updateFloatingDiffCapsule() {
        let total = diffRowIndices.count
        floatingNavPill.isHidden = total == 0 || scrollView.isHidden
        guard total > 0 else { return }
        let current = currentDiffCursor >= 0 ? (currentDiffCursor + 1) : 1
        floatingCounterLabel.stringValue = L("\(current) / \(total) 处差异", "\(current) / \(total)")
    }

    /// Converts aligned rows into authentic `git diff -U3` hunks with `@@ -oldStart,oldCount +newStart,newCount @@` headers.
    private func buildUnifiedGitLines(from rows: [FileDiffRow], hunksOnly: Bool, contextLines: Int) -> [UnifiedLine] {
        guard !rows.isEmpty else { return [] }

        if !hunksOnly {
            return expandRowsToUnified(rows[0..<rows.count])
        }

        // Collect contiguous changed row index ranges and expand each by `contextLines`
        var ranges: [Range<Int>] = []
        var i = 0
        while i < rows.count {
            if rows[i].kind != .equal {
                let start = max(0, i - contextLines)
                var end = i + 1
                while end < rows.count && rows[end].kind != .equal {
                    end += 1
                }
                let expandedEnd = min(rows.count, end + contextLines)
                if let last = ranges.last, start <= last.upperBound {
                    ranges[ranges.count - 1] = last.lowerBound..<max(last.upperBound, expandedEnd)
                } else {
                    ranges.append(start..<expandedEnd)
                }
                i = end
            } else {
                i += 1
            }
        }

        if ranges.isEmpty {
            return expandRowsToUnified(rows[0..<rows.count])
        }

        var result: [UnifiedLine] = []
        for range in ranges {
            let slice = rows[range]
            let hunkLines = expandRowsToUnified(slice)
            let oldNumbers = hunkLines.compactMap(\.leftLineNumber)
            let newNumbers = hunkLines.compactMap(\.rightLineNumber)
            let oldStart = oldNumbers.first ?? 0
            let newStart = newNumbers.first ?? 0
            let headerText = "@@ -\(oldStart),\(oldNumbers.count) +\(newStart),\(newNumbers.count) @@"
            result.append(UnifiedLine(
                leftLineNumber: nil,
                rightLineNumber: nil,
                prefix: "@",
                text: headerText,
                kind: .hunkHeader,
                pairedOtherText: nil
            ))
            result.append(contentsOf: hunkLines)
        }
        return result
    }

    private func expandRowsToUnified(_ slice: ArraySlice<FileDiffRow>) -> [UnifiedLine] {
        var lines: [UnifiedLine] = []
        var idx = slice.startIndex
        while idx < slice.endIndex {
            let row = slice[idx]
            switch row.kind {
            case .equal:
                lines.append(UnifiedLine(
                    leftLineNumber: row.leftLineNumber,
                    rightLineNumber: row.rightLineNumber,
                    prefix: " ",
                    text: row.leftText,
                    kind: .context,
                    pairedOtherText: nil
                ))
                idx = slice.index(after: idx)

            case .removed, .added, .modified:
                // Group adjacent change rows so all `-` lines appear cleanly before `+` lines (just like git diff)
                var removedBatch: [UnifiedLine] = []
                var addedBatch: [UnifiedLine] = []
                while idx < slice.endIndex && slice[idx].kind != .equal {
                    let r = slice[idx]
                    switch r.kind {
                    case .removed:
                        removedBatch.append(UnifiedLine(
                            leftLineNumber: r.leftLineNumber,
                            rightLineNumber: nil,
                            prefix: "-",
                            text: r.leftText,
                            kind: .removed,
                            pairedOtherText: nil
                        ))
                    case .added:
                        addedBatch.append(UnifiedLine(
                            leftLineNumber: nil,
                            rightLineNumber: r.rightLineNumber,
                            prefix: "+",
                            text: r.rightText,
                            kind: .added,
                            pairedOtherText: nil
                        ))
                    case .modified:
                        removedBatch.append(UnifiedLine(
                            leftLineNumber: r.leftLineNumber,
                            rightLineNumber: nil,
                            prefix: "-",
                            text: r.leftText,
                            kind: .removed,
                            pairedOtherText: r.rightText
                        ))
                        addedBatch.append(UnifiedLine(
                            leftLineNumber: nil,
                            rightLineNumber: r.rightLineNumber,
                            prefix: "+",
                            text: r.rightText,
                            kind: .added,
                            pairedOtherText: r.leftText
                        ))
                    case .equal:
                        break
                    }
                    idx = slice.index(after: idx)
                }
                lines.append(contentsOf: removedBatch)
                lines.append(contentsOf: addedBatch)
            }
        }
        return lines
    }

    /// Highlights the changed middle segment between two paired lines using common-prefix & common-suffix slicing.
    private func inlineHighlightedText(_ text: String, comparedTo other: String?, highlightColor: NSColor, baseColor: NSColor) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
        let attr = NSMutableAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: baseColor
        ])
        guard let other, !text.isEmpty, text != other else { return attr }

        let aChars = Array(text)
        let bChars = Array(other)
        var prefixLen = 0
        let minLen = min(aChars.count, bChars.count)
        while prefixLen < minLen && aChars[prefixLen] == bChars[prefixLen] {
            prefixLen += 1
        }
        var suffixLen = 0
        while suffixLen < (minLen - prefixLen)
            && aChars[aChars.count - 1 - suffixLen] == bChars[bChars.count - 1 - suffixLen] {
            suffixLen += 1
        }

        let diffStart = prefixLen
        let diffEnd = aChars.count - suffixLen
        if diffEnd > diffStart {
            let startIdx = text.index(text.startIndex, offsetBy: diffStart)
            let endIdx = text.index(text.startIndex, offsetBy: diffEnd)
            let nsRange = NSRange(startIdx..<endIdx, in: text)
            attr.addAttribute(.backgroundColor, value: highlightColor, range: nsRange)
        }
        return attr
    }

    @objc private func jumpToPrevDiff() {
        guard !diffRowIndices.isEmpty else { return }
        if currentDiffCursor <= 0 {
            currentDiffCursor = diffRowIndices.count - 1
        } else {
            currentDiffCursor -= 1
        }
        FinderHaptics.tap()
        updateFloatingDiffCapsule()
        let row = diffRowIndices[currentDiffCursor]
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    @objc private func jumpToNextDiff() {
        guard !diffRowIndices.isEmpty else { return }
        currentDiffCursor = (currentDiffCursor + 1) % diffRowIndices.count
        FinderHaptics.tap()
        updateFloatingDiffCapsule()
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
        guard let win = window, let snapshots = comparedFiles, overwriteTask == nil else { return }
        let from = source == leftURL ? snapshots.0 : snapshots.1
        let to = source == leftURL ? snapshots.1 : snapshots.0
        AlertPresenter.confirm(
            title: L("确认覆盖文件（\(directionLabel)）？", "Overwrite File (\(directionLabel))?"),
            message: L(
                "将使用「\(source.lastPathComponent)」覆盖：\n\(destination.path)",
                "Replace:\n\(destination.path)\nwith:\n\(source.path)"
            ),
            confirmTitle: L("确认覆盖", "Overwrite"),
            style: .informational,
            in: win
        ) { [weak self] in
            guard let self, !self.isClosing, self.overwriteTask == nil else { return }
            self.copyLeftToRightButton.isEnabled = false
            self.copyRightToLeftButton.isEnabled = false
            self.overwriteTask = Task { [weak self] in
                do {
                    try await DirectoryDiffService.overwriteComparedFile(source: from, destination: to)
                    guard let self else { return }
                    self.overwriteTask = nil
                    self.onCopied?()
                    if !self.isClosing { self.runDiff() }
                } catch {
                    guard let self else { return }
                    self.overwriteTask = nil
                    if !self.isClosing, let window = self.window {
                        AlertPresenter.showWarning(
                            title: L("覆盖未完成，请重新对比", "Overwrite Uncompleted — Compare Again"),
                            message: error.localizedDescription, in: window)
                        self.runDiff()
                    }
                }
            }
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        switch displayMode {
        case .unifiedGit: return visibleUnifiedLines.count
        case .sideBySide: return visibleSideRows.count
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rv = tableView.reusableRowView(DiffColorRowView())
        rv.fillColor = nil
        switch displayMode {
        case .unifiedGit:
            if visibleUnifiedLines.indices.contains(row) {
                switch visibleUnifiedLines[row].kind {
                case .hunkHeader: rv.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.11)
                case .context: rv.fillColor = nil
                case .removed: rv.fillColor = NSColor.systemRed.withAlphaComponent(0.14)
                case .added: rv.fillColor = NSColor.systemGreen.withAlphaComponent(0.14)
                }
            }
        case .sideBySide:
            if visibleSideRows.indices.contains(row) {
                switch visibleSideRows[row].kind {
                case .equal: rv.fillColor = nil
                case .added: rv.fillColor = NSColor.systemGreen.withAlphaComponent(0.14)
                case .removed: rv.fillColor = NSColor.systemRed.withAlphaComponent(0.14)
                case .modified: rv.fillColor = NSColor.systemOrange.withAlphaComponent(0.11)
                }
            }
        }
        rv.needsDisplay = true
        return rv
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier else { return nil }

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

        switch displayMode {
        case .unifiedGit:
            guard visibleUnifiedLines.indices.contains(row) else { return nil }
            let line = visibleUnifiedLines[row]
            switch id {
            case ColID.gitOldLine:
                tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
                tf.alignment = .right
                tf.textColor = .tertiaryLabelColor
                tf.stringValue = line.leftLineNumber.map(String.init) ?? ""

            case ColID.gitNewLine:
                tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
                tf.alignment = .right
                tf.textColor = .tertiaryLabelColor
                tf.stringValue = line.rightLineNumber.map(String.init) ?? ""

            case ColID.gitMarker:
                tf.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .bold)
                tf.alignment = .center
                switch line.kind {
                case .added:
                    tf.textColor = .systemGreen
                    tf.stringValue = "+"
                case .removed:
                    tf.textColor = .systemRed
                    tf.stringValue = "-"
                case .hunkHeader:
                    tf.textColor = .controlAccentColor
                    tf.stringValue = "@"
                case .context:
                    tf.textColor = .tertiaryLabelColor
                    tf.stringValue = ""
                }

            case ColID.gitCode:
                tf.alignment = .left
                switch line.kind {
                case .hunkHeader:
                    tf.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
                    tf.textColor = .controlAccentColor
                    tf.stringValue = line.text
                case .context:
                    tf.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
                    tf.textColor = .labelColor
                    tf.stringValue = line.text
                case .removed:
                    tf.attributedStringValue = inlineHighlightedText(
                        line.text,
                        comparedTo: line.pairedOtherText,
                        highlightColor: NSColor.systemRed.withAlphaComponent(0.32),
                        baseColor: .labelColor
                    )
                case .added:
                    tf.attributedStringValue = inlineHighlightedText(
                        line.text,
                        comparedTo: line.pairedOtherText,
                        highlightColor: NSColor.systemGreen.withAlphaComponent(0.32),
                        baseColor: .labelColor
                    )
                }

            default:
                break
            }

        case .sideBySide:
            guard visibleSideRows.indices.contains(row) else { return nil }
            let item = visibleSideRows[row]
            switch id {
            case ColID.leftLine:
                tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
                tf.alignment = .right
                tf.textColor = .tertiaryLabelColor
                tf.stringValue = item.leftLineNumber.map(String.init) ?? ""

            case ColID.rightLine:
                tf.font = .monospacedDigitSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
                tf.alignment = .right
                tf.textColor = .tertiaryLabelColor
                tf.stringValue = item.rightLineNumber.map(String.init) ?? ""

            case ColID.leftText:
                tf.alignment = .left
                if item.kind == .modified {
                    tf.attributedStringValue = inlineHighlightedText(
                        item.leftText,
                        comparedTo: item.rightText,
                        highlightColor: NSColor.systemRed.withAlphaComponent(0.30),
                        baseColor: .labelColor
                    )
                } else {
                    tf.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
                    tf.textColor = item.kind == .removed ? .systemRed : .labelColor
                    tf.stringValue = item.leftText
                }

            case ColID.rightText:
                tf.alignment = .left
                if item.kind == .modified {
                    tf.attributedStringValue = inlineHighlightedText(
                        item.rightText,
                        comparedTo: item.leftText,
                        highlightColor: NSColor.systemGreen.withAlphaComponent(0.30),
                        baseColor: .labelColor
                    )
                } else {
                    tf.font = .monospacedSystemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .regular)
                    tf.textColor = item.kind == .added ? .systemGreen : .labelColor
                    tf.stringValue = item.rightText
                }

            default:
                break
            }
        }
        return cell
    }
}

private final class DiffColorRowView: NSTableRowView {
    var fillColor: NSColor?

    override func drawBackground(in dirtyRect: NSRect) {
        if let fillColor {
            fillColor.setFill()
            bounds.fill()
        }
    }
}
