import AppKit
import Foundation

/// Unified presentation helper for AppKit sheets/alerts and consistent Move-to-Trash workflows.
@MainActor
enum AlertPresenter {
    /// Presents an `NSAlert` as a sheet on `window` when available and idle; otherwise falls back to `runModal()`.
    static func present(
        _ alert: NSAlert,
        in window: NSWindow?,
        completion: ((NSApplication.ModalResponse) -> Void)? = nil
    ) {
        if let window, window.attachedSheet == nil {
            alert.beginSheetModal(for: window) { response in
                completion?(response)
            }
        } else {
            let response = alert.runModal()
            completion?(response)
        }
    }

    static func showWarning(title: String, message: String, in window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L("好", "OK"))
        present(alert, in: window)
    }

    static func showError(title: String, error: Error, in window: NSWindow?) {
        showWarning(title: title, message: error.localizedDescription, in: window)
    }

    static func showInfo(title: String, message: String, in window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L("好", "OK"))
        present(alert, in: window)
    }

    static func confirm(
        title: String,
        message: String,
        confirmTitle: String,
        cancelTitle: String = L("取消", "Cancel"),
        style: NSAlert.Style = .warning,
        in window: NSWindow?,
        onConfirm: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: cancelTitle)
        present(alert, in: window) { response in
            if response == .alertFirstButtonReturn {
                onConfirm()
            }
        }
    }

    /// Unified Move-to-Trash confirmation dialog that respects `AppSettings.shared.confirmBeforeTrash`
    /// unless `alwaysConfirm` is explicitly required (e.g. app uninstall or hidden dotfiles).
    static func confirmTrash(
        messageText: String,
        informativeText: String,
        in window: NSWindow?,
        alwaysConfirm: Bool = false,
        onConfirm: @escaping () -> Void
    ) {
        guard alwaysConfirm || AppSettings.shared.confirmBeforeTrash else {
            onConfirm()
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = messageText
        alert.informativeText = informativeText
        alert.addButton(withTitle: L("移到废纸篓", "Move to Trash"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        present(alert, in: window) { response in
            if response == .alertFirstButtonReturn {
                onConfirm()
            }
        }
    }

    struct TrashBatchItem {
        let id: String
        let url: URL
        let bytes: Int64
    }

    struct TrashBatchOutcome {
        let removedIDs: Set<String>
        let removedURLs: [URL]
        let removedBytes: Int64
        let errors: [String]
    }

    /// Moves a batch of items to Trash individually, collecting partial failures instead of silently swallowing errors,
    /// and accurately summing bytes only for items that were actually moved.
    static func moveBatchToTrash(_ items: [TrashBatchItem], in window: NSWindow?) -> TrashBatchOutcome {
        var removedIDs = Set<String>()
        var removedURLs: [URL] = []
        var removedBytes: Int64 = 0
        var errors: [String] = []

        for item in items {
            do {
                try FileOperations.moveToTrash(urls: [item.url])
                removedIDs.insert(item.id)
                removedURLs.append(item.url)
                removedBytes += max(0, item.bytes)
            } catch {
                errors.append("\(item.url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if !errors.isEmpty {
            showWarning(
                title: L("部分项目无法移到废纸篓", "Some Items Couldn’t Be Moved to Trash"),
                message: errors.prefix(5).joined(separator: "\n"),
                in: window
            )
        }

        return TrashBatchOutcome(
            removedIDs: removedIDs,
            removedURLs: removedURLs,
            removedBytes: removedBytes,
            errors: errors
        )
    }
}
