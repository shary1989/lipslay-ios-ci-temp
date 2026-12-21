import Foundation
import Contacts

/// Native iOS CNContactStore reader with +971 / 00 / 05 E.164 normalization.
/// Never logs phone numbers or names.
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

    public static func fetchNormalizedPhones(limit: Int = 1500) async -> [String] {
        do {
            let authStore = CNContactStore()
            let granted = try await authStore.requestAccess(for: .contacts)
            guard granted else { return [] }
        } catch {
            return []
        }

        return await Task.detached(priority: .userInitiated) {
            let store = CNContactStore()
            let keys: [CNKeyDescriptor] = [CNContactPhoneNumbersKey as CNKeyDescriptor]
            let req = CNContactFetchRequest(keysToFetch: keys)
            var seen = Set<String>()
            var out: [String] = []
            try? store.enumerateContacts(with: req) { contact, stop in
                for num in contact.phoneNumbers {
                    let norm = normalizePhone(num.value.stringValue)
                    if !norm.isEmpty && seen.insert(norm).inserted {
                        out.append(norm)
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
}
