import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import AVFoundation

// MARK: - Looping Vertical Reel AVPlayer Layer (`UIViewRepresentable`)

private final class PartnerReelPlayerContainerView: UIView {
    override class var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }

    private var queuePlayer: AVQueuePlayer?
    private var playerLooper: AVPlayerLooper?
    private(set) var currentURLString: String?

    func configure(urlString: String, isActive: Bool, isMuted: Bool) {
        if currentURLString != urlString {
            tearDownPlayer()
            currentURLString = urlString
            guard let url = URL(string: urlString) else { return }
            let item = AVPlayerItem(url: url)
            let qp = AVQueuePlayer(playerItem: item)
            qp.automaticallyWaitsToMinimizeStalling = true
            qp.isMuted = isMuted
            let looper = AVPlayerLooper(player: qp, templateItem: item)
            playerLayer.player = qp
            playerLayer.videoGravity = .resizeAspectFill
            queuePlayer = qp
            playerLooper = looper
        }

        queuePlayer?.isMuted = isMuted
        if isActive {
            if queuePlayer?.timeControlStatus != .playing {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
                queuePlayer?.play()
            }
        } else {
            queuePlayer?.pause()
        }
    }

    func pause() {
        queuePlayer?.pause()
    }

    func tearDownPlayer() {
        queuePlayer?.pause()
        playerLooper?.disableLooping()
        playerLooper = nil
        playerLayer.player = nil
        queuePlayer?.removeAllItems()
        queuePlayer = nil
        currentURLString = nil
    }

    deinit {
        tearDownPlayer()
    }
}

private struct PartnerReelVideoPlayerRepresentable: UIViewRepresentable {
    let urlString: String
    let isActive: Bool
    let isMuted: Bool

    func makeUIView(context: Context) -> PartnerReelPlayerContainerView {
        let view = PartnerReelPlayerContainerView()
        view.backgroundColor = .clear
        view.clipsToBounds = true
        view.configure(urlString: urlString, isActive: isActive, isMuted: isMuted)
        return view
    }

    func updateUIView(_ uiView: PartnerReelPlayerContainerView, context: Context) {
        uiView.configure(urlString: urlString, isActive: isActive, isMuted: isMuted)
    }

    static func dismantleUIView(_ uiView: PartnerReelPlayerContainerView, coordinator: ()) {
        uiView.tearDownPlayer()
    }
}

// MARK: - Dedicated Affiliate Reels Feed (`GET /api/v1/reels/feed` + `🔴 Go LIVE` + `🛍️ Earn · Promote` + Guideline 1.2 UGC Safety)

struct PartnerReelsAffiliateTabView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var activeReelId: String?
    @State private var isMuted: Bool = false
    @State private var isPausedByTap: Bool = false
    @State private var promoteSheetReel: AffiliateReelItem?
    @State private var commentsSheetReel: AffiliateReelItem?
    @State private var showPublishReelSheet: Bool = false
    @State private var activeFloatingReactionEmoji: String?
    @State private var reportTargetReel: AffiliateReelItem?
    @State private var showReportDialog: Bool = false

    private var reels: [AffiliateReelItem] {
        viewModel.visibleAffiliateReels
    }

    private var currentReel: AffiliateReelItem? {
        if let activeReelId, let match = reels.first(where: { $0.id == activeReelId }) {
            return match
        }
        return reels.first
    }

    private var trackedReelsPromoUrl: String {
        viewModel.affiliateReelShareUrl(for: currentReel)
    }

    var body: some View {
        ZStack(alignment: .top) {
            PartnerHubTheme.obsidianDeep
                .ignoresSafeArea()

            if viewModel.isLoadingReelsFeed && reels.isEmpty {
                loadingStateView
            } else if reels.isEmpty {
                emptyOrOfflineReelsView
            } else {
                verticalPagingReelsFeed
            }

            topOverlayActionBar
        }
        .preferredColorScheme(.dark)
        .task {
            if viewModel.visibleAffiliateReels.isEmpty {
                await viewModel.loadAffiliateReelsFeed()
            }
            if activeReelId == nil {
                activeReelId = viewModel.visibleAffiliateReels.first?.id
            }
        }
        .onChange(of: reels) { _, updated in
            if let current = activeReelId, updated.contains(where: { $0.id == current }) {
                return
            }
            activeReelId = updated.first?.id
        }
        .onChange(of: activeReelId) { _, _ in
            isPausedByTap = false
        }
        .onDisappear {
            isPausedByTap = true
        }
            .sheet(item: $promoteSheetReel) { reel in
            AffiliateReelPromoteSheet(
                reel: reel,
                promoCode: viewModel.resolvedPrimaryPromoCode,
                trackedUrl: viewModel.affiliateReelShareUrl(for: reel),
                onCopyLink: {
                    let url = viewModel.affiliateReelShareUrl(for: reel)
                    viewModel.copyTextToClipboard(
                        url,
                        confirmation: "Copied Affiliate Reel link: \(url)"
                    )
                },
                onShareWhatsApp: {
                    let url = viewModel.affiliateReelShareUrl(for: reel)
                    let caption = "✨ Watch \(reel.creatorName) (\(reel.serviceOfferTitle)) on Lipslay & book at home with code \(viewModel.resolvedPrimaryPromoCode): \(url) #ad #LipslayPartner"
                    viewModel.launchSocialAppDeepLink(for: .whatsapp, shareText: caption)
                },
                onOpenQuickLead: {
                    promoteSheetReel = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        viewModel.openQuickLeadModal()
                    }
                }
            )
            .presentationDetents([.height(390), .medium])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $commentsSheetReel) { reel in
            PartnerReelCommentsSheet(reel: reel)
                .environmentObject(viewModel)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showPublishReelSheet) {
            PartnerReelPublishSheet()
                .environmentObject(viewModel)
        }
        .confirmationDialog(
            "Creator & UGC Safety Options",
            isPresented: $showReportDialog,
            titleVisibility: .visible
        ) {
            if let target = reportTargetReel {
                Button("Report Inappropriate or Misleading Content", role: .destructive) {
                    viewModel.reportOrBlockReel(target, reason: "Inappropriate or misleading reel content", blockCreator: false)
                }
                Button("Report Spam or Unauthorized Promotion", role: .destructive) {
                    viewModel.reportOrBlockReel(target, reason: "Spam or unauthorized commercial claim", blockCreator: false)
                }
                Button("Block \(target.creatorName) & Hide Posts", role: .destructive) {
                    viewModel.reportOrBlockReel(target, reason: "User blocked creator from Reels feed", blockCreator: true)
                }
                Button("Not Interested (Hide Reel)") {
                    viewModel.hideReelLocally(target)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Lipslay reviews reported Reels within 24 hours under Community & App Store Guideline 1.2 safety standards.")
        }
    }

    // MARK: - Top Overlay Bar (`🔴 Go LIVE` + Mute + Refresh + UGC Safety `⋯`)

    private var topOverlayActionBar: some View {
        HStack(spacing: 8) {
            // 1. `🔴 Go LIVE` Pill -> Switches directly to `Studio -> Multi-Live`
            Button {
                PartnerHaptics.lightImpact()
                viewModel.selectedStudioSegment = .multiLive
                viewModel.isStudioShowingSubTool = true
                viewModel.selectedTab = .studio
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 7, height: 7)
                    Text("🔴 Go LIVE")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(PartnerHubTheme.crimson)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.9)
                )
                .shadow(color: PartnerHubTheme.crimson.opacity(0.45), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Go Live in Multi-Live Studio")

            Button {
                PartnerHaptics.lightImpact()
                guard viewModel.requireAuthForCreatorShare("Sign in free to publish a creator Reel!") else { return }
                showPublishReelSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus.rectangle.on.rectangle")
                        .font(.system(size: 11, weight: .bold))
                    Text("Publish Reel")
                        .font(.system(size: 11.5, weight: .bold))
                }
                .foregroundStyle(PartnerHubTheme.obsidianDeep)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(PartnerHubTheme.champagneGradient)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Publish Creator Reel")

            Spacer()

            Button {
                PartnerHaptics.lightImpact()
                isMuted.toggle()
            } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isMuted ? "Unmute Reels Audio" : "Mute Reels Audio")

            Button {
                PartnerHaptics.lightImpact()
                Task {
                    await viewModel.loadAffiliateReelsFeed(forceRefresh: true)
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Refresh Reels Feed")

            if let current = currentReel {
                Button {
                    PartnerHaptics.lightImpact()
                    reportTargetReel = current
                    showReportDialog = true
                } label: {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.45))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Report or Block Reel Creator")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    // MARK: - Vertical Paging AVPlayer Feed

    private var verticalPagingReelsFeed: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(reels) { reel in
                    reelPageCell(reel)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(reel.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $activeReelId)
        .ignoresSafeArea(edges: .bottom)
    }

    private func reelPageCell(_ reel: AffiliateReelItem) -> some View {
        let isCurrentActive = (activeReelId == reel.id || (activeReelId == nil && reels.first?.id == reel.id))
            && viewModel.selectedTab == .reels
            && scenePhase == .active
            && !isPausedByTap
        let shareUrlString = viewModel.affiliateReelShareUrl(for: reel)

        return ZStack(alignment: .bottom) {
            PartnerHubTheme.obsidianDeep

            if let thumb = reel.thumbnailUrl, let thumbUrl = URL(string: thumb) {
                AsyncImage(url: thumbUrl) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        PartnerHubTheme.liveBroadcastVelvetGradient
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            } else {
                PartnerHubTheme.liveBroadcastVelvetGradient
            }

            if activeReelId == reel.id || (activeReelId == nil && reels.first?.id == reel.id) {
                PartnerReelVideoPlayerRepresentable(
                    urlString: reel.videoUrl,
                    isActive: isCurrentActive,
                    isMuted: isMuted
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            LinearGradient(
                colors: [
                    Color.black.opacity(0.38),
                    Color.clear,
                    Color.black.opacity(0.22),
                    Color.black.opacity(0.84)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            if isPausedByTap && (activeReelId == reel.id || (activeReelId == nil && reels.first?.id == reel.id)) {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 58, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.86))
                    .shadow(color: .black.opacity(0.45), radius: 10)
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Tap Canvas for Play/Pause
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    PartnerHaptics.lightImpact()
                    isPausedByTap.toggle()
                }

            // Bottom Creator Info + Right Action Rail + Floating `🛍️ Earn · Promote` Pill
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        CreatorStoryRingAvatar(
                            name: reel.creatorName,
                            avatarUrl: reel.creatorAvatarUrl,
                            size: 36,
                            ringWidth: 2.0,
                            showVerifiedBadge: reel.isVerified
                        )

                        VStack(alignment: .leading, spacing: 1) {
                            Text(reel.creatorName)
                                .font(.system(size: 14, weight: .heavy))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(reel.creatorHandle)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(PartnerHubTheme.champagneLight)
                                .lineLimit(1)
                        }
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.champagneLight)
                        Text(reel.serviceOfferTitle)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if let price = reel.priceLabel, !price.isEmpty {
                            Text("• \(price)")
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(PartnerHubTheme.champagneLight)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Capsule())

                    if !reel.caption.isEmpty {
                        Text(reel.caption)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }

                    // 2. `🛍️ Earn · Promote` Floating Action Pill + Quick Copy
                    HStack(spacing: 8) {
                        Button {
                            PartnerHaptics.lightImpact()
                            guard viewModel.requireAuthForCreatorShare("Sign in free to promote this Reel with your personal partner code!") else { return }
                            promoteSheetReel = reel
                        } label: {
                            HStack(spacing: 6) {
                                Text("🛍️ Earn · Promote")
                                    .font(.system(size: 12.5, weight: .heavy))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10.5, weight: .black))
                            }
                            .foregroundStyle(PartnerHubTheme.obsidianDeep)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(PartnerHubTheme.champagneGradient)
                            .clipShape(Capsule())
                            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                        }
                        .buttonStyle(.plain)

                        Button {
                            guard viewModel.requireAuthForCreatorShare("Sign in free to copy your ?sub_id=reels affiliate link!") else { return }
                            viewModel.copyTextToClipboard(
                                shareUrlString,
                                confirmation: "Copied Reels affiliate link: \(shareUrlString)"
                            )
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.on.doc.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text("Copy Link")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.18))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 2)

                    // Complimentary Appreciation Reactions (`Guideline 3.1.1`-safe, `amount: 0`, zero checkout)
                    HStack(spacing: 7) {
                        Text("Appreciate:")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.75))

                        ForEach([("👏", "clap"), ("🔥", "fire"), ("💎", "gem")], id: \.0) { emoji, label in
                            Button {
                                PartnerHaptics.lightImpact()
                                activeFloatingReactionEmoji = emoji
                                Task {
                                    await viewModel.sendComplimentaryAppreciation(on: reel, emoji: emoji, label: label)
                                    try? await Task.sleep(nanoseconds: 900_000_000)
                                    if activeFloatingReactionEmoji == emoji {
                                        activeFloatingReactionEmoji = nil
                                    }
                                }
                            } label: {
                                Text(emoji)
                                    .font(.system(size: 15))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.45))
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.7)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Send complimentary \(label) appreciation")
                        }

                        if let burst = activeFloatingReactionEmoji {
                            Text(burst)
                                .font(.system(size: 20))
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Right Vertical Interaction Rail
                VStack(spacing: 13) {
                    Button {
                        PartnerHaptics.lightImpact()
                        viewModel.toggleFollowCreator(on: reel)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: reel.isFollowingCreator ? "person.fill.checkmark" : "person.badge.plus")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(reel.isFollowingCreator ? PartnerHubTheme.emerald : .white)
                                .frame(width: 42, height: 42)
                                .background(
                                    reel.isFollowingCreator
                                        ? PartnerHubTheme.emerald.opacity(0.24)
                                        : Color.black.opacity(0.40)
                                )
                                .clipShape(Circle())
                            Text(reel.isFollowingCreator ? "Following" : "Follow")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(reel.isFollowingCreator ? PartnerHubTheme.emerald : .white)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(reel.isFollowingCreator ? "Unfollow \(reel.creatorName)" : "Follow \(reel.creatorName)")

                    Button {
                        PartnerHaptics.lightImpact()
                        viewModel.toggleLikeOnReel(reel)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: reel.isLikedByMe ? "heart.fill" : "heart")
                                .font(.system(size: 21, weight: .bold))
                                .foregroundStyle(reel.isLikedByMe ? PartnerHubTheme.roseCoralSolid : .white)
                                .frame(width: 42, height: 42)
                                .background(Color.black.opacity(0.40))
                                .clipShape(Circle())
                            Text(AEDFormatter.compactCount(reel.likesCount))
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        PartnerHaptics.lightImpact()
                        commentsSheetReel = reel
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "bubble.right.fill")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 42, height: 42)
                                .background(Color.black.opacity(0.40))
                                .clipShape(Circle())
                            Text(AEDFormatter.compactCount(reel.commentsCount))
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open Reel Comments")

                    Button {
                        PartnerHaptics.lightImpact()
                        viewModel.toggleSaveOnReel(reel)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: reel.isSavedByMe ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(reel.isSavedByMe ? PartnerHubTheme.champagneLight : .white)
                                .frame(width: 42, height: 42)
                                .background(
                                    reel.isSavedByMe
                                        ? PartnerHubTheme.champagneGold.opacity(0.25)
                                        : Color.black.opacity(0.40)
                                )
                                .clipShape(Circle())
                            Text(reel.savesCount > 0 ? AEDFormatter.compactCount(reel.savesCount) : (reel.isSavedByMe ? "Saved" : "Save"))
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(reel.isSavedByMe ? PartnerHubTheme.champagneLight : .white)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(reel.isSavedByMe ? "Remove Saved Reel" : "Save Reel")

                    if viewModel.isAuthenticated, let shareUrl = URL(string: shareUrlString) {
                        ShareLink(
                            item: shareUrl,
                            subject: Text(reel.serviceOfferTitle),
                            message: Text("✨ Watch \(reel.creatorName) on Lipslay & book verified at-home service with code \(viewModel.resolvedPrimaryPromoCode): \(shareUrlString) #ad #LipslayPartner")
                        ) {
                            VStack(spacing: 3) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 19, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 42, height: 42)
                                    .background(Color.black.opacity(0.40))
                                    .clipShape(Circle())
                                Text(reel.sharesCount > 0 ? AEDFormatter.compactCount(reel.sharesCount) : "Share")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            _ = viewModel.requireAuthForCreatorShare("Sign in free to share this Reel with your personal partner code!")
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 19, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 42, height: 42)
                                    .background(Color.black.opacity(0.40))
                                    .clipShape(Circle())
                                Text(reel.sharesCount > 0 ? AEDFormatter.compactCount(reel.sharesCount) : "Share")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    // 3. Guideline 1.2 UGC Report / Block Menu
                    Menu {
                        Button(role: .destructive) {
                            viewModel.reportOrBlockReel(reel, reason: "Inappropriate or misleading reel content", blockCreator: false)
                        } label: {
                            Label("Report Reel", systemImage: "exclamationmark.bubble.fill")
                        }
                        Button(role: .destructive) {
                            viewModel.reportOrBlockReel(reel, reason: "User blocked creator from Reels feed", blockCreator: true)
                        } label: {
                            Label("Block \(reel.creatorName)", systemImage: "hand.raised.fill")
                        }
                        Button {
                            viewModel.hideReelLocally(reel)
                        } label: {
                            Label("Not Interested", systemImage: "eye.slash")
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 42, height: 42)
                                .background(Color.black.opacity(0.40))
                                .clipShape(Circle())
                            Text("Safety")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 18)
        }
        .clipped()
    }

    // MARK: - Loading & Empty States

    private var loadingStateView: some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView()
                .tint(PartnerHubTheme.champagneLight)
                .scaleEffect(1.25)
            Text("Loading Verified Lipslay Reels…")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
            Text("Syncing specialist & creator video clips for 1-tap affiliate sharing")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
    }

    private var emptyOrOfflineReelsView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "play.square.stack.fill")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(PartnerHubTheme.champagneLight)

            Text("Creator Reels Feed")
                .font(PartnerHubTheme.editorialFont(size: 22, weight: .semibold))
                .foregroundStyle(.white)

            Text(
                viewModel.reelsFeedErrorMessage
                    ?? "Pull to refresh live specialist Reels, launch a 5-channel Multi-Live showcase, or share your ?sub_id=reels affiliate link directly."
            )
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.78))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)

            HStack(spacing: 10) {
                Button {
                    Task {
                        await viewModel.loadAffiliateReelsFeed(forceRefresh: true)
                    }
                } label: {
                    Label("Reload Reels", systemImage: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(PartnerHubTheme.roseCoralSolid)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                if viewModel.isAuthenticated, let fallbackShareUrl = URL(string: trackedReelsPromoUrl) {
                    ShareLink(
                        item: fallbackShareUrl,
                        message: Text("✨ Book verified home salon, spa & specialist services on Lipslay with VIP code \(viewModel.resolvedPrimaryPromoCode): \(trackedReelsPromoUrl) #ad #LipslayPartner")
                    ) {
                        Text("🛍️ Earn · Promote")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundStyle(PartnerHubTheme.goldButtonInk)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(PartnerHubTheme.champagneGradient)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        _ = viewModel.requireAuthForCreatorShare("Sign in free to promote with your personal partner code!")
                    } label: {
                        Text("🛍️ Earn · Promote")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundStyle(PartnerHubTheme.goldButtonInk)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(PartnerHubTheme.champagneGradient)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
        }
    }
}

// MARK: - `🛍️ Earn · Promote` Affiliate Reel Share Sheet

private struct AffiliateReelPromoteSheet: View {
    let reel: AffiliateReelItem
    let promoCode: String
    let trackedUrl: String
    let onCopyLink: () -> Void
    let onShareWhatsApp: () -> Void
    let onOpenQuickLead: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            PartnerHubTheme.velvetHeroGradient
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("🛍️ Earn · Promote Reel")
                            .font(PartnerHubTheme.editorialFont(size: 21, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("\(reel.creatorName) • \(reel.serviceOfferTitle)")
                            .font(.caption)
                            .foregroundStyle(PartnerHubTheme.champagneLight)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("TRACKED REELS AFFILIATE LINK (180-DAY COOKIE)")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(PartnerHubTheme.champagneLight)

                    HStack(spacing: 8) {
                        Text(trackedUrl)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button {
                            onCopyLink()
                        } label: {
                            Text("Copy")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(PartnerHubTheme.obsidianDeep)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(PartnerHubTheme.champagneGradient)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(13)
                .background(Color.white.opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.32), lineWidth: 1)
                )

                HStack(spacing: 10) {
                    Button {
                        onShareWhatsApp()
                        dismiss()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "paperplane.fill")
                            Text("WhatsApp Share")
                        }
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(PartnerHubTheme.emerald)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if let shareURL = URL(string: trackedUrl) {
                        ShareLink(
                            item: shareURL,
                            subject: Text(reel.serviceOfferTitle),
                            message: Text("✨ Watch \(reel.creatorName) on Lipslay & book verified at-home service with code \(promoCode): \(trackedUrl) #ad #LipslayPartner")
                        ) {
                            HStack(spacing: 6) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Share Sheet")
                            }
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(PartnerHubTheme.roseCoralSolid)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    onOpenQuickLead()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                        Text("Drop 10s Client Quick Lead (Earn 50% Commission)")
                    }
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.champagneLight)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(Color.white.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.35), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }
            .padding(20)
        }
    }
}

// MARK: - Reel Comments Sheet (`GET / POST /api/reels/{id}/comments` + Report Comment)

struct PartnerReelCommentsSheet: View {
    let reel: AffiliateReelItem

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var commentInput: String = ""
    @State private var reportTarget: PartnerReelCommentItem?
    @State private var showReportAlert: Bool = false
    @State private var blockTarget: PartnerReelCommentItem?
    @State private var showBlockAlert: Bool = false

    private var comments: [PartnerReelCommentItem] {
        (viewModel.reelCommentsById[reel.id] ?? []).filter { !viewModel.isReelCommentAuthorBlocked($0) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if viewModel.isLoadingReelComments && comments.isEmpty {
                    Spacer()
                    ProgressView("Loading comments…")
                    Spacer()
                } else if comments.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 34))
                            .foregroundStyle(.secondary)
                        Text("No comments yet")
                            .font(.subheadline.weight(.bold))
                        Text("Start the conversation or ask \(reel.creatorName) about this service.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(comments) { comment in
                            HStack(alignment: .top, spacing: 10) {
                                PartnerPeerAvatarView(
                                    name: comment.authorName,
                                    avatarPath: comment.authorAvatar,
                                    size: 34,
                                    isSupport: false
                                )

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(comment.authorName)
                                            .font(.caption.weight(.bold))
                                        Spacer()
                                        Text(comment.createdAt)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }

                                    Text(comment.body)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)

                                    HStack {
                                        Spacer()
                                        Button {
                                            reportTarget = comment
                                            showReportAlert = true
                                        } label: {
                                            Label("Report", systemImage: "flag")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                            .contextMenu {
                                Button(role: .destructive) {
                                    reportTarget = comment
                                    showReportAlert = true
                                } label: {
                                    Label("Report Comment", systemImage: "exclamationmark.bubble")
                                }

                                if comment.userId == nil || comment.userId != viewModel.currentUser?.id {
                                    Button(role: .destructive) {
                                        blockTarget = comment
                                        showBlockAlert = true
                                    } label: {
                                        Label("Block User", systemImage: "hand.raised.slash")
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }

                Divider()

                HStack(spacing: 10) {
                    TextField("Add a comment…", text: $commentInput, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(PartnerHubTheme.subtleSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    Button {
                        let text = commentInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { return }
                        Task {
                            let ok = await viewModel.postReelComment(for: reel, body: text)
                            if ok {
                                commentInput = ""
                            }
                        }
                    } label: {
                        if viewModel.isPostingReelComment {
                            ProgressView()
                                .frame(width: 34, height: 34)
                        } else {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(PartnerHubTheme.roseCoralSolid)
                        }
                    }
                    .disabled(commentInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isPostingReelComment)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(PartnerHubTheme.cardSurface)
            }
            .navigationTitle("Comments (\(max(reel.commentsCount, comments.count)))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                await viewModel.loadReelComments(for: reel)
            }
            .alert("Report Comment?", isPresented: $showReportAlert) {
                Button("Cancel", role: .cancel) {
                    reportTarget = nil
                }
                Button("Report Comment", role: .destructive) {
                    guard let target = reportTarget else { return }
                    reportTarget = nil
                    Task {
                        await viewModel.reportReelComment(
                            reel: reel,
                            comment: target,
                            reason: "User reported Reel comment under Guideline 1.2"
                        )
                    }
                }
            } message: {
                Text("Lipslay Trust & Safety reviews reported comments within 24 hours.")
            }
            .alert("Block \(blockTarget?.authorName ?? "User")?", isPresented: $showBlockAlert) {
                Button("Cancel", role: .cancel) {
                    blockTarget = nil
                }
                Button("Block User", role: .destructive) {
                    guard let target = blockTarget else { return }
                    blockTarget = nil
                    Task {
                        await viewModel.blockUserFromReelComment(in: reel, comment: target)
                    }
                }
            } message: {
                Text("You will no longer see comments or content from this user.")
            }
        }
    }
}

// MARK: - Native Creator Reel Publish Sheet (`PhotosPicker` + Multipart `POST /api/reels`)

private struct PartnerReelVideoFileTransferable: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mp4" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("partner_reel_upload_\(UUID().uuidString).\(ext)")
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

struct PartnerReelPublishSheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPickerItem: PhotosPickerItem?
    @State private var mediaData: Data?
    @State private var mediaFilename: String = ""
    @State private var mediaMimeType: String = "video/mp4"
    @State private var mediaPreviewImage: UIImage?
    @State private var isLoadingMedia: Bool = false

    @State private var caption: String = ""
    @State private var promoCode: String = ""
    @State private var selectedOfferRef: String = ""
    @State private var errorMessage: String?

    private var selectedOffer: MarketplaceOffer? {
        viewModel.offers.first(where: { $0.offerRef == selectedOfferRef }) ?? viewModel.offers.first
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Choose Video or Photo Clip") {
                    PhotosPicker(
                        selection: $selectedPickerItem,
                        matching: .any(of: [.videos, .images])
                    ) {
                        HStack(spacing: 12) {
                            if let preview = mediaPreviewImage {
                                Image(uiImage: preview)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 54, height: 72)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            } else {
                                Image(systemName: mediaData != nil ? "video.fill.badge.checkmark" : "plus.rectangle.on.rectangle")
                                    .font(.title2)
                                    .foregroundStyle(PartnerHubTheme.roseCoralSolid)
                                    .frame(width: 54, height: 72)
                                    .background(PartnerHubTheme.roseCoralSolid.opacity(0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text(mediaData == nil ? "Select Video or Photo from Library" : mediaFilename)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                if let data = mediaData {
                                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)) • \(mediaMimeType)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("Supports vertical MP4/MOV clips or high-res photos")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if isLoadingMedia {
                                ProgressView()
                            }
                        }
                    }
                }

                Section("2. Caption & Linked Offer Promo Code") {
                    TextField("Describe your treatment or showcase… #ad #LipslayPartner", text: $caption, axis: .vertical)
                        .lineLimit(3...6)

                    if !viewModel.offers.isEmpty {
                        Picker("Linked Offer", selection: $selectedOfferRef) {
                            ForEach(viewModel.offers.prefix(30)) { offer in
                                Text(offer.title).tag(offer.offerRef)
                            }
                        }
                    }

                    TextField("Promo Code (e.g. ZOYA15)", text: $promoCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(PartnerHubTheme.crimson)
                    }
                }

                Section {
                    Button {
                        Task { await publishNow() }
                    } label: {
                        HStack {
                            Spacer()
                            if viewModel.isPublishingReel {
                                ProgressView()
                                    .padding(.trailing, 6)
                                Text("Uploading Reel…")
                                    .fontWeight(.bold)
                            } else {
                                Label("Publish Creator Reel", systemImage: "arrow.up.circle.fill")
                                    .fontWeight(.bold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(mediaData == nil || caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isPublishingReel)
                }
            }
            .navigationTitle("Publish Reel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(viewModel.isPublishingReel)
                }
            }
            .onAppear {
                if promoCode.isEmpty {
                    promoCode = viewModel.resolvedPrimaryPromoCode
                }
                if selectedOfferRef.isEmpty, let first = viewModel.offers.first {
                    selectedOfferRef = first.offerRef
                }
            }
            .onChange(of: selectedPickerItem) { _, newItem in
                guard let newItem else { return }
                Task { await loadPickedItem(newItem) }
            }
        }
    }

    @MainActor
    private func loadPickedItem(_ item: PhotosPickerItem) async {
        isLoadingMedia = true
        errorMessage = nil
        defer { isLoadingMedia = false }

        if let videoTransfer = try? await item.loadTransferable(type: PartnerReelVideoFileTransferable.self),
           let data = try? Data(contentsOf: videoTransfer.url) {
            defer { try? FileManager.default.removeItem(at: videoTransfer.url) }
            if data.count > 95 * 1024 * 1024 {
                errorMessage = "Video is too large (>95 MB). Please pick a shorter clip."
                return
            }
            let ext = videoTransfer.url.pathExtension.lowercased()
            mediaData = data
            mediaFilename = "creator_reel_\(Int(Date().timeIntervalSince1970)).\(ext.isEmpty ? "mp4" : ext)"
            mediaMimeType = ext == "mov" ? "video/quicktime" : "video/mp4"
            mediaPreviewImage = nil
            return
        }

        if let rawData = try? await item.loadTransferable(type: Data.self),
           let uiImg = UIImage(data: rawData),
           let jpeg = uiImg.jpegData(compressionQuality: 0.85) {
            mediaData = jpeg
            mediaFilename = "creator_reel_\(Int(Date().timeIntervalSince1970)).jpg"
            mediaMimeType = "image/jpeg"
            mediaPreviewImage = uiImg
            return
        }

        errorMessage = "Unable to read the selected media file. Please try another video or photo."
    }

    @MainActor
    private func publishNow() async {
        guard let mediaData else {
            errorMessage = "Please select a video or photo clip first."
            return
        }
        let cleanCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCaption.isEmpty else {
            errorMessage = "Please enter a caption for your Reel."
            return
        }
        errorMessage = nil
        do {
            try await viewModel.publishCreatorReel(
                fileData: mediaData,
                filename: mediaFilename,
                mimeType: mediaMimeType,
                caption: cleanCaption,
                promoCode: promoCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                offer: selectedOffer
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
