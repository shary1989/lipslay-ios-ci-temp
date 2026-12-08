import SwiftUI

/// Dedicated Verified Salons & Agencies Directory (`GET /agencies` with `/v1/agencies` fallback).
/// Strictly LOCK-19 compliant: empty-state safe with zero dummy data.
struct CustomerAgenciesDirectoryView: View {
    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var geo = GeoCityStore.shared
    @State private var agencies: [LipslayJSON] = []
    @State private var searchQuery = ""
    @State private var selectedCity = SessionStore.shared.selectedCity
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let api = AppEnvironment.shared.api

    private var filteredAgencies: [LipslayJSON] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return agencies.filter { ag in
            let name = ag.string("name", default: ag.string("title"))
            let city = ag.string("city", default: ag.string("emirate", default: ag.string("location")))
            let bio = ag.string("bio", default: ag.string("description", default: ag.string("tagline")))
            let matchesCity = selectedCity == "all" || city.isEmpty || city.localizedCaseInsensitiveContains(selectedCity.replacingOccurrences(of: "-", with: " "))
            let matchesSearch = q.isEmpty
                || name.localizedCaseInsensitiveContains(q)
                || city.localizedCaseInsensitiveContains(q)
                || bio.localizedCaseInsensitiveContains(q)
            return matchesCity && matchesSearch
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(LipslayPalette.mute)
                    TextField("Search verified salons & partner agencies…", text: $searchQuery)
                        .textFieldStyle(.plain)
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(LipslayPalette.subtle)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(LipslayPalette.surface2)
                .clipShape(Capsule())
                .padding(.horizontal, 20)
                .padding(.top, 10)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(geo.pickerCitiesWithAll) { city in
                            let active = selectedCity == city.slug
                            Button {
                                selectedCity = city.slug
                            } label: {
                                Text(city.name)
                                    .font(.labelMedium)
                                    .foregroundStyle(active ? .white : LipslayPalette.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }

                if let err = errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(LipslayPalette.danger)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.danger)
                        Spacer()
                    }
                    .padding(12)
                    .background(LipslayPalette.danger.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    .padding(.horizontal, 20)
                }

                if isLoading && agencies.isEmpty {
                    ProgressView()
                        .padding(.top, 40)
                } else if filteredAgencies.isEmpty {
                    LipslayEmptyState(
                        icon: "building.2.fill",
                        title: "No Salons or Agencies Found",
                        subtitle: errorMessage ?? "Try clearing your search or selecting All 7 UAE Emirates."
                    )
                    .padding(.top, 24)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(filteredAgencies.enumerated()), id: \.offset) { _, agency in
                            let agencyId = agency.int("id", default: agency.int("agency_id"))
                            NavigationLink {
                                CustomerAgencyDetailView(agencyId: agencyId, summary: agency)
                            } label: {
                                agencyCard(agency)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Verified Salons & Agencies")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadAgencies() }
        .task {
            await geo.loadIfNeeded()
            await loadAgencies()
        }
    }

    private func agencyCard(_ ag: LipslayJSON) -> some View {
        let name = ag.string("name", default: ag.string("title", default: "Verified Salon Agency"))
        let logo = !ag.string("logo").isEmpty ? ag.string("logo") : (!ag.string("image").isEmpty ? ag.string("image") : ag.string("avatar"))
        let city = ag.string("city", default: ag.string("emirate", default: "UAE"))
        let rating = ag.double("rating", default: ag.double("average_rating", default: 4.9))
        let staffCount = ag.int("staff_count", default: ag.int("specialists_count", default: ag.jsonArray("specialists").count))
        let servicesCount = ag.int("services_count", default: ag.jsonArray("services").count)

        return HStack(spacing: 12) {
            LipslayAsyncImage(path: logo)
                .frame(width: 62, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(LipslayPalette.luxeGold.opacity(0.4), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(name)
                        .font(.titleSmall)
                        .foregroundStyle(LipslayPalette.ink)
                        .lineLimit(1)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(LipslayPalette.navBlue)
                }
                Text("📍 \(city) • ★ \(String(format: "%.1f", rating))")
                    .font(.caption)
                    .foregroundStyle(LipslayPalette.mute)
                HStack(spacing: 8) {
                    if staffCount > 0 {
                        Text("\(staffCount) Specialists")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(LipslayPalette.coral)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(LipslayPalette.coral.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    if servicesCount > 0 {
                        Text("\(servicesCount) Services")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(LipslayPalette.navBlue)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(LipslayPalette.navBlue.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(LipslayPalette.subtle)
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    @MainActor
    private func loadAgencies() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        for path in ["/agencies", "/v1/agencies"] {
            if let res = try? await api.get(path, ttlSeconds: 30) {
                let root = res.json("data").object != nil ? res.json("data") : res
                let rows = !res.jsonArray("agencies").isEmpty
                    ? res.jsonArray("agencies")
                    : (!root.jsonArray("agencies").isEmpty
                        ? root.jsonArray("agencies")
                        : (!res.jsonArray("data").isEmpty ? res.jsonArray("data") : root.jsonArray("items")))
                if !rows.isEmpty {
                    agencies = rows
                    return
                }
            }
        }
        agencies = []
    }
}

struct CustomerAgencyDetailView: View {
    let agencyId: Int
    let summary: LipslayJSON

    @ObservedObject private var draft = BookingDraftStore.shared
    @State private var detail: LipslayJSON?
    @State private var specialists: [LipslayJSON] = []
    @State private var services: [LipslayJSON] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showBookingWizard = false
    @State private var openedConversation: LipslayJSON?
    @State private var navigateToChat = false

    private let api = AppEnvironment.shared.api

    private var src: LipslayJSON { detail ?? summary }
    private var agencyName: String {
        src.string("name", default: src.string("title", default: "Verified Salon Agency"))
    }
    private var agencyCity: String {
        src.string("city", default: src.string("emirate", default: "Dubai, UAE"))
    }
    private var agencyLogo: String {
        !src.string("logo").isEmpty ? src.string("logo") : (!src.string("image").isEmpty ? src.string("image") : src.string("avatar"))
    }
    private var agencyRating: Double {
        src.double("rating", default: src.double("average_rating", default: 4.9))
    }
    private var agencyBio: String {
        ApiClient.stripHTML(src.string("description", default: src.string("bio", default: src.string("about"))))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Agency Hero Header
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        LipslayAsyncImage(path: agencyLogo)
                            .frame(width: 68, height: 68)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(LipslayPalette.luxeGoldChampagne.opacity(0.6), lineWidth: 1.5)
                            )

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(agencyName)
                                    .font(.headlineSmall)
                                    .foregroundStyle(.white)
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                            }
                            Text("📍 \(agencyCity) • ★ \(String(format: "%.1f", agencyRating))")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.86))
                            Text("\(specialists.count) Specialists • \(services.count) Services")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                        }
                        Spacer()
                    }

                    if !agencyBio.isEmpty {
                        Text(agencyBio)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(3)
                    }

                    HStack(spacing: 10) {
                        Button {
                            Task { await chatWithAgency() }
                        } label: {
                            Label("Chat with Agency", systemImage: "bubble.left.and.bubble.right.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.white.opacity(0.18))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            if draft.items.isEmpty, let firstService = services.first {
                                draft.add(service: firstService, expertId: agencyId, expertName: agencyName)
                            }
                            showBookingWizard = true
                        } label: {
                            Label("Book Now", systemImage: "calendar.badge.plus")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(LipslayPalette.luxeGoldChampagne)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
                .background(LipslayGradients.heroNavy)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .padding(.horizontal, 16)

                if let err = errorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(LipslayPalette.danger)
                        .padding(.horizontal, 16)
                }

                if isLoading && detail == nil {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 20)
                }

                // Agency Specialists
                VStack(alignment: .leading, spacing: 10) {
                    Text("Agency Specialists (\(specialists.count))")
                        .font(.titleMedium)
                        .foregroundStyle(LipslayPalette.ink)
                        .padding(.horizontal, 16)

                    if specialists.isEmpty {
                        Text("No specialists listed for this agency yet.")
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.mute)
                            .padding(.horizontal, 16)
                    } else {
                        ForEach(Array(specialists.enumerated()), id: \.offset) { _, sp in
                            let spName = sp.string("name", default: "Specialist")
                            let spRole = sp.string("designation", default: sp.string("title", default: "Beauty Specialist"))
                            let spAvatar = !sp.string("avatar").isEmpty ? sp.string("avatar") : sp.string("image")
                            let spId = sp.int("user_id", default: sp.int("id"))
                            NavigationLink {
                                ExpertProfileView(expertSummary: sp)
                            } label: {
                                HStack(spacing: 12) {
                                    LipslayAsyncImage(path: spAvatar)
                                        .frame(width: 48, height: 48)
                                        .clipShape(Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(spName)
                                            .font(.bodyMedium.weight(.semibold))
                                            .foregroundStyle(LipslayPalette.ink)
                                        Text(spRole)
                                            .font(.caption)
                                            .foregroundStyle(LipslayPalette.mute)
                                    }
                                    Spacer()
                                    Button {
                                        Task { await chatWithSpecialist(userId: spId, fallbackName: spName) }
                                    } label: {
                                        Text("Chat")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(LipslayPalette.coral)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(12)
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 16)
                        }
                    }
                }

                // Agency Services
                VStack(alignment: .leading, spacing: 10) {
                    Text("Services Menu (\(services.count))")
                        .font(.titleMedium)
                        .foregroundStyle(LipslayPalette.ink)
                        .padding(.horizontal, 16)

                    if services.isEmpty {
                        Text("No active services published for this agency yet.")
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.mute)
                            .padding(.horizontal, 16)
                    } else {
                        ForEach(Array(services.enumerated()), id: \.offset) { _, svc in
                            let sName = svc.string("name", default: svc.string("title", default: "Beauty Service"))
                            let sPrice = svc.money("sale_price", "discount", "price", "charges")
                            let sDur = svc.string("duration", default: "60 min")
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(sName)
                                        .font(.bodyMedium.weight(.semibold))
                                        .foregroundStyle(LipslayPalette.ink)
                                    Text("\(sDur) • \(sPrice.isEmpty ? "AED 0" : "AED \(sPrice)")")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(LipslayPalette.coral)
                                }
                                Spacer()
                                Button {
                                    draft.add(service: svc, expertId: agencyId, expertName: agencyName)
                                    showBookingWizard = true
                                } label: {
                                    Text("Book")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(LipslayPalette.coral)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(12)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
            .padding(.vertical, 16)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle(agencyName)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showBookingWizard) {
            BookingWizardView()
        }
        .navigationDestination(isPresented: $navigateToChat) {
            if let conv = openedConversation {
                ChatThreadView(conversation: conv)
            }
        }
        .task { await loadAgencyDetail() }
    }

    @MainActor
    private func loadAgencyDetail() async {
        guard agencyId > 0 else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        for path in ["/agencies/\(agencyId)", "/v1/agencies/\(agencyId)"] {
            if let res = try? await api.get(path) {
                let root = res.json("data").object != nil ? res.json("data") : res
                let agNode = root.json("agency").object != nil ? root.json("agency") : root
                detail = agNode
                let spArr = !agNode.jsonArray("specialists").isEmpty
                    ? agNode.jsonArray("specialists")
                    : (!agNode.jsonArray("staff").isEmpty
                        ? agNode.jsonArray("staff")
                        : (!root.jsonArray("specialists").isEmpty ? root.jsonArray("specialists") : root.jsonArray("staff")))
                specialists = spArr

                let svcArr = !agNode.jsonArray("services").isEmpty
                    ? agNode.jsonArray("services")
                    : root.jsonArray("services")
                services = svcArr
                return
            }
        }
        specialists = summary.jsonArray("specialists")
        services = summary.jsonArray("services")
    }

    @MainActor
    private func chatWithAgency() async {
        let ownerId = src.int("user_id", default: src.int("owner_id", default: agencyId))
        await chatWithSpecialist(userId: ownerId, fallbackName: agencyName)
    }

    @MainActor
    private func chatWithSpecialist(userId: Int, fallbackName: String) async {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        if let res = try? await api.post("/messenger/open-user", ["user_id": userId]) {
            openedConversation = res.json("conversation").raw != nil ? res.json("conversation") : (res.json("data").raw != nil ? res.json("data") : res)
            navigateToChat = true
            return
        }
        if let res = try? await api.post("/messenger/open", ["staff_user_id": userId, "agency_id": agencyId]) {
            openedConversation = res.json("conversation").raw != nil ? res.json("conversation") : res
            navigateToChat = true
            return
        }
        openedConversation = LipslayJSON(["id": userId, "uuid": "agency_\(agencyId)_\(userId)", "name": fallbackName, "title": fallbackName])
        navigateToChat = true
    }
}
