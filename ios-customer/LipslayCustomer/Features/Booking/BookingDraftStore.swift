import Foundation
import Combine

/// Represents a single service line item in the customer's booking draft (`LOCK-153` parity).
/// Keyed uniquely by `cartKey` (`serviceId + optionId`) so multiple nail shades or spa durations
/// coexist cleanly in the booking cart!
struct BookingDraftItem: Identifiable, Codable, Equatable {
    let serviceId: Int
    var name: String
    var basePrice: Double
    var price: Double
    var duration: String
    var durationMinutes: Int
    var image: String
    var quantity: Int
    var expertId: Int?
    var expertName: String?
    var optionId: String?
    var optionLabel: String?
    var optionHex: String?

    var id: String {
        "\(serviceId)_\(optionId ?? "base")"
    }

    var lineTotal: Double { price * Double(quantity) }

    init(
        serviceId: Int,
        name: String,
        basePrice: Double,
        price: Double,
        duration: String,
        durationMinutes: Int = 60,
        image: String,
        quantity: Int = 1,
        expertId: Int? = nil,
        expertName: String? = nil,
        optionId: String? = nil,
        optionLabel: String? = nil,
        optionHex: String? = nil
    ) {
        self.serviceId = serviceId
        self.name = name
        self.basePrice = basePrice
        self.price = price
        self.duration = duration
        self.durationMinutes = max(15, durationMinutes)
        self.image = image
        self.quantity = quantity
        self.expertId = expertId
        self.expertName = expertName
        self.optionId = optionId
        self.optionLabel = optionLabel
        self.optionHex = optionHex
    }
}

/// Persistent singleton managing the customer's service booking cart & checkout state.
@MainActor
final class BookingDraftStore: ObservableObject {
    static let shared = BookingDraftStore()

    @Published var items: [BookingDraftItem] = [] {
        didSet { persist() }
    }
    @Published var selectedExpertId: Int? = nil
    @Published var selectedExpertName: String? = nil
    @Published var selectedDate: String = ""
    @Published var selectedSlot: String = ""
    @Published var promoCode: String = ""
    @Published var promoDiscount: Double = 0
    @Published var loyaltyPointsRedeemed: Int = 0
    @Published var loyaltyDiscount: Double = 0
    @Published var notes: String = ""

    /// Standard UAE doorstep transport & travel fee (`AED 20`).
    let transportFee: Double = 20.0

    private init() {
        restore()
        if selectedDate.isEmpty {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            selectedDate = f.string(from: Date())
        }
    }

    var totalCount: Int {
        items.reduce(0) { $0 + $1.quantity }
    }

    var totalDurationMinutes: Int {
        let sum = items.reduce(0) { $0 + ($1.durationMinutes * $1.quantity) }
        return max(30, sum)
    }

    var subtotal: Double {
        items.reduce(0) { $0 + $1.lineTotal }
    }

    var grandTotal: Double {
        guard !items.isEmpty else { return 0 }
        return max(0, subtotal + transportFee - promoDiscount - loyaltyDiscount)
    }

    func quantity(for serviceId: Int, optionId: String? = nil) -> Int {
        if let optionId {
            return items.first(where: { $0.serviceId == serviceId && $0.optionId == optionId })?.quantity ?? 0
        }
        return items.filter { $0.serviceId == serviceId }.reduce(0) { $0 + $1.quantity }
    }

    nonisolated static func parseDurationMinutes(_ raw: String) -> Int {
        let digits = raw.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        if let val = Int(digits), val > 0 {
            if raw.lowercased().contains("hour") || raw.lowercased().contains("hr") {
                return val * 60
            }
            return val
        }
        return 60
    }

    func add(
        service: LipslayJSON,
        expertId: Int? = nil,
        expertName: String? = nil,
        option: ServiceOption? = nil
    ) {
        let id = service.int("id") != 0 ? service.int("id") : service.int("service_id")
        guard id > 0 else { return }
        let name = service.string("name").isEmpty ? service.string("title") : service.string("name")
        let rawPrice = service.money("sale_price", "discount", "price", "charges")
            .replacingOccurrences(of: "AED", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        let basePrice = Double(rawPrice) ?? service.double("sale_price", default: service.double("discount", default: service.double("price")))
        let rawDuration = service.string("duration").isEmpty ? service.string("time", default: "60 min") : service.string("duration")
        let parsedMins = Self.parseDurationMinutes(rawDuration)
        let image = service.string("image").isEmpty ? service.string("icon") : service.string("image")

        // Default to first nail shade or spa duration option if none explicitly chosen
        let resolvedOption: ServiceOption? = option ?? {
            let opts = ServiceOption.options(for: service, basePrice: basePrice)
            return opts.first
        }()

        let effectivePrice: Double = {
            if let opt = resolvedOption {
                if let over = opt.overridePrice { return over }
                return max(0, basePrice + opt.priceDelta)
            }
            return basePrice
        }()

        let effectiveDurationMins = resolvedOption?.durationMinutes ?? parsedMins
        let effectiveDurationStr = resolvedOption?.durationMinutes != nil
            ? "\(effectiveDurationMins) min"
            : rawDuration

        if let eId = expertId, eId > 0 {
            selectedExpertId = eId
            selectedExpertName = expertName
        }

        let targetOptId = resolvedOption?.id
        if let idx = items.firstIndex(where: { $0.serviceId == id && $0.optionId == targetOptId }) {
            items[idx].quantity += 1
        } else {
            items.append(
                BookingDraftItem(
                    serviceId: id,
                    name: name,
                    basePrice: basePrice,
                    price: effectivePrice,
                    duration: effectiveDurationStr,
                    durationMinutes: effectiveDurationMins,
                    image: image,
                    quantity: 1,
                    expertId: expertId ?? selectedExpertId,
                    expertName: expertName ?? selectedExpertName,
                    optionId: resolvedOption?.id,
                    optionLabel: resolvedOption?.label,
                    optionHex: resolvedOption?.hexColor
                )
            )
        }
    }

    func updateOption(for itemKey: String, option: ServiceOption) {
        guard let idx = items.firstIndex(where: { $0.id == itemKey }) else { return }
        var item = items[idx]
        item.optionId = option.id
        item.optionLabel = option.label
        item.optionHex = option.hexColor
        if let over = option.overridePrice {
            item.price = over
        } else {
            item.price = max(0, item.basePrice + option.priceDelta)
        }
        if let mins = option.durationMinutes {
            item.durationMinutes = mins
            item.duration = "\(mins) min"
        }

        // Merge if another line already has the same serviceId + optionId
        if let dupIdx = items.firstIndex(where: { $0.id == item.id && $0.id != itemKey }) {
            items[dupIdx].quantity += item.quantity
            items.remove(at: idx)
        } else {
            items[idx] = item
        }
    }

    func increment(itemKey: String) {
        guard let idx = items.firstIndex(where: { $0.id == itemKey }) else { return }
        items[idx].quantity += 1
    }

    func decrement(itemKey: String) {
        guard let idx = items.firstIndex(where: { $0.id == itemKey }) else { return }
        if items[idx].quantity > 1 {
            items[idx].quantity -= 1
        } else {
            items.remove(at: idx)
        }
    }

    func decrement(serviceId: Int, optionId: String? = nil) {
        let idx: Int? = {
            if let optionId {
                return items.firstIndex(where: { $0.serviceId == serviceId && $0.optionId == optionId })
            }
            return items.lastIndex(where: { $0.serviceId == serviceId })
        }()
        guard let target = idx else { return }
        if items[target].quantity > 1 {
            items[target].quantity -= 1
        } else {
            items.remove(at: target)
        }
    }

    func remove(serviceId: Int) {
        items.removeAll { $0.serviceId == serviceId }
    }

    func clear() {
        items = []
        selectedExpertId = nil
        selectedExpertName = nil
        selectedSlot = ""
        promoCode = ""
        promoDiscount = 0
        loyaltyPointsRedeemed = 0
        loyaltyDiscount = 0
        notes = ""
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items),
           let str = String(data: data, encoding: .utf8) {
            SessionStore.shared.saveBookingDraft(str)
        }
    }

    private func restore() {
        guard let str = SessionStore.shared.bookingDraft,
              let data = str.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([BookingDraftItem].self, from: data) else { return }
        items = decoded
    }
}
