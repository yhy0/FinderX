import Darwin
import Foundation

/// A finite inventory of shared tool caches and VM storage. Not a recursive scan,
/// not a daemon query, not a watcher. Configured paths are review-only unless
/// they coincide with the known default; an environment variable can name anything.
struct DeveloperToolInventoryEntry: Equatable, Sendable {
    enum Policy: Equatable, Sendable { case cache, configuredReview, containerData }
    let directory: DeveloperIndexCustomDirectory
    let name: String
    let policy: Policy

    var path: String { directory.path }
    var identity: DeveloperIndexIdentity { directory.identity }
    var title: String {
        switch policy {
        case .cache: return name
        case .configuredReview: return name + L(" · 需确认", " · Review")
        case .containerData: return name + L(" · 仅查看", " · Inspect only")
        }
    }
    func validatedURL() -> URL? { directory.validatedURL() }
    func exclusionURL() -> URL? { policy == .cache ? validatedURL() : nil }
}

enum DeveloperToolInventory {
    typealias Entry = DeveloperToolInventoryEntry

    /// Only read a small ordinary Go environment file at its standard location,
    /// without following a symlink, executing source code or importing a login shell.
    /// Extract path keys only; no proxy URLs, tokens or other values are retained.
    private static func goConfig(home: URL, environment: [String: String]) -> [String: String] {
        if environment["GOENV"] == "off" { return [:] }
        let standard = home.appendingPathComponent("Library/Application Support/go/env")
        let url: URL
        if let raw = environment["GOENV"], !raw.isEmpty {
            guard raw.hasPrefix("/") else { return [:] }
            url = URL(fileURLWithPath: raw).standardizedFileURL
        } else { url = standard }
        guard DeveloperIndexGuardScanner.isDescendant(url.path, of: home.path),
              url.resolvingSymlinksInPath().standardizedFileURL.path == url.path else { return [:] }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return [:] }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= 16_384,
              let data = try? handle.read(upToCount: 16_385), data.count <= 16_384,
              let string = String(data: data, encoding: .utf8) else { return [:] }
        let allowed: Set<String> = ["GOPATH", "GOCACHE", "GOMODCACHE"]
        var selected: [String: String] = [:]
        for line in string.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, allowed.contains(String(parts[0])) else { continue }
            selected[String(parts[0])] = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return selected
    }

    static func discover(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                         environment: [String: String] = ProcessInfo.processInfo.environment) -> [Entry] {
        let home = home.standardizedFileURL
        let go = goConfig(home: home, environment: environment)
        var entries: [Entry] = []
        var seen = Set<String>()
        func absolute(_ raw: String?) -> URL? {
            guard let raw, raw.hasPrefix("/"), !raw.contains("\n"), raw.utf8.count <= 4096 else { return nil }
            let url = URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
            // Arbitrary custom paths outside home are left to explicit folder selection.
            guard DeveloperIndexGuardScanner.isDescendant(url.path, of: home.path) else { return nil }
            return url
        }
        func add(_ url: URL, name: String, policy: Entry.Policy) {
            guard !seen.contains(url.path), DeveloperIndexGuardScanner.isDescendant(url.path, of: home.path),
                  let directory = DeveloperIndexCustomDirectory(url) else { return }
            seen.insert(url.path)
            entries.append(.init(directory: directory, name: name, policy: policy))
        }
        func cache(_ name: String, _ relative: String, configured: URL? = nil) {
            let standard = home.appendingPathComponent(relative, isDirectory: true).standardizedFileURL
            if let configured, configured.path != standard.path {
                add(configured, name: name, policy: .configuredReview)
            }
            add(standard, name: name, policy: .cache)
        }
        func from(_ key: String) -> URL? { absolute(environment[key]) }
        func goPath(_ key: String) -> URL? { absolute(environment[key] ?? go[key]) }
        let configuredGopath = (environment["GOPATH"] ?? go["GOPATH"])?.split(separator: ":").first.map(String.init)
        let mod = goPath("GOMODCACHE") ?? absolute(configuredGopath)?.appendingPathComponent("pkg/mod", isDirectory: true)
        cache(L("Go 模块依赖", "Go module cache"), "go/pkg/mod", configured: mod)
        cache(L("Go 编译缓存", "Go build cache"), "Library/Caches/go-build", configured: goPath("GOCACHE"))
        let xdg = from("XDG_CACHE_HOME")
        cache("pip", "Library/Caches/pip", configured: from("PIP_CACHE_DIR") ?? xdg?.appendingPathComponent("pip"))
        cache("uv", ".cache/uv", configured: from("UV_CACHE_DIR") ?? xdg?.appendingPathComponent("uv"))
        cache("npm", ".npm/_cacache", configured: (from("npm_config_cache") ?? from("NPM_CONFIG_CACHE"))?.appendingPathComponent("_cacache"))
        cache("pnpm store", "Library/pnpm/store", configured: from("PNPM_CONFIG_STORE_DIR"))
        cache("Yarn Classic", "Library/Caches/Yarn", configured: from("YARN_CACHE_FOLDER"))
        cache("Yarn", ".yarn/berry/cache")
        cache("NuGet", ".nuget/packages", configured: from("NUGET_PACKAGES"))
        cache("Composer", "Library/Caches/composer", configured: from("COMPOSER_CACHE_DIR"))
        let cargo = from("CARGO_HOME")
        cache(L("Cargo registry", "Cargo registry"), ".cargo/registry", configured: cargo?.appendingPathComponent("registry"))
        cache(L("Cargo Git 缓存", "Cargo Git cache"), ".cargo/git", configured: cargo?.appendingPathComponent("git"))
        cache(L("Maven 依赖库", "Maven local repository"), ".m2/repository")
        let gradle = from("GRADLE_USER_HOME")
        cache("Gradle", ".gradle/caches", configured: gradle?.appendingPathComponent("caches"))
        cache("Gradle wrapper", ".gradle/wrapper/dists", configured: gradle?.appendingPathComponent("wrapper/dists"))
        cache("Xcode DerivedData", "Library/Developer/Xcode/DerivedData")
        cache("Homebrew", "Library/Caches/Homebrew", configured: from("HOMEBREW_CACHE"))
        cache("Lima", "Library/Caches/lima")
        cache("Colima", "Library/Caches/colima", configured: from("COLIMA_CACHE_HOME"))
        // VM storage can contain databases, volumes and credentials. Never suggest
        // these rows for bulk exclusion/cleanup, and never traverse a mounted VM view.
        add(home.appendingPathComponent("Library/Containers/com.docker.docker/Data/vms"), name: "Docker VM", policy: .containerData)
        add(home.appendingPathComponent("Library/Group Containers/group.com.docker"), name: "Docker Desktop", policy: .containerData)
        add(home.appendingPathComponent("Library/Group Containers/HUAQ24HBR6.dev.orbstack/data"), name: "OrbStack", policy: .containerData)
        add(home.appendingPathComponent(".colima"), name: "Colima VM", policy: .containerData)
        add(home.appendingPathComponent(".lima"), name: "Lima VM", policy: .containerData)
        if let url = from("COLIMA_HOME") { add(url, name: "Colima VM", policy: .containerData) }
        if let url = from("LIMA_HOME") { add(url, name: "Lima VM", policy: .containerData) }
        return entries
    }
}
