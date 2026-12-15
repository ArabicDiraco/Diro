import Foundation
#if canImport(Security)
import Security
#endif

/// Where `DiracoAuth` keeps the signed-in session between launches.
public protocol DiracoSessionStore: Sendable {
    func load() -> DiracoSession?
    func save(_ session: DiracoSession?)
}

/// Keeps nothing: the user signs in again after every launch.
public final class MemorySessionStore: DiracoSessionStore, @unchecked Sendable {
    private var session: DiracoSession?
    private let lock = NSLock()
    public init() {}
    public func load() -> DiracoSession? { lock.lock(); defer { lock.unlock() }; return session }
    public func save(_ session: DiracoSession?) { lock.lock(); self.session = session; lock.unlock() }
}

#if canImport(Security)
/// Keeps the session in the Keychain, on this device only (not in backups or iCloud), readable after
/// the first unlock. The default for `DiracoAuth`.
public struct KeychainSessionStore: DiracoSessionStore {
    public let service: String
    public let account: String

    public init(service: String = "com.diraco.auth", account: String = "session") {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func load() -> DiracoSession? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(DiracoSession.self, from: data)
    }

    public func save(_ session: DiracoSession?) {
        SecItemDelete(query as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
#endif
