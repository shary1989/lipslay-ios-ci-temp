import SwiftUI

typealias StudioScreen = PartnerStudioTabView
typealias PartnerStudioView = PartnerStudioTabView

/// Tab 3: Creator Bento Studio — Editorial Serif `"Creator Studio"` Hub (`2x2` Luxury Bento Grid + Live Miniature iPhone Frame `@handle` Bio Mini-Shop Preview + Creator Arsenal Pills) with smooth drill-down & `"← Studio Hub"` back pill into every native Studio tool (`Quick Lead`, `Multi-Live`, `Comment-DM`, `Auto-Post`, `Campaigns`, `Toolkit`, `Academy`, `Link Studio`, `Expert`, `Brands`).
struct PartnerStudioTabView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @ObservedObject private var themeManager = PartnerThemeManager.shared
    @State private var showBioQrStandeeSheet: Bool = false
    @State private var isQuotaDetailsExpanded: Bool = false

    private let bentoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isStudioShowingSubTool {
                    studioSubToolContainer
                } else {
                    creatorBentoStudioHome
                }
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showBioQrStandeeSheet) {
                PartnerQRCodeSheet(
                    title: "\(viewModel.resolvedCreatorHandle) Bio Mini-Shop",
                    subtitle: "Scan to book curated salon & partner picks • Code \(viewModel.resolvedPrimaryPromoCode)",
                    urlString: viewModel.resolvedBioShopUrl,
                    promoCode: viewModel.resolvedPrimaryPromoCode
                )
            }
            .task {
                if viewModel.bioProfile.handle.isEmpty && viewModel.isAuthenticated {
                    await viewModel.loadCreatorToolkit()
                }
                await viewModel.loadSubscriptionStatus()
            }
        }
    }

    // MARK: - Studio Hub Home (`2x2` Bento Grid + Live `@handle` Bio Mini-Shop Preview + Creator Arsenal)

    private var creatorBentoStudioHome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Compact Header Row so Studio Tools Stay Above the Fold
                HStack(alignment: .center, spacing: 8) {
                    Text("Creator Studio")
                        .font(PartnerHubTheme.editorialFont(size: 23, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 6)
                    Button {
                        viewModel.openContextualHelp(context: "studio_hub")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "questionmark.circle")
                                .font(.system(size: 13, weight: .bold))
                            Text("Help")
                                .font(.system(size: 12, weight: .bold))
                                .lineLimit(1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(PartnerHubTheme.cardSurface)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Creator Studio AI Coach")
                }

                // 2x2 Primary Studio Tools Grid — Immediately Above the Fold
                LazyVGrid(columns: bentoColumns, spacing: 12) {
                    CreatorBentoCard(
                        icon: "bolt.badge.automatic.fill",
                        badge: "1-TAP",
                        title: "1-Tap Viral Auto-Post",
                        subtitle: "TikTok, IG, YT & AI Viral Script Remix",
                        accent: PartnerHubTheme.roseCoralSolid
                    ) {
                        viewModel.openStudioTool(.autoPost)
                    }

                    CreatorBentoCard(
                        icon: "dot.radiowaves.left.and.right",
                        badge: "5 CH",
                        title: "5-Channel Multi-Live",
                        subtitle: "Stream once to TT, IG, YT, FB & Lipslay",
                        accent: PartnerHubTheme.velvetOrchid
                    ) {
                        viewModel.openStudioTool(.multiLive)
                    }

                    CreatorBentoCard(
                        icon: "bubble.left.and.exclamationmark.bubble.right.fill",
                        badge: "AUTO",
                        title: "Comment-to-DM Bot",
                        subtitle: "Keyword trigger → instant DM booking link",
                        accent: PartnerHubTheme.amber
                    ) {
                        viewModel.openStudioTool(.commentDm)
                    }

                    CreatorBentoCard(
                        icon: "phone.arrow.up.right.fill",
                        badge: "50% EARN",
                        title: "10s Quick Lead (50%)",
                        subtitle: "Drop client number, concierge closes it",
                        accent: PartnerHubTheme.emerald
                    ) {
                        viewModel.openStudioTool(.quickLead)
                    }
                }

                // Creator Arsenal Pills Row — Above the Fold
                creatorArsenalSection

                // Daily Creator Quests — Actionable Shortcuts to Link Studio, Quick Lead & Reels
                dailyCreatorQuestsCard

                // Find People You Know & Referral Hub Card
                smartContactsHubBannerCard

                // Appearance Mode (`System | Light | Dark`)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: themeManager.isDark ? "moon.stars.fill" : "sun.max.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PartnerHubTheme.champagneGold)
                        Text("Appearance")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                        Spacer()
                    }
                    Picker("Appearance", selection: $themeManager.mode) {
                        Text("System").tag(PartnerThemeMode.system)
                        Text("Light").tag(PartnerThemeMode.light)
                        Text("Dark").tag(PartnerThemeMode.dark)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(14)
                .background(PartnerHubTheme.cardSurface)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
                )

                // Compact Collapsible Cloud Plan & Quotas Strip
                studioCloudQuotaAndPlanCard

                // Live Miniature iPhone Frame `@handle` Bio Mini-Shop Preview Card
                liveBioMiniShopPreviewCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 22)
        }
        .refreshable {
            async let toolkitTask: Void = viewModel.loadCreatorToolkit()
            async let subTask: Void = viewModel.loadSubscriptionStatus()
            _ = await (toolkitTask, subTask)
        }
    }

    // MARK: - Daily Creator Quests Card (Action Shortcuts)

    private var dailyCreatorQuestsCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                    Text("Daily Creator Quests")
                        .font(PartnerHubTheme.editorialFont(size: 17, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Text("SHORTCUTS")
                        .font(.system(size: 9.5, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(PartnerHubTheme.roseCoral.opacity(0.12))
                        .clipShape(Capsule())
                }

                VStack(spacing: 8) {
                    dailyQuestRow(
                        icon: "link.badge.plus",
                        tint: PartnerHubTheme.roseCoralSolid,
                        title: "Create a Tracked Offer Link",
                        subtitle: "Open Link Studio for your Sub-ID share URL"
                    ) {
                        viewModel.openStudioTool(.linkStudio)
                    }

                    dailyQuestRow(
                        icon: "phone.arrow.up.right.fill",
                        tint: PartnerHubTheme.emerald,
                        title: "Send a 10s Quick Lead (50%)",
                        subtitle: "Pass a client inquiry to Lipslay concierge"
                    ) {
                        viewModel.openStudioTool(.quickLead)
                    }

                    dailyQuestRow(
                        icon: "play.square.stack.fill",
                        tint: PartnerHubTheme.velvetOrchid,
                        title: "Explore Partner Reels",
                        subtitle: "Watch top creator briefs and winning hooks"
                    ) {
                        PartnerHaptics.lightImpact()
                        viewModel.selectedTab = .reels
                    }
                }
            }
        }
    }

    private func dailyQuestRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.13))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(PartnerHubTheme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(PartnerHubTheme.subtleSurface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Find People You Know & Referral Card

    private var smartContactsHubBannerCard: some View {
        let contacts = viewModel.smartContactsState
        return Button {
            viewModel.openSmartContactsModal(initialTab: 0)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.rectangle.stack.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.champagneLight)
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("📒 Find People You Know")
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(
                        contacts.totalSynced > 0
                            ? "\(contacts.totalSynced) Connected • \(contacts.inviteContacts.count) Invite & 50% CPA • \(contacts.onLipslayContacts.count) On Lipslay"
                            : "1-Tap ?ref=\(viewModel.resolvedPrimaryPromoCode) Invites • 50% CPA Quick-Lead Match • In-App Chat"
                    )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.80))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 4)

                Text(contacts.permissionStatus == "granted" ? "Open Hub" : "Allow Access")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(PartnerHubTheme.obsidianDeep)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(PartnerHubTheme.champagneGradient)
                    .clipShape(Capsule())
            }
            .padding(14)
            .background(PartnerHubTheme.velvetHeroGradient)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.50), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Collapsible Read-Only Cloud Quota & Plan Card

    private var studioCloudQuotaAndPlanCard: some View {
        let subStatus = viewModel.subscriptionStatus
        let activePlan = subStatus.currentSubscription.planEnum
        let unlock = subStatus.performanceUnlock

        return PartnerSectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Button {
                        PartnerHaptics.lightImpact()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            isQuotaDetailsExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(activePlan.heroBadgeLabel)
                                .font(.system(size: 9.5, weight: .heavy))
                                .foregroundStyle(activePlan == .starter ? PartnerHubTheme.roseCoral : PartnerHubTheme.obsidianDeep)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    activePlan == .starter
                                        ? AnyShapeStyle(PartnerHubTheme.roseCoral.opacity(0.12))
                                        : AnyShapeStyle(PartnerHubTheme.champagneGradient)
                                )
                                .clipShape(Capsule())

                            Text("\(unlock.verifiedBookingsThisMonth)/\(unlock.targetBookings) bookings → Free Pro")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(PartnerHubTheme.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            Image(systemName: isQuotaDetailsExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(PartnerHubTheme.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    Button {
                        viewModel.openCloudPlansSheet()
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            Text("View Plans & Quotas")
                                .lineLimit(1)
                            Text("Plans")
                                .lineLimit(1)
                        }
                        .font(.system(size: 11, weight: .heavy))
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(PartnerHubTheme.createPillGradient)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if isQuotaDetailsExpanded {
                    Divider()
                    VStack(spacing: 9) {
                        ForEach(subStatus.usageMeters.quotaBars) { meter in
                            CreatorQuotaMeterRow(item: meter, compact: true)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Live Miniature iPhone Frame `@handle` Bio Mini-Shop Preview Card

    private var liveBioMiniShopPreviewCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("MY BIO MINI-SHOP")
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(0.8)
                            .foregroundStyle(PartnerHubTheme.roseCoral)
                        Text(viewModel.resolvedBioShopUrl.replacingOccurrences(of: "https://", with: ""))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }

                    Spacer(minLength: 4)

                    // Named Code Copy Pill (Gated for guests)
                    Button {
                        guard viewModel.requireAuthForCreatorShare("Sign in free to claim & copy your personal promo code!") else { return }
                        let code = viewModel.resolvedPrimaryPromoCode
                        viewModel.copyTextToClipboard(
                            code,
                            confirmation: "Named promo code \(code) copied!"
                        )
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "tag.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("Named Code: \(viewModel.resolvedPrimaryPromoCode)")
                                .font(.system(size: 11, weight: .heavy))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(PartnerHubTheme.createPillGradient)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                // Miniature iPhone Frame Mockup
                VStack(spacing: 10) {
                    // Dynamic Island Notch
                    Capsule()
                        .fill(Color.black.opacity(0.86))
                        .frame(width: 72, height: 14)
                        .overlay(
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(PartnerHubTheme.roseCoralSolid)
                                    .frame(width: 5, height: 5)
                                Text("LIVE BIO")
                                    .font(.system(size: 7, weight: .heavy))
                                    .foregroundStyle(.white)
                            }
                        )

                    HStack(spacing: 10) {
                        CreatorStoryRingAvatar(
                            name: viewModel.resolvedCreatorDisplayName,
                            avatarUrl: viewModel.currentUser?.avatarUrl,
                            size: 40,
                            ringWidth: 2.2,
                            showVerifiedBadge: viewModel.isAuthenticated && viewModel.isCertifiedCreator
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(viewModel.resolvedCreatorHandle)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                            Text(viewModel.bioProfile.headline)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.76))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }

                    // Featured Curated Picks inside Mini Phone
                    VStack(spacing: 6) {
                        ForEach(Array(viewModel.offers.prefix(2))) { sampleOffer in
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(PartnerHubTheme.champagneLight)
                                    .frame(width: 24, height: 24)
                                    .background(Color.white.opacity(0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(sampleOffer.title)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text("\(AEDFormatter.aed(max(99, sampleOffer.avgOrderAed), decimals: false)) • \(sampleOffer.commissionDisplayLabel)")
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.72))
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text("Book")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(PartnerHubTheme.obsidianDeep)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(PartnerHubTheme.champagneGradient)
                                    .clipShape(Capsule())
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                .padding(14)
                .background(PartnerHubTheme.velvetHeroGradient)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.38), lineWidth: 2)
                )

                // Copy Bio URL + Customize + Download QR Standee Actions (Gated for guests)
                HStack(spacing: 8) {
                    Button {
                        viewModel.copyBioShopLinkToClipboard(
                            customConfirmation: "Bio-Shop URL copied for Instagram & TikTok bio!"
                        )
                    } label: {
                        Label("Copy Bio URL", systemImage: "doc.on.doc")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(PartnerHubTheme.subtleSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        guard viewModel.requireAuthForCreatorShare("Sign in free to generate your personal Bio-Shop QR Standee!") else { return }
                        PartnerHaptics.lightImpact()
                        showBioQrStandeeSheet = true
                    } label: {
                        Label("Download QR Standee", systemImage: "qrcode")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.obsidianDeep)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(PartnerHubTheme.champagneGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    viewModel.openStudioTool(.toolkit)
                } label: {
                    HStack {
                        Label("Edit @handle, Vanity Promo Codes & AI Hook Scripts", systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(PartnerHubTheme.roseCoral)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Creator Arsenal Pills (`Campaigns`, `Academy`, `Expert Boost`, `Brands`, `Partner Tiers`, `Link Studio`)

    private var creatorArsenalSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Creator Arsenal")
                .font(PartnerHubTheme.editorialFont(size: 18, weight: .semibold))
                .foregroundStyle(PartnerHubTheme.textPrimary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    arsenalPill(title: "Contacts", icon: "person.crop.rectangle.stack.fill") {
                        viewModel.openSmartContactsModal(initialTab: 0)
                    }
                    arsenalPill(title: "Campaigns", icon: "play.rectangle.on.rectangle.fill") {
                        viewModel.openStudioTool(.postAndEarn)
                    }
                    arsenalPill(title: "Academy", icon: "graduationcap.fill") {
                        viewModel.openStudioTool(.academy)
                    }
                    arsenalPill(title: "Expert Boost", icon: "person.crop.circle.badge.checkmark") {
                        viewModel.openStudioTool(.expertBoost)
                    }
                    arsenalPill(title: "Brands", icon: "globe.badge.chevron.backward") {
                        viewModel.openStudioTool(.myBrands)
                    }
                    arsenalPill(title: "Partner Tiers", icon: "crown.fill") {
                        PartnerHaptics.lightImpact()
                        viewModel.selectedTab = .loyaltyVault
                    }
                    arsenalPill(title: "Link Studio", icon: "link.badge.plus") {
                        viewModel.openStudioTool(.linkStudio)
                    }
                    arsenalPill(title: "AI Toolkit", icon: "wand.and.stars") {
                        viewModel.openStudioTool(.toolkit)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func arsenalPill(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PartnerHubTheme.roseCoral)
                Text(title)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(PartnerHubTheme.cardSurface)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Drilled-Down Studio Sub-Tool Container with `"← Studio Hub"` Back Pill

    private var studioSubToolContainer: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        viewModel.returnToStudioHub()
                    } label: {
                        Text("← Studio Hub")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(PartnerHubTheme.obsidian)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    ForEach(PartnerStudioSegment.allCases) { segment in
                        let isSelected = (viewModel.selectedStudioSegment == segment)
                        Button {
                            PartnerHaptics.lightImpact()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                viewModel.selectedStudioSegment = segment
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: segment.systemImage)
                                    .font(.system(size: 11, weight: .bold))
                                Text(segment.rawValue)
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .foregroundStyle(isSelected ? .white : PartnerHubTheme.textPrimary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(
                                isSelected
                                    ? AnyShapeStyle(PartnerHubTheme.createPillGradient)
                                    : AnyShapeStyle(PartnerHubTheme.subtleSurface)
                            )
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .background(PartnerHubTheme.cardSurface)

            Rectangle()
                .fill(PartnerHubTheme.cardBorder)
                .frame(height: 0.8)

            switch viewModel.selectedStudioSegment {
            case .quickLead:
                QuickLeadSalesView()
            case .multiLive:
                MultiLiveStudioView()
            case .commentDm:
                ViralCommentDmView()
            case .autoPost:
                SocialAutoPostView()
            case .postAndEarn:
                PostAndEarnStudioView()
            case .toolkit:
                CreatorToolkitStudioView()
            case .academy:
                CreatorAcademyStudioView()
            case .linkStudio:
                LinkStudioTabView(isEmbedded: true)
            case .expertBoost:
                ExpertBoostTabView(isEmbedded: true)
            case .myBrands:
                MyBrandsStudioView()
            }
        }
    }
}

// MARK: - Luxury Bento Pillar Card

private struct CreatorBentoCard: View {
    let icon: String
    let badge: String
    let title: String
    let subtitle: String
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(accent)
                        .frame(width: 38, height: 38)
                        .background(accent.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Spacer()

                    Text(badge)
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accent.opacity(0.14))
                        .clipShape(Capsule())
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(PartnerHubTheme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .background(
                LinearGradient(
                    colors: [
                        accent.opacity(0.10),
                        PartnerHubTheme.cardSurface
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(accent.opacity(0.28), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Apple Guideline 3.1.1 Safe Read-Only Advertiser Brand Status Tracker (`My Brands`)

private struct MyBrandsStudioView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel

    private let webBrandStudioUrl = "https://lipslay.ae/partner-hub/brand-studio"

    private var projects: [PartnerBrandProjectItem] {
        viewModel.walletSummary.myProjects
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                brandStatusHeroCard

                if !viewModel.isAuthenticated {
                    signInToViewBrandsCard
                } else if projects.isEmpty {
                    emptyBrandsStatusCard
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(projects) { project in
                            BrandProjectStatusCard(project: project)
                        }
                    }
                }

                webPortalComplianceCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(PartnerHubTheme.canvas.ignoresSafeArea())
        .refreshable {
            await viewModel.loadWalletSummary()
        }
    }

    private var brandStatusHeroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "globe.badge.chevron.backward")
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                    Text("ADVERTISER STATUS MONITOR")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                }
                Spacer()
                Text("Read-Only")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Capsule())
            }

            Text("External Website & Brand Attribution Status")
                .font(PartnerHubTheme.editorialFont(size: 20, weight: .semibold))
                .foregroundStyle(.white)

            Text("Monitor DNS verification, HMAC webhook health, campaign balances, and attributed conversions for websites registered under your Lipslay Business account.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.84))
        }
        .padding(18)
        .background(PartnerHubTheme.velvetHeroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.35), lineWidth: 1)
        )
    }

    private var signInToViewBrandsCard: some View {
        PartnerSectionCard {
            VStack(spacing: 12) {
                Image(systemName: "building.2.crop.circle")
                    .font(.system(size: 34))
                    .foregroundStyle(PartnerHubTheme.roseCoral)

                Text("Sign In to Monitor Registered Websites")
                    .font(.headline)

                Text("View live DNS ownership status, webhook telemetry, and conversion counts for external websites linked to your account.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Button {
                    viewModel.showAuthSheet = true
                } label: {
                    Text("Sign In to Partner Hub")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(PartnerHubTheme.roseCoralSolid)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(.vertical, 10)
        }
    }

    private var emptyBrandsStatusCard: some View {
        PartnerSectionCard {
            VStack(spacing: 10) {
                Image(systemName: "safari")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text("No External Websites Registered Yet")
                    .font(.headline)
                Text("Creators do not need an external website to earn commissions—promote any verified offer in Discover for free. Business owners who register external domains on desktop can monitor their live verification & conversion status here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
    }

    /// Strictly read-only desktop URL copier — ZERO external payment/checkout links inside iOS (`Guideline 3.1.1`).
    private var webPortalComplianceCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "desktopcomputer")
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                    Text("Desktop Web Brand Studio Reference")
                        .font(.subheadline.weight(.bold))
                }

                Text("Domain DNS TXT verification, server-to-server webhook keys, and merchant B2B campaign administration are managed on desktop via the Lipslay Web Brand Studio.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(webBrandStudioUrl)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(PartnerHubTheme.roseCoral)
                    .textSelection(.enabled)

                Button {
                    viewModel.copyTextToClipboard(
                        webBrandStudioUrl,
                        confirmation: "Copied Web Brand Studio URL for desktop browser!"
                    )
                } label: {
                    Label("Copy Web Brand Studio URL", systemImage: "doc.on.doc")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(PartnerHubTheme.roseCoral.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }
}

private struct BrandProjectStatusCard: View {
    let project: PartnerBrandProjectItem

    private var statusColor: Color {
        switch project.status.lowercased() {
        case "active", "approved", "live":
            return PartnerHubTheme.emerald
        case "pending_review", "pending":
            return PartnerHubTheme.amber
        case "paused", "suspended", "rejected":
            return PartnerHubTheme.crimson
        default:
            return PartnerHubTheme.roseCoral
        }
    }

    var body: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    PartnerPeerAvatarView(
                        name: project.name,
                        avatarPath: project.logoUrl,
                        size: 42
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(project.name)
                                .font(.subheadline.weight(.bold))
                            Spacer()
                            PartnerBadgePill(
                                title: project.status.replacingOccurrences(of: "_", with: " ").capitalized,
                                tint: statusColor
                            )
                        }
                        Text("\(project.domain) • \(project.commissionDisplay)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    PartnerBadgePill(
                        title: project.domainVerified ? "Domain Verified" : "DNS Pending",
                        icon: project.domainVerified ? "checkmark.seal.fill" : "clock",
                        tint: project.domainVerified ? PartnerHubTheme.emerald : PartnerHubTheme.amber
                    )
                    PartnerBadgePill(
                        title: project.webhookVerified ? "Webhook Verified" : "Webhook Pending",
                        icon: project.webhookVerified ? "bolt.shield.fill" : "antenna.radiowaves.left.and.right",
                        tint: project.webhookVerified ? PartnerHubTheme.emerald : PartnerHubTheme.amber
                    )
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Campaign Balance")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(AEDFormatter.aed(project.escrowBalanceAed))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Verified Conversions")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(AEDFormatter.compactCount(project.conversionsCount))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.emerald)
                    }
                }
            }
        }
    }
}
