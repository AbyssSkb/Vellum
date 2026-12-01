import Foundation
import Security

protocol ProviderCredentialStore {
    func read(_ provider: String) throws -> String?
    func insertIfMissing(_ value: String, for provider: String) throws
    func set(_ value: String, for provider: String) throws
}

struct KeychainProviderCredentials: ProviderCredentialStore {
    static let shared = Self(service: (Bundle.main.bundleIdentifier ?? "Vellum.command-line") + ".ai-provider-keys")
    let service: String

    private func query(for provider: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: provider, kSecAttrSynchronizable as String: false]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    func read(_ provider: String) throws -> String? {
        var query = query(for: provider)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecDecode))
        }
        return value
    }

    private func add(_ value: String, for provider: String) -> OSStatus {
        var query = query(for: provider)
        query[kSecValueData as String] = Data(value.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil)
    }

    func insertIfMissing(_ value: String, for provider: String) throws {
        let status = add(value, for: provider)
        if status != errSecDuplicateItem { try check(status) }
    }

    func set(_ value: String, for provider: String) throws {
        let query = query(for: provider) as CFDictionary
        if value.isEmpty {
            let status = SecItemDelete(query)
            if status != errSecItemNotFound { try check(status) }
        } else {
            let status = SecItemUpdate(query, [kSecValueData as String: Data(value.utf8)] as CFDictionary)
            try check(status == errSecItemNotFound ? add(value, for: provider) : status)
        }
    }
}
