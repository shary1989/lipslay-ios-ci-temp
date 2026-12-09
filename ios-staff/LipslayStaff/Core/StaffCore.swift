import SwiftUI
import UIKit
import Foundation
import Combine
import Security

// MARK: - App Config

enum StaffConfig {
    static let apiBase = "https://lipslay.ae/api"
    static let versionName = "1.5.9"
    static let versionCode = 1517
    static let uaeEmirates = [
        "Dubai", "Abu Dhabi", "Sharjah", "Ajman",
        "Ras Al Khaimah", "Fujairah", "Umm Al Quwain"
    ]
    static let uaeCities = [
        "Dubai", "Abu Dhabi", "Sharjah", "Ajman",
        "Ras Al Khaimah", "Fujairah", "Umm Al Quwain", "Al Ain"
    ]
}

// MARK: - iOS Keychain Store (Replaces plaintext UserDefaults for `staff_token`)

enum StaffKeychainStore {
    private static let service = "com.lipslay.staff.keychain"

    @discardableResult
    static func save(_ key: String, value: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)

        var insertQuery = query
        insertQuery[kSecValueData as String] = data
        insertQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(insertQuery as CFDictionary, nil)
        return status == errSecSuccess
    }

    static func read(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - JSON Wrapper (`StaffJSON`)

struct StaffJSON {
    let raw: Any?

    init(_ raw: Any?) {
        self.raw = (raw == nil || raw is NSNull) ? nil : raw
    }

    var object: [String: Any]? { raw as? [String: Any] }
    var array: [Any]? { raw as? [Any] }
    var string: String? { raw as? String }
    var number: NSNumber? { raw as? NSNumber }
    var bool: Bool { (raw as? Bool) ?? (number?.boolValue ?? false) }
    var int: Int { number?.intValue ?? Int(string ?? "") ?? 0 }
    var double: Double { number?.doubleValue ?? Double(string ?? "") ?? 0 }

    func value(_ key: String) -> StaffJSON {
        StaffJSON(object?[key])
    }

    func string(_ key: String, default fallback: String = "") -> String {
        if let s = value(key).string, !s.isEmpty, s != "null", s != "nil" { return s }
        if let n = value(key).number { return n.stringValue }
        return fallback
    }

    func int(_ key: String, default fallback: Int = 0) -> Int {
        guard object?[key] != nil, !(object?[key] is NSNull) else { return fallback }
        return value(key).int
    }

    func double(_ key: String, default fallback: Double = 0) -> Double {
        guard object?[key] != nil, !(object?[key] is NSNull) else { return fallback }
        return value(key).double
    }

    func bool(_ key: String, default fallback: Bool = false) -> Bool {
        guard object?[key] != nil, !(object?[key] is NSNull) else { return fallback }
        return value(key).bool
    }

    func json(_ key: String) -> StaffJSON { value(key) }

    func jsonArray(_ key: String) -> [StaffJSON] {
        (value(key).array ?? []).map { StaffJSON($0) }
    }
}

// MARK: - Media URL Resolver (Upgrades http:// -> https:// for ATS)

enum StaffMediaURL {
    static func resolve(_ path: String) -> String {
        let clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean.lowercased() == "null" || clean.lowercased() == "nil" { return "" }
        if clean.lowercased().hasPrefix("http://") {
            return "https://" + String(clean.dropFirst("http://".count))
        }
        if clean.lowercased().hasPrefix("https://") {
            return clean
        }
        let origin = "https://lipslay.ae"
        return clean.hasPrefix("/") ? (origin + clean) : "\(origin)/\(clean)"
    }
}

// MARK: - Privacy Masking (`LOCK-140` Customer Phone Masking & `LOCK-28` Blind-Proxy Code)

enum StaffPhoneMasker {
    static func mask(_ rawPhone: String, fallbackId: Int = 0) -> String {
        let trimmed = rawPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter(\.isNumber)
        guard digits.count >= 4 else {
            return fallbackId > 0 ? String(format: "LIP-CUST-%04d", fallbackId) : "Protected via Lipslay"
        }
        let suffix2 = String(digits.suffix(2))
        let prefixCode = trimmed.hasPrefix("+971") || digits.hasPrefix("971") ? "+971" : "+••"
        return "\(prefixCode) •••• ••\(suffix2)"
    }

    static func blindClientCode(leadId: Int, rawMaskedId: String = "") -> String {
        let cleaned = rawMaskedId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("LIP-CUST-") {
            return cleaned
        }
        if leadId > 0 {
            return String(format: "LIP-CUST-%04d", leadId)
        }
        let digits = cleaned.filter(\.isNumber)
        if !digits.isEmpty, let num = Int(digits) {
            return String(format: "LIP-CUST-%04d", num)
        }
        return "LIP-CUST-VERIFIED"
    }

    static func blindClientCode(id: Int, rawCode: String = "") -> String {
        blindClientCode(leadId: id, rawMaskedId: rawCode)
    }
}

// MARK: - Content & Anti-Circumvention Safety Filter

enum StaffContentSafetyFilter {
    private static let blockedAdultTerms: [String] = [
        "nsfw", "xxx", "porn", "onlyfans", "nude", "nudity", "escort",
        "erotic", "sex ", "sexual", "18+happy", "sensual massage"
    ]

    static func validatePublicText(_ text: String) -> String? {
        let lower = " " + text.lowercased() + " "
        if blockedAdultTerms.contains(where: { lower.contains($0) }) {
            return "Content contains restricted adult or policy-violating terms. Lipslay maintains a strictly professional Salon & Spa community."
        }
        let digitCount = text.filter(\.isNumber).count
        if digitCount >= 8 || lower.contains("wa.me/") || lower.contains("whatsapp me") {
            return "Sharing personal phone numbers or external WhatsApp links is restricted under the Lipslay Zero-Bypass Charter."
        }
        return nil
    }
}

// MARK: - Session Store (`StaffSessionStore`)

extension Notification.Name {
    static let staffModerationDidChange = Notification.Name("staffModerationDidChange")
    static let staffSessionDidLogin = Notification.Name("staffSessionDidLogin")
    static let staffSessionWillLogout = Notification.Name("staffSessionWillLogout")
}

final class StaffSessionStore: ObservableObject {
    static let shared = StaffSessionStore()

    @Published var token: String?
    @Published var userId: Int
    @Published var name: String
    @Published var email: String
    @Published var phone: String
    @Published var avatarUrl: String
    @Published var referralCode: String {
        didSet { d.set(referralCode, forKey: "staff_referral_code") }
    }
    @Published var isOnline: Bool {
        didSet {
            d.set(isOnline, forKey: "staff_online")
            if Thread.isMainThread {
                StaffAuthStore.shared.bumpRevision()
            } else {
                Task { @MainActor in StaffAuthStore.shared.bumpRevision() }
            }
        }
    }
    @Published var legalAccepted: Bool {
        didSet { d.set(legalAccepted, forKey: "staff_legal_accepted") }
    }

    private let d = UserDefaults.standard

    init() {
        // Keychain-first read with seamless one-time migration from legacy UserDefaults
        if let kcToken = StaffKeychainStore.read("staff_token"), !kcToken.isEmpty {
            token = kcToken
            if d.object(forKey: "staff_token") != nil {
                d.removeObject(forKey: "staff_token")
            }
        } else if let legacyToken = d.string(forKey: "staff_token"), !legacyToken.isEmpty {
            _ = StaffKeychainStore.save("staff_token", value: legacyToken)
            d.removeObject(forKey: "staff_token")
            token = legacyToken
        } else {
            token = nil
        }

        userId = d.integer(forKey: "staff_user_id")
        name = d.string(forKey: "staff_name") ?? ""
        email = d.string(forKey: "staff_email") ?? ""
        phone = d.string(forKey: "staff_phone") ?? ""
        avatarUrl = d.string(forKey: "staff_avatar") ?? ""
        referralCode = d.string(forKey: "staff_referral_code") ?? ""
        isOnline = d.bool(forKey: "staff_online")
        legalAccepted = d.bool(forKey: "staff_legal_accepted")
    }

    var isLoggedIn: Bool { !(token?.isEmpty ?? true) }

    var activeReferralCode: String {
        if !referralCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return referralCode.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return userId > 0 ? "LIPSLAY\(userId)" : "LIPSLAY10"
    }

    func save(
        token: String,
        userId: Int,
        name: String,
        email: String = "",
        phone: String = "",
        avatar: String = "",
        referralCode: String = ""
    ) {
        self.token = token
        self.userId = userId
        self.name = name
        if !email.isEmpty { self.email = email; d.set(email, forKey: "staff_email") }
        if !phone.isEmpty { self.phone = phone; d.set(phone, forKey: "staff_phone") }
        if !avatar.isEmpty { self.avatarUrl = avatar; d.set(avatar, forKey: "staff_avatar") }
        if !referralCode.isEmpty { self.referralCode = referralCode }
        _ = StaffKeychainStore.save("staff_token", value: token)
        d.removeObject(forKey: "staff_token")
        d.set(userId, forKey: "staff_user_id")
        d.set(name, forKey: "staff_name")
        if Thread.isMainThread {
            StaffAuthStore.shared.bumpRevision()
            NotificationCenter.default.post(name: .staffSessionDidLogin, object: nil)
        } else {
            Task { @MainActor in
                StaffAuthStore.shared.bumpRevision()
                NotificationCenter.default.post(name: .staffSessionDidLogin, object: nil)
            }
        }
    }

    func clear() {
        StaffKeychainStore.delete("staff_token")
        StaffKeychainStore.delete("staff_chat_vault_pin")
        token = nil
        userId = 0
        name = ""
        email = ""
        phone = ""
        avatarUrl = ""
        referralCode = ""
        isOnline = false
        legalAccepted = false
        let keysToPurge = [
            "staff_token",
            "staff_user_id",
            "staff_name",
            "staff_email",
            "staff_phone",
            "staff_avatar",
            "staff_referral_code",
            "staff_legal_accepted",
            "staff_online",
            "staff_designation",
            "staff_clocked_in",
            "archived_conv_ids",
            "conv_tags_dict",
            "staff_blocked_user_ids",
            "staff_blocked_conv_ids",
            "deleted_for_me_msg_ids",
            "viewed_story_ids",
            "staff_apns_push_token",
            "staff_voip_push_token",
            "staff_fcm_push_token"
        ]
        for k in keysToPurge {
            d.removeObject(forKey: k)
        }
        for k in d.dictionaryRepresentation().keys {
            if k.hasPrefix("staff_chat_") || k.hasPrefix("draft_") || k.hasPrefix("safety_banner_dismissed_") {
                d.removeObject(forKey: k)
            }
        }
        if Thread.isMainThread {
            StaffAuthStore.shared.bumpRevision()
        } else {
            Task { @MainActor in StaffAuthStore.shared.bumpRevision() }
        }
    }
}

// MARK: - Legal Policy Server Status & Acceptance Helper

enum StaffLegalPolicyService {
    /// Checks local acceptance first; if not accepted locally, queries `GET staff/legal-policy/status`.
    /// Updates `StaffSessionStore.shared.legalAccepted` if server confirms `accepted == true`.
    /// Falls back to the local flag on 404 or network failure.
    @MainActor
    static func resolveAccepted() async -> Bool {
        if StaffSessionStore.shared.legalAccepted {
            return true
        }
        do {
            let res = try await StaffApiClient.shared.get("staff/legal-policy/status")
            if res.bool("accepted") {
                StaffSessionStore.shared.legalAccepted = true
                return true
            }
            return false
        } catch {
            return StaffSessionStore.shared.legalAccepted
        }
    }

    /// Posts `POST staff/legal-policy/accept` with `user_id`.
    /// Falls back to accepting locally on 404 or network failure; rethrows other server errors.
    @MainActor
    static func accept() async throws {
        do {
            _ = try await StaffApiClient.shared.post("staff/legal-policy/accept", [
                "user_id": StaffSessionStore.shared.userId
            ])
            StaffSessionStore.shared.legalAccepted = true
        } catch let err as StaffApiError where err.code == 404 {
            StaffSessionStore.shared.legalAccepted = true
        } catch is URLError {
            StaffSessionStore.shared.legalAccepted = true
        }
    }
}

// MARK: - Staff API Client (`StaffApiClient`)

struct StaffApiError: Error, LocalizedError {
    let message: String
    let code: Int
    var errorDescription: String? { message }
}

final class StaffApiClient {
    static let shared = StaffApiClient()
    static var isAppInForeground: Bool = true
    private let session = StaffSessionStore.shared

    func url(_ path: String) -> URL {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("https://") || trimmed.lowercased().hasPrefix("http://") {
            if let direct = URL(string: trimmed) { return direct }
            if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let encodedURL = URL(string: encoded) {
                return encodedURL
            }
        }

        let base = StaffConfig.apiBase.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var p = trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
        if p.lowercased().hasPrefix("/api/") {
            p = String(p.dropFirst(4))
        } else if p.lowercased() == "/api" {
            p = ""
        }

        let full = base + p
        if let valid = URL(string: full) {
            return valid
        }

        // Safe fallback encoding preserving `?` and `&` query delimiters
        let parts = p.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let rawPathPart = String(parts[0])
        let encodedPath = rawPathPart
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { seg in
                String(seg).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(seg)
            }
            .joined(separator: "/")

        var rebuilt = base + (encodedPath.hasPrefix("/") ? encodedPath : "/\(encodedPath)")
        if parts.count > 1 {
            let rawQuery = String(parts[1])
            let encodedQuery = rawQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? rawQuery
            rebuilt += "?" + encodedQuery
        }
        return URL(string: rebuilt) ?? URL(fileURLWithPath: "/")
    }

    func get(_ path: String) async throws -> StaffJSON {
        try await request("GET", path: path, body: nil)
    }

    func post(_ path: String, _ body: [String: Any] = [:]) async throws -> StaffJSON {
        try await request("POST", path: path, body: body)
    }

    func put(_ path: String, _ body: [String: Any] = [:]) async throws -> StaffJSON {
        try await request("PUT", path: path, body: body)
    }

    func patch(_ path: String, _ body: [String: Any] = [:]) async throws -> StaffJSON {
        try await request("PATCH", path: path, body: body)
    }

    func delete(_ path: String, _ body: [String: Any] = [:]) async throws -> StaffJSON {
        try await request("DELETE", path: path, body: body)
    }

    private static let alwaysNonFatal401PathFragments: [String] = [
        "/calls", "/rtc-config", "/voip-token", "/ads", "/broadcasting",
        "/presence", "/heartbeat", "/online", "/tracking", "/logout",
        "/campaigns", "/app-version", "/app-config", "/blind-proxy",
        "/partner-zone-leads", "/partner-network", "/whatsapp/session",
        "/growth", "legal-policy", "/device-token",
        "/passwordreset"
    ]

    private static let getOnlyNonFatal401PathFragments: [String] = [
        "/messenger", "/chat", "/notifications", "/rewards", "/reels", "/stories"
    ]

    static func isNonFatal401Path(_ path: String, method: String = "GET") -> Bool {
        let raw = path.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let clean = "/" + raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if alwaysNonFatal401PathFragments.contains(where: { clean.contains($0) }) {
            return true
        }
        if clean.contains("/notifications") {
            return method.uppercased() == "GET"
        }
        if clean.contains("/notification") {
            return true
        }
        if getOnlyNonFatal401PathFragments.contains(where: { clean.contains($0) }) {
            return method.uppercased() == "GET"
        }
        return false
    }

    static func isStaffEndpointPath(_ path: String) -> Bool {
        var clean = path.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let qIdx = clean.firstIndex(of: "?") {
            clean = String(clean[..<qIdx])
        }
        if !clean.hasPrefix("/") { clean = "/" + clean }
        if clean.hasPrefix("/api/") { clean = String(clean.dropFirst(4)) }
        return clean == "/staff" || clean.hasPrefix("/staff/") || clean.hasPrefix("/v1/staff/") || clean.hasPrefix("/staffprofile") || clean.hasPrefix("/stafforders")
    }

    static func pendingSpecialistFallbackPayload() -> [String: Any] {
        [
            "ok": true,
            "status": true,
            "completeness": 0,
            "completeness_percent": 0,
            "is_online": StaffSessionStore.shared.isOnline,
            "orders": [] as [[String: Any]],
            "services": [] as [[String: Any]],
            "products": [] as [[String: Any]],
            "campaigns": [] as [[String: Any]],
            "leads": [] as [[String: Any]],
            "balance": 0.0,
            "pending_approval": true
        ]
    }

    private func request(_ method: String, path: String, body: [String: Any]?) async throws -> StaffJSON {
        var req = URLRequest(url: url(path))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ios-staff", forHTTPHeaderField: "X-App-Platform")
        req.setValue("staff", forHTTPHeaderField: "X-Lipslay-App")
        req.setValue(StaffConfig.versionName, forHTTPHeaderField: "X-App-Version")
        req.setValue(StaffApiClient.isAppInForeground ? "1" : "0", forHTTPHeaderField: "X-App-Foreground")
        if let token = session.token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body = body {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let parsed = Self.parse(data)

        if status == 401 && !Self.isNonFatal401Path(path, method: method) {
            await MainActor.run { session.clear() }
        }
        if method == "GET" && status == 403 && Self.isStaffEndpointPath(path) {
            return StaffJSON(Self.pendingSpecialistFallbackPayload())
        }
        guard (200..<300).contains(status) else {
            let msg = parsed.string("message").isEmpty
                ? (parsed.string("error").isEmpty ? "Request failed (\(status))" : parsed.string("error"))
                : parsed.string("message")
            throw StaffApiError(message: msg, code: status)
        }
        return parsed
    }

    static func parse(_ data: Data) -> StaffJSON {
        if let obj = try? JSONSerialization.jsonObject(with: data) {
            if let arr = obj as? [Any] {
                return StaffJSON(["items": arr, "data": arr, "orders": arr])
            }
            return StaffJSON(obj)
        }
        return StaffJSON([:])
    }
}

// MARK: - Theme & Palette (`StaffPalette` & `StaffThemeManager`)

enum StaffThemeMode: String {
    case system, light, dark
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var uiInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

final class StaffThemeManager: ObservableObject {
    static let shared = StaffThemeManager()
    @Published var mode: StaffThemeMode = StaffThemeMode(rawValue: UserDefaults.standard.string(forKey: "staff_theme_mode") ?? "system") ?? .system {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "staff_theme_mode")
            DispatchQueue.main.async { [weak self] in
                self?.applyInterfaceStyle()
            }
        }
    }

    init() {
        DispatchQueue.main.async { [weak self] in
            self?.applyInterfaceStyle()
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
        case .system: return activeSystemIsDark
        case .light: return false
        case .dark: return true
        }
    }

    func toggle() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        mode = isDark ? .light : .dark
    }

    @MainActor
    func applyInterfaceStyle() {
        let style = mode.uiInterfaceStyle
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

@MainActor
final class StaffUnreadBadgeStore: ObservableObject {
    static let shared = StaffUnreadBadgeStore()
    @Published var chatUnreadCount: Int = 0
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    static func adaptive(light: Color, dark: Color) -> Color {
        Color(UIColor { trait in
            UIColor(trait.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

enum StaffPalette {
    static var ink: Color { .adaptive(light: Color(hex: 0x0B0F17), dark: Color(hex: 0xF5EFE3)) }
    static var mute: Color { .adaptive(light: Color(hex: 0x5C6473), dark: Color(hex: 0x94A3B8)) }
    static var subtle: Color { .adaptive(light: Color(hex: 0x8A8377), dark: Color(hex: 0x64748B)) }
    static var pageBg: Color { .adaptive(light: Color(hex: 0xF6F2EA), dark: Color(hex: 0x07090F)) }
    static var surface2: Color { .adaptive(light: Color(hex: 0xFFFFFF), dark: Color(hex: 0x0F131C)) }
    static var border: Color { .adaptive(light: Color(hex: 0xE9E2D5), dark: Color.white.opacity(0.12)) }

    static let coral = Color(hex: 0xE11D48)
    static let rose = Color(hex: 0xF43F5E)
    static let navBlue = Color(hex: 0x2563EB)
    static let emerald = Color(hex: 0x10B981)
    static let amber = Color(hex: 0xF59E0B)
    static let danger = Color(hex: 0xEF4444)
    static let luxeGold = Color(hex: 0xD4AF37)
    static let gold = Color(hex: 0xD4AF37)
    static let luxeGoldChampagne = Color(hex: 0xDFBA73)

    static let heroGradient = LinearGradient(
        colors: [Color(hex: 0x1E1B4B), Color(hex: 0x31102F), Color(hex: 0xE11D48)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Shared UI Components

struct StaffAsyncImage: View {
    let path: String
    var body: some View {
        let resolved = StaffMediaURL.resolve(path)
        if let url = URL(string: resolved), !resolved.isEmpty {
            AsyncImage(url: url) { phase in
                if case .success(let img) = phase {
                    img.resizable().scaledToFill()
                } else {
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            StaffPalette.coral.opacity(0.12)
            Image(systemName: "sparkles")
                .foregroundStyle(StaffPalette.coral)
        }
    }
}

struct StaffPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var busy: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().tint(.white)
                } else {
                    if let icon = icon { Image(systemName: icon) }
                    Text(title).fontWeight(.bold)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(StaffPalette.coral)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(busy)
    }
}

struct StaffStatusBadge: View {
    let status: String

    private var color: Color {
        switch status.lowercased() {
        case "complete", "completed", "paid", "verified", "approved": return StaffPalette.emerald
        case "inprogress", "in_progress", "started", "on_the_way": return StaffPalette.navBlue
        case "confirm", "confirmed", "accepted": return StaffPalette.luxeGold
        case "cancel", "cancelled", "declined", "rejected", "failed": return StaffPalette.danger
        default: return StaffPalette.amber
        }
    }

    var body: some View {
        Text(status.capitalized)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.14))
            .clipShape(Capsule())
    }
}

// MARK: - Pro Hub Unified Extensions, Theme, Avatar, AuthStore & Multipart API Client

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
        if let s = self[key] as? String {
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if let i = Int(cleaned) { return i }
            if let d = Double(cleaned) { return Int(d) }
        }
        return fallback
    }

    func double(_ key: String, fallback: Double = 0) -> Double {
        if let d = self[key] as? Double { return d }
        if let n = self[key] as? NSNumber { return n.doubleValue }
        if let s = self[key] as? String {
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "AED", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let d = Double(cleaned) { return d }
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

enum StaffTheme {
    static var background: Color { .adaptive(light: Color(hex: 0xF6F2EA), dark: Color(hex: 0x07090F)) }
    static var surface: Color { .adaptive(light: Color(hex: 0xFFFFFF), dark: Color(hex: 0x0F131C)) }
    static var surfaceElevated: Color { .adaptive(light: Color(hex: 0xEFEAE0), dark: Color(hex: 0x171D2A)) }
    static var border: Color { .adaptive(light: Color(hex: 0xE9E2D5), dark: Color.white.opacity(0.12)) }
    static var ink: Color { .adaptive(light: Color(hex: 0x0B0F17), dark: Color(hex: 0xF5EFE3)) }
    static let rose = StaffPalette.coral
    static let roseSoft = StaffPalette.rose
    static let gold = StaffPalette.luxeGold
    static let emerald = StaffPalette.emerald
    static let amber = StaffPalette.amber
    static var textMuted: Color { .adaptive(light: Color(hex: 0x5C6473), dark: Color(hex: 0x94A3B8)) }
}

struct StaffAvatarView: View {
    let url: String?
    let name: String
    var size: CGFloat = 48

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let chars = parts.compactMap { $0.first }.map { String($0).uppercased() }.joined()
        return chars.isEmpty ? "LP" : chars
    }

    private var isGenericAvatar: Bool {
        guard let raw = url?.lowercased(), !raw.isEmpty else { return true }
        return raw.contains("default.png") || raw.contains("logo.svg") || raw.contains("placeholder")
    }

    var body: some View {
        let resolved = isGenericAvatar ? "" : StaffMediaURL.resolve(url ?? "")
        if let validUrl = URL(string: resolved), !resolved.isEmpty {
            AsyncImage(url: validUrl) { phase in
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
                colors: [Color(hex: 0xE11D48), Color(hex: 0x9333EA)],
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

// MARK: - Canonical Beauty, Salon & Spa Filter + 24-Shade Swatches (`LOCK-144/145/153`)

enum StaffBeautyCatalog {
    static let canonicalCategoryGroups: [(group: String, designations: [String])] = [
        ("Hair & Salon Styling", [
            "Hair Stylist & Colorist", "Keratin & Hair Treatment Specialist", "Blowdry & Updo Specialist", "Hair Extensions Specialist"
        ]),
        ("Massage, Spa & Wellness", [
            "Certified Massage Therapist", "Moroccan Hammam & Body Scrub Specialist", "Lymphatic Drainage & Reflexology Therapist", "Aromatherapy & Thai Spa Specialist"
        ]),
        ("Facial, Skin & Laser Clinic", [
            "HydraFacial & Skin Aesthetics Specialist", "Laser Hair Removal Technician", "Anti-Aging & Chemical Peel Aesthetician", "Organic Facial & Glow Specialist"
        ]),
        ("Nails, Lashes & Brows", [
            "Nail Art, Gel & Acrylic Technician", "Russian Manicure & Pedicure Specialist", "Eyelash Extensions & Lift Artist", "Brow Lamination, Threading & Tinting Artist"
        ]),
        ("Makeup, Henna & Bridal", [
            "Bridal & Glam Makeup Artist", "Emirati & Bridal Henna Artist", "Editorial & Party Makeup Specialist", "Full Bridal Package Coordinator"
        ]),
        ("Men's Grooming & Barber", [
            "Master Barber & Beard Stylist", "Men's Facial & Executive Grooming Specialist", "Men's Relaxation & Sports Massage Therapist"
        ])
    ]

    private static let nonBeautyBlockedKeywords: [String] = [
        "plumber", "plumbing", "electrician", "electrical", "hvac", "ac repair", "ac service",
        "air condition", "carpenter", "handyman", "pest", "moving", "packer", "painter",
        "painting", "masonry", "mechanic", "car wash", "auto", "lawyer", "legal",
        "accountant", "tax", "it support", "software", "web dev", "tutor", "forklift",
        "warehouse", "construction", "welder", "home cleaning", "deep cleaning", "maid",
        "sofa cleaning", "carpet cleaning", "tank cleaning", "appliance", "refrigerator",
        "washing machine", "healthcare", "home nurse", "nursing", "doctor on call",
        "iv drip", "lab test", "blood test", "physiotherapy", "dental", "dentist",
        "ambulance", "pharmacy", "maintenance"
    ]

    static func isBeautyOnly(_ rawText: String) -> Bool {
        let lower = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return !nonBeautyBlockedKeywords.contains(where: { lower.contains($0) })
    }

    static func isBeautyService(_ dict: [String: Any]) -> Bool {
        let name = dict.string("name", fallback: dict.string("title"))
        let cat = dict.string("category_name", fallback: dict.string("category", fallback: dict.dict("category")?.string("name") ?? ""))
        let desc = dict.string("description")
        let combined = "\(name) \(cat) \(desc)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else { return false }
        return isBeautyOnly(combined)
    }

    static func filterBeautyDesignations(_ rawList: [String]) -> [String] {
        let cleaned = rawList.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { item in
            isBeautyOnly(item)
        }
        if !cleaned.isEmpty { return cleaned }
        return canonicalCategoryGroups.flatMap { $0.designations }
    }

    /// `LOCK-153`: 24-Shade Salon Swatch Palette (Nail Gel, Lip, Hair Tone & Bridal Foundation Shades)
    static let twentyFourShadeSwatches: [(code: String, name: String, hex: UInt32)] = [
        ("SH01", "Porcelain Ivory", 0xF8E8DC),
        ("SH02", "Warm Sand", 0xECCBAE),
        ("SH03", "Golden Beige", 0xDFAF88),
        ("SH04", "Desert Honey", 0xC68B59),
        ("SH05", "Rich Caramel", 0x9C6234),
        ("SH06", "Deep Espresso", 0x5C3620),
        ("SH07", "Ballet Nude", 0xF4C2C2),
        ("SH08", "Dusty Rose", 0xD88394),
        ("SH09", "Desert Mauve", 0xB56576),
        ("SH10", "Dubai Coral", 0xF43F5E),
        ("SH11", "Classic Crimson", 0xDC2626),
        ("SH12", "Velvet Berry", 0x881337),
        ("SH13", "Bridal Plum", 0x581C87),
        ("SH14", "French Pearl", 0xFDF2F8),
        ("SH15", "Champagne Chrome", 0xDFBA73),
        ("SH16", "24K Royal Gold", 0xD4AF37),
        ("SH17", "Rose Gold Foil", 0xB76E79),
        ("SH18", "Platinum Blonde", 0xEDE0D4),
        ("SH19", "Ash Balayage", 0xA89F91),
        ("SH20", "Copper Auburn", 0xA44A3F),
        ("SH21", "Chestnut Truffle", 0x6F4E37),
        ("SH22", "Midnight Jet", 0x1C1917),
        ("SH23", "Emerald Glaze", 0x059669),
        ("SH24", "Sapphire Couture", 0x1D4ED8)
    ]
}

struct StaffUser {
    var id: Int
    var name: String
    var email: String
    var phone: String
    var avatar: String
    var designation: String
    var isOnline: Bool
}

@Observable
final class StaffAuthStore {
    static let shared = StaffAuthStore()

    var revision: Int = 0
    var deleteAccountError: String? = nil

    func bumpRevision() {
        revision += 1
    }

    var user: StaffUser? {
        _ = revision
        let s = StaffSessionStore.shared
        guard s.isLoggedIn else { return nil }
        return StaffUser(
            id: s.userId > 0 ? s.userId : 1,
            name: s.name.isEmpty ? "Salon Specialist" : s.name,
            email: s.email,
            phone: s.phone,
            avatar: s.avatarUrl,
            designation: UserDefaults.standard.string(forKey: "staff_designation") ?? "Senior Beauty Specialist",
            isOnline: s.isOnline
        )
    }

    func updateUser(_ u: StaffUser) {
        let s = StaffSessionStore.shared
        s.name = u.name
        s.phone = u.phone
        s.avatarUrl = u.avatar
        s.isOnline = u.isOnline
        UserDefaults.standard.set(u.name, forKey: "staff_name")
        UserDefaults.standard.set(u.phone, forKey: "staff_phone")
        UserDefaults.standard.set(u.avatar, forKey: "staff_avatar")
        UserDefaults.standard.set(u.designation, forKey: "staff_designation")
        revision += 1
    }

    private static func buildUnbindPushTokenPayload(userId: Int, apns: String, voip: String, fcm: String) -> [String: Any]? {
        let cleanApns = apns.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVoip = voip.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanFcm = fcm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanApns.isEmpty || !cleanVoip.isEmpty || !cleanFcm.isEmpty else { return nil }
        var body: [String: Any] = [
            "user_id": userId,
            "app_type": "staff",
            "device_type": "ios"
        ]
        if !cleanApns.isEmpty {
            body["apns_token"] = cleanApns
            body["device_token"] = cleanApns
        }
        if !cleanFcm.isEmpty {
            body["fcm_token"] = cleanFcm
            if body["device_token"] == nil {
                body["device_token"] = cleanFcm
            }
        }
        if !cleanVoip.isEmpty {
            body["voip_token"] = cleanVoip
        }
        return body
    }

    private static func unbindPushTokensBeforeLogout(
        token: String,
        userId: Int,
        apns: String,
        voip: String,
        fcm: String
    ) async {
        guard let unbindBody = buildUnbindPushTokenPayload(
            userId: userId,
            apns: apns,
            voip: voip,
            fcm: fcm
        ),
        let bodyData = try? JSONSerialization.data(withJSONObject: unbindBody) else { return }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.5
        config.timeoutIntervalForResource = 2.5
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        for path in ["/notifications/unbind-token", "/v1/notifications/unbind-token"] {
            var req = URLRequest(url: StaffApiClient.shared.url(path))
            req.httpMethod = "POST"
            req.timeoutInterval = 2.5
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("ios-staff", forHTTPHeaderField: "X-App-Platform")
            req.setValue("staff", forHTTPHeaderField: "X-Lipslay-App")
            req.setValue(StaffConfig.versionName, forHTTPHeaderField: "X-App-Version")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.httpBody = bodyData
            if let (_, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200..<300).contains(http.statusCode) {
                break
            }
        }
    }

    func performGracefulLogout() async {
        NotificationCenter.default.post(name: .staffSessionWillLogout, object: nil)
        let tokenSnapshot = StaffSessionStore.shared.token
        let uidSnapshot = StaffSessionStore.shared.userId
        let apnsSnapshot = UserDefaults.standard.string(forKey: "staff_apns_push_token") ?? ""
        let voipSnapshot = UserDefaults.standard.string(forKey: "staff_voip_push_token") ?? ""
        let fcmSnapshot = UserDefaults.standard.string(forKey: "staff_fcm_push_token") ?? ""
        if let tok = tokenSnapshot, !tok.isEmpty {
            await Self.unbindPushTokensBeforeLogout(
                token: tok,
                userId: uidSnapshot,
                apns: apnsSnapshot,
                voip: voipSnapshot,
                fcm: fcmSnapshot
            )
            _ = try? await StaffApiClient.shared.post("/v1/presence/heartbeat", [
                "status": "offline",
                "is_foreground": false
            ])
            _ = try? await StaffApiClient.shared.post("/staff/presence/heartbeat", [
                "status": "offline",
                "is_online": false,
                "user_id": uidSnapshot
            ])
            _ = try? await StaffApiClient.shared.post("/logout", [:])
        }
        await MainActor.run {
            StaffSessionStore.shared.clear()
            revision += 1
        }
    }

    func logout() {
        NotificationCenter.default.post(name: .staffSessionWillLogout, object: nil)
        let tokenSnapshot = StaffSessionStore.shared.token
        let uidSnapshot = StaffSessionStore.shared.userId
        let apnsSnapshot = UserDefaults.standard.string(forKey: "staff_apns_push_token") ?? ""
        let voipSnapshot = UserDefaults.standard.string(forKey: "staff_voip_push_token") ?? ""
        let fcmSnapshot = UserDefaults.standard.string(forKey: "staff_fcm_push_token") ?? ""
        if let tok = tokenSnapshot, !tok.isEmpty {
            Task { @MainActor in
                await Self.unbindPushTokensBeforeLogout(
                    token: tok,
                    userId: uidSnapshot,
                    apns: apnsSnapshot,
                    voip: voipSnapshot,
                    fcm: fcmSnapshot
                )
                var req = URLRequest(url: StaffApiClient.shared.url("/v1/presence/heartbeat"))
                req.httpMethod = "POST"
                req.timeoutInterval = 2.5
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
                req.httpBody = try? JSONSerialization.data(withJSONObject: [
                    "status": "offline",
                    "is_foreground": false,
                    "user_id": uidSnapshot
                ])
                _ = try? await URLSession.shared.data(for: req)
                StaffSessionStore.shared.clear()
                self.revision += 1
            }
        } else {
            StaffSessionStore.shared.clear()
            revision += 1
        }
    }

    @discardableResult
    func deleteAccount(reason: String = "user_requested_permanent_deletion") async -> Bool {
        let uid = StaffSessionStore.shared.userId
        var anySucceeded = false
        var urlErrorCount = 0
        var lastErrorMessage: String?

        do {
            _ = try await StaffAPIClient.shared.post("staff/request-deletion", body: ["user_id": uid, "reason": reason])
            anySucceeded = true
        } catch let ue as URLError {
            urlErrorCount += 1
            lastErrorMessage = ue.localizedDescription
        } catch {
            lastErrorMessage = error.localizedDescription
        }

        if !anySucceeded && urlErrorCount == 1 {
            await MainActor.run {
                self.deleteAccountError = "Unable to delete account while offline. Please check your internet connection and try again."
                self.revision += 1
            }
            return false
        }

        if !anySucceeded, let errMsg = lastErrorMessage {
            await MainActor.run {
                self.deleteAccountError = "Could not complete account deletion (\(errMsg)). Please try again."
                self.revision += 1
            }
            return false
        }

        NotificationCenter.default.post(name: .staffSessionWillLogout, object: nil)
        await MainActor.run {
            self.deleteAccountError = nil
            StaffSessionStore.shared.clear()
            self.revision += 1
        }
        return true
    }
}

enum StaffModerationStore {
    static let blockedUsersKey = "staff_blocked_user_ids"
    static let blockedConvsKey = "staff_blocked_conv_ids"

    static func blockedUserIds() -> Set<Int> {
        let ints = (UserDefaults.standard.array(forKey: blockedUsersKey) as? [Int]) ?? []
        return Set(ints.filter { $0 > 0 })
    }

    static func blockedConvIds() -> Set<String> {
        let strs = UserDefaults.standard.stringArray(forKey: blockedConvsKey) ?? []
        return Set(strs.filter { !$0.isEmpty })
    }

    static func isUserBlocked(_ userId: Int) -> Bool {
        userId > 0 && blockedUserIds().contains(userId)
    }

    static func isConversationBlocked(id: String = "", uuid: String = "", convId: Int = 0, peerUserId: Int = 0) -> Bool {
        if peerUserId > 0 && isUserBlocked(peerUserId) { return true }
        let set = blockedConvIds()
        if !id.isEmpty && set.contains(id) { return true }
        if !uuid.isEmpty && set.contains(uuid) { return true }
        if convId > 0 && set.contains("\(convId)") { return true }
        return false
    }

    static func setBlocked(
        blocked: Bool,
        userId: Int = 0,
        convKey: String = "",
        uuid: String = "",
        convId: Int = 0
    ) {
        var users = blockedUserIds()
        var convs = blockedConvIds()
        if blocked {
            if userId > 0 { users.insert(userId) }
            if !convKey.isEmpty { convs.insert(convKey) }
            if !uuid.isEmpty { convs.insert(uuid) }
            if convId > 0 { convs.insert("\(convId)") }
        } else {
            if userId > 0 { users.remove(userId) }
            if !convKey.isEmpty { convs.remove(convKey) }
            if !uuid.isEmpty { convs.remove(uuid) }
            if convId > 0 { convs.remove("\(convId)") }
        }
        UserDefaults.standard.set(Array(users), forKey: blockedUsersKey)
        UserDefaults.standard.set(Array(convs), forKey: blockedConvsKey)
        NotificationCenter.default.post(name: .staffModerationDidChange, object: nil)
    }

    static func reportContent(
        targetType: String,
        targetId: String,
        reportedUserId: Int = 0,
        reason: String
    ) async {
        _ = try? await StaffAPIClient.shared.post("user/report", body: [
            "target_type": targetType,
            "target_id": targetId,
            "reported_user_id": reportedUserId,
            "reason": reason
        ])
    }

    static func syncBlockServer(userId: Int, blocked: Bool, reason: String = "user_blocked") async {
        guard userId > 0 else { return }
        if blocked {
            _ = try? await StaffAPIClient.shared.post("user/block", body: [
                "user_id": userId,
                "blocked_user_id": userId,
                "reason": reason
            ])
        } else {
            _ = try? await StaffAPIClient.shared.post("user/unblock", body: [
                "user_id": userId,
                "blocked_user_id": userId
            ])
        }
    }
}

struct StaffMultipartFile {
    let field: String
    let fileName: String
    let mimeType: String
    let data: Data

    init(field: String, fileName: String, mimeType: String, data: Data) {
        self.field = field
        self.fileName = fileName
        self.mimeType = mimeType
        self.data = data
    }
}

final class StaffAPIClient {
    static let shared = StaffAPIClient()

    func get(_ path: String, query: [String: String] = [:]) async throws -> [String: Any] {
        var fullPath = path
        if !query.isEmpty {
            let qs = query.map { key, val in
                let ek = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
                let ev = val.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? val
                return "\(ek)=\(ev)"
            }.joined(separator: "&")
            fullPath += (fullPath.contains("?") ? "&" : "?") + qs
        }
        do {
            let res = try await StaffApiClient.shared.get(fullPath)
            return res.object ?? [:]
        } catch let err as StaffApiError where err.code == 403 && StaffApiClient.isStaffEndpointPath(fullPath) {
            return StaffApiClient.pendingSpecialistFallbackPayload()
        }
    }

    func post(_ path: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        let res = try await StaffApiClient.shared.post(path, body)
        return res.object ?? [:]
    }

    func put(_ path: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        let res = try await StaffApiClient.shared.put(path, body)
        return res.object ?? [:]
    }

    func patch(_ path: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        let res = try await StaffApiClient.shared.patch(path, body)
        return res.object ?? [:]
    }

    func delete(_ path: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        let res = try await StaffApiClient.shared.delete(path, body)
        return res.object ?? [:]
    }

    func uploadMultipart(
        _ path: String,
        fields: [String: String],
        fileField: String,
        fileName: String,
        mimeType: String,
        fileData: Data
    ) async throws -> [String: Any] {
        try await uploadMultipartFiles(
            path,
            fields: fields,
            files: [StaffMultipartFile(field: fileField, fileName: fileName, mimeType: mimeType, data: fileData)]
        )
    }

    func uploadMultipartFiles(
        _ path: String,
        fields: [String: String] = [:],
        files: [(field: String, fileName: String, mimeType: String, data: Data)]
    ) async throws -> [String: Any] {
        let mapped = files.map { StaffMultipartFile(field: $0.field, fileName: $0.fileName, mimeType: $0.mimeType, data: $0.data) }
        return try await uploadMultipartFiles(path, fields: fields, files: mapped)
    }

    func uploadMultipartFiles(
        _ path: String,
        fields: [String: String] = [:],
        files: [StaffMultipartFile]
    ) async throws -> [String: Any] {
        let boundary = "Boundary-\(UUID().uuidString)"
        var req = URLRequest(url: StaffApiClient.shared.url(path))
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ios-staff", forHTTPHeaderField: "X-App-Platform")
        req.setValue("staff", forHTTPHeaderField: "X-Lipslay-App")
        req.setValue(StaffConfig.versionName, forHTTPHeaderField: "X-App-Version")
        req.setValue(StaffApiClient.isAppInForeground ? "1" : "0", forHTTPHeaderField: "X-App-Foreground")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let token = StaffSessionStore.shared.token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        var body = Data()
        for (k, v) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(v)\r\n".data(using: .utf8)!)
        }
        for file in files where !file.data.isEmpty {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(file.field)\"; filename=\"\(file.fileName)\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: \(file.mimeType)\r\n\r\n".data(using: .utf8)!)
            body.append(file.data)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let parsed = StaffApiClient.parse(data)
        if status == 401 && !StaffApiClient.isNonFatal401Path(path, method: "POST") {
            await MainActor.run { StaffSessionStore.shared.clear() }
        }
        guard (200..<300).contains(status) else {
            let msg = parsed.string("message").isEmpty
                ? (parsed.string("error").isEmpty ? "Multipart upload failed (\(status))" : parsed.string("error"))
                : parsed.string("message")
            throw StaffApiError(message: msg, code: status)
        }
        return parsed.object ?? [:]
    }
}
