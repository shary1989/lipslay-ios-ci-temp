import Foundation

/// Money parsing helpers (parity with `com.lipslay.customer.Money.kt`).
enum Money {

    /// Parse a numeric amount from a JSON value that may be a String, Int or Double.
    static func amount(_ value: Any?) -> Double {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String {
            let cleaned = s
                .replacingOccurrences(of: "AED", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: .whitespaces)
            return Double(cleaned) ?? 0
        }
        return 0
    }

    /// Format a Double in AED as `1,234.56` (or integer form when whole).
    static func format(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = value == value.rounded() ? 0 : 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }
}
