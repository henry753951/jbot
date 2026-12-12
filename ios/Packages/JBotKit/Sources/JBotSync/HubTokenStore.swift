import Foundation
import os
import Security
import Synchronization

/// Access tokens the phone holds, one per hub. A hub is keyed by its Bonjour
/// name when discovered and by `HubEndpoint.description` for a typed address.
/// `KeychainHubTokenStore` is the production implementation;
/// `InMemoryHubTokenStore` stands in for tests and previews.
public protocol HubTokenStore: Sendable {
    func token(for hub: String) -> String?
    /// Stores `token` for `hub`, or removes it when nil or empty.
    func setToken(_ token: String?, for hub: String)
    /// Every hub a token is stored for.
    func hubs() -> Set<String>
}

/// Tokens as generic passwords in the Keychain, readable after the first
/// unlock (the phone rides the robot locked) and never synced off this device.
public struct KeychainHubTokenStore: HubTokenStore {
    private static let service = "dev.jbot.hub-token"
    private static let logger = Logger(subsystem: "JBotSync", category: "HubTokenStore")

    public init() {}

    public func token(for hub: String) -> String? {
        var query = Self.query(for: hub)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func setToken(_ token: String?, for hub: String) {
        let deleted = SecItemDelete(Self.query(for: hub) as CFDictionary)
        if deleted != errSecSuccess, deleted != errSecItemNotFound {
            Self.logger.error("Removing the token for \(hub, privacy: .public) failed: \(deleted)")
        }
        guard let token, !token.isEmpty else { return }
        var item = Self.query(for: hub)
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(item as CFDictionary, nil)
        if added != errSecSuccess {
            Self.logger.error("Saving the token for \(hub, privacy: .public) failed: \(added)")
        }
    }

    public func hubs() -> Set<String> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]]
        else { return [] }
        return Set(items.compactMap { $0[kSecAttrAccount as String] as? String })
    }

    private static func query(for hub: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: hub,
        ]
    }
}

/// Tokens in memory, for tests and previews.
public final class InMemoryHubTokenStore: HubTokenStore {
    private let tokens: Mutex<[String: String]>

    public init(_ tokens: [String: String] = [:]) {
        self.tokens = Mutex(tokens)
    }

    public func token(for hub: String) -> String? {
        tokens.withLock { $0[hub] }
    }

    public func setToken(_ token: String?, for hub: String) {
        tokens.withLock { $0[hub] = token.flatMap { $0.isEmpty ? nil : $0 } }
    }

    public func hubs() -> Set<String> {
        tokens.withLock { Set($0.keys) }
    }
}
