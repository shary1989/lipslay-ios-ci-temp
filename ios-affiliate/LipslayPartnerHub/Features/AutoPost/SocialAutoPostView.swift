import SwiftUI
import UIKit
import AuthenticationServices

/// Studio Segment 1: **1-Click Social Linking & Auto-Post (`SocialAutoPostView`)**
/// Combines **Gear 1 (`⚡ 1-Tap Instant Social Post`)** + **Gear 2 (`🔗 1-Click Connect & Auto-Pilot`)** + **Auto-Post Queue** + **Trending Catalog Offers**.
/// 100% Apple App Store Guideline `3.1.1` & `4.0` compliant (`ASWebAuthenticationSession` for OAuth, `UIPasteboard` + `ShareLink` / `UIActivityViewController` for instant creator sharing, 100% native SwiftUI, zero external checkout links).
struct SocialAutoPostView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @State private var activeGearMode: Int = 0 // 0 = Gear 1 Instant, 1 = Gear 2 Connect & Auto-Pilot
    @State private var oauthCoordinator = SocialOAuthSessionCoordinator()
    @State private var activitySharePayload: ActivitySharePayload?

    private var activePreviewPost: AutoPostQueueItem {
        if let latest = viewModel.latestInstantAutoPost {
            return latest
        }
        let offer = viewModel.offers.first(where: { $0.offerRef == viewModel.instantSelectedOfferRef })
            ?? viewModel.offers.first
            ?? PartnerHubViewModel.curatedStarterCatalog.first
        let code = viewModel.namedPromoCodes.first?.code
            ?? viewModel.currentUser?.partnerCode
            ?? "PARTNER"
        let hookText = offer.map {
            $0.reelHook.isEmpty ? "Booked verified UAE salon-at-home in 60 seconds ✨" : "\($0.reelHook) ✨"
        } ?? "Share verified Lipslay bookings in 60 seconds ✨"
        let captionText = offer.map {
            "\($0.subtitle) Protected by 48-hour escrow buyer protection."
        } ?? "Protected by 48-hour escrow buyer protection."
        let hashtagsText = ["#ad", "#LipslayPartner", offer?.hashtags ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let trackingUrl = offer?.effectiveShareUrl(partnerCode: code)
            ?? "https://lipslay.ae/partner-hub/r/\(code)"
        return AutoPostQueueItem(
            projectId: offer?.projectSlug,
            expertOfferId: offer?.offerRef,
            offerTitle: offer?.title ?? "Lipslay Partner Offer",
            platform: viewModel.instantSelectedPlatform.rawValue,
            language: viewModel.instantSelectedLanguage.rawValue,
            publishMode: "instant",
            status: "ready",
            hook: hookText,
            caption: captionText,
            hashtags: hashtagsText,
            trackingUrl: trackingUrl,
            promoCode: code,
            estimatedPayoutAed: offer.map { max(20.0, $0.estEarningAed) } ?? 0
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                autoPostHeroHeader

                gearSelectorStrip

                if activeGearMode == 0 {
                    gearOneInstantPostSection
                } else {
                    gearTwoAutoPilotConnectSection
                }

                autoPostApprovalQueueSection

                winningProductRadarSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
        .refreshable {
            await viewModel.loadSocialAutoPost()
        }
        .sheet(item: $activitySharePayload) { payload in
            NativeActivityShareSheet(items: payload.items)
        }
    }

    // MARK: - Hero Header

    private var autoPostHeroHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.badge.automatic.fill")
                        .foregroundStyle(PartnerHubTheme.gold)
                    Text("2-GEAR SOCIAL GROWTH ENGINE")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(PartnerHubTheme.gold)
                }
                Spacer()
                Button {
                    viewModel.openContextualHelp(context: "autopost")
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "questionmark.circle.fill")
                        Text("AI Coach")
                    }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.16))
                    .clipShape(Capsule())
                }
            }

            Text("1-Tap Instant Share & Smart Auto-Pilot")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)

            Text("Start posting in 5 seconds with Gear 1, or connect TikTok, Instagram, Facebook, YouTube & Pinterest in Gear 2 with 1–2 posts/day safety caps and Comment-to-DM automation.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.84))

            HStack(spacing: 10) {
                let connectedCount = viewModel.socialAccounts.filter(\.isConnected).count
                Label("\(connectedCount)/5 Accounts Linked", systemImage: "link.circle.fill")
                Spacer()
                Label("#ad Escrow-Verified", systemImage: "checkmark.shield.fill")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(PartnerHubTheme.gold)
        }
        .padding(18)
        .background(PartnerHubTheme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var gearSelectorStrip: some View {
        HStack(spacing: 8) {
            gearPillButton(
                index: 0,
                title: "⚡ Gear 1: 1-Tap Instant Post",
                subtitle: "Zero setup • Copy & open app"
            )
            gearPillButton(
                index: 1,
                title: "🔗 Gear 2: Connect & Auto-Pilot",
                subtitle: "OAuth • @handle • Auto-DM"
            )
        }
    }

    private func gearPillButton(index: Int, title: String, subtitle: String) -> some View {
        let selected = (activeGearMode == index)
        return Button {
            PartnerHaptics.lightImpact()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                activeGearMode = index
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(selected ? .white : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(selected ? .white.opacity(0.82) : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? PartnerHubTheme.royalBlue : PartnerHubTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(selected ? Color.clear : PartnerHubTheme.subtleBorder, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Gear 1: ⚡ 1-Tap Instant Social Post

    private var gearOneInstantPostSection: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("⚡ 1-Tap Instant Social Post", systemImage: "bolt.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(
                        title: "#ad Compliant",
                        icon: "checkmark.seal.fill",
                        tint: PartnerHubTheme.emerald
                    )
                }

                // 1. Offer Picker
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Choose Offer / Specialist to Promote")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Menu {
                        ForEach(viewModel.offers) { offer in
                            Button {
                                viewModel.instantSelectedOfferRef = offer.offerRef
                                Task {
                                    _ = await viewModel.generateInstantSocialPost(offer: offer)
                                }
                            } label: {
                                Text("\(offer.title) (\(offer.commissionDisplayLabel))")
                            }
                        }
                    } label: {
                        let currentTitle = viewModel.offers
                            .first(where: { $0.offerRef == viewModel.instantSelectedOfferRef })?.title
                            ?? activePreviewPost.offerTitle
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.caption)
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                            Text(currentTitle)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                // 2. Language Selector (`UR | AR | EN | TL`)
                VStack(alignment: .leading, spacing: 6) {
                    Text("2. Caption & Hook Language")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(CreatorContentLanguage.allCases) { lang in
                                let isSelected = (viewModel.instantSelectedLanguage == lang)
                                Button {
                                    viewModel.instantSelectedLanguage = lang
                                    Task {
                                        _ = await viewModel.generateInstantSocialPost(language: lang)
                                    }
                                } label: {
                                    Text(lang.label)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isSelected ? .white : PartnerHubTheme.textPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(isSelected ? PartnerHubTheme.navy : PartnerHubTheme.inputBackground)
                                        .clipShape(Capsule())
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(isSelected ? PartnerHubTheme.champagneGold.opacity(0.85) : PartnerHubTheme.cardBorder, lineWidth: isSelected ? 1.2 : 0.8)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // 3. Target Platform Selector
                VStack(alignment: .leading, spacing: 6) {
                    Text("3. Target Social App")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(AutoPostPlatform.instantSharePlatforms) { platform in
                                let active = (viewModel.instantSelectedPlatform == platform)
                                Button {
                                    viewModel.instantSelectedPlatform = platform
                                    PartnerHaptics.lightImpact()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: platform.systemImage)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(platform.displayName)
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                    .foregroundStyle(active ? .white : PartnerHubTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(active ? PartnerHubTheme.royalBlue : PartnerHubTheme.inputBackground)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(active ? PartnerHubTheme.champagneGold.opacity(0.75) : PartnerHubTheme.cardBorder, lineWidth: active ? 1.2 : 0.8)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Generated Copy Preview (`full_copy_text`)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Ready-to-Paste Post Copy (Auto-Copied)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !activePreviewPost.promoCode.isEmpty {
                            PartnerBadgePill(
                                title: "Code: \(activePreviewPost.promoCode.uppercased())",
                                icon: "tag.fill",
                                tint: PartnerHubTheme.gold
                            )
                        }
                    }

                    Text(activePreviewPost.fullCopyText)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(viewModel.instantSelectedLanguage.isRightToLeft ? .trailing : .leading)
                        .frame(
                            maxWidth: .infinity,
                            alignment: viewModel.instantSelectedLanguage.isRightToLeft ? .trailing : .leading
                        )
                        .padding(12)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .textSelection(.enabled)
                }

                // Primary Generate + Copy + Native Share Actions
                HStack(spacing: 8) {
                    Button {
                        Task {
                            if let generated = await viewModel.generateInstantSocialPost() {
                                activitySharePayload = ActivitySharePayload(
                                    items: [generated.fullCopyText]
                                )
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if viewModel.isGeneratingInstantPost {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "bolt.horizontal.circle.fill")
                            }
                            Text(viewModel.isGeneratingInstantPost ? "Generating…" : "Generate, Copy & Share")
                                .font(.footnote.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(PartnerHubTheme.royalBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(viewModel.isGeneratingInstantPost)

                    Button {
                        viewModel.copyTextToClipboard(
                            activePreviewPost.fullCopyText,
                            confirmation: "Copied full Hook + Caption + #ad Link!"
                        )
                    } label: {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                            .frame(width: 46, height: 46)
                            .background(PartnerHubTheme.royalBlue.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Divider()

                // 1-Tap Deep-Link Opener Strip for TikTok, IG Reels, FB Reels, YouTube Shorts & WhatsApp
                VStack(alignment: .leading, spacing: 8) {
                    Text("Copy & Jump Straight Into App:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(AutoPostPlatform.instantSharePlatforms) { platform in
                                Button {
                                    viewModel.launchSocialAppDeepLink(
                                        for: platform,
                                        shareText: activePreviewPost.fullCopyText
                                    )
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: platform.systemImage)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text("Open \(platform.shortName)")
                                            .font(.system(size: 11, weight: .bold))
                                    }
                                    .foregroundStyle(PartnerHubTheme.textPrimary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .background(PartnerHubTheme.gold.opacity(0.20))
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.45), lineWidth: 0.8)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Gear 2: 🔗 1-Click Connect & Auto-Pilot

    private var gearTwoAutoPilotConnectSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("🔗 1-Click Social Account Linking")
                        .font(.headline)
                    Text("Connect via OAuth or Quick-Connect @handle. Capped at 1–2 quality posts/day to protect your organic reach.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if viewModel.isLoadingSocialAutoPost {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            LazyVStack(spacing: 12) {
                ForEach(viewModel.socialAccounts) { account in
                    SocialConnectAccountCard(
                        account: account,
                        isBusy: viewModel.isConnectingSocialPlatform == account.platformEnum.rawValue,
                        onStartOAuth: {
                            if let authURL = await viewModel.requestSocialOAuthUrl(for: account.platformEnum) {
                                oauthCoordinator.start(url: authURL, callbackScheme: "lipslaypartner") { callbackURL in
                                    if let callbackURL {
                                        viewModel.handleIncomingURL(callbackURL)
                                    } else {
                                        Task { await viewModel.loadSocialAutoPost() }
                                    }
                                }
                                return true
                            }
                            return false
                        },
                        onSwitchToInstantShare: {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                activeGearMode = 0
                            }
                            viewModel.instantSelectedPlatform = account.platformEnum
                        },
                        onQuickConnect: { handle, accType, autoPilot, mode, cap, niches, dmEnabled, dmKeyword in
                            Task {
                                _ = await viewModel.quickConnectSocialAccount(
                                    platform: account.platformEnum,
                                    handle: handle,
                                    accountType: accType,
                                    autopilotEnabled: autoPilot,
                                    approvalMode: mode,
                                    postsPerDay: cap,
                                    preferredCategories: niches,
                                    commentDmEnabled: dmEnabled,
                                    commentDmKeyword: dmKeyword
                                )
                            }
                        },
                        onSaveSettings: { updatedAccount in
                            Task {
                                await viewModel.saveSocialAccountSettings(updatedAccount)
                            }
                        },
                        onDisconnect: {
                            Task {
                                await viewModel.disconnectSocialAccount(account)
                            }
                        }
                    )
                }
            }
        }
    }

    // MARK: - Auto-Post Queue (`Approve`, `Post Now`, `Skip`)

    private var autoPostApprovalQueueSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-Post Draft & Approval Queue")
                        .font(.headline)
                    Text("Review AI-prepared niche drafts before publishing (`Approve`, `Post Now`, or `Skip`).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task {
                        _ = await viewModel.generateInstantSocialPost(publishMode: "approve")
                    }
                } label: {
                    Label("New Draft", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(PartnerHubTheme.royalBlue.opacity(0.12))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            if viewModel.autoPostQueue.isEmpty {
                PartnerSectionCard {
                    VStack(spacing: 8) {
                        Image(systemName: "tray.and.arrow.up.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary)
                        Text("Your Approval Queue Is Clear")
                            .font(.subheadline.weight(.bold))
                        Text("Tap 'New Draft' above or enable Gear 2 Auto-Pilot so Lipslay prepares 1–2 high-converting daily posts tailored to your chosen niches.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.autoPostQueue) { item in
                        AutoPostQueueRowCard(
                            item: item,
                            formattedEstPayout: viewModel.formattedWalletAmount(item.estimatedPayoutAed),
                            onApprove: {
                                Task { await viewModel.performAutoPostQueueAction(item: item, action: "approve") }
                            },
                            onPostNow: {
                                Task { await viewModel.performAutoPostQueueAction(item: item, action: "post_now") }
                            },
                            onMarkShared: {
                                Task { await viewModel.performAutoPostQueueAction(item: item, action: "mark_shared") }
                            },
                            onSkip: {
                                Task { await viewModel.performAutoPostQueueAction(item: item, action: "skip") }
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Trending Catalog Offers

    private var winningProductRadarSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Trending Catalog Offers", systemImage: "dot.radiowaves.left.and.right")
                    .font(.headline)
                Spacer()
                PartnerBadgePill(
                    title: "Escrow-Backed",
                    icon: "lock.shield.fill",
                    tint: PartnerHubTheme.emerald
                )
            }

            LazyVStack(spacing: 10) {
                ForEach(viewModel.winningRadar) { radar in
                    PartnerSectionCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                PartnerBadgePill(
                                    title: radar.trendBadge,
                                    tint: PartnerHubTheme.amber
                                )
                                PartnerBadgePill(
                                    title: radar.category,
                                    tint: PartnerHubTheme.royalBlue
                                )
                                Spacer()
                                Text("~\(viewModel.formattedWalletAmount(radar.avgCommissionAed))/booking")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(PartnerHubTheme.emerald)
                            }

                            Text(radar.title)
                                .font(.subheadline.weight(.bold))

                            Text("Hook Hint: \"\(radar.viralHookHint)\"")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            HStack {
                                Label(
                                    "\(AEDFormatter.pct(radar.conversionRatePct)) Click-to-Book CVR",
                                    systemImage: "chart.line.uptrend.xyaxis"
                                )
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)

                                Spacer()

                                Button {
                                    viewModel.instantSelectedOfferRef = radar.offerRef
                                    viewModel.instantSelectedPlatform = AutoPostPlatform.from(radar.recommendedPlatform)
                                    activeGearMode = 0
                                    Task {
                                        _ = await viewModel.generateInstantSocialPost()
                                    }
                                } label: {
                                    Label("⚡ 1-Tap Post", systemImage: "bolt.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(PartnerHubTheme.royalBlue)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Gear 2 Individual Social Account Connect & Settings Card

private struct SocialConnectAccountCard: View {
    let account: ConnectedSocialAccount
    let isBusy: Bool
    let onStartOAuth: () async -> Bool
    let onSwitchToInstantShare: () -> Void
    let onQuickConnect: (String, String, Bool, AutoPostApprovalMode, Int, [String], Bool, String) -> Void
    let onSaveSettings: (ConnectedSocialAccount) -> Void
    let onDisconnect: () -> Void

    @State private var handleInput: String = ""
    @State private var accountType: String = "creator"
    @State private var approvalMode: AutoPostApprovalMode = .oneTapApprove
    @State private var postsPerDay: Int = 1
    @State private var selectedNiches: Set<String> = ["beauty_spa", "experts"]
    @State private var commentDmEnabled: Bool = true
    @State private var commentDmKeyword: String = "LINK"
    @State private var isExpanded: Bool = false
    @State private var showQuickConnectGuide: Bool = false
    @FocusState private var isHandleFieldFocused: Bool

    private static let availableNiches: [(key: String, label: String)] = [
        ("beauty_spa", "Beauty & Spa"),
        ("experts", "Experts"),
        ("shop_b2b", "Shop & B2B"),
        ("matrimony", "Matrimony"),
        ("external_brands", "Web Brands")
    ]

    var body: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: account.platformEnum.systemImage)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(account.isConnected ? PartnerHubTheme.emerald : PartnerHubTheme.navy)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(account.platformEnum.shortName)
                                .font(.subheadline.weight(.bold))
                            PartnerBadgePill(
                                title: account.isConnected ? "Connected" : "Not Linked",
                                icon: account.isConnected ? "checkmark.circle.fill" : "link",
                                tint: account.isConnected ? PartnerHubTheme.emerald : .secondary
                            )
                        }
                        Text(
                            account.isConnected
                                ? "\(account.normalizedHandle) • \(account.approvalModeEnum.label) • \(account.postsPerDay)/day"
                                : "Link via 1-Click OAuth or Quick-Connect @handle"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        PartnerHaptics.lightImpact()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        Text(isExpanded ? "Hide" : (account.isConnected ? "Settings" : "Connect"))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(account.isConnected ? PartnerHubTheme.royalBlue : .white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(account.isConnected ? PartnerHubTheme.royalBlue.opacity(0.12) : PartnerHubTheme.royalBlue)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if isExpanded {
                    Divider()

                    // OAuth 1-Click Button (`ASWebAuthenticationSession`)
                    Button {
                        Task {
                            let started = await onStartOAuth()
                            if !started {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                    showQuickConnectGuide = true
                                }
                                isHandleFieldFocused = true
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isBusy {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "lock.shield.fill")
                            }
                            Text("1-Click Secure \(account.platformEnum.shortName) OAuth")
                                .font(.footnote.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(PartnerHubTheme.navy)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .disabled(isBusy)

                    if showQuickConnectGuide && !account.isConnected {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Direct \(account.platformEnum.shortName) OAuth isn't active yet — enter your `@handle` below to link immediately, or use 1-Tap Native Share!")
                                .font(.caption)
                                .foregroundStyle(PartnerHubTheme.textPrimary)

                            Button {
                                onSwitchToInstantShare()
                            } label: {
                                Label("Open 1-Tap Native Share", systemImage: "square.and.arrow.up")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(PartnerHubTheme.royalBlue)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PartnerHubTheme.royalBlue.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    // Quick-Connect @handle + Account Type
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Or Quick-Connect @handle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            TextField("@yourhandle", text: $handleInput)
                                .focused($isHandleFieldFocused)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.subheadline)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(PartnerHubTheme.inputBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                            Picker("Type", selection: $accountType) {
                                Text("Creator").tag("creator")
                                Text("Business").tag("business")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 145)
                        }
                    }

                    // Approval Mode (`✨ 1-Tap Approve` default vs `🚀 Hands-Free Auto-Pilot`)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Publishing Mode")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Picker("Approval Mode", selection: $approvalMode) {
                            ForEach(AutoPostApprovalMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        Text(approvalMode.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    // Daily Safety Cap (`1–2 posts/day`)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Daily Post Safety Cap")
                                .font(.caption.weight(.semibold))
                            Text("Anti-spam protection (1–2 posts/day max)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("Daily Cap", selection: $postsPerDay) {
                            Text("1 / day").tag(1)
                            Text("2 / day").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 140)
                    }

                    // Preferred Niche Categories
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Preferred Niches")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Self.availableNiches, id: \.key) { niche in
                                    let active = selectedNiches.contains(niche.key)
                                    Button {
                                        if active && selectedNiches.count > 1 {
                                            selectedNiches.remove(niche.key)
                                        } else {
                                            selectedNiches.insert(niche.key)
                                        }
                                    } label: {
                                        Text(niche.label)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(active ? .white : .primary)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(active ? PartnerHubTheme.royalBlue : PartnerHubTheme.inputBackground)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // 💬 Comment-to-DM Keyword Toggle
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $commentDmEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("💬 Comment-to-DM Auto-Link")
                                    .font(.caption.weight(.bold))
                                Text("Auto-prepare your booking link reply when viewers comment your keyword.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(PartnerHubTheme.emerald)

                        if commentDmEnabled {
                            HStack(spacing: 8) {
                                Text("Trigger Keyword:")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                TextField("LINK", text: $commentDmKeyword)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(PartnerHubTheme.inputBackground)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }

                    // Action Buttons (Save / Quick-Connect + Disconnect)
                    HStack(spacing: 8) {
                        Button {
                            let isAuto = (approvalMode == .handsFreeAutoPilot)
                            if account.isConnected {
                                var copy = account
                                if !handleInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    copy.handle = handleInput
                                }
                                copy.accountType = accountType
                                copy.approvalMode = approvalMode.rawValue
                                copy.autopilotEnabled = isAuto
                                copy.postsPerDay = postsPerDay
                                copy.preferredCategories = Array(selectedNiches)
                                copy.commentDmEnabled = commentDmEnabled
                                copy.commentDmKeyword = commentDmKeyword
                                onSaveSettings(copy)
                            } else {
                                onQuickConnect(
                                    handleInput,
                                    accountType,
                                    isAuto,
                                    approvalMode,
                                    postsPerDay,
                                    Array(selectedNiches),
                                    commentDmEnabled,
                                    commentDmKeyword
                                )
                            }
                        } label: {
                            Text(account.isConnected ? "Save Auto-Pilot Settings" : "Activate @handle Link")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(PartnerHubTheme.royalBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        if account.isConnected {
                            Button(role: .destructive, action: onDisconnect) {
                                Image(systemName: "trash")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(PartnerHubTheme.crimson)
                                    .frame(width: 42, height: 42)
                                    .background(PartnerHubTheme.crimson.opacity(0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .onAppear {
            syncFromModel()
        }
        .onChange(of: account) { _, _ in
            syncFromModel()
        }
    }

    private func syncFromModel() {
        handleInput = account.handle
        accountType = account.accountType
        approvalMode = account.approvalModeEnum
        postsPerDay = min(2, max(1, account.postsPerDay))
        if !account.preferredCategories.isEmpty {
            selectedNiches = Set(account.preferredCategories)
        }
        commentDmEnabled = account.commentDmEnabled
        commentDmKeyword = account.commentDmKeyword
    }
}

// MARK: - Queue Item Row Card

private struct AutoPostQueueRowCard: View {
    let item: AutoPostQueueItem
    let formattedEstPayout: String
    let onApprove: () -> Void
    let onPostNow: () -> Void
    let onMarkShared: () -> Void
    let onSkip: () -> Void

    private var statusBadgeColor: Color {
        switch item.status.lowercased() {
        case "approved", "posted", "shared":
            return PartnerHubTheme.emerald
        case "skipped":
            return .secondary
        default:
            return PartnerHubTheme.amber
        }
    }

    var body: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: item.platformEnum.systemImage)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                    Text(item.platformEnum.shortName)
                        .font(.caption.weight(.bold))
                    PartnerBadgePill(
                        title: item.status.replacingOccurrences(of: "_", with: " ").capitalized,
                        tint: statusBadgeColor
                    )
                    Spacer()
                    Text("Est. \(formattedEstPayout)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(PartnerHubTheme.emerald)
                }

                Text(item.offerTitle)
                    .font(.subheadline.weight(.bold))

                Text(item.fullCopyText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .textSelection(.enabled)

                HStack(spacing: 6) {
                    Button(action: onApprove) {
                        Text("Approve")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.emerald)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(PartnerHubTheme.emerald.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(action: onPostNow) {
                        Text("Post Now")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(PartnerHubTheme.royalBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(action: onMarkShared) {
                        Image(systemName: "checkmark.circle")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                            .frame(width: 36, height: 36)
                            .background(PartnerHubTheme.royalBlue.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(action: onSkip) {
                        Text("Skip")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .background(PartnerHubTheme.inputBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Native `ASWebAuthenticationSession` OAuth Coordinator & `UIActivityViewController` Sheet

private struct ActivitySharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct NativeActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

@MainActor
final class SocialOAuthSessionCoordinator: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var currentSession: ASWebAuthenticationSession?

    func start(
        url: URL,
        callbackScheme: String,
        completion: @escaping @MainActor (URL?) -> Void
    ) {
        let session = ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: callbackScheme
        ) { callbackURL, _ in
            Task { @MainActor in
                completion(callbackURL)
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.currentSession = session
        if !session.start() {
            UIApplication.shared.open(url)
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return keyWindow
        }
        if let firstWindow = scenes.flatMap(\.windows).first {
            return firstWindow
        }
        return ASPresentationAnchor()
    }
}
