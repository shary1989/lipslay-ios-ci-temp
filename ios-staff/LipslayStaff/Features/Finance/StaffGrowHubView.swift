import SwiftUI
import AuthenticationServices
import SafariServices
import UIKit

// MARK: - Full Grow Hub Suite (`GrowScreen.kt` 1:1 Parity — Read-Only Campaign & Quota Status + Social & Viral Engine)

struct StaffGrowBoostPackage: Identifiable {
    var id: String { key }
    let key: String
    let badge: String
    let title: String
    let subtitle: String
    let priceAED: Double
    let days: Int
    let reachMin: Int
    let reachMax: Int
    let accent: Color
}

struct StaffGrowBroadcastPlan: Identifiable {
    var id: String { key }
    let key: String
    let badge: String
    let title: String
    let subtitle: String
    let messages: Int
    let originalPriceAED: Double
    let priceAED: Double
    let periodLabel: String
    let accent: Color
}

struct StaffGrowAdsSubPlan: Identifiable {
    var id: String { key }
    let key: String
    let badge: String
    let title: String
    let subtitle: String
    let monthlyImpressions: String
    let bonusBroadcasts: Int
    let priceAED: Double
    let accent: Color
}

struct StaffGrowCheckoutRequest: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let amountAED: Double
    let endpoint: String
    let payload: [String: Any]
}

struct StaffSocialPlatformOption: Identifiable {
    var id: String { key }
    let key: String
    let label: String
    let icon: String
    let accent: Color
}

struct StaffSocialSafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

private final class StaffSocialOAuthPresentationProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                return scenes.flatMap(\.windows).first(where: \.isKeyWindow)
                    ?? scenes.flatMap(\.windows).first
                    ?? ASPresentationAnchor()
            }
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                return scenes.flatMap(\.windows).first(where: \.isKeyWindow)
                    ?? scenes.flatMap(\.windows).first
                    ?? ASPresentationAnchor()
            }
        }
    }
}

struct StaffGrowHubView: View {
    init() {}

    /// Guideline `3.1.1`: Digital in-app boosts/credits/subscriptions are strictly disabled when Apple IAP SDK is off.
    private let appleIapSdkEnabled = false

    @State private var selectedTab: Int = 0 // 0 = Boost Ads, 1 = Broadcasts, 2 = Ads Manager, 3 = Social & Viral
    @State private var isLoading: Bool = true
    @State private var bannerMessage: String?
    @State private var errorMessage: String?

    // Telemetry (`GET /staff/grow`)
    @State private var walletBalance: Double = 0.0
    @State private var profileViews: Int = 0
    @State private var reelViews: Int = 0
    @State private var adClicks: Int = 0
    @State private var adLeadsCount: Int = 0
    @State private var broadcastReach: Int = 0
    @State private var boostBookings: Int = 0
    @State private var broadcastUsed: Int = 0
    @State private var broadcastLimit: Int = 0
    @State private var broadcastRemaining: Int = 0
    @State private var activeBroadcastPlanBadge: String = ""
    @State private var activeSubPlanDict: [String: Any]?

    @State private var reels: [[String: Any]] = []
    @State private var campaigns: [[String: Any]] = []
    @State private var broadcastHistory: [[String: Any]] = []

    // Strictly API-loaded plans (`LOCK-19` — zero hardcoded fallback packages)
    @State private var boostPackages: [StaffGrowBoostPackage] = []
    @State private var broadcastPlans: [StaffGrowBroadcastPlan] = []
    @State private var adsSubPlans: [StaffGrowAdsSubPlan] = []

    // Tab 1: Boost Targeting State (used when `appleIapSdkEnabled == true`)
    @State private var boostTargetType: String = "profile" // "profile" | "reel"
    @State private var selectedReelId: Int = 0
    @State private var geoScope: String = "city" // "global" | "country" | "city"
    @State private var selectedCountry: String = "UAE"
    @State private var selectedCity: String = "Dubai"
    @State private var radiusKm: Double = 25
    @State private var selectedObjective: String = "Direct Bookings"
    @State private var selectedGender: String = "Ladies Only"
    @State private var selectedAge: String = "18-55+"
    @State private var selectedInterests: Set<String> = ["✨ Hair & Styling", "💆 Spa & Massage"]

    // Tab 2: Broadcast Composer State
    @State private var broadcastAudience: String = "past_clients"
    @State private var broadcastTitle: String = "VIP Salon & Spa Priority Slots ✨"
    @State private var broadcastMessage: String = "✨ Exclusive slots open this week! Book directly on my Lipslay Storefront for priority doorstep or salon service."
    @State private var broadcastPromoCode: String = ""
    @State private var isSendingBroadcast: Bool = false

    // Tab 3: Campaign Filter & Actions
    @State private var campaignFilter: String = "all"
    @State private var activeCampaignActionId: Int = 0

    // Tab 4: Social & Viral Engine State (`GrowScreen.kt` Parity)
    @State private var socialAccounts: [[String: Any]] = []
    @State private var socialQueue: [[String: Any]] = []
    @State private var socialQueuedCount: Int = 0
    @State private var socialPublishedCount: Int = 0
    @State private var isLoadingSocial: Bool = false
    @State private var linkingPlatformKey: String? = nil
    @State private var quickConnectPlatformKey: String? = nil
    @State private var quickConnectHandleDraft: String = ""
    @State private var safariFallbackURL: URL? = nil
    @State private var oauthSessionHolder: ASWebAuthenticationSession? = nil
    private let oauthPresentationProvider = StaffSocialOAuthPresentationProvider()

    @State private var selectedSocialPlatforms: Set<String> = ["instagram", "tiktok"]
    @State private var socialPostTitle: String = ""
    @State private var socialPostCaption: String = ""
    @State private var socialPostLanguage: String = "en"
    @State private var commentDmAutoBookingEnabled: Bool = true
    @State private var isGeneratingSocialPost: Bool = false
    @State private var generatedSocialPreview: [String: Any]? = nil

    // Stripe / Wallet Checkout Modal (Gated behind `appleIapSdkEnabled`)
    @State private var checkoutRequest: StaffGrowCheckoutRequest?
    @State private var showTopUpSheet: Bool = false

    private let countries = ["UAE", "Saudi Arabia", "Qatar", "Kuwait", "Oman", "Bahrain", "UK", "USA"]
    private let uaeCities = ["All Cities", "Dubai", "Abu Dhabi", "Sharjah", "Ajman", "Ras Al Khaimah", "Fujairah", "Umm Al Quwain", "Al Ain"]
    private let objectives = ["Direct Bookings", "Profile Visits", "Reel Views", "VIP Inquiries"]
    private let beautyInterests = [
        "✨ Hair & Styling", "💆 Spa & Massage", "💅 Nails & Russian Mani",
        "👰 Bridal & Henna", "🧖‍♀️ HydraFacial & Laser", "💈 Men's Grooming"
    ]
    private let socialPlatforms: [StaffSocialPlatformOption] = [
        StaffSocialPlatformOption(key: "instagram", label: "Instagram", icon: "camera.circle.fill", accent: Color(hex: 0xE1306C)),
        StaffSocialPlatformOption(key: "tiktok", label: "TikTok", icon: "music.note.tv.fill", accent: Color(hex: 0x25F4EE)),
        StaffSocialPlatformOption(key: "facebook", label: "Facebook", icon: "person.2.circle.fill", accent: Color(hex: 0x1877F2)),
        StaffSocialPlatformOption(key: "youtube", label: "YouTube", icon: "play.rectangle.fill", accent: Color(hex: 0xFF0000)),
        StaffSocialPlatformOption(key: "snapchat", label: "Snapchat", icon: "sparkles.square.filled.on.square", accent: Color(hex: 0xFFFC00))
    ]

    private var filteredCampaigns: [[String: Any]] {
        campaigns.filter { c in
            let st = c.string("status", fallback: "active").lowercased()
            switch campaignFilter {
            case "active": return st == "active" || st == "running"
            case "paused": return st == "paused"
            case "global": return c.string("geo_scope").lowercased() == "global"
            default: return true
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                telemetryHeaderCard

                if let msg = bannerMessage {
                    HStack {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.white)
                        Text(msg).font(.caption.weight(.bold)).foregroundStyle(.white)
                        Spacer()
                        Button { bannerMessage = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(12)
                    .background(StaffTheme.emerald)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                if let err = errorMessage {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.white)
                        Text(err).font(.caption.weight(.bold)).foregroundStyle(.white)
                        Spacer()
                        Button { errorMessage = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(12)
                    .background(StaffPalette.danger)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                // 4-Mode Tab Bar (`Boost Ads`, `Broadcasts`, `Ads Manager`, `Social & Viral`)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        growModeButton(index: 0, title: "Boost Ads", icon: "rocket.fill")
                        growModeButton(index: 1, title: "Broadcasts", icon: "megaphone.fill")
                        growModeButton(index: 2, title: "Ads Manager", icon: "chart.line.uptrend.xyaxis")
                        growModeButton(index: 3, title: "Social & Viral", icon: "sparkles.tv.fill")
                    }
                }

                if selectedTab == 0 {
                    boostAdsTabSection
                } else if selectedTab == 1 {
                    broadcastsTabSection
                } else if selectedTab == 2 {
                    adsManagerTabSection
                } else {
                    socialViralTabSection
                }
            }
            .padding(16)
            .padding(.bottom, 28)
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Grow & Ads Suite")
        .refreshable {
            await loadGrowDashboard()
            await loadSocialViralDashboard()
        }
        .sheet(item: $checkoutRequest) { req in
            if appleIapSdkEnabled {
                StaffUniversalCheckoutSheet(
                    title: req.title,
                    subtitle: req.subtitle,
                    amountAED: req.amountAED,
                    purpose: .growAction(endpoint: req.endpoint, payload: req.payload),
                    allowWalletPayment: true
                ) { _ in
                    let activatedTitle = req.title
                    checkoutRequest = nil
                    bannerMessage = "🚀 \(activatedTitle) activated!"
                    Task { await loadGrowDashboard() }
                }
            }
        }
        .sheet(isPresented: $showTopUpSheet) {
            if appleIapSdkEnabled {
                StaffUniversalCheckoutSheet(
                    title: "Grow Wallet Top-Up",
                    subtitle: "Instant AED recharge via 3DS Card or Stripe Sheet",
                    amountAED: 100,
                    purpose: .walletTopUp,
                    allowWalletPayment: false
                ) { _ in
                    showTopUpSheet = false
                    bannerMessage = "Wallet recharged!"
                    Task { await loadGrowDashboard() }
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { safariFallbackURL != nil },
            set: { if !$0 { safariFallbackURL = nil } }
        )) {
            if let url = safariFallbackURL {
                StaffSocialSafariSheet(url: url)
                    .onDisappear {
                        Task { await loadSocialViralDashboard() }
                    }
            }
        }
        .task {
            await loadGrowDashboard()
            await loadSocialViralDashboard()
        }
    }

    private func growModeButton(index: Int, title: String, icon: String) -> some View {
        let active = selectedTab == index
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedTab = index
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                Text(title)
                    .font(.system(size: 11.5, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? .black : StaffTheme.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(active ? StaffTheme.gold : StaffTheme.surface)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(active ? StaffTheme.gold : StaffTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Telemetry Header (`GET /staff/grow`)

    private var telemetryHeaderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(appleIapSdkEnabled ? "LIPSLAY GROW SUITE TELEMETRY" : "CAMPAIGN & QUOTA STATUS")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(1.1)
                        .foregroundStyle(StaffTheme.gold)
                    if appleIapSdkEnabled {
                        Text(String(format: "Ad Wallet: AED %.2f", walletBalance))
                            .font(.title3.weight(.black))
                            .foregroundStyle(StaffTheme.ink)
                    } else {
                        Text("Remaining Quota: \(broadcastRemaining) Credits")
                            .font(.title3.weight(.black))
                            .foregroundStyle(StaffTheme.ink)
                    }
                }
                Spacer()
                if appleIapSdkEnabled {
                    Button {
                        showTopUpSheet = true
                    } label: {
                        Label("Top Up", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(StaffTheme.gold)
                            .clipShape(Capsule())
                    }
                } else {
                    Text("READ-ONLY")
                        .font(.system(size: 9.5, weight: .black))
                        .foregroundStyle(StaffTheme.emerald)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(StaffTheme.emerald.opacity(0.16))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(StaffTheme.emerald.opacity(0.45), lineWidth: 1))
                }
            }

            HStack(spacing: 8) {
                kpiTile("Impressions", "\(profileViews)", StaffTheme.gold)
                kpiTile("Reel Views", "\(reelViews)", StaffPalette.coral)
                kpiTile("Leads / Clicks", "\(adLeadsCount > 0 ? adLeadsCount : adClicks)", Color.cyan)
                kpiTile("Boost Jobs", "\(boostBookings)", StaffTheme.emerald)
            }
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [StaffTheme.gold.opacity(0.14), StaffTheme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(StaffTheme.gold.opacity(0.35), lineWidth: 1))
    }

    private func kpiTile(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.subheadline.weight(.black))
                .foregroundStyle(tint)
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(StaffTheme.textMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(StaffTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Tab 1: Boost Campaigns & Quota Status (Read-Only when `appleIapSdkEnabled == false`)

    private var boostAdsTabSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !appleIapSdkEnabled {
                let activeCampaigns = campaigns.filter {
                    let st = $0.string("status", fallback: "active").lowercased()
                    return st == "active" || st == "running"
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Boost Campaign Status", systemImage: "rocket.fill")
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(StaffTheme.gold)
                        Spacer()
                        Text("\(activeCampaigns.count) Active")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(StaffTheme.emerald)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(StaffTheme.emerald.opacity(0.16))
                            .clipShape(Capsule())
                    }
                    Text("Track your active storefront boosts, impressions, client leads, and remaining promotional quota.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)

                    HStack(spacing: 8) {
                        kpiTile("Impressions", "\(profileViews)", StaffTheme.gold)
                        kpiTile("Leads", "\(adLeadsCount > 0 ? adLeadsCount : adClicks)", Color.cyan)
                        kpiTile("Quota Left", "\(broadcastRemaining)", StaffTheme.emerald)
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

                if !activeCampaigns.isEmpty {
                    Text("Active Boost Campaigns (\(activeCampaigns.count))")
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    ForEach(Array(activeCampaigns.enumerated()), id: \.offset) { _, camp in
                        campaignManagementCard(camp)
                    }
                } else if !boostPackages.isEmpty {
                    Text("Available Boost Tiers (\(boostPackages.count))")
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    ForEach(boostPackages) { pkg in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(pkg.badge)
                                    .font(.system(size: 9, weight: .black))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(pkg.accent)
                                    .clipShape(Capsule())
                                Spacer()
                                Text("\(pkg.reachMin.formatted())–\(pkg.reachMax.formatted()) Est. Reach")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(StaffTheme.emerald)
                            }
                            Text(pkg.title)
                                .font(.subheadline.weight(.heavy))
                                .foregroundStyle(StaffTheme.ink)
                            Text(pkg.subtitle)
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                        .padding(15)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(pkg.accent.opacity(0.45), lineWidth: 1))
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "rocket")
                            .font(.title2)
                            .foregroundStyle(StaffTheme.textMuted)
                        Text("No Active Boost Campaigns")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Active campaigns, impressions, and leads from your Lipslay Partner account appear here in read-only status mode.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(22)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("1. Choose What to Promote")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)

                    Picker("Target", selection: $boostTargetType) {
                        Text("Specialist Storefront").tag("profile")
                        Text("Transformation Reel").tag("reel")
                    }
                    .pickerStyle(.segmented)

                    if boostTargetType == "reel" && !reels.isEmpty {
                        Picker("Select Reel", selection: $selectedReelId) {
                            ForEach(Array(reels.enumerated()), id: \.offset) { _, r in
                                let rid = r.int("id")
                                Text("\(r.string("caption", fallback: "Reel #\(rid)")) (\(r.int("view_count", fallback: r.int("views"))) views)")
                                    .tag(rid)
                            }
                        }
                        .tint(StaffTheme.gold)
                    }

                    Divider().background(StaffTheme.border)

                    Text("2. Geo Scope, Radius & Objective")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)

                    Picker("Geo Scope", selection: $geoScope) {
                        Text("Emirate / City").tag("city")
                        Text("Country").tag("country")
                        Text("Global").tag("global")
                    }
                    .pickerStyle(.segmented)

                    if geoScope != "global" {
                        HStack {
                            Picker("Country", selection: $selectedCountry) {
                                ForEach(countries, id: \.self) { c in Text(c).tag(c) }
                            }
                            .tint(StaffTheme.gold)

                            if geoScope == "city" && selectedCountry == "UAE" {
                                Spacer()
                                Picker("Emirate", selection: $selectedCity) {
                                    ForEach(uaeCities, id: \.self) { em in Text(em).tag(em) }
                                }
                                .tint(StaffTheme.gold)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Target Radius")
                                    .font(.caption)
                                    .foregroundStyle(StaffTheme.textMuted)
                                Spacer()
                                Text("\(Int(radiusKm)) km")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.gold)
                            }
                            Slider(value: $radiusKm, in: 5...50, step: 5)
                                .tint(StaffTheme.rose)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(objectives, id: \.self) { obj in
                                let sel = selectedObjective == obj
                                Button {
                                    selectedObjective = obj
                                } label: {
                                    Text(obj)
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(sel ? .black : StaffTheme.ink)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(sel ? StaffTheme.gold : StaffTheme.surfaceElevated)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }

                    Text("Salon & Spa Client Interests")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.textMuted)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(beautyInterests, id: \.self) { interest in
                            let active = selectedInterests.contains(interest)
                            Button {
                                if active && selectedInterests.count > 1 {
                                    selectedInterests.remove(interest)
                                } else {
                                    selectedInterests.insert(interest)
                                }
                            } label: {
                                Text(interest)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(active ? .white : StaffTheme.textMuted)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(active ? StaffTheme.rose.opacity(0.85) : StaffTheme.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

                if boostPackages.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "rocket")
                            .font(.title2)
                            .foregroundStyle(StaffTheme.textMuted)
                        Text("No boost packages available")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Pull to refresh to check available campaign boost packages.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                } else {
                    Text("3. Select Boost Package (\(boostPackages.count) Tiers)")
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)

                    ForEach(boostPackages) { pkg in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(pkg.badge)
                                    .font(.system(size: 9, weight: .black))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(pkg.accent)
                                    .clipShape(Capsule())
                                Spacer()
                                Text("\(pkg.reachMin.formatted())–\(pkg.reachMax.formatted()) Est. Reach")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(StaffTheme.emerald)
                            }

                            HStack(alignment: .center, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(pkg.title)
                                        .font(.subheadline.weight(.heavy))
                                        .foregroundStyle(StaffTheme.ink)
                                    Text(pkg.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(StaffTheme.textMuted)
                                }
                                Spacer()
                                Button {
                                    var payload: [String: Any] = [
                                        "package": pkg.key,
                                        "package_key": pkg.key,
                                        "package_id": pkg.key,
                                        "days": pkg.days,
                                        "amount": pkg.priceAED,
                                        "target_type": boostTargetType,
                                        "geo_scope": geoScope,
                                        "country": selectedCountry,
                                        "city": selectedCity,
                                        "radius_km": Int(radiusKm),
                                        "objective": selectedObjective,
                                        "audience_gender": selectedGender,
                                        "audience_age": selectedAge,
                                        "interests": Array(selectedInterests)
                                    ]
                                    if boostTargetType == "reel" && selectedReelId > 0 {
                                        payload["target_id"] = selectedReelId
                                        payload["reel_id"] = selectedReelId
                                    }
                                    checkoutRequest = StaffGrowCheckoutRequest(
                                        title: pkg.title,
                                        subtitle: "\(pkg.days)-Day Sponsored Boost • \(selectedCity)",
                                        amountAED: pkg.priceAED,
                                        endpoint: "/staff/grow/boost",
                                        payload: payload
                                    )
                                } label: {
                                    VStack(spacing: 1) {
                                        Text("AED \(Int(pkg.priceAED))")
                                            .font(.caption.weight(.black))
                                        Text("\(pkg.days)d Boost")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(StaffTheme.gold)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                            }
                        }
                        .padding(15)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(pkg.accent.opacity(0.45), lineWidth: 1))
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Broadcast Quota & Client Blast Status (Read-Only when `appleIapSdkEnabled == false`)

    private var broadcastsTabSection: some View {
        let quotaRatio = min(1.0, max(0.0, Double(broadcastUsed) / Double(max(1, broadcastLimit))))
        return VStack(alignment: .leading, spacing: 14) {
            // Quota Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Broadcast Message Quota", systemImage: "paperplane.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                    Spacer()
                    if !activeBroadcastPlanBadge.isEmpty {
                        Text(activeBroadcastPlanBadge)
                            .font(.system(size: 9, weight: .black))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(StaffTheme.emerald)
                            .clipShape(Capsule())
                    }
                }
                ProgressView(value: quotaRatio)
                    .tint(StaffTheme.emerald)
                HStack {
                    Text("Used: \(broadcastUsed) / \(broadcastLimit) • Remaining: \(broadcastRemaining)")
                    Spacer()
                    Text("Reached: \(broadcastReach)")
                }
                .font(.caption2)
                .foregroundStyle(StaffTheme.textMuted)
            }
            .padding(15)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

            if appleIapSdkEnabled {
                if !broadcastPlans.isEmpty {
                    HStack {
                        Text("📢 Broadcast Credit Plans")
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Spacer()
                    }

                    ForEach(broadcastPlans) { plan in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(plan.badge)
                                    .font(.system(size: 9, weight: .black))
                                    .foregroundStyle(plan.accent)
                                Text(plan.title)
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundStyle(StaffTheme.ink)
                                Text(plan.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                if plan.originalPriceAED > plan.priceAED {
                                    Text("AED \(Int(plan.originalPriceAED))")
                                        .font(.caption2)
                                        .strikethrough()
                                        .foregroundStyle(StaffTheme.textMuted)
                                }
                                Button {
                                    checkoutRequest = StaffGrowCheckoutRequest(
                                        title: plan.title,
                                        subtitle: "+\(plan.messages) Client Broadcast Credits",
                                        amountAED: plan.priceAED,
                                        endpoint: "/staff/grow/broadcast-package",
                                        payload: [
                                            "package": plan.key,
                                            "package_key": plan.key,
                                            "messages": plan.messages,
                                            "credits": plan.messages,
                                            "amount": plan.priceAED
                                        ]
                                    )
                                } label: {
                                    VStack(spacing: 1) {
                                        Text("AED \(Int(plan.priceAED))")
                                            .font(.caption.weight(.black))
                                        Text(plan.periodLabel)
                                            .font(.system(size: 9))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 8)
                                    .background(StaffTheme.rose)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                        .padding(14)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(plan.accent.opacity(0.45), lineWidth: 1))
                    }
                }

                // Broadcast Blast Composer (`POST /staff/grow/broadcast`)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Compose Client Promo Blast")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)

                    Picker("Audience", selection: $broadcastAudience) {
                        Text("Past Clients").tag("past_clients")
                        Text("Storefront Followers").tag("followers")
                        Text("UAE Area Leads").tag("area_leads")
                    }
                    .pickerStyle(.segmented)

                    TextField("Broadcast Headline", text: $broadcastTitle)
                        .font(.caption)
                        .padding(10)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    TextEditor(text: $broadcastMessage)
                        .frame(height: 84)
                        .padding(8)
                        .scrollContentBackground(.hidden)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    TextField("Optional Promo Voucher Code (e.g. GLAM20)", text: $broadcastPromoCode)
                        .textInputAutocapitalization(.characters)
                        .font(.caption)
                        .padding(10)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    StaffPrimaryButton(
                        title: "Send Broadcast Blast Now",
                        icon: "paperplane.fill",
                        busy: isSendingBroadcast
                    ) {
                        Task { await sendBroadcastBlast() }
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Read-Only Quota Status", systemImage: "checkmark.shield.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.emerald)
                    Text("Your included monthly broadcast quota (\(broadcastRemaining) remaining of \(broadcastLimit)) and past delivery reports are shown here.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.emerald.opacity(0.35), lineWidth: 1))
            }

            if !broadcastHistory.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recent Broadcasts (\(broadcastHistory.count))")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    ForEach(Array(broadcastHistory.prefix(10).enumerated()), id: \.offset) { _, b in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.string("title", fallback: "Client Promo Blast"))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Text("Reached \(b.int("recipients_reached", fallback: b.int("sent_count"))) clients • \(b.string("sent_at", fallback: b.string("created_at")))")
                                    .font(.system(size: 10))
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            StaffStatusBadge(status: b.string("status", fallback: "Sent"))
                        }
                        .padding(.vertical, 4)
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
            } else if !appleIapSdkEnabled {
                VStack(spacing: 8) {
                    Image(systemName: "megaphone")
                        .font(.title2)
                        .foregroundStyle(StaffTheme.textMuted)
                    Text("No Broadcast History Yet")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Delivered client broadcast campaigns and reach metrics will appear here.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    // MARK: - Tab 3: Ads Manager (Read-Only Campaign & Quota Status when `appleIapSdkEnabled == false`)

    private var adsManagerTabSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let sub = activeSubPlanDict, !sub.string("plan_key").isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ACTIVE AUTO-PILOT SUBSCRIPTION")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(StaffTheme.emerald)
                    Text(sub.string("title", fallback: "Auto-Pilot Ads Plan"))
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Impressions: \(sub.int("monthly_impressions", fallback: 8000))/mo • Renews: \(sub.string("renews_at", fallback: "Active"))")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.gold)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.emerald.opacity(0.6), lineWidth: 1))
            }

            if appleIapSdkEnabled && !adsSubPlans.isEmpty {
                Text("🤖 Auto-Pilot Monthly Ads Plans")
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)

                ForEach(adsSubPlans) { plan in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(plan.badge)
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(plan.accent)
                                .clipShape(Capsule())
                            Spacer()
                            Text("+\(plan.bonusBroadcasts) Free Broadcasts/mo")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                        }

                        Text(plan.title)
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Text(plan.subtitle)
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)

                        HStack {
                            Label(plan.monthlyImpressions, systemImage: "eye.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(StaffTheme.emerald)
                            Spacer()
                            Button {
                                checkoutRequest = StaffGrowCheckoutRequest(
                                    title: plan.title,
                                    subtitle: "\(plan.monthlyImpressions) + \(plan.bonusBroadcasts) Broadcasts",
                                    amountAED: plan.priceAED,
                                    endpoint: "/staff/grow/ads-sub-plan",
                                    payload: [
                                        "plan": plan.key,
                                        "plan_key": plan.key,
                                        "amount": plan.priceAED
                                    ]
                                )
                            } label: {
                                Text("AED \(Int(plan.priceAED))/mo")
                                    .font(.caption.weight(.black))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(StaffTheme.gold)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(15)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(plan.accent.opacity(0.45), lineWidth: 1))
                }
            }

            // Live Campaigns Manager
            HStack {
                Text("📈 Live Campaigns (\(filteredCampaigns.count))")
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                Picker("Filter", selection: $campaignFilter) {
                    Text("All").tag("all")
                    Text("Active").tag("active")
                    Text("Paused").tag("paused")
                }
                .pickerStyle(.segmented)
                .frame(width: 175)
            }
            .padding(.top, 4)

            if filteredCampaigns.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "megaphone")
                        .font(.title2)
                        .foregroundStyle(StaffTheme.textMuted)
                    Text("No campaigns in this view")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Active campaign impressions, leads, clicks, and bookings appear here.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(22)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                ForEach(Array(filteredCampaigns.enumerated()), id: \.offset) { _, camp in
                    campaignManagementCard(camp)
                }
            }
        }
    }

    private func campaignManagementCard(_ camp: [String: Any]) -> some View {
        let cid = camp.int("id")
        let st = camp.string("status", fallback: "active").lowercased()
        let isRunning = (st == "active" || st == "running")
        let impressions = camp.int("impressions_count", fallback: camp.int("impressions"))
        let clicks = camp.int("clicks_count", fallback: camp.int("clicks"))
        let leads = camp.int("chats_count", fallback: camp.int("leads_count"))
        let bookings = camp.int("bookings_count", fallback: camp.int("bookings"))

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(camp.string("package_title", fallback: camp.string("name", fallback: "Storefront Boost #\(cid)")))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    Text("\(camp.string("city", fallback: "UAE")) • \(camp.string("objective", fallback: "Direct Bookings"))")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                }
                Spacer()
                StaffStatusBadge(status: isRunning ? "Active" : "Paused")
            }

            HStack(spacing: 12) {
                Label("\(impressions) Views", systemImage: "eye.fill")
                Label("\(clicks) Clicks", systemImage: "hand.tap.fill")
                Label("\(leads) Leads", systemImage: "message.fill")
                Label("\(bookings) Jobs", systemImage: "calendar.badge.checkmark")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(StaffTheme.emerald)

            if appleIapSdkEnabled {
                HStack(spacing: 10) {
                    Button {
                        Task { await toggleCampaign(campaignId: cid) }
                    } label: {
                        Label(isRunning ? "Pause" : "Resume", systemImage: isRunning ? "pause.fill" : "play.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(StaffTheme.surfaceElevated)
                            .clipShape(Capsule())
                    }
                    .disabled(activeCampaignActionId == cid)

                    Button {
                        checkoutRequest = StaffGrowCheckoutRequest(
                            title: "Extend Campaign #\(cid) (+7 Days)",
                            subtitle: "Keep your boost ranking active for 7 more days",
                            amountAED: 60,
                            endpoint: "/staff/grow/campaigns/\(cid)/extend",
                            payload: ["campaign_id": cid, "days": 7, "amount": 60]
                        )
                    } label: {
                        Label("Extend +7d (AED 60)", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(StaffTheme.gold)
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .padding(14)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
    }

    // MARK: - Tab 4: Social & Viral Engine (`GrowScreen.kt` Parity)

    private var socialViralTabSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Social Telemetry Counter Strip
            HStack(spacing: 8) {
                kpiTile("Connected", "\(socialAccounts.count)/5", StaffTheme.gold)
                kpiTile("Queued Posts", "\(socialQueuedCount)", StaffPalette.coral)
                kpiTile("Published", "\(socialPublishedCount)", StaffTheme.emerald)
            }
            .padding(12)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

            // 5-Platform Social Account OAuth Linking
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("5-Platform Social Linking", systemImage: "link.circle.fill")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.gold)
                    Spacer()
                    if isLoadingSocial {
                        ProgressView().tint(StaffTheme.gold).scaleEffect(0.8)
                    }
                }
                Text("Link Instagram, TikTok, Facebook, YouTube, and Snapchat for cross-platform viral booking growth.")
                    .font(.caption2)
                    .foregroundStyle(StaffTheme.textMuted)

                ForEach(socialPlatforms) { platform in
                    let linkedAccount = connectedAccount(for: platform.key)
                    let isLinked = linkedAccount != nil
                    let accountId = linkedAccount?.int("id") ?? 0
                    let handle: String = {
                        guard let acc = linkedAccount else { return "" }
                        return acc.string("handle", fallback: acc.string("username", fallback: acc.string("display_name", fallback: "")))
                    }()

                    VStack(spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: platform.icon)
                                .font(.title3)
                                .foregroundStyle(platform.accent)
                                .frame(width: 34, height: 34)
                                .background(platform.accent.opacity(0.15))
                                .clipShape(RoundedRectangle(cornerRadius: 9))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(platform.label)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Text(isLinked ? (handle.isEmpty ? "Connected via OAuth" : "@\(handle.replacingOccurrences(of: "@", with: ""))") : "Not connected")
                                    .font(.caption2)
                                    .foregroundStyle(isLinked ? StaffTheme.emerald : StaffTheme.textMuted)
                            }

                            Spacer()

                            if isLinked {
                                Button {
                                    Task { await disconnectSocialAccount(accountId: accountId, platformName: platform.label) }
                                } label: {
                                    Text("Disconnect")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(StaffPalette.danger.opacity(0.85))
                                        .clipShape(Capsule())
                                }
                            } else {
                                Button {
                                    Task { await startSocialOAuthConnect(platform: platform) }
                                } label: {
                                    Text(linkingPlatformKey == platform.key ? "..." : "Connect")
                                        .font(.caption2.weight(.heavy))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(StaffTheme.gold)
                                        .clipShape(Capsule())
                                }
                                .disabled(linkingPlatformKey != nil)
                            }
                        }

                        if quickConnectPlatformKey == platform.key {
                            HStack(spacing: 8) {
                                TextField("@your_\(platform.key)_handle", text: $quickConnectHandleDraft)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(.caption)
                                    .padding(9)
                                    .background(StaffTheme.surfaceElevated)
                                    .foregroundStyle(StaffTheme.ink)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))

                                Button("Link") {
                                    Task { await submitQuickSocialHandle(platform: platform) }
                                }
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(StaffTheme.emerald)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    .padding(11)
                    .background(StaffTheme.surfaceElevated.opacity(0.55))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(15)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

            // Viral Cross-Post Composer + 'LINK' Comment-to-DM Toggle
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Viral Cross-Post Composer", systemImage: "sparkles")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.gold)
                    Spacer()
                    Text("\(socialQueuedCount) Queued")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(StaffTheme.emerald)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(StaffTheme.emerald.opacity(0.15))
                        .clipShape(Capsule())
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(socialPlatforms) { platform in
                            let selected = selectedSocialPlatforms.contains(platform.key)
                            Button {
                                if selected && selectedSocialPlatforms.count > 1 {
                                    selectedSocialPlatforms.remove(platform.key)
                                } else {
                                    selectedSocialPlatforms.insert(platform.key)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: platform.icon)
                                        .font(.caption2)
                                    Text(platform.label)
                                        .font(.caption2.weight(.bold))
                                }
                                .foregroundStyle(selected ? .black : StaffTheme.ink)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(selected ? StaffTheme.gold : StaffTheme.surfaceElevated)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                TextField("Service or Offer Title (e.g. Dubai Bridal Glam Glow)", text: $socialPostTitle)
                    .font(.caption)
                    .padding(10)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                TextEditor(text: $socialPostCaption)
                    .frame(height: 78)
                    .padding(8)
                    .scrollContentBackground(.hidden)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .topLeading) {
                        if socialPostCaption.isEmpty {
                            Text("Optional custom caption or transformation hook...")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                                .padding(14)
                                .allowsHitTesting(false)
                        }
                    }

                Picker("Language", selection: $socialPostLanguage) {
                    Text("English").tag("en")
                    Text("Arabic").tag("ar")
                }
                .pickerStyle(.segmented)

                Toggle(isOn: $commentDmAutoBookingEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Comment-to-DM Auto-Booking ('LINK')")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Automatically DM clients your instant booking link when they comment 'LINK'.")
                            .font(.system(size: 10))
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                }
                .tint(StaffTheme.emerald)

                StaffPrimaryButton(
                    title: "Generate & Queue Viral Post",
                    icon: "wand.and.stars",
                    busy: isGeneratingSocialPost
                ) {
                    Task { await generateViralCrossPost() }
                }

                if let preview = generatedSocialPreview {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("QUEUED VIRAL PACKAGE")
                            .font(.system(size: 9.5, weight: .black))
                            .foregroundStyle(StaffTheme.emerald)
                        if !preview.string("hook_text").isEmpty {
                            Text(preview.string("hook_text"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                        }
                        if !preview.string("caption_text").isEmpty {
                            Text(preview.string("caption_text"))
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.ink)
                        }
                        if !preview.string("hashtags_text").isEmpty {
                            Text(preview.string("hashtags_text"))
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StaffTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(15)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.gold.opacity(0.35), lineWidth: 1))

            if !socialQueue.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Queued Viral Posts (\(socialQueue.count))")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    ForEach(Array(socialQueue.prefix(8).enumerated()), id: \.offset) { _, item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.string("product_title", fallback: item.string("hook_text", fallback: "Viral Post")))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                    .lineLimit(1)
                                Text("\(item.string("platform", fallback: "social").capitalized) • \(item.string("scheduled_for", fallback: "Queued"))")
                                    .font(.system(size: 10))
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            StaffStatusBadge(status: item.string("status", fallback: "Queued"))
                        }
                        .padding(.vertical, 3)
                    }
                }
                .padding(15)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private func connectedAccount(for platformKey: String) -> [String: Any]? {
        socialAccounts.first {
            $0.string("platform").lowercased() == platformKey.lowercased()
        }
    }

    // MARK: - Networking Actions

    private func loadGrowDashboard() async {
        isLoading = true
        defer { isLoading = false }

        if let res = try? await StaffAPIClient.shared.get("staff/grow") {
            let d = res.dict("data") ?? res
            walletBalance = d.double("new_balance", fallback: d.double("wallet_balance", fallback: walletBalance))

            if let kpis = d.dict("kpis") {
                profileViews = kpis.int("profile_views")
                reelViews = kpis.int("reel_views")
                adClicks = kpis.int("ad_clicks")
                adLeadsCount = kpis.int("leads_count", fallback: kpis.int("chats_count", fallback: adClicks))
                broadcastReach = kpis.int("broadcast_reach")
                boostBookings = kpis.int("bookings_from_boosts")
            }

            if let quota = d.dict("broadcast_quota") {
                broadcastUsed = quota.int("used")
                broadcastLimit = max(0, quota.int("limit"))
                broadcastRemaining = quota.int("remaining", fallback: max(0, broadcastLimit - broadcastUsed))
                activeBroadcastPlanBadge = quota.dict("active_plan")?.string("badge") ?? ""
            }

            activeSubPlanDict = d.dict("active_ads_sub_plan")
            reels = d.dictArray("reels")
            if selectedReelId == 0, let firstReel = reels.first {
                selectedReelId = firstReel.int("id")
            }
            campaigns = d.dictArray("campaigns")
            broadcastHistory = d.dictArray("broadcast_history").isEmpty ? d.dictArray("broadcasts") : d.dictArray("broadcast_history")

            // Strictly load packages & plans from API (`LOCK-19` — zero hardcoded fallback packages)
            let rawBoosts = d.dictArray("boost_packages").isEmpty
                ? (d.dict("white_label_boost")?.dictArray("packages") ?? [])
                : d.dictArray("boost_packages")
            boostPackages = rawBoosts.enumerated().map { idx, item in
                StaffGrowBoostPackage(
                    key: item.string("key", fallback: item.string("package_key", fallback: "pkg_\(idx)")),
                    badge: item.string("badge", fallback: "CAMPAIGN"),
                    title: item.string("title", fallback: item.string("name", fallback: "Boost Tier")),
                    subtitle: item.string("subtitle", fallback: item.string("description")),
                    priceAED: item.double("price_aed", fallback: item.double("price")),
                    days: max(1, item.int("days", fallback: item.int("duration_days", fallback: 7))),
                    reachMin: item.int("reach_min"),
                    reachMax: item.int("reach_max"),
                    accent: StaffTheme.gold
                )
            }

            let rawBroadcastPlans = d.dictArray("broadcast_plans")
            broadcastPlans = rawBroadcastPlans.enumerated().map { idx, item in
                StaffGrowBroadcastPlan(
                    key: item.string("key", fallback: "bplan_\(idx)"),
                    badge: item.string("badge", fallback: "BROADCAST"),
                    title: item.string("title", fallback: item.string("name", fallback: "Broadcast Plan")),
                    subtitle: item.string("subtitle", fallback: item.string("description")),
                    messages: item.int("messages", fallback: item.int("credits")),
                    originalPriceAED: item.double("original_price_aed", fallback: item.double("original_price")),
                    priceAED: item.double("price_aed", fallback: item.double("price")),
                    periodLabel: item.string("period_label", fallback: "Quota"),
                    accent: StaffTheme.rose
                )
            }

            let rawSubPlans = d.dictArray("ads_sub_plans")
            adsSubPlans = rawSubPlans.enumerated().map { idx, item in
                StaffGrowAdsSubPlan(
                    key: item.string("key", fallback: "sub_\(idx)"),
                    badge: item.string("badge", fallback: "AUTO-PILOT"),
                    title: item.string("title", fallback: item.string("name", fallback: "Auto-Pilot Plan")),
                    subtitle: item.string("subtitle", fallback: item.string("description")),
                    monthlyImpressions: item.string("monthly_impressions", fallback: "Partner Reach"),
                    bonusBroadcasts: item.int("bonus_broadcasts"),
                    priceAED: item.double("price_aed", fallback: item.double("price")),
                    accent: StaffTheme.gold
                )
            }
        }

        if let wRes = try? await StaffAPIClient.shared.get("account/wallet") {
            let w = wRes.dict("wallet") ?? wRes.dict("data") ?? wRes
            let freshBal = w.double("balance", fallback: wRes.double("balance", fallback: -1))
            if freshBal >= 0 { walletBalance = freshBal }
        }
    }

    private func loadSocialViralDashboard() async {
        isLoadingSocial = true
        defer { isLoadingSocial = false }

        let routes = ["partner/social-autopost", "v1/universal/partner-network/social-autopost"]
        for route in routes {
            if let res = try? await StaffAPIClient.shared.get(route) {
                let d = res.dict("data") ?? res
                socialAccounts = d.dictArray("accounts").isEmpty ? d.dictArray("social_accounts") : d.dictArray("accounts")
                socialQueue = d.dictArray("queue").isEmpty ? d.dictArray("autopost_queue") : d.dictArray("queue")
                let stats = d.dict("stats") ?? d
                let qCnt = stats.int("queued_count", fallback: -1)
                socialQueuedCount = qCnt >= 0 ? qCnt : socialQueue.filter {
                    let st = $0.string("status").lowercased()
                    return st == "queued" || st == "awaiting_approval" || st == "pending"
                }.count
                socialPublishedCount = stats.int("published_count", fallback: 0)
                return
            }
        }
    }

    private func startSocialOAuthConnect(platform: StaffSocialPlatformOption) async {
        errorMessage = nil
        bannerMessage = nil
        linkingPlatformKey = platform.key
        defer { linkingPlatformKey = nil }

        let body: [String: Any] = [
            "platform": platform.key,
            "mobile_redirect": "lipslaystaff://oauth-callback"
        ]

        var res: [String: Any]?
        for route in ["partner/social-accounts/oauth-url", "v1/universal/partner-network/social-accounts/oauth-url"] {
            if let r = try? await StaffAPIClient.shared.post(route, body: body) {
                res = r
                break
            }
        }

        guard let payload = res else {
            quickConnectPlatformKey = platform.key
            return
        }

        let authUrlStr = [
            payload.string("oauth_url"),
            payload.string("auth_url"),
            payload.string("authorization_url")
        ].first(where: { $0.lowercased().hasPrefix("http") }) ?? ""

        if let authURL = URL(string: authUrlStr), !authUrlStr.isEmpty {
            await presentWebAuthSession(url: authURL, platformName: platform.label)
        } else {
            quickConnectPlatformKey = platform.key
            let msg = payload.string("message")
            if !msg.isEmpty {
                bannerMessage = msg
            }
        }
    }

    @MainActor
    private func presentWebAuthSession(url: URL, platformName: String) async {
        let session = ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: "lipslaystaff"
        ) { callbackURL, error in
            Task { @MainActor in
                self.oauthSessionHolder = nil
                if let cb = callbackURL {
                    self.bannerMessage = "\(platformName) linked (\(cb.host ?? "verified"))!"
                    await self.loadSocialViralDashboard()
                } else if let err = error as? ASWebAuthenticationSessionError,
                          err.code != .canceledLogin {
                    self.safariFallbackURL = url
                }
            }
        }
        session.presentationContextProvider = oauthPresentationProvider
        session.prefersEphemeralWebBrowserSession = false
        oauthSessionHolder = session
        if !session.start() {
            oauthSessionHolder = nil
            safariFallbackURL = url
        }
    }

    private func submitQuickSocialHandle(platform: StaffSocialPlatformOption) async {
        let clean = quickConnectHandleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            errorMessage = "Please enter your \(platform.label) @handle."
            return
        }
        errorMessage = nil
        let body: [String: Any] = [
            "platform": platform.key,
            "handle": clean,
            "username": clean
        ]
        do {
            do {
                _ = try await StaffAPIClient.shared.post("v1/universal/growth/social-account", body: body)
            } catch let err as StaffApiError where err.code == 404 || err.code == 405 {
                _ = try await StaffAPIClient.shared.post("partner/social-accounts/connect", body: body)
            }
            quickConnectHandleDraft = ""
            quickConnectPlatformKey = nil
            bannerMessage = "\(platform.label) account connected!"
            await loadSocialViralDashboard()
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? "Could not connect \(platform.label)."
        }
    }

    private func disconnectSocialAccount(accountId: Int, platformName: String) async {
        guard accountId > 0 else { return }
        errorMessage = nil
        do {
            do {
                _ = try await StaffAPIClient.shared.delete("v1/universal/partner-network/social-accounts/\(accountId)")
            } catch let err as StaffApiError where err.code == 404 || err.code == 405 {
                _ = try await StaffAPIClient.shared.post("partner/social-accounts/\(accountId)/disconnect")
            }
            bannerMessage = "\(platformName) disconnected."
            await loadSocialViralDashboard()
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? "Could not disconnect \(platformName)."
        }
    }

    private func generateViralCrossPost() async {
        let cleanTitle = socialPostTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCaption = socialPostCaption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty || !cleanCaption.isEmpty else {
            errorMessage = "Enter a service title or post caption to generate your viral cross-post."
            return
        }
        isGeneratingSocialPost = true
        errorMessage = nil
        defer { isGeneratingSocialPost = false }

        let primaryPlatform = selectedSocialPlatforms.first ?? "instagram"
        let body: [String: Any] = [
            "platform": primaryPlatform,
            "platforms": Array(selectedSocialPlatforms),
            "product_title": cleanTitle.isEmpty ? "Salon Transformation" : cleanTitle,
            "caption": cleanCaption,
            "language": socialPostLanguage,
            "comment_dm_enabled": commentDmAutoBookingEnabled,
            "comment_dm_keyword": "LINK"
        ]

        do {
            let res: [String: Any]
            do {
                res = try await StaffAPIClient.shared.post("v1/universal/growth/social-post", body: body)
            } catch let err as StaffApiError where err.code == 404 || err.code == 405 {
                res = try await StaffAPIClient.shared.post("partner/autopost/generate", body: body)
            }
            generatedSocialPreview = res.dict("queue_item") ?? res.dict("data") ?? res
            bannerMessage = commentDmAutoBookingEnabled
                ? "Viral post queued with 'LINK' Comment-to-DM auto-booking!"
                : "Viral cross-post queued!"
            await loadSocialViralDashboard()
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? "Could not queue viral post."
        }
    }

    private func sendBroadcastBlast() async {
        let msg = broadcastMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else {
            errorMessage = "Please enter a broadcast message."
            return
        }
        isSendingBroadcast = true
        errorMessage = nil
        defer { isSendingBroadcast = false }

        do {
            _ = try await StaffAPIClient.shared.post("staff/grow/broadcast", body: [
                "audience": broadcastAudience,
                "title": broadcastTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                "message": msg,
                "promo_code": broadcastPromoCode.trimmingCharacters(in: .whitespacesAndNewlines)
            ])
            bannerMessage = "Broadcast queued to your \(broadcastAudience.replacingOccurrences(of: "_", with: " "))!"
            await loadGrowDashboard()
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
    }

    private func toggleCampaign(campaignId: Int) async {
        guard campaignId > 0 else { return }
        activeCampaignActionId = campaignId
        defer { activeCampaignActionId = 0 }

        do {
            _ = try await StaffAPIClient.shared.post("staff/grow/campaigns/\(campaignId)/toggle")
            await loadGrowDashboard()
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
    }
}
