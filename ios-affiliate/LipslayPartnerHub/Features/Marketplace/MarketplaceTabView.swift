import SwiftUI
import UIKit

typealias MarketplaceScreen = MarketplaceTabView
typealias MarketplaceView = MarketplaceTabView

/// Tab 1: Influencer Discover Feed — `SparklineSettlementHeroCard`, `5` Story Quick-Launch Bubbles, 2-Column `9:16` Vertical Reel Brief Cards, 6 Canonical Category Filters, Search, Full Verified Catalog, Offer Detail & Calculator Sheet, and High-DPI CoreImage QR Standee Sheet.
struct MarketplaceTabView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @State private var qrInspectOffer: MarketplaceOffer?
    @State private var detailInspectOffer: MarketplaceOffer?

    private let reelGridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var featuredReelOffers: [MarketplaceOffer] {
        Array(viewModel.filteredOffers.prefix(4))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if viewModel.isOfflineCachedMode {
                        offlineRetryBanner
                    }

                    SparklineSettlementHeroCard(
                        availableBalanceAed: viewModel.marketplaceSummary.availableBalanceAed,
                        escrowBalanceAed: viewModel.marketplaceSummary.escrowBalanceAed,
                        escrowHoldHours: viewModel.marketplaceSummary.escrowHoldHours,
                        viewsCount: max(viewModel.bioProfile.totalViews, viewModel.analytics.totalClicks),
                        clicksCount: viewModel.analytics.totalClicks,
                        bookingsCount: max(viewModel.analytics.conversionsCount, viewModel.walletSummary.loyaltyVault.confirmedConversions),
                        sparklinePoints: viewModel.sevenDayAttributionSeries,
                        onSettleTap: {
                            PartnerHaptics.lightImpact()
                            if viewModel.isAuthenticated {
                                viewModel.selectedTab = .wallet
                            } else {
                                viewModel.showAuthSheet = true
                            }
                        }
                    )

                    storyQuickLaunchRow

                    inlineSearchAndFilterStrip

                    if viewModel.isLoadingMarketplace && viewModel.offers.isEmpty {
                        ProgressView("Loading verified creator briefs…")
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else if viewModel.filteredOffers.isEmpty {
                        emptySearchPlaceholder
                    } else {
                        trendingReelBriefsSection

                        nonGuaranteedEstimateDisclaimer

                        PartnerSafeAdMobBannerView(placement: "partner_discover_inline")

                        verifiedPartnerCatalogSection
                    }

                    webAdvertiserPortalFootnote
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                await viewModel.loadMarketplace()
            }
            .sheet(item: $detailInspectOffer) { offer in
                OfferDetailCalculatorSheet(
                    offer: offer,
                    partnerCode: viewModel.currentUser?.partnerCode,
                    isAuthenticated: viewModel.isAuthenticated,
                    onRequireAuth: {
                        detailInspectOffer = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            _ = viewModel.requireAuthForCreatorShare()
                        }
                    },
                    onCopyText: { text, msg in
                        guard viewModel.requireAuthForCreatorShare() else {
                            detailInspectOffer = nil
                            return
                        }
                        viewModel.copyTextToClipboard(text, confirmation: msg)
                    },
                    onOpenQR: { selected in
                        detailInspectOffer = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            guard viewModel.requireAuthForCreatorShare("Sign in free to generate your personal tracked QR Standee!") else { return }
                            qrInspectOffer = selected
                        }
                    },
                    onOpenDirectChat: { selected in
                        detailInspectOffer = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            viewModel.openChatForOffer(selected)
                        }
                    },
                    onOpenLinkStudio: { selected in
                        detailInspectOffer = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            viewModel.openOfferInLinkStudio(selected)
                        }
                    },
                    onOpenPostAndEarn: { selected in
                        detailInspectOffer = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            viewModel.openOfferInPostAndEarn(selected)
                        }
                    },
                    onOpenInstantAutoPost: { selected in
                        detailInspectOffer = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            viewModel.openOfferInInstantAutoPost(selected)
                        }
                    },
                    onOpenQuickLead: { selected in
                        detailInspectOffer = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            viewModel.openQuickLeadModal(preselectedOffer: selected)
                        }
                    }
                )
            }
            .sheet(item: $qrInspectOffer) { offer in
                PartnerQRCodeSheet(
                    title: offer.title,
                    subtitle: "\(offer.projectName) • \(offer.commissionDisplayLabel)",
                    urlString: offer.effectiveShareUrl(partnerCode: viewModel.currentUser?.partnerCode),
                    promoCode: offer.defaultPromoCode ?? viewModel.currentUser?.partnerCode
                )
            }
        }
    }

    // MARK: - 5 Instagram-Story Style Quick-Launch Circular Bubbles

    private var storyQuickLaunchRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                StoryQuickBubbleButton(
                    title: "1-Tap Post",
                    systemIcon: "bolt.fill",
                    iconTint: PartnerHubTheme.roseCoralSolid
                ) {
                    viewModel.openStudioTool(.autoPost)
                }

                StoryQuickBubbleButton(
                    title: "Go Live",
                    systemIcon: "dot.radiowaves.left.and.right",
                    iconTint: PartnerHubTheme.rosePink
                ) {
                    viewModel.openStudioTool(.multiLive)
                }

                StoryQuickBubbleButton(
                    title: "Auto-DM",
                    systemIcon: "bubble.left.and.exclamationmark.bubble.right.fill",
                    iconTint: PartnerHubTheme.velvetOrchid
                ) {
                    viewModel.openStudioTool(.commentDm)
                }

                StoryQuickBubbleButton(
                    title: "50% Lead",
                    systemIcon: "phone.arrow.up.right.fill",
                    iconTint: PartnerHubTheme.emerald
                ) {
                    viewModel.openQuickLeadModal()
                }

                StoryQuickBubbleButton(
                    title: "Bio Shop",
                    systemIcon: "bag.fill",
                    iconTint: PartnerHubTheme.amber
                ) {
                    viewModel.openStudioTool(.toolkit)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Search & 6 Canonical Category Filter Strip

    private var inlineSearchAndFilterStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.textSecondary)

                    TextField("Search salons, specialists, matrimony, or brands…", text: $viewModel.searchQuery)
                        .font(.system(size: 13))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await viewModel.loadMarketplace() }
                        }

                    if !viewModel.searchQuery.isEmpty {
                        Button {
                            viewModel.searchQuery = ""
                            Task { await viewModel.loadMarketplace() }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(PartnerHubTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(PartnerHubTheme.cardSurface)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
                )

                Button {
                    viewModel.openContextualHelp(context: "marketplace")
                } label: {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                        .frame(width: 40, height: 40)
                        .background(PartnerHubTheme.cardSurface)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Creator AI Coach & Help")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PartnerCategory.allCases) { category in
                        let isSelected = (viewModel.selectedPartnerCategory == category)
                        Button {
                            viewModel.selectCategory(category)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: category.systemImage)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(category.label)
                                    .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                            }
                            .foregroundStyle(isSelected ? .white : PartnerHubTheme.textPrimary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(
                                isSelected
                                    ? AnyShapeStyle(PartnerHubTheme.createPillGradient)
                                    : AnyShapeStyle(PartnerHubTheme.cardSurface)
                            )
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isSelected ? Color.clear : PartnerHubTheme.cardBorder,
                                        lineWidth: 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Above-the-Fold 2-Column `9:16` Vertical Reel Brief Cards

    private var trendingReelBriefsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                    Text("Trending 9:16 Reel Briefs")
                        .font(PartnerHubTheme.editorialFont(size: 19, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                }

                Spacer(minLength: 6)

                Menu {
                    ForEach(MarketplaceSortOption.allCases) { option in
                        Button {
                            PartnerHaptics.lightImpact()
                            viewModel.marketplaceSort = option
                        } label: {
                            Label(
                                option.rawValue,
                                systemImage: viewModel.marketplaceSort == option ? "checkmark" : option.systemImage
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(viewModel.marketplaceSort.rawValue)
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(PartnerHubTheme.roseCoral)
                }
            }

            LazyVGrid(columns: reelGridColumns, spacing: 12) {
                ForEach(Array(featuredReelOffers.enumerated()), id: \.element.id) { idx, offer in
                    VerticalReelBriefCard(
                        offer: offer,
                        paletteIndex: idx,
                        fallbackPromoCode: viewModel.resolvedPrimaryPromoCode,
                        partnerCode: viewModel.currentUser?.partnerCode,
                        isAuthenticated: viewModel.isAuthenticated,
                        onShareWhatsApp: {
                            viewModel.shareOfferOnWhatsApp(offer)
                        },
                        onCopyLink: {
                            viewModel.copyOfferTrackedLink(offer)
                        },
                        onInspectOffer: {
                            PartnerHaptics.lightImpact()
                            detailInspectOffer = offer
                        },
                        onCopyCode: { code in
                            guard viewModel.requireAuthForCreatorShare("Sign in free to claim & copy your personal promo code!") else { return }
                            viewModel.copyTextToClipboard(
                                code,
                                confirmation: "Promo code \(code) copied!"
                            )
                        }
                    )
                }
            }
        }
    }

    private var nonGuaranteedEstimateDisclaimer: some View {
        Text("Illustrative commission estimate only. Partner commissions accrue solely on verified, completed customer bookings and orders after the 48h verification window. Individual results vary; no guaranteed income.")
            .font(.system(size: 11))
            .foregroundStyle(PartnerHubTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    // MARK: - Full Verified Partner Offers Feed

    private var verifiedPartnerCatalogSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("All Verified Partner Offers")
                    .font(PartnerHubTheme.editorialFont(size: 18, weight: .semibold))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                Text("\(viewModel.filteredOffers.count) live")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PartnerHubTheme.textSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            LazyVStack(spacing: 12) {
                ForEach(viewModel.filteredOffers) { offer in
                    MarketplaceOfferCard(
                        offer: offer,
                        partnerCode: viewModel.currentUser?.partnerCode,
                        isAuthenticated: viewModel.isAuthenticated,
                        onShareWhatsApp: {
                            viewModel.shareOfferOnWhatsApp(offer)
                        },
                        onCopyLink: {
                            viewModel.copyOfferTrackedLink(offer)
                        },
                        onOpenDetailsAndCalc: {
                            PartnerHaptics.lightImpact()
                            detailInspectOffer = offer
                        },
                        onOpenDirectChat: {
                            viewModel.openChatForOffer(offer)
                        },
                        onOpenQR: {
                            guard viewModel.requireAuthForCreatorShare("Sign in free to generate your personal tracked QR Standee!") else { return }
                            PartnerHaptics.lightImpact()
                            qrInspectOffer = offer
                        },
                        onOpenLinkStudio: {
                            viewModel.openOfferInLinkStudio(offer)
                        }
                    )
                }
            }
        }
    }

    // MARK: - Offline / Cached Catalog Retry Banner

    private var offlineRetryBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(PartnerHubTheme.amber)

            VStack(alignment: .leading, spacing: 2) {
                Text("Offline / Cached Catalog Active")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                Text("Showing saved verified offers. Pull down or tap Retry to sync live rates.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                PartnerHaptics.lightImpact()
                Task { await viewModel.loadMarketplace() }
            } label: {
                Text("Retry")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(PartnerHubTheme.roseCoralSolid)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(PartnerHubTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PartnerHubTheme.amber.opacity(0.45), lineWidth: 1)
        )
    }

    private var emptySearchPlaceholder: some View {
        PartnerSectionCard {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass.circle")
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text("No matching offers")
                    .font(.headline)
                Text("Try clearing your search filter or switching back to All categories.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Reset Filters") {
                    viewModel.selectedPartnerCategory = .all
                    viewModel.marketplaceSort = .recommended
                    viewModel.searchQuery = ""
                    Task { await viewModel.loadMarketplace() }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PartnerHubTheme.roseCoral)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }
    }

    /// Apple Guideline 3.1.1 clarity: free creator app; merchant/advertiser campaign administration lives on the Web Business Portal.
    private var webAdvertiserPortalFootnote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "globe")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(PartnerHubTheme.roseCoral)
                .padding(.top, 2)
            Text("Promoting offers, generating Sub-ID links, and requesting IBAN bank settlements are 100% free for creators. External brand & web advertiser campaigns are configured by merchants on the Lipslay Web Business Portal.")
                .font(.caption2)
                .foregroundStyle(PartnerHubTheme.textSecondary)
        }
        .padding(12)
        .background(PartnerHubTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
        )
    }
}

// MARK: - Obsidian Velvet + Champagne Gold Sparkline Settlement Hero Card

struct SparklineSettlementHeroCard: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    let availableBalanceAed: Double
    let escrowBalanceAed: Double
    let escrowHoldHours: Int
    let viewsCount: Int
    let clicksCount: Int
    let bookingsCount: Int
    let sparklinePoints: [Double]
    let onSettleTap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SETTLEMENT BALANCE")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.9)
                        .foregroundStyle(PartnerHubTheme.champagneLight)

                    Text(viewModel.formattedWalletAmount(availableBalanceAed))
                        .font(.system(size: 25, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Image(systemName: "clock.badge.checkmark.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("Pending (\(escrowHoldHours)h): \(viewModel.formattedWalletAmount(escrowBalanceAed))")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color(red: 110.0 / 255.0, green: 231.0 / 255.0, blue: 183.0 / 255.0))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color(red: 52.0 / 255.0, green: 211.0 / 255.0, blue: 153.0 / 255.0).opacity(0.16))
                    .clipShape(Capsule())
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 8) {
                    Button(action: onSettleTap) {
                        HStack(spacing: 4) {
                            Text("Settle")
                                .font(.system(size: 12, weight: .heavy))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10, weight: .heavy))
                        }
                        .foregroundStyle(PartnerHubTheme.obsidianDeep)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(PartnerHubTheme.champagneGradient)
                        .clipShape(Capsule())
                        .shadow(color: PartnerHubTheme.champagneGold.opacity(0.32), radius: 6, y: 3)
                    }
                    .buttonStyle(.plain)

                    SparklineAreaChart(points: sparklinePoints, lineWidth: 2.2)
                        .frame(width: 96, height: 36)
                }
            }

            Divider()
                .overlay(Color.white.opacity(0.12))

            // Creator Impact Trio (`Views · Clicks · Bookings`)
            HStack(spacing: 8) {
                heroImpactPill(
                    value: AEDFormatter.compactCount(viewsCount),
                    label: "Views",
                    valueTint: .white
                )
                heroImpactPill(
                    value: AEDFormatter.compactCount(clicksCount),
                    label: "Clicks",
                    valueTint: PartnerHubTheme.champagneLight
                )
                heroImpactPill(
                    value: AEDFormatter.compactCount(bookingsCount),
                    label: "Bookings",
                    valueTint: Color(red: 110.0 / 255.0, green: 231.0 / 255.0, blue: 183.0 / 255.0)
                )
            }
        }
        .padding(18)
        .background(PartnerHubTheme.velvetHeroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.45), lineWidth: 1.1)
        )
        .shadow(color: PartnerHubTheme.obsidianDeep.opacity(0.22), radius: 12, y: 5)
    }

    private func heroImpactPill(value: String, label: String, valueTint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .foregroundStyle(valueTint)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.74))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Story Quick-Launch Circular Bubble

private struct StoryQuickBubbleButton: View {
    let title: String
    let systemIcon: String
    let iconTint: Color
    let action: () -> Void

    var body: some View {
        Button {
            PartnerHaptics.lightImpact()
            action()
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .strokeBorder(PartnerHubTheme.storyRingAngularGradient, lineWidth: 2.4)
                        .frame(width: 58, height: 58)

                    Circle()
                        .fill(PartnerHubTheme.cardSurface)
                        .frame(width: 50, height: 50)
                        .shadow(color: Color.black.opacity(0.05), radius: 4, y: 2)

                    Image(systemName: systemIcon)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(iconTint)
                }

                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - `9:16` Vertical Reel Brief Card (TikTok Shop / LTK Editorial Aesthetic)

struct VerticalReelBriefCard: View {
    let offer: MarketplaceOffer
    let paletteIndex: Int
    let fallbackPromoCode: String
    let partnerCode: String?
    var isAuthenticated: Bool = true
    var onShareWhatsApp: () -> Void = {}
    var onCopyLink: () -> Void = {}
    let onInspectOffer: () -> Void
    let onCopyCode: (String) -> Void

    private var resolvedCode: String {
        if let clean = PartnerURLNormalizer.cleanNonNullString(offer.defaultPromoCode) {
            return clean.uppercased()
        }
        return fallbackPromoCode.uppercased()
    }

    private var commissionPillText: String {
        let estVal = max(12.0, offer.estEarningAed)
        return "\(offer.commissionDisplayLabel) · Est. \(AEDFormatter.aed(estVal, decimals: false))"
    }

    private var priceAndCityMetaText: String {
        let pricePart = AEDFormatter.aed(max(99, offer.avgOrderAed), decimals: false)
        if offer.rating > 0 {
            return "\(pricePart) • ★ \(String(format: "%.1f", offer.rating)) • \(offer.city)"
        }
        return "\(pricePart) • \(offer.city)"
    }

    var body: some View {
        ZStack {
            reelBackgroundLayer

            // Editorial vignette for crisp white typography
            LinearGradient(
                colors: [
                    Color.black.opacity(0.28),
                    Color.black.opacity(0.08),
                    Color.black.opacity(0.78)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 8) {
                // Top Frosted Commission Pill + Details Icon
                HStack(spacing: 6) {
                    Text(commissionPillText)
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.46))
                        .clipShape(Capsule())

                    Spacer(minLength: 2)

                    Button(action: onInspectOffer) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.22))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 16)

                // Promo Code Chip
                Button {
                    onCopyCode(resolvedCode)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tag.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text("CODE: \(resolvedCode)")
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(PartnerHubTheme.roseCoralSolid.opacity(0.84))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                // Offer Headline & Price/City Meta (Real Rating Only)
                Button(action: onInspectOffer) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(offer.title)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Text(priceAndCityMetaText)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                // 2 Clear Primary Actions (Gated for guests so unattributed links are never shared)
                HStack(spacing: 6) {
                    Button(action: onShareWhatsApp) {
                        Text("📲 WhatsApp")
                            .font(.system(size: 10.5, weight: .heavy))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(PartnerHubTheme.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(action: onCopyLink) {
                        Text("🔗 Copy")
                            .font(.system(size: 10.5, weight: .heavy))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(PartnerHubTheme.obsidianDeep)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color(red: 250.0 / 255.0, green: 246.0 / 255.0, blue: 242.0 / 255.0).opacity(0.96))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
        .frame(height: 258)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.24), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 8, y: 4)
    }

    @ViewBuilder
    private var reelBackgroundLayer: some View {
        ZStack {
            PartnerHubTheme.reelBackdropGradient(index: paletteIndex)

            if let rawImg = PartnerURLNormalizer.cleanNonNullString(offer.logoUrl ?? offer.chatPeerAvatar),
               let validUrl = URL(string: PartnerHubApiClient.sanitizePublicUrl(rawImg)) {
                AsyncImage(url: validUrl) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                    }
                }
            } else {
                VStack(spacing: 4) {
                    Image(systemName: offer.isExpertSpecialist ? "sparkles" : "crown.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.32))
                    Text(offer.projectName.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
        }
        .clipped()
    }
}

// MARK: - Full Catalog Offer Card

private struct MarketplaceOfferCard: View {
    let offer: MarketplaceOffer
    let partnerCode: String?
    var isAuthenticated: Bool = true
    let onShareWhatsApp: () -> Void
    let onCopyLink: () -> Void
    let onOpenDetailsAndCalc: () -> Void
    let onOpenDirectChat: () -> Void
    let onOpenQR: () -> Void
    let onOpenLinkStudio: () -> Void

    var body: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: onOpenDetailsAndCalc) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 10) {
                            PartnerPeerAvatarView(
                                name: offer.chatPeerName,
                                avatarPath: offer.logoUrl ?? offer.chatPeerAvatar,
                                size: 46
                            )

                            VStack(alignment: .leading, spacing: 5) {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        PartnerBadgePill(
                                            title: offer.isExternalWebsite ? "Web Brand" : (offer.isExpertSpecialist ? "Specialist" : offer.projectName),
                                            icon: offer.isExternalWebsite ? "globe" : (offer.isExpertSpecialist ? "person.fill.checkmark" : "sparkles"),
                                            tint: offer.isExternalWebsite ? PartnerHubTheme.velvetOrchid : PartnerHubTheme.roseCoral
                                        )
                                        PartnerBadgePill(
                                            title: offer.commissionDisplayLabel,
                                            icon: "percent",
                                            tint: PartnerHubTheme.emerald
                                        )
                                        if offer.estEarningAed > 0 {
                                            PartnerBadgePill(
                                                title: "~\(AEDFormatter.aed(offer.estEarningAed, decimals: false))/order",
                                                icon: "sparkles",
                                                tint: PartnerHubTheme.atelierGoldAccent
                                            )
                                        }
                                        if offer.rating > 0 {
                                            PartnerBadgePill(
                                                title: "★ \(String(format: "%.1f", offer.rating))",
                                                tint: PartnerHubTheme.amber
                                            )
                                        }
                                    }
                                }

                                Text(offer.title)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 4)
                        }

                        Text(offer.subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 12) {
                            Label("Pending (\(offer.escrowHours)h)", systemImage: "clock.badge.checkmark")
                            Label("\(offer.cookieDays)d Cookie", systemImage: "clock.arrow.circlepath")
                            Label(offer.city, systemImage: "mappin.and.ellipse")
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                Divider()

                // 2 Clear Primary Buttons: 1-Tap `"📲 WhatsApp"` + `"🔗 Copy Link"` (Guest-gated to Sign In Free first)
                HStack(spacing: 10) {
                    Button(action: onShareWhatsApp) {
                        Text("📲 WhatsApp")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(PartnerHubTheme.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(action: onCopyLink) {
                        Text("🔗 Copy Link")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(PartnerHubTheme.roseCoralSolid)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                // Supporting Creator Tools Row: Calculator, QR, Direct Chat, Custom Sub-ID
                HStack(spacing: 6) {
                    Button(action: onOpenDetailsAndCalc) {
                        actionChipLabel(
                            title: "Calculator",
                            icon: "function",
                            background: PartnerHubTheme.subtleSurface,
                            foreground: PartnerHubTheme.textPrimary
                        )
                    }
                    .buttonStyle(.plain)

                    Button(action: onOpenQR) {
                        actionChipLabel(
                            title: "QR",
                            icon: "qrcode",
                            background: PartnerHubTheme.subtleSurface,
                            foreground: PartnerHubTheme.textPrimary
                        )
                    }
                    .buttonStyle(.plain)

                    Button(action: onOpenDirectChat) {
                        actionChipLabel(
                            title: "Chat",
                            icon: "bubble.left.and.bubble.right.fill",
                            background: PartnerHubTheme.subtleSurface,
                            foreground: PartnerHubTheme.textPrimary
                        )
                    }
                    .buttonStyle(.plain)

                    Button(action: onOpenLinkStudio) {
                        actionChipLabel(
                            title: "Sub-ID",
                            icon: "slider.horizontal.3",
                            background: PartnerHubTheme.subtleSurface,
                            foreground: PartnerHubTheme.textPrimary
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func actionChipLabel(
        title: String,
        icon: String,
        background: Color,
        foreground: Color
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Offer Detail & Interactive Commission Calculator Sheet (`AED 100 – AED 2,000` + `EN / UR / AR / TL` Reel Kit)

struct OfferDetailCalculatorSheet: View {
    let offer: MarketplaceOffer
    let partnerCode: String?
    var isAuthenticated: Bool = true
    var onRequireAuth: () -> Void = {}
    let onCopyText: (String, String) -> Void
    let onOpenQR: (MarketplaceOffer) -> Void
    let onOpenDirectChat: (MarketplaceOffer) -> Void
    let onOpenLinkStudio: (MarketplaceOffer) -> Void
    var onOpenPostAndEarn: (MarketplaceOffer) -> Void = { _ in }
    var onOpenInstantAutoPost: (MarketplaceOffer) -> Void = { _ in }
    var onOpenQuickLead: (MarketplaceOffer) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var simulatedOrderAed: Double = 350.0
    @State private var selectedLanguage: ReelCaptionLanguage = .en

    private var shareUrlString: String {
        offer.effectiveShareUrl(partnerCode: partnerCode)
    }

    private var singleOrderPayoutAed: Double {
        offer.estimatedCreatorPayout(forOrderAmount: simulatedOrderAed)
    }

    private var tenOrdersPayoutAed: Double {
        singleOrderPayoutAed * 10.0
    }

    private var activeCaptionText: String {
        offer.formattedReelKitText(
            language: selectedLanguage,
            overrideUrl: shareUrlString,
            partnerCode: partnerCode
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    offerOverviewHeader

                    earningsCalculatorCard

                    multilingualReelKitCard

                    quickActionsCard
                }
                .padding(16)
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .navigationTitle("Offer & Commission Estimator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                let baseAvg = offer.avgOrderAed > 0 ? offer.avgOrderAed : 350.0
                let clamped = min(2_000.0, max(100.0, (baseAvg / 25.0).rounded() * 25.0))
                simulatedOrderAed = clamped
            }
        }
    }

    private var offerOverviewHeader: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    PartnerPeerAvatarView(
                        name: offer.chatPeerName,
                        avatarPath: offer.logoUrl ?? offer.chatPeerAvatar,
                        size: 54
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            PartnerBadgePill(
                                title: offer.commissionDisplayLabel,
                                icon: "percent",
                                tint: PartnerHubTheme.emerald
                            )
                            PartnerBadgePill(
                                title: "\(offer.escrowHours)h Verified",
                                icon: "checkmark.shield.fill",
                                tint: PartnerHubTheme.roseCoral
                            )
                        }
                        Text(offer.title)
                            .font(.headline)
                        Text("\(offer.projectName) • \(offer.domain) • \(offer.city)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(offer.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Label("\(offer.cookieDays)-Day Cookie", systemImage: "clock.arrow.circlepath")
                    Label("80% Net Creator Share", systemImage: "chart.pie.fill")
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            }
        }
    }

    private var earningsCalculatorCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Creator Commission Estimator", systemImage: "function")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(
                        title: offer.commissionPct > 0 ? "\(AEDFormatter.pct(offer.commissionPct)) Net" : "Fixed Commission",
                        tint: PartnerHubTheme.emerald
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Simulated Customer Order Value")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(AEDFormatter.aed(simulatedOrderAed, decimals: false))
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(PartnerHubTheme.roseCoral)
                    }

                    Slider(
                        value: $simulatedOrderAed,
                        in: 100.0...2_000.0,
                        step: 25.0
                    )
                    .tint(PartnerHubTheme.roseCoral)

                    HStack {
                        Text("AED 100")
                        Spacer()
                        Text("Avg: \(AEDFormatter.aed(max(100, offer.avgOrderAed), decimals: false))")
                        Spacer()
                        Text("AED 2,000")
                    }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("1 Verified Booking")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(AEDFormatter.aed(singleOrderPayoutAed))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(PartnerHubTheme.emerald)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PartnerHubTheme.emerald.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        Text("10 Bookings / Month")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(AEDFormatter.aed(tenOrdersPayoutAed))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PartnerHubTheme.roseCoral.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Text("Illustrative commission estimate only. Partner commissions accrue solely on verified, completed customer bookings and orders after the 48h verification window. Individual results vary; no guaranteed income.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var multilingualReelKitCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Ready-to-Post Reel & Story Caption", systemImage: "film.stack")
                        .font(.headline)
                    Spacer()
                }

                Picker("Caption Language", selection: $selectedLanguage) {
                    ForEach(ReelCaptionLanguage.allCases) { lang in
                        Text(lang.title).tag(lang)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: selectedLanguage) { _, _ in
                    PartnerHaptics.lightImpact()
                }

                if !offer.reelHook.isEmpty && selectedLanguage == .en {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .font(.caption)
                            .foregroundStyle(PartnerHubTheme.atelierGoldAccent)
                        Text("Hook: \(offer.reelHook)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }

                Text(activeCaptionText)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment((selectedLanguage == .en || selectedLanguage == .tl) ? .leading : .trailing)
                    .frame(maxWidth: .infinity, alignment: (selectedLanguage == .en || selectedLanguage == .tl) ? .leading : .trailing)
                    .padding(12)
                    .background(PartnerHubTheme.subtleSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .textSelection(.enabled)

                HStack(spacing: 8) {
                    Button {
                        onCopyText(activeCaptionText, "\(selectedLanguage.rawValue) Reel caption & link copied!")
                    } label: {
                        Label(
                            isAuthenticated ? "Copy Caption + Link" : "Sign In to Copy Link",
                            systemImage: isAuthenticated ? "doc.on.doc" : "person.crop.circle.badge.plus"
                        )
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(PartnerHubTheme.roseCoralSolid)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if isAuthenticated, let shareURL = URL(string: shareUrlString) {
                        ShareLink(
                            item: shareURL,
                            subject: Text(offer.title),
                            message: Text(activeCaptionText)
                        ) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(PartnerHubTheme.roseCoral)
                                .frame(width: 104, height: 44)
                                .background(PartnerHubTheme.roseCoral.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    } else {
                        Button(action: onRequireAuth) {
                            Label("Sign In", systemImage: "person.badge.plus")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(PartnerHubTheme.roseCoral)
                                .frame(width: 104, height: 44)
                                .background(PartnerHubTheme.roseCoral.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    private var quickActionsCard: some View {
        PartnerSectionCard {
            VStack(spacing: 10) {
                Button {
                    onOpenQuickLead(offer)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.heart.fill")
                            .font(.subheadline.weight(.bold))
                        Text("⚡ Drop 10s Quick Lead (50% Commission)")
                            .font(.subheadline.weight(.bold))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(PartnerHubTheme.emerald)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    onOpenInstantAutoPost(offer)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.badge.automatic.fill")
                            .font(.subheadline.weight(.bold))
                        Text("⚡ 1-Tap Social Post")
                            .font(.subheadline.weight(.bold))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(PartnerHubTheme.obsidianDeep)
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(PartnerHubTheme.champagneGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    onOpenPostAndEarn(offer)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.rectangle.on.rectangle.fill")
                            .font(.subheadline.weight(.bold))
                        Text("Open Campaign Brief")
                            .font(.subheadline.weight(.bold))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(PartnerHubTheme.roseCoralSolid)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    onOpenLinkStudio(offer)
                } label: {
                    HStack {
                        Label("Customize Sub-ID & Vanity Code in Studio", systemImage: "wand.and.stars")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(PartnerHubTheme.roseCoral)
                    .padding(.vertical, 6)
                }

                Divider()

                HStack(spacing: 10) {
                    Button {
                        onOpenQR(offer)
                    } label: {
                        Label("High-DPI QR", systemImage: "qrcode")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(PartnerHubTheme.subtleSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Button {
                        onOpenDirectChat(offer)
                    } label: {
                        Label("Chat Directly", systemImage: "bubble.left.and.bubble.right.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(PartnerHubTheme.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }
}

// MARK: - Reusable High-DPI QR Code Sheet (`CoreImage.CIFilter.qrCodeGenerator()`)

struct PartnerQRCodeSheet: View {
    let title: String
    let subtitle: String
    let urlString: String
    let promoCode: String?

    @Environment(\.dismiss) private var dismiss
    @State private var saveStatusMessage: String?
    @State private var photoSaver = PhotoLibraryImageSaver()

    private var safeUrlString: String {
        PartnerURLNormalizer.normalizeShareURL(urlString, offerRef: "proj:lipslay-beauty-spa", partnerCode: promoCode)
    }

    private var qrImage: UIImage {
        QRCodeGenerator.generate(from: safeUrlString, targetDimension: 960)
    }

    private var brandedCardImage: UIImage {
        QRCodeGenerator.renderBrandedCard(urlString: safeUrlString, title: title, promoCode: promoCode)
    }

    private var shareableItem: ShareableQRImage {
        let slug = title
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .prefix(28)
        return ShareableQRImage(uiImage: brandedCardImage, filename: "lipslay-qr-\(slug).png")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 6) {
                        Text(title)
                            .font(PartnerHubTheme.editorialFont(size: 20, weight: .semibold))
                            .multilineTextAlignment(.center)
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)

                    VStack(spacing: 14) {
                        Image(uiImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 240, height: 240)
                            .padding(18)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)

                        if let promoCode = PartnerURLNormalizer.cleanNonNullString(promoCode) {
                            PartnerBadgePill(
                                title: "Promo Code: \(promoCode.uppercased())",
                                icon: "tag.fill",
                                tint: PartnerHubTheme.atelierGoldAccent
                            )
                        }

                        Text(safeUrlString)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                            .textSelection(.enabled)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .background(PartnerHubTheme.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
                    )

                    if let saveStatusMessage {
                        Text(saveStatusMessage)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(PartnerHubTheme.emerald)
                    }

                    VStack(spacing: 10) {
                        ShareLink(
                            item: shareableItem,
                            preview: SharePreview(title, image: Image(uiImage: brandedCardImage))
                        ) {
                            HStack(spacing: 8) {
                                Image(systemName: "qrcode.viewfinder")
                                Text("Share High-DPI QR Standee")
                                    .fontWeight(.semibold)
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(PartnerHubTheme.createPillGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        if let urlObj = URL(string: safeUrlString) {
                            ShareLink(item: urlObj, subject: Text(title)) {
                                HStack(spacing: 8) {
                                    Image(systemName: "square.and.arrow.up")
                                    Text("Share Direct Tracking Link")
                                        .fontWeight(.semibold)
                                }
                                .foregroundStyle(PartnerHubTheme.roseCoral)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(PartnerHubTheme.roseCoral.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }

                        HStack(spacing: 10) {
                            Button {
                                photoSaver.save(brandedCardImage) { error in
                                    if let error {
                                        saveStatusMessage = "Could not save: \(error.localizedDescription)"
                                        PartnerHaptics.warning()
                                    } else {
                                        saveStatusMessage = "Saved high-resolution QR standee to Photos!"
                                        PartnerHaptics.success()
                                    }
                                }
                            } label: {
                                Label("Save to Photos", systemImage: "photo.badge.arrow.down")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .background(PartnerHubTheme.cardSurface)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
                                    )
                            }

                            Button {
                                UIPasteboard.general.string = safeUrlString
                                saveStatusMessage = "Tracking link copied to clipboard!"
                                PartnerHaptics.success()
                            } label: {
                                Label("Copy Link", systemImage: "doc.on.doc")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .background(PartnerHubTheme.cardSurface)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
                                    )
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .navigationTitle("Creator QR Standee")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
