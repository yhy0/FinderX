import AppKit

@MainActor
final class TransferWindowController: NSWindowController {
    static let shared = TransferWindowController()
    // Passive reminders can check this without instantiating the transfer panel.
    private(set) static var hasActiveTransfers = false
    static let didBecomeIdle = Notification.Name("FinderX.TransferWindow.didBecomeIdle")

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
            control.cancel()
            cancel.isEnabled = false
            detail.stringValue = L("正在取消…", "Cancelling…")
        }

        func update(_ progress: FileTransferProgress) {
            guard !control.isCancelled else { return }
            let count = L("\(progress.processed)/\(total) 项", "\(progress.processed)/\(total) items")
            let bytes = FileItem.formattedSize(progress.bytes)
            let fraction: Double?
            let hudDetail: String
            if let total = progress.totalBytes, total > 0 {
                let size = FileItem.formattedSize(total)
                detail.stringValue = "\(count) · \(progress.currentFile) · \(bytes) / \(size)"
                meter.isIndeterminate = false
                let f = Double(progress.bytes) / Double(total)
                meter.fraction = f
                fraction = f
                hudDetail = "\(Int(round(f * 100)))% · \(bytes)"
            } else {
                detail.stringValue = "\(count) · \(progress.currentFile)"
                meter.isIndeterminate = true
                fraction = nil
                hudDetail = count
            }
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastHUDUpdateTime >= 0.10 {
                lastHUDUpdateTime = now
                DynamicIslandHUD.shared.showProgress(
                    id: hudActivityID,
                    symbol: "arrow.up.arrow.down.circle.fill",
                    title: title,
                    detail: hudDetail,
                    fraction: fraction,
                    accentColor: .controlAccentColor
                )
            }
        }

        func finish(_ result: Result<FileTransferReport, Error>) {
            finished = true
            cancel.isHidden = true
            meter.isIndeterminate = false

            let isSuccess: Bool
            if case .success = result {
                isSuccess = true
            } else {
                isSuccess = false
            }

            if isSuccess && !FinderMotion.shouldReduceMotion {
                meter.fraction = 1.0
                meter.wake()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                    self?.meter.isHidden = true
                }
            } else {
                meter.isHidden = true
            }

            let report: FileTransferReport
            var message: [String] = []
            switch result {
            case .success(let outcome):
                report = outcome
            case .failure(let error):
                let failure = error as? FileTransferFailure
                report = failure?.report ?? FileTransferReport()
                if failure?.isCancelled == true {
                    message.append(L("已取消。完成 \(report.destinations.count)/\(total) 项。", "Cancelled. Completed \(report.destinations.count)/\(total) items."))
                } else {
                    message.append(error.localizedDescription)
                    detail.textColor = .systemRed
                }
            }
            if message.isEmpty {
                message.append(L("已完成 \(report.destinations.count)/\(total) 项。", "Completed \(report.destinations.count)/\(total) items."))
            }
            if !report.skipped.isEmpty {
                message.append(L("已跳过 \(report.skipped.count) 项。", "Skipped \(report.skipped.count) items."))
                message.append(report.skipped.map(\.lastPathComponent).joined(separator: " · "))
            }
            message += report.cleanupWarnings
            detail.stringValue = message.joined(separator: "\n")
        }
    }

    private let list = NSStackView()
    private let empty = NSTextField(labelWithString: L("暂无传输任务", "No transfers"))
    private let auraView = SemanticAuraView()
    private var rows: [Row] = []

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
        let scroll = NSScrollView()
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
        rows.insert(row, at: 0)
        Self.hasActiveTransfers = rows.contains { !$0.finished }
        list.insertArrangedSubview(row, at: 0)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        auraView.setState(.running)
        prune()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self, weak row] in
            guard let self, let row, !row.finished, NSApp.isActive, self.window?.isVisible == false else { return }
            self.window?.orderFront(nil)
        }
    }

    func complete(_ row: Row, result: Result<FileTransferReport, Error>) {
        row.finish(result)
        prune()
        let hasActive = rows.contains { !$0.finished }
        let becameIdle = Self.hasActiveTransfers && !hasActive
        Self.hasActiveTransfers = hasActive
        if case .failure(let error) = result, (error as? FileTransferFailure)?.isCancelled != true {
            auraView.setState(.error)
            window?.orderFront(nil)
            DynamicIslandHUD.shared.finishProgress(
                id: row.hudActivityID,
                symbol: "exclamationmark.triangle.fill",
                title: L("传输失败", "Transfer Failed"),
                detail: error.localizedDescription,
                accentColor: .systemRed,
                duration: 2.6,
                allTransfersFinished: !hasActive
            )
        } else if hasActive {
            auraView.setState(.running)
        } else if case .failure = result {
            auraView.setState(.idle)
            DynamicIslandHUD.shared.finishProgress(
                id: row.hudActivityID,
                symbol: "xmark.circle.fill",
                title: L("已取消传输", "Transfer Cancelled"),
                detail: row.title,
                accentColor: .systemOrange,
                duration: 1.8,
                allTransfersFinished: true
            )
        } else {
            auraView.setState(.completed)
            DynamicIslandHUD.shared.finishProgress(
                id: row.hudActivityID,
                symbol: "checkmark.circle.fill",
                title: L("传输完成", "Transfer Complete"),
                detail: row.title,
                accentColor: .systemGreen,
                duration: 2.0,
                allTransfersFinished: true
            )
        }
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
        alert.beginSheetModal(for: window) { response in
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
