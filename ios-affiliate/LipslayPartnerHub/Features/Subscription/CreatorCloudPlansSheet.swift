import SwiftUI

// OWNER READ-ONLY PLANS LOCK (2026-11-16): All Creator Plans & Monthly Cloud Quotas inside the iOS Partner Hub app are strictly 100% Read-Only Overview ("read only all plan banao"). Zero in-app purchase buttons, zero Stripe checkout buttons, zero Settlement Balance upgrade buttons, and zero Apple IAP renewal prompts.

/// 100% Read-Only All Plans & Monthly Usage Quotas Overview Sheet
/// Styled in *Dubai Editorial Ivory (`#FAF6F2`) & Obsidian Velvet (`#0F0B16`) + Champagne Gold (`#D4AF37`) & Rose-Coral (`#E11D48`)*.
struct CreatorCloudPlansSheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    private var status: SubscriptionStatusResponse {
        viewModel.subscriptionStatus
    }

    private var activeSub: CurrentCreatorSubscription {
        status.currentSubscription
    }

    private var activePlanEnum: CreatorPlanCode {
        activeSub.planEnum
    }

    private var interval: CreatorBillingInterval {
        viewModel.selectedBillingInterval
    }

    private var creatorPlans: [CreatorCloudPlan] {
        let filtered = status.plans.filter { $0.planCode.lowercased() != "brand_growth" }
        return filtered.isEmpty ? CreatorCloudPlan.defaultPlans : filtered
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let quotaMsg = viewModel.quotaExceededAlertMessage, !quotaMsg.isEmpty {
                        quotaLimitReachedCallout(message: quotaMsg)
                    }

                    obsidianChampagneHeroHeader

                    complimentaryProProgressCard

                    monthlyUsageQuotasCard

                    billingIntervalPickerCard

                    VStack(spacing: 14) {
                        ForEach(creatorPlans) { plan in
                            cloudPlanTierCard(plan)
                        }
                    }

                    syncPlanStatusBar

                    policyComplianceFooterCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .navigationTitle("Plans & Quotas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await viewModel.refreshSubscriptionStatus()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if viewModel.isProcessingSubscription || viewModel.isLoadingSubscription {
                                ProgressView()
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            Text("Sync Plan Status")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                    }
                    .disabled(viewModel.isProcessingSubscription || viewModel.isLoadingSubscription)
                }
            }
        }
    }

    // MARK: - 0. Polite Read-Only Quota Notice Banner

    private func quotaLimitReachedCallout(message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(PartnerHubTheme.champagneLight)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text("Monthly Cloud Automation Quota Notice")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(.white)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(PartnerHubTheme.velvetHeroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - 1. Obsidian Velvet & Champagne Gold Hero Header (`👑 Creator Plans & Quotas`)

    private var obsidianChampagneHeroHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                Text("👑 Creator Plans & Quotas")
                    .font(PartnerHubTheme.editorialFont(size: 21, weight: .semibold))
                    .foregroundStyle(.white)

                Spacer(minLength: 4)

                Text(activePlanEnum.heroBadgeLabel)
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(0.5)
                    .foregroundStyle(activePlanEnum == .starter ? PartnerHubTheme.champagneLight : PartnerHubTheme.obsidianDeep)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        activePlanEnum == .starter
                            ? AnyShapeStyle(Color.white.opacity(0.14))
                            : AnyShapeStyle(PartnerHubTheme.champagneGradient)
                    )
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.55), lineWidth: 0.9)
                    )
            }

            Text("Compare your active creator tier and live monthly cloud quotas across Starter Free, Creator Pro, and Studio Max VIP.")
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.84))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                heroHighlightChip(icon: "checkmark.seal.fill", text: "Links & 50% Leads Always Free")
                heroHighlightChip(icon: "eye.fill", text: "Read-Only Plan Overview")
            }

            if activeSub.isPaidTierActive {
                HStack(spacing: 6) {
                    Image(systemName: activeSub.complimentaryUnlocked ? "gift.fill" : "sparkles")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                    Text(activeStatusFootnote)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                }
                .padding(.top, 2)
            }
        }
        .padding(18)
        .background(PartnerHubTheme.velvetHeroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.48), lineWidth: 1.1)
        )
        .shadow(color: PartnerHubTheme.obsidianDeep.opacity(0.22), radius: 12, y: 5)
    }

    private var activeStatusFootnote: String {
        if activeSub.complimentaryUnlocked {
            return "\(activeSub.planName) unlocked complimentary via verified bookings performance!"
        }
        if let renewDate = activeSub.renewsAt, !renewDate.isEmpty {
            if activeSub.isCancellingAtPeriodEnd {
                return "\(activeSub.planName) active through \(renewDate)"
            }
            return "\(activeSub.planName) (\(activeSub.intervalEnum.rawValue.capitalized)) • Active through \(renewDate)"
        }
        return "\(activeSub.planName) (\(activeSub.intervalEnum.rawValue.capitalized)) active on your creator account"
    }

    private func heroHighlightChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(PartnerHubTheme.champagneLight)
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.10))
        .clipShape(Capsule())
    }

    // MARK: - 2. 3-Booking Complimentary Creator Pro Progress Card

    private var complimentaryProProgressCard: some View {
        let unlock = status.performanceUnlock
        return PartnerSectionCard {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Image(systemName: unlock.unlockedNextMonthPro ? "crown.fill" : "sparkles")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.atelierGoldAccent)
                        .frame(width: 30, height: 30)
                        .background(PartnerHubTheme.atelierGoldAccent.opacity(0.15))
                        .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        Text("AMBASSADOR PERFORMANCE PERK")
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(0.7)
                            .foregroundStyle(PartnerHubTheme.roseCoral)
                        Text(unlock.progressDisplayHeadline)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)
                }

                GeometryReader { geo in
                    let width = max(0, geo.size.width)
                    let filledWidth = unlock.verifiedBookingsThisMonth > 0
                        ? max(18, width * unlock.progressRatio)
                        : 0
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(PartnerHubTheme.mutedSurface)
                            .frame(height: 9)
                        if filledWidth > 0 {
                            Capsule()
                                .fill(PartnerHubTheme.createPillGradient)
                                .frame(width: min(width, filledWidth), height: 9)
                        }
                    }
                }
                .frame(height: 9)

                HStack {
                    Text(
                        unlock.unlockedNextMonthPro
                            ? "Complimentary Creator Pro is unlocked for your next monthly cycle!"
                            : "Complete \(unlock.remainingBookings) more verified customer booking\(unlock.remainingBookings == 1 ? "" : "s") this month to unlock Creator Pro FREE."
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(PartnerHubTheme.textSecondary)

                    Spacer(minLength: 4)

                    Text("\(unlock.verifiedBookingsThisMonth)/\(unlock.targetBookings)")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                }
            }
        }
    }

    // MARK: - 3. 4 Live Monthly Quota Meters

    private var monthlyUsageQuotasCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Live Monthly Cloud Quotas")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                        Text("Cloud automation & relay usage for \(status.usageMeters.periodLabel)")
                            .font(.system(size: 11))
                            .foregroundStyle(PartnerHubTheme.textSecondary)
                    }
                    Spacer()
                    if viewModel.isLoadingSubscription {
                        ProgressView()
                            .scaleEffect(0.8)
                    } else {
                        Button {
                            Task { await viewModel.refreshSubscriptionStatus() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(PartnerHubTheme.roseCoral)
                                .frame(width: 28, height: 28)
                                .background(PartnerHubTheme.mutedSurface)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Refresh Monthly Usage Quotas")
                    }
                }

                VStack(spacing: 12) {
                    ForEach(status.usageMeters.quotaBars) { item in
                        CreatorQuotaMeterRow(item: item)
                    }
                }
            }
        }
    }

    // MARK: - 4. `Monthly` | `Yearly (Save 28%)` Read-Only Comparison Toggle

    private var billingIntervalPickerCard: some View {
        HStack(spacing: 6) {
            ForEach(CreatorBillingInterval.allCases) { option in
                let isSelected = (viewModel.selectedBillingInterval == option)
                Button {
                    PartnerHaptics.lightImpact()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        viewModel.selectedBillingInterval = option
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(option.pickerTitle)
                            .font(.system(size: 13, weight: isSelected ? .heavy : .semibold))
                        if option == .yearly {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10, weight: .bold))
                        }
                    }
                    .foregroundStyle(isSelected ? .white : PartnerHubTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        isSelected
                            ? AnyShapeStyle(PartnerHubTheme.createPillGradient)
                            : AnyShapeStyle(Color.clear)
                    )
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .background(PartnerHubTheme.cardSurface)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
        )
    }

    // MARK: - 5. Read-Only 3 Creator Plan Cards (`Starter Free`, `Creator Pro AED 29/mo | AED 249/yr`, `Studio Max VIP AED 79/mo | AED 699/yr`)

    private func cloudPlanTierCard(_ plan: CreatorCloudPlan) -> some View {
        let pEnum = plan.planEnum
        let isActiveTier = (activePlanEnum == pEnum)
        let displayPrice = viewModel.formattedCloudPlanPrice(for: plan, interval: interval)
        let priceSuffix = plan.isFreeStarter ? "/forever" : interval.shortSuffix
        let isStudioMax = (pEnum == .studioMax)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(plan.name)
                            .font(PartnerHubTheme.editorialFont(size: 20, weight: .semibold))
                            .foregroundStyle(isStudioMax ? .white : PartnerHubTheme.textPrimary)

                        Text(plan.badge)
                            .font(.system(size: 9.5, weight: .heavy))
                            .tracking(0.5)
                            .foregroundStyle(
                                plan.isPopular
                                    ? PartnerHubTheme.obsidianDeep
                                    : (isStudioMax ? PartnerHubTheme.champagneLight : PartnerHubTheme.roseCoral)
                            )
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(
                                plan.isPopular
                                    ? AnyShapeStyle(PartnerHubTheme.champagneGradient)
                                    : AnyShapeStyle(isStudioMax ? Color.white.opacity(0.14) : PartnerHubTheme.roseCoral.opacity(0.12))
                            )
                            .clipShape(Capsule())
                    }

                    Text(plan.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(isStudioMax ? .white.opacity(0.78) : PartnerHubTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(displayPrice)
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .foregroundStyle(isStudioMax ? PartnerHubTheme.champagneLight : PartnerHubTheme.textPrimary)
                    Text(priceSuffix)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isStudioMax ? .white.opacity(0.70) : PartnerHubTheme.textSecondary)
                }
            }

            if !plan.isFreeStarter && interval == .yearly {
                let monthlyEquivalent = Int((plan.yearlyPriceAed / 12.0).rounded())
                Text("Equivalent to ~AED \(monthlyEquivalent)/mo on annual cycle • Save \(plan.yearlySavingsPct)%")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isStudioMax ? PartnerHubTheme.champagneLight : PartnerHubTheme.emerald)
            }

            Divider()
                .overlay(isStudioMax ? Color.white.opacity(0.14) : PartnerHubTheme.cardBorder)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(plan.highlights.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(isStudioMax ? PartnerHubTheme.champagneLight : PartnerHubTheme.emerald)
                            .padding(.top, 1)
                        Text(line.replacingOccurrences(of: "CPA", with: "Commission"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(isStudioMax ? .white.opacity(0.92) : PartnerHubTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            readOnlyStatusPill(for: plan, isActiveTier: isActiveTier, isStudioMax: isStudioMax)
        }
        .padding(18)
        .background(
            isStudioMax
                ? AnyShapeStyle(PartnerHubTheme.velvetHeroGradient)
                : AnyShapeStyle(PartnerHubTheme.cardSurface)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    isActiveTier
                        ? PartnerHubTheme.emerald
                        : (plan.isPopular
                            ? PartnerHubTheme.champagneGold
                            : (isStudioMax ? PartnerHubTheme.champagneGold.opacity(0.55) : PartnerHubTheme.cardBorder)),
                    lineWidth: (isActiveTier || plan.isPopular) ? 1.6 : 1.0
                )
        )
        .shadow(
            color: plan.isPopular
                ? PartnerHubTheme.champagneGold.opacity(0.16)
                : Color.black.opacity(0.05),
            radius: 10,
            y: 4
        )
    }

    @ViewBuilder
    private func readOnlyStatusPill(
        for plan: CreatorCloudPlan,
        isActiveTier: Bool,
        isStudioMax: Bool
    ) -> some View {
        if isActiveTier && plan.isFreeStarter {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 12, weight: .bold))
                Text("✓ Active Plan · Included Free Forever")
                    .font(.system(size: 12.5, weight: .bold))
            }
            .foregroundStyle(PartnerHubTheme.emerald)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(PartnerHubTheme.emerald.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if isActiveTier {
            HStack(spacing: 6) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 12, weight: .bold))
                Text("✓ Active Plan")
                    .font(.system(size: 13, weight: .heavy))
            }
            .foregroundStyle(PartnerHubTheme.obsidianDeep)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(PartnerHubTheme.champagneGradient)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        } else if plan.isFreeStarter {
            HStack(spacing: 6) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 12, weight: .bold))
                Text("Included Free Forever")
                    .font(.system(size: 12.5, weight: .bold))
            }
            .foregroundStyle(PartnerHubTheme.emerald)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(PartnerHubTheme.emerald.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            HStack(spacing: 6) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                Text("Plan Overview")
                    .font(.system(size: 12.5, weight: .bold))
            }
            .foregroundStyle(isStudioMax ? PartnerHubTheme.champagneLight : PartnerHubTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(isStudioMax ? Color.white.opacity(0.10) : PartnerHubTheme.mutedSurface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isStudioMax ? PartnerHubTheme.champagneGold.opacity(0.32) : PartnerHubTheme.cardBorder,
                        lineWidth: 1
                    )
            )
        }
    }

    // MARK: - 6. 1-Tap `"Sync Plan Status"` Footer Action

    private var syncPlanStatusBar: some View {
        Button {
            Task {
                await viewModel.refreshSubscriptionStatus()
            }
        } label: {
            HStack(spacing: 7) {
                if viewModel.isProcessingSubscription || viewModel.isLoadingSubscription {
                    ProgressView()
                        .scaleEffect(0.85)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 13, weight: .bold))
                }
                Text("Sync Plan Status")
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(PartnerHubTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(PartnerHubTheme.cardSurface)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isProcessingSubscription || viewModel.isLoadingSubscription)
    }

    // MARK: - 7. Free-Forever Partner Policy & Read-Only Overview Footer

    private var policyComplianceFooterCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.emerald)
                Text("100% Free Partner Sharing & Transparent Quotas")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
            }

            Text(status.policyNotice.replacingOccurrences(of: "CPA", with: "Commission"))
                .font(.system(size: 11))
                .foregroundStyle(PartnerHubTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(PartnerHubTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
        )
    }
}

// MARK: - Reusable Monthly Usage Quota Progress Row (Shared Across Sheet, Studio & Wallet)

struct CreatorQuotaMeterRow: View {
    let item: CreatorQuotaMeterBarItem
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 6) {
            HStack(spacing: 6) {
                Image(systemName: item.systemIcon)
                    .font(.system(size: compact ? 10 : 11, weight: .bold))
                    .foregroundStyle(item.isNearOrAtLimit ? PartnerHubTheme.crimson : PartnerHubTheme.roseCoral)

                Text(item.title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
                    .lineLimit(1)

                if !compact {
                    Text(item.quotaGroupLabel)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(PartnerHubTheme.mutedSurface)
                        .clipShape(Capsule())
                }

                Spacer(minLength: 4)

                Text(item.formattedCounter)
                    .font(.system(size: compact ? 11 : 12, weight: .heavy, design: .rounded))
                    .foregroundStyle(item.isNearOrAtLimit ? PartnerHubTheme.crimson : PartnerHubTheme.textPrimary)
            }

            GeometryReader { geo in
                let totalWidth = max(0, geo.size.width)
                let fillWidth = item.used > 0 ? max(10, totalWidth * item.progressRatio) : 0
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(PartnerHubTheme.mutedSurface)
                        .frame(height: compact ? 6 : 7.5)
                    if fillWidth > 0 {
                        Capsule()
                            .fill(
                                item.isNearOrAtLimit
                                    ? AnyShapeStyle(PartnerHubTheme.roseCoralGradient)
                                    : AnyShapeStyle(PartnerHubTheme.champagneGradient)
                            )
                            .frame(width: min(totalWidth, fillWidth), height: compact ? 6 : 7.5)
                    }
                }
            }
            .frame(height: compact ? 6 : 7.5)
        }
    }
}
