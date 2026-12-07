import Foundation
import Security

public enum SyncServiceKind: String, CaseIterable, Identifiable, Sendable {
    case anilist = "AniList"
    case mal = "MyAnimeList"
    case simkl = "Simkl"
    case kitsu = "Kitsu"
    case local = "LocalList"

    public var id: String { rawValue }
}

/// Secure Keychain storage for user-supplied sync tokens (zero hardcoded secrets)
public enum KeychainVault {
    @discardableResult
    public static func save(token: String, for service: SyncServiceKind) -> Bool {
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "cloudstream.sync." + service.rawValue
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    public static func load(for service: SyncServiceKind) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "cloudstream.sync." + service.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func clear(for service: SyncServiceKind) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "cloudstream.sync." + service.rawValue
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
public final class SyncAccountManager: ObservableObject {
    @Published public var connectedServices: Set<SyncServiceKind> = [.local]

    public init() {
        for service in SyncServiceKind.allCases where service != .local {
            if KeychainVault.load(for: service) != nil {
                connectedServices.insert(service)
            }
        }
    }

    /// Returns false if the token was empty or the Keychain write failed.
    @discardableResult
    public func connect(service: SyncServiceKind, token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, service != .local else { return false }
        guard KeychainVault.save(token: trimmed, for: service) else { return false }
        connectedServices.insert(service)
        return true
    }

    public func disconnect(service: SyncServiceKind) {
        guard service != .local else { return }
        KeychainVault.clear(for: service)
        connectedServices.remove(service)
    }
}
