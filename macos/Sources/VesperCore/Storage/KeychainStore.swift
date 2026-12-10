import Foundation
import Security

public protocol SessionCredentialStore: Sendable {
    func save(session: AuthSession) throws
    func load() -> AuthSession?
    func clear()
}

/// Stores Jellyfin credentials & auth token securely in the macOS Keychain.
public final class KeychainSessionStore: SessionCredentialStore, @unchecked Sendable {
    private let service: String
    private let account: String

    public init(service: String = AppBrand.bundleIdentifier, account: String = "music-server-session") {
        self.service = service
        self.account = account
    }

    public func save(session: AuthSession) throws {
        let data = try JSONEncoder().encode(session)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(attrs as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    public func load() -> AuthSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(AuthSession.self, from: data)
    }

    public func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

public final class InMemorySessionStore: SessionCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AuthSession?

    public init() {}

    public func save(session: AuthSession) throws {
        lock.lock()
        defer { lock.unlock() }
        stored = session
    }

    public func load() -> AuthSession? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        stored = nil
    }
}
