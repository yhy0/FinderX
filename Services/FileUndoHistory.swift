import AppKit

@MainActor
final class FileUndoHistory {
    static let shared = FileUndoHistory()

    enum Kind {
        case move, rename

        var undoTitle: String {
            switch self {
            case .move: return L("撤销移动", "Undo Move")
            case .rename: return L("撤销重命名", "Undo Rename")
            }
        }
    }

    private struct Entry {
        let kind: Kind
        var changes: [FileChange]
    }

    private var history: [Entry] = []
    private var undoing = false

    var actionTitle: String? { undoing ? nil : history.last?.kind.undoTitle }

    func record(_ kind: Kind, changes: [FileChange]) {
        guard !changes.isEmpty else { return }
        history.append(Entry(kind: kind, changes: changes))
        if history.count > 30 { history.removeFirst() }
    }

    func undo(in owner: NSWindow?) {
        guard !undoing, let entry = history.popLast() else { return }
        let position = history.count
        undoing = true
        FileOperations.performMutation({
            switch entry.kind {
            case .rename:
                _ = try BatchRenamePlan.relocate(entry.changes)
                return ([FileChange](), [String]())
            case .move:
                return Self.undoMoves(entry.changes)
            }
        }, completion: { result in
            self.undoing = false
            switch result {
            case .success(let (remaining, messages)):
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

    private nonisolated static func undoMoves(_ changes: [FileChange]) -> ([FileChange], [String]) {
        var remaining: [FileChange] = []
        var messages: [String] = []
        let control = FileOperationCancellation()
        for change in changes.reversed() {
            do {
                _ = try FileTransfer.move(change.current, identity: change.identity, to: change.original,
                                          control: control, warning: { messages.append($0) }, progress: { _, _, _ in })
                for directory in [change.current.deletingLastPathComponent(), change.original.deletingLastPathComponent()] {
                    FileOperations.notifyChange(in: directory)
                }
            } catch {
                remaining.append(change)
                messages.append("\(change.original.lastPathComponent) · \(error.localizedDescription)")
            }
        }
        return (remaining.reversed(), messages)
    }

    private func showError(_ message: String, in owner: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = L("检查撤销结果", "Review Undo Results")
        alert.informativeText = message
        if let owner, owner.isVisible, owner.attachedSheet == nil {
            alert.beginSheetModal(for: owner, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }
}
