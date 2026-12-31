import AppKit

@MainActor
final class FileUndoHistory {
    static let shared = FileUndoHistory()

    enum Kind {
        case move, rename, trash

        var undoTitle: String {
            switch self {
            case .move: return L("撤销移动", "Undo Move")
            case .rename: return L("撤销重命名", "Undo Rename")
            case .trash: return L("撤销移到废纸篓", "Undo Move to Trash")
            }
        }

        var redoTitle: String {
            switch self {
            case .move: return L("重做移动", "Redo Move")
            case .rename: return L("重做重命名", "Redo Rename")
            case .trash: return L("重做移到废纸篓", "Redo Move to Trash")
            }
        }
    }

    private struct Entry {
        let id = UUID()
        let kind: Kind
        var changes: [FileChange]
    }

    /// 最近一次记录的撤销条目编号，供结果胶囊把「撤销」精确绑定到那一次操作。
    private(set) var latestEntryID: UUID?

    private var history: [Entry] = []
    private var redoHistory: [Entry] = []
    private var undoing = false

    var actionTitle: String? { undoing ? nil : history.last?.kind.undoTitle }
    var redoActionTitle: String? { undoing ? nil : redoHistory.last?.kind.redoTitle }

    func record(_ kind: Kind, changes: [FileChange]) {
        guard !changes.isEmpty else { return }
        let entry = Entry(kind: kind, changes: changes)
        history.append(entry)
        latestEntryID = entry.id
        redoHistory.removeAll()
        if history.count > 30 { history.removeFirst() }
    }

    /// 仅当该条目仍是撤销栈顶时才撤销，避免结果胶囊误撤销之后发生的另一次操作。
    func canUndo(entryID: UUID) -> Bool {
        !undoing && history.last?.id == entryID
    }

    @discardableResult
    func undo(entryID: UUID, in owner: NSWindow?) -> Bool {
        guard canUndo(entryID: entryID) else { return false }
        undo(in: owner)
        return true
    }

    func undo(in owner: NSWindow?) {
        guard !undoing, let entry = history.popLast() else { return }
        let position = history.count
        undoing = true
        FileOperations.performMutation({
            switch entry.kind {
            case .rename:
                _ = try BatchRenamePlan.relocate(entry.changes)
                let redoChanges = entry.changes.map { FileChange(original: $0.current, current: $0.original, identity: $0.identity) }
                return ([FileChange](), redoChanges, [String]())
            case .move, .trash:
                return Self.undoMoves(entry.changes)
            }
        }, completion: { result in
            self.undoing = false
            switch result {
            case .success(let (remaining, completed, messages)):
                if !completed.isEmpty {
                    let redoChanges: [FileChange] = entry.kind == .trash
                        ? completed
                        : completed.map { FileChange(original: $0.current, current: $0.original, identity: $0.identity) }
                    self.redoHistory.append(Entry(kind: entry.kind, changes: redoChanges))
                    if self.redoHistory.count > 30 { self.redoHistory.removeFirst() }
                    let detail = completed.count == 1
                        ? completed[0].original.lastPathComponent
                        : L("共 \(completed.count) 项", "\(completed.count) items")
                    DynamicIslandHUD.shared.showStatus(
                        symbol: "arrow.uturn.backward.circle.fill",
                        title: entry.kind.undoTitle,
                        detail: detail,
                        accentColor: .controlAccentColor
                    )
                }
                if !remaining.isEmpty {
                    self.history.insert(Entry(kind: entry.kind, changes: remaining), at: min(position, self.history.count))
                }
                if !messages.isEmpty { self.showError(messages.joined(separator: "\n"), in: owner) }
            case .failure(let error):
                self.history.insert(entry, at: min(position, self.history.count))
                self.showError(error.localizedDescription, in: owner)
            }
        })
    }

    func redo(in owner: NSWindow?) {
        guard !undoing, let entry = redoHistory.popLast() else { return }
        let position = redoHistory.count
        undoing = true
        FileOperations.performMutation({
            switch entry.kind {
            case .rename:
                _ = try BatchRenamePlan.relocate(entry.changes)
                let undoChanges = entry.changes.map { FileChange(original: $0.current, current: $0.original, identity: $0.identity) }
                return ([FileChange](), undoChanges, [String]())
            case .move:
                return Self.undoMoves(entry.changes)
            case .trash:
                let targets = entry.changes.map { FileRemovalTarget(url:$0.original,identity:$0.identity) }
                let report = FileOperations.remove(targets,mode:.trash)
                let completed = Set(report.completed)
                let remaining = entry.changes.filter { !completed.contains($0.original.standardizedFileURL) }
                return (remaining, report.trashChanges, report.needsReview ? [report.reviewText] : [])
            }
        }, completion: { result in
            self.undoing = false
            switch result {
            case .success(let (remaining, completed, messages)):
                if !completed.isEmpty {
                    let undoChanges: [FileChange] = entry.kind == .trash
                        ? completed
                        : completed.map { FileChange(original: $0.current, current: $0.original, identity: $0.identity) }
                    self.history.append(Entry(kind: entry.kind, changes: undoChanges))
                    if self.history.count > 30 { self.history.removeFirst() }
                    let detail = completed.count == 1
                        ? completed[0].current.lastPathComponent
                        : L("共 \(completed.count) 项", "\(completed.count) items")
                    DynamicIslandHUD.shared.showStatus(
                        symbol: "arrow.uturn.forward.circle.fill",
                        title: entry.kind.redoTitle,
                        detail: detail,
                        accentColor: .controlAccentColor
                    )
                }
                if !remaining.isEmpty {
                    self.redoHistory.insert(Entry(kind: entry.kind, changes: remaining), at: min(position, self.redoHistory.count))
                }
                if !messages.isEmpty { self.showError(messages.joined(separator: "\n"), in: owner) }
            case .failure(let error):
                self.redoHistory.insert(entry, at: min(position, self.redoHistory.count))
                self.showError(error.localizedDescription, in: owner)
            }
        })
    }

    private nonisolated static func undoMoves(_ changes: [FileChange]) -> ([FileChange], [FileChange], [String]) {
        var remaining: [FileChange] = []
        var completed: [FileChange] = []
        var messages: [String] = []
        let control = FileOperationCancellation()
        for change in changes.reversed() {
            do {
                _ = try FileTransfer.move(change.current, identity: change.identity, to: change.original,
                                          control: control, warning: { messages.append($0) }, progress: { _, _, _ in })
                completed.append(change)
                for directory in [change.current.deletingLastPathComponent(), change.original.deletingLastPathComponent()] {
                    FileOperations.notifyChange(in: directory)
                }
            } catch {
                remaining.append(change)
                messages.append("\(change.original.lastPathComponent) · \(error.localizedDescription)")
            }
        }
        return (remaining.reversed(), completed.reversed(), messages)
    }

    private func showError(_ message: String, in owner: NSWindow?) {
        let targetWindow = (owner?.isVisible == true) ? owner : nil
        AlertPresenter.showWarning(title: L("检查撤销结果", "Review Undo Results"), message: message, in: targetWindow)
    }
}
