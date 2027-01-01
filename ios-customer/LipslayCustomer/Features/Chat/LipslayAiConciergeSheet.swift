import SwiftUI

/// Native Lipslay AI Concierge Assistant (`LipslayAiAssistantScreen.kt` + 1-Tap Quick Slot Booking parity).
/// Supports:
///  - Sheet presentation (`asEmbeddedTab == false`) AND embedded primary tab (`asEmbeddedTab == true`)
///  - Bootstrap via `GET /v1/ai-concierge/bootstrap?city=...&area=...&session_id=...`
///  - Session reset via `POST /v1/ai-concierge/reset` (`aiSessionId` persisted in `UserDefaults`)
///  - `📍 City & Area` selector pill (`AppConfig.uaeCities` + city-scoped `popular_areas` from bootstrap)
///  - Supply-driven Quick Service Chips (`quick_chips` from bootstrap, fallback `nails`, `ladies_salon`, `spa`, `mens`, `shop`, `hamsafar`)
///  - Message turn via `POST /v1/ai-concierge/message` (fallback `GET /v1/ai-concierge/search` & `POST /v1/ai-concierge/ask`)
///  - Rich **Service Cards** (`"⚡ Book Now"` -> `AiQuickSlotBookingSheet`) & **Specialist Cards** (`ExpertProfileView`).
struct LipslayAiConciergeSheet: View {
    var asEmbeddedTab: Bool = false
    var initialPrompt: String = ""
    var onOpenReceptionChat: (() -> Void)? = nil

    private static let sessionStorageKey = "lipslay_ai_concierge_session_id"
    private static var stashedPrompt: String = ""

    static func stashInitialPrompt(_ prompt: String) {
        stashedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func consumeStashedPrompt() -> String {
        let p = stashedPrompt
        stashedPrompt = ""
        return p
    }

    struct QuickChipItem: Identifiable, Equatable {
        let id: String
        let label: String
        let prompt: String

        static let fallbackChips: [QuickChipItem] = [
            QuickChipItem(id: "offer_220", label: "👑 220 Mega Pack", prompt: "Show 220 AED 17 Services Mega Home Salon Package"),
            QuickChipItem(id: "offer_o3_150", label: "✨ O3+ Facial 150", prompt: "Book Original O3+ Facial + Eyebrow Threading & Upper Lips 150 AED"),
            QuickChipItem(id: "offer_spa_99", label: "💆‍♀️ Spa 99 AED", prompt: "Book 60-Min Full Body Home Spa Massage 99 AED"),
            QuickChipItem(id: "offer_mani_pedi", label: "💅 Mani-Pedi 99", prompt: "Book Manicure & Spa Pedicure Home Package 99 AED"),
            QuickChipItem(id: "mens", label: "💈 Men's Grooming", prompt: "Show Men's Grooming, Haircut & Men's Spa specialists"),
            QuickChipItem(id: "hamsafar", label: "💍 Hamsafar", prompt: "Tell me about Hamsafar Royal Matrimony verified profiles")
        ]
    }

    struct AiServiceCardItem: Identifiable, Equatable {
        let id: Int
        let title: String
        let image: String
        let specialistId: Int
        let specialistName: String
        let price: Double
        let priceFormatted: String
        let durationMinutes: Int
        let durationLabel: String

        static func from(_ json: LipslayJSON, index: Int) -> AiServiceCardItem? {
            let sid = json.int("id") != 0 ? json.int("id") : json.int("service_id", default: index + 1)
            let title = json.string("title").isEmpty ? json.string("name") : json.string("title")
            guard !title.isEmpty else { return nil }
            let img = [
                json.string("image"),
                json.string("image_url"),
                json.string("thumbnail"),
                json.string("icon")
            ].first(where: { !$0.isEmpty }) ?? ""
            let specObj = json.json("specialist").object != nil ? json.json("specialist") : json.json("staff")
            let expId = [
                json.int("specialist_id"),
                json.int("expert_id"),
                json.int("staff_id"),
                specObj.int("id")
            ].first(where: { $0 > 0 }) ?? 0
            let specName = [
                json.string("specialist_name"),
                json.string("expert_name"),
                json.string("staff_name"),
                specObj.string("name")
            ].first(where: { !$0.isEmpty }) ?? "Lipslay Verified Specialist"
            let rawPrice = Money.amount(
                json.value("sale_price").raw
                    ?? json.value("discount_price").raw
                    ?? json.value("price").raw
                    ?? json.value("amount").raw
            )
            let formatted = !json.string("price_formatted").isEmpty
                ? json.string("price_formatted")
                : (rawPrice > 0 ? "AED \(Money.format(rawPrice))" : "AED 99")
            let effectivePrice = rawPrice > 0 ? rawPrice : Money.amount(formatted)
            let rawDurStr = json.string("duration").isEmpty ? json.string("duration_label") : json.string("duration")
            let durMins = json.int("duration_minutes") > 0
                ? json.int("duration_minutes")
                : BookingDraftStore.parseDurationMinutes(rawDurStr.isEmpty ? "60 min" : rawDurStr)
            let durLabel = !rawDurStr.isEmpty ? rawDurStr : "\(durMins) min"

            return AiServiceCardItem(
                id: sid,
                title: title,
                image: img,
                specialistId: expId,
                specialistName: specName,
                price: max(1, effectivePrice > 0 ? effectivePrice : 99),
                priceFormatted: formatted,
                durationMinutes: max(15, durMins),
                durationLabel: durLabel
            )
        }
    }

    struct AiSpecialistCardItem: Identifiable, Equatable {
        let id: Int
        let name: String
        let avatar: String
        let specialty: String
        let rating: Double

        var rawSummaryJson: LipslayJSON {
            LipslayJSON([
                "id": id,
                "user_id": id,
                "staff_id": id,
                "name": name,
                "avatar": avatar,
                "designation": specialty,
                "rating": rating
            ])
        }

        static func from(_ json: LipslayJSON, index: Int) -> AiSpecialistCardItem? {
            let sid = [json.int("id"), json.int("staff_id"), json.int("expert_id"), json.int("user_id")]
                .first(where: { $0 > 0 }) ?? (index + 1)
            let name = json.string("name").isEmpty ? json.string("title") : json.string("name")
            guard !name.isEmpty else { return nil }
            let av = [
                json.string("universal_avatar_url"),
                json.string("avatar"),
                json.string("image"),
                json.string("photo")
            ].first(where: { !$0.isEmpty }) ?? ""
            let spec = [
                json.string("designation"),
                json.string("specialty"),
                json.string("sub_title"),
                json.string("category_name")
            ].first(where: { !$0.isEmpty }) ?? "Verified Home Specialist"
            let rating = json.double("rating", default: json.double("average_rating", default: 4.9))
            return AiSpecialistCardItem(
                id: sid,
                name: name,
                avatar: av,
                specialty: spec,
                rating: rating > 0 ? rating : 4.9
            )
        }
    }

    struct ConciergeTurn: Identifiable, Equatable {
        let id = UUID()
        let isUser: Bool
        let text: String
        let sourceLabel: String
        var services: [AiServiceCardItem] = []
        var specialists: [AiSpecialistCardItem] = []
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = SessionStore.shared

    @State private var aiSessionId: String = {
        let existing = UserDefaults.standard.string(forKey: Self.sessionStorageKey) ?? ""
        if !existing.isEmpty { return existing }
        let created = "ios_ai_\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(created, forKey: Self.sessionStorageKey)
        return created
    }()
    struct AiCountryOption: Identifiable, Equatable {
        let code: String
        let name: String
        let flag: String
        let cities: [(slug: String, name: String)]

        var id: String { code }

        static func == (lhs: AiCountryOption, rhs: AiCountryOption) -> Bool {
            lhs.code == rhs.code
        }

        static let uae = AiCountryOption(
            code: "AE",
            name: "UAE",
            flag: "🇦🇪",
            cities: AppConfig.uaeCities
        )

        static let allCountries: [AiCountryOption] = [
            uae,
            AiCountryOption(
                code: "SA",
                name: "Saudi Arabia",
                flag: "🇸🇦",
                cities: [
                    ("riyadh", "Riyadh"),
                    ("jeddah", "Jeddah"),
                    ("dammam", "Dammam")
                ]
            ),
            AiCountryOption(
                code: "QA",
                name: "Qatar",
                flag: "🇶🇦",
                cities: [("doha", "Doha")]
            ),
            AiCountryOption(
                code: "PK",
                name: "Pakistan",
                flag: "🇵🇰",
                cities: [
                    ("lahore", "Lahore"),
                    ("karachi", "Karachi"),
                    ("islamabad", "Islamabad")
                ]
            ),
            AiCountryOption(
                code: "IN",
                name: "India",
                flag: "🇮🇳",
                cities: [
                    ("mumbai", "Mumbai"),
                    ("delhi", "Delhi"),
                    ("bengaluru", "Bengaluru")
                ]
            ),
            AiCountryOption(
                code: "GB",
                name: "UK",
                flag: "🇬🇧",
                cities: [
                    ("london", "London"),
                    ("manchester", "Manchester")
                ]
            ),
            AiCountryOption(
                code: "US",
                name: "US",
                flag: "🇺🇸",
                cities: [
                    ("new-york", "New York"),
                    ("dubai-global", "Dubai/Global")
                ]
            )
        ]

        static func defaultPopularAreas(for citySlug: String) -> [String] {
            switch citySlug.lowercased() {
            case "dubai":
                return ["Dubai Marina", "Downtown Dubai", "JVC", "Business Bay", "Palm Jumeirah", "JBR", "Al Barsha", "Mirdif"]
            case "abu-dhabi":
                return ["Al Reem Island", "Yas Island", "Corniche", "Khalifa City", "Saadiyat Island"]
            case "sharjah":
                return ["Al Majaz", "Al Nahda", "Muwaileh", "Al Khan"]
            case "ajman":
                return ["Al Nuaimiya", "Al Rashidiya", "Al Jurf"]
            case "ras-al-khaimah":
                return ["Al Hamra", "Mina Al Arab", "Al Nakheel"]
            case "fujairah":
                return ["Al Faseel", "Merashid", "Dibba"]
            case "umm-al-quwain":
                return ["Al Salamah", "Al Raudah"]
            case "all":
                return ["Dubai Marina", "Downtown Dubai", "Al Reem Island", "Al Majaz"]
            default:
                return []
            }
        }
    }

    @State private var selectedCountry: AiCountryOption = .uae
    @State private var selectedCitySlug: String = SessionStore.shared.selectedCity
    @State private var selectedArea: String = ""
    @State private var popularAreas: [String] = AiCountryOption.defaultPopularAreas(for: SessionStore.shared.selectedCity)
    @State private var quickChips: [QuickChipItem] = QuickChipItem.fallbackChips
    @State private var featuredServices: [AiServiceCardItem] = []
    @State private var turns: [ConciergeTurn] = [
        ConciergeTurn(
            isUser: false,
            text: "Marhaba! ✨ I am your Lipslay AI Concierge. Pick your country, city & area above or ask in English, Urdu, or Arabic for at-home Salon, Nails, Spa, Men's Grooming, GIFT50 perks, or 1-tap slot booking!",
            sourceLabel: "Lipslay AI"
        )
    ]
    @State private var promptInput: String = ""
    @State private var isThinking: Bool = false
    @State private var isResetting: Bool = false
    @State private var hasBootstrapped: Bool = false

    @State private var quickBookTarget: AiServiceCardItem?
    @State private var selectedSpecialistForSheet: AiSpecialistCardItem?
    @State private var showShopSheet = false
    @State private var showHamsafarSheet = false
    @State private var showJobsHubSheet = false
    @State private var showAylaVoiceSheet = false

    private let api = AppEnvironment.shared.api

    private var activeCityDisplayName: String {
        selectedCountry.cities.first(where: { $0.slug == selectedCitySlug })?.name
            ?? (selectedCountry.code == "AE" ? session.selectedCityDisplayName : selectedCitySlug.replacingOccurrences(of: "-", with: " ").capitalized)
    }

    private var effectivePopularAreas: [String] {
        if !popularAreas.isEmpty { return popularAreas }
        return AiCountryOption.defaultPopularAreas(for: selectedCitySlug)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                cityAndAreaSelectorBar
                Divider()

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            quickServiceChipsRow

                            ForEach(turns) { turn in
                                turnRowView(turn)
                                    .id(turn.id)
                            }

                            if !turns.contains(where: { $0.isUser }) && !isThinking {
                                starterPromptCardsSection
                            }

                            if isThinking {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .scaleEffect(0.85)
                                    Text("Lipslay AI is checking live specialists & slots…")
                                        .font(.caption)
                                        .foregroundColor(LipslayPalette.mute)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 16)
                        .padding(.bottom, 28)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: turns.count) { _, _ in
                        if let last = turns.last {
                            withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                }

                if let onOpenReceptionChat {
                    Button {
                        if !asEmbeddedTab { dismiss() }
                        onOpenReceptionChat()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "headphones")
                            Text("Chat Live with Lipslay Reception Coordinator")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundColor(LipslayPalette.navBlue)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(LipslayPalette.surface2)
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    TextField("Ask Lipslay AI in English, Urdu, or Arabic…", text: $promptInput)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(LipslayPalette.surface2)
                        .clipShape(Capsule())
                        .onSubmit {
                            sendPrompt(promptInput)
                        }

                    Button {
                        sendPrompt(promptInput)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 32))
                            .foregroundColor(promptInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isThinking ? LipslayPalette.mute : LipslayPalette.coral)
                    }
                    .disabled(promptInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isThinking)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(LipslayPalette.pageBg)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("✨ Lipslay AI Concierge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await resetConversationSession() }
                    } label: {
                        HStack(spacing: 4) {
                            if isResetting {
                                ProgressView().scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.counterclockwise")
                            }
                            Text("Reset")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundColor(LipslayPalette.mute)
                    }
                    .disabled(isResetting || isThinking)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 10) {
                        Button {
                            showAylaVoiceSheet = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "waveform.circle.fill")
                                Text("Ayla Voice")
                                    .font(.caption.weight(.bold))
                            }
                            .foregroundColor(LipslayPalette.coral)
                        }
                        if !asEmbeddedTab {
                            Button("Done") { dismiss() }
                        }
                    }
                }
            }
            .task {
                if !hasBootstrapped {
                    hasBootstrapped = true
                    await bootstrapConcierge()
                }
                let seed = !initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    : Self.consumeStashedPrompt()
                if !seed.isEmpty {
                    sendPrompt(seed)
                }
            }
            .onAppear {
                let stashed = Self.consumeStashedPrompt()
                if !stashed.isEmpty && hasBootstrapped {
                    sendPrompt(stashed)
                }
            }
            .sheet(item: $quickBookTarget) { target in
                AiQuickSlotBookingSheet(service: target) { orderCode in
                    quickBookTarget = nil
                    turns.append(
                        ConciergeTurn(
                            isUser: false,
                            text: "✅ Booking confirmed\(orderCode.isEmpty ? "" : " (#\(orderCode))") for \(target.title)! You can track your specialist's live ETA and 4-digit Start OTP in My Bookings.",
                            sourceLabel: "Lipslay AI Concierge"
                        )
                    )
                }
            }
            .sheet(item: $selectedSpecialistForSheet) { sp in
                NavigationStack {
                    ExpertProfileView(expertSummary: sp.rawSummaryJson)
                }
            }
            .sheet(isPresented: $showAylaVoiceSheet) {
                AylaLiveVoiceCallSheet(
                    city: activeCityDisplayName,
                    area: selectedArea,
                    onSendToChat: { prompt in
                        sendPrompt(prompt)
                    }
                )
            }
            .sheet(isPresented: $showShopSheet) {
                ShopView()
            }
            .sheet(isPresented: $showHamsafarSheet) {
                HamsafarView()
            }
            .sheet(isPresented: $showJobsHubSheet) {
                CustomerAiJobsAndStaffHubSheet(
                    defaultCountry: selectedCountry.name,
                    defaultCity: activeCityDisplayName
                )
            }
        }
    }

    // MARK: - Multi-Country, City, Area & Jobs Hub Selector Bar

    private var cityAndAreaSelectorBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(AiCountryOption.allCountries) { country in
                        Button {
                            selectedCountry = country
                            let nextCity = country.cities.first?.slug ?? "dubai"
                            selectedCitySlug = nextCity
                            if country.code == "AE" {
                                session.selectedCity = nextCity
                            }
                            selectedArea = ""
                            popularAreas = AiCountryOption.defaultPopularAreas(for: nextCity)
                            Task { await bootstrapConcierge() }
                        } label: {
                            HStack {
                                Text("\(country.flag) \(country.name)")
                                if selectedCountry.code == country.code {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text("\(selectedCountry.flag) \(selectedCountry.name)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(LipslayPalette.ink)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(LipslayPalette.mute)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(LipslayPalette.surface2)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
                }

                Menu {
                    ForEach(selectedCountry.cities, id: \.slug) { city in
                        Button {
                            selectedCitySlug = city.slug
                            if selectedCountry.code == "AE" {
                                session.selectedCity = city.slug
                            }
                            selectedArea = ""
                            popularAreas = AiCountryOption.defaultPopularAreas(for: city.slug)
                            Task { await bootstrapConcierge() }
                        } label: {
                            HStack {
                                Text(city.name)
                                if selectedCitySlug == city.slug {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(LipslayPalette.coral)
                        Text("📍 \(activeCityDisplayName)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(LipslayPalette.ink)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(LipslayPalette.mute)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(LipslayPalette.surface2)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
                }

                if !effectivePopularAreas.isEmpty {
                    Menu {
                        Button("All \(activeCityDisplayName) Areas") {
                            selectedArea = ""
                            Task { await bootstrapConcierge() }
                        }
                        ForEach(effectivePopularAreas, id: \.self) { areaName in
                            Button(areaName) {
                                selectedArea = areaName
                                Task { await bootstrapConcierge() }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(selectedArea.isEmpty ? "Area: All Popular Areas" : "Area: \(selectedArea)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(selectedArea.isEmpty ? LipslayPalette.mute : LipslayPalette.navBlue)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(LipslayPalette.mute)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(LipslayPalette.surface2)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
                    }
                }

                Button {
                    showJobsHubSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "briefcase.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text("Jobs & Hiring")
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(LipslayGradients.coralCta)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(LipslayPalette.pageBg)
    }

    // MARK: - Supply-Driven Quick Service Chips & Empty-State Starter Prompt Cards

    private struct StarterPromptCard: Identifiable {
        let id: String
        let icon: String
        let title: String
        let subtitle: String
        let prompt: String
    }

    private static let starterPromptCards: [StarterPromptCard] = [
        StarterPromptCard(
            id: "o3_facial",
            icon: "sparkles",
            title: "O3+ Whitening Facial · AED 150",
            subtitle: "Includes threading & upper lips at home",
            prompt: "O3+ Whitening Facial · AED 150"
        ),
        StarterPromptCard(
            id: "bridal_makeup",
            icon: "wand.and.stars",
            title: "Bridal & Party Makeup at Home",
            subtitle: "Top-rated UAE glam artists & trials",
            prompt: "Bridal & Party Makeup at Home"
        ),
        StarterPromptCard(
            id: "ladies_spa",
            icon: "leaf.fill",
            title: "Ladies Spa & Therapeutic Massage",
            subtitle: "Relaxing 60-min home spa sessions",
            prompt: "Ladies Spa & Therapeutic Massage"
        ),
        StarterPromptCard(
            id: "hamsafar_profiles",
            icon: "heart.circle.fill",
            title: "💍 Hamsafar Matrimony Profiles",
            subtitle: "100% verified UAE & global matchmaking",
            prompt: "Show Hamsafar Matrimony Profiles"
        )
    ]

    private var starterPromptCardsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Popular Concierge Requests")
                .font(.caption.weight(.bold))
                .foregroundColor(LipslayPalette.mute)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Self.starterPromptCards) { card in
                    Button {
                        sendPrompt(card.prompt)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Image(systemName: card.icon)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(LipslayPalette.coral)
                            Text(card.title)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundColor(LipslayPalette.ink)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                            Text(card.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundColor(LipslayPalette.mute)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
                        .padding(11)
                        .background(LipslayPalette.surface2)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(LipslayPalette.border, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 4)
    }

    private var quickServiceChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(quickChips) { chip in
                    Button {
                        sendPrompt(chip.prompt)
                    } label: {
                        Text(chip.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(LipslayPalette.coral)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(LipslayPalette.coral.opacity(0.11))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Turn Row + Service Cards + Specialist Cards

    @ViewBuilder
    private func turnRowView(_ turn: ConciergeTurn) -> some View {
        VStack(alignment: turn.isUser ? .trailing : .leading, spacing: 10) {
            HStack {
                if turn.isUser { Spacer(minLength: 36) }
                VStack(alignment: turn.isUser ? .trailing : .leading, spacing: 4) {
                    Text(turn.text)
                        .font(.system(size: 14))
                        .foregroundColor(turn.isUser ? .white : LipslayPalette.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(turn.isUser ? LipslayPalette.coral : LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    if !turn.isUser {
                        Text(turn.sourceLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(LipslayPalette.mute)
                    }
                }
                if !turn.isUser { Spacer(minLength: 28) }
            }

            if !turn.services.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(turn.services) { svc in
                            aiServiceCardView(svc)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if !turn.specialists.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(turn.specialists) { sp in
                            aiSpecialistCardView(sp)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func aiServiceCardView(_ svc: AiServiceCardItem) -> some View {
        let thumbUrl = URL(string: MediaURL.resolve(svc.image.isEmpty ? "https://lipslay.ae/images/home-cats/ladies-salon.webp" : svc.image))
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                AsyncImage(url: thumbUrl) { phase in
                    switch phase {
                    case .success(let image):
                        ZStack(alignment: .topTrailing) {
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 224, height: 116)
                                .clipped()

                            // Zoom badge appears ONLY after thumbnail finishes loading (.success)
                            Image(systemName: "magnifyingglass.circle.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(.white)
                                .shadow(color: .black.opacity(0.45), radius: 3)
                                .padding(8)
                                .accessibilityHidden(true)
                        }
                    case .failure:
                        ZStack {
                            LipslayPalette.surface
                            Image(systemName: "sparkles")
                                .font(.title2)
                                .foregroundColor(LipslayPalette.subtle)
                        }
                    case .empty:
                        LipslaySkeletonRect(cornerRadius: 0)
                    @unknown default:
                        LipslayPalette.surface
                    }
                }
                .frame(width: 224, height: 116)
                .clipped()

                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.55)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                Text("⏱ \(svc.durationLabel)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.58))
                    .clipShape(Capsule())
                    .padding(8)
            }
            .frame(width: 224, height: 116)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onTapGesture {
                quickBookTarget = svc
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(svc.title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(LipslayPalette.ink)
                    .lineLimit(2, reservesSpace: true)

                // Heritage dark gold #7A5510 on light surfaces (WCAG AAA >= 4.5:1)
                Text(svc.priceFormatted)
                    .font(.system(size: 13.5, weight: .heavy))
                    .foregroundColor(LipslayPalette.offerPriceGold)

                Button {
                    quickBookTarget = svc
                } label: {
                    Text("View Included Services • Tap to view")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(LipslayPalette.navBlue)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)

                HStack(spacing: 4) {
                    Image(systemName: "person.badge.shield.checkmark.fill")
                        .font(.system(size: 10))
                        .foregroundColor(LipslayPalette.emerald)
                    Text(svc.specialistName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(LipslayPalette.mute)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)

            Button {
                quickBookTarget = svc
            } label: {
                Text("⚡ Book Now")
                    .font(.system(size: 12.5, weight: .heavy))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(LipslayGradients.coralCta)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .frame(width: 224)
        .background(LipslayPalette.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func aiSpecialistCardView(_ sp: AiSpecialistCardItem) -> some View {
        Button {
            selectedSpecialistForSheet = sp
        } label: {
            HStack(spacing: 10) {
                LipslayAsyncImage(path: sp.avatar)
                    .frame(width: 46, height: 46)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(LipslayPalette.coral.opacity(0.45), lineWidth: 1))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(sp.name)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(LipslayPalette.ink)
                            .lineLimit(1)
                        Text(String(format: "★ %.1f", sp.rating))
                            .font(.system(size: 10.5, weight: .heavy))
                            .foregroundColor(LipslayPalette.starGold)
                    }
                    Text(sp.specialty)
                        .font(.system(size: 11))
                        .foregroundColor(LipslayPalette.mute)
                        .lineLimit(1)
                    Text("View Profile & Services →")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(LipslayPalette.navBlue)
                }
            }
            .padding(10)
            .frame(width: 215, alignment: .leading)
            .background(LipslayPalette.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(LipslayPalette.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bootstrap, Reset & Query APIs

    @MainActor
    private func bootstrapConcierge() async {
        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "country", value: selectedCountry.name),
            URLQueryItem(name: "country_code", value: selectedCountry.code),
            URLQueryItem(name: "city", value: selectedCitySlug),
            URLQueryItem(name: "area", value: selectedArea),
            URLQueryItem(name: "session_id", value: aiSessionId)
        ]
        let query = comps.percentEncodedQuery ?? "country=\(selectedCountry.code)&city=\(selectedCitySlug)&session_id=\(aiSessionId)"
        guard let res = try? await api.get("/v1/ai-concierge/bootstrap?\(query)") else {
            return
        }
        let root = res.json("data").object != nil ? res.json("data") : res

        let serverSession = root.string("session_id", default: res.string("session_id"))
        if !serverSession.isEmpty {
            aiSessionId = serverSession
            UserDefaults.standard.set(serverSession, forKey: Self.sessionStorageKey)
        }

        // Parse city-scoped popular_areas
        let rawAreas = !root.jsonArray("popular_areas").isEmpty
            ? root.jsonArray("popular_areas")
            : res.jsonArray("popular_areas")
        if !rawAreas.isEmpty {
            let parsedAreas = rawAreas.compactMap { a -> String? in
                if let s = a.string, !s.isEmpty { return s }
                let nm = a.string("name", default: a.string("title", default: a.string("label")))
                return nm.isEmpty ? nil : nm
            }
            if !parsedAreas.isEmpty {
                popularAreas = parsedAreas
            }
        } else {
            popularAreas = AiCountryOption.defaultPopularAreas(for: selectedCitySlug)
        }

        // Parse supply-driven quick_chips (with canonical fallback)
        let rawChips = !root.jsonArray("quick_chips").isEmpty
            ? root.jsonArray("quick_chips")
            : res.jsonArray("quick_chips")
        if !rawChips.isEmpty {
            let parsedChips = rawChips.enumerated().compactMap { idx, c -> QuickChipItem? in
                if let s = c.string, !s.isEmpty {
                    return QuickChipItem(id: "chip_\(idx)", label: s, prompt: s)
                }
                let label = c.string("label", default: c.string("title", default: c.string("name")))
                guard !label.isEmpty else { return nil }
                let id = c.string("slug", default: c.string("id", default: "chip_\(idx)"))
                let prompt = c.string("prompt", default: c.string("query", default: label))
                return QuickChipItem(id: id, label: label, prompt: prompt)
            }
            if !parsedChips.isEmpty {
                quickChips = parsedChips
            }
        }

        let bootServices = Self.extractServices(from: root)
        if !bootServices.isEmpty {
            featuredServices = bootServices
        }
        let bootSpecialists = Self.extractSpecialists(from: root)
        let greeting = root.string("greeting", default: root.string("welcome_message"))
        if (!greeting.isEmpty || !bootServices.isEmpty || !bootSpecialists.isEmpty) && turns.count <= 1 {
            turns = [
                ConciergeTurn(
                    isUser: false,
                    text: greeting.isEmpty ? turns[0].text : greeting,
                    sourceLabel: "Lipslay AI Concierge",
                    services: bootServices,
                    specialists: bootSpecialists
                )
            ]
        }
    }

    @MainActor
    private func resetConversationSession() async {
        isResetting = true
        defer { isResetting = false }

        _ = try? await api.post("/v1/ai-concierge/reset", [
            "session_id": aiSessionId,
            "country": selectedCountry.name,
            "country_code": selectedCountry.code,
            "city": selectedCitySlug,
            "area": selectedArea
        ])

        let nextId = "ios_ai_\(UUID().uuidString.lowercased())"
        aiSessionId = nextId
        UserDefaults.standard.set(nextId, forKey: Self.sessionStorageKey)
        turns = [
            ConciergeTurn(
                isUser: false,
                text: "Session reset! ✨ Ask me about Salon, Nails, Spa, Men's Grooming, or tap a service card to book an instant time slot in \(activeCityDisplayName).",
                sourceLabel: "Lipslay AI Concierge"
            )
        ]
        await bootstrapConcierge()
    }

    private func sendPrompt(_ raw: String) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !isThinking else { return }
        promptInput = ""
        turns.append(ConciergeTurn(isUser: true, text: q, sourceLabel: "You"))
        isThinking = true

        Task {
            let reply = await queryConcierge(question: q)
            await MainActor.run {
                turns.append(reply)
                isThinking = false
            }
        }
    }

    private func queryConcierge(question: String) async -> ConciergeTurn {
        // 1. Primary endpoint: POST /v1/ai-concierge/message
        if let res = try? await api.post("/v1/ai-concierge/message", [
            "message": question,
            "session_id": aiSessionId,
            "country": selectedCountry.name,
            "country_code": selectedCountry.code,
            "city": selectedCitySlug,
            "area": selectedArea,
            "platform": "ios"
        ]) {
            let root = res.json("data").object != nil ? res.json("data") : res
            let ans = [root.string("reply"), root.string("message"), root.string("answer"), res.string("reply"), res.string("message")]
                .first(where: { !$0.isEmpty }) ?? ""
            let svcs = Self.extractServices(from: root)
            let specs = Self.extractSpecialists(from: root)
            let finalSvcs = enrichServicesIfEmpty(services: svcs, specialists: specs, question: question)
            if !ans.isEmpty || !finalSvcs.isEmpty || !specs.isEmpty {
                return ConciergeTurn(
                    isUser: false,
                    text: ans.isEmpty ? "Here are the best matching services and verified specialists available in \(activeCityDisplayName):" : ans,
                    sourceLabel: "Lipslay AI Concierge",
                    services: finalSvcs,
                    specialists: specs
                )
            }
        }

        // 2. Fallback 1: GET /v1/ai-concierge/search?q=...&country=...&city=...&area=...
        var searchComps = URLComponents()
        searchComps.queryItems = [
            URLQueryItem(name: "q", value: question),
            URLQueryItem(name: "country", value: selectedCountry.name),
            URLQueryItem(name: "city", value: selectedCitySlug),
            URLQueryItem(name: "area", value: selectedArea)
        ]
        let searchQuery = searchComps.percentEncodedQuery ?? ""
        if let searchRes = try? await api.get("/v1/ai-concierge/search?\(searchQuery)") {
            let root = searchRes.json("data").object != nil ? searchRes.json("data") : searchRes
            let ans = [root.string("reply"), root.string("summary"), root.string("message"), searchRes.string("reply")]
                .first(where: { !$0.isEmpty }) ?? ""
            let svcs = Self.extractServices(from: root)
            let specs = Self.extractSpecialists(from: root)
            let finalSvcs = enrichServicesIfEmpty(services: svcs, specialists: specs, question: question)
            if !ans.isEmpty || !finalSvcs.isEmpty || !specs.isEmpty {
                return ConciergeTurn(
                    isUser: false,
                    text: ans.isEmpty ? "Found \(finalSvcs.count) matching service(s) for \"\(question)\":" : ans,
                    sourceLabel: "Lipslay AI Search",
                    services: finalSvcs,
                    specialists: specs
                )
            }
        }

        // 3. Fallback 2: POST /v1/ai-concierge/ask
        if let askRes = try? await api.post("/v1/ai-concierge/ask", [
            "message": question,
            "question": question,
            "session_id": aiSessionId,
            "country": selectedCountry.name,
            "country_code": selectedCountry.code,
            "city": selectedCitySlug,
            "area": selectedArea,
            "channel": "ios_customer"
        ]) {
            let root = askRes.json("data").object != nil ? askRes.json("data") : askRes
            let ans = [root.string("reply"), root.string("answer"), root.string("message"), askRes.string("reply"), askRes.string("answer")]
                .first(where: { !$0.isEmpty }) ?? ""
            let svcs = Self.extractServices(from: root)
            let specs = Self.extractSpecialists(from: root)
            let finalSvcs = enrichServicesIfEmpty(services: svcs, specialists: specs, question: question)
            if !ans.isEmpty || !finalSvcs.isEmpty || !specs.isEmpty {
                return ConciergeTurn(
                    isUser: false,
                    text: ans.isEmpty ? "Here is what I found for you:" : ans,
                    sourceLabel: "Lipslay AI Concierge",
                    services: finalSvcs,
                    specialists: specs
                )
            }
        }

        let fallbackSvcs = enrichServicesIfEmpty(services: [], specialists: [], question: question)
        return ConciergeTurn(
            isUser: false,
            text: "Our verified specialists cover \(activeCityDisplayName) (\(selectedCountry.name)) with GIFT50 12.5% Gift Wallet savings. Try tapping one of the Quick Service Chips above to browse instant bookable slots!",
            sourceLabel: "Lipslay Concierge",
            services: fallbackSvcs
        )
    }

    private func enrichServicesIfEmpty(
        services: [AiServiceCardItem],
        specialists: [AiSpecialistCardItem],
        question: String
    ) -> [AiServiceCardItem] {
        guard services.isEmpty && specialists.isEmpty && !featuredServices.isEmpty else {
            return services
        }
        let qLow = question.lowercased()
        let matched: [AiServiceCardItem]
        if qLow.contains("220") || qLow.contains("17 service") || qLow.contains("mega") {
            matched = featuredServices.filter {
                Int($0.price) == 220 || $0.title.localizedCaseInsensitiveContains("17") || $0.title.localizedCaseInsensitiveContains("mega")
            }
        } else if qLow.contains("o3") || qLow.contains("facial") || qLow.contains("150") || qLow.contains("149") {
            matched = featuredServices.filter {
                $0.title.localizedCaseInsensitiveContains("o3") || $0.title.localizedCaseInsensitiveContains("facial")
            }
        } else if qLow.contains("massage") || qLow.contains("spa") {
            matched = featuredServices.filter {
                $0.title.localizedCaseInsensitiveContains("massage") || $0.title.localizedCaseInsensitiveContains("spa")
            }
        } else if qLow.contains("mani") || qLow.contains("pedi") || qLow.contains("nail") {
            matched = featuredServices.filter {
                $0.title.localizedCaseInsensitiveContains("mani") || $0.title.localizedCaseInsensitiveContains("pedi") || $0.title.localizedCaseInsensitiveContains("nail")
            }
        } else if qLow.contains("men") || qLow.contains("beard") || qLow.contains("groom") {
            matched = featuredServices.filter {
                $0.title.localizedCaseInsensitiveContains("men") || $0.title.localizedCaseInsensitiveContains("groom")
            }
        } else if qLow.contains("salon") || qLow.contains("book") || qLow.contains("package") || qLow.contains("offer") {
            matched = Array(featuredServices.prefix(3))
        } else {
            matched = []
        }
        return Array(matched.prefix(3))
    }

    private static func extractServices(from root: LipslayJSON) -> [AiServiceCardItem] {
        let candidates = [
            root.jsonArray("services"),
            root.jsonArray("recommended_services"),
            root.jsonArray("items")
        ].first(where: { !$0.isEmpty }) ?? []
        return candidates.enumerated().compactMap { idx, item in
            AiServiceCardItem.from(item, index: idx)
        }
    }

    private static func extractSpecialists(from root: LipslayJSON) -> [AiSpecialistCardItem] {
        let candidates = [
            root.jsonArray("specialists"),
            root.jsonArray("experts"),
            root.jsonArray("staff")
        ].first(where: { !$0.isEmpty }) ?? []
        return candidates.enumerated().compactMap { idx, item in
            AiSpecialistCardItem.from(item, index: idx)
        }
    }
}

// MARK: - 1-Tap AI Quick Slot Booking Sheet (`AiQuickSlotBookingSheet`)

struct AiQuickSlotBookingSheet: View {
    let service: LipslayAiConciergeSheet.AiServiceCardItem
    let onBooked: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var wallet = AppEnvironment.shared.wallet

    @State private var availableDates: [String] = Self.buildDubaiDates()
    @State private var selectedDate: String = ""
    @State private var slots: [String] = []
    @State private var selectedSlot: String = ""
    @State private var isLoadingSlots = false
    @State private var didAutoSwitchTomorrow = false

    @State private var contactPhone: String = SessionStore.shared.phone
    @State private var areaInput: String = ""
    @State private var buildingInput: String = ""
    @State private var paymentMethod: String = "cod" // "cod", "wallet", "stripe"

    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var showUniversalCheckout = false
    @State private var showLoginSheet = false

    private let api = AppEnvironment.shared.api
    private let transportFee: Double = 20.0

    private var totalAmount: Double {
        max(0, service.price + transportFee)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Service Header Summary
                    HStack(spacing: 12) {
                        LipslayAsyncImage(path: service.image.isEmpty ? "https://lipslay.ae/images/home-cats/ladies-salon.webp" : service.image)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(service.title)
                                .font(.titleSmall)
                                .foregroundColor(LipslayPalette.ink)
                                .lineLimit(2)
                            Text("👩‍🎨 \(service.specialistName) • \(service.durationLabel)")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                            Text("\(service.priceFormatted) + AED \(Int(transportFee)) doorstep visit")
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.offerPriceGold)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                    if didAutoSwitchTomorrow {
                        HStack(spacing: 6) {
                            Image(systemName: "moon.stars.fill")
                                .foregroundColor(LipslayPalette.amber)
                            Text("Late evening in UAE — automatically showing tomorrow's earliest slots.")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.ink)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LipslayPalette.amber.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                    }

                    // Date Strip
                    Text("1. Select Date (Asia/Dubai)")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(availableDates, id: \.self) { dt in
                                let active = selectedDate == dt
                                Button {
                                    selectedDate = dt
                                    selectedSlot = ""
                                    Task { await loadSlots(allowAutoTomorrowFallback: false) }
                                } label: {
                                    Text(dt)
                                        .font(.labelLarge)
                                        .foregroundColor(active ? .white : LipslayPalette.ink)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 9)
                                        .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Live Slots Grid
                    HStack {
                        Text("2. Pick Live Time Slot")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                        Spacer()
                        if isLoadingSlots { ProgressView().scaleEffect(0.8) }
                    }

                    if isLoadingSlots && slots.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Loading live specialist slots in Asia/Dubai…")
                                .font(.bodySmall)
                                .foregroundColor(LipslayPalette.mute)
                        }
                        .padding(.vertical, 8)
                    } else if slots.isEmpty {
                        Text("No open slots remaining on \(selectedDate). Please choose another date above.")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.amber)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(Array(slots.prefix(26)), id: \.self) { slot in
                                let active = selectedSlot == slot
                                Button {
                                    selectedSlot = slot
                                    errorMessage = nil
                                } label: {
                                    Text(slot)
                                        .font(.labelLarge)
                                        .foregroundColor(active ? .white : LipslayPalette.ink)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Doorstep Quick Address & Phone
                    Text("3. Doorstep Area & Contact")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    TextField("UAE Mobile (+971…)", text: $contactPhone)
                        .keyboardType(.phonePad)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                    TextField("Area / Community (e.g. Dubai Marina, JVC, Al Majaz)", text: $areaInput)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                    TextField("Building / Villa & Flat No. (optional)", text: $buildingInput)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                    // Payment Method
                    Text("4. Payment Method")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)

                    quickPayRow(
                        id: "cod",
                        title: "💵 Cash / After Service",
                        subtitle: "Pay specialist upon doorstep completion"
                    )
                    quickPayRow(
                        id: "wallet",
                        title: "💳 Lipslay Wallet (AED \(String(format: "%.2f", wallet.balance)))",
                        subtitle: wallet.promoBalanceAed > 0
                            ? "Includes 🎁 AED \(Money.format(wallet.promoBalanceAed)) Gift Wallet perks"
                            : "Instant 1-tap prepaid wallet checkout"
                    )
                    quickPayRow(
                        id: "stripe",
                        title: "💳 Card / Live Stripe 3DS",
                        subtitle: "Pay securely with Visa, Mastercard or Saved Card"
                    )

                    if let err = errorMessage {
                        Text(err)
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.danger)
                    }

                    LipslayPrimaryButton(
                        title: "⚡ Confirm Booking (AED \(Money.format(totalAmount)))",
                        icon: "bolt.fill",
                        enabled: !selectedSlot.isEmpty && !isSubmitting,
                        busy: isSubmitting
                    ) {
                        Task { await confirmQuickBooking() }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("⚡ 1-Tap Quick Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                let dubaiNow = Self.dubaiCurrentDateAndMinutes()
                // Auto-switch to tomorrow if late evening in Asia/Dubai (>= 21:15)
                if dubaiNow.minutesSinceMidnight + 45 >= 22 * 60 && availableDates.count > 1 {
                    selectedDate = availableDates[1]
                    didAutoSwitchTomorrow = true
                } else {
                    selectedDate = availableDates.first ?? dubaiNow.todayStr
                }
                if contactPhone.isEmpty { contactPhone = session.phone }
                if session.isLoggedIn {
                    await wallet.fetchBalance()
                    await prefillDefaultAddress()
                }
                await loadSlots(allowAutoTomorrowFallback: true)
            }
            .sheet(isPresented: $showUniversalCheckout) {
                UniversalCheckoutSheet(
                    title: service.title,
                    subtitle: "\(selectedDate) • \(selectedSlot)",
                    totalAmount: totalAmount,
                    currency: wallet.currency,
                    purpose: "ai_messenger_quick_book",
                    allowWalletDirect: true,
                    onSuccess: { completion in
                        Task {
                            await submitCartAndCheckout(
                                method: completion.backendPaymentMethod,
                                paymentIntentId: completion.paymentIntentId,
                                sessionId: completion.sessionId,
                                paymentMethodId: completion.paymentMethodId
                            )
                        }
                    }
                )
            }
            .sheet(isPresented: $showLoginSheet) {
                LoginView(vm: AppEnvironment.shared.auth) {
                    showLoginSheet = false
                    if contactPhone.isEmpty { contactPhone = session.phone }
                    Task {
                        await wallet.fetchBalance()
                        await prefillDefaultAddress()
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func quickPayRow(id: String, title: String, subtitle: String) -> some View {
        let active = paymentMethod == id
        return Button {
            paymentMethod = id
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(LipslayPalette.mute)
                }
                Spacer()
                Image(systemName: active ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(active ? LipslayPalette.coral : LipslayPalette.subtle)
            }
            .padding(12)
            .background(LipslayPalette.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(active ? LipslayPalette.coral : LipslayPalette.border, lineWidth: active ? 1.5 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @MainActor
    private func prefillDefaultAddress() async {
        guard areaInput.isEmpty, let res = try? await api.get("/account/addresses") else { return }
        let list = res.jsonArray("addresses").isEmpty ? res.jsonArray("data") : res.jsonArray("addresses")
        guard let def = list.first(where: { $0.bool("is_default") }) ?? list.first else { return }
        let area = def.string("area").isEmpty ? def.string("district") : def.string("area")
        if !area.isEmpty { areaInput = area }
        let bldg = [def.string("building"), def.string("flat_villa")].filter { !$0.isEmpty }.joined(separator: ", ")
        if !bldg.isEmpty && buildingInput.isEmpty { buildingInput = bldg }
    }

    @MainActor
    private func loadSlots(allowAutoTomorrowFallback: Bool) async {
        isLoadingSlots = true
        defer { isLoadingSlots = false }

        var comps = URLComponents()
        var qItems = [
            URLQueryItem(name: "date", value: selectedDate),
            URLQueryItem(name: "total_duration", value: "\(service.durationMinutes)"),
            URLQueryItem(name: "service_ids", value: "\(service.id)"),
            URLQueryItem(name: "timezone", value: "Asia/Dubai")
        ]
        if service.specialistId > 0 {
            qItems.append(URLQueryItem(name: "expert_id", value: "\(service.specialistId)"))
        }
        comps.queryItems = qItems
        let qStr = comps.percentEncodedQuery ?? "date=\(selectedDate)&service_ids=\(service.id)&timezone=Asia/Dubai"

        let paths = [
            "/v1/mobile/booking/slots?\(qStr)",
            "/booking/available-slots?\(qStr)"
        ]

        var rawParsed: [String] = []
        for p in paths {
            if let obj = try? await api.get(p) {
                rawParsed = Self.extractSlots(from: obj)
                if !rawParsed.isEmpty { break }
            }
        }

        // Filter out past same-day slots (+45m buffer in Asia/Dubai)
        let dubai = Self.dubaiCurrentDateAndMinutes()
        let filtered: [String]
        if selectedDate == dubai.todayStr {
            let cutoff = dubai.minutesSinceMidnight + 45
            filtered = rawParsed.filter { slot in
                guard let mins = Self.parseSlotStartMinutes(slot) else { return true }
                return mins >= cutoff
            }
        } else {
            filtered = rawParsed
        }

        // Prioritize realistic UAE salon daytime hours (09:00 - 22:00) so Tomorrow never opens at 00:00 midnight
        let daytime = filtered.filter { slot in
            guard let mins = Self.parseSlotStartMinutes(slot) else { return true }
            return mins >= (9 * 60) && mins <= (22 * 60)
        }
        let preferredSlots = daytime.isEmpty ? filtered : daytime

        if preferredSlots.isEmpty && allowAutoTomorrowFallback && selectedDate == dubai.todayStr && availableDates.count > 1 {
            selectedDate = availableDates[1]
            didAutoSwitchTomorrow = true
            await loadSlots(allowAutoTomorrowFallback: false)
            return
        }

        slots = preferredSlots
        if selectedSlot.isEmpty || !preferredSlots.contains(selectedSlot) {
            selectedSlot = preferredSlots.first(where: {
                $0.contains("10:00") || $0.contains("11:00") || $0.contains("4:00") || $0.contains("16:00")
            }) ?? preferredSlots.first ?? ""
        }
    }

    @MainActor
    private func confirmQuickBooking() async {
        guard !selectedSlot.isEmpty else {
            errorMessage = "Please select an available time slot."
            return
        }
        guard let cleanPhone = LipslayBookingStaffDirectory.normalizedBookingPhone(contactPhone) else {
            errorMessage = "Please enter a valid mobile number (e.g. +971 50 XXX XXXX)."
            return
        }
        contactPhone = cleanPhone
        guard !LipslayBookingStaffDirectory.containsEmailLikeAddress(areaInput),
              !LipslayBookingStaffDirectory.containsEmailLikeAddress(buildingInput) else {
            errorMessage = "Please enter your actual Area / Building address (not an email address)."
            return
        }

        if paymentMethod == "stripe" {
            showUniversalCheckout = true
            return
        }
        if paymentMethod == "wallet" {
            guard session.isLoggedIn else {
                showLoginSheet = true
                return
            }
            await wallet.fetchBalance()
            if wallet.balance < totalAmount {
                showUniversalCheckout = true
                return
            }
        }

        await submitCartAndCheckout(
            method: paymentMethod,
            paymentIntentId: nil,
            sessionId: nil,
            paymentMethodId: nil
        )
    }

    @MainActor
    private func submitCartAndCheckout(
        method: String,
        paymentIntentId: String?,
        sessionId: String?,
        paymentMethodId: String?
    ) async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        let isPackage = LipslayBookingStaffDirectory.isLipslayPackageBooking(
            serviceNames: [service.title],
            initialExpertId: service.specialistId
        )
        let resolvedExpertId: Int = {
            if service.specialistId > 0 {
                let norm = LipslayBookingStaffDirectory.normalizeToUserId(service.specialistId)
                if !isPackage || LipslayBookingStaffDirectory.isOfficialPackageSpecialist(norm) {
                    return norm
                }
            }
            return LipslayBookingStaffDirectory.preferredSpecialist(
                for: [service.title],
                currentExpertId: service.specialistId
            ).userId
        }()

        let lineItem: [String: Any] = [
            "service_id": service.id,
            "id": service.id,
            "service_name": service.title,
            "name": service.title,
            "qty": 1,
            "quantity": 1,
            "unit_price": service.price,
            "price": service.price,
            "duration_minutes": service.durationMinutes,
            "duration": service.durationMinutes,
            "preferred_staff_id": resolvedExpertId
        ]

        let startsAt = LipslayBookingStaffDirectory.extractSlotStartTime(selectedSlot)
        let resolvedArea = areaInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? session.selectedCityDisplayName
            : areaInput.trimmingCharacters(in: .whitespacesAndNewlines)

        var resolvedCartId = -1
        if let cartRes = try? await api.post("/v1/mobile/booking/cart", [
            "expert_id": resolvedExpertId,
            "staff_id": resolvedExpertId,
            "scheduled_date": selectedDate,
            "date": selectedDate,
            "starts_at": startsAt,
            "time_slot_value": selectedSlot,
            "time_slot": selectedSlot,
            "city": session.selectedCityDisplayName,
            "area": resolvedArea,
            "currency": "AED",
            "items": [lineItem],
            "timezone": "Asia/Dubai",
            "source": "ai_messenger_quick_book"
        ]) {
            let cid = cartRes.json("cart").int("id", default: cartRes.int("cart_id", default: -1))
            if cid > 0 { resolvedCartId = cid }
        }

        let normalizedPhone = LipslayBookingStaffDirectory.normalizedBookingPhone(contactPhone)
            ?? contactPhone.trimmingCharacters(in: .whitespacesAndNewlines)

        var checkoutBody: [String: Any] = [
            "services": [lineItem],
            "items": [lineItem],
            "service_ids": [service.id],
            "total_duration": service.durationMinutes,
            "timezone": "Asia/Dubai",
            "date": selectedDate,
            "booking_date": selectedDate,
            "scheduled_date": selectedDate,
            "starts_at": startsAt,
            "time_slot_value": selectedSlot,
            "time_slot": selectedSlot,
            "slot": selectedSlot,
            "phone": normalizedPhone,
            "number": normalizedPhone,
            "whatsapp": normalizedPhone,
            "city": session.selectedCityDisplayName,
            "area": resolvedArea,
            "district": resolvedArea,
            "building": buildingInput.trimmingCharacters(in: .whitespacesAndNewlines),
            "buildingName": buildingInput.trimmingCharacters(in: .whitespacesAndNewlines),
            "payment_method": method,
            "transport_fee": transportFee,
            "expert_id": resolvedExpertId,
            "staff_id": resolvedExpertId,
            "service_staff_id": resolvedExpertId,
            "source": "ai_messenger_quick_book"
        ]
        if resolvedCartId > 0 {
            checkoutBody["cart_id"] = resolvedCartId
        }
        if let pi = paymentIntentId, !pi.isEmpty {
            checkoutBody["payment_intent_id"] = pi
            checkoutBody["stripe_payment_intent_id"] = pi
        }
        if let sid = sessionId, !sid.isEmpty {
            checkoutBody["stripe_session_id"] = sid
        }
        if let pm = paymentMethodId, !pm.isEmpty {
            checkoutBody["payment_method_id"] = pm
        }

        do {
            let res: LipslayJSON
            do {
                res = try await api.postOnce("/v1/mobile/booking/checkout", checkoutBody)
            } catch let apiErr as ApiError where apiErr.code == 404 && resolvedCartId > 0 {
                var retryBody = checkoutBody
                retryBody.removeValue(forKey: "cart_id")
                res = try await api.postOnce("/v1/mobile/booking/checkout", retryBody)
            }

            let guestToken = res.string("guest_auth_token").trimmingCharacters(in: .whitespacesAndNewlines)
            if !guestToken.isEmpty && guestToken.lowercased() != "null" && !session.isLoggedIn {
                let gUser = res.json("guest_user")
                session.save(
                    token: guestToken,
                    userId: gUser.int("id"),
                    name: gUser.string("name", default: "Lipslay Guest"),
                    email: gUser.string("email"),
                    phone: gUser.string("phone", default: normalizedPhone),
                    role: "Customer"
                )
            }

            let code = Booking.collectCodes(from: res).first ?? ""
            await wallet.fetchBalance()
            await AppEnvironment.shared.bookings.load()
            dismiss()
            onBooked(code)
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    // MARK: - Slot & Timezone Helpers (`Asia/Dubai`)

    private static func dubaiTimeZone() -> TimeZone {
        TimeZone(identifier: "Asia/Dubai") ?? .current
    }

    private static func buildDubaiDates() -> [String] {
        let tz = dubaiTimeZone()
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.timeZone = tz
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let now = Date()
        return (0..<14).compactMap { offset in
            cal.date(byAdding: .day, value: offset, to: now).map { fmt.string(from: $0) }
        }
    }

    private static func dubaiCurrentDateAndMinutes() -> (todayStr: String, minutesSinceMidnight: Int) {
        let tz = dubaiTimeZone()
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.timeZone = tz
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let now = Date()
        let comps = cal.dateComponents([.hour, .minute], from: now)
        let mins = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return (fmt.string(from: now), mins)
    }

    static func parseSlotStartMinutes(_ rawSlot: String) -> Int? {
        let firstPart = rawSlot
            .components(separatedBy: "–").first?
            .components(separatedBy: "-").first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? rawSlot
        let upper = firstPart.uppercased()
        let isPM = upper.contains("PM")
        let isAM = upper.contains("AM")
        let timeClean = upper
            .replacingOccurrences(of: "AM", with: "")
            .replacingOccurrences(of: "PM", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = timeClean.components(separatedBy: ":")
        guard let hRaw = parts.first, var hour = Int(hRaw.trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        let minute = parts.count > 1 ? (Int(parts[1].prefix(2)) ?? 0) : 0
        if isPM && hour < 12 { hour += 12 }
        if isAM && hour == 12 { hour = 0 }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    private static func extractSlots(from obj: LipslayJSON) -> [String] {
        var out: [String] = []
        let d = obj.json("data")
        for arr in [obj.jsonArray("slots"), d.jsonArray("slots"), obj.jsonArray("available_slots"), d.jsonArray("available_slots")] {
            for s in arr {
                if s.value("available").raw != nil && !s.bool("available", default: true) { continue }
                if let str = s.string, !str.isEmpty {
                    out.append(str)
                    continue
                }
                let lbl = !s.string("label").isEmpty
                    ? s.string("label")
                    : (!s.string("time").isEmpty ? s.string("time") : "\(s.string("time_start")) – \(s.string("time_end"))")
                if !lbl.trimmingCharacters(in: CharacterSet(charactersIn: " –-")).isEmpty {
                    out.append(lbl)
                }
            }
        }
        return Array(NSOrderedSet(array: out)) as? [String] ?? out
    }
}

// MARK: - Jobs & Staff Hub (`CustomerAiJobsAndStaffHubSheet` — Zero Dummy Data per LOCK-19)

struct CustomerAiJobsAndStaffHubSheet: View {
    let defaultCountry: String
    let defaultCity: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = SessionStore.shared

    struct JobRoleItem: Identifiable {
        let id: String
        let title: String
        let salonName: String
        let city: String
        let salaryRange: String
        let description: String

        static func from(_ json: LipslayJSON, index: Int) -> JobRoleItem? {
            let title = [json.string("role_title"), json.string("title"), json.string("position")]
                .first(where: { !$0.isEmpty }) ?? ""
            guard !title.isEmpty else { return nil }
            let id = json.string("id").isEmpty ? "role_\(index)" : json.string("id")
            let salon = [json.string("salon_name"), json.string("agency_name"), json.string("company")]
                .first(where: { !$0.isEmpty }) ?? "Verified Salon Partner"
            let city = json.string("city", default: "Dubai")
            let salary = json.string("salary_range", default: json.string("salary"))
            let desc = json.string("description", default: json.string("summary"))
            return JobRoleItem(
                id: id,
                title: title,
                salonName: salon,
                city: city,
                salaryRange: salary,
                description: desc
            )
        }
    }

    struct CandidateListingItem: Identifiable {
        let id: String
        let fullName: String
        let specialty: String
        let city: String
        let experienceYears: String

        static func from(_ json: LipslayJSON, index: Int) -> CandidateListingItem? {
            let name = [json.string("full_name"), json.string("name")]
                .first(where: { !$0.isEmpty }) ?? ""
            let specialty = [json.string("specialty"), json.string("role"), json.string("title")]
                .first(where: { !$0.isEmpty }) ?? ""
            guard !name.isEmpty || !specialty.isEmpty else { return nil }
            let id = json.string("id").isEmpty ? "cand_\(index)" : json.string("id")
            let city = json.string("city", default: "Dubai")
            let exp = json.string("experience_years", default: json.string("experience"))
            return CandidateListingItem(
                id: id,
                fullName: name.isEmpty ? "Specialist Candidate" : name,
                specialty: specialty.isEmpty ? "Beauty & Wellness Specialist" : specialty,
                city: city,
                experienceYears: exp
            )
        }
    }

    @State private var selectedTab: Int = 0 // 0 = Open Roles & Quick Apply, 1 = Hire / Post Salon Role
    @State private var openRoles: [JobRoleItem] = []
    @State private var candidates: [CandidateListingItem] = []
    @State private var isLoadingHub: Bool = false

    // Tab 1: Quick Apply Form
    @State private var selectedRoleId: String = ""
    @State private var applyFullName: String = SessionStore.shared.name
    @State private var applyPhone: String = SessionStore.shared.phone
    @State private var applySpecialty: String = ""
    @State private var applyCity: String = ""
    @State private var applyExperienceYears: String = ""
    @State private var isSubmittingApply: Bool = false
    @State private var applyFeedback: String?
    @State private var applyError: String?

    // Tab 2: Post Salon Role Form
    @State private var postRoleTitle: String = ""
    @State private var postSalonName: String = ""
    @State private var postCity: String = ""
    @State private var postSalaryRange: String = ""
    @State private var postDescription: String = ""
    @State private var isSubmittingPost: Bool = false
    @State private var postFeedback: String?
    @State private var postError: String?

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Jobs Hub Mode", selection: $selectedTab) {
                    Text("Open Roles & Quick Apply").tag(0)
                    Text("Hire / Post Salon Role").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if selectedTab == 0 {
                            openRolesAndQuickApplyTab
                        } else {
                            hireAndPostRoleTab
                        }
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("💼 Jobs & Staff Hub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if isLoadingHub {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Button {
                            Task { await loadJobsHub() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .foregroundColor(LipslayPalette.coral)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                if applyCity.isEmpty { applyCity = defaultCity }
                if postCity.isEmpty { postCity = defaultCity }
                if applyFullName.isEmpty { applyFullName = session.name }
                if applyPhone.isEmpty { applyPhone = session.phone }
                await loadJobsHub()
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private var openRolesAndQuickApplyTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Open Salon & Spa Roles")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                if !openRoles.isEmpty {
                    Text("\(openRoles.count) Live")
                        .font(.caption.weight(.bold))
                        .foregroundColor(LipslayPalette.emerald)
                }
            }

            if isLoadingHub && openRoles.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading live roles…")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            } else if openRoles.isEmpty {
                LipslayEmptyState(
                    icon: "briefcase",
                    title: "No open roles listed right now",
                    subtitle: "Submit your Quick Apply profile below so verified salons and spas in \(defaultCity) can reach out directly."
                )
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            } else {
                ForEach(openRoles) { role in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(role.title)
                                    .font(.titleSmall.weight(.bold))
                                    .foregroundColor(LipslayPalette.ink)
                                Text("\(role.salonName) • \(role.city)")
                                    .font(.caption)
                                    .foregroundColor(LipslayPalette.mute)
                            }
                            Spacer()
                            if !role.salaryRange.isEmpty {
                                Text(role.salaryRange)
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(LipslayPalette.emerald)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(LipslayPalette.emerald.opacity(0.14))
                                    .clipShape(Capsule())
                            }
                        }
                        if !role.description.isEmpty {
                            Text(role.description)
                                .font(.bodySmall)
                                .foregroundColor(LipslayPalette.body)
                                .lineLimit(3)
                        }
                        Button {
                            selectedRoleId = role.id
                            applySpecialty = role.title
                            applyCity = role.city
                            applyFeedback = nil
                            applyError = nil
                        } label: {
                            Text(selectedRoleId == role.id ? "✓ Selected for Quick Apply" : "Select Role to Apply")
                                .font(.caption.weight(.bold))
                                .foregroundColor(selectedRoleId == role.id ? .white : LipslayPalette.coral)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(selectedRoleId == role.id ? LipslayPalette.emerald : LipslayPalette.coral.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .background(LipslayPalette.surface2)
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .stroke(selectedRoleId == role.id ? LipslayPalette.emerald : LipslayPalette.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
            }

            // Quick Apply Form
            VStack(alignment: .leading, spacing: 10) {
                Text("Quick Apply")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)

                hubTextField("Full Name", text: $applyFullName)
                hubTextField("Phone / WhatsApp Number", text: $applyPhone, keyboard: .phonePad)
                hubTextField("Specialty (e.g. Hair Stylist, Nail Tech, Spa Therapist)", text: $applySpecialty)
                hubTextField("City", text: $applyCity)
                hubTextField("Experience (Years)", text: $applyExperienceYears, keyboard: .numberPad)

                if let err = applyError {
                    Text(err)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LipslayPalette.danger)
                }
                if let msg = applyFeedback {
                    Text(msg)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LipslayPalette.emerald)
                }

                LipslayPrimaryButton(
                    title: "Submit Quick Application",
                    icon: "paperplane.fill",
                    enabled: !applyFullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && !applyPhone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && !applySpecialty.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && !isSubmittingApply,
                    busy: isSubmittingApply
                ) {
                    Task { await submitQuickApply() }
                }
            }
            .padding(14)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
    }

    @ViewBuilder
    private var hireAndPostRoleTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Post a Salon / Spa Role")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)

                hubTextField("Role Title (e.g. Senior Nail Artist)", text: $postRoleTitle)
                hubTextField("Salon / Agency Name", text: $postSalonName)
                hubTextField("City", text: $postCity)
                hubTextField("Salary Range (e.g. AED 4,000 – 6,500 + Commission)", text: $postSalaryRange)

                TextField("Role Description & Requirements", text: $postDescription, axis: .vertical)
                    .lineLimit(3...6)
                    .padding(12)
                    .background(LipslayPalette.pageBg)
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            .stroke(LipslayPalette.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))

                if let err = postError {
                    Text(err)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LipslayPalette.danger)
                }
                if let msg = postFeedback {
                    Text(msg)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LipslayPalette.emerald)
                }

                LipslayPrimaryButton(
                    title: "Publish Salon Role",
                    icon: "megaphone.fill",
                    enabled: !postRoleTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && !postSalonName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && !postCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && !isSubmittingPost,
                    busy: isSubmittingPost
                ) {
                    Task { await submitPostRole() }
                }
            }
            .padding(14)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

            Text("Candidate Profiles")
                .font(.titleMedium)
                .foregroundColor(LipslayPalette.ink)

            if candidates.isEmpty {
                LipslayEmptyState(
                    icon: "person.2",
                    title: "No candidate listings yet",
                    subtitle: "Post a role above and verified specialists will appear here once matched."
                )
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            } else {
                ForEach(candidates) { cand in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(LipslayPalette.coral.opacity(0.15))
                            .frame(width: 40, height: 40)
                            .overlay(
                                Text(String(cand.fullName.prefix(1)).uppercased())
                                    .font(.titleSmall.weight(.bold))
                                    .foregroundColor(LipslayPalette.coral)
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cand.fullName)
                                .font(.titleSmall.weight(.semibold))
                                .foregroundColor(LipslayPalette.ink)
                            Text("\(cand.specialty) • \(cand.city)")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }
                        Spacer()
                        if !cand.experienceYears.isEmpty {
                            Text("\(cand.experienceYears) yrs")
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.navBlue)
                        }
                    }
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
            }
        }
    }

    private func hubTextField(_ placeholder: String, text: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        TextField(placeholder, text: text)
            .keyboardType(keyboard)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(LipslayPalette.pageBg)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    .stroke(LipslayPalette.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
    }

    @MainActor
    private func loadJobsHub() async {
        isLoadingHub = true
        defer { isLoadingHub = false }

        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "country", value: defaultCountry),
            URLQueryItem(name: "city", value: defaultCity)
        ]
        let query = comps.percentEncodedQuery ?? ""
        guard let res = try? await api.get("/v1/ai-concierge/jobs-hub?\(query)") else {
            openRoles = []
            candidates = []
            return
        }
        let root = res.json("data").object != nil ? res.json("data") : res

        let rawRoles = [
            root.jsonArray("open_roles"),
            root.jsonArray("roles"),
            root.jsonArray("jobs"),
            res.jsonArray("open_roles"),
            res.jsonArray("jobs")
        ].first(where: { !$0.isEmpty }) ?? []
        openRoles = rawRoles.enumerated().compactMap { idx, item in
            JobRoleItem.from(item, index: idx)
        }

        let rawCandidates = [
            root.jsonArray("candidates"),
            root.jsonArray("staff_listings"),
            root.jsonArray("applicants"),
            res.jsonArray("candidates")
        ].first(where: { !$0.isEmpty }) ?? []
        candidates = rawCandidates.enumerated().compactMap { idx, item in
            CandidateListingItem.from(item, index: idx)
        }
    }

    @MainActor
    private func submitQuickApply() async {
        isSubmittingApply = true
        applyError = nil
        applyFeedback = nil
        defer { isSubmittingApply = false }

        var body: [String: Any] = [
            "full_name": applyFullName.trimmingCharacters(in: .whitespacesAndNewlines),
            "phone": applyPhone.trimmingCharacters(in: .whitespacesAndNewlines),
            "specialty": applySpecialty.trimmingCharacters(in: .whitespacesAndNewlines),
            "city": applyCity.trimmingCharacters(in: .whitespacesAndNewlines),
            "experience_years": Int(applyExperienceYears.filter { $0.isNumber }) ?? 0,
            "country": defaultCountry,
            "platform": "ios"
        ]
        if !selectedRoleId.isEmpty {
            body["role_id"] = selectedRoleId
        }

        do {
            let res = try await api.post("/v1/ai-concierge/jobs-apply", body)
            let msg = res.string("message").isEmpty
                ? "Application submitted! Verified salon partners will contact you soon."
                : res.string("message")
            applyFeedback = msg
            selectedRoleId = ""
            applySpecialty = ""
            applyExperienceYears = ""
            await loadJobsHub()
        } catch {
            applyError = (error as? ApiError)?.message ?? "Unable to submit application right now."
        }
    }

    @MainActor
    private func submitPostRole() async {
        isSubmittingPost = true
        postError = nil
        postFeedback = nil
        defer { isSubmittingPost = false }

        let body: [String: Any] = [
            "role_title": postRoleTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            "salon_name": postSalonName.trimmingCharacters(in: .whitespacesAndNewlines),
            "city": postCity.trimmingCharacters(in: .whitespacesAndNewlines),
            "salary_range": postSalaryRange.trimmingCharacters(in: .whitespacesAndNewlines),
            "description": postDescription.trimmingCharacters(in: .whitespacesAndNewlines),
            "country": defaultCountry,
            "platform": "ios"
        ]

        do {
            let res = try await api.post("/v1/ai-concierge/jobs-post", body)
            let msg = res.string("message").isEmpty
                ? "Salon role posted! Candidates can now view and apply."
                : res.string("message")
            postFeedback = msg
            postRoleTitle = ""
            postSalonName = ""
            postSalaryRange = ""
            postDescription = ""
            await loadJobsHub()
        } catch {
            postError = (error as? ApiError)?.message ?? "Unable to post salon role right now."
        }
    }
}
