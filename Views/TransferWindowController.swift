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
}

@MainActor
private func transferCounts(completed: Int, requested: Int, skipped: Int, unfinished: Int, warnings: Int) -> String {
    var parts = [L("已完成 \(completed)/\(requested) 项", "Completed \(completed)/\(requested) items")]
    if skipped > 0 { parts.append(L("跳过 \(skipped) 项", "\(skipped) skipped")) }
    if unfinished > 0 { parts.append(L("未完成 \(unfinished) 项", "\(unfinished) unfinished")) }
    if warnings > 0 { parts.append(L("\(warnings) 项警告", "\(warnings) warnings")) }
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

@MainActor
final class TransferWindowController: NSWindowController {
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

        init(request: FileTransferRequest) {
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
            heading.toolTip = request.destination.path
            heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let header = NSStackView(views: [heading, cancel])
            cancel.bezelStyle = .rounded
            cancel.target = self
            cancel.action = #selector(cancelTransfer)
            cancel.setContentHuggingPriority(.required, for: .horizontal)

            detail.stringValue = L("等待开始…", "Queued…")
            detail.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            detail.textColor = .secondaryLabelColor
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

        func restoreProgressHUD() {
            guard !finished else { return }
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
            detail.textColor = outcome.kind == .complete ? .secondaryLabelColor : outcome.kind.accent
            detail.stringValue = message.joined(separator: "\n")
        }
    }

    private let list = NSStackView()
    private let empty = NSTextField(labelWithString: L("暂无传输任务", "No transfers"))
    private let auraView = SemanticAuraView()
    private var rows: [Row] = []
    private var batchOutcome = TransferBatchOutcome()

    private init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 270),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = L("文件传输", "File Transfers")
        panel.minSize = NSSize(width: 380, height: 200)
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.center()
        super.init(window: panel)

        let root = NSView()
        let scroll = GlassScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let document = NSView()
        scroll.documentView = document

        auraView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)
        root.addSubview(auraView)
        panel.contentView = root

        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 16
        list.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(list)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            auraView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            auraView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            auraView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            auraView.heightAnchor.constraint(equalToConstant: 54),

            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            list.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 16),
            list.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -16),
            list.topAnchor.constraint(equalTo: document.topAnchor, constant: 16),
            list.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -16)
        ])
        empty.textColor = .secondaryLabelColor
        list.addArrangedSubview(empty)
    }

    required init?(coder: NSCoder) { nil }

    func add(_ row: Row) {
        empty.isHidden = true
        // New burst; previously retained rows remain inspectable but do not
        // contaminate the next batch's completion receipt.
        if !Self.hasActiveTransfers { batchOutcome = TransferBatchOutcome() }
        rows.insert(row, at: 0)
        Self.hasActiveTransfers = rows.contains { !$0.finished }
        list.insertArrangedSubview(row, at: 0)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        auraView.setState(.running)
        prune()
        NotificationCenter.default.post(name: Self.activityDidChange, object: self)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self, weak row] in
            guard let self, let row, !row.finished, NSApp.isActive, self.window?.isVisible == false else { return }
            self.window?.orderFront(nil)
        }
    }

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
    }

    nonisolated func resolve(_ conflict: FileConflict, for row: Row) -> FileConflictChoice {
        let response = DispatchSemaphore(value: 0)
        let decision = ConflictResponse()
        DispatchQueue.main.async {
            self.present(conflict, for: row) {
                decision.choice = $0
                response.signal()
            }
        }
        response.wait()
        return decision.choice
    }

    private final class ConflictResponse: @unchecked Sendable {
        var choice = FileConflictChoice.cancel
    }

    private func present(_ conflict: FileConflict, for row: Row, answer: @escaping (FileConflictChoice) -> Void) {
        guard !row.control.isCancelled, let window else {
            answer(.cancel)
            return
        }
        if let choice = row.conflictChoice {
            answer(choice)
            return
        }

        let alert = NSAlert()
        alert.messageText = L("已存在“\(conflict.destination.lastPathComponent)”", "“\(conflict.destination.lastPathComponent)” already exists")
        alert.informativeText = conflict.destination.deletingLastPathComponent().path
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
        window.makeKeyAndOrderFront(nil)
        row.waitingForConflict = true
        alert.beginSheetModal(for: window) { response in
            row.waitingForConflict = false
            let choice: FileConflictChoice
            switch response {
            case .alertFirstButtonReturn: choice = .keepBoth
            case .alertSecondButtonReturn: choice = .replace
            case .alertThirdButtonReturn: choice = .skip
            default: choice = .cancel
            }
            if alert.suppressionButton?.state == .on, choice != .cancel { row.conflictChoice = choice }
            answer(choice)
        }
    }
}
