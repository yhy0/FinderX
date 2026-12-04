import Foundation
import UniformTypeIdentifiers

enum DirectoryNameSearch {
    struct Result {
        let matches: [URL]
        let hasMore: Bool
        let unreadable: Int
    }

    private static let queue = DispatchQueue(label: "com.FinderX.directory-name-search", qos: .userInitiated)

    static func start(
        in directory: URL, keyword: String, types: [UTType], limit: Int, control: FileOperationCancellation,
        completion: @escaping @MainActor (Result) -> Void
    ) {
        queue.async {
            guard !control.isCancelled else { return }
            let result = scan(in: directory, keyword: keyword, types: types, limit: limit, control: control)
            DispatchQueue.main.async {
                guard !control.isCancelled else { return }
                completion(result)
            }
        }
    }

    static func scan(in directory: URL, keyword: String, types: [UTType], limit: Int, control: FileOperationCancellation) -> Result {
        let keys: [URLResourceKey] = types.isEmpty ? [] : [.contentTypeKey]
        var unreadable = 0
        guard let entries = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants],
            errorHandler: { _, _ in
                unreadable += 1
                return !control.isCancelled
            }
        ) else {
            return Result(matches: [], hasMore: false, unreadable: 1)
        }

        var matches: [URL] = []
        while !control.isCancelled, let url = entries.nextObject() as? URL {
            guard url.lastPathComponent.range(of: keyword, options: [.caseInsensitive, .diacriticInsensitive]) != nil else { continue }
            if !types.isEmpty {
                guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
                      types.contains(where: { type.conforms(to: $0) }) else { continue }
            }
            if matches.count == limit { return Result(matches: matches, hasMore: true, unreadable: unreadable) }
            matches.append(url)
        }
        return Result(matches: matches, hasMore: false, unreadable: unreadable)
    }
}
