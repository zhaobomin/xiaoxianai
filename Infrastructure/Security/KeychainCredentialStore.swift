import Foundation
import Security

struct KeychainCredentialStore: CredentialStoring {
    private static let lock = NSRecursiveLock()
    private let service: String
    private let account: String

    init(service: String = "cn.xiaoxian.parent.session", account: String = "school-session") {
        self.service = service
        self.account = account
    }

    func load() throws -> SchoolSession? {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status) }
        return try JSONDecoder().decode(SchoolSession.self, from: data)
    }

    func save(_ session: SchoolSession) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var value = session
        // Refresh responses do not contain our local account identifier.
        if value.accountScope == nil { value.accountScope = try load()?.accountScope }
        let data = try JSONEncoder().encode(value)
        var query = baseQuery
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        query[kSecValueData as String] = data
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard update == errSecSuccess else { throw KeychainError(update) }
        } else if status != errSecSuccess { throw KeychainError(status) }
    }

    func clear() throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status) }
    }

    func replace(_ expected: SchoolSession, with updated: SchoolSession) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard try load() == expected else { throw SchoolAuthError.expired }
        var value = updated
        value.accountScope = expected.accountScope
        try save(value)
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}

struct KeychainError: Error, LocalizedError {
    let status: OSStatus
    init(_ status: OSStatus) { self.status = status }
    var errorDescription: String? {
        "无法安全保存或读取登录状态（系统错误 \(status)）。请使用正确签名的版本重试。"
    }
}
