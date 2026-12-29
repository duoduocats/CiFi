import Foundation
import Security

enum KeychainService {
    private static var scope: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.duoduocat.cifi.device",
            kSecAttrSynchronizable as String: false
        ]
    }

    // Bind each entry to both the exact HTTPS origin and the verified TLS leaf.
    // Never fall back to the gateway address alone.
    private static func query(for key: String) throws -> [String: Any] {
        let fields = key.split(separator: "#", omittingEmptySubsequences: false)
        guard fields.count == 2, let endpoint = try? Endpoint(String(fields[0])),
              endpoint.secure, endpoint.url.absoluteString == fields[0] else {
            throw DeviceError.keychain
        }
        let fingerprint = fields[1]
        let groups = fingerprint.split(separator: ":", omittingEmptySubsequences: false)
        guard (groups.count == 32 && groups.allSatisfy({ $0.count == 2 })) ||
                (groups.count == 1 && fingerprint.count == 64),
              groups.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isHexDigit } }) else {
            throw DeviceError.keychain
        }
        var match = scope
        match[kSecAttrAccount as String] = key
        return match
    }

    static func save(_ password: String, for key: String) throws {
        guard !password.isEmpty else { throw DeviceError.keychain }
        let match = try query(for: key)
        let values: [String: Any] = [
            kSecValueData as String: Data(password.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(match as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            let entry = match.merging(values) { _, value in value }
            status = SecItemAdd(entry as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(match as CFDictionary, values as CFDictionary)
            }
        }
        guard status == errSecSuccess else { throw DeviceError.keychain }
    }

    static func password(for key: String) throws -> String? {
        var match = try query(for: key)
        match[kSecMatchLimit as String] = kSecMatchLimitOne
        match[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(match as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else {
            throw DeviceError.keychain
        }
        return value
    }

    static func remove(for key: String) throws {
        try delete(query(for: key))
    }

    static func clearAll() throws {
        try delete(scope)
    }

    private static func delete(_ match: [String: Any]) throws {
        let status = SecItemDelete(match as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DeviceError.keychain
        }
    }
}
