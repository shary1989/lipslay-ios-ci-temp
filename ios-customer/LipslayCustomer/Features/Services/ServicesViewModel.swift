import Foundation
import Combine

/// Services screen view model (`LOCK-145` + `LOCK-153` + Active Staff Guard):
///  - Hides `0`-staff categories (`activeStaffCount > 0`).
///  - Purges deprecated Maintenance & Healthcare scopes (`LOCK-145`).
///  - Geo-fences Cleaning strictly to `abu-dhabi` (`LOCK-153`).
@MainActor
final class ServicesViewModel: ObservableObject {
    private let api: ApiClient

    @Published var categories: [HomeCategory] = []
    @Published var abuDhabiCleaningService: LipslayJSON?
    @Published var isLoading = false
    @Published var error: String?

    init(api: ApiClient) {
        self.api = api
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let selected = SessionStore.shared.selectedCity.lowercased()
            let isAbuDhabi = (selected == "abu-dhabi")
            let city = (selected.isEmpty || selected == "all") ? "dubai" : selected

            var list: [LipslayJSON] = []
            if let obj = try? await api.get("/categories?city=\(city)&only_with_staff=1&active_only=1") {
                list = !obj.jsonArray("categories").isEmpty ? obj.jsonArray("categories") : obj.jsonArray("data")
            }
            if list.isEmpty {
                let homeObj = try await api.get("/home?city=\(city)")
                list = !homeObj.jsonArray("categories").isEmpty ? homeObj.jsonArray("categories") : homeObj.jsonArray("serviceCategories")
            }

            let mapped = list.map { HomeCategory.from($0) }.filter { !$0.name.isEmpty }
            let hasStaffMetrics = mapped.contains(where: { $0.staffCount > 0 })

            let filtered = mapped.filter { cat in
                let s = "\(cat.name) \(cat.slug)".lowercased()
                // LOCK-145: Purge Maintenance & Healthcare
                if s.contains("maintenance") || s.contains("handyman") || s.contains("plumb")
                    || s.contains("electric") || s.contains("healthcare") || s.contains("nurse")
                    || s.contains("physio") || s.contains("iv drip") {
                    return false
                }
                // LOCK-153: Geo-fence Cleaning strictly to Abu Dhabi
                let isCleaning = s.contains("clean") || s.contains("maid")
                if isCleaning && !isAbuDhabi {
                    return false
                }
                // Hide 0-staff categories
                if hasStaffMetrics {
                    return cat.staffCount > 0 && !cat.comingSoon
                }
                return cat.serviceCount > 0 && !cat.comingSoon
            }

            categories = filtered
            error = nil

            // Resolve real server cleaning service ID in Abu Dhabi (never synthesize fake 9900+ IDs)
            if isAbuDhabi {
                if let cleanCat = filtered.first(where: { "\($0.name) \($0.slug)".lowercased().contains("clean") || "\($0.name) \($0.slug)".lowercased().contains("maid") }),
                   let searchObj = try? await api.get("/search?id=\(cleanCat.id)&city=abu-dhabi", ttlSeconds: 60) {
                    let svcs = !searchObj.jsonArray("services").isEmpty ? searchObj.jsonArray("services") : searchObj.jsonArray("results")
                    abuDhabiCleaningService = svcs.first(where: { $0.int("id") > 0 })
                } else if let searchObj = try? await api.get("/search?q=cleaning&city=abu-dhabi", ttlSeconds: 60) {
                    let svcs = !searchObj.jsonArray("services").isEmpty ? searchObj.jsonArray("services") : searchObj.jsonArray("results")
                    abuDhabiCleaningService = svcs.first(where: { $0.int("id") > 0 })
                }
            } else {
                abuDhabiCleaningService = nil
            }
        } catch {
            self.error = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}
