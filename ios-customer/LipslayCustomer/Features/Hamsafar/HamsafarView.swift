import SwiftUI
import PhotosUI
import UIKit

/// Lipslay Hamsafar Matrimony Super-App (`HamsafarScreens.kt` + `LOCK-163` + UGC Safety Parity):
///  - Routes fixed: `/hamsafar/me` (GET), `/hamsafar/profile` (POST/PUT), `/hamsafar/messages` (GET/POST),
///    `/hamsafar/shortlists` (GET), `/hamsafar/shortlist` (POST), `/hamsafar/search?keyword=`
///  - Zero fake hardcoded 901..903 profiles!
///  - Interactive `DragGesture` Swipe Deck + `All / Brides / Grooms / VIP` pills + 10-Field Filter Drawer
///  - Real Hamsafar Chat Thread (`HamsafarChatThreadSheet`)
///  - 5-Tab Biodata Detail + Photo Blur privacy + PDF Biodata Export (`UIGraphicsPDFRenderer`) + Share
///  - Age KYC (`18+` verified) + Media Vault gallery manager
///  - `LOCK-163` VIP Membership Checkout via Lipslay Wallet + `UniversalCheckoutSheet` + `StripeCheckoutWebViewModal` (NEVER activates `"card"` without Stripe!)
enum HamsafarCardHelper {
    static func profileId(_ p: LipslayJSON) -> String {
        for key in ["id", "public_id", "slug", "target_public_id", "peer_public_id"] {
            let s = p.string(key).trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty && s != "0" { return s }
        }
        for key in ["id", "peer_id", "user_id"] {
            let v = p.int(key)
            if v > 0 { return "\(v)" }
        }
        return ""
    }

    static func userId(_ p: LipslayJSON) -> Int {
        for key in ["user_id", "peer_id"] {
            let v = p.int(key)
            if v > 0 { return v }
        }
        for key in ["userId", "id", "slug"] {
            let raw = p.string(key).trimmingCharacters(in: .whitespacesAndNewlines)
            if let direct = Int(raw), direct > 0 { return direct }
            if let last = raw.split(separator: "-").last, let parsed = Int(last), parsed > 0 {
                return parsed
            }
        }
        return 0
    }

    static func photoURL(_ p: LipslayJSON) -> String {
        for key in ["photo", "image", "avatarUrl", "avatar", "photo_url", "photoUrl"] {
            let raw = p.string(key).trimmingCharacters(in: .whitespacesAndNewlines)
            if isUsableImageString(raw) {
                return raw
            }
        }
        for candidate in p.stringArray("photos") {
            let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if isUsableImageString(clean) {
                return clean
            }
        }
        return ""
    }

    static func isVip(_ p: LipslayJSON) -> Bool {
        p.bool("is_premium") || p.bool("isPremium") || p.bool("is_vip")
    }

    static func isVerified(_ p: LipslayJSON) -> Bool {
        p.bool("is_verified")
            || p.bool("govt_id_verified")
            || p.string("verification_status").lowercased() == "verified"
            || p.string("verificationStatus").lowercased() == "verified"
    }

    static func displayName(_ p: LipslayJSON, fallback: String = "Hamsafar Member") -> String {
        for key in ["display_name", "displayName", "peer_name", "name"] {
            let s = p.string(key).trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { return s }
        }
        return fallback
    }

    static func maritalStatus(_ p: LipslayJSON) -> String {
        let s = p.string("marital_status")
        return s.isEmpty ? p.string("maritalStatus") : s
    }

    static func isBlurredOrLocked(_ p: LipslayJSON) -> Bool {
        let vis = p.string("photo_visibility", default: p.string("photoVisibility")).lowercased()
        return p.bool("is_photo_locked")
            || ((p.bool("blur_photos") || vis == "blurred" || vis == "locked" || vis == "vip_only")
                && !p.bool("is_accepted")
                && !p.bool("photo_unlocked", default: true))
    }

    private static func isUsableImageString(_ s: String) -> Bool {
        guard !s.isEmpty,
              s.caseInsensitiveCompare("null") != .orderedSame,
              s.caseInsensitiveCompare("nil") != .orderedSame else {
            return false
        }
        let lower = s.lowercased()
        return !lower.hasPrefix("data:image/") && !lower.hasSuffix(".svg")
    }
}

struct HamsafarPortraitView: View {
    let url: String
    let name: String
    var isLocked: Bool = false
    var compact: Bool = false

    var body: some View {
        let clean = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty {
            LipslayAsyncImage(path: clean)
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: 0x4C0519), Color(hex: 0x881337), Color(hex: 0x1E1B4B)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(spacing: compact ? 6 : 10) {
                    Circle()
                        .fill(LipslayPalette.luxeGoldChampagne.opacity(0.22))
                        .overlay(Circle().stroke(LipslayPalette.luxeGoldChampagne.opacity(0.65), lineWidth: 1.5))
                        .frame(width: compact ? 52 : 76, height: compact ? 52 : 76)
                        .overlay(
                            Text(String((name.isEmpty ? "H" : name).prefix(1)).uppercased())
                                .font(.system(size: compact ? 22 : 32, weight: .heavy))
                                .foregroundColor(LipslayPalette.luxeGoldChampagne)
                        )
                    if !compact {
                        Text(isLocked ? "Photo Protected by Family Privacy" : "Verified Hamsafar Member")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.white.opacity(0.78))
                    }
                }
                .padding(.bottom, compact ? 10 : 36)
            }
        }
    }
}

struct HamsafarView: View {
    var initialTab: Int = 0
    var embeddedInNavigationStack: Bool = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var wallet = AppEnvironment.shared.wallet

    @State private var activeTab: Int = 0
    @State private var loading = true
    @State private var profiles: [LipslayJSON] = []
    @State private var shortlistedProfiles: [LipslayJSON] = []
    @State private var inboxThreads: [LipslayJSON] = []
    @State private var myProfile: LipslayJSON?
    @State private var vaultPhotos: [LipslayJSON] = []

    // Search, Quick Category Pills & 10-Field Filter Drawer
    @State private var searchQuery = ""
    @State private var quickGenderVipPill = "All" // "All", "Brides", "Grooms", "VIP"
    @State private var showFilterDrawer = false
    @State private var filterState = HamsafarSearchFilter()

    // Interactive Swipe Deck State
    @State private var swipeIndex = 0
    @State private var dragOffset: CGSize = .zero
    @State private var statusBanner: String?
    @State private var selectedProfile: HamsafarBiodataItem?
    @State private var activeChatPeer: HamsafarBiodataItem?
    @State private var blockedProfileIds: Set<String> = {
        let ud = UserDefaults.standard
        var stored = Set(ud.stringArray(forKey: "hamsafar_blocked_public_ids") ?? [])
        if let legacyInts = ud.array(forKey: "hamsafar_blocked_ids") as? [Int], !legacyInts.isEmpty {
            for n in legacyInts {
                stored.insert("\(n)")
                stored.insert("hf-u-\(n)")
            }
            ud.set(Array(stored), forKey: "hamsafar_blocked_public_ids")
            ud.removeObject(forKey: "hamsafar_blocked_ids")
        }
        return stored
    }()

    // My Hamsafar 5-Step Biodata + Age KYC + Media Vault State
    @State private var bioStep = 0
    @State private var displayName = ""
    @State private var gender = "female"
    @State private var age = "26"
    @State private var ageKycConfirmed18Plus = true
    @State private var maritalStatus = "never_married"
    @State private var heightCm = "165"
    @State private var city = "Dubai"
    @State private var country = "United Arab Emirates"
    @State private var nationality = "Pakistani"
    @State private var education = "Master's Degree"
    @State private var profession = "Software Engineer"
    @State private var incomeRange = "AED 15,000 - 25,000 / mo"
    @State private var religion = "Islam"
    @State private var sect = "Sunni"
    @State private var caste = ""
    @State private var motherTongue = "Urdu"
    @State private var prayerHabit = "Regular 5 Times"
    @State private var halalDiet = "Strictly Halal"
    @State private var familyValues = "Moderate & Family-Oriented"
    @State private var livingWithFamily = "Own Apartment in UAE"
    @State private var bio = ""
    @State private var partnerExpectations = "Looking for an educated, practicing, and family-oriented life partner in UAE."
    @State private var visibilityMode = "members_only"
    @State private var blurPhotos = false
    @State private var savingProfile = false
    @State private var uploadingPhoto = false
    @State private var kycVerifiedStatus = ""
    @State private var selectedPhotoItem: PhotosPickerItem?

    // VIP Plans & LOCK-163 Checkout State
    @State private var promoCodeInput = "LIPSLAY20"
    @State private var promoApplied = true
    @State private var subscribingPlan: String?
    @State private var selectedPlanForCheckout: HamsafarVipPlan?
    @State private var stripeWebModalURL: URL?

    // Age Verification & Photo Vault Sheets
    @State private var showAgeVerificationSheet = false
    @State private var showMyPhotoVaultSheet = false

    private let api = AppEnvironment.shared.api
    private let tabs: [(Int, String)] = [
        (0, "🔥 Swipe"),
        (1, "✨ Matches"),
        (2, "💬 Inbox"),
        (3, "🔖 Shortlist"),
        (4, "👑 VIP Plans"),
        (5, "👤 My Hamsafar")
    ]
    private let quickPills = ["All", "Brides", "Grooms", "VIP"]

    private var filteredProfiles: [LipslayJSON] {
        profiles.filter { p in
            guard !isBlocked(p) else { return false }
            let g = p.string("gender").lowercased()
            if quickGenderVipPill == "Brides" && g != "female" && g != "bride" { return false }
            if quickGenderVipPill == "Grooms" && g != "male" && g != "groom" { return false }
            if quickGenderVipPill == "VIP" && !HamsafarCardHelper.isVip(p) { return false }
            return filterState.matches(p)
        }
    }

    var body: some View {
        if embeddedInNavigationStack {
            rootContent
        } else {
            NavigationStack {
                rootContent
            }
        }
    }

    private var rootContent: some View {
        VStack(spacing: 0) {
                headerBar
                tabRibbon

                if activeTab == 0 || activeTab == 1 {
                    quickFilterBar
                }

                if session.isLoggedIn && !loading && kycVerifiedStatus.lowercased() != "verified" {
                    Button {
                        showAgeVerificationSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundColor(Color(hex: 0x059669))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(kycVerifiedStatus.isEmpty ? "Complete 18+ Age & ID Verification" : "Verification Status: \(kycVerifiedStatus)")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(LipslayPalette.ink)
                                Text("Upload Government ID & Selfie for your Verified Hamsafar Shield")
                                    .font(.caption2)
                                    .foregroundColor(LipslayPalette.mute)
                            }
                            Spacer()
                            Text("Verify")
                                .font(.caption2.weight(.heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color(hex: 0x059669))
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color(hex: 0x059669).opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                    }
                    .buttonStyle(.plain)
                }

                if let banner = statusBanner {
                    HStack {
                        Text(banner)
                            .font(.labelMedium)
                            .foregroundColor(LipslayPalette.ink)
                        Spacer()
                        Button {
                            statusBanner = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(Color(hex: 0xBE123C))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(LipslayPalette.coral.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                }

                if loading {
                    Spacer()
                    ProgressView()
                        .tint(Color(hex: 0xBE123C))
                    Spacer()
                } else {
                    switch activeTab {
                    case 0: swipeDeckTab
                    case 1: matchesGridTab
                    case 2: inboxTab
                    case 3: shortlistTab
                    case 4: vipPlansTab
                    default: myBiodataTab
                    }
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationBarHidden(true)
            .sheet(isPresented: $showFilterDrawer) {
                HamsafarTenFieldFilterSheet(filter: $filterState) {
                    Task { await runKeywordAndFilterSearch() }
                }
            }
            .sheet(item: $selectedProfile) { prof in
                HamsafarProfileDetailView(
                    profile: prof.json,
                    onShortlist: { Task { await toggleShortlist(prof.json) } },
                    onSendProposal: { msg in Task { await sendProposal(to: prof.json, text: msg) } },
                    onOpenChat: {
                        let target = prof
                        selectedProfile = nil
                        activeChatPeer = target
                    },
                    onReport: { reason in Task { await reportProfile(prof.json, reason: reason) } },
                    onBlock: { Task { await blockProfile(prof.json) } }
                )
            }
            .sheet(item: $activeChatPeer) { peer in
                HamsafarChatThreadSheet(peerProfile: peer.json)
            }
            .sheet(isPresented: $showAgeVerificationSheet) {
                HamsafarAgeVerificationSheet {
                    kycVerifiedStatus = "Pending Review"
                    statusBanner = "🛡️ Age & Identity verification submitted for review!"
                    Task { await loadAll() }
                }
            }
            .sheet(isPresented: $showMyPhotoVaultSheet) {
                HamsafarPhotoVaultSheet(
                    isOwnVault: true,
                    peerProfile: myProfile ?? LipslayJSON([:]),
                    vaultPhotos: $vaultPhotos,
                    blurPhotos: $blurPhotos,
                    onStatus: { msg in statusBanner = msg },
                    onReload: { Task { await loadAll() } }
                )
            }
            .sheet(
                item: Binding(
                    get: { AppConfig.APPLE_SDK_ENABLED ? selectedPlanForCheckout : nil },
                    set: { selectedPlanForCheckout = $0 }
                )
            ) { plan in
                UniversalCheckoutSheet(
                    title: plan.title,
                    subtitle: "Hamsafar Verified Matrimony Membership",
                    totalAmount: plan.amountValue,
                    currency: wallet.currency,
                    purpose: "hamsafar_vip_\(plan.id)",
                    allowWalletDirect: true,
                    onSuccess: { completion in
                        Task {
                            await finalizeVipSubscription(
                                plan: plan,
                                paymentMethod: completion.backendPaymentMethod,
                                paymentIntentId: completion.paymentIntentId,
                                sessionId: completion.sessionId,
                                paymentMethodId: completion.paymentMethodId
                            )
                        }
                    }
                )
            }
            .sheet(
                isPresented: Binding(
                    get: { AppConfig.APPLE_SDK_ENABLED && stripeWebModalURL != nil },
                    set: { if !$0 { stripeWebModalURL = nil } }
                )
            ) {
                if let url = stripeWebModalURL {
                    StripeCheckoutWebViewModal(url: url, onSuccess: { _ in
                        stripeWebModalURL = nil
                        statusBanner = "✅ Hamsafar VIP Membership activated!"
                        Task {
                            await wallet.fetchBalance()
                            await loadAll()
                        }
                    }, onCancel: {
                        stripeWebModalURL = nil
                    })
                }
            }
            .task {
                activeTab = initialTab
                displayName = session.name
                await loadAll()
            }
    }

    // MARK: - Top Royal Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            if activeTab != 0 {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        activeTab = 0
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color(hex: 0xBE123C))
                        .frame(width: 34, height: 34)
                        .background(LipslayPalette.coral.opacity(0.12))
                        .clipShape(Circle())
                }
                .accessibilityLabel("Back to Swipe")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("💍 Hamsafar Matrimony")
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundColor(Color(hex: 0xBE123C))
                Text("100% Moderated UAE & Global Family Matchmaking")
                    .font(.system(size: 11.5))
                    .foregroundColor(LipslayPalette.mute)
            }
            Spacer()
            Button {
                showFilterDrawer = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Color(hex: 0xBE123C))
                    .frame(width: 34, height: 34)
                    .background(LipslayPalette.coral.opacity(0.12))
                    .clipShape(Circle())
            }
            .accessibilityLabel("Hamsafar Filters")
            Button {
                Task { await loadAll() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Color(hex: 0xBE123C))
                    .frame(width: 34, height: 34)
                    .background(LipslayPalette.coral.opacity(0.12))
                    .clipShape(Circle())
            }
            .accessibilityLabel("Refresh Hamsafar")
            if !embeddedInNavigationStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(LipslayPalette.ink)
                        .frame(width: 34, height: 34)
                        .background(LipslayPalette.surface2)
                        .clipShape(Circle())
                }
                .accessibilityLabel("Close")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    // MARK: - 6-Tab Navigation Ribbon

    private var tabRibbon: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs, id: \.0) { idx, label in
                    let selected = activeTab == idx
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            activeTab = idx
                        }
                    } label: {
                        Text(label)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(selected ? .white : LipslayPalette.ink)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(selected ? Color(hex: 0xBE123C) : LipslayPalette.surface2)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    // MARK: - Brides / Grooms / VIP Pills + Filter Button

    private var quickFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(quickPills, id: \.self) { pill in
                    let active = quickGenderVipPill == pill
                    Button {
                        quickGenderVipPill = pill
                        swipeIndex = 0
                    } label: {
                        let label = pill == "Brides" ? "👰 Brides" : (pill == "Grooms" ? "🤵 Grooms" : (pill == "VIP" ? "👑 VIP" : "All Profiles"))
                        Text(label)
                            .font(.caption.weight(.bold))
                            .foregroundColor(active ? .white : LipslayPalette.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showFilterDrawer = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease.circle.fill")
                        Text(filterState.activeCount > 0 ? "Filters (\(filterState.activeCount))" : "10-Field Filter")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(Color(hex: 0xBE123C))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(LipslayPalette.coral.opacity(0.12))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
    }

    // MARK: - Tab 0: 🔥 Interactive Swipe Deck (DragGesture Left=Pass, Right=Interest)

    private var swipeDeckTab: some View {
        let deck = filteredProfiles
        return ScrollView {
            VStack(spacing: 14) {
                if deck.isEmpty {
                    emptyCard(
                        icon: "sparkles",
                        title: "No Matching Hamsafar Profiles",
                        subtitle: "Adjust your filters or complete your verified 18+ Hamsafar Biodata to unlock curated UAE matches.",
                        ctaTitle: "Create / Edit My Biodata",
                        action: { activeTab = 5 }
                    )
                } else {
                    let currentProfile = deck[swipeIndex % max(1, deck.count)]
                    let pid = HamsafarCardHelper.profileId(currentProfile)
                    let name = HamsafarCardHelper.displayName(currentProfile)
                    let pAge = currentProfile.int("age", default: 26)
                    let pCity = currentProfile.string("city", default: "Dubai")
                    let pProf = currentProfile.string("profession", default: "Professional")
                    let pEdu = currentProfile.string("education", default: "Graduate")
                    let pSect = currentProfile.string("sect", default: "Sunni")
                    let pMarital = formatHamsafarMaritalStatus(HamsafarCardHelper.maritalStatus(currentProfile))
                    let pAvatar = HamsafarCardHelper.photoURL(currentProfile)
                    let pBio = currentProfile.string("bio", default: currentProfile.string("about"))
                    let shouldBlur = HamsafarCardHelper.isBlurredOrLocked(currentProfile)
                    let isVerified = HamsafarCardHelper.isVerified(currentProfile)
                    let isVip = HamsafarCardHelper.isVip(currentProfile)
                    let matchScore = currentProfile.int("match_score", default: 0)

                    VStack(spacing: 0) {
                        ZStack(alignment: .bottomLeading) {
                            HamsafarPortraitView(url: pAvatar, name: name, isLocked: shouldBlur)
                                .frame(height: 360)
                                .frame(maxWidth: .infinity)
                                .blur(radius: shouldBlur ? 18 : 0)
                                .clipped()

                            if shouldBlur {
                                VStack(spacing: 6) {
                                    Image(systemName: "eye.slash.fill")
                                        .font(.title2)
                                        .foregroundColor(.white)
                                    Text("Photos Blurred for Family Privacy")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.white)
                                }
                                .padding(12)
                                .background(Color.black.opacity(0.55))
                                .clipShape(Capsule())
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }

                            LinearGradient(
                                colors: [.clear, Color.black.opacity(0.45), Color.black.opacity(0.88)],
                                startPoint: .top,
                                endPoint: .bottom
                            )

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    if matchScore > 0 {
                                        Text("⚡ \(matchScore)% Match")
                                            .font(.system(size: 11, weight: .heavy))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color(hex: 0xBE123C))
                                            .clipShape(Capsule())
                                    }

                                    if isVip {
                                        Text("👑 VIP")
                                            .font(.system(size: 11, weight: .heavy))
                                            .foregroundColor(.black)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color(hex: 0xF59E0B))
                                            .clipShape(Capsule())
                                    }
                                    Spacer()
                                    if isVerified {
                                        Text("🛡️ KYC Verified")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color(hex: 0x059669))
                                            .clipShape(Capsule())
                                    }

                                    Menu {
                                        Button {
                                            Task { await reportProfile(currentProfile, reason: "Inappropriate or misleading biodata") }
                                        } label: {
                                            Label("Report Profile", systemImage: "flag")
                                        }
                                        Button(role: .destructive) {
                                            Task { await blockProfile(currentProfile) }
                                        } label: {
                                            Label("Block User", systemImage: "hand.raised.slash")
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis.circle")
                                            .font(.system(size: 20, weight: .bold))
                                            .foregroundColor(.white)
                                            .padding(5)
                                            .background(Color.black.opacity(0.45))
                                            .clipShape(Circle())
                                    }
                                }
                                Spacer()
                                Text("\(name), \(pAge)")
                                    .font(.system(size: 24, weight: .heavy))
                                    .foregroundColor(.white)
                                Text("📍 \(pCity) • \(pProf)")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(Color(hex: 0xFDE047))
                                Text("🎓 \(pEdu) • 🕌 \(pSect) • \(pMarital)")
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(0.9))
                                if !pBio.isEmpty {
                                    Text("\"\(pBio)\"")
                                        .font(.system(size: 12))
                                        .foregroundColor(.white.opacity(0.85))
                                        .lineLimit(2)
                                        .padding(.top, 2)
                                }
                            }
                            .padding(16)
                        }
                        .frame(height: 360)

                        VStack(spacing: 10) {
                            HStack(spacing: 10) {
                                Button {
                                    performSwipePass(currentProfile, deckCount: deck.count)
                                } label: {
                                    Text("✕ Pass")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(LipslayPalette.ink)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(LipslayPalette.surface2)
                                        .clipShape(Capsule())
                                        .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
                                }

                                Button {
                                    Task { await toggleShortlist(currentProfile) }
                                } label: {
                                    Text("🔖 Shortlist")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(Color(hex: 0xBE123C))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(LipslayPalette.coral.opacity(0.12))
                                        .clipShape(Capsule())
                                }

                                Button {
                                    selectedProfile = HamsafarBiodataItem(json: currentProfile)
                                } label: {
                                    Text("📄 Biodata")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(LipslayPalette.ink)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(LipslayPalette.surface2)
                                        .clipShape(Capsule())
                                        .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
                                }
                            }

                            Button {
                                performSwipeInterest(currentProfile, deckCount: deck.count)
                            } label: {
                                Text("❤️ Send Interest & Connect (\((swipeIndex % max(1, deck.count)) + 1)/\(deck.count))")
                                    .font(.system(size: 14, weight: .heavy))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(Color(hex: 0xBE123C))
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .disabled(pid.isEmpty)
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(Color(hex: 0xF43F5E).opacity(0.25), lineWidth: 1)
                    )
                    .offset(x: dragOffset.width, y: dragOffset.height * 0.15)
                    .rotationEffect(.degrees(Double(dragOffset.width / 22)))
                    .gesture(
                        DragGesture()
                            .onChanged { val in
                                dragOffset = val.translation
                            }
                            .onEnded { val in
                                if val.translation.width < -105 {
                                    withAnimation(.easeOut(duration: 0.2)) { dragOffset = .zero }
                                    performSwipePass(currentProfile, deckCount: deck.count)
                                } else if val.translation.width > 105 {
                                    withAnimation(.easeOut(duration: 0.2)) { dragOffset = .zero }
                                    performSwipeInterest(currentProfile, deckCount: deck.count)
                                } else {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                        dragOffset = .zero
                                    }
                                }
                            }
                    )
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func performSwipePass(_ profile: LipslayJSON, deckCount: Int) {
        let pid = HamsafarCardHelper.profileId(profile)
        if SessionStore.shared.isLoggedIn && !pid.isEmpty {
            Task {
                _ = try? await api.post("/hamsafar/interest", [
                    "target_id": pid,
                    "profile_id": pid,
                    "action": "pass",
                    "status": "passed"
                ])
            }
        }
        swipeIndex = (swipeIndex + 1) % max(1, deckCount)
    }

    private func performSwipeInterest(_ profile: LipslayJSON, deckCount: Int) {
        Task {
            await sendProposal(
                to: profile,
                text: "Assalamu Alaikum! I liked your Hamsafar biodata and would love to connect respectfully."
            )
            swipeIndex = (swipeIndex + 1) % max(1, deckCount)
        }
    }

    // MARK: - Tab 1: ✨ Matches Grid (`?keyword=` Search)

    private var matchesGridTab: some View {
        let items = filteredProfiles
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundColor(LipslayPalette.mute)
                    TextField("Search keyword (city, profession, sect, caste)…", text: $searchQuery)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await runKeywordAndFilterSearch() }
                        }
                        .onChange(of: searchQuery) { _, q in
                            if q.isEmpty {
                                Task { await loadAll() }
                            }
                        }
                }
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                Button {
                    Task { await runKeywordAndFilterSearch() }
                } label: {
                    Text("Search")
                        .font(.labelMedium)
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .background(Color(hex: 0xBE123C))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal, 16)

            if items.isEmpty {
                emptyCard(
                    icon: "magnifyingglass",
                    title: "No Matches Found",
                    subtitle: "Try broadening your keyword or 10-field filter preferences.",
                    ctaTitle: "Reset Filters",
                    action: {
                        searchQuery = ""
                        quickGenderVipPill = "All"
                        filterState = HamsafarSearchFilter()
                        Task { await loadAll() }
                    }
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, p in
                            hamsafarGridCard(p)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    private func hamsafarGridCard(_ profile: LipslayJSON) -> some View {
        let name = HamsafarCardHelper.displayName(profile)
        let pAge = profile.int("age", default: 26)
        let pCity = profile.string("city", default: "Dubai")
        let pProf = profile.string("profession", default: "Professional")
        let pEdu = profile.string("education", default: "Graduate")
        let pSect = profile.string("sect", default: "Sunni")
        let pMarital = formatHamsafarMaritalStatus(HamsafarCardHelper.maritalStatus(profile))
        let pAvatar = HamsafarCardHelper.photoURL(profile)
        let shouldBlur = HamsafarCardHelper.isBlurredOrLocked(profile)
        let isVerified = HamsafarCardHelper.isVerified(profile)
        let isVip = HamsafarCardHelper.isVip(profile)

        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                HamsafarPortraitView(url: pAvatar, name: name, isLocked: shouldBlur, compact: true)
                    .frame(height: 155)
                    .frame(maxWidth: .infinity)
                    .blur(radius: shouldBlur ? 14 : 0)
                    .clipped()

                HStack {
                    if isVip {
                        Text("👑 VIP")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(.black)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color(hex: 0xF59E0B))
                            .clipShape(Capsule())
                    }
                    Spacer()
                    if isVerified {
                        Text("🛡️ ID")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color(hex: 0x059669))
                            .clipShape(Capsule())
                    }
                }
                .padding(8)
            }
            .frame(height: 155)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(name), \(pAge)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(LipslayPalette.ink)
                    .lineLimit(1)
                Text("📍 \(pCity) • \(pProf)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color(hex: 0xBE123C))
                    .lineLimit(1)
                Text("🎓 \(pEdu) • 🕌 \(pSect) • \(pMarital)")
                    .font(.system(size: 10))
                    .foregroundColor(LipslayPalette.mute)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Button {
                        Task {
                            await sendProposal(
                                to: profile,
                                text: "Assalamu Alaikum! I liked your Hamsafar profile and would love to connect."
                            )
                        }
                    } label: {
                        Text("❤️ Interest")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Color(hex: 0xBE123C))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    Button {
                        Task { await toggleShortlist(profile) }
                    } label: {
                        Text("🔖")
                            .font(.system(size: 11))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(LipslayPalette.pageBg)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(.top, 4)
            }
            .padding(10)
        }
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            selectedProfile = HamsafarBiodataItem(json: profile)
        }
    }

    // MARK: - Tab 2: 💬 Real Hamsafar Inbox (`/hamsafar/messages`)

    private var inboxTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Matrimony Proposals & Messages")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)
                    .padding(.horizontal, 16)

                if inboxThreads.isEmpty {
                    emptyCard(
                        icon: "envelope.open.fill",
                        title: "No Proposals Yet",
                        subtitle: "Send interest on any profile in Swipe or Matches to open a private Hamsafar conversation.",
                        ctaTitle: "Explore Swipe Deck",
                        action: { activeTab = 0 }
                    )
                } else {
                    ForEach(Array(inboxThreads.enumerated()), id: \.offset) { _, t in
                        Button {
                            activeChatPeer = HamsafarBiodataItem(json: t)
                        } label: {
                            HStack(spacing: 12) {
                                HamsafarPortraitView(url: HamsafarCardHelper.photoURL(t), name: HamsafarCardHelper.displayName(t, fallback: "Hamsafar Match"), compact: true)
                                    .frame(width: 48, height: 48)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(HamsafarCardHelper.displayName(t, fallback: "Hamsafar Match"))
                                        .font(.titleSmall)
                                        .foregroundColor(LipslayPalette.ink)
                                    Text(t.string("last_message", default: t.string("message", default: "Tap to open Hamsafar chat")))
                                        .font(.bodySmall)
                                        .foregroundColor(LipslayPalette.mute)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "bubble.left.and.bubble.right.fill")
                                    .font(.caption)
                                    .foregroundColor(Color(hex: 0xBE123C))
                            }
                            .padding(14)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .padding(.horizontal, 16)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    // MARK: - Tab 3: 🔖 Shortlist (`/hamsafar/shortlists`)

    private var shortlistTab: some View {
        ScrollView {
            if shortlistedProfiles.isEmpty {
                emptyCard(
                    icon: "bookmark.fill",
                    title: "No Shortlisted Profiles",
                    subtitle: "Tap 🔖 Shortlist on any profile to save them here for family consultation.",
                    ctaTitle: "Browse Matches",
                    action: { activeTab = 1 }
                )
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(Array(shortlistedProfiles.enumerated()), id: \.offset) { _, p in
                        hamsafarGridCard(p)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }

    // MARK: - Tab 4: 👑 VIP Plans (`LOCK-163` Wallet + Live Stripe via `UniversalCheckoutSheet`, or Read-Only Overview when `!AppConfig.APPLE_SDK_ENABLED`)

    private var vipPlansTab: some View {
        let discountMultiplier = promoApplied ? 0.80 : 1.0
        let goldVal = 199.0 * discountMultiplier
        let platinumVal = 499.0 * discountMultiplier
        let goldFinalPrice = String(format: "%.2f", goldVal)
        let platinumFinalPrice = String(format: "%.2f", platinumVal)
        let isMyVip = myProfile.map { HamsafarCardHelper.isVip($0) } ?? false
        let fallbackTier = isMyVip ? "Gold VIP" : "Free Member"
        let activeTierRaw = myProfile?.string(
            "vip_tier",
            default: myProfile?.string("vip_plan_tier", default: fallbackTier) ?? fallbackTier
        ) ?? fallbackTier
        let activeTierTitle = activeTierRaw.isEmpty ? "Free Member" : activeTierRaw.replacingOccurrences(of: "_", with: " ").capitalized

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("👑 Hamsafar VIP & Royal Matchmaking")
                    .font(.headlineSmall)
                    .foregroundColor(LipslayPalette.ink)
                Text(AppConfig.APPLE_SDK_ENABLED
                     ? "Unlock direct family messaging, verified biodata unblur, and dedicated UAE relationship managers."
                     : "Overview of Hamsafar membership tiers and included family matchmaking benefits.")
                    .font(.bodySmall)
                    .foregroundColor(LipslayPalette.mute)

                if !AppConfig.APPLE_SDK_ENABLED {
                    HStack(spacing: 12) {
                        Image(systemName: isMyVip ? "crown.fill" : "person.crop.circle.badge.checkmark")
                            .font(.title2)
                            .foregroundColor(Color(hex: 0xD97706))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("CURRENT ACCOUNT TIER")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundColor(Color(hex: 0xBE123C))
                            Text(activeTierTitle)
                                .font(.titleSmall)
                                .foregroundColor(LipslayPalette.ink)
                        }
                        Spacer()
                        Text("ACTIVE")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color(hex: 0x059669))
                            .clipShape(Capsule())
                    }
                    .padding(14)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                    vipPlanCard(
                        title: "👑 Gold VIP",
                        badge: myProfile?.string("vip_tier").lowercased().contains("gold") == true ? "YOUR ACTIVE TIER" : "TIER BENEFITS",
                        originalPrice: nil,
                        priceLabel: "Included Tier",
                        features: [
                            "✓ Unlimited Direct Proposals & Private Hamsafar Chat",
                            "✓ Gold VIP Crown Badge & 5x Profile Boost",
                            "✓ See Who Viewed & Shortlisted Your Biodata"
                        ],
                        ctaTitle: nil,
                        action: nil
                    )

                    vipPlanCard(
                        title: "💎 Royal / Platinum Assisted VIP",
                        badge: myProfile?.string("vip_tier").lowercased().contains("platinum") == true || myProfile?.string("vip_tier").lowercased().contains("royal") == true ? "YOUR ACTIVE TIER" : "ROYAL CONCIERGE",
                        originalPrice: nil,
                        priceLabel: "Included Tier",
                        features: [
                            "✓ Everything in Gold VIP + Priority Spotlight",
                            "✓ Dedicated Lipslay Relationship Manager",
                            "✓ Handpicked Curated Introductions & Family Coordination",
                            "✓ 100% Confidential / Private Mode Biodata Control"
                        ],
                        ctaTitle: nil,
                        action: nil
                    )

                    vipPlanCard(
                        title: "Free Member",
                        badge: isMyVip ? "STARTER TIER" : "YOUR ACTIVE TIER",
                        originalPrice: nil,
                        priceLabel: "Complimentary",
                        features: [
                            "✓ Create & publish 18+ verified Hamsafar Biodata",
                            "✓ Browse profiles & shortlist favourites",
                            "✓ Send up to 3 introductory interests per week"
                        ],
                        ctaTitle: nil,
                        action: nil
                    )
                } else {
                    // Promo Code Card
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("🎁 Launch Promo Code")
                                .font(.labelLarge)
                                .foregroundColor(Color(hex: 0xBE123C))
                            Spacer()
                            if promoApplied {
                                Text("20% OFF APPLIED")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color(hex: 0x059669))
                                    .clipShape(Capsule())
                            }
                        }
                        HStack(spacing: 8) {
                            TextField("Enter Promo Code (e.g. LIPSLAY20)", text: $promoCodeInput)
                                .textInputAutocapitalization(.characters)
                                .foregroundColor(LipslayPalette.ink)
                                .padding(10)
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            Button {
                                let code = promoCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                                if code == "LIPSLAY20" || code == "VIP20" || code == "HAMSAFAR20" {
                                    promoApplied = true
                                    statusBanner = "🎉 20% discount code '\(code)' applied!"
                                } else {
                                    promoApplied = false
                                    statusBanner = "Invalid promo code. Try LIPSLAY20 for 20% OFF."
                                }
                            } label: {
                                Text(promoApplied ? "Applied ✓" : "Apply")
                                    .font(.labelLarge)
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(Color(hex: 0xBE123C))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                    .padding(14)
                    .background(LipslayPalette.coral.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                    vipPlanCard(
                        title: "👑 Gold VIP",
                        badge: "MOST POPULAR",
                        originalPrice: promoApplied ? "AED 199" : nil,
                        priceLabel: "AED \(goldFinalPrice)",
                        features: [
                            "✓ Unlimited Direct Proposals & Private Hamsafar Chat",
                            "✓ Gold VIP Crown Badge & 5x Profile Boost",
                            "✓ See Who Viewed & Shortlisted Your Biodata"
                        ],
                        ctaTitle: subscribingPlan == "gold_vip" ? "Processing…" : "Upgrade with Wallet / Stripe — AED \(goldFinalPrice)",
                        action: {
                            guard session.isLoggedIn else {
                                DeepLinks.loginGate.stash(true)
                                return
                            }
                            selectedPlanForCheckout = HamsafarVipPlan(
                                id: "gold_vip",
                                title: "👑 Hamsafar Gold VIP",
                                amountAed: goldFinalPrice,
                                amountValue: goldVal
                            )
                        }
                    )

                    vipPlanCard(
                        title: "💎 Royal / Platinum Assisted VIP",
                        badge: "ROYAL CONCIERGE",
                        originalPrice: promoApplied ? "AED 499" : nil,
                        priceLabel: "AED \(platinumFinalPrice)",
                        features: [
                            "✓ Everything in Gold VIP + Priority Spotlight",
                            "✓ Dedicated Lipslay Relationship Manager",
                            "✓ Handpicked Curated Introductions & Family Coordination",
                            "✓ 100% Confidential / Private Mode Biodata Control"
                        ],
                        ctaTitle: subscribingPlan == "platinum_vip" ? "Processing…" : "Upgrade with Wallet / Stripe — AED \(platinumFinalPrice)",
                        action: {
                            guard session.isLoggedIn else {
                                DeepLinks.loginGate.stash(true)
                                return
                            }
                            selectedPlanForCheckout = HamsafarVipPlan(
                                id: "platinum_vip",
                                title: "💎 Hamsafar Royal Assisted VIP",
                                amountAed: platinumFinalPrice,
                                amountValue: platinumVal
                            )
                        }
                    )

                    vipPlanCard(
                        title: "Free Member",
                        badge: "STARTER TIER",
                        originalPrice: nil,
                        priceLabel: "AED 0 / Forever",
                        features: [
                            "✓ Create & publish 18+ verified Hamsafar Biodata",
                            "✓ Browse profiles & shortlist favourites",
                            "✓ Send up to 3 introductory interests per week"
                        ],
                        ctaTitle: nil,
                        action: nil
                    )
                }
            }
            .padding(16)
        }
    }

    private func vipPlanCard(
        title: String,
        badge: String,
        originalPrice: String?,
        priceLabel: String,
        features: [String],
        ctaTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(badge)
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundColor(Color(hex: 0xBE123C))
                    Text(title)
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if let orig = originalPrice {
                        Text(orig)
                            .font(.labelSmall)
                            .strikethrough()
                            .foregroundColor(LipslayPalette.mute)
                    }
                    Text(priceLabel)
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundColor(Color(hex: 0x059669))
                }
            }
            Divider()
            ForEach(features, id: \.self) { f in
                Text(f)
                    .font(.bodySmall)
                    .foregroundColor(LipslayPalette.ink)
            }
            if let cta = ctaTitle, let act = action {
                Button(action: act) {
                    Text(cta)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color(hex: 0xBE123C))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(.top, 4)
            }
        }
        .padding(16)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    /// LOCK-163 Verified Subscription Activation: ONLY called after Wallet or Stripe 3DS succeeds!
    private func finalizeVipSubscription(
        plan: HamsafarVipPlan,
        paymentMethod: String,
        paymentIntentId: String?,
        sessionId: String?,
        paymentMethodId: String?
    ) async {
        subscribingPlan = plan.id
        selectedPlanForCheckout = nil
        defer { subscribingPlan = nil }

        var payload: [String: Any] = [
            "plan": plan.id,
            "promo_code": promoApplied ? promoCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() : "",
            "payment_method": paymentMethod,
            "amount": plan.amountValue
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
            let res = try await api.post("/hamsafar/membership/subscribe", payload)
            let checkoutUrlStr = res.string("checkout_url", default: res.json("data").string("checkout_url"))
            if !checkoutUrlStr.isEmpty, let url = URL(string: checkoutUrlStr), paymentIntentId == nil && paymentMethod != "wallet" {
                stripeWebModalURL = url
                return
            }
            statusBanner = res.string("message", default: "✅ \(plan.title) activated!")
            await wallet.fetchBalance()
            await loadAll()
        } catch {
            statusBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    // MARK: - Tab 5: 👤 My Hamsafar Biodata + Age KYC (`18+`) + Media Vault (`/hamsafar/me` & `/hamsafar/profile`)

    private var myBiodataTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Age KYC & Identity Shield Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("18+ Age & Emirates ID / Passport KYC", systemImage: "checkmark.shield.fill")
                            .font(.titleSmall)
                            .foregroundColor(Color(hex: 0x059669))
                        Spacer()
                        if !kycVerifiedStatus.isEmpty {
                            Text(kycVerifiedStatus.uppercased())
                                .font(.caption2.weight(.heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color(hex: 0x059669))
                                .clipShape(Capsule())
                        }
                    }

                    Toggle("I confirm I am 18 years of age or older and seeking lawful marriage", isOn: $ageKycConfirmed18Plus)
                        .font(.caption.weight(.semibold))
                        .tint(Color(hex: 0xBE123C))

                    Button {
                        showAgeVerificationSheet = true
                    } label: {
                        HStack {
                            Image(systemName: "person.badge.shield.checkmark.fill")
                            Text("Verify Identity (ID Document + Selfie)")
                                .font(.caption.weight(.bold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                        }
                        .foregroundColor(.white)
                        .padding(12)
                        .background(Color(hex: 0x059669))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 16))

                // Media Vault Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("🔐 Private Media Vault (\(vaultPhotos.count))")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                        Spacer()
                        Button {
                            showMyPhotoVaultSheet = true
                        } label: {
                            Label(blurPhotos ? "Vault Locked" : "Manage Vault", systemImage: blurPhotos ? "lock.fill" : "lock.open.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(Color(hex: 0xBE123C))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(LipslayPalette.coral.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            Text(uploadingPhoto ? "Uploading…" : "+ Add Photo")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color(hex: 0xBE123C))
                                .clipShape(Capsule())
                        }
                        .onChange(of: selectedPhotoItem) { _, newItem in
                            guard let newItem else { return }
                            Task {
                                uploadingPhoto = true
                                defer {
                                    uploadingPhoto = false
                                    selectedPhotoItem = nil
                                }
                                do {
                                    guard let data = try await newItem.loadTransferable(type: Data.self) else {
                                        statusBanner = "Could not read selected photo."
                                        return
                                    }
                                    _ = try await api.postMultipart(
                                        "/hamsafar/photo",
                                        fileData: data,
                                        filename: "hamsafar_\(Int(Date().timeIntervalSince1970)).jpg",
                                        fieldName: "file",
                                        mimeType: "image/jpeg"
                                    )
                                    statusBanner = "✅ Vault photo uploaded!"
                                    await loadAll()
                                } catch {
                                    statusBanner = (error as? ApiError)?.message ?? error.localizedDescription
                                }
                            }
                        }
                    }

                    if !vaultPhotos.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array(vaultPhotos.enumerated()), id: \.offset) { idx, ph in
                                    let url = ph.string("url", default: ph.string("photo_url", default: ph.string("image")))
                                    ZStack(alignment: .topTrailing) {
                                        LipslayAsyncImage(path: url)
                                            .frame(width: 78, height: 96)
                                            .blur(radius: blurPhotos ? 6 : 0)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                        Button {
                                            let targetIdx = idx
                                            Task {
                                                do {
                                                    _ = try await api.delete("/hamsafar/photos/\(targetIdx)")
                                                    if targetIdx < vaultPhotos.count {
                                                        vaultPhotos.remove(at: targetIdx)
                                                    }
                                                } catch {
                                                    statusBanner = (error as? ApiError)?.message ?? error.localizedDescription
                                                }
                                            }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundColor(.white)
                                                .padding(4)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(14)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 16))

                // 5-Step Biodata Editor
                VStack(alignment: .leading, spacing: 10) {
                    Text(myProfile == nil ? "Create Your Hamsafar Biodata" : "Edit Your Hamsafar Biodata")
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(["1. Basic", "2. Career", "3. Faith", "4. Family", "5. Partner"].enumerated()), id: \.offset) { idx, label in
                                Button {
                                    bioStep = idx
                                } label: {
                                    Text(label)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(bioStep == idx ? .white : LipslayPalette.ink)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(bioStep == idx ? Color(hex: 0xBE123C) : LipslayPalette.pageBg)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }

                    Group {
                        switch bioStep {
                        case 0:
                            Picker("Profile For", selection: $gender) {
                                Text("👰 Bride (Female)").tag("female")
                                Text("🤵 Groom (Male)").tag("male")
                            }
                            .pickerStyle(.segmented)
                            biodataField("Display Name", text: $displayName)
                            biodataField("Age (Must be 18+)", text: $age)
                            biodataField("Height (cm)", text: $heightCm)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Marital Status")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(LipslayPalette.mute)
                                Picker("Marital Status", selection: $maritalStatus) {
                                    Text("Never Married").tag("never_married")
                                    Text("Divorced").tag("divorced")
                                    Text("Widowed").tag("widowed")
                                    Text("Awaiting Divorce").tag("awaiting_divorce")
                                }
                                .pickerStyle(.menu)
                                .tint(LipslayPalette.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(LipslayPalette.pageBg)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        case 1:
                            biodataField("Current City (e.g. Dubai)", text: $city)
                            biodataField("Country", text: $country)
                            biodataField("Nationality", text: $nationality)
                            biodataField("Highest Education", text: $education)
                            biodataField("Profession / Designation", text: $profession)
                            biodataField("Monthly Income Range", text: $incomeRange)
                        case 2:
                            biodataField("Religion", text: $religion)
                            biodataField("Sect (e.g. Sunni, Shia)", text: $sect)
                            biodataField("Caste / Tribe (Optional)", text: $caste)
                            biodataField("Mother Tongue", text: $motherTongue)
                            biodataField("Prayer Habit", text: $prayerHabit)
                            biodataField("Diet Preference", text: $halalDiet)
                        case 3:
                            biodataField("Family Values", text: $familyValues)
                            biodataField("Residence / Living Arrangement", text: $livingWithFamily)
                            biodataField("About Myself & Family Background", text: $bio)
                        default:
                            biodataField("Partner Expectations", text: $partnerExpectations)
                            Toggle("Blur Photos Until Proposal Accepted", isOn: $blurPhotos)
                                .font(.bodySmall)
                                .tint(Color(hex: 0xBE123C))
                        }
                    }

                    Button {
                        Task { await saveMyBiodata() }
                    } label: {
                        Text(savingProfile ? "Saving Biodata…" : "💾 Save & Publish Hamsafar Biodata")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color(hex: 0xBE123C))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(savingProfile)
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 18))
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func biodataField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.labelSmall)
                .foregroundColor(LipslayPalette.mute)
            TextField(label, text: text)
                .padding(10)
                .background(LipslayPalette.pageBg)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func emptyCard(icon: String, title: String, subtitle: String, ctaTitle: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundColor(Color(hex: 0xBE123C))
            Text(title)
                .font(.titleMedium)
                .foregroundColor(LipslayPalette.ink)
            Text(subtitle)
                .font(.bodySmall)
                .foregroundColor(LipslayPalette.mute)
                .multilineTextAlignment(.center)
            Button(action: action) {
                Text(ctaTitle)
                    .font(.labelLarge)
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(Color(hex: 0xBE123C))
                    .clipShape(Capsule())
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .padding(16)
    }

    // MARK: - API Calls (Canonical `/hamsafar/me`, `/hamsafar/profile`, `/hamsafar/messages`, `/hamsafar/shortlists`, `/hamsafar/shortlist`, `?keyword=`)

    private func isBlocked(_ item: LipslayJSON) -> Bool {
        let pid = HamsafarCardHelper.profileId(item)
        if !pid.isEmpty && blockedProfileIds.contains(pid) { return true }
        let uid = HamsafarCardHelper.userId(item)
        return uid > 0 && (blockedProfileIds.contains("\(uid)") || blockedProfileIds.contains("hf-u-\(uid)"))
    }

    private func reportProfile(_ profile: LipslayJSON, reason: String) async {
        let pid = HamsafarCardHelper.profileId(profile)
        let name = HamsafarCardHelper.displayName(profile, fallback: "Member")
        guard !pid.isEmpty else {
            statusBanner = "Unable to identify this profile to report."
            return
        }
        do {
            _ = try await api.post("/hamsafar/p/\(pid)/report", ["reason": reason])
            statusBanner = "🛡️ Reported \(name). Our Trust & Safety team reviews all reports within 24 hours."
        } catch {
            statusBanner = (error as? ApiError)?.message ?? "Could not submit report right now."
        }
    }

    private func blockProfile(_ profile: LipslayJSON) async {
        let pid = HamsafarCardHelper.profileId(profile)
        let name = HamsafarCardHelper.displayName(profile, fallback: "Member")
        guard !pid.isEmpty else {
            statusBanner = "Unable to identify this profile to block."
            return
        }
        do {
            _ = try await api.post("/hamsafar/p/\(pid)/block", ["reason": "user_blocked"])
            blockedProfileIds.insert(pid)
            let uid = HamsafarCardHelper.userId(profile)
            if uid > 0 {
                blockedProfileIds.insert("\(uid)")
                blockedProfileIds.insert("hf-u-\(uid)")
            }
            UserDefaults.standard.set(Array(blockedProfileIds), forKey: "hamsafar_blocked_public_ids")
            profiles.removeAll { isBlocked($0) }
            shortlistedProfiles.removeAll { isBlocked($0) }
            inboxThreads.removeAll { isBlocked($0) }
            swipeIndex = 0
            statusBanner = "🚫 Blocked \(name). Their profile and messages are now hidden."
        } catch {
            statusBanner = (error as? ApiError)?.message ?? "Could not block this user right now."
        }
    }

    private func runKeywordAndFilterSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var qItems = filterState.toQueryItems()
        if !q.isEmpty {
            qItems.append(URLQueryItem(name: "keyword", value: q))
        }
        var comps = URLComponents()
        comps.queryItems = qItems
        let suffix = comps.percentEncodedQuery.map { "?\($0)" } ?? ""

        if let res = try? await api.get("/hamsafar/search\(suffix)") {
            let arr = (res.jsonArray("data").isEmpty ? res.jsonArray("profiles") : res.jsonArray("data")).filter { !isBlocked($0) }
            profiles = arr
            return
        }
        if let res = try? await api.get("/hamsafar/feed\(suffix)") {
            let arr = (res.jsonArray("data").isEmpty ? res.jsonArray("profiles") : res.jsonArray("data")).filter { !isBlocked($0) }
            profiles = arr
        }
    }

    private func loadAll() async {
        loading = true
        defer { loading = false }

        // 1. Feed (Zero fake fallback profiles!)
        if let feedRes = try? await api.get("/hamsafar/feed") {
            let list = (feedRes.jsonArray("data").isEmpty ? feedRes.jsonArray("profiles") : feedRes.jsonArray("data"))
                .filter { !isBlocked($0) }
            profiles = list
        } else if let v1Res = try? await api.get("/v1/hamsafar/profiles") {
            profiles = (v1Res.jsonArray("data").isEmpty ? v1Res.jsonArray("profiles") : v1Res.jsonArray("data"))
                .filter { !isBlocked($0) }
        } else {
            profiles = []
        }

        guard session.isLoggedIn else { return }

        // 2. Shortlists (`/hamsafar/shortlists`)
        if let slRes = try? await api.get("/hamsafar/shortlists") {
            let arr = slRes.jsonArray("shortlists").isEmpty ? slRes.jsonArray("data") : slRes.jsonArray("shortlists")
            shortlistedProfiles = arr.filter { !isBlocked($0) }
        }

        // 3. Messages Inbox (`/hamsafar/messages` -> fallback `/hamsafar/inbox`)
        if let msgRes = try? await api.get("/hamsafar/messages") {
            let arr = !msgRes.jsonArray("threads").isEmpty
                ? msgRes.jsonArray("threads")
                : (!msgRes.jsonArray("messages").isEmpty ? msgRes.jsonArray("messages") : msgRes.jsonArray("data"))
            inboxThreads = arr.filter { !isBlocked($0) }
        } else if let inbRes = try? await api.get("/hamsafar/inbox") {
            inboxThreads = inbRes.jsonArray("data").filter { !isBlocked($0) }
        }

        // 4. Own Biodata (`/hamsafar/me`)
        if let myRes = try? await api.get("/hamsafar/me") {
            let p = myRes.json("profile").raw != nil ? myRes.json("profile") : (myRes.json("data").raw != nil ? myRes.json("data") : myRes)
            let myName = HamsafarCardHelper.displayName(p, fallback: "")
            let myPid = HamsafarCardHelper.profileId(p)
            if !myName.isEmpty || !myPid.isEmpty {
                myProfile = p
                displayName = myName.isEmpty ? session.name : myName
                gender = p.string("gender", default: gender)
                if p.int("age") >= 18 { age = "\(p.int("age"))" }
                let rawMarital = HamsafarCardHelper.maritalStatus(p).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if ["never_married", "divorced", "widowed", "awaiting_divorce"].contains(rawMarital) {
                    maritalStatus = rawMarital
                } else if rawMarital == "single" || rawMarital == "never married" {
                    maritalStatus = "never_married"
                } else if rawMarital == "awaiting divorce" {
                    maritalStatus = "awaiting_divorce"
                }
                city = p.string("city", default: city)
                nationality = p.string("nationality", default: nationality)
                profession = p.string("profession", default: profession)
                education = p.string("education", default: education)
                sect = p.string("sect", default: sect)
                motherTongue = p.string("mother_tongue", default: p.string("motherTongue", default: motherTongue))
                familyValues = p.string("family_values", default: p.string("familyValues", default: familyValues))
                bio = p.string("bio", default: p.string("about", default: bio))
                partnerExpectations = p.string("partner_expectations", default: p.string("partnerExpectations", default: partnerExpectations))
                let visStr = p.string("photo_visibility", default: p.string("photoVisibility")).lowercased()
                blurPhotos = p.bool("blur_photos", default: visStr == "blurred" || visStr == "locked" || blurPhotos)
                let rawKyc = [
                    p.string("kycStatus"),
                    p.string("verificationStatus"),
                    p.string("kyc_status"),
                    p.string("verification_status"),
                    myRes.string("kycStatus"),
                    myRes.string("verificationStatus")
                ].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
                if p.bool("is_verified") || rawKyc.lowercased() == "verified" || rawKyc.lowercased() == "approved" {
                    kycVerifiedStatus = "Verified"
                } else if rawKyc.lowercased() == "pending" || rawKyc.lowercased() == "pending_review" {
                    kycVerifiedStatus = "Pending Review"
                } else {
                    kycVerifiedStatus = rawKyc
                }
                vaultPhotos = !p.jsonArray("photos").isEmpty ? p.jsonArray("photos") : myRes.jsonArray("photos")
            }
        }
    }

    private func toggleShortlist(_ profile: LipslayJSON) async {
        guard session.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        let pid = HamsafarCardHelper.profileId(profile)
        guard !pid.isEmpty else {
            statusBanner = "Unable to shortlist this profile."
            return
        }
        do {
            do {
                _ = try await api.post("/hamsafar/p/\(pid)/shortlist", [:])
            } catch {
                _ = try await api.post("/hamsafar/shortlist", ["profile_id": pid, "target_id": pid])
            }
            if !shortlistedProfiles.contains(where: { HamsafarCardHelper.profileId($0) == pid }) {
                shortlistedProfiles.append(profile)
            }
            statusBanner = "🔖 Profile saved to your Hamsafar Shortlist!"
        } catch {
            statusBanner = (error as? ApiError)?.message ?? "Could not shortlist profile right now."
        }
    }

    private func sendProposal(to profile: LipslayJSON, text: String) async {
        guard session.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        let pid = HamsafarCardHelper.profileId(profile)
        let name = HamsafarCardHelper.displayName(profile, fallback: "Hamsafar Match")
        guard !pid.isEmpty else {
            statusBanner = "Unable to send proposal to this profile."
            return
        }
        do {
            _ = try? await api.post("/hamsafar/p/\(pid)/interest", ["message": text])
            _ = try await api.post("/hamsafar/p/\(pid)/message", ["message": text])
            var threadDict = profile.object ?? [:]
            threadDict["peer_name"] = name
            threadDict["last_message"] = text
            let threadEntry = LipslayJSON(threadDict)
            if !inboxThreads.contains(where: { HamsafarCardHelper.profileId($0) == pid }) {
                inboxThreads.insert(threadEntry, at: 0)
            }
            statusBanner = "💌 Proposal & Salam sent to \(name)!"
        } catch {
            statusBanner = (error as? ApiError)?.message ?? "Could not send proposal right now."
        }
    }

    private func saveMyBiodata() async {
        guard session.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        let numericAge = Int(age.trimmingCharacters(in: .whitespaces)) ?? 0
        guard ageKycConfirmed18Plus && numericAge >= 18 else {
            statusBanner = "⚠️ Hamsafar strictly requires members to be 18 years or older."
            return
        }

        savingProfile = true
        defer { savingProfile = false }
        let payload: [String: Any] = [
            "display_name": displayName,
            "gender": gender,
            "age": numericAge,
            "age_kyc_confirmed": true,
            "marital_status": maritalStatus,
            "height_cm": Int(heightCm) ?? 165,
            "city": city,
            "country": country,
            "nationality": nationality,
            "education": education,
            "profession": profession,
            "income_range": incomeRange,
            "religion": religion,
            "sect": sect,
            "caste": caste,
            "mother_tongue": motherTongue,
            "prayer_habit": prayerHabit,
            "halal_diet": halalDiet,
            "family_values": familyValues,
            "living_with_family": livingWithFamily,
            "bio": bio,
            "partner_expectations": partnerExpectations,
            "visibility_mode": visibilityMode,
            "blur_photos": blurPhotos
        ]
        _ = try? await api.post("/hamsafar/profile", payload)
        statusBanner = "✅ Your Hamsafar Matrimony Biodata is live!"
        await loadAll()
    }
}

struct HamsafarVipPlan: Identifiable {
    let id: String
    let title: String
    let amountAed: String
    let amountValue: Double
}

struct HamsafarBiodataItem: Identifiable {
    let id = UUID()
    let json: LipslayJSON
}

// MARK: - 10-Field Hamsafar Filter Drawer

struct HamsafarSearchFilter {
    var minAge: String = ""
    var maxAge: String = ""
    var gender: String = ""
    var city: String = ""
    var nationality: String = ""
    var maritalStatus: String = ""
    var education: String = ""
    var profession: String = ""
    var sect: String = ""
    var motherTongue: String = ""

    var activeCount: Int {
        [minAge, maxAge, gender, city, nationality, maritalStatus, education, profession, sect, motherTongue]
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .count
    }

    func matches(_ p: LipslayJSON) -> Bool {
        let pAge = p.int("age", default: 25)
        if let minA = Int(minAge), pAge < minA { return false }
        if let maxA = Int(maxAge), pAge > maxA { return false }
        if !gender.isEmpty && !p.string("gender").localizedCaseInsensitiveContains(gender) { return false }
        if !city.isEmpty && !p.string("city").localizedCaseInsensitiveContains(city) { return false }
        if !nationality.isEmpty && !p.string("nationality").localizedCaseInsensitiveContains(nationality) { return false }
        if !maritalStatus.isEmpty && !p.string("marital_status").localizedCaseInsensitiveContains(maritalStatus) { return false }
        if !education.isEmpty && !p.string("education").localizedCaseInsensitiveContains(education) { return false }
        if !profession.isEmpty && !p.string("profession").localizedCaseInsensitiveContains(profession) { return false }
        if !sect.isEmpty && !p.string("sect").localizedCaseInsensitiveContains(sect) { return false }
        if !motherTongue.isEmpty && !p.string("mother_tongue").localizedCaseInsensitiveContains(motherTongue) { return false }
        return true
    }

    func toQueryItems() -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if !minAge.isEmpty { items.append(URLQueryItem(name: "min_age", value: minAge)) }
        if !maxAge.isEmpty { items.append(URLQueryItem(name: "max_age", value: maxAge)) }
        if !gender.isEmpty { items.append(URLQueryItem(name: "gender", value: gender)) }
        if !city.isEmpty { items.append(URLQueryItem(name: "city", value: city)) }
        if !nationality.isEmpty { items.append(URLQueryItem(name: "nationality", value: nationality)) }
        if !maritalStatus.isEmpty { items.append(URLQueryItem(name: "marital_status", value: maritalStatus)) }
        if !education.isEmpty { items.append(URLQueryItem(name: "education", value: education)) }
        if !profession.isEmpty { items.append(URLQueryItem(name: "profession", value: profession)) }
        if !sect.isEmpty { items.append(URLQueryItem(name: "sect", value: sect)) }
        if !motherTongue.isEmpty { items.append(URLQueryItem(name: "mother_tongue", value: motherTongue)) }
        return items
    }
}

struct HamsafarTenFieldFilterSheet: View {
    @Binding var filter: HamsafarSearchFilter
    let onApply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Age & Gender") {
                    HStack {
                        TextField("Min Age (18+)", text: $filter.minAge).keyboardType(.numberPad)
                        Divider()
                        TextField("Max Age", text: $filter.maxAge).keyboardType(.numberPad)
                    }
                    Picker("Looking For", selection: $filter.gender) {
                        Text("Any").tag("")
                        Text("Bride (Female)").tag("female")
                        Text("Groom (Male)").tag("male")
                    }
                }
                Section("Location & Background") {
                    TextField("City / Emirate (e.g. Dubai, Abu Dhabi)", text: $filter.city)
                    TextField("Nationality (e.g. Emirati, Pakistani, Indian)", text: $filter.nationality)
                    TextField("Marital Status (e.g. never_married)", text: $filter.maritalStatus)
                    TextField("Mother Tongue (e.g. Arabic, Urdu, English)", text: $filter.motherTongue)
                }
                Section("Education, Career & Faith") {
                    TextField("Education (e.g. Master's, MBBS)", text: $filter.education)
                    TextField("Profession (e.g. Doctor, Engineer)", text: $filter.profession)
                    TextField("Sect (e.g. Sunni, Shia)", text: $filter.sect)
                }
            }
            .navigationTitle("Match Preferences")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") {
                        filter = HamsafarSearchFilter()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Apply") {
                        onApply()
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
    }
}

// MARK: - Real Hamsafar Chat Thread Sheet (`/hamsafar/messages`)

struct HamsafarChatThreadSheet: View {
    let peerProfile: LipslayJSON
    @Environment(\.dismiss) private var dismiss

    @State private var messages: [LipslayJSON] = []
    @State private var draftText = ""
    @State private var isLoading = true
    @State private var isStartingCall = false
    @State private var callStatusBanner: String?

    private let api = AppEnvironment.shared.api

    private var peerId: String {
        HamsafarCardHelper.profileId(peerProfile)
    }

    private var peerName: String {
        HamsafarCardHelper.displayName(peerProfile, fallback: "Hamsafar Match")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let banner = callStatusBanner {
                    Text(banner)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LipslayPalette.danger)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(LipslayPalette.danger.opacity(0.1))
                }

                ScrollView {
                    LazyVStack(spacing: 10) {
                        if isLoading && messages.isEmpty {
                            ProgressView().padding(.top, 30)
                        } else if messages.isEmpty {
                            Text("Start a respectful, family-moderated conversation with \(peerName).")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                                .multilineTextAlignment(.center)
                                .padding(24)
                        } else {
                            ForEach(Array(messages.enumerated()), id: \.offset) { _, msg in
                                let isMine = msg.bool("is_mine") || msg.int("sender_id") == SessionStore.shared.userId
                                HStack {
                                    if isMine { Spacer() }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(msg.string("message", default: msg.string("body")))
                                            .font(.bodySmall)
                                            .foregroundColor(isMine ? .white : LipslayPalette.ink)
                                        Text(msg.string("created_at_human", default: msg.string("created_at", default: "Sent")))
                                            .font(.system(size: 9))
                                            .foregroundColor(isMine ? .white.opacity(0.75) : LipslayPalette.mute)
                                    }
                                    .padding(12)
                                    .background(isMine ? Color(hex: 0xBE123C) : LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                    if !isMine { Spacer() }
                                }
                            }
                        }
                    }
                    .padding(16)
                }

                Divider()
                HStack(spacing: 8) {
                    TextField("Write a respectful message…", text: $draftText)
                        .padding(11)
                        .background(LipslayPalette.surface2)
                        .clipShape(Capsule())
                    Button {
                        Task { await sendMessage() }
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                            .background(Color(hex: 0xBE123C))
                            .clipShape(Circle())
                    }
                    .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(12)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle(peerName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Task { await triggerCall(video: false) }
                    } label: {
                        Image(systemName: "phone.fill")
                            .foregroundColor(Color(hex: 0x059669))
                    }
                    .disabled(isStartingCall)
                    .accessibilityLabel("Voice Call")

                    Button {
                        Task { await triggerCall(video: true) }
                    } label: {
                        Image(systemName: "video.fill")
                            .foregroundColor(Color(hex: 0xBE123C))
                    }
                    .disabled(isStartingCall)
                    .accessibilityLabel("Video Call")

                    Button("Close") { dismiss() }
                }
            }
            .task {
                await loadThread()
            }
        }
    }

    private func triggerCall(video: Bool) async {
        isStartingCall = true
        callStatusBanner = nil
        if let err = await HamsafarCallHelper.startCall(peerProfile: peerProfile, video: video) {
            callStatusBanner = err
        }
        isStartingCall = false
    }

    private func loadThread() async {
        isLoading = true
        defer { isLoading = false }
        if !peerId.isEmpty, let res = try? await api.get("/hamsafar/messages?peer_id=\(peerId)&profile_id=\(peerId)") {
            let arr = !res.jsonArray("messages").isEmpty ? res.jsonArray("messages") : res.jsonArray("data")
            if !arr.isEmpty {
                messages = arr
                return
            }
        }
        let preview = peerProfile.string("last_message")
        if !preview.isEmpty {
            messages = [LipslayJSON(["message": preview, "is_mine": false, "created_at_human": "Recent"])]
        }
    }

    private func sendMessage() async {
        let clean = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        draftText = ""
        messages.append(LipslayJSON(["message": clean, "is_mine": true, "created_at_human": "Just now"]))
        let threadUuid = peerProfile.string("uuid", default: peerProfile.string("thread_uuid", default: peerProfile.string("conversation_uuid")))
        if !threadUuid.isEmpty {
            if (try? await api.post("/hamsafar/messages/\(threadUuid)", ["message": clean])) == nil, !peerId.isEmpty {
                _ = try? await api.post("/hamsafar/p/\(peerId)/message", ["message": clean])
            }
        } else if !peerId.isEmpty {
            _ = try? await api.post("/hamsafar/p/\(peerId)/message", ["message": clean])
        }
    }
}

// MARK: - 5-Tab Full Biodata Detail Sheet + Photo Blur + Printable PDF Export

struct HamsafarProfileDetailView: View {
    let profile: LipslayJSON
    let onShortlist: () -> Void
    let onSendProposal: (String) -> Void
    var onOpenChat: (() -> Void)? = nil
    var onReport: ((String) -> Void)? = nil
    var onBlock: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var detailTab: Int = 0
    @State private var proposalText = "Assalamu Alaikum! I viewed your biodata on Lipslay Hamsafar and would love to connect."
    @State private var exportedPdfURL: URL?
    @State private var showPeerVaultSheet = false
    @State private var dummyVaultPhotos: [LipslayJSON] = []
    @State private var dummyBlurPhotos = true
    @State private var callErrorBanner: String?
    @State private var isStartingCall = false

    private let bioTabs = ["Overview", "Career", "Faith", "Family", "Partner"]

    var body: some View {
        let name = HamsafarCardHelper.displayName(profile)
        let age = profile.int("age", default: 26)
        let city = profile.string("city", default: "Dubai")
        let country = profile.string("country", default: "UAE")
        let profession = profile.string("profession", default: "Professional")
        let education = profile.string("education", default: "Graduate")
        let income = profile.string("income_range", default: "Disclosed on Connect")
        let religion = profile.string("religion", default: "Islam")
        let sect = profile.string("sect", default: "Sunni")
        let prayer = profile.string("prayer_habit", default: "Practicing")
        let marital = formatHamsafarMaritalStatus(HamsafarCardHelper.maritalStatus(profile))
        let nationality = profile.string("nationality", default: "UAE Resident")
        let motherTongue = profile.string("mother_tongue", default: profile.string("motherTongue", default: "Arabic / Urdu / English"))
        let familyVals = profile.string("family_values", default: profile.string("familyValues", default: "Family-Oriented"))
        let bio = profile.string("bio", default: profile.string("about", default: "Educated, practicing and family-oriented individual."))
        let partnerExp = profile.string("partner_expectations", default: profile.string("partnerExpectations", default: "Seeking a pious, educated and caring life partner."))
        let avatar = HamsafarCardHelper.photoURL(profile)
        let shouldBlur = HamsafarCardHelper.isBlurredOrLocked(profile)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ZStack {
                        HamsafarPortraitView(url: avatar, name: name, isLocked: shouldBlur)
                            .frame(height: 260)
                            .frame(maxWidth: .infinity)
                            .blur(radius: shouldBlur ? 18 : 0)
                            .clipShape(RoundedRectangle(cornerRadius: 20))

                        if shouldBlur {
                            VStack(spacing: 8) {
                                Image(systemName: "lock.shield.fill")
                                    .font(.title2)
                                    .foregroundColor(.white)
                                Text("Photos Protected in Media Vault")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                Button {
                                    showPeerVaultSheet = true
                                } label: {
                                    Label("Request Photo Vault Access", systemImage: "key.fill")
                                        .font(.caption.weight(.heavy))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(Color(hex: 0xBE123C))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(16)
                            .background(Color.black.opacity(0.6))
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                    }

                    if let callErr = callErrorBanner {
                        Text(callErr)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.danger)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(name), \(age)")
                                .font(.headlineMedium)
                                .foregroundColor(LipslayPalette.ink)
                            Text("📍 \(city), \(country) • \(profession)")
                                .font(.titleSmall)
                                .foregroundColor(Color(hex: 0xBE123C))
                        }
                        Spacer()
                        if let pdfURL = exportedPdfURL {
                            ShareLink(item: pdfURL) {
                                Label("Share PDF", systemImage: "doc.richtext")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(LipslayPalette.navBlue)
                                    .clipShape(Capsule())
                            }
                        }
                    }

                    // 5-Tab Biodata Selector
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(bioTabs.enumerated()), id: \.offset) { idx, t in
                                Button {
                                    detailTab = idx
                                } label: {
                                    Text(t)
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(detailTab == idx ? .white : LipslayPalette.ink)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(detailTab == idx ? Color(hex: 0xBE123C) : LipslayPalette.surface2)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        switch detailTab {
                        case 0:
                            Text("• Age: \(age) Years")
                            Text("• Marital Status: \(marital)")
                            Text("• Nationality: \(nationality)")
                            Text("• Mother Tongue: \(motherTongue)")
                        case 1:
                            Text("• Education: \(education)")
                            Text("• Profession: \(profession)")
                            Text("• Income: \(income)")
                            Text("• Residence: \(city), \(country)")
                        case 2:
                            Text("• Religion: \(religion)")
                            Text("• Sect: \(sect)")
                            Text("• Prayer Habit: \(prayer)")
                        case 3:
                            Text("• Family Values: \(familyVals)")
                            Text(bio)
                        default:
                            Text(partnerExp)
                        }
                    }
                    .font(.bodySmall)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    TextField("Your introductory message…", text: $proposalText, axis: .vertical)
                        .lineLimit(2...4)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    HStack(spacing: 8) {
                        Button(action: onShortlist) {
                            Text("🔖 Shortlist")
                                .font(.labelLarge)
                                .foregroundColor(Color(hex: 0xBE123C))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 13)
                                .background(LipslayPalette.coral.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        if let onOpenChat {
                            Button(action: onOpenChat) {
                                Text("💬 Chat")
                                    .font(.labelLarge)
                                    .foregroundColor(LipslayPalette.ink)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 13)
                                    .background(LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                        }
                        Button {
                            onSendProposal(proposalText)
                            dismiss()
                        } label: {
                            Text("💌 Send Proposal")
                                .font(.labelLarge)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color(hex: 0xBE123C))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Biodata")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button {
                            onReport?("Inappropriate or misleading biodata")
                            dismiss()
                        } label: {
                            Label("Report Profile", systemImage: "flag")
                        }
                        Button(role: .destructive) {
                            onBlock?()
                            dismiss()
                        } label: {
                            Label("Block User", systemImage: "hand.raised.slash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundColor(LipslayPalette.ink)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            Task {
                                isStartingCall = true
                                callErrorBanner = await HamsafarCallHelper.startCall(peerProfile: profile, video: false)
                                isStartingCall = false
                            }
                        } label: {
                            Image(systemName: "phone.fill")
                                .foregroundColor(Color(hex: 0x059669))
                        }
                        .disabled(isStartingCall)

                        Button {
                            Task {
                                isStartingCall = true
                                callErrorBanner = await HamsafarCallHelper.startCall(peerProfile: profile, video: true)
                                isStartingCall = false
                            }
                        } label: {
                            Image(systemName: "video.fill")
                                .foregroundColor(Color(hex: 0xBE123C))
                        }
                        .disabled(isStartingCall)

                        Button("Close") { dismiss() }
                    }
                }
            }
            .sheet(isPresented: $showPeerVaultSheet) {
                HamsafarPhotoVaultSheet(
                    isOwnVault: false,
                    peerProfile: profile,
                    vaultPhotos: $dummyVaultPhotos,
                    blurPhotos: $dummyBlurPhotos,
                    onStatus: { _ in },
                    onReload: {}
                )
            }
            .onAppear {
                exportedPdfURL = Self.generateBiodataPDF(name: name, age: age, city: city, education: education, profession: profession, sect: sect, bio: bio, expectations: partnerExp)
            }
        }
    }

    private static func generateBiodataPDF(
        name: String,
        age: Int,
        city: String,
        education: String,
        profession: String,
        sect: String,
        bio: String,
        expectations: String
    ) -> URL? {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Hamsafar_Biodata_\(name.replacingOccurrences(of: " ", with: "_")).pdf")
        do {
            try renderer.writePDF(to: url) { ctx in
                ctx.beginPage()
                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: 22),
                    .foregroundColor: UIColor(red: 0.75, green: 0.07, blue: 0.24, alpha: 1.0)
                ]
                let bodyAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 13),
                    .foregroundColor: UIColor.darkGray
                ]
                "Lipslay Hamsafar Official Biodata".draw(in: CGRect(x: 40, y: 40, width: 515, height: 34), withAttributes: titleAttrs)
                let summary = """
                Name: \(name)
                Age: \(age) Years
                City: \(city)
                Education: \(education)
                Profession: \(profession)
                Faith / Sect: \(sect)

                About & Family:
                \(bio)

                Partner Expectations:
                \(expectations)
                """
                summary.draw(in: CGRect(x: 40, y: 90, width: 515, height: 700), withAttributes: bodyAttrs)
            }
            return url
        } catch {
            return nil
        }
    }
}

private func formatHamsafarMaritalStatus(_ raw: String) -> String {
    let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty { return "Never Married" }
    switch clean.lowercased() {
    case "never_married", "never married", "single":
        return "Never Married"
    case "divorced":
        return "Divorced"
    case "widowed", "widow", "widower":
        return "Widowed"
    case "awaiting_divorce", "awaiting divorce":
        return "Awaiting Divorce"
    case "annulled":
        return "Annulled"
    default:
        let formatted = clean
            .replacingOccurrences(of: "_", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .map { $0.lowercased().capitalized }
            .joined(separator: " ")
        return formatted.isEmpty ? "Never Married" : formatted
    }
}

// MARK: - Hamsafar Voice & Video Call Launcher (`POST /hamsafar/chat/init` + `CallCenter.shared.startOutgoingCall`)

@MainActor
enum HamsafarCallHelper {
    static func startCall(peerProfile: LipslayJSON, video: Bool) async -> String? {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return nil
        }

        let peerId = HamsafarCardHelper.profileId(peerProfile)
        let peerUserId = HamsafarCardHelper.userId(peerProfile)
        let peerName = HamsafarCardHelper.displayName(peerProfile, fallback: "Hamsafar Match")
        let peerAvatar = MediaURL.resolve(HamsafarCardHelper.photoURL(peerProfile))

        var resolvedChatUuid = [
            peerProfile.string("conversation_uuid"),
            peerProfile.string("chat_uuid"),
            peerProfile.string("uuid"),
            peerProfile.string("conversation_id")
        ].first(where: { !$0.isEmpty && $0 != "0" }) ?? ""

        let api = AppEnvironment.shared.api
        if resolvedChatUuid.isEmpty || Int(resolvedChatUuid) != nil {
            var initPayload: [String: Any] = [:]
            if !peerId.isEmpty {
                initPayload["profile_id"] = peerId
                initPayload["peer_id"] = peerId
            }
            if peerUserId > 0 {
                initPayload["user_id"] = peerUserId
            }
            if !resolvedChatUuid.isEmpty {
                initPayload["conversation_id"] = resolvedChatUuid
            }

            if let res = try? await api.post("/hamsafar/chat/init", initPayload) {
                let root = res.json("data").object != nil ? res.json("data") : res
                let conv = root.json("conversation").object != nil ? root.json("conversation") : root
                let candidate = [
                    conv.string("uuid"),
                    conv.string("chat_uuid"),
                    conv.string("conversation_uuid"),
                    conv.string("conversation_id"),
                    root.string("uuid"),
                    root.string("chat_uuid"),
                    root.string("conversation_id")
                ].first(where: { !$0.isEmpty && $0 != "0" })
                if let candidate {
                    resolvedChatUuid = candidate
                }
            }
        }

        if resolvedChatUuid.isEmpty, peerUserId > 0 {
            if let openRes = try? await api.post("/messenger/open-user", ["user_id": peerUserId]) {
                let conv = openRes.json("conversation").object != nil
                    ? openRes.json("conversation")
                    : (openRes.json("data").object != nil ? openRes.json("data") : openRes)
                let candidate = conv.string("uuid", default: conv.string("id"))
                if !candidate.isEmpty && candidate != "0" {
                    resolvedChatUuid = candidate
                }
            }
        }

        guard !resolvedChatUuid.isEmpty else {
            return "Unable to initialize Hamsafar call channel. Please send a message first."
        }

        CallCenter.shared.startOutgoingCall(
            chatUuid: resolvedChatUuid,
            peerName: peerName,
            peerAvatar: peerAvatar,
            video: video
        )
        return nil
    }
}

// MARK: - Age & Identity Verification Sheet (`POST /hamsafar/verify-age`)

struct HamsafarAgeVerificationSheet: View {
    let onSubmitted: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var documentPickerItem: PhotosPickerItem?
    @State private var selfiePickerItem: PhotosPickerItem?

    @State private var documentImageData: Data?
    @State private var selfieImageData: Data?
    @State private var showSelfieCamera = false

    @State private var isProcessingImage = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private let api = AppEnvironment.shared.api
    private let maxUploadBytes = 8 * 1024 * 1024

    private var canSubmit: Bool {
        documentImageData != nil && selfieImageData != nil && !isSubmitting && !isProcessingImage
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("18+ National ID & Selfie Verification", systemImage: "checkmark.shield.fill")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.emerald)
                        Text("Upload a clear photo of your National ID / Emirates ID (JPG or PNG) and a clear selfie. Each image is automatically optimized under 8 MB.")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                    if let err = errorMessage, !err.isEmpty {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.danger)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LipslayPalette.danger.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }

                    // 1. ID Document Picker
                    VStack(alignment: .leading, spacing: 10) {
                        Text("1. ID Document (JPG / PNG)")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)

                        PhotosPicker(selection: $documentPickerItem, matching: .images) {
                            verificationThumbnailBox(
                                title: "ID Document",
                                emptyPrompt: "Tap to Choose ID Document",
                                icon: "person.text.rectangle.fill",
                                imageData: documentImageData
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                    // 2. Selfie Picker (PhotosPicker + Camera)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("2. Selfie Verification")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)

                        verificationThumbnailBox(
                            title: "Selfie",
                            emptyPrompt: "Choose a Selfie Photo or Use Camera",
                            icon: "person.crop.circle.badge.checkmark",
                            imageData: selfieImageData
                        )

                        HStack(spacing: 10) {
                            PhotosPicker(selection: $selfiePickerItem, matching: .images) {
                                Label(selfieImageData == nil ? "Choose Selfie" : "Replace Photo", systemImage: "photo.on.rectangle")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(LipslayPalette.ink)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(LipslayPalette.pageBg)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                            .stroke(LipslayPalette.border, lineWidth: 1)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            Button {
                                showSelfieCamera = true
                            } label: {
                                Label("Take Selfie", systemImage: "camera.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(LipslayPalette.coral)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                    AtelierEmeraldButton(
                        title: isSubmitting ? "Submitting Verification…" : "Submit Verification",
                        icon: "checkmark.shield.fill",
                        enabled: canSubmit,
                        busy: isSubmitting
                    ) {
                        Task { await submitVerification() }
                    }
                }
                .padding(16)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("ID Verification")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .onChange(of: documentPickerItem) { _, item in
                guard let item else { return }
                Task { await handlePickedItem(item, isDocument: true) }
            }
            .onChange(of: selfiePickerItem) { _, item in
                guard let item else { return }
                Task { await handlePickedItem(item, isDocument: false) }
            }
            .fullScreenCover(isPresented: $showSelfieCamera) {
                LipslayCameraStudioView(initialMode: .photo, allowVideo: false) { captured in
                    Task { await processCapturedSelfie(captured.data) }
                }
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private func verificationThumbnailBox(
        title: String,
        emptyPrompt: String,
        icon: String,
        imageData: Data?
    ) -> some View {
        VStack(spacing: 8) {
            if let data = imageData, let uiImage = UIImage(data: data) {
                HStack(spacing: 12) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(LipslayPalette.emerald, lineWidth: 1.5)
                        )
                    VStack(alignment: .leading, spacing: 4) {
                        Label("\(title) Ready", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundColor(LipslayPalette.emerald)
                        Text(String(format: "%.2f MB (JPEG)", Double(data.count) / (1024.0 * 1024.0)))
                            .font(.caption2)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    Spacer()
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.title2)
                        .foregroundColor(LipslayPalette.coral)
                    Text(emptyPrompt)
                        .font(.caption.weight(.bold))
                        .foregroundColor(LipslayPalette.ink)
                }
                .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(LipslayPalette.pageBg)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    @MainActor
    private func handlePickedItem(_ item: PhotosPickerItem, isDocument: Bool) async {
        isProcessingImage = true
        errorMessage = nil
        defer { isProcessingImage = false }

        guard let rawData = try? await item.loadTransferable(type: Data.self),
              let compressed = Self.compressJpeg(from: rawData, maxBytes: maxUploadBytes) else {
            errorMessage = "Could not process selected image. Please choose a valid JPG or PNG photo."
            return
        }
        if isDocument {
            documentImageData = compressed
        } else {
            selfieImageData = compressed
        }
    }

    @MainActor
    private func processCapturedSelfie(_ rawData: Data) async {
        isProcessingImage = true
        errorMessage = nil
        defer { isProcessingImage = false }

        guard let compressed = Self.compressJpeg(from: rawData, maxBytes: maxUploadBytes) else {
            errorMessage = "Could not process captured selfie. Please try again."
            return
        }
        selfieImageData = compressed
    }

    private static func compressJpeg(from rawData: Data, maxBytes: Int) -> Data? {
        guard var image = UIImage(data: rawData) else { return nil }
        for quality in [0.85, 0.70, 0.55, 0.40, 0.25] {
            if let jpeg = image.jpegData(compressionQuality: quality), jpeg.count <= maxBytes {
                return jpeg
            }
        }
        var scale: CGFloat = 0.75
        while scale >= 0.2 {
            let newSize = CGSize(
                width: max(1, image.size.width * scale),
                height: max(1, image.size.height * scale)
            )
            let renderer = UIGraphicsImageRenderer(size: newSize)
            let resized = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
            if let jpeg = resized.jpegData(compressionQuality: 0.65), jpeg.count <= maxBytes {
                return jpeg
            }
            image = resized
            scale -= 0.15
        }
        if let finalJpeg = image.jpegData(compressionQuality: 0.2), finalJpeg.count <= maxBytes {
            return finalJpeg
        }
        return nil
    }

    @MainActor
    private func submitVerification() async {
        guard let docData = documentImageData, let selfieData = selfieImageData else {
            errorMessage = "Please select both an ID Document and a Selfie."
            return
        }
        guard docData.count <= maxUploadBytes, selfieData.count <= maxUploadBytes else {
            errorMessage = "Each file must be 8 MB or smaller."
            return
        }

        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        let files: [ApiClient.MultipartFile] = [
            ApiClient.MultipartFile(
                fieldName: "document",
                filename: "document.jpg",
                mimeType: "image/jpeg",
                data: docData
            ),
            ApiClient.MultipartFile(
                fieldName: "selfie",
                filename: "selfie.jpg",
                mimeType: "image/jpeg",
                data: selfieData
            )
        ]

        do {
            let res = try await api.postMultipart(
                "/hamsafar/verify-age",
                files: files,
                extras: ["document_type": "national_id"]
            )
            if res.value("ok").raw != nil && !res.bool("ok", default: true) {
                errorMessage = res.string("message", default: "Verification could not be submitted.")
                return
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onSubmitted()
            dismiss()
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - Media Vault Privacy & Access Request Sheet (`HamsafarPhotoVaultSheet`)

struct HamsafarPhotoVaultSheet: View {
    let isOwnVault: Bool
    let peerProfile: LipslayJSON
    @Binding var vaultPhotos: [LipslayJSON]
    @Binding var blurPhotos: Bool
    let onStatus: (String) -> Void
    let onReload: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isBusy = false
    @State private var accessRequested = false
    @State private var feedbackMessage: String?
    @State private var requestNote = "Assalamu Alaikum! May I request access to view your private Hamsafar photo vault?"

    private let api = AppEnvironment.shared.api

    private var targetId: String {
        HamsafarCardHelper.profileId(peerProfile)
    }

    private var targetName: String {
        HamsafarCardHelper.displayName(peerProfile, fallback: "Member")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if isOwnVault {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Vault Privacy & Blur Lock", systemImage: blurPhotos ? "lock.fill" : "lock.open.fill")
                                .font(.titleSmall)
                                .foregroundColor(Color(hex: 0xBE123C))

                            Text("When locked, your biodata photos remain blurred to other members until you accept their proposal or approve a Photo Vault Access request.")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)

                            Toggle("Blur & Lock My Vault Photos", isOn: Binding(
                                get: { blurPhotos },
                                set: { newVal in
                                    Task { await toggleVaultLock(enabled: newVal) }
                                }
                            ))
                            .font(.subheadline.weight(.semibold))
                            .tint(Color(hex: 0xBE123C))
                            .disabled(isBusy)
                        }
                        .padding(16)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 16))

                        if !vaultPhotos.isEmpty {
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                ForEach(Array(vaultPhotos.enumerated()), id: \.offset) { _, ph in
                                    let url = ph.string("url", default: ph.string("photo_url", default: ph.string("image")))
                                    LipslayAsyncImage(path: url)
                                        .frame(height: 115)
                                        .blur(radius: blurPhotos ? 10 : 0)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                            }
                        } else {
                            Text("No photos in your Media Vault yet. Add photos from the My Hamsafar tab.")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                                .padding()
                        }
                    } else {
                        let avatar = HamsafarCardHelper.photoURL(peerProfile)
                        ZStack {
                            HamsafarPortraitView(url: avatar, name: targetName, isLocked: true)
                                .frame(height: 220)
                                .frame(maxWidth: .infinity)
                                .blur(radius: 18)
                                .clipShape(RoundedRectangle(cornerRadius: 18))

                            VStack(spacing: 8) {
                                Image(systemName: "lock.fill")
                                    .font(.title)
                                    .foregroundColor(.white)
                                Text("\(targetName)'s Photos Are Locked")
                                    .font(.titleSmall)
                                    .foregroundColor(.white)
                                Text("Send a respectful access request to view unblurred vault photos.")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.85))
                                    .multilineTextAlignment(.center)
                            }
                            .padding(16)
                            .background(Color.black.opacity(0.55))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }

                        TextField("Optional message for vault request…", text: $requestNote, axis: .vertical)
                            .lineLimit(2...4)
                            .padding(12)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        Button {
                            Task { await sendVaultAccessRequest() }
                        } label: {
                            HStack {
                                if isBusy { ProgressView().tint(.white) }
                                Label(accessRequested ? "Access Request Sent ✓" : "Request Photo Vault Access", systemImage: "key.fill")
                            }
                            .font(.labelLarge)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(accessRequested ? Color(hex: 0x059669) : Color(hex: 0xBE123C))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(isBusy || accessRequested)
                    }

                    if let msg = feedbackMessage {
                        Text(msg)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Color(hex: 0x059669))
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(hex: 0x059669).opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(16)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle(isOwnVault ? "Private Media Vault" : "Photo Vault Access")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @MainActor
    private func toggleVaultLock(enabled: Bool) async {
        isBusy = true
        let previous = blurPhotos
        blurPhotos = enabled
        defer { isBusy = false }

        let payload: [String: Any] = [
            "blur_photos": enabled,
            "is_locked": enabled,
            "vault_locked": enabled
        ]
        if (try? await api.post("/hamsafar/privacy", payload)) == nil {
            if (try? await api.post("/hamsafar/profile", payload)) == nil {
                blurPhotos = previous
                feedbackMessage = "Unable to update vault lock setting right now."
                return
            }
        }
        let msg = enabled ? "🔐 Photo Vault locked & photos blurred." : "🔓 Photo Vault unlocked."
        feedbackMessage = msg
        onStatus(msg)
        onReload()
    }

    @MainActor
    private func sendVaultAccessRequest() async {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        isBusy = true
        defer { isBusy = false }

        let payload: [String: Any] = [
            "target_id": targetId,
            "profile_id": targetId,
            "peer_id": targetId,
            "message": requestNote.trimmingCharacters(in: .whitespacesAndNewlines)
        ]
        if !targetId.isEmpty {
            _ = try? await api.post("/hamsafar/p/\(targetId)/photo-request", payload)
        }
        accessRequested = true
        let msg = "🔐 Photo Vault Access request sent to \(targetName)!"
        feedbackMessage = msg
        onStatus(msg)
    }
}
