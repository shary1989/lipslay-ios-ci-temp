import SwiftUI

typealias UnifiedWalletView = UnifiedWalletTabView

/// Tab 5 (`Profile`): Influencer Media-Kit Profile, `AmbassadorArcGauge` (Live Partner Tier Progress), 7-Day Smooth `Attributed Commissions` Area Chart, Verified UAE IBAN Card + Champagne `Request Settlement` CTA, Partner Referral Attribution (`1%` Platform Credit), Unified Ledger, and Apple Guideline `5.1.1(v)` 1-Click Account Deletion.
struct UnifiedWalletTabView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @State private var showWithdrawSheet: Bool = false
    @State private var showDeleteConfirmation: Bool = false

    private var summary: WalletSummaryResponse {
        viewModel.walletSummary
    }

    private var vault: CreatorLoyaltyVaultSummary {
        summary.loyaltyVault
    }

    private var inviteUrlString: String {
        let code = PartnerURLNormalizer.cleanNonNullString(summary.teamSummary.partnerCode)
            ?? PartnerURLNormalizer.cleanNonNullString(summary.affiliateCode)
            ?? PartnerURLNormalizer.cleanNonNullString(viewModel.currentUser?.partnerCode)
        if let code {
            return "\(PartnerURLNormalizer.defaultOrigin)/partner-hub?invite=\(code.uppercased())"
        }
        return summary.teamSummary.inviteUrl
    }

    private var arcTierTargetTitle: String {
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
                    influencerMediaKitHeroCard

                    cloudPlanAndQuotasSectionCard

                    currencySelectorStrip

                    verifiedUaeIbanSettlementCard

                    attributedCommissionsAreaChartCard

                    partnerTeamOverrideCard

                    if !summary.withdrawals.isEmpty {
                        withdrawalHistoryCard
                    }

                    if !summary.projectBuckets.isEmpty {
                        multiProjectBreakdownCard
                    }

                    unifiedLedgerCard

                    accountAndPrivacyCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 22)
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                async let walletTask: Void = viewModel.loadWalletSummary()
                async let subTask: Void = viewModel.loadSubscriptionStatus()
                _ = await (walletTask, subTask)
            }
            .sheet(isPresented: $showWithdrawSheet) {
                WithdrawIBANSheet()
                    .environmentObject(viewModel)
            }
            // Apple Guideline 5.1.1(v): Native confirmationDialog for 1-click in-app account deletion
            .confirmationDialog(
                "Permanently Delete Partner Account?",
                isPresented: $showDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete My Account Permanently", role: .destructive) {
                    Task {
                        _ = await viewModel.requestPermanentAccountDeletion()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently submits your account, personal profile, and tracking links for deletion and signs you out immediately. Statutory payout tax records are retained only where legally required.")
            }
        }
    }

    // MARK: - 1. Influencer Media-Kit Cover + Story-Ring `@handle` + `👑 Creator Partner` + `AmbassadorArcGauge`

    private var influencerMediaKitHeroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Media-Kit Top Identity Row
            HStack(alignment: .top, spacing: 12) {
                CreatorStoryRingAvatar(
                    name: viewModel.resolvedCreatorDisplayName,
                    avatarUrl: viewModel.currentUser?.avatarUrl,
                    size: 56,
                    ringWidth: 2.8,
                    showVerifiedBadge: viewModel.isAuthenticated && viewModel.isCertifiedCreator
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(viewModel.resolvedCreatorDisplayName)
                            .font(PartnerHubTheme.editorialFont(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        Text(viewModel.isAuthenticated ? "👑 Creator Partner" : "Guest Preview")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(PartnerHubTheme.obsidianDeep)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(PartnerHubTheme.champagneGradient)
                            .clipShape(Capsule())
                    }

                    Text("\(viewModel.resolvedCreatorHandle) • \(viewModel.connectedPlatformsBadgeText)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                        .lineLimit(1)

                    Text("\(vault.confirmedConversions) Verified Bookings • 180-Day Attribution")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }

            Divider()
                .overlay(Color.white.opacity(0.12))

            // Ambassador Arc Gauge + Live Partner Tier Uplift Summary
            HStack(alignment: .center, spacing: 14) {
                AmbassadorArcGauge(
                    progress: vault.boosterProgressRatio,
                    currentTierLabel: vault.currentTier.rawValue,
                    nextTierLabel: arcTierTargetTitle,
                    centerMetric: "\(vault.confirmedConversions)/\(max(5, vault.nextTierTargetConversions))",
                    captionLabel: "Bookings",
                    size: 120
                )

                VStack(alignment: .leading, spacing: 8) {
                    Text("\(vault.currentTier.rawValue) → \(arcTierTargetTitle)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Complete verified bookings to unlock +2.0% Brand Campaign Credits, priority salon PR briefs, and VIP creator placement.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        PartnerHaptics.lightImpact()
                        viewModel.selectedTab = .loyaltyVault
                    } label: {
                        HStack(spacing: 4) {
                            Text("Explore Partner Tiers & Milestones")
                                .font(.system(size: 11, weight: .bold))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.10))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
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

    // MARK: - 1B. Cloud Plan & Quotas Section (`Profile` Tab SaaS Toolkit Card)

    private var cloudPlanAndQuotasSectionCard: some View {
        let subStatus = viewModel.subscriptionStatus
        let activePlan = subStatus.currentSubscription.planEnum
        let unlock = subStatus.performanceUnlock

        return PartnerSectionCard {
            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(PartnerHubTheme.atelierGoldAccent)
                            Text("Cloud Plan & Quotas")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(PartnerHubTheme.textPrimary)
                        }

                        Text("Cloud Creator Toolkit • Monthly Quotas & Simulcast Minutes")
                            .font(.system(size: 11.5))
                            .foregroundStyle(PartnerHubTheme.textSecondary)
                    }

                    Spacer(minLength: 4)

                    Text(activePlan.heroBadgeLabel)
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundStyle(activePlan == .starter ? PartnerHubTheme.roseCoral : PartnerHubTheme.obsidianDeep)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            activePlan == .starter
                                ? AnyShapeStyle(PartnerHubTheme.roseCoral.opacity(0.12))
                                : AnyShapeStyle(PartnerHubTheme.champagneGradient)
                        )
                        .clipShape(Capsule())
                }

                // Complimentary Pro Mini Progress Strip
                HStack(spacing: 8) {
                    Image(systemName: unlock.unlockedNextMonthPro ? "checkmark.seal.fill" : "sparkles")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                    Text(unlock.progressDisplayHeadline)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(PartnerHubTheme.mutedSurface)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                // 4 Monthly Usage Quota Bars
                VStack(spacing: 9) {
                    ForEach(subStatus.usageMeters.quotaBars) { meter in
                        CreatorQuotaMeterRow(item: meter, compact: true)
                    }
                }

                Button {
                    viewModel.openCloudPlansSheet()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chart.bar.doc.horizontal.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text("View Plans & Quotas")
                            .font(.system(size: 12.5, weight: .heavy))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(PartnerHubTheme.createPillGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 2. GCC / USD Equivalent Currency Selector (`AED / SAR / QAR / OMR / BHD / USD`)

    private var currencySelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PartnerDisplayCurrency.allCases) { currency in
                    let isSelected = (viewModel.selectedDisplayCurrency == currency)
                    Button {
                        viewModel.setDisplayCurrency(currency)
                    } label: {
                        HStack(spacing: 4) {
                            Text(currency.flagEmoji)
                                .font(.system(size: 13))
                            Text(currency.rawValue)
                                .font(.system(size: 12, weight: isSelected ? .bold : .semibold))
                        }
                        .foregroundStyle(isSelected ? .white : PartnerHubTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            isSelected
                                ? AnyShapeStyle(PartnerHubTheme.createPillGradient)
                                : AnyShapeStyle(PartnerHubTheme.cardSurface)
                        )
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? Color.clear : PartnerHubTheme.cardBorder, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - 3. Verified UAE IBAN Card + Champagne `Request Settlement` CTA

    private var verifiedUaeIbanSettlementCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("CLEARED SETTLEMENT BALANCE")
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(0.8)
                            .foregroundStyle(PartnerHubTheme.roseCoral)

                        Text(viewModel.formattedWalletAmount(summary.availableBalanceAed))
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                            .minimumScaleFactor(0.75)
                            .lineLimit(1)

                        if viewModel.selectedDisplayCurrency != .aed {
                            Text("Settlement Base: \(AEDFormatter.aed(summary.availableBalanceAed)) (Pegged FX Preview)")
                                .font(.caption2)
                                .foregroundStyle(PartnerHubTheme.textSecondary)
                        }
                    }

                    Spacer()

                    ibanVerificationPill
                }

                // UAE IBAN Details Box
                HStack(spacing: 10) {
                    Image(systemName: "building.columns.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(PartnerHubTheme.atelierGoldAccent)

                    VStack(alignment: .leading, spacing: 2) {
                        if let savedIban = PartnerURLNormalizer.cleanNonNullString(summary.savedIban) {
                            let masked = savedIban.count > 8 ? "\(savedIban.prefix(4)) •••• •••• \(savedIban.suffix(4))" : savedIban
                            Text("Verified UAE Bank • \(masked)")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(PartnerHubTheme.textPrimary)
                        } else {
                            Text("Direct UAE & International IBAN Transfer")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(PartnerHubTheme.textPrimary)
                        }
                        Text("Min. settlement \(AEDFormatter.aed(summary.minimumWithdrawalAed, decimals: false)) • Zero platform settlement fee")
                            .font(.caption2)
                            .foregroundStyle(PartnerHubTheme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(PartnerHubTheme.subtleSurface)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                // Champagne `Request Settlement` Button
                Button {
                    guard PartnerActionDebouncer.shared.allow("wallet.open_withdraw") else { return }
                    PartnerHaptics.lightImpact()
                    if viewModel.isAuthenticated {
                        showWithdrawSheet = true
                    } else {
                        viewModel.showAuthSheet = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.right.circle.fill")
                        Text(viewModel.isAuthenticated ? "Request Settlement" : "Sign In to Request Settlement")
                            .font(.system(size: 15, weight: .heavy))
                    }
                    .foregroundStyle(PartnerHubTheme.goldButtonInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(PartnerHubTheme.champagneGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: PartnerHubTheme.champagneGold.opacity(0.28), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var ibanVerificationPill: some View {
        let hasSavedIban = PartnerURLNormalizer.cleanNonNullString(summary.savedIban) != nil
        let normalized = summary.kycStatus.lowercased()
        let isVerified = hasSavedIban || normalized == "verified" || normalized == "approved"
        return HStack(spacing: 4) {
            Image(systemName: isVerified ? "checkmark.seal.fill" : "shield.lefthalf.filled")
                .font(.system(size: 10, weight: .bold))
            Text(isVerified ? "IBAN Verified" : "UAE IBAN Ready")
                .font(.system(size: 11, weight: .bold))
        }
        .foregroundStyle(PartnerHubTheme.emerald)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(PartnerHubTheme.emerald.opacity(0.14))
        .clipShape(Capsule())
    }

    // MARK: - 4. 7-Day Smooth `Attributed Commissions` Area Chart Card

    private var attributedCommissionsAreaChartCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Attributed Commissions")
                            .font(PartnerHubTheme.editorialFont(size: 18, weight: .semibold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                        Text("7-day verified creator attribution momentum")
                            .font(.caption)
                            .foregroundStyle(PartnerHubTheme.textSecondary)
                    }
                    Spacer()
                    PartnerBadgePill(
                        title: "7D Smooth Curve",
                        icon: "waveform.path.ecg",
                        tint: PartnerHubTheme.emerald
                    )
                }

                SparklineAreaChart(
                    points: viewModel.sevenDayAttributionSeries,
                    lineColor: PartnerHubTheme.emerald,
                    secondaryTint: PartnerHubTheme.champagneGold,
                    lineWidth: 2.8,
                    showEndDot: true
                )
                .frame(height: 114)
                .padding(.vertical, 4)

                HStack {
                    ForEach(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], id: \.self) { day in
                        Text(day)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(PartnerHubTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    streamMetricTile(title: "Pending (48h)", amountAed: summary.escrowBalanceAed, accent: PartnerHubTheme.amber)
                    streamMetricTile(title: "Tier Credits", amountAed: summary.promoCreditsAed, accent: PartnerHubTheme.roseCoral)
                    streamMetricTile(title: "Lifetime Attributed", amountAed: summary.lifetimeEarnedAed, accent: PartnerHubTheme.emerald)
                }
            }
        }
    }

    private func streamMetricTile(title: String, amountAed: Double, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(PartnerHubTheme.textSecondary)
                .lineLimit(1)
            Text(viewModel.formattedWalletAmount(amountAed))
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(accent)
                .minimumScaleFactor(0.72)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PartnerHubTheme.subtleSurface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 5. Partner Referral Attribution Card

    private var partnerTeamOverrideCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Partner Referral Attribution", systemImage: "person.2.badge.gearshape.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(
                        title: "\(AEDFormatter.pct(summary.teamSummary.overrideRatePct, decimals: 0)) Platform Credit",
                        icon: "sparkles",
                        tint: PartnerHubTheme.emerald
                    )
                }

                Text("Invite fellow creators for free. Whenever a creator you invited completes a verified booking or brand sale, Lipslay attributes a \(AEDFormatter.pct(summary.teamSummary.overrideRatePct, decimals: 0)) platform credit from the platform pool—never deducted from their commissions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    teamMetricTile(
                        label: "Referred Creators",
                        value: AEDFormatter.compactCount(summary.teamSummary.referredPartnersCount),
                        accent: PartnerHubTheme.roseCoral
                    )
                    teamMetricTile(
                        label: "Active Creators",
                        value: AEDFormatter.compactCount(summary.teamSummary.activePartnersCount),
                        accent: PartnerHubTheme.velvetOrchid
                    )
                    teamMetricTile(
                        label: "Referral Credits",
                        value: viewModel.formattedWalletAmount(max(summary.subPartnerOverrideAed, summary.teamSummary.overrideEarnedAed)),
                        accent: PartnerHubTheme.emerald
                    )
                }

                HStack(spacing: 8) {
                    Button {
                        guard PartnerActionDebouncer.shared.allow("wallet.copy_invite") else { return }
                        PartnerHaptics.lightImpact()
                        guard viewModel.requireAuthForCreatorShare("Sign in free to copy your Creator Invite URL!") else { return }
                        viewModel.copyTextToClipboard(
                            inviteUrlString,
                            confirmation: "Creator invite link copied to clipboard!"
                        )
                    } label: {
                        Label("Copy Invite URL", systemImage: "doc.on.doc")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.goldButtonInk)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(PartnerHubTheme.champagneGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if viewModel.isAuthenticated, let shareURL = URL(string: inviteUrlString) {
                        ShareLink(
                            item: shareURL,
                            subject: Text("Join Lipslay Partner Hub (100% Free)"),
                            message: Text("Join me on Lipslay Partner Hub to promote verified UAE salon specialists & partner brands for free: \(inviteUrlString)")
                        ) {
                            Label("Invite Creator", systemImage: "square.and.arrow.up")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(PartnerHubTheme.roseCoral)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(PartnerHubTheme.roseCoral.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    } else {
                        Button {
                            _ = viewModel.requireAuthForCreatorShare("Sign in free to share your Creator Invite link!")
                        } label: {
                            Label("Sign In to Invite", systemImage: "person.badge.plus")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(PartnerHubTheme.roseCoral)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(PartnerHubTheme.roseCoral.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    private func teamMetricTile(label: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(accent)
                .minimumScaleFactor(0.72)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PartnerHubTheme.subtleSurface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 6. IBAN Bank Settlement History Card (`summary.withdrawals`)

    private var withdrawalHistoryCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("IBAN Bank Settlement History", systemImage: "arrow.up.doc.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(
                        title: "\(AEDFormatter.aed(summary.withdrawnTotalAed)) Settled",
                        tint: PartnerHubTheme.emerald
                    )
                }

                ForEach(summary.withdrawals) { item in
                    let lowerStatus = item.status.lowercased()
                    let isCompleted = lowerStatus == "paid" || lowerStatus == "completed" || lowerStatus == "approved"
                    let isRejected = lowerStatus.contains("reject") || lowerStatus.contains("cancel")
                    let badgeColor: Color = isCompleted ? PartnerHubTheme.emerald : (isRejected ? PartnerHubTheme.crimson : PartnerHubTheme.amber)

                    HStack(spacing: 10) {
                        Image(systemName: isCompleted ? "checkmark.circle.fill" : (isRejected ? "xmark.circle.fill" : "clock.fill"))
                            .font(.system(size: 18))
                            .foregroundStyle(badgeColor)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.ibanMasked.isEmpty ? "UAE Bank IBAN Transfer" : "IBAN \(item.ibanMasked)")
                                .font(.subheadline.weight(.semibold))
                            Text("\(item.payoutMethod == "uae_bank_iban" ? "UAE Bank" : "Bank Transfer")\(item.createdAt.isEmpty ? "" : " • \(item.createdAt)")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(viewModel.formattedWalletAmount(item.amountAed))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            Text(item.status.capitalized)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(badgeColor)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - 7. Multi-Project Attribution Buckets

    private var multiProjectBreakdownCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Balances by Stream & Project")
                    .font(.headline)

                ForEach(summary.projectBuckets) { bucket in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bucket.projectName)
                                .font(.subheadline.weight(.semibold))
                            Text("Pending (48h): \(viewModel.formattedWalletAmount(bucket.escrowAed)) • Lifetime: \(viewModel.formattedWalletAmount(bucket.lifetimePaidAed))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(viewModel.formattedWalletAmount(bucket.availableAed))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.emerald)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - 8. Unified Multi-Project Ledger

    private var unifiedLedgerCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Unified Ledger Statement")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(title: "Real-Time", icon: "list.bullet.rectangle", tint: PartnerHubTheme.roseCoral)
                }

                if summary.ledgerEntries.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary)
                        Text("No ledger entries yet")
                            .font(.subheadline.weight(.semibold))
                        Text("Cleared commissions, brand campaign credits, referral credits, and IBAN bank settlements across all Lipslay & Partner Web projects appear here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                } else {
                    ForEach(summary.ledgerEntries) { entry in
                        let isDebit = entry.entryType.lowercased().contains("withdraw") || entry.amountAed < 0
                        HStack(spacing: 10) {
                            Image(systemName: isDebit ? "arrow.up.right.circle.fill" : "arrow.down.left.circle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(isDebit ? PartnerHubTheme.textPrimary : PartnerHubTheme.emerald)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title)
                                    .font(.subheadline.weight(.semibold))
                                Text("\(entry.projectName) • \(entry.status)\(entry.createdAt.isEmpty ? "" : " • \(entry.createdAt)")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(isDebit ? "-" : "+")\(viewModel.formattedWalletAmount(abs(entry.amountAed)))")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(isDebit ? .primary : PartnerHubTheme.emerald)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    // MARK: - 9. Account Controls & Apple 5.1.1(v) Account Deletion

    private var accountAndPrivacyCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Partner Account & Privacy")
                    .font(.headline)

                if let user = viewModel.currentUser, viewModel.isAuthenticated {
                    HStack(spacing: 12) {
                        CreatorStoryRingAvatar(
                            name: user.name,
                            avatarUrl: user.avatarUrl,
                            size: 44,
                            ringWidth: 2.2,
                            showVerifiedBadge: viewModel.isAuthenticated && viewModel.isCertifiedCreator
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.name)
                                .font(.subheadline.weight(.bold))
                            let detail = !user.email.isEmpty ? user.email : user.phone
                            if !detail.isEmpty {
                                Text(detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !user.partnerCode.isEmpty {
                                Text("Code: \(user.partnerCode)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(PartnerHubTheme.roseCoral)
                            }
                        }
                        Spacer()
                        PartnerBadgePill(title: user.role, tint: PartnerHubTheme.atelierGoldAccent)
                    }

                    Divider()

                    Button {
                        guard PartnerActionDebouncer.shared.allow("wallet.sign_out") else { return }
                        PartnerHaptics.lightImpact()
                        Task { await viewModel.signOut() }
                    } label: {
                        HStack {
                            Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                        .foregroundStyle(.primary)
                        .padding(.vertical, 6)
                    }

                    Divider()

                    Button(role: .destructive) {
                        showDeleteConfirmation = true
                    } label: {
                        HStack {
                            if viewModel.isDeletingAccount {
                                ProgressView()
                            } else {
                                Label("Delete Partner Account", systemImage: "trash.fill")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Spacer()
                        }
                        .foregroundStyle(PartnerHubTheme.crimson)
                        .padding(.vertical, 6)
                    }
                    .disabled(viewModel.isDeletingAccount)
                } else {
                    Text("Sign in with Apple, Email, or Mobile to synchronize your creator profile, UAE IBAN details, and Sub-ID links across devices.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        guard PartnerActionDebouncer.shared.allow("wallet.open_auth") else { return }
                        PartnerHaptics.lightImpact()
                        viewModel.showAuthSheet = true
                    } label: {
                        Label("Sign In or Create Free Account", systemImage: "person.badge.key.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.goldButtonInk)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(PartnerHubTheme.champagneGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - IBAN / Bank Settlement Sheet (`payout_method: "uae_bank_iban"` + Auto-Saved IBAN/Account Holder)

private struct WithdrawIBANSheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var amountString: String = ""
    @State private var payoutMethod: String = "uae_bank_iban"
    @State private var bankName: String = ""
    @State private var iban: String = ""
    @State private var accountHolder: String = ""

    private let methods: [(id: String, label: String)] = [
        ("uae_bank_iban", "UAE Bank Transfer (IBAN)"),
        ("international_iban", "International Bank Transfer (IBAN / SWIFT)")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Cleared Balance (AED)")
                        Spacer()
                        Text(AEDFormatter.aed(viewModel.walletSummary.availableBalanceAed))
                            .fontWeight(.bold)
                            .foregroundStyle(PartnerHubTheme.emerald)
                    }

                    HStack {
                        TextField("Amount in AED", text: $amountString)
                            .keyboardType(.decimalPad)
                        Button("Max") {
                            amountString = String(format: "%.2f", viewModel.walletSummary.availableBalanceAed)
                        }
                        .font(.caption.weight(.bold))
                        .buttonStyle(.bordered)
                    }
                } header: {
                    Text("Settlement Amount")
                } footer: {
                    Text("Minimum settlement is \(AEDFormatter.aed(viewModel.walletSummary.minimumWithdrawalAed, decimals: false)). All bank settlements are processed in AED with zero platform settlement fee.")
                }

                Section("Destination Bank Account") {
                    Picker("Payout Method", selection: $payoutMethod) {
                        ForEach(methods, id: \.id) { method in
                            Text(method.label).tag(method.id)
                        }
                    }

                    TextField("Bank Name (e.g. Emirates NBD, ADCB, Mashreq)", text: $bankName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()

                    TextField("Account Holder Full Legal Name", text: $accountHolder)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()

                    TextField("IBAN (e.g. AE07 0331 2345 6789 0123 456)", text: $iban)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }

                Section {
                    Button {
                        guard PartnerActionDebouncer.shared.allow("wallet.submit_withdrawal") else { return }
                        PartnerHaptics.lightImpact()
                        let parsedAmount = Double(
                            amountString
                                .replacingOccurrences(of: ",", with: "")
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                        ) ?? 0.0
                        Task {
                            let ok = await viewModel.submitWithdrawal(
                                amountAed: parsedAmount,
                                payoutMethod: payoutMethod,
                                iban: iban,
                                accountHolder: accountHolder,
                                bankName: bankName
                            )
                            if ok { dismiss() }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if viewModel.isSubmittingWithdrawal {
                                ProgressView()
                                    .tint(PartnerHubTheme.goldButtonInk)
                            } else {
                                Text("Request Settlement")
                                    .fontWeight(.bold)
                            }
                            Spacer()
                        }
                        .foregroundStyle(PartnerHubTheme.goldButtonInk)
                        .padding(.vertical, 12)
                        .background(PartnerHubTheme.champagneGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .disabled(viewModel.isSubmittingWithdrawal)
                }
            }
            .navigationTitle("Partner Settlement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if let savedBank = PartnerURLNormalizer.cleanNonNullString(viewModel.walletSummary.savedBankName),
                   bankName.isEmpty {
                    bankName = savedBank
                }
                if let savedIban = PartnerURLNormalizer.cleanNonNullString(viewModel.walletSummary.savedIban),
                   iban.isEmpty {
                    iban = savedIban
                }
                if let savedHolder = PartnerURLNormalizer.cleanNonNullString(viewModel.walletSummary.savedAccountHolder),
                   accountHolder.isEmpty {
                    accountHolder = savedHolder
                } else if let name = PartnerURLNormalizer.cleanNonNullString(viewModel.currentUser?.name),
                          name != "Lipslay Partner",
                          accountHolder.isEmpty {
                    accountHolder = name
                }
            }
        }
    }
}
