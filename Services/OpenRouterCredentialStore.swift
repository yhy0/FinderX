import Foundation
import LocalAuthentication
import Security

/// Separate, injectable storage so tests never access a user's Keychain.
protocol OpenRouterSecretStorage {
    func read() throws -> String?
    func write(_ value: String?) throws
}

struct KeychainOpenRouterSecretStorage: OpenRouterSecretStorage {
    private var query: [String: Any] {
        // Each operation uses a fresh, non-interactive authentication context.
        // A background credential lookup or migration must not request UI.
        let context = LAContext()
        context.interactionNotAllowed = true
        return [
            kSecUseAuthenticationContext as String: context,
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.local.FinderX.OpenRouter",
            kSecAttrAccount as String: "api-key"
        ]
    }

    func read() throws -> String? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw CredentialError.keychain(status) }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw CredentialError.invalidValue
        }
        return value
    }

    func write(_ value: String?) throws {
        let search = query
        guard let value, !value.isEmpty else {
            let status = SecItemDelete(search as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw CredentialError.keychain(status)
            }
            return
        }
        let attributes = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(search as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = Data(value.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CredentialError.keychain(status) }
    }

    private enum CredentialError: Error {
        case keychain(OSStatus), invalidValue
    }
}

/// The only retained fallback is the preexisting legacy preference. Never
/// save a newly entered secret in UserDefaults, even if Keychain is locked.
final class OpenRouterCredentialStore {
    private let defaults: UserDefaults
    private let key: String
    private let storage: OpenRouterSecretStorage
    private let lock = NSLock()

    init(defaults: UserDefaults, key: String, storage: OpenRouterSecretStorage) {
        self.defaults = defaults
        self.key = key
        self.storage = storage
    }

    func read() -> String {
        lock.withLock {
            let legacy = defaults.string(forKey: key) ?? ""
            do {
                let stored = try storage.read()
                if let stored, !stored.isEmpty {
                    // A mismatched read-back is not a verified migration.
                    // Keep a differing legacy value until an explicit save.
                    if !legacy.isEmpty && stored == legacy { defaults.removeObject(forKey: key) }
                    return stored
                }
                guard !legacy.isEmpty else { return "" }
                guard verifiedWrite(legacy, previous: stored) else { return legacy }
                defaults.removeObject(forKey: key)
                return legacy
            } catch {
                // Migration is retryable: never erase the only verified value.
                return legacy
            }
        }
    }

    /// Returns true only after a successful write and read-back. The caller
    /// can report a generic failure without including the credential itself.
    func write(_ value: String) -> Bool {
        lock.withLock {
            let desired = value.isEmpty ? nil : value
            do {
                // Do not modify an inaccessible Keychain item.
                let previous = try storage.read()
                guard previous == desired || verifiedWrite(desired, previous: previous) else { return false }
                defaults.removeObject(forKey: key)
                return true
            } catch { return false }
        }
    }

    private func verifiedWrite(_ desired: String?, previous: String?) -> Bool {
        do { try storage.write(desired) }
        catch { return false }
        do {
            if try storage.read() == desired { return true }
        } catch {
            // Unverified storage state is not success.
        }
        // The mutation returned success but read-back failed. Restore the
        // previous secure value as best effort, retaining any legacy copy.
        // Do not claim that rollback succeeded if Keychain became unavailable.
        try? storage.write(previous)
        return false
    }
}
