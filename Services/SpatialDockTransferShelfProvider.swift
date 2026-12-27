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
    private let readShelfCountdown: @MainActor () -> FileShelfCountdownState?
    private let usesLiveShelfClock: Bool
    private let openTransfer: @MainActor () -> Void
    private let openShelf: @MainActor () -> Void
    private let addShelfReferences: @MainActor ([URL]) -> Void
    private let containsShelfPath: @MainActor (String) -> Bool
    private var observers: [NSObjectProtocol] = []
    private var last: State?
    private var showsShelfCountdown = true
    private var countdownSubscription:(service:FileShelfService,token:UUID)?

    private struct State: Equatable {
        let transfer: TransferActivityState?
        let shelfCount: Int
        let shelfCountdown: FileShelfCountdownState?
    }

    init(center: NotificationCenter = .default,
         readTransfer: @escaping @MainActor () -> TransferActivityState? = { TransferWindowController.activitySnapshot },
         readShelfCount: (@MainActor () -> Int)? = nil,
         readShelfCountdown: (@MainActor () -> FileShelfCountdownState?)? = nil,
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
        self.readShelfCount = readShelfCount ?? { FileShelfService.shared.count }
        // Synthetic callers providing counts never read the user's real shelf.
        self.readShelfCountdown = readShelfCountdown ?? (readShelfCount == nil
            ? { FileShelfService.shared.countdownDisplayState() } : { nil })
        usesLiveShelfClock = readShelfCount == nil && readShelfCountdown == nil
        self.openTransfer = openTransfer
        self.openShelf = openShelf
        self.addShelfReferences = addShelfReferences
        self.containsShelfPath = containsShelfPath
    }

    deinit {
        for observer in observers { center.removeObserver(observer) }
        if let subscription=countdownSubscription {
            Task { @MainActor in subscription.service.endCountdownDisplay(subscription.token) }
        }
    }

    func start(showsShelfCountdown:Bool = true) {
        self.showsShelfCountdown=showsShelfCountdown
        if observers.isEmpty {
            for name in [TransferWindowController.activityDidChange, .fileShelfDidChange, .fileShelfCountdownDidTick] {
                observers.append(center.addObserver(forName:name,object:nil,queue:.main) { [weak self] note in
                    MainActor.assumeIsolated {
                        guard let self,!self.observers.isEmpty else { return }
                        self.publishIfChanged(countdownOnly:note.name == .fileShelfCountdownDidTick)
                    }
                })
            }
        }
        syncCountdownDemand()
        publishIfChanged()
    }

    private func syncCountdownDemand() {
        guard showsShelfCountdown,usesLiveShelfClock else { releaseCountdownDemand();return }
        let service=FileShelfService.shared
        if let existing=countdownSubscription,existing.service===service { return }
        releaseCountdownDemand()
        countdownSubscription=(service,service.beginCountdownDisplay())
    }

    private func releaseCountdownDemand() {
        guard let subscription=countdownSubscription else { return }
        countdownSubscription=nil
        subscription.service.endCountdownDisplay(subscription.token)
    }

    func stop() {
        guard !observers.isEmpty else { return }
        for observer in observers { center.removeObserver(observer) }
        observers.removeAll()
        releaseCountdownDemand()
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

    private func publishIfChanged(countdownOnly:Bool = false) {
        if countdownOnly && (!showsShelfCountdown || last == nil || last?.shelfCount == 0) { return }
        // The one-second display tick only reads the in-memory deadline.
        // Existing count/transfer snapshots are reused until their own events.
        let shelfCount=countdownOnly ? (last?.shelfCount ?? 0) : max(0,readShelfCount())
        let state = State(transfer:countdownOnly ? last?.transfer : readTransfer(),shelfCount:shelfCount,
                          shelfCountdown:showsShelfCountdown && shelfCount > 0 ? readShelfCountdown() : nil)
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
            let count=state.shelfCount
            let countLabel=L("\(count) 项","\(count) items")
            var headline=L("暂存架","File Shelf")
            var compact=countLabel
            var detail=countLabel
            var monospaced=false
            if let countdown=state.shelfCountdown {
                // Count stays with the heading, leaving the entire second row
                // for a legible real timer (including multi-hour lifetimes).
                headline=L("暂存架 · \(count)","Shelf · \(count)")
                switch countdown {
                case .keeping:
                    compact=L("长期","Keep")
                    detail=countLabel+" · "+L("永不自动清理","No auto-clear")
                case .pinned:
                    compact=L("已固定","Pinned")
                    detail=countLabel+" · "+L("全部已固定","All pinned")
                case .running(let remaining):
                    compact=FileShelfCountdownState.duration(remaining)
                    monospaced=true
                    detail=countLabel+" · "+L("\(compact) 后清理暂存","Clears in \(compact)")
                case .paused(let remaining):
                    headline=L("\(count) 项 · 暂停","\(count) · Paused")
                    compact=remaining.map(FileShelfCountdownState.duration) ?? L("已暂停","Paused")
                    monospaced=remaining != nil
                    detail=countLabel+" · "+L("倒计时暂停 \(compact)","Paused \(compact)")
                }
            }
            activities.append(.init(kind:.shelf,title:L("文件暂存架","File Shelf"),detail:detail,
                symbol:"tray.full.fill",active:true,shortLabel:headline,compactDetail:compact,compactDetailMonospaced:monospaced,
                shelfCountdownTone:state.shelfCountdown?.tone))
        }
        onChange?(activities)
    }
}
