import SwiftUI
import UIKit

/// Studio Segment: **Creator Campaign Studio (`🎬 Campaigns`)**
/// 100% Native SwiftUI parity with Android & Web, strictly compliant with Apple App Store Guideline `3.1.1` (100% free creator participation; external brand funding remains desktop-managed).
struct PostAndEarnStudioView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel

    private var summary: CreatorPostSummary {
        viewModel.creatorPostSummary
    }

    private var partnerCode: String? {
        viewModel.currentUser?.partnerCode
    }

    private var selectedCampaign: CreatorCampaign? {
        viewModel.creatorCampaigns.first(where: { $0.id == viewModel.selectedCreatorCampaignId })
    }

    private var matchedCustomOfferTitle: String? {
        guard selectedCampaign == nil,
              !viewModel.selectedCreatorCampaignId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return viewModel.offers.first(where: {
            $0.offerRef == viewModel.selectedCreatorCampaignId || $0.id == viewModel.selectedCreatorCampaignId
        })?.title ?? viewModel.selectedCreatorCampaignId
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    earningsSummaryHeroCard

                    openCampaignBriefsSection(scrollProxy: scrollProxy)

                    postSubmissionFormCard
                        .id("postSubmissionForm")

                    submittedPostsSection
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
            .refreshable {
                async let campaignsReload: Void = viewModel.loadCreatorCampaigns()
                async let postsReload: Void = viewModel.loadCreatorPosts()
                _ = await (campaignsReload, postsReload)
            }
        }
    }

    // MARK: - 1. Creator Earnings Summary Strip (Active GCC / USD Currency Converter)

    private var earningsSummaryHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: "play.rectangle.on.rectangle.fill")
                        .foregroundStyle(PartnerHubTheme.gold)
                    Text("CREATOR CAMPAIGN STUDIO")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(PartnerHubTheme.gold)
                }

                Spacer()

                Menu {
                    ForEach(PartnerDisplayCurrency.allCases) { currency in
                        Button {
                            viewModel.setDisplayCurrency(currency)
                        } label: {
                            HStack {
                                Text("\(currency.flagEmoji) \(currency.rawValue)")
                                if viewModel.selectedDisplayCurrency == currency {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("\(viewModel.selectedDisplayCurrency.flagEmoji) \(viewModel.selectedDisplayCurrency.rawValue)")
                            .font(.system(size: 11, weight: .bold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.16))
                    .clipShape(Capsule())
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Attributed Campaign Credits")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.78))
                Text(viewModel.formattedWalletAmount(summary.totalCombinedEarnedAed))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }

            HStack(spacing: 10) {
                heroMetricPill(
                    label: "Campaign Milestones",
                    value: viewModel.formattedWalletAmount(summary.totalPostBountiesAed),
                    icon: "sparkles"
                )
                heroMetricPill(
                    label: "Booking Commission",
                    value: viewModel.formattedWalletAmount(summary.totalCpaEarnedAed),
                    icon: "bag.fill.badge.plus"
                )
            }

            Divider()
                .overlay(Color.white.opacity(0.18))

            HStack {
                Label(
                    "\(summary.verifiedPosts)/\(summary.totalPosts) Verified Posts",
                    systemImage: "checkmark.seal.fill"
                )
                Spacer()
                Label(
                    "\(AEDFormatter.compactCount(summary.totalVerifiedClicks)) Verified Clicks",
                    systemImage: "cursorarrow.click.2"
                )
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.90))
        }
        .padding(18)
        .background(PartnerHubTheme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func heroMetricPill(label: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PartnerHubTheme.gold)
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.80))
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.8)
                .lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 2. Open Creator Campaign Briefs

    private func openCampaignBriefsSection(scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open Creator Campaign Briefs")
                        .font(.headline)
                    Text("Copy the caption & tracking link, publish your Reel/Video, then submit the post URL below.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if viewModel.isLoadingCreatorCampaigns {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    PartnerBadgePill(
                        title: "\(viewModel.creatorCampaigns.count) Live",
                        icon: "flame.fill",
                        tint: PartnerHubTheme.emerald
                    )
                }
            }

            LazyVStack(spacing: 12) {
                ForEach(viewModel.creatorCampaigns) { campaign in
                    CreatorCampaignBriefCard(
                        campaign: campaign,
                        isSelected: viewModel.selectedCreatorCampaignId == campaign.id,
                        isAuthenticated: viewModel.isAuthenticated,
                        formattedBounty: viewModel.formattedWalletAmount(campaign.perPostBountyAed),
                        shareUrlString: campaign.effectiveShareUrl(partnerCode: partnerCode),
                        briefCaptionText: campaign.formattedBriefCaption(partnerCode: partnerCode),
                        onRequireAuth: {
                            _ = viewModel.requireAuthForCreatorShare("Sign in free to share your tracked creator campaign link!")
                        },
                        onCopyBriefAndLink: {
                            guard viewModel.requireAuthForCreatorShare("Sign in free to copy your tracked campaign brief & link!") else { return }
                            let text = campaign.formattedBriefCaption(partnerCode: partnerCode)
                            viewModel.copyTextToClipboard(
                                text,
                                confirmation: "Copied caption, tags & tracking link for \(campaign.partnerName)!"
                            )
                        },
                        onSelectForSubmit: {
                            viewModel.prefillPostSubmission(from: campaign)
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                scrollProxy.scrollTo("postSubmissionForm", anchor: .top)
                            }
                        }
                    )
                }
            }
        }
    }

    // MARK: - 3. Social Post Submission Form

    private var postSubmissionFormCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Submit Published Social Post", systemImage: "paperplane.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    PartnerBadgePill(
                        title: "100% Free",
                        icon: "checkmark.shield.fill",
                        tint: PartnerHubTheme.emerald
                    )
                }

                // Campaign Selector
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Target Campaign / Offer")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Menu {
                        ForEach(viewModel.creatorCampaigns) { camp in
                            Button {
                                viewModel.prefillPostSubmission(from: camp)
                            } label: {
                                HStack {
                                    Text("\(camp.partnerName) — \(camp.title)")
                                    if viewModel.selectedCreatorCampaignId == camp.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "megaphone.fill")
                                .font(.caption)
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                            Text(
                                selectedCampaign.map { "\($0.partnerName) — \($0.title)" }
                                    ?? matchedCustomOfferTitle.map { "Marketplace Offer — \($0)" }
                                    ?? "Select Creator Campaign"
                            )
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

                // Social Platform Picker
                VStack(alignment: .leading, spacing: 6) {
                    Text("2. Social Platform")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(CreatorSocialPlatform.allCases) { platform in
                                let active = (viewModel.postPlatformInput == platform)
                                Button {
                                    PartnerHaptics.lightImpact()
                                    viewModel.postPlatformInput = platform
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: platform.systemImage)
                                            .font(.system(size: 12, weight: .semibold))
                                        Text(platform.displayName)
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                    .foregroundStyle(active ? .white : .primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(active ? PartnerHubTheme.royalBlue : PartnerHubTheme.inputBackground)
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // HTTPS Post URL Input
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("3. Public Post URL (HTTPS)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        let trimmedUrl = viewModel.postUrlInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedUrl.isEmpty {
                            let valid = viewModel.isValidHttpsSocialUrl(trimmedUrl)
                            Label(
                                valid ? "Valid HTTPS URL" : "Must start with https://",
                                systemImage: valid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                            )
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(valid ? PartnerHubTheme.emerald : PartnerHubTheme.amber)
                        }
                    }

                    HStack(spacing: 8) {
                        TextField(viewModel.postPlatformInput.urlPlaceholder, text: $viewModel.postUrlInput)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.subheadline)

                        if !viewModel.postUrlInput.isEmpty {
                            Button {
                                viewModel.postUrlInput = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !pasted.isEmpty {
                                viewModel.postUrlInput = pasted
                                PartnerHaptics.lightImpact()
                            }
                        } label: {
                            Text("Paste")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(PartnerHubTheme.royalBlue.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                // Caption & Required Mention / Hashtags
                VStack(alignment: .leading, spacing: 6) {
                    Text("4. Post Caption / Mention & Hashtags")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    TextField(
                        "@lipslay.ae #LipslayUAE #SalonAtHome #LipslayPartner",
                        text: $viewModel.postCaptionInput,
                        axis: .vertical
                    )
                    .lineLimit(2...4)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    Task {
                        _ = await viewModel.submitSocialPost()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isSubmittingCreatorPost {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "checkmark.seal.fill")
                        }
                        Text(viewModel.isSubmittingCreatorPost ? "Verifying & Submitting…" : "Verify & Submit Post")
                            .font(.subheadline.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(PartnerHubTheme.royalBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .disabled(viewModel.isSubmittingCreatorPost)

                Text("Anti-fraud click & booking verification runs automatically. Once your post reaches the required unique verified clicks, your campaign milestone credit clears alongside ongoing booking Commission.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 4. My Submitted Posts List

    private var submittedPostsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("My Submitted Posts")
                    .font(.headline)
                Spacer()
                if viewModel.isLoadingCreatorPosts {
                    ProgressView()
                        .controlSize(.small)
                } else if !viewModel.creatorPosts.isEmpty {
                    Text("\(viewModel.creatorPosts.count) total")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            if !viewModel.isAuthenticated {
                PartnerSectionCard {
                    VStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                            .font(.system(size: 32))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                        Text("Sign In Free to Track Your Posts & Campaign Milestones")
                            .font(.subheadline.weight(.bold))
                        Text("Your submitted TikTok, Instagram Reel, YouTube Short, and Snapchat links sync automatically with your Unified Wallet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button {
                            viewModel.showAuthSheet = true
                        } label: {
                            Text("Sign In / Create Free Creator Account")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(PartnerHubTheme.royalBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(.vertical, 6)
                }
            } else if viewModel.creatorPosts.isEmpty {
                PartnerSectionCard {
                    VStack(spacing: 8) {
                        Image(systemName: "video.badge.plus")
                            .font(.system(size: 30))
                            .foregroundStyle(.secondary)
                        Text("No Social Posts Submitted Yet")
                            .font(.subheadline.weight(.bold))
                        Text("Pick any open campaign brief above, publish your video with the tracking link, and paste the HTTPS post URL to verify campaign milestones + booking Commission.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(viewModel.creatorPosts) { post in
                        SubmittedCreatorPostCard(
                            post: post,
                            formattedBounty: viewModel.formattedWalletAmount(post.bountyAmountAed),
                            formattedCpaEarned: viewModel.formattedWalletAmount(post.cpaEarnedAed),
                            onCopyTrackingLink: {
                                viewModel.copyTextToClipboard(
                                    post.shareUrl,
                                    confirmation: "Tracking link copied! Share it in your bio or comments to boost verified clicks."
                                )
                            }
                        )
                    }
                }
            }
        }
    }
}

// MARK: - Open Campaign Brief Card

private struct CreatorCampaignBriefCard: View {
    let campaign: CreatorCampaign
    let isSelected: Bool
    let isAuthenticated: Bool
    let formattedBounty: String
    let shareUrlString: String
    let briefCaptionText: String
    let onRequireAuth: () -> Void
    let onCopyBriefAndLink: () -> Void
    let onSelectForSubmit: () -> Void

    var body: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    PartnerBadgePill(
                        title: campaign.category,
                        icon: "sparkles",
                        tint: PartnerHubTheme.royalBlue
                    )
                    if campaign.escrowFunded {
                        PartnerBadgePill(
                            title: "Escrow Funded",
                            icon: "lock.shield.fill",
                            tint: PartnerHubTheme.emerald
                        )
                    }
                    Spacer()
                    Text(campaign.partnerName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text(campaign.title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.primary)

                Text(campaign.briefInstructions)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                // Campaign Milestone + Commission Attribution Strip
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Campaign Milestone")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(campaign.perPostBountyAed > 0 ? "\(formattedBounty) at \(campaign.minVerifiedClicks) clicks" : "Commission Only")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.emerald)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PartnerHubTheme.emerald.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Booking Commission")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("\(AEDFormatter.pct(campaign.cpaCommissionPct)) Commission")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PartnerHubTheme.royalBlue.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Allowed Platforms
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(campaign.normalizedPlatforms) { platform in
                            HStack(spacing: 4) {
                                Image(systemName: platform.systemImage)
                                    .font(.system(size: 10, weight: .semibold))
                                Text(platform.displayName)
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(PartnerHubTheme.inputBackground)
                            .clipShape(Capsule())
                        }
                    }
                }

                // Required Tag & Hashtags Box
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "number")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PartnerHubTheme.gold)
                        .padding(.top, 1)
                    Text("\(campaign.requiredTag)  \(campaign.requiredHashtags)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PartnerHubTheme.inputBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                // 1-Tap Copy Caption + Link | Share | Submit Post
                HStack(spacing: 8) {
                    Button(action: onCopyBriefAndLink) {
                        Label("Copy Caption + Link", systemImage: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(PartnerHubTheme.royalBlue.opacity(0.11))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if isAuthenticated, let shareURL = URL(string: shareUrlString) {
                        ShareLink(
                            item: shareURL,
                            subject: Text(campaign.title),
                            message: Text(briefCaptionText)
                        ) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                .frame(width: 40, height: 40)
                                .background(PartnerHubTheme.royalBlue.opacity(0.11))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button(action: onRequireAuth) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                .frame(width: 40, height: 40)
                                .background(PartnerHubTheme.royalBlue.opacity(0.11))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Button(action: onSelectForSubmit) {
                        Label(isSelected ? "Selected" : "Submit Post", systemImage: isSelected ? "checkmark.circle.fill" : "arrow.down.doc.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                            .background(isSelected ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isSelected ? PartnerHubTheme.emerald.opacity(0.65) : Color.clear, lineWidth: 1.5)
        )
    }
}

// MARK: - Submitted Social Post Card (Milestone ProgressView + ShareSheet Trigger)

private struct SubmittedCreatorPostCard: View {
    let post: CreatorPost
    let formattedBounty: String
    let formattedCpaEarned: String
    let onCopyTrackingLink: () -> Void

    private var statusTint: Color {
        let lower = post.verificationStatus.lowercased()
        if lower == "verified" || lower == "approved" || lower == "active" {
            return PartnerHubTheme.emerald
        }
        if lower == "rejected" || lower == "flagged" || lower == "invalid" {
            return PartnerHubTheme.crimson
        }
        return PartnerHubTheme.amber
    }

    var body: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: post.socialPlatform.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                        Text(post.socialPlatform.displayName)
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(PartnerHubTheme.royalBlue)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(PartnerHubTheme.royalBlue.opacity(0.12))
                    .clipShape(Capsule())

                    PartnerBadgePill(
                        title: post.verificationBadge,
                        icon: statusTint == PartnerHubTheme.emerald ? "checkmark.seal.fill" : "clock.fill",
                        tint: statusTint
                    )

                    Spacer()

                    Text(post.submittedAt)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(post.campaignTitle)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)

                    if let url = URL(string: post.postUrl), post.postUrl.lowercased().hasPrefix("https://") {
                        Link(destination: url) {
                            HStack(spacing: 4) {
                                Image(systemName: "link")
                                    .font(.caption2)
                                Text(post.postUrl)
                                    .font(.caption)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption2)
                            }
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                        }
                    } else if !post.postUrl.isEmpty {
                        Text(post.postUrl)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                // Verified Clicks Milestone Progress
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(
                            post.bountyAmountAed > 0
                                ? "Campaign Milestone (\(formattedBounty))"
                                : "Verified Click Milestone",
                            systemImage: post.isMilestoneUnlocked ? "lock.open.fill" : "chart.bar.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(post.isMilestoneUnlocked ? PartnerHubTheme.emerald : .primary)

                        Spacer()

                        Text("\(post.verifiedUniqueClicks) / \(post.minVerifiedClicks) clicks")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(post.isMilestoneUnlocked ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue)
                    }

                    ProgressView(value: post.milestoneProgressRatio)
                        .tint(post.isMilestoneUnlocked ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue)

                    Text(
                        post.isMilestoneUnlocked
                            ? "Milestone reached! Status: \(post.bountyStatus.replacingOccurrences(of: "_", with: " ").capitalized)."
                            : "Share your tracking link below to reach \(post.minVerifiedClicks) unique verified clicks and complete this campaign milestone."
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                .padding(11)
                .background(PartnerHubTheme.inputBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                // Attributed Bookings & CPA Earned
                HStack {
                    Label("\(post.attributedBookings) Bookings", systemImage: "calendar.badge.checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text("Commission Earned: \(formattedCpaEarned)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PartnerHubTheme.emerald)
                }

                Divider()

                // ShareSheet Trigger + Copy Link
                HStack(spacing: 8) {
                    if let shareURL = URL(string: post.shareUrl) {
                        ShareLink(
                            item: shareURL,
                            subject: Text(post.campaignTitle),
                            message: Text("\(post.captionExcerpt)\n\(post.shareUrl)".trimmingCharacters(in: .whitespacesAndNewlines))
                        ) {
                            Label("Share Tracking Link", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                                .background(PartnerHubTheme.royalBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Button(action: onCopyTrackingLink) {
                        Label("Copy Link", systemImage: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .background(PartnerHubTheme.royalBlue.opacity(0.11))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
