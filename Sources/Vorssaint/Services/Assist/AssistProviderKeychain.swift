// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import Security

/// Provider credentials live in the Keychain; provider profiles store only IDs.
enum AssistProviderKeychain {
    private static var service: String {
        "\(Bundle.main.bundleIdentifier ?? "com.vorssaint.utils").assist.providers"
    }

    static func hasKey(_ id: UUID) -> Bool {
        var query = baseQuery(id)
        query[kSecReturnData as String] = false
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func key(_ id: UUID) throws -> String? {
        var query = baseQuery(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw AssistProviderError.credentialStore
        }
        return value
    }

    static func setKey(_ key: String?, for id: UUID) throws {
        let normalized = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = baseQuery(id)
        guard let normalized, !normalized.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw AssistProviderError.credentialStore
            }
            return
        }

        let data = Data(normalized.utf8)
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw AssistProviderError.credentialStore }
        } else if status != errSecSuccess {
            throw AssistProviderError.credentialStore
        }
    }

    private static func baseQuery(_ id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString
        ]
    }
}
