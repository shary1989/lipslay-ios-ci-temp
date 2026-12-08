import Foundation
import Security

/// Thread-safe iOS Keychain wrapper persisting Sanctum bearer tokens and partner profile metadata.
final class KeychainService: @unchecked Sendable {
    static let shared = KeychainService()

    private let service = "com.lipslay.partnerhub.auth"
    private let lock = NSLock()

    private enum AccountKey {
        static let sanctumToken = "sanctum_bearer_token"
        static let partnerProfile = "partner_user_profile_v1"
    }

    private init() {}

    // MARK: - Sanctum Token

    @discardableResult
    func saveToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            delete(account: AccountKey.sanctumToken)
            return false
        }
        return upsert(data: data, account: AccountKey.sanctumToken)
    }

    func readToken() -> String? {
        guard let data = readData(account: AccountKey.sanctumToken),
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    func deleteToken() {
        delete(account: AccountKey.sanctumToken)
    }

    // MARK: - Cached Partner Profile

    @discardableResult
    func saveProfile(_ profile: PartnerUserProfile) -> Bool {
        guard let data = try? JSONEncoder().encode(profile) else {
            return false
        }
        return upsert(data: data, account: AccountKey.partnerProfile)
    }

    func readProfile() -> PartnerUserProfile? {
        guard let data = readData(account: AccountKey.partnerProfile) else {
            return nil
        }
        return try? JSONDecoder().decode(PartnerUserProfile.self, from: data)
    }

    func clearAll() {
        delete(account: AccountKey.sanctumToken)
        delete(account: AccountKey.partnerProfile)
    }

    // MARK: - Low-Level Security Operations

    private func upsert(data: Data, account: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }

        var insertQuery = baseQuery
        insertQuery[kSecValueData as String] = data
        insertQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        // Ensure clean state if update failed for a reason other than item-not-found
        if updateStatus != errSecItemNotFound {
            SecItemDelete(baseQuery as CFDictionary)
        }

        let addStatus = SecItemAdd(insertQuery as CFDictionary, nil)
        return addStatus == errSecSuccess
    }

    private func readData(account: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return data
    }

    private func delete(account: String) {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
