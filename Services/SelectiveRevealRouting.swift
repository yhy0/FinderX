import AppKit
import CoreFoundation
import Security

/// NSFileViewer is a private preference, not a public Finder replacement API.
/// Keep the global preference native. Only opt-in, signed, regular third-party
/// applications with no existing override are candidates for a per-app override.
@MainActor
final class SelectiveRevealRouting {
    struct DomainSnapshot {
        let value: Any?
        let hasOtherOverride: Bool
        let isForced: Bool
    }

    struct DomainStore {
        let read: (String) -> DomainSnapshot?
        let write: (String, String?) -> Bool

        static let system = DomainStore(read: { id in
            let domain = id as CFString
            let key = "NSFileViewer" as CFString
            guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
                  CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) else { return nil }
            let value = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            let host = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
            let system = CFPreferencesCopyValue(key, domain, kCFPreferencesAnyUser, kCFPreferencesAnyHost)
            let systemHost = CFPreferencesCopyValue(key, domain, kCFPreferencesAnyUser, kCFPreferencesCurrentHost)
            return DomainSnapshot(value: value, hasOtherOverride: host != nil || system != nil || systemHost != nil,
                                  isForced: CFPreferencesAppValueIsForced(key, domain))
        }, write: { id, value in
            let domain = id as CFString
            CFPreferencesSetValue("NSFileViewer" as CFString, value.map { $0 as CFString }, domain,
                                  kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            return CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        })
    }

    struct Candidate: Sendable {
        let id: String
        let url: URL
        let regular: Bool

        static func validDomain(_ id: String, ownID: String) -> Bool {
            let lower = id.lowercased()
            return lower != ownID.lowercased() && !lower.hasPrefix("com.apple.") && lower != "com.apple"
                && id.utf8.count <= 255 && id.contains(".") && !id.hasPrefix(".") && !id.hasSuffix(".")
                && !id.contains("..") && id.unicodeScalars.allSatisfy {
                    (48...57).contains($0.value) || (65...90).contains($0.value) || (97...122).contains($0.value)
                        || $0 == "." || $0 == "-" || $0 == "_"
                }
        }

        static func unambiguousURL(_ urls: [URL]) -> URL? {
            let resolved = Set(urls.filter(\.isFileURL).map { $0.resolvingSymlinksInPath().standardizedFileURL })
            guard resolved.count == 1 else { return nil }
            return resolved.first
        }

        /// Only use regular app main bundles. Unknown, invalid, Apple, sandboxed,
        /// nested helper apps and system locations all fail closed to Finder.
        func isEligible(ownID: String) -> Bool {
            guard regular, Self.validDomain(id, ownID: ownID), url.isFileURL else { return false }
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            guard resolved.pathExtension.lowercased() == "app", !resolved.path.hasPrefix("/System/"),
                  !resolved.path.hasPrefix("/usr/"), !resolved.path.hasPrefix("/Library/"),
                  resolved.pathComponents.filter({ $0.lowercased().hasSuffix(".app") }).count == 1,
                  let bundle = Bundle(url: resolved), bundle.bundleIdentifier == id,
                  (bundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool) != true,
                  (bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool) != true else { return false }
            var signed: SecStaticCode?
            guard SecStaticCodeCreateWithPath(resolved as CFURL, [], &signed) == errSecSuccess, let signed,
                  SecStaticCodeCheckValidity(signed, SecCSFlags(rawValue: kSecCSBasicValidateOnly), nil) == errSecSuccess else { return false }
            var raw: CFDictionary?
            guard SecCodeCopySigningInformation(signed, SecCSFlags(rawValue: kSecCSSigningInformation), &raw) == errSecSuccess,
                  let info = raw as? [String: Any], info[kSecCodeInfoIdentifier as String] as? String == id else { return false }
            if let rawEntitlements = info[kSecCodeInfoEntitlementsDict as String] {
                guard let entitlements = rawEntitlements as? [String: Any] else { return false }
                if let sandbox = entitlements["com.apple.security.app-sandbox"] {
                    // Any value other than an explicit false is unsafe/unknown.
                    guard let value = sandbox as? Bool, !value else { return false }
                }
                if entitlements["com.apple.security.inherit"] != nil { return false }
            }
            return true
        }
    }

    static let statusDidChange = Notification.Name("FinderX.CompatibleRevealRoutingStatusDidChange")
    private static let stateKey = "FinderX.CompatibleRevealRouting"
    private let ownID: String
    private let defaults: UserDefaults
    private let store: DomainStore
    private let globalIsNative: () -> Bool
    private let observesApplications: Bool
    private(set) var enabled: Bool
    private(set) var managed: Set<String>
    private var relinquished: Set<String>
    private var generation = 0
    private var seenProcesses = Set<String>()
    private var observation: [NSObjectProtocol] = []
    private var pending: Task<Void, Never>?
    private var queued: [String: Candidate] = [:]

    init(ownID: String, defaults: UserDefaults, store: DomainStore, globalIsNative: @escaping () -> Bool,
         observesApplications: Bool = false) {
        self.ownID = ownID
        self.defaults = defaults
        self.store = store
        self.globalIsNative = globalIsNative
        self.observesApplications = observesApplications
        let state = defaults.dictionary(forKey: Self.stateKey) ?? [:]
        enabled = state["enabled"] as? Bool ?? false
        managed = Set((state["managed"] as? [String] ?? []).filter { Candidate.validDomain($0, ownID: ownID) })
        relinquished = Set((state["relinquished"] as? [String] ?? []).filter { Candidate.validDomain($0, ownID: ownID) })
    }

    @discardableResult
    private func save() -> Bool {
        defaults.set(["enabled": enabled, "managed": managed.sorted(), "relinquished": relinquished.sorted()], forKey: Self.stateKey)
        let saved = defaults.synchronize()
        if observesApplications {
            // Coalesce a launch batch into one lightweight status refresh.
            NotificationQueue.default.enqueue(Notification(name: Self.statusDidChange), postingStyle: .whenIdle,
                                              coalesceMask: .onName, forModes: nil)
        }
        return saved
    }

    /// Journal ownership before writing; never take ownership of preexisting
    /// values (even if they happen to equal our bundle ID).
    @discardableResult
    func apply(id: String, eligible: Bool) -> Bool {
        guard Candidate.validDomain(id, ownID: ownID) else { return true }
        guard enabled, globalIsNative(), eligible else { return release(id: id, relinquish: false) }
        guard !relinquished.contains(id) else { return true }
        guard let current = store.read(id) else { return false }
        if managed.contains(id) {
            guard current.value as? String == ownID else { return release(id: id, relinquish: true) }
            if current.hasOtherOverride || current.isForced { return release(id: id, relinquish: true) }
            return true
        }
        guard current.value == nil, !current.hasOtherOverride, !current.isForced else { return true }
        managed.insert(id)
        guard save() else { managed.remove(id); _ = save(); return false }
        // Recheck after persisting the journal, so an external setting observed
        // between reads is never replaced. CFPreferences has no atomic CAS.
        guard let latest = store.read(id), latest.value == nil, !latest.hasOtherOverride, !latest.isForced else {
            managed.remove(id); relinquished.insert(id); _ = save(); return false
        }
        let wrote = store.write(id, ownID)
        guard let verified = store.read(id) else { return false } // retain journal for retry
        if verified.value as? String == ownID { return wrote }
        managed.remove(id)
        if verified.value != nil { relinquished.insert(id) }
        _ = save()
        return false
    }

    @discardableResult
    private func release(id: String, relinquish: Bool) -> Bool {
        guard managed.contains(id) else { return true }
        guard let current = store.read(id) else { return false }
        if current.value as? String == ownID {
            guard !current.isForced else { return false }
            let wrote = store.write(id, nil)
            guard let verified = store.read(id), verified.value as? String != ownID else { return false }
            managed.remove(id)
            if relinquish || verified.value != nil { relinquished.insert(id) }
            let saved = save()
            return wrote && saved
        }
        managed.remove(id)
        if relinquish || current.value != nil { relinquished.insert(id) }
        return save()
    }

    /// Stop scheduling immediately on disable; pending asynchronous signature
    /// results from an older generation cannot re-create a removed override.
    func setEnabled(_ value: Bool) throws {
        if value {
            guard globalIsNative() else { throw RoutingError.globalNotNative }
            enabled = true
            guard save() else { enabled = false; _ = save(); throw RoutingError.persistence }
            start()
        } else {
            stopObserving()
            enabled = false
            let saved = save()
            let restored = restoreManaged()
            if managed.isEmpty { relinquished.removeAll(); _ = save() }
            guard saved && restored else { throw RoutingError.restoreIncomplete }
        }
    }

    func start() {
        guard enabled else {
            if !managed.isEmpty { _ = restoreManaged() }
            return
        }
        guard globalIsNative() else { suspendForGlobalConflict(); return }
        guard observesApplications, observation.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            observation.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated { self?.consider(app) }
            })
        }
        observation.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.seenProcesses = self.seenProcesses.filter { !$0.hasPrefix("\(app.processIdentifier):") }
            }
        })
        // Revalidate persisted ownership after app updates/removal, before
        // observing new candidates. Missing or uncertain installed apps release.
        for id in managed.sorted() {
            if let url = Candidate.unambiguousURL(NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id)) {
                queued[id] = Candidate(id: id, url: url, regular: true)
            } else { _ = release(id: id, relinquish: false) }
        }
        for app in NSWorkspace.shared.runningApplications { consider(app) }
        drain()
    }

    func stopObserving() {
        generation += 1
        pending?.cancel(); pending = nil
        queued.removeAll(); seenProcesses.removeAll()
        let center = NSWorkspace.shared.notificationCenter
        for token in observation { center.removeObserver(token) }
        observation.removeAll()
    }

    private func consider(_ app: NSRunningApplication) {
        guard enabled else { return }
        guard globalIsNative() else { suspendForGlobalConflict(); return }
        guard let id = app.bundleIdentifier, Candidate.validDomain(id, ownID: ownID) else { return }
        let processKey = "\(app.processIdentifier):\(id):\(app.launchDate?.timeIntervalSince1970 ?? 0)"
        guard seenProcesses.insert(processKey).inserted else { return }
        guard app.activationPolicy == .regular, let runningURL = app.bundleURL,
              let url = Candidate.unambiguousURL(NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id) + [runningURL]) else {
            // Supersede any in-flight older classification for the same ID.
            queued[id] = Candidate(id: id, url: app.bundleURL ?? URL(fileURLWithPath: "/"), regular: false)
            drain()
            return
        }
        queued[id] = Candidate(id: id, url: url, regular: true)
        drain()
    }

    private func drain() {
        guard pending == nil, enabled, !queued.isEmpty else { return }
        let batch = Array(queued.values); queued.removeAll()
        let epoch = generation
        let owner = ownID
        pending = Task { [weak self] in
            let worker = Task.detached(priority: .utility) {
                var result: [(String, Bool)] = []
                for candidate in batch {
                    guard !Task.isCancelled else { break }
                    result.append((candidate.id, candidate.isEligible(ownID: owner)))
                }
                return result
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, !Task.isCancelled, generation == epoch else { return }
            pending = nil
            if !globalIsNative() { suspendForGlobalConflict(); return }
            for (id, eligible) in result {
                // A newer launch with the same ID may be queued during validation.
                guard queued[id] == nil else { continue }
                if !apply(id: id, eligible: eligible) {
                    DebugLog.info("RevealRouting", "Could not verify an application preference; preserving recovery journal")
                }
            }
            drain()
        }
    }

    private func suspendForGlobalConflict() {
        // A separately installed viewer changed the global default. Do not fight
        // it or silently report that a stopped observer is still active.
        stopObserving()
        enabled = false
        _ = save()
        _ = restoreManaged()
    }

    @discardableResult
    private func restoreManaged() -> Bool {
        var complete = true
        for id in managed.sorted() { if !release(id: id, relinquish: false) { complete = false } }
        return complete
    }

    enum RoutingError: LocalizedError {
        case globalNotNative, persistence, restoreIncomplete
        var errorDescription: String? {
            switch self {
            case .globalNotNative: return L("请先恢复系统原生访达，再开启自动兼容定位。", "Restore native Finder before enabling compatible reveal routing.")
            case .persistence: return L("无法保存定位关联记录，已停止更改。", "Could not save the routing journal; changes stopped.")
            case .restoreIncomplete: return L("部分定位关联尚未恢复，请重试。已保留恢复记录。", "Some associations could not be restored. The recovery journal was kept; please retry.")
            }
        }
    }
}
