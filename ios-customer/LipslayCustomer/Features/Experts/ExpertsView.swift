import SwiftUI

/// Experts directory (`ExpertsScreen.kt` parity + `LOCK-148`):
///  - UAE 7 Emirates filter pills + true `"All UAE"` multi-emirate search
///  - Server-side `/beauty/{city}` query parameters (`q`, `category`, `online`, `min_rating`)
///  - Normalized curly apostrophes (`Men’s` == `Men's`)
///  - Seamless shortcuts to `Discover` (`HomeView`), `Services` (`ServicesView`), and `Partner Join` (`ExpertJoinView`)
struct ExpertsView: View {
    var embeddedInNavigationStack: Bool = false

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var draft = BookingDraftStore.shared
    @ObservedObject private var geo = GeoCityStore.shared

    @State private var experts: [LipslayJSON] = []
    @State private var search = ""
    @State private var selectedCategorySlug = ""
    @State private var selectedForGender = ""
    @State private var selectedCity = SessionStore.shared.selectedCity
    @State private var isLoading = false
    @State private var error: String?
    @State private var showMapMode = false
    @State private var quickFilter = "Relevance"
    @State private var showBookingWizard = false
    @State private var deepLinkedExpert: LipslayJSON?
    @State private var navigateToDeepLinkExpert = false

    private let quickFilters = ["Relevance", "Available Now", "Top Rated 4.5+", "Home Service"]
    private let api = AppEnvironment.shared.api

    var body: some View {
        if embeddedInNavigationStack {
            expertsMainContent
        } else {
            NavigationStack {
                expertsMainContent
                    .navigationBarHidden(true)
            }
        }
    }

    private var expertsMainContent: some View {
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(spacing: 14) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Verified Experts")
                                    .font(.headlineLarge)
                                    .foregroundColor(LipslayPalette.ink)
                                Text("\(cityDisplayName(selectedCity)) Experts")
                                    .font(.bodySmall)
                                    .foregroundColor(LipslayPalette.mute)
                            }
                            Spacer()
                            HStack(spacing: 4) {
                                Button {
                                    showMapMode = false
                                } label: {
                                    Image(systemName: "list.bullet")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(!showMapMode ? .white : LipslayPalette.ink)
                                        .frame(width: 34, height: 32)
                                        .background(!showMapMode ? LipslayPalette.coral : Color.clear)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    showMapMode = true
                                } label: {
                                    Image(systemName: "map.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(showMapMode ? .white : LipslayPalette.ink)
                                        .frame(width: 34, height: 32)
                                        .background(showMapMode ? LipslayPalette.coral : Color.clear)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(3)
                            .background(LipslayPalette.surface2)
                            .clipShape(Capsule())

                            if !embeddedInNavigationStack {
                                Button {
                                    dismiss()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(LipslayPalette.ink)
                                        .frame(width: 34, height: 34)
                                        .background(LipslayPalette.surface2)
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Close")
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 8)

                        // Seamless Discover, Services Catalog & Partner Join Ribbon
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                NavigationLink {
                                    HomeView(isPushed: true)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 11, weight: .bold))
                                        Text("Discover Hub")
                                            .font(.caption.weight(.bold))
                                    }
                                    .foregroundColor(LipslayPalette.coral)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(LipslayPalette.surface2)
                                    .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                NavigationLink {
                                    ServicesView(isPushed: true)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "square.grid.2x2.fill")
                                            .font(.system(size: 11, weight: .bold))
                                        Text("Services Menu")
                                            .font(.caption.weight(.bold))
                                    }
                                    .foregroundColor(LipslayPalette.navBlue)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(LipslayPalette.surface2)
                                    .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                NavigationLink {
                                    CustomerAgenciesDirectoryView()
                                } label: {
                                    HStack(spacing: 5) {
                                        Text("🏢 Verified Salons & Agencies")
                                            .font(.caption.weight(.bold))
                                    }
                                    .foregroundColor(LipslayPalette.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(LipslayPalette.surface2)
                                    .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                NavigationLink {
                                    ExpertJoinView()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "person.badge.plus")
                                            .font(.system(size: 11, weight: .bold))
                                        Text("Join as Partner")
                                            .font(.caption.weight(.bold))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(LipslayGradients.coralCta)
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 20)
                        }

                        // Search bar with server-side submit
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundColor(LipslayPalette.mute)
                            TextField("Search specialist, men's massage, salon, nails…", text: $search)
                                .textFieldStyle(.plain)
                                .submitLabel(.search)
                                .onSubmit {
                                    Task { await load() }
                                }
                            if !search.isEmpty {
                                Button {
                                    search = ""
                                    Task { await load() }
                                } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundColor(LipslayPalette.subtle)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(LipslayPalette.surface2)
                        .clipShape(Capsule())
                        .padding(.horizontal, 20)

                        // Dynamic Geo Cities / Emirates Filter Pills
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(geo.pickerCitiesWithAll) { city in
                                    let active = selectedCity == city.slug
                                    Button {
                                        selectedCity = city.slug
                                        session.selectedCity = city.slug
                                        Task { await load() }
                                    } label: {
                                        Text(city.name)
                                            .font(.labelLarge)
                                            .foregroundColor(active ? .white : LipslayPalette.ink)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 20)
                        }

                        // Quick Filter Chips
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickFilters, id: \.self) { f in
                                    let active = quickFilter == f
                                    Button {
                                        quickFilter = f
                                        Task { await load() }
                                    } label: {
                                        Text(f)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(active ? .white : LipslayPalette.ink)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                if !selectedCategorySlug.isEmpty {
                                    Button {
                                        selectedCategorySlug = ""
                                        Task { await load() }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text("Category: \(selectedCategorySlug)")
                                            Image(systemName: "xmark.circle.fill")
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(LipslayPalette.navBlue)
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 20)
                        }

                        if showMapMode && !filteredExperts.isEmpty {
                            ExpertsMapPanelView(experts: filteredExperts, citySlug: selectedCity)
                                .padding(.horizontal, 20)
                        }

                        if isLoading && experts.isEmpty {
                            ProgressView().padding(.top, 40)
                        } else if filteredExperts.isEmpty {
                            LipslayEmptyState(icon: "person.2", title: "No experts found", subtitle: error)
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(Array(filteredExperts.enumerated()), id: \.offset) { _, e in
                                    NavigationLink {
                                        ExpertProfileView(expertSummary: e)
                                    } label: {
                                        ExpertCard(item: e)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    }
                    .padding(.bottom, draft.totalCount > 0 ? 96 : 20)
                }
                .scrollDismissesKeyboard(.interactively)

                if draft.totalCount > 0 {
                    BookingFloatingCartBar {
                        showBookingWizard = true
                    }
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .refreshable { await load() }
            .sheet(isPresented: $showBookingWizard) {
                BookingWizardView()
            }
            .navigationDestination(isPresented: $navigateToDeepLinkExpert) {
                if let exp = deepLinkedExpert {
                    ExpertProfileView(expertSummary: exp)
                }
            }
            .onReceive(DeepLinks.experts.$tick) { _ in
                if let link = DeepLinks.experts.consume() {
                    applyDeepLink(link)
                }
            }
            .onAppear {
                if selectedCity != session.selectedCity && !session.selectedCity.isEmpty {
                    selectedCity = session.selectedCity
                }
                if let link = DeepLinks.experts.consume() {
                    applyDeepLink(link)
                }
            }
            .task {
                await geo.loadIfNeeded()
                await load()
            }
    }

    private func applyDeepLink(_ link: ExpertsDeepLink) {
        search = link.query
        selectedCategorySlug = link.categorySlug
        selectedForGender = link.forGender
        if link.expertId > 0 {
            deepLinkedExpert = LipslayJSON(["id": link.expertId, "user_id": link.expertId])
            navigateToDeepLinkExpert = true
        }
        Task { await load() }
    }

    /// LOCK-148: Normalize apostrophes (`'`, `’`, `` ` ``) and men's/women's tokens.
    private func normalizeSearchText(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "&", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }

    private var filteredExperts: [LipslayJSON] {
        var base = experts
        if quickFilter == "Available Now" {
            let onlineOnly = base.filter { $0.bool("is_online", default: false) }
            if !onlineOnly.isEmpty { base = onlineOnly }
        } else if quickFilter == "Top Rated 4.5+" {
            base = base.filter { $0.double("rating", default: $0.double("average_rating", default: 4.9)) >= 4.5 }
        } else if quickFilter == "Home Service" {
            base = base.filter { $0.bool("home_service", default: $0.bool("is_home_service", default: true)) }
        }
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }
        let qNorm = normalizeSearchText(trimmed)
        let tokens = qNorm.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        return base.filter { e in
            let rawName = e.string("name").isEmpty ? e.string("title") : e.string("name")
            let rawSub = "\(e.string("role")) \(e.string("title")) \(e.string("sub_title")) \(e.string("subtitle")) \(e.string("designation")) \(e.string("bio")) \(e.string("categories")) \(e.string("location"))"
            let isMale = rawName.lowercased().hasPrefix("mr.") || rawName.lowercased().hasPrefix("mr ") || rawSub.lowercased().contains("men") || rawSub.lowercased().contains("gents") || rawSub.lowercased().contains("male")
            let genderTags = isMale
                ? "mens massage mens grooming male massage gents salon spa therapist"
                : "womens salon womens spa ladies salon bridal facial makeup nails lashes massage spa waxing combo 5 in 1 combos beauty"
            let haystack = normalizeSearchText("\(rawName) \(rawSub) \(genderTags)")
            if haystack.contains(qNorm) { return true }
            return tokens.allSatisfy { tok in haystack.contains(tok) }
        }
    }

    private func cityDisplayName(_ slug: String) -> String {
        GeoCityStore.displayName(for: slug)
    }

    private func extractExperts(from obj: LipslayJSON) -> [LipslayJSON] {
        var list = obj.jsonArray("experts")
        if list.isEmpty { list = obj.json("listing").jsonArray("experts") }
        if list.isEmpty { list = obj.jsonArray("people") }
        if list.isEmpty { list = obj.jsonArray("staff") }
        if list.isEmpty { list = obj.jsonArray("providers") }
        if list.isEmpty { list = obj.jsonArray("data") }
        return list
    }

    private func buildQuerySuffix(citySlug: String) -> String {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "city_slug", value: citySlug),
            URLQueryItem(name: "per_page", value: "80")
        ]
        let trimmedQ = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQ.isEmpty {
            items.append(URLQueryItem(name: "q", value: trimmedQ))
        }
        if !selectedCategorySlug.isEmpty {
            items.append(URLQueryItem(name: "category", value: selectedCategorySlug))
        }
        if !selectedForGender.isEmpty {
            items.append(URLQueryItem(name: "for", value: selectedForGender))
        }
        if quickFilter == "Available Now" {
            items.append(URLQueryItem(name: "online", value: "1"))
        } else if quickFilter == "Top Rated 4.5+" {
            items.append(URLQueryItem(name: "min_rating", value: "4.5"))
        } else if quickFilter == "Home Service" {
            items.append(URLQueryItem(name: "home_service", value: "1"))
        }
        var comps = URLComponents()
        comps.queryItems = items
        return comps.percentEncodedQuery.map { "?\($0)" } ?? ""
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }

        let isAllUAE = selectedCity.isEmpty || selectedCity.lowercased() == "all"
        let querySuffix = buildQuerySuffix(citySlug: isAllUAE ? "all" : selectedCity)

        if isAllUAE {
            // Query server-wide `all` first; if backend requires per-emirate path, merge top UAE emirates deduplicated by specialist ID!
            if let allObj = try? await api.get("/beauty/all\(querySuffix)", ttlSeconds: 30) {
                let list = extractExperts(from: allObj)
                if !list.isEmpty {
                    experts = deduplicateExperts(list)
                    error = nil
                    return
                }
            }
            if let expAll = try? await api.get("/experts\(querySuffix)", ttlSeconds: 30) {
                let list = extractExperts(from: expAll)
                if !list.isEmpty {
                    experts = deduplicateExperts(list)
                    error = nil
                    return
                }
            }
            var combined: [LipslayJSON] = []
            for slug in ["dubai", "abu-dhabi", "sharjah", "ajman"] {
                if let obj = try? await api.get("/beauty/\(slug)\(buildQuerySuffix(citySlug: slug))", ttlSeconds: 30) {
                    combined.append(contentsOf: extractExperts(from: obj))
                }
            }
            experts = deduplicateExperts(combined)
            error = nil
            return
        }

        let candidates = [
            "/beauty/\(selectedCity)\(querySuffix)",
            "/experts?city=\(selectedCity)&per_page=80"
        ]
        var lastError: Error?
        for path in candidates {
            do {
                let obj = try await api.get(path, ttlSeconds: 30)
                let list = extractExperts(from: obj)
                if !list.isEmpty {
                    experts = deduplicateExperts(list)
                    error = nil
                    return
                }
                if path == candidates.first {
                    experts = []
                    error = nil
                }
            } catch {
                lastError = error
            }
        }
        if experts.isEmpty, let lastError {
            self.error = (lastError as? ApiError)?.message ?? lastError.localizedDescription
        }
    }

    private func deduplicateExperts(_ items: [LipslayJSON]) -> [LipslayJSON] {
        var seen = Set<String>()
        var out: [LipslayJSON] = []
        for item in items {
            let key = !item.string("id").isEmpty
                ? "id_\(item.string("id"))"
                : (!item.string("user_id").isEmpty ? "u_\(item.string("user_id"))" : item.string("name"))
            guard !key.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            out.append(item)
        }
        return out
    }
}

struct ExpertCard: View {
    let item: LipslayJSON

    var body: some View {
        let name = item.string("name").isEmpty ? item.string("title") : item.string("name")
        let subtitle = !item.string("role").isEmpty
            ? item.string("role")
            : (!item.string("sub_title").isEmpty ? item.string("sub_title") : item.string("subtitle", default: "Beauty & Spa Specialist"))
        let image = !item.string("image").isEmpty
            ? item.string("image")
            : (!item.string("photo").isEmpty ? item.string("photo") : item.string("avatar"))
        let rating = item.string("rating").isEmpty ? item.string("average_rating", default: "4.9") : item.string("rating")
        let jobs = item.int("completed_orders", default: item.int("jobs_count"))
        // LOCK-147 Pillar 2: Strict foreground-only online indicator (never default offline users to true)
        let expertUserId = item.int("user_id", default: item.int("id"))
        let isOnline = item.bool("is_online", default: false) || RealtimeChatClient.shared.isUserOnline(expertUserId)
        let isMaleExpert = name.lowercased().hasPrefix("mr.") || name.lowercased().hasPrefix("mr ") || subtitle.lowercased().contains("gents") || subtitle.lowercased().contains("men")

        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                LipslayAsyncImage(path: image)
                    .frame(width: 68, height: 68)
                    .clipShape(Circle())
                Circle()
                    .fill(isOnline ? LipslayPalette.onlineGreen : LipslayPalette.subtle)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(LipslayPalette.surface2, lineWidth: 2))
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(name).font(.titleMedium).foregroundColor(LipslayPalette.ink).lineLimit(1)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundColor(LipslayPalette.navBlue)
                }
                Text(subtitle)
                    .font(.bodySmall)
                    .foregroundColor(LipslayPalette.mute)
                    .lineLimit(1)

                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        Image(systemName: "star.fill").font(.caption2).foregroundColor(LipslayPalette.starGold)
                        Text(rating).font(.labelMedium).foregroundColor(LipslayPalette.ink)
                    }
                    if jobs > 0 {
                        Text("• \(jobs)+ bookings")
                            .font(.labelSmall)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    Text(isMaleExpert ? "• Male Grooming & Spa" : "• Female Sanctuary")
                        .font(.labelSmall)
                        .foregroundColor(isMaleExpert ? LipslayPalette.navBlue : LipslayPalette.coral)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundColor(LipslayPalette.subtle)
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}
