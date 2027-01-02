import AppKit
import Foundation

/// Maintains a draggable "Active Folders" directory whose contents are symlinks to
/// every folder currently open in Finder X tabs / workspaces / single-pane windows.
/// Symlinks never copy file contents. Cleanup removes only symlinks we manage.
@MainActor
final class ActiveFoldersService {
    static let shared = ActiveFoldersService()

    nonisolated static let markerFileName = ".finderx-active-folders"
    nonisolated static let managedFolderName = "活动文件夹"
    nonisolated static let syncInterval: TimeInterval = 1.5

    private var timer: Timer?
    private var lastSignature = ""
    private let fileManager = FileManager.default

    private init() {}

    /// ~/Library/Application Support/FinderX/活动文件夹
    nonisolated static func rootDirectoryURL(fileManager: FileManager = .default) -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support
            .appendingPathComponent("FinderX", isDirectory: true)
            .appendingPathComponent(managedFolderName, isDirectory: true)
    }

    var rootURL: URL { Self.rootDirectoryURL(fileManager: fileManager) }

    func syncRunningState() {
        if AppSettings.shared.activeFoldersEnabled {
            start()
        } else {
            stop(cleanupManagedSymlinks: true)
        }
    }

    func start() {
        ensureRootDirectory()
        syncNow(force: true)
        guard timer == nil else { return }
        let t = Timer(timeInterval: Self.syncInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.syncNow(force: false)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop(cleanupManagedSymlinks: Bool) {
        timer?.invalidate()
        timer = nil
        lastSignature = ""
        if cleanupManagedSymlinks {
            removeManagedSymlinks(in: rootURL)
        }
    }

    @discardableResult
    func syncNow(force: Bool, openDirectories: [URL]? = nil) -> Bool {
        guard AppSettings.shared.activeFoldersEnabled else { return false }
        let urls = (openDirectories ?? AppDelegate.shared?.openWorkspaceDirectoryURLs() ?? [])
            .map { $0.standardizedFileURL }
        let signature = urls.map(\.path).joined(separator: "\n")
        if !force, signature == lastSignature { return false }
        lastSignature = signature
        ensureRootDirectory()
        applySync(openDirectories: urls, in: rootURL)
        return true
    }

    func revealInFinder() {
        ensureRootDirectory()
        NSWorkspace.shared.activateFileViewerSelecting([rootURL])
    }

    // MARK: - Pure planning helpers (testable)

    nonisolated static func sanitizedLinkName(_ raw: String) -> String {
        let replaced = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return replaced.isEmpty ? "Folder" : replaced
    }

    /// When two open folders share the same last path component, disambiguate with the parent folder name.
    nonisolated static func plannedSymlinks(for urls: [URL]) -> [(name: String, destination: URL)] {
        let standardized = urls.map { $0.standardizedFileURL }
        var unique: [URL] = []
        var seen = Set<String>()
        for url in standardized where seen.insert(url.path).inserted {
            unique.append(url)
        }

        var baseCounts: [String: Int] = [:]
        for url in unique {
            let base = sanitizedLinkName(url.lastPathComponent)
            baseCounts[base, default: 0] += 1
        }

        var usedNames = Set<String>()
        var result: [(name: String, destination: URL)] = []
        for url in unique {
            let base = sanitizedLinkName(url.lastPathComponent)
            var name: String
            if (baseCounts[base] ?? 0) > 1 {
                let parent = sanitizedLinkName(url.deletingLastPathComponent().lastPathComponent)
                name = "\(base) (\(parent))"
            } else {
                name = base
            }
            name = uniquedName(name, used: &usedNames)
            result.append((name, url))
        }
        return result
    }

    nonisolated static func uniquedName(_ desired: String, used: inout Set<String>) -> String {
        if used.insert(desired).inserted { return desired }
        var index = 2
        while true {
            let candidate = "\(desired) (\(index))"
            if used.insert(candidate).inserted { return candidate }
            index += 1
        }
    }

    nonisolated static func shouldRemoveExistingItem(
        name: String,
        isSymlink: Bool,
        symlinkDestination: String?,
        desired: [String: String]
    ) -> Bool {
        if name == markerFileName { return false }
        guard isSymlink else { return false } // never delete user files / real folders
        guard let desiredDest = desired[name] else { return true }
        let current = (symlinkDestination as NSString?)?.standardizingPath
        let wanted = (desiredDest as NSString).standardizingPath
        return current != wanted
    }

    // MARK: - Filesystem

    private func ensureRootDirectory() {
        let root = rootURL
        if !fileManager.fileExists(atPath: root.path) {
            try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        }
        let marker = root.appendingPathComponent(Self.markerFileName)
        if !fileManager.fileExists(atPath: marker.path) {
            let payload = Data("FinderX Active Folders\n".utf8)
            try? payload.write(to: marker, options: .atomic)
        }
        // Hide marker from casual browsing in some contexts
        var values = URLResourceValues()
        values.isHidden = true
        var markerURL = marker
        try? markerURL.setResourceValues(values)
    }

    private func applySync(openDirectories: [URL], in root: URL) {
        let planned = Self.plannedSymlinks(for: openDirectories)
        let desired: [String: String] = Dictionary(uniqueKeysWithValues: planned.map { ($0.name, $0.destination.path) })

        let existing = (try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsPackageDescendants]
        )) ?? []

        for item in existing {
            let name = item.lastPathComponent
            let vals = try? item.resourceValues(forKeys: [.isSymbolicLinkKey])
            let isSymlink = vals?.isSymbolicLink == true
            let dest = isSymlink ? try? fileManager.destinationOfSymbolicLink(atPath: item.path) : nil
            if Self.shouldRemoveExistingItem(
                name: name,
                isSymlink: isSymlink,
                symlinkDestination: dest,
                desired: desired
            ) {
                try? fileManager.removeItem(at: item)
            }
        }

        for (name, destination) in planned {
            let linkURL = root.appendingPathComponent(name)
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: linkURL.path, isDirectory: &isDir) {
                let existingDest = try? fileManager.destinationOfSymbolicLink(atPath: linkURL.path)
                if let existingDest,
                   (existingDest as NSString).standardizingPath == destination.path {
                    continue
                }
                // Existing non-symlink with this name: leave it alone; pick another name.
                if existingDest == nil {
                    var used = Set(desired.keys)
                    let alt = Self.uniquedName(name, used: &used)
                    let altURL = root.appendingPathComponent(alt)
                    if !fileManager.fileExists(atPath: altURL.path) {
                        try? fileManager.createSymbolicLink(atPath: altURL.path, withDestinationPath: destination.path)
                    }
                    continue
                }
                try? fileManager.removeItem(at: linkURL)
            }
            try? fileManager.createSymbolicLink(atPath: linkURL.path, withDestinationPath: destination.path)
        }
    }

    private func removeManagedSymlinks(in root: URL) {
        guard fileManager.fileExists(atPath: root.path) else { return }
        let existing = (try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsPackageDescendants]
        )) ?? []
        for item in existing {
            let name = item.lastPathComponent
            if name == Self.markerFileName { continue }
            let vals = try? item.resourceValues(forKeys: [.isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                try? fileManager.removeItem(at: item)
            }
        }
    }
}
