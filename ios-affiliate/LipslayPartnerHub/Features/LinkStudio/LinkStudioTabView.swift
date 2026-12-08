import SwiftUI

/// Link Studio — `lipslay.ae/partner-hub/r/CODE` Sub-ID link builder (6 social presets + custom), Vanity Promo Code (`>= 4` chars), `7D / 30D / All` Funnel Analytics, Saved Links History & Recent Conversions.
struct LinkStudioTabView: View {
    var isEmbedded: Bool = false

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @State private var qrLinkToInspect: GeneratedPartnerLink?

    private let subIdPresets: [String] = [
        "ig_reel",
        "tiktok_bio",
        "whatsapp_status",
        "youtube_shorts",
        "snap_story",
        "x_thread"
    ]

    private let projectOptions: [(slug: String, label: String)] = [
        ("lipslay-beauty-spa", "Lipslay UAE — Salon & Home Spa"),
        ("lipslay-experts", "Lipslay Verified Specialists"),
        ("lipslay-shop", "Lipslay Pro Beauty & B2B Shop"),
        ("hamsafar", "Hamsafar Royal Matrimony Worldwide"),
        ("external-web", "Verified External Partner Websites")
    ]

    var body: some View {
        if isEmbedded {
            studioScrollContent
        } else {
            NavigationStack {
                studioScrollContent
                    .navigationTitle("Link Studio")
                    .navigationBarTitleDisplayMode(.large)
            }
        }
    }

    private var studioScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                linkBuilderCard

                if let generated = viewModel.latestGeneratedLink {
                    generatedLinkResultCard(generated)
                }

                liveFunnelAnalyticsCard

                if !viewModel.analytics.subIdBreakdown.isEmpty {
                    subIdBreakdownCard
                }

                savedLinksHistoryCard

                recentConversionsCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
        .refreshable {
            await viewModel.loadAnalytics()
        }
        .sheet(item: $qrLinkToInspect) { link in
            PartnerQRCodeSheet(
                title: link.offerTitle,
                subtitle: "Sub-ID: \(link.subId.isEmpty ? "direct" : link.subId) • \(link.projectSlug)",
                urlString: link.shortUrl,
                promoCode: link.promoCode
            )
        }
    }

    // MARK: - Sub-ID & Vanity Code Builder

    private var linkBuilderCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Shortlink & Sub-ID Builder", systemImage: "wand.and.stars")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    PartnerBadgePill(title: "180d Cookie", icon: "link", tint: PartnerHubTheme.royalBlue)
                }

                // Target Project Picker
                VStack(alignment: .leading, spacing: 6) {
                    Text("Target Project or Vertical")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("Target Project", selection: $viewModel.selectedProjectSlug) {
                        ForEach(projectOptions, id: \.slug) { item in
                            Text(item.label).tag(item.slug)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Specific Marketplace Offer Picker (Deduplicated `offerRef`)
                if !viewModel.offers.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Specific Specialist / Brand Offer (Optional)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        Picker("Offer", selection: $viewModel.selectedOfferId) {
                            Text("All Project Services (Universal Deep-Link)").tag("")
                            ForEach(MarketplaceOffer.deduplicate(viewModel.offers)) { offer in
                                Text("\(offer.title) (\(offer.commissionDisplayLabel))")
                                    .tag(offer.offerRef)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                // Sub-ID Input + 6 Social Presets
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sub-ID Channel Tag (Tracks which Reel, Bio, or Story converted)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    TextField("e.g. ig_reel_bridal_dubai", text: $viewModel.subIdInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(subIdPresets, id: \.self) { preset in
                                Button {
                                    PartnerHaptics.lightImpact()
                                    viewModel.subIdInput = preset
                                } label: {
                                    Text(preset)
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(
                                            viewModel.subIdInput == preset ? .white : PartnerHubTheme.royalBlue
                                        )
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            viewModel.subIdInput == preset
                                                ? PartnerHubTheme.royalBlue
                                                : PartnerHubTheme.royalBlue.opacity(0.10)
                                        )
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Vanity Promo Code Input (`>= 4` alphanumeric validation)
                let customCodeAlphaNumCount = viewModel.customPromoCodeInput.filter { $0.isLetter || $0.isNumber }.count
                let hasShortCustomCode = !viewModel.customPromoCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && customCodeAlphaNumCount < 4

                VStack(alignment: .leading, spacing: 6) {
                    Text("Custom Vanity Promo Code (Optional — min 4 chars)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("e.g. SIMRAN10 or DUBAI20", text: $viewModel.customPromoCodeInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    if hasShortCustomCode {
                        Text("Promo code must be at least 4 letters or numbers.")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(PartnerHubTheme.crimson)
                    }
                }

                Button {
                    guard PartnerActionDebouncer.shared.allow("link_studio.generate") else { return }
                    PartnerHaptics.lightImpact()
                    Task { await viewModel.generateTrackingLink() }
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isGeneratingLink {
                            ProgressView().tint(PartnerHubTheme.goldButtonInk)
                        } else {
                            Image(systemName: "bolt.horizontal.fill")
                        }
                        Text(viewModel.isAuthenticated ? "Generate Tracking Shortlink" : "Sign In Free & Generate Link")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundStyle(PartnerHubTheme.goldButtonInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(PartnerHubTheme.champagneGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: PartnerHubTheme.champagneGold.opacity(0.28), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isGeneratingLink || hasShortCustomCode)
            }
        }
    }

    // MARK: - Generated Shortlink Result Card

    private func generatedLinkResultCard(_ link: GeneratedPartnerLink) -> some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    PartnerBadgePill(title: "READY TO SHARE", icon: "checkmark.circle.fill", tint: PartnerHubTheme.emerald)
                    if let promo = PartnerURLNormalizer.cleanNonNullString(link.promoCode) {
                        PartnerBadgePill(title: "Code: \(promo)", icon: "tag.fill", tint: PartnerHubTheme.gold)
                    }
                    Spacer()
                    Text("Sub-ID: \(link.subId)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }

                Text(link.shortUrl)
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(PartnerHubTheme.royalBlue)
                    .textSelection(.enabled)

                if link.goShortUrl != link.shortUrl && !link.goShortUrl.isEmpty {
                    Text("Short alias: \(link.goShortUrl)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                HStack(spacing: 8) {
                    Button {
                        guard PartnerActionDebouncer.shared.allow("link_studio.copy_link") else { return }
                        PartnerHaptics.lightImpact()
                        guard viewModel.requireAuthForCreatorShare("Sign in free to copy your tracked creator link!") else { return }
                        viewModel.copyTextToClipboard(link.shortUrl, confirmation: "Copied \(link.shortUrl)")
                    } label: {
                        Label("Copy Link", systemImage: "doc.on.doc")
                            .font(.footnote.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(PartnerHubTheme.champagneGradient)
                            .foregroundStyle(PartnerHubTheme.goldButtonInk)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        guard PartnerActionDebouncer.shared.allow("link_studio.copy_text") else { return }
                        PartnerHaptics.lightImpact()
                        guard viewModel.requireAuthForCreatorShare("Sign in free to copy your tracked creator caption & link!") else { return }
                        viewModel.copyTextToClipboard(
                            link.whatsappShareText,
                            confirmation: "Copied WhatsApp/Reel caption + link!"
                        )
                    } label: {
                        Label("Copy Text", systemImage: "text.bubble.fill")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(PartnerHubTheme.emerald.opacity(0.14))
                            .foregroundStyle(PartnerHubTheme.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if viewModel.isAuthenticated, let shareURL = URL(string: link.shortUrl) {
                        ShareLink(
                            item: shareURL,
                            subject: Text(link.offerTitle),
                            message: Text(link.whatsappShareText)
                        ) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.footnote.weight(.semibold))
                                .frame(width: 40, height: 36)
                                .background(PartnerHubTheme.royalBlue.opacity(0.12))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            guard PartnerActionDebouncer.shared.allow("link_studio.share_auth") else { return }
                            _ = viewModel.requireAuthForCreatorShare("Sign in free to share your tracked creator link!")
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.footnote.weight(.semibold))
                                .frame(width: 40, height: 36)
                                .background(PartnerHubTheme.royalBlue.opacity(0.12))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        guard PartnerActionDebouncer.shared.allow("link_studio.qr") else { return }
                        PartnerHaptics.lightImpact()
                        guard viewModel.requireAuthForCreatorShare("Sign in free to generate your tracked QR Standee!") else { return }
                        qrLinkToInspect = link
                    } label: {
                        Image(systemName: "qrcode")
                            .font(.footnote.weight(.semibold))
                            .frame(width: 40, height: 36)
                            .background(PartnerHubTheme.subtleSurface)
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Live Conversion Funnel (`7D / 30D / All` + EPC & CR)

    private var liveFunnelAnalyticsCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    Label("Live Attribution Funnel", systemImage: "chart.bar.xaxis")
                        .font(.headline)
                    Spacer()
                    if viewModel.isLoadingAnalytics {
                        ProgressView()
                            .scaleEffect(0.75)
                    }
                }

                // 7D / 30D / All Period Selector + EPC & CR Pills
                HStack(spacing: 8) {
                    ForEach(AnalyticsPeriod.allCases) { period in
                        let isSelected = (viewModel.analyticsPeriod == period)
                        Button {
                            viewModel.selectAnalyticsPeriod(period)
                        } label: {
                            Text(period.label)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(isSelected ? .white : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(isSelected ? PartnerHubTheme.royalBlue : PartnerHubTheme.inputBackground)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    PartnerBadgePill(
                        title: "EPC \(AEDFormatter.aed(viewModel.analytics.epcAed))",
                        tint: PartnerHubTheme.royalBlue
                    )
                    PartnerBadgePill(
                        title: "\(AEDFormatter.pct(viewModel.analytics.conversionRatePct)) CR",
                        tint: PartnerHubTheme.emerald
                    )
                }

                FunnelStageRow(
                    stepNumber: 1,
                    title: "Link Clicks",
                    subtitle: "\(AEDFormatter.compactCount(viewModel.analytics.uniqueClicks)) unique visitors",
                    valueText: AEDFormatter.compactCount(viewModel.analytics.totalClicks),
                    accent: PartnerHubTheme.royalBlue,
                    ratio: 1.0
                )

                FunnelStageRow(
                    stepNumber: 2,
                    title: "Verified Signups & Inquiries",
                    subtitle: "Attributed within cookie window",
                    valueText: AEDFormatter.compactCount(viewModel.analytics.signupsCount),
                    accent: PartnerHubTheme.navy,
                    ratio: stageRatio(
                        numerator: viewModel.analytics.signupsCount,
                        denominator: max(1, viewModel.analytics.totalClicks)
                    )
                )

                FunnelStageRow(
                    stepNumber: 3,
                    title: "Pending (48h) Verification",
                    subtitle: "\(viewModel.analytics.escrowConversionsCount) active hold orders",
                    valueText: AEDFormatter.aed(viewModel.analytics.escrowAmountAed),
                    accent: PartnerHubTheme.amber,
                    ratio: stageRatio(
                        numerator: viewModel.analytics.escrowConversionsCount,
                        denominator: max(1, viewModel.analytics.signupsCount)
                    )
                )

                FunnelStageRow(
                    stepNumber: 4,
                    title: "Cleared & Paid Commissions",
                    subtitle: "\(viewModel.analytics.paidConversionsCount) settled orders",
                    valueText: AEDFormatter.aed(viewModel.analytics.paidAmountAed),
                    accent: PartnerHubTheme.emerald,
                    ratio: stageRatio(
                        numerator: viewModel.analytics.paidConversionsCount,
                        denominator: max(1, viewModel.analytics.conversionsCount)
                    )
                )
            }
        }
    }

    private func stageRatio(numerator: Int, denominator: Int) -> Double {
        guard numerator > 0, denominator > 0 else { return 0.06 }
        return min(1.0, max(0.12, Double(numerator) / Double(denominator)))
    }

    // MARK: - Sub-ID Breakdown

    private var subIdBreakdownCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Performance by Sub-ID Tag")
                    .font(.headline)

                ForEach(viewModel.analytics.subIdBreakdown) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.subId)
                                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            Text("\(item.clicks) clicks • \(item.signups) signups • \(item.conversions) orders")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(AEDFormatter.aed(item.paidAed))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.emerald)
                            if item.escrowAed > 0 {
                                Text("+\(AEDFormatter.aed(item.escrowAed)) pending (48h)")
                                    .font(.caption2)
                                    .foregroundStyle(PartnerHubTheme.amber)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - Saved Links History

    private var savedLinksHistoryCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Saved Links History", systemImage: "clock.arrow.circlepath")
                        .font(.headline)
                    Spacer()
                    if !viewModel.savedLinksHistory.isEmpty {
                        Text("\(viewModel.savedLinksHistory.count) saved")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if viewModel.savedLinksHistory.isEmpty {
                    Text("Generated tracking shortlinks are saved here automatically for instant re-sharing and QR export.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(viewModel.savedLinksHistory.prefix(10)) { link in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(link.offerTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(link.shortUrl)
                                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                                    .foregroundStyle(PartnerHubTheme.royalBlue)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text("Sub-ID: \(link.subId.isEmpty ? "direct" : link.subId)")
                                    if let promo = PartnerURLNormalizer.cleanNonNullString(link.promoCode) {
                                        Text("• Code: \(promo)")
                                    }
                                    if link.clicks > 0 || link.conversions > 0 {
                                        Text("• \(link.clicks) clicks / \(link.conversions) conv")
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 4)

                            Button {
                                guard PartnerActionDebouncer.shared.allow("link_studio.history_copy") else { return }
                                PartnerHaptics.lightImpact()
                                guard viewModel.requireAuthForCreatorShare("Sign in free to copy your tracked creator link!") else { return }
                                viewModel.copyTextToClipboard(link.shortUrl, confirmation: "Copied \(link.shortUrl)")
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(PartnerHubTheme.royalBlue)
                                    .frame(width: 32, height: 32)
                                    .background(PartnerHubTheme.royalBlue.opacity(0.10))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            if viewModel.isAuthenticated, let shareURL = URL(string: link.shortUrl) {
                                ShareLink(item: shareURL, message: Text(link.whatsappShareText)) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(PartnerHubTheme.emerald)
                                        .frame(width: 32, height: 32)
                                        .background(PartnerHubTheme.emerald.opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            } else {
                                Button {
                                    guard PartnerActionDebouncer.shared.allow("link_studio.history_share") else { return }
                                    _ = viewModel.requireAuthForCreatorShare("Sign in free to share your tracked creator link!")
                                } label: {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(PartnerHubTheme.emerald)
                                        .frame(width: 32, height: 32)
                                        .background(PartnerHubTheme.emerald.opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }

                            Button {
                                guard PartnerActionDebouncer.shared.allow("link_studio.history_qr") else { return }
                                PartnerHaptics.lightImpact()
                                guard viewModel.requireAuthForCreatorShare("Sign in free to generate your tracked QR Standee!") else { return }
                                qrLinkToInspect = link
                            } label: {
                                Image(systemName: "qrcode")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(PartnerHubTheme.textPrimary)
                                    .frame(width: 32, height: 32)
                                    .background(PartnerHubTheme.subtleSurface)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 0.8)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 5)
                    }
                }
            }
        }
    }

    // MARK: - Recent Conversions

    private var recentConversionsCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Recent Attributed Conversions", systemImage: "checkmark.seal.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(title: "Pending (48h)", tint: PartnerHubTheme.emerald)
                }

                if viewModel.analytics.recentConversions.isEmpty {
                    Text("No attributed conversions in this period yet. Share your Sub-ID shortlinks or QR posters to track verified orders in real time.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(viewModel.analytics.recentConversions.prefix(12)) { conv in
                        let isCleared = conv.status.lowercased() == "cleared" || conv.status.lowercased() == "paid"
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: isCleared ? "checkmark.circle.fill" : "clock.badge.checkmark")
                                .font(.system(size: 18))
                                .foregroundStyle(isCleared ? PartnerHubTheme.emerald : PartnerHubTheme.amber)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(conv.projectName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text("Ref #\(conv.externalOrderId) • Sub-ID: \(conv.subId)\(conv.createdAt.isEmpty ? "" : " • \(conv.createdAt)")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text("+\(AEDFormatter.aed(conv.affiliateAmountAed))")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(isCleared ? PartnerHubTheme.emerald : PartnerHubTheme.amber)
                                Text(isCleared ? "Cleared" : "Pending (48h)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(isCleared ? PartnerHubTheme.emerald : PartnerHubTheme.amber)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }
}

private struct FunnelStageRow: View {
    let stepNumber: Int
    let title: String
    let subtitle: String
    let valueText: String
    let accent: Color
    let ratio: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 8) {
                    Text("\(stepNumber)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(accent)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(valueText)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(accent.opacity(0.12))
                        .frame(height: 6)
                    Capsule()
                        .fill(accent)
                        .frame(width: max(18, geo.size.width * ratio), height: 6)
                }
            }
            .frame(height: 6)
        }
    }
}
