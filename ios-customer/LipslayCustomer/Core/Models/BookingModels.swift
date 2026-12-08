import Foundation

/// `LOCK-153` Single Source of Truth for service options, including the
/// **24-Shade Nail Polish Swatch Picker** and **Spa Duration (`60 / 90 / 120 min`)** variants.
struct ServiceOption: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let group: String      // "nail_shade", "duration", "variant"
    let label: String
    let hexColor: String?
    let priceDelta: Double
    let overridePrice: Double?
    let durationMinutes: Int?

    /// All 24 official Lipslay luxury nail polish shades (`LOCK-153`).
    static let nailPolish24Shades: [ServiceOption] = [
        ServiceOption(id: "shade_01", group: "nail_shade", label: "01 Classic Ruby", hexColor: "#B91C1C", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_02", group: "nail_shade", label: "02 Ballet Slipper", hexColor: "#FBCFE8", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_03", group: "nail_shade", label: "03 Nude Cashmere", hexColor: "#E5C7B5", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_04", group: "nail_shade", label: "04 French Tip White", hexColor: "#F8FAFC", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_05", group: "nail_shade", label: "05 Berry Bordeaux", hexColor: "#7F1D1D", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_06", group: "nail_shade", label: "06 Rose Gold Chrome", hexColor: "#E8927C", priceDelta: 15, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_07", group: "nail_shade", label: "07 Champagne Glow", hexColor: "#DFBA73", priceDelta: 10, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_08", group: "nail_shade", label: "08 Coral Sunset", hexColor: "#F43F5E", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_09", group: "nail_shade", label: "09 Peony Blush", hexColor: "#F472B6", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_10", group: "nail_shade", label: "10 Mauve Velvet", hexColor: "#A855F7", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_11", group: "nail_shade", label: "11 Dusty Rose", hexColor: "#D48C96", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_12", group: "nail_shade", label: "12 Caramel Latte", hexColor: "#B47B56", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_13", group: "nail_shade", label: "13 Espresso Glaze", hexColor: "#4E2A1E", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_14", group: "nail_shade", label: "14 Terracotta Clay", hexColor: "#C2410C", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_15", group: "nail_shade", label: "15 Cherry Glaze", hexColor: "#DC2626", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_16", group: "nail_shade", label: "16 Crimson Noir", hexColor: "#450A0A", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_17", group: "nail_shade", label: "17 Midnight Onyx", hexColor: "#111827", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_18", group: "nail_shade", label: "18 Emerald Luxe", hexColor: "#047857", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_19", group: "nail_shade", label: "19 Royal Sapphire", hexColor: "#1D4ED8", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_20", group: "nail_shade", label: "20 Lavender Haze", hexColor: "#C4B5FD", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_21", group: "nail_shade", label: "21 Peach Sorbet", hexColor: "#FDBA74", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_22", group: "nail_shade", label: "22 Pearl Glazed Donut", hexColor: "#F1F5F9", priceDelta: 15, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_23", group: "nail_shade", label: "23 Plum Couture", hexColor: "#6B21A8", priceDelta: 0, overridePrice: nil, durationMinutes: nil),
        ServiceOption(id: "shade_24", group: "nail_shade", label: "24 24K Gold Foil", hexColor: "#D4AF37", priceDelta: 20, overridePrice: nil, durationMinutes: nil)
    ]

    static func spaDurationOptions(basePrice: Double) -> [ServiceOption] {
        let cleanBase = max(49, basePrice)
        return [
            ServiceOption(id: "dur_60", group: "duration", label: "60 Min Classic Session", hexColor: nil, priceDelta: 0, overridePrice: cleanBase, durationMinutes: 60),
            ServiceOption(id: "dur_90", group: "duration", label: "90 Min Extended Session", hexColor: nil, priceDelta: (cleanBase * 0.4).rounded(), overridePrice: nil, durationMinutes: 90),
            ServiceOption(id: "dur_120", group: "duration", label: "120 Min Royal Sanctuary", hexColor: nil, priceDelta: (cleanBase * 0.75).rounded(), overridePrice: nil, durationMinutes: 120)
        ]
    }

    static func isNailService(_ service: LipslayJSON) -> Bool {
        let text = "\(service.string("name")) \(service.string("title")) \(service.string("category_name")) \(service.string("category"))".lowercased()
        return text.contains("nail") || text.contains("mani") || text.contains("pedi") || text.contains("polish") || text.contains("gelish") || text.contains("acrylic")
    }

    static func isSpaDurationService(_ service: LipslayJSON) -> Bool {
        let text = "\(service.string("name")) \(service.string("title")) \(service.string("category_name")) \(service.string("category"))".lowercased()
        return text.contains("massage") || text.contains("spa") || text.contains("hammam") || text.contains("reflexology")
    }

    static func options(for service: LipslayJSON, basePrice: Double) -> [ServiceOption] {
        let rawOptions = !service.jsonArray("options").isEmpty ? service.jsonArray("options") : service.jsonArray("variants")
        if !rawOptions.isEmpty {
            let parsed = rawOptions.enumerated().compactMap { idx, opt -> ServiceOption? in
                let label = opt.string("name").isEmpty ? opt.string("label", default: opt.string("title")) : opt.string("name")
                guard !label.isEmpty else { return nil }
                let id = opt.string("id").isEmpty ? "opt_\(idx)_\(label)" : opt.string("id")
                let hex = opt.string("hex_color").isEmpty ? (opt.string("color").isEmpty ? nil : opt.string("color")) : opt.string("hex_color")
                let delta = opt.double("price_delta", default: opt.double("extra_price", default: 0))
                let over = opt.double("price", default: 0)
                let dur = opt.int("duration_minutes", default: opt.int("duration", default: 0))
                return ServiceOption(
                    id: id,
                    group: hex != nil ? "nail_shade" : "variant",
                    label: label,
                    hexColor: hex,
                    priceDelta: delta,
                    overridePrice: over > 0 ? over : nil,
                    durationMinutes: dur > 0 ? dur : nil
                )
            }
            if !parsed.isEmpty { return parsed }
        }
        if isNailService(service) {
            return nailPolish24Shades
        }
        if isSpaDurationService(service) {
            return spaDurationOptions(basePrice: basePrice)
        }
        return []
    }
}

/// Booking / order models (parity with `data/BookingModels.kt`).
struct Booking: Identifiable {
    let id: Int
    let code: String
    let status: String
    let service: String
    let serviceId: Int
    let date: String
    let time: String
    let area: String
    let city: String
    let price: Double
    let currency: String
    let expertId: Int
    let expertName: String?
    let expertImage: String?
    let latitude: Double?
    let longitude: Double?
    let driverName: String?
    let driverStatus: String
    let etaMinutes: Int?
    let startOtp: String
    let rawItems: [LipslayJSON]
    var referenceImages: [String] = []

    static func extractReferenceImagePaths(from json: LipslayJSON) -> [String] {
        var collected: [String] = []
        let keys = ["reference_images", "booking_reference_images", "attachments"]
        let nestedData = json.json("data")
        let nestedOrder = json.json("order")
        for source in [json, nestedData, nestedOrder] {
            for key in keys {
                for s in source.stringArray(key) {
                    let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { collected.append(clean) }
                }
                for obj in source.jsonArray(key) {
                    if let direct = obj.string, !direct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        collected.append(direct.trimmingCharacters(in: .whitespacesAndNewlines))
                        continue
                    }
                    let candidate = [
                        obj.string("url"),
                        obj.string("image_url"),
                        obj.string("path"),
                        obj.string("file_path"),
                        obj.string("image")
                    ].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
                    if !candidate.isEmpty {
                        collected.append(candidate.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }
        }
        return Array(NSOrderedSet(array: collected)) as? [String] ?? collected
    }

    static func from(_ json: LipslayJSON) -> Booking {
        let id = json.int("id") != 0 ? json.int("id") : json.int("order_id")
        let code = json.string("public_code").isEmpty ? json.string("order_code") : json.string("public_code")
        let items = !json.jsonArray("items").isEmpty ? json.jsonArray("items") : json.jsonArray("services")
        let firstItem = items.first
        let svcId = json.int("service_id") != 0
            ? json.int("service_id")
            : (firstItem?.int("service_id", default: firstItem?.int("id") ?? 0) ?? 0)
        let expId = json.int("staff_id", default: json.int("service_staff_id", default: json.json("provider").int("id", default: json.int("expert_id"))))
        let otp = [
            json.string("start_otp"),
            json.string("otp_code"),
            json.string("verification_code"),
            json.string("service_otp")
        ].first(where: { !$0.isEmpty }) ?? ""

        let provObj = json.json("provider")
        let drvObj = json.json("driver")
        let resolvedLat: Double? = [
            provObj.double("lat"),
            provObj.double("latitude"),
            drvObj.double("lat"),
            drvObj.double("latitude"),
            json.double("provider_lat"),
            json.double("latitude")
        ].first(where: { abs($0) > 0.0001 })
        let resolvedLng: Double? = [
            provObj.double("lng"),
            provObj.double("longitude"),
            drvObj.double("lng"),
            drvObj.double("longitude"),
            json.double("provider_lng"),
            json.double("longitude")
        ].first(where: { abs($0) > 0.0001 })

        let etaVal = json.int("eta_minutes", default: provObj.int("eta_minutes", default: 0))
        let refImages = extractReferenceImagePaths(from: json)

        return Booking(
            id: id,
            code: code,
            status: json.string("status").isEmpty ? json.string("order_status", default: "Pending") : json.string("status"),
            service: !json.string("service").isEmpty
                ? json.string("service")
                : (!json.string("service_name").isEmpty ? json.string("service_name") : (firstItem?.string("name") ?? "Home Service")),
            serviceId: svcId,
            date: json.string("date").isEmpty ? json.string("booking_date") : json.string("date"),
            time: json.string("time").isEmpty ? json.string("booking_time", default: json.string("time_slot")) : json.string("time"),
            area: json.string("area").isEmpty ? json.string("district") : json.string("area"),
            city: json.string("city"),
            price: Money.amount(json.value("price").raw ?? json.value("total").raw ?? json.value("amount").raw),
            currency: json.string("currency").isEmpty ? "AED" : json.string("currency"),
            expertId: expId,
            expertName: !json.string("expert_name").isEmpty
                ? json.string("expert_name")
                : (!json.string("staff_name").isEmpty ? json.string("staff_name") : provObj.string("name")),
            expertImage: !json.string("expert_image").isEmpty ? json.string("expert_image") : provObj.string("avatar"),
            latitude: resolvedLat,
            longitude: resolvedLng,
            driverName: !json.string("driver_name").isEmpty ? json.string("driver_name") : (drvObj.string("name").isEmpty ? nil : drvObj.string("name")),
            driverStatus: !json.string("driver_status").isEmpty ? json.string("driver_status") : drvObj.string("status"),
            etaMinutes: etaVal > 0 ? etaVal : nil,
            startOtp: otp,
            rawItems: items,
            referenceImages: refImages
        )
    }

    static func collectCodes(from json: LipslayJSON) -> [String] {
        var out: [String] = []
        for code in json.stringArray("codes") where !code.isEmpty { out.append(code) }
        let pc = json.string("public_code")
        if !pc.isEmpty { out.append(pc) }
        let oc = json.string("order_code")
        if !oc.isEmpty { out.append(oc) }
        let dataObj = json.json("data")
        if !dataObj.string("public_code").isEmpty { out.append(dataObj.string("public_code")) }
        if !dataObj.string("order_code").isEmpty { out.append(dataObj.string("order_code")) }
        for o in json.jsonArray("orders") + dataObj.jsonArray("orders") {
            let a = o.string("public_code"); if !a.isEmpty { out.append(a) }
            let b = o.string("order_code"); if !b.isEmpty { out.append(b) }
        }
        return Array(NSOrderedSet(array: out)) as? [String] ?? out
    }

    static func orderIds(from json: LipslayJSON) -> [Int] {
        let fromArr = json.jsonArray("order_ids").map { $0.int }.filter { $0 > 0 }
        if !fromArr.isEmpty { return fromArr }
        let fromOrders = json.jsonArray("orders").compactMap { o -> Int? in
            let a = o.int("id"); if a > 0 { return a }
            let b = o.int("order_id"); if b > 0 { return b }
            return nil
        }
        if !fromOrders.isEmpty { return fromOrders }
        let one = json.int("order_id") > 0 ? json.int("order_id") : json.int("id")
        if one > 0 { return [one] }
        return []
    }
}
