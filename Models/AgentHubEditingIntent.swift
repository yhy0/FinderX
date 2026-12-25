import Foundation

struct AgentHubSelectionIntent {
    private(set) var preferredBySection: [Int: String] = [:]

    mutating func select(_ identity: String, in section: Int) {
        preferredBySection[section] = identity
    }

    mutating func row(in identities: [String], section: Int) -> Int? {
        if let preferred = preferredBySection[section] {
            return identities.firstIndex(of: preferred)
        }
        guard let first = identities.first else { return nil }
        select(first, in: section)
        return 0
    }

    static func identity(_ id: String, product: AgentProduct, source: URL) -> String {
        // Qualify basename-based model IDs by full logical source path.
        let path = source.standardizedFileURL.path
        return "\(product.rawValue)|\(path.utf8.count):\(path)|\(id)"
    }
}

struct AgentHubEditBaseline {
    let logicalURL: URL
    let resolvedURL: URL
    let stamp: AgentHubEntryStamp?
    let text: String

    func isDirty(_ draft: String) -> Bool { draft != text }

    func save(_ draft: String, validateMCP: Bool, home: URL) throws -> String {
        let current = try AgentHubService.editableTarget(logicalURL, home: home)
        guard current.0.standardizedFileURL == resolvedURL.standardizedFileURL,
              current.1 == stamp else {
            throw AgentHubMutationError(message: L("文件或链接目标已在外部变化。请复制草稿，再放弃修改并重新打开。", "The file or link target changed externally. Copy your draft before discarding and reopening."))
        }
        return try AgentHubService.saveEditableText(at: resolvedURL, text: draft,
            renderedText: text, expected: stamp, validateMCP: validateMCP, home: home)
    }
}


/// View lifetime and explicit dismissal have different policies: losing
/// presentation never asks to save, and must not reclaim a dirty editor.
struct AgentHubEditorLifecycle {
    enum CloseDisposition: Equatable { case allow, resolveDraft, blocked }
    let dirty: Bool
    let scanning: Bool
    let resolving: Bool

    var canReclaim: Bool { !dirty && !scanning && !resolving }
    var closeDisposition: CloseDisposition {
        if resolving { return .blocked }
        return dirty ? .resolveDraft : .allow
    }
}
