import AppKit

/// Translates already-running Finder X services into Dock activities. The
/// source of truth stays with the transfer window and the file shelf. No
/// separate progress timer, directory scanner, clipboard read or file list.
@MainActor
final class SpatialDockTransferShelfProvider {
    var onChange: (([SpatialDockActivitySnapshot]) -> Void)?

    private let center: NotificationCenter
    private let readTransfer: @MainActor () -> TransferActivityState?
    private let readShelfCount: @MainActor () -> Int
    private let openTransfer: @MainActor () -> Void
    private let openShelf: @MainActor () -> Void
    private let addShelfReferences: @MainActor ([URL]) -> Void
    private let containsShelfPath: @MainActor (String) -> Bool
    private var observers: [NSObjectProtocol] = []
    private var last: State?

    private struct State: Equatable {
        let transfer: TransferActivityState?
        let shelfCount: Int
    }

    init(center: NotificationCenter = .default,
         readTransfer: @escaping @MainActor () -> TransferActivityState? = { TransferWindowController.activitySnapshot },
         readShelfCount: @escaping @MainActor () -> Int = { FileShelfService.shared.count },
         openTransfer: @escaping @MainActor () -> Void = {
             NSApp.activate(ignoringOtherApps: true)
             TransferWindowController.shared.showWindow(nil)
             TransferWindowController.shared.window?.makeKeyAndOrderFront(nil)
         },
         openShelf: @escaping @MainActor () -> Void = { FileShelfController.shared.show() },
         addShelfReferences: @escaping @MainActor ([URL]) -> Void = { FileShelfService.shared.add(urls: $0) },
         containsShelfPath: @escaping @MainActor (String) -> Bool = { FileShelfService.shared.indexForPath($0) != nil }) {
        self.center = center
        self.readTransfer = readTransfer
        self.readShelfCount = readShelfCount
        self.openTransfer = openTransfer
        self.openShelf = openShelf
        self.addShelfReferences = addShelfReferences
        self.containsShelfPath = containsShelfPath
    }

    deinit {
        for observer in observers { center.removeObserver(observer) }
    }

    func start() {
        guard observers.isEmpty else { return }
        for name in [TransferWindowController.activityDidChange, .fileShelfDidChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.observers.isEmpty else { return }
                    self.publishIfChanged()
                }
            })
        }
        publishIfChanged()
    }

    func stop() {
        guard !observers.isEmpty else { return }
        for observer in observers { center.removeObserver(observer) }
        observers.removeAll()
        last = nil
        onChange?([])
    }

    func open(_ kind: SpatialDockActivityKind) {
        switch kind {
        case .transfer: openTransfer()
        case .shelf: openShelf()
        default: break
        }
    }

    /// An explicit drop onto the Dock shelf is the same temporary path
    /// reference as a shelf drop. Never copy, move or delete a dropped file,
    /// nor clear its Finder X clipboard state. A valid already-staged path
    /// counts as accepted, matching the existing shelf's drop behavior.
    @discardableResult
    func acceptFiles(_ urls: [URL]) -> Bool {
        var seen = Set<String>()
        let valid = urls.filter(\.isFileURL).map(\.standardizedFileURL).filter {
            seen.insert($0.path).inserted && FileManager.default.fileExists(atPath: $0.path)
        }
        guard !valid.isEmpty else { return false }
        addShelfReferences(valid)
        return valid.contains { containsShelfPath($0.path) }
    }

    private func publishIfChanged() {
        let state = State(transfer: readTransfer(), shelfCount: max(0, readShelfCount()))
        guard state != last else { return }
        last = state
        var activities: [SpatialDockActivitySnapshot] = []
        if let transfer = state.transfer, transfer.activeCount > 0 {
            let summary: String
            let shortLabel: String
            let percent: Double?
            let compactDetail: String?
            if transfer.cancelling {
                summary = L("正在取消…", "Cancelling…")
                shortLabel = L("取消中", "Cancelling")
                percent = nil
                compactDetail = L("等待完成","Please wait")
            } else if transfer.waitingForConflict {
                summary = L("等待处理冲突", "Resolve conflict")
                shortLabel = L("处理冲突", "Conflict")
                percent = nil
                compactDetail = L("需要处理","Resolve")
            } else if let value = transfer.currentFilePercent {
                let clamped = min(100, max(0, value))
                // FileTransferProgress.totalBytes is per current regular
                // file, not an aggregate across a directory or request.
                // Label it explicitly rather than claiming total progress.
                summary = L("当前文件 \(clamped)%", "Current file \(clamped)%")
                shortLabel = L("当前文件", "This file")
                percent = Double(clamped) / 100
                compactDetail = nil // The shared pill shows the real percentage.
            } else if transfer.total > 0 {
                summary = L("\(transfer.processed)/\(transfer.total) 项", "\(transfer.processed)/\(transfer.total) items")
                shortLabel = "\(transfer.processed)/\(transfer.total)"
                percent = nil
                compactDetail = L("文件传输","Items")
            } else {
                summary = L("正在传输", "Transferring")
                shortLabel = L("传输中", "Transfer")
                percent = nil
                compactDetail = L("进行中","Working")
            }
            let detail = transfer.activeCount > 1
                ? L("\(transfer.activeCount) 个任务", "\(transfer.activeCount) transfers") + " · " + summary
                : summary
            activities.append(SpatialDockActivitySnapshot(kind: .transfer,
                title: L("文件传输", "File Transfers"), detail: detail,
                symbol: "arrow.up.arrow.down.circle.fill", progress: percent,
                active: true, urgency: transfer.waitingForConflict && !transfer.cancelling,
                shortLabel: shortLabel, compactDetail:compactDetail))
        }
        if state.shelfCount > 0 {
            activities.append(SpatialDockActivitySnapshot(kind: .shelf,
                title: L("文件暂存架", "File Shelf"),
                detail: L("\(state.shelfCount) 项", "\(state.shelfCount) items"),
                symbol: "tray.full.fill", active: true,shortLabel:L("暂存架","File Shelf"),
                compactDetail:L("\(state.shelfCount) 项","\(state.shelfCount) items")))
        }
        onChange?(activities)
    }
}
