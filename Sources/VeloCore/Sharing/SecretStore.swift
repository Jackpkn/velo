import Foundation
import Security
import Synchronization

/// Stores the storage provider's secret access key outside of preferences.
///
/// The app talks to this protocol so tests (and previews) can use `InMemorySecretStore`
/// instead of touching the user's real Keychain.
public protocol SecretStore: Sendable {
    /// The secret for `account`, or `nil` if none is stored.
    func secret(for account: String) throws -> String?
    /// Creates or replaces the secret for `account`.
    func setSecret(_ secret: String, for account: String) throws
    /// Removes the secret for `account`. Removing a missing secret is not an error.
    func removeSecret(for account: String) throws
}

public enum SecretStoreError: Error, Equatable, Sendable, LocalizedError {
    case emptySecret
    case invalidData
    case keychain(status: OSStatus, message: String)

    public var errorDescription: String? {
        switch self {
        case .emptySecret: return "The secret access key is empty."
        case .invalidData: return "The saved secret access key is unreadable. Enter it again."
        case .keychain(let status, let message): return "Keychain error \(status): \(message)"
        }
    }
}

/// Keeps secrets as generic passwords in the user's login Keychain.
///
/// Items are `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`: uploads only happen while the
/// user is at the Mac, and the secret never syncs to other devices via iCloud. The legacy
/// (file-based) keychain is used on purpose: the data-protection keychain needs a
/// provisioning-profile entitlement that a locally signed build doesn't have. Its access
/// control is tied to the code signature, which `scripts/setup-signing.sh` keeps stable.
public struct KeychainSecretStore: SecretStore {
    public static let defaultService = "app.velo.Velo.storage"

    public let service: String

    public init(service: String = KeychainSecretStore.defaultService) {
        self.service = service
    }

    public func secret(for account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let secret = String(data: data, encoding: .utf8) else {
                throw SecretStoreError.invalidData
            }
            return secret
        case errSecItemNotFound:
            return nil
        default:
            throw Self.error(status)
        }
    }

    public func setSecret(_ secret: String, for account: String) throws {
        guard !secret.isEmpty else { throw SecretStoreError.emptySecret }
        let data = Data(secret.utf8)

        // Update first so an existing item keeps its ACL; add only when there is none.
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(baseQuery(account: account) as CFDictionary, attributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var item = baseQuery(account: account)
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecAttrLabel as String] = "Velo storage secret (\(account))"
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw Self.error(addStatus) }
        default:
            throw Self.error(updateStatus)
        }
    }

    public func removeSecret(for account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status) }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func error(_ status: OSStatus) -> SecretStoreError {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown error"
        return .keychain(status: status, message: message)
    }
}

/// A process-local secret store for tests and previews.
public final class InMemorySecretStore: SecretStore {
    private let storage: Mutex<[String: String]>

    public init(_ secrets: [String: String] = [:]) {
        storage = Mutex(secrets)
    }

    public func secret(for account: String) throws -> String? {
        storage.withLock { $0[account] }
    }

    public func setSecret(_ secret: String, for account: String) throws {
        guard !secret.isEmpty else { throw SecretStoreError.emptySecret }
        storage.withLock { $0[account] = secret }
    }

    public func removeSecret(for account: String) throws {
        _ = storage.withLock { $0.removeValue(forKey: account) }
    }
}
