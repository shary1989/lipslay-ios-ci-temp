import Contacts
import Foundation
import SwiftUI
import UIKit

// MARK: - Affiliate Smart Contacts Models (`ios-affiliate`)

struct AffiliateSyncedContactItem: Identifiable, Codable, Equatable, Sendable {
    var id: String {
        let tail = String(phone.filter(\.isNumber).suffix(9))
        return tail.isEmpty ? "\(name)_\(matchedUserId)" : "\(tail)_\(matchedUserId)"
    }

    let name: String
    let phone: String
    let isOnLipslay: Bool
    var matchedRole: String = ""
    var matchedUserId: Int = 0
    var countryFlag: String = "🇦🇪"

    static func resolveCountryFlag(for phone: String) -> String {
        let clean = phone
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
        let digitsCount = clean.filter(\.isNumber).count
        if clean.hasPrefix("+971") || clean.hasPrefix("00971") || clean.hasPrefix("971") { return "🇦🇪" }
        if clean.hasPrefix("05") && (9...10).contains(digitsCount) { return "🇦🇪" }
        if clean.hasPrefix("+966") || clean.hasPrefix("00966") || clean.hasPrefix("966") { return "🇸🇦" }
        if clean.hasPrefix("+974") || clean.hasPrefix("00974") || clean.hasPrefix("974") { return "🇶🇦" }
        if clean.hasPrefix("+973") || clean.hasPrefix("00973") || clean.hasPrefix("973") { return "🇧🇭" }
        if clean.hasPrefix("+968") || clean.hasPrefix("00968") || clean.hasPrefix("968") { return "🇴🇲" }
        if clean.hasPrefix("+965") || clean.hasPrefix("00965") || clean.hasPrefix("965") { return "🇰🇼" }
        if clean.hasPrefix("+92") || clean.hasPrefix("0092") { return "🇵🇰" }
        if clean.hasPrefix("+91") || clean.hasPrefix("0091") { return "🇮🇳" }
        if clean.hasPrefix("+63") || clean.hasPrefix("0063") { return "🇵🇭" }
        if clean.hasPrefix("+44") || clean.hasPrefix("0044") { return "🇬🇧" }
        if clean.hasPrefix("+1") { return "🇺🇸" }
        if clean.hasPrefix("+20") || clean.hasPrefix("0020") { return "🇪🇬" }
        return "🇦🇪"
    }

    static func detectUaeCity(name: String, phone: String) -> String {
        let lower = name.lowercased()
        let digits = phone.filter(\.isNumber)
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        if lower.contains("abu dhabi") || lower.contains("abudhabi") || lower.contains("al ain") { return "Abu Dhabi" }
        if lower.contains("sharjah") { return "Sharjah" }
        if lower.contains("ajman") { return "Ajman" }
        if lower.contains("ras al khaimah") || lower.contains("rak") { return "Ras Al Khaimah" }
        if lower.contains("fujairah") { return "Fujairah" }
        if digits.hasPrefix("9712") || (trimmed.hasPrefix("02") && digits.count >= 9) { return "Abu Dhabi" }
        if digits.hasPrefix("9716") || (trimmed.hasPrefix("06") && digits.count >= 9) { return "Sharjah" }
        if digits.hasPrefix("9717") || (trimmed.hasPrefix("07") && digits.count >= 9) { return "Ras Al Khaimah" }
        if digits.hasPrefix("9719") || (trimmed.hasPrefix("09") && digits.count >= 9) { return "Fujairah" }
        return "Dubai"
    }

    static func normalizeWhatsAppDigits(_ phone: String) -> String {
        let digits = phone.filter(\.isNumber)
        guard !digits.isEmpty else { return "" }
        if digits.hasPrefix("00") && digits.count > 4 {
            return String(digits.dropFirst(2))
        }
        if digits.hasPrefix("05") && digits.count == 10 {
            return "971\(digits.dropFirst())"
        }
        if digits.hasPrefix("5") && digits.count == 9 {
            return "971\(digits)"
        }
        return digits
    }
}

struct AffiliateSmartContactsState: Codable, Equatable, Sendable {
    var permissionStatus: String = "not_prompted"
    var isSyncing: Bool = false
    var totalSynced: Int = 0
    var onLipslayContacts: [AffiliateSyncedContactItem] = []
    var inviteContacts: [AffiliateSyncedContactItem] = []
    var lastSyncedAtLabel: String = ""

    var allContacts: [AffiliateSyncedContactItem] {
        var seen = Set<String>()
        var merged: [AffiliateSyncedContactItem] = []
        for item in inviteContacts + onLipslayContacts {
            let tail = String(item.phone.filter(\.isNumber).suffix(9))
            let key = tail.isEmpty ? "\(item.name)_\(item.matchedUserId)" : tail
            if seen.insert(key).inserted {
                merged.append(item)
            }
        }
        return merged
    }
}

struct AffiliateQuickLeadPrefill: Equatable, Sendable {
    let name: String
    let phone: String
    let city: String
    let triggerId: UUID = UUID()
}

// MARK: - Concurrency-Safe CNContactStore & Progressive 200/Batch Sync Service

actor AffiliateContactSyncService {
    static let shared = AffiliateContactSyncService()

    nonisolated static let cacheStorageKey = "lipslay.partnerhub.smart_contacts.v1"
    nonisolated static let deviceInstallIdKey = "partner_device_install_id"
    nonisolated static let contactsPrivacyEnabledKey = "partner_contacts_privacy_enabled"
    nonisolated static let softDisclosureDismissCountKey = "contacts_soft_disclosure_dismiss_count"
    nonisolated static let softDisclosureSnoozedUntilKey = "allow_access_sheet_snoozed_until"
    nonisolated static let maxAutoSoftPrompts = 3
    nonisolated static let softPromptSnoozeSeconds: TimeInterval = 72 * 3600
    nonisolated static let batchSize = 200

    private let session: URLSession
    private let keychain: KeychainService
    private let baseURLString: String

    init(keychain: KeychainService = .shared) {
        self.keychain = keychain
        if let plistBase = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String,
           !plistBase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let sanitized = PartnerHubApiClient.sanitizePublicUrl(plistBase)
            self.baseURLString = (sanitized.isEmpty ? "https://lipslay.ae" : sanitized)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else {
            self.baseURLString = "https://lipslay.ae"
        }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 45
        self.session = URLSession(configuration: config)
    }

    // MARK: - Permanent Install ID & Privacy Preference Helpers

    nonisolated static func deviceInstallId(from defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: deviceInstallIdKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString
        defaults.set(generated, forKey: deviceInstallIdKey)
        return generated
    }

    nonisolated static func isContactsPrivacyEnabled(from defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: contactsPrivacyEnabledKey) == nil {
            return true
        }
        return defaults.bool(forKey: contactsPrivacyEnabledKey)
    }

    nonisolated static func setContactsPrivacyEnabled(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: contactsPrivacyEnabledKey)
    }

    // MARK: - Authorization Helpers

    nonisolated static func currentAuthorizationStatusString() -> String {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if #available(iOS 18.0, *) {
            if status == .limited {
                return "granted"
            }
        }
        switch status {
        case .authorized:
            return "granted"
        case .notDetermined:
            return "not_prompted"
        case .denied:
            return "permanently_denied"
        case .restricted:
            return "denied"
        default:
            return "not_prompted"
        }
    }

    nonisolated static func isContactsAuthorized() -> Bool {
        currentAuthorizationStatusString() == "granted"
    }

    nonisolated static func isContactsPermissionDeniedOrRestricted() -> Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        return status == .denied || status == .restricted
    }

    nonisolated static func recordSoftPromptDismissed(in defaults: UserDefaults = .standard) {
        let snoozeMs = Double((Date().timeIntervalSince1970 + softPromptSnoozeSeconds) * 1000)
        defaults.set(snoozeMs, forKey: softDisclosureSnoozedUntilKey)
        defaults.set(
            defaults.integer(forKey: softDisclosureDismissCountKey) + 1,
            forKey: softDisclosureDismissCountKey
        )
    }

    nonisolated static func shouldAutoShowSoftDisclosure(in defaults: UserDefaults = .standard) -> Bool {
        guard CNContactStore.authorizationStatus(for: .contacts) == .notDetermined else {
            return false
        }
        guard isContactsPrivacyEnabled(from: defaults) else {
            return false
        }
        let dismissCount = defaults.integer(forKey: softDisclosureDismissCountKey)
        guard dismissCount < maxAutoSoftPrompts else {
            return false
        }
        let snoozedUntilMs = defaults.double(forKey: softDisclosureSnoozedUntilKey)
        let nowMs = Date().timeIntervalSince1970 * 1000
        return nowMs >= snoozedUntilMs
    }

    func requestContactsAccess() async -> Bool {
        let ud = UserDefaults.standard
        ud.set("v2_two_step_affirmative", forKey: "contacts_consent_policy_version")
        ud.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "contacts_consent_granted_at_ms")
        let store = CNContactStore()
        return (try? await store.requestAccess(for: .contacts)) ?? Self.isContactsAuthorized()
    }

    // MARK: - Local Cache (`UserDefaults`)

    nonisolated static func readCachedState(from defaults: UserDefaults = .standard) -> AffiliateSmartContactsState {
        let perm = currentAuthorizationStatusString()
        guard let data = defaults.data(forKey: cacheStorageKey),
              var decoded = try? JSONDecoder().decode(AffiliateSmartContactsState.self, from: data) else {
            return AffiliateSmartContactsState(permissionStatus: perm)
        }
        decoded.permissionStatus = perm
        decoded.isSyncing = false
        return decoded
    }

    nonisolated static func saveCachedState(_ state: AffiliateSmartContactsState, to defaults: UserDefaults = .standard) {
        if let encoded = try? JSONEncoder().encode(state) {
            defaults.set(encoded, forKey: cacheStorageKey)
        }
    }

    nonisolated static func clearCachedState(from defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: cacheStorageKey)
    }

    // MARK: - Read Device Contacts via CNContactStore

    func readDeviceContacts() -> [(name: String, phone: String)] {
        guard Self.isContactsAuthorized() else { return [] }
        let store = CNContactStore()
        let keysToFetch: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]
        let request = CNContactFetchRequest(keysToFetch: keysToFetch)
        request.sortOrder = .userDefault

        var dedupedByTail: [String: (name: String, phone: String)] = [:]
        var orderedKeys: [String] = []

        try? store.enumerateContacts(with: request) { contact, _ in
            let fullName = [contact.givenName, contact.familyName]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let resolvedLabel = fullName.isEmpty
                ? contact.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
                : fullName

            for phoneVal in contact.phoneNumbers {
                let raw = phoneVal.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let digits = raw.filter(\.isNumber)
                guard digits.count >= 7 else { continue }

                let normalized: String
                if raw.hasPrefix("+") {
                    normalized = "+\(digits)"
                } else if digits.hasPrefix("00") && digits.count > 4 {
                    normalized = "+\(digits.dropFirst(2))"
                } else if digits.hasPrefix("05") && digits.count == 10 {
                    normalized = "+971\(digits.dropFirst())"
                } else if digits.hasPrefix("5") && digits.count == 9 {
                    normalized = "+971\(digits)"
                } else if digits.hasPrefix("971") && digits.count == 12 {
                    normalized = "+\(digits)"
                } else {
                    normalized = digits
                }

                let tailKey = String(digits.suffix(9))
                let cleanName = resolvedLabel.isEmpty ? normalized : resolvedLabel
                if dedupedByTail[tailKey] == nil {
                    orderedKeys.append(tailKey)
                    dedupedByTail[tailKey] = (cleanName, normalized)
                }
            }
        }

        return orderedKeys.compactMap { dedupedByTail[$0] }
    }

    // MARK: - Progressive 200/Batch Contacts Upload (Authenticated + Pre-Login Guest)

    func syncContactsToServer(
        currentUserId: Int? = nil,
        permissionStatus: String? = nil
    ) async -> AffiliateSmartContactsState {
        let resolvedPerm = permissionStatus ?? Self.currentAuthorizationStatusString()
        guard Self.isContactsPrivacyEnabled(), resolvedPerm == "granted" else {
            return AffiliateSmartContactsState(permissionStatus: resolvedPerm)
        }

        let rawToken = keychain.readToken()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isAuthenticated = !rawToken.isEmpty
        let deviceId = Self.deviceInstallId()

        let localContacts = readDeviceContacts()
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"

        var onLipslayMap: [String: AffiliateSyncedContactItem] = [:]
        var inviteMap: [String: AffiliateSyncedContactItem] = [:]
        var serverReportedTotal = 0

        let batches: [[(name: String, phone: String)]] = localContacts.isEmpty
            ? [[]]
            : stride(from: 0, to: localContacts.count, by: Self.batchSize).map { start in
                Array(localContacts[start..<min(start + Self.batchSize, localContacts.count)])
            }

        for batch in batches {
            let contactsPayload: [[String: String]] = batch.map { entry in
                [
                    "name": entry.name,
                    "phone": entry.phone
                ]
            }

            let targetPaths: [String]
            let bodyDict: [String: Any]
            let bearerToken: String?

            if isAuthenticated {
                targetPaths = [
                    "/api/v1/messenger/contacts/sync",
                    "/api/v1/universal/partner-network/contacts/device-sync",
                    "/api/messenger/contacts/sync"
                ]
                bodyDict = [
                    "device_id": deviceId,
                    "platform": "ios",
                    "app": "partnerhub",
                    "app_type": "affiliate",
                    "app_source": "affiliate_app",
                    "device_source": "ios-affiliate",
                    "consent_granted": true,
                    "foreground_sync": true,
                    "include_directory": true,
                    "contacts_permission_status": resolvedPerm,
                    "app_version": appVersion,
                    "contacts": contactsPayload
                ]
                bearerToken = rawToken
            } else {
                targetPaths = [
                    "/api/v1/messenger/contacts/guest-device-sync",
                    "/api/messenger/contacts/guest-device-sync"
                ]
                bodyDict = [
                    "device_id": deviceId,
                    "platform": "ios",
                    "app": "partnerhub",
                    "contacts_permission_status": resolvedPerm,
                    "app_version": appVersion,
                    "contacts": contactsPayload
                ]
                bearerToken = nil
            }

            guard let json = await postJsonWithFallback(
                paths: targetPaths,
                bodyDict: bodyDict,
                bearerToken: bearerToken
            ) else {
                continue
            }

            let dataNode = (json["data"] as? [String: Any]) ?? json
            let batchCount = Self.readInt(from: json, keys: ["synced_contacts_count", "total_synced"])
                ?? Self.readInt(from: dataNode, keys: ["synced_contacts_count", "total_synced"])
                ?? 0
            if batchCount > serverReportedTotal {
                serverReportedTotal = batchCount
            }

            let rawMatches = (json["on_lipslay"] as? [[String: Any]])
                ?? (dataNode["on_lipslay"] as? [[String: Any]])
                ?? (json["matched_contacts"] as? [[String: Any]])
                ?? (dataNode["matched_contacts"] as? [[String: Any]])
                ?? (json["matches"] as? [[String: Any]])
                ?? (dataNode["matches"] as? [[String: Any]])
                ?? []

            for row in rawMatches {
                if Self.readBool(from: row, key: "is_self") { continue }
                let parsed = Self.parseContactItem(row, defaultOnLipslay: true)
                if let selfId = currentUserId, selfId > 0, parsed.matchedUserId == selfId {
                    continue
                }
                let tail = String(parsed.phone.filter(\.isNumber).suffix(9))
                let key = tail.isEmpty ? "uid_\(parsed.matchedUserId)_\(parsed.name)" : tail
                onLipslayMap[key] = parsed
            }

            let rawInvites = (json["invite_contacts"] as? [[String: Any]])
                ?? (dataNode["invite_contacts"] as? [[String: Any]])
                ?? (json["unmatched_contacts"] as? [[String: Any]])
                ?? (dataNode["unmatched_contacts"] as? [[String: Any]])
                ?? []

            for row in rawInvites {
                let parsed = Self.parseContactItem(row, defaultOnLipslay: false)
                let tail = String(parsed.phone.filter(\.isNumber).suffix(9))
                let key = tail.isEmpty ? parsed.name : tail
                if onLipslayMap[key] == nil {
                    inviteMap[key] = parsed
                }
            }
        }

        // Guarantee every unmatched local device contact appears in inviteContacts for 1-Tap Referral & 50% Quick Lead
        for entry in localContacts {
            let tail = String(entry.phone.filter(\.isNumber).suffix(9))
            let key = tail.isEmpty ? entry.phone : tail
            if onLipslayMap[key] == nil && inviteMap[key] == nil {
                inviteMap[key] = AffiliateSyncedContactItem(
                    name: entry.name,
                    phone: entry.phone,
                    isOnLipslay: false,
                    matchedRole: "",
                    matchedUserId: 0,
                    countryFlag: AffiliateSyncedContactItem.resolveCountryFlag(for: entry.phone)
                )
            } else if var existingOn = onLipslayMap[key],
                      existingOn.name.allSatisfy({ $0.isNumber || $0 == "+" || $0 == " " }),
                      !entry.name.isEmpty {
                existingOn = AffiliateSyncedContactItem(
                    name: entry.name,
                    phone: existingOn.phone,
                    isOnLipslay: true,
                    matchedRole: existingOn.matchedRole,
                    matchedUserId: existingOn.matchedUserId,
                    countryFlag: existingOn.countryFlag
                )
                onLipslayMap[key] = existingOn
            }
        }

        let sortedOnLipslay = onLipslayMap.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let sortedInvites = inviteMap.values
            .filter { inv in
                let k = String(inv.phone.filter(\.isNumber).suffix(9))
                return k.isEmpty || onLipslayMap[k] == nil
            }
            .sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd MMM, hh:mm a"
        let timestampLabel = formatter.string(from: Date())

        let finalTotal = max(serverReportedTotal, max(localContacts.count, sortedOnLipslay.count + sortedInvites.count))
        let updated = AffiliateSmartContactsState(
            permissionStatus: resolvedPerm,
            isSyncing: false,
            totalSynced: finalTotal,
            onLipslayContacts: sortedOnLipslay,
            inviteContacts: sortedInvites,
            lastSyncedAtLabel: timestampLabel
        )
        Self.saveCachedState(updated)
        return updated
    }

    // MARK: - Telemetry & Presence Heartbeat (`force_sync_contacts`)

    func reportPermissionTelemetry(permissionStatus: String? = nil) async {
        guard let token = keychain.readToken(), !token.isEmpty else { return }
        let resolvedPerm = permissionStatus ?? Self.currentAuthorizationStatusString()
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        let body: [String: Any] = [
            "app_type": "affiliate",
            "app_source": "affiliate_app",
            "device_source": "ios-affiliate",
            "contacts_permission_status": resolvedPerm,
            "app_version": appVersion
        ]
        _ = await postJsonWithFallback(
            paths: ["/api/v1/messenger/contacts/telemetry", "/api/messenger/contacts/telemetry"],
            bodyDict: body,
            bearerToken: token
        )
    }

    func sendAffiliateHeartbeat(isForeground: Bool, permissionStatus: String? = nil) async -> Bool {
        guard let token = keychain.readToken(), !token.isEmpty else { return false }
        let resolvedPerm = permissionStatus ?? Self.currentAuthorizationStatusString()
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        let body: [String: Any] = [
            "app_type": "affiliate",
            "app_source": "affiliate_app",
            "device_source": "ios-affiliate",
            "status": isForeground ? "online" : "offline",
            "is_foreground": isForeground,
            "contacts_permission_status": resolvedPerm,
            "app_version": appVersion
        ]
        guard let json = await postJsonWithFallback(
            paths: ["/api/v1/presence/heartbeat"],
            bodyDict: body,
            bearerToken: token
        ) else {
            return false
        }
        let dataNode = (json["data"] as? [String: Any]) ?? json
        return Self.readBool(from: json, key: "force_sync_contacts")
            || Self.readBool(from: dataNode, key: "force_sync_contacts")
    }

    func deleteSavedContacts() async -> Bool {
        let rawToken = keychain.readToken()?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bearerToken = (rawToken?.isEmpty == false) ? rawToken : nil
        let deviceId = Self.deviceInstallId()
        let body: [String: Any] = [
            "device_id": deviceId,
            "platform": "ios",
            "app": "partnerhub",
            "app_type": "affiliate"
        ]
        let json = await postJsonWithFallback(
            paths: ["/api/v1/messenger/contacts/delete-saved", "/api/messenger/contacts/delete-saved"],
            bodyDict: body,
            bearerToken: bearerToken
        )
        Self.clearCachedState()
        return json != nil
    }

    // MARK: - Internal Networking & JSON Helpers

    private func postJsonWithFallback(
        paths: [String],
        bodyDict: [String: Any],
        bearerToken: String?
    ) async -> [String: Any]? {
        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyDict) else {
            return nil
        }
        for path in paths {
            guard let url = URL(string: baseURLString + path) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("ios", forHTTPHeaderField: "X-App-Platform")
            req.setValue("partner-hub", forHTTPHeaderField: "X-Lipslay-App")
            if let bearerToken, !bearerToken.isEmpty {
                req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
            }
            req.httpBody = bodyData

            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return parsed
            }
        }
        return nil
    }

    private static func parseContactItem(_ dict: [String: Any], defaultOnLipslay: Bool) -> AffiliateSyncedContactItem {
        let phone = readString(from: dict, keys: ["phone", "normalized_phone", "phone_e164", "raw_phone", "number"]) ?? ""
        let name = readString(from: dict, keys: ["saved_alias", "contact_name", "name", "display_name"])
            ?? (phone.isEmpty ? "Contact" : phone)
        let uid = readInt(from: dict, keys: ["matched_user_id", "contact_user_id", "user_id", "id"]) ?? 0
        let onLipslay = readBool(from: dict, key: "is_on_lipslay")
            || readBool(from: dict, key: "on_lipslay")
            || readBool(from: dict, key: "is_registered")
            || defaultOnLipslay
            || uid > 0
        let rawRole = (readString(from: dict, keys: ["matched_role", "role_label", "role", "user_type"]) ?? "")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let role = rawRole.isEmpty ? (onLipslay ? "Lipslay Member" : "") : rawRole.capitalized
        let flag = readString(from: dict, keys: ["country_flag"])
            ?? AffiliateSyncedContactItem.resolveCountryFlag(for: phone)
        return AffiliateSyncedContactItem(
            name: name,
            phone: phone,
            isOnLipslay: onLipslay,
            matchedRole: role,
            matchedUserId: onLipslay ? uid : 0,
            countryFlag: flag
        )
    }

    private static func readString(from dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = dict[key] as? String {
                let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty && clean.lowercased() != "null" && clean.lowercased() != "undefined" {
                    return clean
                }
            }
        }
        return nil
    }

    private static func readInt(from dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            if let i = dict[key] as? Int { return i }
            if let n = dict[key] as? NSNumber { return n.intValue }
            if let s = dict[key] as? String, let parsed = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return parsed
            }
        }
        return nil
    }

    private static func readBool(from dict: [String: Any], key: String) -> Bool {
        if let b = dict[key] as? Bool { return b }
        if let n = dict[key] as? NSNumber { return n.boolValue }
        if let s = dict[key] as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower == "true" || lower == "1" || lower == "yes"
        }
        return false
    }
}

private extension AffiliateSmartContactsState {
    func withPermission(_ status: String) -> AffiliateSmartContactsState {
        var copy = self
        copy.permissionStatus = status
        copy.isSyncing = false
        return copy
    }
}

// MARK: - Luxury Obsidian Velvet & Champagne Gold SwiftUI Smart Contacts Sheet

struct AffiliateSmartContactsSheet: View {
    var initialTab: Int = 0

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab: Int = 0
    @State private var searchQuery: String = ""
    @State private var isAuthorized: Bool = AffiliateContactSyncService.isContactsAuthorized()
    @State private var contactsPrivacyEnabled: Bool = AffiliateContactSyncService.isContactsPrivacyEnabled()
    @State private var showPrivacySettingsSheet: Bool = false
    @State private var showSettingsFallbackAlert: Bool = false
    @State private var didHandleSoftPromptAction: Bool = false

    private var state: AffiliateSmartContactsState {
        viewModel.smartContactsState
    }

    private var referralCode: String {
        viewModel.resolvedPrimaryPromoCode
    }

    private var referralUrl: String {
        "https://lipslay.ae/partner-hub/r/\(referralCode)?ref=\(referralCode)"
    }

    private var filteredInvites: [AffiliateSyncedContactItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return state.inviteContacts }
        return state.inviteContacts.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.phone.localizedCaseInsensitiveContains(q)
        }
    }

    private var filteredAll: [AffiliateSyncedContactItem] {
        let all = state.allContacts
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.phone.localizedCaseInsensitiveContains(q)
                || $0.matchedRole.localizedCaseInsensitiveContains(q)
        }
    }

    private var filteredOnLipslay: [AffiliateSyncedContactItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return state.onLipslayContacts }
        return state.onLipslayContacts.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.phone.localizedCaseInsensitiveContains(q)
                || $0.matchedRole.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !isAuthorized {
                    prominentDisclosureView
                } else {
                    grantedSmartContactsHubView
                }
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .navigationTitle("📒 Contacts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showPrivacySettingsSheet = true
                    } label: {
                        Image(systemName: "lock.shield.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel("Contacts & Privacy Settings")

                    if isAuthorized && contactsPrivacyEnabled {
                        Button {
                            Task {
                                await viewModel.syncAffiliateContactsNow(showBannerFeedback: true)
                            }
                        } label: {
                            if state.isSyncing {
                                ProgressView()
                            } else {
                                Label("Refresh", systemImage: "arrow.clockwise")
                                    .font(.caption.weight(.bold))
                            }
                        }
                        .disabled(state.isSyncing)
                    }
                }
            }
        }
        .sheet(isPresented: $showPrivacySettingsSheet, onDismiss: {
            contactsPrivacyEnabled = AffiliateContactSyncService.isContactsPrivacyEnabled()
            isAuthorized = AffiliateContactSyncService.isContactsAuthorized()
        }) {
            PartnerContactsPrivacySettingsSheet()
                .environmentObject(viewModel)
        }
        .alert("Contacts Permission Needed", isPresented: $showSettingsFallbackAlert) {
            Button("Open iOS Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("Contacts access was previously declined in iOS Settings. Open iOS Settings to enable Contacts for Partner Hub.")
        }
        .onAppear {
            didHandleSoftPromptAction = false
            selectedTab = min(2, max(0, initialTab))
            isAuthorized = AffiliateContactSyncService.isContactsAuthorized()
            contactsPrivacyEnabled = AffiliateContactSyncService.isContactsPrivacyEnabled()
            if isAuthorized && contactsPrivacyEnabled && state.totalSynced == 0 && !state.isSyncing {
                Task {
                    await viewModel.syncAffiliateContactsNow(showBannerFeedback: false)
                }
            }
        }
        .onDisappear {
            if !isAuthorized && !didHandleSoftPromptAction
                && CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
                AffiliateContactSyncService.recordSoftPromptDismissed()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                let nowAuth = AffiliateContactSyncService.isContactsAuthorized()
                contactsPrivacyEnabled = AffiliateContactSyncService.isContactsPrivacyEnabled()
                if nowAuth && !isAuthorized && contactsPrivacyEnabled {
                    isAuthorized = true
                    Task {
                        await viewModel.syncAffiliateContactsNow(showBannerFeedback: true)
                    }
                } else {
                    isAuthorized = nowAuth
                }
            }
        }
    }

    // MARK: - Prominent Disclosure View (When Contacts Not Yet Authorized)

    private var prominentDisclosureView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("FIND PEOPLE YOU KNOW")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.7)
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Capsule())

                    Text("Invite Your Network & Earn 50%")
                        .font(PartnerHubTheme.editorialFont(size: 21, weight: .semibold))
                        .foregroundStyle(.white)

                    Text("With your permission, Lipslay securely encrypts and uploads contact names and phone numbers over HTTPS to lipslay.ae to match people you know, enable in-app messaging/calling, and power 50% CPA referral invites you choose to send. Contacts are never sold or shown publicly, and you can turn off Contacts access anytime in Privacy Settings.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PartnerHubTheme.velvetHeroGradient)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.45), lineWidth: 1)
                )

                PartnerSectionCard {
                    VStack(alignment: .leading, spacing: 14) {
                        disclosureRow(
                            icon: "paperplane.fill",
                            tint: PartnerHubTheme.atelierGoldAccent,
                            title: "1-Tap Referral Invites (?ref=\(referralCode))",
                            subtitle: "Send personalized WhatsApp or SMS invites to friends not yet on Lipslay."
                        )
                        disclosureRow(
                            icon: "bolt.heart.fill",
                            tint: PartnerHubTheme.emerald,
                            title: "Instant 50% CPA Quick-Lead Matching",
                            subtitle: "Verify whether a contact is eligible for 50% CPA Quick-Lead commission or already on Lipslay."
                        )
                        disclosureRow(
                            icon: "bubble.left.and.bubble.right.fill",
                            tint: PartnerHubTheme.roseCoral,
                            title: "In-App Chat with Lipslay Partners",
                            subtitle: "Message Lipslay Experts, Agencies, Creators, and Customers directly inside Partner Hub."
                        )
                        disclosureRow(
                            icon: "lock.shield.fill",
                            tint: PartnerHubTheme.emerald,
                            title: "TLS Encrypted · Never Sold",
                            subtitle: "Encrypted in transit to lipslay.ae, never sold to third parties, and revocable anytime in Privacy Settings."
                        )
                    }
                }

                if AffiliateContactSyncService.isContactsPermissionDeniedOrRestricted() {
                    Button {
                        didHandleSoftPromptAction = true
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "gearshape.fill")
                            Text("Open iOS Settings")
                                .font(.subheadline.weight(.heavy))
                        }
                        .foregroundStyle(PartnerHubTheme.obsidianDeep)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(PartnerHubTheme.champagneGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        didHandleSoftPromptAction = true
                        Task {
                            AffiliateContactSyncService.setContactsPrivacyEnabled(true)
                            contactsPrivacyEnabled = true
                            let granted = await viewModel.requestAndSyncAffiliateContacts()
                            isAuthorized = granted
                            if !granted && AffiliateContactSyncService.isContactsPermissionDeniedOrRestricted() {
                                showSettingsFallbackAlert = true
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                            Text("Continue & Allow Contacts")
                                .font(.subheadline.weight(.heavy))
                        }
                        .foregroundStyle(PartnerHubTheme.obsidianDeep)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(PartnerHubTheme.champagneGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    didHandleSoftPromptAction = true
                    AffiliateContactSyncService.recordSoftPromptDismissed()
                    dismiss()
                } label: {
                    Text("Not Now")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PartnerHubTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
                .buttonStyle(.plain)

                Button {
                    showPrivacySettingsSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.shield.fill")
                        Text("Contacts & Privacy Settings")
                            .font(.footnote.weight(.bold))
                    }
                    .foregroundStyle(PartnerHubTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(PartnerHubTheme.subtleSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
    }

    private func disclosureRow(icon: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(PartnerHubTheme.textSecondary)
            }
        }
    }

    // MARK: - Granted 3-Tab Smart Contacts Hub

    private var grantedSmartContactsHubView: some View {
        VStack(spacing: 12) {
            // Hero KPI Strip
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Referral Code: ?ref=\(referralCode)")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(PartnerHubTheme.champagneLight)
                        if !state.lastSyncedAtLabel.isEmpty {
                            Text("Updated \(state.lastSyncedAtLabel)")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    Spacer()
                    Button {
                        Task {
                            await viewModel.syncAffiliateContactsNow(showBannerFeedback: true)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if state.isSyncing {
                                ProgressView()
                                    .tint(PartnerHubTheme.obsidianDeep)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            Text(state.isSyncing ? "Finding people you know..." : "🔄 Refresh")
                                .font(.caption.weight(.heavy))
                        }
                        .foregroundStyle(PartnerHubTheme.obsidianDeep)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(PartnerHubTheme.champagneGradient)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isSyncing || !contactsPrivacyEnabled)
                }

                HStack(spacing: 8) {
                    kpiPill(title: "Connected", value: "\(state.totalSynced)", color: .white)
                    kpiPill(title: "Invite & Earn", value: "\(state.inviteContacts.count)", color: PartnerHubTheme.champagneLight)
                    kpiPill(title: "On Lipslay", value: "\(state.onLipslayContacts.count)", color: PartnerHubTheme.emerald)
                }
            }
            .padding(14)
            .background(PartnerHubTheme.velvetHeroGradient)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 8)

            if !contactsPrivacyEnabled {
                PartnerSectionCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Contacts Access Paused in Lipslay")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                        Text("Turn Contacts access back on in Privacy Settings to find people you know and send referral invites.")
                            .font(.caption)
                            .foregroundStyle(PartnerHubTheme.textSecondary)
                        Button {
                            showPrivacySettingsSheet = true
                        } label: {
                            Text("Open Contacts & Privacy Settings")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.obsidianDeep)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(PartnerHubTheme.champagneGradient)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            // Search Input
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search contacts by name, phone, or role…", text: $searchQuery)
                    .textInputAutocapitalization(.never)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(PartnerHubTheme.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
            )
            .padding(.horizontal, 16)

            // 3 Smart Tabs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    tabPill(index: 0, title: "🚀 Invite & Earn (\(state.inviteContacts.count))")
                    tabPill(index: 1, title: "⚡ Quick Lead 50% CPA (\(state.allContacts.count))")
                    tabPill(index: 2, title: "🤝 On Lipslay (\(state.onLipslayContacts.count))")
                }
                .padding(.horizontal, 16)
            }

            let activeRows: [AffiliateSyncedContactItem] = {
                switch selectedTab {
                case 0: return filteredInvites
                case 1: return filteredAll
                default: return filteredOnLipslay
                }
            }()

            if activeRows.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "person.2.crop.square.stack")
                        .font(.system(size: 32))
                        .foregroundStyle(PartnerHubTheme.atelierGoldAccent)
                    Text(state.isSyncing ? "Finding people you know..." : "No contacts in this view yet")
                        .font(.subheadline.weight(.bold))
                    Text("Tap 🔄 Refresh above to update your referral & Quick Lead directory.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 28)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(activeRows) { item in
                            contactRowCard(item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    private func kpiPill(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
            Text(value)
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func tabPill(index: Int, title: String) -> some View {
        let active = (selectedTab == index)
        return Button {
            PartnerHaptics.lightImpact()
            selectedTab = index
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .heavy : .semibold))
                .foregroundStyle(active ? .white : PartnerHubTheme.textPrimary)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(
                    active
                        ? AnyShapeStyle(PartnerHubTheme.obsidian)
                        : AnyShapeStyle(PartnerHubTheme.cardSurface)
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(
                            active ? PartnerHubTheme.champagneGold.opacity(0.75) : PartnerHubTheme.cardBorder,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func contactRowCard(_ item: AffiliateSyncedContactItem) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Circle()
                    .fill(PartnerHubTheme.obsidian)
                    .frame(width: 40, height: 40)
                    .overlay(
                        Text(String(item.name.prefix(2)).uppercased())
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(PartnerHubTheme.champagneLight)
                    )
                Text(item.countryFlag)
                    .font(.system(size: 11))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
                    .lineLimit(1)

                Text(item.phone)
                    .font(.caption)
                    .foregroundStyle(PartnerHubTheme.textSecondary)
                    .lineLimit(1)

                if selectedTab == 1 {
                    Text(item.isOnLipslay ? "🟢 Already on Lipslay" : "✅ Eligible 50% CPA")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(item.isOnLipslay ? PartnerHubTheme.amber : PartnerHubTheme.emerald)
                } else if selectedTab == 2 {
                    Text(item.matchedRole.isEmpty ? "Lipslay Member" : item.matchedRole)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.emerald)
                }
            }

            Spacer(minLength: 4)

            if selectedTab == 0 {
                HStack(spacing: 6) {
                    Button {
                        sendWhatsAppInvite(to: item)
                    } label: {
                        Text("WhatsApp")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.green.opacity(0.88))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        sendSmsInvite(to: item)
                    } label: {
                        Text("SMS")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(PartnerHubTheme.subtleSurface)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else if selectedTab == 1 {
                Button {
                    viewModel.applySmartContactToQuickLead(item)
                    dismiss()
                } label: {
                    Text("⚡ Use as Quick Lead")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(PartnerHubTheme.emerald)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    dismiss()
                    Task {
                        await viewModel.openChatWithSyncedContact(item)
                    }
                } label: {
                    Text("💬 Message in App")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(PartnerHubTheme.obsidian)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(PartnerHubTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
        )
    }

    private func inviteMessage(for item: AffiliateSyncedContactItem) -> String {
        let first = item.name.split(separator: " ").first.map(String.init) ?? ""
        let greeting = (!first.isEmpty && !first.allSatisfy({ $0.isNumber || $0 == "+" })) ? "Hi \(first)!" : "Hi!"
        return "\(greeting) Book certified UAE salon, spa & wellness specialists at home on Lipslay using my VIP referral code \(referralCode): \(referralUrl)"
    }

    private func sendWhatsAppInvite(to item: AffiliateSyncedContactItem) {
        let text = inviteMessage(for: item)
        let digits = AffiliateSyncedContactItem.normalizeWhatsAppDigits(item.phone)
        let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if digits.count >= 8, let waUrl = URL(string: "https://wa.me/\(digits)?text=\(encoded)") {
            UIApplication.shared.open(waUrl)
            return
        }
        UIPasteboard.general.string = text
        viewModel.showBanner("Copied WhatsApp invite (?ref=\(referralCode))!")
    }

    private func sendSmsInvite(to item: AffiliateSyncedContactItem) {
        let text = inviteMessage(for: item)
        let encodedPhone = item.phone.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? item.phone
        let encodedBody = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let smsUrl = URL(string: "sms:\(encodedPhone)&body=\(encodedBody)") {
            UIApplication.shared.open(smsUrl)
            return
        }
        UIPasteboard.general.string = text
        viewModel.showBanner("Copied SMS referral invite (?ref=\(referralCode))!")
    }
}

// MARK: - Contacts & Privacy Settings Sheet (`LOCK-173`)

struct PartnerContactsPrivacySettingsSheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var contactsPrivacyEnabled: Bool = AffiliateContactSyncService.isContactsPrivacyEnabled()
    @State private var isDeletingSavedContacts: Bool = false
    @State private var showDeleteConfirmAlert: Bool = false

    private var permissionLabel: String {
        switch AffiliateContactSyncService.currentAuthorizationStatusString() {
        case "granted":
            return "Allowed in iOS Settings"
        case "permanently_denied", "denied":
            return "Denied in iOS Settings"
        default:
            return "Not Yet Requested"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PartnerSectionCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 10) {
                                Image(systemName: "lock.shield.fill")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(PartnerHubTheme.emerald)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Contacts & Privacy")
                                        .font(.headline)
                                        .foregroundStyle(PartnerHubTheme.textPrimary)
                                    Text("Control how Lipslay Partner Hub uses your device contacts.")
                                        .font(.caption)
                                        .foregroundStyle(PartnerHubTheme.textSecondary)
                                }
                            }

                            Divider()

                            Toggle(isOn: $contactsPrivacyEnabled) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Find People You Know")
                                        .font(.subheadline.weight(.bold))
                                    Text("Allow Lipslay Partner Hub to match contacts for referral invites, Quick Leads, and in-app partner chat.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .tint(PartnerHubTheme.emerald)
                            .onChange(of: contactsPrivacyEnabled) { _, newValue in
                                Task {
                                    await viewModel.setContactsPrivacyEnabled(newValue)
                                }
                            }

                            Divider()

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("iPhone Contacts Permission")
                                        .font(.caption.weight(.bold))
                                    Text(permissionLabel)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Open Settings") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        UIApplication.shared.open(url)
                                    }
                                }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                            }
                        }
                    }

                    PartnerSectionCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Saved Contacts Data")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.textPrimary)
                            Text("Remove previously uploaded contact names and phone numbers from Lipslay servers and clear local contact matches on this device.")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Button(role: .destructive) {
                                showDeleteConfirmAlert = true
                            } label: {
                                HStack(spacing: 8) {
                                    if isDeletingSavedContacts {
                                        ProgressView()
                                            .tint(.white)
                                    } else {
                                        Image(systemName: "trash.fill")
                                    }
                                    Text(isDeletingSavedContacts ? "Deleting Saved Contacts..." : "Delete Saved Contacts")
                                        .font(.subheadline.weight(.bold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(PartnerHubTheme.crimson)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(isDeletingSavedContacts)
                        }
                    }
                }
                .padding(16)
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .navigationTitle("Contacts & Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            .alert("Delete Saved Contacts?", isPresented: $showDeleteConfirmAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Saved Contacts", role: .destructive) {
                    Task {
                        isDeletingSavedContacts = true
                        await viewModel.deleteSavedContacts()
                        isDeletingSavedContacts = false
                    }
                }
            } message: {
                Text("This will delete your saved contacts from Lipslay servers and clear cached matches on this device.")
            }
        }
    }
}
