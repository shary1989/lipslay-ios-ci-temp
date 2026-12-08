import Foundation
import Combine

/// Home feed view model (parity with `HomeViewModel` + cache-first `getHome`).
@MainActor
final class HomeViewModel: ObservableObject {
    private let api: ApiClient
    private let session: SessionStore

    @Published var data: HomeData?
    @Published var isLoading = false
    @Published var error: String?

    private let maxAge: TimeInterval = 90

    init(api: ApiClient, session: SessionStore) {
        self.api = api
        self.session = session
    }

    func load(refresh: Bool = false) async {
        // Cache-first (parity with `getHome`): fresh cache < 90s is returned instantly.
        if !refresh, let cached = session.homeJSON {
            data = HomeData.from(LipslayJSON(cached))
            if Date().timeIntervalSince1970 - session.homeCachedAt < maxAge { return }
        }
        if data == nil { isLoading = true }
        defer { isLoading = false }

        do {
            let city = (session.selectedCity.isEmpty || session.selectedCity == "all") ? "dubai" : session.selectedCity
            let path = refresh ? "/home?city=\(city)&refresh=1" : "/home?city=\(city)"
            let obj = try await api.get(path)
            if let dict = obj.object {
                session.saveHome(dict, etag: nil)
            }
            data = HomeData.from(obj)
            error = nil
        } catch {
            self.error = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}
