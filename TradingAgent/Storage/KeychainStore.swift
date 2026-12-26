import CryptoKit
import Foundation
import Security

enum KeychainStore {
    static let service = "local.tradingagent.mac"
    static let grokAccount = "grok-api-key"

    // A changed URL, including a new local port, needs its own credentials.
    static func account(for profile: ModelProfile) throws -> String {
        let endpoint = try profile.validatedBase().absoluteString
        if profile.provider == .xai, profile.id == ModelProfile.legacyXAI.id { return grokAccount }
        let fingerprint = Data(SHA256.hash(data: Data(endpoint.utf8))).base64EncodedString()
        return "\(profile.provider.rawValue)/\(profile.id.uuidString)/\(fingerprint)"
    }

    private static func query(_ profile: ModelProfile) throws -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: try account(for: profile)
        ]
    }

    static func validatedKey(_ key: String) throws -> String {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw NetworkFailure.decoding("Введите API-ключ без пробелов и переносов строк.")
        }
        return value
    }

    static func saveKey(_ key: String, for profile: ModelProfile) throws {
        let payload = Data(try validatedKey(key).utf8)
        let lookup = try query(profile)
        let attributes = [kSecValueData as String: payload]
        var status = SecItemUpdate(lookup as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = lookup
            item[kSecValueData as String] = payload
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw NSError(domain: "KeychainStore", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Не удалось сохранить ключ в Связке ключей."])
        }
    }

    static func loadKey(for profile: ModelProfile) -> String? {
        guard var request = try? query(profile) else { return nil }
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let value = String(data: data, encoding: .utf8) else { return nil }
        return try? validatedKey(value)
    }

    static func hasKey(for profile: ModelProfile) -> Bool {
        guard let lookup = try? query(profile) else { return false }
        return SecItemCopyMatching(lookup as CFDictionary, nil) == errSecSuccess
    }

    static func deleteKey(for profile: ModelProfile) throws {
        let lookup = try query(profile)
        let status = SecItemDelete(lookup as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: "KeychainStore", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Не удалось удалить ключ из Связки ключей."])
        }
    }

    static func hasGrokKey() -> Bool { hasKey(for: .legacyXAI) }
    static func loadGrokKey() -> String? { loadKey(for: .legacyXAI) }
    static func saveGrokKey(_ key: String) throws { try saveKey(key, for: .legacyXAI) }
    static func deleteGrokKey() throws { try deleteKey(for: .legacyXAI) }
}
