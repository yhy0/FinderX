import Darwin
import Foundation

struct BatchRenameOptions {
    enum Mode: Int, CaseIterable {
        case replace, prefix, suffix, number

        var title: String {
            switch self {
            case .replace: return L("替换文字", "Replace Text")
            case .prefix: return L("添加前缀", "Add Prefix")
            case .suffix: return L("添加后缀", "Add Suffix")
            case .number: return L("编号", "Number")
            }
        }
    }

    let mode: Mode
    var text = ""
    var replacement = ""
    var start = 1
    var digits = 2

    func filename(at index: Int, for url: URL, isDirectory: Bool) -> String {
        let name = url.lastPathComponent
        let ext = isDirectory ? "" : url.pathExtension
        let stem = ext.isEmpty ? name : url.deletingPathExtension().lastPathComponent
        let newStem: String
        switch mode {
        case .replace:
            guard !text.isEmpty else { return name }
            newStem = stem.replacingOccurrences(of: text, with: replacement, options: .literal)
        case .prefix:
            newStem = text + stem
        case .suffix:
            newStem = stem + text
        case .number:
            let value = String(start + index)
            newStem = (text.isEmpty ? stem + " " : text) + String(repeating: "0", count: max(0, digits - value.count)) + value
        }
        return newStem + (ext.isEmpty ? "" : ".\(ext)")
    }
}

struct BatchRenameItem {
    let url: URL
    let isDirectory: Bool
    let identity: FileIdentity?

    init(url: URL, isDirectory: Bool) {
        self.url = url.standardizedFileURL
        self.isDirectory = isDirectory
        identity = try? FileIdentity(url)
    }
}

struct BatchRenamePlan {
    struct Row {
        let item: BatchRenameItem
        let name: String
        var issue: String?

        var changed: Bool { !item.url.lastPathComponent.utf8.elementsEqual(name.utf8) }
    }

    private(set) var rows: [Row]

    var canApply: Bool { rows.contains(where: \.changed) && rows.allSatisfy { $0.issue == nil } }

    init(items: [BatchRenameItem], options: BatchRenameOptions) {
        rows = items.enumerated().map { index, item in
            Row(item: item, name: options.filename(at: index, for: item.url, isDirectory: item.isDirectory))
        }
        let validation = RenameValidation(sources: items.map(\.url))
        var proposed: [String: Int] = [:]
        for index in rows.indices {
            let row = rows[index]
            let url = row.item.url
            guard let identity = row.item.identity, (try? FileIdentity(url)) == identity else {
                rows[index].issue = L("源文件已变更或不可访问", "Source changed or is unavailable")
                continue
            }
            guard row.changed else { continue }
            guard (try? FileOperations.validatedName(row.name, trim: false)) != nil else {
                rows[index].issue = L("文件名无效", "Invalid filename")
                continue
            }
            if validation.hasSelectedAncestor(of: url) {
                rows[index].issue = L("同一批次中也选中了上级目录", "A parent folder is also selected")
                continue
            }
            let destination = url.deletingLastPathComponent().appendingPathComponent(row.name)
            let key = validation.key(for: destination)
            if let duplicate = proposed.updateValue(index, forKey: key) {
                let issue = L("与另一个新文件名重复", "Duplicates another new name")
                rows[index].issue = issue
                rows[duplicate].issue = issue
            }
        }

        let vacated = Set(rows.filter { $0.changed && $0.issue == nil }.map { validation.key(for: $0.item.url) })
        for index in rows.indices where rows[index].changed && rows[index].issue == nil {
            let row = rows[index]
            let destination = row.item.url.deletingLastPathComponent().appendingPathComponent(row.name)
            if let issue = validation.destinationIssue(destination, vacated: vacated) {
                rows[index].issue = issue
            }
        }
    }

    func apply() throws -> [FileChange] {
        guard canApply else { return [] }
        let changes = rows.compactMap { row -> FileChange? in
            guard row.changed, let identity = row.item.identity else { return nil }
            let target = row.item.url.deletingLastPathComponent().appendingPathComponent(row.name)
            return FileChange(original: target, current: row.item.url, identity: identity)
        }
        return try Self.relocate(changes)
    }

    /// Move every source out of the way first so swaps and case-only renames can be published safely.
    static func relocate(_ changes: [FileChange]) throws -> [FileChange] {
        let validation = RenameValidation(sources: changes.map(\.current))
        let vacated = Set(changes.map { validation.key(for: $0.current) })
        let destinations = Set(changes.map { validation.key(for: $0.original) })
        guard vacated.count == changes.count, destinations.count == changes.count else {
            throw renameError(L("同一文件名出现了多次。", "A filename appears more than once."))
        }
        for change in changes {
            try change.validate()
            guard !validation.hasSelectedAncestor(of: change.current) else {
                throw renameError(L("请分开重命名文件夹及其中的文件。", "Rename folders and their contents in separate batches."))
            }
            if let issue = validation.destinationIssue(change.original, vacated: vacated) {
                throw renameError("\(change.original.lastPathComponent) · \(issue)")
            }
        }

        var stages: [URL: URL] = [:]
        var staged: [(change: FileChange, temporary: URL)] = []
        var published = 0
        defer { stages.keys.forEach { FileOperations.notifyChange(in: $0) } }
        do {
            for change in changes {
                let directory = change.current.deletingLastPathComponent()
                let stage: URL
                if let existing = stages[directory] {
                    stage = existing
                } else {
                    stage = try makeFileStagingDirectory(in: directory)
                    stages[directory] = stage
                }
                let temporary = stage.appendingPathComponent(String(staged.count))
                try change.validate()
                try renameExclusive(change.current, to: temporary)
                staged.append((change, temporary))
            }
            for entry in staged {
                try renameExclusive(entry.temporary, to: entry.change.original)
                published += 1
            }
        } catch {
            var retained: [String] = []
            for entry in staged.prefix(published).reversed() {
                do {
                    guard try FileIdentity(entry.change.original) == entry.change.identity else {
                        retained.append(entry.change.original.path)
                        continue
                    }
                    try renameExclusive(entry.change.original, to: entry.temporary)
                } catch {
                    retained.append(entry.change.original.path)
                }
            }
            for entry in staged.reversed() where (try? FileIdentity(entry.temporary)) == entry.change.identity {
                do {
                    try renameExclusive(entry.temporary, to: entry.change.current)
                } catch {
                    retained.append(entry.temporary.path)
                }
            }
            for stage in stages.values { removeEmptyStage(stage) }
            guard retained.isEmpty else {
                throw renameError(error.localizedDescription + "\n" + L("请检查保留的文件：", "Check the retained files: ") + retained.joined(separator: "\n"))
            }
            throw error
        }

        for stage in stages.values { removeEmptyStage(stage) }
        return changes.map { FileChange(original: $0.current, current: $0.original, identity: $0.identity) }
    }

    private static func removeEmptyStage(_ stage: URL) {
        // rmdir cannot delete any file left behind by a failed rollback.
        _ = stage.withUnsafeFileSystemRepresentation { $0.map { rmdir($0) } }
    }

    private static func renameError(_ message: String) -> NSError {
        NSError(domain: "FinderX.BatchRename", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private final class RenameValidation {
    private let sourcePaths: Set<String>
    private var directories: [URL: (path: String, caseSensitive: Bool)] = [:]

    init(sources: [URL]) {
        sourcePaths = Set(sources.map {
            $0.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent($0.lastPathComponent).path
        })
    }

    func hasSelectedAncestor(of url: URL) -> Bool {
        var directory = url.deletingLastPathComponent().resolvingSymlinksInPath()
        while directory.path != "/" && !directory.path.isEmpty {
            if sourcePaths.contains(directory.path) { return true }
            let parent = directory.deletingLastPathComponent()
            guard parent != directory else { return false }
            directory = parent
        }
        return false
    }

    func key(for url: URL) -> String {
        let parent = url.deletingLastPathComponent()
        let attributes: (path: String, caseSensitive: Bool)
        if let cached = directories[parent] {
            attributes = cached
        } else {
            attributes = (parent.resolvingSymlinksInPath().path,
                          (try? parent.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false)
            directories[parent] = attributes
        }
        let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
        return attributes.path + "/" + (attributes.caseSensitive ? name : name.lowercased())
    }

    func destinationIssue(_ url: URL, vacated: Set<String>) -> String? {
        do {
            _ = try FileIdentity(url)
            if !vacated.contains(key(for: url)) { return L("目标名称已存在", "Destination already exists") }
        } catch let error as NSError {
            if error.domain != NSPOSIXErrorDomain || error.code != Int(ENOENT) { return error.localizedDescription }
        }
        return nil
    }
}
