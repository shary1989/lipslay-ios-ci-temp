import Foundation
import Combine

/// Error type mirroring the Android `ApiException` (message + HTTP status code).
struct ApiError: Error, LocalizedError {
    let message: String
    let code: Int

    var errorDescription: String? { message }
}

/// Shared "logged out" event bus (parity with `AuthEvents.loggedOut`).
final class AuthEvents {
    static let shared = AuthEvents()
    @Published var loggedOut = false
}

/// Versioned REST client for the Lipslay Laravel API (`https://lipslay.ae/api/`).
///
/// Mirrors `CustomerApi.kt` + `MobileApiClient.kt`:
///  - Bearer token attached automatically (Sanctum).
///  - `X-App-Platform: ios` header.
///  - Any `http://` URL is upgraded to `https://` before the request is built.
///  - HTTP 401 clears the session and flips `AuthEvents.loggedOut`.
///  - Retry with backoff on retryable transport errors and HTTP 429.
///  - Never retries `/order` POST (prevents double-booking).
class ApiClient {
    /// LOCK-147 Pillar 2: Strict Foreground-Only Presence flag attached as `X-App-Foreground: 1|0`.
    static var isAppInForeground: Bool = true

    private let session: SessionStore
    private let baseURL: String
    private let httpSession: URLSession
    private var memoryCache: [String: (timestamp: TimeInterval, json: LipslayJSON)] = [:]
    private var etagCache: [String: String] = [:]
    private let cacheLock = NSLock()

    enum ETagResult {
        case modified(LipslayJSON)
        case notModified
    }

    init(session: SessionStore, baseURL: String = AppConfig.apiBase) {
        self.session = session
        self.baseURL = baseURL

        let urlCache = URLCache(
            memoryCapacity: 20 * 1024 * 1024,
            diskCapacity: AppConfig.httpCacheBytes,
            diskPath: "lipslay_http_cache"
        )
        URLCache.shared = urlCache

        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 12
        cfg.timeoutIntervalForRequest = 25
        cfg.urlCache = urlCache
        cfg.requestCachePolicy = .useProtocolCachePolicy
        self.httpSession = URLSession(configuration: cfg)
    }

    func warmConnectionPool() {
        let warmUrl = url("/v1/reels/sounds")
        let sessionPool = httpSession
        Task.detached(priority: .utility) {
            var req = URLRequest(url: warmUrl)
            req.httpMethod = "HEAD"
            req.timeoutInterval = 8
            _ = try? await sessionPool.data(for: req)
        }
    }

    private static let nonFatal401PathFragments: [String] = [
        "/messenger", "/chat", "/broadcasting", "/notifications",
        "/presence", "/rewards", "/reels", "/stories", "/logout",
        "/calls", "/rtc-config", "/voip-token", "/push/voip-token",
        "/privacy", "/contacts/", "/cloud-space"
    ]

    // MARK: - URL building (parity with `CustomerApi.url(path:)`)

    func url(_ path: String) -> URL {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var p = path.hasPrefix("/") ? path : "/\(path)"
        if p.hasPrefix("/api/") {
            p = String(p.dropFirst("/api".count))
        }
        let combined = base + p
        if var comps = URLComponents(string: combined) {
            if comps.scheme?.lowercased() == "http" {
                comps.scheme = "https"
            }
            if let valid = comps.url {
                return valid
            }
        }
        if let encoded = combined.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           var comps = URLComponents(string: encoded) {
            if comps.scheme?.lowercased() == "http" {
                comps.scheme = "https"
            }
            if let valid = comps.url {
                return valid
            }
        }
        var fallback = URLComponents()
        fallback.scheme = "https"
        fallback.host = "lipslay.ae"
        fallback.path = "/api"
        return fallback.url ?? URL(fileURLWithPath: "/")
    }

    /// Site origin for web-parity links (parity with `CustomerApi.webUrl()`).
    func webURL(_ path: String = "") -> String {
        let origin = baseURL
            .replacingOccurrences(of: "/api/", with: "/")
            .replacingOccurrences(of: "/api", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let p = path.trimmingCharacters(in: .whitespaces)
        if p.isEmpty { return origin }
        if p.lowercased().hasPrefix("http://") || p.lowercased().hasPrefix("https://") { return p }
        return "\(origin)/\(p.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
    }

    // MARK: - HTTP verbs

    private func cachedEntry(for path: String, ttlSeconds: TimeInterval) -> LipslayJSON? {
        cacheLock.withLock {
            guard let hit = memoryCache[path],
                  Date().timeIntervalSince1970 - hit.timestamp < ttlSeconds else {
                return nil
            }
            return hit.json
        }
    }

    private func storeCacheEntry(_ json: LipslayJSON, for path: String) {
        cacheLock.withLock {
            memoryCache[path] = (Date().timeIntervalSince1970, json)
        }
    }

    func invalidateETag(for key: String) {
        cacheLock.withLock {
            etagCache.removeValue(forKey: key)
        }
    }

    func invalidateMemoryCache(prefix: String) {
        cacheLock.withLock {
            for k in memoryCache.keys where k.hasPrefix(prefix) {
                memoryCache.removeValue(forKey: k)
            }
        }
    }

    /// HTTP ETag / `If-None-Match` conditional GET (returns `.notModified` on HTTP 304 with 0 B parse).
    func getWithETag(_ path: String, etagKey: String) async throws -> ETagResult {
        var req = URLRequest(url: url(path))
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        req.setValue("customer", forHTTPHeaderField: "X-Lipslay-App")
        req.setValue(Self.isAppInForeground ? "1" : "0", forHTTPHeaderField: "X-App-Foreground")
        if let token = session.token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let savedETag = cacheLock.withLock({ etagCache[etagKey] }), !savedETag.isEmpty {
            req.setValue(savedETag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await httpSession.data(for: req)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if status == 304 {
            return .notModified
        }
        let json = Self.parse(data)
        if status == 401 && !path.hasSuffix("/logout") {
            let lowerPath = path.lowercased()
            let isNonFatalBackgroundPath = Self.nonFatal401PathFragments.contains(where: { lowerPath.contains($0) })
            await MainActor.run {
                if session.isLoggedIn && !isNonFatalBackgroundPath && !BiometricService.shared.isWithinOneHourKeepAlive {
                    AuthEvents.shared.loggedOut = true
                    session.clear()
                }
            }
        }
        guard (200..<300).contains(status) else {
            throw ApiError(message: Self.message(json, fallback: "Request failed"), code: status)
        }
        if let respETag = http?.value(forHTTPHeaderField: "ETag"), !respETag.isEmpty {
            cacheLock.withLock { etagCache[etagKey] = respETag }
        }
        return .modified(json)
    }

    func get(_ path: String, ttlSeconds: TimeInterval = 0) async throws -> LipslayJSON {
        if ttlSeconds > 0, let cached = cachedEntry(for: path, ttlSeconds: ttlSeconds) {
            return cached
        }
        let result = try await request("GET", path: path, body: nil)
        if ttlSeconds > 0 {
            storeCacheEntry(result, for: path)
        }
        return result
    }

    func post(_ path: String, _ body: [String: Any] = [:]) async throws -> LipslayJSON {
        try await request("POST", path: path, body: body)
    }

    func postOnce(_ path: String, _ body: [String: Any] = [:]) async throws -> LipslayJSON {
        try await request("POST", path: path, body: body, maxRetries: 0)
    }

    func put(_ path: String, _ body: [String: Any] = [:]) async throws -> LipslayJSON {
        try await request("PUT", path: path, body: body)
    }

    func patch(_ path: String, _ body: [String: Any] = [:]) async throws -> LipslayJSON {
        try await request("PATCH", path: path, body: body)
    }

    func delete(_ path: String, _ body: [String: Any] = [:]) async throws -> LipslayJSON {
        try await request("DELETE", path: path, body: body)
    }

    /// Probes `/account/me-summary` (fallback `/getprofile`) using an explicit saved-account Bearer token
    /// without mutating the active `SessionStore` token or firing `AuthEvents.loggedOut` on HTTP 401.
    func probeProfile(withBearerToken candidateToken: String) async -> LipslayJSON? {
        let clean = candidateToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        for path in ["/account/me-summary", "/getprofile"] {
            var req = URLRequest(url: url(path))
            req.httpMethod = "GET"
            req.timeoutInterval = 8
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("ios", forHTTPHeaderField: "X-App-Platform")
            req.setValue("customer", forHTTPHeaderField: "X-Lipslay-App")
            req.setValue(Self.isAppInForeground ? "1" : "0", forHTTPHeaderField: "X-App-Foreground")
            req.setValue("Bearer \(clean)", forHTTPHeaderField: "Authorization")
            if let (data, response) = try? await httpSession.data(for: req),
               let status = (response as? HTTPURLResponse)?.statusCode,
               (200..<300).contains(status) {
                let parsed = Self.parse(data)
                let u = parsed.json("user").raw != nil ? parsed.json("user") : (parsed.json("data").raw != nil ? parsed.json("data") : parsed)
                if u.int("id") > 0 {
                    return u
                }
            }
        }
        return nil
    }

    struct MultipartFile {
        let fieldName: String
        let filename: String
        let mimeType: String
        let data: Data
    }

    /// Multipart file upload (avatar, review photo, chat media, stories, reels).
    func postMultipart(_ path: String,
                       fileData: Data,
                       filename: String,
                       fieldName: String = "file",
                       mimeType: String = "image/jpeg",
                       extras: [String: String] = [:]) async throws -> LipslayJSON {
        try await postMultipart(
            path,
            files: [MultipartFile(fieldName: fieldName, filename: filename, mimeType: mimeType, data: fileData)],
            extras: extras
        )
    }

    /// Multi-file multipart upload (e.g. KYC document + selfie).
    func postMultipart(_ path: String,
                       files: [MultipartFile],
                       extras: [String: String] = [:]) async throws -> LipslayJSON {
        let boundary = "Boundary-\(UUID().uuidString)"
        var req = URLRequest(url: url(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        req.setValue("customer", forHTTPHeaderField: "X-Lipslay-App")
        req.setValue(Self.isAppInForeground ? "1" : "0", forHTTPHeaderField: "X-App-Foreground")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let token = session.token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        var body = Data()
        for (key, val) in extras {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(val)\r\n".data(using: .utf8)!)
        }
        for file in files {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(file.fieldName)\"; filename=\"\(file.filename)\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: \(file.mimeType)\r\n\r\n".data(using: .utf8)!)
            body.append(file.data)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        let (data, response) = try await httpSession.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = Self.parse(data)
        guard (200..<300).contains(status) else {
            throw ApiError(message: Self.message(json, fallback: "Upload failed"), code: status)
        }
        return json
    }

    private func request(_ method: String,
                         path: String,
                         body: [String: Any]?,
                         attempt: Int = 0,
                         maxRetries: Int = 1) async throws -> LipslayJSON {
        var req = URLRequest(url: url(path))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        req.setValue("customer", forHTTPHeaderField: "X-Lipslay-App")
        req.setValue(Self.isAppInForeground ? "1" : "0", forHTTPHeaderField: "X-App-Foreground")
        if let token = session.token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body = body {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = body.jsonData
        }

        let isCreateOrder = (path == "/order" || path.hasSuffix("/order")) && method == "POST"
        let effectiveRetries = isCreateOrder ? 0 : maxRetries

        do {
            let (data, response) = try await httpSession.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = Self.parse(data)

            if status == 401 && !path.hasSuffix("/logout") {
                let lowerPath = path.lowercased()
                let isNonFatalBackgroundPath = Self.nonFatal401PathFragments.contains(where: { lowerPath.contains($0) })
                await MainActor.run {
                    if session.isLoggedIn && !isNonFatalBackgroundPath && !BiometricService.shared.isWithinOneHourKeepAlive {
                        AuthEvents.shared.loggedOut = true
                        session.clear()
                    }
                }
            }
            if status == 429 && attempt < 2 && !isCreateOrder {
                try await Task.sleep(nanoseconds: UInt64(900 * (attempt + 1)) * 1_000_000)
                return try await request(method, path: path, body: body, attempt: attempt + 1, maxRetries: effectiveRetries)
            }

            // Parity with `CustomerApi.postOnce`: check `/order` response integrity
            if isCreateOrder {
                let ids = Booking.orderIds(from: json)
                let excluded = json.jsonArray("excludedServices")
                let hasMsg = !json.string("msg").isEmpty || !json.string("error").isEmpty
                let bookingFail = status == 201 || (hasMsg && ids.isEmpty) || !excluded.isEmpty || ((200..<300).contains(status) && ids.isEmpty)
                if bookingFail {
                    throw ApiError(message: Self.message(json, fallback: "Booking could not be completed."), code: 422)
                }
            }

            guard (200..<300).contains(status) else {
                throw ApiError(message: Self.message(json, fallback: "Request failed"), code: status)
            }
            return json
        } catch let e as ApiError {
            throw e
        } catch {
            if attempt < effectiveRetries {
                try? await Task.sleep(nanoseconds: 300_000_000)
                return try await request(method, path: path, body: body, attempt: attempt + 1, maxRetries: effectiveRetries)
            }
            if Self.isOfflineTransportError(error) && Self.isSafeOfflineQueueable(method: method, path: path) {
                let queuedBody = body ?? [:]
                await MainActor.run {
                    CustomerOfflineActionQueue.shared.enqueue(method: method, path: path, body: queuedBody)
                }
                return LipslayJSON([
                    "ok": false,
                    "queued_offline": true,
                    "message": "Saved offline — will complete automatically when back online."
                ])
            }
            throw ApiError(message: formatNetworkError(error), code: 503)
        }
    }

    // MARK: - Parsing + error mapping (parity with `parse()` / `failMessage()`)

    static func parse(_ data: Data) -> LipslayJSON {
        if let obj = try? JSONSerialization.jsonObject(with: data) {
            if let arr = obj as? [Any] {
                return LipslayJSON(["items": arr, "data": arr])
            }
            return LipslayJSON(obj)
        }
        let body = String(data: data, encoding: .utf8) ?? ""
        return LipslayJSON(["message": body])
    }

    static func message(_ json: LipslayJSON, fallback: String) -> String {
        if let errs = json.json("errors").object, !errs.isEmpty {
            for val in errs.values {
                if let arr = val as? [Any], let msg = arr.first as? String, !msg.isEmpty {
                    return stripHTML(msg)
                } else if let msg = val as? String, !msg.isEmpty {
                    return stripHTML(msg)
                }
            }
        }
        for k in ["message", "msg", "error"] {
            let m = json.string(k)
            if !m.isEmpty {
                let cleaned = stripHTML(m)
                if !cleaned.isEmpty && !cleaned.hasPrefix("{") && !cleaned.hasPrefix("[") {
                    if cleaned.caseInsensitiveCompare("Server Error") == .orderedSame
                        || cleaned.caseInsensitiveCompare("Internal Server Error") == .orderedSame {
                        return fallback.isEmpty ? "Unable to complete request. Please try again." : fallback
                    }
                    if cleaned.lowercased().contains("too many attempts") {
                        return "Connecting… please wait a moment."
                    }
                    return cleaned
                }
            }
        }
        return fallback
    }

    static func stripHTML(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = s.lowercased()
        if lower.contains("<!doctype") || lower.contains("<html") || lower.contains("<body") || lower.contains("<head") {
            return ""
        }
        return s.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func formatNetworkError(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut:
                return "Connection timed out. Please check your internet connection and try again."
            case NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost,
                 NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
                return "Unable to connect to Lipslay server. Please check your internet connection."
            default:
                return "Network error occurred. Please check your connection."
            }
        }
        return "No internet connection. Please check your network and try again."
    }

    private static func isOfflineTransportError(_ error: Error) -> Bool {
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else { return false }
        switch ns.code {
        case NSURLErrorNotConnectedToInternet,
             NSURLErrorNetworkConnectionLost,
             NSURLErrorTimedOut,
             NSURLErrorCannotFindHost,
             NSURLErrorCannotConnectToHost,
             NSURLErrorDNSLookupFailed,
             NSURLErrorDataNotAllowed,
             NSURLErrorInternationalRoamingOff:
            return true
        default:
            return false
        }
    }

    private static func isSafeOfflineQueueable(method: String, path: String) -> Bool {
        let upper = method.uppercased()
        guard upper == "POST" || upper == "DELETE" else { return false }
        let lower = path.lowercased()
        let blocked = [
            "/order", "/checkout", "/wallet", "/stripe",
            "/auth", "/login", "/otp", "/play-billing",
            "/apple-pay", "/tip", "/gift", "/password"
        ]
        if blocked.contains(where: { lower.contains($0) }) {
            return false
        }
        let allowed = [
            "/favorite", "/notifications/mark-read", "/notifications/read",
            "/read", "/like", "/save", "/follow", "/unfollow"
        ]
        return allowed.contains(where: { lower.contains($0) })
    }
}
