import SwiftUI

/// Expert Boost — Native Toggle `"Allow Affiliates & Creators to Promote Me"`, `5%–25%` Commission Slider, Interactive `AED 100–2,000` Booking Value Simulator, Headline & Auto-Sync Reels controls, Live KPIs & Top Promoters leaderboard.
struct ExpertBoostTabView: View {
    var isEmbedded: Bool = false

    @EnvironmentObject private var viewModel: PartnerHubViewModel

    private let presetRates: [Double] = [5.0, 10.0, 15.0, 20.0, 25.0]

    private var simulatedBookingAed: Double {
        min(2_000.0, max(100.0, viewModel.expertBoost.avgBookingValueAed))
    }

    private var sampleTotalCommissionAed: Double {
        simulatedBookingAed * (viewModel.expertBoost.commissionPct / 100.0)
    }

    private var samplePromoterShareAed: Double {
        simulatedBookingAed * (viewModel.expertBoost.promoterEffectivePct / 100.0)
    }

    private var samplePlatformLoyaltyAed: Double {
        simulatedBookingAed * (viewModel.expertBoost.platformLoyaltyEffectivePct / 100.0)
    }

    private var sampleExpertNetAed: Double {
        max(0.0, simulatedBookingAed - sampleTotalCommissionAed)
    }

    var body: some View {
        if isEmbedded {
            boostScrollContent
        } else {
            NavigationStack {
                boostScrollContent
                    .navigationTitle("Expert Boost")
                    .navigationBarTitleDisplayMode(.large)
            }
        }
    }

    private var boostScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                zeroClickRiskHeroCard

                commissionAndSimulatorCard

                liveKpiSection

                topPromotersCard

                specialistSafetyFootnote
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
        .refreshable {
            await viewModel.loadExpertBoost()
        }
    }

    // MARK: - Hero Toggle + `AED 0 Click Risk` Badge

    private var zeroClickRiskHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(PartnerHubTheme.emerald)
                    Text("AED 0 Click Risk")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(PartnerHubTheme.emerald.opacity(0.28))
                .clipShape(Capsule())

                Spacer()

                Text(viewModel.expertBoost.isEnabled ? "BOOST LIVE" : "PAUSED")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(viewModel.expertBoost.isEnabled ? PartnerHubTheme.gold : .white.opacity(0.7))
            }

            Toggle(isOn: $viewModel.expertBoost.isEnabled) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Allow Affiliates & Creators to Promote Me")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Pay 0 AED for views or clicks. Commission is deducted only when a customer completes and pays for your booking.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.80))
                }
            }
            .tint(PartnerHubTheme.emerald)
            .onChange(of: viewModel.expertBoost.isEnabled) { _, _ in
                PartnerHaptics.lightImpact()
            }
        }
        .padding(18)
        .background(PartnerHubTheme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 5%–25% Commission Slider, Interactive Booking Simulator & Campaign Settings

    private var commissionAndSimulatorCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 16) {
                // 1. Commission Rate Slider
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Booking Boost Commission")
                            .font(.headline)
                        Text("Adjustable anytime between 5.0% and 25.0%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(AEDFormatter.pct(viewModel.expertBoost.commissionPct))
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                }

                Slider(
                    value: $viewModel.expertBoost.commissionPct,
                    in: 5.0...25.0,
                    step: 0.5
                )
                .tint(PartnerHubTheme.royalBlue)

                HStack(spacing: 8) {
                    ForEach(presetRates, id: \.self) { rate in
                        let selected = abs(viewModel.expertBoost.commissionPct - rate) < 0.01
                        Button {
                            PartnerHaptics.lightImpact()
                            viewModel.expertBoost.commissionPct = rate
                        } label: {
                            Text("\(Int(rate))%")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(selected ? .white : PartnerHubTheme.royalBlue)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(
                                    selected
                                        ? PartnerHubTheme.royalBlue
                                        : PartnerHubTheme.royalBlue.opacity(0.10)
                                )
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider()

                // 2. Interactive Booking Value Simulator (`AED 100 – AED 2,000`)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Interactive Booking Simulator", systemImage: "slider.horizontal.below.rectangle")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(AEDFormatter.aed(simulatedBookingAed, decimals: false))
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                    }

                    Slider(
                        value: Binding(
                            get: { simulatedBookingAed },
                            set: { viewModel.expertBoost.avgBookingValueAed = $0 }
                        ),
                        in: 100.0...2_000.0,
                        step: 25.0
                    )
                    .tint(PartnerHubTheme.emerald)

                    HStack {
                        Text("AED 100")
                        Spacer()
                        Text("Slide to simulate your average service ticket")
                        Spacer()
                        Text("AED 2,000")
                    }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }

                // 3. Live 80% Promoter / 20% Lipslay + Loyalty Pool Breakdown
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Live 80 / 20 Revenue Split Preview")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("On \(AEDFormatter.aed(simulatedBookingAed, decimals: false))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    GeometryReader { geo in
                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(PartnerHubTheme.emerald)
                                .frame(width: max(24, geo.size.width * 0.80 - 1.5))
                            RoundedRectangle(cornerRadius: 4)
                                .fill(PartnerHubTheme.gold)
                                .frame(width: max(14, geo.size.width * 0.20 - 1.5))
                        }
                    }
                    .frame(height: 8)

                    splitRow(
                        dotColor: PartnerHubTheme.emerald,
                        title: "80% Direct to Creator / Promoter",
                        rateText: AEDFormatter.pct(viewModel.expertBoost.promoterEffectivePct, decimals: 2),
                        amountText: AEDFormatter.aed(samplePromoterShareAed)
                    )

                    splitRow(
                        dotColor: PartnerHubTheme.gold,
                        title: "20% Platform + Creator Loyalty Pool",
                        rateText: AEDFormatter.pct(viewModel.expertBoost.platformLoyaltyEffectivePct, decimals: 2),
                        amountText: AEDFormatter.aed(samplePlatformLoyaltyAed)
                    )

                    Divider()

                    HStack {
                        Text("Your Retained Booking Share")
                            .font(.subheadline.weight(.bold))
                        Spacer()
                        Text("\(AEDFormatter.pct(viewModel.expertBoost.specialistRetainedPct)) (\(AEDFormatter.aed(sampleExpertNetAed)))")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                    }
                }
                .padding(12)
                .background(PartnerHubTheme.inputBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                Text("Illustrative commission estimate only. Partner commissions accrue solely on verified, completed customer bookings and orders after the 48h verification window. Individual results vary; no guaranteed income.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()

                // 4. Offer Headline & Auto-Sync Reels Controls
                VStack(alignment: .leading, spacing: 8) {
                    Text("Marketplace Campaign Headline")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    TextField("e.g. Verified Home Bridal & Luxury Hair Specialist", text: $viewModel.expertBoost.headline)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Toggle(isOn: $viewModel.expertBoost.autoSyncReels) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-Sync My Lipslay Reels to Creator Kits")
                                .font(.subheadline.weight(.semibold))
                            Text("Lets verified affiliates promote your public portfolio Reels with 1 tap.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(PartnerHubTheme.royalBlue)
                    .padding(.top, 4)
                }

                Button {
                    Task { await viewModel.saveExpertBoost() }
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isSavingExpertBoost {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                        }
                        Text(viewModel.isAuthenticated ? "Save Expert Boost Settings" : "Sign In as Specialist to Activate")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(PartnerHubTheme.royalBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(viewModel.isSavingExpertBoost)
            }
        }
    }

    private func splitRow(dotColor: Color, title: String, rateText: String, amountText: String) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(rateText) • \(amountText)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    // MARK: - Live Specialist KPI Cards

    private var liveKpiSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Live Creator Attribution KPIs")
                .font(.headline)
                .padding(.horizontal, 2)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 12
            ) {
                PartnerStatTile(
                    label: "Link Clicks",
                    value: AEDFormatter.compactCount(viewModel.expertBoost.attributedClicks),
                    subtitle: "AED 0 CPC cost",
                    icon: "cursorarrow.click.2",
                    accent: PartnerHubTheme.royalBlue
                )
                PartnerStatTile(
                    label: "Confirmed Bookings",
                    value: AEDFormatter.compactCount(viewModel.expertBoost.attributedBookings),
                    subtitle: "Verified & paid",
                    icon: "calendar.badge.checkmark",
                    accent: PartnerHubTheme.emerald
                )
                PartnerStatTile(
                    label: "Active Promoters",
                    value: AEDFormatter.compactCount(viewModel.expertBoost.activePromotersCount),
                    subtitle: "Sharing your profile",
                    icon: "person.2.wave.2.fill",
                    accent: PartnerHubTheme.navy
                )
                PartnerStatTile(
                    label: "Cleared / Escrow",
                    value: AEDFormatter.aed(viewModel.expertBoost.commissionPaidAed),
                    subtitle: "Escrow: \(AEDFormatter.aed(viewModel.expertBoost.escrowPendingAed))",
                    icon: "lock.shield.fill",
                    accent: PartnerHubTheme.gold
                )
            }
        }
    }

    // MARK: - Top Promoters Leaderboard

    private var topPromotersCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Top Creators Promoting You", systemImage: "person.3.sequence.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(title: "Verified Bookings", tint: PartnerHubTheme.emerald)
                }

                if viewModel.expertBoost.topPromoters.isEmpty {
                    Text("Once creators share your profile link and generate bookings, your top-performing promoters appear here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(viewModel.expertBoost.topPromoters) { promoter in
                        HStack(spacing: 10) {
                            PartnerPeerAvatarView(
                                name: promoter.name,
                                avatarPath: promoter.avatarUrl,
                                size: 38
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(promoter.name)
                                    .font(.subheadline.weight(.semibold))
                                Text("\(promoter.clicks) clicks • \(promoter.bookings) confirmed bookings")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text(AEDFormatter.aed(promoter.earnedAed))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(PartnerHubTheme.emerald)
                                if !promoter.partnerCode.isEmpty {
                                    Text(promoter.partnerCode)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    private var specialistSafetyFootnote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(PartnerHubTheme.royalBlue)
                .padding(.top, 1)
            Text("Lipslay Specialists & Salons never buy upfront ad credits here—commissions settle automatically from completed customer bookings. External web merchants manage advertiser escrow on the Lipslay Web Business Portal.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(PartnerHubTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
