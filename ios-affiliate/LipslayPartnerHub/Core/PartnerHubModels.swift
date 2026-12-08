import Foundation

// MARK: - URL & Identifier Normalization Helpers

enum PartnerURLNormalizer {
    private static let invalidNullTokens: Set<String> = [
        "", "null", "<null>", "nil", "undefined", "none", "nan"
    ]

    static var defaultOrigin: String {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String {
            let sanitized = PartnerHubApiClient.sanitizePublicUrl(raw)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !sanitized.isEmpty {
                if sanitized.lowercased().hasSuffix("/api") {
                    return String(sanitized.dropLast(4))
                }
                return sanitized
            }
        }
        return "https://lipslay.ae"
    }

    static func cleanNonNullString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        if invalidNullTokens.contains(trimmed.lowercased()) {
            return nil
        }
        return trimmed
    }

    /// Normalizes relative paths like `"/images/logo.png"` or leaked local dev hosts into `"https://lipslay.ae/images/logo.png"`.
    static func normalizeAssetURL(_ raw: String?) -> String? {
        guard let clean = cleanNonNullString(raw) else {
            return nil
        }
        let candidate: String
        let lower = clean.lowercased()
        if lower.hasPrefix("file://") {
            return clean
        } else if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("//") {
            candidate = clean
        } else {
            let path = clean.hasPrefix("/") ? clean : "/\(clean)"
            candidate = defaultOrigin + path
        }
        let sanitized = PartnerHubApiClient.sanitizePublicUrl(candidate)
        return sanitized.isEmpty ? nil : sanitized
    }

    /// Guarantees `shareUrl` is NEVER empty, `"null"`, or a non-HTTPS development origin — falls back to `"https://lipslay.ae/partner-hub/r/{CODE}?offer=..."`.
    static func normalizeShareURL(
        _ raw: String?,
        offerRef: String? = nil,
        partnerCode: String? = nil
    ) -> String {
        if let clean = cleanNonNullString(raw) {
            let candidate: String
            if clean.lowercased().hasPrefix("http://") || clean.lowercased().hasPrefix("https://") || clean.hasPrefix("//") {
                candidate = clean
            } else {
                let path = clean.hasPrefix("/") ? clean : "/\(clean)"
                candidate = defaultOrigin + path
            }
            let sanitized = PartnerHubApiClient.sanitizePublicUrl(candidate)
            if !sanitized.isEmpty {
                return sanitized
            }
        }
        let safeCode = cleanNonNullString(partnerCode)?
            .uppercased()
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "PARTNER"
        let cleanOffer = cleanNonNullString(offerRef) ?? "proj:lipslay-beauty-spa"
        let encodedOffer = cleanOffer.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "proj:lipslay-beauty-spa"
        return "\(defaultOrigin)/partner-hub/r/\(safeCode)?offer=\(encodedOffer)"
    }

    /// Deterministic non-random fallback ID when an offer row omits explicit `offer_ref`/`id`.
    static func deterministicOfferFallbackId(title: String, slug: String, indexHint: String = "") -> String {
        let base = "\(slug)-\(title)-\(indexHint)"
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        if !base.isEmpty {
            return "offer:\(base.prefix(64))"
        }
        return "offer:lipslay-default"
    }

    /// Extracts positive integer conversation ID without confusing `"chat.conversation.42"` channel names with raw string routes.
    static func extractNumericConversationId(explicitInt: Int?, stringCandidates: [String?]) -> Int? {
        if let explicitInt, explicitInt > 0 {
            return explicitInt
        }
        for candidate in stringCandidates {
            guard let clean = cleanNonNullString(candidate) else { continue }
            if let directInt = Int(clean), directInt > 0 {
                return directInt
            }
            let lower = clean.lowercased()
            if lower.hasPrefix("chat.conversation.") {
                let tail = String(clean.dropFirst("chat.conversation.".count))
                if let parsed = Int(tail), parsed > 0 {
                    return parsed
                }
            }
        }
        return nil
    }
}

// MARK: - Resilient Coding Key & Flexible Value Helpers

struct AnyCodingKey: CodingKey, Hashable {
    var stringValue: String
    var intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }

    init(_ key: String) {
        self.stringValue = key
        self.intValue = nil
    }
}

extension KeyedDecodingContainer where K == AnyCodingKey {
    func unwrappedDataContainer() -> KeyedDecodingContainer<AnyCodingKey> {
        if let nested = try? nestedContainer(keyedBy: AnyCodingKey.self, forKey: AnyCodingKey("data")) {
            return nested
        }
        return self
    }

    func nestedObject(_ key: String) -> KeyedDecodingContainer<AnyCodingKey>? {
        try? nestedContainer(keyedBy: AnyCodingKey.self, forKey: AnyCodingKey(key))
    }

    func flexString(_ keys: [String], default fallback: String = "") -> String {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)
            if let str = try? decodeIfPresent(String.self, forKey: key),
               let valid = PartnerURLNormalizer.cleanNonNullString(str) {
                return valid
            }
            if let intVal = try? decodeIfPresent(Int.self, forKey: key) {
                return String(intVal)
            }
            if let dblVal = try? decodeIfPresent(Double.self, forKey: key) {
                return String(dblVal)
            }
        }
        return fallback
    }

    func flexOptionalString(_ keys: [String]) -> String? {
        PartnerURLNormalizer.cleanNonNullString(flexString(keys, default: ""))
    }

    func flexDouble(_ keys: [String], default fallback: Double = 0.0) -> Double {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)
            if let dbl = try? decodeIfPresent(Double.self, forKey: key) {
                return dbl
            }
            if let intVal = try? decodeIfPresent(Int.self, forKey: key) {
                return Double(intVal)
            }
            if let str = try? decodeIfPresent(String.self, forKey: key),
               let valid = PartnerURLNormalizer.cleanNonNullString(str) {
                let cleaned = valid
                    .replacingOccurrences(of: "AED", with: "")
                    .replacingOccurrences(of: ",", with: "")
                    .replacingOccurrences(of: "%", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsed = Double(cleaned) {
                    return parsed
                }
            }
        }
        return fallback
    }

    func flexInt(_ keys: [String], default fallback: Int = 0) -> Int {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)
            if let intVal = try? decodeIfPresent(Int.self, forKey: key) {
                return intVal
            }
            if let dblVal = try? decodeIfPresent(Double.self, forKey: key) {
                return Int(dblVal.rounded())
            }
            if let str = try? decodeIfPresent(String.self, forKey: key),
               let valid = PartnerURLNormalizer.cleanNonNullString(str) {
                let cleaned = valid
                    .replacingOccurrences(of: ",", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsedInt = Int(cleaned) {
                    return parsedInt
                }
                if let parsedDouble = Double(cleaned) {
                    return Int(parsedDouble.rounded())
                }
            }
        }
        return fallback
    }

    func flexOptionalInt(_ keys: [String]) -> Int? {
        let val = flexInt(keys, default: -999_999)
        return val > 0 ? val : nil
    }

    func flexBool(_ keys: [String], default fallback: Bool = false) -> Bool {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)
            if let boolVal = try? decodeIfPresent(Bool.self, forKey: key) {
                return boolVal
            }
            if let intVal = try? decodeIfPresent(Int.self, forKey: key) {
                return intVal != 0
            }
            if let str = try? decodeIfPresent(String.self, forKey: key),
               let valid = PartnerURLNormalizer.cleanNonNullString(str) {
                switch valid.lowercased() {
                case "1", "true", "yes", "on", "active", "enabled", "verified":
                    return true
                case "0", "false", "no", "off", "inactive", "disabled":
                    return false
                default:
                    continue
                }
            }
        }
        return fallback
    }

    func flexArray<T: Decodable>(_ keys: [String], of type: T.Type) -> [T] {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)
            if let items = try? decodeIfPresent([T].self, forKey: key) {
                return items
            }
        }
        return []
    }

    func flexStringListJoined(_ keys: [String], separator: String = " ") -> String? {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)
            if let str = try? decodeIfPresent(String.self, forKey: key),
               let valid = PartnerURLNormalizer.cleanNonNullString(str) {
                return valid
            }
            if let arr = try? decodeIfPresent([String].self, forKey: key) {
                let cleaned = arr.compactMap { PartnerURLNormalizer.cleanNonNullString($0) }
                if !cleaned.isEmpty {
                    return cleaned.joined(separator: separator)
                }
            }
        }
        return nil
    }

    func flexStringArray(_ keys: [String], default fallback: [String] = []) -> [String] {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)
            if let arr = try? decodeIfPresent([String].self, forKey: key) {
                let cleaned = arr.compactMap { PartnerURLNormalizer.cleanNonNullString($0) }
                if !cleaned.isEmpty {
                    return cleaned
                }
            }
            if let str = try? decodeIfPresent(String.self, forKey: key),
               let valid = PartnerURLNormalizer.cleanNonNullString(str) {
                let parts = valid
                    .components(separatedBy: CharacterSet(charactersIn: ",;|"))
                    .compactMap { PartnerURLNormalizer.cleanNonNullString($0) }
                if !parts.isEmpty {
                    return parts
                }
            }
        }
        return fallback
    }
}

// MARK: - Canonical 6 Partner Categories, Marketplace Sort & Reel Languages

enum PartnerCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case all = "all"
    case beautySpa = "beauty_spa"
    case experts = "experts"
    case shopB2B = "shop_b2b"
    case matrimony = "matrimony"
    case externalBrands = "external_brands"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All"
        case .beautySpa: return "Beauty & Spa"
        case .experts: return "Experts"
        case .shopB2B: return "Shop & B2B"
        case .matrimony: return "Matrimony"
        case .externalBrands: return "Web Brands"
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .beautySpa: return "sparkles"
        case .experts: return "person.crop.circle.badge.checkmark"
        case .shopB2B: return "bag.fill"
        case .matrimony: return "heart.circle.fill"
        case .externalBrands: return "globe"
        }
    }

    static func from(_ rawOrLabel: String) -> PartnerCategory {
        let lower = rawOrLabel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "all", "all offers":
            return .all
        case "beauty_spa", "beauty & spa", "salon & spa", "beauty & home spa":
            return .beautySpa
        case "experts", "salon_experts", "lipslay experts", "verified specialist", "lipslay specialist":
            return .experts
        case "shop_b2b", "shop & b2b", "e-commerce", "shop & b2b supply":
            return .shopB2B
        case "matrimony", "hamsafar", "hamsafar matrimony", "hamsafar global":
            return .matrimony
        case "external_brands", "web_brands", "web brands", "external websites", "brands":
            return .externalBrands
        default:
            return .all
        }
    }

    func matches(offer: MarketplaceOffer) -> Bool {
        switch self {
        case .all:
            return true
        case .beautySpa:
            return offer.categoryKey.lowercased() == "beauty_spa"
                || offer.category.localizedCaseInsensitiveContains("beauty")
                || offer.category.localizedCaseInsensitiveContains("spa")
                || offer.category.localizedCaseInsensitiveContains("salon")
        case .experts:
            return offer.offerRef.lowercased().hasPrefix("expert:")
                || offer.offerRef.lowercased().hasPrefix("staff:")
                || offer.offerKind.lowercased() == "expert_boost"
                || offer.categoryKey.lowercased() == "experts"
                || offer.category.localizedCaseInsensitiveContains("specialist")
                || offer.category.localizedCaseInsensitiveContains("expert")
        case .shopB2B:
            return offer.categoryKey.lowercased() == "shop_b2b"
                || offer.category.localizedCaseInsensitiveContains("shop")
                || offer.category.localizedCaseInsensitiveContains("b2b")
        case .matrimony:
            return offer.categoryKey.lowercased() == "matrimony"
                || offer.projectSlug.localizedCaseInsensitiveContains("hamsafar")
                || offer.category.localizedCaseInsensitiveContains("matrimony")
                || offer.title.localizedCaseInsensitiveContains("hamsafar")
        case .externalBrands:
            return offer.isExternalWebsite
                || offer.offerKind.lowercased() == "external_website"
                || offer.categoryKey.lowercased() == "external_brands"
                || offer.category.localizedCaseInsensitiveContains("external")
                || offer.category.localizedCaseInsensitiveContains("web brand")
        }
    }
}

enum MarketplaceSortOption: String, CaseIterable, Identifiable, Sendable {
    case recommended = "Recommended"
    case highestPct = "Highest %"
    case bestPayout = "Best Payout"
    case expertsFirst = "Experts"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .recommended: return "sparkles"
        case .highestPct: return "percent"
        case .bestPayout: return "banknote"
        case .expertsFirst: return "person.crop.circle.badge.checkmark"
        }
    }
}

enum ReelCaptionLanguage: String, CaseIterable, Identifiable, Sendable {
    case en = "EN"
    case ur = "UR"
    case ar = "AR"
    case tl = "TL"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .en: return "English"
        case .ur: return "اردو (UR)"
        case .ar: return "العربية (AR)"
        case .tl: return "Tagalog (TL)"
        }
    }
}

enum AnalyticsPeriod: String, CaseIterable, Identifiable, Sendable {
    case sevenDays = "7d"
    case thirtyDays = "30d"
    case allTime = "all"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sevenDays: return "7D"
        case .thirtyDays: return "30D"
        case .allTime: return "All"
        }
    }
}

// MARK: - Authentication & Partner Profile

struct PartnerUserProfile: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: Int
    var name: String
    var email: String
    var phone: String
    var role: String
    var partnerCode: String
    var kycStatus: String
    var avatarUrl: String?

    init(
        id: Int = 0,
        name: String = "Lipslay Partner",
        email: String = "",
        phone: String = "",
        role: String = "Creator",
        partnerCode: String = "",
        kycStatus: String = "standard",
        avatarUrl: String? = nil
    ) {
        self.id = id
        self.name = name
        self.email = email
        self.phone = phone
        self.role = role
        self.partnerCode = partnerCode
        self.kycStatus = kycStatus
        self.avatarUrl = PartnerURLNormalizer.normalizeAssetURL(avatarUrl)
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.id = c.flexInt(["id", "user_id", "partner_id"])
        self.name = c.flexString(["name", "full_name", "username"], default: "Lipslay Partner")
        self.email = c.flexString(["email"])
        self.phone = c.flexString(["phone", "number", "whatsapp", "mobile"])
        self.role = c.flexString(["role", "account_type", "user_type"], default: "Creator")
        self.partnerCode = c.flexString(["partnerCode", "partner_code", "affiliate_code", "referral_code", "code"])
        self.kycStatus = c.flexString(["kycStatus", "kyc_status", "verification_status"], default: "standard")
        let rawAvatar = c.flexOptionalString(["avatarUrl", "avatar_url", "universal_avatar_url", "avatar", "image"])
        self.avatarUrl = PartnerURLNormalizer.normalizeAssetURL(rawAvatar)
    }
}

struct AuthSession: Codable, Sendable, Equatable {
    var token: String
    var user: PartnerUserProfile

    init(token: String, user: PartnerUserProfile) {
        self.token = token
        self.user = user
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let data = root.unwrappedDataContainer()

        let topToken = root.flexString(["token", "access_token", "plainTextToken"])
        self.token = topToken.isEmpty
            ? data.flexString(["token", "access_token", "plainTextToken"])
            : topToken

        if let userObj = try? root.decodeIfPresent(PartnerUserProfile.self, forKey: AnyCodingKey("user")) {
            self.user = userObj
        } else if let dataUser = try? data.decodeIfPresent(PartnerUserProfile.self, forKey: AnyCodingKey("user")) {
            self.user = dataUser
        } else {
            self.user = try PartnerUserProfile(from: decoder)
        }
    }
}

// MARK: - 1. Marketplace Offers & Direct Peer Chat Metadata

typealias PartnerOffer = MarketplaceOffer

struct MarketplaceCategoryOption: Codable, Sendable, Equatable, Hashable {
    var key: String
    var label: String

    init(key: String, label: String) {
        self.key = key
        self.label = label
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let str = try? single.decode(String.self) {
            let cat = PartnerCategory.from(str)
            self.key = cat.rawValue
            self.label = cat.label
            return
        }
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let rawKey = c.flexString(["key", "slug", "id"], default: "all")
        let rawLabel = c.flexString(["label", "name", "title"], default: "All")
        let resolved = PartnerCategory.from(rawKey != "all" ? rawKey : rawLabel)
        self.key = rawKey
        self.label = (rawLabel == "All Offers") ? "All" : (rawLabel.isEmpty ? resolved.label : rawLabel)
    }
}

struct MarketplaceOffer: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// Deduplicated `ForEach` identifier resolved strictly `offer_ref -> offer_id -> id -> slug -> deterministic fallback`.
    var id: String
    var offerRef: String
    var numericId: Int?
    var offerKind: String
    var title: String
    var subtitle: String
    var category: String
    var categoryKey: String
    var projectSlug: String
    var projectName: String
    var domain: String
    var logoUrl: String?
    var isExternalWebsite: Bool
    var commissionType: String
    var grossCommissionRate: Double
    var commissionPct: Double
    var fixedPayoutAed: Double
    var avgOrderAed: Double
    var estEarningAed: Double
    var payoutBadgeText: String?
    var escrowHours: Int
    var escrowVerified: Bool
    var cookieDays: Int
    var destinationUrl: String
    var shareUrl: String
    var trackingUrl: String
    var defaultPromoCode: String?
    var reelHook: String
    var reelCaptionTemplate: String
    var reelCaptionUr: String
    var reelCaptionAr: String
    var hashtags: String
    var city: String
    var verifiedBadge: String
    var rating: Double
    var reviewsCount: Int

    // Direct Universal Messenger Peer Metadata (`LOCK-125` canonical 1:1 thread bridge)
    var chatPeerUserId: Int?
    var chatPeerName: String
    var chatPeerAvatar: String?

    var isExpertSpecialist: Bool {
        offerRef.lowercased().hasPrefix("expert:")
            || offerRef.lowercased().hasPrefix("staff:")
            || offerKind.lowercased() == "expert_boost"
    }

    var commissionDisplayLabel: String {
        if let badge = PartnerURLNormalizer.cleanNonNullString(payoutBadgeText) {
            return badge.replacingOccurrences(of: "CPA", with: "Commission")
        }
        if commissionPct > 0 && fixedPayoutAed > 0 {
            return "\(AEDFormatter.pct(commissionPct)) + \(AEDFormatter.aed(fixedPayoutAed, decimals: false))"
        } else if commissionPct > 0 {
            return "\(AEDFormatter.pct(commissionPct)) Commission"
        } else if fixedPayoutAed > 0 {
            return "\(AEDFormatter.aed(fixedPayoutAed)) Commission"
        }
        return "8.0% Commission"
    }

    /// Guaranteed non-empty and never `"null"`.
    var effectiveShareUrl: String {
        PartnerURLNormalizer.normalizeShareURL(
            PartnerURLNormalizer.cleanNonNullString(shareUrl) ?? PartnerURLNormalizer.cleanNonNullString(trackingUrl),
            offerRef: offerRef
        )
    }

    func effectiveShareUrl(partnerCode: String?) -> String {
        if let code = PartnerURLNormalizer.cleanNonNullString(partnerCode) {
            let current = effectiveShareUrl
            if current.contains("/partner-hub/r/PARTNER") {
                return PartnerURLNormalizer.normalizeShareURL(nil, offerRef: offerRef, partnerCode: code)
            }
            return current
        }
        return effectiveShareUrl
    }

    /// Live creator payout calculator for any simulated order amount (`AED 100 – AED 2,000`).
    func estimatedCreatorPayout(forOrderAmount orderAmountAed: Double) -> Double {
        if commissionType.lowercased().contains("fixed") || (commissionPct <= 0 && fixedPayoutAed > 0) {
            return max(0.0, fixedPayoutAed)
        }
        let effectiveNetPct = commissionPct > 0 ? commissionPct : max(0.0, grossCommissionRate * 0.80)
        return max(0.0, (orderAmountAed * (effectiveNetPct / 100.0) * 100.0).rounded() / 100.0)
    }

    func formattedReelKitText(
        language: ReelCaptionLanguage = .en,
        overrideUrl: String? = nil,
        partnerCode: String? = nil
    ) -> String {
        let link = PartnerURLNormalizer.cleanNonNullString(overrideUrl) ?? effectiveShareUrl(partnerCode: partnerCode)
        let activeCode = PartnerURLNormalizer.cleanNonNullString(defaultPromoCode) ?? PartnerURLNormalizer.cleanNonNullString(partnerCode)
        let cleanTags = hashtags.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "#LipslayUAE #DubaiBeauty #SalonAtHome #LipslayPartnerHub"
            : hashtags.trimmingCharacters(in: .whitespacesAndNewlines)

        switch language {
        case .en:
            let promoLine = activeCode != nil ? "\nUse code: \(activeCode!.uppercased()) ✨" : ""
            let base = reelCaptionTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            let hookLine = reelHook.trimmingCharacters(in: .whitespacesAndNewlines)
            if !base.isEmpty {
                return "\(base)\(promoLine)\nBook / Shop Direct: \(link)\n\(cleanTags)"
            }
            let intro = !hookLine.isEmpty
                ? hookLine
                : "Booked \(title) in 60 seconds! Verified \(projectName) experience (\(city))."
            return "\(intro)\(promoLine)\nTap my official link: \(link)\n\(cleanTags)"

        case .ur:
            let promoLine = activeCode != nil ? "\nمیرا پرومو کوڈ استعمال کریں: \(activeCode!.uppercased()) ✨" : ""
            let customUr = reelCaptionUr.trimmingCharacters(in: .whitespacesAndNewlines)
            let intro = !customUr.isEmpty
                ? customUr
                : "\(title) کی تصدیق شدہ سروس اب گھر بیٹھے صرف 60 سیکنڈ میں بک کریں! (\(city))"
            return "\(intro)\(promoLine)\nابھی اس آفیشل لنک سے بک کریں: \(link)\n\(cleanTags)"

        case .ar:
            let promoLine = activeCode != nil ? "\nاستخدمي كود الخصم الخاص بي: \(activeCode!.uppercased()) ✨" : ""
            let customAr = reelCaptionAr.trimmingCharacters(in: .whitespacesAndNewlines)
            let intro = !customAr.isEmpty
                ? customAr
                : "احجزي الآن مع \(title) في 60 ثانية فقط عبر منصة لبسلاي الموثوقة (\(city))!"
            return "\(intro)\(promoLine)\nاحجزي أو تسوقي مباشرة عبر الرابط: \(link)\n\(cleanTags)"

        case .tl:
            let promoLine = activeCode != nil ? "\nGamitin ang promo code ko: \(activeCode!.uppercased()) ✨" : ""
            let intro = "Mag-book ng verified \(title) sa loob ng 60 seconds sa \(projectName) (\(city))!"
            return "\(intro)\(promoLine)\nI-tap ang official link ko: \(link)\n\(cleanTags)"
        }
    }

    /// Deduplicates offers strictly by `id` & `offerRef` while preserving server rank order so SwiftUI `ForEach` never crashes.
    static func deduplicate(_ items: [MarketplaceOffer]) -> [MarketplaceOffer] {
        var seenIds = Set<String>()
        var seenRefs = Set<String>()
        var result: [MarketplaceOffer] = []
        result.reserveCapacity(items.count)

        for item in items {
            let normId = item.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normRef = item.offerRef.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normId.isEmpty || seenIds.contains(normId) {
                continue
            }
            if !normRef.isEmpty && seenRefs.contains(normRef) {
                continue
            }
            seenIds.insert(normId)
            if !normRef.isEmpty {
                seenRefs.insert(normRef)
            }
            result.append(item)
        }
        return result
    }

    init(
        id: String,
        offerRef: String? = nil,
        numericId: Int? = nil,
        offerKind: String = "lipslay_internal",
        title: String,
        subtitle: String,
        category: String,
        categoryKey: String = "",
        projectSlug: String = "lipslay-ae",
        projectName: String = "Lipslay UAE",
        domain: String = "www.lipslay.com",
        logoUrl: String? = nil,
        isExternalWebsite: Bool = false,
        commissionType: String = "percentage",
        grossCommissionRate: Double? = nil,
        commissionPct: Double = 10.0,
        fixedPayoutAed: Double = 0.0,
        avgOrderAed: Double = 300.0,
        estEarningAed: Double? = nil,
        payoutBadgeText: String? = nil,
        escrowHours: Int = 48,
        escrowVerified: Bool = true,
        cookieDays: Int = 180,
        destinationUrl: String = "https://lipslay.ae",
        shareUrl: String? = nil,
        trackingUrl: String = "",
        defaultPromoCode: String? = nil,
        reelHook: String = "",
        reelCaptionTemplate: String = "",
        reelCaptionUr: String = "",
        reelCaptionAr: String = "",
        hashtags: String = "#LipslayUAE #DubaiBeauty #SalonAtHome #LipslayPartnerHub",
        city: String = "All UAE",
        verifiedBadge: String = "Pending (48h)",
        rating: Double = 0.0,
        reviewsCount: Int = 0,
        chatPeerUserId: Int? = nil,
        chatPeerName: String? = nil,
        chatPeerAvatar: String? = nil
    ) {
        let resolvedRef = PartnerURLNormalizer.cleanNonNullString(offerRef) ?? id
        self.id = id
        self.offerRef = resolvedRef
        self.numericId = numericId
        self.offerKind = offerKind
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.categoryKey = categoryKey.isEmpty ? PartnerCategory.from(category).rawValue : categoryKey
        self.projectSlug = projectSlug
        self.projectName = projectName
        self.domain = domain
        let normalizedLogo = PartnerURLNormalizer.normalizeAssetURL(logoUrl ?? chatPeerAvatar)
        self.logoUrl = normalizedLogo
        self.isExternalWebsite = isExternalWebsite
        self.commissionType = commissionType
        self.commissionPct = commissionPct
        self.grossCommissionRate = grossCommissionRate ?? (commissionPct > 0 ? (commissionPct / 0.80) : 0.0)
        self.fixedPayoutAed = fixedPayoutAed
        self.avgOrderAed = avgOrderAed
        if let estEarningAed {
            self.estEarningAed = estEarningAed
        } else if fixedPayoutAed > 0 && commissionPct <= 0 {
            self.estEarningAed = fixedPayoutAed
        } else {
            self.estEarningAed = ((avgOrderAed * (commissionPct / 100.0)) * 100.0).rounded() / 100.0
        }
        self.payoutBadgeText = payoutBadgeText
        self.escrowHours = escrowHours
        self.escrowVerified = escrowVerified
        self.cookieDays = cookieDays
        self.destinationUrl = destinationUrl
        let normalizedShare = PartnerURLNormalizer.normalizeShareURL(shareUrl ?? trackingUrl, offerRef: resolvedRef)
        self.shareUrl = normalizedShare
        self.trackingUrl = normalizedShare
        self.defaultPromoCode = defaultPromoCode
        self.reelHook = reelHook
        self.reelCaptionTemplate = reelCaptionTemplate
        self.reelCaptionUr = reelCaptionUr
        self.reelCaptionAr = reelCaptionAr
        self.hashtags = hashtags
        self.city = city
        self.verifiedBadge = verifiedBadge
        self.rating = max(0.0, rating)
        self.reviewsCount = max(0, reviewsCount)
        self.chatPeerUserId = chatPeerUserId
        self.chatPeerName = PartnerURLNormalizer.cleanNonNullString(chatPeerName) ?? title
        self.chatPeerAvatar = PartnerURLNormalizer.normalizeAssetURL(chatPeerAvatar) ?? normalizedLogo
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)

        let resolvedTitle = c.flexString(["title", "name", "offer_name", "headline"], default: "Lipslay Partner Offer")
        let slugCandidate = c.flexString(["project_slug", "projectSlug", "slug", "project", "brand_slug"])
        let deterministicFallback = PartnerURLNormalizer.deterministicOfferFallbackId(
            title: resolvedTitle,
            slug: slugCandidate
        )

        // Strict resolution priority: offer_ref -> offer_id -> id -> slug -> deterministic fallback
        let resolvedOfferRef = c.flexString(
            ["offer_ref", "offerRef", "offer_id", "id", "slug"],
            default: deterministicFallback
        )
        self.id = resolvedOfferRef
        self.offerRef = resolvedOfferRef
        self.numericId = c.flexOptionalInt(["numericId", "project_id", "id", "offer_id"])

        let kindRaw = c.flexString(["offer_kind", "offerKind", "offer_type", "project_type", "source_type", "type"], default: "lipslay_internal")
        self.offerKind = kindRaw

        self.title = resolvedTitle
        self.subtitle = c.flexString(
            ["subtitle", "description", "summary", "tagline"],
            default: "Earn verified commission on every completed customer booking or order."
        )

        let catKeyRaw = c.flexString(["categoryKey", "category", "vertical", "offer_category"], default: "beauty_spa")
        self.categoryKey = catKeyRaw
        self.category = c.flexString(["category_label", "category", "vertical"], default: PartnerCategory.from(catKeyRaw).label)

        self.projectSlug = slugCandidate.isEmpty ? resolvedOfferRef : slugCandidate
        self.domain = c.flexString(["domain"], default: "www.lipslay.com")
        self.projectName = c.flexString(["projectName", "project_name", "brand_name", "merchant_name", "domain"], default: "Lipslay UAE")

        self.isExternalWebsite = c.flexBool(
            ["isExternalWebsite", "is_external", "is_external_website"],
            default: kindRaw.lowercased().contains("external")
        )

        let commType = c.flexString(["commissionType", "commission_type"], default: "percentage")
        self.commissionType = commType

        let grossRate = c.flexDouble(["grossCommissionRate", "gross_commission_rate", "commission_rate"], default: 0.0)
        let netRate = c.flexDouble(
            ["commissionPct", "promoter_net_rate", "commission_pct", "promoter_commission_pct", "rate_pct"],
            default: grossRate > 0 ? ((grossRate * 0.80 * 100.0).rounded() / 100.0) : 8.0
        )

        if commType.lowercased().contains("fixed") {
            self.commissionPct = 0.0
            let fixedVal = c.flexDouble(["fixedPayoutAed", "fixed_payout_aed", "cpa_aed", "promoter_net_rate"], default: netRate)
            self.fixedPayoutAed = fixedVal
            self.grossCommissionRate = grossRate > 0 ? grossRate : fixedVal
        } else {
            self.commissionPct = netRate
            self.fixedPayoutAed = c.flexDouble(["fixedPayoutAed", "fixed_payout_aed", "cpa_aed", "flat_commission_aed"], default: 0.0)
            self.grossCommissionRate = grossRate > 0 ? grossRate : ((netRate / 0.80 * 100.0).rounded() / 100.0)
        }

        let avgOrd = c.flexDouble(["avgOrderAed", "avg_order_aed", "avg_booking_value_aed"], default: commType.lowercased().contains("fixed") ? 0.0 : 300.0)
        self.avgOrderAed = avgOrd

        let defaultEst = (self.fixedPayoutAed > 0 && self.commissionPct <= 0)
            ? self.fixedPayoutAed
            : (((avgOrd > 0 ? avgOrd : 300.0) * (self.commissionPct / 100.0) * 100.0).rounded() / 100.0)
        self.estEarningAed = c.flexDouble(["estEarningAed", "est_earning_aed", "estimated_earning_aed"], default: defaultEst)

        self.payoutBadgeText = c.flexOptionalString(["payoutBadgeText", "payout_badge", "commission_label"])
        self.escrowHours = c.flexInt(["escrowHours", "escrow_hours", "hold_hours"], default: 48)
        self.escrowVerified = c.flexBool(["escrowVerified", "escrow_verified", "verified"], default: true)
        self.cookieDays = c.flexInt(["cookieDays", "cookie_window_days", "cookie_days", "attribution_days", "window_days"], default: 180)
        self.destinationUrl = c.flexString(["destinationUrl", "target_url", "destination_url", "landing_url", "url"], default: "https://lipslay.ae")

        let rawShare = c.flexOptionalString(["shareUrl", "share_url", "trackingUrl", "tracking_url", "short_url", "affiliate_url"])
        let guaranteedShare = PartnerURLNormalizer.normalizeShareURL(rawShare, offerRef: resolvedOfferRef)
        self.shareUrl = guaranteedShare
        self.trackingUrl = guaranteedShare

        self.defaultPromoCode = c.flexOptionalString(["defaultPromoCode", "promo_code", "custom_promo_code", "vanity_code"])

        let reelKit = c.nestedObject("reel_kit")
        self.reelHook = c.flexString(["reelHook", "reel_hook", "hook_en"], default: reelKit?.flexString(["hook_en"]) ?? "")
        self.reelCaptionTemplate = c.flexString(["reelCaptionTemplate", "reel_caption", "reel_caption_en", "caption_template", "social_caption"])
        self.reelCaptionUr = c.flexString(["reelCaptionUr", "reel_caption_ur", "hook_ur"], default: reelKit?.flexString(["hook_ur", "caption_ur"]) ?? "")
        self.reelCaptionAr = c.flexString(["reelCaptionAr", "reel_caption_ar", "hook_ar"], default: reelKit?.flexString(["hook_ar", "caption_ar"]) ?? "")
        self.hashtags = c.flexStringListJoined(["hashtags"])
            ?? reelKit?.flexStringListJoined(["hashtags"])
            ?? "#LipslayUAE #DubaiBeauty #SalonAtHome #LipslayPartnerHub"

        self.city = c.flexString(["city", "region", "geo"], default: "All UAE")
        self.verifiedBadge = c.flexString(["verifiedBadge", "badge", "escrow_badge"], default: "Pending (48h)")
            .replacingOccurrences(of: "48h Escrow", with: "Pending (48h)")
        self.rating = max(0.0, c.flexDouble(["rating", "avg_rating", "average_rating", "stars", "review_rating"], default: 0.0))
        self.reviewsCount = max(0, c.flexInt(["reviews_count", "reviewsCount", "rating_count"], default: 0))

        let rawLogo = c.flexOptionalString(["logoUrl", "logo_url", "image_url", "avatar_url"])
        let normalizedLogo = PartnerURLNormalizer.normalizeAssetURL(rawLogo)
        self.logoUrl = normalizedLogo

        // Peer chat fields (`chat_peer_*` + nested `chat_peer`)
        let peerContainer = c.nestedObject("chat_peer") ?? c.nestedObject("peer")
        self.chatPeerUserId = c.flexOptionalInt(["chatPeerUserId", "chat_peer_user_id", "peer_user_id", "owner_user_id", "staff_user_id", "user_id"])
            ?? peerContainer?.flexOptionalInt(["id", "user_id"])

        let peerNameCandidate = c.flexString(["chatPeerName", "chat_peer_name", "peer_name", "owner_name", "staff_name"])
        if !peerNameCandidate.isEmpty {
            self.chatPeerName = peerNameCandidate
        } else if let nestedPeerName = peerContainer?.flexOptionalString(["name", "title"]) {
            self.chatPeerName = nestedPeerName
        } else {
            self.chatPeerName = resolvedTitle
        }

        let rawPeerAvatar = c.flexOptionalString(["chatPeerAvatar", "chat_peer_avatar", "peer_avatar", "logo_url", "avatar_url", "avatar"])
            ?? peerContainer?.flexOptionalString(["avatar", "avatar_url", "image"])
        self.chatPeerAvatar = PartnerURLNormalizer.normalizeAssetURL(rawPeerAvatar) ?? normalizedLogo
    }
}

struct MarketplaceSummary: Codable, Sendable, Equatable {
    var escrowHoldHours: Int
    var promoterSplitPct: Double
    var platformAndLoyaltySplitPct: Double
    var availableBalanceAed: Double
    var escrowBalanceAed: Double

    init(
        escrowHoldHours: Int = 48,
        promoterSplitPct: Double = 80.0,
        platformAndLoyaltySplitPct: Double = 20.0,
        availableBalanceAed: Double = 0.0,
        escrowBalanceAed: Double = 0.0
    ) {
        self.escrowHoldHours = escrowHoldHours
        self.promoterSplitPct = promoterSplitPct
        self.platformAndLoyaltySplitPct = platformAndLoyaltySplitPct
        self.availableBalanceAed = availableBalanceAed
        self.escrowBalanceAed = escrowBalanceAed
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let walletObj = c.nestedObject("wallet") ?? root.nestedObject("wallet")
        self.escrowHoldHours = c.flexInt(["escrowHoldHours", "escrow_hold_hours", "escrow_hours"], default: 48)
        self.promoterSplitPct = c.flexDouble(["promoterSplitPct", "promoter_split_pct", "promoter_share_pct"], default: 80.0)
        self.platformAndLoyaltySplitPct = c.flexDouble(["platformAndLoyaltySplitPct", "platform_split_pct", "loyalty_pool_split_pct"], default: 20.0)
        self.availableBalanceAed = walletObj?.flexDouble(["withdrawable_cash_aed", "available_cash_aed", "available_balance_aed", "available_aed"], default: 0.0)
            ?? c.flexDouble(["availableBalanceAed", "withdrawable_cash_aed", "available_cash_aed", "available_balance_aed", "available_aed", "cash_balance_aed"], default: 0.0)
        self.escrowBalanceAed = walletObj?.flexDouble(["escrow_pending_48h_aed", "pending_escrow_aed", "escrow_balance_aed", "escrow_aed"], default: 0.0)
            ?? c.flexDouble(["escrowBalanceAed", "escrow_pending_48h_aed", "pending_escrow_aed", "escrow_balance_aed", "escrow_aed"], default: 0.0)
    }
}

struct MarketplaceResponse: Codable, Sendable, Equatable {
    var summary: MarketplaceSummary
    var categories: [String]
    var offers: [MarketplaceOffer]

    static let defaultCategories: [String] = PartnerCategory.allCases.map(\.label)

    init(
        summary: MarketplaceSummary = MarketplaceSummary(),
        categories: [String] = MarketplaceResponse.defaultCategories,
        offers: [MarketplaceOffer] = []
    ) {
        self.summary = summary
        self.categories = categories
        self.offers = MarketplaceOffer.deduplicate(offers)
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        if let summaryObj = try? c.decodeIfPresent(MarketplaceSummary.self, forKey: AnyCodingKey("summary")) {
            self.summary = summaryObj
        } else {
            self.summary = (try? MarketplaceSummary(from: decoder)) ?? MarketplaceSummary()
        }

        let categoryObjects = c.flexArray(["categories", "verticals"], of: MarketplaceCategoryOption.self)
        if !categoryObjects.isEmpty {
            var labels: [String] = []
            for item in categoryObjects {
                let normalized = PartnerCategory.from(item.key != "all" ? item.key : item.label).label
                if !labels.contains(normalized) {
                    labels.append(normalized)
                }
            }
            for canonical in Self.defaultCategories where !labels.contains(canonical) {
                labels.append(canonical)
            }
            self.categories = labels
        } else {
            self.categories = Self.defaultCategories
        }

        let dataOffers = c.flexArray(["offers", "items", "campaigns", "catalog"], of: MarketplaceOffer.self)
        let rawOffers = !dataOffers.isEmpty
            ? dataOffers
            : root.flexArray(["offers", "items", "campaigns"], of: MarketplaceOffer.self)
        self.offers = MarketplaceOffer.deduplicate(rawOffers)
    }
}

// MARK: - 2. Link Studio (`generate-link`)

struct GenerateLinkRequest: Codable, Sendable, Equatable {
    var offerRef: String
    var offerId: String
    var projectSlug: String
    var subId: String
    var vanityCode: String?
    var customPromoCode: String?

    init(
        offerRef: String?,
        offerId: String? = nil,
        projectSlug: String,
        subId: String,
        customPromoCode: String?
    ) {
        let cleanSlug = projectSlug.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "lipslay-beauty-spa" : projectSlug
        let resolvedRef = PartnerURLNormalizer.cleanNonNullString(offerRef)
            ?? PartnerURLNormalizer.cleanNonNullString(offerId)
            ?? (cleanSlug.hasPrefix("proj:") || cleanSlug.hasPrefix("expert:") || cleanSlug.hasPrefix("staff:") ? cleanSlug : "proj:\(cleanSlug)")
        self.offerRef = resolvedRef
        self.offerId = PartnerURLNormalizer.cleanNonNullString(offerId) ?? resolvedRef
        self.projectSlug = cleanSlug
        self.subId = subId
        let cleanPromo = PartnerURLNormalizer.cleanNonNullString(customPromoCode)
        self.vanityCode = cleanPromo
        self.customPromoCode = cleanPromo
    }

    enum CodingKeys: String, CodingKey {
        case offerRef = "offer_ref"
        case offerId = "offer_id"
        case projectSlug = "project_slug"
        case subId = "sub_id"
        case vanityCode = "vanity_code"
        case customPromoCode = "custom_promo_code"
    }
}

struct GeneratedPartnerLink: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var offerRef: String
    var offerTitle: String
    var code: String
    var shortUrl: String
    var goShortUrl: String
    var whatsappShareText: String
    var destinationUrl: String
    var projectSlug: String
    var subId: String
    var promoCode: String?
    var clicks: Int
    var conversions: Int
    var createdAt: String

    init(
        id: String = UUID().uuidString,
        offerRef: String = "proj:lipslay-beauty-spa",
        offerTitle: String = "Lipslay Partner Offer",
        code: String,
        shortUrl: String,
        goShortUrl: String? = nil,
        whatsappShareText: String? = nil,
        destinationUrl: String = "https://lipslay.ae",
        projectSlug: String = "lipslay-beauty-spa",
        subId: String = "",
        promoCode: String? = nil,
        clicks: Int = 0,
        conversions: Int = 0,
        createdAt: String = "Just now"
    ) {
        self.id = id
        self.offerRef = offerRef
        self.offerTitle = offerTitle
        self.code = code
        self.shortUrl = shortUrl
        self.goShortUrl = goShortUrl ?? shortUrl
        self.whatsappShareText = whatsappShareText ?? "Check out \(offerTitle): \(shortUrl)"
        self.destinationUrl = destinationUrl
        self.projectSlug = projectSlug
        self.subId = subId
        self.promoCode = promoCode
        self.clicks = clicks
        self.conversions = conversions
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let reelKit = c.nestedObject("reel_kit")

        let codeVal = c.flexString(["code", "affiliate_code", "short_code", "ref_code", "slug"], default: "PARTNER")
        let subVal = c.flexString(["subId", "sub_id", "utm_content", "campaign_tag"], default: "direct")
        let refVal = c.flexString(["offerRef", "offer_ref", "projectSlug", "project_slug", "project"], default: "proj:lipslay-beauty-spa")
        let titleVal = c.flexString(["offerTitle", "offer_title", "title", "project_name"], default: "Lipslay Partner Offer")

        self.id = c.flexString(["id", "link_id"], default: "\(codeVal)-\(refVal)-\(subVal)")
        self.offerRef = refVal
        self.offerTitle = titleVal
        self.code = codeVal

        let defaultShort = PartnerURLNormalizer.normalizeShareURL(nil, offerRef: refVal, partnerCode: codeVal)
        let rawShort = c.flexString(["shortUrl", "short_url", "go_short_url", "tracking_url", "share_url", "local_redirect_url", "url"], default: defaultShort)
        let resolvedShort = PartnerHubApiClient.sanitizePublicUrl(rawShort)
        self.shortUrl = resolvedShort.isEmpty ? defaultShort : resolvedShort
        let rawGoShort = c.flexString(["goShortUrl", "go_short_url", "short_url"], default: self.shortUrl)
        let resolvedGoShort = PartnerHubApiClient.sanitizePublicUrl(rawGoShort)
        self.goShortUrl = resolvedGoShort.isEmpty ? self.shortUrl : resolvedGoShort
        let rawDest = c.flexString(["destinationUrl", "direct_landing_url", "destination_url", "target_url"], default: "https://lipslay.ae")
        let resolvedDest = PartnerHubApiClient.sanitizePublicUrl(rawDest)
        self.destinationUrl = resolvedDest.isEmpty ? "https://lipslay.ae" : resolvedDest
        self.projectSlug = c.flexString(["projectSlug", "project_slug", "offer_ref", "project"], default: refVal)
        self.subId = subVal
        let resolvedPromo = c.flexOptionalString(["promoCode", "vanity_promo_code", "custom_promo_code", "promo_code", "vanity_code"])
        self.promoCode = resolvedPromo

        let defaultWaText = "Check out \(titleVal): \(resolvedShort)" + (resolvedPromo != nil ? " (Code: \(resolvedPromo!))" : "")
        self.whatsappShareText = c.flexString(
            ["whatsappShareText", "whatsapp_share_text", "share_whatsapp_text"],
            default: reelKit?.flexString(["share_whatsapp_text", "whatsapp_share_text"], default: defaultWaText) ?? defaultWaText
        )

        self.clicks = c.flexInt(["clicks", "click_count", "total_clicks"])
        self.conversions = c.flexInt(["conversions", "orders_count", "bookings_count"])
        self.createdAt = c.flexString(["createdAt", "created_at", "created_human"], default: "Active")
    }
}

struct GeneratedLinkResponse: Codable, Sendable, Equatable {
    var link: GeneratedPartnerLink
    var savedLinks: [GeneratedPartnerLink]
    var message: String

    init(
        link: GeneratedPartnerLink,
        savedLinks: [GeneratedPartnerLink] = [],
        message: String = "Tracking link ready to share."
    ) {
        self.link = link
        self.savedLinks = savedLinks
        self.message = message
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        if let nestedLink = try? c.decodeIfPresent(GeneratedPartnerLink.self, forKey: AnyCodingKey("link")) {
            self.link = nestedLink
        } else {
            self.link = try GeneratedPartnerLink(from: decoder)
        }
        let linksFromData = c.flexArray(["saved_links", "recent_links", "links"], of: GeneratedPartnerLink.self)
        self.savedLinks = !linksFromData.isEmpty
            ? linksFromData
            : root.flexArray(["saved_links", "recent_links"], of: GeneratedPartnerLink.self)

        let msg = root.flexString(["message", "msg"])
        self.message = msg.isEmpty ? c.flexString(["message", "msg"], default: "Tracking link generated.") : msg
    }
}

// MARK: - 3. Funnel Analytics (`GET /analytics?period=7d|30d|all`)

struct SubIdPerformanceItem: Codable, Sendable, Equatable, Identifiable {
    var id: String
    var subId: String
    var projectSlug: String
    var clicks: Int
    var signups: Int
    var conversions: Int
    var escrowAed: Double
    var paidAed: Double

    init(
        id: String = UUID().uuidString,
        subId: String,
        projectSlug: String = "lipslay-ae",
        clicks: Int = 0,
        signups: Int = 0,
        conversions: Int = 0,
        escrowAed: Double = 0.0,
        paidAed: Double = 0.0
    ) {
        self.id = id
        self.subId = subId
        self.projectSlug = projectSlug
        self.clicks = clicks
        self.signups = signups
        self.conversions = conversions
        self.escrowAed = escrowAed
        self.paidAed = paidAed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let sub = c.flexString(["subId", "sub_id", "tag", "source"], default: "direct")
        self.id = c.flexString(["id"], default: "sub:\(sub)")
        self.subId = sub
        self.projectSlug = c.flexString(["projectSlug", "project_slug", "project"], default: "lipslay-ae")
        self.clicks = c.flexInt(["clicks", "total_clicks"])
        self.signups = c.flexInt(["signups", "registrations", "leads"])
        self.conversions = c.flexInt(["conversions", "orders", "paid_orders"])
        self.escrowAed = c.flexDouble(["escrowAed", "escrow_aed", "pending_aed"])
        self.paidAed = c.flexDouble(["paidAed", "paid_aed", "earned_aed", "cleared_aed"])
    }
}

struct PartnerConversionItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var externalOrderId: String
    var projectName: String
    var subId: String
    var orderAmountAed: Double
    var affiliateAmountAed: Double
    var status: String
    var escrowReleaseAt: String?
    var createdAt: String

    init(
        id: String = UUID().uuidString,
        externalOrderId: String,
        projectName: String = "Lipslay Ecosystem Booking",
        subId: String = "direct",
        orderAmountAed: Double = 0.0,
        affiliateAmountAed: Double = 0.0,
        status: String = "escrow_pending",
        escrowReleaseAt: String? = nil,
        createdAt: String = ""
    ) {
        self.id = id
        self.externalOrderId = externalOrderId
        self.projectName = projectName
        self.subId = subId
        self.orderAmountAed = orderAmountAed
        self.affiliateAmountAed = affiliateAmountAed
        self.status = status
        self.escrowReleaseAt = escrowReleaseAt
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let orderRef = c.flexString(["externalOrderId", "external_order_id", "order_id", "reference"], default: "ORD")
        self.id = c.flexString(["id", "conversion_id"], default: "conv:\(orderRef)")
        self.externalOrderId = orderRef
        self.projectName = c.flexString(["projectName", "project_name", "brand_name", "title"], default: "Lipslay Ecosystem Booking")
        self.subId = c.flexString(["subId", "sub_id"], default: "direct")
        self.orderAmountAed = c.flexDouble(["orderAmountAed", "order_amount_aed", "gross_amount_aed", "amount_aed"])
        self.affiliateAmountAed = c.flexDouble(["affiliateAmountAed", "affiliate_amount_aed", "commission_aed", "earned_aed"])
        self.status = c.flexString(["status", "state"], default: "escrow_pending")
        self.escrowReleaseAt = c.flexOptionalString(["escrowReleaseAt", "escrow_release_at", "available_at"])
        self.createdAt = c.flexString(["createdAt", "created_at", "date"])
    }
}

struct PartnerAnalyticsResponse: Codable, Sendable, Equatable {
    var period: String
    var affiliateCode: String
    var totalClicks: Int
    var uniqueClicks: Int
    var signupsCount: Int
    var conversionsCount: Int
    var escrowConversionsCount: Int
    var paidConversionsCount: Int
    var escrowAmountAed: Double
    var paidAmountAed: Double
    var conversionRatePct: Double
    var epcAed: Double
    var savedLinks: [GeneratedPartnerLink]
    var subIdBreakdown: [SubIdPerformanceItem]
    var recentConversions: [PartnerConversionItem]

    var recentLinks: [GeneratedPartnerLink] {
        get { savedLinks }
        set { savedLinks = newValue }
    }

    init(
        period: String = "30d",
        affiliateCode: String = "",
        totalClicks: Int = 0,
        uniqueClicks: Int = 0,
        signupsCount: Int = 0,
        conversionsCount: Int = 0,
        escrowConversionsCount: Int = 0,
        paidConversionsCount: Int = 0,
        escrowAmountAed: Double = 0.0,
        paidAmountAed: Double = 0.0,
        conversionRatePct: Double = 0.0,
        epcAed: Double = 0.0,
        savedLinks: [GeneratedPartnerLink] = [],
        subIdBreakdown: [SubIdPerformanceItem] = [],
        recentConversions: [PartnerConversionItem] = []
    ) {
        self.period = period
        self.affiliateCode = affiliateCode
        self.totalClicks = totalClicks
        self.uniqueClicks = uniqueClicks
        self.signupsCount = signupsCount
        self.conversionsCount = conversionsCount
        self.escrowConversionsCount = escrowConversionsCount
        self.paidConversionsCount = paidConversionsCount
        self.escrowAmountAed = escrowAmountAed
        self.paidAmountAed = paidAmountAed
        self.conversionRatePct = conversionRatePct
        self.epcAed = epcAed
        self.savedLinks = savedLinks
        self.subIdBreakdown = subIdBreakdown
        self.recentConversions = recentConversions
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let kpis = c.nestedObject("kpis") ?? c.nestedObject("funnel") ?? c

        self.period = c.flexString(["period"], default: "30d")
        self.affiliateCode = c.flexString(["affiliateCode", "affiliate_code", "partner_code"])

        let clicks = kpis.flexInt(["totalClicks", "total_clicks", "clicks"], default: c.flexInt(["total_clicks", "clicks"]))
        self.totalClicks = clicks
        self.uniqueClicks = kpis.flexInt(["uniqueClicks", "unique_clicks", "visitors"], default: clicks)

        let conv = kpis.flexInt(["conversionsCount", "conversions", "conversions_count", "orders"], default: c.flexInt(["conversions", "conversions_count"]))
        self.conversionsCount = conv
        self.signupsCount = kpis.flexInt(["signupsCount", "signups", "signups_count", "leads"], default: max(conv, c.flexInt(["signups", "signups_count"])))

        let escrowAmt = kpis.flexDouble(
            ["escrowAmountAed", "escrow_pending_aed", "escrow_amount_aed", "escrow_aed", "pending_aed"],
            default: c.flexDouble(["escrow_pending_aed", "escrow_amount_aed", "escrow_aed"])
        )
        let paidAmt = kpis.flexDouble(
            ["paidAmountAed", "cleared_earned_aed", "paid_amount_aed", "paid_aed", "cleared_aed"],
            default: c.flexDouble(["cleared_earned_aed", "paid_amount_aed", "paid_aed"])
        )
        self.escrowAmountAed = escrowAmt
        self.paidAmountAed = paidAmt

        let conversionsArr = c.flexArray(["recentConversions", "recent_conversions", "conversions_list"], of: PartnerConversionItem.self)
        self.recentConversions = conversionsArr

        let pendingCountFromList = conversionsArr.filter { $0.status.lowercased().contains("escrow") || $0.status.lowercased() == "pending" }.count
        let paidCountFromList = conversionsArr.filter { $0.status.lowercased() == "cleared" || $0.status.lowercased() == "paid" }.count

        self.escrowConversionsCount = kpis.flexInt(["escrowConversionsCount", "escrow_conversions", "escrow_count", "in_escrow_count"], default: pendingCountFromList)
        self.paidConversionsCount = kpis.flexInt(["paidConversionsCount", "paid_conversions", "paid_count", "cleared_count"], default: paidCountFromList > 0 ? paidCountFromList : conv)

        let explicitCr = kpis.flexDouble(["conversionRatePct", "conversion_rate_pct", "cr_pct"], default: c.flexDouble(["conversion_rate_pct"], default: -1.0))
        if explicitCr >= 0 {
            self.conversionRatePct = explicitCr
        } else if clicks > 0 {
            self.conversionRatePct = (Double(conv) / Double(clicks)) * 100.0
        } else {
            self.conversionRatePct = 0.0
        }

        let explicitEpc = kpis.flexDouble(["epcAed", "epc_aed"], default: c.flexDouble(["epc_aed"], default: -1.0))
        if explicitEpc >= 0 {
            self.epcAed = explicitEpc
        } else if clicks > 0 {
            self.epcAed = ((escrowAmt + paidAmt) / Double(clicks) * 100.0).rounded() / 100.0
        } else {
            self.epcAed = 0.0
        }

        self.savedLinks = c.flexArray(["savedLinks", "saved_links", "recent_links", "links"], of: GeneratedPartnerLink.self)
        self.subIdBreakdown = c.flexArray(["subIdBreakdown", "sub_id_breakdown", "sub_ids", "by_sub_id"], of: SubIdPerformanceItem.self)
    }
}

// MARK: - 4. Expert Boost (`GET & POST /expert-boost`)

struct TopPromoterItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var name: String
    var partnerCode: String
    var clicks: Int
    var bookings: Int
    var earnedAed: Double
    var avatarUrl: String?

    init(
        id: String = UUID().uuidString,
        name: String,
        partnerCode: String = "",
        clicks: Int = 0,
        bookings: Int = 0,
        earnedAed: Double = 0.0,
        avatarUrl: String? = nil
    ) {
        self.id = id
        self.name = name
        self.partnerCode = partnerCode
        self.clicks = clicks
        self.bookings = bookings
        self.earnedAed = earnedAed
        self.avatarUrl = PartnerURLNormalizer.normalizeAssetURL(avatarUrl)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let code = c.flexString(["partnerCode", "partner_code", "affiliate_code", "code"])
        let nm = c.flexString(["name", "promoter_name", "creator_name"], default: "Lipslay Creator")
        self.id = c.flexString(["id", "user_id"], default: code.isEmpty ? nm : code)
        self.name = nm
        self.partnerCode = code
        self.clicks = c.flexInt(["clicks", "link_clicks", "clicks_count"])
        self.bookings = c.flexInt(["bookings", "confirmed_bookings", "conversions"])
        self.earnedAed = c.flexDouble(["earnedAed", "earned_aed", "commission_aed", "affiliate_amount_aed"])
        self.avatarUrl = PartnerURLNormalizer.normalizeAssetURL(c.flexOptionalString(["avatarUrl", "avatar_url", "avatar"]))
    }
}

struct ExpertBoostUpdateRequest: Codable, Sendable, Equatable {
    var isEnabled: Bool
    var commissionPct: Double
    var headline: String
    var avgBookingValueAed: Double
    var autoSyncReels: Bool

    enum CodingKeys: String, CodingKey {
        case isEnabled = "is_enabled"
        case commissionPct = "commission_pct"
        case headline
        case avgBookingValueAed = "avg_booking_value_aed"
        case autoSyncReels = "auto_sync_reels"
    }
}

struct ExpertBoostState: Codable, Sendable, Equatable {
    var isEnabled: Bool
    var commissionPct: Double
    var headline: String
    var avgBookingValueAed: Double
    var autoSyncReels: Bool
    var promoterShareRatio: Double
    var platformLoyaltyRatio: Double
    var attributedClicks: Int
    var attributedBookings: Int
    var attributedRevenueAed: Double
    var escrowPendingAed: Double
    var commissionPaidAed: Double
    var activePromotersCount: Int
    var expertSlug: String
    var topPromoters: [TopPromoterItem]

    var promoterEffectivePct: Double {
        commissionPct * promoterShareRatio
    }

    var platformLoyaltyEffectivePct: Double {
        commissionPct * platformLoyaltyRatio
    }

    var specialistRetainedPct: Double {
        max(0.0, 100.0 - commissionPct)
    }

    init(
        isEnabled: Bool = false,
        commissionPct: Double = 10.0,
        headline: String = "Verified Home Salon & Spa Specialist",
        avgBookingValueAed: Double = 350.0,
        autoSyncReels: Bool = true,
        promoterShareRatio: Double = 0.80,
        platformLoyaltyRatio: Double = 0.20,
        attributedClicks: Int = 0,
        attributedBookings: Int = 0,
        attributedRevenueAed: Double = 0.0,
        escrowPendingAed: Double = 0.0,
        commissionPaidAed: Double = 0.0,
        activePromotersCount: Int = 0,
        expertSlug: String = "",
        topPromoters: [TopPromoterItem] = []
    ) {
        self.isEnabled = isEnabled
        self.commissionPct = min(25.0, max(5.0, commissionPct))
        self.headline = headline
        self.avgBookingValueAed = max(50.0, avgBookingValueAed)
        self.autoSyncReels = autoSyncReels
        self.promoterShareRatio = promoterShareRatio
        self.platformLoyaltyRatio = platformLoyaltyRatio
        self.attributedClicks = attributedClicks
        self.attributedBookings = attributedBookings
        self.attributedRevenueAed = attributedRevenueAed
        self.escrowPendingAed = escrowPendingAed
        self.commissionPaidAed = commissionPaidAed
        self.activePromotersCount = activePromotersCount
        self.expertSlug = expertSlug
        self.topPromoters = topPromoters
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let offerNode = c.nestedObject("offer") ?? c
        let kpiNode = c.nestedObject("kpis") ?? offerNode
        let splitNode = c.nestedObject("split_rules")

        self.isEnabled = offerNode.flexBool(
            ["isEnabled", "is_enabled", "enabled", "boost_enabled"],
            default: c.flexBool(["is_enabled", "enabled"], default: false)
        )

        let rawPct = offerNode.flexDouble(
            ["commissionPct", "commission_pct", "boost_commission_pct", "rate_pct"],
            default: c.flexDouble(["commission_pct"], default: 10.0)
        )
        self.commissionPct = min(25.0, max(5.0, rawPct))

        self.headline = offerNode.flexString(
            ["headline", "title"],
            default: c.flexString(["headline"], default: "Verified Home Salon & Spa Specialist")
        )

        let rawAvgBooking = offerNode.flexDouble(
            ["avgBookingValueAed", "avg_booking_value_aed", "booking_amount_aed"],
            default: c.flexDouble(["avg_booking_value_aed"], default: 350.0)
        )
        self.avgBookingValueAed = min(2_000.0, max(100.0, rawAvgBooking))

        self.autoSyncReels = offerNode.flexBool(
            ["autoSyncReels", "auto_sync_reels"],
            default: c.flexBool(["auto_sync_reels"], default: true)
        )

        let rawPromoterSplit = splitNode?.flexDouble(["promoter_share_of_commission_pct"], default: 80.0)
            ?? offerNode.flexDouble(["promoterShareRatio", "promoter_split_ratio", "promoter_share_pct"], default: 80.0)
        self.promoterShareRatio = rawPromoterSplit > 1.0 ? (rawPromoterSplit / 100.0) : rawPromoterSplit

        let rawPlatformSplit = splitNode?.flexDouble(["platform_and_loyalty_share_of_commission_pct"], default: 20.0)
            ?? offerNode.flexDouble(["platformLoyaltyRatio", "platform_loyalty_ratio", "platform_share_pct"], default: 20.0)
        self.platformLoyaltyRatio = rawPlatformSplit > 1.0 ? (rawPlatformSplit / 100.0) : rawPlatformSplit

        self.attributedClicks = kpiNode.flexInt(
            ["attributedClicks", "link_clicks", "clicks_count", "attributed_clicks", "clicks"],
            default: c.flexInt(["link_clicks", "clicks_count", "attributed_clicks", "clicks"], default: offerNode.flexInt(["clicks_count", "link_clicks"]))
        )
        let bookings = kpiNode.flexInt(
            ["attributedBookings", "confirmed_bookings", "confirmed_bookings_count", "attributed_bookings", "bookings"],
            default: c.flexInt(["confirmed_bookings", "confirmed_bookings_count", "attributed_bookings"], default: offerNode.flexInt(["confirmed_bookings_count", "confirmed_bookings"]))
        )
        self.attributedBookings = bookings

        self.activePromotersCount = kpiNode.flexInt(
            ["activePromotersCount", "active_promoters", "promoters_count", "active_promoters_count", "active_creators"],
            default: c.flexInt(["active_promoters", "promoters_count", "active_promoters_count"], default: offerNode.flexInt(["promoters_count", "active_promoters"]))
        )

        self.escrowPendingAed = kpiNode.flexDouble(
            ["escrowPendingAed", "escrow_pending_aed", "locked_boost_escrow_aed"],
            default: c.flexDouble(["escrow_pending_aed"], default: offerNode.flexDouble(["locked_boost_escrow_aed"]))
        )
        self.commissionPaidAed = kpiNode.flexDouble(
            ["commissionPaidAed", "cleared_commissions_aed", "commission_paid_aed", "creator_payouts_aed"],
            default: c.flexDouble(["cleared_commissions_aed", "commission_paid_aed"])
        )

        let explicitRev = kpiNode.flexDouble(
            ["attributedRevenueAed", "attributed_revenue_aed", "revenue_aed", "gross_sales_aed"],
            default: c.flexDouble(["attributed_revenue_aed", "revenue_aed"], default: 0.0)
        )
        self.attributedRevenueAed = explicitRev > 0 ? explicitRev : (Double(bookings) * self.avgBookingValueAed)
        self.expertSlug = offerNode.flexString(["expertSlug", "expert_slug", "profile_slug", "slug"])

        let promotersFromRoot = c.flexArray(["topPromoters", "top_promoters", "promoters"], of: TopPromoterItem.self)
        self.topPromoters = !promotersFromRoot.isEmpty
            ? promotersFromRoot
            : offerNode.flexArray(["top_promoters", "promoters"], of: TopPromoterItem.self)
    }
}

// MARK: - 5. Partner Tiers & Milestones + Unified Multi-Project Wallet

enum CreatorLoyaltyTier: String, Codable, CaseIterable, Sendable {
    case starter = "Starter"
    case rising = "Rising"
    case gold = "Gold"
    case ambassador = "Ambassador"

    var sfSymbol: String {
        switch self {
        case .starter: return "sparkles"
        case .rising: return "chart.line.uptrend.xyaxis"
        case .gold: return "medal.fill"
        case .ambassador: return "crown.fill"
        }
    }

    var cashbackBonusLabel: String {
        switch self {
        case .starter: return "Partner Tiers & Milestones Eligible"
        case .rising: return "+0.5% Partner Tier Progress"
        case .gold: return "+1.25% Partner Tier Progress"
        case .ambassador: return "+2.0% Brand Campaign Credits"
        }
    }

    var targetConversionsCount: Int {
        switch self {
        case .starter: return 0
        case .rising: return 5
        case .gold: return 20
        case .ambassador: return 50
        }
    }

    var milestoneSalesRequirementAed: Double {
        switch self {
        case .starter: return 0
        case .rising: return 2_500
        case .gold: return 10_000
        case .ambassador: return 35_000
        }
    }

    static func parse(_ raw: String) -> CreatorLoyaltyTier {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("ambassador") || lower.contains("elite") || lower == "tier_4" || lower == "4" {
            return .ambassador
        }
        if lower.contains("gold") || lower.contains("pro") || lower == "tier_3" || lower == "3" {
            return .gold
        }
        if lower.contains("rising") || lower.contains("silver") || lower == "tier_2" || lower == "2" {
            return .rising
        }
        return .starter
    }
}

struct CreatorMilestoneItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var title: String
    var subtitle: String
    var rewardLabel: String
    var isCompleted: Bool
    var targetCount: Int
    var currentCount: Int

    init(
        id: String,
        title: String,
        subtitle: String,
        rewardLabel: String,
        isCompleted: Bool,
        targetCount: Int = 1,
        currentCount: Int = 0
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.rewardLabel = rewardLabel
        self.isCompleted = isCompleted
        self.targetCount = max(1, targetCount)
        self.currentCount = max(0, currentCount)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let titleVal = c.flexString(["title", "name", "label"], default: "Creator Milestone")
        self.id = c.flexString(["id", "key", "code"], default: "ms:\(titleVal.lowercased())")
        self.title = titleVal
        self.subtitle = c.flexString(["subtitle", "description", "requirement"], default: "Complete verified marketplace conversions")
        self.rewardLabel = c.flexString(["rewardLabel", "reward_label", "perk", "reward"], default: "Tier Perk")
        let target = max(1, c.flexInt(["targetCount", "target_count", "target", "required_conversions"], default: 1))
        let current = max(0, c.flexInt(["currentCount", "current_count", "progress", "confirmed_conversions"], default: 0))
        self.targetCount = target
        self.currentCount = current
        self.isCompleted = c.flexBool(["isCompleted", "is_completed", "completed", "unlocked"], default: current >= target)
    }

    static func defaultChecklist(confirmedConversions: Int, isAuthenticated: Bool) -> [CreatorMilestoneItem] {
        [
            CreatorMilestoneItem(
                id: "ms_starter",
                title: "Activate Free Creator Account",
                subtitle: "Unlock Sub-ID shortlinks, QR studio, and Pending (48h) booking protection",
                rewardLabel: "Starter Tier",
                isCompleted: isAuthenticated || confirmedConversions > 0,
                targetCount: 1,
                currentCount: (isAuthenticated || confirmedConversions > 0) ? 1 : 0
            ),
            CreatorMilestoneItem(
                id: "ms_first_sale",
                title: "First Verified Customer Booking",
                subtitle: "Complete 1 referred customer booking or brand order",
                rewardLabel: "Partner Tier Credits",
                isCompleted: confirmedConversions >= 1,
                targetCount: 1,
                currentCount: min(1, confirmedConversions)
            ),
            CreatorMilestoneItem(
                id: "ms_rising_5",
                title: "5 Confirmed Conversions",
                subtitle: "Unlock Rising Creator status & standard partner tier credits",
                rewardLabel: "Rising Tier",
                isCompleted: confirmedConversions >= 5,
                targetCount: 5,
                currentCount: min(5, confirmedConversions)
            ),
            CreatorMilestoneItem(
                id: "ms_gold_20",
                title: "20 Confirmed Conversions",
                subtitle: "Unlock Gold Partner status & enhanced brand campaign credits",
                rewardLabel: "Gold Tier",
                isCompleted: confirmedConversions >= 20,
                targetCount: 20,
                currentCount: min(20, confirmedConversions)
            ),
            CreatorMilestoneItem(
                id: "ms_ambassador_50",
                title: "50 Confirmed Conversions",
                subtitle: "Unlock Elite Brand Ambassador status & priority brand campaigns",
                rewardLabel: "Ambassador VIP",
                isCompleted: confirmedConversions >= 50,
                targetCount: 50,
                currentCount: min(50, confirmedConversions)
            )
        ]
    }
}

struct CashbackDropItem: Codable, Sendable, Equatable, Identifiable {
    var id: String
    var brandName: String
    var campaignTitle: String
    var orderReference: String
    var amountAed: Double
    var status: String
    var awardedAt: String

    init(
        id: String = UUID().uuidString,
        brandName: String,
        campaignTitle: String,
        orderReference: String,
        amountAed: Double,
        status: String = "Credited",
        awardedAt: String = ""
    ) {
        self.id = id
        self.brandName = brandName
        self.campaignTitle = campaignTitle
        self.orderReference = orderReference
        self.amountAed = amountAed
        self.status = status
        self.awardedAt = awardedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let ref = c.flexString(["orderReference", "order_reference", "order_ref", "external_order_id", "booking_ref"], default: "Verified Order")
        self.id = c.flexString(["id", "drop_id", "reference"], default: "drop:\(ref)")
        self.brandName = c.flexString(["brandName", "brand_name", "project_name", "merchant"], default: "Lipslay Marketplace")
        self.campaignTitle = c.flexString(["campaignTitle", "campaign_title", "title", "description"], default: "Verified Brand Campaign Credit")
        self.orderReference = ref
        self.amountAed = c.flexDouble(["amountAed", "amount_aed", "cashback_aed", "amount"])
        self.status = c.flexString(["status"], default: "Credited")
        self.awardedAt = c.flexString(["awardedAt", "awarded_at", "created_at"], default: "Verified")
    }
}

struct CreatorLoyaltyVaultSummary: Codable, Sendable, Equatable {
    var currentTier: CreatorLoyaltyTier
    var nextTier: CreatorLoyaltyTier?
    var confirmedConversions: Int
    var nextTierTargetConversions: Int
    var verifiedBrandSalesAed: Double
    var nextTierTargetAed: Double
    var boosterProgressRatio: Double
    var activeBoosters: Int
    var totalCashbackEarnedAed: Double
    var maxCashbackCapAed: Double
    var pendingBoosterAed: Double
    var perkLabel: String
    var poolFundingNote: String
    var milestones: [CreatorMilestoneItem]
    var cashbackDrops: [CashbackDropItem]

    init(
        currentTier: CreatorLoyaltyTier = .starter,
        nextTier: CreatorLoyaltyTier? = .rising,
        confirmedConversions: Int = 0,
        nextTierTargetConversions: Int = 5,
        verifiedBrandSalesAed: Double = 0.0,
        nextTierTargetAed: Double = 2_500.0,
        boosterProgressRatio: Double = 0.0,
        activeBoosters: Int = 0,
        totalCashbackEarnedAed: Double = 0.0,
        maxCashbackCapAed: Double = 0.0,
        pendingBoosterAed: Double = 0.0,
        perkLabel: String = "Partner Tiers & Milestones Eligible",
        poolFundingNote: String = "Funded organically from completed Lipslay bookings & the 20% Partner Hub platform pool.",
        milestones: [CreatorMilestoneItem] = CreatorMilestoneItem.defaultChecklist(confirmedConversions: 0, isAuthenticated: false),
        cashbackDrops: [CashbackDropItem] = []
    ) {
        self.currentTier = currentTier
        self.nextTier = nextTier
        self.confirmedConversions = confirmedConversions
        self.nextTierTargetConversions = nextTierTargetConversions
        self.verifiedBrandSalesAed = verifiedBrandSalesAed
        self.nextTierTargetAed = nextTierTargetAed
        self.boosterProgressRatio = min(1.0, max(0.0, boosterProgressRatio))
        self.activeBoosters = activeBoosters
        self.totalCashbackEarnedAed = totalCashbackEarnedAed
        self.maxCashbackCapAed = maxCashbackCapAed
        self.pendingBoosterAed = pendingBoosterAed
        self.perkLabel = perkLabel
        self.poolFundingNote = poolFundingNote
        self.milestones = milestones
        self.cashbackDrops = cashbackDrops
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let dataRoot = root.unwrappedDataContainer()
        let tierObj = dataRoot.nestedObject("creator_tier") ?? root.nestedObject("creator_tier")
        let c = dataRoot.nestedObject("loyalty_vault") ?? dataRoot.nestedObject("loyalty") ?? dataRoot

        let tierName = tierObj?.flexString(["name", "tier"])
            ?? c.flexString(["currentTier", "current_tier", "tier", "creator_tier"], default: "Starter")
        let tier = CreatorLoyaltyTier.parse(tierName)
        self.currentTier = tier

        let nextRaw = c.flexOptionalString(["nextTier", "next_tier"])
        if let nextRaw {
            self.nextTier = CreatorLoyaltyTier.parse(nextRaw)
        } else {
            switch tier {
            case .starter: self.nextTier = .rising
            case .rising: self.nextTier = .gold
            case .gold: self.nextTier = .ambassador
            case .ambassador: self.nextTier = nil
            }
        }

        let confirmed = tierObj?.flexInt(["confirmed_conversions", "conversions"])
            ?? c.flexInt(["confirmedConversions", "confirmed_conversions"], default: 0)
        self.confirmedConversions = confirmed
        let nextTargetConv = tierObj?.flexInt(["next_tier_target", "next_target"], default: 5)
            ?? c.flexInt(["nextTierTargetConversions", "next_tier_target"], default: 5)
        self.nextTierTargetConversions = max(1, nextTargetConv)

        let sales = c.flexDouble(["verifiedBrandSalesAed", "verified_brand_sales_aed", "qualified_sales_aed", "brand_sales_aed"], default: Double(confirmed) * 300.0)
        self.verifiedBrandSalesAed = sales

        let defaultTarget = self.nextTier?.milestoneSalesRequirementAed ?? 35_000.0
        let target = c.flexDouble(["nextTierTargetAed", "next_tier_target_aed", "milestone_target_aed"], default: defaultTarget)
        self.nextTierTargetAed = max(1.0, target > 0 ? target : defaultTarget)

        let explicitRatio = tierObj?.flexDouble(["progress_pct"], default: -1.0)
            ?? c.flexDouble(["boosterProgressRatio", "booster_progress_ratio", "progress_ratio", "progress_pct"], default: -1.0)
        if explicitRatio >= 0 {
            self.boosterProgressRatio = min(1.0, explicitRatio > 1.0 ? explicitRatio / 100.0 : explicitRatio)
        } else {
            self.boosterProgressRatio = min(1.0, max(0.0, Double(confirmed) / Double(max(1, self.nextTierTargetConversions))))
        }

        self.activeBoosters = c.flexInt(["activeBoosters", "active_boosters", "boosters_count"], default: 0)
        self.totalCashbackEarnedAed = c.flexDouble(
            ["totalCashbackEarnedAed", "accumulated_cashback_aed", "total_cashback_earned_aed", "cashback_earned_aed", "loyalty_cashback_aed"],
            default: dataRoot.flexDouble(["loyalty_cashback_aed", "promo_credits_aed"], default: 0.0)
        )
        self.maxCashbackCapAed = c.flexDouble(["maxCashbackCapAed", "max_cashback_cap_aed", "capacity_aed"], default: 0.0)
        self.pendingBoosterAed = c.flexDouble(["pendingBoosterAed", "pending_booster_aed", "upcoming_drop_aed"], default: 0.0)
        self.perkLabel = tierObj?.flexString(["perk", "cashback_boost_label"], default: tier.cashbackBonusLabel) ?? tier.cashbackBonusLabel
        self.poolFundingNote = c.flexString(
            ["poolFundingNote", "pool_funding_note"],
            default: "Funded organically from completed Lipslay bookings & the 20% Partner Hub platform pool."
        )

        let tierMilestones = tierObj?.flexArray(["milestones"], of: CreatorMilestoneItem.self) ?? []
        let vaultMilestones = c.flexArray(["milestones"], of: CreatorMilestoneItem.self)
        if !tierMilestones.isEmpty {
            self.milestones = tierMilestones
        } else if !vaultMilestones.isEmpty {
            self.milestones = vaultMilestones
        } else {
            self.milestones = CreatorMilestoneItem.defaultChecklist(confirmedConversions: confirmed, isAuthenticated: true)
        }

        self.cashbackDrops = c.flexArray(["cashbackDrops", "brand_drops", "cashback_drops", "drops"], of: CashbackDropItem.self)
    }
}

// MARK: - Wallet Streams, Partner Referral Attribution, Settlements & Read-Only Advertiser Projects

struct ProjectWalletBucket: Codable, Sendable, Equatable, Identifiable {
    var id: String
    var projectSlug: String
    var projectName: String
    var availableAed: Double
    var escrowAed: Double
    var lifetimePaidAed: Double

    init(
        id: String = UUID().uuidString,
        projectSlug: String,
        projectName: String,
        availableAed: Double = 0.0,
        escrowAed: Double = 0.0,
        lifetimePaidAed: Double = 0.0
    ) {
        self.id = id
        self.projectSlug = projectSlug
        self.projectName = projectName
        self.availableAed = availableAed
        self.escrowAed = escrowAed
        self.lifetimePaidAed = lifetimePaidAed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let slug = c.flexString(["projectSlug", "project_slug", "slug", "project"], default: "lipslay-ae")
        self.id = c.flexString(["id"], default: slug)
        self.projectSlug = slug
        self.projectName = c.flexString(["projectName", "project_name", "name", "brand_name"], default: "Lipslay UAE")
        self.availableAed = c.flexDouble(["availableAed", "available_aed", "available_balance_aed", "amount_aed"])
        self.escrowAed = c.flexDouble(["escrowAed", "escrow_aed", "pending_escrow_aed"])
        self.lifetimePaidAed = c.flexDouble(["lifetimePaidAed", "lifetime_paid_aed", "total_earned_aed", "amount_aed"])
    }
}

struct WalletLedgerEntry: Codable, Sendable, Equatable, Identifiable {
    var id: String
    var title: String
    var projectName: String
    var entryType: String
    var status: String
    var amountAed: Double
    var createdAt: String
    var reference: String

    init(
        id: String = UUID().uuidString,
        title: String,
        projectName: String = "Lipslay UAE",
        entryType: String = "commission",
        status: String = "Cleared",
        amountAed: Double,
        createdAt: String = "",
        reference: String = ""
    ) {
        self.id = id
        self.title = title
        self.projectName = projectName
        self.entryType = entryType
        self.status = status
        self.amountAed = amountAed
        self.createdAt = createdAt
        self.reference = reference
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let titleVal = c.flexString(["title", "description", "label"], default: "Partner Commission")
        let refVal = c.flexString(["reference", "external_order_id", "order_ref", "payout_ref"])
        self.id = c.flexString(["id", "tx_id", "uuid"], default: "tx:\(refVal)-\(titleVal)")
        self.title = titleVal
        self.projectName = c.flexString(["projectName", "project_name", "brand_name", "stream", "project"], default: "Lipslay UAE")
        self.entryType = c.flexString(["entryType", "type", "entry_type", "stream", "category"], default: "commission")
        self.status = c.flexString(["status", "state"], default: "Cleared")
        self.amountAed = c.flexDouble(["amountAed", "amount_aed", "affiliate_amount_aed", "amount", "net_aed"])
        self.createdAt = c.flexString(["createdAt", "created_at", "date", "timestamp"])
        self.reference = refVal
    }
}

struct PartnerTeamSummary: Codable, Sendable, Equatable {
    var referredPartnersCount: Int
    var activePartnersCount: Int
    var overrideRatePct: Double
    var overrideEarnedAed: Double
    var inviteUrl: String
    var partnerCode: String

    init(
        referredPartnersCount: Int = 0,
        activePartnersCount: Int = 0,
        overrideRatePct: Double = 1.0,
        overrideEarnedAed: Double = 0.0,
        inviteUrl: String = "https://lipslay.ae/partner-hub",
        partnerCode: String = ""
    ) {
        self.referredPartnersCount = referredPartnersCount
        self.activePartnersCount = activePartnersCount
        self.overrideRatePct = overrideRatePct
        self.overrideEarnedAed = overrideEarnedAed
        self.inviteUrl = inviteUrl
        self.partnerCode = partnerCode
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let dataRoot = root.unwrappedDataContainer()
        let c = dataRoot.nestedObject("team_summary") ?? dataRoot
        let code = c.flexString(["partnerCode", "partner_code", "affiliate_code"], default: dataRoot.flexString(["affiliate_code", "partner_code"]))
        self.partnerCode = code
        self.referredPartnersCount = c.flexInt(["referredPartnersCount", "referred_partners_count", "sub_partners_count", "team_count", "direct_referrals"], default: 0)
        self.activePartnersCount = c.flexInt(["activePartnersCount", "active_partners_count", "active_sub_partners"], default: self.referredPartnersCount)
        self.overrideRatePct = c.flexDouble(["overrideRatePct", "override_rate_pct", "tier2_override_pct"], default: 1.0)
        self.overrideEarnedAed = c.flexDouble(
            ["overrideEarnedAed", "override_earned_aed", "sub_partner_override_aed"],
            default: dataRoot.flexDouble(["sub_partner_override_aed"], default: 0.0)
        )
        let defaultInvite = code.isEmpty
            ? "\(PartnerURLNormalizer.defaultOrigin)/partner-hub"
            : "\(PartnerURLNormalizer.defaultOrigin)/partner-hub?invite=\(code)"
        let rawInvite = c.flexString(["inviteUrl", "invite_url", "referral_url"], default: defaultInvite)
        let sanitizedInvite = PartnerHubApiClient.sanitizePublicUrl(rawInvite)
        self.inviteUrl = sanitizedInvite.isEmpty ? defaultInvite : sanitizedInvite
    }
}

struct WithdrawalHistoryItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var amountAed: Double
    var payoutMethod: String
    var ibanMasked: String
    var status: String
    var createdAt: String

    init(
        id: String,
        amountAed: Double,
        payoutMethod: String = "uae_bank_iban",
        ibanMasked: String = "",
        status: String = "pending",
        createdAt: String = ""
    ) {
        self.id = id
        self.amountAed = amountAed
        self.payoutMethod = payoutMethod
        self.ibanMasked = ibanMasked
        self.status = status
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let rawIban = c.flexString(["ibanMasked", "iban_masked", "iban"])
        let masked: String
        if rawIban.count > 8 && !rawIban.contains("*") {
            masked = "\(rawIban.prefix(4))****\(rawIban.suffix(4))"
        } else {
            masked = rawIban
        }
        let dt = c.flexString(["createdAt", "created_at", "requested_at", "date"])
        self.id = c.flexString(["id", "payout_id", "withdrawal_id"], default: "wd:\(masked)-\(dt)")
        self.amountAed = c.flexDouble(["amountAed", "amount_aed", "amount"])
        self.payoutMethod = c.flexString(["payoutMethod", "payout_method", "payment_method"], default: "uae_bank_iban")
        self.ibanMasked = masked
        self.status = c.flexString(["status", "state"], default: "pending")
        self.createdAt = dt
    }
}

/// Apple Guideline 3.1.1 Safe Read-Only Advertiser Brand Status Item (strictly status display, zero in-app checkout).
struct PartnerBrandProjectItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var slug: String
    var name: String
    var domain: String
    var category: String
    var status: String
    var domainVerified: Bool
    var webhookVerified: Bool
    var escrowBalanceAed: Double
    var conversionsCount: Int
    var commissionDisplay: String
    var logoUrl: String?

    init(
        id: String,
        slug: String,
        name: String,
        domain: String,
        category: String = "ecommerce",
        status: String = "draft",
        domainVerified: Bool = false,
        webhookVerified: Bool = false,
        escrowBalanceAed: Double = 0.0,
        conversionsCount: Int = 0,
        commissionDisplay: String = "10% CPS",
        logoUrl: String? = nil
    ) {
        self.id = id
        self.slug = slug
        self.name = name
        self.domain = domain
        self.category = category
        self.status = status
        self.domainVerified = domainVerified
        self.webhookVerified = webhookVerified
        self.escrowBalanceAed = escrowBalanceAed
        self.conversionsCount = conversionsCount
        self.commissionDisplay = commissionDisplay
        self.logoUrl = PartnerURLNormalizer.normalizeAssetURL(logoUrl)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let slugVal = c.flexString(["slug", "project_slug"], default: "brand")
        self.id = c.flexString(["id", "project_id"], default: "proj:\(slugVal)")
        self.slug = slugVal
        self.name = c.flexString(["name", "brand_name", "title"], default: "External Brand")
        self.domain = c.flexString(["domain", "host"], default: "mystore.ae")
        self.category = c.flexString(["category_label", "category"], default: "E-Commerce")
        self.status = c.flexString(["status", "moderation_status"], default: "draft")

        let hasDomainTs = c.flexOptionalString(["domain_verified_at"]) != nil
        self.domainVerified = c.flexBool(["domainVerified", "domain_verified", "is_domain_verified"], default: hasDomainTs)

        let hasWebhookTs = c.flexOptionalString(["webhook_verified_at"]) != nil
        self.webhookVerified = c.flexBool(["webhookVerified", "webhook_verified", "is_webhook_verified"], default: hasWebhookTs)

        self.escrowBalanceAed = c.flexDouble(["escrowBalanceAed", "escrow_balance_aed", "escrow_aed"])
        self.conversionsCount = c.flexInt(["conversionsCount", "conversions_count", "conversions"])

        let cType = c.flexString(["commission_type"], default: "percentage")
        let cRate = c.flexDouble(["commission_rate", "gross_commission_rate"], default: 10.0)
        let defaultCommLabel = cType.lowercased().contains("fixed")
            ? "\(AEDFormatter.aed(cRate)) Commission"
            : "\(AEDFormatter.pct(cRate)) Commission"
        self.commissionDisplay = c.flexString(["commissionDisplay", "payout_badge", "commission_label"], default: defaultCommLabel)
            .replacingOccurrences(of: "CPA", with: "Commission")
        self.logoUrl = PartnerURLNormalizer.normalizeAssetURL(c.flexOptionalString(["logoUrl", "logo_url"]))
    }
}

struct WalletSummaryResponse: Codable, Sendable, Equatable {
    var affiliateCode: String
    var availableBalanceAed: Double
    var escrowBalanceAed: Double
    var promoCreditsAed: Double
    var subPartnerOverrideAed: Double
    var lifetimeEarnedAed: Double
    var withdrawnTotalAed: Double
    var minimumWithdrawalAed: Double
    var kycStatus: String
    var savedIban: String?
    var savedAccountHolder: String?
    var savedBankName: String?
    var currencyRates: [String: Double]
    var projectBuckets: [ProjectWalletBucket]
    var ledgerEntries: [WalletLedgerEntry]
    var withdrawals: [WithdrawalHistoryItem]
    var myProjects: [PartnerBrandProjectItem]
    var teamSummary: PartnerTeamSummary
    var loyaltyVault: CreatorLoyaltyVaultSummary

    init(
        affiliateCode: String = "",
        availableBalanceAed: Double = 0.0,
        escrowBalanceAed: Double = 0.0,
        promoCreditsAed: Double = 0.0,
        subPartnerOverrideAed: Double = 0.0,
        lifetimeEarnedAed: Double = 0.0,
        withdrawnTotalAed: Double = 0.0,
        minimumWithdrawalAed: Double = 100.0,
        kycStatus: String = "standard",
        savedIban: String? = nil,
        savedAccountHolder: String? = nil,
        savedBankName: String? = nil,
        currencyRates: [String: Double] = [:],
        projectBuckets: [ProjectWalletBucket] = [],
        ledgerEntries: [WalletLedgerEntry] = [],
        withdrawals: [WithdrawalHistoryItem] = [],
        myProjects: [PartnerBrandProjectItem] = [],
        teamSummary: PartnerTeamSummary = PartnerTeamSummary(),
        loyaltyVault: CreatorLoyaltyVaultSummary = CreatorLoyaltyVaultSummary()
    ) {
        self.affiliateCode = affiliateCode
        self.availableBalanceAed = availableBalanceAed
        self.escrowBalanceAed = escrowBalanceAed
        self.promoCreditsAed = promoCreditsAed
        self.subPartnerOverrideAed = subPartnerOverrideAed
        self.lifetimeEarnedAed = lifetimeEarnedAed
        self.withdrawnTotalAed = withdrawnTotalAed
        self.minimumWithdrawalAed = minimumWithdrawalAed
        self.kycStatus = kycStatus
        self.savedIban = savedIban
        self.savedAccountHolder = savedAccountHolder
        self.savedBankName = savedBankName
        self.currencyRates = currencyRates
        self.projectBuckets = projectBuckets
        self.ledgerEntries = ledgerEntries
        self.withdrawals = withdrawals
        self.myProjects = myProjects
        self.teamSummary = teamSummary
        self.loyaltyVault = loyaltyVault
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        self.affiliateCode = c.flexString(["affiliateCode", "affiliate_code", "partner_code"])
        self.availableBalanceAed = c.flexDouble(
            ["availableBalanceAed", "withdrawable_cash_aed", "available_cash_aed", "available_balance_aed", "available_aed", "withdrawable_aed"],
            default: 0.0
        )
        self.escrowBalanceAed = c.flexDouble(
            ["escrowBalanceAed", "escrow_pending_48h_aed", "pending_escrow_aed", "escrow_balance_aed", "escrow_aed"],
            default: 0.0
        )
        self.promoCreditsAed = c.flexDouble(
            ["promoCreditsAed", "promo_credits_aed", "loyalty_cashback_aed"],
            default: 0.0
        )

        let streams = c.nestedObject("streams_summary")
        self.subPartnerOverrideAed = c.flexDouble(
            ["subPartnerOverrideAed", "sub_partner_override_aed"],
            default: streams?.flexDouble(["sub_partner_overrides_aed"], default: 0.0) ?? 0.0
        )

        self.lifetimeEarnedAed = c.flexDouble(
            ["lifetimeEarnedAed", "lifetime_cleared_partner_aed", "lifetime_earned_aed", "total_earned_aed"],
            default: 0.0
        )
        self.minimumWithdrawalAed = c.flexDouble(
            ["minimumWithdrawalAed", "min_withdrawal_aed", "minimum_withdrawal_aed", "min_payout_aed"],
            default: 100.0
        )
        self.kycStatus = c.flexString(["kycStatus", "kyc_status", "verification_status"], default: "standard")
        let payoutPrefs = c.nestedObject("payout_preferences") ?? c.nestedObject("saved_payout")
        self.savedIban = c.flexOptionalString(["savedIban", "saved_iban", "iban", "bank_iban"])
            ?? payoutPrefs?.flexOptionalString(["iban", "bank_iban", "saved_iban"])
        self.savedAccountHolder = c.flexOptionalString(["savedAccountHolder", "saved_account_holder", "account_holder", "account_holder_name"])
            ?? payoutPrefs?.flexOptionalString(["account_holder", "account_holder_name", "saved_account_holder"])
        self.savedBankName = c.flexOptionalString(["savedBankName", "saved_bank_name", "bank_name"])
            ?? payoutPrefs?.flexOptionalString(["bank_name", "saved_bank_name"])

        // Decode `currency_rates` dictionary or derive from `gcc_breakdown`
        var parsedRates: [String: Double] = [:]
        if let directRates = try? c.decodeIfPresent([String: Double].self, forKey: AnyCodingKey("currency_rates")) {
            for (k, v) in directRates where v > 0 {
                parsedRates[k.uppercased()] = v
            }
        } else if let camelRates = try? c.decodeIfPresent([String: Double].self, forKey: AnyCodingKey("currencyRates")) {
            for (k, v) in camelRates where v > 0 {
                parsedRates[k.uppercased()] = v
            }
        } else if let rateNode = c.nestedObject("currency_rates") {
            for curr in PartnerDisplayCurrency.allCases {
                let r = rateNode.flexDouble([curr.rawValue, curr.rawValue.lowercased()], default: 0.0)
                if r > 0 {
                    parsedRates[curr.rawValue] = r
                }
            }
        }
        if parsedRates.isEmpty, let gccNode = c.nestedObject("gcc_breakdown") {
            for curr in PartnerDisplayCurrency.allCases {
                if let sub = gccNode.nestedObject(curr.rawValue) ?? gccNode.nestedObject(curr.rawValue.lowercased()) {
                    let r = sub.flexDouble(["rate", "fx_rate"], default: 0.0)
                    if r > 0 {
                        parsedRates[curr.rawValue] = r
                    }
                }
            }
        }
        for curr in PartnerDisplayCurrency.allCases where parsedRates[curr.rawValue] == nil {
            parsedRates[curr.rawValue] = curr.fallbackRateFromAed
        }
        self.currencyRates = parsedRates

        var buckets = c.flexArray(["projectBuckets", "project_breakdown", "project_buckets", "projects", "by_project"], of: ProjectWalletBucket.self)
        if buckets.isEmpty, let streams {
            let expertsAed = streams.flexDouble(["lipslay_expert_bookings_aed"])
            let shopsAed = streams.flexDouble(["lipslay_shops_aed"])
            let webAed = streams.flexDouble(["external_web_stores_aed"])
            let overridesAed = streams.flexDouble(["sub_partner_overrides_aed"])
            buckets = [
                ProjectWalletBucket(projectSlug: "lipslay-experts", projectName: "Lipslay Specialist Bookings", availableAed: expertsAed, lifetimePaidAed: expertsAed),
                ProjectWalletBucket(projectSlug: "lipslay-shops", projectName: "Lipslay Shop & B2B", availableAed: shopsAed, lifetimePaidAed: shopsAed),
                ProjectWalletBucket(projectSlug: "external-web", projectName: "Verified External Web Brands", availableAed: webAed, lifetimePaidAed: webAed)
            ]
            if overridesAed > 0 {
                buckets.append(ProjectWalletBucket(projectSlug: "team-overrides", projectName: "Partner Referral Attribution (1%)", availableAed: overridesAed, lifetimePaidAed: overridesAed))
            }
        }
        self.projectBuckets = buckets

        self.ledgerEntries = c.flexArray(["ledgerEntries", "transactions", "ledger_entries", "ledger", "statement"], of: WalletLedgerEntry.self)
        let withdrawalItems = c.flexArray(["withdrawals", "payout_requests", "withdrawal_history"], of: WithdrawalHistoryItem.self)
        self.withdrawals = withdrawalItems

        let computedWithdrawn = withdrawalItems
            .filter { !$0.status.lowercased().contains("reject") && !$0.status.lowercased().contains("cancel") }
            .reduce(0.0) { $0 + $1.amountAed }
        self.withdrawnTotalAed = c.flexDouble(["withdrawnTotalAed", "withdrawn_total_aed", "paid_out_aed"], default: computedWithdrawn)

        self.myProjects = c.flexArray(["myProjects", "my_projects", "advertiser_projects", "submitted_projects"], of: PartnerBrandProjectItem.self)
        self.teamSummary = (try? PartnerTeamSummary(from: decoder)) ?? PartnerTeamSummary()
        self.loyaltyVault = (try? CreatorLoyaltyVaultSummary(from: decoder)) ?? CreatorLoyaltyVaultSummary()
    }
}

// MARK: - 6. Partner Settlement & 7. Account Deletion Responses

struct WithdrawalRequest: Codable, Sendable, Equatable {
    var amountAed: Double
    var payoutMethod: String
    var iban: String
    var accountHolder: String
    var bankName: String

    init(
        amountAed: Double,
        payoutMethod: String = "uae_bank_iban",
        iban: String,
        accountHolder: String,
        bankName: String = ""
    ) {
        self.amountAed = amountAed
        self.payoutMethod = payoutMethod.isEmpty ? "uae_bank_iban" : payoutMethod
        self.iban = iban
        self.accountHolder = accountHolder
        self.bankName = bankName
    }

    enum CodingKeys: String, CodingKey {
        case amountAed = "amount_aed"
        case payoutMethod = "payout_method"
        case iban
        case accountHolder = "account_holder"
        case bankName = "bank_name"
    }
}

struct WithdrawalResponse: Codable, Sendable, Equatable {
    var success: Bool
    var payoutId: String
    var status: String
    var amountAed: Double
    var ibanMasked: String?
    var message: String

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.success = root.flexBool(["ok", "success", "status"], default: true)
        self.payoutId = c.flexString(["payout_id", "withdrawal_id", "id", "reference"], default: "WD-PENDING")
        self.status = c.flexString(["status", "payout_status", "state"], default: "pending")
        self.amountAed = c.flexDouble(["amount_aed", "amount"])
        self.ibanMasked = c.flexOptionalString(["iban_masked", "iban"])
        let msg = root.flexString(["message", "msg"])
        self.message = msg.isEmpty
            ? c.flexString(["message", "msg"], default: "Settlement request submitted for IBAN bank transfer.")
            : msg
    }
}

struct ActionMessageResponse: Codable, Sendable, Equatable {
    var success: Bool
    var message: String
    var referenceId: String?

    init(success: Bool = true, message: String, referenceId: String? = nil) {
        self.success = success
        self.message = message
        self.referenceId = referenceId
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.success = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Request processed successfully.")
            : topMsg
        self.referenceId = c.flexOptionalString(["reference_id", "deletion_request_id", "id"])
    }
}

// MARK: - 8. Canonical Universal Messenger & Calling Models (`LOCK-125` / `LOCK-151`)

struct MessengerConversation: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// Canonical string representation of numeric `conversation_id` when available (e.g. `"42"`), preventing `"chat.conversation.42"` integer route confusion.
    var id: String
    var numericId: Int?
    var uuid: String
    var peerUserId: Int?
    var peerName: String
    var peerAvatar: String?
    var peerRole: String
    var peerPhone: String
    var lastMessagePreview: String
    var lastMessageAt: String
    var unreadCount: Int
    var isSupport: Bool
    var isPinned: Bool
    var isGroup: Bool
    var isBroadcast: Bool
    var membersCount: Int?

    var isExpertOrBrand: Bool {
        !isSupport && !isGroup && !isBroadcast
    }

    init(
        id: String,
        numericId: Int? = nil,
        uuid: String = "",
        peerUserId: Int? = nil,
        peerName: String,
        peerAvatar: String? = nil,
        peerRole: String = "Specialist",
        peerPhone: String = "",
        lastMessagePreview: String = "Tap to start chatting",
        lastMessageAt: String = "",
        unreadCount: Int = 0,
        isSupport: Bool = false,
        isPinned: Bool = false,
        isGroup: Bool = false,
        isBroadcast: Bool = false,
        membersCount: Int? = nil
    ) {
        let resolvedNum = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: numericId,
            stringCandidates: [id, uuid]
        )
        self.numericId = resolvedNum
        self.id = resolvedNum != nil ? String(resolvedNum!) : id
        self.uuid = uuid.isEmpty ? (resolvedNum != nil ? "chat.conversation.\(resolvedNum!)" : id) : uuid
        self.peerUserId = peerUserId
        self.peerName = peerName
        self.peerAvatar = PartnerURLNormalizer.normalizeAssetURL(peerAvatar)
        self.peerRole = peerRole
        self.peerPhone = peerPhone
        self.lastMessagePreview = lastMessagePreview
        self.lastMessageAt = lastMessageAt
        self.unreadCount = unreadCount
        self.isSupport = isSupport
        self.isPinned = isPinned
        self.isGroup = isGroup
        self.isBroadcast = isBroadcast
        self.membersCount = membersCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let peer = c.nestedObject("peer")
        let provider = c.nestedObject("provider")
        let providerStaff = provider?.nestedObject("staff")
        let lastMsgObj = c.nestedObject("last_message")

        let explicitInt = c.flexOptionalInt(["numericId", "conversation_id", "id"])
        let rawIdStr = c.flexOptionalString(["id", "conversation_id"])
        let uuidStr = c.flexString(["uuid", "chat_uuid", "channel_name"])

        let numId = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: explicitInt,
            stringCandidates: [rawIdStr, uuidStr]
        )
        self.numericId = numId

        if let numId, numId > 0 {
            self.id = String(numId)
            self.uuid = uuidStr.isEmpty ? "chat.conversation.\(numId)" : uuidStr
        } else if !uuidStr.isEmpty {
            self.id = uuidStr
            self.uuid = uuidStr
        } else {
            let fallback = rawIdStr ?? "conv-\(UUID().uuidString)"
            self.id = fallback
            self.uuid = fallback
        }

        let resolvedPeerUserId = peer?.flexOptionalInt(["id", "user_id"])
            ?? c.flexOptionalInt(["peerUserId", "peer_user_id", "peer_id", "recipient_id"])
            ?? providerStaff?.flexOptionalInt(["user_id", "id"])
            ?? provider?.flexOptionalInt(["id"])
        self.peerUserId = resolvedPeerUserId

        let rawCandidates = [
            peer?.flexString(["name"]),
            providerStaff?.flexString(["name"]),
            c.flexString(["peerName", "chat_peer_name", "peer_name", "name", "title"]),
            provider?.flexString(["name"])
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }

        var chosenName = "Lipslay Specialist"
        for candidate in rawCandidates where !candidate.isEmpty {
            if candidate.lowercased() == "google" {
                chosenName = "Lipslay Partner Support"
                break
            }
            chosenName = candidate
            break
        }
        self.peerName = chosenName

        let rawAvatar = peer?.flexOptionalString(["avatar", "avatar_url", "universal_avatar_url", "image"])
            ?? c.flexOptionalString(["peerAvatar", "peer_avatar", "avatar", "avatar_url"])
            ?? providerStaff?.flexOptionalString(["avatar", "universal_avatar_url"])
        self.peerAvatar = PartnerURLNormalizer.normalizeAssetURL(rawAvatar)

        let roleStr = peer?.flexString(["role", "account_type"])
            ?? c.flexString(["peerRole", "peer_role", "role", "type"], default: "Partner")
        self.peerRole = roleStr.isEmpty ? "Partner" : roleStr

        self.peerPhone = peer?.flexString(["phone", "number", "mobile"])
            ?? c.flexString(["peerPhone", "peer_phone", "phone"])

        let rawPreview: String
        if let msgObj = lastMsgObj {
            rawPreview = msgObj.flexString(["body", "message", "text"])
        } else {
            rawPreview = c.flexString(["lastMessagePreview", "last_message_preview", "last_message", "preview"])
        }
        let sanitizedPreview = rawPreview
            .replacingOccurrences(of: "*BOOKING CONFIRMED*", with: "📅 Booking Confirmed")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.lastMessagePreview = sanitizedPreview.isEmpty ? "Verified 1:1 thread ready" : sanitizedPreview

        self.lastMessageAt = lastMsgObj?.flexString(["created_at_human", "time", "created_at"])
            ?? c.flexString(["lastMessageAt", "time_label", "updated_at_human", "last_message_at", "time", "updated_at"])

        let unread = c.flexInt(["unreadCount", "unread_count"]) + c.flexInt(["unread"])
        self.unreadCount = max(0, unread)

        let lowerName = chosenName.lowercased()
        let lowerRole = self.peerRole.lowercased()
        self.isSupport = c.flexBool(
            ["isSupport", "is_support"],
            default: lowerName.contains("support") || lowerName.contains("helpdesk") || lowerName.contains("official agency") || lowerRole.contains("support") || lowerRole.contains("reception")
        )
        self.isPinned = c.flexBool(["isPinned", "is_pinned", "pinned"])
        let typeRaw = c.flexString(["type", "conversation_type", "chat_type"]).lowercased()
        let decodedBroadcast = c.flexBool(["isBroadcast", "is_broadcast", "broadcast"]) || typeRaw == "broadcast"
        self.isBroadcast = decodedBroadcast
        self.isGroup = !decodedBroadcast && (c.flexBool(["isGroup", "is_group", "group"]) || typeRaw == "group")
        self.membersCount = c.flexOptionalInt(["membersCount", "members_count", "participants_count", "member_count"])
    }
}

struct MessengerConversationsEnvelope: Decodable, Sendable {
    let conversations: [MessengerConversation]

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let directArray = try? single.decode([MessengerConversation].self) {
            self.conversations = directArray
            return
        }
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let fromData = c.flexArray(["conversations", "threads", "items", "data"], of: MessengerConversation.self)
        if !fromData.isEmpty {
            self.conversations = fromData
        } else {
            self.conversations = root.flexArray(["conversations", "threads", "data"], of: MessengerConversation.self)
        }
    }
}

struct MessengerDirectOpenResponse: Decodable, Sendable {
    let conversationId: Int?
    let conversation: MessengerConversation
    let initialMessages: [MessengerMessage]

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        let topNumId = root.flexOptionalInt(["conversation_id", "id"])
            ?? c.flexOptionalInt(["conversation_id", "id"])

        var decodedConv: MessengerConversation
        if let conv = try? root.decodeIfPresent(MessengerConversation.self, forKey: AnyCodingKey("conversation")) {
            decodedConv = conv
        } else if let conv = try? c.decodeIfPresent(MessengerConversation.self, forKey: AnyCodingKey("conversation")) {
            decodedConv = conv
        } else if let conv = try? c.decodeIfPresent(MessengerConversation.self, forKey: AnyCodingKey("thread")) {
            decodedConv = conv
        } else {
            decodedConv = try MessengerConversation(from: decoder)
        }

        // Ensure numeric `conversation_id` is stamped onto `conversation` and NEVER overwritten by `"chat.conversation.X"`
        let resolvedNum = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: topNumId ?? decodedConv.numericId,
            stringCandidates: [decodedConv.id, decodedConv.uuid]
        )
        if let resolvedNum, resolvedNum > 0 {
            decodedConv.numericId = resolvedNum
            decodedConv.id = String(resolvedNum)
            if decodedConv.uuid.isEmpty || decodedConv.uuid == String(resolvedNum) {
                decodedConv.uuid = "chat.conversation.\(resolvedNum)"
            }
        }

        self.conversationId = resolvedNum
        self.conversation = decodedConv

        let rootMsgs = root.flexArray(["messages"], of: MessengerMessage.self)
        self.initialMessages = !rootMsgs.isEmpty
            ? rootMsgs
            : c.flexArray(["messages"], of: MessengerMessage.self)
    }
}

enum MessengerMessageDeliveryState: String, Codable, Sendable, Equatable, Hashable {
    case sending
    case sent
    case delivered
    case failed
}

private struct MessengerRawAttachmentRef: Decodable, Sendable {
    let url: String?
    let mimeType: String?
    let fileName: String?
    let fileSize: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        self.url = c.flexOptionalString(["url", "file_url", "media_url", "attachment_url", "path"])
        self.mimeType = c.flexOptionalString(["mime_type", "mimeType", "type"])
        self.fileName = c.flexOptionalString(["file_name", "fileName", "name", "original_name", "filename"])
        self.fileSize = c.flexOptionalString(["file_size", "size_label", "formatted_size", "size"])
    }
}

struct MessengerMessage: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var uuid: String?
    var numericId: Int?
    var conversationId: String
    var senderId: Int?
    var senderName: String
    var body: String
    var replyToId: String?
    var replyPreview: String?
    var mediaUrl: String?
    var messageType: String
    var isMine: Bool
    var createdAt: String
    var createdAtIso: String?
    var deliveryState: MessengerMessageDeliveryState
    var isRead: Bool
    var readAt: String?
    var audioDurationSeconds: Int?
    var isStarred: Bool
    var isEdited: Bool
    var editedAt: String?
    var reactions: [PartnerMessageReaction]
    var poll: PartnerMessengerPollData?
    var location: PartnerMessageLocation?
    var attachmentFileName: String?
    var attachmentFileSize: String?
    var attachmentMimeType: String?

    var effectiveMessageRef: String {
        if let cleanUuid = PartnerURLNormalizer.cleanNonNullString(uuid) {
            return cleanUuid
        }
        return id
    }

    var canEditWithin15Minutes: Bool {
        guard isMine,
              !id.hasPrefix("local-"),
              deliveryState != .failed,
              deliveryState != .sending else {
            return false
        }
        let lowerType = messageType.lowercased()
        guard lowerType.isEmpty || lowerType == "text" else {
            return false
        }
        if let rawIso = createdAtIso, let createdDate = PartnerDateParser.parseISO8601(rawIso) {
            return Date().timeIntervalSince(createdDate) <= 15 * 60
        }
        let lowerCreated = createdAt.lowercased()
        return lowerCreated.contains("just now") || lowerCreated.contains("sec") || lowerCreated.contains("sending")
    }

    init(
        id: String = "local-\(UUID().uuidString)",
        uuid: String? = nil,
        numericId: Int? = nil,
        conversationId: String,
        senderId: Int? = nil,
        senderName: String = "",
        body: String,
        replyToId: String? = nil,
        replyPreview: String? = nil,
        mediaUrl: String? = nil,
        messageType: String = "text",
        isMine: Bool = true,
        createdAt: String = "Just now",
        createdAtIso: String? = PartnerDateParser.iso8601String(from: Date()),
        deliveryState: MessengerMessageDeliveryState = .sent,
        isRead: Bool = false,
        readAt: String? = nil,
        audioDurationSeconds: Int? = nil,
        isStarred: Bool = false,
        isEdited: Bool = false,
        editedAt: String? = nil,
        reactions: [PartnerMessageReaction] = [],
        poll: PartnerMessengerPollData? = nil,
        location: PartnerMessageLocation? = nil,
        attachmentFileName: String? = nil,
        attachmentFileSize: String? = nil,
        attachmentMimeType: String? = nil
    ) {
        self.id = id
        self.uuid = uuid
        self.numericId = numericId
        self.conversationId = conversationId
        self.senderId = senderId
        self.senderName = senderName
        self.body = body
        self.replyToId = replyToId
        self.replyPreview = replyPreview
        self.mediaUrl = PartnerURLNormalizer.normalizeAssetURL(mediaUrl)
        self.messageType = messageType
        self.isMine = isMine
        self.createdAt = createdAt
        self.createdAtIso = createdAtIso
        self.deliveryState = deliveryState
        self.isRead = isRead || (readAt != nil)
        self.readAt = readAt
        self.audioDurationSeconds = audioDurationSeconds
        self.isStarred = isStarred
        self.isEdited = isEdited
        self.editedAt = editedAt
        self.reactions = reactions
        self.poll = poll
        self.location = location
        self.attachmentFileName = attachmentFileName
        self.attachmentFileSize = attachmentFileSize
        self.attachmentMimeType = attachmentMimeType
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let sender = c.nestedObject("sender") ?? c.nestedObject("user")
        let metaObj = c.nestedObject("meta") ?? c.nestedObject("metadata")

        let numId = c.flexOptionalInt(["numericId", "id", "message_id"])
        self.numericId = numId
        let uuidStr = c.flexString(["uuid", "message_uuid"])
        self.uuid = uuidStr.isEmpty ? nil : uuidStr
        if let numId {
            self.id = String(numId)
        } else if !uuidStr.isEmpty {
            self.id = uuidStr
        } else {
            self.id = c.flexString(["id"], default: UUID().uuidString)
        }

        self.conversationId = c.flexString(["conversationId", "conversation_id", "chat_uuid", "thread_id"])
        self.senderId = c.flexOptionalInt(["senderId", "sender_id", "user_id", "from_id"])
            ?? sender?.flexOptionalInt(["id"])
        self.senderName = sender?.flexString(["name"]) ?? c.flexString(["senderName", "sender_name", "author_name"])

        let rawBody = c.flexString(["body", "message", "text", "content"])
        if rawBody.hasPrefix("[Reply]:") || rawBody.hasPrefix("[Status Reply]:") {
            let lines = rawBody.components(separatedBy: "\n")
            let first = lines.first?
                .replacingOccurrences(of: "[Status Reply]:", with: "")
                .replacingOccurrences(of: "[Reply]:", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            self.replyPreview = first
            self.body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            self.body = rawBody
            let replyObj = c.nestedObject("reply_to")
            self.replyPreview = c.flexOptionalString(["replyPreview", "reply_preview", "quoted_body"])
                ?? replyObj?.flexOptionalString(["body", "message"])
        }

        self.replyToId = c.flexOptionalString(["replyToId", "reply_to_id", "parent_id"])
        let attachmentRefs = c.flexArray(["attachments", "media"], of: MessengerRawAttachmentRef.self)
        let rawMedia = c.flexOptionalString(["mediaUrl", "media_url", "attachment_url", "file_url", "image_url", "audio_url", "voice_url", "document_url"])
            ?? attachmentRefs.compactMap(\.url).first
        self.mediaUrl = PartnerURLNormalizer.normalizeAssetURL(rawMedia)

        let decodedFileName = c.flexOptionalString(["attachmentFileName", "file_name", "filename", "original_name"])
            ?? attachmentRefs.compactMap(\.fileName).first
            ?? metaObj?.flexOptionalString(["file_name", "filename", "name"])
        self.attachmentFileName = decodedFileName
        self.attachmentFileSize = c.flexOptionalString(["attachmentFileSize", "file_size", "size_label"])
            ?? attachmentRefs.compactMap(\.fileSize).first
            ?? metaObj?.flexOptionalString(["file_size", "size_label"])
        let firstMime = c.flexOptionalString(["attachmentMimeType", "mime_type"])
            ?? attachmentRefs.compactMap(\.mimeType).first
            ?? metaObj?.flexOptionalString(["mime_type"])
        self.attachmentMimeType = firstMime

        var resolvedType = c.flexString(["messageType", "type", "message_type"], default: "text")
        if resolvedType == "text", let mimeLower = firstMime?.lowercased() {
            if mimeLower.hasPrefix("audio/") {
                resolvedType = "audio"
            } else if mimeLower.hasPrefix("image/") {
                resolvedType = "image"
            } else if !mimeLower.isEmpty {
                resolvedType = "document"
            }
        }
        if resolvedType == "text", let pollNode = try? c.decodeIfPresent(PartnerMessengerPollData.self, forKey: AnyCodingKey("poll")), !pollNode.question.isEmpty {
            resolvedType = "poll"
        }
        self.messageType = resolvedType
        self.isMine = c.flexBool(["isMine", "is_mine", "mine", "from_me"], default: false)
        self.createdAt = c.flexString(["createdAt", "time_label", "created_at_human", "time", "created_at"], default: "")
        self.createdAtIso = c.flexOptionalString(["createdAtIso", "created_at_iso", "created_at", "timestamp"])
        self.audioDurationSeconds = c.flexOptionalInt(["audioDurationSeconds", "duration", "audio_duration", "voice_duration", "duration_seconds"])
        self.isStarred = c.flexBool(["isStarred", "is_starred", "starred"], default: false)
        self.editedAt = c.flexOptionalString(["editedAt", "edited_at"])
        self.isEdited = c.flexBool(["isEdited", "is_edited", "edited"], default: self.editedAt != nil)

        var parsedReactions = c.flexArray(["reactions"], of: PartnerMessageReaction.self)
        if parsedReactions.isEmpty, let rxSummary = try? c.decodeIfPresent([String: Int].self, forKey: AnyCodingKey("reactions_summary")) {
            parsedReactions = rxSummary.map { PartnerMessageReaction(emoji: $0.key, count: $0.value, reactedByMe: false) }
        }
        self.reactions = parsedReactions

        var decodedPoll = (try? c.decodeIfPresent(PartnerMessengerPollData.self, forKey: AnyCodingKey("poll")))
            ?? (try? metaObj?.decodeIfPresent(PartnerMessengerPollData.self, forKey: AnyCodingKey("poll")))
        if decodedPoll == nil {
            if let q = c.flexOptionalString(["question"]) ?? metaObj?.flexOptionalString(["question"]) {
                let opts = (try? c.decodeIfPresent([PartnerMessengerPollOption].self, forKey: AnyCodingKey("options")))
                    ?? (try? metaObj?.decodeIfPresent([PartnerMessengerPollOption].self, forKey: AnyCodingKey("options")))
                    ?? c.flexStringArray(["options"]).enumerated().map { PartnerMessengerPollOption(id: "\($0.offset)", text: $0.element, votesCount: 0, isSelectedByMe: false) }
                if !opts.isEmpty {
                    let allowMulti = c.flexBool(["allow_multiple", "allowMultiple"]) || (metaObj?.flexBool(["allow_multiple", "allowMultiple"]) ?? false)
                    decodedPoll = PartnerMessengerPollData(question: q, options: opts, allowMultiple: allowMulti)
                }
            }
        }
        self.poll = decodedPoll

        var decodedLocation = (try? c.decodeIfPresent(PartnerMessageLocation.self, forKey: AnyCodingKey("location")))
            ?? (try? metaObj?.decodeIfPresent(PartnerMessageLocation.self, forKey: AnyCodingKey("location")))
        if decodedLocation == nil {
            let lat = c.flexDouble(["latitude", "lat"], default: metaObj?.flexDouble(["latitude", "lat"], default: 0) ?? 0)
            let lng = c.flexDouble(["longitude", "lng", "lon"], default: metaObj?.flexDouble(["longitude", "lng", "lon"], default: 0) ?? 0)
            if abs(lat) > 0.0001 || abs(lng) > 0.0001 {
                let locName = c.flexString(["location_name", "place_name", "name"], default: metaObj?.flexString(["location_name", "name"], default: "Shared Location") ?? "Shared Location")
                let addr = c.flexString(["address", "location_address"], default: metaObj?.flexString(["address"], default: "") ?? "")
                decodedLocation = PartnerMessageLocation(name: locName, address: addr, latitude: lat, longitude: lng)
            }
        }
        self.location = decodedLocation

        let statusRaw = c.flexString(["deliveryState", "status", "delivery_status"]).lowercased()
        let decodedReadAt = c.flexOptionalString(["readAt", "read_at", "seen_at"])
        let decodedDeliveredAt = c.flexOptionalString(["deliveredAt", "delivered_at"])
        let decodedIsRead = (decodedReadAt != nil)
            || c.flexBool(["isRead", "is_read", "seen", "read"], default: false)
            || statusRaw == "read"
            || statusRaw == "seen"
        self.readAt = decodedReadAt
        self.isRead = decodedIsRead

        if statusRaw == "failed" {
            self.deliveryState = .failed
        } else if statusRaw == "sending" {
            self.deliveryState = .sending
        } else if decodedIsRead || decodedDeliveredAt != nil || statusRaw == "delivered" || statusRaw == "read" || statusRaw == "seen" || c.flexBool(["is_delivered", "delivered"], default: false) {
            self.deliveryState = .delivered
        } else {
            self.deliveryState = .sent
        }
    }
}

struct MessengerMessagesEnvelope: Decodable, Sendable {
    let messages: [MessengerMessage]

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let directArray = try? single.decode([MessengerMessage].self) {
            self.messages = directArray
            return
        }
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let fromData = c.flexArray(["messages", "items", "data"], of: MessengerMessage.self)
        if !fromData.isEmpty {
            self.messages = fromData
        } else {
            self.messages = root.flexArray(["messages", "data"], of: MessengerMessage.self)
        }
    }
}

struct MessengerSingleMessageEnvelope: Decodable, Sendable {
    let message: MessengerMessage

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        if let msg = try? root.decodeIfPresent(MessengerMessage.self, forKey: AnyCodingKey("message_data")) {
            self.message = msg
        } else if let msg = try? root.decodeIfPresent(MessengerMessage.self, forKey: AnyCodingKey("message")) {
            self.message = msg
        } else if let msg = try? c.decodeIfPresent(MessengerMessage.self, forKey: AnyCodingKey("message")) {
            self.message = msg
        } else if let msg = try? root.decodeIfPresent(MessengerMessage.self, forKey: AnyCodingKey("data")) {
            self.message = msg
        } else {
            self.message = try MessengerMessage(from: decoder)
        }
    }
}

// MARK: - 9. Creator Campaign Studio & Social Post Milestones

enum CreatorSocialPlatform: String, Codable, CaseIterable, Identifiable, Sendable {
    case tiktok = "tiktok"
    case instagram = "instagram"
    case youtube = "youtube"
    case facebook = "facebook"
    case snapchat = "snapchat"
    case lipslayReel = "lipslay_reel"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tiktok: return "TikTok"
        case .instagram: return "Instagram"
        case .youtube: return "YouTube"
        case .facebook: return "Facebook"
        case .snapchat: return "Snapchat"
        case .lipslayReel: return "Lipslay Reel"
        }
    }

    var systemImage: String {
        switch self {
        case .tiktok: return "play.rectangle.fill"
        case .instagram: return "camera.aperture"
        case .youtube: return "play.tv.fill"
        case .facebook: return "person.2.square.stack.fill"
        case .snapchat: return "bolt.badge.clock.fill"
        case .lipslayReel: return "sparkles.tv.fill"
        }
    }

    var urlPlaceholder: String {
        switch self {
        case .tiktok: return "https://www.tiktok.com/@creator/video/..."
        case .instagram: return "https://www.instagram.com/reel/..."
        case .youtube: return "https://www.youtube.com/shorts/..."
        case .facebook: return "https://www.facebook.com/reel/..."
        case .snapchat: return "https://story.snapchat.com/s/..."
        case .lipslayReel: return "https://lipslay.ae/reels/..."
        }
    }

    static func from(_ raw: String) -> CreatorSocialPlatform {
        let lower = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        if lower.contains("tiktok") { return .tiktok }
        if lower.contains("insta") || lower == "ig" || lower == "ig_reel" { return .instagram }
        if lower.contains("youtube") || lower == "yt" || lower == "yt_shorts" { return .youtube }
        if lower.contains("facebook") || lower == "fb" { return .facebook }
        if lower.contains("snap") { return .snapchat }
        if lower.contains("lipslay") || lower == "reel" { return .lipslayReel }
        return .tiktok
    }
}

struct CreatorCampaign: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var offerId: String
    var partnerName: String
    var title: String
    var category: String
    var allowedPlatforms: [String]
    var cpaCommissionPct: Double
    var perPostBountyAed: Double
    var minVerifiedClicks: Int
    var requiredTag: String
    var requiredHashtags: String
    var briefInstructions: String
    var shareUrl: String
    var trackingCode: String
    var escrowFunded: Bool

    var normalizedPlatforms: [CreatorSocialPlatform] {
        var seen = Set<CreatorSocialPlatform>()
        var result: [CreatorSocialPlatform] = []
        for raw in allowedPlatforms {
            let platform = CreatorSocialPlatform.from(raw)
            if !seen.contains(platform) {
                seen.insert(platform)
                result.append(platform)
            }
        }
        return result.isEmpty ? CreatorSocialPlatform.allCases : result
    }

    func effectiveShareUrl(partnerCode: String? = nil) -> String {
        let activeCode = PartnerURLNormalizer.cleanNonNullString(trackingCode)
            ?? PartnerURLNormalizer.cleanNonNullString(partnerCode)
        let baseShare = PartnerURLNormalizer.normalizeShareURL(
            shareUrl,
            offerRef: offerId,
            partnerCode: activeCode
        )
        if let activeCode, baseShare.contains("/partner-hub/r/PARTNER") {
            return PartnerURLNormalizer.normalizeShareURL(nil, offerRef: offerId, partnerCode: activeCode)
        }
        return baseShare
    }

    func formattedBriefCaption(partnerCode: String? = nil) -> String {
        let link = effectiveShareUrl(partnerCode: partnerCode)
        let tagPart = requiredTag.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagsPart = requiredHashtags.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = ["\(title) ✨"]
        if !tagPart.isEmpty {
            lines.append("Featured: \(tagPart)")
        }
        lines.append("Book / Shop Verified: \(link)")
        if !tagsPart.isEmpty {
            lines.append(tagsPart)
        }
        return lines.joined(separator: "\n")
    }

    static func deduplicate(_ items: [CreatorCampaign]) -> [CreatorCampaign] {
        var seen = Set<String>()
        var output: [CreatorCampaign] = []
        output.reserveCapacity(items.count)
        for item in items {
            let key = item.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            output.append(item)
        }
        return output
    }

    init(
        id: String,
        offerId: String,
        partnerName: String = "Lipslay UAE",
        title: String,
        category: String = "Beauty & Spa",
        allowedPlatforms: [String] = CreatorSocialPlatform.allCases.map(\.rawValue),
        cpaCommissionPct: Double = 10.0,
        perPostBountyAed: Double = 25.0,
        minVerifiedClicks: Int = 25,
        requiredTag: String = "@lipslay.ae",
        requiredHashtags: String = "#LipslayUAE #SalonAtHome #LipslayPartner",
        briefInstructions: String = "Publish an authentic vertical video or Reel showcasing the booking flow, include the required tag & hashtags, and place your tracking link in bio or caption.",
        shareUrl: String? = nil,
        trackingCode: String = "",
        escrowFunded: Bool = true
    ) {
        self.id = id
        self.offerId = offerId
        self.partnerName = partnerName
        self.title = title
        self.category = category
        self.allowedPlatforms = allowedPlatforms
        self.cpaCommissionPct = cpaCommissionPct
        self.perPostBountyAed = perPostBountyAed
        self.minVerifiedClicks = max(1, minVerifiedClicks)
        self.requiredTag = requiredTag
        self.requiredHashtags = requiredHashtags
        self.briefInstructions = briefInstructions
        self.trackingCode = trackingCode
        self.shareUrl = PartnerURLNormalizer.normalizeShareURL(shareUrl, offerRef: offerId, partnerCode: trackingCode)
        self.escrowFunded = escrowFunded
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)

        let resolvedTitle = c.flexString(["title", "campaign_title", "headline", "name"], default: "Lipslay Creator Campaign")
        let resolvedOfferId = c.flexString(["offerId", "offer_id", "offer_ref", "project_slug", "slug"], default: "proj:lipslay-beauty-spa")
        let fallbackId = PartnerURLNormalizer.deterministicOfferFallbackId(title: resolvedTitle, slug: resolvedOfferId, indexHint: "campaign")

        self.id = c.flexString(["id", "campaign_id", "campaign_ref", "slug"], default: fallbackId)
        self.offerId = resolvedOfferId
        self.partnerName = c.flexString(["partnerName", "partner_name", "brand_name", "project_name", "merchant_name"], default: "Lipslay UAE")
        self.title = resolvedTitle
        self.category = c.flexString(["category", "category_label", "vertical"], default: "Beauty & Spa")

        let defaultPlatforms = CreatorSocialPlatform.allCases.map(\.rawValue)
        self.allowedPlatforms = c.flexStringArray(["allowedPlatforms", "allowed_platforms", "platforms", "channels"], default: defaultPlatforms)

        self.cpaCommissionPct = c.flexDouble(["cpaCommissionPct", "cpa_commission_pct", "commission_pct", "promoter_net_rate", "rate_pct"], default: 10.0)
        self.perPostBountyAed = c.flexDouble(["perPostBountyAed", "per_post_bounty_aed", "post_bounty_aed", "bounty_amount_aed", "bounty_aed"], default: 0.0)
        self.minVerifiedClicks = max(1, c.flexInt(["minVerifiedClicks", "min_verified_clicks", "required_clicks", "milestone_clicks"], default: 25))
        self.requiredTag = c.flexString(["requiredTag", "required_tag", "mention_tag", "brand_tag", "handle"], default: "@lipslay.ae")
        self.requiredHashtags = c.flexStringListJoined(["requiredHashtags", "required_hashtags", "hashtags"])
            ?? "#LipslayUAE #SalonAtHome #LipslayPartner"
        self.briefInstructions = c.flexString(
            ["briefInstructions", "brief_instructions", "instructions", "brief", "description"],
            default: "Create an original social video or Reel featuring this verified offer, include the tag & hashtags, and attach your tracking shortlink."
        )

        let resolvedCode = c.flexString(["trackingCode", "tracking_code", "affiliate_code", "partner_code", "code"])
        self.trackingCode = resolvedCode
        let rawShare = c.flexOptionalString(["shareUrl", "share_url", "short_url", "tracking_url"])
        self.shareUrl = PartnerURLNormalizer.normalizeShareURL(rawShare, offerRef: resolvedOfferId, partnerCode: resolvedCode)
        self.escrowFunded = c.flexBool(["escrowFunded", "escrow_funded", "is_escrow_funded", "escrow_verified", "verified"], default: true)
    }
}

struct CreatorCampaignsResponse: Codable, Sendable, Equatable {
    var campaigns: [CreatorCampaign]

    init(campaigns: [CreatorCampaign] = []) {
        self.campaigns = CreatorCampaign.deduplicate(campaigns)
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let directArray = try? single.decode([CreatorCampaign].self) {
            self.campaigns = CreatorCampaign.deduplicate(directArray)
            return
        }
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let nestedList = c.flexArray(["campaigns", "creator_campaigns", "items", "data"], of: CreatorCampaign.self)
        let resolved = !nestedList.isEmpty
            ? nestedList
            : root.flexArray(["campaigns", "creator_campaigns", "items", "data"], of: CreatorCampaign.self)
        self.campaigns = CreatorCampaign.deduplicate(resolved)
    }
}

struct CreatorPostSummary: Codable, Sendable, Equatable {
    var totalPosts: Int
    var verifiedPosts: Int
    var totalVerifiedClicks: Int
    var totalPostBountiesAed: Double
    var totalCpaEarnedAed: Double

    var totalCombinedEarnedAed: Double {
        totalPostBountiesAed + totalCpaEarnedAed
    }

    init(
        totalPosts: Int = 0,
        verifiedPosts: Int = 0,
        totalVerifiedClicks: Int = 0,
        totalPostBountiesAed: Double = 0.0,
        totalCpaEarnedAed: Double = 0.0
    ) {
        self.totalPosts = totalPosts
        self.verifiedPosts = verifiedPosts
        self.totalVerifiedClicks = totalVerifiedClicks
        self.totalPostBountiesAed = totalPostBountiesAed
        self.totalCpaEarnedAed = totalCpaEarnedAed
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let dataRoot = root.unwrappedDataContainer()
        let c = dataRoot.nestedObject("summary") ?? root.nestedObject("summary") ?? dataRoot

        self.totalPosts = c.flexInt(["totalPosts", "total_posts", "posts_count", "submitted_posts"], default: 0)
        self.verifiedPosts = c.flexInt(["verifiedPosts", "verified_posts", "approved_posts"], default: 0)
        self.totalVerifiedClicks = c.flexInt(["totalVerifiedClicks", "total_verified_clicks", "verified_clicks", "unique_clicks"], default: 0)
        self.totalPostBountiesAed = c.flexDouble(["totalPostBountiesAed", "total_post_bounties_aed", "post_bounties_aed", "bounties_earned_aed"], default: 0.0)
        self.totalCpaEarnedAed = c.flexDouble(["totalCpaEarnedAed", "total_cpa_earned_aed", "cpa_earned_aed", "booking_commissions_aed"], default: 0.0)
    }
}

struct CreatorPost: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var campaignId: String
    var campaignTitle: String
    var platform: String
    var postUrl: String
    var captionExcerpt: String
    var verificationStatus: String
    var verificationBadge: String
    var trackingCode: String
    var shareUrl: String
    var verifiedUniqueClicks: Int
    var minVerifiedClicks: Int
    var attributedBookings: Int
    var bountyAmountAed: Double
    var bountyStatus: String
    var cpaEarnedAed: Double
    var submittedAt: String

    var socialPlatform: CreatorSocialPlatform {
        CreatorSocialPlatform.from(platform)
    }

    var milestoneProgressRatio: Double {
        let target = max(1, minVerifiedClicks)
        return min(1.0, max(0.0, Double(verifiedUniqueClicks) / Double(target)))
    }

    var isMilestoneUnlocked: Bool {
        let lowerBounty = bountyStatus.lowercased()
        return verifiedUniqueClicks >= max(1, minVerifiedClicks)
            || lowerBounty == "unlocked"
            || lowerBounty == "cleared"
            || lowerBounty == "paid"
            || lowerBounty == "credited"
    }

    static func deduplicate(_ items: [CreatorPost]) -> [CreatorPost] {
        var seen = Set<String>()
        var output: [CreatorPost] = []
        output.reserveCapacity(items.count)
        for item in items {
            let key = item.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            output.append(item)
        }
        return output
    }

    init(
        id: String = UUID().uuidString,
        campaignId: String,
        campaignTitle: String,
        platform: String,
        postUrl: String,
        captionExcerpt: String = "",
        verificationStatus: String = "pending_verification",
        verificationBadge: String = "Pending Review",
        trackingCode: String = "",
        shareUrl: String = "",
        verifiedUniqueClicks: Int = 0,
        minVerifiedClicks: Int = 25,
        attributedBookings: Int = 0,
        bountyAmountAed: Double = 0.0,
        bountyStatus: String = "milestone_in_progress",
        cpaEarnedAed: Double = 0.0,
        submittedAt: String = "Just now"
    ) {
        self.id = id
        self.campaignId = campaignId
        self.campaignTitle = campaignTitle
        self.platform = platform
        self.postUrl = postUrl
        self.captionExcerpt = captionExcerpt
        self.verificationStatus = verificationStatus
        self.verificationBadge = verificationBadge
        self.trackingCode = trackingCode
        self.shareUrl = PartnerURLNormalizer.normalizeShareURL(shareUrl, offerRef: campaignId, partnerCode: trackingCode)
        self.verifiedUniqueClicks = max(0, verifiedUniqueClicks)
        self.minVerifiedClicks = max(1, minVerifiedClicks)
        self.attributedBookings = max(0, attributedBookings)
        self.bountyAmountAed = bountyAmountAed
        self.bountyStatus = bountyStatus
        self.cpaEarnedAed = cpaEarnedAed
        self.submittedAt = submittedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)

        let rawPostUrl = c.flexString(["postUrl", "post_url", "social_url", "url"])
        let postUrlVal = PartnerHubApiClient.sanitizePublicUrl(rawPostUrl)
        let campIdVal = c.flexString(["campaignId", "campaign_id", "offer_id", "offer_ref"], default: "proj:lipslay-beauty-spa")
        self.id = c.flexString(["id", "post_id", "submission_id"], default: "post:\(campIdVal)-\(postUrlVal.suffix(24))")
        self.campaignId = campIdVal
        self.campaignTitle = c.flexString(["campaignTitle", "campaign_title", "offer_title", "title"], default: "Lipslay Creator Campaign")
        self.platform = c.flexString(["platform", "social_platform", "channel"], default: "tiktok")
        self.postUrl = postUrlVal
        self.captionExcerpt = c.flexString(["captionExcerpt", "caption_excerpt", "caption", "notes"])

        let rawStatus = c.flexString(["verificationStatus", "verification_status", "status"], default: "pending_verification")
        self.verificationStatus = rawStatus
        let defaultBadge = rawStatus
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
        self.verificationBadge = c.flexString(["verificationBadge", "verification_badge", "badge_label", "status_label"], default: defaultBadge)

        let code = c.flexString(["trackingCode", "tracking_code", "affiliate_code", "partner_code", "code"])
        self.trackingCode = code
        let rawShare = c.flexOptionalString(["shareUrl", "share_url", "short_url", "tracking_url"])
        self.shareUrl = PartnerURLNormalizer.normalizeShareURL(rawShare, offerRef: campIdVal, partnerCode: code)

        self.verifiedUniqueClicks = max(0, c.flexInt(["verifiedUniqueClicks", "verified_unique_clicks", "verified_clicks", "unique_clicks", "clicks"], default: 0))
        self.minVerifiedClicks = max(1, c.flexInt(["minVerifiedClicks", "min_verified_clicks", "required_clicks", "target_clicks"], default: 25))
        self.attributedBookings = max(0, c.flexInt(["attributedBookings", "attributed_bookings", "conversions", "orders_count"], default: 0))
        self.bountyAmountAed = c.flexDouble(["bountyAmountAed", "bounty_amount_aed", "per_post_bounty_aed", "bounty_aed"], default: 0.0)
        self.bountyStatus = c.flexString(["bountyStatus", "bounty_status", "payout_status"], default: "milestone_in_progress")
        self.cpaEarnedAed = c.flexDouble(["cpaEarnedAed", "cpa_earned_aed", "commission_earned_aed", "affiliate_amount_aed"], default: 0.0)
        self.submittedAt = c.flexString(["submittedAt", "submitted_at", "created_at_human", "created_at", "date"], default: "Submitted")
    }
}

struct CreatorPostsResponse: Codable, Sendable, Equatable {
    var summary: CreatorPostSummary
    var posts: [CreatorPost]

    init(
        summary: CreatorPostSummary = CreatorPostSummary(),
        posts: [CreatorPost] = []
    ) {
        self.summary = summary
        self.posts = CreatorPost.deduplicate(posts)
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        let nestedPosts = c.flexArray(["posts", "creator_posts", "submissions", "items"], of: CreatorPost.self)
        let resolvedPosts = CreatorPost.deduplicate(
            !nestedPosts.isEmpty
                ? nestedPosts
                : root.flexArray(["posts", "creator_posts", "submissions", "items"], of: CreatorPost.self)
        )
        self.posts = resolvedPosts

        var decodedSummary = (try? CreatorPostSummary(from: decoder)) ?? CreatorPostSummary()
        if decodedSummary.totalPosts == 0 && !resolvedPosts.isEmpty {
            decodedSummary.totalPosts = resolvedPosts.count
            decodedSummary.verifiedPosts = resolvedPosts.filter {
                let s = $0.verificationStatus.lowercased()
                return s == "verified" || s == "approved" || s == "active"
            }.count
            decodedSummary.totalVerifiedClicks = resolvedPosts.reduce(0) { $0 + $1.verifiedUniqueClicks }
            decodedSummary.totalPostBountiesAed = resolvedPosts
                .filter(\.isMilestoneUnlocked)
                .reduce(0.0) { $0 + $1.bountyAmountAed }
            decodedSummary.totalCpaEarnedAed = resolvedPosts.reduce(0.0) { $0 + $1.cpaEarnedAed }
        }
        self.summary = decodedSummary
    }
}

struct SubmitCreatorPostRequest: Codable, Sendable, Equatable {
    var campaignId: String
    var offerId: String
    var platform: String
    var postUrl: String
    var caption: String

    enum CodingKeys: String, CodingKey {
        case campaignId = "campaign_id"
        case offerId = "offer_id"
        case platform
        case postUrl = "post_url"
        case caption
    }
}

struct SubmitCreatorPostResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var post: CreatorPost?
    var summary: CreatorPostSummary?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Social post submitted! Unique click & booking verification is now active.")
            : topMsg

        if let postObj = try? c.decodeIfPresent(CreatorPost.self, forKey: AnyCodingKey("post")) {
            self.post = postObj
        } else if let rootPost = try? root.decodeIfPresent(CreatorPost.self, forKey: AnyCodingKey("post")) {
            self.post = rootPost
        } else if let subObj = try? c.decodeIfPresent(CreatorPost.self, forKey: AnyCodingKey("submission")) {
            self.post = subObj
        } else {
            self.post = nil
        }

        if c.contains(AnyCodingKey("summary")) || root.contains(AnyCodingKey("summary")) {
            self.summary = try? CreatorPostSummary(from: decoder)
        } else {
            self.summary = nil
        }
    }
}

// MARK: - 10. 1-Click Social Linking & Auto-Post Engine (`TikTok, Instagram, Facebook, YouTube, Pinterest, WhatsApp`)

enum AutoPostPlatform: String, Codable, CaseIterable, Identifiable, Sendable {
    case tiktok = "tiktok"
    case instagram = "instagram"
    case facebook = "facebook"
    case youtube = "youtube"
    case pinterest = "pinterest"
    case whatsapp = "whatsapp"

    var id: String { rawValue }

    /// Platforms supported in Gear 2 (`1-Click Connect & Auto-Pilot`).
    static var connectablePlatforms: [AutoPostPlatform] {
        [.tiktok, .instagram, .facebook, .youtube, .pinterest]
    }

    /// Platforms supported in Gear 1 (`⚡ 1-Tap Instant Social Post` & Deep-Link Opener).
    static var instantSharePlatforms: [AutoPostPlatform] {
        [.tiktok, .instagram, .facebook, .youtube, .whatsapp]
    }

    var displayName: String {
        switch self {
        case .tiktok: return "TikTok"
        case .instagram: return "Instagram Reels"
        case .facebook: return "Facebook Reels"
        case .youtube: return "YouTube Shorts"
        case .pinterest: return "Pinterest"
        case .whatsapp: return "WhatsApp"
        }
    }

    var shortName: String {
        switch self {
        case .tiktok: return "TikTok"
        case .instagram: return "Instagram"
        case .facebook: return "Facebook"
        case .youtube: return "YouTube"
        case .pinterest: return "Pinterest"
        case .whatsapp: return "WhatsApp"
        }
    }

    var systemImage: String {
        switch self {
        case .tiktok: return "play.rectangle.fill"
        case .instagram: return "camera.aperture"
        case .facebook: return "person.2.square.stack.fill"
        case .youtube: return "play.tv.fill"
        case .pinterest: return "pin.circle.fill"
        case .whatsapp: return "message.badge.waveform.fill"
        }
    }

    /// Native app URL scheme candidates for instant creator deep-link opening on iOS.
    func deepLinkCandidates(encodedShareText: String) -> [String] {
        switch self {
        case .tiktok:
            return ["tiktok://", "snssdk1233://"]
        case .instagram:
            return ["instagram://reels", "instagram://camera", "instagram://app"]
        case .facebook:
            return ["fb://", "https://www.facebook.com/reels/create"]
        case .youtube:
            return ["youtube://upload", "youtube://"]
        case .pinterest:
            return ["pinterest://"]
        case .whatsapp:
            return ["whatsapp://send?text=\(encodedShareText)"]
        }
    }

    func webFallbackUrl(encodedShareText: String) -> String {
        switch self {
        case .tiktok: return "https://www.tiktok.com/upload"
        case .instagram: return "https://www.instagram.com/"
        case .facebook: return "https://www.facebook.com/reels/create"
        case .youtube: return "https://studio.youtube.com/"
        case .pinterest: return "https://www.pinterest.com/pin-builder/"
        case .whatsapp: return "https://wa.me/?text=\(encodedShareText)"
        }
    }

    static func from(_ raw: String) -> AutoPostPlatform {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("tiktok") { return .tiktok }
        if lower.contains("insta") || lower == "ig" { return .instagram }
        if lower.contains("face") || lower == "fb" { return .facebook }
        if lower.contains("youtube") || lower == "yt" { return .youtube }
        if lower.contains("pin") { return .pinterest }
        if lower.contains("whats") || lower == "wa" { return .whatsapp }
        return .tiktok
    }
}

enum AutoPostApprovalMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case oneTapApprove = "approve"
    case handsFreeAutoPilot = "autopilot"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .oneTapApprove: return "✨ 1-Tap Approve"
        case .handsFreeAutoPilot: return "🚀 Hands-Free Auto-Pilot"
        }
    }

    var subtitle: String {
        switch self {
        case .oneTapApprove:
            return "Recommended: AI prepares daily drafts; you tap Approve before publishing."
        case .handsFreeAutoPilot:
            return "Auto-publishes verified niche posts within your 1–2 posts/day safety cap."
        }
    }

    static func from(_ raw: String) -> AutoPostApprovalMode {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("auto") && !lower.contains("approve") {
            return .handsFreeAutoPilot
        }
        return .oneTapApprove
    }
}

enum CreatorContentLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case ur = "ur"
    case ar = "ar"
    case en = "en"
    case tl = "tl"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ur: return "Roman Urdu / اردو"
        case .ar: return "العربية"
        case .en: return "English"
        case .tl: return "Tagalog"
        }
    }

    var shortBadge: String {
        switch self {
        case .ur: return "UR"
        case .ar: return "AR"
        case .en: return "EN"
        case .tl: return "TL"
        }
    }

    var isRightToLeft: Bool {
        self == .ar
    }

    static func from(_ raw: String) -> CreatorContentLanguage {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("ur") { return .ur }
        if lower.hasPrefix("ar") { return .ar }
        if lower.hasPrefix("tl") || lower.contains("tagalog") || lower.contains("fil") { return .tl }
        return .en
    }
}

struct ConnectedSocialAccount: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var numericId: Int?
    var platform: String
    var handle: String
    var accountType: String
    var isConnected: Bool
    var oauthVerified: Bool
    var autopilotEnabled: Bool
    var approvalMode: String
    var postsPerDay: Int
    var preferredCategories: [String]
    var commentDmEnabled: Bool
    var commentDmKeyword: String
    var followersCount: Int
    var lastSyncedAt: String

    var platformEnum: AutoPostPlatform {
        AutoPostPlatform.from(platform)
    }

    var approvalModeEnum: AutoPostApprovalMode {
        AutoPostApprovalMode.from(approvalMode)
    }

    var normalizedHandle: String {
        let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.hasPrefix("@") ? trimmed : "@\(trimmed)"
    }

    init(
        id: String,
        numericId: Int? = nil,
        platform: String,
        handle: String = "",
        accountType: String = "creator",
        isConnected: Bool = false,
        oauthVerified: Bool = false,
        autopilotEnabled: Bool = false,
        approvalMode: String = AutoPostApprovalMode.oneTapApprove.rawValue,
        postsPerDay: Int = 1,
        preferredCategories: [String] = ["beauty_spa", "experts"],
        commentDmEnabled: Bool = true,
        commentDmKeyword: String = "LINK",
        followersCount: Int = 0,
        lastSyncedAt: String = "Ready"
    ) {
        self.id = id
        self.numericId = numericId
        self.platform = platform
        self.handle = handle
        self.accountType = accountType
        self.isConnected = isConnected
        self.oauthVerified = oauthVerified
        self.autopilotEnabled = autopilotEnabled
        self.approvalMode = approvalMode
        self.postsPerDay = min(2, max(1, postsPerDay))
        self.preferredCategories = preferredCategories
        self.commentDmEnabled = commentDmEnabled
        self.commentDmKeyword = commentDmKeyword.isEmpty ? "LINK" : commentDmKeyword.uppercased()
        self.followersCount = max(0, followersCount)
        self.lastSyncedAt = lastSyncedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let plat = c.flexString(["platform", "provider", "channel"], default: "tiktok").lowercased()
        let numId = c.flexOptionalInt(["id", "account_id", "social_account_id"])
        self.numericId = numId
        self.id = c.flexString(["id", "account_id", "social_account_id"], default: numId.map(String.init) ?? "social:\(plat)")
        self.platform = plat
        let rawHandle = c.flexString(["handle", "username", "screen_name", "account_handle"])
        self.handle = rawHandle
        self.accountType = c.flexString(["account_type", "accountType", "profile_type"], default: "creator")
        self.isConnected = c.flexBool(["is_connected", "isConnected", "connected", "active"], default: !rawHandle.isEmpty)
        self.oauthVerified = c.flexBool(["oauth_verified", "oauthVerified", "token_connected", "has_token"], default: false)
        self.autopilotEnabled = c.flexBool(["autopilot_enabled", "autopilotEnabled", "auto_pilot"], default: false)
        self.approvalMode = c.flexString(["approval_mode", "approvalMode", "mode"], default: AutoPostApprovalMode.oneTapApprove.rawValue)
        self.postsPerDay = min(2, max(1, c.flexInt(["posts_per_day", "postsPerDay", "daily_cap"], default: 1)))
        self.preferredCategories = c.flexStringArray(["preferred_categories", "preferredCategories", "niches", "categories"], default: ["beauty_spa", "experts"])
        self.commentDmEnabled = c.flexBool(["comment_dm_enabled", "commentDmEnabled", "auto_dm_enabled"], default: true)
        let kw = c.flexString(["comment_dm_keyword", "commentDmKeyword", "dm_keyword"], default: "LINK")
        self.commentDmKeyword = kw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "LINK" : kw.uppercased()
        self.followersCount = max(0, c.flexInt(["followers_count", "followersCount", "followers"], default: 0))
        self.lastSyncedAt = c.flexString(["last_synced_at", "lastSyncedAt", "updated_at_human", "status_label"], default: "Synced")
    }
}

struct AutoPostQueueItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var projectId: String?
    var expertOfferId: String?
    var offerTitle: String
    var platform: String
    var language: String
    var publishMode: String
    var status: String
    var hook: String
    var caption: String
    var hashtags: String
    var trackingUrl: String
    var promoCode: String
    var fullCopyText: String
    var scheduledFor: String
    var estimatedPayoutAed: Double

    var platformEnum: AutoPostPlatform {
        AutoPostPlatform.from(platform)
    }

    static func composeCompliantFullText(
        hook: String,
        caption: String,
        hashtags: String,
        trackingUrl: String,
        promoCode: String
    ) -> String {
        var sections: [String] = []
        let cleanHook = hook.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanHook.isEmpty {
            sections.append(cleanHook)
        }
        if !cleanCaption.isEmpty && cleanCaption != cleanHook {
            sections.append(cleanCaption)
        }
        let cleanCode = promoCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanCode.isEmpty {
            sections.append("Use Promo Code: \(cleanCode.uppercased())")
        }
        sections.append("Book / Shop Verified: \(trackingUrl)")

        var tags = hashtags.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tags.localizedCaseInsensitiveContains("#ad") {
            tags = "#ad \(tags)".trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !tags.localizedCaseInsensitiveContains("#LipslayPartner") {
            tags = "\(tags) #LipslayPartner".trimmingCharacters(in: .whitespacesAndNewlines)
        }
        sections.append(tags)
        return sections.joined(separator: "\n\n")
    }

    init(
        id: String = UUID().uuidString,
        projectId: String? = nil,
        expertOfferId: String? = nil,
        offerTitle: String,
        platform: String = "tiktok",
        language: String = "en",
        publishMode: String = "instant",
        status: String = "pending_approval",
        hook: String,
        caption: String,
        hashtags: String = "#ad #LipslayPartner #LipslayUAE #SalonAtHome",
        trackingUrl: String,
        promoCode: String = "",
        fullCopyText: String? = nil,
        scheduledFor: String = "Ready now",
        estimatedPayoutAed: Double = 35.0
    ) {
        self.id = id
        self.projectId = projectId
        self.expertOfferId = expertOfferId
        self.offerTitle = offerTitle
        self.platform = platform
        self.language = language
        self.publishMode = publishMode
        self.status = status
        self.hook = hook
        self.caption = caption
        self.hashtags = hashtags
        let safeUrl = PartnerURLNormalizer.normalizeShareURL(trackingUrl, offerRef: expertOfferId ?? projectId, partnerCode: promoCode)
        self.trackingUrl = safeUrl
        self.promoCode = promoCode
        if let explicitFull = PartnerURLNormalizer.cleanNonNullString(fullCopyText) {
            self.fullCopyText = explicitFull
        } else {
            self.fullCopyText = Self.composeCompliantFullText(
                hook: hook,
                caption: caption,
                hashtags: hashtags,
                trackingUrl: safeUrl,
                promoCode: promoCode
            )
        }
        self.scheduledFor = scheduledFor
        self.estimatedPayoutAed = estimatedPayoutAed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let titleVal = c.flexString(["offer_title", "offerTitle", "title", "campaign_title"], default: "Lipslay Verified Partner Offer")
        let projVal = c.flexOptionalString(["project_id", "projectId", "project_slug"])
        let expVal = c.flexOptionalString(["expert_offer_id", "expertOfferId", "offer_ref", "offer_id"])
        self.id = c.flexString(["id", "post_id", "autopost_id", "queue_id"], default: UUID().uuidString)
        self.projectId = projVal
        self.expertOfferId = expVal
        self.offerTitle = titleVal
        self.platform = c.flexString(["platform", "channel"], default: "tiktok")
        self.language = c.flexString(["language", "lang"], default: "en")
        self.publishMode = c.flexString(["publish_mode", "publishMode", "mode"], default: "approve")
        self.status = c.flexString(["status", "queue_status", "state"], default: "pending_approval")
        let hookVal = c.flexString(["hook", "viral_hook", "headline"], default: "Booked verified UAE home beauty in 60 seconds ✨")
        let capVal = c.flexString(["caption", "body", "post_caption"], default: "Verified specialists, 48h escrow buyer protection, and instant slot confirmation.")
        let tagsVal = c.flexStringListJoined(["hashtags", "tags"]) ?? "#ad #LipslayPartner #LipslayUAE #SalonAtHome"
        let codeVal = c.flexString(["promo_code", "promoCode", "code", "partner_code"])
        let rawUrl = c.flexOptionalString(["tracking_url", "trackingUrl", "short_url", "share_url"])
        let normalizedUrl = PartnerURLNormalizer.normalizeShareURL(rawUrl, offerRef: expVal ?? projVal, partnerCode: codeVal)

        self.hook = hookVal
        self.caption = capVal
        self.hashtags = tagsVal
        self.trackingUrl = normalizedUrl
        self.promoCode = codeVal

        if let explicitFull = c.flexOptionalString(["full_copy_text", "fullCopyText", "share_text", "copy_text"]) {
            self.fullCopyText = explicitFull
        } else {
            self.fullCopyText = Self.composeCompliantFullText(
                hook: hookVal,
                caption: capVal,
                hashtags: tagsVal,
                trackingUrl: normalizedUrl,
                promoCode: codeVal
            )
        }
        self.scheduledFor = c.flexString(["scheduled_for", "scheduledFor", "scheduled_at_human", "scheduled_at"], default: "Today")
        self.estimatedPayoutAed = c.flexDouble(["estimated_payout_aed", "estimatedPayoutAed", "est_earning_aed", "commission_aed"], default: 35.0)
    }
}

struct WinningProductRadarItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var offerRef: String
    var projectId: String?
    var expertOfferId: String?
    var title: String
    var category: String
    var trendBadge: String
    var conversionRatePct: Double
    var avgCommissionAed: Double
    var recommendedPlatform: String
    var viralHookHint: String

    init(
        id: String,
        offerRef: String,
        projectId: String? = nil,
        expertOfferId: String? = nil,
        title: String,
        category: String,
        trendBadge: String,
        conversionRatePct: Double,
        avgCommissionAed: Double,
        recommendedPlatform: String = "tiktok",
        viralHookHint: String
    ) {
        self.id = id
        self.offerRef = offerRef
        self.projectId = projectId
        self.expertOfferId = expertOfferId
        self.title = title
        self.category = category
        self.trendBadge = trendBadge
        self.conversionRatePct = conversionRatePct
        self.avgCommissionAed = avgCommissionAed
        self.recommendedPlatform = recommendedPlatform
        self.viralHookHint = viralHookHint
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let titleVal = c.flexString(["title", "name", "offer_title"], default: "Lipslay Salon-at-Home VIP")
        let refVal = c.flexString(["offer_ref", "offerRef", "offer_id", "id"], default: "proj:lipslay-beauty-spa")
        self.id = c.flexString(["id", "radar_id", "offer_ref"], default: refVal)
        self.offerRef = refVal
        self.projectId = c.flexOptionalString(["project_id", "projectId", "project_slug"])
        self.expertOfferId = c.flexOptionalString(["expert_offer_id", "expertOfferId", "offer_ref"])
        self.title = titleVal
        self.category = c.flexString(["category", "vertical"], default: "Beauty & Spa")
        self.trendBadge = c.flexString(["trend_badge", "trendBadge", "velocity_badge", "badge"], default: "🔥 High Reel Conversion")
        self.conversionRatePct = c.flexDouble(["conversion_rate_pct", "conversionRatePct", "cvr_pct", "conversion_rate"], default: 6.4)
        self.avgCommissionAed = c.flexDouble(["avg_commission_aed", "avgCommissionAed", "est_earning_aed", "payout_aed"], default: 42.0)
        self.recommendedPlatform = c.flexString(["recommended_platform", "recommendedPlatform", "best_platform"], default: "tiktok")
        self.viralHookHint = c.flexString(["viral_hook_hint", "viralHookHint", "hook", "reel_hook"], default: "POV: When the salon comes to your villa in 45 minutes ✨")
    }
}

struct SocialAutoPostDashboardResponse: Codable, Sendable, Equatable {
    var accounts: [ConnectedSocialAccount]
    var queue: [AutoPostQueueItem]
    var winningRadar: [WinningProductRadarItem]
    var dailyCapPerPlatform: Int
    var complianceDisclosureTag: String

    init(
        accounts: [ConnectedSocialAccount] = [],
        queue: [AutoPostQueueItem] = [],
        winningRadar: [WinningProductRadarItem] = [],
        dailyCapPerPlatform: Int = 2,
        complianceDisclosureTag: String = "#ad #LipslayPartner"
    ) {
        self.accounts = accounts
        self.queue = queue
        self.winningRadar = winningRadar
        self.dailyCapPerPlatform = dailyCapPerPlatform
        self.complianceDisclosureTag = complianceDisclosureTag
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        let accs = c.flexArray(["accounts", "social_accounts", "connected_accounts"], of: ConnectedSocialAccount.self)
        self.accounts = !accs.isEmpty
            ? accs
            : root.flexArray(["accounts", "social_accounts", "connected_accounts"], of: ConnectedSocialAccount.self)

        let q = c.flexArray(["queue", "autopost_queue", "scheduled_posts", "items"], of: AutoPostQueueItem.self)
        self.queue = !q.isEmpty
            ? q
            : root.flexArray(["queue", "autopost_queue", "scheduled_posts", "items"], of: AutoPostQueueItem.self)

        let radar = c.flexArray(["winning_radar", "winningRadar", "radar", "trending_offers", "winning_products"], of: WinningProductRadarItem.self)
        self.winningRadar = !radar.isEmpty
            ? radar
            : root.flexArray(["winning_radar", "winningRadar", "radar", "trending_offers"], of: WinningProductRadarItem.self)

        self.dailyCapPerPlatform = min(2, max(1, c.flexInt(["daily_cap_per_platform", "dailyCapPerPlatform", "max_posts_per_day"], default: 2)))
        self.complianceDisclosureTag = c.flexString(["compliance_disclosure_tag", "disclosure_tag"], default: "#ad #LipslayPartner")
    }
}

struct SocialOAuthUrlRequest: Codable, Sendable {
    var platform: String
    var mobileRedirect: String = "lipslaypartner://oauth-callback"

    enum CodingKeys: String, CodingKey {
        case platform
        case mobileRedirect = "mobile_redirect"
    }
}

struct SocialOAuthUrlResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var platform: String
    var oauthAppConfigured: Bool
    var authUrl: String?
    var state: String?
    var message: String

    var oauthUrl: String {
        authUrl ?? ""
    }

    static func isPlaceholderOrUnconfiguredUrl(_ raw: String?) -> Bool {
        guard let clean = PartnerURLNormalizer.cleanNonNullString(raw) else {
            return true
        }
        let lower = clean.lowercased()
        if !lower.hasPrefix("https://") && !lower.hasPrefix("http://") {
            return true
        }
        if lower.contains("client_id=&")
            || lower.hasSuffix("client_id=")
            || lower.contains("client_key=&")
            || lower.hasSuffix("client_key=")
            || lower.contains("your_client_id")
            || lower.contains("placeholder")
            || lower.contains("example.com")
            || lower.contains("unconfigured")
            || lower.contains("oauth_unavailable")
            || lower.contains("/partner-hub") {
            return true
        }
        return false
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        self.platform = c.flexString(["platform", "provider"], default: "tiktok")
        let rawAuthUrl = c.flexOptionalString(["auth_url", "authUrl", "oauth_url", "oauthUrl", "url", "redirect_url"])
            ?? root.flexOptionalString(["auth_url", "oauth_url", "url"])
        let cleanedUrl: String?
        if let rawAuthUrl {
            let sanitized = PartnerHubApiClient.sanitizePublicUrl(rawAuthUrl)
            cleanedUrl = sanitized.isEmpty ? nil : sanitized
        } else {
            cleanedUrl = nil
        }

        let explicitConfiguredKeys = ["oauth_app_configured", "oauthAppConfigured", "app_configured", "is_configured", "configured"]
        let hasExplicitFlag = explicitConfiguredKeys.contains { c.contains(AnyCodingKey($0)) || root.contains(AnyCodingKey($0)) }
        let explicitConfigured = c.flexBool(
            explicitConfiguredKeys,
            default: root.flexBool(explicitConfiguredKeys, default: true)
        )
        let urlLooksReal = !Self.isPlaceholderOrUnconfiguredUrl(cleanedUrl)
        self.oauthAppConfigured = (hasExplicitFlag ? explicitConfigured : true) && urlLooksReal
        self.authUrl = self.oauthAppConfigured ? cleanedUrl : nil

        self.state = c.flexOptionalString(["state", "oauth_state"])
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Enter your @handle in Quick-Connect below or use 1-Tap Native Share.")
            : topMsg
    }
}

struct ConnectSocialAccountRequest: Codable, Sendable {
    var platform: String
    var handle: String
    var accountType: String
    var autopilotEnabled: Bool
    var approvalMode: String
    var postsPerDay: Int
    var preferredCategories: [String]
    var commentDmEnabled: Bool
    var commentDmKeyword: String

    enum CodingKeys: String, CodingKey {
        case platform
        case handle
        case accountType = "account_type"
        case autopilotEnabled = "autopilot_enabled"
        case approvalMode = "approval_mode"
        case postsPerDay = "posts_per_day"
        case preferredCategories = "preferred_categories"
        case commentDmEnabled = "comment_dm_enabled"
        case commentDmKeyword = "comment_dm_keyword"
    }
}

struct SocialAccountSettingsRequest: Codable, Sendable {
    var handle: String
    var accountType: String
    var autopilotEnabled: Bool
    var approvalMode: String
    var postsPerDay: Int
    var preferredCategories: [String]
    var commentDmEnabled: Bool
    var commentDmKeyword: String

    enum CodingKeys: String, CodingKey {
        case handle
        case accountType = "account_type"
        case autopilotEnabled = "autopilot_enabled"
        case approvalMode = "approval_mode"
        case postsPerDay = "posts_per_day"
        case preferredCategories = "preferred_categories"
        case commentDmEnabled = "comment_dm_enabled"
        case commentDmKeyword = "comment_dm_keyword"
    }
}

struct ConnectSocialAccountResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var account: ConnectedSocialAccount?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Social account settings saved!")
            : topMsg

        if let acc = try? c.decodeIfPresent(ConnectedSocialAccount.self, forKey: AnyCodingKey("account")) {
            self.account = acc
        } else if let rootAcc = try? root.decodeIfPresent(ConnectedSocialAccount.self, forKey: AnyCodingKey("account")) {
            self.account = rootAcc
        } else if let socialAcc = try? c.decodeIfPresent(ConnectedSocialAccount.self, forKey: AnyCodingKey("social_account")) {
            self.account = socialAcc
        } else if c.contains(AnyCodingKey("platform")) {
            self.account = try? ConnectedSocialAccount(from: decoder)
        } else {
            self.account = nil
        }
    }
}

struct GenerateAutoPostRequest: Codable, Sendable {
    var projectId: String?
    var expertOfferId: String?
    var platform: String
    var language: String
    var publishMode: String

    enum CodingKeys: String, CodingKey {
        case projectId = "project_id"
        case expertOfferId = "expert_offer_id"
        case platform
        case language
        case publishMode = "publish_mode"
    }
}

struct GenerateAutoPostResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var item: AutoPostQueueItem

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Localized social post generated & copied!")
            : topMsg

        if let nested = try? c.decodeIfPresent(AutoPostQueueItem.self, forKey: AnyCodingKey("post")) {
            self.item = nested
        } else if let nestedItem = try? c.decodeIfPresent(AutoPostQueueItem.self, forKey: AnyCodingKey("item")) {
            self.item = nestedItem
        } else if let nestedAuto = try? c.decodeIfPresent(AutoPostQueueItem.self, forKey: AnyCodingKey("autopost")) {
            self.item = nestedAuto
        } else if let rootPost = try? root.decodeIfPresent(AutoPostQueueItem.self, forKey: AnyCodingKey("post")) {
            self.item = rootPost
        } else {
            // Decode directly from data/root container fields (`hook`, `caption`, `full_copy_text`, `tracking_url`, etc.)
            let hookVal = c.flexString(["hook", "viral_hook", "headline"], default: "Booked verified UAE salon-at-home in 60 seconds ✨")
            let capVal = c.flexString(["caption", "body"], default: "Tap my verified link to book top specialists at home with 48h escrow protection.")
            let tagsVal = c.flexStringListJoined(["hashtags", "tags"]) ?? "#ad #LipslayPartner #LipslayUAE"
            let codeVal = c.flexString(["promo_code", "code", "partner_code"])
            let urlVal = c.flexString(["tracking_url", "short_url", "share_url"], default: "https://lipslay.ae/partner-hub/r/PARTNER")
            let fullVal = c.flexOptionalString(["full_copy_text", "fullCopyText", "share_text"])
            self.item = AutoPostQueueItem(
                id: c.flexString(["id", "autopost_id"], default: UUID().uuidString),
                projectId: c.flexOptionalString(["project_id"]),
                expertOfferId: c.flexOptionalString(["expert_offer_id", "offer_ref"]),
                offerTitle: c.flexString(["offer_title", "title"], default: "Lipslay Partner Offer"),
                platform: c.flexString(["platform"], default: "tiktok"),
                language: c.flexString(["language", "lang"], default: "en"),
                publishMode: c.flexString(["publish_mode"], default: "instant"),
                status: c.flexString(["status"], default: "ready"),
                hook: hookVal,
                caption: capVal,
                hashtags: tagsVal,
                trackingUrl: urlVal,
                promoCode: codeVal,
                fullCopyText: fullVal
            )
        }
    }
}

struct AutoPostQueueActionRequest: Codable, Sendable {
    var action: String
}

struct AutoPostQueueActionResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var item: AutoPostQueueItem?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Queue action applied!")
            : topMsg

        if let nested = try? c.decodeIfPresent(AutoPostQueueItem.self, forKey: AnyCodingKey("item")) {
            self.item = nested
        } else if let nestedPost = try? c.decodeIfPresent(AutoPostQueueItem.self, forKey: AnyCodingKey("post")) {
            self.item = nestedPost
        } else {
            self.item = nil
        }
    }
}

// MARK: - 11. 12-Tool Creator Marketing Arsenal (`Toolkit`: Bio-Shop, Promo Code, AI Script & QR Standee)

struct BioShopProfile: Codable, Sendable, Equatable {
    var handle: String
    var displayName: String
    var headline: String
    var bioText: String
    var theme: String
    var whatsappCtaEnabled: Bool
    var publicUrl: String
    var featuredOffersCount: Int
    var totalViews: Int

    var cleanHandle: String {
        let stripped = handle
            .replacingOccurrences(of: "@", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return stripped.isEmpty ? "creator" : stripped
    }

    var resolvedBioShopUrl: String {
        if let valid = PartnerURLNormalizer.cleanNonNullString(publicUrl) {
            let sanitized = PartnerHubApiClient.sanitizePublicUrl(valid)
            #if DEBUG
            if sanitized.lowercased().hasPrefix("https://") || sanitized.lowercased().hasPrefix("http://") {
                return sanitized
            }
            #else
            if sanitized.lowercased().hasPrefix("https://") {
                return sanitized
            }
            #endif
        }
        return "\(PartnerURLNormalizer.defaultOrigin)/partner-hub/u/\(cleanHandle)"
    }

    init(
        handle: String = "",
        displayName: String = "",
        headline: String = "Verified Lipslay Beauty & Lifestyle Curator",
        bioText: String = "Book my favorite at-home salon specialists, bridal artists & GCC beauty picks with 48h escrow protection.",
        theme: String = "royal_navy",
        whatsappCtaEnabled: Bool = true,
        publicUrl: String = "",
        featuredOffersCount: Int = 5,
        totalViews: Int = 0
    ) {
        self.handle = handle
        self.displayName = displayName
        self.headline = headline
        self.bioText = bioText
        self.theme = theme
        self.whatsappCtaEnabled = whatsappCtaEnabled
        self.publicUrl = publicUrl
        self.featuredOffersCount = featuredOffersCount
        self.totalViews = totalViews
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let h = c.flexString(["handle", "username", "slug", "bio_handle"])
        self.handle = h
        self.displayName = c.flexString(["display_name", "displayName", "name", "title"])
        self.headline = c.flexString(["headline", "tagline", "subtitle"], default: "Verified Lipslay Beauty & Lifestyle Curator")
        self.bioText = c.flexString(["bio_text", "bioText", "bio", "description"], default: "Book my favorite at-home salon specialists & curated GCC picks.")
        self.theme = c.flexString(["theme", "color_theme", "style"], default: "royal_navy")
        self.whatsappCtaEnabled = c.flexBool(["whatsapp_cta_enabled", "whatsappCtaEnabled", "show_whatsapp"], default: true)
        let cleanSlug = h.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultBioUrl = cleanSlug.isEmpty ? "" : "https://lipslay.ae/partner-hub/u/\(cleanSlug)"
        let rawBioUrl = c.flexString(["public_url", "publicUrl", "bio_url", "share_url"], default: defaultBioUrl)
        let cleanBioUrl = PartnerHubApiClient.sanitizePublicUrl(rawBioUrl)
        self.publicUrl = cleanBioUrl.isEmpty ? defaultBioUrl : cleanBioUrl
        self.featuredOffersCount = max(0, c.flexInt(["featured_offers_count", "featuredOffersCount", "offers_count"], default: 5))
        self.totalViews = max(0, c.flexInt(["total_views", "totalViews", "views", "clicks"], default: 0))
    }
}

struct NamedPromoCodeItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var code: String
    var benefitLabel: String
    var usesCount: Int
    var attributedEarnedAed: Double
    var isActive: Bool

    init(
        id: String = UUID().uuidString,
        code: String,
        benefitLabel: String = "VIP Client Perk + 180-Day Creator Attribution",
        usesCount: Int = 0,
        attributedEarnedAed: Double = 0.0,
        isActive: Bool = true
    ) {
        self.id = id
        self.code = code.uppercased()
        self.benefitLabel = benefitLabel
        self.usesCount = usesCount
        self.attributedEarnedAed = attributedEarnedAed
        self.isActive = isActive
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let resolvedCode = c.flexString(["code", "promo_code", "vanity_code"], default: "PARTNER15").uppercased()
        self.id = c.flexString(["id", "code_id"], default: "code:\(resolvedCode)")
        self.code = resolvedCode
        self.benefitLabel = c.flexString(["benefit_label", "benefitLabel", "description", "discount_label"], default: "VIP Client Perk + 180-Day Creator Attribution")
        self.usesCount = max(0, c.flexInt(["uses_count", "usesCount", "redemptions", "orders_count"], default: 0))
        self.attributedEarnedAed = c.flexDouble(["attributed_earned_aed", "attributedEarnedAed", "earned_aed", "commission_aed"], default: 0.0)
        self.isActive = c.flexBool(["is_active", "isActive", "active"], default: true)
    }
}

struct AiViralScriptResult: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var topic: String
    var platform: String
    var language: String
    var hooks: [String]
    var facelessShots: [String]
    var scriptBody: String
    var captionWithDisclosure: String
    var ctaText: String

    var talkingScript30s: String { scriptBody }
    var facelessOverlaySteps: [String] { facelessShots }
    var captionWithCta: String { captionWithDisclosure }

    init(
        id: String = UUID().uuidString,
        topic: String,
        platform: String,
        language: String,
        hooks: [String],
        facelessShots: [String],
        scriptBody: String,
        captionWithDisclosure: String,
        ctaText: String = "Tap link in bio or comment LINK!"
    ) {
        self.id = id
        self.topic = topic
        self.platform = platform
        self.language = language
        self.hooks = hooks
        self.facelessShots = facelessShots
        self.scriptBody = scriptBody
        self.captionWithDisclosure = captionWithDisclosure
        self.ctaText = ctaText
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.id = c.flexString(["id", "script_id"], default: UUID().uuidString)
        self.topic = c.flexString(["offer_title", "product_title", "topic", "niche", "title"], default: "Dubai Salon at Home")
        self.platform = c.flexString(["platform", "channel"], default: "tiktok")
        self.language = c.flexString(["language", "lang"], default: "en")
        let defaultHooks = [
            "Stop sitting in Dubai traffic for salon appointments — watch how home glam works in 60s ✨",
            "3 reasons UAE brides & busy moms switched to verified salon-at-home specialists!",
            "POV: Your living room turns into a luxury spa in 45 minutes."
        ]
        self.hooks = c.flexStringArray(["hooks", "viral_hooks", "opening_hooks"], default: defaultHooks)
        let defaultShots = [
            "0–3s: Close-up of clean beauty kit arriving at villa/apartment door + bold text hook.",
            "3–10s: Aesthetic brushes, skincare glow, or nail prep hands-only B-roll (zero face needed).",
            "10–18s: Phone screen tapping verified Lipslay specialist slot + promo code checkout.",
            "18–25s: Final glam reveal + 'Link in bio / Comment LINK' callout."
        ]
        let arraySteps = c.flexStringArray(
            ["faceless_overlay_steps", "facelessOverlaySteps", "faceless_shots", "facelessShots", "shot_list", "b_roll_plan", "scenes"],
            default: []
        )
        if !arraySteps.isEmpty {
            self.facelessShots = arraySteps
        } else if let rawStepsText = c.flexOptionalString(["faceless_overlay_steps", "faceless_shots"]) {
            let splitLines = rawStepsText
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            self.facelessShots = splitLines.isEmpty ? defaultShots : splitLines
        } else {
            self.facelessShots = defaultShots
        }

        let talkingArray = c.flexStringArray(["talking_script_30s", "script_lines"], default: [])
        if !talkingArray.isEmpty {
            self.scriptBody = talkingArray.joined(separator: "\n")
        } else {
            self.scriptBody = c.flexString(
                ["talking_script_30s", "talkingScript30s", "script_body", "scriptBody", "voiceover_script", "script", "content"],
                default: "Why spend an hour in traffic when a verified Lipslay specialist comes straight to your home? Choose your exact artist, see real reviews, and book with 48-hour escrow peace of mind. Tap my link in bio or use my code today!"
            )
        }

        self.captionWithDisclosure = c.flexString(
            ["caption_with_cta", "captionWithCta", "caption_with_disclosure", "captionWithDisclosure", "caption"],
            default: "Luxury salon & spa straight to your home across the UAE ✨ Book via my link in bio! #ad #LipslayPartner #LipslayUAE #SalonAtHome"
        )
        self.ctaText = c.flexString(["cta_text", "ctaText", "cta", "whatsapp_status_copy"], default: "Comment LINK or tap my Bio-Shop URL!")
    }
}

struct CreatorArsenalToolItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var number: Int
    var title: String
    var subtitle: String
    var badge: String
    var systemIcon: String
    var actionKey: String
    var readyCopyTemplate: String?

    init(
        id: String,
        number: Int,
        title: String,
        subtitle: String,
        badge: String,
        systemIcon: String,
        actionKey: String,
        readyCopyTemplate: String? = nil
    ) {
        self.id = id
        self.number = number
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.systemIcon = systemIcon
        self.actionKey = actionKey
        self.readyCopyTemplate = readyCopyTemplate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let num = max(1, c.flexInt(["number", "index", "step"], default: 1))
        let titleVal = c.flexString(["title", "name"], default: "Creator Growth Tool")
        self.id = c.flexString(["id", "key", "slug"], default: "tool:\(num)-\(titleVal.lowercased())")
        self.number = num
        self.title = titleVal
        self.subtitle = c.flexString(["subtitle", "description"], default: "Instant creator conversion booster.")
        self.badge = c.flexString(["badge", "tag", "status"], default: "Active")
        self.systemIcon = c.flexString(["system_icon", "icon"], default: "sparkles")
        self.actionKey = c.flexString(["action_key", "actionKey", "key"], default: "copy")
        self.readyCopyTemplate = c.flexOptionalString(["ready_copy_template", "template", "copy_text"])
    }
}

struct CreatorQrStandeeInfo: Codable, Sendable, Equatable {
    var standeeUrl: String
    var bioShopUrl: String
    var promoCode: String?

    init(
        standeeUrl: String = "https://lipslay.ae/partner-hub/qr-standee",
        bioShopUrl: String = "",
        promoCode: String? = nil
    ) {
        self.standeeUrl = PartnerHubApiClient.sanitizePublicUrl(standeeUrl)
        self.bioShopUrl = bioShopUrl.isEmpty ? "" : PartnerHubApiClient.sanitizePublicUrl(bioShopUrl)
        self.promoCode = promoCode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let rawStandee = c.flexString(["standee_url", "standeeUrl", "qr_url", "url"], default: "https://lipslay.ae/partner-hub/qr-standee")
        self.standeeUrl = PartnerHubApiClient.sanitizePublicUrl(rawStandee)
        let rawBio = c.flexString(["bio_shop_url", "bioShopUrl", "target_url", "public_url"])
        self.bioShopUrl = rawBio.isEmpty ? "" : PartnerHubApiClient.sanitizePublicUrl(rawBio)
        self.promoCode = PartnerURLNormalizer.cleanNonNullString(c.flexOptionalString(["promo_code", "promoCode", "code"]))
    }
}

struct CreatorToolkitResponse: Codable, Sendable, Equatable {
    var bioProfile: BioShopProfile
    var promoCodes: [NamedPromoCodeItem]
    var recentScripts: [AiViralScriptResult]
    var arsenalTools: [CreatorArsenalToolItem]
    var standeeUrl: String
    var qrStandee: CreatorQrStandeeInfo

    init(
        bioProfile: BioShopProfile = BioShopProfile(),
        promoCodes: [NamedPromoCodeItem] = [],
        recentScripts: [AiViralScriptResult] = [],
        arsenalTools: [CreatorArsenalToolItem] = [],
        standeeUrl: String = "",
        qrStandee: CreatorQrStandeeInfo = CreatorQrStandeeInfo()
    ) {
        self.bioProfile = bioProfile
        self.promoCodes = promoCodes
        self.recentScripts = recentScripts
        self.arsenalTools = arsenalTools
        self.standeeUrl = standeeUrl
        self.qrStandee = qrStandee
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        if let bio = try? c.decodeIfPresent(BioShopProfile.self, forKey: AnyCodingKey("bio_profile")) {
            self.bioProfile = bio
        } else if let bioCamel = try? c.decodeIfPresent(BioShopProfile.self, forKey: AnyCodingKey("bioProfile")) {
            self.bioProfile = bioCamel
        } else if let rootBio = try? root.decodeIfPresent(BioShopProfile.self, forKey: AnyCodingKey("bio_profile")) {
            self.bioProfile = rootBio
        } else {
            self.bioProfile = BioShopProfile()
        }

        var codes = c.flexArray(["promo_codes", "promoCodes", "codes"], of: NamedPromoCodeItem.self)
        if codes.isEmpty {
            codes = root.flexArray(["promo_codes", "promoCodes"], of: NamedPromoCodeItem.self)
        }
        if codes.isEmpty, let namedNode = c.nestedObject("named_promo_code") ?? root.nestedObject("named_promo_code") {
            let singleCode = namedNode.flexString(["code", "promo_code"])
            let isConfigured = namedNode.flexBool(["is_configured", "isConfigured"], default: !singleCode.isEmpty)
            if isConfigured && !singleCode.isEmpty {
                let discPct = namedNode.flexInt(["customer_discount_pct"], default: 10)
                let splitPct = namedNode.flexInt(["creator_cpa_split_pct"], default: 80)
                codes = [
                    NamedPromoCodeItem(
                        code: singleCode,
                        benefitLabel: "\(discPct)% Client Perk + \(splitPct)% Creator Commission"
                    )
                ]
            }
        }
        self.promoCodes = codes

        var scripts = c.flexArray(["recent_scripts", "recentScripts", "scripts", "ai_scripts"], of: AiViralScriptResult.self)
        if scripts.isEmpty {
            scripts = root.flexArray(["recent_scripts", "scripts"], of: AiViralScriptResult.self)
        }
        if scripts.isEmpty,
           let defaultPack = (try? c.decodeIfPresent(AiViralScriptResult.self, forKey: AnyCodingKey("default_script_pack")))
            ?? (try? root.decodeIfPresent(AiViralScriptResult.self, forKey: AnyCodingKey("default_script_pack"))) {
            scripts = [defaultPack]
        }
        self.recentScripts = scripts

        let tools = c.flexArray(["arsenal_tools", "arsenalTools", "tools"], of: CreatorArsenalToolItem.self)
        self.arsenalTools = !tools.isEmpty
            ? tools
            : root.flexArray(["arsenal_tools", "tools"], of: CreatorArsenalToolItem.self)

        if let standeeObj = (try? c.decodeIfPresent(CreatorQrStandeeInfo.self, forKey: AnyCodingKey("qr_standee")))
            ?? (try? root.decodeIfPresent(CreatorQrStandeeInfo.self, forKey: AnyCodingKey("qr_standee"))) {
            self.qrStandee = standeeObj
            let resolvedTarget = !standeeObj.bioShopUrl.isEmpty ? standeeObj.bioShopUrl : standeeObj.standeeUrl
            self.standeeUrl = resolvedTarget.isEmpty ? self.bioProfile.resolvedBioShopUrl : resolvedTarget
        } else {
            let flatStandee = c.flexString(["qr_standee", "qr_standee_url", "standee_url", "standeeUrl", "qr_url"], default: self.bioProfile.resolvedBioShopUrl)
            let cleanFlat = PartnerHubApiClient.sanitizePublicUrl(flatStandee)
            self.standeeUrl = cleanFlat.isEmpty ? self.bioProfile.resolvedBioShopUrl : cleanFlat
            self.qrStandee = CreatorQrStandeeInfo(
                standeeUrl: self.standeeUrl,
                bioShopUrl: self.bioProfile.resolvedBioShopUrl,
                promoCode: self.promoCodes.first?.code
            )
        }
    }
}

struct SaveBioProfileRequest: Codable, Sendable {
    var handle: String
    var displayName: String
    var headline: String
    var bioText: String
    var theme: String
    var whatsappCtaEnabled: Bool

    enum CodingKeys: String, CodingKey {
        case handle
        case displayName = "display_name"
        case headline
        case bioText = "bio_text"
        case theme
        case whatsappCtaEnabled = "whatsapp_cta_enabled"
    }
}

struct SaveBioProfileResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var bioProfile: BioShopProfile?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Link-in-Bio Mini-Shop published!")
            : topMsg

        if let bio = try? c.decodeIfPresent(BioShopProfile.self, forKey: AnyCodingKey("bio_profile")) {
            self.bioProfile = bio
        } else if let bioCamel = try? c.decodeIfPresent(BioShopProfile.self, forKey: AnyCodingKey("bioProfile")) {
            self.bioProfile = bioCamel
        } else if c.contains(AnyCodingKey("handle")) {
            self.bioProfile = try? BioShopProfile(from: decoder)
        } else {
            self.bioProfile = nil
        }
    }
}

struct CreatePromoCodeRequest: Codable, Sendable {
    var code: String
}

struct CreatePromoCodeResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var promoCode: NamedPromoCodeItem?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Named Promo Code activated!")
            : topMsg

        if let item = try? c.decodeIfPresent(NamedPromoCodeItem.self, forKey: AnyCodingKey("promo_code")) {
            self.promoCode = item
        } else if let itemCamel = try? c.decodeIfPresent(NamedPromoCodeItem.self, forKey: AnyCodingKey("promoCode")) {
            self.promoCode = itemCamel
        } else if let rawCode = c.flexOptionalString(["code"]) {
            self.promoCode = NamedPromoCodeItem(code: rawCode)
        } else {
            self.promoCode = nil
        }
    }
}

struct GenerateAiScriptRequest: Codable, Sendable {
    var topic: String
    var platform: String
    var language: String
}

struct GenerateAiScriptResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var script: AiViralScriptResult

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Viral hook & faceless Reel script ready!")
            : topMsg

        if let s = try? c.decodeIfPresent(AiViralScriptResult.self, forKey: AnyCodingKey("script")) {
            self.script = s
        } else if let rootS = try? root.decodeIfPresent(AiViralScriptResult.self, forKey: AnyCodingKey("script")) {
            self.script = rootS
        } else {
            self.script = (try? AiViralScriptResult(from: decoder)) ?? AiViralScriptResult(
                topic: c.flexString(["topic"], default: "UAE Home Salon Glam"),
                platform: c.flexString(["platform"], default: "tiktok"),
                language: c.flexString(["language"], default: "en"),
                hooks: c.flexStringArray(["hooks", "viral_hooks"], default: [
                    "Stop scrolling if you live in Dubai or Sharjah — home salon game changer ✨",
                    "How I book verified beauty specialists at home in 60 seconds!",
                    "Faceless creator tip: show the glam result + drop your code in bio."
                ]),
                facelessShots: c.flexStringArray(["faceless_shots", "shot_list"], default: [
                    "0–3s: Aesthetic vanity / kit setup with bold text hook.",
                    "3–12s: Close-up hands-only beauty prep + smooth transition.",
                    "12–20s: Lipslay app specialist profile & promo code screen.",
                    "20–25s: Final look + 'Tap Bio Link' callout."
                ]),
                scriptBody: c.flexString(["script_body", "script", "voiceover_script"], default: "Skip salon traffic! Book top-rated verified specialists straight to your home on Lipslay with 48-hour escrow protection. Tap my bio link or use my code!"),
                captionWithDisclosure: c.flexString(["caption_with_disclosure", "caption"], default: "Verified at-home glam across the UAE ✨ Link in bio! #ad #LipslayPartner #LipslayUAE")
            )
        }
    }
}

// MARK: - 12. 5-Layer Creator Training Academy & 24/7 Multilingual AI Coach (`ur | ar | en | tl`)

struct AcademyChecklistStep: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var stepNumber: Int
    var title: String
    var subtitle: String
    var isCompleted: Bool
    var ctaLabel: String
    var targetAction: String

    init(
        id: String,
        stepNumber: Int,
        title: String,
        subtitle: String,
        isCompleted: Bool = false,
        ctaLabel: String,
        targetAction: String
    ) {
        self.id = id
        self.stepNumber = stepNumber
        self.title = title
        self.subtitle = subtitle
        self.isCompleted = isCompleted
        self.ctaLabel = ctaLabel
        self.targetAction = targetAction
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let num = max(1, c.flexInt(["step_number", "stepNumber", "step", "index"], default: 1))
        self.id = c.flexString(["id", "key", "slug"], default: "step-\(num)")
        self.stepNumber = num
        self.title = c.flexString(["title", "label", "name"], default: "Quick-Start Step \(num)")
        self.subtitle = c.flexString(["subtitle", "description"], default: "")
        self.isCompleted = c.flexBool(["is_completed", "isCompleted", "completed", "done"], default: false)
        self.ctaLabel = c.flexString(["cta_label", "ctaLabel", "button_label"], default: "Open")
        self.targetAction = c.flexString(["target_action", "targetAction", "action"], default: "autopost")
    }
}

struct AcademyLesson: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var number: Int
    var title: String
    var durationLabel: String
    var summary: String
    var keyPoints: [String]
    var proTip: String
    var isCompleted: Bool

    init(
        id: String,
        number: Int,
        title: String,
        durationLabel: String = "60s",
        summary: String,
        keyPoints: [String],
        proTip: String,
        isCompleted: Bool = false
    ) {
        self.id = id
        self.number = number
        self.title = title
        self.durationLabel = durationLabel
        self.summary = summary
        self.keyPoints = keyPoints
        self.proTip = proTip
        self.isCompleted = isCompleted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let num = max(1, c.flexInt(["number", "index", "order"], default: 1))
        self.id = c.flexString(["id", "lesson_id", "slug"], default: "lesson-\(num)")
        self.number = num
        self.title = c.flexString(["title", "name"], default: "60s Creator Lesson \(num)")
        self.durationLabel = c.flexString(["duration_label", "durationLabel", "duration"], default: "60s")
        self.summary = c.flexString(["summary", "body", "content", "description"], default: "")
        self.keyPoints = c.flexStringArray(["key_points", "keyPoints", "bullets", "takeaways"], default: [])
        self.proTip = c.flexString(["pro_tip", "proTip", "action_tip", "tip"], default: "")
        self.isCompleted = c.flexBool(["is_completed", "isCompleted", "completed"], default: false)
    }
}

struct AcademyQuizQuestion: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var number: Int
    var question: String
    var options: [String]
    var correctIndex: Int
    var explanation: String

    init(
        id: String,
        number: Int,
        question: String,
        options: [String],
        correctIndex: Int,
        explanation: String
    ) {
        self.id = id
        self.number = number
        self.question = question
        self.options = options
        self.correctIndex = correctIndex
        self.explanation = explanation
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let num = max(1, c.flexInt(["number", "index"], default: 1))
        self.id = c.flexString(["id", "question_id"], default: "q\(num)")
        self.number = num
        self.question = c.flexString(["question", "prompt", "title"], default: "")
        self.options = c.flexStringArray(["options", "choices", "answers"], default: [])
        self.correctIndex = max(0, c.flexInt(["correct_index", "correctIndex", "answer_index"], default: 0))
        self.explanation = c.flexString(["explanation", "hint", "reason"], default: "")
    }
}

struct AcademyPlaybook: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var title: String
    var channelBadge: String
    var scenario: String
    var copyPasteScript: String

    init(
        id: String,
        title: String,
        channelBadge: String,
        scenario: String,
        copyPasteScript: String
    ) {
        self.id = id
        self.title = title
        self.channelBadge = channelBadge
        self.scenario = scenario
        self.copyPasteScript = copyPasteScript
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let titleVal = c.flexString(["title", "name"], default: "Creator Playbook")
        self.id = c.flexString(["id", "slug"], default: "pb:\(titleVal.lowercased())")
        self.title = titleVal
        self.channelBadge = c.flexString(["channel_badge", "channelBadge", "channel", "platform"], default: "WhatsApp & IG")
        self.scenario = c.flexString(["scenario", "subtitle", "description"], default: "")
        self.copyPasteScript = c.flexString(["copy_paste_script", "copyPasteScript", "script", "template", "body"], default: "")
    }
}

struct IgCreatorTroubleshooterStep: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String { "ig-step-\(stepNumber)" }
    var stepNumber: Int
    var title: String
    var instruction: String
    var systemIcon: String

    init(stepNumber: Int, title: String, instruction: String, systemIcon: String) {
        self.stepNumber = stepNumber
        self.title = title
        self.instruction = instruction
        self.systemIcon = systemIcon
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        self.stepNumber = max(1, c.flexInt(["step_number", "stepNumber", "step"], default: 1))
        self.title = c.flexString(["title", "heading"], default: "Switch to Creator Profile")
        self.instruction = c.flexString(["instruction", "body", "description"], default: "")
        self.systemIcon = c.flexString(["system_icon", "icon"], default: "person.badge.shield.checkmark.fill")
    }
}

struct CreatorAcademyResponse: Codable, Sendable, Equatable {
    var language: String
    var completionPct: Int
    var isCertifiedCreator: Bool
    var checklist: [AcademyChecklistStep]
    var completedLessonIds: [String]
    var lessons: [AcademyLesson]
    var quizQuestions: [AcademyQuizQuestion]
    var playbooks: [AcademyPlaybook]
    var igTroubleshooterSteps: [IgCreatorTroubleshooterStep]

    init(
        language: String = "en",
        completionPct: Int = 0,
        isCertifiedCreator: Bool = false,
        checklist: [AcademyChecklistStep] = [],
        completedLessonIds: [String] = [],
        lessons: [AcademyLesson] = [],
        quizQuestions: [AcademyQuizQuestion] = [],
        playbooks: [AcademyPlaybook] = [],
        igTroubleshooterSteps: [IgCreatorTroubleshooterStep] = []
    ) {
        self.language = language
        self.completionPct = min(100, max(0, completionPct))
        self.isCertifiedCreator = isCertifiedCreator
        self.checklist = checklist
        self.completedLessonIds = completedLessonIds
        self.lessons = lessons
        self.quizQuestions = quizQuestions
        self.playbooks = playbooks
        self.igTroubleshooterSteps = igTroubleshooterSteps
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        self.language = c.flexString(["language", "lang"], default: "en")
        self.completionPct = min(100, max(0, c.flexInt(["completion_pct", "completionPct", "progress_pct", "progress"], default: 0)))
        self.isCertifiedCreator = c.flexBool(["is_certified_creator", "isCertifiedCreator", "certified", "quiz_passed"], default: false)
        self.checklist = c.flexArray(["checklist", "quick_start_checklist", "steps"], of: AcademyChecklistStep.self)
        self.completedLessonIds = c.flexStringArray(["completed_lesson_ids", "completedLessonIds", "completed_lessons"], default: [])
        self.lessons = c.flexArray(["lessons", "courses", "modules"], of: AcademyLesson.self)
        self.quizQuestions = c.flexArray(["quiz_questions", "quizQuestions", "quiz"], of: AcademyQuizQuestion.self)
        self.playbooks = c.flexArray(["playbooks", "templates", "copy_playbooks"], of: AcademyPlaybook.self)
        self.igTroubleshooterSteps = c.flexArray(["ig_troubleshooter", "igTroubleshooterSteps", "troubleshooter"], of: IgCreatorTroubleshooterStep.self)
    }
}

struct SaveAcademyProgressRequest: Codable, Sendable {
    var lessonId: String?
    var quizAnswers: [Int]?

    enum CodingKeys: String, CodingKey {
        case lessonId = "lesson_id"
        case quizAnswers = "quiz_answers"
    }
}

struct SaveAcademyProgressResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var completionPct: Int?
    var isCertifiedCreator: Bool?
    var scorePct: Int?
    var completedLessonIds: [String]

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Academy progress updated!")
            : topMsg
        let pct = c.flexInt(["completion_pct", "completionPct", "progress_pct"], default: -1)
        self.completionPct = pct >= 0 ? min(100, pct) : nil
        if c.contains(AnyCodingKey("is_certified_creator")) || c.contains(AnyCodingKey("certified")) || c.contains(AnyCodingKey("passed")) {
            self.isCertifiedCreator = c.flexBool(["is_certified_creator", "certified", "passed"], default: false)
        } else {
            self.isCertifiedCreator = nil
        }
        let sc = c.flexInt(["score_pct", "scorePct", "score"], default: -1)
        self.scorePct = sc >= 0 ? sc : nil
        self.completedLessonIds = c.flexStringArray(["completed_lesson_ids", "completedLessonIds"], default: [])
    }
}

struct AiCoachChatTurn: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var isUser: Bool
    var message: String
    var suggestedPrompts: [String]
    var createdAt: String

    init(
        id: String = UUID().uuidString,
        isUser: Bool,
        message: String,
        suggestedPrompts: [String] = [],
        createdAt: String = "Just now"
    ) {
        self.id = id
        self.isUser = isUser
        self.message = message
        self.suggestedPrompts = suggestedPrompts
        self.createdAt = createdAt
    }
}

struct AskAiCoachRequest: Codable, Sendable {
    var question: String
    var language: String
    var screenContext: String

    enum CodingKeys: String, CodingKey {
        case question
        case language
        case screenContext = "screen_context"
    }
}

struct AskAiCoachResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var reply: String
    var suggestedPrompts: [String]

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let ans = c.flexString(["reply", "answer", "response", "message", "coach_reply"])
        self.reply = ans.isEmpty
            ? root.flexString(
                ["reply", "answer", "message"],
                default: "Post a 15–30s vertical Reel showing the salon-at-home booking flow, put your Lipslay Bio-Shop link in your profile, and turn on Comment-to-DM keyword 'LINK' in Auto-Post!"
            )
            : ans
        self.suggestedPrompts = c.flexStringArray(["suggested_prompts", "suggestedPrompts", "follow_ups", "suggestions"], default: [])
    }
}

// MARK: - 13. ⚡ 10-Second Quick Lead Sales (`50%` Half-Commission Assisted Closing + 5-Stage Pizza Tracker)

enum QuickLeadServiceCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case salon = "salon"
    case spa = "spa"
    case nails = "nails"
    case mensSpa = "mens_spa"
    case cleaningAbuDhabi = "cleaning_abudhabi"
    case shop = "shop"
    case hamsafar = "hamsafar"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .salon: return "Salon"
        case .spa: return "Spa"
        case .nails: return "Nails"
        case .mensSpa: return "Men's Spa"
        case .cleaningAbuDhabi: return "Cleaning (Abu Dhabi)"
        case .shop: return "Shop"
        case .hamsafar: return "Hamsafar"
        }
    }

    var systemImage: String {
        switch self {
        case .salon: return "scissors"
        case .spa: return "leaf.fill"
        case .nails: return "sparkles"
        case .mensSpa: return "figure.mind.and.body"
        case .cleaningAbuDhabi: return "bubbles.and.sparkles.fill"
        case .shop: return "bag.fill"
        case .hamsafar: return "heart.circle.fill"
        }
    }

    var defaultProjectId: String {
        switch self {
        case .salon, .spa, .nails, .mensSpa, .cleaningAbuDhabi:
            return "lipslay-beauty-spa"
        case .shop:
            return "lipslay-shop"
        case .hamsafar:
            return "hamsafar"
        }
    }

    var preferredDefaultCity: String? {
        if self == .cleaningAbuDhabi {
            return "Abu Dhabi"
        }
        if self == .hamsafar {
            return "Worldwide"
        }
        return nil
    }

    static func from(_ raw: String) -> QuickLeadServiceCategory {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("clean") { return .cleaningAbuDhabi }
        if lower.contains("men") || lower.contains("groom") || lower.contains("barber") { return .mensSpa }
        if lower.contains("nail") || lower.contains("mani") || lower.contains("pedi") { return .nails }
        if lower.contains("spa") || lower.contains("massage") || lower.contains("hammam") { return .spa }
        if lower.contains("shop") || lower.contains("product") || lower.contains("kit") { return .shop }
        if lower.contains("hamsafar") || lower.contains("matrimon") || lower.contains("rishta") { return .hamsafar }
        return .salon
    }
}

enum QuickLeadPizzaStage: Int, CaseIterable, Identifiable, Sendable {
    case submitted = 1
    case contacted = 2
    case booked = 3
    case completed = 4
    case halfPaid = 5

    var id: Int { rawValue }

    var shortLabel: String {
        switch self {
        case .submitted: return "Submitted"
        case .contacted: return "Contacted"
        case .booked: return "Booked"
        case .completed: return "Completed"
        case .halfPaid: return "50% Paid"
        }
    }

    var systemImage: String {
        switch self {
        case .submitted: return "paperplane.fill"
        case .contacted: return "phone.bubble.fill"
        case .booked: return "calendar.badge.checkmark"
        case .completed: return "checkmark.seal.fill"
        case .halfPaid: return "banknote.fill"
        }
    }

    static func resolveStageIndex(status: String, explicitStage: Int?) -> Int {
        if let explicitStage, (1...5).contains(explicitStage) {
            return explicitStage
        }
        let lower = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("paid") || lower.contains("cleared") || lower.contains("settled") || lower.contains("50%") {
            return 5
        }
        if lower.contains("complet") || lower.contains("delivered") || lower.contains("done") {
            return 4
        }
        if lower.contains("book") || lower.contains("confirm") || lower.contains("scheduled") {
            return 3
        }
        if lower.contains("contact") || lower.contains("call") || lower.contains("chat") || lower.contains("progress") {
            return 2
        }
        return 1
    }
}

/// Deterministic WhatsApp / DM text extractor for `📋 Smart Paste from WhatsApp` (100% on-device privacy-safe).
struct ParsedQuickLeadClipboard: Sendable, Equatable {
    var customerName: String
    var phone: String
    var city: String?
    var category: QuickLeadServiceCategory?
    var notes: String
}

enum SmartQuickLeadClipboardParser {
    static let supportedCities: [String] = [
        "Dubai",
        "Abu Dhabi",
        "Sharjah",
        "Ajman",
        "RAK",
        "Worldwide"
    ]

    /// Masks a phone number for privacy-safe tracker display (e.g. `+971 50 *** **89`).
    static func maskPhone(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("*") {
            return trimmed
        }
        let digits = trimmed.filter(\.isNumber)
        guard digits.count >= 7 else {
            return trimmed.isEmpty ? "+971 5* *** ****" : trimmed
        }
        let suffix2 = String(digits.suffix(2))
        if digits.hasPrefix("971") && digits.count >= 11 {
            let carrier = String(digits.dropFirst(3).prefix(2))
            return "+971 \(carrier) *** **\(suffix2)"
        }
        if digits.hasPrefix("05") && digits.count >= 9 {
            let carrier = String(digits.dropFirst(1).prefix(2))
            return "+971 \(carrier) *** **\(suffix2)"
        }
        let prefix3 = String(digits.prefix(3))
        return "+\(prefix3) ** *** **\(suffix2)"
    }

    static func parse(_ rawText: String) -> ParsedQuickLeadClipboard {
        let cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return ParsedQuickLeadClipboard(customerName: "", phone: "", city: nil, category: nil, notes: "")
        }

        // 1. Extract UAE / GCC / International phone number
        var extractedPhone = ""
        let phonePattern = #"(?:\+|00)?(?:971|966|974|968|973|965|92|91|44|1)[\s\-\.]?\d[\d\s\-\.]{6,12}|05\d[\d\s\-\.]{6,9}"#
        if let regex = try? NSRegularExpression(pattern: phonePattern),
           let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
           let range = Range(match.range, in: cleaned) {
            let rawPhone = String(cleaned[range])
            let digitsOnly = rawPhone.filter(\.isNumber)
            if digitsOnly.hasPrefix("05") && digitsOnly.count == 10 {
                extractedPhone = "+971 " + String(digitsOnly.dropFirst())
            } else if digitsOnly.hasPrefix("00") {
                extractedPhone = "+" + String(digitsOnly.dropFirst(2))
            } else if rawPhone.trimmingCharacters(in: .whitespaces).hasPrefix("+") {
                extractedPhone = rawPhone.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                extractedPhone = "+" + digitsOnly
            }
        }

        // 2. Detect City
        let lower = cleaned.lowercased()
        var detectedCity: String?
        if lower.contains("abu dhabi") || lower.contains("abudhabi") || lower.contains("khalifa city") || lower.contains("reem island") {
            detectedCity = "Abu Dhabi"
        } else if lower.contains("sharjah") || lower.contains("nahda") || lower.contains("majaz") {
            detectedCity = "Sharjah"
        } else if lower.contains("ajman") {
            detectedCity = "Ajman"
        } else if lower.contains("ras al khaimah") || lower.contains("rak") {
            detectedCity = "RAK"
        } else if lower.contains("dubai") || lower.contains("marina") || lower.contains("jvc") || lower.contains("downtown") || lower.contains("business bay") || lower.contains("jumeirah") {
            detectedCity = "Dubai"
        }

        // 3. Detect Service Category
        var detectedCategory: QuickLeadServiceCategory?
        if lower.contains("clean") || lower.contains("maid") {
            detectedCategory = .cleaningAbuDhabi
            if detectedCity == nil { detectedCity = "Abu Dhabi" }
        } else if lower.contains("men") || lower.contains("beard") || lower.contains("gents") {
            detectedCategory = .mensSpa
        } else if lower.contains("nail") || lower.contains("manicure") || lower.contains("pedicure") || lower.contains("gel") {
            detectedCategory = .nails
        } else if lower.contains("massage") || lower.contains("spa") || lower.contains("moroccan") || lower.contains("hammam") {
            detectedCategory = .spa
        } else if lower.contains("hamsafar") || lower.contains("matrimon") || lower.contains("rishta") || lower.contains("marriage") {
            detectedCategory = .hamsafar
        } else if lower.contains("kit") || lower.contains("serum") || lower.contains("shampoo") || lower.contains("shop") {
            detectedCategory = .shop
        } else if lower.contains("hair") || lower.contains("makeup") || lower.contains("bridal") || lower.contains("facial") || lower.contains("salon") || lower.contains("wax") {
            detectedCategory = .salon
        }

        // 4. Extract Name (from `Name: ...`, WhatsApp `[time] Sender:`, or first clean alphabetic phrase)
        var detectedName = ""
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for line in lines {
            if let namePrefixRange = line.range(of: #"^(?:name|customer|client|sister|mrs|ms|mr)\s*[:\-]\s*"#, options: [.regularExpression, .caseInsensitive]) {
                let candidate = String(line[namePrefixRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.count >= 2 && candidate.count <= 40 {
                    detectedName = candidate
                    break
                }
            }
            // WhatsApp export header: `[10:15 AM, 11/11/2026] Ayesha Dubai: Hi I need...`
            if let waMatch = line.range(of: #"\]\s*([^:]{2,32}):"#, options: .regularExpression) {
                let sub = String(line[waMatch])
                    .replacingOccurrences(of: "]", with: "")
                    .replacingOccurrences(of: ":", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !sub.isEmpty && sub.filter(\.isNumber).count < 4 {
                    detectedName = sub
                    break
                }
            }
        }

        if detectedName.isEmpty, let firstLine = lines.first {
            let strippedPhone = firstLine
                .replacingOccurrences(of: extractedPhone, with: "")
                .replacingOccurrences(of: #"[\+\d\-\(\)]{6,}"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            let words = strippedPhone.split(separator: " ")
            if (1...3).contains(words.count) && strippedPhone.count >= 2 && strippedPhone.count <= 30 {
                detectedName = strippedPhone
            }
        }

        return ParsedQuickLeadClipboard(
            customerName: detectedName,
            phone: extractedPhone,
            city: detectedCity,
            category: detectedCategory,
            notes: String(cleaned.prefix(280))
        )
    }
}

struct QuickLeadSummary: Codable, Sendable, Equatable {
    var totalLeads: Int
    var bookedCount: Int
    var escrowHalfCpaAed: Double
    var earnedHalfCpaAed: Double
    var halfCommissionSharePct: Double

    init(
        totalLeads: Int = 0,
        bookedCount: Int = 0,
        escrowHalfCpaAed: Double = 0.0,
        earnedHalfCpaAed: Double = 0.0,
        halfCommissionSharePct: Double = 50.0
    ) {
        self.totalLeads = totalLeads
        self.bookedCount = bookedCount
        self.escrowHalfCpaAed = escrowHalfCpaAed
        self.earnedHalfCpaAed = earnedHalfCpaAed
        self.halfCommissionSharePct = halfCommissionSharePct
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let dataRoot = root.unwrappedDataContainer()
        let c = dataRoot.nestedObject("summary") ?? root.nestedObject("summary") ?? dataRoot

        self.totalLeads = max(0, c.flexInt(["total_leads", "totalLeads", "submitted_count", "leads_count"], default: 0))
        self.bookedCount = max(0, c.flexInt(["booked_count", "bookedCount", "converted_count", "completed_count"], default: 0))
        self.escrowHalfCpaAed = c.flexDouble(["escrow_half_cpa_aed", "escrowHalfCpaAed", "pending_half_cpa_aed", "escrow_aed"], default: 0.0)
        self.earnedHalfCpaAed = c.flexDouble(["earned_half_cpa_aed", "earnedHalfCpaAed", "paid_half_cpa_aed", "earned_aed"], default: 0.0)
        self.halfCommissionSharePct = c.flexDouble(["half_commission_share_pct", "commission_split_pct", "creator_share_pct"], default: 50.0)
    }
}

struct QuickLeadItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var customerName: String
    var maskedPhone: String
    var city: String
    var serviceCategory: String
    var notes: String
    var status: String
    var stageIndex: Int
    var closerStatusLabel: String
    var estimatedHalfCpaAed: Double
    var earnedHalfCpaAed: Double
    var submittedAt: String

    var categoryEnum: QuickLeadServiceCategory {
        QuickLeadServiceCategory.from(serviceCategory)
    }

    init(
        id: String = UUID().uuidString,
        customerName: String,
        maskedPhone: String,
        city: String = "Dubai",
        serviceCategory: String = "salon",
        notes: String = "",
        status: String = "submitted",
        stageIndex: Int = 1,
        closerStatusLabel: String = "Reception Concierge Assigned",
        estimatedHalfCpaAed: Double = 21.0,
        earnedHalfCpaAed: Double = 0.0,
        submittedAt: String = "Just now"
    ) {
        self.id = id
        self.customerName = customerName
        self.maskedPhone = SmartQuickLeadClipboardParser.maskPhone(maskedPhone)
        self.city = city
        self.serviceCategory = serviceCategory
        self.notes = notes
        self.status = status
        self.stageIndex = min(5, max(1, stageIndex))
        self.closerStatusLabel = closerStatusLabel
        self.estimatedHalfCpaAed = estimatedHalfCpaAed
        self.earnedHalfCpaAed = earnedHalfCpaAed
        self.submittedAt = submittedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        self.id = c.flexString(["id", "lead_id", "quick_lead_id", "reference"], default: UUID().uuidString)
        self.customerName = c.flexString(["customer_name", "customerName", "name", "client_name"], default: "VIP Customer")
        let rawPhone = c.flexString(["masked_phone", "maskedPhone", "phone_masked", "phone"], default: "—")
        self.maskedPhone = SmartQuickLeadClipboardParser.maskPhone(rawPhone)
        self.city = c.flexString(["city", "zone", "emirate"], default: "Dubai")
        self.serviceCategory = c.flexString(["service_category", "serviceCategory", "category"], default: "salon")
        self.notes = c.flexString(["notes", "inquiry_notes", "need"])
        let rawStatus = c.flexString(["status", "stage_key", "lead_status"], default: "submitted")
        self.status = rawStatus
        let explicitStage = c.flexOptionalInt(["stage_index", "stageIndex", "pizza_stage", "step"])
        self.stageIndex = QuickLeadPizzaStage.resolveStageIndex(status: rawStatus, explicitStage: explicitStage)
        self.closerStatusLabel = c.flexString(
            ["closer_status_label", "closerStatusLabel", "assigned_to_label", "status_label"],
            default: "Lipslay Reception Closer Active"
        )
        self.estimatedHalfCpaAed = c.flexDouble(["estimated_half_cpa_aed", "estimatedHalfCpaAed", "est_half_cpa_aed", "half_commission_aed"], default: 21.0)
        self.earnedHalfCpaAed = c.flexDouble(["earned_half_cpa_aed", "earnedHalfCpaAed", "credited_aed", "payout_aed"], default: 0.0)
        self.submittedAt = c.flexString(["submitted_at", "submittedAt", "created_at_human", "created_at"], default: "Today")
    }
}

struct QuickLeadsResponse: Codable, Sendable, Equatable {
    var summary: QuickLeadSummary
    var leads: [QuickLeadItem]

    init(summary: QuickLeadSummary = QuickLeadSummary(), leads: [QuickLeadItem] = []) {
        self.summary = summary
        self.leads = leads
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        let list = c.flexArray(["leads", "quick_leads", "items", "data"], of: QuickLeadItem.self)
        let resolvedLeads = !list.isEmpty
            ? list
            : root.flexArray(["leads", "quick_leads", "items"], of: QuickLeadItem.self)
        self.leads = resolvedLeads

        var sum = (try? QuickLeadSummary(from: decoder)) ?? QuickLeadSummary()
        if sum.totalLeads == 0 && !resolvedLeads.isEmpty {
            sum.totalLeads = resolvedLeads.count
            sum.bookedCount = resolvedLeads.filter { $0.stageIndex >= 3 }.count
            sum.escrowHalfCpaAed = resolvedLeads
                .filter { $0.stageIndex == 3 || $0.stageIndex == 4 }
                .reduce(0.0) { $0 + $1.estimatedHalfCpaAed }
            sum.earnedHalfCpaAed = resolvedLeads
                .filter { $0.stageIndex == 5 }
                .reduce(0.0) { $0 + max($1.earnedHalfCpaAed, $1.estimatedHalfCpaAed) }
        }
        self.summary = sum
    }
}

struct SubmitQuickLeadRequest: Codable, Sendable {
    var customerName: String
    var phone: String
    var city: String
    var serviceCategory: String
    var projectId: String?
    var expertOfferId: String?
    var notes: String
    var consentConfirmed: Bool
    var rawPastedText: String?

    enum CodingKeys: String, CodingKey {
        case customerName = "customer_name"
        case phone
        case city
        case serviceCategory = "service_category"
        case projectId = "project_id"
        case expertOfferId = "expert_offer_id"
        case notes
        case consentConfirmed = "consent_confirmed"
        case rawPastedText = "raw_pasted_text"
    }
}

struct SubmitQuickLeadResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var lead: QuickLeadItem?
    var summary: QuickLeadSummary?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Quick Lead received! Lipslay Reception Closer will call & confirm for your 50% commission.")
            : topMsg

        if let obj = try? c.decodeIfPresent(QuickLeadItem.self, forKey: AnyCodingKey("lead")) {
            self.lead = obj
        } else if let obj2 = try? c.decodeIfPresent(QuickLeadItem.self, forKey: AnyCodingKey("quick_lead")) {
            self.lead = obj2
        } else if let rootObj = try? root.decodeIfPresent(QuickLeadItem.self, forKey: AnyCodingKey("lead")) {
            self.lead = rootObj
        } else {
            self.lead = nil
        }

        if c.contains(AnyCodingKey("summary")) || root.contains(AnyCodingKey("summary")) {
            self.summary = try? QuickLeadSummary(from: decoder)
        } else {
            self.summary = nil
        }
    }
}

// MARK: - 14. 💬 ManyChat-Style Viral Comment-to-DM & Live-Comment-to-DM Engine

enum CommentDmChannel: String, Codable, CaseIterable, Identifiable, Sendable {
    case instagram = "instagram"
    case facebook = "facebook"
    case youtubeLive = "youtube_live"
    case tiktok = "tiktok"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .instagram: return "IG Reels & Live"
        case .facebook: return "FB Reels & Live"
        case .youtubeLive: return "YouTube Live"
        case .tiktok: return "TikTok & Live"
        }
    }

    var shortName: String {
        switch self {
        case .instagram: return "Instagram"
        case .facebook: return "Facebook"
        case .youtubeLive: return "YT Live"
        case .tiktok: return "TikTok"
        }
    }

    var systemImage: String {
        switch self {
        case .instagram: return "camera.aperture"
        case .facebook: return "person.2.square.stack.fill"
        case .youtubeLive: return "play.tv.fill"
        case .tiktok: return "play.rectangle.fill"
        }
    }

    static func from(_ raw: String) -> CommentDmChannel {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("face") || lower == "fb" { return .facebook }
        if lower.contains("you") || lower.contains("yt") { return .youtubeLive }
        if lower.contains("tik") { return .tiktok }
        return .instagram
    }
}

struct CommentDmRule: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var name: String
    var platform: String
    var triggerScope: String
    var keywords: [String]
    var publicReplyVariants: [String]
    var dmMessageTemplate: String
    var followFirstGate: Bool
    var followGatePrompt: String
    var autoCaptureQuickLead: Bool
    var offerRef: String?
    var isActive: Bool
    var triggersCount: Int
    var dmsSentCount: Int
    var capturedLeadsCount: Int

    var channelEnum: CommentDmChannel {
        CommentDmChannel.from(platform)
    }

    init(
        id: String = UUID().uuidString,
        name: String,
        platform: String = "instagram",
        triggerScope: String = "reels_posts_and_live",
        keywords: [String] = ["BOOK", "PRICE", "LINK"],
        publicReplyVariants: [String] = [
            "Just sent the verified booking link & VIP code to your DMs! ✨",
            "Check your inbox love — sent you the direct Lipslay slot link! 💌",
            "Sent! Tap the link in your DMs for 48h escrow home booking ✨"
        ],
        dmMessageTemplate: String = "Hi! 👋 Here is the verified Lipslay home booking link + my VIP promo code: https://lipslay.ae/partner-hub/r/PARTNER — or reply with your WhatsApp number & preferred time and our concierge will book it for you! #ad #LipslayPartner",
        followFirstGate: Bool = true,
        followGatePrompt: String = "Tap Follow first so Instagram/TikTok unlocks your VIP promo code & direct booking link! ✨",
        autoCaptureQuickLead: Bool = true,
        offerRef: String? = "proj:lipslay-beauty-spa",
        isActive: Bool = true,
        triggersCount: Int = 0,
        dmsSentCount: Int = 0,
        capturedLeadsCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.triggerScope = triggerScope
        self.keywords = keywords.map { $0.uppercased() }
        self.publicReplyVariants = publicReplyVariants
        self.dmMessageTemplate = dmMessageTemplate
        self.followFirstGate = followFirstGate
        self.followGatePrompt = followGatePrompt
        self.autoCaptureQuickLead = autoCaptureQuickLead
        self.offerRef = offerRef
        self.isActive = isActive
        self.triggersCount = triggersCount
        self.dmsSentCount = dmsSentCount
        self.capturedLeadsCount = capturedLeadsCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let numId = c.flexOptionalInt(["id", "rule_id"])
        self.id = c.flexString(["id", "rule_id"], default: numId.map(String.init) ?? UUID().uuidString)
        self.name = c.flexString(["name", "title", "rule_name"], default: "Viral Comment-to-DM Flow")
        self.platform = c.flexString(["platform", "channel"], default: "instagram")
        self.triggerScope = c.flexString(["trigger_scope", "triggerScope", "scope"], default: "reels_posts_and_live")
        self.keywords = c.flexStringArray(["keywords", "trigger_keywords"], default: ["BOOK", "PRICE", "LINK"]).map { $0.uppercased() }
        self.publicReplyVariants = c.flexStringArray(
            ["public_reply_variants", "publicReplyVariants", "public_replies", "reply_spinner"],
            default: [
                "Sent the verified booking link to your DMs! ✨",
                "Check your inbox — sent you the direct Lipslay link & VIP code! 💌"
            ]
        )
        self.dmMessageTemplate = c.flexString(
            ["dm_message_template", "dmMessageTemplate", "dm_template", "dm_body"],
            default: "Here is your verified Lipslay booking link: https://lipslay.ae/partner-hub/r/PARTNER — or reply with your phone number for assisted booking! #ad #LipslayPartner"
        )
        self.followFirstGate = c.flexBool(["follow_first_gate", "followFirstGate", "require_follow"], default: true)
        self.followGatePrompt = c.flexString(
            ["follow_gate_prompt", "followGatePrompt"],
            default: "Follow my page first to unlock your VIP promo code & instant link! ✨"
        )
        self.autoCaptureQuickLead = c.flexBool(["auto_capture_quick_lead", "autoCaptureQuickLead", "auto_lead_capture"], default: true)
        self.offerRef = c.flexOptionalString(["offer_ref", "offerRef", "offer_id"])
        self.isActive = c.flexBool(["is_active", "isActive", "enabled", "active"], default: true)
        self.triggersCount = max(0, c.flexInt(["triggers_count", "triggersCount", "matched_comments"], default: 0))
        self.dmsSentCount = max(0, c.flexInt(["dms_sent_count", "dmsSentCount", "dms_sent"], default: 0))
        self.capturedLeadsCount = max(0, c.flexInt(["captured_leads_count", "capturedLeadsCount", "quick_leads_captured"], default: 0))
    }
}

struct CommentDmDashboardResponse: Codable, Sendable, Equatable {
    var rules: [CommentDmRule]
    var totalMatchedComments: Int
    var totalDmsDelivered: Int
    var totalAutoQuickLeads: Int

    init(
        rules: [CommentDmRule] = [],
        totalMatchedComments: Int = 0,
        totalDmsDelivered: Int = 0,
        totalAutoQuickLeads: Int = 0
    ) {
        self.rules = rules
        self.totalMatchedComments = totalMatchedComments
        self.totalDmsDelivered = totalDmsDelivered
        self.totalAutoQuickLeads = totalAutoQuickLeads
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let list = c.flexArray(["rules", "automations", "items"], of: CommentDmRule.self)
        self.rules = !list.isEmpty
            ? list
            : root.flexArray(["rules", "automations", "items"], of: CommentDmRule.self)

        let summary = c.nestedObject("summary") ?? c
        self.totalMatchedComments = max(0, summary.flexInt(["total_matched_comments", "matched_comments", "triggers_count"], default: self.rules.reduce(0) { $0 + $1.triggersCount }))
        self.totalDmsDelivered = max(0, summary.flexInt(["total_dms_delivered", "dms_sent", "dms_count"], default: self.rules.reduce(0) { $0 + $1.dmsSentCount }))
        self.totalAutoQuickLeads = max(0, summary.flexInt(["total_auto_quick_leads", "auto_captured_leads", "leads_count"], default: self.rules.reduce(0) { $0 + $1.capturedLeadsCount }))
    }
}

struct CreateCommentDmRuleRequest: Codable, Sendable {
    var name: String
    var platform: String
    var triggerScope: String
    var keywords: [String]
    var publicReplyVariants: [String]
    var dmMessageTemplate: String
    var followFirstGate: Bool
    var followGatePrompt: String
    var autoCaptureQuickLead: Bool
    var offerRef: String?
    var isActive: Bool

    enum CodingKeys: String, CodingKey {
        case name
        case platform
        case triggerScope = "trigger_scope"
        case keywords
        case publicReplyVariants = "public_reply_variants"
        case dmMessageTemplate = "dm_message_template"
        case followFirstGate = "follow_first_gate"
        case followGatePrompt = "follow_gate_prompt"
        case autoCaptureQuickLead = "auto_capture_quick_lead"
        case offerRef = "offer_ref"
        case isActive = "is_active"
    }
}

struct CommentDmRuleMutationResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var rule: CommentDmRule?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Comment-to-DM automation updated!")
            : topMsg

        if let r = try? c.decodeIfPresent(CommentDmRule.self, forKey: AnyCodingKey("rule")) {
            self.rule = r
        } else if let rootR = try? root.decodeIfPresent(CommentDmRule.self, forKey: AnyCodingKey("rule")) {
            self.rule = rootR
        } else if c.contains(AnyCodingKey("keywords")) {
            self.rule = try? CommentDmRule(from: decoder)
        } else {
            self.rule = nil
        }
    }
}

struct SimulateCommentDmRequest: Codable, Sendable {
    var ruleId: String?
    var commenterHandle: String
    var commentText: String

    enum CodingKeys: String, CodingKey {
        case ruleId = "rule_id"
        case commenterHandle = "commenter_handle"
        case commentText = "comment_text"
    }
}

struct SimulateCommentDmResponse: Codable, Sendable, Equatable {
    var matched: Bool
    var matchedKeyword: String
    var publicReplyPreview: String
    var followGatePreview: String?
    var dmReplyPreview: String
    var autoQuickLeadPreview: String?

    init(
        matched: Bool,
        matchedKeyword: String,
        publicReplyPreview: String,
        followGatePreview: String?,
        dmReplyPreview: String,
        autoQuickLeadPreview: String?
    ) {
        self.matched = matched
        self.matchedKeyword = matchedKeyword
        self.publicReplyPreview = publicReplyPreview
        self.followGatePreview = followGatePreview
        self.dmReplyPreview = dmReplyPreview
        self.autoQuickLeadPreview = autoQuickLeadPreview
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.matched = c.flexBool(["matched", "is_match", "triggered"], default: true)
        self.matchedKeyword = c.flexString(["matched_keyword", "matchedKeyword", "keyword"], default: "BOOK")
        self.publicReplyPreview = c.flexString(
            ["public_reply_preview", "publicReplyPreview", "public_reply", "selected_public_reply"],
            default: "Just sent the verified booking link & VIP code to your DMs! ✨"
        )
        self.followGatePreview = c.flexOptionalString(["follow_gate_preview", "followGatePreview", "follow_gate_message"])
        self.dmReplyPreview = c.flexString(
            ["dm_reply_preview", "dmReplyPreview", "dm_message", "dm_sent"],
            default: "Hi! Here is your verified Lipslay home booking link + VIP code — or reply with your phone number for concierge booking!"
        )
        self.autoQuickLeadPreview = c.flexOptionalString(["auto_quick_lead_preview", "autoQuickLeadPreview", "captured_quick_lead"])
    }
}

// MARK: - 15. 📡 Multi-Live Restreaming & Live Shopping Studio (`Lipslay + FB + YT + TikTok + IG`)

enum LiveDestinationPlatform: String, Codable, CaseIterable, Identifiable, Sendable {
    case lipslayLive = "lipslay_live"
    case facebookLive = "facebook_live"
    case youtubeLive = "youtube_live"
    case tiktokLive = "tiktok_live"
    case instagramLive = "instagram_live"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .lipslayLive: return "Lipslay Live"
        case .facebookLive: return "Facebook Live"
        case .youtubeLive: return "YouTube Live"
        case .tiktokLive: return "TikTok Live"
        case .instagramLive: return "Instagram Live"
        }
    }

    var modeBadge: String {
        switch self {
        case .lipslayLive: return "FREE Native"
        case .facebookLive: return "OAuth + RTMPS"
        case .youtubeLive: return "OAuth + RTMPS"
        case .tiktokLive: return "RTMPS Key"
        case .instagramLive: return "Live Producer"
        }
    }

    var systemImage: String {
        switch self {
        case .lipslayLive: return "dot.radiowaves.left.and.right"
        case .facebookLive: return "person.2.square.stack.fill"
        case .youtubeLive: return "play.tv.fill"
        case .tiktokLive: return "play.rectangle.fill"
        case .instagramLive: return "camera.aperture"
        }
    }

    var supportsOneClickOAuth: Bool {
        self == .facebookLive || self == .youtubeLive
    }

    var requiresCustomRtmpInput: Bool {
        self != .lipslayLive
    }

    var defaultRtmpServerPlaceholder: String {
        switch self {
        case .tiktokLive: return "rtmps://push.tiktokv.com/live/"
        case .instagramLive: return "rtmps://edgetee-upload-iad1-1.xx.fbcdn.net:443/rtmp/"
        case .youtubeLive: return "rtmps://a.rtmp.youtube.com/live2/"
        case .facebookLive: return "rtmps://live-api-s.facebook.com:443/rtmp/"
        case .lipslayLive: return "rtmps://livekit.lipslay.ae:1936/live"
        }
    }

    static func from(_ raw: String) -> LiveDestinationPlatform {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("face") || lower == "fb" { return .facebookLive }
        if lower.contains("you") || lower == "yt" { return .youtubeLive }
        if lower.contains("tik") { return .tiktokLive }
        if lower.contains("insta") || lower == "ig" { return .instagramLive }
        return .lipslayLive
    }
}

enum LiveBroadcastMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case cameraRtmp = "camera_rtmp"
    case scheduledShowcase = "scheduled_showcase"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cameraRtmp: return "📹 Live Camera / RTMP"
        case .scheduledShowcase: return "🛍️ Scheduled Showcase"
        }
    }
}

struct LiveStreamDestination: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var platform: String
    var label: String
    var isEnabled: Bool
    var isConfigured: Bool
    var hasStreamKey: Bool
    var rtmpServerUrl: String
    var streamKeyMasked: String
    var statusLabel: String

    var maskedStreamKey: String {
        get { streamKeyMasked }
        set { streamKeyMasked = newValue }
    }

    var platformEnum: LiveDestinationPlatform {
        LiveDestinationPlatform.from(platform)
    }

    init(
        id: String,
        platform: String,
        label: String? = nil,
        isEnabled: Bool = false,
        isConfigured: Bool = false,
        hasStreamKey: Bool = false,
        rtmpServerUrl: String = "",
        streamKeyMasked: String = "",
        statusLabel: String = "Ready"
    ) {
        let pEnum = LiveDestinationPlatform.from(platform)
        self.id = id
        self.platform = pEnum.rawValue
        self.label = label ?? pEnum.label
        self.isEnabled = isEnabled
        self.hasStreamKey = hasStreamKey || pEnum == .lipslayLive || !streamKeyMasked.isEmpty
        self.isConfigured = isConfigured || self.hasStreamKey
        self.rtmpServerUrl = rtmpServerUrl.isEmpty ? pEnum.defaultRtmpServerPlaceholder : rtmpServerUrl
        self.streamKeyMasked = streamKeyMasked
        self.statusLabel = statusLabel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let plat = c.flexString(["platform", "channel", "provider"], default: "lipslay_live")
        let pEnum = LiveDestinationPlatform.from(plat)
        let numId = c.flexOptionalInt(["id", "destination_id"])
        self.id = c.flexString(["id", "destination_id"], default: numId.map(String.init) ?? "dest:\(pEnum.rawValue)")
        self.platform = pEnum.rawValue
        self.label = c.flexString(["label", "platform_label", "name", "title"], default: pEnum.label)
        self.isEnabled = c.flexBool(["is_enabled", "isEnabled", "enabled", "active"], default: pEnum == .lipslayLive)
        let keyVal = c.flexString(["masked_stream_key", "maskedStreamKey", "stream_key_masked", "streamKeyMasked", "stream_key"])
        let hasKeyFlag = c.flexBool(["has_stream_key", "hasStreamKey"], default: pEnum == .lipslayLive || !keyVal.isEmpty)
        self.hasStreamKey = hasKeyFlag
        self.isConfigured = c.flexBool(["is_configured", "isConfigured", "connected"], default: hasKeyFlag || pEnum == .lipslayLive)
        let rawRtmp = c.flexString(["rtmp_server_url", "rtmp_url", "server_url"], default: pEnum.defaultRtmpServerPlaceholder)
        self.rtmpServerUrl = (pEnum == .lipslayLive && !rawRtmp.contains("livekit.lipslay.ae"))
            ? LiveShoppingSession.canonicalIngestRtmpServer
            : rawRtmp
        self.streamKeyMasked = keyVal
        self.statusLabel = c.flexString(["status_label", "statusLabel", "status"], default: self.isEnabled ? "Armed" : "Standby")
    }
}

struct LiveChatMessageItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var senderName: String
    var sourcePlatform: String
    var body: String
    var isHost: Bool
    var autoDmTriggered: Bool
    var createdAt: String

    init(
        id: String = UUID().uuidString,
        senderName: String,
        sourcePlatform: String = "lipslay_live",
        body: String,
        isHost: Bool = false,
        autoDmTriggered: Bool = false,
        createdAt: String = "Just now"
    ) {
        self.id = id
        self.senderName = senderName
        self.sourcePlatform = sourcePlatform
        self.body = body
        self.isHost = isHost
        self.autoDmTriggered = autoDmTriggered
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        self.id = c.flexString(["id", "message_id"], default: UUID().uuidString)
        self.senderName = c.flexString(["sender_name", "senderName", "author", "username"], default: "Viewer")
        self.sourcePlatform = c.flexString(["source_platform", "sourcePlatform", "platform"], default: "lipslay_live")
        self.body = c.flexString(["body", "message", "text"])
        self.isHost = c.flexBool(["is_host", "isHost", "is_creator"], default: false)
        self.autoDmTriggered = c.flexBool(["auto_dm_triggered", "autoDmTriggered", "dm_sent"], default: false)
        self.createdAt = c.flexString(["created_at_human", "created_at", "time"], default: "Live")
    }
}

struct LiveShoppingSession: Codable, Sendable, Equatable, Identifiable {
    static let canonicalIngestRtmpServer = "rtmps://livekit.lipslay.ae:1936/live"

    var id: String
    var sessionSlug: String
    var title: String
    var broadcastMode: String
    var status: String
    var pinnedOfferRef: String
    var pinnedOfferTitle: String
    var flashPromoBanner: String
    var ingestRtmpServer: String
    var ingestStreamKey: String
    var hasStreamKey: Bool
    var maskedStreamKey: String
    var shareLiveUrl: String
    var concurrentViewers: Int
    var liveClicks: Int
    var liveOrders: Int
    var estimatedCommissionAed: Double
    var chatMessages: [LiveChatMessageItem]

    var isPlaceholderSession: Bool {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "0" || trimmed.lowercased() == "draft"
    }

    var isCurrentlyLive: Bool {
        !isPlaceholderSession && (status.lowercased() == "live" || status.lowercased() == "streaming")
    }

    init(
        id: String = "",
        sessionSlug: String = "",
        title: String = "UAE Salon-at-Home & Bridal Glam Live Showcase",
        broadcastMode: String = LiveBroadcastMode.cameraRtmp.rawValue,
        status: String = "draft",
        pinnedOfferRef: String = "proj:lipslay-beauty-spa",
        pinnedOfferTitle: String = "Lipslay At-Home Salon & Bridal Specialists",
        flashPromoBanner: String = "⚡ LIVE PERK: Comment BOOK or tap Pinned Offer for 48h Escrow VIP Slot!",
        ingestRtmpServer: String = LiveShoppingSession.canonicalIngestRtmpServer,
        ingestStreamKey: String = "",
        hasStreamKey: Bool = false,
        maskedStreamKey: String = "",
        shareLiveUrl: String = "",
        concurrentViewers: Int = 0,
        liveClicks: Int = 0,
        liveOrders: Int = 0,
        estimatedCommissionAed: Double = 0.0,
        chatMessages: [LiveChatMessageItem] = []
    ) {
        self.id = id
        self.sessionSlug = sessionSlug
        self.title = title
        self.broadcastMode = broadcastMode
        self.status = status
        self.pinnedOfferRef = pinnedOfferRef
        self.pinnedOfferTitle = pinnedOfferTitle
        self.flashPromoBanner = flashPromoBanner
        self.ingestRtmpServer = ingestRtmpServer.isEmpty ? Self.canonicalIngestRtmpServer : ingestRtmpServer
        self.ingestStreamKey = ingestStreamKey
        self.hasStreamKey = hasStreamKey || !ingestStreamKey.isEmpty || !maskedStreamKey.isEmpty
        self.maskedStreamKey = maskedStreamKey
        self.shareLiveUrl = shareLiveUrl
        self.concurrentViewers = concurrentViewers
        self.liveClicks = liveClicks
        self.liveOrders = liveOrders
        self.estimatedCommissionAed = estimatedCommissionAed
        self.chatMessages = chatMessages
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let numId = c.flexOptionalInt(["id", "session_id"])
        let parsedId = c.flexString(["id", "session_id"], default: numId.map(String.init) ?? "")
        self.id = (parsedId == "0") ? "" : parsedId
        self.sessionSlug = c.flexString(["session_slug", "sessionSlug", "slug"])
        self.title = c.flexString(["title", "stream_title", "name"], default: "UAE Salon-at-Home & Bridal Glam Live Showcase")
        self.broadcastMode = c.flexString(["broadcast_mode", "broadcastMode", "mode"], default: LiveBroadcastMode.cameraRtmp.rawValue)
        self.status = c.flexString(["status", "state"], default: self.id.isEmpty ? "draft" : "ready")
        self.pinnedOfferRef = c.flexString(["pinned_offer_ref", "pinnedOfferRef", "offer_ref", "offer_id"], default: "proj:lipslay-beauty-spa")
        self.pinnedOfferTitle = c.flexString(["pinned_offer_title", "pinnedOfferTitle", "offer_title"], default: "Lipslay At-Home Salon & Bridal Specialists")
        self.flashPromoBanner = c.flexString(
            ["flash_banner_text", "flash_promo_banner", "flashPromoBanner", "promo_banner"],
            default: "⚡ LIVE PERK: Comment BOOK or tap Pinned Offer for 48h Verified VIP Slot!"
        )
        let rawIngest = c.flexString(
            ["ingest_rtmp_url", "ingest_rtmp_server", "rtmp_server", "rtmp_url"],
            default: Self.canonicalIngestRtmpServer
        )
        self.ingestRtmpServer = (rawIngest.isEmpty || (rawIngest.contains("lipslay.ae") && !rawIngest.contains("livekit.lipslay.ae")))
            ? Self.canonicalIngestRtmpServer
            : rawIngest
        let rawKey = c.flexString(["ingest_stream_key", "stream_key"])
        self.ingestStreamKey = rawKey
        let masked = c.flexString(["masked_stream_key", "maskedStreamKey", "stream_key_masked"])
        self.maskedStreamKey = masked.isEmpty && rawKey.count >= 4
            ? ("••••••••" + String(rawKey.suffix(4)))
            : masked
        self.hasStreamKey = c.flexBool(["has_stream_key", "hasStreamKey"], default: !rawKey.isEmpty || !self.maskedStreamKey.isEmpty)

        let slugFallbackUrl = self.sessionSlug.isEmpty ? "" : "https://lipslay.ae/partner-hub/live/\(self.sessionSlug)"
        let rawShareLive = c.flexString(
            ["public_watch_url", "canonical_watch_url", "share_live_url", "shareLiveUrl", "watch_url", "share_url"],
            default: slugFallbackUrl
        )
        self.shareLiveUrl = rawShareLive.isEmpty ? "" : PartnerHubApiClient.sanitizePublicUrl(rawShareLive)
        self.concurrentViewers = max(0, c.flexInt(["viewer_peak_count", "concurrent_viewers", "viewers_count", "viewers"], default: 0))
        self.liveClicks = max(0, c.flexInt(["live_clicks_count", "live_clicks", "clicks_count", "clicks"], default: 0))
        self.liveOrders = max(0, c.flexInt(["live_orders_count", "live_orders", "orders_count", "conversions"], default: 0))
        self.estimatedCommissionAed = c.flexDouble(["estimated_commission_aed", "live_commission_aed", "earned_aed"], default: 0.0)
        self.chatMessages = c.flexArray(["chat_messages", "chatMessages", "messages", "chat"], of: LiveChatMessageItem.self)
    }
}

struct LiveStudioDashboardResponse: Codable, Sendable, Equatable {
    var destinations: [LiveStreamDestination]
    var mySessions: [LiveShoppingSession]
    var activeStreams: [LiveShoppingSession]
    var scheduledStreams: [LiveShoppingSession]
    var activeSession: LiveShoppingSession

    init(
        destinations: [LiveStreamDestination] = [],
        mySessions: [LiveShoppingSession] = [],
        activeStreams: [LiveShoppingSession] = [],
        scheduledStreams: [LiveShoppingSession] = [],
        activeSession: LiveShoppingSession = LiveShoppingSession()
    ) {
        self.destinations = destinations
        self.mySessions = mySessions
        self.activeStreams = activeStreams
        self.scheduledStreams = scheduledStreams
        self.activeSession = activeSession
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        let dests = c.flexArray(["destinations", "channels", "targets"], of: LiveStreamDestination.self)
        self.destinations = !dests.isEmpty
            ? dests
            : root.flexArray(["destinations", "channels"], of: LiveStreamDestination.self)

        let parsedMySessions = c.flexArray(["my_sessions", "mySessions", "sessions"], of: LiveShoppingSession.self)
        self.mySessions = !parsedMySessions.isEmpty
            ? parsedMySessions
            : root.flexArray(["my_sessions", "mySessions", "sessions"], of: LiveShoppingSession.self)

        let parsedActive = c.flexArray(["active_streams", "activeStreams"], of: LiveShoppingSession.self)
        self.activeStreams = !parsedActive.isEmpty
            ? parsedActive
            : root.flexArray(["active_streams", "activeStreams"], of: LiveShoppingSession.self)

        let parsedScheduled = c.flexArray(["scheduled_streams", "scheduledStreams"], of: LiveShoppingSession.self)
        self.scheduledStreams = !parsedScheduled.isEmpty
            ? parsedScheduled
            : root.flexArray(["scheduled_streams", "scheduledStreams"], of: LiveShoppingSession.self)

        if let sess = try? c.decodeIfPresent(LiveShoppingSession.self, forKey: AnyCodingKey("active_session")),
           !sess.isPlaceholderSession {
            self.activeSession = sess
        } else if let sess2 = try? c.decodeIfPresent(LiveShoppingSession.self, forKey: AnyCodingKey("session")),
                  !sess2.isPlaceholderSession {
            self.activeSession = sess2
        } else if let liveMine = self.mySessions.first(where: { $0.isCurrentlyLive }) ?? self.mySessions.first {
            self.activeSession = liveMine
        } else {
            self.activeSession = LiveShoppingSession()
        }
    }
}

struct SaveLiveDestinationRequest: Codable, Sendable {
    var id: Int?
    var platform: String
    var label: String
    var isEnabled: Bool
    var rtmpServerUrl: String?
    var streamKey: String?
    var autoFetchOAuth: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case platform
        case label
        case isEnabled = "is_enabled"
        case rtmpServerUrl = "rtmp_server_url"
        case streamKey = "stream_key"
        case autoFetchOAuth = "auto_fetch_oauth"
    }
}

struct LiveDestinationMutationResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var destination: LiveStreamDestination?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Live restream destination saved!")
            : topMsg

        if let d = try? c.decodeIfPresent(LiveStreamDestination.self, forKey: AnyCodingKey("destination")) {
            self.destination = d
        } else if c.contains(AnyCodingKey("platform")) {
            self.destination = try? LiveStreamDestination(from: decoder)
        } else {
            self.destination = nil
        }
    }
}

struct LiveDestinationBatchDraft: Sendable, Equatable, Identifiable {
    var platform: LiveDestinationPlatform
    var isEnabled: Bool
    var rtmpServerUrl: String
    var streamKey: String

    var id: String { platform.rawValue }
}

struct BatchSaveLiveDestinationsRequest: Codable, Sendable {
    var destinations: [SaveLiveDestinationRequest]
}

struct BatchLiveDestinationsMutationResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var destinations: [LiveStreamDestination]

    init(ok: Bool = true, message: String = "Saved 4-channel simulcast RTMPS settings!", destinations: [LiveStreamDestination] = []) {
        self.ok = ok
        self.message = message
        self.destinations = destinations
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Saved 4-channel simulcast RTMPS settings!")
            : topMsg

        let parsed = c.flexArray(["destinations", "channels", "targets"], of: LiveStreamDestination.self)
        self.destinations = !parsed.isEmpty
            ? parsed
            : root.flexArray(["destinations", "channels", "targets"], of: LiveStreamDestination.self)
    }
}

// MARK: - Dedicated Affiliate Reels Feed Models (`GET /api/v1/reels/feed`)

struct AffiliateReelItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var videoUrl: String
    var thumbnailUrl: String?
    var creatorName: String
    var creatorHandle: String
    var creatorAvatarUrl: String?
    var creatorUserId: Int?
    var isVerified: Bool
    var caption: String
    var serviceOfferTitle: String
    var offerRef: String?
    var priceLabel: String?
    var likesCount: Int
    var sharesCount: Int
    var commentsCount: Int
    var savesCount: Int
    var isLikedByMe: Bool
    var isSavedByMe: Bool
    var isFollowingCreator: Bool

    init(
        id: String,
        videoUrl: String,
        thumbnailUrl: String? = nil,
        creatorName: String,
        creatorHandle: String,
        creatorAvatarUrl: String? = nil,
        creatorUserId: Int? = nil,
        isVerified: Bool = true,
        caption: String = "",
        serviceOfferTitle: String = "Lipslay Verified Home Service",
        offerRef: String? = nil,
        priceLabel: String? = nil,
        likesCount: Int = 0,
        sharesCount: Int = 0,
        commentsCount: Int = 0,
        savesCount: Int = 0,
        isLikedByMe: Bool = false,
        isSavedByMe: Bool = false,
        isFollowingCreator: Bool = false
    ) {
        self.id = id
        self.videoUrl = videoUrl
        self.thumbnailUrl = thumbnailUrl
        self.creatorName = creatorName
        self.creatorHandle = creatorHandle
        self.creatorAvatarUrl = creatorAvatarUrl
        self.creatorUserId = creatorUserId
        self.isVerified = isVerified
        self.caption = caption
        self.serviceOfferTitle = serviceOfferTitle
        self.offerRef = offerRef
        self.priceLabel = priceLabel
        self.likesCount = likesCount
        self.sharesCount = sharesCount
        self.commentsCount = commentsCount
        self.savesCount = savesCount
        self.isLikedByMe = isLikedByMe
        self.isSavedByMe = isSavedByMe
        self.isFollowingCreator = isFollowingCreator
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let staffObj = c.nestedObject("staff") ?? c.nestedObject("specialist") ?? c.nestedObject("creator") ?? c.nestedObject("user")
        let serviceObj = c.nestedObject("service") ?? c.nestedObject("offer")

        let rawVideo = c.flexString([
            "video_url", "stream_url", "playback_url", "hls_url", "mp4_url", "media_url", "video", "url"
        ])
        self.videoUrl = PartnerURLNormalizer.normalizeAssetURL(rawVideo) ?? ""

        let rawId = c.flexString(["id", "reel_id", "uuid"], default: "")
        self.id = rawId.isEmpty ? "reel:\(abs(self.videoUrl.hashValue))" : rawId

        let rawThumb = c.flexOptionalString([
            "thumbnail_url", "poster_url", "cover_url", "preview_url", "image_url"
        ]) ?? staffObj?.flexOptionalString(["universal_avatar_url", "avatar_url", "avatar"])
        self.thumbnailUrl = PartnerURLNormalizer.normalizeAssetURL(rawThumb)

        let parsedName = c.flexString(
            ["specialist_name", "staff_name", "creator_name", "author_name", "user_name", "name"],
            default: staffObj?.flexString(["name", "full_name", "display_name"], default: "Lipslay Specialist") ?? "Lipslay Specialist"
        )
        self.creatorName = parsedName

        let rawHandle = c.flexString(
            ["handle", "username", "creator_handle", "slug"],
            default: staffObj?.flexString(["handle", "username", "slug"], default: "") ?? ""
        )
        if !rawHandle.isEmpty {
            self.creatorHandle = rawHandle.hasPrefix("@") ? rawHandle : "@\(rawHandle)"
        } else {
            let slug = parsedName
                .lowercased()
                .replacingOccurrences(of: " ", with: ".")
                .filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" }
            self.creatorHandle = slug.isEmpty ? "@lipslay.expert" : "@\(slug)"
        }

        let rawAvatar = c.flexOptionalString([
            "universal_avatar_url", "staff_avatar", "creator_avatar", "avatar_url", "avatar"
        ]) ?? staffObj?.flexOptionalString(["universal_avatar_url", "avatar_url", "avatar", "photo"])
        self.creatorAvatarUrl = PartnerURLNormalizer.normalizeAssetURL(rawAvatar)

        self.creatorUserId = c.flexOptionalInt(["staff_id", "creator_id", "user_id", "author_id"])
            ?? staffObj?.flexOptionalInt(["user_id", "id"])

        self.isVerified = c.flexBool(["is_verified", "verified"], default: true)
        self.caption = c.flexString(["caption", "description", "title", "hook"], default: "")

        let offerTitle = c.flexString(
            ["service_title", "service_name", "offer_title", "treatment_name", "category_name"],
            default: serviceObj?.flexString(["title", "name"], default: "Lipslay Verified Home Service") ?? "Lipslay Verified Home Service"
        )
        self.serviceOfferTitle = offerTitle
        self.offerRef = c.flexOptionalString(["offer_ref", "offer_id", "service_slug"])
            ?? serviceObj?.flexOptionalString(["offer_ref", "slug", "id"])

        let priceAed = c.flexDouble(["price_aed", "price", "sale_price"], default: serviceObj?.flexDouble(["price_aed", "price"], default: 0) ?? 0)
        if priceAed > 0 {
            self.priceLabel = String(format: "AED %.0f", priceAed)
        } else {
            self.priceLabel = c.flexOptionalString(["price_label", "formatted_price"])
        }

        self.likesCount = max(0, c.flexInt(["likes_count", "likes", "hearts_count"], default: 0))
        self.sharesCount = max(0, c.flexInt(["shares_count", "shares"], default: 0))
        self.commentsCount = max(0, c.flexInt(["comments_count", "comments"], default: 0))
        self.savesCount = max(0, c.flexInt(["saves_count", "bookmarks_count", "saves"], default: 0))
        self.isLikedByMe = c.flexBool(["is_liked", "liked_by_me", "liked"], default: false)
        self.isSavedByMe = c.flexBool(["is_saved", "saved_by_me", "is_bookmarked", "bookmarked", "saved"], default: false)
        self.isFollowingCreator = c.flexBool(["is_following", "following_creator", "is_followed", "followed"], default: false)
            || (staffObj?.flexBool(["is_following", "following", "is_followed"], default: false) ?? false)
    }
}

struct AffiliateReelsFeedResponse: Codable, Sendable, Equatable {
    var reels: [AffiliateReelItem]

    init(reels: [AffiliateReelItem] = []) {
        self.reels = reels
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        var collected: [AffiliateReelItem] = []

        if let directData = try? root.decode([AffiliateReelItem].self, forKey: AnyCodingKey("data")) {
            collected = directData
        } else if let directReels = try? root.decode([AffiliateReelItem].self, forKey: AnyCodingKey("reels")) {
            collected = directReels
        } else if let directItems = try? root.decode([AffiliateReelItem].self, forKey: AnyCodingKey("items")) {
            collected = directItems
        } else {
            let c = root.unwrappedDataContainer()
            let nested = c.flexArray(["reels", "items", "data", "clips", "videos"], of: AffiliateReelItem.self)
            if !nested.isEmpty {
                collected = nested
            } else {
                collected = root.flexArray(["reels", "items", "clips", "videos"], of: AffiliateReelItem.self)
            }
        }

        var seen = Set<String>()
        self.reels = collected.filter { item in
            guard !item.videoUrl.isEmpty else { return false }
            if seen.contains(item.id) { return false }
            seen.insert(item.id)
            return true
        }
    }
}

struct CreateLiveSessionRequest: Codable, Sendable {
    var id: Int?
    var title: String
    var broadcastMode: String
    var offerRef: String
    var pinnedOfferRef: String
    var flashBannerText: String
    var flashPromoBanner: String
    var activeDestinations: [String]
    var enabledPlatforms: [String]

    init(
        id: Int? = nil,
        title: String,
        broadcastMode: String,
        pinnedOfferRef: String,
        flashPromoBanner: String,
        enabledPlatforms: [String]
    ) {
        self.id = id
        self.title = title
        self.broadcastMode = broadcastMode
        self.offerRef = pinnedOfferRef
        self.pinnedOfferRef = pinnedOfferRef
        self.flashBannerText = flashPromoBanner
        self.flashPromoBanner = flashPromoBanner
        self.activeDestinations = enabledPlatforms
        self.enabledPlatforms = enabledPlatforms
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case broadcastMode = "broadcast_mode"
        case offerRef = "offer_ref"
        case pinnedOfferRef = "pinned_offer_ref"
        case flashBannerText = "flash_banner_text"
        case flashPromoBanner = "flash_promo_banner"
        case activeDestinations = "active_destinations"
        case enabledPlatforms = "enabled_platforms"
    }
}

struct LiveSessionActionRequest: Codable, Sendable {
    var action: String
    var offerRef: String?
    var pinnedOfferRef: String?
    var flashBannerText: String?
    var flashPromoBanner: String?
    var message: String?
    var chatMessage: String?

    init(
        action: String,
        pinnedOfferRef: String? = nil,
        flashPromoBanner: String? = nil,
        chatMessage: String? = nil
    ) {
        self.action = action
        self.offerRef = pinnedOfferRef
        self.pinnedOfferRef = pinnedOfferRef
        self.flashBannerText = flashPromoBanner
        self.flashPromoBanner = flashPromoBanner
        self.message = chatMessage
        self.chatMessage = chatMessage
    }

    enum CodingKeys: String, CodingKey {
        case action
        case offerRef = "offer_ref"
        case pinnedOfferRef = "pinned_offer_ref"
        case flashBannerText = "flash_banner_text"
        case flashPromoBanner = "flash_promo_banner"
        case message
        case chatMessage = "chat_message"
    }
}

struct LiveSessionMutationResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var session: LiveShoppingSession?
    var chatMessage: LiveChatMessageItem?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Live Shopping Studio updated!")
            : topMsg

        if let s = try? c.decodeIfPresent(LiveShoppingSession.self, forKey: AnyCodingKey("session")) {
            self.session = s
        } else if let s2 = try? c.decodeIfPresent(LiveShoppingSession.self, forKey: AnyCodingKey("active_session")) {
            self.session = s2
        } else if c.contains(AnyCodingKey("ingest_rtmp_server")) || c.contains(AnyCodingKey("rtmp_server")) {
            self.session = try? LiveShoppingSession(from: decoder)
        } else {
            self.session = nil
        }

        if let chat = try? c.decodeIfPresent(LiveChatMessageItem.self, forKey: AnyCodingKey("chat_message")) {
            self.chatMessage = chat
        } else {
            self.chatMessage = nil
        }
    }
}

// MARK: - Phase 9: Creator Cloud SaaS Subscription & Usage Quota Models

enum CreatorPlanCode: String, Codable, CaseIterable, Identifiable, Sendable {
    case starter = "starter"
    case creatorPro = "creator_pro"
    case studioMax = "studio_max"

    var id: String { rawValue }

    static func from(_ raw: String) -> CreatorPlanCode {
        let lower = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        if lower == "creator_pro" || lower == "pro" || lower == "pro_creator" {
            return .creatorPro
        }
        if lower == "studio_max" || lower == "max" || lower == "agency_max" {
            return .studioMax
        }
        return .starter
    }

    var displayTitle: String {
        switch self {
        case .starter: return "Starter"
        case .creatorPro: return "Creator Pro"
        case .studioMax: return "Studio Max"
        }
    }

    var heroBadgeLabel: String {
        switch self {
        case .starter: return "STARTER · FREE"
        case .creatorPro: return "✨ PRO CREATOR"
        case .studioMax: return "👑 STUDIO MAX"
        }
    }

    var compactPillLabel: String {
        switch self {
        case .starter: return "Free Plan"
        case .creatorPro: return "✨ Pro"
        case .studioMax: return "👑 Max"
        }
    }
}

enum CreatorBillingInterval: String, Codable, CaseIterable, Identifiable, Sendable {
    case monthly = "monthly"
    case yearly = "yearly"

    var id: String { rawValue }

    var pickerTitle: String {
        switch self {
        case .monthly: return "Monthly"
        case .yearly: return "Yearly (Save 28%)"
        }
    }

    var shortSuffix: String {
        switch self {
        case .monthly: return "/mo"
        case .yearly: return "/yr"
        }
    }

    static func from(_ raw: String) -> CreatorBillingInterval {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "yearly" || lower == "annual" || lower == "year" {
            return .yearly
        }
        return .monthly
    }
}

struct CurrentCreatorSubscription: Codable, Sendable, Equatable {
    var planCode: String
    var planName: String
    var billingInterval: String
    var paymentChannel: String
    var status: String
    var priceAed: Double
    var renewsAt: String?
    var autoRenew: Bool
    var complimentaryUnlocked: Bool

    enum CodingKeys: String, CodingKey {
        case planCode = "plan_code"
        case planName = "plan_name"
        case billingInterval = "billing_interval"
        case paymentChannel = "payment_channel"
        case status
        case priceAed = "price_aed"
        case renewsAt = "renews_at"
        case autoRenew = "auto_renew"
        case complimentaryUnlocked = "complimentary_unlocked"
    }

    var planEnum: CreatorPlanCode {
        CreatorPlanCode.from(planCode)
    }

    var intervalEnum: CreatorBillingInterval {
        CreatorBillingInterval.from(billingInterval)
    }

    var isPaidTierActive: Bool {
        let cleanStatus = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return planEnum != .starter && cleanStatus != "expired" && cleanStatus != "inactive"
    }

    var isCancellingAtPeriodEnd: Bool {
        let cleanStatus = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return isPaidTierActive && (!autoRenew || cleanStatus.contains("cancel"))
    }

    init(
        planCode: String = "starter",
        planName: String = "Starter",
        billingInterval: String = "monthly",
        paymentChannel: String = "free",
        status: String = "active",
        priceAed: Double = 0.0,
        renewsAt: String? = nil,
        autoRenew: Bool = false,
        complimentaryUnlocked: Bool = false
    ) {
        self.planCode = planCode
        self.planName = planName
        self.billingInterval = billingInterval
        self.paymentChannel = paymentChannel
        self.status = status
        self.priceAed = priceAed
        self.renewsAt = renewsAt
        self.autoRenew = autoRenew
        self.complimentaryUnlocked = complimentaryUnlocked
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let rawCode = c.flexString(["plan_code", "planCode", "plan", "tier", "code"], default: "starter")
        let normalizedPlan = CreatorPlanCode.from(rawCode)
        self.planCode = normalizedPlan.rawValue
        let decodedName = c.flexString(["plan_name", "planName", "name", "title"])
        self.planName = decodedName.isEmpty ? normalizedPlan.displayTitle : decodedName
        self.billingInterval = CreatorBillingInterval.from(
            c.flexString(["billing_interval", "billingInterval", "interval", "cycle"], default: "monthly")
        ).rawValue
        self.paymentChannel = c.flexString(["payment_channel", "paymentChannel", "provider", "channel", "source"], default: "free")
        self.status = c.flexString(["status", "state"], default: "active")
        self.priceAed = max(0, c.flexDouble(["price_aed", "priceAed", "amount_aed", "price"], default: 0.0))
        self.renewsAt = PartnerURLNormalizer.cleanNonNullString(
            c.flexOptionalString(["renews_at", "renewsAt", "current_period_end", "expires_at", "period_end"])
        )
        self.autoRenew = c.flexBool(["auto_renew", "autoRenew", "will_renew"], default: normalizedPlan != .starter)
        self.complimentaryUnlocked = c.flexBool(
            ["complimentary_unlocked", "complimentaryUnlocked", "is_complimentary", "performance_unlocked"],
            default: false
        )
    }
}

struct PerformanceUnlockProgress: Codable, Sendable, Equatable {
    var verifiedBookingsThisMonth: Int
    var targetBookings: Int
    var unlockedNextMonthPro: Bool
    var rewardPlanCode: String
    var headline: String

    enum CodingKeys: String, CodingKey {
        case verifiedBookingsThisMonth = "verified_bookings_this_month"
        case targetBookings = "target_bookings"
        case unlockedNextMonthPro = "unlocked_next_month_pro"
        case rewardPlanCode = "reward_plan_code"
        case headline
    }

    var progressRatio: Double {
        let safeTarget = max(1, targetBookings)
        return min(1.0, Double(max(0, verifiedBookingsThisMonth)) / Double(safeTarget))
    }

    var remainingBookings: Int {
        max(0, targetBookings - max(0, verifiedBookingsThisMonth))
    }

    var progressDisplayHeadline: String {
        let count = max(0, verifiedBookingsThisMonth)
        let goal = max(1, targetBookings)
        if unlockedNextMonthPro || count >= goal {
            return "\(count) / \(goal) verified bookings this month -> Next month Creator Pro unlocked FREE!"
        }
        return "\(count) / \(goal) verified bookings this month -> Unlock next month Creator Pro FREE!"
    }

    init(
        verifiedBookingsThisMonth: Int = 0,
        targetBookings: Int = 3,
        unlockedNextMonthPro: Bool = false,
        rewardPlanCode: String = "creator_pro",
        headline: String = "0 / 3 verified bookings this month -> Unlock next month Creator Pro FREE!"
    ) {
        self.verifiedBookingsThisMonth = max(0, verifiedBookingsThisMonth)
        self.targetBookings = max(1, targetBookings)
        self.unlockedNextMonthPro = unlockedNextMonthPro
        self.rewardPlanCode = rewardPlanCode
        self.headline = headline
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let count = max(0, c.flexInt([
            "verified_bookings_this_month",
            "verifiedBookingsThisMonth",
            "completed_bookings",
            "verified_bookings",
            "current_bookings",
            "bookings_count",
            "count"
        ], default: 0))
        let target = max(1, c.flexInt([
            "target_bookings",
            "targetBookings",
            "required_bookings",
            "threshold",
            "target"
        ], default: 3))
        let unlocked = c.flexBool([
            "unlocked_next_month_pro",
            "unlockedNextMonthPro",
            "unlocked",
            "is_unlocked",
            "eligible_for_free_pro"
        ], default: count >= target)
        self.verifiedBookingsThisMonth = count
        self.targetBookings = target
        self.unlockedNextMonthPro = unlocked
        self.rewardPlanCode = c.flexString(["reward_plan_code", "rewardPlanCode", "unlocked_plan"], default: "creator_pro")
        let defaultHeadline = "\(count) / \(target) verified bookings this month -> Unlock next month Creator Pro FREE!"
        self.headline = c.flexString(["headline", "message", "label"], default: defaultHeadline)
    }
}

struct WalletUpgradeAvailability: Codable, Sendable, Equatable {
    var settlementBalanceAed: Double
    var enabled: Bool
    var canAffordCreatorProMonthly: Bool
    var canAffordStudioMaxMonthly: Bool

    enum CodingKeys: String, CodingKey {
        case settlementBalanceAed = "settlement_balance_aed"
        case enabled
        case canAffordCreatorProMonthly = "can_afford_creator_pro_monthly"
        case canAffordStudioMaxMonthly = "can_afford_studio_max_monthly"
    }

    init(
        settlementBalanceAed: Double = 0.0,
        enabled: Bool = true,
        canAffordCreatorProMonthly: Bool = false,
        canAffordStudioMaxMonthly: Bool = false
    ) {
        self.settlementBalanceAed = max(0, settlementBalanceAed)
        self.enabled = enabled
        self.canAffordCreatorProMonthly = canAffordCreatorProMonthly
        self.canAffordStudioMaxMonthly = canAffordStudioMaxMonthly
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let bal = max(0, c.flexDouble([
            "settlement_balance_aed",
            "settlementBalanceAed",
            "cleared_balance_aed",
            "available_balance_aed",
            "wallet_balance_aed",
            "balance_aed"
        ], default: 0.0))
        self.settlementBalanceAed = bal
        self.enabled = c.flexBool(["enabled", "allow_wallet_upgrade", "can_pay_with_wallet"], default: true)
        self.canAffordCreatorProMonthly = c.flexBool([
            "can_afford_creator_pro_monthly",
            "canAffordCreatorProMonthly",
            "can_activate_creator_pro_monthly",
            "can_afford_creator_pro"
        ], default: bal >= 29.0)
        self.canAffordStudioMaxMonthly = c.flexBool([
            "can_afford_studio_max_monthly",
            "canAffordStudioMaxMonthly",
            "can_activate_studio_max_monthly",
            "can_afford_studio_max"
        ], default: bal >= 79.0)
    }
}

struct CreatorQuotaMeterBarItem: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let quotaGroupLabel: String
    let systemIcon: String
    let used: Int
    let limit: Int
    let unitSuffix: String

    var progressRatio: Double {
        guard limit > 0 else { return 0.0 }
        return min(1.0, Double(max(0, used)) / Double(limit))
    }

    var remaining: Int {
        max(0, limit - max(0, used))
    }

    var isNearOrAtLimit: Bool {
        limit > 0 && Double(used) >= Double(limit) * 0.85
    }

    var formattedCounter: String {
        if unitSuffix.isEmpty {
            return "\(max(0, used)) / \(max(0, limit))"
        }
        return "\(max(0, used)) / \(max(0, limit))\(unitSuffix)"
    }
}

struct CreatorUsageMeters: Codable, Sendable, Equatable {
    var periodLabel: String
    var cloudAutoPostsUsed: Int
    var cloudAutoPostsLimit: Int
    var commentDmRepliesUsed: Int
    var commentDmRepliesLimit: Int
    var simulcastMinutesUsed: Int
    var simulcastMinutesLimit: Int
    var aiStudioCreditsUsed: Int
    var aiStudioCreditsLimit: Int

    enum CodingKeys: String, CodingKey {
        case periodLabel = "period_ym"
        case cloudAutoPostsUsed = "autoposts_used"
        case cloudAutoPostsLimit = "autoposts_limit"
        case commentDmRepliesUsed = "comment_dms_used"
        case commentDmRepliesLimit = "comment_dms_limit"
        case simulcastMinutesUsed = "live_simulcast_minutes_used"
        case simulcastMinutesLimit = "live_simulcast_minutes_limit"
        case aiStudioCreditsUsed = "ai_generations_used"
        case aiStudioCreditsLimit = "ai_generations_limit"
    }

    var quotaBars: [CreatorQuotaMeterBarItem] {
        [
            CreatorQuotaMeterBarItem(
                id: "cloud_autoposts",
                title: "Cloud Auto-Posts",
                quotaGroupLabel: "Automation Quota",
                systemIcon: "bolt.badge.automatic.fill",
                used: cloudAutoPostsUsed,
                limit: cloudAutoPostsLimit,
                unitSuffix: ""
            ),
            CreatorQuotaMeterBarItem(
                id: "comment_dm_replies",
                title: "Comment-to-DM Replies",
                quotaGroupLabel: "Automation Quota",
                systemIcon: "bubble.left.and.exclamationmark.bubble.right.fill",
                used: commentDmRepliesUsed,
                limit: commentDmRepliesLimit,
                unitSuffix: ""
            ),
            CreatorQuotaMeterBarItem(
                id: "multi_live_simulcast",
                title: "Multi-Live Simulcast (Min)",
                quotaGroupLabel: "Simulcast Minutes",
                systemIcon: "dot.radiowaves.left.and.right",
                used: simulcastMinutesUsed,
                limit: simulcastMinutesLimit,
                unitSuffix: "m"
            ),
            CreatorQuotaMeterBarItem(
                id: "ai_studio_credits",
                title: "AI Studio Credits",
                quotaGroupLabel: "Automation Quota",
                systemIcon: "sparkles",
                used: aiStudioCreditsUsed,
                limit: aiStudioCreditsLimit,
                unitSuffix: ""
            )
        ]
    }

    init(
        periodLabel: String = "Current Cycle",
        cloudAutoPostsUsed: Int = 0,
        cloudAutoPostsLimit: Int = 5,
        commentDmRepliesUsed: Int = 0,
        commentDmRepliesLimit: Int = 100,
        simulcastMinutesUsed: Int = 0,
        simulcastMinutesLimit: Int = 40,
        aiStudioCreditsUsed: Int = 0,
        aiStudioCreditsLimit: Int = 10
    ) {
        self.periodLabel = periodLabel
        self.cloudAutoPostsUsed = max(0, cloudAutoPostsUsed)
        self.cloudAutoPostsLimit = max(1, cloudAutoPostsLimit)
        self.commentDmRepliesUsed = max(0, commentDmRepliesUsed)
        self.commentDmRepliesLimit = max(1, commentDmRepliesLimit)
        self.simulcastMinutesUsed = max(0, simulcastMinutesUsed)
        self.simulcastMinutesLimit = max(1, simulcastMinutesLimit)
        self.aiStudioCreditsUsed = max(0, aiStudioCreditsUsed)
        self.aiStudioCreditsLimit = max(1, aiStudioCreditsLimit)
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        self.periodLabel = c.flexString(
            ["period_ym", "period_label", "periodLabel", "billing_month", "month"],
            default: "Current Cycle"
        )

        func readPair(
            nestedKeys: [String],
            flatUsedKeys: [String],
            flatLimitKeys: [String],
            defaultLimit: Int
        ) -> (used: Int, limit: Int) {
            for nk in nestedKeys {
                if let sub = try? c.nestedContainer(keyedBy: AnyCodingKey.self, forKey: AnyCodingKey(nk)) {
                    let u = max(0, sub.flexInt(["used", "count", "consumed", "current"], default: 0))
                    let l = max(1, sub.flexInt(["limit", "quota", "max", "monthly_limit"], default: defaultLimit))
                    return (u, l)
                }
            }
            let u = max(0, c.flexInt(flatUsedKeys, default: 0))
            let l = max(1, c.flexInt(flatLimitKeys, default: defaultLimit))
            return (u, l)
        }

        let autoPosts = readPair(
            nestedKeys: ["autoposts", "cloud_autoposts", "auto_posts"],
            flatUsedKeys: ["autoposts_used", "cloud_autoposts_used", "auto_posts_used", "cloudAutoPostsUsed"],
            flatLimitKeys: ["autoposts_limit", "cloud_autoposts_limit", "auto_posts_limit", "cloudAutoPostsLimit"],
            defaultLimit: 5
        )
        self.cloudAutoPostsUsed = autoPosts.used
        self.cloudAutoPostsLimit = autoPosts.limit

        let commentDms = readPair(
            nestedKeys: ["comment_dms", "auto_dms", "comment_dm_replies"],
            flatUsedKeys: ["comment_dms_used", "auto_dms_used", "comment_dm_replies_used", "commentDmRepliesUsed"],
            flatLimitKeys: ["comment_dms_limit", "auto_dms_limit", "comment_dm_replies_limit", "commentDmRepliesLimit"],
            defaultLimit: 100
        )
        self.commentDmRepliesUsed = commentDms.used
        self.commentDmRepliesLimit = commentDms.limit

        let simulcast = readPair(
            nestedKeys: ["live_simulcast_minutes", "simulcast_minutes", "live_minutes", "multi_live"],
            flatUsedKeys: ["live_simulcast_minutes_used", "simulcast_minutes_used", "live_minutes_used", "simulcastMinutesUsed"],
            flatLimitKeys: ["live_simulcast_minutes_limit", "simulcast_minutes_limit", "live_minutes_limit", "simulcastMinutesLimit"],
            defaultLimit: 40
        )
        self.simulcastMinutesUsed = simulcast.used
        self.simulcastMinutesLimit = simulcast.limit

        let aiCredits = readPair(
            nestedKeys: ["ai_generations", "ai_credits", "ai_studio_credits"],
            flatUsedKeys: ["ai_generations_used", "ai_credits_used", "ai_studio_credits_used", "aiStudioCreditsUsed"],
            flatLimitKeys: ["ai_generations_limit", "ai_credits_limit", "ai_studio_credits_limit", "aiStudioCreditsLimit"],
            defaultLimit: 10
        )
        self.aiStudioCreditsUsed = aiCredits.used
        self.aiStudioCreditsLimit = aiCredits.limit
    }
}

struct CreatorCloudPlan: Codable, Identifiable, Sendable, Equatable {
    var id: String { planCode }
    var planCode: String
    var name: String
    var badge: String
    var subtitle: String
    var monthlyPriceAed: Double
    var yearlyPriceAed: Double
    var yearlySavingsPct: Int
    var appleProductIdMonthly: String
    var appleProductIdYearly: String
    var cloudAutoPostsLimit: Int
    var commentDmRepliesLimit: Int
    var simulcastMinutesLimit: Int
    var aiStudioCreditsLimit: Int
    var vanityCodesLimit: Int
    var highlights: [String]
    var isPopular: Bool

    enum CodingKeys: String, CodingKey {
        case planCode = "plan_code"
        case name
        case badge
        case subtitle
        case monthlyPriceAed = "monthly_price_aed"
        case yearlyPriceAed = "yearly_price_aed"
        case yearlySavingsPct = "yearly_savings_pct"
        case appleProductIdMonthly = "apple_product_id_monthly"
        case appleProductIdYearly = "apple_product_id_yearly"
        case cloudAutoPostsLimit = "autoposts_limit"
        case commentDmRepliesLimit = "comment_dms_limit"
        case simulcastMinutesLimit = "live_simulcast_minutes_limit"
        case aiStudioCreditsLimit = "ai_generations_limit"
        case vanityCodesLimit = "vanity_codes_limit"
        case highlights
        case isPopular = "is_popular"
    }

    static let storeKitProductIds: [String] = [
        "ae.lipslay.partnerhub.creator_pro.monthly",
        "ae.lipslay.partnerhub.creator_pro.yearly",
        "ae.lipslay.partnerhub.studio_max.monthly",
        "ae.lipslay.partnerhub.studio_max.yearly"
    ]

    var planEnum: CreatorPlanCode {
        CreatorPlanCode.from(planCode)
    }

    var isFreeStarter: Bool {
        planEnum == .starter || (monthlyPriceAed <= 0.001 && yearlyPriceAed <= 0.001)
    }

    func priceAed(for interval: CreatorBillingInterval) -> Double {
        interval == .yearly ? yearlyPriceAed : monthlyPriceAed
    }

    func storeKitProductId(for interval: CreatorBillingInterval) -> String {
        interval == .yearly ? appleProductIdYearly : appleProductIdMonthly
    }

    init(
        planCode: String,
        name: String,
        badge: String,
        subtitle: String,
        monthlyPriceAed: Double,
        yearlyPriceAed: Double,
        yearlySavingsPct: Int = 28,
        appleProductIdMonthly: String = "",
        appleProductIdYearly: String = "",
        cloudAutoPostsLimit: Int,
        commentDmRepliesLimit: Int,
        simulcastMinutesLimit: Int,
        aiStudioCreditsLimit: Int,
        vanityCodesLimit: Int,
        highlights: [String],
        isPopular: Bool = false
    ) {
        self.planCode = planCode
        self.name = name
        self.badge = badge
        self.subtitle = subtitle
        self.monthlyPriceAed = monthlyPriceAed
        self.yearlyPriceAed = yearlyPriceAed
        self.yearlySavingsPct = yearlySavingsPct
        self.appleProductIdMonthly = appleProductIdMonthly
        self.appleProductIdYearly = appleProductIdYearly
        self.cloudAutoPostsLimit = cloudAutoPostsLimit
        self.commentDmRepliesLimit = commentDmRepliesLimit
        self.simulcastMinutesLimit = simulcastMinutesLimit
        self.aiStudioCreditsLimit = aiStudioCreditsLimit
        self.vanityCodesLimit = vanityCodesLimit
        self.highlights = highlights
        self.isPopular = isPopular
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let rawCode = c.flexString(["plan_code", "planCode", "code", "id", "tier"], default: "starter")
        let normalizedRaw = rawCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        let isNonCreatorBrandPlan = normalizedRaw == "brand_growth" || normalizedRaw.contains("brand_growth")
        let resolvedEnum = CreatorPlanCode.from(rawCode)
        let fallback = Self.fallbackPlan(for: resolvedEnum)

        self.planCode = isNonCreatorBrandPlan ? "brand_growth" : resolvedEnum.rawValue
        let decodedName = c.flexString(["name", "title", "plan_name"])
        self.name = decodedName.isEmpty ? fallback.name : decodedName
        let decodedBadge = c.flexString(["badge", "tag", "ribbon"])
        self.badge = decodedBadge.isEmpty ? fallback.badge : decodedBadge
        let decodedSub = c.flexString(["subtitle", "tagline", "description"])
        self.subtitle = decodedSub.isEmpty ? fallback.subtitle : decodedSub

        self.monthlyPriceAed = max(
            0,
            c.flexDouble(["monthly_price_aed", "monthlyPriceAed", "price_monthly_aed", "price_aed", "monthly_aed"], default: fallback.monthlyPriceAed)
        )
        self.yearlyPriceAed = max(
            0,
            c.flexDouble(["yearly_price_aed", "yearlyPriceAed", "price_yearly_aed", "annual_price_aed", "yearly_aed"], default: fallback.yearlyPriceAed)
        )
        self.yearlySavingsPct = max(0, c.flexInt(["yearly_savings_pct", "yearlySavingsPct", "save_pct"], default: fallback.yearlySavingsPct))

        let rawAppleMonthly = c.flexString(["apple_product_id_monthly", "appleProductIdMonthly", "ios_product_monthly", "store_product_monthly"])
        self.appleProductIdMonthly = rawAppleMonthly.isEmpty ? fallback.appleProductIdMonthly : rawAppleMonthly
        let rawAppleYearly = c.flexString(["apple_product_id_yearly", "appleProductIdYearly", "ios_product_yearly", "store_product_yearly"])
        self.appleProductIdYearly = rawAppleYearly.isEmpty ? fallback.appleProductIdYearly : rawAppleYearly

        let nestedQuotas = try? c.nestedContainer(keyedBy: AnyCodingKey.self, forKey: AnyCodingKey("quotas"))
        self.cloudAutoPostsLimit = max(
            1,
            nestedQuotas?.flexInt(["autoposts", "autoposts_limit", "cloud_autoposts"], default: 0)
                ?? c.flexInt(["autoposts_limit", "cloud_autoposts_limit", "auto_posts_limit", "cloudAutoPostsLimit"], default: fallback.cloudAutoPostsLimit)
        )
        self.commentDmRepliesLimit = max(
            1,
            nestedQuotas?.flexInt(["comment_dms", "comment_dms_limit", "auto_dms"], default: 0)
                ?? c.flexInt(["comment_dms_limit", "auto_dms_limit", "commentDmRepliesLimit"], default: fallback.commentDmRepliesLimit)
        )
        self.simulcastMinutesLimit = max(
            1,
            nestedQuotas?.flexInt(["live_simulcast_minutes", "simulcast_minutes", "live_minutes"], default: 0)
                ?? c.flexInt(["live_simulcast_minutes_limit", "simulcast_minutes_limit", "live_minutes_limit", "simulcastMinutesLimit"], default: fallback.simulcastMinutesLimit)
        )
        self.aiStudioCreditsLimit = max(
            1,
            nestedQuotas?.flexInt(["ai_generations", "ai_credits", "ai_studio_credits"], default: 0)
                ?? c.flexInt(["ai_generations_limit", "ai_credits_limit", "ai_studio_credits_limit", "aiStudioCreditsLimit"], default: fallback.aiStudioCreditsLimit)
        )
        self.vanityCodesLimit = max(
            1,
            nestedQuotas?.flexInt(["vanity_codes", "promo_codes"], default: 0)
                ?? c.flexInt(["vanity_codes_limit", "promo_codes_limit", "vanityCodesLimit"], default: fallback.vanityCodesLimit)
        )

        let parsedHighlights = c.flexStringArray(["highlights", "features", "perks", "bullets"])
        self.highlights = parsedHighlights.isEmpty ? fallback.highlights : parsedHighlights
        self.isPopular = c.flexBool(["is_popular", "isPopular", "recommended", "most_popular"], default: fallback.isPopular)
    }

    static func fallbackPlan(for code: CreatorPlanCode) -> CreatorCloudPlan {
        switch code {
        case .starter:
            return defaultPlans[0]
        case .creatorPro:
            return defaultPlans[1]
        case .studioMax:
            return defaultPlans[2]
        }
    }

    static let defaultPlans: [CreatorCloudPlan] = [
        CreatorCloudPlan(
            planCode: "starter",
            name: "Starter Free",
            badge: "FREE FOREVER",
            subtitle: "Essential partner sharing, QR standees, 10s Quick Leads & starter cloud sampler.",
            monthlyPriceAed: 0.0,
            yearlyPriceAed: 0.0,
            yearlySavingsPct: 0,
            appleProductIdMonthly: "",
            appleProductIdYearly: "",
            cloudAutoPostsLimit: 5,
            commentDmRepliesLimit: 100,
            simulcastMinutesLimit: 40,
            aiStudioCreditsLimit: 10,
            vanityCodesLimit: 1,
            highlights: [
                "Unlimited Partner Links, QR Standees & 10s Quick Leads (50% Commission)",
                "5 Cloud Auto-Posts / month (Automation Quota)",
                "100 Comment-to-DM Replies / month",
                "40 Multi-Live Simulcast Minutes / month",
                "10 AI Studio Credits & 1 Custom Promo Code"
            ],
            isPopular: false
        ),
        CreatorCloudPlan(
            planCode: "creator_pro",
            name: "Creator Pro",
            badge: "MOST POPULAR",
            subtitle: "Daily Cloud Creator Toolkit automation, viral Comment-to-DM & 15h Multi-Live relay.",
            monthlyPriceAed: 29.0,
            yearlyPriceAed: 249.0,
            yearlySavingsPct: 28,
            appleProductIdMonthly: "ae.lipslay.partnerhub.creator_pro.monthly",
            appleProductIdYearly: "ae.lipslay.partnerhub.creator_pro.yearly",
            cloudAutoPostsLimit: 90,
            commentDmRepliesLimit: 2_500,
            simulcastMinutesLimit: 900,
            aiStudioCreditsLimit: 150,
            vanityCodesLimit: 3,
            highlights: [
                "90 Cloud Auto-Posts / month (~3/day across TikTok, IG & YT)",
                "2,500 Automated Comment-to-DM Replies / month",
                "900 Simulcast Minutes / month (15 hrs Multi-Live HD relay)",
                "150 AI Studio Credits + 3 Custom Promo Codes",
                "Luxury @handle Bio-Shop Themes & Verified Pro Creator Badge"
            ],
            isPopular: true
        ),
        CreatorCloudPlan(
            planCode: "studio_max",
            name: "Studio Max VIP",
            badge: "HEAVY STREAMER",
            subtitle: "High-volume Simulcast Minutes, multi-handle automation & concierge priority.",
            monthlyPriceAed: 79.0,
            yearlyPriceAed: 699.0,
            yearlySavingsPct: 28,
            appleProductIdMonthly: "ae.lipslay.partnerhub.studio_max.monthly",
            appleProductIdYearly: "ae.lipslay.partnerhub.studio_max.yearly",
            cloudAutoPostsLimit: 300,
            commentDmRepliesLimit: 15_000,
            simulcastMinutesLimit: 3_600,
            aiStudioCreditsLimit: 600,
            vanityCodesLimit: 10,
            highlights: [
                "300 Cloud Auto-Posts / month across connected creator channels",
                "15,000 Automated Comment-to-DM Replies / month",
                "3,600 Simulcast Minutes / month (60 hrs Multi-Live HD relay)",
                "600 AI Studio Credits + 10 Custom Promo Codes",
                "Priority Multi-Live Relay Routing & Dedicated Creator Support"
            ],
            isPopular: false
        )
    ]
}

struct SubscriptionStatusResponse: Codable, Sendable, Equatable {
    var currentSubscription: CurrentCreatorSubscription
    var performanceUnlock: PerformanceUnlockProgress
    var walletUpgrade: WalletUpgradeAvailability
    var usageMeters: CreatorUsageMeters
    var plans: [CreatorCloudPlan]
    var policyNotice: String

    enum CodingKeys: String, CodingKey {
        case currentSubscription = "current_subscription"
        case performanceUnlock = "performance_unlock"
        case walletUpgrade = "wallet_upgrade"
        case usageMeters = "usage_meters"
        case plans
        case policyNotice = "policy_notice"
    }

    static let defaultPolicyNotice: String =
        "Partner links, WhatsApp sharing, QR standees, 10s Quick Leads (50% Commission), and UAE/International IBAN bank settlements are 100% free forever. Plan tiers and monthly cloud automation quotas are displayed in read-only overview mode inside the iOS app."

    init(
        currentSubscription: CurrentCreatorSubscription = CurrentCreatorSubscription(),
        performanceUnlock: PerformanceUnlockProgress = PerformanceUnlockProgress(),
        walletUpgrade: WalletUpgradeAvailability = WalletUpgradeAvailability(),
        usageMeters: CreatorUsageMeters = CreatorUsageMeters(),
        plans: [CreatorCloudPlan] = CreatorCloudPlan.defaultPlans,
        policyNotice: String = SubscriptionStatusResponse.defaultPolicyNotice
    ) {
        self.currentSubscription = currentSubscription
        self.performanceUnlock = performanceUnlock
        self.walletUpgrade = walletUpgrade
        self.usageMeters = usageMeters
        let creatorOnly = plans.filter { $0.planCode.lowercased() != "brand_growth" }
        self.plans = creatorOnly.isEmpty ? CreatorCloudPlan.defaultPlans : creatorOnly
        self.policyNotice = policyNotice
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        if let sub = try? c.decodeIfPresent(CurrentCreatorSubscription.self, forKey: AnyCodingKey("current_subscription")) {
            self.currentSubscription = sub
        } else if let subAlt = try? c.decodeIfPresent(CurrentCreatorSubscription.self, forKey: AnyCodingKey("subscription")) {
            self.currentSubscription = subAlt
        } else {
            self.currentSubscription = CurrentCreatorSubscription()
        }

        if let perf = try? c.decodeIfPresent(PerformanceUnlockProgress.self, forKey: AnyCodingKey("performance_unlock")) {
            self.performanceUnlock = perf
        } else if let perfAlt = try? c.decodeIfPresent(PerformanceUnlockProgress.self, forKey: AnyCodingKey("complimentary_unlock")) {
            self.performanceUnlock = perfAlt
        } else {
            self.performanceUnlock = PerformanceUnlockProgress()
        }

        if let walletUp = try? c.decodeIfPresent(WalletUpgradeAvailability.self, forKey: AnyCodingKey("wallet_upgrade")) {
            self.walletUpgrade = walletUp
        } else {
            self.walletUpgrade = WalletUpgradeAvailability()
        }

        if let meters = try? c.decodeIfPresent(CreatorUsageMeters.self, forKey: AnyCodingKey("usage_meters")) {
            self.usageMeters = meters
        } else if let metersAlt = try? c.decodeIfPresent(CreatorUsageMeters.self, forKey: AnyCodingKey("quotas")) {
            self.usageMeters = metersAlt
        } else {
            self.usageMeters = Self.defaultMeters(for: self.currentSubscription.planEnum)
        }

        let decodedPlans = c.flexArray(["plans", "tiers", "available_plans"], of: CreatorCloudPlan.self)
            .filter { $0.planCode.lowercased() != "brand_growth" }
        if decodedPlans.isEmpty {
            self.plans = CreatorCloudPlan.defaultPlans
        } else {
            var merged: [CreatorCloudPlan] = []
            for targetCode in CreatorPlanCode.allCases {
                if let match = decodedPlans.first(where: { $0.planCode.lowercased() != "brand_growth" && $0.planEnum == targetCode }) {
                    merged.append(match)
                } else {
                    merged.append(CreatorCloudPlan.fallbackPlan(for: targetCode))
                }
            }
            self.plans = merged
        }

        let rawNotice = c.flexString(["policy_notice", "policyNotice", "compliance_notice", "disclaimer"])
        self.policyNotice = rawNotice.isEmpty ? Self.defaultPolicyNotice : rawNotice
    }

    static func defaultMeters(for plan: CreatorPlanCode) -> CreatorUsageMeters {
        let tier = CreatorCloudPlan.fallbackPlan(for: plan)
        return CreatorUsageMeters(
            periodLabel: "Current Cycle",
            cloudAutoPostsUsed: 0,
            cloudAutoPostsLimit: tier.cloudAutoPostsLimit,
            commentDmRepliesUsed: 0,
            commentDmRepliesLimit: tier.commentDmRepliesLimit,
            simulcastMinutesUsed: 0,
            simulcastMinutesLimit: tier.simulcastMinutesLimit,
            aiStudioCreditsUsed: 0,
            aiStudioCreditsLimit: tier.aiStudioCreditsLimit
        )
    }
}

struct SubscriptionPlanIntervalRequest: Codable, Sendable {
    var planCode: String
    var billingInterval: String

    enum CodingKeys: String, CodingKey {
        case planCode = "plan_code"
        case billingInterval = "billing_interval"
    }
}

struct VerifyStorePurchaseRequest: Codable, Sendable {
    var paymentChannel: String = "apple_iap"
    var platform: String = "apple_iap"
    var planCode: String
    var billingInterval: String
    var productId: String
    var transactionId: String
    var originalTransactionId: String?
    var signedTransactionInfo: String?

    enum CodingKeys: String, CodingKey {
        case paymentChannel = "payment_channel"
        case platform
        case planCode = "plan_code"
        case billingInterval = "billing_interval"
        case productId = "product_id"
        case transactionId = "transaction_id"
        case originalTransactionId = "original_transaction_id"
        case signedTransactionInfo = "signed_transaction_info"
    }
}

struct AuthOtpSendResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var expiresInSeconds: Int

    init(ok: Bool = true, message: String = "Verification code sent!", expiresInSeconds: Int = 300) {
        self.ok = ok
        self.message = message
        self.expiresInSeconds = expiresInSeconds
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "6-digit verification code sent!")
            : topMsg
        self.expiresInSeconds = max(30, c.flexInt(["expires_in", "expires_in_seconds", "ttl"], default: 300))
    }
}

struct PasswordResetMutationResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String

    init(ok: Bool = true, message: String = "Password reset instructions sent!") {
        self.ok = ok
        self.message = message
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Password reset processed.")
            : topMsg
    }
}

struct StripeSubscriptionCheckoutResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var sessionUrl: String
    var planCode: String
    var billingInterval: String

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Cloud Creator Toolkit session prepared.")
            : topMsg
        let rawUrl = c.flexString(["checkout_url", "session_url", "url"])
        self.sessionUrl = PartnerHubApiClient.sanitizePublicUrl(rawUrl)
        self.planCode = c.flexString(["plan_code", "plan"], default: "creator_pro")
        self.billingInterval = c.flexString(["billing_interval", "interval"], default: "monthly")
    }
}

struct SubscriptionMutationResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var message: String
    var subscriptionStatus: SubscriptionStatusResponse?
    var currentSubscription: CurrentCreatorSubscription?
    var updatedSettlementBalanceAed: Double?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        self.ok = root.flexBool(["ok", "success", "status"], default: true)
        let topMsg = root.flexString(["message", "msg"])
        self.message = topMsg.isEmpty
            ? c.flexString(["message", "msg"], default: "Cloud Creator Toolkit plan updated!")
            : topMsg

        if c.contains(AnyCodingKey("usage_meters")) || c.contains(AnyCodingKey("plans")) {
            self.subscriptionStatus = try? SubscriptionStatusResponse(from: decoder)
        } else if let nestedStatus = try? c.decodeIfPresent(SubscriptionStatusResponse.self, forKey: AnyCodingKey("subscription_status")) {
            self.subscriptionStatus = nestedStatus
        } else {
            self.subscriptionStatus = nil
        }

        if let sub = try? c.decodeIfPresent(CurrentCreatorSubscription.self, forKey: AnyCodingKey("current_subscription")) {
            self.currentSubscription = sub
        } else if let sub2 = try? c.decodeIfPresent(CurrentCreatorSubscription.self, forKey: AnyCodingKey("subscription")) {
            self.currentSubscription = sub2
        } else {
            self.currentSubscription = self.subscriptionStatus?.currentSubscription
        }

        if c.contains(AnyCodingKey("settlement_balance_aed")) || c.contains(AnyCodingKey("available_balance_aed")) {
            self.updatedSettlementBalanceAed = c.flexDouble(["settlement_balance_aed", "available_balance_aed"], default: 0.0)
        } else {
            self.updatedSettlementBalanceAed = nil
        }
    }
}

// MARK: - 14. Phase 4 Core-Chat Parity, Reels Comments & Read-Only Power Pass Models

enum PartnerDateParser {
    static func iso8601String(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func parseISO8601(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: trimmed) { return d }
        let isoStd = ISO8601DateFormatter()
        isoStd.formatOptions = [.withInternetDateTime]
        if let d = isoStd.date(from: trimmed) { return d }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"] {
            df.dateFormat = fmt
            if let d = df.date(from: trimmed) { return d }
        }
        return nil
    }
}

struct PartnerMessageReaction: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String { emoji }
    var emoji: String
    var count: Int
    var reactedByMe: Bool

    init(emoji: String, count: Int = 1, reactedByMe: Bool = false) {
        self.emoji = emoji
        self.count = max(1, count)
        self.reactedByMe = reactedByMe
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        self.emoji = c.flexString(["emoji", "reaction", "icon", "char"], default: "👍")
        self.count = max(1, c.flexInt(["count", "total"], default: 1))
        self.reactedByMe = c.flexBool(["reactedByMe", "reacted_by_me", "is_mine", "mine", "by_me"], default: false)
    }
}

struct PartnerMessengerPollOption: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var text: String
    var votesCount: Int
    var isSelectedByMe: Bool

    init(id: String, text: String, votesCount: Int = 0, isSelectedByMe: Bool = false) {
        self.id = id
        self.text = text
        self.votesCount = max(0, votesCount)
        self.isSelectedByMe = isSelectedByMe
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let plainText = try? single.decode(String.self) {
            self.id = plainText
            self.text = plainText
            self.votesCount = 0
            self.isSelectedByMe = false
            return
        }
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let optText = c.flexString(["text", "label", "title", "option", "name"], default: "Option")
        self.text = optText
        let rawId = c.flexString(["id", "option_id", "index"], default: optText)
        self.id = rawId.isEmpty ? optText : rawId
        self.votesCount = max(0, c.flexInt(["votesCount", "votes_count", "votes", "count"], default: 0))
        self.isSelectedByMe = c.flexBool(["isSelectedByMe", "is_voted", "voted", "selected", "voted_by_me"], default: false)
    }
}

struct PartnerMessengerPollData: Codable, Sendable, Equatable, Hashable {
    var question: String
    var options: [PartnerMessengerPollOption]
    var allowMultiple: Bool
    var totalVotes: Int

    init(
        question: String,
        options: [PartnerMessengerPollOption],
        allowMultiple: Bool = false,
        totalVotes: Int? = nil
    ) {
        self.question = question
        self.options = options
        self.allowMultiple = allowMultiple
        self.totalVotes = totalVotes ?? options.reduce(0) { $0 + max(0, $1.votesCount) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        self.question = c.flexString(["question", "title", "prompt"], default: "Poll")
        self.allowMultiple = c.flexBool(["allowMultiple", "allow_multiple", "multiple"], default: false)
        var parsedOpts = c.flexArray(["options", "choices"], of: PartnerMessengerPollOption.self)
        if parsedOpts.isEmpty {
            let stringOpts = c.flexStringArray(["options", "choices"])
            parsedOpts = stringOpts.enumerated().map { idx, txt in
                PartnerMessengerPollOption(id: "\(idx)", text: txt, votesCount: 0, isSelectedByMe: false)
            }
        }
        self.options = parsedOpts
        let sumVotes = parsedOpts.reduce(0) { $0 + max(0, $1.votesCount) }
        self.totalVotes = max(sumVotes, c.flexInt(["totalVotes", "total_votes"], default: sumVotes))
    }
}

struct PartnerMessageLocation: Codable, Sendable, Equatable, Hashable {
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double

    init(name: String, address: String = "", latitude: Double, longitude: Double) {
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        self.name = c.flexString(["name", "location_name", "place_name", "title"], default: "Shared Location")
        self.address = c.flexString(["address", "location_address", "subtitle"], default: "")
        self.latitude = c.flexDouble(["latitude", "lat"], default: 25.2048)
        self.longitude = c.flexDouble(["longitude", "lng", "lon"], default: 55.2708)
    }

    var appleMapsURL: URL? {
        let encodedName = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Location"
        return URL(string: "https://maps.apple.com/?ll=\(latitude),\(longitude)&q=\(encodedName)")
    }
}

struct PartnerScheduledMessageItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var conversationId: String
    var conversationUuid: String
    var numericConversationId: Int?
    var peerName: String
    var body: String
    var scheduledAt: Date

    var scheduledAtIso: String {
        PartnerDateParser.iso8601String(from: scheduledAt)
    }
}

struct PartnerMessengerStatusItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var userId: Int
    var userName: String
    var userAvatar: String?
    var mediaType: String
    var mediaUrl: String?
    var text: String
    var backgroundHex: String
    var createdAt: String
    var expiresAt: String?
    var isSeen: Bool

    init(
        id: String,
        userId: Int = 0,
        userName: String = "Partner",
        userAvatar: String? = nil,
        mediaType: String = "text",
        mediaUrl: String? = nil,
        text: String = "",
        backgroundHex: String = "#161122",
        createdAt: String = "Just now",
        expiresAt: String? = nil,
        isSeen: Bool = false
    ) {
        self.id = id
        self.userId = userId
        self.userName = userName
        self.userAvatar = PartnerURLNormalizer.normalizeAssetURL(userAvatar)
        self.mediaType = mediaType
        self.mediaUrl = PartnerURLNormalizer.normalizeAssetURL(mediaUrl)
        self.text = text
        self.backgroundHex = backgroundHex
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.isSeen = isSeen
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let userObj = c.nestedObject("user") ?? c.nestedObject("author")
        self.id = c.flexString(["id", "story_id", "status_id", "uuid"], default: UUID().uuidString)
        self.userId = c.flexInt(["user_id", "author_id"], default: userObj?.flexInt(["id"], default: 0) ?? 0)
        self.userName = userObj?.flexString(["name", "full_name"])
            ?? c.flexString(["user_name", "author_name", "name"], default: "Lipslay Partner")
        let rawAvatar = userObj?.flexOptionalString(["avatar", "avatar_url", "universal_avatar_url"])
            ?? c.flexOptionalString(["user_avatar", "avatar", "avatar_url"])
        self.userAvatar = PartnerURLNormalizer.normalizeAssetURL(rawAvatar)
        let rawMedia = c.flexOptionalString(["media_url", "image_url", "file_url", "url", "media"])
        self.mediaUrl = PartnerURLNormalizer.normalizeAssetURL(rawMedia)
        let rawType = c.flexString(["media_type", "type"], default: rawMedia != nil ? "image" : "text").lowercased()
        self.mediaType = rawType
        self.text = c.flexString(["caption", "text", "body", "content", "message"], default: "")
        self.backgroundHex = c.flexString(["background_color", "bg_color", "color"], default: "#161122")
        self.createdAt = c.flexString(["created_at_human", "time_label", "created_at"], default: "Recent")
        self.expiresAt = c.flexOptionalString(["expires_at"])
        self.isSeen = c.flexBool(["is_seen", "seen", "viewed", "is_viewed"], default: false)
    }
}

struct PartnerMessengerStatusUser: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var userId: Int
    var userName: String
    var userAvatar: String?
    var isMine: Bool
    var stories: [PartnerMessengerStatusItem]

    var hasUnseenStories: Bool {
        stories.contains { !$0.isSeen }
    }

    init(
        id: String,
        userId: Int,
        userName: String,
        userAvatar: String? = nil,
        isMine: Bool = false,
        stories: [PartnerMessengerStatusItem]
    ) {
        self.id = id
        self.userId = userId
        self.userName = userName
        self.userAvatar = PartnerURLNormalizer.normalizeAssetURL(userAvatar)
        self.isMine = isMine
        self.stories = stories
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let userObj = c.nestedObject("user")
        let uid = c.flexInt(["user_id", "id"], default: userObj?.flexInt(["id"], default: 0) ?? 0)
        self.userId = uid
        let name = userObj?.flexString(["name", "full_name"])
            ?? c.flexString(["user_name", "name"], default: "Partner")
        self.userName = name
        self.id = uid > 0 ? "uid-\(uid)" : "name-\(name)"
        let rawAvatar = userObj?.flexOptionalString(["avatar", "avatar_url", "universal_avatar_url"])
            ?? c.flexOptionalString(["user_avatar", "avatar", "avatar_url"])
        self.userAvatar = PartnerURLNormalizer.normalizeAssetURL(rawAvatar)
        self.isMine = c.flexBool(["is_mine", "mine"], default: false)
        self.stories = c.flexArray(["stories", "statuses", "items"], of: PartnerMessengerStatusItem.self)
    }
}

struct PartnerStatusFeedEnvelope: Decodable, Sendable {
    let users: [PartnerMessengerStatusUser]
    let flatItems: [PartnerMessengerStatusItem]

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let directItems = try? single.decode([PartnerMessengerStatusItem].self) {
            self.users = []
            self.flatItems = directItems
            return
        }
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()

        let grouped = c.flexArray(["users", "groups", "status_users"], of: PartnerMessengerStatusUser.self)
        if !grouped.isEmpty && grouped.contains(where: { !$0.stories.isEmpty }) {
            self.users = grouped
            self.flatItems = []
            return
        }
        let flat = c.flexArray(["stories", "statuses", "feed", "items", "data"], of: PartnerMessengerStatusItem.self)
        if !flat.isEmpty {
            self.users = []
            self.flatItems = flat
            return
        }
        self.users = root.flexArray(["users", "groups"], of: PartnerMessengerStatusUser.self)
        self.flatItems = root.flexArray(["stories", "statuses", "feed"], of: PartnerMessengerStatusItem.self)
    }
}

struct PartnerCallLogItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var callId: String
    var conversationId: String
    var conversationUuid: String
    var peerUserId: Int?
    var peerName: String
    var peerAvatar: String?
    var isVideo: Bool
    var direction: String
    var status: String
    var durationSeconds: Int
    var createdAt: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let peer = c.nestedObject("peer") ?? c.nestedObject("other_user") ?? c.nestedObject("caller")
        let cid = c.flexString(["call_id", "id", "uuid"], default: UUID().uuidString)
        self.id = cid
        self.callId = cid
        self.conversationId = c.flexString(["conversation_id", "chat_id"], default: "")
        self.conversationUuid = c.flexString(["conversation_uuid", "chat_uuid"], default: self.conversationId)
        self.peerUserId = peer?.flexOptionalInt(["id", "user_id"]) ?? c.flexOptionalInt(["peer_user_id", "peer_id", "user_id"])
        self.peerName = peer?.flexString(["name", "full_name"])
            ?? c.flexString(["peer_name", "caller_name", "callee_name", "name"], default: "Lipslay Partner")
        let rawAvatar = peer?.flexOptionalString(["avatar", "avatar_url", "universal_avatar_url"])
            ?? c.flexOptionalString(["peer_avatar", "caller_avatar", "avatar", "avatar_url"])
        self.peerAvatar = PartnerURLNormalizer.normalizeAssetURL(rawAvatar)
        let typeRaw = c.flexString(["call_type", "type"], default: "audio").lowercased()
        self.isVideo = c.flexBool(["is_video", "video"]) || typeRaw == "video"
        self.direction = c.flexString(["direction", "call_direction"], default: "outgoing").lowercased()
        self.status = c.flexString(["status", "call_status"], default: "completed").lowercased()
        self.durationSeconds = max(0, c.flexInt(["duration_seconds", "duration"], default: 0))
        self.createdAt = c.flexString(["created_at_human", "time_label", "started_at", "created_at"], default: "Recent")
    }

    var formattedDuration: String {
        guard durationSeconds > 0 else { return status.capitalized }
        let m = durationSeconds / 60
        let s = durationSeconds % 60
        return String(format: "%d:%02d", m, s)
    }
}

struct PartnerCallHistoryEnvelope: Decodable, Sendable {
    let calls: [PartnerCallLogItem]

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let direct = try? single.decode([PartnerCallLogItem].self) {
            self.calls = direct
            return
        }
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let nested = c.flexArray(["calls", "call_history", "history", "items", "data"], of: PartnerCallLogItem.self)
        if !nested.isEmpty {
            self.calls = nested
        } else {
            self.calls = root.flexArray(["calls", "call_history", "history"], of: PartnerCallLogItem.self)
        }
    }
}

struct PartnerStarredMessagesEnvelope: Decodable, Sendable {
    let messages: [MessengerMessage]

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let direct = try? single.decode([MessengerMessage].self) {
            self.messages = direct
            return
        }
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let nested = c.flexArray(["messages", "starred", "items", "data"], of: MessengerMessage.self)
        if !nested.isEmpty {
            self.messages = nested
        } else {
            self.messages = root.flexArray(["messages", "starred"], of: MessengerMessage.self)
        }
    }
}

struct PartnerUploadedFileResponse: Decodable, Sendable {
    let url: String
    let fileName: String?
    let fileSize: String?
    let mimeType: String?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let rawUrl = c.flexString(["url", "file_url", "attachment_url", "path", "media_url"],
                                  default: root.flexString(["url", "file_url", "attachment_url", "path"]))
        self.url = PartnerURLNormalizer.normalizeAssetURL(rawUrl) ?? rawUrl
        self.fileName = c.flexOptionalString(["file_name", "filename", "original_name", "name"])
        self.fileSize = c.flexOptionalString(["file_size", "size_label", "formatted_size"])
        self.mimeType = c.flexOptionalString(["mime_type", "type"])
    }
}

struct PartnerReelCommentItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var userId: Int?
    var authorName: String
    var authorAvatar: String?
    var body: String
    var createdAt: String
    var likesCount: Int

    init(
        id: String = UUID().uuidString,
        userId: Int? = nil,
        authorName: String,
        authorAvatar: String? = nil,
        body: String,
        createdAt: String = "Just now",
        likesCount: Int = 0
    ) {
        self.id = id
        self.userId = userId
        self.authorName = authorName
        self.authorAvatar = PartnerURLNormalizer.normalizeAssetURL(authorAvatar)
        self.body = body
        self.createdAt = createdAt
        self.likesCount = likesCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        let user = c.nestedObject("user") ?? c.nestedObject("author")
        self.id = c.flexString(["id", "comment_id", "uuid"], default: UUID().uuidString)
        self.userId = c.flexOptionalInt(["user_id"]) ?? user?.flexOptionalInt(["id"])
        self.authorName = user?.flexString(["name", "full_name", "username"])
            ?? c.flexString(["author_name", "user_name", "name"], default: "Lipslay Creator")
        let rawAvatar = user?.flexOptionalString(["avatar", "avatar_url", "universal_avatar_url"])
            ?? c.flexOptionalString(["author_avatar", "avatar", "avatar_url"])
        self.authorAvatar = PartnerURLNormalizer.normalizeAssetURL(rawAvatar)
        self.body = c.flexString(["body", "comment", "text", "content", "message"], default: "")
        self.createdAt = c.flexString(["created_at_human", "time_label", "created_at"], default: "Just now")
        self.likesCount = max(0, c.flexInt(["likes_count", "likes"], default: 0))
    }
}

struct PartnerReelCommentsResponse: Decodable, Sendable {
    let comments: [PartnerReelCommentItem]
    let postedComment: PartnerReelCommentItem?

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let direct = try? single.decode([PartnerReelCommentItem].self) {
            self.comments = direct
            self.postedComment = nil
            return
        }
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let list = c.flexArray(["comments", "items", "data"], of: PartnerReelCommentItem.self)
        if !list.isEmpty {
            self.comments = list
        } else {
            self.comments = root.flexArray(["comments", "items"], of: PartnerReelCommentItem.self)
        }
        if let single = try? c.decodeIfPresent(PartnerReelCommentItem.self, forKey: AnyCodingKey("comment")) {
            self.postedComment = single
        } else if let singleRoot = try? root.decodeIfPresent(PartnerReelCommentItem.self, forKey: AnyCodingKey("comment")) {
            self.postedComment = singleRoot
        } else if !c.flexString(["body", "comment", "text"]).isEmpty {
            self.postedComment = try? PartnerReelCommentItem(from: decoder)
        } else {
            self.postedComment = nil
        }
    }
}

struct PartnerVipLoyaltyStatus: Codable, Sendable, Equatable {
    var hasPowerPass: Bool
    var passName: String
    var vipTierName: String
    var statusLabel: String
    var pointsBalance: Int
    var cashbackCreditAed: Double
    var validUntil: String?
    var perks: [String]
    var summaryNote: String

    init(
        hasPowerPass: Bool = false,
        passName: String = "Lipslay Power Pass",
        vipTierName: String = "Starter Partner",
        statusLabel: String = "Standard Member",
        pointsBalance: Int = 0,
        cashbackCreditAed: Double = 0.0,
        validUntil: String? = nil,
        perks: [String] = [
            "Priority Partner Support & Verified Badge",
            "Tracked 180-day Attribution Cookies",
            "Instant 50% Commission Quick-Lead Handoff"
        ],
        summaryNote: String = "Read-only membership overview synced from your Lipslay account."
    ) {
        self.hasPowerPass = hasPowerPass
        self.passName = passName
        self.vipTierName = vipTierName
        self.statusLabel = statusLabel
        self.pointsBalance = pointsBalance
        self.cashbackCreditAed = cashbackCreditAed
        self.validUntil = validUntil
        self.perks = perks
        self.summaryNote = summaryNote
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let c = root.unwrappedDataContainer()
        let passNode = c.nestedObject("power_pass") ?? c.nestedObject("pass") ?? c.nestedObject("membership")
        let vipNode = c.nestedObject("vip") ?? c.nestedObject("loyalty") ?? c

        self.hasPowerPass = c.flexBool(["has_power_pass", "power_pass_active", "is_power_pass", "is_vip", "active"])
            || (passNode?.flexBool(["active", "is_active", "enabled"]) ?? false)
        self.passName = passNode?.flexString(["name", "title"])
            ?? c.flexString(["pass_name", "plan_name", "membership_name"], default: "Lipslay Power Pass")
        self.vipTierName = vipNode.flexString(["tier_name", "vip_tier", "tier", "level", "current_tier"], default: "Partner Member")
        self.statusLabel = passNode?.flexString(["status_label", "status"])
            ?? c.flexString(["status_label", "status"], default: self.hasPowerPass ? "Active" : "Standard")
        self.pointsBalance = max(0, vipNode.flexInt(["points", "points_balance", "loyalty_points", "reward_points"], default: 0))
        self.cashbackCreditAed = max(0.0, vipNode.flexDouble(["cashback_aed", "credit_aed", "credits_aed", "loyalty_credit_aed"], default: 0.0))
        self.validUntil = passNode?.flexOptionalString(["expires_at", "valid_until", "renewal_date"])
            ?? c.flexOptionalString(["expires_at", "valid_until", "renewal_date"])

        let decodedPerks = passNode?.flexStringArray(["perks", "benefits", "features"])
            ?? c.flexStringArray(["perks", "benefits", "features"])
        self.perks = decodedPerks.isEmpty ? [
            "Priority Partner Support & Verified Badge",
            "Tracked 180-day Attribution Cookies",
            "Complimentary Creator Milestone Rewards"
        ] : decodedPerks
        self.summaryNote = c.flexString(
            ["note", "summary", "message", "description"],
            default: "Read-only Power Pass & VIP status synced with your Lipslay profile."
        )
    }
}

