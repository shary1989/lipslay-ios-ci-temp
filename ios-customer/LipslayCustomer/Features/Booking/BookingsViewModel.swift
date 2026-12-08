import Foundation
import Combine

/// Bookings view model — queries `/customer-orders` first with seamless fallback to `/v1/mobile/booking/orders` and `/getorders`.
@MainActor
final class BookingsViewModel: ObservableObject {
    private let api: ApiClient

    @Published var bookings: [Booking] = []
    @Published var isLoading = false
    @Published var error: String?

    init(api: ApiClient) {
        self.api = api
    }

    func load() async {
        guard SessionStore.shared.isLoggedIn else {
            bookings = []
            error = nil
            return
        }
        isLoading = true
        defer { isLoading = false }

        let endpoints = ["/customer-orders", "/v1/mobile/booking/orders", "/getorders"]
        var lastError: Error?

        for path in endpoints {
            do {
                let obj = try await api.get(path)
                let list: [LipslayJSON] = {
                    if !obj.jsonArray("orders").isEmpty { return obj.jsonArray("orders") }
                    if !obj.jsonArray("data").isEmpty { return obj.jsonArray("data") }
                    if !obj.jsonArray("bookings").isEmpty { return obj.jsonArray("bookings") }
                    let nested = obj.json("data")
                    if !nested.jsonArray("orders").isEmpty { return nested.jsonArray("orders") }
                    return nested.jsonArray("data")
                }()
                if !list.isEmpty || path == endpoints.first {
                    bookings = list.map { Booking.from($0) }
                    error = nil
                    if !list.isEmpty { return }
                }
            } catch {
                lastError = error
            }
        }

        if bookings.isEmpty, let lastError {
            self.error = (lastError as? ApiError)?.message ?? lastError.localizedDescription
        }
    }
}
