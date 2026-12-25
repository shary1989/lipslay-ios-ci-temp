import Foundation
import Combine
import Security

/// Non-sensitive metadata for Keychain-backed Multi-Account Switcher (`LOCK-202` / `LOCK-173`).
/// Bearer tokens are stored exclusively in iOS Keychain (`com.lipslay.Customerapp.saved_accounts`), NEVER in `UserDefaults`.
struct SavedAccountProfile: Codable, Identifiable, Equatable {
    let userId: Int
    var name: String
    var email: String
    var phone: String
    var avatar: String
    var role: String
    var isStaff: Bool
    var isDriver: Bool
    var lastUsedAt: TimeInterval

    var id: Int { userId }

    var normalizedLast9Digits: String {
        let digits = phone.filter(\.isNumber)
        guard digits.count >= 8 else { return "" }
        return digits.count >= 9 ? String(digits.suffix(9)) : digits
    }

    var displaySubtitle: String {
        if !phone.isEmpty { return phone }
        if !email.isEmpty { return email }
        return role
    }
}

/// Persisted session state (parity with the Android `SessionStore`).
/// Stores `lipslay_token` and saved-account tokens exclusively in iOS Keychain
/// (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) and automatically migrates & purges any legacy `UserDefaults` token on launch.
final class SessionStore: ObservableObject {
    static let shared = SessionStore()

    @Published private(set) var token: String?
    @Published private(set) var userId: Int
    @Published private(set) var name: String
    @Published private(set) var email: String
    @Published private(set) var phone: String
    @Published private(set) var avatar: String
    @Published private(set) var role: String
    @Published private(set) var isStaff: Bool
    @Published private(set) var isDriver: Bool
    @Published private(set) var savedAccounts: [SavedAccountProfile] = []
    @Published var selectedCity: String {
        didSet { d.set(selectedCity, forKey: K.selectedCity) }
    }

    private let d = UserDefaults.standard
    private static let keychainService = "com.lipslay.Customerapp.session"
    private static let keychainTokenAccount = "lipslay_token"
    private static let savedAccountsKeychainService = "com.lipslay.Customerapp.saved_accounts"

    private enum K {
        static let legacyToken = "lipslay_token"
        static let userId = "lipslay_user_id"
        static let name = "lipslay_name"
        static let email = "lipslay_email"
        static let phone = "lipslay_phone"
        static let avatar = "lipslay_avatar"
        static let role = "lipslay_role"
        static let isStaff = "lipslay_is_staff"
        static let isDriver = "lipslay_is_driver"
        static let selectedCity = "lipslay_selected_city"
        static let homeJson = "lipslay_home_json"
        static let homeEtag = "lipslay_home_etag"
        static let homeAt = "lipslay_home_at"
        static let onboardingSeen = "lipslay_onboarding_seen"
        static let bookingDraft = "lipslay_booking_draft"
        static let savedAccounts = "lipslay_saved_accounts_v1"
    }

    init() {
        let keychainToken = Self.readTokenFromKeychain()
        if let kt = keychainToken, !kt.isEmpty {
            token = kt
            if d.object(forKey: K.legacyToken) != nil {
                d.removeObject(forKey: K.legacyToken)
            }
        } else if let legacy = d.string(forKey: K.legacyToken), !legacy.isEmpty {
            Self.saveTokenToKeychain(legacy)
            d.removeObject(forKey: K.legacyToken)
            token = legacy
        } else {
            if d.object(forKey: K.legacyToken) != nil {
                d.removeObject(forKey: K.legacyToken)
            }
            token = nil
        }

        let loadedUid = d.integer(forKey: K.userId)
        let loadedName = d.string(forKey: K.name) ?? ""
        let loadedEmail = d.string(forKey: K.email) ?? ""
        let loadedPhone = d.string(forKey: K.phone) ?? ""
        let loadedAvatar = d.string(forKey: K.avatar) ?? ""
        let loadedRole = d.string(forKey: K.role) ?? "Customer"
        let loadedStaff = d.bool(forKey: K.isStaff)
        let loadedDriver = d.bool(forKey: K.isDriver)

        userId = loadedUid
        name = loadedName
        email = loadedEmail
        phone = loadedPhone
        avatar = loadedAvatar
        role = loadedRole
        isStaff = loadedStaff
        isDriver = loadedDriver
        selectedCity = d.string(forKey: K.selectedCity) ?? "dubai"
        savedAccounts = Self.loadSavedAccountsFromDefaults(d)

        // Seed currently logged-in non-driver account into Multi-Account Switcher if missing
        if let activeToken = token,
           !activeToken.isEmpty,
           loadedUid > 0,
           !loadedDriver,
           loadedRole.lowercased() != "driver" {
            upsertSavedAccount(
                token: activeToken,
                profile: SavedAccountProfile(
                    userId: loadedUid,
                    name: loadedName.isEmpty ? "Lipslay Member" : loadedName,
                    email: loadedEmail,
                    phone: loadedPhone,
                    avatar: loadedAvatar,
                    role: loadedRole,
                    isStaff: loadedStaff,
                    isDriver: false,
                    lastUsedAt: Date().timeIntervalSince1970
                )
            )
        }
    }

    var isLoggedIn: Bool { !(token?.isEmpty ?? true) }

    /// Non-driver saved accounts eligible for Customer App 1-tap switching (`LOCK-202` `getFastIsDriver()` guard).
    var switchableAccounts: [SavedAccountProfile] {
        savedAccounts
            .filter { !$0.isDriver && $0.role.lowercased() != "driver" }
            .sorted { $0.lastUsedAt > $1.lastUsedAt }
    }

    var selectedCityDisplayName: String {
        GeoCityStore.displayName(for: selectedCity)
    }

    func save(token: String,
              userId: Int,
              name: String,
              email: String = "",
              phone: String = "",
              avatar: String = "",
              role: String = "Customer",
              isStaff: Bool = false,
              isDriver: Bool = false) {
        let isDifferentAccount = (self.userId != userId)
        self.token = token
        self.userId = userId
        self.name = name

        if isDifferentAccount || !email.isEmpty {
            self.email = email
            d.set(email, forKey: K.email)
        }
        if isDifferentAccount || !phone.isEmpty {
            self.phone = phone
            d.set(phone, forKey: K.phone)
        }
        if isDifferentAccount || !avatar.isEmpty {
            self.avatar = avatar
            d.set(avatar, forKey: K.avatar)
        }

        self.role = role
        self.isStaff = isStaff
        self.isDriver = isDriver

        Self.saveTokenToKeychain(token)
        d.removeObject(forKey: K.legacyToken)
        d.set(userId, forKey: K.userId)
        d.set(name, forKey: K.name)
        d.set(role, forKey: K.role)
        d.set(isStaff, forKey: K.isStaff)
        d.set(isDriver, forKey: K.isDriver)

        // LOCK-202 / LOCK-207: Never save driver tokens in Customer Multi-Account Switcher
        if userId > 0 {
            if isDriver || role.lowercased() == "driver" {
                removeSavedAccount(userId: userId)
            } else {
                upsertSavedAccount(
                    token: token,
                    profile: SavedAccountProfile(
                        userId: userId,
                        name: name.isEmpty ? "Lipslay Member" : name,
                        email: self.email,
                        phone: self.phone,
                        avatar: self.avatar,
                        role: role,
                        isStaff: isStaff,
                        isDriver: false,
                        lastUsedAt: Date().timeIntervalSince1970
                    )
                )
            }
        }
    }

    func updateProfile(name: String, email: String, phone: String, avatar: String = "") {
        self.name = name
        self.email = email
        self.phone = phone
        if !avatar.isEmpty { self.avatar = avatar; d.set(avatar, forKey: K.avatar) }
        d.set(name, forKey: K.name)
        d.set(email, forKey: K.email)
        d.set(phone, forKey: K.phone)

        if userId > 0, let idx = savedAccounts.firstIndex(where: { $0.userId == userId }) {
            savedAccounts[idx].name = name.isEmpty ? savedAccounts[idx].name : name
            savedAccounts[idx].email = email
            savedAccounts[idx].phone = phone
            if !avatar.isEmpty {
                savedAccounts[idx].avatar = avatar
            }
            savedAccounts[idx].lastUsedAt = Date().timeIntervalSince1970
            persistSavedAccountsMetadata()
        }
    }

    @MainActor
    func updateToken(_ newToken: String) {
        let clean = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        self.token = clean
        Self.saveTokenToKeychain(clean)
        d.removeObject(forKey: K.legacyToken)
        if userId > 0 && !isDriver && role.lowercased() != "driver" {
            Self.saveAccountTokenToKeychain(clean, userId: userId)
        }
    }

    func clear() {
        token = nil
        userId = 0
        name = ""
        email = ""
        phone = ""
        avatar = ""
        role = "Customer"
        isStaff = false
        isDriver = false
        Self.deleteTokenFromKeychain()
        d.removeObject(forKey: K.legacyToken)
        d.removeObject(forKey: K.userId)
        d.removeObject(forKey: K.name)
        d.removeObject(forKey: K.email)
        d.removeObject(forKey: K.phone)
        d.removeObject(forKey: K.avatar)
        d.removeObject(forKey: K.role)
        d.removeObject(forKey: K.isStaff)
        d.removeObject(forKey: K.isDriver)
    }

    // MARK: - Multi-Account Switcher (`SavedAccountProfile` — `LOCK-202`)

    func tokenForSavedAccount(userId: Int) -> String? {
        guard userId > 0 else { return nil }
        return Self.readAccountTokenFromKeychain(userId: userId)
    }

    func removeSavedAccount(userId: Int) {
        Self.deleteAccountTokenFromKeychain(userId: userId)
        savedAccounts.removeAll { $0.userId == userId }
        persistSavedAccountsMetadata()
    }

    /// Atomically probes a saved account's Keychain token against `/account/me-summary` / `/getprofile`
    /// and switches the active session in `<1s` without revoking other saved accounts' tokens.
    @MainActor
    @discardableResult
    func switchToSavedAccount(_ account: SavedAccountProfile, api: ApiClient) async -> Bool {
        guard !account.isDriver, account.role.lowercased() != "driver" else {
            removeSavedAccount(userId: account.userId)
            return false
        }
        guard let candidateToken = tokenForSavedAccount(userId: account.userId),
              !candidateToken.isEmpty else {
            return false
        }
        guard let freshUser = await api.probeProfile(withBearerToken: candidateToken) else {
            // Token expired or was revoked on server — clear dead token from Keychain
            Self.deleteAccountTokenFromKeychain(userId: account.userId)
            return false
        }
        let freshIsDriver = freshUser.bool("is_driver") || freshUser.string("role").lowercased() == "driver"
        guard !freshIsDriver else {
            removeSavedAccount(userId: account.userId)
            return false
        }

        let resolvedUid = freshUser.int("id", default: account.userId)
        let resolvedName = freshUser.string("name", default: account.name.isEmpty ? "Lipslay Member" : account.name)
        let resolvedEmail = freshUser.string("email", default: account.email)
        let resolvedPhone = freshUser.string("number").isEmpty
            ? freshUser.string("phone", default: account.phone)
            : freshUser.string("number")
        let resolvedAvatar = freshUser.string("image").isEmpty
            ? freshUser.string("avatar", default: freshUser.string("photo", default: account.avatar))
            : freshUser.string("image")
        let resolvedRole = freshUser.string("role", default: account.role)
        let resolvedStaff = freshUser.bool("is_staff", default: account.isStaff)

        save(
            token: candidateToken,
            userId: resolvedUid,
            name: resolvedName,
            email: resolvedEmail,
            phone: resolvedPhone,
            avatar: resolvedAvatar,
            role: resolvedRole,
            isStaff: resolvedStaff,
            isDriver: false
        )
        BiometricService.shared.unlockedThisSession = true
        BiometricService.shared.recordLoginOrActivity()
        RealtimeChatClient.shared.unreadInboxCount = 0
        RealtimeChatClient.shared.ensureConnected()
        Task {
            await CustomerContactAutoObserver.shared.onUserAuthenticated(userId: resolvedUid)
        }
        return true
    }

    private func upsertSavedAccount(token: String, profile: SavedAccountProfile) {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty, profile.userId > 0, !profile.isDriver else { return }
        Self.saveAccountTokenToKeychain(cleanToken, userId: profile.userId)
        if let idx = savedAccounts.firstIndex(where: { $0.userId == profile.userId }) {
            savedAccounts[idx] = profile
        } else {
            savedAccounts.append(profile)
        }
        // Cap at 6 most-recently-used saved accounts
        if savedAccounts.count > 6 {
            let sorted = savedAccounts.sorted { $0.lastUsedAt > $1.lastUsedAt }
            let evicted = sorted.dropFirst(6)
            for old in evicted {
                Self.deleteAccountTokenFromKeychain(userId: old.userId)
            }
            savedAccounts = Array(sorted.prefix(6))
        } else {
            savedAccounts.sort { $0.lastUsedAt > $1.lastUsedAt }
        }
        persistSavedAccountsMetadata()
    }

    private func persistSavedAccountsMetadata() {
        if let data = try? JSONEncoder().encode(savedAccounts) {
            d.set(data, forKey: K.savedAccounts)
        }
    }

    private static func loadSavedAccountsFromDefaults(_ defaults: UserDefaults) -> [SavedAccountProfile] {
        guard let data = defaults.data(forKey: K.savedAccounts),
              let decoded = try? JSONDecoder().decode([SavedAccountProfile].self, from: data) else {
            return []
        }
        return decoded.filter { !$0.isDriver && $0.role.lowercased() != "driver" }
    }

    // MARK: - Keychain Helpers (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`)

    private static func saveTokenToKeychain(_ token: String) {
        guard let data = token.data(using: .utf8) else { return }
        deleteTokenFromKeychain()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainTokenAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func readTokenFromKeychain() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainTokenAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func deleteTokenFromKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainTokenAccount
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func saveAccountTokenToKeychain(_ token: String, userId: Int) {
        guard let data = token.data(using: .utf8) else { return }
        let accountKey = "acct_token_\(userId)"
        deleteAccountTokenFromKeychain(userId: userId)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: savedAccountsKeychainService,
            kSecAttrAccount as String: accountKey,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func readAccountTokenFromKeychain(userId: Int) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: savedAccountsKeychainService,
            kSecAttrAccount as String: "acct_token_\(userId)",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func deleteAccountTokenFromKeychain(userId: Int) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: savedAccountsKeychainService,
            kSecAttrAccount as String: "acct_token_\(userId)"
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Home cache (parity with `cachedHome()` / ETag logic)

    var homeJSON: [String: Any]? {
        guard let raw = d.string(forKey: K.homeJson),
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj
    }

    func saveHome(_ json: [String: Any], etag: String?) {
        if let data = try? JSONSerialization.data(withJSONObject: json),
           let raw = String(data: data, encoding: .utf8) {
            d.set(raw, forKey: K.homeJson)
        }
        d.set(etag, forKey: K.homeEtag)
        d.set(Date().timeIntervalSince1970, forKey: K.homeAt)
    }

    var homeEtag: String? { d.string(forKey: K.homeEtag) }
    var homeCachedAt: TimeInterval { d.double(forKey: K.homeAt) }

    // MARK: - Onboarding

    var onboardingSeen: Bool { d.bool(forKey: K.onboardingSeen) }
    func saveOnboardingSeen(_ seen: Bool) { d.set(seen, forKey: K.onboardingSeen) }

    // MARK: - Booking draft

    var bookingDraft: String? { d.string(forKey: K.bookingDraft) }
    func saveBookingDraft(_ draft: String) { d.set(draft, forKey: K.bookingDraft) }
}
