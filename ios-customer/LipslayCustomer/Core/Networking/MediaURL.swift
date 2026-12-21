import Foundation

/// Media URL resolution — an exact port of the Android `lipslayMedia()` and
/// `lipslayMediaThumb()` helpers in `CustomerApi.kt`.
///
/// The critical rule replicated here: **any absolute `http://` media URL is
/// automatically upgraded to `https://`**. Legacy records may still return
/// `http://` URLs, and iOS App Transport Security (ATS) blocks cleartext, so this
/// upgrade must happen before the URL is ever handed to `URLSession` / `AsyncImage`.
enum MediaURL {

    /// Port of `lipslayMedia(path:edgePx:)`.
    static func resolve(_ path: String) -> String {
        let cleanPath = path
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/img/staff-images/", with: "/staff-images/")
            .replacingOccurrences(of: "/images/staff/", with: "/staff-images/")
            .replacingOccurrences(of: "/images/categories/", with: "/images/home-cats/")
            .replacingOccurrences(of: "/staff-images/nazia.jpg", with: "/images/specialists/nazia.webp")
            .replacingOccurrences(of: "65b4ab5461f775e092169a6c27c44bd3.jpg", with: "/images/specialists/nazia.webp")
            .replacingOccurrences(of: "/staff-images/simran.jpg", with: "/images/specialists/simran.webp")
            .replacingOccurrences(of: "ca239cdbde48c14e634b95c99c429949.jpg", with: "/images/specialists/simran.webp")
            .replacingOccurrences(of: "/staff-images/mahak.jpg", with: "/images/specialists/mahak.webp")
            .replacingOccurrences(of: "images/home-cats/expert-mahak.webp", with: "/images/specialists/mahak.webp")
            .replacingOccurrences(of: "/staff-images/ali.jpg", with: "/images/specialists/mr-ali.webp")
            .replacingOccurrences(of: "ali_profile.jpg", with: "/images/specialists/mr-ali.webp")

        if cleanPath.isEmpty || cleanPath.caseInsensitiveCompare("null") == .orderedSame
            || cleanPath.caseInsensitiveCompare("nil") == .orderedSame
            || cleanPath.lowercased().hasPrefix("data:image/") {
            return ""
        }
        if cleanPath.hasPrefix("file://") || cleanPath.hasPrefix("content://") {
            return cleanPath
        }
        let beforeQuery = cleanPath.components(separatedBy: "?").first ?? cleanPath
        if beforeQuery.lowercased().hasSuffix(".svg") {
            return "https://lipslay.ae/images/home-cats/beauty.webp"
        }
        if cleanPath.lowercased().contains("source.unsplash.com") {
            return "https://lipslay.ae/images/home-cats/beauty.webp"
        }

        let origin = AppConfig.apiBase
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .replacingOccurrences(of: "/api", with: "")

        let absolute: String
        if cleanPath.lowercased().hasPrefix("http://") || cleanPath.lowercased().hasPrefix("https://") {
            if let u = URL(string: cleanPath) {
                let host = (u.host ?? "").lowercased()
                let local = host.contains("lipslaycom.test") || host == "localhost"
                    || host == "127.0.0.1" || host == "192.168.0.111" || host.hasSuffix(".test")
                if local {
                    let query = u.query.map { "?\($0)" } ?? ""
                    absolute = origin.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + u.path + query
                } else if cleanPath.lowercased().hasPrefix("http://") {
                    // Upgrade http:// -> https:// (ATS blocks cleartext).
                    absolute = "https://" + String(cleanPath.dropFirst("http://".count))
                } else {
                    absolute = cleanPath
                }
            } else {
                absolute = cleanPath.lowercased().hasPrefix("http://")
                    ? "https://" + String(cleanPath.dropFirst("http://".count))
                    : cleanPath
            }
        } else {
            let p: String
            let ext = (beforeQuery as NSString).pathExtension.lowercased()
            let lowerName = beforeQuery.lowercased()
            if cleanPath.hasPrefix("/") {
                p = cleanPath
            } else if !cleanPath.contains("/") && ["jpg", "jpeg", "png", "webp"].contains(ext) {
                if lowerName.hasPrefix("app_ad_") || lowerName.hasPrefix("ws_") || lowerName.hasPrefix("wsp_") || lowerName.hasPrefix("service") {
                    p = "/service-images/\(cleanPath)"
                } else {
                    p = "/staff-images/\(cleanPath)"
                }
            } else {
                p = "/\(cleanPath)"
            }
            absolute = origin.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + p
        }
        return thumb(absolute)
    }

    /// Resolves any relative or absolute media/audio/video path against `https://lipslay.ae/` and returns a safe `URL`.
    static func resolveURL(_ path: String) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("file://"), let fileURL = URL(string: trimmed) {
            return fileURL
        }
        let resolved = resolve(trimmed)
        guard !resolved.isEmpty else { return nil }
        if let direct = URL(string: resolved) {
            return upgradedURL(direct)
        }
        if let encoded = resolved.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: encoded) {
            return upgradedURL(url)
        }
        return nil
    }

    /// Port of `lipslayMediaThumb(url:)` — never rewrite `/staff-images/` to `/img/staff-images/`.
    static func thumb(_ url: String) -> String {
        url.replacingOccurrences(of: "/img/staff-images/", with: "/staff-images/")
    }

    /// Absolute-URL upgrade guard used by the networking layer (parity with the
    /// OkHttp interceptor added to `LipslayCustomerApp.newImageLoader()`).
    static func upgradedURL(_ url: URL) -> URL {
        guard url.scheme?.lowercased() == "http" else { return url }
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        comps?.scheme = "https"
        return comps?.url ?? url
    }
}
