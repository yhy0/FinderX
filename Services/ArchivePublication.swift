import Darwin
import Foundation

struct ArchiveOutputName {
    let base: String
    let ext: String?

    func filename(at index: Int) -> String {
        let suffix = index == 1 ? "" : " (\(index))"
        return base + suffix + (ext.map { "." + $0 } ?? "")
    }
}

struct PartialArchivePublication: LocalizedError {
    let published: [URL]
    let cause: Error

    var errorDescription: String? {
        let names = published.map(\.lastPathComponent).joined(separator: ", ")
        return L("已生成 \(published.count) 项（\(names)）。后续发布失败，\(cause.localizedDescription)",
                 "Published \(published.count) items (\(names)). A later output failed: \(cause.localizedDescription)")
    }
}

struct ArchivePublication {
    let directory: URL
    private let nameLimit: Int?
    private let caseSensitive: Bool

    init(directory: URL) {
        self.directory = directory
        let limit = directory.withUnsafeFileSystemRepresentation { path in
            path.map { pathconf($0, _PC_NAME_MAX) } ?? -1
        }
        nameLimit = limit > 0 ? limit : nil
        let values = try? directory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        caseSensitive = values?.volumeSupportsCaseSensitiveNames ?? true
    }

    func preflight(_ names: [ArchiveOutputName]) throws -> [Int] {
        var reserved = Set<String>()
        return try names.map { name in
            var index = 1
            while true {
                let filename = try validatedFilename(name, at: index)
                let key = comparisonName(filename)
                if !reserved.contains(key), try !exists(filename) {
                    reserved.insert(key)
                    return index
                }
                index += 1
            }
        }
    }

    func publish(_ entries: [(temporary: URL, name: ArchiveOutputName, index: Int)]) throws -> [URL] {
        var published: [URL] = []
        for entry in entries {
            do {
                published.append(try publish(entry.temporary, name: entry.name, startingAt: entry.index))
            } catch {
                if published.isEmpty { throw error }
                throw PartialArchivePublication(published: published, cause: error)
            }
        }
        return published
    }

    private func exists(_ filename: String) throws -> Bool {
        let target = directory.appendingPathComponent(filename)
        let code = target.withUnsafeFileSystemRepresentation { path in
            guard let path else { return EINVAL }
            var info = stat()
            return lstat(path, &info) == 0 ? 0 : errno
        }
        switch code {
        case 0: return true
        case ENOENT: return false
        default:
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: target.path])
        }
    }

    private func comparisonName(_ name: String) -> String {
        let canonical = name.precomposedStringWithCanonicalMapping
        return caseSensitive ? canonical : canonical.lowercased()
    }

    private func validatedFilename(_ name: ArchiveOutputName, at index: Int) throws -> String {
        let filename = name.filename(at: index)
        if let nameLimit, filename.utf8.count > nameLimit {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENAMETOOLONG), userInfo: [
                NSFilePathErrorKey: directory.appendingPathComponent(filename).path,
                NSLocalizedDescriptionKey: L("归档名称超过目标文件系统的长度限制（\(nameLimit) 字节）。",
                                             "The archive name exceeds the destination’s \(nameLimit)-byte limit.")
            ])
        }
        return filename
    }

    private func publish(_ temporary: URL, name: ArchiveOutputName, startingAt start: Int) throws -> URL {
        var index = start
        while true {
            let filename = try validatedFilename(name, at: index)
            let destination = directory.appendingPathComponent(filename)
            let errorCode = temporary.withUnsafeFileSystemRepresentation { source in
                destination.withUnsafeFileSystemRepresentation { target in
                    guard let source, let target else { return EINVAL }
                    return renamex_np(source, target, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
                }
            }
            if errorCode == 0 { return destination }
            guard errorCode == EEXIST else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errorCode), userInfo: [
                    NSFilePathErrorKey: destination.path
                ])
            }
            index += 1
        }
    }
}
