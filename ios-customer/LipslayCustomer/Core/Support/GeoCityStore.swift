import Foundation
import Combine

struct GeoCityOption: Identifiable, Hashable {
    let slug: String
    let name: String
    var id: String { slug }
}

struct GeoCountryOption: Identifiable, Hashable {
    let id: Int
    let name: String
    let iso2: String
    let flag: String
}

/// Dynamic city & country store backed by `GET /beauty/geo/countries` and `GET /beauty/geo/cities`
/// (`HomeScreen.kt` / `ExpertsScreen.kt` parity).
/// Falls back to `AppConfig.uaeCities` only when the API request fails or returns no cities.
@MainActor
final class GeoCityStore: ObservableObject {
    static let shared = GeoCityStore()

    @Published private(set) var cities: [GeoCityOption]
    @Published private(set) var countries: [GeoCountryOption] = []
    @Published var selectedCountryId: Int? = nil
    @Published private(set) var isLoading = false
    @Published private(set) var loadError: String? = nil

    private var hasLoadedCities = false
    private let api = AppEnvironment.shared.api

    private static let mapLock = NSLock()
    private nonisolated(unsafe) static var slugToNameCache: [String: String] = Dictionary(
        uniqueKeysWithValues: AppConfig.uaeCities.map { ($0.slug.lowercased(), $0.name) }
    )

    private static var fallbackCities: [GeoCityOption] {
        AppConfig.uaeCities
            .filter { $0.slug != "all" }
            .map { GeoCityOption(slug: $0.slug, name: $0.name) }
    }

    private init() {
        self.cities = Self.fallbackCities
    }

    var selectedCountryIsUAE: Bool {
        guard let cid = selectedCountryId,
              let match = countries.first(where: { $0.id == cid }) else {
            return true
        }
        return match.iso2.uppercased() == "AE"
    }

    var isDefaultOrUAEContext: Bool {
        selectedCountryId == nil || selectedCountryIsUAE
    }

    var pickerCitiesWithAll: [GeoCityOption] {
        let base = (cities.isEmpty && isDefaultOrUAEContext) ? Self.fallbackCities : cities
        let allTitle = selectedCountryIsUAE ? "🇦🇪 All 7 UAE Emirates" : "🌍 All Cities"
        if base.contains(where: { $0.slug == "all" }) {
            return base
        }
        return [GeoCityOption(slug: "all", name: allTitle)] + base
    }

    var pickerCitiesWithoutAll: [GeoCityOption] {
        let filtered = cities.filter { $0.slug != "all" }
        return (filtered.isEmpty && isDefaultOrUAEContext) ? Self.fallbackCities : filtered
    }

    nonisolated static func displayName(for slug: String) -> String {
        let clean = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return "Dubai" }
        let cached: String? = mapLock.withLock {
            slugToNameCache[clean]
        }
        if let cached, !cached.isEmpty {
            return cached
        }
        if let fallback = AppConfig.uaeCities.first(where: { $0.slug == clean })?.name {
            return fallback
        }
        return clean.replacingOccurrences(of: "-", with: " ").capitalized
    }

    func loadIfNeeded() async {
        guard !hasLoadedCities else { return }
        await load(countryId: selectedCountryId, force: false)
    }

    func selectCountry(_ country: GeoCountryOption?) async {
        selectedCountryId = country?.id
        await load(countryId: country?.id, force: true, allowNilCountry: country == nil)
    }

    func load(countryId: Int? = nil, force: Bool = false, allowNilCountry: Bool = false) async {
        if isLoading && !force { return }
        isLoading = true
        defer { isLoading = false }

        if countries.isEmpty || force {
            if let cRes = try? await api.get("/beauty/geo/countries", ttlSeconds: 300) {
                let loadedCountries: [GeoCountryOption] = cRes.jsonArray("countries").compactMap { row in
                    let id = row.int("id")
                    let name = row.string("name").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard id > 0, !name.isEmpty else { return nil }
                    let iso2 = row.string("iso2").uppercased()
                    let flag = row.string("flag").isEmpty ? "🌍" : row.string("flag")
                    return GeoCountryOption(id: id, name: name, iso2: iso2, flag: flag)
                }
                if !loadedCountries.isEmpty {
                    countries = loadedCountries
                }
            }
        }

        var effectiveCountryId = countryId ?? selectedCountryId
        if !allowNilCountry && effectiveCountryId == nil {
            effectiveCountryId = countries.first(where: { $0.iso2 == "AE" })?.id
            if effectiveCountryId != nil {
                selectedCountryId = effectiveCountryId
            }
        }

        let path: String
        if let cid = effectiveCountryId, cid > 0 {
            path = "/beauty/geo/cities?country_id=\(cid)"
        } else {
            path = "/beauty/geo/cities"
        }

        do {
            let res = try await api.get(path, ttlSeconds: force ? 0 : 300)
            let parsed: [GeoCityOption] = res.jsonArray("cities").compactMap { item in
                let slug = item.string("slug").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let label = item.string("label").isEmpty ? item.string("name") : item.string("label")
                let cleanName = label.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !slug.isEmpty, !cleanName.isEmpty, slug != "all" else { return nil }
                return GeoCityOption(slug: slug, name: cleanName)
            }
            if !parsed.isEmpty {
                cities = parsed
                hasLoadedCities = true
                loadError = nil
                Self.mapLock.withLock {
                    for c in parsed {
                        Self.slugToNameCache[c.slug.lowercased()] = c.name
                    }
                }
            } else {
                if isDefaultOrUAEContext {
                    cities = Self.fallbackCities
                    loadError = "No cities returned from server."
                } else {
                    cities = []
                    loadError = "No cities available for this country yet."
                }
            }
        } catch {
            if isDefaultOrUAEContext {
                cities = Self.fallbackCities
            } else {
                cities = []
            }
            loadError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}
