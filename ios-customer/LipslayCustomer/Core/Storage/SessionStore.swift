import Foundation
import Combine
import Security

/// Persisted session state (parity with the Android `SessionStore`).
/// Stores `lipslay_token` exclusively in iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`)
/// and automatically migrates & purges any legacy `UserDefaults` token on launch.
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
    @Published var selectedCity: String {
        didSet { d.set(selectedCity, forKey: K.selectedCity) }
    }

    private let d = UserDefaults.standard
    private static let keychainService = "com.lipslay.Customerapp.session"
    private static let keychainTokenAccount = "lipslay_token"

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

        userId = d.integer(forKey: K.userId)
        name = d.string(forKey: K.name) ?? ""
        email = d.string(forKey: K.email) ?? ""
        phone = d.string(forKey: K.phone) ?? ""
        avatar = d.string(forKey: K.avatar) ?? ""
        role = d.string(forKey: K.role) ?? "Customer"
        isStaff = d.bool(forKey: K.isStaff)
        isDriver = d.bool(forKey: K.isDriver)
        selectedCity = d.string(forKey: K.selectedCity) ?? "dubai"
    }

    var isLoggedIn: Bool { !(token?.isEmpty ?? true) }

    var selectedCityDisplayName: String {
        AppConfig.uaeCities.first(where: { $0.slug == selectedCity.lowercased() })?.name
            ?? selectedCity.capitalized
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
        self.token = token
        self.userId = userId
        self.name = name
        if !email.isEmpty { self.email = email; d.set(email, forKey: K.email) }
        if !phone.isEmpty { self.phone = phone; d.set(phone, forKey: K.phone) }
        if !avatar.isEmpty { self.avatar = avatar; d.set(avatar, forKey: K.avatar) }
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
    }

    func updateProfile(name: String, email: String, phone: String, avatar: String = "") {
        self.name = name
        self.email = email
        self.phone = phone
        if !avatar.isEmpty { self.avatar = avatar; d.set(avatar, forKey: K.avatar) }
        d.set(name, forKey: K.name)
        d.set(email, forKey: K.email)
        d.set(phone, forKey: K.phone)
    }

    @MainActor
    func updateToken(_ newToken: String) {
        let clean = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        self.token = clean
        Self.saveTokenToKeychain(clean)
        d.removeObject(forKey: K.legacyToken)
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
