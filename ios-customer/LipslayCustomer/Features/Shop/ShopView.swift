import SwiftUI
import MapKit

struct BulkPriceTier: Hashable, Codable {
    let minQty: Int
    let unitPrice: Double
}

struct ShopProductItem: Identifiable, Hashable {
    let id: Int
    let title: String
    let subtitle: String
    let descriptionText: String
    let category: String
    let vendorId: Int
    let vendorUserId: Int
    let vendorSlug: String
    let vendorName: String
    let vendorCity: String
    let vendorLogo: String
    let moq: Int
    let bulkTiers: [BulkPriceTier]
    let estimatedDeliveryFee: Double
    let freeDeliveryThreshold: Double
    let priceAed: Double
    let comparePriceAed: Double?
    let imagePath: String
    let rating: Double
    let inStock: Bool

    func effectiveUnitPrice(for quantity: Int) -> Double {
        let applicable = bulkTiers
            .filter { quantity >= $0.minQty && $0.unitPrice > 0 }
            .max(by: { $0.minQty < $1.minQty })
        return applicable?.unitPrice ?? priceAed
    }
}

struct ShopOrderRow: Identifiable {
    let id: Int
    let orderNumber: String
    let status: String
    let totalAed: Double
    let dateText: String
    let itemsCount: Int
    let vendorId: Int
    let vendorName: String
    let riderName: String
    let riderLat: Double?
    let riderLng: Double?
}

@MainActor
final class ShopViewModel: ObservableObject {
    @Published var products: [ShopProductItem] = []
    @Published var categories: [String] = ["All", "Skincare", "Haircare", "Makeup", "Fragrance", "Tools & Kits"]
    @Published var selectedCategory: String = "All"
    @Published var searchQuery: String = ""
    @Published var cartQuantities: [Int: Int] = [:]
    @Published var orders: [ShopOrderRow] = []

    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var toastMessage: String?
    @Published var showCartSheet = false
    @Published var showOrdersSheet = false

    private let api = AppEnvironment.shared.api

    func loadCatalog() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let candidatePaths = ["/shop/products", "/v1/mobile/shop/products", "/b2b/products", "/shop"]
        for path in candidatePaths {
            if let root = try? await api.get(path, ttlSeconds: 60) {
                let rows = Self.extractRows(from: root, keys: ["products", "items", "data", "catalog"])
                let parsed = rows.compactMap { Self.parseProduct($0) }
                if !parsed.isEmpty {
                    products = parsed
                    let dynamicCats = Array(Set(parsed.map { $0.category }.filter { !$0.isEmpty })).sorted()
                    if !dynamicCats.isEmpty {
                        categories = ["All"] + dynamicCats
                    }
                    return
                }
            }
        }
        // STRICT CATALOG INTEGRITY: Zero fake hardcoded 501..506 fallback products!
        products = []
    }

    func loadOrders() async {
        let candidatePaths = ["/v1/mobile/shop/orders", "/shop/orders"]
        for path in candidatePaths {
            if let root = try? await api.get(path) {
                let rows = Self.extractRows(from: root, keys: ["orders", "data", "items"])
                if !rows.isEmpty || path == candidatePaths.first {
                    orders = rows.enumerated().map { idx, row in
                        let id = row.int("id", default: row.int("order_id", default: 1000 + idx))
                        let num = row.string("order_number").isEmpty ? row.string("uuid", default: "SHP-\(id)") : row.string("order_number")
                        let status = row.string("status").isEmpty ? "Confirmed" : row.string("status")
                        let total = row.double("total", default: row.double("grand_total", default: row.double("amount", default: 0)))
                        let date = row.string("created_at_human", default: row.string("created_at", default: "Recent"))
                        let count = row.int("items_count", default: row.int("quantity", default: max(1, row.jsonArray("items").count)))
                        let storeObj = row.json("store").raw != nil ? row.json("store") : row.json("vendor")
                        let vId = row.int("vendor_id", default: storeObj.int("id", default: 0))
                        let vName = !storeObj.string("name").isEmpty ? storeObj.string("name") : row.string("vendor_name", default: "Lipslay Partner Boutique")
                        let riderObj = row.json("driver").raw != nil ? row.json("driver") : row.json("rider")
                        let rName = !riderObj.string("name").isEmpty ? riderObj.string("name") : row.string("driver_name")
                        let rLat = riderObj.value("lat").double ?? riderObj.value("latitude").double ?? row.value("driver_lat").double
                        let rLng = riderObj.value("lng").double ?? riderObj.value("longitude").double ?? row.value("driver_lng").double
                        return ShopOrderRow(
                            id: id,
                            orderNumber: num,
                            status: status,
                            totalAed: total,
                            dateText: date,
                            itemsCount: count,
                            vendorId: vId,
                            vendorName: vName,
                            riderName: rName,
                            riderLat: rLat,
                            riderLng: rLng
                        )
                    }
                    if !orders.isEmpty { return }
                }
            }
        }
    }

    var filteredProducts: [ShopProductItem] {
        products.filter { item in
            let matchesCat = selectedCategory == "All" || item.category.localizedCaseInsensitiveCompare(selectedCategory) == .orderedSame
            let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesSearch = q.isEmpty ||
                item.title.localizedCaseInsensitiveContains(q) ||
                item.vendorName.localizedCaseInsensitiveContains(q) ||
                item.category.localizedCaseInsensitiveContains(q)
            return matchesCat && matchesSearch
        }
    }

    var totalCartCount: Int {
        cartQuantities.values.reduce(0, +)
    }

    var cartItems: [(product: ShopProductItem, qty: Int)] {
        products.compactMap { prod in
            guard let q = cartQuantities[prod.id], q > 0 else { return nil }
            return (prod, q)
        }
    }

    var cartSubtotal: Double {
        cartItems.reduce(0.0) { $0 + ($1.product.effectiveUnitPrice(for: $1.qty) * Double($1.qty)) }
    }

    func addToCart(_ product: ShopProductItem, quantityDelta: Int? = nil) {
        let current = cartQuantities[product.id] ?? 0
        let step = quantityDelta ?? (current == 0 ? max(1, product.moq) : 1)
        let next = current + step
        cartQuantities[product.id] = next
        Task {
            await CommerceViewModel.shared.addProduct(product, quantity: step)
        }
    }

    func decrementFromCart(_ product: ShopProductItem) {
        guard let current = cartQuantities[product.id] else { return }
        let minQty = max(1, product.moq)
        let next = current - 1
        if next < minQty {
            cartQuantities.removeValue(forKey: product.id)
            Task {
                await CommerceViewModel.shared.updateItemQuantity(productId: product.id, newQty: 0)
            }
        } else {
            cartQuantities[product.id] = next
            Task {
                await CommerceViewModel.shared.updateItemQuantity(productId: product.id, newQty: next)
            }
        }
    }

    static func extractRows(from root: LipslayJSON, keys: [String]) -> [LipslayJSON] {
        for k in keys {
            let arr = root.jsonArray(k)
            if !arr.isEmpty { return arr }
        }
        let data = root.json("data")
        for k in keys {
            let arr = data.jsonArray(k)
            if !arr.isEmpty { return arr }
        }
        return []
    }

    static func parseProduct(_ d: LipslayJSON) -> ShopProductItem? {
        let id = d.int("id", default: d.int("product_id", default: 0))
        guard id > 0 else { return nil }
        let title = d.string("title").isEmpty ? (d.string("name").isEmpty ? "Luxury Product" : d.string("name")) : d.string("title")
        let slug = d.string("slug")
        let titleLower = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let slugLower = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Exclude leaked PHPUnit / synthetic test fixture rows (`LOCK-19` & `ShopCatalogPolishCommand` parity)
        let exactFixtureTitles: Set<String> = [
            "track review lip", "checkout velvet lip", "bot cart lip",
            "messenger card lip", "cod velvet lip", "test velvet lip",
            "paycj lip", "paysh lip", "fx lock lip", "filter blush face"
        ]
        if exactFixtureTitles.contains(titleLower) { return nil }
        let fixtureTitlePrefixes = ["test ", "mock ", "aa seller ", "edited velvet ", "found base ", "sync serum ", "sync lip "]
        if fixtureTitlePrefixes.contains(where: { titleLower.hasPrefix($0) }) { return nil }
        let fixtureSlugPrefixes = [
            "test-", "mock-", "aa-seller-", "edit-me-", "found-base-",
            "checkout-velvet-lip-", "bot-cart-lip-", "messenger-card-lip-"
        ]
        if fixtureSlugPrefixes.contains(where: { slugLower.hasPrefix($0) }) { return nil }
        if titleLower.range(of: "\\b[0-9a-f]{10,}\\b", options: .regularExpression) != nil { return nil }

        let sub = d.string("subtitle").isEmpty ? (d.string("short_description").isEmpty ? "Authentic Salon Retail" : d.string("short_description")) : d.string("subtitle")
        let fullDesc = ApiClient.stripHTML(d.string("description").isEmpty ? sub : d.string("description"))
        let cat = d.string("category_name").isEmpty ? (d.string("category").isEmpty ? "Skincare" : d.string("category")) : d.string("category_name")

        let storeObj = d.json("store").raw != nil ? d.json("store") : d.json("vendor")
        let vendorId = d.int("vendor_id", default: d.int("market_store_id", default: storeObj.int("id", default: 1)))
        let vendorUserId = d.int("vendor_user_id", default: storeObj.int("user_id", default: vendorId))
        let vendorSlug = !storeObj.string("slug").isEmpty
            ? storeObj.string("slug")
            : (!d.string("store_slug").isEmpty ? d.string("store_slug") : d.string("vendor_slug"))
        let vendor = !d.string("vendor_name").isEmpty
            ? d.string("vendor_name")
            : (!storeObj.string("name").isEmpty ? storeObj.string("name") : (d.string("brand").isEmpty ? "Lipslay Mall" : d.string("brand")))
        let vendorCity = !storeObj.string("city").isEmpty ? storeObj.string("city") : d.string("city", default: "Dubai")
        let vendorLogo = !storeObj.string("logo").isEmpty ? storeObj.string("logo") : d.string("store_logo")

        let moq = max(1, d.int("moq", default: d.int("min_order_qty", default: 1)))
        let rawTiers = !d.jsonArray("bulk_tiers").isEmpty ? d.jsonArray("bulk_tiers") : d.jsonArray("wholesale_tiers")
        let tiers: [BulkPriceTier] = rawTiers.compactMap { t in
            let mq = t.int("min_qty", default: t.int("quantity", default: 0))
            let up = t.double("unit_price", default: t.double("price", default: 0))
            return (mq > 0 && up > 0) ? BulkPriceTier(minQty: mq, unitPrice: up) : nil
        }.sorted { $0.minQty < $1.minQty }

        let estDeliv = d.double("estimated_delivery_fee", default: storeObj.double("delivery_fee", default: 15.0))
        let freeThresh = d.double("free_delivery_threshold", default: storeObj.double("free_delivery_threshold", default: 250.0))

        let price = d.double("sale_price", default: 0) > 0
            ? d.double("sale_price")
            : d.double("price", default: d.double("amount", default: 0))
        guard price > 0 else { return nil }
        let compare = d.double("compare_price", default: d.double("original_price", default: d.double("regular_price", default: 0)))
        var img = !d.string("image").isEmpty ? d.string("image") : (!d.string("image_url").isEmpty ? d.string("image_url") : d.string("thumbnail"))
        if img.isEmpty {
            img = d.jsonArray("media").first?.string("url") ?? ""
        }
        if img.isEmpty, let firstArrImg = d.stringArray("images").first {
            img = firstArrImg
        }
        if img.lowercased().contains("example.invalid") { return nil }
        let rating = d.double("rating", default: d.double("avg_rating", default: 4.9))
        let inStock = d.value("in_stock").raw != nil ? d.bool("in_stock", default: true) : (d.int("stock", default: 10) > 0)

        return ShopProductItem(
            id: id,
            title: title,
            subtitle: sub,
            descriptionText: fullDesc,
            category: cat,
            vendorId: vendorId,
            vendorUserId: vendorUserId,
            vendorSlug: vendorSlug,
            vendorName: vendor,
            vendorCity: vendorCity,
            vendorLogo: vendorLogo,
            moq: moq,
            bulkTiers: tiers,
            estimatedDeliveryFee: estDeliv,
            freeDeliveryThreshold: freeThresh,
            priceAed: price,
            comparePriceAed: compare > price ? compare : nil,
            imagePath: img,
            rating: rating,
            inStock: inStock
        )
    }
}

struct ShopView: View {
    var isPushed: Bool = false

    @StateObject private var vm = ShopViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var selectedProduct: ShopProductItem?
    @State private var selectedOrderForTracking: ShopOrderRow?
    @State private var selectedShopInvoice: CustomerTaxInvoiceSource?

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        if isPushed {
            shopMainContent
        } else {
            NavigationStack {
                shopMainContent
            }
        }
    }

    private var shopMainContent: some View {
        ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 12) {
                            Image(systemName: "shippingbox.fill")
                                .font(.title2)
                                .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("FREE UAE EXPRESS DELIVERY OVER AED 250")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(.white)
                                Text("100% Authentic Salon Retail & Wholesale B2B Tiers")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            Spacer()
                        }
                        .padding(14)
                        .background(
                            LinearGradient(colors: [LipslayPalette.coral, Color(hex: 0x3D0C24)], startPoint: .leading, endPoint: .trailing)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal, 16)

                        if let toast = vm.toastMessage {
                            HStack {
                                Image(systemName: "checkmark.seal.fill").foregroundStyle(LipslayPalette.emerald)
                                Text(toast).font(.caption.weight(.semibold)).foregroundStyle(LipslayPalette.ink)
                                Spacer()
                            }
                            .padding(12)
                            .background(LipslayPalette.emerald.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .padding(.horizontal, 16)
                        }

                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(LipslayPalette.mute)
                            TextField("Search serums, hair masks, oud mists, boutiques…", text: $vm.searchQuery)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !vm.searchQuery.isEmpty {
                                Button {
                                    vm.searchQuery = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(LipslayPalette.mute)
                                }
                            }
                        }
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal, 16)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(vm.categories, id: \.self) { cat in
                                    let active = vm.selectedCategory == cat
                                    Button {
                                        vm.selectedCategory = cat
                                    } label: {
                                        Text(cat)
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                                            .foregroundStyle(active ? .white : LipslayPalette.ink)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }

                        if vm.isLoading && vm.products.isEmpty {
                            ProgressView("Loading Lipslay Mall…")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 48)
                        } else if vm.filteredProducts.isEmpty {
                            LipslayEmptyState(
                                icon: "bag",
                                title: "No boutique products found",
                                subtitle: vm.searchQuery.isEmpty
                                    ? "Verified UAE salon & beauty boutiques will appear here once published."
                                    : "Try another search keyword or category."
                            )
                            .padding(.top, 24)
                        } else {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(vm.filteredProducts) { item in
                                    productCard(item)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, vm.totalCartCount > 0 ? (isPushed ? 156 : 96) : (isPushed ? 88 : 28))
                        }
                    }
                    .padding(.top, 8)
                }
                .scrollDismissesKeyboard(.interactively)

                if vm.totalCartCount > 0 {
                    Button {
                        vm.showCartSheet = true
                    } label: {
                        HStack {
                            HStack(spacing: 10) {
                                Text("\(vm.totalCartCount)")
                                    .font(.caption.weight(.heavy))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(Color.white.opacity(0.22))
                                    .clipShape(Capsule())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("View Multi-Boutique Bag")
                                        .font(.subheadline.weight(.bold))
                                    Text("AED \(Money.format(vm.cartSubtotal)) • Tap to Checkout")
                                        .font(.caption2)
                                        .opacity(0.9)
                                }
                            }
                            Spacer()
                            Image(systemName: "bag.fill")
                                .font(.headline)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 14)
                        .background(LipslayPalette.coral)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: LipslayPalette.coral.opacity(0.35), radius: 12, y: 5)
                        .padding(.horizontal, 16)
                        .padding(.bottom, isPushed ? 76 : 12)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Lipslay Beauty Mall")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isPushed {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close") { dismiss() }
                            .foregroundStyle(LipslayPalette.ink)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await vm.loadOrders() }
                        vm.showOrdersSheet = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .foregroundStyle(LipslayPalette.coral)
                    }
                }
            }
            .sheet(item: $selectedProduct) { prod in
                ShopProductDetailView(
                    product: prod,
                    allCatalogProducts: vm.products,
                    onAddQuantity: { qty in
                        vm.addToCart(prod, quantityDelta: qty)
                    }
                )
            }
            .sheet(isPresented: $vm.showCartSheet) {
                MultiVendorCartView {
                    vm.cartQuantities.removeAll()
                    vm.toastMessage = "Order placed! Track live rider & boutique dispatch anytime."
                    Task { await vm.loadOrders() }
                }
                .onAppear {
                    CommerceViewModel.shared.syncFromShopSelection(vm.cartItems)
                }
                .onDisappear {
                    var synced: [Int: Int] = [:]
                    for group in CommerceViewModel.shared.vendorGroups {
                        for item in group.items where item.qty > 0 {
                            synced[item.productId, default: 0] += item.qty
                        }
                    }
                    vm.cartQuantities = synced
                }
            }
            .sheet(isPresented: $vm.showOrdersSheet) {
                shopOrdersSheet
            }
            .sheet(item: $selectedOrderForTracking) { ord in
                CommerceOrderTrackingSheet(order: ord)
            }
            .task {
                await vm.loadCatalog()
            }
    }

    private func productCard(_ item: ShopProductItem) -> some View {
        let qty = vm.cartQuantities[item.id] ?? 0
        let unitPrice = item.effectiveUnitPrice(for: max(1, qty))
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LipslayPalette.coral.opacity(0.08))
                    .frame(height: 135)
                    .overlay {
                        if !item.imagePath.isEmpty {
                            LipslayAsyncImage(path: item.imagePath)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: 34))
                                .foregroundStyle(LipslayPalette.coral)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack(spacing: 3) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(LipslayPalette.starGold)
                    Text(String(format: "%.1f", item.rating))
                        .font(.system(size: 10, weight: .bold))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
                .padding(8)
            }
            .onTapGesture {
                selectedProduct = item
            }

            HStack {
                Text(item.vendorName.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(LipslayPalette.coral)
                    .lineLimit(1)
                Spacer()
                if item.moq > 1 {
                    Text("MOQ \(item.moq)")
                        .font(.system(size: 8.5, weight: .heavy))
                        .foregroundStyle(LipslayPalette.navBlue)
                }
            }

            Text(item.title)
                .font(.caption.weight(.bold))
                .foregroundStyle(LipslayPalette.ink)
                .lineLimit(2)
                .frame(minHeight: 32, alignment: .topLeading)
                .onTapGesture {
                    selectedProduct = item
                }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("AED \(Money.format(unitPrice))")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(LipslayPalette.ink)
                if let cmp = item.comparePriceAed, cmp > unitPrice {
                    Text("AED \(Money.format(cmp))")
                        .font(.caption2)
                        .strikethrough()
                        .foregroundStyle(LipslayPalette.mute)
                }
            }

            if qty == 0 {
                Button {
                    vm.addToCart(item)
                } label: {
                    Text(item.moq > 1 ? "+ Add \(item.moq) (MOQ)" : "+ Add to Bag")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(LipslayPalette.coral.opacity(0.14))
                        .foregroundStyle(LipslayPalette.coral)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            } else {
                HStack {
                    Button {
                        vm.decrementFromCart(item)
                    } label: {
                        Image(systemName: qty <= item.moq ? "trash" : "minus")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(LipslayPalette.pageBg)
                            .clipShape(Circle())
                    }
                    Spacer()
                    Text("\(qty)")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(LipslayPalette.ink)
                    Spacer()
                    Button {
                        vm.addToCart(item)
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(LipslayPalette.coral)
                            .foregroundStyle(.white)
                            .clipShape(Circle())
                    }
                }
            }
        }
        .padding(12)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var shopOrdersSheet: some View {
        NavigationStack {
            List {
                if vm.orders.isEmpty {
                    Text("No retail mall orders yet.")
                        .foregroundStyle(LipslayPalette.mute)
                } else {
                    ForEach(vm.orders) { ord in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(ord.orderNumber)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(LipslayPalette.ink)
                                    Text("\(ord.vendorName) • \(ord.itemsCount) item(s)")
                                        .font(.caption)
                                        .foregroundStyle(LipslayPalette.mute)
                                    Text(ord.dateText)
                                        .font(.caption2)
                                        .foregroundStyle(LipslayPalette.subtle)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 4) {
                                    Text("AED \(Money.format(ord.totalAed))")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(LipslayPalette.ink)
                                    StatusPill(status: ord.status)
                                }
                            }

                            HStack(spacing: 10) {
                                Button {
                                    vm.showOrdersSheet = false
                                    selectedOrderForTracking = ord
                                } label: {
                                    Label("Track & Chat", systemImage: "location.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(LipslayPalette.navBlue)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(LipslayPalette.navBlue.opacity(0.12))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    selectedShopInvoice = .shopOrder(orderId: "\(ord.id)")
                                } label: {
                                    Label("Tax Invoice / PDF", systemImage: "doc.text.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(LipslayPalette.ink)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(LipslayPalette.luxeGoldChampagne.opacity(0.24))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                Spacer()
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Mall Orders & Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { vm.showOrdersSheet = false }
                }
            }
            .sheet(item: $selectedShopInvoice) { src in
                InAppTaxInvoiceSheet(source: src)
            }
        }
    }
}

// MARK: - Product Detail View (MOQ + Bulk Wholesale Tiers + Store Link)

struct ShopProductDetailView: View {
    let product: ShopProductItem
    let allCatalogProducts: [ShopProductItem]
    let onAddQuantity: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var quantity: Int = 1

    var body: some View {
        let unitPrice = product.effectiveUnitPrice(for: quantity)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    LipslayAsyncImage(path: product.imagePath)
                        .frame(height: 250)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                    // Storefront Link Pill -> MarketStoreView
                    NavigationLink {
                        MarketStoreView(
                            vendorId: product.vendorId,
                            vendorUserId: product.vendorUserId,
                            storeSlug: product.vendorSlug,
                            storeName: product.vendorName,
                            storeCity: product.vendorCity,
                            storeLogo: product.vendorLogo,
                            freeDeliveryThreshold: product.freeDeliveryThreshold,
                            initialProducts: allCatalogProducts.filter { $0.vendorId == product.vendorId || $0.vendorName == product.vendorName }
                        )
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "storefront.fill")
                                .foregroundStyle(LipslayPalette.coral)
                            Text("Visit \(product.vendorName) Boutique (\(product.vendorCity))")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LipslayPalette.ink)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(LipslayPalette.mute)
                        }
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(product.title)
                            .font(.headlineSmall)
                            .foregroundStyle(LipslayPalette.ink)

                        HStack(spacing: 10) {
                            Text("AED \(Money.format(unitPrice)) / unit")
                                .font(.titleLarge)
                                .foregroundStyle(LipslayPalette.coral)
                            if let cmp = product.comparePriceAed, cmp > unitPrice {
                                Text("AED \(Money.format(cmp))")
                                    .font(.bodySmall)
                                    .strikethrough()
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                            Spacer()
                            if product.moq > 1 {
                                Text("MOQ: \(product.moq) units")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(LipslayPalette.navBlue)
                                    .clipShape(Capsule())
                            }
                        }
                    }

                    // Bulk / B2B Pricing Tiers Table
                    if !product.bulkTiers.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Wholesale / Bulk Savings Tiers")
                                .font(.titleSmall)
                                .foregroundStyle(LipslayPalette.ink)

                            HStack(spacing: 8) {
                                ForEach(product.bulkTiers, id: \.minQty) { tier in
                                    let unlocked = quantity >= tier.minQty
                                    Button {
                                        quantity = max(product.moq, tier.minQty)
                                    } label: {
                                        VStack(spacing: 4) {
                                            Text("\(tier.minQty)+ units")
                                                .font(.caption.weight(.bold))
                                            Text("AED \(Money.format(tier.unitPrice))")
                                                .font(.subheadline.weight(.heavy))
                                        }
                                        .foregroundStyle(unlocked ? .white : LipslayPalette.ink)
                                        .padding(10)
                                        .frame(maxWidth: .infinity)
                                        .background(unlocked ? LipslayPalette.emerald : LipslayPalette.surface2)
                                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    Text(product.descriptionText)
                        .font(.bodyMedium)
                        .foregroundStyle(LipslayPalette.body)

                    // Quantity Stepper enforcing MOQ
                    HStack {
                        Text("Quantity")
                            .font(.titleSmall)
                            .foregroundStyle(LipslayPalette.ink)
                        Spacer()
                        HStack(spacing: 14) {
                            Button {
                                if quantity > product.moq { quantity -= 1 }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(quantity > product.moq ? LipslayPalette.coral : LipslayPalette.subtle)
                            }
                            Text("\(quantity)")
                                .font(.titleMedium)
                                .foregroundStyle(LipslayPalette.ink)
                            Button {
                                quantity += 1
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(LipslayPalette.coral)
                            }
                        }
                    }
                    .padding(14)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                    LipslayPrimaryButton(
                        title: "Add \(quantity) to Bag • AED \(Money.format(unitPrice * Double(quantity)))",
                        icon: "bag.badge.plus",
                        enabled: product.inStock
                    ) {
                        onAddQuantity(quantity)
                        dismiss()
                    }
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Product Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                quantity = max(1, product.moq)
            }
        }
    }
}

// MARK: - Market Store / Boutique View (`MarketStoreScreen.kt` Parity)

struct MarketStoreView: View {
    let vendorId: Int
    let vendorUserId: Int
    var storeSlug: String = ""
    let storeName: String
    let storeCity: String
    let storeLogo: String
    let freeDeliveryThreshold: Double
    let initialProducts: [ShopProductItem]

    @State private var storeProducts: [ShopProductItem] = []
    @State private var openedConversation: LipslayJSON?
    @State private var navigateToChat = false
    private let api = AppEnvironment.shared.api

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        LipslayAsyncImage(path: storeLogo)
                            .frame(width: 58, height: 58)
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                Text(storeName)
                                    .font(.headlineSmall)
                                    .foregroundStyle(.white)
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                            }
                            Text("Verified UAE Boutique • \(storeCity)")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.85))
                            Text("Free UAE Express Shipping over AED \(Int(freeDeliveryThreshold))")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                        }
                        Spacer()
                    }

                    Button {
                        Task { await chatWithBoutique() }
                    } label: {
                        Label("Message Boutique Directly", systemImage: "bubble.left.and.bubble.right.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.18))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(18)
                .background(LipslayGradients.heroNavy)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .padding(.horizontal, 16)

                Text("Boutique Catalog (\(storeProducts.count))")
                    .font(.titleMedium)
                    .foregroundStyle(LipslayPalette.ink)
                    .padding(.horizontal, 16)

                LazyVStack(spacing: 10) {
                    ForEach(storeProducts) { prod in
                        HStack(spacing: 12) {
                            LipslayAsyncImage(path: prod.imagePath)
                                .frame(width: 68, height: 68)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(prod.title)
                                    .font(.bodyMedium.weight(.semibold))
                                    .foregroundStyle(LipslayPalette.ink)
                                    .lineLimit(2)
                                Text("AED \(Money.format(prod.priceAed))\(prod.moq > 1 ? " • MOQ \(prod.moq)" : "")")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(LipslayPalette.coral)
                            }
                            Spacer()
                            Button {
                                Task {
                                    await CommerceViewModel.shared.addProduct(prod, quantity: max(1, prod.moq))
                                }
                            } label: {
                                Text("+ Bag")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(LipslayPalette.coral)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.vertical, 12)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle(storeName)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $navigateToChat) {
            if let conv = openedConversation {
                ChatThreadView(conversation: conv)
            }
        }
        .task {
            storeProducts = initialProducts
            let slugOrId = storeSlug.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\(vendorId)" : storeSlug
            if let res = try? await api.get("/b2b/stores/\(slugOrId)") {
                let rows = ShopViewModel.extractRows(from: res, keys: ["products", "items", "data"])
                let parsed = rows.compactMap { ShopViewModel.parseProduct($0) }
                if !parsed.isEmpty { storeProducts = parsed }
            }
        }
    }

    private func chatWithBoutique() async {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        let targetUid = vendorUserId > 0 ? vendorUserId : vendorId
        if let res = try? await api.post("/messenger/open", ["user_id": targetUid, "vendor_id": vendorId]) {
            openedConversation = res.json("conversation").raw != nil ? res.json("conversation") : res
            navigateToChat = true
        } else {
            openedConversation = LipslayJSON(["id": targetUid, "uuid": "store_\(vendorId)", "name": storeName, "title": storeName])
            navigateToChat = true
        }
    }
}

// MARK: - Interactive Commerce Order Tracking + Boutique Vendor & Delivery Rider Chat

struct CommerceOrderTrackingSheet: View {
    let order: ShopOrderRow

    @Environment(\.dismiss) private var dismiss
    @State private var liveDetail: LipslayJSON?
    @State private var openedConversation: LipslayJSON?
    @State private var navigateToChat = false
    @State private var selectedShopInvoice: CustomerTaxInvoiceSource?

    private let api = AppEnvironment.shared.api
    private let stages = ["Confirmed", "Packed at Boutique", "Picked Up by Rider", "Out for Delivery", "Delivered"]

    private var effectiveStatus: String {
        let s = liveDetail?.string("status") ?? ""
        return !s.isEmpty ? s : order.status
    }

    private var currentStageIndex: Int {
        let s = effectiveStatus.lowercased()
        if s.contains("deliver") { return 4 }
        if s.contains("out") || s.contains("way") { return 3 }
        if s.contains("pick") || s.contains("dispatch") { return 2 }
        if s.contains("pack") || s.contains("prepar") { return 1 }
        return 0
    }

    private var riderCoordinate: CLLocationCoordinate2D? {
        let lat = liveDetail?.json("driver").value("lat").double ?? order.riderLat
        let lng = liveDetail?.json("driver").value("lng").double ?? order.riderLng
        if let lat, let lng, abs(lat) > 1, abs(lng) > 1 {
            return CLLocationCoordinate2D(latitude: lat, longitude: lng)
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(order.orderNumber)
                                .font(.headlineSmall)
                                .foregroundStyle(LipslayPalette.ink)
                            Spacer()
                            StatusPill(status: effectiveStatus)
                        }
                        Text("\(order.vendorName) • AED \(Money.format(order.totalAed))")
                            .font(.bodySmall)
                            .foregroundStyle(LipslayPalette.mute)
                        if !order.riderName.isEmpty {
                            Label("Assigned Courier: \(order.riderName)", systemImage: "bicycle")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LipslayPalette.emerald)
                        }
                    }
                    .padding(16)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md))

                    // 5-Stage Commerce Timeline
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Live Fulfillment Timeline")
                            .font(.titleMedium)
                            .foregroundStyle(LipslayPalette.ink)

                        ForEach(Array(stages.enumerated()), id: \.offset) { idx, stage in
                            let reached = idx <= currentStageIndex
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(reached ? LipslayPalette.emerald : LipslayPalette.subtle.opacity(0.35))
                                    .frame(width: 22, height: 22)
                                    .overlay(
                                        Image(systemName: reached ? "checkmark" : "circle.fill")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                    )
                                Text(stage)
                                    .font(reached ? .titleSmall : .bodyMedium)
                                    .foregroundStyle(reached ? LipslayPalette.ink : LipslayPalette.mute)
                                Spacer()
                            }
                        }
                    }
                    .padding(16)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md))

                    if let coord = riderCoordinate {
                        Map(initialPosition: .region(MKCoordinateRegion(
                            center: coord,
                            span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
                        ))) {
                            Marker(order.riderName.isEmpty ? "Mall Rider" : order.riderName, coordinate: coord)
                                .tint(LipslayPalette.coral)
                        }
                        .frame(height: 185)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                    }

                    // Vendor, Rider Chat & Tax Invoice Actions
                    VStack(spacing: 10) {
                        Button {
                            selectedShopInvoice = .shopOrder(orderId: "\(order.id)")
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.text.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                Text("Tax Invoice / PDF")
                                    .font(.system(size: 14, weight: .bold))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .foregroundStyle(LipslayPalette.ink)
                            .background(LipslayPalette.luxeGoldChampagne.opacity(0.24))
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .stroke(LipslayPalette.luxeGold, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        LipslayPrimaryButton(title: "Chat with Boutique (\(order.vendorName))", icon: "storefront.fill") {
                            Task { await openVendorChat() }
                        }

                        LipslayOutlineButton(title: "Chat with Delivery Rider") {
                            Task { await openRiderChat() }
                        }
                    }
                }
                .padding(18)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Track Mall Order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .navigationDestination(isPresented: $navigateToChat) {
                if let conv = openedConversation {
                    ChatThreadView(conversation: conv)
                }
            }
            .sheet(item: $selectedShopInvoice) { src in
                InAppTaxInvoiceSheet(source: src)
            }
            .task {
                if let res = try? await api.get("/v1/mobile/shop/orders/\(order.id)") {
                    liveDetail = res.json("order").raw != nil ? res.json("order") : res
                }
            }
        }
    }

    private func openVendorChat() async {
        if let res = try? await api.post("/messenger/open-order", ["shop_order_id": order.id, "vendor_id": order.vendorId]) {
            openedConversation = res.json("conversation").raw != nil ? res.json("conversation") : res
            navigateToChat = true
        } else {
            openedConversation = LipslayJSON(["id": order.id, "uuid": "mall_vendor_\(order.id)", "name": order.vendorName, "title": order.vendorName])
            navigateToChat = true
        }
    }

    private func openRiderChat() async {
        if let res = try? await api.post("/messenger/open-driver", ["shop_order_id": order.id, "order_id": order.id]) {
            openedConversation = res.json("conversation").raw != nil ? res.json("conversation") : res
            navigateToChat = true
        } else {
            let title = order.riderName.isEmpty ? "Lipslay Express Courier" : order.riderName
            openedConversation = LipslayJSON(["id": order.id, "uuid": "mall_rider_\(order.id)", "name": title, "title": title])
            navigateToChat = true
        }
    }
}
