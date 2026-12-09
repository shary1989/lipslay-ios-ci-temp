import SwiftUI
import UIKit
import Foundation
import CoreLocation
import LocalAuthentication
import Security
import Combine
import Observation
import CryptoKit

// MARK: - Driver Config & Multi-Host Fallback
enum DriverConfig {
    static let primaryApiBase = "https://lipslay.ae/api"
    static let fallbackHosts: [String] = [
        "https://lipslay.ae/api",
        "https://www.lipslay.ae/api",
        "https://backend.lipslay.com/api"
    ]
    static let mediaOrigin = "https://lipslay.ae"
    static let webOrigin = "https://lipslay.ae"
    static let supportEmail = "support@lipslay.com"
    static let appVersion = "1.0.18"
    static let buildNumber = 28
    static let versionCode = 26

    // Soketi / Pusher v7 Realtime Queue Constants (LOCK-171)
    static let pusherAppKey = "lipslay-prod-key"
    static let pusherHost = "sockets.lipslay.ae"
    static let pusherPort = 443
    static let pusherAuthEndpoint = "https://lipslay.ae/api/broadcasting/auth"
}

// MARK: - Email & UAE / PK Phone Identifier Normalizer (LOCK-171)
enum DriverPhoneNormalizer {
    static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("@") {
            return trimmed.lowercased()
        }
        var cleaned = trimmed.filter { $0.isNumber || $0 == "+" }
        if cleaned.hasPrefix("00") {
            cleaned = "+" + String(cleaned.dropFirst(2))
        }
        let digitsOnly = cleaned.filter { $0.isNumber }
        // UAE Local: 05XXXXXXXX (10 digits) -> +9715XXXXXXXX
        if cleaned.hasPrefix("05") && digitsOnly.count == 10 {
            return "+971" + String(digitsOnly.dropFirst())
        }
        // UAE Bare: 5XXXXXXXX (9 digits) -> +9715XXXXXXXX
        if cleaned.hasPrefix("5") && digitsOnly.count == 9 {
            return "+971" + digitsOnly
        }
        // UAE Country without +: 9715XXXXXXXX (12 digits)
        if !cleaned.hasPrefix("+") && digitsOnly.hasPrefix("971") && digitsOnly.count >= 11 {
            return "+" + digitsOnly
        }
        // PK Local: 03XXXXXXXXX (11 digits) -> +923XXXXXXXXX
        if cleaned.hasPrefix("03") && digitsOnly.count == 11 {
            return "+92" + String(digitsOnly.dropFirst())
        }
        // PK Country without +: 923XXXXXXXXX (12 digits)
        if !cleaned.hasPrefix("+") && digitsOnly.hasPrefix("923") && digitsOnly.count == 12 {
            return "+" + digitsOnly
        }
        return cleaned.isEmpty ? trimmed : cleaned
    }

    static func isPhoneIdentifier(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("@") else { return false }
        let digits = trimmed.filter { $0.isNumber }
        return digits.count >= 8
    }
}

// MARK: - Currency & Formatting Helpers
enum DriverMoney {
    static func format(_ amount: Double, currency: String = "AED") -> String {
        String(format: "%@ %.2f", currency, amount)
    }
}

enum DriverSlotFormatter {
    static func clean(_ raw: String?) -> String {
        guard let raw else { return "" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["null", "n/a", ""].contains(trimmed.lowercased()) { return "" }
        return trimmed
    }

    static func formatSlotWithAmPm(_ raw: String) -> String {
        let cleaned = clean(raw)
        if cleaned.isEmpty { return "" }
        let parts = cleaned
            .replacingOccurrences(of: "--", with: "|")
            .replacingOccurrences(of: "–", with: "|")
            .replacingOccurrences(of: " - ", with: "|")
            .split(separator: "|")
            .map { String($0).trimmingCharacters(in: .whitespaces) }

        func formatSingle(_ token: String) -> String {
            if token.isEmpty { return "" }
            if token.localizedCaseInsensitiveContains("am") || token.localizedCaseInsensitiveContains("pm") {
                return token.uppercased()
            }
            let comps = token.split(separator: ":")
            guard comps.count >= 2,
                  let h = Int(comps[0]),
                  let m = Int(comps[1]) else {
                return token
            }
            let amPm = h >= 12 ? "PM" : "AM"
            let h12: Int
            if h == 0 { h12 = 12 }
            else if h > 12 { h12 = h - 12 }
            else { h12 = h }
            return String(format: "%02d:%02d %@", h12, m, amPm)
        }

        let formatted = parts.map { formatSingle($0) }.filter { !$0.isEmpty }
        if formatted.isEmpty { return cleaned }
        if formatted.count >= 2 && formatted[0].caseInsensitiveCompare(formatted[1]) == .orderedSame {
            return formatted[0]
        }
        return formatted.joined(separator: " – ")
    }

    static func todayUaeString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        return formatter.string(from: Date())
    }
}

// MARK: - Media URL Resolver & Google Maps URL Parser (`LOCK-162`)
enum DriverMediaURL {
    static func resolve(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            return URL(string: raw) ?? URL(string: raw.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
        }
        let clean = raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
        let full = "\(DriverConfig.mediaOrigin)/\(clean)"
        return URL(string: full) ?? URL(string: full.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
    }
}

enum DriverGoogleMapURLParser {
    static func extractCoordinates(from rawUrl: String?) -> (lat: Double, lng: Double)? {
        guard let raw = rawUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let decoded = raw.removingPercentEncoding ?? raw
        let patterns = [
            #"@(-?\d{1,2}\.\d+),\s*(-?\d{1,3}\.\d+)"#,
            #"[?&](?:q|query|ll|daddr|destination)=(-?\d{1,2}\.\d+),\s*(-?\d{1,3}\.\d+)"#,
            #"!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)"#
        ]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat, options: []),
               let match = regex.firstMatch(in: decoded, options: [], range: NSRange(decoded.startIndex..., in: decoded)),
               match.numberOfRanges >= 3,
               let r1 = Range(match.range(at: 1), in: decoded),
               let r2 = Range(match.range(at: 2), in: decoded),
               let lat = Double(decoded[r1]),
               let lng = Double(decoded[r2]),
               abs(lat) <= 90, abs(lng) <= 180, (lat != 0 || lng != 0) {
                return (lat, lng)
            }
        }
        return nil
    }
}

// MARK: - JSON Dictionary Helper
struct DriverJSON {
    let raw: [String: Any]

    init(_ raw: [String: Any] = [:]) {
        self.raw = raw
    }

    func string(_ key: String, fallback: String = "") -> String {
        if let s = raw[key] as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t.lowercased() == "null" || t.lowercased() == "n/a") ? fallback : t
        }
        if let n = raw[key] as? NSNumber { return n.stringValue }
        return fallback
    }

    func int(_ key: String, fallback: Int = 0) -> Int {
        if let i = raw[key] as? Int { return i }
        if let n = raw[key] as? NSNumber { return n.intValue }
        if let s = raw[key] as? String, let i = Int(s.trimmingCharacters(in: .whitespaces)) { return i }
        return fallback
    }

    func double(_ key: String, fallback: Double = 0.0) -> Double {
        if let d = raw[key] as? Double { return d }
        if let n = raw[key] as? NSNumber { return n.doubleValue }
        if let s = raw[key] as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)) { return d }
        return fallback
    }

    func bool(_ key: String, fallback: Bool = false) -> Bool {
        if let b = raw[key] as? Bool { return b }
        if let n = raw[key] as? NSNumber { return n.intValue != 0 }
        if let s = raw[key] as? String {
            let l = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if ["1", "true", "yes", "on", "active", "online"].contains(l) { return true }
            if ["0", "false", "no", "off", "inactive", "offline"].contains(l) { return false }
        }
        return fallback
    }

    func object(_ key: String) -> DriverJSON? {
        if let dict = raw[key] as? [String: Any] { return DriverJSON(dict) }
        return nil
    }

    func array(_ key: String) -> [DriverJSON] {
        if let arr = raw[key] as? [[String: Any]] {
            return arr.map { DriverJSON($0) }
        }
        return []
    }
}

// MARK: - Stable Identifiable Row Wrapper for Dynamic SwiftUI Lists
struct DriverIdentifiableRow<Element>: Identifiable {
    let id: String
    let index: Int
    let element: Element
}

func driverStableRows<Element>(_ items: [Element], idProvider: (Element) -> String) -> [DriverIdentifiableRow<Element>] {
    var seen: [String: Int] = [:]
    return items.enumerated().map { idx, item in
        let raw = idProvider(item).trimmingCharacters(in: .whitespacesAndNewlines)
        let base = raw.isEmpty ? "row_\(idx)" : raw
        let count = (seen[base] ?? 0) + 1
        seen[base] = count
        let uniqueId = count == 1 ? base : "\(base)#\(count)"
        return DriverIdentifiableRow(id: uniqueId, index: idx, element: item)
    }
}

// MARK: - Keychain Secure Token Store (Replaces Plaintext UserDefaults + Seamless Migration)
enum DriverKeychain {
    private static let service = "com.lipslay.driver.auth"
    private static let tokenAccount = "driver_bearer_token"
    private static let vaultPinHashAccount = "driver_chat_vault_pin_hash"
    private static let legacyVaultPinDefaultsKey = "driver_chat_vault_pin"
    private static let apnsTokenAccount = "driver_apns_device_token"
    private static let fcmTokenAccount = "driver_fcm_device_token"
    private static let voipTokenAccount = "driver_pushkit_voip_token"

    private static func readItem(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @discardableResult
    private static func saveItem(_ value: String, account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            deleteItem(account: account)
            return true
        }

        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = matchQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    private static func deleteItem(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        _ = SecItemDelete(query as CFDictionary)
    }

    private static func migrateLegacyPushTokenIfNeeded(defaultsKey: String, account: String) {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: defaultsKey) != nil else { return }
        let legacy = (defaults.string(forKey: defaultsKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if legacy.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
            return
        }
        if readItem(account: account) != nil {
            defaults.removeObject(forKey: defaultsKey)
            return
        }
        if saveItem(legacy, account: account) {
            defaults.removeObject(forKey: defaultsKey)
        }
    }

    static func readApnsToken() -> String? {
        migrateLegacyPushTokenIfNeeded(defaultsKey: apnsTokenAccount, account: apnsTokenAccount)
        return readItem(account: apnsTokenAccount)
    }

    static func saveApnsToken(_ token: String) {
        if saveItem(token, account: apnsTokenAccount) {
            UserDefaults.standard.removeObject(forKey: apnsTokenAccount)
        }
    }

    static func deleteApnsToken() {
        deleteItem(account: apnsTokenAccount)
        UserDefaults.standard.removeObject(forKey: apnsTokenAccount)
    }

    static func readFcmToken() -> String? {
        migrateLegacyPushTokenIfNeeded(defaultsKey: fcmTokenAccount, account: fcmTokenAccount)
        return readItem(account: fcmTokenAccount)
    }

    static func saveFcmToken(_ token: String) {
        if saveItem(token, account: fcmTokenAccount) {
            UserDefaults.standard.removeObject(forKey: fcmTokenAccount)
        }
    }

    static func deleteFcmToken() {
        deleteItem(account: fcmTokenAccount)
        UserDefaults.standard.removeObject(forKey: fcmTokenAccount)
    }

    static func readVoipToken() -> String? {
        migrateLegacyPushTokenIfNeeded(defaultsKey: voipTokenAccount, account: voipTokenAccount)
        return readItem(account: voipTokenAccount)
    }

    static func saveVoipToken(_ token: String) {
        if saveItem(token, account: voipTokenAccount) {
            UserDefaults.standard.removeObject(forKey: voipTokenAccount)
        }
    }

    static func deleteVoipToken() {
        deleteItem(account: voipTokenAccount)
        UserDefaults.standard.removeObject(forKey: voipTokenAccount)
    }

    static func deleteAllPushTokens() {
        deleteApnsToken()
        deleteFcmToken()
        deleteVoipToken()
    }

    static func readToken() -> String? {
        readItem(account: tokenAccount)
    }

    static func saveToken(_ token: String) {
        saveItem(token, account: tokenAccount)
    }

    static func deleteToken() {
        deleteItem(account: tokenAccount)
    }

    private static func hashVaultPin(_ pin: String) -> String {
        let digest = SHA256.hash(data: Data(pin.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func migrateLegacyVaultPinIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: legacyVaultPinDefaultsKey) != nil else { return }
        if let legacyPin = defaults.string(forKey: legacyVaultPinDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           legacyPin.count == 4,
           readItem(account: vaultPinHashAccount) == nil {
            saveItem(hashVaultPin(legacyPin), account: vaultPinHashAccount)
        }
        defaults.removeObject(forKey: legacyVaultPinDefaultsKey)
    }

    static func hasVaultPin() -> Bool {
        migrateLegacyVaultPinIfNeeded()
        return readItem(account: vaultPinHashAccount) != nil
    }

    static func saveVaultPin(_ pin: String) {
        let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        saveItem(hashVaultPin(trimmed), account: vaultPinHashAccount)
        UserDefaults.standard.removeObject(forKey: legacyVaultPinDefaultsKey)
    }

    static func verifyVaultPin(_ pin: String) -> Bool {
        migrateLegacyVaultPinIfNeeded()
        guard let storedHash = readItem(account: vaultPinHashAccount) else { return false }
        return hashVaultPin(pin.trimmingCharacters(in: .whitespacesAndNewlines)) == storedHash
    }

    static func deleteVaultPin() {
        deleteItem(account: vaultPinHashAccount)
        UserDefaults.standard.removeObject(forKey: legacyVaultPinDefaultsKey)
    }
}

// MARK: - Driver Session Store (LOCK-171 Extended Persisted Fleet Profile + Biometric Keep-Alive)
@MainActor
final class DriverSessionStore: ObservableObject {
    static let shared = DriverSessionStore()

    @Published var token: String = ""
    @Published var userId: Int = 0
    @Published var name: String = ""
    @Published var email: String = ""
    @Published var phone: String = ""
    @Published var vehicleInfo: String = "Assigned Fleet Vehicle"
    @Published var approvalStatus: String = "Approved"
    @Published var apiBase: String = DriverConfig.primaryApiBase
    @Published var rememberMe: Bool = true
    @Published var dutyOn: Bool = false
    @Published var dutySet: Bool = false
    @Published var unreadNotifications: Int = 0
    @Published var dailyAppointmentsOnly: Bool = true
    @Published var unlockedThisLaunch: Bool = false

    // LOCK-171 Persisted Profile, Vehicle, Zone, Finance, Chat & KYC Fields
    @Published var avatarUrl: String = ""
    @Published var username: String = ""
    @Published var whatsapp: String = ""
    @Published var bio: String = ""
    @Published var plateNumber: String = ""
    @Published var vehicleColor: String = ""
    @Published var seatCapacity: Int = 4
    @Published var coveredEmirates: String = "Dubai, Sharjah, Ajman"
    @Published var radiusKm: Int = 25
    @Published var affiliateCode: String = ""
    @Published var affiliateLink: String = ""
    @Published var walletBalance: Double = 0.0
    @Published var isPercentageDriver: Bool = false
    @Published var unreadChatsCount: Int = 0
    @Published var biometricEnabled: Bool = true
    @Published var kycEmiratesId: String = ""
    @Published var kycLicense: String = ""
    @Published var kycMulkiya: String = ""
    @Published var kycPoliceClearance: String = ""
    @Published var kycStatus: String = ""
    @Published var kycEmiratesIdStatus: String = ""
    @Published var kycLicenseStatus: String = ""
    @Published var kycMulkiyaStatus: String = ""
    @Published var kycPoliceClearanceStatus: String = ""
    @Published var requestedJobsSubTab: Int? = nil
    @Published var requestedPastTripsAllHistory: Bool = false

    private let defaults = UserDefaults.standard

    var isLoggedIn: Bool {
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && userId > 0
    }

    init() {
        if let keychainToken = DriverKeychain.readToken(), !keychainToken.isEmpty {
            self.token = keychainToken
            if defaults.object(forKey: "driver_token") != nil {
                defaults.removeObject(forKey: "driver_token")
            }
        } else if let legacyToken = defaults.string(forKey: "driver_token")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !legacyToken.isEmpty {
            // Seamless one-time migration from plaintext UserDefaults into Keychain
            DriverKeychain.saveToken(legacyToken)
            defaults.removeObject(forKey: "driver_token")
            self.token = legacyToken
        } else {
            self.token = ""
        }
        self.userId = defaults.integer(forKey: "driver_user_id")
        self.name = defaults.string(forKey: "driver_name") ?? ""
        self.email = defaults.string(forKey: "driver_email") ?? ""
        self.phone = defaults.string(forKey: "driver_phone") ?? ""
        let storedVehicle = defaults.string(forKey: "driver_vehicle") ?? ""
        self.vehicleInfo = (storedVehicle.isEmpty || storedVehicle.contains("DXB-77291")) ? "Assigned Fleet Vehicle" : storedVehicle
        self.approvalStatus = defaults.string(forKey: "driver_approval") ?? "Approved"
        self.apiBase = defaults.string(forKey: "driver_api_base") ?? DriverConfig.primaryApiBase
        self.rememberMe = defaults.object(forKey: "driver_remember") as? Bool ?? true
        self.dutyOn = defaults.bool(forKey: "driver_duty_on")
        self.dutySet = defaults.bool(forKey: "driver_duty_set")
        self.dailyAppointmentsOnly = defaults.object(forKey: "driver_daily_only") as? Bool ?? true

        self.avatarUrl = defaults.string(forKey: "driver_avatar") ?? ""
        self.username = defaults.string(forKey: "driver_username") ?? ""
        self.whatsapp = defaults.string(forKey: "driver_whatsapp") ?? ""
        self.bio = defaults.string(forKey: "driver_bio") ?? ""
        self.plateNumber = defaults.string(forKey: "driver_plate_number") ?? ""
        self.vehicleColor = defaults.string(forKey: "driver_vehicle_color") ?? ""
        let savedSeats = defaults.integer(forKey: "driver_seat_capacity")
        self.seatCapacity = savedSeats > 0 ? savedSeats : 4
        let savedEmirates = defaults.string(forKey: "driver_covered_emirates") ?? ""
        self.coveredEmirates = savedEmirates.isEmpty ? "Dubai, Sharjah, Ajman" : savedEmirates
        let savedRadius = defaults.integer(forKey: "driver_radius_km")
        self.radiusKm = savedRadius > 0 ? savedRadius : 25
        self.affiliateCode = defaults.string(forKey: "driver_affiliate_code") ?? ""
        self.affiliateLink = defaults.string(forKey: "driver_affiliate_link") ?? ""
        self.walletBalance = defaults.double(forKey: "driver_wallet_balance")
        self.isPercentageDriver = defaults.bool(forKey: "driver_is_percentage")
        self.unreadChatsCount = defaults.integer(forKey: "driver_unread_chats_count")
        self.biometricEnabled = defaults.object(forKey: "driver_biometric_enabled") as? Bool ?? true
        self.kycEmiratesId = defaults.string(forKey: "driver_kyc_emirates_id") ?? ""
        self.kycLicense = defaults.string(forKey: "driver_kyc_license") ?? ""
        self.kycMulkiya = defaults.string(forKey: "driver_kyc_mulkiya") ?? ""
        self.kycPoliceClearance = defaults.string(forKey: "driver_kyc_police_clearance") ?? ""
        self.kycStatus = defaults.string(forKey: "driver_kyc_status") ?? ""
        self.kycEmiratesIdStatus = defaults.string(forKey: "driver_kyc_emirates_id_status") ?? ""
        self.kycLicenseStatus = defaults.string(forKey: "driver_kyc_license_status") ?? ""
        self.kycMulkiyaStatus = defaults.string(forKey: "driver_kyc_mulkiya_status") ?? ""
        self.kycPoliceClearanceStatus = defaults.string(forKey: "driver_kyc_police_clearance_status") ?? ""
    }

    func persistProfileFields() {
        defaults.set(name, forKey: "driver_name")
        defaults.set(email, forKey: "driver_email")
        defaults.set(phone, forKey: "driver_phone")
        defaults.set(vehicleInfo, forKey: "driver_vehicle")
        defaults.set(approvalStatus, forKey: "driver_approval")
        defaults.set(avatarUrl, forKey: "driver_avatar")
        defaults.set(username, forKey: "driver_username")
        defaults.set(whatsapp, forKey: "driver_whatsapp")
        defaults.set(bio, forKey: "driver_bio")
        defaults.set(plateNumber, forKey: "driver_plate_number")
        defaults.set(vehicleColor, forKey: "driver_vehicle_color")
        defaults.set(seatCapacity, forKey: "driver_seat_capacity")
        defaults.set(coveredEmirates, forKey: "driver_covered_emirates")
        defaults.set(radiusKm, forKey: "driver_radius_km")
        defaults.set(affiliateCode, forKey: "driver_affiliate_code")
        defaults.set(affiliateLink, forKey: "driver_affiliate_link")
        defaults.set(walletBalance, forKey: "driver_wallet_balance")
        defaults.set(isPercentageDriver, forKey: "driver_is_percentage")
        defaults.set(unreadChatsCount, forKey: "driver_unread_chats_count")
        defaults.set(biometricEnabled, forKey: "driver_biometric_enabled")
        defaults.set(kycEmiratesId, forKey: "driver_kyc_emirates_id")
        defaults.set(kycLicense, forKey: "driver_kyc_license")
        defaults.set(kycMulkiya, forKey: "driver_kyc_mulkiya")
        defaults.set(kycPoliceClearance, forKey: "driver_kyc_police_clearance")
        defaults.set(kycStatus, forKey: "driver_kyc_status")
        defaults.set(kycEmiratesIdStatus, forKey: "driver_kyc_emirates_id_status")
        defaults.set(kycLicenseStatus, forKey: "driver_kyc_license_status")
        defaults.set(kycMulkiyaStatus, forKey: "driver_kyc_mulkiya_status")
        defaults.set(kycPoliceClearanceStatus, forKey: "driver_kyc_police_clearance_status")
    }

    func setBiometricEnabled(_ enabled: Bool) {
        self.biometricEnabled = enabled
        defaults.set(enabled, forKey: "driver_biometric_enabled")
    }

    func setUnreadChatsCount(_ count: Int) {
        let clamped = max(0, count)
        if self.unreadChatsCount != clamped {
            self.unreadChatsCount = clamped
            defaults.set(clamped, forKey: "driver_unread_chats_count")
        }
    }

    func setWalletBalance(_ balance: Double) {
        self.walletBalance = balance
        defaults.set(balance, forKey: "driver_wallet_balance")
    }

    func saveSession(token: String, user: DriverJSON, root: String, remember: Bool) {
        self.token = token
        let uid = user.int("id", fallback: user.int("user_id"))
        self.userId = uid > 0 ? uid : (self.userId > 0 ? self.userId : 0)
        self.name = user.string("name", fallback: self.name.isEmpty ? "Lipslay Driver" : self.name)
        let em = user.string("email")
        if !em.isEmpty { self.email = em }
        let ph = user.string("phone", fallback: user.string("number"))
        if !ph.isEmpty { self.phone = ph }
        let av = user.string("avatar_url", fallback: user.string("avatar", fallback: user.string("image")))
        if !av.isEmpty { self.avatarUrl = av }
        let uname = user.string("username")
        if !uname.isEmpty { self.username = uname }
        let wa = user.string("whatsapp")
        if !wa.isEmpty { self.whatsapp = wa }
        let bioVal = user.string("bio")
        if !bioVal.isEmpty { self.bio = bioVal }
        if user.raw["is_percentage_driver"] != nil || user.raw["commission_type"] != nil {
            self.isPercentageDriver = user.bool("is_percentage_driver", fallback: user.string("commission_type").lowercased().contains("percent"))
        }
        if user.raw["wallet_balance"] != nil || user.raw["balance"] != nil {
            self.walletBalance = user.double("wallet_balance", fallback: user.double("balance", fallback: self.walletBalance))
        }
        let aff = user.string("affiliate_code", fallback: user.string("vanity_code"))
        if !aff.isEmpty {
            self.affiliateCode = aff
            self.affiliateLink = user.string("affiliate_link", fallback: "\(DriverConfig.webOrigin)/r/\(aff)")
        } else if self.affiliateCode.isEmpty && self.userId > 0 {
            self.affiliateCode = "DRIVER-\(self.userId)"
            self.affiliateLink = "\(DriverConfig.webOrigin)/r/DRIVER-\(self.userId)"
        }

        self.apiBase = root
        self.rememberMe = remember
        self.unlockedThisLaunch = true
        DriverBiometricAuth.recordLoginOrActivity()

        DriverKeychain.saveToken(self.token)
        defaults.removeObject(forKey: "driver_token")
        defaults.set(self.userId, forKey: "driver_user_id")
        defaults.set(self.userId, forKey: "lipslay_driver_user_id")
        defaults.set(self.apiBase, forKey: "driver_api_base")
        defaults.set(self.rememberMe, forKey: "driver_remember")
        persistProfileFields()

        Task { @MainActor in
            await DriverVoipCallManager.shared.syncPushTokensOnLogin()
        }
    }

    func setDuty(_ on: Bool) {
        self.dutyOn = on
        self.dutySet = true
        defaults.set(on, forKey: "driver_duty_on")
        defaults.set(true, forKey: "driver_duty_set")
        DriverLocationTracker.shared.syncWithDuty(isLoggedIn: isLoggedIn, dutyOn: on)
        if isLoggedIn && on {
            DriverQueueRealtime.shared.connectIfNeeded()
        } else {
            DriverQueueRealtime.shared.disconnect()
        }
    }

    func applyBootstrap(_ boot: DriverJSON, refreshDuty: Bool) {
        let unread = boot.int("unread_notifications", fallback: unreadNotifications)
        self.unreadNotifications = unread
        if boot.raw["unread_chats_count"] != nil || boot.raw["unread_messages"] != nil {
            setUnreadChatsCount(boot.int("unread_chats_count", fallback: boot.int("unread_messages", fallback: unreadChatsCount)))
        }
        let v = boot.string("vehicle", fallback: boot.string("vehicle_info"))
        if !v.isEmpty {
            self.vehicleInfo = v
        }
        let st = boot.string("approval_status", fallback: boot.string("kyc_status"))
        if !st.isEmpty {
            self.approvalStatus = st.capitalized
        }
        let av = boot.string("avatar_url", fallback: boot.string("avatar", fallback: boot.object("user")?.string("avatar") ?? ""))
        if !av.isEmpty { self.avatarUrl = av }
        let uname = boot.string("username", fallback: boot.object("user")?.string("username") ?? "")
        if !uname.isEmpty { self.username = uname }
        let wa = boot.string("whatsapp", fallback: boot.object("user")?.string("whatsapp") ?? "")
        if !wa.isEmpty { self.whatsapp = wa }
        let bioVal = boot.string("bio", fallback: boot.object("user")?.string("bio") ?? "")
        if !bioVal.isEmpty { self.bio = bioVal }
        let plate = boot.string("plate_number", fallback: boot.string("plate"))
        if !plate.isEmpty { self.plateNumber = plate }
        let vColor = boot.string("vehicle_color", fallback: boot.string("color"))
        if !vColor.isEmpty { self.vehicleColor = vColor }
        let seats = boot.int("seat_capacity", fallback: boot.int("seats"))
        if seats > 0 { self.seatCapacity = seats }
        let emirates = boot.string("covered_emirates", fallback: boot.string("zones"))
        if !emirates.isEmpty { self.coveredEmirates = emirates }
        let rad = boot.int("radius_km", fallback: boot.int("radius"))
        if rad > 0 { self.radiusKm = rad }
        let aff = boot.string("affiliate_code", fallback: boot.string("vanity_code"))
        if !aff.isEmpty {
            self.affiliateCode = aff
            self.affiliateLink = boot.string("affiliate_link", fallback: "\(DriverConfig.webOrigin)/r/\(aff)")
        } else if self.affiliateCode.isEmpty && self.userId > 0 {
            self.affiliateCode = "DRIVER-\(self.userId)"
            self.affiliateLink = "\(DriverConfig.webOrigin)/r/DRIVER-\(self.userId)"
        }
        if boot.raw["wallet_balance"] != nil || boot.raw["balance"] != nil {
            self.walletBalance = boot.double("wallet_balance", fallback: boot.double("balance", fallback: self.walletBalance))
        }
        if boot.raw["is_percentage_driver"] != nil || boot.raw["driver_type"] != nil || boot.raw["commission_type"] != nil {
            let dType = boot.string("driver_type", fallback: boot.string("commission_type")).lowercased()
            self.isPercentageDriver = boot.bool("is_percentage_driver", fallback: dType.contains("percent"))
        }
        let overallKyc = boot.string("kyc_status", fallback: boot.string("approval_status"))
        if !overallKyc.isEmpty { self.kycStatus = overallKyc }
        let kycObj = boot.object("kyc")
        let eid = kycObj?.string("emirates_id_url", fallback: kycObj?.string("emirates_id") ?? "") ?? boot.string("emirates_id_url")
        let topEid = boot.string("emirates_id_url")
        if !eid.isEmpty { self.kycEmiratesId = eid } else if !topEid.isEmpty { self.kycEmiratesId = topEid }
        let lic = kycObj?.string("license_url", fallback: kycObj?.string("license") ?? "") ?? boot.string("license_url")
        let topLic = boot.string("license_url")
        if !lic.isEmpty { self.kycLicense = lic } else if !topLic.isEmpty { self.kycLicense = topLic }
        let mul = kycObj?.string("mulkiya_url", fallback: kycObj?.string("mulkiya") ?? "") ?? boot.string("mulkiya_url")
        let topMul = boot.string("mulkiya_url")
        if !mul.isEmpty { self.kycMulkiya = mul } else if !topMul.isEmpty { self.kycMulkiya = topMul }
        let pol = kycObj?.string("police_clearance_url", fallback: kycObj?.string("police_clearance") ?? "") ?? boot.string("police_clearance_url")
        let topPol = boot.string("police_clearance_url")
        if !pol.isEmpty { self.kycPoliceClearance = pol } else if !topPol.isEmpty { self.kycPoliceClearance = topPol }

        let eidStatus = kycObj?.string("emirates_id_status") ?? ""
        let topEidStatus = boot.string("emirates_id_status")
        if !eidStatus.isEmpty { self.kycEmiratesIdStatus = eidStatus } else if !topEidStatus.isEmpty { self.kycEmiratesIdStatus = topEidStatus }
        let licStatus = kycObj?.string("license_status") ?? ""
        let topLicStatus = boot.string("license_status")
        if !licStatus.isEmpty { self.kycLicenseStatus = licStatus } else if !topLicStatus.isEmpty { self.kycLicenseStatus = topLicStatus }
        let mulStatus = kycObj?.string("mulkiya_status") ?? ""
        let topMulStatus = boot.string("mulkiya_status")
        if !mulStatus.isEmpty { self.kycMulkiyaStatus = mulStatus } else if !topMulStatus.isEmpty { self.kycMulkiyaStatus = topMulStatus }
        let polStatus = kycObj?.string("police_clearance_status", fallback: kycObj?.string("clearance_status") ?? "") ?? ""
        let topPolStatus = boot.string("police_clearance_status", fallback: boot.string("clearance_status"))
        if !polStatus.isEmpty { self.kycPoliceClearanceStatus = polStatus } else if !topPolStatus.isEmpty { self.kycPoliceClearanceStatus = topPolStatus }
        persistProfileFields()

        if refreshDuty || !dutySet {
            let serverDuty = dutySet ? dutyOn : boot.bool("duty_on", fallback: dutyOn)
            self.dutyOn = serverDuty
            DriverLocationTracker.shared.syncWithDuty(isLoggedIn: isLoggedIn, dutyOn: serverDuty)
            if isLoggedIn && serverDuty {
                DriverQueueRealtime.shared.connectIfNeeded()
            } else {
                DriverQueueRealtime.shared.disconnect()
            }
        }
    }

    func setDailyAppointmentsOnly(_ value: Bool) {
        self.dailyAppointmentsOnly = value
        defaults.set(value, forKey: "driver_daily_only")
    }

    func clear() {
        token = ""
        userId = 0
        name = ""
        email = ""
        phone = ""
        avatarUrl = ""
        username = ""
        whatsapp = ""
        bio = ""
        vehicleInfo = "Assigned Fleet Vehicle"
        approvalStatus = "Approved"
        plateNumber = ""
        vehicleColor = ""
        seatCapacity = 4
        coveredEmirates = "Dubai, Sharjah, Ajman"
        radiusKm = 25
        affiliateCode = ""
        affiliateLink = ""
        walletBalance = 0.0
        isPercentageDriver = false
        dutyOn = false
        dutySet = false
        unreadNotifications = 0
        unreadChatsCount = 0
        unlockedThisLaunch = false
        kycEmiratesId = ""
        kycLicense = ""
        kycMulkiya = ""
        kycPoliceClearance = ""
        kycStatus = ""
        kycEmiratesIdStatus = ""
        kycLicenseStatus = ""
        kycMulkiyaStatus = ""
        kycPoliceClearanceStatus = ""
        requestedJobsSubTab = nil
        requestedPastTripsAllHistory = false

        let keysToRemove = [
            "driver_token", "driver_user_id", "lipslay_driver_user_id",
            "driver_name", "driver_email", "driver_phone",
            "driver_vehicle", "driver_approval", "driver_avatar",
            "driver_username", "driver_whatsapp", "driver_bio",
            "driver_plate_number", "driver_vehicle_color", "driver_seat_capacity",
            "driver_covered_emirates", "driver_radius_km",
            "driver_affiliate_code", "driver_affiliate_link",
            "driver_wallet_balance", "driver_is_percentage",
            "driver_duty_on", "driver_duty_set", "driver_unread_chats_count",
            "driver_kyc_emirates_id", "driver_kyc_license",
            "driver_kyc_mulkiya", "driver_kyc_police_clearance",
            "driver_kyc_status", "driver_kyc_emirates_id_status",
            "driver_kyc_license_status", "driver_kyc_mulkiya_status",
            "driver_kyc_police_clearance_status"
        ]
        for k in keysToRemove {
            defaults.removeObject(forKey: k)
        }
        DriverKeychain.deleteToken()
        DriverKeychain.deleteVaultPin()
        DriverBookingStore.shared.clear()
        DriverLocationTracker.shared.syncWithDuty(isLoggedIn: false, dutyOn: false)
    }

    func unbindPushTokensBeforeLogout() async {
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let voipToken = DriverKeychain.readVoipToken() ?? ""
        let fcmToken = DriverKeychain.readFcmToken() ?? ""
        let apnsToken = DriverKeychain.readApnsToken() ?? ""
        let deviceToken = fcmToken.isEmpty ? apnsToken : fcmToken
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                let payload: [String: Any] = [
                    "platform": "ios",
                    "app": "driver",
                    "app_type": "driver",
                    "voip_token": voipToken,
                    "fcm_token": fcmToken,
                    "apns_token": apnsToken,
                    "device_token": deviceToken
                ]
                for unbindPath in ["/notifications/unbind-token", "/v1/notifications/unbind-token"] {
                    if Task.isCancelled { break }
                    if (try? await DriverApiClient.shared.request(
                        "POST",
                        path: unbindPath,
                        body: payload,
                        timeoutInterval: 2.5
                    )) != nil {
                        break
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
            _ = await group.next()
            group.cancelAll()
        }
    }

    func deleteAccountAndSignOut() async throws {
        await unbindPushTokensBeforeLogout()
        _ = try? await DriverApiClient.shared.post("/v1/presence/heartbeat", body: [
            "status": "offline",
            "is_foreground": false
        ])
        _ = try? await DriverApiClient.shared.post("/driver/device/unregister", body: [
            "platform": "ios",
            "app_type": "driver"
        ])

        var deleted = false
        var lastError: Error?

        do {
            _ = try await DriverApiClient.shared.post("/driver/request-deletion", body: [
                "user_id": userId,
                "reason": "user_requested_permanent_deletion"
            ])
            deleted = true
        } catch {
            lastError = error
        }

        guard deleted else {
            throw lastError ?? DriverApiError.message("Could not verify account deletion with Lipslay servers. Please check your internet connection and try again.", 0)
        }

        DriverQueueRealtime.shared.disconnect()
        DriverVoipCallManager.shared.stopWatchingAndEndAll()
        DriverIncomingCallWatcher.shared.stopWatching()
        DriverBookingStore.shared.clear()
        DriverBiometricAuth.clearSavedCredentials()

        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let bookingsFile = appSupport.appendingPathComponent("driver_bookings.json")
            try? FileManager.default.removeItem(at: bookingsFile)
        }

        let residualKeys = [
            "driver_pushkit_voip_token",
            "driver_fcm_device_token",
            "driver_apns_device_token",
            "driver_blocked_conv_ids",
            "driver_blocked_user_ids",
            "driver_deleted_for_me_msg_ids",
            "driver_starred_msg_keys",
            "driver_starred_msg_payloads",
            "driver_saved_reel_ids",
            "driver_viewed_story_ids",
            "driver_contacts_privacy_enabled"
        ]
        for key in residualKeys {
            defaults.removeObject(forKey: key)
        }
        DriverKeychain.deleteAllPushTokens()

        clear()
    }
}

// MARK: - Driver Biometric Helper + 1-Hour Keep-Alive + Keychain Quick Login (LOCK-171)
enum DriverBiometricAuth {
    private static let keepAliveKey = "driver_keepalive_last_activity_ts"
    private static let keychainService = "com.lipslay.driverpartner.biometric"
    private static let keychainAccount = "saved_driver_credentials"
    private static let keepAliveWindowSeconds: TimeInterval = 3600.0 // 1 hour

    static func recordLoginOrActivity() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: keepAliveKey)
    }

    static func isWithinOneHourKeepAlive() -> Bool {
        let last = UserDefaults.standard.double(forKey: keepAliveKey)
        guard last > 0 else { return false }
        let elapsed = Date().timeIntervalSince1970 - last
        return elapsed >= 0 && elapsed < keepAliveWindowSeconds
    }

    static func saveCredentials(identifier: String, password: String) {
        let cleanId = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty, !password.isEmpty else { return }
        let dict: [String: String] = ["identifier": cleanId, "password": password]
        guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return }

        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecSuccess {
            UserDefaults.standard.set(true, forKey: "driver_has_saved_biometric_creds")
        }
    }

    static func loadSavedCredentials() -> (identifier: String, password: String)? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let id = dict["identifier"],
              let pw = dict["password"],
              !id.isEmpty, !pw.isEmpty else {
            return nil
        }
        return (id, pw)
    }

    static func clearSavedCredentials() {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(deleteQuery as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "driver_has_saved_biometric_creds")
        UserDefaults.standard.removeObject(forKey: keepAliveKey)
    }

    static func hasSavedBiometricLogin() -> Bool {
        let biometricEnabled = UserDefaults.standard.object(forKey: "driver_biometric_enabled") as? Bool ?? true
        guard biometricEnabled else { return false }
        return loadSavedCredentials() != nil
    }

    static func canEvaluateDeviceAuthentication() -> Bool {
        let context = LAContext()
        var authError: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError)
    }

    static func authenticate(reason: String = "Unlock your Lipslay Driver session", completion: @escaping @MainActor (Bool) -> Void) {
        let context = LAContext()
        var authError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                Task { @MainActor in
                    if success {
                        recordLoginOrActivity()
                    }
                    completion(success)
                }
            }
        } else {
            Task { @MainActor in
                completion(false)
            }
        }
    }
}

// MARK: - Always-On Duty-Gated Background GPS Tracker (`UniversalGpsTrackerEngine` Parity)
@MainActor
final class DriverLocationTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = DriverLocationTracker()

    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published var lastCoordinate: CLLocationCoordinate2D?
    @Published var isTrackingActive: Bool = false
    @Published var showDisclosureSheet: Bool = false

    private let manager = CLLocationManager()
    private var lastPostTime: TimeInterval = 0
    private var pendingStartAfterGrant = false
    private var pendingAlwaysUpgrade = false
    private var consecutive401Count: Int = 0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 15
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        self.authorizationStatus = manager.authorizationStatus
    }

    var hasPermission: Bool {
        authorizationStatus == .authorizedAlways || authorizationStatus == .authorizedWhenInUse
    }

    private func configureBackgroundLocationIfSupported() {
        manager.pausesLocationUpdatesAutomatically = false
        let bgModes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        if bgModes.contains("location") && hasPermission {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
        }
    }

    func requestPermissionWithDisclosure() {
        if authorizationStatus == .authorizedAlways {
            startTrackingIfPermitted()
        } else if authorizationStatus == .authorizedWhenInUse {
            manager.requestAlwaysAuthorization()
            startTrackingIfPermitted()
        } else {
            showDisclosureSheet = true
        }
    }

    func confirmDisclosureAndRequestSystemPermission() {
        showDisclosureSheet = false
        pendingStartAfterGrant = true
        pendingAlwaysUpgrade = true
        if authorizationStatus == .authorizedWhenInUse {
            manager.requestAlwaysAuthorization()
            startTrackingIfPermitted()
        } else {
            manager.requestWhenInUseAuthorization()
        }
    }

    func syncWithDuty(isLoggedIn: Bool, dutyOn: Bool) {
        if isLoggedIn && dutyOn && hasPermission {
            consecutive401Count = 0
            startTrackingIfPermitted()
        } else {
            stopTracking()
        }
    }

    func startTrackingIfPermitted() {
        guard hasPermission else { return }
        configureBackgroundLocationIfSupported()
        manager.startUpdatingLocation()
        manager.startMonitoringSignificantLocationChanges()
        isTrackingActive = true
    }

    func stopTracking() {
        manager.stopUpdatingLocation()
        manager.stopMonitoringSignificantLocationChanges()
        let bgModes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        if bgModes.contains("location") {
            manager.allowsBackgroundLocationUpdates = false
            manager.showsBackgroundLocationIndicator = false
        }
        isTrackingActive = false
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorizationStatus = status
            if status == .authorizedWhenInUse && self.pendingAlwaysUpgrade {
                self.pendingAlwaysUpgrade = false
                self.manager.requestAlwaysAuthorization()
            }
            if self.pendingStartAfterGrant && (status == .authorizedWhenInUse || status == .authorizedAlways) {
                self.pendingStartAfterGrant = false
                if DriverSessionStore.shared.isLoggedIn && DriverSessionStore.shared.dutyOn {
                    self.startTrackingIfPermitted()
                }
            } else if status == .authorizedAlways && DriverSessionStore.shared.isLoggedIn && DriverSessionStore.shared.dutyOn {
                self.startTrackingIfPermitted()
            } else if status == .denied || status == .restricted {
                self.stopTracking()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let lat = loc.coordinate.latitude
        let lng = loc.coordinate.longitude
        let speed = max(0.0, loc.speed)
        let heading = max(0.0, loc.course)
        let accuracy = max(0.0, loc.horizontalAccuracy)

        Task { @MainActor in
            self.lastCoordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            guard DriverSessionStore.shared.isLoggedIn && DriverSessionStore.shared.dutyOn else {
                self.stopTracking()
                return
            }
            let now = Date().timeIntervalSince1970
            guard now - self.lastPostTime >= 8.0 else { return }
            self.lastPostTime = now

            let payload: [String: Any] = [
                "latitude": lat,
                "longitude": lng,
                "lat": lat,
                "lng": lng,
                "speed": speed,
                "heading": heading,
                "accuracy": accuracy,
                "timestamp": Int(now * 1000)
            ]
            do {
                _ = try await DriverApiClient.shared.post("/driver/location", body: payload)
                self.consecutive401Count = 0
            } catch let DriverApiError.message(_, code) {
                if code == 401 {
                    self.consecutive401Count += 1
                    if self.consecutive401Count >= 3 {
                        self.stopTracking()
                    }
                    return
                }
                if code == 404 {
                    do {
                        _ = try await DriverApiClient.shared.post("/tracking/update", body: payload)
                        self.consecutive401Count = 0
                    } catch let DriverApiError.message(_, fbCode) where fbCode == 401 {
                        self.consecutive401Count += 1
                        if self.consecutive401Count >= 3 {
                            self.stopTracking()
                        }
                    } catch {}
                }
            } catch {}
        }
    }
}

// MARK: - Driver API Client
enum DriverApiError: LocalizedError {
    case message(String, Int)

    var errorDescription: String? {
        switch self {
        case .message(let msg, _):
            return msg
        }
    }
}

final class DriverApiClient: @unchecked Sendable {
    static let shared = DriverApiClient()
    /// LOCK-147 Pillar 2: Strict Foreground-Only Presence flag attached as `X-App-Foreground: 1|0`.
    static var isAppInForeground: Bool = true

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 35
        return URLSession(configuration: config)
    }()

    private static let alwaysNonFatal401PathFragments: [String] = [
        "/calls", "/rtc-config", "/voip-token", "/ads",
        "/broadcasting", "/presence", "/online",
        "/tracking", "/location", "/device", "/logout"
    ]

    private static let readOnlyNonFatal401PathFragments: [String] = [
        "/messenger", "/chat", "/notifications",
        "/rewards", "/reels", "/stories"
    ]

    static func isNonFatal401Path(_ path: String, method: String = "GET") -> Bool {
        let lowerPath = path.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normPath = lowerPath.hasPrefix("/") ? lowerPath : "/\(lowerPath)"
        if alwaysNonFatal401PathFragments.contains(where: { normPath.contains($0) }) {
            return true
        }
        if normPath.hasSuffix("/notification")
            || normPath.contains("/notification/")
            || normPath.contains("/notification?") {
            return true
        }
        if method.uppercased() == "GET" {
            return readOnlyNonFatal401PathFragments.contains(where: { normPath.contains($0) })
        }
        return false
    }

    func safeBuildURL(_ path: String, root: String) throws -> URL {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else {
            throw DriverApiError.message("Invalid empty endpoint", 0)
        }
        if trimmedPath.hasPrefix("http://") || trimmedPath.hasPrefix("https://") {
            if let u = URL(string: trimmedPath) { return u }
            if let encoded = trimmedPath.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
               let u = URL(string: encoded) {
                return u
            }
            throw DriverApiError.message("Invalid URL", 0)
        }
        var base = root.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { base = DriverConfig.primaryApiBase }
        while base.hasSuffix("/") { base.removeLast() }
        var clean = trimmedPath
        while clean.hasPrefix("/") { clean.removeFirst() }
        let combined = "\(base)/\(clean)"
        if let u = URL(string: combined) {
            return u
        }
        if let encoded = combined.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
           let u = URL(string: encoded) {
            return u
        }
        throw DriverApiError.message("Invalid endpoint \(path)", 0)
    }

    private func buildURL(_ path: String, root: String) throws -> URL {
        try safeBuildURL(path, root: root)
    }

    private func extractErrorMessage(_ json: DriverJSON, statusCode: Int, fallback: String) -> String {
        if let errs = json.raw["errors"] as? [String: Any] {
            for (_, val) in errs {
                if let arr = val as? [String], let first = arr.first, !first.isEmpty {
                    return first
                }
            }
        }
        let msg = json.string("message")
        if !msg.isEmpty && !msg.hasPrefix("{") && !msg.hasPrefix("[") { return msg }
        let err = json.string("error")
        if !err.isEmpty && !err.hasPrefix("{") && !err.hasPrefix("[") { return err }
        if statusCode == 401 { return "Sign in to continue." }
        return fallback
    }

    func request(
        _ method: String,
        path: String,
        body: [String: Any]? = nil,
        withAuth: Bool = true,
        customRoot: String? = nil,
        timeoutInterval: TimeInterval? = nil
    ) async throws -> DriverJSON {
        let token = await MainActor.run { DriverSessionStore.shared.token }
        let savedRoot = await MainActor.run { DriverSessionStore.shared.apiBase }
        let root = customRoot ?? savedRoot
        let url = try buildURL(path, root: root)

        var req = URLRequest(url: url)
        req.httpMethod = method
        if let timeoutInterval {
            req.timeoutInterval = timeoutInterval
        }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ios-driver", forHTTPHeaderField: "X-App-Platform")
        req.setValue("driver", forHTTPHeaderField: "X-Lipslay-App")
        req.setValue(Self.isAppInForeground ? "1" : "0", forHTTPHeaderField: "X-App-Foreground")

        if withAuth && !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        if let body {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw DriverApiError.message("Cannot reach Lipslay. Check internet or turn VPN off.", 0)
        }

        let code = (response as? HTTPURLResponse)?.statusCode ?? 500

        // LOCK-171 Critical 401/403 Guard: Do NOT clear session during 1-hour keep-alive OR background/non-critical paths
        let isBackgroundPath = Self.isNonFatal401Path(path, method: method)
        if (code == 401 || code == 403) && withAuth && !token.isEmpty && !isBackgroundPath && !DriverBiometricAuth.isWithinOneHourKeepAlive() {
            await MainActor.run {
                DriverSessionStore.shared.clear()
            }
        }

        let parsed: DriverJSON
        if data.isEmpty {
            parsed = DriverJSON([:])
        } else if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            parsed = DriverJSON(dict)
        } else if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            parsed = DriverJSON(["data": arr, "orders": arr, "jobs": arr])
        } else {
            let text = String(data: data, encoding: .utf8) ?? ""
            parsed = DriverJSON(["message": text])
        }

        guard (200...299).contains(code) else {
            throw DriverApiError.message(extractErrorMessage(parsed, statusCode: code, fallback: "Request failed (\(code))"), code)
        }

        // M5 Fix: Read duty_on from server response if present, fallback to request body
        if path.hasPrefix("/driver/duty") {
            let requestedDuty = (body?["duty_on"] as? Bool) ?? false
            let resolvedDuty = parsed.raw["duty_on"] != nil ? parsed.bool("duty_on", fallback: requestedDuty) : requestedDuty
            await MainActor.run {
                DriverSessionStore.shared.setDuty(resolvedDuty)
            }
        }

        return parsed
    }

    func get(_ path: String) async throws -> DriverJSON {
        try await request("GET", path: path)
    }

    func post(_ path: String, body: [String: Any] = [:]) async throws -> DriverJSON {
        try await request("POST", path: path, body: body)
    }

    func put(_ path: String, body: [String: Any] = [:]) async throws -> DriverJSON {
        try await request("PUT", path: path, body: body)
    }

    func patch(_ path: String, body: [String: Any] = [:]) async throws -> DriverJSON {
        try await request("PATCH", path: path, body: body)
    }

    func delete(_ path: String, body: [String: Any] = [:]) async throws -> DriverJSON {
        try await request("DELETE", path: path, body: body)
    }

    // Multi-host login supporting Email OR UAE/PK Phone (05... -> +9715...) + Biometric Keychain persistence
    func login(email: String, password: String, remember: Bool) async throws -> DriverJSON {
        let savedRoot = await MainActor.run { DriverSessionStore.shared.apiBase }
        var hosts: [String] = []
        if !savedRoot.isEmpty { hosts.append(savedRoot) }
        for h in DriverConfig.fallbackHosts where !hosts.contains(h) {
            hosts.append(h)
        }

        let normalized = DriverPhoneNormalizer.normalize(email)
        let isPhone = DriverPhoneNormalizer.isPhoneIdentifier(email)
        var payload: [String: Any] = [
            "email": normalized,
            "login": normalized,
            "password": password
        ]
        if isPhone {
            payload["phone"] = normalized
        }

        var lastMessage = "Wrong email/phone or password."
        var lastCode = 401

        for host in hosts {
            for path in ["/driver/login", "/login"] {
                do {
                    let res = try await request("POST", path: path, body: payload, withAuth: false, customRoot: host)
                    var tok = res.string("token")
                    if tok.isEmpty { tok = res.string("access_token") }
                    if tok.isEmpty, let dataObj = res.object("data") {
                        tok = dataObj.string("token", fallback: dataObj.string("access_token"))
                    }
                    guard !tok.isEmpty else { continue }
                    let finalToken = tok
                    let userObj = res.object("user") ?? res.object("data")?.object("user") ?? res
                    await MainActor.run {
                        DriverSessionStore.shared.saveSession(token: finalToken, user: userObj, root: host, remember: remember)
                        if remember {
                            DriverBiometricAuth.saveCredentials(identifier: normalized, password: password)
                        }
                    }
                    return res
                } catch let DriverApiError.message(msg, code) {
                    lastMessage = msg
                    lastCode = code
                    if code == 401 || code == 404 || code == 0 {
                        continue
                    }
                } catch {
                    continue
                }
            }
        }
        throw DriverApiError.message(lastCode == 401 ? "Wrong email/phone or password." : lastMessage, lastCode)
    }

    // 3-step resilient driver status progression matching DriverApi.updateDriverOrderStatus + AUTO-05 Leg-2 Return
    func updateDriverOrderStatus(orderId: Int, status: String) async throws -> DriverJSON {
        let normStatus = status
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
        let isLeg2Return = (normStatus == "return_started" || normStatus == "return_completed")

        let payload: [String: Any] = ["order_id": orderId, "status": status]
        if let first = try? await post("/driver/order/driver-status", body: payload) {
            let okFlag = (first.raw["status"] as? Bool) != false && (first.raw["ok"] as? Bool) != false && first.raw["errors"] == nil && first.raw["error"] == nil
            if okFlag && (first.bool("ok", fallback: true) || first.raw["success"] != nil || first.raw["driver_status"] != nil) {
                return first
            }
        }
        let encoded = status.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? status
        if let second = try? await get("/driverOrderStatusUpdate/\(orderId)?status=\(encoded)") {
            let okFlag = (second.raw["status"] as? Bool) != false && (second.raw["ok"] as? Bool) != false && second.raw["errors"] == nil && second.raw["error"] == nil
            if okFlag {
                return second
            }
        }
        if let third = try? await post("/driverOrderStatusUpdate", body: ["order_id": orderId, "driver_status": status]) {
            let okFlag = (third.raw["status"] as? Bool) != false && (third.raw["ok"] as? Bool) != false && third.raw["errors"] == nil && third.raw["error"] == nil
            if okFlag {
                return third
            }
        }
        // AUTO-05 Leg-2 Return fallback: record Leg-2 milestone note if server transition table only lists Leg-1 states
        if isLeg2Return {
            let note = normStatus == "return_started"
                ? "Leg-2 Specialist Return Pickup Started"
                : "Leg-2 Specialist Return Pickup Completed"
            let podRes = try await post("/driver/order/pod", body: ["order_id": orderId, "comment": note])
            let podOk = (podRes.raw["status"] as? Bool) != false && (podRes.raw["ok"] as? Bool) != false && podRes.raw["errors"] == nil && podRes.raw["error"] == nil
            guard podOk else {
                let errMsg = podRes.string("message", fallback: podRes.string("error", fallback: "Could not update trip status to \(status)."))
                throw DriverApiError.message(errMsg, 422)
            }
            if normStatus == "return_completed" {
                _ = try? await post("/driver/order/driver-status", body: ["order_id": orderId, "status": "completed"])
            }
            return DriverJSON(["ok": true, "driver_status": normStatus])
        }
        throw DriverApiError.message("Could not update trip status to \(status).", 422)
    }
}

// MARK: - Design System v2 Palette & Theme Manager
enum DriverPalette {
    static let navBlue = Color(red: 0.145, green: 0.388, blue: 0.922)       // #2563EB
    static let brandNavy = Color(red: 0.118, green: 0.161, blue: 0.231)     // #1E293B
    static let navBlueDark = Color(red: 0.118, green: 0.161, blue: 0.231)   // #1E293B
    static let gold = Color(red: 0.831, green: 0.686, blue: 0.216)          // #D4AF37
    static let inkDark = Color(red: 0.059, green: 0.090, blue: 0.165)       // #0F172A
    static let coral = Color(red: 1.000, green: 0.420, blue: 0.420)         // #FF6B6B
    static let rose = Color(red: 0.957, green: 0.247, blue: 0.369)          // #F43F5E
    static let emerald = Color(red: 0.063, green: 0.725, blue: 0.506)       // #10B981
    static let teal = Color(red: 0.078, green: 0.722, blue: 0.651)          // #14B8A6
    static let amber = Color(red: 0.961, green: 0.620, blue: 0.043)         // #F59E0B
    static let danger = Color(red: 0.937, green: 0.267, blue: 0.267)        // #EF4444
    static let pageBgLight = Color(red: 0.973, green: 0.980, blue: 0.988)   // #F8FAFC

    static var coralGradient: LinearGradient {
        LinearGradient(
            colors: [coral, rose],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    static var navyGradient: LinearGradient {
        LinearGradient(
            colors: [inkDark, brandNavy, navBlue.opacity(0.85)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

@MainActor
final class DriverThemeManager: ObservableObject {
    static let shared = DriverThemeManager()

    // 0 = System, 1 = Light, 2 = Dark
    @Published var mode: Int {
        didSet {
            UserDefaults.standard.set(mode, forKey: "driver_theme_mode")
            applyInterfaceStyle()
        }
    }

    init() {
        self.mode = UserDefaults.standard.integer(forKey: "driver_theme_mode")
        Task { @MainActor [weak self] in
            self?.applyInterfaceStyle()
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch mode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    var uiInterfaceStyle: UIUserInterfaceStyle {
        switch mode {
        case 1: return .light
        case 2: return .dark
        default: return .unspecified
        }
    }

    private var activeSystemIsDark: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let screen = (scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)?.screen {
            return screen.traitCollection.userInterfaceStyle == .dark
        }
        return false
    }

    var isDark: Bool {
        switch mode {
        case 1: return false
        case 2: return true
        default: return activeSystemIsDark
        }
    }

    func toggle() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        mode = isDark ? 1 : 2
    }

    func applyInterfaceStyle() {
        let style = uiInterfaceStyle
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

// MARK: - Reusable Design System v2 Components
struct DriverPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var isLoading: Bool = false
    var disabled: Bool = false
    var useNavy: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                } else {
                    if let icon {
                        Image(systemName: icon)
                            .font(.subheadline.bold())
                    }
                    Text(title)
                        .font(.subheadline.weight(.bold))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                Group {
                    if disabled || isLoading {
                        Color.gray.opacity(0.6)
                    } else if useNavy {
                        DriverPalette.navBlue
                    } else {
                        DriverPalette.coralGradient
                    }
                }
            )
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(disabled || isLoading)
    }
}

struct DriverSecondaryButton: View {
    let title: String
    var icon: String? = nil
    var tint: Color = DriverPalette.navBlue
    var isLoading: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(tint)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle((disabled || isLoading) ? .secondary : .primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(Color(.secondarySystemGroupedBackground))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .disabled(disabled || isLoading)
    }
}

// 5-Step Status Timeline matching Screens.kt StatusTimeline + AUTO-05 Leg-2 Return
struct DriverStatusTimeline: View {
    let currentStatus: String

    private var normStatus: String {
        currentStatus
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
    }

    private var steps: [String] {
        if normStatus.contains("return") {
            return ["Assigned", "En Route", "Picked Up", "Return Leg", "Returned"]
        }
        return ["Assigned", "En Route", "Arrived", "Picked Up", "Completed"]
    }

    private var currentStepIndex: Int {
        switch normStatus {
        case "pending", "offline", "assigned", "accepted":
            return 0
        case "en_route", "on_the_way", "traveling", "coming":
            return 1
        case "arrived", "waiting":
            return 2
        case "in_progress", "picked_up":
            return 3
        case "return_pending", "return_assigned", "return_started":
            return 3
        case "dropped", "complete", "completed", "delivered", "return_completed":
            return 4
        default:
            return 0
        }
    }

    var body: some View {
        let curIdx = currentStepIndex
        HStack(alignment: .top, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { idx, label in
                let color: Color = {
                    if idx < curIdx { return DriverPalette.emerald }
                    if idx == curIdx { return DriverPalette.coral }
                    return .secondary.opacity(0.45)
                }()
                VStack(spacing: 4) {
                    ZStack {
                        Circle()
                            .fill(color)
                            .frame(width: 12, height: 12)
                        if idx < curIdx {
                            Image(systemName: "checkmark")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    Text(label)
                        .font(.system(size: 9.5, weight: idx == curIdx ? .bold : .medium))
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 8)
    }
}

// Location Disclosure Sheet (App Store & Google Play Compliant)
struct DriverLocationDisclosureSheet: View {
    let onAgree: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(DriverPalette.coral.opacity(0.14))
                        .frame(width: 76, height: 76)
                    Image(systemName: "location.fill.viewfinder")
                        .font(.system(size: 34))
                        .foregroundStyle(DriverPalette.coral)
                }
                .padding(.top, 18)

                Text("Live Route & ETA Location Disclosure")
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)

                Text("Lipslay Driver collects and shares your location with Lipslay Dispatch only while you are switched **On Duty** so assigned specialists and dispatch can see accurate live arrival ETAs and turn-by-turn route progress.\n\nLocation tracking automatically stops as soon as you switch **Off Duty**.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)

                VStack(alignment: .leading, spacing: 10) {
                    Label("Strictly duty-gated (zero battery drain when Off Duty)", systemImage: "bolt.shield.fill")
                    Label("Live specialist pickup & destination drop-off ETAs", systemImage: "car.fill")
                    Label("Turn-by-turn navigation in Apple Maps & Google Maps", systemImage: "map.fill")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14))

                Spacer()

                DriverPrimaryButton(title: "Agree & Enable Location", icon: "location.fill") {
                    onAgree()
                }

                Button("Not Now", role: .cancel) {
                    onCancel()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 12)
            }
            .padding(24)
            .navigationTitle("Location Access")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Unified Driver Chat & Hub Extensions

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String, fallback: String = "") -> String {
        if let s = self[key] as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed.lowercased() != "null" && trimmed.lowercased() != "nil" {
                return trimmed
            }
        }
        if let n = self[key] as? NSNumber {
            return n.stringValue
        }
        return fallback
    }

    func int(_ key: String, fallback: Int = 0) -> Int {
        if let i = self[key] as? Int { return i }
        if let n = self[key] as? NSNumber { return n.intValue }
        if let s = self[key] as? String, let i = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return i
        }
        return fallback
    }

    func double(_ key: String, fallback: Double = 0.0) -> Double {
        if let d = self[key] as? Double { return d }
        if let n = self[key] as? NSNumber { return n.doubleValue }
        if let s = self[key] as? String, let d = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return d
        }
        return fallback
    }

    func bool(_ key: String, fallback: Bool = false) -> Bool {
        if let b = self[key] as? Bool { return b }
        if let n = self[key] as? NSNumber { return n.intValue != 0 }
        if let s = self[key] as? String {
            let l = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if ["1", "true", "yes", "on", "active", "online", "enabled"].contains(l) { return true }
            if ["0", "false", "no", "off", "inactive", "offline", "disabled"].contains(l) { return false }
        }
        return fallback
    }

    func dict(_ key: String) -> [String: Any]? {
        self[key] as? [String: Any]
    }

    func dictArray(_ key: String) -> [[String: Any]] {
        if let arr = self[key] as? [[String: Any]] { return arr }
        if let anyArr = self[key] as? [Any] {
            return anyArr.compactMap { $0 as? [String: Any] }
        }
        return []
    }
}

enum DriverTheme {
    private static func adaptive(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { trait in
            trait.userInterfaceStyle == .dark ? dark : light
        }
    }

    // Atelier v3 Adaptive Palette:
    // Light: Warm Ivory #F6F2EA / Crisp #FFFFFF / Hairline #E9E2D5 / Ink #0B0F17
    // Dark:  Deep Obsidian #07090F / Card #0F131C / Hairline rgba(255,255,255,0.12) / Ink #F5EFE3
    static let backgroundUIColor = adaptive(
        light: UIColor(red: 0.965, green: 0.949, blue: 0.918, alpha: 1.0), // #F6F2EA
        dark: UIColor(red: 0.027, green: 0.035, blue: 0.059, alpha: 1.0)   // #07090F
    )
    static let surfaceUIColor = adaptive(
        light: UIColor.white,                                              // #FFFFFF
        dark: UIColor(red: 0.059, green: 0.075, blue: 0.110, alpha: 1.0)   // #0F131C
    )
    static let surfaceElevatedUIColor = adaptive(
        light: UIColor(red: 0.945, green: 0.925, blue: 0.886, alpha: 1.0), // #F1ECE2
        dark: UIColor(red: 0.090, green: 0.114, blue: 0.165, alpha: 1.0)   // #171D2A
    )
    static let borderUIColor = adaptive(
        light: UIColor(red: 0.914, green: 0.886, blue: 0.835, alpha: 1.0), // #E9E2D5
        dark: UIColor.white.withAlphaComponent(0.12)                       // rgba(255,255,255,0.12)
    )
    static let inkUIColor = adaptive(
        light: UIColor(red: 0.043, green: 0.059, blue: 0.090, alpha: 1.0), // #0B0F17
        dark: UIColor(red: 0.961, green: 0.937, blue: 0.890, alpha: 1.0)   // #F5EFE3
    )
    static let mutedUIColor = adaptive(
        light: UIColor(red: 0.369, green: 0.392, blue: 0.439, alpha: 1.0), // #5E6470
        dark: UIColor(red: 0.612, green: 0.639, blue: 0.686, alpha: 1.0)   // #9CA3AF
    )

    static let background = Color(uiColor: backgroundUIColor)
    static let surface = Color(uiColor: surfaceUIColor)
    static let surfaceElevated = Color(uiColor: surfaceElevatedUIColor)
    static let border = Color(uiColor: borderUIColor)
    static let ink = Color(uiColor: inkUIColor)
    static let teal = DriverPalette.navBlue
    static let gold = Color(red: 0.831, green: 0.686, blue: 0.216)       // #D4AF37
    static let coralAccent = Color(red: 0.882, green: 0.114, blue: 0.282)// #E11D48
    static let emerald = DriverPalette.emerald
    static let textMuted = Color(uiColor: mutedUIColor)
}

struct DriverAvatarView: View {
    let url: String?
    let name: String
    var size: CGFloat = 46

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let chars = parts.compactMap { $0.first }.map { String($0).uppercased() }.joined()
        return chars.isEmpty ? "DP" : chars
    }

    var body: some View {
        if let resolvedUrl = DriverMediaURL.resolve(url) {
            AsyncImage(url: resolvedUrl) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    fallbackCircle
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        } else {
            fallbackCircle
        }
    }

    private var fallbackCircle: some View {
        ZStack {
            LinearGradient(
                colors: [DriverPalette.navBlue, DriverPalette.navBlueDark],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(initials)
                .font(.system(size: max(11, size * 0.36), weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

struct DriverUser {
    var id: Int
    var name: String
    var email: String
    var phone: String
    var avatar: String
}

@MainActor
@Observable
final class DriverAuthStore {
    static let shared = DriverAuthStore()

    var user: DriverUser? {
        let s = DriverSessionStore.shared
        guard s.isLoggedIn else { return nil }
        let av = s.avatarUrl.isEmpty ? (UserDefaults.standard.string(forKey: "driver_avatar") ?? "") : s.avatarUrl
        return DriverUser(
            id: s.userId > 0 ? s.userId : 0,
            name: s.name.isEmpty ? "Lipslay Driver" : s.name,
            email: s.email,
            phone: s.phone,
            avatar: av
        )
    }
}

final class DriverAPIClient {
    static let shared = DriverAPIClient()

    func get(_ path: String, query: [String: String] = [:]) async throws -> [String: Any] {
        var fullPath = path.hasPrefix("/") ? path : "/\(path)"
        if !query.isEmpty {
            let qs = query.map { k, v in
                let ek = k.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? k
                let ev = v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v
                return "\(ek)=\(ev)"
            }.joined(separator: "&")
            fullPath += (fullPath.contains("?") ? "&" : "?") + qs
        }
        let res = try await DriverApiClient.shared.get(fullPath)
        return res.raw
    }

    func post(_ path: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        let fullPath = path.hasPrefix("/") ? path : "/\(path)"
        let res = try await DriverApiClient.shared.post(fullPath, body: body)
        return res.raw
    }

    func patch(_ path: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        let fullPath = path.hasPrefix("/") ? path : "/\(path)"
        let res = try await DriverApiClient.shared.patch(fullPath, body: body)
        return res.raw
    }

    func put(_ path: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        let fullPath = path.hasPrefix("/") ? path : "/\(path)"
        let res = try await DriverApiClient.shared.put(fullPath, body: body)
        return res.raw
    }

    func delete(_ path: String) async throws -> [String: Any] {
        let fullPath = path.hasPrefix("/") ? path : "/\(path)"
        let res = try await DriverApiClient.shared.delete(fullPath)
        return res.raw
    }

    func uploadMultipart(
        _ path: String,
        fields: [String: String],
        fileField: String,
        fileName: String,
        mimeType: String,
        fileData: Data
    ) async throws -> [String: Any] {
        let boundary = "Boundary-\(UUID().uuidString)"
        let baseUrl = await MainActor.run { DriverSessionStore.shared.apiBase }
        let token = await MainActor.run { DriverSessionStore.shared.token }
        let url = try DriverApiClient.shared.safeBuildURL(path, root: baseUrl)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ios-driver", forHTTPHeaderField: "X-App-Platform")
        req.setValue("driver", forHTTPHeaderField: "X-Lipslay-App")
        req.setValue(DriverApiClient.isAppInForeground ? "1" : "0", forHTTPHeaderField: "X-App-Foreground")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        var body = Data()
        for (k, v) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(v)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw DriverApiError.message("Cannot reach Lipslay. Check internet or turn VPN off.", 0)
        }

        let code = (response as? HTTPURLResponse)?.statusCode ?? 500
        if (code == 401 || code == 403)
            && !token.isEmpty
            && !DriverApiClient.isNonFatal401Path(path, method: "POST")
            && !DriverBiometricAuth.isWithinOneHourKeepAlive() {
            await MainActor.run {
                DriverSessionStore.shared.clear()
            }
        }
        let dict = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200...299).contains(code) else {
            if let errs = dict["errors"] as? [String: Any] {
                for (_, val) in errs {
                    if let arr = val as? [String], let first = arr.first, !first.isEmpty {
                        throw DriverApiError.message(first, code)
                    }
                }
            }
            let msg = dict.string("message", fallback: dict.string("error", fallback: "Upload failed (\(code))"))
            throw DriverApiError.message(msg, code)
        }
        return dict
    }
}
