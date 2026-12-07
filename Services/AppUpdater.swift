import AppKit

@MainActor
final class AppUpdater {
    static let shared = AppUpdater()
    static let didChange = Notification.Name("FinderX.AppUpdaterDidChange")

    enum Status {
        case idle, checking, upToDate, available
        case failed(String)

        var title: String {
            switch self {
            case .idle: return L("尚未检查更新", "Updates not yet checked")
            case .checking: return L("正在检查 GitHub 发布…", "Checking GitHub Releases…")
            case .upToDate: return L("当前版本已是最新", "You’re up to date")
            case .available: return L("有新版本可用", "An update is available")
            case .failed(let message): return message
            }
        }

        var isBusy: Bool {
            if case .checking = self { return true }
            return false
        }
    }

    private let defaults = AppStorage.defaults
    private let checkKey = AppStorageKeys.checkForUpdatesAutomatically
    private let remindedTagKey = AppStorageKeys.lastRemindedRelease
    private var nextCheck: Date = .distantPast
    private var timer: Timer?

    private(set) var lastChecked: Date?
    private(set) var latestRelease: FinderXRelease?
    var release: FinderXRelease? {
        guard let result = latestRelease, let remote = result.version,
              let local = ReleaseVersion(currentVersion), remote > local else { return nil }
        return result
    }
    private(set) var status: Status = .idle {
        didSet { NotificationCenter.default.post(name: Self.didChange, object: self) }
    }

    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    var automaticallyChecks: Bool {
        get { defaults.object(forKey: checkKey) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: checkKey)
            if newValue { checkIfDue() }
        }
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { _ in
            Task { @MainActor in AppUpdater.shared.checkIfDue() }
        }
        checkIfDue()
    }

    func checkIfDue() {
        guard automaticallyChecks else { return }
        if Date() >= nextCheck { check(manually: false) }
        else { remindIfNeeded() }
    }

    func check(manually: Bool = true) {
        guard !status.isBusy else { return }
        status = .checking
        nextCheck = Date().addingTimeInterval(60 * 60)
        Task {
            do {
                let result = try await GitHubReleases.latest()
                lastChecked = Date()
                nextCheck = Date().addingTimeInterval(24 * 60 * 60)
                latestRelease = result
                if release != nil {
                    status = .available
                    if !manually { remindIfNeeded() }
                } else {
                    status = .upToDate
                }
            } catch {
                status = .failed(L("检查更新失败，请稍后重试。", "Couldn’t check for updates. Try again later."))
            }
        }
    }

    func shutdown() {
        timer?.invalidate()
        timer = nil
    }

    private func remindIfNeeded() {
        guard case .available = status, let release, NSApp.isActive,
              defaults.string(forKey: remindedTagKey) != release.tag_name,
              let window = NSApp.mainWindow, window.attachedSheet == nil else { return }

        defaults.set(release.tag_name, forKey: remindedTagKey)
        let alert = NSAlert()
        let tag = release.tag_name
        alert.messageText = L("Finder X \(tag) 已发布", "Finder X \(tag) is available")
        alert.informativeText = L("在「关于」中可以查看更新内容。", "Open About to see what’s new.")
        alert.addButton(withTitle: L("查看更新", "View Update"))
        alert.addButton(withTitle: L("稍后", "Later"))
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { SettingsWindowController.shared.showAbout() }
        }
    }
}
