import SwiftUI

/// Tab 4: Partner Tiers & Milestones — Luxury `AmbassadorArcGauge` (Live Partner Tier Progress), Creator Milestones checklist, Partner Tier Progress summary, and itemized Brand Campaign Credits from verified sales.
struct LoyaltyVaultTabView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @State private var showPowerPassSheet: Bool = false

    private var vault: CreatorLoyaltyVaultSummary {
        viewModel.walletSummary.loyaltyVault
    }

    private var activeMilestones: [CreatorMilestoneItem] {
        if !vault.milestones.isEmpty {
            return vault.milestones
        }
        return CreatorMilestoneItem.defaultChecklist(
            confirmedConversions: vault.confirmedConversions,
            isAuthenticated: viewModel.isAuthenticated
        )
    }

    private var nextTierDisplayLabel: String {
        if let next = vault.nextTier {
            return next == .ambassador ? "Platinum Ambassador Tier" : "\(next.rawValue) Tier"
        }
        if vault.currentTier == .starter {
            return "Rising Tier"
        }
        return "Platinum Ambassador Tier"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    topNavigationRow

                    creatorTierHeroCard

                    powerPassOverviewCard

                    tierProgressSummaryCard

                    creatorMilestonesChecklistCard

                    tierLadderCard

                    brandCampaignCreditsCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 22)
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                async let w: Void = viewModel.loadWalletSummary()
                async let v: Void = viewModel.loadVipLoyaltyStatus()
                _ = await (w, v)
            }
            .task {
                if viewModel.isAuthenticated {
                    await viewModel.loadVipLoyaltyStatus()
                }
            }
            .sheet(isPresented: $showPowerPassSheet) {
                PartnerPowerPassOverviewSheet()
                    .environmentObject(viewModel)
            }
        }
    }

    private var backDestinationTab: PartnerHubTab {
        viewModel.previousTab == .loyaltyVault ? .wallet : viewModel.previousTab
    }

    private var backDestinationTitle: String {
        switch backDestinationTab {
        case .studio: return "← Studio"
        case .wallet: return "← Wallet"
        case .marketplace: return "← Discover"
        case .reels: return "← Reels"
        case .chats: return "← Chats"
        case .loyaltyVault: return "← Wallet"
        }
    }

    private var topNavigationRow: some View {
        HStack {
            Button {
                PartnerHaptics.lightImpact()
                viewModel.selectedTab = backDestinationTab
            } label: {
                Text(backDestinationTitle)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(PartnerHubTheme.cardSurface)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)

            Spacer()

            Text("Partner Tiers & Milestones")
                .font(PartnerHubTheme.editorialFont(size: 19, weight: .semibold))
                .foregroundStyle(PartnerHubTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer()

            Color.clear
                .frame(width: 68, height: 1)
        }
    }

    // MARK: - Creator Tier & Ambassador Arc Gauge Hero Card

    private var creatorTierHeroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 8) {
                    CreatorStoryRingAvatar(
                        name: viewModel.resolvedCreatorDisplayName,
                        avatarUrl: viewModel.currentUser?.avatarUrl,
                        size: 40,
                        ringWidth: 2.2,
                        showVerifiedBadge: viewModel.isAuthenticated && viewModel.isCertifiedCreator
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text("👑 CREATOR PARTNER")
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(0.8)
                            .foregroundStyle(PartnerHubTheme.champagneLight)
                        Text("\(vault.currentTier.rawValue) Partner")
                            .font(PartnerHubTheme.editorialFont(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                Spacer()
                Text(vault.perkLabel)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.champagneLight)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Capsule())
            }

            HStack(alignment: .center, spacing: 16) {
                AmbassadorArcGauge(
                    progress: vault.boosterProgressRatio,
                    currentTierLabel: vault.currentTier.rawValue,
                    nextTierLabel: nextTierDisplayLabel,
                    centerMetric: "\(vault.confirmedConversions)/\(max(5, vault.nextTierTargetConversions))",
                    captionLabel: "Bookings",
                    size: 122
                )

                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tier Credits Accrued")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                        Text(AEDFormatter.aed(vault.totalCashbackEarnedAed))
                            .font(.system(size: 21, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Verified Conversions")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                        Text("\(vault.confirmedConversions) (\(AEDFormatter.aed(vault.verifiedBrandSalesAed, decimals: false)))")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(PartnerHubTheme.champagneLight)
                    }
                }
                Spacer(minLength: 0)
            }

            Text(vault.poolFundingNote)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.82))
        }
        .padding(18)
        .background(PartnerHubTheme.velvetHeroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.45), lineWidth: 1.1)
        )
    }

    // MARK: - Read-Only Power Pass & VIP Loyalty Status (`GET /api/messenger/vip-loyalty-status`)

    private var powerPassOverviewCard: some View {
        let status = viewModel.vipLoyaltyStatus
        return PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: status.hasPowerPass ? "bolt.shield.fill" : "crown.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.obsidianDeep)
                        .frame(width: 36, height: 36)
                        .background(PartnerHubTheme.champagneGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.passName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                        Text("VIP Tier: \(status.vipTierName)")
                            .font(.caption)
                            .foregroundStyle(PartnerHubTheme.textSecondary)
                    }

                    Spacer()

                    PartnerBadgePill(
                        title: status.statusLabel,
                        icon: status.hasPowerPass ? "checkmark.seal.fill" : "info.circle",
                        tint: status.hasPowerPass ? PartnerHubTheme.emerald : PartnerHubTheme.champagneGold
                    )
                }

                HStack(spacing: 10) {
                    poolMiniMetric(
                        label: "VIP Points",
                        value: AEDFormatter.compactCount(status.pointsBalance),
                        tint: PartnerHubTheme.royalBlue
                    )
                    poolMiniMetric(
                        label: "Loyalty Credits",
                        value: AEDFormatter.aed(status.cashbackCreditAed),
                        tint: PartnerHubTheme.emerald
                    )
                }

                if let validUntil = status.validUntil, !validUntil.isEmpty {
                    Text("Membership status valid through \(validUntil)")
                        .font(.caption2)
                        .foregroundStyle(PartnerHubTheme.textSecondary)
                }

                HStack(spacing: 10) {
                    Button {
                        PartnerHaptics.lightImpact()
                        showPowerPassSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                            Text("View Power Pass Details")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(PartnerHubTheme.royalBlue.opacity(0.11))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        PartnerHaptics.lightImpact()
                        Task { await viewModel.loadVipLoyaltyStatus() }
                    } label: {
                        if viewModel.isLoadingVipLoyaltyStatus {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Label("Refresh Status", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PartnerHubTheme.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Partner Tier Progress & Milestone Summary

    private var tierProgressSummaryCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Partner Tier Progress", systemImage: "gauge.with.dots.needle.67percent")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Text(AEDFormatter.pct(vault.boosterProgressRatio * 100.0, decimals: 0))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(PartnerHubTheme.emerald)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(PartnerHubTheme.subtleSurface)
                            .frame(height: 12)
                        Capsule()
                            .fill(PartnerHubTheme.createPillGradient)
                            .frame(
                                width: max(14, geo.size.width * vault.boosterProgressRatio),
                                height: 12
                            )
                    }
                }
                .frame(height: 12)

                HStack {
                    Text("\(vault.confirmedConversions) / \(vault.nextTierTargetConversions) verified conversions")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let nextTier = vault.nextTier {
                        Text("Next: \(nextTier.rawValue) Tier")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PartnerHubTheme.roseCoral)
                    } else {
                        Text("Top Ambassador Tier Unlocked")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PartnerHubTheme.champagneGold)
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    poolMiniMetric(
                        label: "Active Tiers",
                        value: AEDFormatter.compactCount(vault.activeBoosters),
                        tint: PartnerHubTheme.roseCoral
                    )
                    poolMiniMetric(
                        label: "Tier Credits Settled",
                        value: AEDFormatter.aed(vault.totalCashbackEarnedAed),
                        tint: PartnerHubTheme.emerald
                    )
                    poolMiniMetric(
                        label: vault.maxCashbackCapAed > 0 ? "Tier Credit Cap" : "Pending Credit",
                        value: AEDFormatter.aed(vault.maxCashbackCapAed > 0 ? vault.maxCashbackCapAed : vault.pendingBoosterAed),
                        tint: PartnerHubTheme.champagneGold
                    )
                }

                if vault.pendingBoosterAed > 0 {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.badge.checkmark")
                            .foregroundStyle(PartnerHubTheme.amber)
                        Text("Pending milestone credit: \(AEDFormatter.aed(vault.pendingBoosterAed)) (clears after 48h order verification)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func poolMiniMetric(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PartnerHubTheme.subtleSurface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Creator Milestones Checklist (`vault.milestones`)

    private var creatorMilestonesChecklistCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Creator Milestones Checklist", systemImage: "checklist")
                        .font(.headline)
                    Spacer()
                    let completedCount = activeMilestones.filter(\.isCompleted).count
                    PartnerBadgePill(
                        title: "\(completedCount)/\(activeMilestones.count) Unlocked",
                        tint: PartnerHubTheme.emerald
                    )
                }

                ForEach(activeMilestones) { milestone in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: milestone.isCompleted ? "checkmark.circle.fill" : "circle.dashed")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(milestone.isCompleted ? PartnerHubTheme.emerald : .secondary)
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(milestone.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                PartnerBadgePill(
                                    title: milestone.rewardLabel,
                                    tint: milestone.isCompleted ? PartnerHubTheme.emerald : PartnerHubTheme.roseCoral
                                )
                            }

                            Text(milestone.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            if !milestone.isCompleted && milestone.targetCount > 1 {
                                Text("Progress: \(milestone.currentCount) / \(milestone.targetCount) conversions")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(PartnerHubTheme.roseCoral)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - 4-Tier Ladder (`Starter -> Rising -> Gold -> Ambassador`)

    private var tierLadderCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Partner Tiers & Milestones")
                    .font(PartnerHubTheme.editorialFont(size: 18, weight: .semibold))

                ForEach(CreatorLoyaltyTier.allCases, id: \.rawValue) { tier in
                    let isCurrent = (tier == vault.currentTier)
                    HStack(spacing: 12) {
                        Image(systemName: tier.sfSymbol)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(isCurrent ? PartnerHubTheme.obsidianDeep : PartnerHubTheme.roseCoral)
                            .frame(width: 34, height: 34)
                            .background(
                                isCurrent
                                    ? AnyShapeStyle(PartnerHubTheme.champagneGradient)
                                    : AnyShapeStyle(PartnerHubTheme.roseCoral.opacity(0.12))
                            )
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(tier.rawValue)
                                    .font(.subheadline.weight(.bold))
                                if isCurrent {
                                    PartnerBadgePill(title: "Current", tint: PartnerHubTheme.emerald)
                                }
                            }
                            Text(tier.cashbackBonusLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(
                                tier.targetConversionsCount == 0
                                    ? "Free Entry"
                                    : "\(tier.targetConversionsCount)+ Orders"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            if tier.milestoneSalesRequirementAed > 0 {
                                Text("~\(AEDFormatter.aed(tier.milestoneSalesRequirementAed, decimals: false))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: - Brand Campaign Credits

    private var brandCampaignCreditsCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Brand Campaign Credits")
                        .font(PartnerHubTheme.editorialFont(size: 18, weight: .semibold))
                    Spacer()
                    PartnerBadgePill(title: "Verified Sales Only", icon: "checkmark.seal", tint: PartnerHubTheme.emerald)
                }

                if vault.cashbackDrops.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "gift.circle")
                            .font(.system(size: 30))
                            .foregroundStyle(.secondary)
                        Text("No brand campaign credits recorded yet")
                            .font(.subheadline.weight(.semibold))
                        Text("Share any Lipslay Expert or Partner Website link from Discover. Once a referred customer completes their booking, itemized brand campaign credits appear here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                } else {
                    ForEach(vault.cashbackDrops) { drop in
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(PartnerHubTheme.champagneGold)
                                .frame(width: 32, height: 32)
                                .background(PartnerHubTheme.champagneGold.opacity(0.16))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(drop.campaignTitle)
                                    .font(.subheadline.weight(.semibold))
                                Text("\(drop.brandName) • \(drop.orderReference)\(drop.awardedAt.isEmpty ? "" : " • \(drop.awardedAt)")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("+\(AEDFormatter.aed(drop.amountAed))")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(PartnerHubTheme.emerald)
                                Text(drop.status)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }
}

// MARK: - Read-Only Power Pass & VIP Loyalty Sheet (Guideline 3.1.1 Safe)

struct PartnerPowerPassOverviewSheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    private var status: PartnerVipLoyaltyStatus {
        viewModel.vipLoyaltyStatus
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("READ-ONLY MEMBERSHIP OVERVIEW")
                                .font(.system(size: 10, weight: .heavy))
                                .tracking(0.8)
                                .foregroundStyle(PartnerHubTheme.champagneLight)
                            Spacer()
                            PartnerBadgePill(
                                title: status.statusLabel,
                                tint: status.hasPowerPass ? PartnerHubTheme.emerald : PartnerHubTheme.champagneLight
                            )
                        }

                        Text(status.passName)
                            .font(PartnerHubTheme.editorialFont(size: 23, weight: .semibold))
                            .foregroundStyle(.white)

                        Text("VIP Tier: \(status.vipTierName) • \(AEDFormatter.compactCount(status.pointsBalance)) pts • \(AEDFormatter.aed(status.cashbackCreditAed)) credit")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.86))

                        if let valid = status.validUntil, !valid.isEmpty {
                            Text("Valid Until: \(valid)")
                                .font(.caption2)
                                .foregroundStyle(PartnerHubTheme.champagneLight)
                        }
                    }
                    .padding(18)
                    .background(PartnerHubTheme.velvetHeroGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                    PartnerSectionCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Included VIP & Partner Benefits")
                                .font(.headline)

                            ForEach(status.perks, id: \.self) { perk in
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(PartnerHubTheme.emerald)
                                        .font(.subheadline)
                                    Text(perk)
                                        .font(.subheadline)
                                        .foregroundStyle(PartnerHubTheme.textPrimary)
                                }
                            }
                        }
                    }

                    PartnerSectionCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Account Sync Notice", systemImage: "info.circle.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                            Text(status.summaryNote)
                                .font(.caption)
                                .foregroundStyle(PartnerHubTheme.textSecondary)

                            Button {
                                Task { await viewModel.loadVipLoyaltyStatus() }
                            } label: {
                                HStack {
                                    Spacer()
                                    if viewModel.isLoadingVipLoyaltyStatus {
                                        ProgressView()
                                    } else {
                                        Label("Refresh Membership Status", systemImage: "arrow.clockwise")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 10)
                                .background(PartnerHubTheme.subtleSurface)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 4)
                        }
                    }
                }
                .padding(16)
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .navigationTitle("Power Pass & VIP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
