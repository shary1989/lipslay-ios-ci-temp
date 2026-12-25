import SwiftUI
import CoreLocation
import UIKit

/// Discover & Home Hub (`HomeScreen.kt` parity + `LOCK-145` / `LOCK-153` / `LOCK-148`):
///  - Luxury header with 7 UAE Emirates switcher, `⚡ Quick Login` (for guests), Notifications & Theme toggle
///  - Server-driven `CustomerSduiHomeHeaderView` (`/v1/sdui/home`)
///  - Geo-fenced scopes (`beauty` across all 7 UAE Emirates; `cleaning` strictly in `abu-dhabi`; Maintenance/Healthcare purged)
///  - Supply-driven Promo Code 1-Tap Copy Strip (only rendered when returned by API)
///  - Consolidated `Lipslay Official Agency ✔️` card (`AED 99 Massage`, `AED 139 Salon Combo`, `All 7 UAE Emirates`)
///  - Supply-driven Official Platform Sponsors (`sponsors` from API; zero hardcoded fallback)
///  - `CustomerLadiesTvRailsSection` (`/v1/ladies-tv` editorial rails)
///  - `/zones` (1,623 UAE areas) + GPS `"Near me"` + Haversine `5 / 15 / 25 / 65 km` radius filter modal
struct HomeView: View {
    var isPushed: Bool = false

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var vm = AppEnvironment.shared.home
    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var draft = BookingDraftStore.shared
    @ObservedObject private var theme = ThemeManager.shared

    private enum ActiveHomeSheet: Identifiable {
        case bookingWizard
        case powerPass
        case shop
        case reels
        case postTask
        case allZones
        case hamsafar
        case notifications
        case login
        case sponsor(BentoSponsorShowcaseItem)

        var id: String {
            switch self {
            case .bookingWizard: return "bookingWizard"
            case .powerPass: return "powerPass"
            case .shop: return "shop"
            case .reels: return "reels"
            case .postTask: return "postTask"
            case .allZones: return "allZones"
            case .hamsafar: return "hamsafar"
            case .notifications: return "notifications"
            case .login: return "login"
            case .sponsor(let item): return "sponsor_\(item.id)"
            }
        }
    }

    @State private var search = ""
    @State private var selectedScope = "beauty"
    @State private var selectedZoneLabel: String = ""
    @State private var activeHomeSheet: ActiveHomeSheet?
    @State private var copiedPromoCode: String?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        if isPushed {
            mainContent
        } else {
            NavigationStack {
                mainContent
            }
        }
    }

    private var mainContent: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(spacing: 18) {
                    header
                    CustomerSduiHomeHeaderView()
                    hero
                    promoCopyStrip
                    masterScopesRibbon
                    quickFeaturePills
                    quickBooking
                    officialAgencyCard
                    sponsorShowcaseSection
                    powerPassBanner
                    CustomerLadiesTvRailsSection(apiPayload: vm.data?.raw)
                    sections
                }
                .padding(.bottom, draft.totalCount > 0 ? 96 : 24)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .refreshable { await vm.load(refresh: true) }
            .task { await vm.load() }
            .onChange(of: session.selectedCity) { _, newCity in
                if newCity.lowercased() != "abu-dhabi" && selectedScope == "cleaning" {
                    selectedScope = "beauty"
                }
                Task { await vm.load(refresh: true) }
            }

            if draft.totalCount > 0 {
                BookingFloatingCartBar {
                    activeHomeSheet = .bookingWizard
                }
            }
        }
        .navigationBarHidden(true)
        .sheet(item: $activeHomeSheet) { sheet in
            switch sheet {
            case .bookingWizard:
                BookingWizardView()
            case .powerPass:
                RewardsHubView()
            case .shop:
                ShopView()
            case .reels:
                ReelsView()
            case .postTask:
                PostTaskView()
            case .allZones:
                HomeAllZonesModalView(selectedZoneLabel: $selectedZoneLabel)
            case .hamsafar:
                HamsafarView()
            case .notifications:
                CustomerNotificationsSheet()
            case .login:
                LoginView(vm: AppEnvironment.shared.auth) {
                    activeHomeSheet = nil
                }
            case .sponsor(let sponsor):
                BentoSponsorDetailSheet(sponsor: sponsor)
            }
        }
    }

    // MARK: - Header with 7 UAE Emirates Switcher, Quick Login, Notifications & Theme Toggle

    private var header: some View {
        HStack(spacing: 5) {
            if isPushed {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(LipslayPalette.ink)
                        .frame(width: 32, height: 32)
                        .background(LipslayPalette.surface2)
                        .clipShape(Circle())
                }
                .accessibilityLabel("Back")
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(LipslayGradients.coralCta)
                    .frame(width: 32, height: 32)
                    .overlay(Text("L").font(.system(size: 15, weight: .bold)).foregroundColor(.white))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lipslay")
                        .font(.system(size: isPushed ? 17 : 20, weight: .heavy))
                        .foregroundColor(LipslayPalette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Button {
                        activeHomeSheet = .allZones
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(LipslayPalette.coral)
                            Text(selectedZoneLabel.isEmpty ? session.selectedCityDisplayName : selectedZoneLabel)
                                .font(.labelMedium)
                                .foregroundColor(LipslayPalette.mute)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(LipslayPalette.mute)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .layoutPriority(1)
            }

            Spacer(minLength: 4)

            if !session.isLoggedIn {
                Button {
                    activeHomeSheet = .login
                } label: {
                    Text("⚡ Quick Login")
                        .font(.system(size: 10.5, weight: .bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(LipslayPalette.coral)
                        .clipShape(Capsule())
                }
            }

            Button(action: { activeHomeSheet = .shop }) {
                Image(systemName: "bag.fill")
                    .font(.system(size: 14))
                    .foregroundColor(LipslayPalette.navBlue)
                    .frame(width: 32, height: 32)
                    .background(LipslayPalette.surface2)
                    .clipShape(Circle())
            }
            .accessibilityLabel("Beauty Shop")

            Button(action: { activeHomeSheet = .notifications }) {
                Image(systemName: "bell.fill")
                    .font(.system(size: 14))
                    .foregroundColor(LipslayPalette.coral)
                    .frame(width: 32, height: 32)
                    .background(LipslayPalette.surface2)
                    .clipShape(Circle())
            }
            .accessibilityLabel("Notifications")

            Button(action: { theme.toggle() }) {
                Image(systemName: theme.isDark ? "sun.max.fill" : "moon.fill")
                    .font(.system(size: 14))
                    .foregroundColor(LipslayPalette.ink)
                    .frame(width: 32, height: 32)
                    .background(LipslayPalette.surface2)
                    .clipShape(Circle())
            }
            .accessibilityLabel("Toggle Theme")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: - Hero Banner

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("UAE #1 HOME SALON & SUPER-APP • ALL 7 UAE EMIRATES")
                    .font(.system(size: 9.5, weight: .heavy))
                    .foregroundColor(LipslayPalette.luxeGoldChampagne)
                    .kerning(0.7)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Capsule())
                Spacer()
            }

            Text("Book trusted home salon,\nspa & wellness in \(session.selectedCityDisplayName)")
                .font(.headlineSmall)
                .foregroundColor(.white)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.85))
                TextField(
                    "",
                    text: $search,
                    prompt: Text("Search salon, spa, nails, experts…").foregroundColor(.white.opacity(0.72))
                )
                .foregroundColor(.white)
                .tint(.white)
                if !search.isEmpty {
                    Button(action: { search = "" }) {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.75))
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Color.white.opacity(0.16))
            .clipShape(Capsule())
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LipslayGradients.heroNavy)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .padding(.horizontal, 20)
    }

    // MARK: - Promo Code 1-Tap Copy Strip (LOCK-19: Supply-Driven, Zero Hardcoded Fallbacks)

    private var apiPromoCodes: [(code: String, subtitle: String)] {
        guard let raw = vm.data?.raw else { return [] }
        let sources = [raw, raw.json("data")]
        let candidateKeys = ["promo_codes", "promos", "coupons", "vanity_promo_codes", "offers"]
        var items: [LipslayJSON] = []
        for src in sources {
            for key in candidateKeys {
                let arr = src.jsonArray(key)
                if !arr.isEmpty {
                    items = arr
                    break
                }
            }
            if !items.isEmpty { break }
        }
        return items.compactMap { item in
            let code = (item.string("code").isEmpty ? item.string("promo_code") : item.string("code"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else { return nil }
            let sub = [
                item.string("subtitle"),
                item.string("title"),
                item.string("description"),
                item.string("label")
            ]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Limited Time Promo"
            return (code: code, subtitle: sub)
        }
    }

    @ViewBuilder
    private var promoCopyStrip: some View {
        let promos = apiPromoCodes
        if !promos.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(promos, id: \.code) { p in
                        let isCopied = copiedPromoCode == p.code
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            UIPasteboard.general.string = p.code
                            withAnimation(.easeInOut(duration: 0.2)) {
                                copiedPromoCode = p.code
                            }
                            Task {
                                try? await Task.sleep(nanoseconds: 2_000_000_000)
                                await MainActor.run {
                                    if copiedPromoCode == p.code { copiedPromoCode = nil }
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: isCopied ? "checkmark.circle.fill" : "ticket.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(isCopied ? LipslayPalette.emerald : LipslayPalette.coral)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(isCopied ? "COPIED: \(p.code)" : p.code)
                                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                        .foregroundColor(LipslayPalette.ink)
                                    Text(p.subtitle)
                                        .font(.system(size: 10))
                                        .foregroundColor(LipslayPalette.mute)
                                }
                                Text(isCopied ? "Saved" : "Copy")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(isCopied ? LipslayPalette.emerald : LipslayPalette.coral)
                                    .clipShape(Capsule())
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(LipslayPalette.surface2)
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .stroke(LipslayPalette.border, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Master Scopes Ribbon (`LOCK-145` + `LOCK-153` Abu Dhabi Geo-Fence)

    private var visibleScopes: [(slug: String, title: String, subtitle: String)] {
        AppConfig.masterScopes.filter { scope in
            if scope.slug == "cleaning" {
                return session.selectedCity.lowercased() == "abu-dhabi"
            }
            return scope.slug != "maintenance" && scope.slug != "healthcare"
        }
    }

    private var masterScopesRibbon: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(visibleScopes, id: \.slug) { scope in
                    let isSelected = selectedScope == scope.slug
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedScope = scope.slug
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(scope.title)
                                .font(.labelLarge)
                                .foregroundColor(isSelected ? .white : LipslayPalette.ink)
                            Text(scope.subtitle)
                                .font(.system(size: 9))
                                .foregroundColor(isSelected ? .white.opacity(0.85) : LipslayPalette.mute)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(isSelected ? AnyShapeStyle(LipslayGradients.coralCta) : AnyShapeStyle(LipslayPalette.surface2))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .stroke(isSelected ? LipslayPalette.rose.opacity(0.45) : LipslayPalette.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Quick Super-App Feature Ribbon (includes Full Services Catalog)

    private var quickFeaturePills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                NavigationLink {
                    ServicesView(isPushed: true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(LipslayPalette.coral)
                        Text("All Services")
                            .font(.labelLarge)
                            .foregroundColor(LipslayPalette.ink)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(LipslayPalette.surface2)
                    .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                quickPill(icon: "heart.circle.fill", title: "💍 Hamsafar Matrimony", color: Color(hex: 0xBE123C)) {
                    activeHomeSheet = .hamsafar
                }
                quickPill(icon: "bolt.shield.fill", title: "Power Pass 2x", color: LipslayPalette.luxeGold) {
                    activeHomeSheet = .powerPass
                }
                quickPill(icon: "bag.fill", title: "Beauty Shop Mall", color: LipslayPalette.coral) {
                    activeHomeSheet = .shop
                }
                quickPill(icon: "play.tv.fill", title: "Beauty Reels", color: LipslayPalette.rose) {
                    activeHomeSheet = .reels
                }
                quickPill(icon: "doc.text.magnifyingglass", title: "Post Custom Task", color: LipslayPalette.navBlue) {
                    activeHomeSheet = .postTask
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func quickPill(icon: String, title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(color)
                Text(title)
                    .font(.labelLarge)
                    .foregroundColor(LipslayPalette.ink)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(LipslayPalette.surface2)
            .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Categories Grid (`LOCK-145` + `LOCK-153` + Hide 0-Staff Categories)

    private var quickBooking: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Explore Categories").font(.titleLarge).foregroundColor(LipslayPalette.ink)
                Spacer()
                NavigationLink {
                    ServicesView(isPushed: true)
                } label: {
                    Text("See All")
                        .font(.labelLarge)
                        .foregroundColor(LipslayPalette.coral)
                }
            }
            .padding(.horizontal, 20)

            let cats = filteredCategories
            if !cats.isEmpty {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(cats) { cat in
                        if cat.slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "hamsafar" {
                            Button {
                                activeHomeSheet = .hamsafar
                            } label: {
                                CategoryCard(category: cat)
                            }
                            .buttonStyle(.plain)
                        } else if isRetailShopCategory(cat) {
                            Button {
                                activeHomeSheet = .shop
                            } label: {
                                CategoryCard(category: cat)
                            }
                            .buttonStyle(.plain)
                        } else {
                            NavigationLink {
                                CategoryServicesView(category: cat)
                            } label: {
                                CategoryCard(category: cat)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 20)
            } else if vm.isLoading {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(0..<6, id: \.self) { _ in
                        LipslaySkeletonRect(cornerRadius: Radius.md)
                            .frame(maxWidth: .infinity)
                            .frame(height: 126)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func isRetailShopCategory(_ cat: HomeCategory) -> Bool {
        let k = cat.kind.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if ["shop", "market", "restaurant", "ecommerce"].contains(k) { return true }
        let s = "\(cat.name) \(cat.slug)".lowercased()
        let retailKeywords = [
            "drinks", "beverage", "grocery", "supermarket", "general-store",
            "gift-shop", "odd-shop", "food-dining", "restaurant",
            "baby", "diaper", "wipes", "pharmacy", "electronics", "toy", "pet", "apparel"
        ]
        return retailKeywords.contains { s.contains($0) }
    }

    private func normalizeSearch(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "`", with: "")
    }

    private var filteredCategories: [HomeCategory] {
        let isAbuDhabi = session.selectedCity.lowercased() == "abu-dhabi"
        let rawAll = (vm.data?.categories ?? []).filter { !$0.name.isEmpty }
        let hasAnyStaffMetric = rawAll.contains(where: { $0.staffCount > 0 })

        let sanitized = rawAll.filter { cat in
            let text = "\(cat.name) \(cat.slug)".lowercased()
            // LOCK-145: Purge deprecated Maintenance & Healthcare categories
            if text.contains("maintenance") || text.contains("handyman") || text.contains("plumb")
                || text.contains("electric") || text.contains("healthcare") || text.contains("nurse")
                || text.contains("physio") || text.contains("iv drip") {
                return false
            }
            // LOCK-153: Geo-fence Cleaning strictly to Abu Dhabi
            let isCleaning = text.contains("clean") || text.contains("maid")
            if isCleaning && !isAbuDhabi {
                return false
            }
            // Hide 0-staff categories when staff counts are provided
            if hasAnyStaffMetric && cat.staffCount <= 0 {
                return false
            }
            // Never leak retail Mall categories into Home Salon doorstep grid
            if isRetailShopCategory(cat) {
                return false
            }
            return !cat.comingSoon
        }

        let scopeFiltered: [HomeCategory] = {
            if selectedScope == "cleaning" && isAbuDhabi {
                return sanitized.filter {
                    let s = "\($0.name) \($0.slug)".lowercased()
                    return s.contains("clean") || s.contains("maid")
                }
            }
            if selectedScope == "beauty" {
                return sanitized.filter { !isRetailShopCategory($0) }
            }
            return sanitized
        }()

        guard !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return scopeFiltered
        }
        let q = normalizeSearch(search)
        return scopeFiltered.filter {
            normalizeSearch($0.name).contains(q) || normalizeSearch($0.slug).contains(q)
        }
    }

    // MARK: - Consolidated `Lipslay Official Agency ✔️` Card (`AED 99 Massage` + `AED 139 Salon Combo` + `All 7 UAE Emirates`)

    private var officialAgencyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Official Flagship Agency")
                    .font(.titleLarge)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                Button {
                    activeHomeSheet = .allZones
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "map.fill")
                        Text("1,623 UAE Zones")
                    }
                    .font(.labelSmall)
                    .foregroundColor(LipslayPalette.coral)
                }
            }
            .padding(.horizontal, 20)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("OFFICIAL FLAGSHIP DISPATCH")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundColor(.black)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(LipslayPalette.luxeGoldChampagne)
                        .clipShape(Capsule())
                    Spacer()
                    Text("All 7 UAE Emirates")
                        .font(.labelSmall)
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                }

                HStack(spacing: 6) {
                    Text("Lipslay Official Agency")
                        .font(.headlineSmall)
                        .foregroundColor(.white)
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                }

                Text("Verified Female Specialists & Male Spa Therapists • 45-Minute Doorstep Arrival across Dubai, Abu Dhabi, Sharjah, Ajman, RAK, Fujairah & UAQ.")
                    .font(.bodySmall)
                    .foregroundColor(.white.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    NavigationLink {
                        ServicesView(isPushed: true)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11, weight: .bold))
                            Text("AED 99 Massage")
                                .font(.system(size: 11.5, weight: .heavy))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(LipslayGradients.coralCta)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        ServicesView(isPushed: true)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text("AED 139 Salon Combo")
                                .font(.system(size: 11.5, weight: .heavy))
                        }
                        .foregroundColor(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LipslayGradients.luxeDarkBackdrop)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Official Platform Sponsors (LOCK-19: Supply-Driven from API, Zero Hardcoded Fallbacks)

    private var apiSponsors: [BentoSponsorShowcaseItem] {
        guard let raw = vm.data?.raw else { return [] }
        let sources = [raw, raw.json("data")]
        var rawList: [LipslayJSON] = []
        for src in sources {
            for key in ["sponsors", "official_sponsors"] {
                let arr = src.jsonArray(key)
                if !arr.isEmpty {
                    rawList = arr
                    break
                }
            }
            if !rawList.isEmpty { break }
        }
        return rawList.enumerated().compactMap { idx, item in
            let name = item.string("name").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let idVal = item.string("id").isEmpty ? (item.string("slug").isEmpty ? "sponsor_\(idx)" : item.string("slug")) : item.string("id")
            let rawInitials = item.string("initials").trimmingCharacters(in: .whitespacesAndNewlines)
            let derivedInitials: String = {
                if !rawInitials.isEmpty { return rawInitials }
                let letters = name.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined()
                return letters.isEmpty ? "LS" : letters.uppercased()
            }()
            let roleBadge = [
                item.string("badge"),
                item.string("title"),
                item.string("category")
            ]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Official Sponsor"
            let tagline = [
                item.string("subtitle"),
                item.string("tagline"),
                item.string("title")
            ]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? roleBadge
            let fullBio = [
                item.string("about"),
                item.string("bio"),
                item.string("full_bio"),
                tagline
            ]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? tagline
            return BentoSponsorShowcaseItem(
                id: idVal,
                name: name,
                initials: derivedInitials,
                roleBadge: roleBadge,
                tagline: tagline,
                fullBio: fullBio,
                highlights: item.stringArray("highlights")
            )
        }
    }

    @ViewBuilder
    private var sponsorShowcaseSection: some View {
        let sponsors = apiSponsors
        if !sponsors.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Official Platform Sponsors")
                        .font(.titleLarge)
                        .foregroundColor(LipslayPalette.ink)
                    Spacer()
                    Text("Tap for Bio")
                        .font(.labelSmall)
                        .foregroundColor(LipslayPalette.mute)
                }
                .padding(.horizontal, 20)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(sponsors) { sponsor in
                            Button {
                                activeHomeSheet = .sponsor(sponsor)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Circle()
                                            .fill(LipslayGradients.luxeGold)
                                            .frame(width: 34, height: 34)
                                            .overlay(
                                                Text(sponsor.initials)
                                                    .font(.system(size: 12, weight: .heavy))
                                                    .foregroundColor(.black)
                                            )
                                        Text(sponsor.roleBadge.uppercased())
                                            .font(.system(size: 8.5, weight: .heavy))
                                            .foregroundColor(.black)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.white)
                                            .clipShape(Capsule())
                                            .lineLimit(1)
                                        Spacer()
                                        Image(systemName: "checkmark.seal.fill")
                                            .foregroundColor(LipslayPalette.luxeGoldChampagne)
                                    }
                                    Text(sponsor.name)
                                        .font(.titleMedium)
                                        .foregroundColor(.white)
                                    Text(sponsor.tagline)
                                        .font(.bodySmall)
                                        .foregroundColor(.white.opacity(0.85))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    HStack(spacing: 4) {
                                        Text("View Official Profile")
                                        Image(systemName: "chevron.right")
                                    }
                                    .font(.labelSmall)
                                    .foregroundColor(LipslayPalette.luxeGoldChampagne)
                                }
                                .padding(16)
                                .frame(width: 278, alignment: .leading)
                                .background(LipslayGradients.luxeDarkBackdrop)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    // MARK: - Power Pass Promo Banner

    private var powerPassBanner: some View {
        Button {
            activeHomeSheet = .powerPass
        } label: {
            HStack(spacing: 14) {
                Circle()
                    .fill(LipslayPalette.luxeGold.opacity(0.2))
                    .frame(width: 48, height: 48)
                    .overlay(Image(systemName: "crown.fill").font(.title3).foregroundColor(LipslayPalette.luxeGoldChampagne))
                VStack(alignment: .leading, spacing: 3) {
                    Text("LIPSLAY POWER PASS & 10% UAE SALES POOL")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                    Text("Activate AED 100 → Unlock AED 200 Reward Capacity")
                        .font(.titleSmall)
                        .foregroundColor(.white)
                    Text("Plus Give AED 30, Get AED 30 & up to 25% Partner Royalties")
                        .font(.labelSmall)
                        .foregroundColor(.white.opacity(0.8))
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundColor(.white)
            }
            .padding(16)
            .background(LipslayGradients.luxeDarkBackdrop)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .padding(.horizontal, 20)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Dynamic Server Sections

    private var sections: some View {
        let cfg = vm.data?.config ?? AppConfigModel()
        let q = normalizeSearch(search.trimmingCharacters(in: .whitespacesAndNewlines))
        let rawSections = (vm.data?.sections ?? []).compactMap { section -> HomeSection? in
            let items: [LipslayJSON]
            if q.isEmpty {
                items = section.items
            } else {
                items = section.items.filter {
                    normalizeSearch($0.string("name")).contains(q)
                        || normalizeSearch($0.string("title")).contains(q)
                        || normalizeSearch($0.string("role")).contains(q)
                        || normalizeSearch($0.string("description")).contains(q)
                }
            }
            guard !items.isEmpty else { return nil }
            let key = section.key.lowercased()
            if key == "trust_bar" || key == "quality_badges" {
                return cfg.showHomeQualityBadges ? HomeSection(id: section.id, key: section.key, title: section.title, type: section.type, items: items) : nil
            }
            if key == "lipslay_promise" || key == "our_promise" {
                return cfg.showHomeOurPromise ? HomeSection(id: section.id, key: section.key, title: section.title, type: section.type, items: items) : nil
            }
            return HomeSection(id: section.id, key: section.key, title: section.title, type: section.type, items: items)
        }
        return VStack(spacing: 20) {
            ForEach(rawSections) { section in
                SectionRail(section: section)
            }
        }
    }
}

// MARK: - Category Card

struct CategoryCard: View {
    let category: HomeCategory

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topTrailing) {
                DownsampledThumbnailImage(
                    path: category.image,
                    targetWidth: 320,
                    targetHeight: 220,
                    contentMode: .fill
                )
                .frame(maxWidth: .infinity)
                .frame(height: 68)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                if category.comingSoon {
                    Text("Soon")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(LipslayPalette.amber)
                        .clipShape(Capsule())
                        .padding(4)
                }
            }
            Text(category.name)
                .font(.labelMedium.weight(.semibold))
                .foregroundColor(category.comingSoon ? LipslayPalette.subtle : LipslayPalette.ink)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 126, maxHeight: .infinity, alignment: .top)
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

// MARK: - Generic Section Rail

struct SectionRail: View {
    let section: HomeSection

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !section.title.isEmpty {
                Text(section.title)
                    .font(.titleLarge)
                    .foregroundColor(LipslayPalette.ink)
                    .padding(.horizontal, 20)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                        HomeItemCard(item: item)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }
}

struct HomeItemCard: View {
    let item: LipslayJSON
    @ObservedObject private var draft = BookingDraftStore.shared

    private var isExpertItem: Bool {
        !item.string("sub_title").isEmpty || !item.string("role").isEmpty || item.string("kind") == "pro" || item.bool("is_staff") || !item.string("staff_id").isEmpty
    }

    var body: some View {
        let name = item.string("name").isEmpty ? item.string("title") : item.string("name")
        let image = !item.string("image").isEmpty
            ? item.string("image")
            : (!item.string("photo").isEmpty
                ? item.string("photo")
                : (!item.string("logo_url").isEmpty ? item.string("logo_url") : item.string("icon")))
        let price = item.money("sale_price", "discount", "price", "charges", "from_price")

        if isExpertItem {
            NavigationLink {
                ExpertProfileView(expertSummary: item)
            } label: {
                cardContent(name: name, image: image, price: price, ctaLabel: "View Profile")
            }
            .buttonStyle(.plain)
        } else {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                draft.add(service: item)
            } label: {
                cardContent(name: name, image: image, price: price, ctaLabel: "+ Book")
            }
            .buttonStyle(.plain)
        }
    }

    private func cardContent(name: String, image: String, price: String, ctaLabel: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LipslayAsyncImage(path: image)
                .frame(width: 136, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            Text(name)
                .font(.labelLarge)
                .foregroundColor(LipslayPalette.ink)
                .lineLimit(1)
            if !price.isEmpty {
                Text(price.uppercased().contains("AED") ? price : "AED \(price)")
                    .font(.labelMedium)
                    .foregroundColor(LipslayPalette.coral)
            }
            Text(ctaLabel)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(LipslayGradients.coralCta)
                .clipShape(Capsule())
        }
        .padding(8)
        .frame(width: 152)
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

// MARK: - `/zones` (1,623 UAE Areas) + GPS `"Near me"` + Haversine `5 / 15 / 25 / 65 km` Radius Modal

struct UAEZoneEntry: Identifiable {
    let id: String
    let name: String
    let emirateSlug: String
    let emirateName: String
    let lat: Double?
    let lng: Double?
}

struct HomeAllZonesModalView: View {
    @Binding var selectedZoneLabel: String
    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var locationService = LocationService.shared
    @ObservedObject private var geo = GeoCityStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var zones: [UAEZoneEntry] = []
    @State private var searchQuery = ""
    @State private var nearMeActive = false
    @State private var selectedRadiusKm: Double = 25
    @State private var isLoading = false

    private let radiusOptions: [Double] = [5, 15, 25, 65]
    private let api = AppEnvironment.shared.api

    init(selectedZoneLabel: Binding<String> = .constant("")) {
        self._selectedZoneLabel = selectedZoneLabel
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                // Search + GPS Near Me Bar
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(LipslayPalette.mute)
                        TextField("Search 1,623 UAE areas (Marina, Reem, Majaz…)", text: $searchQuery)
                            .textFieldStyle(.plain)
                        if !searchQuery.isEmpty {
                            Button { searchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(LipslayPalette.subtle)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(LipslayPalette.surface2)
                    .clipShape(Capsule())

                    Button {
                        nearMeActive.toggle()
                        if nearMeActive {
                            locationService.request()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: nearMeActive ? "location.fill" : "location")
                            Text("Near me")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(nearMeActive ? .white : LipslayPalette.coral)
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(nearMeActive ? LipslayPalette.coral : LipslayPalette.surface2)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                // Haversine Radius Pills (5 / 15 / 25 / 65 km)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(radiusOptions, id: \.self) { km in
                            let active = nearMeActive && selectedRadiusKm == km
                            Button {
                                nearMeActive = true
                                selectedRadiusKm = km
                                locationService.request()
                            } label: {
                                Text("Within \(Int(km)) km")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(active ? .white : LipslayPalette.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        if nearMeActive {
                            Button {
                                nearMeActive = false
                            } label: {
                                Text("Reset GPS")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(LipslayPalette.danger)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }

                List {
                    if !geo.countries.isEmpty {
                        Section("Country") {
                            Menu {
                                Button("🌍 All Markets (Worldwide)") {
                                    Task { await geo.selectCountry(nil) }
                                }
                                ForEach(geo.countries) { country in
                                    Button("\(country.flag) \(country.name)") {
                                        Task { await geo.selectCountry(country) }
                                    }
                                }
                            } label: {
                                let activeCountry = geo.countries.first(where: { $0.id == geo.selectedCountryId })
                                HStack {
                                    Text(activeCountry.map { "\($0.flag) \($0.name)" } ?? "🌍 All Markets (Worldwide)")
                                        .foregroundColor(LipslayPalette.ink)
                                    Spacer()
                                    Image(systemName: "chevron.down")
                                        .font(.caption)
                                        .foregroundColor(LipslayPalette.mute)
                                }
                            }
                        }
                    }

                    Section {
                        ForEach(geo.pickerCitiesWithAll) { city in
                            Button {
                                session.selectedCity = city.slug
                                selectedZoneLabel = city.name
                                dismiss()
                            } label: {
                                HStack {
                                    Image(systemName: "mappin.circle.fill")
                                        .foregroundColor(LipslayPalette.coral)
                                    Text(city.name)
                                        .foregroundColor(LipslayPalette.ink)
                                    Spacer()
                                    if session.selectedCity == city.slug && selectedZoneLabel.isEmpty {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(LipslayPalette.emerald)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text(geo.isLoading ? "Loading Cities…" : (geo.selectedCountryIsUAE ? "UAE Emirates & Cities" : "Cities"))
                    } footer: {
                        if let err = geo.loadError, !err.isEmpty {
                            Text(geo.cities.isEmpty ? err : "Showing fallback UAE cities (\(err)).")
                        }
                    }

                    Section(
                        isLoading
                            ? "Loading UAE Service Areas…"
                            : "Neighborhoods & Districts (\(filteredZones.count))"
                    ) {
                        ForEach(filteredZones.prefix(250)) { zone in
                            Button {
                                if !zone.emirateSlug.isEmpty {
                                    session.selectedCity = zone.emirateSlug
                                }
                                selectedZoneLabel = zone.name
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(zone.name)
                                            .font(.bodyMedium)
                                            .foregroundColor(LipslayPalette.ink)
                                        HStack(spacing: 6) {
                                            Text(zone.emirateName)
                                                .font(.caption)
                                                .foregroundColor(LipslayPalette.mute)
                                            if let dist = distanceKm(for: zone) {
                                                Text(String(format: "• %.1f km away", dist))
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundColor(LipslayPalette.emerald)
                                            }
                                        }
                                    }
                                    Spacer()
                                    if selectedZoneLabel == zone.name {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(LipslayPalette.emerald)
                                    }
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("UAE Coverage & Zones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await geo.loadIfNeeded()
                await loadZones()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var filteredZones: [UAEZoneEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var result = zones.filter { z in
            guard !q.isEmpty else { return true }
            return z.name.lowercased().contains(q) || z.emirateName.lowercased().contains(q)
        }
        if nearMeActive, let coord = locationService.coordinate {
            result = result.filter { z in
                guard let lat = z.lat, let lng = z.lng else { return false }
                return Self.haversineKm(lat1: coord.lat, lon1: coord.lng, lat2: lat, lon2: lng) <= selectedRadiusKm
            }
            result.sort { a, b in
                let da = distanceKm(for: a) ?? 9999
                let db = distanceKm(for: b) ?? 9999
                return da < db
            }
        }
        return result
    }

    private func distanceKm(for zone: UAEZoneEntry) -> Double? {
        guard let coord = locationService.coordinate, let lat = zone.lat, let lng = zone.lng else { return nil }
        return Self.haversineKm(lat1: coord.lat, lon1: coord.lng, lat2: lat, lon2: lng)
    }

    static func haversineKm(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6371.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0) * sin(dLon / 2) * sin(dLon / 2)
        let c = 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
        return r * c
    }

    private func loadZones() async {
        isLoading = true
        defer { isLoading = false }
        var rawItems: [LipslayJSON] = []
        if let res = try? await api.get("/zones", ttlSeconds: 600) {
            rawItems = !res.jsonArray("zones").isEmpty ? res.jsonArray("zones") : res.jsonArray("data")
        }
        if rawItems.isEmpty, let res = try? await api.get("/v1/zones", ttlSeconds: 600) {
            rawItems = !res.jsonArray("zones").isEmpty ? res.jsonArray("zones") : res.jsonArray("data")
        }
        if !rawItems.isEmpty {
            zones = rawItems.enumerated().compactMap { idx, item in
                let nm = item.string("name").isEmpty ? item.string("area_name") : item.string("name")
                guard !nm.isEmpty else { return nil }
                let cityRaw = !item.string("city_slug").isEmpty
                    ? item.string("city_slug")
                    : (!item.string("emirate").isEmpty ? item.string("emirate") : item.string("city", default: "dubai"))
                let slug = Self.normalizeEmirateSlug(cityRaw)
                let emirateDisplay = GeoCityStore.displayName(for: slug)
                let latVal = item.double("latitude", default: item.double("lat", default: 0))
                let lngVal = item.double("longitude", default: item.double("lng", default: 0))
                let fallbackCoord = Self.defaultEmirateCoord(slug)
                return UAEZoneEntry(
                    id: item.string("id").isEmpty ? "z_\(idx)_\(nm)" : item.string("id"),
                    name: nm,
                    emirateSlug: slug,
                    emirateName: emirateDisplay,
                    lat: abs(latVal) > 1 ? latVal : fallbackCoord.lat,
                    lng: abs(lngVal) > 1 ? lngVal : fallbackCoord.lng
                )
            }
        }
    }

    private static func normalizeEmirateSlug(_ raw: String) -> String {
        let lower = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lower.contains("abu") || lower.contains("al ain") || lower.contains("al-ain") { return "abu-dhabi" }
        if lower.contains("sharjah") { return "sharjah" }
        if lower.contains("ajman") { return "ajman" }
        if lower.contains("ras") || lower == "rak" { return "ras-al-khaimah" }
        if lower.contains("fujairah") { return "fujairah" }
        if lower.contains("umm") || lower == "uaq" { return "umm-al-quwain" }
        return "dubai"
    }

    private static func defaultEmirateCoord(_ slug: String) -> (lat: Double, lng: Double) {
        switch slug {
        case "abu-dhabi": return (24.4539, 54.3773)
        case "sharjah": return (25.3463, 55.4209)
        case "ajman": return (25.4052, 55.5136)
        case "ras-al-khaimah": return (25.7895, 55.9432)
        case "fujairah": return (25.1288, 56.3265)
        case "umm-al-quwain": return (25.5647, 55.5552)
        default: return (25.2048, 55.2708)
        }
    }
}

// MARK: - Unified Notification Center with Category Filter Chips, Single Delete, Mark Read & Clear All (LOCK-158)

private enum NotificationFilterCategory: String, CaseIterable, Identifiable {
    case all
    case booking
    case chat
    case call
    case offer

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All"
        case .booking: return "Bookings"
        case .chat: return "Chats"
        case .call: return "Calls"
        case .offer: return "Offers"
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "bell.fill"
        case .booking: return "calendar"
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .call: return "phone.fill"
        case .offer: return "tag.fill"
        }
    }
}

struct CustomerNotificationsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var notifications: [LipslayJSON] = []
    @State private var isLoading = true
    @State private var selectedCategory: NotificationFilterCategory = .all
    @State private var errorMessage: String?

    private let api = AppEnvironment.shared.api

    private var filteredNotifications: [LipslayJSON] {
        guard selectedCategory != .all else { return notifications }
        return notifications.filter { Self.resolveCategory(for: $0) == selectedCategory }
    }

    private func count(for category: NotificationFilterCategory) -> Int {
        guard category != .all else { return notifications.count }
        return notifications.filter { Self.resolveCategory(for: $0) == category }.count
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let errorMessage, !errorMessage.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(LipslayPalette.danger)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundColor(LipslayPalette.danger)
                        Spacer()
                        Button {
                            self.errorMessage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(LipslayPalette.subtle)
                        }
                    }
                    .padding(10)
                    .background(LipslayPalette.danger.opacity(0.1))
                }

                if !notifications.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(NotificationFilterCategory.allCases) { cat in
                                let active = selectedCategory == cat
                                let cnt = count(for: cat)
                                Button {
                                    selectedCategory = cat
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: cat.systemImage)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text("\(cat.label) (\(cnt))")
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                    .foregroundColor(active ? .white : LipslayPalette.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                    .background(LipslayPalette.surface)

                    Divider()
                        .background(LipslayPalette.border)
                }

                Group {
                    if isLoading && notifications.isEmpty {
                        Spacer()
                        ProgressView("Loading notifications…")
                        Spacer()
                    } else if notifications.isEmpty {
                        Spacer()
                        LipslayEmptyState(
                            icon: "bell.slash.fill",
                            title: "All caught up!",
                            subtitle: "Booking updates, specialist arrivals, and exclusive offers appear here."
                        )
                        Spacer()
                    } else if filteredNotifications.isEmpty {
                        Spacer()
                        LipslayEmptyState(
                            icon: selectedCategory.systemImage,
                            title: "No \(selectedCategory.label.lowercased()) notifications",
                            subtitle: "Select All above to view your other notifications."
                        )
                        Spacer()
                    } else {
                        List {
                            ForEach(Array(filteredNotifications.enumerated()), id: \.offset) { idx, item in
                                let nid = item.int("id")
                                let isRead = item.bool("is_read") || !item.string("read_at").isEmpty
                                let cat = Self.resolveCategory(for: item)
                                let timeText = !item.string("created_at_human").isEmpty
                                    ? item.string("created_at_human")
                                    : (!item.string("time_formatted").isEmpty ? item.string("time_formatted") : item.string("created_at"))
                                HStack(alignment: .top, spacing: 10) {
                                    Circle()
                                        .fill(isRead ? Color.clear : LipslayPalette.coral)
                                        .frame(width: 8, height: 8)
                                        .padding(.top, 6)

                                    Image(systemName: cat.systemImage)
                                        .font(.caption)
                                        .foregroundColor(LipslayPalette.navBlue)
                                        .frame(width: 24, height: 24)
                                        .background(LipslayPalette.navBlue.opacity(0.12))
                                        .clipShape(Circle())

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.string("title", default: "Lipslay Update"))
                                            .font(.titleSmall)
                                            .foregroundColor(LipslayPalette.ink)
                                        Text(item.string("message").isEmpty ? item.string("body") : item.string("message"))
                                            .font(.bodySmall)
                                            .foregroundColor(LipslayPalette.mute)
                                        Text(timeText)
                                            .font(.labelSmall)
                                            .foregroundColor(LipslayPalette.subtle)
                                    }
                                    Spacer()
                                    Button {
                                        Task { await deleteSingleNotification(id: nid, fallbackItem: item, filteredIndex: idx) }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundColor(LipslayPalette.danger)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Task { await markSingleNotificationRead(id: nid) }
                                }
                            }
                        }
                        .listStyle(.plain)
                        .refreshable { await loadNotifications() }
                    }
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !notifications.isEmpty {
                        HStack(spacing: 12) {
                            Button("Mark Read") {
                                Task { await markAllNotificationsRead() }
                            }
                            .font(.caption.weight(.semibold))
                            Button("Clear All", role: .destructive) {
                                Task { await clearAllNotifications() }
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await loadNotifications()
            }
            .sensoryFeedback(.selection, trigger: selectedCategory)
        }
    }

    private static func resolveCategory(for item: LipslayJSON) -> NotificationFilterCategory {
        let categoryRaw = item.string("category").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch categoryRaw {
        case "booking", "order", "appointment":
            return .booking
        case "chat", "message":
            return .chat
        case "call":
            return .call
        case "offer", "promo", "promotion", "discount":
            return .offer
        default:
            break
        }

        let rawType = item.string("type").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let explicitType = (rawType == "new" || rawType == "old" || rawType == "read") ? "" : rawType
        let typeTokens = [
            item.string("app_type").lowercased(),
            item.string("event_kind").lowercased(),
            explicitType
        ].joined(separator: " ")

        if typeTokens.contains("call") { return .call }
        if typeTokens.contains("offer") || typeTokens.contains("promo") || typeTokens.contains("discount") || typeTokens.contains("coupon") {
            return .offer
        }
        if typeTokens.contains("chat") || typeTokens.contains("message") || typeTokens.contains("lead_assigned") {
            return .chat
        }
        if typeTokens.contains("booking") || typeTokens.contains("order") || typeTokens.contains("appointment") || typeTokens.contains("job") {
            return .booking
        }

        let title = item.string("title").lowercased()
        let body = (item.string("message").isEmpty ? item.string("body") : item.string("message")).lowercased()
        if title.contains("call") || body.contains("calling you") {
            return .call
        }
        if title.contains("offer") || title.contains("promo") || title.contains("discount") || body.contains("promo") || body.contains("% off") {
            return .offer
        }
        if item.int("order_id", default: item.int("booking_id")) > 0
            || title.contains("booking")
            || title.contains("appointment")
            || title.contains("order #") {
            return .booking
        }
        return .chat
    }

    private func loadNotifications() async {
        guard SessionStore.shared.isLoggedIn else {
            notifications = []
            errorMessage = nil
            isLoading = false
            return
        }
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil
        do {
            let res = try await api.get("/v1/notifications")
            let list = res.jsonArray("notifications")
            notifications = list.isEmpty ? res.jsonArray("data") : list
        } catch {
            let msg = (error as? ApiError)?.message ?? error.localizedDescription
            let isAuth = !SessionStore.shared.isLoggedIn
                || (error as? ApiError)?.code == 401
                || msg.localizedCaseInsensitiveContains("unauthenticated")
            errorMessage = isAuth ? nil : msg
        }
    }

    private func markSingleNotificationRead(id: Int) async {
        guard id > 0 else { return }
        errorMessage = nil
        do {
            _ = try await api.post("/v1/notifications/\(id)/read", [:])
            await loadNotifications()
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func markAllNotificationsRead() async {
        errorMessage = nil
        do {
            _ = try await api.post("/v1/notifications/mark-read", [:])
            await loadNotifications()
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func deleteSingleNotification(id: Int, fallbackItem: LipslayJSON, filteredIndex: Int) async {
        let previous = notifications
        errorMessage = nil
        if id > 0 {
            notifications.removeAll { $0.int("id") == id }
        } else if let matchingIndex = notifications.firstIndex(where: {
            $0.string("title") == fallbackItem.string("title")
                && $0.string("created_at") == fallbackItem.string("created_at")
        }) {
            notifications.remove(at: matchingIndex)
        } else if filteredIndex < notifications.count && selectedCategory == .all {
            notifications.remove(at: filteredIndex)
        }

        guard id > 0 else { return }
        do {
            do {
                _ = try await api.delete("/v1/notifications/\(id)")
            } catch {
                _ = try await api.post("/v1/notifications/\(id)/delete", [:])
            }
        } catch {
            notifications = previous
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func clearAllNotifications() async {
        let previous = notifications
        notifications = []
        errorMessage = nil
        do {
            do {
                _ = try await api.delete("/v1/notifications")
            } catch {
                _ = try await api.post("/v1/notifications/clear", [:])
            }
        } catch {
            notifications = previous
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}
