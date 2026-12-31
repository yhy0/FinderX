import AppKit
import Darwin
import Foundation
import NetFS

/// Native macOS NetFS server mounting service (SMB, WebDAV, NFS, AFP, read-only FTP)
/// plus favorite/recent server persistence and remote-volume detection.
@MainActor
final class NetworkServerService {
    static let shared = NetworkServerService()

    static let supportedSchemes: Set<String> = ["smb", "cifs", "afp", "nfs", "http", "https", "ftp"]
    private static let maxRecentCount = 12

    enum MountResult {
        case mounted([URL])
        case cancelled
        case failed(String)
    }

    /// The adapter owns the native request handle; the service owns the logical request.
    /// Tests inject a synchronous or delayed fake without touching NetFS.
    struct MountStart {
        let status: Int32
        let cancel: (() -> Void)?
    }
    typealias Mounter = @MainActor (URL, @escaping @MainActor (Int32, [String]) -> Void) -> MountStart

    private let defaults: UserDefaults
    private let mounter: Mounter
    private var activeToken: UUID?
    private var cancelRequest: (() -> Void)?

    init(defaults: UserDefaults = AppStorage.defaults, mounter: Mounter? = nil) {
        self.defaults = defaults
        self.mounter = mounter ?? Self.startNativeMount
        // Migrate legacy URL userinfo when the service is first used in the actual app.
        // No migration takes place outside this initialization/read boundary.
        _ = sanitizedList(key: AppStorageKeys.favoriteServerURLs)
        _ = sanitizedList(key: AppStorageKeys.recentServerURLs, limit: Self.maxRecentCount)
        if !Self.volumeObserverInstalled {
            Self.volumeObserverInstalled = true
            let nc = NSWorkspace.shared.notificationCenter
            nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: nil) { _ in
                Self.invalidateRemoteVolumeCache()
            }
            nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: nil) { _ in
                Self.invalidateRemoteVolumeCache()
            }
        }
    }

    // MARK: - Remote Volume Detection

    private final class RemoteVolumeCache: @unchecked Sendable {
        static let shared = RemoteVolumeCache()
        private let lock = NSLock()
        private var remoteMounts: [String] = []
        private var lastRefreshAt: TimeInterval = -.infinity
        private let refreshTTL: TimeInterval = 15.0
        let cloudStoragePrefix: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage").standardizedFileURL.path
        let mobileDocumentsPrefix: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents").standardizedFileURL.path

        func currentRemoteMounts() -> [String] {
            let now = ProcessInfo.processInfo.systemUptime
            lock.lock()
            if now - lastRefreshAt < refreshTTL {
                let cached = remoteMounts
                lock.unlock()
                return cached
            }
            lock.unlock()

            let mounts = Self.readNonLocalMountPoints()
            lock.lock()
            remoteMounts = mounts
            lastRefreshAt = now
            lock.unlock()
            return mounts
        }

        func removeAll() {
            lock.lock()
            remoteMounts.removeAll()
            lastRefreshAt = -.infinity
            lock.unlock()
        }

        /// Reads kernel mount table with MNT_NOWAIT (zero network I/O) so SMB/NFS/AFP mounts
        /// outside /Volumes (e.g. QSpace's ~/Library/Containers/.../ServerConn/smb/...) are detected accurately.
        private static func readNonLocalMountPoints() -> [String] {
            let count = getfsstat(nil, 0, MNT_NOWAIT)
            guard count > 0 else { return [] }
            var stats = [Darwin.statfs](repeating: Darwin.statfs(), count: Int(count) + 8)
            let byteSize = Int32(stats.count * MemoryLayout<Darwin.statfs>.stride)
            let actual = getfsstat(&stats, byteSize, MNT_NOWAIT)
            guard actual > 0 else { return [] }
            var result: [String] = []
            result.reserveCapacity(Int(actual))
            for i in 0..<Int(actual) {
                let entry = stats[i]
                guard (entry.f_flags & UInt32(MNT_LOCAL)) == 0 else { continue }
                let mnt = withUnsafePointer(to: entry.f_mntonname) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
                }
                if !mnt.isEmpty, mnt != "/" {
                    result.append(mnt.hasSuffix("/") ? String(mnt.dropLast()) : mnt)
                }
            }
            return result
        }
    }

    private static var volumeObserverInstalled = false

    nonisolated static func invalidateRemoteVolumeCache() {
        RemoteVolumeCache.shared.removeAll()
    }

    /// Returns `true` when `url` resides inside a macOS FileProvider / CloudStorage / iCloud Drive directory.
    nonisolated static func isCloudManagedPath(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let cache = RemoteVolumeCache.shared
        func matches(_ path: String) -> Bool {
            path == cache.cloudStoragePrefix
                || path.hasPrefix(cache.cloudStoragePrefix + "/")
                || path == cache.mobileDocumentsPrefix
                || path.hasPrefix(cache.mobileDocumentsPrefix + "/")
        }
        let standardized = url.standardizedFileURL
        if matches(standardized.path) { return true }
        // iCloud "Desktop & Documents" exposes ~/Desktop and ~/Documents as links into
        // Mobile Documents; follow symlinks so those folders are treated as cloud paths.
        let resolved = standardized.resolvingSymlinksInPath().standardizedFileURL.path
        if resolved != standardized.path, matches(resolved) { return true }
        if isRemoteVolume(standardized) { return false }
        if let ubiquitous = try? standardized.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem,
           ubiquitous {
            return true
        }
        return false
    }

    /// Returns `true` when `url` resides on a mounted network volume (SMB, WebDAV, NFS, AFP, FTP, etc.),
    /// including custom mount points outside `/Volumes`.
    nonisolated static func isRemoteVolume(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let standardized = url.standardizedFileURL
        var path = standardized.path
        if !RemoteVolumeCache.shared.currentRemoteMounts().contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            // A symlink (e.g. a shortcut into an SMB share) lives on the local disk but
            // points at a remote volume; classify it by its resolved target.
            path = standardized.resolvingSymlinksInPath().standardizedFileURL.path
        }
        for mount in RemoteVolumeCache.shared.currentRemoteMounts() {
            if path == mount || path.hasPrefix(mount + "/") {
                return true
            }
        }
        return false
    }

    /// Returns `true` when `url` is the root directory of a mounted network volume.
    nonisolated static func isRemoteMountRoot(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.standardizedFileURL.path
        return RemoteVolumeCache.shared.currentRemoteMounts().contains(path)
    }

    // MARK: - Favorites & Recents

    var favoriteServers: [String] {
        sanitizedList(key: AppStorageKeys.favoriteServerURLs)
    }

    var recentServers: [String] {
        sanitizedList(key: AppStorageKeys.recentServerURLs, limit: Self.maxRecentCount)
    }

    private func sanitizedList(key: String, limit: Int? = nil) -> [String] {
        let original = defaults.stringArray(forKey: key) ?? []
        var seen = Set<String>()
        var safe = original.compactMap { raw -> String? in
            let address = Self.canonicalDisplayString(raw)
            return !address.isEmpty && seen.insert(address).inserted ? address : nil
        }
        if let limit { safe = Array(safe.prefix(limit)) }
        if safe != original { defaults.set(safe, forKey: key) }
        return safe
    }

    func addFavorite(_ rawAddress: String) {
        let normalized = Self.canonicalDisplayString(rawAddress)
        guard !normalized.isEmpty else { return }
        var list = favoriteServers
        if !list.contains(normalized) {
            list.append(normalized)
            defaults.set(list, forKey: AppStorageKeys.favoriteServerURLs)
        }
    }

    func removeFavorite(_ address: String) {
        let normalized = Self.canonicalDisplayString(address)
        var list = favoriteServers
        list.removeAll { $0 == normalized }
        defaults.set(list, forKey: AppStorageKeys.favoriteServerURLs)
    }

    func recordRecent(_ rawAddress: String) {
        let normalized = Self.canonicalDisplayString(rawAddress)
        guard !normalized.isEmpty else { return }
        var list = recentServers.filter { $0 != normalized }
        list.insert(normalized, at: 0)
        defaults.set(Array(list.prefix(Self.maxRecentCount)), forKey: AppStorageKeys.recentServerURLs)
    }

    func clearRecents() {
        defaults.set([String](), forKey: AppStorageKeys.recentServerURLs)
    }

    // MARK: - URL Parsing & Normalization

    /// Persist and present only the server location. Strip all userinfo as well as
    /// query/fragment values (which may contain credentials or WebDAV auth tokens).
    /// The unmodified URL is passed directly to NetFS only for the active mount.
    static func canonicalDisplayString(_ raw: String) -> String {
        guard case .success(let url) = validateAndNormalize(raw),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "" }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        return components.url?.absoluteString ?? ""
    }

    static func validateAndNormalize(_ raw: String) -> Result<URL, NSError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(makeError(L("请输入服务器地址。", "Please enter a server address.")))
        }

        let candidateString = trimmed.contains("://") ? trimmed : "smb://\(trimmed)"
        guard let url = URL(string: candidateString),
              let scheme = url.scheme?.lowercased(),
              let host = url.host, !host.isEmpty else {
            return .failure(makeError(L(
                "服务器地址格式无效，例如：smb://192.168.1.10/Share",
                "Invalid server address format, e.g. smb://192.168.1.10/Share"
            )))
        }

        if scheme == "sftp" || scheme == "ssh" || scheme == "ftps" {
            return .failure(makeError(L(
                "macOS 原生挂载暂不支持 \(scheme.uppercased()) 协议。请使用 SMB、WebDAV (http/https)、NFS、AFP 或只读 FTP。",
                "Native macOS mounting does not support \(scheme.uppercased()). Use SMB, WebDAV (http/https), NFS, AFP, or read-only FTP."
            )))
        }

        guard supportedSchemes.contains(scheme) else {
            return .failure(makeError(L(
                "不支持的协议“\(scheme)://”。支持 smb、afp、nfs、http/https (WebDAV) 与 ftp。",
                "Unsupported protocol “\(scheme)://”. Supported: smb, afp, nfs, http/https (WebDAV), and ftp."
            )))
        }

        return .success(url)
    }

    // MARK: - NetFS Mounting

    var isMounting: Bool { activeToken != nil }

    func cancelActiveMount() {
        // Retire ownership before invoking native cancellation: it may synchronously
        // trigger an adapter callback, and must never complete a replacement request.
        activeToken = nil
        let cancel = cancelRequest
        cancelRequest = nil
        cancel?()
    }

    func mount(rawAddress: String, completion: @escaping @MainActor (MountResult) -> Void) {
        cancelActiveMount()
        let url: URL
        switch Self.validateAndNormalize(rawAddress) {
        case .success(let validURL): url = validURL
        case .failure(let error):
            completion(.failed(error.localizedDescription))
            return
        }
        let display = Self.canonicalDisplayString(rawAddress)
        let token = UUID()
        activeToken = token
        var didFinish = false
        let started = mounter(url) { [weak self] status, paths in
            didFinish = true
            guard let self, self.activeToken == token else { return }
            self.activeToken = nil
            self.cancelRequest = nil
            if status == 0 {
                self.recordRecent(display)
                completion(.mounted(paths.map { URL(fileURLWithPath: $0).standardizedFileURL }))
            } else if status == ECANCELED || status == -128 {
                completion(.cancelled)
            } else {
                completion(.failed(Self.describeMountError(status, url: url)))
            }
        }
        // A fake/native adapter may finish before start returns, or a completion may
        // start a new request reentrantly. Do not install an already-retired handle.
        guard activeToken == token else {
            if !didFinish && started.status == 0 { started.cancel?() }
            return
        }
        if started.status != 0 {
            activeToken = nil
            cancelRequest = nil
            completion(.failed(Self.describeMountError(started.status, url: url)))
        } else {
            cancelRequest = started.cancel
        }
    }

    private static func startNativeMount(_ url: URL, completion: @escaping @MainActor (Int32, [String]) -> Void) -> MountStart {
        var requestID: AsyncRequestID?
        let status = NetFSMountURLAsync(
            url as CFURL, nil, nil, nil, nil, nil, &requestID, DispatchQueue.main
        ) { mountStatus, _, mountpoints in
            let paths = (mountpoints as? [String]) ?? []
            Task { @MainActor in completion(mountStatus, paths) }
        }
        let cancel = requestID.map { req in
            { _ = NetFSMountURLCancel(req) }
        }
        return MountStart(status: status, cancel: cancel)
    }

    private static func makeError(_ message: String) -> NSError {
        NSError(domain: "FinderX.NetworkServer", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func describeMountError(_ code: Int32, url: URL) -> String {
        let host = url.host ?? L("服务器", "server")
        switch code {
        case EHOSTUNREACH, ENETUNREACH, EHOSTDOWN:
            return L("无法连接到服务器“\(host)”，请检查网络或服务器是否在线。", "Cannot reach server “\(host)”. Check your network and verify the server is online.")
        case ECONNREFUSED:
            return L("服务器“\(host)”拒绝连接，请确认共享服务已开启且端口正确。", "Server “\(host)” refused the connection. Verify file sharing is enabled and the port is correct.")
        case ETIMEDOUT:
            return L("连接服务器“\(host)”超时。", "Timed out while connecting to “\(host)”.")
        case EACCES, EPERM, EAUTH:
            return L("认证失败或无权访问“\(host)”，请检查用户名与密码。", "Authentication failed or permission denied for “\(host)”. Check your username and password.")
        case ENOENT:
            return L("在服务器“\(host)”上找不到指定的共享目录。", "The requested share could not be found on “\(host)”.")
        default:
            let posix = String(cString: strerror(code))
            return L("连接“\(host)”失败（错误码 \(code)：\(posix)）。", "Failed to connect to “\(host)” (error \(code): \(posix)).")
        }
    }
}
