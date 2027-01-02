import AppKit
import Foundation

/// Binary plist document behind System Settings › Menu Bar › "Allow in the Menu Bar".
/// Format is undocumented: an array alternating owner keys and entry dictionaries.
struct MenuBarExtrasSwitchDocument {
    struct Entry: Equatable {
        let owner: String
        let allowed: Bool
        let covers: Set<String>
    }

    private let raw: [Any]
    let entries: [Entry]

    init?(_ data: Data) {
        guard let list = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [Any],
              list.count.isMultiple(of: 2) else { return nil }
        var found: [Entry] = []
        for i in stride(from: 0, to: list.count, by: 2) {
            guard let owner = Self.bundleID(list[i]) else { continue }
            guard let value = list[i + 1] as? [String: Any],
                  let flag = value["isAllowed"] as? NSNumber,
                  CFGetTypeID(flag) == CFBooleanGetTypeID() else { return nil }
            let covers = (value["menuItemLocations"] as? [Any] ?? []).compactMap(Self.bundleID)
            found.append(Entry(owner: owner, allowed: flag.boolValue, covers: Set(covers).union([owner])))
        }
        guard Set(found.map(\.owner)).count == found.count else { return nil }
        raw = list
        entries = found
    }

    func owner(of bundleID: String) -> String? {
        if entries.contains(where: { $0.owner == bundleID }) { return bundleID }
        let hits = entries.filter { $0.covers.contains(bundleID) }
        return hits.count == 1 ? hits[0].owner : nil
    }

    func setting(_ changes: [String: Bool]) -> Data? {
        var out = raw
        for i in stride(from: 0, to: raw.count, by: 2) {
            guard let owner = Self.bundleID(raw[i]),
                  let on = changes[owner],
                  var value = raw[i + 1] as? [String: Any] else { continue }
            value["isAllowed"] = on
            out[i + 1] = value
        }
        return try? PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0)
    }

    private static func bundleID(_ any: Any) -> String? {
        guard let d = any as? [String: Any], d.count == 1,
              let b = d["bundle"] as? [String: Any],
              let id = b["_0"] as? String, !id.isEmpty else { return nil }
        return id
    }
}

/// Pure policy for which menu-bar extras Finder X may hide, and how the ledger restores.
enum MenuBarExtrasHidePolicy {
    /// Never hide Apple / system menu bar icons (Wi-Fi, battery, clock, Siri, input, Passwords, etc.).
    static func isProtectedSystemBundleID(_ bundleID: String) -> Bool {
        if bundleID.hasPrefix("com.apple.") { return true }
        // Extra safety for known system agents that might not always use com.apple.* in tests.
        let blocked: Set<String> = [
            "com.apple.controlcenter",
            "com.apple.systemuiserver",
            "com.apple.TextInputMenuAgent",
            "com.apple.TextInputUI.xpc.CursorUIViewService",
            "com.apple.Siri",
            "com.apple.Passwords"
        ]
        return blocked.contains(bundleID)
    }

    static func canHide(bundleID: String, selfBundleID: String?) -> Bool {
        guard !bundleID.isEmpty else { return false }
        if let selfBundleID, bundleID == selfBundleID { return false }
        if isProtectedSystemBundleID(bundleID) { return false }
        return true
    }

    static func hideTargets(
        from bundleIDs: [String],
        selfBundleID: String?
    ) -> Set<String> {
        Set(bundleIDs.filter { canHide(bundleID: $0, selfBundleID: selfBundleID) })
    }

    /// On launch, if the hide switch is OFF but the persisted ledger still has entries
    /// (for example after a crash or force-quit before `restoreAll()` could run),
    /// Finder X must recover and restore those icons so they never stay stuck hidden.
    static func shouldRecoverLedgerOnLaunch(hideSwitchEnabled: Bool, ledger: Set<String>) -> Bool {
        !hideSwitchEnabled && !ledger.isEmpty
    }

    /// Builds the isAllowed writes for one apply pass.
    /// - desiredHidden: owners we want off right now
    /// - ledger: owners we previously turned off
    /// - state: current isAllowed by owner
    /// Never turns back on a switch that is off and not in the ledger (user hid it themselves).
    static func plannedChanges(
        desiredHidden: Set<String>,
        ledger: Set<String>,
        state: [String: Bool]
    ) -> (changes: [String: Bool], ledgerAfterWrite: Set<String>, ledgerAfterSuccess: Set<String>) {
        var changes: [String: Bool] = [:]
        for owner in desiredHidden where state[owner] == true {
            changes[owner] = false
        }
        for owner in ledger.subtracting(desiredHidden) where state[owner] == false {
            changes[owner] = true
        }
        let turningOff = Set(changes.filter { !$0.value }.map(\.key))
        let ledgerAfterWrite = ledger.union(turningOff)
        // After a successful write: keep desiredHidden ∩ (still known), plus entries macOS dropped.
        let ledgerAfterSuccess = ledgerAfterWrite.filter { desiredHidden.contains($0) || state[$0] == nil }
        return (changes, ledgerAfterWrite, Set(ledgerAfterSuccess))
    }
}


/// Watches the running .app bundle so icons can be restored if the user moves Finder X to Trash.
@MainActor
final class MenuBarExtrasHomeWatcher {
    private var fd: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private let onLeft: () -> Void

    init(url: URL = Bundle.main.bundleURL, onLeft: @escaping () -> Void) {
        self.onLeft = onLeft
        fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let watched = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: watched,
            eventMask: [.rename, .delete, .link],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if Self.left(Self.path(watched)) {
                        self.onLeft()
                    }
                }
            }
        }
        source.resume()
        self.source = source
    }

    deinit {
        source?.cancel()
        if fd >= 0 { close(fd) }
    }

    private static func path(_ fd: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else { return nil }
        return String(cString: buffer)
    }

    static func left(_ path: String?) -> Bool {
        guard let path, FileManager.default.fileExists(atPath: path) else { return true }
        return path.contains("/.Trash/") || path.contains("/.Trashes/")
    }
}

/// Hides third-party menu bar extras by flipping undocumented Control Center switches.
/// Default is off. Never touches Apple system icons, never suppresses accessibility alerts,
/// and never restarts MenuBarAgent.
@MainActor
final class MenuBarExtrasHideController {
    static let shared = MenuBarExtrasHideController()

    static let preferencesFolder = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences")
    private static let preferencesFile = preferencesFolder
        .appendingPathComponent("group.com.apple.controlcenter.plist")
    private static let domain = preferencesFile.deletingPathExtension().path as CFString
    private static let trackedKey = "trackedApplications" as CFString

    private let defaults: UserDefaults
    private let selfBundleID: String?
    private var scopedFolder: URL?
    private var homeWatcher: MenuBarExtrasHomeWatcher?
    private(set) var lastErrorMessage: String?

    private enum Storage {
        static let ledger = "FinderX.menuBarExtrasHideLedger"
        static let folderBookmark = "FinderX.menuBarExtrasHideFolderBookmark"
    }

    private(set) var ledger: Set<String> {
        get { Set(defaults.stringArray(forKey: Storage.ledger) ?? []) }
        set {
            defaults.set(newValue.sorted(), forKey: Storage.ledger)
            defaults.synchronize()
        }
    }

    var isEnabled: Bool {
        get { AppSettings.shared.menuBarExtrasHideOriginalIcons }
        set { AppSettings.shared.menuBarExtrasHideOriginalIcons = newValue }
    }

    var hasFolderAccess: Bool {
        defaults.data(forKey: Storage.folderBookmark) != nil && readDocument() != nil
    }

    init(
        defaults: UserDefaults = .standard,
        selfBundleID: String? = Bundle.main.bundleIdentifier
    ) {
        self.defaults = defaults
        self.selfBundleID = selfBundleID
        if let data = defaults.data(forKey: Storage.folderBookmark) {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ), url.standardizedFileURL.path == Self.preferencesFolder.standardizedFileURL.path {
                if url.startAccessingSecurityScopedResource() {
                    scopedFolder = url
                }
                if stale { saveFolderBookmark(url) }
            }
        }
    }

    func startRemovalWatcher() {
        guard homeWatcher == nil else { return }
        homeWatcher = MenuBarExtrasHomeWatcher { [weak self] in
            _ = self?.restoreAll()
            self?.isEnabled = false
        }
    }

    /// Recovers icons left in the persisted ledger if a previous run crashed or was force-quit
    /// while the hide switch is currently off.
    @discardableResult
    func recoverLedgerOnLaunchIfNeeded(
        hideSwitchEnabled: Bool? = nil,
        restoreAction: (() -> Bool)? = nil
    ) -> Bool {
        let enabled = hideSwitchEnabled ?? isEnabled
        guard MenuBarExtrasHidePolicy.shouldRecoverLedgerOnLaunch(
            hideSwitchEnabled: enabled,
            ledger: ledger
        ) else {
            return false
        }
        return restoreAction?() ?? restoreAll()
    }

    func requestFolderAccess(completion: @escaping (Bool) -> Void) {
        // The open panel is modeless, but clicks inside it are outside Control Center.
        MenuBarExtrasModalGuard.begin()
        let panel = NSOpenPanel()
        panel.directoryURL = Self.preferencesFolder
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.message = L(
            "请选择 Control Center 偏好文件夹（已定位到正确位置），然后点“允许”。",
            "Select the Control Center preferences folder (already pointed correctly), then click Allow."
        )
        panel.prompt = L("允许", "Allow")
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] reply in
            MainActor.assumeIsolated {
                MenuBarExtrasModalGuard.end()
                guard let self else { return completion(false) }
                guard reply == .OK,
                      let url = panel.url,
                      url.standardizedFileURL.path == Self.preferencesFolder.standardizedFileURL.path else {
                    self.lastErrorMessage = L(
                        "未获得该文件夹访问权限，已保持开关关闭。",
                        "Folder access was not granted. The switch stays off."
                    )
                    completion(false)
                    return
                }
                self.saveFolderBookmark(url)
                if url.startAccessingSecurityScopedResource() {
                    self.scopedFolder = url
                }
                let ok = self.readDocument() != nil
                if !ok {
                    self.lastErrorMessage = L(
                        "无法读取菜单栏开关配置，已保持开关关闭。",
                        "Couldn’t read the menu bar switch list. The switch stays off."
                    )
                }
                completion(ok)
            }
        }
    }

    @discardableResult
    func enableHiding(bundleIDs: [String]) -> Bool {
        guard hasFolderAccess || readDocument() != nil else {
            lastErrorMessage = L(
                "需要先允许访问 Control Center 偏好文件夹。",
                "Allow access to the Control Center preferences folder first."
            )
            return false
        }
        let targets = MenuBarExtrasHidePolicy.hideTargets(from: bundleIDs, selfBundleID: selfBundleID)
        let ok = apply(hidden: targets)
        if !ok {
            lastErrorMessage = L(
                "macOS 拒绝写入菜单栏开关，已保持开关关闭。",
                "macOS refused to update menu bar switches. The switch stays off."
            )
        }
        return ok
    }

    @discardableResult
    func syncHidden(bundleIDs: [String]) -> Bool {
        guard isEnabled else { return restoreAll() }
        let targets = MenuBarExtrasHidePolicy.hideTargets(from: bundleIDs, selfBundleID: selfBundleID)
        return apply(hidden: targets)
    }

    @discardableResult
    func restoreAll() -> Bool {
        guard !ledger.isEmpty else { return true }
        return apply(hidden: [])
    }

    /// Temporarily shows one ledger-hidden icon so it can be pressed.
    @discardableResult
    func lend(_ bundleID: String, visible: Bool) -> Bool {
        guard let doc = readDocument(),
              let owner = doc.owner(of: bundleID),
              ledger.contains(owner) else { return false }
        return write([owner: visible], in: doc)
    }

    func isUserHidden(_ bundleID: String, in doc: MenuBarExtrasSwitchDocument?) -> Bool {
        guard let doc,
              let owner = doc.owner(of: bundleID),
              let entry = doc.entries.first(where: { $0.owner == owner }) else { return false }
        return !entry.allowed && !ledger.contains(owner)
    }

    func readDocument() -> MenuBarExtrasSwitchDocument? {
        guard CFPreferencesSynchronize(Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
              let value = CFPreferencesCopyValue(
                Self.trackedKey,
                Self.domain,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
              ) as? Data
        else { return nil }
        return MenuBarExtrasSwitchDocument(value)
    }

    // MARK: - Private

    private func saveFolderBookmark(_ url: URL) {
        if let data = try? url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            defaults.set(data, forKey: Storage.folderBookmark)
        }
    }

    @discardableResult
    private func apply(hidden: Set<String>) -> Bool {
        guard let doc = readDocument() else { return false }
        let me = selfBundleID ?? ""
        let want = Set(hidden.compactMap(doc.owner(of:))).filter {
            MenuBarExtrasHidePolicy.canHide(bundleID: $0, selfBundleID: me)
        }
        let state = Dictionary(uniqueKeysWithValues: doc.entries.map { ($0.owner, $0.allowed) })
        let plan = MenuBarExtrasHidePolicy.plannedChanges(
            desiredHidden: want,
            ledger: ledger,
            state: state
        )
        ledger = plan.ledgerAfterWrite
        guard write(plan.changes, in: doc) else { return false }
        ledger = plan.ledgerAfterSuccess
        lastErrorMessage = nil
        return true
    }

    private func write(_ changes: [String: Bool], in doc: MenuBarExtrasSwitchDocument) -> Bool {
        guard !changes.isEmpty else { return true }
        guard let data = doc.setting(changes) else { return false }
        CFPreferencesSetValue(
            Self.trackedKey,
            data as CFData,
            Self.domain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        guard CFPreferencesSynchronize(Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
              let after = readDocument() else { return false }
        return changes.allSatisfy { change in
            after.entries.first(where: { $0.owner == change.key })?.allowed == change.value
        }
    }
}
