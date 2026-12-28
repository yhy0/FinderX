import AppKit
import Darwin
import Foundation

enum AirDropShareResult: Equatable {
    /// The system AirDrop sheet dismissed without reporting an error.
    /// AppKit invokes `didShareItems` even when the user closes/cancels the
    /// AirDrop sheet without selecting a recipient, so this does NOT guarantee
    /// that a transfer was initiated or accepted.
    case completed
    case cancelled
    case failed(String)

    init(error: Error) {
        if Self.isCancellation(error) {
            self = .cancelled
        } else {
            self = .failed((error as NSError).localizedDescription)
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
            return true
        }
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isCancellation(underlying)
        }
        return false
    }
}

/// A context menu targets the exact directory entries visible when it was
/// opened. Capture lstat identity once, then verify again just before handing
/// the URLs to the system chooser. For symlinks validate the resolved target
/// too; an AirDrop implementation may dereference them.
struct AirDropSelection {
    private struct Entry {
        let url: URL
        let identity: FileIdentity
        let resolvedTarget: URL?
        let targetIdentity: FileIdentity?
    }

    private let entries: [Entry]
    var urls: [URL] { entries.map(\.url) }

    init?(_ urls: [URL]) {
        guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return nil }
        var entries: [Entry] = []
        do {
            for url in urls {
                let info = try fileStatus(at: url)
                let identity = FileIdentity(info)
                if (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
                    let resolved = url.resolvingSymlinksInPath()
                    guard resolved != url else { return nil }
                    entries.append(Entry(url: url, identity: identity, resolvedTarget: resolved,
                                         targetIdentity: try FileIdentity(resolved)))
                } else {
                    entries.append(Entry(url: url, identity: identity, resolvedTarget: nil, targetIdentity: nil))
                }
            }
        } catch {
            return nil
        }
        self.entries = entries
    }

    func isCurrent() -> Bool {
        entries.allSatisfy { entry in
            guard (try? FileIdentity(entry.url)) == entry.identity else { return false }
            guard let target = entry.resolvedTarget, let identity = entry.targetIdentity else { return true }
            return entry.url.resolvingSymlinksInPath() == target && (try? FileIdentity(target)) == identity
        }
    }
}

/// The coordinator owns a share session until AppKit reports a terminal result.
/// Keeping the device chooser and completion in the system service means the
/// application never chooses a recipient or initiates a background transfer.
@MainActor
protocol AirDropSharingSession: AnyObject {
    func canShare(_ urls: [URL]) -> Bool
    func share(_ urls: [URL], from window: NSWindow?, completion: @escaping (AirDropShareResult) -> Void)
}

@MainActor
private final class NativeAirDropSharingSession: NSObject, AirDropSharingSession, NSSharingServiceDelegate {
    private let service: NSSharingService
    private weak var sourceWindow: NSWindow?
    private var completion: ((AirDropShareResult) -> Void)?

    init(service: NSSharingService) {
        self.service = service
        super.init()
    }

    func canShare(_ urls: [URL]) -> Bool {
        service.canPerform(withItems: urls)
    }

    func share(_ urls: [URL], from window: NSWindow?, completion: @escaping (AirDropShareResult) -> Void) {
        sourceWindow = window
        self.completion = completion
        service.delegate = self
        service.perform(withItems: urls)
    }

    func sharingService(_ sharingService: NSSharingService, sourceWindowForShareItems items: [Any], sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
        sourceWindow
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        finish(items.isEmpty ? .cancelled : .completed)
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        finish(AirDropShareResult(error: error))
    }

    private func finish(_ result: AirDropShareResult) {
        let callback = completion
        completion = nil
        service.delegate = nil
        callback?(result)
    }
}

@MainActor
final class AirDropCoordinator {
    enum Feedback: Equatable {
        case noSelection
        case unavailable
        case missingItems
        case started(String)
        case finished(AirDropShareResult, detail: String)
    }

    struct HUDNotification: Equatable {
        let symbol: String
        let title: String
        let detail: String?
        let accentColor: NSColor
        let duration: TimeInterval?
    }

    static let shared = AirDropCoordinator(
        makeSession: {
            NSSharingService(named: .sendViaAirDrop).map { NativeAirDropSharingSession(service: $0) }
        },
        feedback: { showHUD($0, in: $1) }
    )

    private let makeSession: () -> AirDropSharingSession?
    private let feedback: (Feedback, NSWindow?) -> Void
    private var activeSessions: [UUID: AirDropSharingSession] = [:]

    init(makeSession: @escaping () -> AirDropSharingSession?, feedback: @escaping (Feedback, NSWindow?) -> Void) {
        self.makeSession = makeSession
        self.feedback = feedback
    }

    func send(_ urls: [URL], from window: NSWindow?) {
        guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else {
            feedback(.noSelection, window)
            return
        }
        guard let selection = AirDropSelection(urls) else {
            feedback(.missingItems, window)
            return
        }
        send(selection, from: window)
    }

    func send(_ selection: AirDropSelection, from window: NSWindow?) {
        // Share service creation can take over 100ms cold. Defer it until
        // an explicit AirDrop action, never while building every context
        // menu. Even after capability probing, recheck the entire snapshot:
        // never silently send an item replaced or removed at the same path.
        guard selection.isCurrent() else {
            feedback(.missingItems, window)
            return
        }
        let urls = selection.urls
        guard let session = makeSession(), session.canShare(urls) else {
            feedback(.unavailable, window)
            return
        }
        guard selection.isCurrent() else {
            feedback(.missingItems, window)
            return
        }

        let detail = urls.count == 1 ? urls[0].lastPathComponent : L("共 \(urls.count) 项", "\(urls.count) items")
        let token = UUID()
        activeSessions[token] = session
        feedback(.started(detail), window)
        session.share(urls, from: window) { [weak self, weak window] result in
            guard let self, self.activeSessions.removeValue(forKey: token) != nil else { return }
            self.feedback(.finished(result, detail: detail), window)
        }
    }

    /// Maps coordinator feedback to an optional Dynamic Island HUD banner.
    /// Returns `nil` for `.finished(.completed, _)` because macOS's
    /// `NSSharingService(.sendViaAirDrop)` fires `didShareItems` even when the
    /// user dismisses or cancels the AirDrop sheet without sending, and the
    /// system AirDrop UI already presents actual delivery status.
    static func hudNotification(for event: Feedback) -> HUDNotification? {
        switch event {
        case .noSelection:
            return HUDNotification(
                symbol: "paperplane",
                title: L("请先选择文件", "Select Files First"),
                detail: nil,
                accentColor: .secondaryLabelColor,
                duration: nil
            )
        case .unavailable:
            return HUDNotification(
                symbol: "exclamationmark.triangle",
                title: L("隔空投送不可用", "AirDrop Unavailable"),
                detail: nil,
                accentColor: .systemOrange,
                duration: nil
            )
        case .missingItems:
            return HUDNotification(
                symbol: "exclamationmark.triangle",
                title: L("选择的项目已变化，请重新选择", "Selection Changed; Select Items Again"),
                detail: nil,
                accentColor: .systemOrange,
                duration: nil
            )
        case .started(let detail):
            return HUDNotification(
                symbol: "paperplane.fill",
                title: L("已打开隔空投送", "AirDrop Opened"),
                detail: detail,
                accentColor: .systemBlue,
                duration: 2.0
            )
        case .finished(.completed, _):
            return nil
        case .finished(.cancelled, _):
            return HUDNotification(
                symbol: "xmark.circle",
                title: L("已取消隔空投送", "AirDrop Cancelled"),
                detail: nil,
                accentColor: .secondaryLabelColor,
                duration: 2.0
            )
        case .finished(.failed(let message), _):
            return HUDNotification(
                symbol: "exclamationmark.triangle.fill",
                title: L("隔空投送失败", "AirDrop Failed"),
                detail: message,
                accentColor: .systemRed,
                duration: 2.4
            )
        }
    }

    private static func showHUD(_ event: Feedback, in window: NSWindow?) {
        // AirDrop errors must not disappear when the optional HUD is off.
        // The system chooser already owns successful/cancelled presentation.
        if !AppSettings.shared.dynamicIslandHUDEnabled {
            let warning: (title: String, message: String)?
            switch event {
            case .unavailable:
                warning = (L("隔空投送不可用", "AirDrop Unavailable"), L("系统暂时无法发送这些项目。请检查隔空投送设置后重试。", "The system cannot share these items right now. Check AirDrop settings and retry."))
            case .missingItems:
                warning = (L("选择的项目已变化", "Selection Changed"), L("项目已移除或被替换，请重新选择后重试。", "Items were removed or replaced. Select them again and retry."))
            case .finished(.failed(let message), _):
                warning = (L("隔空投送失败", "AirDrop Failed"), message)
            default:
                warning = nil
            }
            if let warning {
                AlertPresenter.showWarning(title: warning.title, message: warning.message, in: window?.isVisible == true ? window : nil)
            }
            return
        }
        guard let notification = hudNotification(for: event) else { return }
        if let duration = notification.duration {
            DynamicIslandHUD.shared.showStatus(
                symbol: notification.symbol,
                title: notification.title,
                detail: notification.detail,
                accentColor: notification.accentColor,
                duration: duration
            )
        } else {
            DynamicIslandHUD.shared.showStatus(
                symbol: notification.symbol,
                title: notification.title,
                detail: notification.detail,
                accentColor: notification.accentColor
            )
        }
    }
}
