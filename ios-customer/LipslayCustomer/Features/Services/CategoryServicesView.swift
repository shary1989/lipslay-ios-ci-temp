import SwiftUI

/// Category services & service detail screen (parity with `CategoryServicesScreen.kt` + `ServiceDetailScreen.kt`).
struct CategoryServicesView: View {
    let category: HomeCategory

    @ObservedObject private var draft = BookingDraftStore.shared
    @ObservedObject private var session = SessionStore.shared
    @State private var services: [LipslayJSON] = []
    @State private var staffRows: [LipslayJSON] = []
    @State private var subcategories: [LipslayJSON] = []
    @State private var selectedSubSlug: String = "all"
    @State private var search: String = ""
    @State private var isLoading = false
    @State private var error: String?
    @State private var showBookingWizard = false
    @State private var pendingOpenWizard = false
    @State private var selectedServiceForDetail: LipslayJSON?
    @State private var selectedSpecialistForDetail: LipslayJSON?

    private let api = AppEnvironment.shared.api

    private var isPackagesCategory: Bool {
        let slugLower = category.slug.lowercased()
        return category.id == "7315"
            || slugLower == "ladies-packages"
            || slugLower == "combo-deals"
            || category.name.lowercased().contains("package")
    }

    private var displayTitle: String {
        category.id == "7315" ? "Lipslay Packages" : category.name
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(spacing: 14) {
                    LipslayBackBar(title: displayTitle)

                    // Search bar
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundColor(LipslayPalette.mute)
                        TextField("Search in \(displayTitle)…", text: $search)
                            .textFieldStyle(.plain)
                        if !search.isEmpty {
                            Button(action: { search = "" }) {
                                Image(systemName: "xmark.circle.fill").foregroundColor(LipslayPalette.subtle)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(LipslayPalette.surface2)
                    .clipShape(Capsule())
                    .padding(.horizontal, 20)

                    // Subcategory filter pills
                    if !subcategories.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                subPill(title: "All", slug: "all")
                                ForEach(Array(subcategories.enumerated()), id: \.offset) { _, sub in
                                    let sSlug = sub.string("slug").isEmpty ? sub.string("id") : sub.string("slug")
                                    subPill(title: sub.string("name"), slug: sSlug)
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    }

                    if isLoading && services.isEmpty {
                        ProgressView().padding(.top, 48)
                    } else if filteredServices.isEmpty && staffRows.isEmpty {
                        LipslayEmptyState(
                            icon: "sparkles",
                            title: category.comingSoon ? "Coming Soon in \(session.selectedCityDisplayName)" : "No services found",
                            subtitle: error ?? "Try another category or search term."
                        )
                    } else {
                        if !isPackagesCategory && !staffRows.isEmpty {
                            specialistsSection(title: "Specialists (\(staffRows.count))")
                        }

                        if !filteredServices.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(isPackagesCategory ? "Lipslay Packages (\(filteredServices.count))" : "Treatments (\(filteredServices.count))")
                                    .font(.titleSmall)
                                    .foregroundColor(LipslayPalette.ink)
                                    .padding(.horizontal, 20)

                                LazyVStack(spacing: 12) {
                                    ForEach(Array(filteredServices.enumerated()), id: \.offset) { _, svc in
                                        ServiceRowCard(
                                            service: svc,
                                            onTapDetail: { selectedServiceForDetail = svc }
                                        )
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }

                        if isPackagesCategory && !staffRows.isEmpty {
                            specialistsSection(title: "Lipslay Specialists (\(staffRows.count))")
                        }
                    }
                }
                .padding(.bottom, draft.totalCount > 0 ? 96 : 24)
            }
            .scrollDismissesKeyboard(.interactively)

            if draft.totalCount > 0 {
                BookingFloatingCartBar {
                    showBookingWizard = true
                }
            }
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationBarHidden(true)
        .task { await load() }
        .sheet(isPresented: $showBookingWizard) {
            BookingWizardView()
        }
        .sheet(
            item: Binding(
                get: { selectedServiceForDetail.map { IdentifiableJSON(json: $0) } },
                set: { if $0 == nil { selectedServiceForDetail = nil } }
            ),
            onDismiss: {
                if pendingOpenWizard {
                    pendingOpenWizard = false
                    showBookingWizard = true
                }
            }
        ) { wrapper in
            ServiceDetailSheet(service: wrapper.json) {
                pendingOpenWizard = true
                selectedServiceForDetail = nil
            }
        }
        .sheet(
            item: Binding(
                get: { selectedSpecialistForDetail.map { IdentifiableJSON(json: $0) } },
                set: { if $0 == nil { selectedSpecialistForDetail = nil } }
            )
        ) { wrapper in
            NavigationStack {
                ExpertProfileView(expertSummary: wrapper.json)
            }
        }
    }

    @ViewBuilder
    private func specialistsSection(title: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.titleSmall)
                .foregroundColor(LipslayPalette.ink)
                .padding(.horizontal, 20)

            LazyVStack(spacing: 10) {
                ForEach(Array(staffRows.enumerated()), id: \.offset) { _, st in
                    let stId = st.int("id") != 0 ? st.int("id") : st.int("user_id")
                    let stName = st.string("name", default: "Specialist")
                    let stImg = !st.string("image").isEmpty ? st.string("image") : st.string("photo")
                    let stSub = st.string("sub_title", default: isPackagesCategory ? "Lipslay Packages Specialist" : "Verified Specialist")

                    HStack(spacing: 12) {
                        LipslayAsyncImage(path: stImg)
                            .frame(width: 50, height: 50)
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text(stName)
                                .font(.titleSmall)
                                .foregroundColor(LipslayPalette.ink)
                                .lineLimit(1)
                            Text(stSub)
                                .font(.bodySmall)
                                .foregroundColor(LipslayPalette.mute)
                                .lineLimit(1)
                        }

                        Spacer()

                        Button {
                            if stId > 0 {
                                draft.selectedExpertId = stId
                                draft.selectedExpertName = stName
                            }
                            selectedSpecialistForDetail = st
                        } label: {
                            Text("Book")
                                .font(.labelMedium)
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(LipslayGradients.coralCta)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .stroke(LipslayPalette.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .onTapGesture {
                        selectedSpecialistForDetail = st
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func subPill(title: String, slug: String) -> some View {
        let active = selectedSubSlug == slug
        return Button {
            selectedSubSlug = slug
        } label: {
            Text(title)
                .font(.labelLarge)
                .foregroundColor(active ? .white : LipslayPalette.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func normalizeText(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "`", with: "")
    }

    private var filteredServices: [LipslayJSON] {
        services.filter { svc in
            let matchesSearch: Bool = {
                let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return true }
                let q = normalizeText(trimmed)
                return normalizeText(svc.string("name")).contains(q)
                    || normalizeText(svc.string("title")).contains(q)
                    || normalizeText(svc.string("description")).contains(q)
            }()
            let matchesSub: Bool = {
                guard selectedSubSlug != "all" else { return true }
                let catSlug = svc.string("category_slug").isEmpty ? svc.string("sub_category_id") : svc.string("category_slug")
                return catSlug == selectedSubSlug || svc.string("category_id") == selectedSubSlug
            }()
            return matchesSearch && matchesSub
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let city = (session.selectedCity.isEmpty || session.selectedCity == "all") ? "dubai" : session.selectedCity
        let catLower = "\(category.name) \(category.slug)".lowercased()
        // LOCK-153: Cleaning is strictly geo-fenced to Abu Dhabi
        if (catLower.contains("clean") || catLower.contains("maid")) && city.lowercased() != "abu-dhabi" {
            services = []
            error = "Home Cleaning is currently exclusive to Abu Dhabi."
            return
        }
        let catId = category.id
        let slug = category.slug.isEmpty ? category.id : category.slug
        do {
            var loadedServices: [LipslayJSON] = []
            if let obj = try? await api.get("/search?id=\(catId)&city=\(city)", ttlSeconds: 45) {
                let s1 = obj.jsonArray("services")
                let s2 = obj.jsonArray("results")
                let s3 = obj.jsonArray("items")
                let s4 = obj.json("services").jsonArray("data")
                loadedServices = !s1.isEmpty ? s1 : (!s2.isEmpty ? s2 : (!s3.isEmpty ? s3 : s4))
                let subs = obj.jsonArray("subcategories").isEmpty ? obj.jsonArray("children") : obj.jsonArray("subcategories")
                if !subs.isEmpty { subcategories = subs }
            }
            if loadedServices.isEmpty, let catObj = try? await api.get("/categories?city=\(city)&only_with_staff=1&active_only=1", ttlSeconds: 45) {
                let allCats = catObj.jsonArray("categories").isEmpty ? catObj.jsonArray("data") : catObj.jsonArray("categories")
                for c in allCats {
                    let cId = c.string("id")
                    let cSlug = c.string("slug")
                    if cId == catId || cSlug == slug || c.string("name").localizedCaseInsensitiveContains(category.name) {
                        let svcs = c.jsonArray("services").isEmpty ? c.jsonArray("services_list") : c.jsonArray("services")
                        if !svcs.isEmpty {
                            loadedServices.append(contentsOf: svcs)
                        }
                    }
                }
                // STRICT CATALOG INTEGRITY: Never dump unrelated services from other categories into an empty category!
            }
            services = loadedServices

            let slugLower = category.slug.lowercased()
            let genderSuffix = (category.id == "7315" || slugLower == "ladies-packages" || slugLower == "combo-deals") ? "&for=female" : ""
            if let bRes = try? await api.get("/beauty/\(city)?category_id=\(catId)\(genderSuffix)", ttlSeconds: 45) {
                let expertsArr = bRes.jsonArray("experts")
                let providersArr = bRes.jsonArray("providers")
                let staffArr = bRes.jsonArray("staff")
                let loadedStaff = !expertsArr.isEmpty ? expertsArr : (!providersArr.isEmpty ? providersArr : staffArr)
                if !loadedStaff.isEmpty {
                    staffRows = loadedStaff
                }
            }

            error = nil
        }
    }
}

struct IdentifiableJSON: Identifiable {
    let id: String
    let json: LipslayJSON

    init(json: LipslayJSON) {
        let rawId = json.string("id", default: json.string("slug", default: json.string("name", default: "item")))
        self.id = rawId.isEmpty ? "item" : rawId
        self.json = json
    }
}

// MARK: - Service Row Card with +Add / Stepper

struct ServiceRowCard: View {
    let service: LipslayJSON
    var expertId: Int? = nil
    var expertName: String? = nil
    var onTapDetail: (() -> Void)? = nil

    @ObservedObject private var draft = BookingDraftStore.shared

    private var serviceId: Int {
        service.int("id") != 0 ? service.int("id") : service.int("service_id")
    }

    var body: some View {
        let name = service.string("name").isEmpty ? service.string("title") : service.string("name")
        let desc = ApiClient.stripHTML(service.string("description").isEmpty ? service.string("short_description") : service.string("description"))
        let image = service.string("image").isEmpty ? service.string("icon") : service.string("image")
        let rawDur = service.string("duration").isEmpty ? service.string("time") : service.string("duration")
        let duration = rawDur.isEmpty || rawDur == "0" ? "⚡ Express Booking" : rawDur
        let priceStr = service.money("sale_price", "discount", "price", "charges")
        let oldPriceStr = service.money("was_price", "regular_price", "old_price", "price")
        let qty = draft.quantity(for: serviceId)

        HStack(alignment: .top, spacing: 14) {
            LipslayAsyncImage(path: image)
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .onTapGesture { onTapDetail?() }

            VStack(alignment: .leading, spacing: 5) {
                Text(name)
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)
                    .lineLimit(2)
                    .onTapGesture { onTapDetail?() }

                if !desc.isEmpty {
                    Text(desc)
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                        .lineLimit(2)
                }

                HStack(spacing: 8) {
                    Label(duration, systemImage: "clock")
                        .font(.labelSmall)
                        .foregroundColor(LipslayPalette.subtle)
                    if let promoBadge = service.string("promo_badge").isEmpty ? nil : service.string("promo_badge") {
                        Text(promoBadge)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(LipslayPalette.coral)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(LipslayPalette.coral.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(priceStr.uppercased().contains("AED") ? priceStr : "AED \(priceStr.isEmpty ? "0" : priceStr)")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.coral)
                        if !oldPriceStr.isEmpty && oldPriceStr != priceStr {
                            Text("AED \(oldPriceStr)")
                                .font(.caption2)
                                .strikethrough()
                                .foregroundColor(LipslayPalette.subtle)
                        }
                    }

                    Spacer()

                    if qty == 0 {
                        Button {
                            draft.add(service: service, expertId: expertId, expertName: expertName)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                Text("Add")
                            }
                            .font(.labelLarge)
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(LipslayGradients.coralCta)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    } else {
                        HStack(spacing: 10) {
                            Button {
                                draft.decrement(serviceId: serviceId)
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(LipslayPalette.coral)
                                    .frame(width: 26, height: 26)
                                    .background(LipslayPalette.coral.opacity(0.12))
                                    .clipShape(Circle())
                            }
                            Text("\(qty)")
                                .font(.titleSmall)
                                .foregroundColor(LipslayPalette.ink)
                            Button {
                                draft.add(service: service, expertId: expertId, expertName: expertName)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 26, height: 26)
                                    .background(LipslayPalette.coral)
                                    .clipShape(Circle())
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

// MARK: - Floating Booking Cart Bottom Bar

struct BookingFloatingCartBar: View {
    @ObservedObject private var draft = BookingDraftStore.shared
    let onCheckout: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(draft.totalCount) service\(draft.totalCount == 1 ? "" : "s") selected")
                    .font(.labelMedium)
                    .foregroundColor(.white.opacity(0.85))
                Text("AED \(Money.format(draft.subtotal))")
                    .font(.titleMedium)
                    .foregroundColor(.white)
            }
            Spacer()
            Button(action: onCheckout) {
                HStack(spacing: 6) {
                    Text("Book Now")
                        .font(.system(size: 14, weight: .bold))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundColor(LipslayPalette.coral)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Color.white)
                .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(LipslayGradients.coralCta)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .shadow(color: LipslayPalette.coral.opacity(0.35), radius: 12, y: 4)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }
}

// MARK: - Service Detail Sheet

struct ServiceDetailSheet: View {
    let service: LipslayJSON
    let onBookNow: () -> Void
    @ObservedObject private var draft = BookingDraftStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selectedOption: ServiceOption?

    private var basePrice: Double {
        let rawPrice = service.money("sale_price", "discount", "price", "charges")
            .replacingOccurrences(of: "AED", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        return Double(rawPrice) ?? service.double("sale_price", default: service.double("discount", default: service.double("price")))
    }

    private var availableOptions: [ServiceOption] {
        ServiceOption.options(for: service, basePrice: basePrice)
    }

    var body: some View {
        let name = service.string("name").isEmpty ? service.string("title") : service.string("name")
        let desc = ApiClient.stripHTML(service.string("description").isEmpty ? service.string("short_description") : service.string("description"))
        let image = service.string("image").isEmpty ? service.string("icon") : service.string("image")
        let rawDur = service.string("duration").isEmpty ? service.string("time") : service.string("duration")
        let duration = rawDur.isEmpty || rawDur == "0" ? "⚡ Express Booking" : rawDur
        let resolvedPrice: Double = {
            if let opt = selectedOption {
                return opt.overridePrice ?? (basePrice + opt.priceDelta)
            }
            return basePrice
        }()

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    LipslayAsyncImage(path: image)
                        .frame(height: 220)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                    HStack {
                        Text(name)
                            .font(.headlineSmall)
                            .foregroundColor(LipslayPalette.ink)
                        Spacer()
                        Text("AED \(Money.format(resolvedPrice))")
                            .font(.titleLarge)
                            .foregroundColor(LipslayPalette.coral)
                    }

                    HStack(spacing: 14) {
                        Label(selectedOption?.durationMinutes.map { "\($0) min" } ?? duration, systemImage: "clock.fill")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.mute)
                        Label("Doorstep Home Service", systemImage: "house.fill")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.emerald)
                        Label("Hygiene Certified", systemImage: "checkmark.shield.fill")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.navBlue)
                    }

                    // LOCK-153: 24-Shade Nail Polish Swatch Picker or Spa Duration Options
                    if !availableOptions.isEmpty {
                        let isSwatch = availableOptions.contains(where: { $0.hexColor != nil })
                        VStack(alignment: .leading, spacing: 10) {
                            Text(isSwatch ? "Select Nail Polish Shade (24 Luxury Shades)" : "Choose Session Duration")
                                .font(.titleMedium)
                                .foregroundColor(LipslayPalette.ink)

                            if isSwatch {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 8)], spacing: 10) {
                                    ForEach(availableOptions) { opt in
                                        let active = (selectedOption?.id ?? availableOptions.first?.id) == opt.id
                                        let swatch = opt.hexColor.flatMap { BookingWizardView.colorFromHexString($0) } ?? LipslayPalette.coral
                                        Button {
                                            selectedOption = opt
                                        } label: {
                                            VStack(spacing: 5) {
                                                Circle()
                                                    .fill(swatch)
                                                    .frame(width: 34, height: 34)
                                                    .overlay(
                                                        Circle().stroke(active ? LipslayPalette.coral : LipslayPalette.border, lineWidth: active ? 2.5 : 1)
                                                    )
                                                Text(opt.label)
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundColor(LipslayPalette.ink)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.center)
                                            }
                                            .padding(6)
                                            .frame(maxWidth: .infinity)
                                            .background(active ? LipslayPalette.coral.opacity(0.1) : LipslayPalette.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            } else {
                                HStack(spacing: 8) {
                                    ForEach(availableOptions) { opt in
                                        let active = (selectedOption?.id ?? availableOptions.first?.id) == opt.id
                                        Button {
                                            selectedOption = opt
                                        } label: {
                                            Text(opt.label)
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(active ? .white : LipslayPalette.ink)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 9)
                                                .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    if !desc.isEmpty {
                        Text("About this service")
                            .font(.titleMedium)
                            .foregroundColor(LipslayPalette.ink)
                        Text(desc)
                            .font(.bodyMedium)
                            .foregroundColor(LipslayPalette.body)
                    }

                    LipslayPrimaryButton(title: "Add & Proceed to Booking", icon: "calendar.badge.plus") {
                        draft.add(service: service, option: selectedOption ?? availableOptions.first)
                        onBookNow()
                    }
                    .padding(.top, 12)
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Service Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                if selectedOption == nil {
                    selectedOption = availableOptions.first
                }
            }
        }
    }
}
