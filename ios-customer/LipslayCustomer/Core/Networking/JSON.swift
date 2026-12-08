import Foundation

/// Lightweight JSON wrapper mirroring the `org.json` ergonomics used by the
/// Android `CustomerApi`. Wraps the raw `JSONSerialization` output and exposes
/// null-safe typed accessors.
struct LipslayJSON {
    let raw: Any?

    init(_ raw: Any?) {
        self.raw = raw == nil || raw is NSNull ? nil : raw
    }

    init?(data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        self.init(obj)
    }

    init?(string: String) {
        guard let data = string.data(using: .utf8) else { return nil }
        self.init(data: data)
    }

    // MARK: - Casts

    var object: [String: Any]? { raw as? [String: Any] }
    var array: [Any]? { raw as? [Any] }
    var string: String? { raw as? String }
    var number: NSNumber? { raw as? NSNumber }
    var bool: Bool {
        if let b = raw as? Bool { return b }
        if let n = number { return n.boolValue }
        if let s = string?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            return s == "true" || s == "1" || s == "yes"
        }
        return false
    }
    var int: Int {
        if let n = number { return n.intValue }
        if let s = string?.trimmingCharacters(in: .whitespacesAndNewlines) {
            if let i = Int(s) { return i }
            if let d = Double(s) { return Int(d) }
        }
        return 0
    }
    var double: Double {
        if let n = number { return n.doubleValue }
        if let s = string?.trimmingCharacters(in: .whitespacesAndNewlines) {
            let clean = s.replacingOccurrences(of: "AED", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let d = Double(clean) { return d }
        }
        return 0
    }

    // MARK: - Keyed accessors

    func value(_ key: String) -> LipslayJSON {
        LipslayJSON(object?[key])
    }

    func string(_ key: String, default fallback: String = "") -> String {
        if let s = value(key).string { return s }
        let n = value(key).number
        if let n = n { return n.stringValue }
        return fallback
    }

    func int(_ key: String, default fallback: Int = 0) -> Int {
        guard object?[key] != nil, !(object?[key] is NSNull) else { return fallback }
        return value(key).int
    }

    func double(_ key: String, default fallback: Double = 0) -> Double {
        let v = value(key).double
        return object?[key] == nil ? fallback : v
    }

    func bool(_ key: String, default fallback: Bool = false) -> Bool {
        object?[key] == nil ? fallback : value(key).bool
    }

    func json(_ key: String) -> LipslayJSON {
        value(key)
    }

    func jsonArray(_ key: String) -> [LipslayJSON] {
        (value(key).array ?? []).map { LipslayJSON($0) }
    }

    func stringArray(_ key: String) -> [String] {
        (value(key).array ?? []).compactMap { LipslayJSON($0).string }
    }

    // MARK: - Collection helpers

    var jsonObjects: [LipslayJSON] {
        (array ?? []).map { LipslayJSON($0) }
    }

    func array(_ key: String) -> [LipslayJSON] {
        jsonArray(key)
    }

    /// Money value across a list of candidate keys (mirrors `JSONObject.money()`).
    func money(_ keys: String...) -> String {
        for k in keys {
            guard object?[k] != nil, !(object?[k] is NSNull) else { continue }
            let d = double(k)
            if d > 0 && !d.isNaN {
                return String(format: d == d.rounded() ? "%.0f" : "%.2f", d)
            }
            let s = string(k).trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty && s != "null" && s != "0" && s != "0.0" && s != "0.00" { return s }
        }
        return ""
    }
}

// MARK: - Serializable request body

extension Dictionary where Key == String, Value == Any {
    var jsonData: Data? {
        try? JSONSerialization.data(withJSONObject: self, options: [])
    }
}

extension Array {
    var jsonData: Data? {
        try? JSONSerialization.data(withJSONObject: self, options: [])
    }
}
