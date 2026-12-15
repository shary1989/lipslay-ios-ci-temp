import SwiftUI

/// Services catalog hub (`ServicesScreen.kt` parity + `LOCK-145` + `LOCK-153` + `LOCK-148`):
///  - Hides `0`-staff categories (`activeStaffCount > 0`)
///  - Purges Maintenance & Healthcare (`LOCK-145`)
///  - Geo-fences Cleaning strictly to `abu-dhabi` (`LOCK-153`, zero fake `9900+` IDs!)
///  - Normalizes curly apostrophes (`Men’s` == `Men's`)
struct ServicesView: View {
    var isPushed: Bool = false

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var vm = AppEnvironment.shared.services
    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var draft = BookingDraftStore.shared

    @State private var search = ""
    @State private var selectedScope = "all"
    @State private var cleanerCount = 2
    @State private var cleaningHours = 4
    @State private var includeMaterials = true
    @State private var showBookingWizard = false
    @State private var cleaningNotice: String?

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    private var isAbuDhabi: Bool {
        session.selectedCity.lowercased() == "abu-dhabi"
    }

    private var visibleScopes: [(slug: String, title: String, subtitle: String)] {
        AppConfig.masterScopes.filter { s in
            if s.slug == "cleaning" { return isAbuDhabi }
            return s.slug != "maintenance" && s.slug != "healthcare"
        }
    }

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
                VStack(spacing: 16) {
                    HStack(spacing: 10) {
                        if isPushed {
                            Button {
                                dismiss()
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(LipslayPalette.ink)
                                    .frame(width: 34, height: 34)
                                    .background(LipslayPalette.surface2)
                                    .clipShape(Circle())
                            }
                            .accessibilityLabel("Back")
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Services").font(.headlineLarge).foregroundColor(LipslayPalette.ink)
                            Text("Verified Doorstep Menu in \(session.selectedCityDisplayName)")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                    // Geo-fenced Master Scopes Filter Bar (`LOCK-145` + `LOCK-153`)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            scopePill(slug: "all", title: "All Services")
                            ForEach(visibleScopes, id: \.slug) { scope in
                                scopePill(slug: scope.slug, title: scope.title)
                            }
                        }
                        .padding(.horizontal, 20)
                    }

                    if selectedScope == "cleaning" && isAbuDhabi {
                        multiCleanerConfiguratorCard
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundColor(LipslayPalette.mute)
                        TextField(
                            isAbuDhabi
                                ? "Search salon, spa, men's massage, cleaning…"
                                : "Search salon, spa, nails, men's massage…",
                            text: $search
                        )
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

                    if vm.isLoading && vm.categories.isEmpty {
                        ProgressView().padding(.top, 40)
                    } else if filtered.isEmpty {
                        LipslayEmptyState(
                            icon: "sparkles",
                            title: "No active categories in \(session.selectedCityDisplayName)",
                            subtitle: vm.error ?? "Switch emirate or refine your search."
                        )
                    } else {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(filtered) { cat in
                                NavigationLink {
                                    CategoryServicesView(category: cat)
                                } label: {
                                    ServiceCategoryCard(category: cat)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
                .padding(.bottom, draft.totalCount > 0 ? 156 : 112)
            }

            if draft.totalCount > 0 {
                BookingFloatingCartBar {
                    showBookingWizard = true
                }
            }
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .refreshable { await vm.load() }
        .task {
            LocationService.shared.request()
            await vm.load()
        }
        .onChange(of: session.selectedCity) { _, newCity in
            if newCity.lowercased() != "abu-dhabi" && selectedScope == "cleaning" {
                selectedScope = "all"
            }
            Task { await vm.load() }
        }
        .navigationBarHidden(true)
        .sheet(isPresented: $showBookingWizard) {
            BookingWizardView()
        }
    }

    private func normalizeText(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "`", with: "")
    }

    private static let retailKeywords = [
        "drinks", "beverage", "grocery", "supermarket", "general-store",
        "gift-shop", "odd-shop", "food-dining", "restaurant",
        "baby", "diaper", "wipes", "pharmacy", "electronics", "toy", "pet", "apparel"
    ]

    private func isRetailCategory(_ cat: HomeCategory) -> Bool {
        let k = cat.kind.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if ["shop", "market", "restaurant", "ecommerce"].contains(k) { return true }
        let s = "\(cat.name) \(cat.slug)".lowercased()
        return Self.retailKeywords.contains { s.contains($0) }
    }

    private var filtered: [HomeCategory] {
        let doorstepCategories = vm.categories.filter { !isRetailCategory($0) }
        let scopeList: [HomeCategory] = {
            switch selectedScope {
            case "beauty":
                let m = doorstepCategories.filter {
                    let s = "\($0.name) \($0.slug)".lowercased()
                    return !s.contains("clean") && !s.contains("maid")
                }
                return m
            case "cleaning":
                guard isAbuDhabi else { return [] }
                return doorstepCategories.filter {
                    let s = "\($0.name) \($0.slug)".lowercased()
                    return s.contains("clean") || s.contains("maid")
                }
            default:
                return doorstepCategories
            }
        }()
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return scopeList }
        let q = normalizeText(trimmed)
        return scopeList.filter {
            normalizeText($0.name).contains(q) || normalizeText($0.slug).contains(q)
        }
    }

    private func scopePill(slug: String, title: String) -> some View {
        let active = selectedScope == slug
        return Button {
            selectedScope = slug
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

    private var multiCleanerConfiguratorCard: some View {
        let totalAed = Double(cleanerCount * cleaningHours * 35 + (includeMaterials ? 30 : 0))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("🧹 Abu Dhabi Multi-Cleaner Configurator")
                    .font(.titleSmall)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                Text(String(format: "AED %.0f", totalAed))
                    .font(.titleSmall)
                    .foregroundColor(LipslayPalette.coral)
            }
            Stepper("Cleaners: \(cleanerCount) Professional(s)", value: $cleanerCount, in: 1...4)
                .font(.bodySmall)
            Stepper("Duration: \(cleaningHours) Hours", value: $cleaningHours, in: 2...8)
                .font(.bodySmall)
            Toggle("Include Cleaning Materials (+AED 30)", isOn: $includeMaterials)
                .font(.bodySmall)
                .tint(LipslayPalette.coral)

            if let cleaningNotice {
                Text(cleaningNotice)
                    .font(.caption)
                    .foregroundColor(LipslayPalette.danger)
            }

            LipslayPrimaryButton(
                title: "Add \(cleanerCount)x Cleaner (\(cleaningHours)h) to Booking",
                icon: "plus.circle.fill"
            ) {
                // LOCK-153: Strictly bind to a real catalog service ID (NEVER fake 9900+ IDs!)
                guard let realSvc = vm.abuDhabiCleaningService, realSvc.int("id") > 0 else {
                    cleaningNotice = "Please select an active Abu Dhabi Cleaning package from the category below."
                    return
                }
                cleaningNotice = nil
                let item = LipslayJSON([
                    "id": realSvc.int("id"),
                    "name": "\(cleanerCount)x Home Cleaner (\(cleaningHours) Hours\(includeMaterials ? " + Materials" : ""))",
                    "price": totalAed,
                    "duration": "\(cleaningHours * 60)"
                ])
                draft.add(service: item)
                showBookingWizard = true
            }
        }
        .padding(16)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .padding(.horizontal, 20)
    }
}

struct ServiceCategoryCard: View {
    let category: HomeCategory

    var body: some View {
        VStack(spacing: 8) {
            Color.clear
                .frame(height: 104)
                .frame(maxWidth: .infinity)
                .overlay {
                    LipslayAsyncImage(path: category.image)
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if category.comingSoon {
                        Text("Coming Soon")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(LipslayPalette.amber)
                            .clipShape(Capsule())
                            .padding(8)
                    }
                }
            Text(category.name)
                .font(.titleSmall)
                .foregroundColor(category.comingSoon ? LipslayPalette.subtle : LipslayPalette.ink)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .top)
            if category.serviceCount > 0 {
                Text("\(category.serviceCount) services")
                    .font(.labelSmall)
                    .foregroundColor(LipslayPalette.mute)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .clipped()
    }
}
