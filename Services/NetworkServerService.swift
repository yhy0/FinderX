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

    private var activeRequestID: AsyncRequestID?

    private init() {}

    // MARK: - Remote Volume Detection

    /// Returns `true` when `url` resides on a mounted network volume (SMB, WebDAV, NFS, AFP, FTP, etc.).
    nonisolated static func isRemoteVolume(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey])
        return values?.volumeIsLocal == false
    }

    // MARK: - Favorites & Recents

    var favoriteServers: [String] {
        AppStorage.favoriteServerURLs
    }

    var recentServers: [String] {
        AppStorage.recentServerURLs
    }

    func addFavorite(_ rawAddress: String) {
        let normalized = Self.canonicalDisplayString(rawAddress)
        guard !normalized.isEmpty else { return }
        var list = favoriteServers
        if !list.contains(normalized) {
            list.append(normalized)
            AppStorage.favoriteServerURLs = list
        }
    }

    func removeFavorite(_ address: String) {
        var list = favoriteServers
        list.removeAll { $0 == address }
        AppStorage.favoriteServerURLs = list
    }

    func recordRecent(_ rawAddress: String) {
        let normalized = Self.canonicalDisplayString(rawAddress)
        guard !normalized.isEmpty else { return }
        var list = recentServers.filter { $0 != normalized }
        list.insert(normalized, at: 0)
        if list.count > Self.maxRecentCount {
            list = Array(list.prefix(Self.maxRecentCount))
        }
        AppStorage.recentServerURLs = list
    }

    func clearRecents() {
        AppStorage.recentServerURLs = []
    }

    // MARK: - URL Parsing & Normalization

    static func canonicalDisplayString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("://") {
            return trimmed
        }
        return "smb://\(trimmed)"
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

    var isMounting: Bool { activeRequestID != nil }

    func cancelActiveMount() {
        guard let req = activeRequestID else { return }
        _ = NetFSMountURLCancel(req)
        activeRequestID = nil
    }

    func mount(rawAddress: String, completion: @escaping @MainActor (MountResult) -> Void) {
        cancelActiveMount()

        let url: URL
        switch Self.validateAndNormalize(rawAddress) {
        case .success(let validURL):
            url = validURL
        case .failure(let error):
            completion(.failed(error.localizedDescription))
            return
        }

        let displayString = url.absoluteString
        var requestID: AsyncRequestID?
        let status = NetFSMountURLAsync(
            url as CFURL,
            nil,
            nil,
            nil,
            nil,
            nil,
            &requestID,
            DispatchQueue.main
        ) { [weak self] mountStatus, _, mountpoints in
            Task { @MainActor [weak self] in
                self?.activeRequestID = nil
                if mountStatus == 0 {
                    self?.recordRecent(displayString)
                    let rawPaths = (mountpoints as? [String]) ?? []
                    let urls = rawPaths.map { URL(fileURLWithPath: $0).standardizedFileURL }
                    completion(.mounted(urls))
                } else if mountStatus == ECANCELED || mountStatus == -128 {
                    completion(.cancelled)
                } else {
                    completion(.failed(Self.describeMountError(mountStatus, url: url)))
                }
            }
        }

        if status != 0 {
            activeRequestID = nil
            completion(.failed(Self.describeMountError(status, url: url)))
        } else {
            activeRequestID = requestID
        }
    }

    private static func makeError(_ message: String) -> NSError {
        NSError(domain: "FinderX.NetworkServer", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func describeMountError(_ code: Int32, url: URL) -> String {
        let host = url.host ?? url.absoluteString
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
