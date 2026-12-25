import Foundation
import Contacts

public struct DeviceContactItem: Sendable, Hashable {
    public let name: String
    public let rawPhone: String
    public let normalizedPhone: String

    public init(name: String, rawPhone: String, normalizedPhone: String) {
        self.name = name
        self.rawPhone = rawPhone
        self.normalizedPhone = normalizedPhone
    }
}

/// Native iOS CNContactStore reader with +971 / 00 / 05 E.164 normalization.
/// Never logs phone numbers or names (LOCK-173).
public enum DeviceContactsSync {
    public static func normalizePhone(_ raw: String, defaultCountryCode: String = "971") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let hasPlus = trimmed.hasPrefix("+")
        let digits = trimmed.filter(\.isNumber)
        guard digits.count >= 7 else { return "" }
        if hasPlus { return "+" + digits }
        if digits.hasPrefix("00") && digits.count > 9 {
            return "+" + String(digits.dropFirst(2))
        }
        if digits.hasPrefix("05") && digits.count == 10 {
            return "+\(defaultCountryCode)" + String(digits.dropFirst())
        }
        if digits.hasPrefix("5") && digits.count == 9 {
            return "+\(defaultCountryCode)" + digits
        }
        return "+" + digits
    }

    public static func currentAuthorizationStatus() -> String {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        switch status {
        case .authorized:
            return "granted"
        case .denied, .restricted:
            return "denied"
        case .notDetermined:
            return "not_prompted"
        @unknown default:
            // iOS 18 .limited access
            return "ios_limited"
        }
    }

    public static func isContactsAccessGranted() -> Bool {
        let status = currentAuthorizationStatus()
        return status == "granted" || status == "ios_limited"
    }

    public static func requestAccess() async -> Bool {
        do {
            let authStore = CNContactStore()
            return try await authStore.requestAccess(for: .contacts)
        } catch {
            return false
        }
    }

    /// Reads phonebook contacts (name + rawPhone + normalizedPhone) without prompting.
    /// Caller must ensure Contacts permission is already granted.
    public static func fetchContactsWithNames(limit: Int = 50_000) async -> [DeviceContactItem] {
        guard isContactsAccessGranted() else { return [] }

        return await Task.detached(priority: .utility) {
            let store = CNContactStore()
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
            ]
            let req = CNContactFetchRequest(keysToFetch: keys)
            var seen = Set<String>()
            var out: [DeviceContactItem] = []
            try? store.enumerateContacts(with: req) { contact, stop in
                let fullName = [contact.givenName, contact.familyName]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                let cleanName = fullName.isEmpty
                    ? contact.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
                    : fullName

                for num in contact.phoneNumbers {
                    let raw = num.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    let norm = normalizePhone(raw)
                    if !norm.isEmpty && seen.insert(norm).inserted {
                        out.append(DeviceContactItem(
                            name: cleanName.isEmpty ? norm : String(cleanName.prefix(120)),
                            rawPhone: raw,
                            normalizedPhone: norm
                        ))
                        if out.count >= limit {
                            stop.pointee = true
                            return
                        }
                    }
                }
            }
            return out
        }.value
    }

    public static func fetchNormalizedPhones(limit: Int = 1500) async -> [String] {
        if !isContactsAccessGranted() {
            let granted = await requestAccess()
            guard granted else { return [] }
        }
        let items = await fetchContactsWithNames(limit: limit)
        return items.map(\.normalizedPhone)
    }
}
