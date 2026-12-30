import AppKit

@MainActor
private extension TransferOutcome.Kind {
    var title: String {
        switch self {
        case .complete: return L("传输完成", "Transfer Complete")
        case .skipped: return L("没有传输文件", "No Files Transferred")
        case .partial: return L("传输部分完成", "Transfer Partially Complete")
        case .cancelled: return L("已取消传输", "Transfer Cancelled")
        case .needsReview: return L("传输需检查", "Transfer Needs Review")
        case .failed: return L("传输有失败", "Transfer Failed")
        }
    }

    var symbol: String {
        switch self {
        case .complete: return "checkmark.circle.fill"
        case .skipped: return "forward.end.circle.fill"
        case .partial, .needsReview: return "exclamationmark.circle.fill"
        case .cancelled: return "xmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    var accent: NSColor {
        switch self {
        case .complete: return .systemGreen
        case .failed: return .systemRed
        default: return .systemOrange
        }
    }
    var receiptInk: NSColor {
        if self == .complete { return .labelColor }
        return LiquidGlassTokens.semanticText(self == .failed ? .destructive : .warning)
    }

}

@MainActor
private func transferCounts(completed: Int, requested: Int, skipped: Int, unfinished: Int, warnings: Int) -> String {
    var parts = [L("已完成 \(completed)/\(requested) 项", "Completed \(completed)/\(requested) items")]
    if skipped > 0 { parts.append(L("跳过 \(skipped) 项", "\(skipped) skipped")) }
    if unfinished > 0 { parts.append(L("未完成 \(unfinished) 项", "\(unfinished) unfinished")) }
    if warnings > 0 { parts.append(L("\(warnings) 项警告", warnings == 1 ? "1 warning" : "\(warnings) warnings")) }
    return parts.joined(separator: " · ")
}

/// Privacy-safe activity metadata from the actual transfer rows; no file
/// names, destination paths or task titles are exposed to other surfaces.
struct TransferActivityState: Equatable, Sendable {
    let activeCount: Int
    let processed: Int
    let total: Int
    let currentFilePercent: Int?
    let cancelling: Bool
    let waitingForConflict: Bool
}

/// Keep the scroll document sized from the actual viewport. Cross-clip
/// Auto Layout constraints can collapse the clip to zero when a wrapping
/// transfer row has no initial width.
@MainActor
private final class TransferScrollView: GlassScrollView {
    var onViewportChange: (() -> Void)?
    private var lastViewport = NSSize.zero
    override func tile() {
        super.tile()
        let size = contentView.bounds.size
        guard size.width > 0, size.height > 0, size != lastViewport else { return }
        lastViewport = size
        onViewportChange?()
    }
}

@MainActor
final class TransferWindowController: NSWindowController, NSWindowDelegate {
    static let shared = TransferWindowController()
    // Passive reminders can check this without instantiating the transfer panel.
    private(set) static var hasActiveTransfers = false
    static let didBecomeIdle = Notification.Name("FinderX.TransferWindow.didBecomeIdle")
    static let activityDidChange = Notification.Name("FinderX.TransferWindow.activityDidChange")

    /// Do not instantiate a transfer window when the Dock starts idle.
    static var activitySnapshot: TransferActivityState? {
        guard hasActiveTransfers else { return nil }
        let activeRows = shared.rows.filter { !$0.finished }
        // FileOperations executes transfers serially; the oldest unfinished
        // row is the one running (later rows are queued).
        guard let current = activeRows.last else { return nil }
        return TransferActivityState(activeCount: activeRows.count, processed: current.activityProcessed,
                                     total: current.total, currentFilePercent: current.activityPercent,
                                     cancelling: current.control.isCancelled,
                                     waitingForConflict: current.waitingForConflict)
    }

    final class Row: NSStackView {
        let control = FileOperationCancellation()
        let total: Int
        let title: String
        let detail = NSTextField(wrappingLabelWithString: "")
        let meter = CrystalProgressBarView()
        let cancel = NSButton(title: L("取消", "Cancel"), target: nil, action: nil)
        private(set) var finished = false
        var conflictChoice: FileConflictChoice?
        let hudActivityID = UUID().uuidString
        private let publishesProgressHUD: Bool
        fileprivate var onLayoutChange: (() -> Void)?
        fileprivate var onCancelRequested: (() -> Void)?
        private var lastMeasuredDetailHeight: CGFloat?
        private var lastHUDUpdateTime: CFAbsoluteTime = 0
        private var hudDetail = L("等待开始…", "Queued…")
        private var hudFraction: Double?
        private(set) var activityProcessed = 0
        var activityPercent: Int? { hudFraction.map { Int(($0 * 100).rounded()) } }
        var waitingForConflict = false {
            didSet {
                guard waitingForConflict != oldValue, !finished else { return }
                NotificationCenter.default.post(name: TransferWindowController.activityDidChange, object: self)
            }
        }

        init(request: FileTransferRequest, publishesProgressHUD: Bool = true) {
            self.publishesProgressHUD = publishesProgressHUD
            total = request.urls.count
            let directory = request.destination.lastPathComponent.isEmpty ? request.destination.path : request.destination.lastPathComponent
            title = request.copy
                ? L("复制 \(total) 项到 \(directory)", "Copy \(total) items to \(directory)")
                : L("移动 \(total) 项到 \(directory)", "Move \(total) items to \(directory)")
            super.init(frame: .zero)
            orientation = .vertical
            alignment = .leading
            spacing = 5

            let heading = NSTextField(labelWithString: title)
            heading.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.body, weight: .semibold)
            heading.lineBreakMode = .byTruncatingTail
            heading.toolTip = title + "\n" + request.destination.path
            heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let header = NSStackView(views: [heading, cancel])
            header.spacing = LiquidGlassTokens.Spacing.control
            heading.setContentHuggingPriority(.defaultLow, for: .horizontal)
            heading.maximumNumberOfLines = 1
            cancel.bezelStyle = .rounded
            cancel.target = self
            cancel.action = #selector(cancelTransfer)
            cancel.setContentHuggingPriority(.required, for: .horizontal)
            cancel.setContentCompressionResistancePriority(.required, for: .horizontal)

            detail.stringValue = L("等待开始…", "Queued…")
            detail.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            detail.textColor = LiquidGlassTokens.readableSecondaryText
            detail.isSelectable = true
            SettingsUI.configureWrappingLabel(detail)
            meter.translatesAutoresizingMaskIntoConstraints = false
            meter.heightAnchor.constraint(equalToConstant: 6).isActive = true
            meter.isIndeterminate = true
            meter.setAccessibilityLabel(title)

            for view in [header, meter, detail] {
                addArrangedSubview(view)
                view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            }
        }

        required init?(coder: NSCoder) { nil }

        @objc private func cancelTransfer() {
            guard !finished, !control.isCancelled else { return }
            control.cancel()
            cancel.isEnabled = false
            detail.stringValue = L("正在取消…", "Cancelling…")
            updateLayoutIfHeightChanged()
            onCancelRequested?()
            NotificationCenter.default.post(name: TransferWindowController.activityDidChange, object: self)
            restoreProgressHUD()
        }

        func update(_ progress: FileTransferProgress) {
            guard !finished, !control.isCancelled else { return }
            let count = L("\(progress.processed)/\(total) 项", "\(progress.processed)/\(total) items")
            let bytes = FileItem.formattedSize(progress.bytes)
            let fraction: Double?
            let hudDetail: String
            if let total = progress.totalBytes, total > 0 {
                let size = FileItem.formattedSize(total)
                detail.stringValue = "\(count) · \(progress.currentFile) · \(bytes) / \(size)"
                meter.isIndeterminate = false
                let f = min(1, max(0, Double(progress.bytes) / Double(total)))
                meter.fraction = f
                fraction = f
                hudDetail = "\(Int(round(f * 100)))% · \(bytes)"
            } else {
                detail.stringValue = "\(count) · \(progress.currentFile)"
                meter.isIndeterminate = true
                fraction = nil
                hudDetail = count
            }
            updateLayoutIfHeightChanged()
            self.hudDetail = hudDetail
            let previousPercent = activityPercent
            let previousProcessed = activityProcessed
            hudFraction = fraction
            activityProcessed = min(total, max(0, progress.processed))
            if previousPercent != activityPercent || previousProcessed != activityProcessed {
                // Already coalesced by FileTransferProgressRelay (10 Hz max).
                NotificationCenter.default.post(name: TransferWindowController.activityDidChange, object: self)
            }
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastHUDUpdateTime >= 0.10 {
                lastHUDUpdateTime = now
                restoreProgressHUD()
            }
        }

        fileprivate func prepareLayout(for width: CGFloat) {
            detail.preferredMaxLayoutWidth = width
            lastMeasuredDetailHeight = measuredDetailHeight()
        }

        private func measuredDetailHeight() -> CGFloat? {
            let width = detail.preferredMaxLayoutWidth
            guard width > 0 else { return nil }
            return detail.cell.map {
                ceil($0.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 100_000)).height)
            }
        }

        private func updateLayoutIfHeightChanged() {
            guard onLayoutChange != nil else { return }
            let height = measuredDetailHeight()
            guard height != lastMeasuredDetailHeight || height == nil else { return }
            lastMeasuredDetailHeight = height
            onLayoutChange?()
        }

        func restoreProgressHUD() {
            guard publishesProgressHUD, !finished else { return }
            DynamicIslandHUD.shared.showProgress(
                id: hudActivityID,
                symbol: "arrow.up.arrow.down.circle.fill",
                title: title,
                detail: control.isCancelled ? L("正在取消…", "Cancelling…") : hudDetail,
                fraction: control.isCancelled ? nil : hudFraction,
                accentColor: .controlAccentColor,
                onCancel: control.isCancelled ? nil : { [weak self] in self?.cancelTransfer() }
            )
        }

        func finish(_ result: Result<FileTransferReport, Error>, outcome: TransferOutcome) {
            guard !finished else { return }
            finished = true
            cancel.isHidden = true
            meter.isIndeterminate = false

            if outcome.kind == .complete && !FinderMotion.shouldReduceMotion {
                meter.fraction = 1.0
                meter.wake()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                    self?.meter.isHidden = true
                    self?.onLayoutChange?()
                }
            } else {
                meter.isHidden = true
            }

            let report: FileTransferReport
            var message = [
                outcome.kind.title,
                transferCounts(completed: outcome.completed, requested: outcome.requested,
                               skipped: outcome.skipped, unfinished: outcome.unfinished,
                               warnings: outcome.warningCount)
            ]
            switch result {
            case .success(let actual): report = actual
            case .failure(let error):
                report = (error as? FileTransferFailure)?.report ?? FileTransferReport()
                if outcome.termination == .failed { message.append(error.localizedDescription) }
                else if outcome.termination == .cancelled && outcome.kind != .cancelled {
                    message.append(L("操作已取消。", "Operation cancelled."))
                }
            }
            if !report.skipped.isEmpty {
                message.append(L("跳过：", "Skipped: ") + report.skipped.map(\.lastPathComponent).joined(separator: " · "))
            }
            message += report.cleanupWarnings
            let text = message.joined(separator: "\n")
            let styled = NSMutableAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary),
                .foregroundColor: LiquidGlassTokens.readableSecondaryText
            ])
            styled.addAttributes([
                .font: NSFont.systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold),
                .foregroundColor: outcome.kind.receiptInk
            ], range: NSRange(location: 0, length: (message[0] as NSString).length))
            detail.attributedStringValue = styled
            onLayoutChange?()
        }
    }

    private let list = NSStackView()
    private let scroll = TransferScrollView()
    private let transferDocument = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: 460, height: 270))
    private var layingOutRows = false
    #if DEBUG
    private(set) var layoutPassesForFixture = 0
    #endif
    private let empty = NSTextField(labelWithString: L("暂无传输任务", "No transfers"))
    private let auraView = SemanticAuraView()
    private var rows: [Row] = []
    private var batchOutcome = TransferBatchOutcome()
    private var pendingConflicts: [(conflict: FileConflict, row: Row, gate: ConflictDecisionGate)] = []
    private var activeConflict: (row: Row, alert: NSAlert, gate: ConflictDecisionGate)?

    init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 270),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = L("文件传输", "File Transfers")
        panel.minSize = NSSize(width: 380, height: 200)
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.center()
        super.init(window: panel)
        panel.delegate = self

        let root = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.documentView = transferDocument

        auraView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)
        root.addSubview(auraView)
        panel.contentView = root

        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 16
        list.translatesAutoresizingMaskIntoConstraints = false
        transferDocument.addSubview(list)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            auraView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            auraView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            auraView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            auraView.heightAnchor.constraint(equalToConstant: 54),

            list.leadingAnchor.constraint(equalTo: transferDocument.leadingAnchor, constant: 16),
            list.trailingAnchor.constraint(equalTo: transferDocument.trailingAnchor, constant: -16),
            list.topAnchor.constraint(equalTo: transferDocument.topAnchor, constant: 16)
        ])
        empty.textColor = .secondaryLabelColor
        list.addArrangedSubview(empty)
        scroll.onViewportChange = { [weak self] in self?.layoutRows() }
        layoutRows()
    }

    required init?(coder: NSCoder) { nil }

    func add(_ row: Row) {
        // New burst; previously retained rows remain inspectable but do not
        // contaminate the next batch's completion receipt.
        if !Self.hasActiveTransfers { batchOutcome = TransferBatchOutcome() }
        rows.insert(row, at: 0)
        Self.hasActiveTransfers = rows.contains { !$0.finished }
        attachRow(row)
        auraView.setState(.running)
        prune()
        NotificationCenter.default.post(name: Self.activityDidChange, object: self)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self, weak row] in
            guard let self, let row, !row.finished, NSApp.isActive, self.window?.isVisible == false else { return }
            self.window?.orderFront(nil)
        }
    }

    private func attachRow(_ row: Row) {
        empty.isHidden = true
        list.insertArrangedSubview(row, at: 0)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        row.onLayoutChange = { [weak self] in self?.layoutRows() }
        row.onCancelRequested = { [weak self, weak row] in
            guard let self, let row else { return }
            self.cancelConflicts(for: row)
        }
        layoutRows()
    }

    private func layoutRows() {
        let viewport = scroll.contentView.bounds.size
        guard !layingOutRows, viewport.width > 0, viewport.height > 0 else { return }
        layingOutRows = true
        #if DEBUG
        layoutPassesForFixture += 1
        #endif
        defer { layingOutRows = false }
        let rowWidth = max(1, viewport.width - 32)
        // Set the width before asking a wrapping label for intrinsic height.
        for row in list.arrangedSubviews.compactMap({ $0 as? Row }) {
            row.prepareLayout(for: rowWidth)
        }
        if transferDocument.frame.width != viewport.width {
            transferDocument.setFrameSize(NSSize(width: viewport.width, height: max(1, transferDocument.frame.height)))
        }
        transferDocument.layoutSubtreeIfNeeded()
        let height = max(viewport.height, ceil(list.fittingSize.height) + 32)
        if transferDocument.frame.height != height {
            transferDocument.setFrameSize(NSSize(width: viewport.width, height: height))
        }
        transferDocument.layoutSubtreeIfNeeded()
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    #if DEBUG
    /// Layout the real panel and rows without starting transfers, posting activity
    /// notifications, changing the production singleton, or presenting a window.
    func installLayoutFixture(_ row: Row) {
        attachRow(row)
    }
    #endif

    func complete(_ row: Row, result: Result<FileTransferReport, Error>) {
        guard !row.finished, rows.contains(where: { $0 === row }) else { return }
        let outcome = TransferOutcome(requested: row.total, result: result)
        row.finish(result, outcome: outcome)
        batchOutcome.record(outcome)
        prune()
        let activeRows = rows.filter { !$0.finished }
        let hasActive = !activeRows.isEmpty
        let becameIdle = Self.hasActiveTransfers && !hasActive
        Self.hasActiveTransfers = hasActive
        NotificationCenter.default.post(name: Self.activityDidChange, object: self)

        // A warning/failure remains visible in the transfer window; it never
        // steals or ends another task's live progress capsule.
        if outcome.kind == .failed || outcome.warningCount > 0 {
            window?.orderFront(nil)
        }
        if let next = activeRows.last {
            auraView.setState(.running)
            next.restoreProgressHUD()
            return
        }

        let kind = batchOutcome.kind
        if kind == .complete {
            auraView.setState(.completed)
        } else if kind == .failed {
            auraView.setState(.error)
        } else {
            // Do not pulse a green completion when all files were skipped,
            // cancelled, only partially delivered, or need recovery review.
            auraView.setState(.idle)
        }

        let summary = transferCounts(completed: batchOutcome.completed, requested: batchOutcome.requested,
                                     skipped: batchOutcome.skipped, unfinished: batchOutcome.unfinished,
                                     warnings: batchOutcome.warningCount)
        let detail: String
        if batchOutcome.tasks > 1 {
            var parts = [summary, L("\(batchOutcome.tasks) 个任务", "\(batchOutcome.tasks) transfers")]
            if batchOutcome.failedTasks > 0 { parts.append(L("\(batchOutcome.failedTasks) 个失败", "\(batchOutcome.failedTasks) failed")) }
            if batchOutcome.cancelledTasks > 0 { parts.append(L("\(batchOutcome.cancelledTasks) 个取消", "\(batchOutcome.cancelledTasks) cancelled")) }
            detail = parts.joined(separator: " · ")
        } else { detail = summary }
        DynamicIslandHUD.shared.finishProgress(
            id: row.hudActivityID,
            symbol: kind.symbol,
            title: kind.title,
            detail: detail,
            accentColor: kind.accent,
            duration: kind == .complete ? 2.0 : 2.8,
            allTransfersFinished: true
        )
        if becameIdle { NotificationCenter.default.post(name: Self.didBecomeIdle, object: self) }
    }

    private func prune() {
        let retired = rows.filter(\.finished).dropFirst(20)
        for row in retired {
            list.removeArrangedSubview(row)
            row.removeFromSuperview()
        }
        rows.removeAll { row in retired.contains { $0 === row } }
        if !retired.isEmpty { layoutRows() }
    }

    nonisolated func resolve(_ conflict: FileConflict, for row: Row) -> FileConflictChoice {
        let gate = ConflictDecisionGate()
        DispatchQueue.main.async {
            self.enqueueConflict(conflict, for: row, gate: gate)
        }
        return gate.wait()
    }

    /// 线程安全的一次性防重信号门，保证每个阻塞工作线程的信号量恰好被唤醒一次，防止取消/关窗时挂起。
    private final class ConflictDecisionGate: @unchecked Sendable {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private var resolved = false
        private var choice: FileConflictChoice = .cancel

        func resolve(_ value: FileConflictChoice) {
            lock.lock()
            let shouldSignal = !resolved
            if shouldSignal {
                resolved = true
                choice = value
            }
            lock.unlock()
            if shouldSignal {
                semaphore.signal()
            }
        }

        func wait() -> FileConflictChoice {
            semaphore.wait()
            lock.lock()
            let value = choice
            lock.unlock()
            return value
        }
    }

    static func conflictAlert(_ conflict: FileConflict) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = L("目标位置已有同名项目", "An Item with the Same Name Exists")
        alert.informativeText = "“\(conflict.destination.lastPathComponent)”\n\n" + conflict.destination.deletingLastPathComponent().path
        alert.addButton(withTitle: L("保留两份", "Keep Both"))
        let replace = alert.addButton(withTitle: L("替换", "Replace"))
        if #available(macOS 11.0, *) {
            replace.hasDestructiveAction = true
        }
        alert.addButton(withTitle: L("跳过", "Skip"))
        let cancel = alert.addButton(withTitle: L("取消传输", "Cancel Transfer"))
        cancel.keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = L("对此任务的其余冲突使用相同选择", "Apply to remaining conflicts in this transfer")
        return alert
    }

    private func enqueueConflict(_ conflict: FileConflict, for row: Row, gate: ConflictDecisionGate) {
        if row.control.isCancelled || window == nil {
            gate.resolve(.cancel)
            return
        }
        if let choice = row.conflictChoice {
            gate.resolve(choice)
            return
        }
        // 多任务并发冲突时统一串行排队展示，避免同时弹出多个 Sheet 造成回调遗失或死锁。
        pendingConflicts.append((conflict: conflict, row: row, gate: gate))
        presentNextConflictIfNeeded()
    }

    private func presentNextConflictIfNeeded() {
        guard activeConflict == nil else { return }
        while !pendingConflicts.isEmpty {
            let next = pendingConflicts.removeFirst()
            if next.row.control.isCancelled {
                next.gate.resolve(.cancel)
                continue
            }
            if let choice = next.row.conflictChoice {
                next.gate.resolve(choice)
                continue
            }
            guard let window else {
                next.gate.resolve(.cancel)
                continue
            }
            let alert = Self.conflictAlert(next.conflict)
            window.makeKeyAndOrderFront(nil)
            next.row.waitingForConflict = true
            activeConflict = (row: next.row, alert: alert, gate: next.gate)
            alert.beginSheetModal(for: window) { [weak self] response in
                guard let self else {
                    next.gate.resolve(.cancel)
                    return
                }
                next.row.waitingForConflict = false
                let choice: FileConflictChoice
                if next.row.control.isCancelled {
                    choice = .cancel
                } else {
                    switch response {
                    case .alertFirstButtonReturn: choice = .keepBoth
                    case .alertSecondButtonReturn: choice = .replace
                    case .alertThirdButtonReturn: choice = .skip
                    default: choice = .cancel
                    }
                    if alert.suppressionButton?.state == .on, choice != .cancel {
                        next.row.conflictChoice = choice
                    }
                }
                if self.activeConflict?.gate === next.gate {
                    self.activeConflict = nil
                }
                next.gate.resolve(choice)
                self.presentNextConflictIfNeeded()
            }
            return
        }
    }

    private func cancelConflicts(for row: Row) {
        // 先清理排队中属于该任务的冲突并立即唤醒工作线程。
        let remaining = pendingConflicts.filter { item in
            if item.row === row {
                item.gate.resolve(.cancel)
                return false
            }
            return true
        }
        pendingConflicts = remaining
        // 若该任务正持有当前活跃 Sheet，主动结束 Sheet 并释放信号量。
        if let active = activeConflict, active.row === row {
            active.row.waitingForConflict = false
            activeConflict = nil
            if let window, window.attachedSheet === active.alert.window {
                window.endSheet(active.alert.window, returnCode: .cancel)
            }
            active.gate.resolve(.cancel)
            presentNextConflictIfNeeded()
        }
    }

    func windowWillClose(_ notification: Notification) {
        // 传输窗关闭时关闭活跃冲突 Sheet 并释放所有排队信号量，防止后台线程挂起阻塞 Cmd+Q 退出。
        let queued = pendingConflicts
        pendingConflicts.removeAll()
        for item in queued {
            item.gate.resolve(.cancel)
        }
        if let active = activeConflict {
            active.row.waitingForConflict = false
            activeConflict = nil
            if let window, window.attachedSheet === active.alert.window {
                window.endSheet(active.alert.window, returnCode: .cancel)
            }
            active.gate.resolve(.cancel)
        }
    }
}
