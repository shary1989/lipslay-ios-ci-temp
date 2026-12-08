import Foundation
import Combine

/// Shared dependency container. Owns the session + API client and exposes lazily
/// constructed feature services (parity with the Android `LipslayCustomerApp`
/// application class that owns `SessionStore`).
final class AppEnvironment: ObservableObject {
    static let shared = AppEnvironment()

    let session = SessionStore.shared
    let api = ApiClient(session: SessionStore.shared)

    private init() {}

    // Lazy feature services (constructed once, on first access on the MainActor).
    @MainActor lazy var auth = AuthViewModel(api: api, session: session)
    @MainActor lazy var home = HomeViewModel(api: api, session: session)
    @MainActor lazy var wallet = WalletViewModel(api: api)
    @MainActor lazy var services = ServicesViewModel(api: api)
    @MainActor lazy var bookings = BookingsViewModel(api: api)
}
