import Foundation
import Security

extension Notification.Name {
    static let archivePasswordPreferencesDidChange = Notification.Name("FinderX.archivePasswordPreferencesDidChange")
}

/// Stores archive passwords exclusively in the user's macOS login Keychain (never in UserDefaults).
enum ArchivePasswords {
    enum Kind: String {
        case encryption
        case decryption

        var account: String {
            switch self {
            case .encryption: return "archive.encryption.book"
            case .decryption: return "archive.decryption.book"
            }
        }
    }

    private static let service = "com.local.FinderX.archivePasswords"
    private static let lock = NSLock()

    static func readBook(_ kind: Kind) throws -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return try readBookUnlocked(kind)
    }

    static func saveBook(_ passwords: [String], for kind: Kind) throws {
        lock.lock()
        defer { lock.unlock() }
        try saveBookUnlocked(passwords, for: kind)
    }

    static func addToBook(_ password: String, for kind: Kind) throws {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var list = (try? readBookUnlocked(kind)) ?? []
        if !list.contains(trimmed) {
            list.insert(trimmed, at: 0)
            try saveBookUnlocked(list, for: kind)
        }
    }

    static func parsePasswordList(from text: String) -> [String] {
        let lines = text.components(separatedBy: .newlines)
        return deduplicatedNonEmpty(lines)
    }

    static func exportPasswordList(_ passwords: [String]) -> String {
        deduplicatedNonEmpty(passwords).joined(separator: "\n")
    }

    static func deduplicatedNonEmpty(_ passwords: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in passwords {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    static func candidatePasswords(prioritized: String?, book: [String], autoTryBook: Bool) -> [String] {
        var candidates: [String] = []
        if let prioritized, !prioritized.isEmpty {
            candidates.append(prioritized)
        }
        if autoTryBook {
            for pw in book where !pw.isEmpty && !candidates.contains(pw) {
                candidates.append(pw)
            }
        }
        return candidates
    }

    // MARK: - Keychain Helpers

    private static func baseQuery(_ kind: Kind) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: kind.account
        ]
    }

    private static func readBookUnlocked(_ kind: Kind) throws -> [String] {
        var query = baseQuery(kind)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw keychainError(status) }
        guard let data = value as? Data,
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return deduplicatedNonEmpty(decoded)
    }

    private static func saveBookUnlocked(_ passwords: [String], for kind: Kind) throws {
        let cleaned = deduplicatedNonEmpty(passwords)
        let query = baseQuery(kind)
        if cleaned.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw keychainError(status)
            }
            return
        }
        let data = try JSONEncoder().encode(cleaned)
        let attrs: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw keychainError(status) }
    }

    private static func keychainError(_ status: OSStatus) -> Error {
        let msg = (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error (\(status))"
        return NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
            NSLocalizedDescriptionKey: L("钥匙串操作失败：\(msg)", "Keychain error: \(msg)")
        ])
    }
}

/// Stores non-sensitive boolean toggles for password book behavior in UserDefaults.
final class ArchivePasswordPreferences {
    static let shared = ArchivePasswordPreferences()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let autoTryPasswordBook = "FinderX.archive.autoTryPasswordBook"
        static let autoSaveDecryptionPassword = "FinderX.archive.autoSaveDecryptionPassword"
    }

    private init() {
        defaults.register(defaults: [
            Keys.autoTryPasswordBook: true,
            Keys.autoSaveDecryptionPassword: true
        ])
    }

    var autoTryPasswordBook: Bool {
        get { defaults.bool(forKey: Keys.autoTryPasswordBook) }
        set {
            defaults.set(newValue, forKey: Keys.autoTryPasswordBook)
            NotificationCenter.default.post(name: .archivePasswordPreferencesDidChange, object: nil)
        }
    }

    var autoSaveDecryptionPassword: Bool {
        get { defaults.bool(forKey: Keys.autoSaveDecryptionPassword) }
        set {
            defaults.set(newValue, forKey: Keys.autoSaveDecryptionPassword)
            NotificationCenter.default.post(name: .archivePasswordPreferencesDidChange, object: nil)
        }
    }
}
