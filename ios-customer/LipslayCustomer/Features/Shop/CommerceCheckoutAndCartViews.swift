import SwiftUI
import Foundation
import UIKit

// MARK: - Multi-Vendor Cart & Commerce Checkout (`MultiVendorCartScreen.kt` & `CommerceCheckoutScreen.kt` + `LOCK-163` Parity)
// Preserves server `vendorId`, `moq`, bulk tiers, and UAE zone delivery fees, and runs `UniversalCheckoutSheet` BEFORE
// posting `/v1/mobile/shop/checkout` so cancelling payment NEVER creates duplicate unpaid orders!

struct CartProductItem: Identifiable, Hashable {
    let id: Int
    let productId: Int
    let title: String
    let baseUnitPrice: Double
    let bulkTiers: [BulkPriceTier]
    var qty: Int
    let moq: Int
    let imageUrl: String
    let variantName: String

    var unitPrice: Double {
        let tier = bulkTiers
            .filter { qty >= $0.minQty && $0.unitPrice > 0 }
            .max(by: { $0.minQty < $1.minQty })
        return tier?.unitPrice ?? baseUnitPrice
    }

    var lineTotal: Double { unitPrice * Double(qty) }
}

struct VendorCartGroup: Identifiable, Hashable {
    let id: String
    let vendorId: Int
    let storeName: String
    let storeLogo: String
    let city: String
    let categoryLabel: String
    var items: [CartProductItem]
    let estimatedDeliveryFee: Double
    let freeDeliveryThreshold: Double

    var subtotal: Double { items.reduce(0.0) { $0 + $1.lineTotal } }

    func effectiveDeliveryFee(for destinationCity: String = "") -> Double {
        guard subtotal > 0 && subtotal < freeDeliveryThreshold else { return 0.0 }
        let destLower = destinationCity.lowercased()
        let isRemoteZone = destLower.contains("fujairah") || destLower.contains("ras") || destLower.contains("umm")
        return estimatedDeliveryFee + (isRemoteZone ? 10.0 : 0.0)
    }

    var remainingForFreeDelivery: Double {
        max(0, freeDeliveryThreshold - subtotal)
    }
}

struct PlacedMallOrderSummary: Identifiable {
    let id: Int
    let orderCode: String
    let storeName: String
    let status: String
    let totalAed: Double
}

// MARK: - Commerce ViewModel

@MainActor
final class CommerceViewModel: ObservableObject {
    static let shared = CommerceViewModel()

    @Published var vendorGroups: [VendorCartGroup] = []
    @Published var destinationCity: String = SessionStore.shared.selectedCityDisplayName
    @Published var serverZoneDeliveryOverride: Double? = nil
    @Published var isLoading = false
    @Published var isSubmitting = false
    @Published var errorMessage: String?
    @Published var placedOrders: [PlacedMallOrderSummary] = []
    @Published var showSuccessSheet = false
    @Published var walletBalance: Double = 0.0

    private let api = AppEnvironment.shared.api

    var totalItemCount: Int {
        vendorGroups.flatMap(\.items).reduce(0) { $0 + $1.qty }
    }

    var subtotal: Double {
        vendorGroups.reduce(0.0) { $0 + $1.subtotal }
    }

    var totalDeliveryFee: Double {
        if let overrideFee = serverZoneDeliveryOverride, subtotal > 0 {
            return overrideFee
        }
        return vendorGroups.reduce(0.0) { $0 + $1.effectiveDeliveryFee(for: destinationCity) }
    }

    var grandTotal: Double {
        subtotal + totalDeliveryFee
    }

    var isMultiVendor: Bool {
        vendorGroups.count > 1
    }

    func loadCartAndWallet() async {
        guard SessionStore.shared.isLoggedIn else { return }
        isLoading = true
        defer { isLoading = false }

        await AppEnvironment.shared.wallet.fetchBalance()
        walletBalance = AppEnvironment.shared.wallet.balance

        do {
            let root = try await api.get("/v1/mobile/shop/cart")
            parseCartResponse(root, clearIfEmpty: true)
            errorMessage = nil
        } catch {
            // Preserve local multi-vendor state if offline
        }
    }

    func refreshZoneShippingQuote(city: String) async {
        destinationCity = city
        if let quote = try? await api.get("/v1/mobile/shop/shipping-quote?city=\(city.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? city)") {
            if quote.value("delivery_fee").raw != nil {
                serverZoneDeliveryOverride = quote.double("delivery_fee")
                return
            }
        }
        serverZoneDeliveryOverride = nil
    }

    /// Preserves authentic server `vendorId`, `moq`, `bulkTiers`, `estimatedDeliveryFee`, and `freeDeliveryThreshold`!
    func syncFromShopSelection(_ items: [(product: ShopProductItem, qty: Int)]) {
        guard !items.isEmpty else { return }
        var grouped: [Int: (sample: ShopProductItem, items: [CartProductItem])] = [:]
        for pair in items {
            let p = pair.product
            let cartItem = CartProductItem(
                id: p.id,
                productId: p.id,
                title: p.title,
                baseUnitPrice: p.priceAed,
                bulkTiers: p.bulkTiers,
                qty: max(p.moq, pair.qty),
                moq: max(1, p.moq),
                imageUrl: p.imagePath,
                variantName: p.category
            )
            if var existing = grouped[p.vendorId] {
                existing.items.append(cartItem)
                grouped[p.vendorId] = existing
            } else {
                grouped[p.vendorId] = (p, [cartItem])
            }
        }
        vendorGroups = grouped.keys.sorted().compactMap { vId in
            guard let entry = grouped[vId] else { return nil }
            let p = entry.sample
            return VendorCartGroup(
                id: "vendor_\(vId)",
                vendorId: vId,
                storeName: p.vendorName.isEmpty ? "Lipslay Partner Boutique" : p.vendorName,
                storeLogo: p.vendorLogo,
                city: p.vendorCity,
                categoryLabel: "Verified Beauty Boutique",
                items: entry.items,
                estimatedDeliveryFee: p.estimatedDeliveryFee,
                freeDeliveryThreshold: p.freeDeliveryThreshold
            )
        }
    }

    func addProduct(_ product: ShopProductItem, quantity: Int = 1) async {
        let step = max(1, quantity)
        if let gIdx = vendorGroups.firstIndex(where: { $0.vendorId == product.vendorId }) {
            if let iIdx = vendorGroups[gIdx].items.firstIndex(where: { $0.productId == product.id }) {
                vendorGroups[gIdx].items[iIdx].qty += step
            } else {
                vendorGroups[gIdx].items.append(
                    CartProductItem(
                        id: product.id,
                        productId: product.id,
                        title: product.title,
                        baseUnitPrice: product.priceAed,
                        bulkTiers: product.bulkTiers,
                        qty: max(product.moq, step),
                        moq: max(1, product.moq),
                        imageUrl: product.imagePath,
                        variantName: product.category
                    )
                )
            }
        } else {
            vendorGroups.append(
                VendorCartGroup(
                    id: "vendor_\(product.vendorId)",
                    vendorId: product.vendorId,
                    storeName: product.vendorName.isEmpty ? "Lipslay Partner Boutique" : product.vendorName,
                    storeLogo: product.vendorLogo,
                    city: product.vendorCity,
                    categoryLabel: "Verified Beauty Boutique",
                    items: [
                        CartProductItem(
                            id: product.id,
                            productId: product.id,
                            title: product.title,
                            baseUnitPrice: product.priceAed,
                            bulkTiers: product.bulkTiers,
                            qty: max(product.moq, step),
                            moq: max(1, product.moq),
                            imageUrl: product.imagePath,
                            variantName: product.category
                        )
                    ],
                    estimatedDeliveryFee: product.estimatedDeliveryFee,
                    freeDeliveryThreshold: product.freeDeliveryThreshold
                )
            )
        }
        errorMessage = nil
        do {
            _ = try await api.post("/v1/mobile/shop/cart/items", [
                "product_id": product.id,
                "vendor_id": product.vendorId,
                "qty": step,
                "quantity": step
            ])
        } catch {
            await reloadCartAfterError(error)
        }
    }

    func updateItemQuantity(productId: Int, newQty: Int) async {
        for gIdx in vendorGroups.indices {
            if let iIdx = vendorGroups[gIdx].items.firstIndex(where: { $0.productId == productId }) {
                let moq = max(1, vendorGroups[gIdx].items[iIdx].moq)
                if newQty < moq {
                    vendorGroups[gIdx].items.remove(at: iIdx)
                } else {
                    vendorGroups[gIdx].items[iIdx].qty = newQty
                }
            }
        }
        vendorGroups.removeAll { $0.items.isEmpty }

        errorMessage = nil
        do {
            if newQty <= 0 {
                _ = try await api.delete("/v1/mobile/shop/cart/items/\(productId)")
            } else {
                _ = try await api.put("/v1/mobile/shop/cart/items/\(productId)", [
                    "qty": newQty,
                    "quantity": newQty
                ])
            }
        } catch {
            await reloadCartAfterError(error)
        }
    }

    func clearCart() async {
        vendorGroups.removeAll()
        errorMessage = nil
        do {
            _ = try await api.delete("/v1/mobile/shop/cart")
        } catch {
            await reloadCartAfterError(error)
        }
    }

    private func reloadCartAfterError(_ error: Error) async {
        let msg = (error as? ApiError)?.message ?? error.localizedDescription
        if SessionStore.shared.isLoggedIn, let root = try? await api.get("/v1/mobile/shop/cart") {
            parseCartResponse(root, clearIfEmpty: true)
        }
        errorMessage = msg.isEmpty ? "Could not update your bag. Please try again." : msg
    }

    /// Finalizes order creation AFTER `UniversalCheckoutSheet` (or Wallet balance verification) has ALREADY succeeded,
    /// guaranteeing ZERO duplicate unpaid orders if the customer cancels payment!
    func finalizeVerifiedCheckout(
        customerName: String,
        customerPhone: String,
        fullAddress: String,
        city: String,
        resolvedPayMethod: String,
        orderNote: String,
        paymentIntentId: String?,
        sessionId: String?,
        paymentMethodId: String?
    ) async -> Bool {
        guard !vendorGroups.isEmpty else {
            errorMessage = "Your bag is empty."
            return false
        }
        let cleanAddr = fullAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAddr.isEmpty else {
            errorMessage = "Please select or enter a UAE delivery address."
            return false
        }

        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        let allItemsPayload: [[String: Any]] = vendorGroups.flatMap { grp in
            grp.items.map { item in
                [
                    "product_id": item.productId,
                    "vendor_id": grp.vendorId,
                    "title": item.title,
                    "qty": item.qty,
                    "quantity": item.qty,
                    "moq": item.moq,
                    "price": item.unitPrice
                ]
            }
        }

        var payload: [String: Any] = [
            "customer_name": customerName.isEmpty ? SessionStore.shared.name : customerName,
            "customer_phone": customerPhone.isEmpty ? SessionStore.shared.phone : customerPhone,
            "address": cleanAddr,
            "city": city.isEmpty ? SessionStore.shared.selectedCity : city,
            "zone_name": city.isEmpty ? SessionStore.shared.selectedCityDisplayName : city,
            "payment_method": resolvedPayMethod,
            "pay_method": resolvedPayMethod,
            "note": orderNote,
            "items": allItemsPayload,
            "subtotal": subtotal,
            "delivery_fee": totalDeliveryFee,
            "total": grandTotal
        ]
        if let pi = paymentIntentId, !pi.isEmpty {
            payload["payment_intent_id"] = pi
        }
        if let sid = sessionId, !sid.isEmpty {
            payload["stripe_session_id"] = sid
        }
        if let pm = paymentMethodId, !pm.isEmpty {
            payload["payment_method_id"] = pm
        }

        do {
            let res = try await api.postOnce("/v1/mobile/shop/checkout", payload)
            let rawOrders = !res.jsonArray("orders").isEmpty ? res.jsonArray("orders") : res.json("data").jsonArray("orders")
            if !rawOrders.isEmpty {
                placedOrders = rawOrders.enumerated().map { idx, ord in
                    let id = ord.int("id", default: 1000 + idx)
                    let code = !ord.string("uuid").isEmpty ? ord.string("uuid") : ord.string("order_number", default: "MALL-\(id)")
                    let store = ord.json("store").string("name", default: "Lipslay Partner Boutique")
                    let status = ord.string("status", default: "Confirmed")
                    let tot = ord.double("total", default: grandTotal)
                    return PlacedMallOrderSummary(id: id, orderCode: code, storeName: store, status: status, totalAed: tot)
                }
            } else {
                let singleId = res.int("order_id", default: res.int("id", default: Int(Date().timeIntervalSince1970) % 100000))
                let singleCode = !res.string("order_number").isEmpty ? res.string("order_number") : "MALL-\(singleId)"
                placedOrders = [
                    PlacedMallOrderSummary(
                        id: singleId,
                        orderCode: singleCode,
                        storeName: vendorGroups.first?.storeName ?? "Lipslay Mall",
                        status: "Confirmed",
                        totalAed: grandTotal
                    )
                ]
            }

            vendorGroups.removeAll()
            await AppEnvironment.shared.wallet.fetchBalance()
            walletBalance = AppEnvironment.shared.wallet.balance
            showSuccessSheet = true
            return true
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
            return false
        }
    }

    private func parseCartResponse(_ root: LipslayJSON, clearIfEmpty: Bool = false) {
        let cartObj = root.json("cart").object != nil ? root.json("cart") : (root.json("data").object != nil ? root.json("data") : root)
        var rawVendors = cartObj.jsonArray("vendors")
        if rawVendors.isEmpty { rawVendors = cartObj.jsonArray("vendor_groups") }
        guard !rawVendors.isEmpty else {
            if clearIfEmpty {
                vendorGroups = []
            }
            return
        }

        var parsedGroups: [VendorCartGroup] = []
        for (idx, v) in rawVendors.enumerated() {
            let rawItems = v.jsonArray("items")
            let items: [CartProductItem] = rawItems.compactMap { it in
                let pid = it.int("product_id", default: it.int("id"))
                guard pid > 0 else { return nil }
                let moqVal = max(1, it.int("moq", default: it.int("min_order_qty", default: 1)))
                let rawTiers = !it.jsonArray("bulk_tiers").isEmpty ? it.jsonArray("bulk_tiers") : it.jsonArray("wholesale_tiers")
                let tiers: [BulkPriceTier] = rawTiers.compactMap { t in
                    let mq = t.int("min_qty", default: t.int("quantity", default: 0))
                    let up = t.double("unit_price", default: t.double("price", default: 0))
                    return (mq > 0 && up > 0) ? BulkPriceTier(minQty: mq, unitPrice: up) : nil
                }
                return CartProductItem(
                    id: it.int("id", default: pid),
                    productId: pid,
                    title: it.string("title").isEmpty ? it.string("name", default: "Beauty Product") : it.string("title"),
                    baseUnitPrice: it.double("unit_price", default: it.double("price", default: 0)),
                    bulkTiers: tiers,
                    qty: max(moqVal, it.int("qty", default: it.int("quantity", default: moqVal))),
                    moq: moqVal,
                    imageUrl: it.string("image_url").isEmpty ? it.string("image") : it.string("image_url"),
                    variantName: it.string("variant_name")
                )
            }
            guard !items.isEmpty else { continue }
            let vid = v.int("vendor_id", default: v.int("market_store_id", default: idx + 1))
            parsedGroups.append(
                VendorCartGroup(
                    id: "v_\(vid)_\(idx)",
                    vendorId: vid,
                    storeName: v.string("store_name", default: "Lipslay Partner Boutique"),
                    storeLogo: v.string("store_logo"),
                    city: v.string("city", default: "Dubai"),
                    categoryLabel: v.string("category_label", default: "Authentic Salon Retail"),
                    items: items,
                    estimatedDeliveryFee: v.double("estimated_delivery_fee", default: 15.0),
                    freeDeliveryThreshold: v.double("free_delivery_threshold", default: 250.0)
                )
            )
        }
        if !parsedGroups.isEmpty {
            vendorGroups = parsedGroups
        }
    }
}

// MARK: - Multi-Vendor Cart Screen

struct MultiVendorCartView: View {
    @ObservedObject var commerce = CommerceViewModel.shared
    var onOrdersPlaced: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var navigateToCheckout = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let err = commerce.errorMessage, !err.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(LipslayPalette.danger)
                                Text(err)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LipslayPalette.danger)
                                Spacer()
                            }
                            .padding(12)
                            .background(LipslayPalette.danger.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }

                        if commerce.isMultiVendor {
                            HStack(spacing: 10) {
                                Image(systemName: "shippingbox.and.arrow.backward.fill")
                                    .foregroundStyle(LipslayPalette.navBlue)
                                Text("Multi-Boutique Bag: Your items will be dispatched directly from \(commerce.vendorGroups.count) verified UAE boutiques.")
                                    .font(.caption)
                                    .foregroundStyle(LipslayPalette.ink)
                            }
                            .padding(12)
                            .background(LipslayPalette.navBlue.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }

                        if commerce.vendorGroups.isEmpty {
                            LipslayEmptyState(
                                icon: "bag",
                                title: "Your Beauty Bag is Empty",
                                subtitle: "Explore dermatologist-approved serums, salon haircare, and oud mists in Lipslay Mall."
                            )
                            .padding(.top, 48)
                        } else {
                            ForEach(commerce.vendorGroups) { group in
                                vendorCard(group)
                            }

                            summaryCard
                        }
                    }
                    .padding(16)
                    .padding(.bottom, commerce.vendorGroups.isEmpty ? 24 : 96)
                }
                .scrollDismissesKeyboard(.interactively)

                if !commerce.vendorGroups.isEmpty {
                    VStack(spacing: 0) {
                        Divider()
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Total (\(commerce.totalItemCount) items)")
                                    .font(.caption)
                                    .foregroundStyle(LipslayPalette.mute)
                                Text("AED \(Money.format(commerce.grandTotal))")
                                    .font(.titleMedium)
                                    .foregroundStyle(LipslayPalette.coral)
                            }
                            Spacer()
                            Button {
                                navigateToCheckout = true
                            } label: {
                                HStack(spacing: 8) {
                                    Text("Proceed to Checkout")
                                        .font(.titleSmall)
                                    Image(systemName: "arrow.right")
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)
                                .frame(height: 48)
                                .background(LipslayGradients.coralCta)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(LipslayPalette.surface2)
                    }
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Multi-Vendor Bag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                if !commerce.vendorGroups.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear") {
                            Task { await commerce.clearCart() }
                        }
                        .foregroundStyle(LipslayPalette.danger)
                    }
                }
            }
            .navigationDestination(isPresented: $navigateToCheckout) {
                CommerceCheckoutView {
                    onOrdersPlaced?()
                    dismiss()
                }
            }
            .task {
                await commerce.loadCartAndWallet()
            }
        }
    }

    private func vendorCard(_ group: VendorCartGroup) -> some View {
        let groupShip = group.effectiveDeliveryFee(for: commerce.destinationCity)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "storefront.fill")
                    .foregroundStyle(LipslayPalette.coral)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.storeName)
                        .font(.titleSmall)
                        .foregroundStyle(LipslayPalette.ink)
                    Text("\(group.city) • \(group.categoryLabel)")
                        .font(.caption2)
                        .foregroundStyle(LipslayPalette.mute)
                }
                Spacer()
                Text(groupShip == 0 ? "FREE SHIP" : "AED \(Int(groupShip)) Ship")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(groupShip == 0 ? LipslayPalette.emerald : LipslayPalette.mute)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((groupShip == 0 ? LipslayPalette.emerald : LipslayPalette.border).opacity(0.15))
                    .clipShape(Capsule())
            }

            if group.remainingForFreeDelivery > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add AED \(Int(group.remainingForFreeDelivery)) more for FREE Express Delivery")
                        .font(.caption2)
                        .foregroundStyle(LipslayPalette.luxeGold)
                    ProgressView(value: min(group.subtotal, group.freeDeliveryThreshold), total: group.freeDeliveryThreshold)
                        .tint(LipslayPalette.luxeGold)
                }
            }

            Divider()

            ForEach(group.items) { item in
                HStack(spacing: 12) {
                    LipslayAsyncImage(path: item.imageUrl)
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.bodyMedium.weight(.semibold))
                            .foregroundStyle(LipslayPalette.ink)
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            Text("AED \(Money.format(item.unitPrice))")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LipslayPalette.coral)
                            if item.moq > 1 {
                                Text("• MOQ \(item.moq)")
                                    .font(.caption2)
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                        }
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        Button {
                            Task { await commerce.updateItemQuantity(productId: item.productId, newQty: item.qty - 1) }
                        } label: {
                            Image(systemName: item.qty <= item.moq ? "trash" : "minus")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(item.qty <= item.moq ? LipslayPalette.danger : LipslayPalette.ink)
                                .frame(width: 28, height: 28)
                                .background(LipslayPalette.pageBg)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)

                        Text("\(item.qty)")
                            .font(.bodySmall.weight(.bold))
                            .frame(minWidth: 18)

                        Button {
                            Task { await commerce.updateItemQuantity(productId: item.productId, newQty: item.qty + 1) }
                        } label: {
                            Image(systemName: "plus")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(LipslayPalette.coral)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private var summaryCard: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Items Subtotal")
                    .font(.bodySmall)
                    .foregroundStyle(LipslayPalette.mute)
                Spacer()
                Text("AED \(Money.format(commerce.subtotal))")
                    .font(.bodyMedium.weight(.semibold))
                    .foregroundStyle(LipslayPalette.ink)
            }
            HStack {
                Text("UAE Zone Boutique Delivery")
                    .font(.bodySmall)
                    .foregroundStyle(LipslayPalette.mute)
                Spacer()
                Text(commerce.totalDeliveryFee == 0 ? "FREE" : "AED \(Money.format(commerce.totalDeliveryFee))")
                    .font(.bodyMedium.weight(.semibold))
                    .foregroundStyle(commerce.totalDeliveryFee == 0 ? LipslayPalette.emerald : LipslayPalette.ink)
            }
            Divider()
            HStack {
                Text("Grand Total")
                    .font(.titleSmall)
                    .foregroundStyle(LipslayPalette.ink)
                Spacer()
                Text("AED \(Money.format(commerce.grandTotal))")
                    .font(.titleMedium)
                    .foregroundStyle(LipslayPalette.coral)
            }
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

// MARK: - Commerce Checkout Screen (`LOCK-163` Wallet + Live Stripe Card via `UniversalCheckoutSheet` — Zero Duplicate Unpaid Orders!)

struct CommerceCheckoutView: View {
    private enum CheckoutSheet: String, Identifiable {
        case login
        case savedAddresses
        case universalCheckout
        case success

        var id: String { rawValue }
    }

    @ObservedObject var commerce = CommerceViewModel.shared
    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var wallet = AppEnvironment.shared.wallet
    @ObservedObject private var geo = GeoCityStore.shared
    var onCompleted: (() -> Void)? = nil

    @State private var customerName: String = SessionStore.shared.name
    @State private var customerPhone: String = SessionStore.shared.phone
    @State private var deliveryAddress: String = ""
    @State private var selectedCity: String = SessionStore.shared.selectedCityDisplayName
    @State private var paymentMethod: String = "stripe" // "wallet" or "stripe" (LOCK-163)
    @State private var orderNotes: String = ""
    @State private var activeSheet: CheckoutSheet?

    private let api = AppEnvironment.shared.api

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Delivery Address Card + Emirate Zone Switcher
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Doorstep Delivery Address", systemImage: "mappin.and.ellipse")
                            .font(.titleSmall)
                            .foregroundStyle(LipslayPalette.ink)
                        Spacer()
                        Button("Saved Addresses") {
                            activeSheet = .savedAddresses
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(LipslayPalette.navBlue)
                    }

                    Menu {
                        ForEach(geo.pickerCitiesWithoutAll) { c in
                            Button(c.name) {
                                selectedCity = c.name
                                Task { await commerce.refreshZoneShippingQuote(city: c.name) }
                            }
                        }
                    } label: {
                        HStack {
                            Text("Delivery Emirate: \(selectedCity)")
                                .font(.bodySmall.weight(.semibold))
                                .foregroundStyle(LipslayPalette.ink)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .foregroundStyle(LipslayPalette.mute)
                        }
                        .padding(12)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                    }

                    TextField("Recipient Full Name", text: $customerName)
                        .padding(12)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                    TextField("UAE Mobile (+971...)", text: $customerPhone)
                        .keyboardType(.phonePad)
                        .padding(12)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                    TextField("Villa / Apartment, Building, Street, Area", text: $deliveryAddress, axis: .vertical)
                        .lineLimit(2...4)
                        .padding(12)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                // LOCK-163 Real-Time Card & Lipslay Wallet Selector
                VStack(alignment: .leading, spacing: 10) {
                    Label("Payment Method", systemImage: "creditcard.fill")
                        .font(.titleSmall)
                        .foregroundStyle(LipslayPalette.ink)

                    paymentOptionRow(
                        id: "wallet",
                        icon: "wallet.pass.fill",
                        title: "👛 Lipslay Wallet (AED \(Money.format(wallet.balance)))",
                        subtitle: wallet.balance >= commerce.grandTotal
                            ? "Instant 1-tap deduction from your wallet"
                            : "Split balance + pay shortfall via Live Stripe 3DS"
                    )

                    paymentOptionRow(
                        id: "stripe",
                        icon: "creditcard.fill",
                        title: "💳 Live Debit / Credit Card (Stripe 3DS)",
                        subtitle: "Inline Real-Time Card, Saved Cards, or Stripe PaymentSheet"
                    )
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                // Delivery Notes
                VStack(alignment: .leading, spacing: 8) {
                    Text("Courier Instructions (Optional)")
                        .font(.labelLarge)
                        .foregroundStyle(LipslayPalette.ink)
                    TextField("Gate code, reception drop-off, or landmark…", text: $orderNotes)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                }

                // Final Summary
                VStack(spacing: 8) {
                    HStack {
                        Text("Boutiques (\(commerce.vendorGroups.count))")
                            .foregroundStyle(LipslayPalette.mute)
                        Spacer()
                        Text("\(commerce.totalItemCount) items")
                            .foregroundStyle(LipslayPalette.ink)
                    }
                    HStack {
                        Text("Subtotal").foregroundStyle(LipslayPalette.mute)
                        Spacer()
                        Text("AED \(Money.format(commerce.subtotal))").foregroundStyle(LipslayPalette.ink)
                    }
                    HStack {
                        Text("Zone Delivery (\(selectedCity))").foregroundStyle(LipslayPalette.mute)
                        Spacer()
                        Text(commerce.totalDeliveryFee == 0 ? "FREE" : "AED \(Money.format(commerce.totalDeliveryFee))")
                            .foregroundStyle(commerce.totalDeliveryFee == 0 ? LipslayPalette.emerald : LipslayPalette.ink)
                    }
                    Divider()
                    HStack {
                        Text("Total Payable").font(.titleSmall).foregroundStyle(LipslayPalette.ink)
                        Spacer()
                        Text("AED \(Money.format(commerce.grandTotal))")
                            .font(.titleLarge)
                            .foregroundStyle(LipslayPalette.coral)
                    }
                }
                .font(.bodySmall)
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                if let err = commerce.errorMessage {
                    Text(err)
                        .font(.bodySmall)
                        .foregroundStyle(LipslayPalette.danger)
                }

                LipslayPrimaryButton(
                    title: "Pay & Place Order • AED \(Money.format(commerce.grandTotal))",
                    icon: "lock.shield.fill",
                    busy: commerce.isSubmitting
                ) {
                    Task { await initiateCheckout() }
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Checkout")
        .navigationBarTitleDisplayMode(.inline)
        .task { await geo.loadIfNeeded() }
        .sheet(item: $activeSheet, onDismiss: {
            if commerce.showSuccessSheet && activeSheet == nil {
                commerce.showSuccessSheet = false
            }
        }) { sheet in
            switch sheet {
            case .login:
                LoginView(vm: AppEnvironment.shared.auth) {
                    activeSheet = nil
                }

            case .savedAddresses:
                NavigationStack {
                    SavedAddressesView { chosen in
                        let formatted = SavedAddressesView.formatFullAddress(chosen)
                        if !formatted.isEmpty {
                            deliveryAddress = formatted
                        }
                        let c = chosen.string("city")
                        if !c.isEmpty {
                            selectedCity = c
                            Task { await commerce.refreshZoneShippingQuote(city: c) }
                        }
                        activeSheet = nil
                    }
                }

            case .universalCheckout:
                UniversalCheckoutSheet(
                    title: "Lipslay Beauty Mall Order",
                    subtitle: "\(commerce.totalItemCount) item(s) across \(commerce.vendorGroups.count) UAE boutique(s)",
                    totalAmount: commerce.grandTotal,
                    currency: wallet.currency,
                    purpose: "mall_checkout",
                    allowWalletDirect: true,
                    onSuccess: { completion in
                        Task {
                            let ok = await commerce.finalizeVerifiedCheckout(
                                customerName: customerName,
                                customerPhone: customerPhone,
                                fullAddress: deliveryAddress,
                                city: selectedCity,
                                resolvedPayMethod: completion.backendPaymentMethod,
                                orderNote: orderNotes,
                                paymentIntentId: completion.paymentIntentId,
                                sessionId: completion.sessionId,
                                paymentMethodId: completion.paymentMethodId
                            )
                            if ok {
                                activeSheet = .success
                            }
                        }
                    }
                )

            case .success:
                VStack(spacing: 18) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(LipslayPalette.emerald)
                    Text("Order Confirmed!")
                        .font(.headlineMedium)
                        .foregroundStyle(LipslayPalette.ink)
                    Text("Your authentic beauty order has been dispatched to our UAE partner boutique.")
                        .font(.bodyMedium)
                        .foregroundStyle(LipslayPalette.mute)
                        .multilineTextAlignment(.center)

                    ForEach(commerce.placedOrders) { ord in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ord.orderCode).font(.titleSmall)
                                Text(ord.storeName).font(.caption).foregroundStyle(LipslayPalette.mute)
                            }
                            Spacer()
                            Text("AED \(Money.format(ord.totalAed))")
                                .font(.titleSmall)
                                .foregroundStyle(LipslayPalette.coral)
                        }
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }

                    LipslayPrimaryButton(title: "Done") {
                        commerce.showSuccessSheet = false
                        activeSheet = nil
                        onCompleted?()
                    }
                }
                .padding(24)
                .presentationDetents([.medium, .large])
            }
        }
        .onChange(of: commerce.showSuccessSheet) { _, show in
            if show {
                activeSheet = .success
            } else if activeSheet == .success {
                activeSheet = nil
            }
        }
        .onChange(of: session.isLoggedIn) { _, loggedIn in
            if loggedIn && activeSheet == .login {
                activeSheet = nil
            }
        }
        .task {
            await commerce.loadCartAndWallet()
            await commerce.refreshZoneShippingQuote(city: selectedCity)
            if wallet.balance >= commerce.grandTotal && commerce.grandTotal > 0 {
                paymentMethod = "wallet"
            }
            if session.isLoggedIn, deliveryAddress.isEmpty, let res = try? await api.get("/account/addresses") {
                let list = res.jsonArray("addresses").isEmpty ? res.jsonArray("data") : res.jsonArray("addresses")
                if let first = list.first(where: { $0.bool("is_default") }) ?? list.first {
                    deliveryAddress = SavedAddressesView.formatFullAddress(first)
                }
            }
        }
    }

    private func initiateCheckout() async {
        guard session.isLoggedIn else {
            activeSheet = .login
            return
        }
        let cleanAddr = deliveryAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAddr.isEmpty else {
            commerce.errorMessage = "Please enter your UAE delivery address before payment."
            return
        }
        commerce.errorMessage = nil

        if paymentMethod == "wallet" {
            await wallet.fetchBalance()
            if wallet.balance >= commerce.grandTotal {
                let ok = await commerce.finalizeVerifiedCheckout(
                    customerName: customerName,
                    customerPhone: customerPhone,
                    fullAddress: cleanAddr,
                    city: selectedCity,
                    resolvedPayMethod: "wallet",
                    orderNote: orderNotes,
                    paymentIntentId: nil,
                    sessionId: nil,
                    paymentMethodId: nil
                )
                if ok {
                    activeSheet = .success
                }
                return
            }
        }

        // Open UniversalCheckoutSheet BEFORE creating the order on the server so cancelling never leaves unpaid orders!
        activeSheet = .universalCheckout
    }

    private func paymentOptionRow(id: String, icon: String, title: String, subtitle: String) -> some View {
        let selected = paymentMethod == id
        return Button {
            paymentMethod = id
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(selected ? LipslayPalette.coral : LipslayPalette.mute)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.bodyMedium.weight(.semibold))
                        .foregroundStyle(LipslayPalette.ink)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(LipslayPalette.mute)
                }
                Spacer()
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? LipslayPalette.coral : LipslayPalette.subtle)
            }
            .padding(12)
            .background(selected ? LipslayPalette.coral.opacity(0.08) : LipslayPalette.pageBg)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(selected ? LipslayPalette.coral : LipslayPalette.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
