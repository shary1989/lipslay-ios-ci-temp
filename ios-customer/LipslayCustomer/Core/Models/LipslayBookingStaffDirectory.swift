import Foundation

/// Canonical Lipslay Official 4-Staff Package Routing, Phone Validation & Gift Wallet Policy
/// (`LOCK-254` / `LOCK-14` parity with Android `LipslayBookingStaffDirectory.kt` & `PromoWalletPolicyConfig`).
struct BookingSpecialistOption: Identifiable, Equatable, Hashable {
    let userId: Int
    let staffId: Int
    let name: String
    let slug: String
    let roleLabel: String
    let avatarUrl: String
    let rating: String
    let genderServed: String
    let isOfficialLipslayStaff: Bool

    var id: Int { userId }
}

enum LipslayBookingStaffDirectory {
    static let lipslayAgencyUserId = 12331
    static let simranUserId = 2
    static let naziaUserId = 50504
    static let mahakUserId = 2567
    static let mrZainUserId = 11874
    private static let mrAliLahoreUserId = 2865

    static let officialPackageUserIds: Set<Int> = [
        simranUserId,
        naziaUserId,
        mahakUserId,
        mrZainUserId
    ]

    private static let receptionistTokens: [String] = [
        "aqsa", "saman", "ayesha", "zainab", "nadia"
    ]

    static let simran = BookingSpecialistOption(
        userId: simranUserId,
        staffId: 1,
        name: "Simran",
        slug: "simran",
        roleLabel: "Ladies Salon & Spa",
        avatarUrl: "https://lipslay.ae/uploads/staff-avatars/staff_dp_2_polished.webp",
        rating: "5.0",
        genderServed: "Female",
        isOfficialLipslayStaff: true
    )

    static let nazia = BookingSpecialistOption(
        userId: naziaUserId,
        staffId: 4291,
        name: "Nazia",
        slug: "nazia",
        roleLabel: "Ladies, Bridal & Hammam",
        avatarUrl: "https://lipslay.ae/uploads/staff-avatars/staff_dp_50504_polished.webp",
        rating: "5.0",
        genderServed: "Female",
        isOfficialLipslayStaff: true
    )

    static let mahak = BookingSpecialistOption(
        userId: mahakUserId,
        staffId: 19358,
        name: "Mahak",
        slug: "mahak",
        roleLabel: "Ladies & Gents Spa · Salon",
        avatarUrl: "https://lipslay.ae/uploads/staff-avatars/staff_dp_2567_polished.webp",
        rating: "5.0",
        genderServed: "Both",
        isOfficialLipslayStaff: true
    )

    static let mrZain = BookingSpecialistOption(
        userId: mrZainUserId,
        staffId: 19317,
        name: "Mr. Zain",
        slug: "mr-zain",
        roleLabel: "Gents Grooming & Spa",
        avatarUrl: "https://lipslay.ae/staff-images/staff_dp_11874_1797114645_e661353cce.webp",
        rating: "5.0",
        genderServed: "Both",
        isOfficialLipslayStaff: true
    )

    static let officialPackageSpecialists: [BookingSpecialistOption] = [
        simran, nazia, mahak, mrZain
    ]

    static func normalizeToUserId(_ rawId: Int) -> Int {
        switch rawId {
        case 1, 19318, 57630: return simranUserId
        case 4291, 19319, 57632: return naziaUserId
        case 19358, 19320, 57631: return mahakUserId
        case 19317, 19327, 19510, 57731: return mrZainUserId
        case 4312: return lipslayAgencyUserId
        case 19198, 19316, 19326, 57629: return mrAliLahoreUserId
        default: return rawId
        }
    }

    static func isOfficialPackageSpecialist(_ rawId: Int) -> Bool {
        officialPackageUserIds.contains(normalizeToUserId(rawId))
    }

    static func isExcludedFromUaeBookingPicker(
        rawId: Int,
        name: String = "",
        email: String = "",
        slug: String = "",
        countryCode: String = "",
        city: String = ""
    ) -> Bool {
        let uid = normalizeToUserId(rawId)
        if uid <= 0 || uid == lipslayAgencyUserId || uid == mrAliLahoreUserId {
            return true
        }
        if countryCode.caseInsensitiveCompare("PK") == .orderedSame ||
            city.localizedCaseInsensitiveContains("lahore") {
            return true
        }
        let combined = "\(name) \(email) \(slug)".lowercased()
        if combined.contains("lipslay official") || slug.lowercased() == "lipslay" {
            return true
        }
        if combined.contains("mr ali") || combined.contains("mr-ali") || combined.contains("ali@lipslay") {
            return true
        }
        for token in receptionistTokens {
            if combined.range(of: "\\b\(token)\\d*\\b", options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    static func isLipslayPackageBooking(
        serviceNames: [String],
        initialExpertId: Int = 0
    ) -> Bool {
        if normalizeToUserId(initialExpertId) == lipslayAgencyUserId { return true }
        let joined = serviceNames.joined(separator: " ").lowercased()
        let tokens = ["package", "combo", "bundle", "17 service", "mega home", "bridal glow", "hammam package", "royal package", "o3+"]
        return tokens.contains(where: { joined.contains($0) })
    }

    static func preferredSpecialist(for serviceNames: [String], currentExpertId: Int?) -> BookingSpecialistOption {
        if let raw = currentExpertId, raw > 0 {
            let norm = normalizeToUserId(raw)
            if let exact = officialPackageSpecialists.first(where: { $0.userId == norm }) {
                return exact
            }
        }
        let joined = serviceNames.joined(separator: " ").lowercased()
        let isMens = ["men's", "mens", "gents", "barber", "beard", "male"].contains(where: { joined.contains($0) })
        if isMens {
            return mrZain
        }
        return simran
    }

    /// Normalizes a UAE / international booking phone number and validates 9..15 digits (`LOCK-254`).
    static func normalizedBookingPhone(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("@") else { return nil }
        let digits = trimmed.filter(\.isNumber)
        guard digits.count >= 9, digits.count <= 15 else { return nil }
        if digits.hasPrefix("00") {
            return "+\(digits.dropFirst(2))"
        }
        if digits.hasPrefix("971") {
            return "+\(digits)"
        }
        if digits.hasPrefix("05") && digits.count == 10 {
            return "+971\(digits.dropFirst())"
        }
        if digits.hasPrefix("5") && digits.count == 9 {
            return "+971\(digits)"
        }
        return trimmed.hasPrefix("+") ? "+\(digits)" : "+\(digits)"
    }

    static func containsEmailLikeAddress(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).contains("@")
    }

    /// Extracts canonical `HH:mm` start time from slot strings like `"10:00 AM - 11:00 AM"`, `"14:00 – 15:00"`, or `"10:00"`.
    static func extractSlotStartTime(_ slot: String) -> String {
        let cleaned = slot.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        let firstPart = cleaned
            .replacingOccurrences(of: "–", with: "-")
            .components(separatedBy: "-")
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? cleaned

        let inFmt12 = DateFormatter()
        inFmt12.locale = Locale(identifier: "en_US_POSIX")
        inFmt12.dateFormat = "h:mm a"
        let outFmt24 = DateFormatter()
        outFmt24.locale = Locale(identifier: "en_US_POSIX")
        outFmt24.dateFormat = "HH:mm"
        if let d = inFmt12.date(from: firstPart.uppercased()) {
            return outFmt24.string(from: d)
        }
        let inFmt24 = DateFormatter()
        inFmt24.locale = Locale(identifier: "en_US_POSIX")
        inFmt24.dateFormat = "H:mm"
        if let d = inFmt24.date(from: firstPart) {
            return outFmt24.string(from: d)
        }
        return firstPart
    }

    /// Computes exact 12.5% Gift Wallet slice & rollover (Abu Dhabi = 0.00, matching Android `GiftWalletAutoApplyAndBookingFlowTest`).
    static func computeGiftShareSlice(
        subtotalAed: Double,
        giftBalanceAed: Double,
        city: String,
        ratePct: Double = 12.5
    ) -> (slice: Double, remaining: Double) {
        if city.localizedCaseInsensitiveContains("abu dhabi") {
            return (0.0, max(0.0, giftBalanceAed))
        }
        guard subtotalAed > 0, giftBalanceAed > 0 else {
            return (0.0, max(0.0, giftBalanceAed))
        }
        let rawSlice = (subtotalAed * (ratePct / 100.0) * 100.0).rounded() / 100.0
        let slice = min(giftBalanceAed, rawSlice)
        let rem = max(0.0, ((giftBalanceAed - slice) * 100.0).rounded() / 100.0)
        return (slice, rem)
    }
}
