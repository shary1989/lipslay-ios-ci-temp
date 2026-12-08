import Foundation

/// Home screen data models (parity with `data/HomeModels.kt` / `HomeRepository`).
/// Parsed flexibly because the `/home` payload is server-driven with toggled sections.

struct HomeCategory: Identifiable {
    let id: String
    let name: String
    let slug: String
    let image: String
    let icon: String
    let serviceCount: Int
    let staffCount: Int
    let comingSoon: Bool
    let available: Bool
    var kind: String = ""

    static func from(_ json: LipslayJSON) -> HomeCategory {
        let id = json.string("id").isEmpty ? json.string("slug") : json.string("id")
        let name = !json.string("name").isEmpty ? json.string("name") : json.string("title")
        let img = !json.string("image_url").isEmpty
            ? json.string("image_url")
            : (!json.string("image").isEmpty
                ? json.string("image")
                : (!json.string("cover_image").isEmpty ? json.string("cover_image") : json.string("icon")))
        let comingSoon = json.bool("coming_soon", default: false)
            || json.string("status").lowercased() == "coming_soon"
            || json.bool("unavailable", default: false)
        let available = json.value("available").bool ? json.bool("available") : !comingSoon
        let sCount = json.int("service_count", default: json.int("services_count", default: json.int("bookings_count")))
        let stCount = json.int("staff_count", default: json.int("staffCount", default: json.int("active_provider_count")))
        let kind = json.string("kind", default: json.string("type"))
        return HomeCategory(
            id: id.isEmpty ? name : id,
            name: name,
            slug: json.string("slug"),
            image: img,
            icon: json.string("icon"),
            serviceCount: sCount,
            staffCount: stCount,
            comingSoon: comingSoon,
            available: available,
            kind: kind
        )
    }
}

struct HomeSection: Identifiable {
    let id: String
    let key: String
    let title: String
    let type: String
    let items: [LipslayJSON]

    static func from(_ json: LipslayJSON) -> HomeSection {
        let rawItems = !json.jsonArray("items").isEmpty ? json.jsonArray("items") : json.jsonArray("services")
        return HomeSection(
            id: json.string("key").isEmpty ? json.string("title", default: UUID().uuidString) : json.string("key"),
            key: json.string("key"),
            title: json.string("title").isEmpty ? json.string("name") : json.string("title"),
            type: json.string("type"),
            items: rawItems
        )
    }
}

struct HomeData {
    let raw: LipslayJSON
    let config: AppConfigModel
    let categories: [HomeCategory]
    let sections: [HomeSection]

    static func from(_ json: LipslayJSON) -> HomeData {
        let categories: [HomeCategory]
        if json.jsonArray("categories").isEmpty {
            categories = json.jsonArray("serviceCategories").map { HomeCategory.from($0) }
        } else {
            categories = json.jsonArray("categories").map { HomeCategory.from($0) }
        }

        var sections: [HomeSection] = []
        if !json.jsonArray("sections").isEmpty {
            sections = json.jsonArray("sections").map { HomeSection.from($0) }.filter { !$0.items.isEmpty }
        } else if !json.jsonArray("homepage_sections").isEmpty {
            sections = json.jsonArray("homepage_sections").map { HomeSection.from($0) }.filter { !$0.items.isEmpty }
        } else if !json.jsonArray("home_sections").isEmpty {
            sections = json.jsonArray("home_sections").map { HomeSection.from($0) }.filter { !$0.items.isEmpty }
        }

        // Synthesize live home sections when server returns top-level `featuredServices`, `nearby_pros`, and `services`
        if sections.isEmpty {
            let featured = json.jsonArray("featuredServices")
            if !featured.isEmpty {
                sections.append(HomeSection(
                    id: "featured_services",
                    key: "featured_services",
                    title: "🔥 Featured Salon & Spa Packages",
                    type: "services",
                    items: featured
                ))
            }
            let pros = json.jsonArray("nearby_pros")
            if !pros.isEmpty {
                sections.append(HomeSection(
                    id: "nearby_pros",
                    key: "nearby_pros",
                    title: "👩‍🎨 Verified Doorstep Specialists",
                    type: "experts",
                    items: pros
                ))
            }
            let popular = !json.jsonArray("popular_services").isEmpty ? json.jsonArray("popular_services") : json.jsonArray("services")
            if !popular.isEmpty {
                sections.append(HomeSection(
                    id: "popular_services",
                    key: "popular_services",
                    title: "✨ Popular Home Salon Services",
                    type: "services",
                    items: popular
                ))
            }
        }

        return HomeData(
            raw: json,
            config: AppConfigModel.from(json.json("config").raw == nil ? json : json.json("config")),
            categories: categories,
            sections: sections
        )
    }
}
