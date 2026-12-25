import Foundation

/// Central runtime configuration for the Lipslay iOS Customer app.
/// Mirrors `android-customer` `BuildConfig` + `data/AppConfig.kt` semantics.
enum AppConfig {

    // MARK: - Networking (parity with android-customer `build.gradle.kts`)

    /// Base REST origin. Every endpoint resolves to `https://lipslay.ae/api/<path>`.
    static let apiBase = "https://lipslay.ae/api/"

    /// Web/media origin (no trailing slash) used to resolve relative asset URLs.
    static let origin = "https://lipslay.ae"

    /// `/api/v1/mobile` surface (mirrors `MobileApiClient`).
    static let mobileBase = apiBase.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/mobile"

    // MARK: - Realtime (Soketi / Pusher protocol — parity with `build.gradle.kts`)

    static let pusherAppKey = "lipslay-prod-key"
    static let pusherHost = "sockets.lipslay.ae"
    static let pusherPort = 443
    static let pusherUseTLS = true
    static let pusherAuthEndpoint = "https://lipslay.ae/api/broadcasting/auth"

    // MARK: - Google Sign-In (iOS Client ID)

    /// ⚠️ This MUST be an **iOS** OAuth client ID configured in `Info.plist` (`GIDClientID`)
    /// (APIs & Services → Credentials → OAuth client ID → Application type: iOS).
    /// When absent or empty, `AuthViewModel` automatically falls back to the
    /// Web OAuth flow (`/api/auth/google/mobile-poll`) just like Android v1.0.97.
    static var googleIOSClientID: String {
        Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String ?? ""
    }

    // MARK: - Stripe (LIVE ONLY — see Production Lock LOCK-09)

    /// Stripe publishable key. The backend returns the authoritative key at runtime
    /// (`pk` / `publishable_key` from wallet/checkout payloads). This fallback is
    /// intentionally empty: NEVER hard-code `pk_test_` here.
    static let stripeFallbackPublishableKey = ""

    /// LOCK-163 Billing Policy: 100% Live Stripe + Lipslay Wallet only (Apple SDK / Apple Pay disabled).
    static let APPLE_SDK_ENABLED = false
    static let APPLE_PAY_ENABLED = false

    // MARK: - Media

    /// HTTP cache budget in bytes (parity with the Android OkHttp 50MB HTTP cache).
    static let httpCacheBytes = 50 * 1024 * 1024

    // MARK: - App metadata (reads dynamically from Info.plist / project.yml)

    static let versionName = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.5.11"
    static let versionCode = Int((Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1535") ?? 1535
    static let bundleID = "com.lipslay.Customerapp"

    // MARK: - Active Service Scopes (LOCK-145: Maintenance & Healthcare purged; LOCK-153: Cleaning geo-fenced to Abu Dhabi)

    static let masterScopes: [(slug: String, title: String, subtitle: String)] = [
        ("beauty", "✨ Beauty & Salon", "Home Salon, Bridal, Nails, Lashes & Spa"),
        ("cleaning", "🧹 Cleaning & Maids", "1–4 Cleaners, Deep Cleaning & Sanitization (Abu Dhabi)"),
    ]

    // MARK: - Canonical UAE Cities (All 7 UAE Emirates)

    static let uaeCities: [(slug: String, name: String)] = [
        ("all", "🇦🇪 All 7 UAE Emirates"),
        ("dubai", "Dubai"),
        ("abu-dhabi", "Abu Dhabi"),
        ("sharjah", "Sharjah"),
        ("ajman", "Ajman"),
        ("ras-al-khaimah", "Ras Al Khaimah"),
        ("fujairah", "Fujairah"),
        ("umm-al-quwain", "Umm Al Quwain"),
    ]
}
