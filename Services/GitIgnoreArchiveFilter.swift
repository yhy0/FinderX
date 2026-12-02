import Foundation

/// Uses Git's wildcard and negation rules with an isolated Git directory. The
/// original work tree is only read, including when it is an ordinary folder.
final class GitIgnoreArchiveFilter {
    private let fm = FileManager.default
    private let scratch: URL
    private var git: URL?
    private var requiresExplicitEntries = false

    init(scratch: URL) { self.scratch = scratch }

    func entries(for sources: [URL], progress: Progress) throws -> [URL]? {
        var included: [URL] = []
        for source in sources {
            let root = workTreeRoot(for: source)
            var layer = [(url: source, hasRules: try hasAncestorRules(for: source, through: root))]
            while !layer.isEmpty {
                if progress.isCancelled { throw CocoaError(.userCancelled) }
                let withRules = layer.filter { $0.hasRules && $0.url.lastPathComponent != ".git" }.map(\.url)
                let ignored = try ignoredPaths(withRules, root: root)
                var next: [(url: URL, hasRules: Bool)] = []
                for (url, inheritedRules) in layer {
                    if url.lastPathComponent == ".git" {
                        requiresExplicitEntries = true
                        continue
                    }
                    if ignored.contains(relativePath(url, to: root)) { continue }
                    included.append(url)
                    let type = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard type.isDirectory == true, type.isSymbolicLink != true else { continue }
                    let localRules = try hasRules(in: url)
                    let children = try fm.contentsOfDirectory(
                        at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
                    )
                    next.append(contentsOf: children.map { ($0, inheritedRules || localRules) })
                }
                layer = next
            }
        }
        return requiresExplicitEntries ? included : nil
    }

    private func workTreeRoot(for source: URL) -> URL {
        var directory = source.deletingLastPathComponent()
        while directory.path != "/" {
            if fm.fileExists(atPath: directory.appendingPathComponent(".git").path) { return directory }
            directory.deleteLastPathComponent()
        }
        return source.deletingLastPathComponent()
    }

    private func hasAncestorRules(for source: URL, through root: URL) throws -> Bool {
        var directory = source.deletingLastPathComponent()
        while true {
            if try hasRules(in: directory) { return true }
            if directory.path == root.path { return false }
            directory.deleteLastPathComponent()
        }
    }

    private func hasRules(in directory: URL) throws -> Bool {
        let url = directory.appendingPathComponent(".gitignore")
        guard fm.fileExists(atPath: url.path) else { return false }
        let type = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard type.isRegularFile == true, type.isSymbolicLink != true else { return false }
        guard fm.isReadableFile(atPath: url.path) else { throw MatchError.rulesUnreadable(url.path) }
        requiresExplicitEntries = true
        return true
    }

    private func relativePath(_ url: URL, to root: URL) -> Data {
        let relative = url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
        return Data((relative.isEmpty ? "." : relative).utf8)
    }

    private func ignoredPaths(_ urls: [URL], root: URL) throws -> Set<Data> {
        guard !urls.isEmpty else { return [] }
        let repository = scratch.appendingPathComponent("ignore.git", isDirectory: true)
        if git == nil {
            guard let executable = gitExecutable() else { throw MatchError.gitMissing }
            let status = try run(executable, arguments: ["init", "--bare", "--template=", repository.path])
            guard status == 0 else { throw MatchError.gitMissing }
            git = executable
        }
        guard let git else { throw MatchError.gitMissing }
        let input = scratch.appendingPathComponent("ignore-input")
        let output = scratch.appendingPathComponent("ignore-output")
        let errors = scratch.appendingPathComponent("ignore-errors")
        var data = Data()
        for url in urls {
            data.append(relativePath(url, to: root))
            data.append(0)
        }
        try data.write(to: input)
        try Data().write(to: output)
        try Data().write(to: errors)
        let stdin = try FileHandle(forReadingFrom: input)
        let stdout = try FileHandle(forWritingTo: output)
        let stderr = try FileHandle(forWritingTo: errors)
        defer {
            try? stdin.close()
            try? stdout.close()
            try? stderr.close()
        }
        let status = try run(git, arguments: [
            "-C", root.path, "--git-dir=" + repository.path, "--work-tree=" + root.path,
            "-c", "core.excludesFile=/dev/null", "check-ignore", "--no-index", "-z", "--stdin"
        ], input: stdin, output: stdout, errors: stderr)
        guard status == 0 || status == 1, try Data(contentsOf: errors).isEmpty else {
            throw MatchError.matchFailed
        }
        return Set(try Data(contentsOf: output).split(separator: 0).map { Data($0) })
    }

    private func gitExecutable() -> URL? {
        let candidates = [
            "/opt/homebrew/bin/git", "/usr/local/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git"
        ]
        if let executable = candidates.first(where: fm.isExecutableFile(atPath:)) {
            return URL(fileURLWithPath: executable)
        }

        let selection = Process()
        selection.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        selection.arguments = ["-p"]
        selection.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        selection.standardOutput = pipe
        guard (try? selection.run()) != nil else { return nil }
        let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        selection.waitUntilExit()
        let gitPath = URL(fileURLWithPath: path).appendingPathComponent("usr/bin/git")
        return selection.terminationStatus == 0 && fm.isExecutableFile(atPath: gitPath.path) ? gitPath : nil
    }

    private func run(
        _ executable: URL, arguments: [String], input: FileHandle = .nullDevice,
        output: FileHandle = .nullDevice, errors: FileHandle = .nullDevice
    ) throws -> Int32 {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        env["GIT_CONFIG_NOSYSTEM"] = "1"
        env["GIT_CONFIG_GLOBAL"] = "/dev/null"
        env["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private enum MatchError: LocalizedError {
        case gitMissing, matchFailed, rulesUnreadable(String)

        var errorDescription: String? {
            switch self {
            case .gitMissing:
                return L("应用 .gitignore 规则需要安装 Git。", "Git is required to apply .gitignore rules.")
            case .matchFailed:
                return L("无法完成 .gitignore 匹配，未创建压缩包。", "Could not apply .gitignore rules. No archive was created.")
            case .rulesUnreadable(let path):
                return L("无法读取规则文件 \(path)。", "Could not read the rules file \(path).")
            }
        }
    }
}
